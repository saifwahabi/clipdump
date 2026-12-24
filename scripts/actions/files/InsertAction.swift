import Foundation

enum InsertAction: ClipDumpAction {
    static let kind = "insert"
    static let aliases = ["add", "inserer", "ajouter"]
    static let group = "files"
    static let usage = "@@insert: <relative_path> after|before <unique_line>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: target.path),
              let existing = try? String(contentsOf: target, encoding: .utf8) else {
            let msg = "target does not exist for insert: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if !["after", "before"].contains(ctx.anchorMode) || ctx.anchor.isEmpty {
            let msg = "insert requires `<path> after <anchor>` or `<path> before <anchor>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        var lines = existing.components(separatedBy: "\n")
        let matches = lines.enumerated().filter { $0.element.contains(ctx.anchor) }.map { $0.offset }
        if matches.isEmpty {
            let msg = "anchor not found in \(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        if matches.count > 1 {
            let msg = "anchor ambiguous (\(matches.count) matches) in \(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let pos = matches[0]
        let anchorLine = lines[pos]
        let insertPos = ctx.anchorMode == "after" ? pos + 1 : pos
        let toInsert = ctx.body.components(separatedBy: "\n")
        lines.insert(contentsOf: toInsert, at: insertPos)
        let info = ["insert:\(ctx.anchorMode)", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let res = writeFile(target: target, rel: rel, content: lines.joined(separator: "\n"), info: info, dryRun: ctx.dryRun)
        let insChange = ActionChangeItem(label: "\(ctx.anchorMode) L\(pos + 1)", before: clipSnippet(anchorLine), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [insChange], backupId: res.backupId, wasNewFile: res.wasNew)
    }
}
