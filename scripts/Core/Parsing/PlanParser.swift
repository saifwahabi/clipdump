import Foundation

func parsePlanProseAndTasks(from body: String) -> (prose: String, goal: String, items: [(title: String, done: Bool)]) {
    let lines = body.components(separatedBy: "\n")
    var proseLines: [String] = []
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let checkRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓]?)\]\s*(.+)$"#)
    let prefixTaskRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]\s*)?(todo|task|done)\s*:\s*(.+)$"#, options: .caseInsensitive)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)

    var inCodeFence = false
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") {
            inCodeFence.toggle()
            proseLines.append(line)
            continue
        }
        if !inCodeFence {
            let ns = line as NSString
            if let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let mark = ns.substring(with: m.range(at: 1))
                let done = (mark.lowercased() == "x" || mark == "✓")
                var title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
                if !title.isEmpty {
                    items.append((title, done))
                    continue
                }
            } else if let pm = prefixTaskRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let kw = ns.substring(with: pm.range(at: 1)).lowercased()
                let done = (kw == "done")
                var title = ns.substring(with: pm.range(at: 2)).trimmingCharacters(in: .whitespaces)
                title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
                if !title.isEmpty {
                    items.append((title, done))
                    continue
                }
            }
            if items.isEmpty && !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                goalLines.append(trimmed)
            }
        }
        proseLines.append(line)
    }

    var cleanedProse: [String] = []
    for line in proseLines {
        let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
        if isBlank && (cleanedProse.isEmpty || cleanedProse.last?.trimmingCharacters(in: .whitespaces).isEmpty == true) {
            continue
        }
        cleanedProse.append(line)
    }
    while cleanedProse.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
        cleanedProse.removeLast()
    }

    return (cleanedProse.joined(separator: "\n"), goalLines.joined(separator: " "), items)
}

struct ParsedCheckboxLine {
    let lineIndex: Int
    let indentLevel: Int
    let hierarchicalId: String
    let prefix: String
    let done: Bool
    let title: String
    let estimatedMinutes: Int
    let note: String
    let group: String
    let headingLineIndex: Int?
}

func plan_indent_tabs(_ level: Int) -> String {
    let clamped = max(0, min(5, level))
    return String(repeating: "\t", count: clamped)
}

// ── Duration Tag Helpers ──
func parse_plan_duration_minutes(_ raw_token: String) -> Int? {
    let clean = raw_token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !clean.isEmpty else { return nil }
    if let rx = try? NSRegularExpression(pattern: #"^(?:(\d+)h)?(?:(\d+)m)?$"#),
       let match = rx.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
       (match.range(at: 1).location != NSNotFound || match.range(at: 2).location != NSNotFound) {
        let hours = match.range(at: 1).location != NSNotFound ? (Int((clean as NSString).substring(with: match.range(at: 1))) ?? 0) : 0
        let mins = match.range(at: 2).location != NSNotFound ? (Int((clean as NSString).substring(with: match.range(at: 2))) ?? 0) : 0
        let total = hours * 60 + mins
        return total > 0 ? total : nil
    }
    return nil
}

func format_plan_duration_label(_ total_minutes: Int) -> String {
    guard total_minutes > 0 else { return "" }
    let hours = total_minutes / 60
    let mins = total_minutes % 60
    if hours > 0 && mins > 0 { return "\(hours)h\(mins)m" }
    if hours > 0 { return "\(hours)h" }
    return "\(mins)m"
}

func extract_plan_duration_from_title(_ raw_title: String) -> (clean_title: String, estimated_minutes: Int) {
    let rx = try! NSRegularExpression(pattern: #"(?:^|\s)~((?:\d+h(?:\d+m)?|\d+m))(?=\s|$)"#, options: .caseInsensitive)
    let ns_title = raw_title as NSString
    guard let match = rx.firstMatch(in: raw_title, range: NSRange(location: 0, length: ns_title.length)),
          match.range(at: 1).location != NSNotFound,
          let parsed_mins = parse_plan_duration_minutes(ns_title.substring(with: match.range(at: 1))) else {
        return (raw_title.trimmingCharacters(in: .whitespaces), 0)
    }
    let stripped = rx.stringByReplacingMatches(in: raw_title, range: NSRange(location: 0, length: ns_title.length), withTemplate: "")
        .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return (stripped, parsed_mins)
}

func normalizePlanTaskPrefixes(in body: String) -> String {
    let lines = body.components(separatedBy: "\n")
    let prefixTaskRegex = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*+]\s*)?(todo|task|done)\s*:\s*(.+)$"#, options: .caseInsensitive)
    var out: [String] = []
    var fenceChar = ""
    var fenceLen = 0

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !fenceChar.isEmpty {
            out.append(line)
            let fCh = fenceChar.first!
            if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fCh }) {
                fenceChar = ""; fenceLen = 0
            }
            continue
        }
        let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
        if openChars.count >= 3 {
            fenceChar = String(openChars.first!); fenceLen = openChars.count
            out.append(line)
            continue
        }
        let ns = line as NSString
        if !trimmed.hasPrefix(">"), let m = prefixTaskRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let indent = ns.substring(with: m.range(at: 1))
            let kw = ns.substring(with: m.range(at: 2)).lowercased()
            let title = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            out.append("\(indent)- [\(kw == "done" ? "x" : " ")] \(title)")
        } else {
            out.append(line)
        }
    }
    return out.joined(separator: "\n")
}

