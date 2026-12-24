import Foundation

func parseGrepQuery(_ raw: String, root: URL) -> (pattern: String, scope: String?) {
    var trimmed = raw.trimmingCharacters(in: CharacterSet.whitespaces)
    for kw in [" in ", " dans "] {
        if let range = trimmed.range(of: kw, options: [.backwards, .caseInsensitive]) {
            let left = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: CharacterSet.whitespaces)
            var right = String(trimmed[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            if right.hasPrefix("./") { right = String(right.dropFirst(2)) }

            let looksLikeScope = right.contains("/") || right.contains("*") || right.contains("?") || right.contains(".") ||
                FileManager.default.fileExists(atPath: root.appendingPathComponent(right).path)

            if !left.isEmpty && !right.isEmpty && looksLikeScope {
                trimmed = left
                return (stripSurroundingQuotes(trimmed), right)
            }
        }
    }
    return (stripSurroundingQuotes(trimmed), nil)
}

func stripSurroundingQuotes(_ s: String) -> String {
    if (s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2) ||
       (s.hasPrefix("'") && s.hasSuffix("'") && s.count >= 2) {
        return String(s.dropFirst().dropLast())
    }
    return s
}

func runGrepSearch(root: URL, rawQuery: String) -> (ok: Bool, matchCount: Int, fileCount: Int, payload: String, error: String) {
    let (pattern, scope) = parseGrepQuery(rawQuery, root: root)
    guard !pattern.isEmpty else {
        return (false, 0, 0, "", "empty search pattern")
    }

    let regex: NSRegularExpression
    if let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
        regex = compiled
    } else if let literal = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern), options: [.caseInsensitive]) {
        regex = literal
    } else {
        return (false, 0, 0, "", "invalid search pattern: '\(pattern)'")
    }

    let indexer = ProjectIndexer(root: root)
    var candidatePaths = indexer.allFileSizes.keys.sorted()

    if let scope = scope, !scope.isEmpty {
        let scopeURL = root.appendingPathComponent(scope).standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: scopeURL.path, isDirectory: &isDir) {
            if isDir.boolValue {
                let relDir = scopeURL.path == root.standardizedFileURL.path ? "" : scopeURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
                let prefix = relDir.isEmpty || relDir.hasSuffix("/") ? relDir : relDir + "/"
                candidatePaths = candidatePaths.filter { prefix.isEmpty || $0.hasPrefix(prefix) }
            } else {
                let relFile = scopeURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
                candidatePaths = candidatePaths.filter { $0 == relFile }
            }
        } else {
            let lowScope = scope.lowercased()
            candidatePaths = candidatePaths.filter { rel in
                let base = (rel as NSString).lastPathComponent
                return fnmatch(scope, rel, 0) == 0 || fnmatch(scope, base, 0) == 0 || rel.lowercased().contains(lowScope)
            }
        }
    }

    let contextRadius = 2
    let maxTotalMatches = 60
    let maxChars = 24_000

    var sections: [String] = []
    var totalMatches = 0
    var matchedFiles = 0
    var totalChars = 0
    var truncated = false

    for rel in candidatePaths {
        let fileURL = root.appendingPathComponent(rel)
        if isImageFile(fileURL) { continue }
        let maxSize = isPDFFile(fileURL) ? 25_000_000 : 1_500_000
        if let size = indexer.allFileSizes[rel], size > maxSize { continue }

        let content: String
        if isPDFFile(fileURL) {
            let pdfRes = extractPDFText(from: fileURL)
            guard pdfRes.pageCount > 0 else { continue }
            content = pdfRes.text
        } else {
            guard let data = try? Data(contentsOf: fileURL), !isBinary(data: data),
                  let utf8 = String(data: data, encoding: .utf8) else { continue }
            content = utf8
        }

        let lines = content.components(separatedBy: "\n")
        var matchedLineIndices: [Int] = []

        for (idx, line) in lines.enumerated() {
            let ns = line as NSString
            if regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                matchedLineIndices.append(idx)
            }
        }

        guard !matchedLineIndices.isEmpty else { continue }
        matchedFiles += 1

        let matchedSet = Set(matchedLineIndices)
        var windows: [(Int, Int)] = []
        for idx in matchedLineIndices {
            let lo = max(0, idx - contextRadius)
            let hi = min(lines.count - 1, idx + contextRadius)
            if let last = windows.last, lo <= last.1 + 1 {
                windows[windows.count - 1].1 = max(last.1, hi)
            } else {
                windows.append((lo, hi))
            }
        }

        let ext = fileURL.pathExtension.lowercased()
        var fileBlock = "## \(rel)\n```\(ext)\n"
        for (wIdx, w) in windows.enumerated() {
            if wIdx > 0 { fileBlock += "  ...\n" }
            for lineIdx in w.0...w.1 {
                let marker = matchedSet.contains(lineIdx) ? ">" : " "
                fileBlock += "\(marker) L\(lineIdx + 1): \(lines[lineIdx])\n"
            }
        }
        fileBlock += "```\n"

        totalMatches += matchedLineIndices.count
        if totalChars + fileBlock.count > maxChars || totalMatches > maxTotalMatches {
            if sections.isEmpty {
                sections.append(String(fileBlock.prefix(maxChars)))
            }
            truncated = true
            break
        }
        sections.append(fileBlock)
        totalChars += fileBlock.count
    }

    guard totalMatches > 0 else {
        let scopeNote = scope.map { " in '\($0)'" } ?? ""
        return (false, 0, 0, "", "no matches for '\(pattern)'\(scopeNote)")
    }

    let scopeHeader = scope.map { " in `\($0)`" } ?? ""
    let truncNote = truncated ? "\n> [Truncated: matched additional results beyond display cap]\n" : ""
    let payload = """
    # SEARCH RESULTS: `\(pattern)`\(scopeHeader) (\(totalMatches) matches across \(matchedFiles) files)
    Source: dump-src
    \(truncNote)
    \(sections.joined(separator: "\n"))
    """
    return (true, totalMatches, matchedFiles, payload, "")
}
