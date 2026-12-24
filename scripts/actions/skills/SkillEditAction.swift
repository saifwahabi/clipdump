import Foundation

enum SkillEditAction: ClipDumpAction {
    static let kind = "skill-edit"
    static let aliases = ["skill-replace", "skill-change", "skill-editer", "skill-modifier", "skill-remplacer", "competence-editer", "competence-modifier"]
    static let group = "skills"
    static let usage = "@@skill-edit: <path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "skill does not exist: skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let pairs = parseReplacePairs(body: ctx.body)
        if pairs.isEmpty {
            let msg = "no replace block found for skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let (updated, modeInfo, replaceChanges) = applyReplacePairs(existing: existing, pairs: pairs)
        guard let finalContent = updated else {
            let msg = "skills/\(rel): \(modeInfo)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg, changes: replaceChanges)
        }
        let res = writeFile(target: target, rel: "skills/\(rel)", content: finalContent, info: "skill(\(modeInfo))", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            SkillStore.shared.reload()
        }
        return FrameOutcome(ok: res.ok, badge: res.badge, target: "skills/\(rel)", detail: res.detail, changes: replaceChanges)
    }
}
