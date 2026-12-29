import Foundation

// ── Docs v2: Heading-Indexed Markdown & Obsidian Engine ──
// Enables O(1) token-minimal reads (::outline, ::S2.1, ::S2.p1) and surgical
// edits (titles, subtitles, paragraphs, bullets, tables, callouts, frontmatter, TOC)
// without quoting verbatim context blocks in @@replace.

struct DocParagraph {
    let index: Int          // 1-based within section
    let startLine: Int
    let endLine: Int
    var text: String
}

struct DocBullet {
    let index: Int          // 1-based within section
    let lineIndex: Int
    let indentLevel: Int
    let marker: String      // "-", "*", "+", "1."
    let text: String
}

struct DocTable {
    let index: Int          // 1-based within section
    let headerLine: Int
    let sepLine: Int
    let rowLines: [Int]     // 0 or more data rows
    let headers: [String]
    let rows: [[String]]
}

struct DocCodeBlock {
    let index: Int          // 1-based within section
    let openLine: Int
    let closeLine: Int
    let lang: String
}

struct DocSection {
    let id: String          // "S0" (preamble), "S1", "S1.1", "S1.1.1", ...
    let level: Int          // 0 for preamble, 1..6 for ATX headings
    let title: String
    let headingLine: Int    // -1 for preamble
    let bodyStartLine: Int
    let ownEndLine: Int
    let subtreeEndLine: Int
    var paragraphs: [DocParagraph]
    var bullets: [DocBullet]
    var tables: [DocTable]
    var codeBlocks: [DocCodeBlock]
}

struct ParsedMarkdownDoc {
    let lines: [String]
    let frontmatterStart: Int?
    let frontmatterEnd: Int?
    let frontmatterPairs: [(key: String, value: String)]
    let sections: [DocSection]
}

enum MarkdownDocEngine {

    // MARK: - Resolution Helper

    static func resolveMarkdownFile(root: URL, rawTarget: String, createIfMissing: Bool = false) -> (url: URL, rel: String)? {
        let trimmed = rawTarget.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        guard !trimmed.isEmpty else { return nil }
        if let direct = resolveProjectFile(root: root, rawPath: trimmed) {
            if FileManager.default.fileExists(atPath: direct.resolved.path) || createIfMissing {
                return (direct.resolved, direct.rel)
            }
            if !trimmed.lowercased().hasSuffix(".md"),
               let withMd = resolveProjectFile(root: root, rawPath: trimmed + ".md"),
               FileManager.default.fileExists(atPath: withMd.resolved.path) {
                return (withMd.resolved, withMd.rel)
            }
        }
        let docsFolder = sanitizeDocsFolder(WorkspaceStore.shared.effectiveSettings(for: root).docsFolderName)
        let candidateRel = trimmed.hasPrefix("\(docsFolder)/") ? trimmed : "\(docsFolder)/\(trimmed)"
        let finalRel = candidateRel.lowercased().hasSuffix(".md") ? candidateRel : "\(candidateRel).md"
        if let underDocs = resolveProjectFile(root: root, rawPath: finalRel) {
            if FileManager.default.fileExists(atPath: underDocs.resolved.path) || createIfMissing {
                return (underDocs.resolved, underDocs.rel)
            }
        }
        if let fallback = resolveProjectFile(root: root, rawPath: trimmed) {
            return (fallback.resolved, fallback.rel)
        }
        return nil
    }

    // MARK: - Parser

    static func parse(_ raw: String) -> ParsedMarkdownDoc {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        // 1. Optional YAML frontmatter at line 0
        var fmStart: Int? = nil
        var fmEnd: Int? = nil
        var fmPairs: [(key: String, value: String)] = []
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            for i in 1..<lines.count where lines[i].trimmingCharacters(in: .whitespaces) == "---" {
                fmStart = 0
                fmEnd = i
                for k in 1..<i {
                    let line = lines[k]
                    if let colon = line.firstIndex(of: ":") {
                        let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                        let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                        if !key.isEmpty { fmPairs.append((key, val)) }
                    }
                }
                break
            }
        }

