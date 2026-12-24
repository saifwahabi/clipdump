import Foundation

enum SkillSearchAction: ClipDumpAction {
    static let kind = "skill-search"
    static let aliases = ["skill-grep", "skill-find", "skill-chercher", "skill-rechercher", "competence-chercher"]
    static let group = "skills"
    static let isReadAction = true
    static let usage = "@@skill-search: <pattern>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        SkillStore.shared.reload(notify: false)
        let query = (ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest).trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            let msg = "empty skill search query"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }
        let regex = (try? NSRegularExpression(pattern: query, options: [.caseInsensitive]))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: query), options: [.caseInsensitive]))
        var blocks: [String] = []
        for s in SkillStore.shared.skills {
            let lines = s.rawContent.components(separatedBy: "\n")
            var hitLines: [String] = []
            for (idx, line) in lines.enumerated() {
                let ns = line as NSString
                if regex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                    hitLines.append("> L\(idx + 1): \(line)")
                }
            }
            if !hitLines.isEmpty {
                blocks.append("## \(s.relPath) (\(s.name))\n```markdown\n\(hitLines.prefix(12).joined(separator: "\n"))\n```")
            }
        }
        guard !blocks.isEmpty else {
            let msg = "no skills matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }
        let payload = """
        # SKILL SEARCH RESULTS: `\(query)` (\(blocks.count) skills)
        Source: dump-src

        \(blocks.joined(separator: "\n\n"))
        """
        logActionOk(badge: "SKILLS", target: query, detail: "\(blocks.count) skill(s) matched")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: query,
            detail: "\(blocks.count) skill(s) matched",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Search", before: query, after: clipSnippet(payload))]
        )
    }
}
