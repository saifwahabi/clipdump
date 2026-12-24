import Foundation

enum MoveAction: ClipDumpAction {
    static let kind = "move"
    static let aliases = ["mv", "rename", "deplacer", "renommer"]
    static let group = "files"
    static let usage = "@@move: <old_path> -> <new_path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        var rawOld = ""
        var rawNew = ""

        if ctx.target.contains("->") {
            let parts = ctx.target.components(separatedBy: "->")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if ctx.target.contains(" to ") {
            let parts = ctx.target.components(separatedBy: " to ")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else if ctx.target.contains(" vers ") {
            let parts = ctx.target.components(separatedBy: " vers ")
            rawOld = parts[0].trimmingCharacters(in: CharacterSet.whitespaces)
            rawNew = parts[1].trimmingCharacters(in: CharacterSet.whitespaces)
        } else {
            let msg = "move requires '<old_path> -> <new_path>'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }

        guard let (oldTarget, oldRel) = resolveProjectFile(root: ctx.root, rawPath: rawOld),
              let (newTarget, newRel) = resolveProjectFile(root: ctx.root, rawPath: rawNew) else {
            let msg = "invalid paths for move: '\(rawOld)' -> '\(rawNew)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(rawOld) -> \(rawNew)", detail: msg)
        }
        guard FileManager.default.fileExists(atPath: oldTarget.path) else {
            let msg = "source file does not exist: \(oldRel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: oldRel, detail: msg)
        }

        if ctx.dryRun {
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "dry-run")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "dry-run")
        }

        try? FileManager.default.createDirectory(at: newTarget.deletingLastPathComponent(), withIntermediateDirectories: true)

        let moveChanges = [ActionChangeItem(label: "Move", before: oldRel, after: newRel)]
        let (gitCode, _, _) = runGit(root: ctx.root, args: ["mv", oldRel, newRel])
        if gitCode == 0 {
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "git mv (history preserved)")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "git mv", changes: moveChanges)
        }

        do {
            try FileManager.default.moveItem(at: oldTarget, to: newTarget)
            logActionOk(badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "moved")
            return FrameOutcome(ok: true, badge: "MOVE", target: "\(oldRel) -> \(newRel)", detail: "moved", changes: moveChanges)
        } catch {
            let msg = "move failed (\(oldRel) -> \(newRel)): \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "\(oldRel) -> \(newRel)", detail: msg)
        }
    }
}
