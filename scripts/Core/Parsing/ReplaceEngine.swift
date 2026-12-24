import Foundation

// Deterministic State-Machine Parser: Never breaks on backtick counts or nested blocks
func detectFenceOpen(_ line: String) -> (char: Character, len: Int)? {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    guard idx < line.endIndex else { return nil }
    let first = line[idx]
    guard first == "`" || first == "~" else { return nil }
    var count = 0
    while idx < line.endIndex && line[idx] == first {
        count += 1
        idx = line.index(after: idx)
    }
    guard count >= 3 else { return nil }
    return (first, count)
}

func isFenceClose(_ line: String, char: Character, minLen: Int) -> Bool {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    var count = 0
    while idx < line.endIndex && line[idx] == char {
        count += 1
        idx = line.index(after: idx)
    }
    guard count >= minLen else { return false }
    while idx < line.endIndex {
        if line[idx] != " " && line[idx] != "\t" { return false }
        idx = line.index(after: idx)
    }
    return true
}

private func cleanReplaceMarkerLine(_ line: String) -> String {
    var s = line.trimmingCharacters(in: .whitespaces)
    while s.hasPrefix(">") || s.hasPrefix("#") || s.hasPrefix("- ") || s.hasPrefix("* ") {
        if s.hasPrefix(">") || s.hasPrefix("#") { s.removeFirst() }
        else { s.removeFirst(2) }
        s = s.trimmingCharacters(in: .whitespaces)
    }
    return s.replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "__", with: "")
        .replacingOccurrences(of: "`", with: "")
        .trimmingCharacters(in: .whitespaces)
}

private func readNextFencedBlock(
    lines: [String],
    from start: Int,
    stopBefore: NSRegularExpression?
) -> (content: String, nextIndex: Int)? {
    var k = start
    while k < lines.count {
        let line = lines[k]
        if let open = detectFenceOpen(line) {
            var inner: [String] = []
            var closeIdx = -1
            var m = k + 1
            while m < lines.count {
                if isFenceClose(lines[m], char: open.char, minLen: open.len) {
                    closeIdx = m
                    break
                }
                inner.append(lines[m])
                m += 1
            }
            guard closeIdx != -1 else { return nil }
            return (inner.joined(separator: "\n"), closeIdx + 1)
        }
        if let rx = stopBefore {
            let cleaned = cleanReplaceMarkerLine(line)
            let ns = cleaned as NSString
            if rx.firstMatch(in: cleaned, range: NSRange(location: 0, length: ns.length)) != nil {
                return nil
            }
        }
        k += 1
    }
    return nil
}

func parseReplacePairs(body: String) -> [(old: String, new: String)] {
    let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    var pairs: [(String, String)] = []

    let changeRegex = try! NSRegularExpression(
        pattern: #"^(?:change\s+this|remplace[rz]?\s+ceci|change[rz]?\s+ceci|modifie[rz]?\s+ceci|ancien)\s*:?$"#,
        options: .caseInsensitive
    )
    let toRegex = try! NSRegularExpression(
        pattern: #"^(?:to\s+this|par\s+ceci|en\s+ceci|vers\s+ceci|nouveau)\s*:?$"#,
        options: .caseInsensitive
    )

    var i = 0
    while i < lines.count {
        let cleaned = cleanReplaceMarkerLine(lines[i])
        let ns = cleaned as NSString
        if changeRegex.firstMatch(in: cleaned, range: NSRange(location: 0, length: ns.length)) != nil {
            guard let oldBlock = readNextFencedBlock(lines: lines, from: i + 1, stopBefore: toRegex) else {
                i += 1
                continue
            }

            var toIdx = -1
            var j = oldBlock.nextIndex
            while j < lines.count {
                let jClean = cleanReplaceMarkerLine(lines[j])
                let jNs = jClean as NSString
                if toRegex.firstMatch(in: jClean, range: NSRange(location: 0, length: jNs.length)) != nil {
                    toIdx = j
                    break
                }
                if changeRegex.firstMatch(in: jClean, range: NSRange(location: 0, length: jNs.length)) != nil {
                    break
                }
                j += 1
            }

            guard toIdx != -1,
                  let newBlock = readNextFencedBlock(lines: lines, from: toIdx + 1, stopBefore: changeRegex) else {
                i = max(i + 1, oldBlock.nextIndex)
                continue
            }

            pairs.append((oldBlock.content, newBlock.content))
            i = newBlock.nextIndex
            continue
        }
        i += 1
    }

    if !pairs.isEmpty { return pairs }

    // Fallback: SEARCH/REPLACE hunks
    let hunkPattern = #"(?ms)^<{5,9} SEARCH\s*\n(.*?)\n^={5,9}\s*\n(.*?)\n^>{5,9} REPLACE\s*$"#
    if let regex = try? NSRegularExpression(pattern: hunkPattern) {
        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        if !matches.isEmpty {
            return matches.map { (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2))) }
        }
    }
    return []
}

