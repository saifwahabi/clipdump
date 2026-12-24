import Foundation

enum SkillMoveAction: ClipDumpAction {
    static let kind = "skill-move"
    static let aliases = ["skill-mv", "skill-rename", "skill-deplacer", "skill-renommer", "competence-deplacer"]
    static let group = "skills"
    static let usage = "@@skill-move: <old> -> <new>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        var rawOld = ""
        var rawNew = ""
        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: .whitespaces)
            rawNew = parts[1].trimmingCharacters(in: .whitespaces)
        } else {
            let msg = "skill-move requires '<old> -> <new>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard let (oldURL, oldRel) = SkillStore.shared.resolveSkillPath(rawOld),
              let (newURL, newRel) = SkillStore.shared.resolveSkillPath(rawNew) else {
            let msg = "invalid skill move paths: '\(rawOld)' -> '\(rawNew)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: oldURL.path) else {
            let msg = "skill does not exist: skills/\(oldRel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(oldRel)", detail: msg)
        }
        let moveChanges = [ActionChangeItem(label: "Move Skill", before: "skills/\(oldRel)", after: "skills/\(newRel)")]
        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "dry-run", changes: moveChanges)
        }
        do {
            try FileManager.default.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: oldURL, to: newURL)
            SkillStore.shared.renameStateKey(from: oldRel, to: newRel)
            SkillStore.shared.reload()
            logActionOk(badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "moved")
            return FrameOutcome(ok: true, badge: "MOVE", target: "skills/\(oldRel) -> skills/\(newRel)", detail: "moved", changes: moveChanges)
        } catch {
            let msg = "skill move failed: \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(oldRel)", detail: msg)
        }
    }
}
