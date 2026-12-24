import Foundation

enum SkillInsertAction: ClipDumpAction {
    static let kind = "skill-insert"
    static let aliases = ["skill-add", "skill-inserer", "skill-ajouter", "competence-inserer"]
    static let group = "skills"
    static let usage = "@@skill-insert: <path> after|before <anchor>"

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
        if !["after", "before"].contains(ctx.anchorMode) || ctx.anchor.isEmpty {
            let msg = "skill-insert requires `<path> after <anchor>` or `before <anchor>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        var lines = existing.components(separatedBy: "\n")
        let matches = lines.enumerated().filter { $0.element.contains(ctx.anchor) }.map { $0.offset }
        if matches.isEmpty {
            let msg = "anchor not found in skills/\(rel): '\(ctx.anchor)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        if matches.count > 1 {
            let msg = "anchor ambiguous (\(matches.count) matches) in skills/\(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "skills/\(rel)", detail: msg)
        }
        let pos = matches[0]
        let anchorLine = lines[pos]
        let insertPos = ctx.anchorMode == "after" ? pos + 1 : pos
        lines.insert(contentsOf: ctx.body.components(separatedBy: "\n"), at: insertPos)
        let res = writeFile(target: target, rel: "skills/\(rel)", content: lines.joined(separator: "\n"), info: "skill-insert:\(ctx.anchorMode)", dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            SkillStore.shared.reload()
        }
        let ch = ActionChangeItem(label: "\(ctx.anchorMode) L\(pos + 1)", before: clipSnippet(anchorLine), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: "skills/\(rel)", detail: res.detail, changes: [ch])
    }
}