func normalizeTokensForMatch(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.count)
    var inSpace = false
    for scalar in s.unicodeScalars {
        if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" || scalar == "\u{00A0}" {
            if !out.isEmpty { inSpace = true }
        } else if scalar == "\u{200B}" {
            continue
        } else {
            if inSpace {
                out.append(" ")
                inSpace = false
            }
            if scalar == "\u{2013}" || scalar == "\u{2014}" || scalar == "\u{2212}" {
                out.append("-")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out
}

private func wrapInDynamicFence(_ snippet: String) -> String {
    var maxTicks = 0
    var currentTicks = 0
    for ch in snippet {
        if ch == "`" {
            currentTicks += 1
            if currentTicks > maxTicks { maxTicks = currentTicks }
        } else {
            currentTicks = 0
        }
    }
    let fence = String(repeating: "`", count: max(3, maxTicks + 1))
    return "\(fence)\n\(snippet)\n\(fence)"
}

private func leadingWhitespace(of line: String) -> String {
    var idx = line.startIndex
    while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
        idx = line.index(after: idx)
    }
    return String(line[..<idx])
}

private func reindentReplacementLines(
    oldRawLines: [String],
    newRawLines: [String],
    matchedFileLines: [String]
) -> [String] {
    guard let firstOldIdx = oldRawLines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
          firstOldIdx < matchedFileLines.count else {
        return newRawLines
    }
    let oldLead = leadingWhitespace(of: oldRawLines[firstOldIdx])
    let actualLead = leadingWhitespace(of: matchedFileLines[firstOldIdx])
    if oldLead == actualLead { return newRawLines }

    if actualLead.hasPrefix(oldLead) {
        let addPrefix = String(actualLead.dropFirst(oldLead.count))
        return newRawLines.map { line in
            line.trimmingCharacters(in: .whitespaces).isEmpty ? line : (addPrefix + line)
        }
    }
    if oldLead.hasPrefix(actualLead) {
        let removePrefix = String(oldLead.dropFirst(actualLead.count))
        let nonEmpty = newRawLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmpty.allSatisfy({ $0.hasPrefix(removePrefix) }) else {
            return newRawLines
        }
        return newRawLines.map { line in
            line.trimmingCharacters(in: .whitespaces).isEmpty ? line : String(line.dropFirst(removePrefix.count))
        }
    }
    return newRawLines
}

private func exactMatchLineNumbers(in text: String, needle: String, limit: Int = 8) -> [Int] {
    var results: [Int] = []
    var lineNum = 1
    var cursor = text.startIndex
    while results.count < limit, let r = text.range(of: needle, range: cursor..<text.endIndex) {
        for ch in text[cursor..<r.lowerBound] where ch == "\n" {
            lineNum += 1
        }
        results.append(lineNum)
        cursor = r.upperBound
    }
    return results
}

