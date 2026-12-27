import Foundation

enum FullAction: ClipDumpAction {
    static let kind = "full"
    static let aliases = ["write", "create", "fichier", "creer", "ecrire"]
    static let group = "files"
    static let usage = "@@full: <relative_path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        guard let (target, rel) = resolveProjectFile(root: ctx.root, rawPath: ctx.target) else {
            let msg = "invalid or protected target path: '\(ctx.target)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let prevFull = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let info = ["full", ctx.tag.isEmpty ? "" : "#\(ctx.tag)"].filter { !$0.isEmpty }.joined(separator: " ")
        let ext = target.pathExtension.lowercased()
        let isMarkdownDoc = (ext == "md" || ext == "mdx")
        let parsed = stripOptionalCodeFenceWithLang(ctx.body)
        let shouldStripFence = parsed.wasFenced && (!isMarkdownDoc || parsed.lang.isEmpty || parsed.lang == "md" || parsed.lang == "markdown" || parsed.lang == "mdx")
        let bodyText = shouldStripFence ? parsed.code : ctx.body
        let content = bodyText.hasSuffix("\n") || bodyText.isEmpty ? bodyText : bodyText + "\n"
        let res = writeFile(target: target, rel: rel, content: content, info: info, dryRun: ctx.dryRun)
        let fullChange = ActionChangeItem(label: res.badge, before: clipSnippet(prevFull), after: clipSnippet(content))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [fullChange], backupId: res.backupId, wasNewFile: res.wasNew)
    }
}
