import Foundation

enum SkillCreateAction: ClipDumpAction {
    static let kind = "skill-create"
    static let aliases = ["skill-full", "skill-write", "skill-new", "skill-creer", "skill-ecrire", "competence-creer"]
    static let group = "skills"
    static let usage = "@@skill-create: <folder>/<file>.md [#inactive]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let prevContent = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let content = ctx.body.hasSuffix("\n") || ctx.body.isEmpty ? ctx.body : ctx.body + "\n"
        let res = writeFile(target: target, rel: "skills/\(rel)", content: content, info: "skill", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            if ctx.tag.lowercased() == "inactive" {
                SkillStore.shared.setActive(rel, false)
            } else {
                let parsed = SkillStore.shared.parseFrontmatter(content)
                if let activeDef = parsed.activeDefault {
                    SkillStore.shared.setActive(rel, activeDef)
                }
            }
            SkillStore.shared.reload()
        }
        return FrameOutcome(
            ok: res.ok,
            badge: res.badge,
            target: "skills/\(rel)",
            detail: res.detail,
            changes: [ActionChangeItem(label: res.badge, before: clipSnippet(prevContent), after: clipSnippet(content))]
        )
    }
}