func parsePlanCheckboxLines(from body: String) -> [ParsedCheckboxLine] {
    let lines = body.components(separatedBy: "\n")
    let checkRegex = try! NSRegularExpression(pattern: #"^(\s*(?:[-*+]|\d+[.)])\s*)\[([ xX✓]?)\]\s*(.+)$"#)
    let prefixTaskRegex = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*+]\s*)?(todo|task|done)\s*:\s*(.+)$"#, options: .caseInsensitive)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)
    let noteSuffixRegex = try! NSRegularExpression(pattern: #"\s+(?:-|—|·)\s+\*([^*]+)\*\s*$"#)
    let headingRegex = try! NSRegularExpression(pattern: #"^\s*(#{2,6})\s+(.+?)\s*$"#)

    var out: [ParsedCheckboxLine] = []
    var currentGroup = ""
    var currentHeadingIdx: Int? = nil
    var fenceChar = ""
    var fenceLen = 0
    var indentStack: [Int] = []
    var treeCounters: [Int] = []

    for (idx, line) in lines.enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !fenceChar.isEmpty {
            let fCh = fenceChar.first!
            if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fCh }) {
                fenceChar = ""
                fenceLen = 0
            }
            continue
        }
        let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
        if openChars.count >= 3 {
            fenceChar = String(openChars.first!)
            fenceLen = openChars.count
            continue
        }

        let ns = line as NSString
        if let hm = headingRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let hTitle = ns.substring(with: hm.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if !hTitle.isEmpty {
                currentGroup = hTitle
                currentHeadingIdx = idx
            }
            continue
        }

        var matchedPrefix: String? = nil
        var matchedDone = false
        var matchedRest = ""

        if let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            matchedPrefix = ns.substring(with: m.range(at: 1))
            let mark = ns.substring(with: m.range(at: 2))
            matchedDone = (mark.lowercased() == "x" || mark == "✓")
            matchedRest = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
        } else if !trimmed.hasPrefix(">"), let pm = prefixTaskRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            matchedPrefix = ns.substring(with: pm.range(at: 1)) + "- "
            let kw = ns.substring(with: pm.range(at: 2)).lowercased()
            matchedDone = (kw == "done")
            matchedRest = ns.substring(with: pm.range(at: 3)).trimmingCharacters(in: .whitespaces)
        }

        if let prefix = matchedPrefix {
            var rest = matchedRest
            var note = ""
            if let nm = noteSuffixRegex.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) {
                note = (rest as NSString).substring(with: nm.range(at: 1)).trimmingCharacters(in: .whitespaces)
                rest = (rest as NSString).substring(to: nm.range.location).trimmingCharacters(in: .whitespaces)
            }
            rest = idPrefixRegex.stringByReplacingMatches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length), withTemplate: "")
            if !rest.isEmpty {
                var visual_indent = 0
                for ch in line {
                    if ch == " " { visual_indent += 1 }
                    else if ch == "\t" { visual_indent += 4 }
                    else { break }
                }
                if indentStack.isEmpty {
                    indentStack = [visual_indent]
                } else if visual_indent > indentStack.last! {
                    indentStack.append(visual_indent)
                } else {
                    while indentStack.count > 1 && indentStack.last! > visual_indent {
                        indentStack.removeLast()
                    }
                    if visual_indent < indentStack.last! {
                        indentStack[indentStack.count - 1] = visual_indent
                    }
                }
                let indent_level = min(5, max(0, indentStack.count - 1))

                let clamped_depth = min(indent_level, treeCounters.count)
                if clamped_depth < treeCounters.count {
                    treeCounters = Array(treeCounters.prefix(clamped_depth + 1))
                    treeCounters[clamped_depth] += 1
                } else {
                    treeCounters.append(1)
                }
                let hier_id = treeCounters.map(String.init).joined(separator: ".")

                // Strip redundant exact hierarchical ID prefix if present (e.g. "- [ ] 1.1 Foo" or "- [ ] 1. Foo", never "1.1" when id is "1")
                let escaped_hid = NSRegularExpression.escapedPattern(for: hier_id)
                if let exact_hid_rx = try? NSRegularExpression(pattern: #"^`?"# + escaped_hid + #"`?(?:[\s:-]+|\.(?!\d)[\s:-]*|$)"#) {
                    let stripped_hid = exact_hid_rx.stringByReplacingMatches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length), withTemplate: "").trimmingCharacters(in: .whitespaces)
                    if !stripped_hid.isEmpty { rest = stripped_hid }
                }

                let duration_info = extract_plan_duration_from_title(rest)
                let final_title = duration_info.clean_title.isEmpty ? rest : duration_info.clean_title
                out.append(ParsedCheckboxLine(
                    lineIndex: idx,
                    indentLevel: indent_level,
                    hierarchicalId: hier_id,
                    prefix: prefix,
                    done: matchedDone,
                    title: final_title,
                    estimatedMinutes: duration_info.estimated_minutes,
                    note: note,
                    group: currentGroup,
                    headingLineIndex: currentHeadingIdx
                ))
            }
        }
    }
    return out
}

