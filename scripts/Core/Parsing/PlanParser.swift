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
    let prefix: String
    let done: Bool
    let title: String
    let note: String
    let group: String
    let headingLineIndex: Int?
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
    let headingRegex = try! NSRegularExpression(pattern: #"^\s*(#{2,4})\s+(.+?)\s*$"#)

    var out: [ParsedCheckboxLine] = []
    var currentGroup = ""
    var currentHeadingIdx: Int? = nil
    var fenceChar = ""
    var fenceLen = 0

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
                out.append(ParsedCheckboxLine(
                    lineIndex: idx,
                    prefix: prefix,
                    done: matchedDone,
                    title: rest,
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
