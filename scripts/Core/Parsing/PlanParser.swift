import Foundation

func parsePlanProseAndTasks(from body: String) -> (prose: String, goal: String, items: [(title: String, done: Bool)]) {
    let lines = body.components(separatedBy: "\n")
    var proseLines: [String] = []
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let checkRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓])\]\s*(.+)$"#)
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

func parsePlanItems(from body: String) -> (goal: String, items: [(title: String, done: Bool)]) {
    let lines = body.components(separatedBy: "\n")
    var goalLines: [String] = []
    var items: [(String, Bool)] = []
    let checkRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s*\[([ xX✓])\]\s*(.+)$"#)
    let bulletRegex = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])\s+(.+)$"#)
    let idPrefixRegex = try! NSRegularExpression(pattern: #"^`?(?:T\d+|#\d+)`?[\s:.-]+"#, options: .caseInsensitive)

    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        let ns = line as NSString
        if let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            let mark = ns.substring(with: m.range(at: 1))
            let done = (mark.lowercased() == "x" || mark == "✓")
            var title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
            if !title.isEmpty { items.append((title, done)) }
        } else if let m = bulletRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            var title = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            title = idPrefixRegex.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: (title as NSString).length), withTemplate: "")
            if !title.isEmpty { items.append((title, false)) }
        } else if items.isEmpty && !trimmed.hasPrefix("#") {
            goalLines.append(trimmed)
        }
    }
    return (goalLines.joined(separator: " "), items)
}