func parsePlanItems(from body: String) -> (goal: String, items: [(title: String, done: Bool)]) {
    let checkboxes = parsePlanCheckboxLines(from: body)
    if !checkboxes.isEmpty {
        let lines = body.components(separatedBy: "\n")
        var goalLines: [String] = []
        var fenceChar = ""
        var fenceLen = 0
        let firstTaskLine = checkboxes[0].lineIndex
        for i in 0..<min(firstTaskLine, lines.count) {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if !fenceChar.isEmpty {
                let fCh = fenceChar.first!
                if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fCh }) {
                    fenceChar = ""; fenceLen = 0
                }
                continue
            }
            let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
            if openChars.count >= 3 {
                fenceChar = String(openChars.first!); fenceLen = openChars.count; continue
            }
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") && !trimmed.hasPrefix(">") {
                goalLines.append(trimmed)
            }
        }
        return (goalLines.joined(separator: " "), checkboxes.map { ($0.title, $0.done) })
    }

    let lines = body.components(separatedBy: "\n")
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let bulletRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s+(.+)$"#)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)
    var fenceChar = ""
    var fenceLen = 0

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !fenceChar.isEmpty {
            let fCh = fenceChar.first!
            if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fCh }) {
                fenceChar = ""; fenceLen = 0
            }
            continue
        }
        let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
        if openChars.count >= 3 {
            fenceChar = String(openChars.first!); fenceLen = openChars.count; continue
        }
        if trimmed.isEmpty { continue }
        let ns = line as NSString
        if let m = bulletRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            var title = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
            if !title.isEmpty { items.append((title, false)) }
        } else if items.isEmpty && !trimmed.hasPrefix("#") {
            goalLines.append(trimmed)
        }
    }
    return (goalLines.joined(separator: " "), items)
}