func applyReplacePairs(existing: String, pairs: [(old: String, new: String)]) -> (result: String?, info: String, changes: [ActionChangeItem]) {
    let usesCRLF = existing.contains("\r\n")
    var current = usesCRLF ? existing.replacingOccurrences(of: "\r\n", with: "\n") : existing
    var applied: [String] = []
    var changes: [ActionChangeItem] = []

    for (idx, pair) in pairs.enumerated() {
        let oldNorm = pair.old.replacingOccurrences(of: "\r\n", with: "\n")
        let newNorm = pair.new.replacingOccurrences(of: "\r\n", with: "\n")

        // Guard early: empty search block would otherwise match blank lines in Tier 2/3
        guard !oldNorm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, "pair #\(idx + 1) has empty search block", changes)
        }

        // Tier 1: Exact Substring Match (two range scans, zero full-file array split)
        if let firstRange = current.range(of: oldNorm) {
            if current.range(of: oldNorm, range: firstRange.upperBound..<current.endIndex) != nil {
                let lineNums = exactMatchLineNumbers(in: current, needle: oldNorm, limit: 8)
                let locStr = lineNums.map { "L\($0)" }.joined(separator: ", ")
                return (nil, "pair #\(idx + 1) matched multiple times (\(locStr)) - include more surrounding context:\n\(wrapInDynamicFence(clipSnippet(oldNorm, maxLines: 10)))", changes)
            }
            current.replaceSubrange(firstRange, with: newNorm)
            applied.append("#\(idx + 1):exact")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(newNorm)
            ))
            continue
        }

        let cLines = current.components(separatedBy: "\n")
        let rawOldLines = oldNorm.components(separatedBy: "\n")
        let rawNewLines = newNorm.components(separatedBy: "\n")
        let oTrimmed = rawOldLines.map { $0.trimmingCharacters(in: .whitespaces) }
        let n = oTrimmed.count

        // Tier 2: Precomputed Trimmed-Line Sliding Window Match (zero per-window allocations)
        let cTrimmed = cLines.map { $0.trimmingCharacters(in: .whitespaces) }
        var hits: [Int] = []
        if cTrimmed.count >= n {
            for i in 0...(cTrimmed.count - n) {
                var ok = true
                for j in 0..<n where cTrimmed[i + j] != oTrimmed[j] {
                    ok = false
                    break
                }
                if ok {
                    hits.append(i)
                    if hits.count > 8 { break }
                }
            }
        }

        if hits.count == 1 {
            let pos = hits[0]
            let adjustedNew = reindentReplacementLines(
                oldRawLines: rawOldLines,
                newRawLines: rawNewLines,
                matchedFileLines: Array(cLines[pos..<(pos + n)])
            )
            var updated = Array(cLines[..<pos])
            updated.append(contentsOf: adjustedNew)
            updated.append(contentsOf: cLines[(pos + n)...])
            current = updated.joined(separator: "\n")
            applied.append("#\(idx + 1):trimmed")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(adjustedNew.joined(separator: "\n"))
            ))
            continue
        }

        if hits.count > 1 {
            let locStr = hits.map { "L\($0 + 1)" }.joined(separator: ", ")
            return (nil, "pair #\(idx + 1) matched \(hits.count) line windows (\(locStr), ambiguous)", changes)
        }

        // Tier 3: Precomputed Whitespace & Token-Collapsed Sequence Match
        let cNorm = cLines.map { normalizeTokensForMatch($0) }
        let oNorm = rawOldLines.map { normalizeTokensForMatch($0) }
        var tier3Hits: [Int] = []
        if cNorm.count >= n {
            for i in 0...(cNorm.count - n) {
                var ok = true
                for j in 0..<n where cNorm[i + j] != oNorm[j] {
                    ok = false
                    break
                }
                if ok {
                    tier3Hits.append(i)
                    if tier3Hits.count > 8 { break }
                }
            }
        }

        if tier3Hits.count == 1 {
            let pos = tier3Hits[0]
            let adjustedNew = reindentReplacementLines(
                oldRawLines: rawOldLines,
                newRawLines: rawNewLines,
                matchedFileLines: Array(cLines[pos..<(pos + n)])
            )
            var updated = Array(cLines[..<pos])
            updated.append(contentsOf: adjustedNew)
            updated.append(contentsOf: cLines[(pos + n)...])
            current = updated.joined(separator: "\n")
            applied.append("#\(idx + 1):fuzzy-tokens")
            changes.append(ActionChangeItem(
                label: "#\(idx + 1)",
                before: clipSnippet(oldNorm),
                after: clipSnippet(adjustedNew.joined(separator: "\n"))
            ))
            continue
        }

        if tier3Hits.count > 1 {
            let locStr = tier3Hits.map { "L\($0 + 1)" }.joined(separator: ", ")
            return (nil, "pair #\(idx + 1) matched \(tier3Hits.count) fuzzy blocks (\(locStr), ambiguous)", changes)
        }

        // Tier 4: Blank-line-tolerant normalized sequence match
        let cNonEmpty: [(origIdx: Int, norm: String)] = cNorm.enumerated().compactMap {
            $0.element.isEmpty ? nil : ($0.offset, $0.element)
        }
        let oNonEmpty: [String] = oNorm.filter { !$0.isEmpty }
        if !oNonEmpty.isEmpty && cNonEmpty.count >= oNonEmpty.count {
            let m = oNonEmpty.count
            var t4Hits: [(startOrig: Int, endOrig: Int)] = []
            for i in 0...(cNonEmpty.count - m) {
                var ok = true
                for j in 0..<m where cNonEmpty[i + j].norm != oNonEmpty[j] {
                    ok = false
                    break
                }
                if ok {
                    t4Hits.append((cNonEmpty[i].origIdx, cNonEmpty[i + m - 1].origIdx))
                    if t4Hits.count > 8 { break }
                }
            }
            if t4Hits.count == 1 {
                let span = t4Hits[0]
                let adjustedNew = reindentReplacementLines(
                    oldRawLines: rawOldLines,
                    newRawLines: rawNewLines,
                    matchedFileLines: Array(cLines[span.startOrig...span.endOrig])
                )
                var updated = Array(cLines[..<span.startOrig])
                updated.append(contentsOf: adjustedNew)
                if span.endOrig + 1 < cLines.count {
                    updated.append(contentsOf: cLines[(span.endOrig + 1)...])
                }
                current = updated.joined(separator: "\n")
                applied.append("#\(idx + 1):fuzzy-lines")
                changes.append(ActionChangeItem(
                    label: "#\(idx + 1)",
                    before: clipSnippet(oldNorm),
                    after: clipSnippet(adjustedNew.joined(separator: "\n"))
                ))
                continue
            }
            if t4Hits.count > 1 {
                let locStr = t4Hits.map { "L\($0.startOrig + 1)" }.joined(separator: ", ")
                return (nil, "pair #\(idx + 1) matched \(t4Hits.count) blocks ignoring blank lines (\(locStr), ambiguous)", changes)
            }
        }

        let diagnostic = "Target snippet not found in file:\n\(wrapInDynamicFence(clipSnippet(oldNorm, maxLines: 14)))"
        return (nil, "pair #\(idx + 1) \(diagnostic)", changes)
    }

    let finalOutput = usesCRLF ? current.replacingOccurrences(of: "\n", with: "\r\n") : current
    return (finalOutput, applied.joined(separator: ","), changes)
}
