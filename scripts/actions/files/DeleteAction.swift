import Foundation

enum DeleteAction: ClipDumpAction {
    static let kind = "delete"
    static let aliases = ["rm", "remove", "supprimer", "effacer"]
    static let group = "files"
    static let usage = "@@delete: <relative_path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            let msg = "target does not exist for delete: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "DELETE", target: rel, detail: "dry-run (macOS Trash)")
            return FrameOutcome(ok: true, badge: "DELETE", target: rel, detail: "dry-run (macOS Trash)")
        }
        let backupId = saveUndoSnapshot(for: target)
        do {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            logActionOk(badge: "DELETE", target: rel, detail: "moved to macOS Trash")
            return FrameOutcome(
                ok: true,
                badge: "DELETE",
                target: rel,
                detail: "moved to macOS Trash",
                changes: [ActionChangeItem(label: "Trash", before: rel, after: "")],
                backupId: backupId,
                wasNewFile: false
            )
        } catch {
            let msg = "delete failed (\(rel)): \(error)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
    }
}
