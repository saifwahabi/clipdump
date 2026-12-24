import Foundation

enum SkillDeleteAction: ClipDumpAction {
    static let kind = "skill-delete"
    static let aliases = ["skill-rm", "skill-remove", "skill-supprimer", "skill-effacer", "competence-supprimer"]
    static let group = "skills"
    static let usage = "@@skill-delete: <path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = SkillStore.shared.resolveSkillPath(ctx.target) else {
            let msg = "invalid skill path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            let msg = "skill does not exist: skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: "skills/\(rel)", detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: "skills/\(rel)", detail: "dry-run")
        }
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            SkillStore.shared.reload()
            logActionOk(badge: "DELETE", target: "skills/\(rel)", detail: "moved to macOS Trash")
            return FrameOutcome(ok: true, badge: "DELETE", target: "skills/\(rel)", detail: "moved to macOS Trash", changes: [ActionChangeItem(label: "Trash", before: "skills/\(rel)", after: "")])
        } catch {
            let msg = "skill delete failed: \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
    }
}
