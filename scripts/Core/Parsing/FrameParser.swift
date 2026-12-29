import Foundation

func parseTag(_ text: String) -> (String, String) {
    // Extract one or more trailing #flag or [#flag] / [tag] tokens cleanly
    let regex = try! NSRegularExpression(pattern: #"(?:^|\s+)(?:#([A-Za-z0-9_=.,-]+)|\[([^\]]+)\])\s*$"#)
    var remaining = text
    var tags: [String] = []
    while true {
        let nsText = remaining as NSString
        guard let m = regex.firstMatch(in: remaining, range: NSRange(location: 0, length: nsText.length)) else {
            break
        }
        let rawTag = m.range(at: 1).location != NSNotFound
            ? nsText.substring(with: m.range(at: 1))
            : nsText.substring(with: m.range(at: 2))
        let trimmedTag = rawTag.trimmingCharacters(in: .whitespaces)
        if !trimmedTag.isEmpty {
            tags.insert(trimmedTag, at: 0)
        }
        remaining = nsText.substring(to: m.range.location).trimmingCharacters(in: CharacterSet.whitespaces)
        // Only keep looping for multiple flags when the previous token was a '#' flag (avoid eating normal trailing [brackets])
        if m.range(at: 1).location == NSNotFound && !trimmedTag.hasPrefix("#") {
            break
        }
    }
    return (remaining.trimmingCharacters(in: CharacterSet.whitespaces), tags.joined(separator: " "))
}

func canonicalActionKind(_ rawKind: String) -> String {
    return ActionRegistry.canonicalKind(for: rawKind) ?? ActionRegistry.normalizeAlias(rawKind)
}

func parseRest(kind: String, rawRest: String) -> (target: String, anchorMode: String, anchor: String, tag: String, cleanRest: String) {
    let (cleanedNoTag, tag) = parseTag(rawRest)
    var cleaned = cleanedNoTag.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    if cleaned.hasPrefix("./") { cleaned = String(cleaned.dropFirst(2)) }

    if kind == "goal-insert" || kind == "plan-insert" {
        for (sep, mode) in [
            ("::after:", "after"), ("::apres:", "after"), ("::après:", "after"),
            ("::before:", "before"), ("::avant:", "before")
        ] {
            if let range = cleaned.range(of: sep, options: .caseInsensitive) {
                let left = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (left, mode, right, tag, cleanedNoTag)
            }
        }
        let afterRegex = try! NSRegularExpression(pattern: #"^(?:(.+?)\s+)?(?:after|apres|après)\s+(.+)$"#, options: .caseInsensitive)
        let nsCleaned = cleaned as NSString
        if let m = afterRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = m.range(at: 1).location != NSNotFound ? nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces) : ""
            let right = nsCleaned.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return (left, "after", right, tag, cleanedNoTag)
        }
        let beforeRegex = try! NSRegularExpression(pattern: #"^(?:(.+?)\s+)?(?:before|avant)\s+(.+)$"#, options: .caseInsensitive)
        if let m = beforeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = m.range(at: 1).location != NSNotFound ? nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces) : ""
            let right = nsCleaned.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return (left, "before", right, tag, cleanedNoTag)
        }
    }

    if kind == "insert" || kind == "skill-insert" {
        for (sep, mode) in [
            ("::after:", "after"), ("::apres:", "after"), ("::après:", "after"),
            ("::before:", "before"), ("::avant:", "before")
        ] {
            if let range = cleaned.range(of: sep, options: .caseInsensitive) {
                let left = String(cleaned[..<range.lowerBound]).replacingOccurrences(of: "./", with: "")
                let right = String(cleaned[range.upperBound...])
                return (left, mode, right, tag, cleanedNoTag)
            }
        }
        let afterRegex = try! NSRegularExpression(pattern: #"^(.+?)\s+(?:after|apres|après)\s+(.+)$"#, options: .caseInsensitive)
        let nsCleaned = cleaned as NSString
        if let m = afterRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "./", with: "")
            let right = nsCleaned.substring(with: m.range(at: 2))
            return (left, "after", right, tag, cleanedNoTag)
        }
        let beforeRegex = try! NSRegularExpression(pattern: #"^(.+?)\s+(?:before|avant)\s+(.+)$"#, options: .caseInsensitive)
        if let m = beforeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: nsCleaned.length)) {
            let left = nsCleaned.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "./", with: "")
            let right = nsCleaned.substring(with: m.range(at: 2))
            return (left, "before", right, tag, cleanedNoTag)
        }
    }

    return (cleaned, "", "", tag, cleanedNoTag)
}

