import Foundation

enum DocTocAction: ClipDumpAction {
    static let kind = "doc-toc"
    static let aliases = ["md-toc", "docs-toc"]
    static let group = "files"
    static let usage = "@@doc-toc: <path>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let rawPath = ctx.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            let msg = "doc-toc requires a Markdown path"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        guard let resolved = MarkdownDocEngine.resolveMarkdownFile(root: ctx.root, rawTarget: rawPath, createIfMissing: false),
              FileManager.default.fileExists(atPath: resolved.url.path),
              let existing = try? String(contentsOf: resolved.url, encoding: .utf8) else {
            let msg = "Markdown file not found: '\(rawPath)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawPath, detail: msg)
        }

        let res = MarkdownDocEngine.applyOps(existingContent: existing, body: "toc:")
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: resolved.rel, detail: res.error)
        }

        let writeRes = writeFile(target: resolved.url, rel: resolved.rel, content: res.updatedContent, info: "toc", dryRun: ctx.dryRun)
        let change = ActionChangeItem(label: "TOC", before: clipSnippet(existing), after: clipSnippet(res.updatedContent))
        return FrameOutcome(ok: writeRes.ok, badge: writeRes.badge, target: resolved.rel, detail: writeRes.detail, changes: [change], backupId: writeRes.backupId, wasNewFile: writeRes.wasNew)
    }
}
