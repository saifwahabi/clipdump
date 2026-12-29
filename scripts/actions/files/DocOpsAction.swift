import Foundation

enum DocOpsAction: ClipDumpAction {
    static let kind = "doc-ops"
    static let aliases = ["doc-edit", "docs-edit", "md-ops", "md-edit", "doc-patch"]
    static let group = "files"
    static let usage = "@@doc-ops: <path> (add-title:/sub-title:/rename-title:/level:/move-section:/remove-section:/set-section:/para:/edit-para:/remove-para:/point:/sub-point:/edit-point:/remove-point:/numbered:/append:/prepend:/callout:/link:/code:/table-add:/table-set:/table-del:/meta:/tags-add:/toc:)"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let rawPath = ctx.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else {
            let msg = "doc-ops requires a target Markdown path (e.g. @@doc-ops: README.md)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        guard !ctx.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let msg = "doc-ops requires an operation body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawPath, detail: msg)
        }
        guard let resolved = MarkdownDocEngine.resolveMarkdownFile(root: ctx.root, rawTarget: rawPath, createIfMissing: false) else {
            let msg = "unsafe or invalid Markdown path: '\(rawPath)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawPath, detail: msg)
        }
        guard FileManager.default.fileExists(atPath: resolved.url.path),
              let existing = try? String(contentsOf: resolved.url, encoding: .utf8) else {
            let msg = "Markdown file not found: '\(resolved.rel)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: resolved.rel, detail: msg)
        }

        let res = MarkdownDocEngine.applyOps(existingContent: existing, body: ctx.body)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: resolved.rel, detail: res.error)
        }

        let writeRes = writeFile(target: resolved.url, rel: resolved.rel, content: res.updatedContent, info: res.summary, dryRun: ctx.dryRun)
        if writeRes.ok && !ctx.dryRun {
            appendAuditLog(root: ctx.root, file: "docs-audit.log", title: "## @@\(ctx.kind): \(resolved.rel)", body: res.logLines.joined(separator: "\n"), source: ctx.source, dryRun: false)
        }
        let change = ActionChangeItem(label: res.summary, before: clipSnippet(existing), after: clipSnippet(res.logLines.joined(separator: "\n")))
        return FrameOutcome(ok: writeRes.ok, badge: writeRes.badge, target: resolved.rel, detail: writeRes.detail, changes: [change], backupId: writeRes.backupId, wasNewFile: writeRes.wasNew)
    }
}
