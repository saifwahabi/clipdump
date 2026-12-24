import Foundation

enum SkillReadAction: ClipDumpAction {
    static let kind = "skill-read"
    static let aliases = ["skill-fetch", "skill-view", "skill-lire", "skill-voir", "competence-lire", "read-skill"]
    static let group = "skills"
    static let isReadAction = true
    static let usage = "@@skill-read: <folder>/<file>.md"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        SkillStore.shared.reload(notify: false)
        let query = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let matches = SkillStore.shared.matchingSkills(for: query)
        guard !matches.isEmpty else {
            let msg = "no skill matched '\(query)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: query, detail: msg)
        }

        let payload: String
        if matches.count == 1, let s = matches.first {
            payload = """
            # SKILL: \(s.relPath) (\(s.name))
            Source: dump-src

            ```markdown
            \(s.rawContent.trimmingCharacters(in: .newlines))
            ```
            """
        } else {
            var chunks: [String] = ["# SKILLS DUMP (\(matches.count) skills)", "Source: dump-src", ""]
            for s in matches {
                chunks.append("======================================================================")
                chunks.append("SKILL: \(s.relPath) (\(s.name))")
                chunks.append("======================================================================")
                chunks.append(s.rawContent.trimmingCharacters(in: .newlines))
                chunks.append("")
            }
            payload = chunks.joined(separator: "\n")
        }

        let targetLabel = matches.count == 1 ? matches[0].relPath : "\(query) (\(matches.count) skills)"
        logActionOk(badge: "SKILLS", target: targetLabel, detail: "queued for clipboard")
        return FrameOutcome(
            ok: true,
            badge: "SKILLS",
            target: targetLabel,
            detail: "copied to clipboard",
            clipboardOutput: payload,
            changes: [ActionChangeItem(label: "Loaded", before: "", after: matches.map { $0.relPath }.joined(separator: "\n"))]
        )
    }
}
