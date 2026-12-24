import Foundation

final class UniversalCodeExtractor {
    enum LanguageFamily {
        case brace
        case indentation
        case keyword
    }

    private static let modifierPrefix = #"(?:(?:@[\w.]+(?:\([^)]*\))?|\#\[[^\]]*\]|export|default|public|private|internal|fileprivate|open|protected|static|final|async|await|mutating|nonmutating|override|required|convenience|class|abstract|virtual|extern|unsafe|inline|constexpr|declare|suspend|pub(?:\([^)]*\))?)\s+)*"#

    private static let outlineRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*"# + modifierPrefix + #"(?:func\s+(?:\([^)]*\)\s*)?|function\*?\s+|fn\s+|def\s+|class\s+|struct\s+|interface\s+|enum\s+|typealias\s+|type\s+|protocol\s+|extension\s+|actor\s+|impl(?:<[^>]*>)?\s+|trait\s+|mod\s+|module\s+|record\s+|namespace\s+|macro\s+|fun\s+|const\s+[A-Za-z_][A-Za-z0-9_]*\s*(?::[^=]+)?=\s*(?:async\s+)?(?:\(|[A-Za-z_][A-Za-z0-9_]*\s*=>|function\b))[A-Za-z0-9_<>.:\[\]]*.*"#
    )

    private static let keywordOpenStmtRx: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*(?:async\s+|local\s+)?(?:def|class|module|if|unless|while|until|for|case|begin|function)\b"#
    )
    private static let keywordDoRx: NSRegularExpression? = try? NSRegularExpression(pattern: #"\bdo\b"#)
    private static let keywordEndRx: NSRegularExpression? = try? NSRegularExpression(pattern: #"\bend\b"#)
    private static let controlKeywords: Set<String> = [
        "if", "else", "for", "while", "switch", "case", "catch", "guard", "repeat",
        "return", "throw", "try", "defer", "do", "match", "unless", "until", "when", "with"
    ]

    static func detectFamily(for ext: String) -> LanguageFamily {
        switch ext.lowercased() {
        case "py", "python", "pyi", "yaml", "yml", "nim", "gd": return .indentation
        case "rb", "ruby", "lua", "ex", "exs", "jl":          return .keyword
        default:                                              return .brace
        }
    }

    static func countLeadingSpaces(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 4 }
            else { break }
        }
        return count
    }

    private static func isCommentLine(_ trimmed: String, family: LanguageFamily) -> Bool {
        if trimmed.isEmpty { return false }
        switch family {
        case .indentation: return trimmed.hasPrefix("#")
        case .keyword:     return trimmed.hasPrefix("#") || trimmed.hasPrefix("--")
        case .brace:       return trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*")
        }
    }

    private static func countOccurrences(of sub: String, in str: String) -> Int {
        guard !sub.isEmpty else { return 0 }
        var count = 0
        var searchRange = str.startIndex..<str.endIndex
        while let found = str.range(of: sub, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<str.endIndex
        }
        return count
    }

    private static func stripStringsAndComments(from line: String, family: LanguageFamily) -> String {
        let chars = Array(line)
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var inSingle = false
        var inDouble = false
        var j = 0
        while j < chars.count {
            let ch = chars[j]
            let next = j + 1 < chars.count ? chars[j + 1] : Character("\0")
            if !inSingle && !inDouble {
                if family == .keyword && (ch == "#" || (ch == "-" && next == "-")) { break }
                if family == .brace && ch == "/" && next == "/" { break }
                if family == .indentation && ch == "#" { break }
            }
            if (inSingle || inDouble) && ch == "\\" { j += 2; continue }
            if ch == "'" && !inDouble { inSingle.toggle(); j += 1; continue }
            if ch == "\"" && !inSingle { inDouble.toggle(); j += 1; continue }
            if !inSingle && !inDouble { out.append(ch) }
            j += 1
        }
        return String(out)
    }

    private static func declarationScore(line: String, symbol: String, escaped: String, family: LanguageFamily) -> Int {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || isCommentLine(trimmed, family: family) { return 0 }
        let ns = line as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        let primaryPattern = #"^\s*"# + modifierPrefix + #"(?:func\s+(?:\([^)]*\)\s*)?(?:[A-Za-z0-9_]+\.)?|function\*?\s+|fn\s+|def\s+(?:self\.)?|class\s+|struct\s+|interface\s+|enum\s+|typealias\s+|type\s+|trait\s+|impl(?:<[^>]*>)?\s+(?:[A-Za-z0-9_:<>]+\s+for\s+)?|protocol\s+|extension\s+|actor\s+|module\s+|mod\s+|record\s+|namespace\s+|macro\s+|fun\s+|local\s+function\s+)"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: primaryPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 100 }
        if let rx = try? NSRegularExpression(pattern: primaryPattern, options: [.caseInsensitive]),
           rx.firstMatch(in: line, range: fullRange) != nil { return 92 }

        let arrowPattern = #"^\s*"# + modifierPrefix + #"(?:(?:const|let|var|val)\s+)?"# + escaped + #"\s*(?::[^=]+)?=\s*(?:async\s+)?(?:\(|[A-Za-z_][A-Za-z0-9_]*\s*=>|function\b)"#
        if let rx = try? NSRegularExpression(pattern: arrowPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 85 }
        let objcPattern = #"^\s*[-+]\s*\([^)]+\)\s*"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: objcPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 85 }

        let varPattern = #"^\s*"# + modifierPrefix + #"(?:var|let|const|val)\s+"# + escaped + #"(?![A-Za-z0-9_])"#
        if let rx = try? NSRegularExpression(pattern: varPattern),
           rx.firstMatch(in: line, range: fullRange) != nil { return 78 }

        if !controlKeywords.contains(symbol.lowercased()) && family == .brace {
            let methodPattern = #"^\s*"# + modifierPrefix + #"(?:[A-Za-z0-9_<>,\s\*&:\[\]\?]+\s+)?"# + escaped + #"\s*(?:<[^>]*>)?\s*\([^;]*$"#
            if (trimmed.contains("{") || trimmed.hasSuffix(")")),
               !trimmed.contains("="), !trimmed.hasPrefix("return "), !trimmed.hasPrefix("if "),
               let rx = try? NSRegularExpression(pattern: methodPattern),
               rx.firstMatch(in: line, range: fullRange) != nil { return 65 }
        }

        let stripped = stripStringsAndComments(from: line, family: family)
        let sNs = stripped as NSString
        if let rx = try? NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#),
           rx.firstMatch(in: stripped, range: NSRange(location: 0, length: sNs.length)) != nil { return 20 }
        return 0
    }

    private static func findBestDeclarationLine(in lines: [String], symbol: String, family: LanguageFamily) -> Int? {
        let escaped = NSRegularExpression.escapedPattern(for: symbol)
        var bestLine = -1
        var bestScore = 0
        var inBlockComment = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if family == .brace {
                if !inBlockComment && trimmed.hasPrefix("/*") && !trimmed.contains("*/") { inBlockComment = true; continue }
                if inBlockComment { if trimmed.contains("*/") { inBlockComment = false }; continue }
            }
            let score = declarationScore(line: line, symbol: symbol, escaped: escaped, family: family)
            if score > bestScore {
                bestScore = score
                bestLine = idx
                if score == 100 { break }
            }
        }
        return bestLine >= 0 ? bestLine : nil
    }

    private static func expandAttributesAbove(lines: [String], declLine: Int, family: LanguageFamily) -> Int {
        var start = declLine
        while start > 0 {
            let prev = lines[start - 1].trimmingCharacters(in: .whitespaces)
            if prev.hasPrefix("@") || (family == .brace && prev.hasPrefix("#[")) { start -= 1 } else { break }
        }
        return start
    }

    static func extractSymbol(content: String, symbol: String, ext: String) -> (snippet: String, startLine: Int, endLine: Int)? {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let cleanSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSymbol.isEmpty else { return nil }

        let parts = cleanSymbol.replacingOccurrences(of: "::", with: ".").components(separatedBy: ".").filter { !$0.isEmpty }
        if parts.count >= 2,
           let outer = extractSymbol(content: normalized, symbol: parts[0], ext: ext),
           let inner = extractSymbol(content: outer.snippet, symbol: parts.dropFirst().joined(separator: "."), ext: ext) {
            return (inner.snippet, outer.startLine + inner.startLine - 1, outer.startLine + inner.endLine - 1)
        }

        let lines = normalized.components(separatedBy: "\n")
        let family = detectFamily(for: ext)
        guard let declLine = findBestDeclarationLine(in: lines, symbol: cleanSymbol, family: family) else { return nil }
        let startLine = expandAttributesAbove(lines: lines, declLine: declLine, family: family)

        switch family {
        case .brace:
            var balance = 0, hasStarted = false
            var inSingle = false, inDouble = false, inBacktick = false, inTripleDouble = false
            var rawHashCount = 0, blockCommentDepth = 0
            let isRust = ["rs", "rust"].contains(ext.lowercased())

            for i in declLine..<lines.count {
                let chars = Array(lines[i])
                var j = 0
                while j < chars.count {
                    let ch = chars[j]
                    let next = j + 1 < chars.count ? chars[j + 1] : Character("\0")
                    let next2 = j + 2 < chars.count ? chars[j + 2] : Character("\0")
                    let inAnyString = inSingle || inDouble || inBacktick || inTripleDouble || rawHashCount > 0

                    if !inAnyString {
                        if blockCommentDepth == 0 && ch == "/" && next == "/" { break }
                        if ch == "/" && next == "*" { blockCommentDepth += 1; j += 2; continue }
                        if blockCommentDepth > 0 && ch == "*" && next == "/" { blockCommentDepth -= 1; j += 2; continue }
                    }
                    if blockCommentDepth > 0 { j += 1; continue }

                    if !inAnyString && ch == "#" {
                        var h = 0
                        while j + h < chars.count && chars[j + h] == "#" { h += 1 }
                        if j + h < chars.count && chars[j + h] == "\"" {
                            rawHashCount = h; j += h + 1
                            if j + 1 < chars.count && chars[j] == "\"" && chars[j + 1] == "\"" { inTripleDouble = true; j += 2 }
                            continue
                        }
                    }
                    if rawHashCount > 0 {
                        if ch == "\"" {
                            var match = true
                            if inTripleDouble {
                                if !(next == "\"" && next2 == "\"") { match = false }
                                let closeStart = j + 3
                                if match && closeStart + rawHashCount <= chars.count {
                                    for h in 0..<rawHashCount where chars[closeStart + h] != "#" { match = false; break }
                                    if match { j = closeStart + rawHashCount; rawHashCount = 0; inTripleDouble = false; continue }
                                }
                            } else if j + 1 + rawHashCount <= chars.count {
                                for h in 0..<rawHashCount where chars[j + 1 + h] != "#" { match = false; break }
                                if match { j = j + 1 + rawHashCount; rawHashCount = 0; continue }
                            }
                        }
                        j += 1; continue
                    }

                    if !inSingle && !inBacktick && ch == "\"" && next == "\"" && next2 == "\"" {
                        inTripleDouble.toggle(); j += 3; continue
                    }
                    if (inSingle || inDouble || inBacktick) && ch == "\\" { j += 2; continue }

                    if !inTripleDouble {
                        if ch == "\"" && !inSingle && !inBacktick { inDouble.toggle() }
                        else if ch == "`" && !inSingle && !inDouble { inBacktick.toggle() }
                        else if ch == "'" && !inDouble && !inBacktick {
                            if isRust && !inSingle {
                                let isCharLit = (j + 2 < chars.count && chars[j + 2] == "'") || (j + 3 < chars.count && chars[j + 1] == "\\" && chars[j + 3] == "'")
                                if isCharLit { inSingle = true }
                            } else { inSingle.toggle() }
                        } else if !inSingle && !inDouble && !inBacktick {
                            if ch == "{" { balance += 1; hasStarted = true }
                            else if ch == "}" {
                                balance -= 1
                                if hasStarted && balance == 0 {
                                    return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                                }
                            }
                        }
                    }
                    j += 1
                }

                if !hasStarted && i >= declLine {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    if lt.hasSuffix(";") { return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1) }
                    if i == declLine && !lt.contains("{") && !lt.hasSuffix("=") && !lt.hasSuffix("(") && !lt.hasSuffix(",") &&
                       (lt.hasPrefix("typealias ") || lt.hasPrefix("type ") || lt.hasPrefix("let ") || lt.hasPrefix("var ") || lt.hasPrefix("const ")) {
                        let nextNonEmpty = ((i + 1)..<min(lines.count, i + 3)).map { lines[$0].trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
                        if nextNonEmpty == nil || !(nextNonEmpty!.hasPrefix("{") || nextNonEmpty!.hasPrefix(".")) {
                            return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                        }
                    }
                }
            }
            let fallbackEnd = min(lines.count - 1, declLine + 40)
            return (lines[startLine...fallbackEnd].joined(separator: "\n"), startLine + 1, fallbackEnd + 1)

        case .indentation:
            let baseIndent = countLeadingSpaces(lines[declLine])
            var endLine = declLine, inDoubleDoc = false, inSingleDoc = false
            for i in (declLine + 1)..<lines.count {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if countOccurrences(of: "\"\"\"", in: line) % 2 == 1 { inDoubleDoc.toggle() }
                if countOccurrences(of: "'''", in: line) % 2 == 1 { inSingleDoc.toggle() }
                if inDoubleDoc || inSingleDoc || trimmed.isEmpty || trimmed.hasPrefix("#") {
                    if !trimmed.isEmpty { endLine = i }
                    continue
                }
                if countLeadingSpaces(line) <= baseIndent { break }
                endLine = i
            }
            return (lines[startLine...endLine].joined(separator: "\n"), startLine + 1, endLine + 1)

        case .keyword:
            var depth = 0, hasStarted = false
            for i in declLine..<lines.count {
                let clean = stripStringsAndComments(from: lines[i], family: .keyword)
                let ns = clean as NSString
                let range = NSRange(location: 0, length: ns.length)
                let stmtOpens = keywordOpenStmtRx?.numberOfMatches(in: clean, range: range) ?? 0
                let doOpens = keywordDoRx?.numberOfMatches(in: clean, range: range) ?? 0
                let closes = keywordEndRx?.numberOfMatches(in: clean, range: range) ?? 0
                let opens = stmtOpens + (stmtOpens > 0 && clean.range(of: #"\b(?:while|until|for)\b.*?\bdo\b"#, options: .regularExpression) != nil ? max(0, doOpens - 1) : doOpens)
                depth += opens - closes
                if opens > 0 { hasStarted = true }
                if hasStarted && depth <= 0 {
                    return (lines[startLine...i].joined(separator: "\n"), startLine + 1, i + 1)
                }
            }
            let fallbackEnd = min(lines.count - 1, declLine + 40)
            return (lines[startLine...fallbackEnd].joined(separator: "\n"), startLine + 1, fallbackEnd + 1)
        }
    }

    static func extractOutline(content: String, ext: String) -> String {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let family = detectFamily(for: ext)
        guard let regex = outlineRegex else { return content }
        var outlineLines: [String] = []
        var inBlockComment = false, inPyDoc = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if family == .brace {
                if !inBlockComment && trimmed.hasPrefix("/*") && !trimmed.contains("*/") { inBlockComment = true; continue }
                if inBlockComment { if trimmed.contains("*/") { inBlockComment = false }; continue }
            } else if family == .indentation {
                if (countOccurrences(of: "\"\"\"", in: line) + countOccurrences(of: "'''", in: line)) % 2 == 1 { inPyDoc.toggle(); continue }
                if inPyDoc { continue }
            }
            if trimmed.isEmpty || isCommentLine(trimmed, family: family) { continue }
            let ns = line as NSString
            if regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                let clean = family == .brace
                    ? line.replacingOccurrences(of: #"\s*\{?\s*$"#, with: ";", options: .regularExpression)
                    : line.trimmingCharacters(in: .newlines)
                outlineLines.append("L\(idx + 1): \(clean)")
            }
        }
        return outlineLines.isEmpty ? content : outlineLines.joined(separator: "\n")
    }

    static func extractRange(content: String, start: Int, end: Int) -> (snippet: String, startLine: Int, endLine: Int) {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard !lines.isEmpty else { return ("", 1, 1) }
        let s = max(0, start - 1)
        let e = min(lines.count - 1, end - 1)
        guard s <= e else { return (content, 1, lines.count) }
        return (lines[s...e].joined(separator: "\n"), s + 1, e + 1)
    }
}
