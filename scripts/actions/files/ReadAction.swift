import Foundation

enum ReadAction: ClipDumpAction {
    static let kind = "read"
    static let aliases = ["fetch", "view", "lire", "voir", "ouvrir"]
    static let group = "files"
    static let isReadAction = true
    static let usage = "@@read: <path|path::outline|path::Symbol|path:L1-L20|dir/|#tag|file.pdf:L1-L5|img::ocr>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        var rawTarget = ctx.target.trimmingCharacters(in: CharacterSet.whitespaces)
        var specifier = ""

        if rawTarget.contains("::") {
            let parts = rawTarget.components(separatedBy: "::")
            rawTarget = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            specifier = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if let rangeMatch = rawTarget.range(of: #":L?\d+-L?\d+$"#, options: NSString.CompareOptions.regularExpression) {
            specifier = String(rawTarget[rangeMatch]).trimmingCharacters(in: CharacterSet(charactersIn: ":L"))
            rawTarget = String(rawTarget[..<rangeMatch.lowerBound])
        }

        if rawTarget.hasPrefix("#") || rawTarget.hasPrefix("@") {
            let cleanTag = rawTarget.replacingOccurrences(of: "^[#@]+", with: "", options: NSString.CompareOptions.regularExpression)
            let items = ProjectIndexer(root: ctx.root).filter(query: "#" + cleanTag)
            let paths = Array(Set(items.flatMap { $0.relPaths })).sorted()
            guard !paths.isEmpty else {
                let msg = "no files found for tag '\(rawTarget)'"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)
            }
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(rawTarget) (\(paths.count) files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Files", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        let dirCandidate = ctx.root.appendingPathComponent(rawTarget.replacingOccurrences(of: "./", with: "")).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dirCandidate.path, isDirectory: &isDir), isDir.boolValue {
            let indexer = ProjectIndexer(root: ctx.root)
            let relDir = dirCandidate.path == ctx.root.path ? "" : dirCandidate.path.replacingOccurrences(of: ctx.root.path + "/", with: "")
            let dirPrefix = relDir.isEmpty || relDir.hasSuffix("/") ? relDir : relDir + "/"
            let paths = indexer.allFileSizes.keys.filter { dirPrefix.isEmpty || $0.hasPrefix(dirPrefix) }.sorted()
            guard !paths.isEmpty else {
                let msg = "directory is empty or ignored: \(relDir)"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)
            }
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(relDir.isEmpty ? "." : relDir) (\(paths.count) files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Directory", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           isImageFile(target) {
            let lowSpec = specifier.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if lowSpec == "ocr" {
                let ocrText = extractImageOCRText(from: target)
                let response = """
                # READ CONTEXT: \(rel) (OCR text)
                Source: dump-src

                ```
                \(ocrText.isEmpty ? "(no text detected)" : ocrText)
                ```
                """
                logActionOk(badge: "READ", target: "\(rel) [OCR]", detail: "copied to clipboard")
                return FrameOutcome(
                    ok: true,
                    badge: "READ",
                    target: "\(rel) [OCR]",
                    detail: "copied to clipboard",
                    clipboardOutput: response,
                    changes: [ActionChangeItem(label: "OCR", before: "", after: clipSnippet(ocrText))]
                )
            }
            let meta = imageMetadataAndPNGData(for: target)
            let dimNote = meta.dimensions.isEmpty ? "photo" : meta.dimensions
            logActionOk(badge: "READ", target: rel, detail: "photo copied to clipboard (\(dimNote))")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: rel,
                detail: "photo copied to clipboard (\(dimNote))",
                clipboardImageURLs: [target],
                changes: [ActionChangeItem(label: "Photo", before: "", after: "\(rel) (\(dimNote))")]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           isPDFFile(target) {
            var pageRange: ClosedRange<Int>? = nil
            if specifier.contains("-"), let dashIdx = specifier.firstIndex(of: "-") {
                let sStr = String(specifier[..<dashIdx]).replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")
                let eStr = String(specifier[specifier.index(after: dashIdx)...]).replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")
                if let start = Int(sStr), let end = Int(eStr), start <= end {
                    pageRange = start...end
                }
            } else if let single = Int(specifier.replacingOccurrences(of: "L", with: "").replacingOccurrences(of: "p", with: "")) {
                pageRange = single...single
            }
            let pdfRes = extractPDFText(from: target, pageRange: pageRange)
            let rangeLabel = pageRange.map { "pages \($0.lowerBound)-\($0.upperBound) of \(pdfRes.pageCount)" } ?? "\(pdfRes.pageCount) pages"
            let ocrTag = pdfRes.usedOCR ? " · OCR" : ""
            let metaInfo = "PDF · \(rangeLabel)\(ocrTag)"
            let response = """
            # READ CONTEXT: \(rel) (\(metaInfo))
            Source: dump-src

            ```
            \(pdfRes.text)
            ```
            """
            logActionOk(badge: "READ", target: "\(rel) [\(metaInfo)]", detail: "queued for clipboard")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: "\(rel) [\(metaInfo)]",
                detail: "copied to clipboard",
                clipboardOutput: response,
                changes: [ActionChangeItem(label: metaInfo, before: "", after: clipSnippet(pdfRes.text))]
            )
        }

        if let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: rawTarget),
           FileManager.default.fileExists(atPath: target.path),
           let content = try? String(contentsOf: target, encoding: .utf8) {
            let ext = target.pathExtension.lowercased()
            var extractedSnippet = content
            var metaInfo = "full file"

            let lowSpec = specifier.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            let isMarkdown = (ext == "md" || ext == "markdown")
            if isMarkdown && ["outline", "plan", "apercu", "sommaire", "toc"].contains(lowSpec) {
                let outlineMd = MarkdownDocEngine.buildOutline(content: content, rel: rel)
                logActionOk(badge: "READ", target: "\(rel) [markdown outline]", detail: "queued for clipboard")
                return FrameOutcome(
                    ok: true,
                    badge: "READ",
                    target: "\(rel) [markdown outline]",
                    detail: "copied to clipboard",
                    clipboardOutput: outlineMd,
                    changes: [ActionChangeItem(label: "Outline", before: "", after: clipSnippet(outlineMd))]
                )
            } else if ["outline", "plan", "apercu", "sommaire"].contains(lowSpec) {
                extractedSnippet = UniversalCodeExtractor.extractOutline(content: content, ext: ext)
                metaInfo = "outline signatures"
            } else if specifier.contains("-"), let dashIdx = specifier.firstIndex(of: "-") {
                let sStr = String(specifier[..<dashIdx]).replacingOccurrences(of: "L", with: "")
                let eStr = String(specifier[specifier.index(after: dashIdx)...]).replacingOccurrences(of: "L", with: "")
                if let start = Int(sStr), let end = Int(eStr) {
                    let rangeRes = UniversalCodeExtractor.extractRange(content: content, start: start, end: end)
                    extractedSnippet = rangeRes.snippet
                    metaInfo = "lines \(rangeRes.startLine)-\(rangeRes.endLine)"
                }
            } else if !specifier.isEmpty {
                if isMarkdown {
                    let mdHit = MarkdownDocEngine.extractTarget(content: content, query: specifier)
                    if mdHit.ok {
                        extractedSnippet = mdHit.snippet
                        metaInfo = mdHit.metaInfo
                    } else {
                        let msg = "section/element '\(specifier)' not found in \(rel)"
                        logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                        return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
                    }
                } else if let symRes = UniversalCodeExtractor.extractSymbol(content: content, symbol: specifier, ext: ext) {
                    extractedSnippet = symRes.snippet
                    metaInfo = "symbol `\(specifier)` (lines \(symRes.startLine)-\(symRes.endLine))"
                } else {
                    let msg = "symbol '\(specifier)' not found in \(rel)"
                    logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                    return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
                }
            }

            let response = """
            # READ CONTEXT: \(rel) (\(metaInfo))
            Source: dump-src

            ```\(ext)
            \(extractedSnippet)
            ```
            """
            let targetLabel = "\(rel) [\(metaInfo)]"
            logActionOk(badge: "READ", target: targetLabel, detail: "queued for clipboard")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: response,
                changes: [ActionChangeItem(label: metaInfo, before: "", after: clipSnippet(extractedSnippet))]
            )
        }

        let indexer = ProjectIndexer(root: ctx.root)
        let items = indexer.filter(query: rawTarget)
        let paths = Array(Set(items.flatMap { $0.relPaths })).sorted()
        if !paths.isEmpty {
            let dump = buildSourceDumpText(paths: paths, root: ctx.root)
            let targetLabel = "\(rawTarget) (\(paths.count) matched files)"
            logActionOk(badge: "READ", target: targetLabel, detail: "~\(formatTokenCount(dump.tokens)) tokens")
            return FrameOutcome(
                ok: true,
                badge: "READ",
                target: targetLabel,
                detail: "copied to clipboard",
                clipboardOutput: dump.text,
                clipboardImageURLs: dump.imageURLs,
                changes: [ActionChangeItem(label: "Matched", before: "", after: paths.joined(separator: "\n"))]
            )
        }

        let msg = "could not resolve read target: '\(rawTarget)'"
        logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
        return FrameOutcome(ok: false, badge: "ERROR", target: rawTarget, detail: msg)
    }
}