        let contentStart = fmEnd.map { $0 + 1 } ?? 0
        let headingRx = try! NSRegularExpression(pattern: #"^\s*(#{1,6})\s+(.+?)\s*#*$"#)
        let bulletRx = try! NSRegularExpression(pattern: #"^(\s*)(?:([-*+])|(\d+\.))\s+(.+)$"#)
        let tableSepRx = try! NSRegularExpression(pattern: #"^\s*\|?(?:\s*:?-{2,}:?\s*\|)+\s*(?:\s*:?-{2,}:?\s*\|?)?\s*$"#)
        let dividerRx = try! NSRegularExpression(pattern: #"^\s*(?:---+|\*\*\*+|___+)\s*$"#)

        // 2. Scan ATX headings outside fenced code blocks
        struct RawHeading {
            let lineIndex: Int
            let level: Int
            let title: String
        }
        var rawHeadings: [RawHeading] = []
        var fenceChar = ""
        var fenceLen = 0
        for idx in contentStart..<lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !fenceChar.isEmpty {
                let fc = fenceChar.first!
                if trimmed.count >= fenceLen && trimmed.allSatisfy({ $0 == fc }) {
                    fenceChar = ""; fenceLen = 0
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
            if let m = headingRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                let level = ns.substring(with: m.range(at: 1)).count
                let title = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                rawHeadings.append(RawHeading(lineIndex: idx, level: level, title: title))
            }
        }

        // Compute hierarchical IDs S1, S1.1, S1.1.1...
        var levelStack: [Int] = []
        var counters: [Int] = []
        var headingIDs: [String] = []
        for h in rawHeadings {
            if levelStack.isEmpty {
                levelStack = [h.level]
            } else if h.level > levelStack.last! {
                levelStack.append(h.level)
            } else {
                while levelStack.count > 1 && levelStack.last! > h.level {
                    levelStack.removeLast()
                }
                if h.level < levelStack.last! {
                    levelStack[levelStack.count - 1] = h.level
                }
            }
            let depth = max(0, levelStack.count - 1)
            let clamped = min(depth, counters.count)
            if clamped < counters.count {
                counters = Array(counters.prefix(clamped + 1))
                counters[clamped] += 1
            } else {
                counters.append(1)
            }
            headingIDs.append("S" + counters.map(String.init).joined(separator: "."))
        }

        func splitTableRow(_ line: String) -> [String] {
            var s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") { s.removeLast() }
            return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }

        func parseBodyElements(start: Int, end: Int) -> ([DocParagraph], [DocBullet], [DocTable], [DocCodeBlock]) {
            var paras: [DocParagraph] = []
            var bullets: [DocBullet] = []
            var tables: [DocTable] = []
            var codes: [DocCodeBlock] = []
            guard start <= end && start < lines.count else { return (paras, bullets, tables, codes) }

            var i = start
            var paraStart: Int? = nil
            var paraBuf: [String] = []

            func flushPara(atEndLine eLine: Int) {
                if let ps = paraStart, !paraBuf.isEmpty {
                    paras.append(DocParagraph(index: paras.count + 1, startLine: ps, endLine: eLine, text: paraBuf.joined(separator: "\n")))
                }
                paraStart = nil
                paraBuf.removeAll()
            }

            while i <= end && i < lines.count {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let ns = line as NSString

                // Fenced code block
                let openChars = trimmed.prefix { $0 == "`" || $0 == "~" }
                if openChars.count >= 3 {
                    flushPara(atEndLine: i - 1)
                    let fc = openChars.first!
                    let fl = openChars.count
                    let lang = String(trimmed.dropFirst(fl)).trimmingCharacters(in: .whitespaces)
                    let openIdx = i
                    i += 1
                    while i <= end && i < lines.count {
                        let t = lines[i].trimmingCharacters(in: .whitespaces)
                        if t.count >= fl && t.allSatisfy({ $0 == fc }) { break }
                        i += 1
                    }
                    let closeIdx = min(i, end)
                    codes.append(DocCodeBlock(index: codes.count + 1, openLine: openIdx, closeLine: closeIdx, lang: lang))
                    i += 1
                    continue
                }

                // Blank line
                if trimmed.isEmpty {
                    flushPara(atEndLine: i - 1)
                    i += 1
                    continue
                }

                // Divider or blockquote or HTML details
                if dividerRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil ||
                   trimmed.hasPrefix(">") ||
                   trimmed.lowercased().hasPrefix("<details") ||
                   trimmed.lowercased().hasPrefix("</details") ||
                   trimmed.lowercased().hasPrefix("<summary") {
                    flushPara(atEndLine: i - 1)
                    i += 1
                    continue
                }

                // Markdown table
                if line.contains("|"), i + 1 <= end,
                   tableSepRx.firstMatch(in: lines[i + 1], range: NSRange(location: 0, length: (lines[i + 1] as NSString).length)) != nil {
                    flushPara(atEndLine: i - 1)
                    let hdrLine = i
                    let sepLine = i + 1
                    let headers = splitTableRow(lines[i])
                    var rowLines: [Int] = []
                    var rows: [[String]] = []
                    i += 2
                    while i <= end && i < lines.count && lines[i].contains("|") && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                        rowLines.append(i)
                        rows.append(splitTableRow(lines[i]))
                        i += 1
                    }
                    tables.append(DocTable(index: tables.count + 1, headerLine: hdrLine, sepLine: sepLine, rowLines: rowLines, headers: headers, rows: rows))
                    continue
                }

                // Bullet / numbered list
                if let bm = bulletRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                    flushPara(atEndLine: i - 1)
                    let lead = ns.substring(with: bm.range(at: 1))
                    var spaces = 0
                    for ch in lead { spaces += (ch == "\t" ? 4 : 1) }
                    let marker = bm.range(at: 2).location != NSNotFound
                        ? ns.substring(with: bm.range(at: 2))
                        : ns.substring(with: bm.range(at: 3))
                    let bText = ns.substring(with: bm.range(at: 4)).trimmingCharacters(in: .whitespaces)
                    bullets.append(DocBullet(index: bullets.count + 1, lineIndex: i, indentLevel: min(5, spaces / 2), marker: marker, text: bText))
                    i += 1
                    continue
                }

                if paraStart == nil { paraStart = i }
                paraBuf.append(line)
                i += 1
            }
            flushPara(atEndLine: min(end, lines.count - 1))
            return (paras, bullets, tables, codes)
        }

        var sections: [DocSection] = []

        // Implicit preamble S0 if content exists before first heading
        let firstHeadingLine = rawHeadings.first?.lineIndex ?? lines.count
        if contentStart < firstHeadingLine {
            let hasPreContent = (contentStart..<firstHeadingLine).contains { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
            if hasPreContent || rawHeadings.isEmpty {
                let endL = max(contentStart, firstHeadingLine - 1)
                let (p, b, t, c) = parseBodyElements(start: contentStart, end: endL)
                sections.append(DocSection(
                    id: "S0",
                    level: 0,
                    title: "(Preamble)",
                    headingLine: -1,
                    bodyStartLine: contentStart,
                    ownEndLine: endL,
                    subtreeEndLine: endL,
                    paragraphs: p,
                    bullets: b,
                    tables: t,
                    codeBlocks: c
                ))
            }
        }

        for idx in rawHeadings.indices {
            let h = rawHeadings[idx]
            let bodyStart = h.lineIndex + 1
            let ownEnd = (idx + 1 < rawHeadings.count) ? (rawHeadings[idx + 1].lineIndex - 1) : (lines.count - 1)
            var subtreeEnd = lines.count - 1
            for j in (idx + 1)..<rawHeadings.count {
                if rawHeadings[j].level <= h.level {
                    subtreeEnd = rawHeadings[j].lineIndex - 1
                    break
                }
            }
            let (p, b, t, c) = parseBodyElements(start: bodyStart, end: ownEnd)
            sections.append(DocSection(
                id: headingIDs[idx],
                level: h.level,
                title: h.title,
                headingLine: h.lineIndex,
                bodyStartLine: bodyStart,
                ownEndLine: ownEnd,
                subtreeEndLine: subtreeEnd,
                paragraphs: p,
                bullets: b,
                tables: t,
                codeBlocks: c
            ))
        }

        return ParsedMarkdownDoc(
            lines: lines,
            frontmatterStart: fmStart,
            frontmatterEnd: fmEnd,
            frontmatterPairs: fmPairs,
            sections: sections
        )
    }

    // MARK: - Outline & Targeted Read

    static func buildOutline(content: String, rel: String) -> String {
        let doc = parse(content)
        var out: [String] = [
            "# DOC OUTLINE: \(rel) (\(doc.lines.count) lines)",
            "Source: dump-src",
            ""
        ]
        if !doc.frontmatterPairs.isEmpty {
            let keys = doc.frontmatterPairs.map { $0.key }.joined(separator: ", ")
            out.append("- **Frontmatter:** `\(keys)`")
        }
        if doc.sections.isEmpty {
            out.append("(empty Markdown document)")
        } else {
            for sec in doc.sections {
                let depth = sec.id == "S0" ? 0 : max(0, sec.id.components(separatedBy: ".").count - 1)
                let pad = String(repeating: "  ", count: depth)
                let hashes = sec.level > 0 ? String(repeating: "#", count: sec.level) + " " : ""
                let startL = sec.headingLine >= 0 ? (sec.headingLine + 1) : (sec.bodyStartLine + 1)
                let endL = max(startL, sec.subtreeEndLine + 1)
                var stats: [String] = []
                if !sec.paragraphs.isEmpty { stats.append("p1..\(sec.paragraphs.count)") }
                if !sec.bullets.isEmpty { stats.append("b1..\(sec.bullets.count)") }
                if !sec.tables.isEmpty {
                    let rowSummary = sec.tables.map { "t\($0.index)(\($0.rows.count)r)" }.joined(separator: ",")
                    stats.append(rowSummary)
                }
                if !sec.codeBlocks.isEmpty { stats.append("c1..\(sec.codeBlocks.count)") }
                let statStr = stats.isEmpty ? "" : " · `" + stats.joined(separator: " · ") + "`"
                out.append("\(pad)- `\(sec.id)` \(hashes)**\(sec.title)** *(L\(startL)-L\(endL))*\(statStr)")
            }
        }
        out.append("")
        out.append("> Read section/element with `## @@read: \(rel)::<S2|S2.1|S2.p1|Heading>` or edit directly with `## @@doc-ops: \(rel)` (`rename-title:`, `sub-title:`, `edit-para:`, `point:`, `table-set:`, `meta:`, `toc:`).")
        return out.joined(separator: "\n")
    }

    private static func resolveSection(_ doc: ParsedMarkdownDoc, query: String) -> DocSection? {
        let q = query.trimmingCharacters(in: CharacterSet(charactersIn: "`\"' \t"))
        guard !q.isEmpty else { return nil }
        let upper = q.uppercased()
        if let byId = doc.sections.first(where: { $0.id.uppercased() == upper }) {
            return byId
        }
        // Path query like "Phase 1 > Setup"
        let stripped = q.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        if stripped.contains(">") {
            let parts = stripped.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            if let lastPart = parts.last {
                var minLine = 0
                var matched: DocSection? = nil
                for part in parts {
                    if let hit = doc.sections.first(where: { $0.bodyStartLine >= minLine && $0.title.lowercased().contains(part) }) {
                        matched = hit
                        minLine = hit.bodyStartLine
                    } else {
                        matched = nil
                        break
                    }
                }
                if let m = matched { return m }
                return doc.sections.first(where: { $0.title.lowercased().contains(lastPart) })
            }
        }
        let low = stripped.lowercased()
        if let exact = doc.sections.first(where: { $0.title.lowercased() == low }) { return exact }
        return doc.sections.first(where: { $0.title.lowercased().contains(low) })
    }

    static func extractTarget(content: String, query: String) -> (ok: Bool, metaInfo: String, snippet: String) {
        let doc = parse(content)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check element suffix: S2.p1, S2.b2, S2.t1, S2.c1, or bare p1/b2/t1/c1
        if let rx = try? NSRegularExpression(pattern: #"^(?:(.+?)\.)?(p|b|t|c)(\d+)$"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: q, range: NSRange(location: 0, length: (q as NSString).length)) {
            let ns = q as NSString
            let secPart = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
            let elemKind = ns.substring(with: m.range(at: 2)).lowercased()
            let elemNum = Int(ns.substring(with: m.range(at: 3))) ?? 1

            let targetSec: DocSection? = secPart.isEmpty
                ? nil
                : resolveSection(doc, query: secPart)

            switch elemKind {
            case "p":
                let list = targetSec?.paragraphs ?? doc.sections.flatMap { $0.paragraphs }
                if elemNum >= 1 && elemNum <= list.count {
                    let p = list[elemNum - 1]
                    return (true, "paragraph `\(q)` (L\(p.startLine + 1)-L\(p.endLine + 1))", p.text)
                }
            case "b":
                let list = targetSec?.bullets ?? doc.sections.flatMap { $0.bullets }
                if elemNum >= 1 && elemNum <= list.count {
                    let b = list[elemNum - 1]
                    return (true, "bullet `\(q)` (L\(b.lineIndex + 1))", doc.lines[b.lineIndex])
                }
            case "t":
                let list = targetSec?.tables ?? doc.sections.flatMap { $0.tables }
                if elemNum >= 1 && elemNum <= list.count {
                    let t = list[elemNum - 1]
                    let endL = t.rowLines.last ?? t.sepLine
                    return (true, "table `\(q)` (L\(t.headerLine + 1)-L\(endL + 1))", doc.lines[t.headerLine...endL].joined(separator: "\n"))
                }
            case "c":
                let list = targetSec?.codeBlocks ?? doc.sections.flatMap { $0.codeBlocks }
                if elemNum >= 1 && elemNum <= list.count {
                    let c = list[elemNum - 1]
                    return (true, "code `\(q)` (L\(c.openLine + 1)-L\(c.closeLine + 1))", doc.lines[c.openLine...c.closeLine].joined(separator: "\n"))
                }
            default:
                break
            }
        }

        if let sec = resolveSection(doc, query: q) {
            let startL = sec.headingLine >= 0 ? sec.headingLine : sec.bodyStartLine
            let endL = max(startL, sec.subtreeEndLine)
            let slice = doc.lines[startL...min(endL, doc.lines.count - 1)].joined(separator: "\n")
            return (true, "section `\(sec.id)` \(sec.title) (L\(startL + 1)-L\(endL + 1))", slice)
        }
        return (false, "", "")
    }

    // MARK: - Helpers for Mutations

    private static func unescapeInline(_ text: String) -> String {
        return text.replacingOccurrences(of: "\\n", with: "\n")
    }

    private static func serializeFrontmatter(_ pairs: [(key: String, value: String)]) -> [String] {
        guard !pairs.isEmpty else { return [] }
        var out = ["---"]
        for (k, v) in pairs {
            out.append(v.isEmpty ? "\(k):" : "\(k): \(v)")
        }
        out.append("---")
        return out
    }

    private static func findLineToInsertInSection(_ lines: [String], sec: DocSection, atEnd: Bool) -> Int {
        if atEnd {
            var pos = min(sec.ownEndLine + 1, lines.count)
            while pos > sec.bodyStartLine && lines[pos - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                pos -= 1
            }
            return pos
        } else {
            return min(sec.bodyStartLine, lines.count)
        }
    }

    private static func resolveElementRef(_ doc: ParsedMarkdownDoc, rawRef: String, defaultKind: String) -> (sec: DocSection?, elemKind: String, index: Int?, substr: String) {
        let clean = rawRef.trimmingCharacters(in: .whitespaces)
        // Check `sec ~substr`
        if let tildeIdx = clean.firstIndex(of: "~") {
            let left = String(clean[..<tildeIdx]).trimmingCharacters(in: .whitespaces)
            let substr = String(clean[clean.index(after: tildeIdx)...]).trimmingCharacters(in: .whitespaces)
            let sec = left.isEmpty ? nil : resolveSection(doc, query: left)
            return (sec, defaultKind, nil, substr)
        }
        // Check `S2.p1`, `Setup.b2`, or bare `p1`, `b2`, `t1`, `c1`
        if let rx = try? NSRegularExpression(pattern: #"^(?:(.+?)\.)?(p|b|t|c)(\d+)$"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: clean, range: NSRange(location: 0, length: (clean as NSString).length)) {
            let ns = clean as NSString
            let secPart = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
            let k = ns.substring(with: m.range(at: 2)).lowercased()
            let num = Int(ns.substring(with: m.range(at: 3)))
            let sec = secPart.isEmpty ? nil : resolveSection(doc, query: secPart)
            return (sec, k, num, "")
        }
        // Check section only (e.g. `S2`)
        return (resolveSection(doc, query: clean), defaultKind, nil, "")
    }

    private static func applyTableSetRow(_ line: String, colIdx: Int, newValue: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        let hadLeading = s.hasPrefix("|")
        let hadTrailing = s.hasSuffix("|")
        if hadLeading { s.removeFirst() }
        if hadTrailing { s.removeLast() }
        var cells = s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        while cells.count <= colIdx { cells.append("") }
        cells[colIdx] = newValue
        return "| " + cells.joined(separator: " | ") + " |"
    }

    private static func parseHeadingSpec(_ raw: String, fallbackLevel: Int) -> (level: Int, title: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if let rx = try? NSRegularExpression(pattern: #"^(#{1,6})\s+(.+)$"#),
           let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) {
            let ns = trimmed as NSString
            return (ns.substring(with: m.range(at: 1)).count, ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces))
        }
        return (max(1, min(6, fallbackLevel)), trimmed)
    }

    private static func buildTocBlock(_ doc: ParsedMarkdownDoc) -> [String] {
        var toc = ["## Table of Contents", ""]
        let allHeadings = doc.sections.filter { $0.level >= 1 && $0.title.lowercased() != "table of contents" }
        let h1Count = allHeadings.filter { $0.level == 1 }.count
        let headings = (h1Count == 1 && allHeadings.count > 1)
            ? allHeadings.filter { $0.level >= 2 }
            : allHeadings
        guard !headings.isEmpty else { return [] }
        let minLevel = headings.map { $0.level }.min() ?? 1
        for sec in headings {
            let indent = String(repeating: "\t", count: max(0, sec.level - minLevel))
            let anchor = sec.title.lowercased()
                .replacingOccurrences(of: #"[^\p{L}\p{N}\s-]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
            toc.append("\(indent)- [\(sec.title)](#\(anchor))")
        }
        return toc
    }

    // MARK: - Batch Operations Engine (@@doc-ops)

    static func applyOps(existingContent: String, body: String) -> (ok: Bool, updatedContent: String, summary: String, logLines: [String], error: String) {
        let rawLines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var ops: [String] = []
        var i = 0
        while i < rawLines.count {
            let raw = rawLines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                i += 1
                continue
            }
            // Heredoc block support: `verb: ... <<END`
            if let hdRange = trimmed.range(of: #"<<([A-Za-z0-9_-]+)\s*$"#, options: .regularExpression) {
                let marker = String(trimmed[hdRange]).replacingOccurrences(of: "<<", with: "").trimmingCharacters(in: .whitespaces)
                let headerPart = String(trimmed[..<hdRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                var blockLines: [String] = []
                i += 1
                while i < rawLines.count && rawLines[i].trimmingCharacters(in: .whitespaces) != marker {
                    blockLines.append(rawLines[i])
                    i += 1
                }
                ops.append(headerPart + blockLines.joined(separator: "\n"))
                i += 1
                continue
            }
            ops.append(trimmed)
            i += 1
        }

        guard !ops.isEmpty else {
            return (false, existingContent, "", [], "doc-ops requires at least one operation line")
        }

        var lines = existingContent.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.count == 1 && lines[0].isEmpty { lines = [] }
        var logLines: [String] = []
        var errs: [String] = []
        var applied = 0

        for op in ops {
            let doc = parse(lines.joined(separator: "\n"))
            let lowOp = op.lowercased()

            if lowOp == "toc" || lowOp == "toc:" {
                let tocLines = buildTocBlock(doc)
                guard !tocLines.isEmpty else { errs.append("no headings for TOC"); continue }
                if let existingToc = doc.sections.first(where: { $0.title.lowercased() == "table of contents" && $0.headingLine >= 0 }) {
                    let endL = max(existingToc.headingLine, existingToc.ownEndLine)
                    lines.replaceSubrange(existingToc.headingLine...endL, with: tocLines)
                } else {
                    var insertAt = doc.frontmatterEnd.map { $0 + 1 } ?? 0
                    if let h1 = doc.sections.first(where: { $0.level == 1 && $0.headingLine >= 0 }) {
                        insertAt = min(h1.ownEndLine + 1, lines.count)
                        while insertAt > h1.bodyStartLine && lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                            insertAt -= 1
                        }
                    } else {
                        while insertAt < lines.count && lines[insertAt].trimmingCharacters(in: .whitespaces).isEmpty { insertAt += 1 }
                    }
                    var block = [""] + tocLines + [""]
                    if insertAt == 0 && !lines.isEmpty { block.removeFirst() }
                    lines.insert(contentsOf: block, at: min(insertAt, lines.count))
                }
                logLines.append("toc refreshed")
                applied += 1
                continue
            }

            guard let colon = op.firstIndex(of: ":") else {
                errs.append("expected `verb: args` on '\(op)'")
                continue
            }
            let verb = String(op[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let arg = String(op[op.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

            switch verb {
            // ── Headings / Titles ──
            case "add-title", "add-section":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count >= 2, let sec = resolveSection(doc, query: parts[0]) {
                    let h = parseHeadingSpec(parts[1], fallbackLevel: max(1, sec.level + 1))
                    let headingStr = String(repeating: "#", count: h.level) + " \(h.title)"
                    let pos = min(sec.subtreeEndLine + 1, lines.count)
                    lines.insert(contentsOf: ["", headingStr], at: pos)
                    logLines.append("+ \(headingStr)")
                    applied += 1
                } else {
                    let h = parseHeadingSpec(parts.first ?? arg, fallbackLevel: 2)
                    let headingStr = String(repeating: "#", count: h.level) + " \(h.title)"
                    if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
                    lines.append(headingStr)
                    logLines.append("+ \(headingStr)")
                    applied += 1
                }

            case "sub-title", "subtitle":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]) else {
                    errs.append("\(verb) needs `<section> | <Title>`"); continue
                }
                let h = parseHeadingSpec(parts[1], fallbackLevel: max(2, sec.level + 1))
                let headingStr = String(repeating: "#", count: h.level) + " \(h.title)"
                let pos = min(sec.subtreeEndLine + 1, lines.count)
                lines.insert(contentsOf: ["", headingStr], at: pos)
                logLines.append("↳ \(headingStr) under \(sec.id)")
                applied += 1

            case "after-title", "before-title":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]), sec.headingLine >= 0 else {
                    errs.append("\(verb) needs `<section> | <Title>`"); continue
                }
                let h = parseHeadingSpec(parts[1], fallbackLevel: sec.level)
                let headingStr = String(repeating: "#", count: h.level) + " \(h.title)"
                if verb == "before-title" {
                    lines.insert(contentsOf: [headingStr, ""], at: sec.headingLine)
                } else {
                    let pos = min(sec.subtreeEndLine + 1, lines.count)
                    lines.insert(contentsOf: ["", headingStr], at: pos)
                }
                logLines.append("\(verb) \(sec.id): \(headingStr)")
                applied += 1

            case "rename-title", "rename", "title":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]), sec.headingLine >= 0 else {
                    errs.append("\(verb) needs `<section> | <New Title>`"); continue
                }
                let newTitle = parts[1].replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                lines[sec.headingLine] = String(repeating: "#", count: sec.level) + " \(newTitle)"
                logLines.append("rename \(sec.id) -> \(newTitle)")
                applied += 1

            case "level":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]), sec.headingLine >= 0 else {
                    errs.append("level needs `<section> | <###|1..6|+1|-1>`"); continue
                }
                let rawLvl = parts[1]
                let delta: Int?
                let absLevel: Int?
                if rawLvl == "+1" || rawLvl == "+" { delta = 1; absLevel = nil }
                else if rawLvl == "-1" || rawLvl == "-" { delta = -1; absLevel = nil }
                else if rawLvl.allSatisfy({ $0 == "#" }) { delta = nil; absLevel = min(6, max(1, rawLvl.count)) }
                else if let n = Int(rawLvl) { delta = nil; absLevel = min(6, max(1, n)) }
                else { errs.append("invalid heading level '\(rawLvl)'"); continue }

                let targetSecs = doc.sections.filter { $0.headingLine >= sec.headingLine && $0.headingLine <= sec.subtreeEndLine }
                if let d = delta {
                    for s in targetSecs {
                        let nl = min(6, max(1, s.level + d))
                        lines[s.headingLine] = String(repeating: "#", count: nl) + " \(s.title)"
                    }
                } else if let al = absLevel {
                    let diff = al - sec.level
                    for s in targetSecs {
                        let nl = min(6, max(1, s.level + diff))
                        lines[s.headingLine] = String(repeating: "#", count: nl) + " \(s.title)"
                    }
                }
                logLines.append("level \(sec.id) -> \(rawLvl)")
                applied += 1

            case "move-section":
                let arrowParts = arg.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
                guard arrowParts.count == 2, let src = resolveSection(doc, query: arrowParts[0]), src.headingLine >= 0 else {
                    errs.append("move-section needs `<section> -> <target_section|#top|#end>`"); continue
                }
                let srcRange = src.headingLine...min(src.subtreeEndLine, lines.count - 1)
                let slice = Array(lines[srcRange])
                let dstRaw = arrowParts[1].lowercased()
                if dstRaw == "#end" || dstRaw == "end" {
                    lines.removeSubrange(srcRange)
                    if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
                    lines.append(contentsOf: slice)
                } else if dstRaw == "#top" || dstRaw == "top" {
                    lines.removeSubrange(srcRange)
                    let topPos = doc.frontmatterEnd.map { $0 + 1 } ?? 0
                    lines.insert(contentsOf: slice + [""], at: min(topPos, lines.count))
                } else if let dst = resolveSection(doc, query: arrowParts[1]), !(srcRange.contains(dst.headingLine)) {
                    let rawInsert = min(dst.subtreeEndLine + 1, lines.count)
                    let removedBefore = srcRange.filter { $0 < rawInsert }.count
                    lines.removeSubrange(srcRange)
                    let adjPos = max(0, min(lines.count, rawInsert - removedBefore))
                    lines.insert(contentsOf: [""] + slice, at: adjPos)
                } else {
                    errs.append("invalid move-section destination '\(arrowParts[1])'"); continue
                }
                logLines.append("moved \(src.id) -> \(arrowParts[1])")
                applied += 1

            case "remove-section", "del-section":
                guard let sec = resolveSection(doc, query: arg), sec.headingLine >= 0 else {
                    errs.append("section not found: '\(arg)'"); continue
                }
                let endL = min(sec.subtreeEndLine, lines.count - 1)
                lines.removeSubrange(sec.headingLine...endL)
                logLines.append("removed \(sec.id)")
                applied += 1

            case "set-section":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]) else {
                    errs.append("set-section needs `<section> | <body>`"); continue
                }
                let bodyText = unescapeInline(parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces))
                let newBodyLines = bodyText.isEmpty ? [] : bodyText.components(separatedBy: "\n")
                let replaceStart = sec.bodyStartLine
                let replaceEnd = sec.ownEndLine
                if replaceStart <= replaceEnd && replaceStart < lines.count {
                    lines.replaceSubrange(replaceStart...min(replaceEnd, lines.count - 1), with: newBodyLines)
                } else {
                    lines.insert(contentsOf: newBodyLines, at: min(replaceStart, lines.count))
                }
                logLines.append("set-section \(sec.id)")
                applied += 1

            // ── Paragraphs ──
            case "para", "p", "add-para":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<section|#end> | <text>`"); continue }
                let targetRaw = parts[0].trimmingCharacters(in: .whitespaces)
                let text = unescapeInline(parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces))
                let newLines = text.components(separatedBy: "\n")
                if targetRaw.lowercased() == "#end" || targetRaw.lowercased() == "end" || doc.sections.isEmpty {
                    if !lines.isEmpty && !lines.last!.trimmingCharacters(in: .whitespaces).isEmpty { lines.append("") }
                    lines.append(contentsOf: newLines)
                } else if let sec = resolveSection(doc, query: targetRaw) {
                    let pos = findLineToInsertInSection(lines, sec: sec, atEnd: true)
                    var toInsert = newLines
                    if pos > sec.bodyStartLine && !lines[pos - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                        toInsert.insert("", at: 0)
                    }
                    lines.insert(contentsOf: toInsert, at: pos)
                } else {
                    errs.append("section not found: '\(targetRaw)'"); continue
                }
                logLines.append("+para in \(targetRaw)")
                applied += 1

            case "edit-para", "set-para":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<S2.p1|p1|sec ~substr> | <new text>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "p")
                let pool = refInfo.sec?.paragraphs ?? doc.sections.flatMap { $0.paragraphs }
                let targetPara: DocParagraph?
                if let idx = refInfo.index, idx >= 1 && idx <= pool.count {
                    targetPara = pool[idx - 1]
                } else if !refInfo.substr.isEmpty {
                    targetPara = pool.first { $0.text.lowercased().contains(refInfo.substr.lowercased()) }
                } else {
                    targetPara = nil
                }
                guard let p = targetPara else { errs.append("paragraph not matched: '\(parts[0])'"); continue }
                let newText = unescapeInline(parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces))
                lines.replaceSubrange(p.startLine...p.endLine, with: newText.components(separatedBy: "\n"))
                logLines.append("edited para \(parts[0])")
                applied += 1

            case "remove-para", "del-para":
                let refInfo = resolveElementRef(doc, rawRef: arg, defaultKind: "p")
                let pool = refInfo.sec?.paragraphs ?? doc.sections.flatMap { $0.paragraphs }
                let targetPara: DocParagraph?
                if let idx = refInfo.index, idx >= 1 && idx <= pool.count {
                    targetPara = pool[idx - 1]
                } else if !refInfo.substr.isEmpty {
                    targetPara = pool.first { $0.text.lowercased().contains(refInfo.substr.lowercased()) }
                } else {
                    targetPara = nil
                }
                guard let p = targetPara else { errs.append("paragraph not matched: '\(arg)'"); continue }
                lines.removeSubrange(p.startLine...p.endLine)
                logLines.append("removed para \(arg)")
                applied += 1

            // ── Bullet Points & Numbered Lists ──
            case "point", "bullet", "add-point", "numbered":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<section|#end> | <text>`"); continue }
                let targetRaw = parts[0].trimmingCharacters(in: .whitespaces)
                let itemText = parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces)
                if targetRaw.lowercased() == "#end" || targetRaw.lowercased() == "end" || doc.sections.isEmpty {
                    let prefix = (verb == "numbered") ? "1. " : "- "
                    lines.append("\(prefix)\(itemText)")
                } else if let sec = resolveSection(doc, query: targetRaw) {
                    let pos: Int
                    if let lastBullet = sec.bullets.last {
                        pos = lastBullet.lineIndex + 1
                    } else {
                        pos = findLineToInsertInSection(lines, sec: sec, atEnd: true)
                    }
                    let prefix: String
                    if verb == "numbered" {
                        let nextNum = sec.bullets.filter { $0.marker.hasSuffix(".") }.count + 1
                        prefix = "\(nextNum). "
                    } else {
                        prefix = "- "
                    }
                    lines.insert("\(prefix)\(itemText)", at: min(pos, lines.count))
                } else {
                    errs.append("section not found: '\(targetRaw)'"); continue
                }
                logLines.append("+ \(verb) in \(targetRaw)")
                applied += 1

            case "sub-point", "sub-bullet":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<S2.b1|b1|sec ~substr> | <text>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "b")
                let pool = refInfo.sec?.bullets ?? doc.sections.flatMap { $0.bullets }
                let parentIdx: Int?
                if let idx = refInfo.index, idx >= 1 && idx <= pool.count { parentIdx = idx - 1 }
                else if !refInfo.substr.isEmpty { parentIdx = pool.firstIndex { $0.text.lowercased().contains(refInfo.substr.lowercased()) } }
                else { parentIdx = nil }
                guard let pIdx = parentIdx else { errs.append("parent bullet not matched: '\(parts[0])'"); continue }
                let parentB = pool[pIdx]
                var insertAfter = parentB.lineIndex
                var j = pIdx + 1
                while j < pool.count && pool[j].indentLevel > parentB.indentLevel {
                    insertAfter = pool[j].lineIndex
                    j += 1
                }
                let tabs = String(repeating: "\t", count: min(5, parentB.indentLevel + 1))
                let text = parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces)
                lines.insert("\(tabs)- \(text)", at: insertAfter + 1)
                logLines.append("↳ sub-point under \(parts[0])")
                applied += 1

            case "edit-point", "edit-bullet":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<S2.b1|b1|sec ~substr> | <new text>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "b")
                let pool = refInfo.sec?.bullets ?? doc.sections.flatMap { $0.bullets }
                let targetB: DocBullet?
                if let idx = refInfo.index, idx >= 1 && idx <= pool.count { targetB = pool[idx - 1] }
                else if !refInfo.substr.isEmpty { targetB = pool.first { $0.text.lowercased().contains(refInfo.substr.lowercased()) } }
                else { targetB = nil }
                guard let b = targetB else { errs.append("bullet not matched: '\(parts[0])'"); continue }
                let newText = parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces)
                let orig = lines[b.lineIndex]
                let leading = String(orig.prefix(while: { $0 == " " || $0 == "\t" }))
                lines[b.lineIndex] = "\(leading)\(b.marker) \(newText)"
                logLines.append("edited point \(parts[0])")
                applied += 1

            case "remove-point", "del-point":
                let refInfo = resolveElementRef(doc, rawRef: arg, defaultKind: "b")
                let pool = refInfo.sec?.bullets ?? doc.sections.flatMap { $0.bullets }
                let targetB: DocBullet?
                if let idx = refInfo.index, idx >= 1 && idx <= pool.count { targetB = pool[idx - 1] }
                else if !refInfo.substr.isEmpty { targetB = pool.first { $0.text.lowercased().contains(refInfo.substr.lowercased()) } }
                else { targetB = nil }
                guard let b = targetB else { errs.append("bullet not matched: '\(arg)'"); continue }
                lines.remove(at: b.lineIndex)
                logLines.append("removed point \(arg)")
                applied += 1

            // ── Prose, Callouts, Links & Code ──
            case "append", "prepend":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 2 else { errs.append("\(verb) needs `<section> | <text>`"); continue }
                let targetRaw = parts[0].trimmingCharacters(in: .whitespaces)
                let text = unescapeInline(parts.dropFirst().joined(separator: "|").trimmingCharacters(in: .whitespaces))
                let newLines = text.components(separatedBy: "\n")
                if targetRaw.lowercased() == "#end" && verb == "append" {
                    lines.append(contentsOf: newLines)
                } else if targetRaw.lowercased() == "#top" && verb == "prepend" {
                    let topPos = doc.frontmatterEnd.map { $0 + 1 } ?? 0
                    lines.insert(contentsOf: newLines, at: min(topPos, lines.count))
                } else if let sec = resolveSection(doc, query: targetRaw) {
                    let pos = findLineToInsertInSection(lines, sec: sec, atEnd: (verb == "append"))
                    lines.insert(contentsOf: newLines, at: pos)
                } else {
                    errs.append("section not found: '\(targetRaw)'"); continue
                }
                logLines.append("\(verb) in \(targetRaw)")
                applied += 1

            case "callout":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 3, let sec = resolveSection(doc, query: parts[0]) else {
                    errs.append("callout needs `<section> | <NOTE|TIP|WARNING|IMPORTANT|IDEA> | <text>`"); continue
                }
                let kind = parts[1].uppercased()
                let msgLines = unescapeInline(parts.dropFirst(2).joined(separator: " | ")).components(separatedBy: "\n")
                var block = ["> [!\(kind)]"] + msgLines.map { "> \($0)" }
                let pos = findLineToInsertInSection(lines, sec: sec, atEnd: true)
                if pos > sec.bodyStartLine && !lines[pos - 1].trimmingCharacters(in: .whitespaces).isEmpty { block.insert("", at: 0) }
                lines.insert(contentsOf: block, at: pos)
                logLines.append("+callout [!\(kind)] in \(sec.id)")
                applied += 1

            case "link":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, let sec = resolveSection(doc, query: parts[0]) else {
                    errs.append("link needs `<section> | <[[Note]]|text>`"); continue
                }
                let rawLink = parts.dropFirst().joined(separator: " | ")
                let linkStr = rawLink.contains("[[") || rawLink.contains("](") ? rawLink : "[[\(rawLink)]]"
                let pos = findLineToInsertInSection(lines, sec: sec, atEnd: true)
                lines.insert("- \(linkStr)", at: pos)
                logLines.append("+link in \(sec.id)")
                applied += 1

            case "code":
                let parts = arg.components(separatedBy: "|")
                guard parts.count >= 3 else { errs.append("code needs `<section|S2.c1> | <lang> | <code>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "c")
                let lang = parts[1].trimmingCharacters(in: .whitespaces)
                let codeBody = unescapeInline(parts.dropFirst(2).joined(separator: "|").trimmingCharacters(in: .whitespaces))
                let block = ["```\(lang)"] + codeBody.components(separatedBy: "\n") + ["```"]
                if let idx = refInfo.index {
                    let pool = refInfo.sec?.codeBlocks ?? doc.sections.flatMap { $0.codeBlocks }
                    guard idx >= 1 && idx <= pool.count else { errs.append("code block \(parts[0]) not found"); continue }
                    let c = pool[idx - 1]
                    lines.replaceSubrange(c.openLine...c.closeLine, with: block)
                } else if let sec = refInfo.sec {
                    let pos = findLineToInsertInSection(lines, sec: sec, atEnd: true)
                    var ins = block
                    if pos > sec.bodyStartLine && !lines[pos - 1].trimmingCharacters(in: .whitespaces).isEmpty { ins.insert("", at: 0) }
                    lines.insert(contentsOf: ins, at: pos)
                } else {
                    errs.append("section not found: '\(parts[0])'"); continue
                }
                logLines.append("code in \(parts[0])")
                applied += 1

            // ── Tables ──
            case "table-add":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2 else { errs.append("table-add needs `<section|t1> | <col1> | <col2>...`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "t")
                let pool = refInfo.sec?.tables ?? doc.sections.flatMap { $0.tables }
                let tIdx = (refInfo.index ?? 1) - 1
                guard tIdx >= 0 && tIdx < pool.count else { errs.append("no table found in '\(parts[0])'"); continue }
                let t = pool[tIdx]
                var cells = Array(parts.dropFirst())
                while cells.count < t.headers.count { cells.append("") }
                let newRow = "| " + cells.joined(separator: " | ") + " |"
                let insertPos = (t.rowLines.last ?? t.sepLine) + 1
                lines.insert(newRow, at: insertPos)
                logLines.append("+row to table \(parts[0])")
                applied += 1

            case "table-set":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 4 else { errs.append("table-set needs `<section|t1> | <row_num|match> | <col_name|idx> | <val>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "t")
                let pool = refInfo.sec?.tables ?? doc.sections.flatMap { $0.tables }
                let tIdx = (refInfo.index ?? 1) - 1
                guard tIdx >= 0 && tIdx < pool.count else { errs.append("no table found in '\(parts[0])'"); continue }
                let t = pool[tIdx]

                let rowMatch = parts[1]
                let rowOffset: Int?
                if let rNum = Int(rowMatch), rNum >= 1 && rNum <= t.rows.count {
                    rowOffset = rNum - 1
                } else {
                    rowOffset = t.rows.firstIndex { $0.joined(separator: " ").lowercased().contains(rowMatch.lowercased()) }
                }
                guard let rOff = rowOffset else { errs.append("table row not matched: '\(rowMatch)'"); continue }

                let colMatch = parts[2]
                let colOffset: Int?
                if let cNum = Int(colMatch), cNum >= 1 {
                    colOffset = cNum - 1
                } else {
                    colOffset = t.headers.firstIndex { $0.lowercased().contains(colMatch.lowercased()) }
                }
                guard let cOff = colOffset else { errs.append("table column not matched: '\(colMatch)'"); continue }

                let newVal = parts.dropFirst(3).joined(separator: " | ")
                let lineIdx = t.rowLines[rOff]
                lines[lineIdx] = applyTableSetRow(lines[lineIdx], colIdx: cOff, newValue: newVal)
                logLines.append("table-set R\(rOff + 1)C\(cOff + 1)")
                applied += 1

            case "table-del":
                let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2 else { errs.append("table-del needs `<section|t1> | <row_num|match>`"); continue }
                let refInfo = resolveElementRef(doc, rawRef: parts[0], defaultKind: "t")
                let pool = refInfo.sec?.tables ?? doc.sections.flatMap { $0.tables }
                let tIdx = (refInfo.index ?? 1) - 1
                guard tIdx >= 0 && tIdx < pool.count else { errs.append("no table found in '\(parts[0])'"); continue }
                let t = pool[tIdx]
                let rowMatch = parts[1]
                let rowOffset: Int?
                if let rNum = Int(rowMatch), rNum >= 1 && rNum <= t.rows.count {
                    rowOffset = rNum - 1
                } else {
                    rowOffset = t.rows.firstIndex { $0.joined(separator: " ").lowercased().contains(rowMatch.lowercased()) }
                }
                guard let rOff = rowOffset else { errs.append("table row not matched: '\(rowMatch)'"); continue }
                lines.remove(at: t.rowLines[rOff])
                logLines.append("table-del R\(rOff + 1)")
                applied += 1

            // ── YAML Frontmatter ──
            case "meta", "fm":
                let sepChar: Character = arg.contains("=") ? "=" : ":"
                guard let sepIdx = arg.firstIndex(of: sepChar) else {
                    errs.append("meta needs `<key>=<value>`"); continue
                }
                let k = String(arg[..<sepIdx]).trimmingCharacters(in: .whitespaces)
                let v = String(arg[arg.index(after: sepIdx)...]).trimmingCharacters(in: .whitespaces)
                var pairs = doc.frontmatterPairs
                if let existingIdx = pairs.firstIndex(where: { $0.key.lowercased() == k.lowercased() }) {
                    pairs[existingIdx] = (pairs[existingIdx].key, v)
                } else {
                    pairs.append((k, v))
                }
                let fmLines = serializeFrontmatter(pairs)
                if let fs = doc.frontmatterStart, let fe = doc.frontmatterEnd {
                    lines.replaceSubrange(fs...fe, with: fmLines)
                } else {
                    lines.insert(contentsOf: fmLines + [""], at: 0)
                }
                logLines.append("meta \(k)=\(v)")
                applied += 1

            case "meta-del":
                let k = arg.trimmingCharacters(in: .whitespaces).lowercased()
                var pairs = doc.frontmatterPairs
                let beforeCount = pairs.count
                pairs.removeAll { $0.key.lowercased() == k }
                guard pairs.count != beforeCount else { errs.append("meta key not found: '\(arg)'"); continue }
                if let fs = doc.frontmatterStart, let fe = doc.frontmatterEnd {
                    if pairs.isEmpty {
                        lines.removeSubrange(fs...fe)
                    } else {
                        lines.replaceSubrange(fs...fe, with: serializeFrontmatter(pairs))
                    }
                }
                logLines.append("meta-del \(k)")
                applied += 1

            case "tags-add", "tags-del":
                let incoming = arg.components(separatedBy: CharacterSet(charactersIn: ", "))
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# \t")) }
                    .filter { !$0.isEmpty }
                guard !incoming.isEmpty else { errs.append("\(verb) needs one or more tags"); continue }
                var pairs = doc.frontmatterPairs
                var currentTags: [String] = []
                if let idx = pairs.firstIndex(where: { $0.key.lowercased() == "tags" }) {
                    let rawVal = pairs[idx].value.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                    currentTags = rawVal.components(separatedBy: ",")
                        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# \"'")) }
                        .filter { !$0.isEmpty }
                }
                if verb == "tags-add" {
                    for t in incoming where !currentTags.contains(where: { $0.lowercased() == t.lowercased() }) {
                        currentTags.append(t)
                    }
                } else {
                    let dropSet = Set(incoming.map { $0.lowercased() })
                    currentTags.removeAll { dropSet.contains($0.lowercased()) }
                }
                let tagVal = "[\(currentTags.joined(separator: ", "))]"
                if let idx = pairs.firstIndex(where: { $0.key.lowercased() == "tags" }) {
                    pairs[idx] = ("tags", tagVal)
                } else {
                    pairs.append(("tags", tagVal))
                }
                let fmLines = serializeFrontmatter(pairs)
                if let fs = doc.frontmatterStart, let fe = doc.frontmatterEnd {
                    lines.replaceSubrange(fs...fe, with: fmLines)
                } else {
                    lines.insert(contentsOf: fmLines + [""], at: 0)
                }
                logLines.append("\(verb) \(incoming.joined(separator: ","))")
                applied += 1

            default:
                errs.append("unknown doc-ops verb '\(verb)'")
            }
        }

        if applied == 0 && !errs.isEmpty {
            return (false, existingContent, "", [], errs.joined(separator: "; "))
        }

        var finalText = lines.joined(separator: "\n")
        if !finalText.hasSuffix("\n") { finalText += "\n" }
        let errNote = errs.isEmpty ? "" : " · \(errs.count) skipped"
        let summary = "\(applied) doc op(s)\(errNote)"
        return (true, finalText, summary, logLines + errs.map { "ERR: \($0)" }, "")
    }
}