func extractFrames(root: URL, text: String, stamp: String, dryRun: Bool, source: String) -> [FrameContext] {
    let normalized = normalizeText(text)
    let lines = normalized.components(separatedBy: "\n")
    var headers: [(lineIndex: Int, kind: String, rest: String)] = []

    var inFenceChar = ""
    var inFenceLen = 0
    let fenceOpenRegex = try! NSRegularExpression(pattern: #"^[ \t]*(`{3,}|~{3,})"#)
    let headerRegex = try! NSRegularExpression(pattern: #"^[ \t]*(?:[#]{1,6}[ \t]*)?@@([\p{L}0-9_-]+)(?:[ \t]*(?::[ \t]*|[ \t]+)([^\n]+?))?[ \t]*$"#)
    let ruleRegex = try! NSRegularExpression(pattern: #"^[ \t]*-{2,}[ \t]*$"#)

    for (idx, line) in lines.enumerated() {
        let nsLine = line as NSString
        if !inFenceChar.isEmpty, let fc = inFenceChar.first {
            if isFenceClose(line, char: fc, minLen: inFenceLen) {
                inFenceChar = ""
                inFenceLen = 0
            }
            continue
        }

        if let m = fenceOpenRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
            let marker = nsLine.substring(with: m.range(at: 1))
            inFenceChar = String(marker.prefix(1))
            inFenceLen = marker.count
            continue
        }

        if let m = headerRegex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) {
            let rawKind = nsLine.substring(with: m.range(at: 1))
            let kind = canonicalActionKind(rawKind)
            let rest = m.range(at: 2).location != NSNotFound ? nsLine.substring(with: m.range(at: 2)).trimmingCharacters(in: CharacterSet.whitespaces) : ""
            headers.append((idx, kind, rest))
        }
    }

    var frames: [FrameContext] = []
    for (i, h) in headers.enumerated() {
        let parsed = parseRest(kind: h.kind, rawRest: h.rest)
        let preserveRules = ["full", "docs", "goal", "plan", "skill-create"].contains(h.kind)
        var startLine = h.lineIndex + 1
        var endLine = (i + 1 < headers.count) ? headers[i + 1].lineIndex : lines.count
        if startLine < endLine && ruleRegex.firstMatch(in: lines[startLine], range: NSRange(location: 0, length: (lines[startLine] as NSString).length)) != nil {
            let looksLikeFrontmatter = preserveRules && (startLine + 1..<min(endLine, startLine + 25)).contains {
                lines[$0].trimmingCharacters(in: .whitespaces) == "---"
            }
            if !looksLikeFrontmatter {
                startLine += 1
            }
        }
        if endLine > startLine && ruleRegex.firstMatch(in: lines[endLine - 1], range: NSRange(location: 0, length: (lines[endLine - 1] as NSString).length)) != nil {
            endLine -= 1
        }
        var chunk = Array(lines[startLine..<endLine])
        while !chunk.isEmpty && chunk[0].trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { chunk.removeFirst() }
        if !preserveRules {
            while !chunk.isEmpty && ruleRegex.firstMatch(in: chunk.last!, range: NSRange(location: 0, length: (chunk.last! as NSString).length)) != nil { chunk.removeLast() }
        }
        while !chunk.isEmpty && chunk.last!.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty { chunk.removeLast() }

        frames.append(FrameContext(
            root: root,
            kind: h.kind,
            rawRest: parsed.cleanRest,
            target: parsed.target,
            anchorMode: parsed.anchorMode,
            anchor: parsed.anchor,
            tag: parsed.tag,
            body: chunk.joined(separator: "\n"),
            index: i + 1,
            stamp: stamp,
            dryRun: dryRun,
            source: source
        ))
    }
    return frames
}
