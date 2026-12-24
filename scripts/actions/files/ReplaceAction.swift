import Foundation

enum ReplaceAction: ClipDumpAction {
    static let kind = "replace"
    static let aliases = ["edit", "change", "remplacer", "modifier", "changer", "editer"]
    static let group = "files"
    static let usage = "@@replace: <relative_path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "target does not exist for replace: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let pairs = parseReplacePairs(body: ctx.body)
        if pairs.isEmpty {
            let msg = "no `change this : ```...``` to this : ```...``` ` block for \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let (updated, modeInfo, replaceChanges) = applyReplacePairs(existing: existing, pairs: pairs)
        guard let finalContent = updated else {
            let msg = "\(rel): \(modeInfo)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg, changes: replaceChanges)
        }
        let info = ["replace(\(modeInfo))", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let res = writeFile(target: target, rel: rel, content: finalContent, info: info, dryRun: ctx.dryRun)
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: replaceChanges, backupId: res.backupId, wasNewFile: res.wasNew)
    }
}
