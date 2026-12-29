import Foundation

enum DocAddAction: ClipDumpAction {
    static let kind = "doc-add"
    static let aliases = ["doc-point", "md-add", "doc-append"]
    static let group = "files"
    static let usage = "@@doc-add: <path> | <Section|S2|#end|#top> | <bullet or paragraph>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let raw = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest
        let parts = raw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 3 else {
            let msg = "doc-add requires `<path> | <Section|S2|#end|#top> | <text>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let rawPath = parts[0]
        let sectionSpec = parts[1].isEmpty ? "#end" : parts[1]
        let text = parts.dropFirst(2).joined(separator: " | ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            let msg = "doc-add text cannot be empty"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawPath, detail: msg)
        }

        guard let resolved = MarkdownDocEngine.resolveMarkdownFile(root: ctx.root, rawTarget: rawPath, createIfMissing: true) else {
            let msg = "unsafe or invalid Markdown path: '\(rawPath)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rawPath, detail: msg)
        }

        let existing = (try? String(contentsOf: resolved.url, encoding: .utf8)) ?? ""
        let escapedText = text.replacingOccurrences(of: "\n", with: "\\n")
        let opLine: String
        if ctx.tag.lowercased().contains("para") || text.hasPrefix(">") || text.hasPrefix("#") {
            opLine = "para: \(sectionSpec) | \(escapedText)"
        } else {
            let cleanBullet = text.replacingOccurrences(of: #"^(?:[-*+]|\d+\.)\s+"#, with: "", options: .regularExpression)
            opLine = "point: \(sectionSpec) | \(cleanBullet)"
        }

        let res = MarkdownDocEngine.applyOps(existingContent: existing, body: opLine)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: resolved.rel, detail: res.error)
        }

        let writeRes = writeFile(target: resolved.url, rel: resolved.rel, content: res.updatedContent, info: res.summary, dryRun: ctx.dryRun)
        if writeRes.ok && !ctx.dryRun {
            appendAuditLog(root: ctx.root, file: "docs-audit.log", title: "## @@\(ctx.kind): \(resolved.rel)", body: opLine, source: ctx.source, dryRun: false)
        }
        let change = ActionChangeItem(label: res.summary, before: clipSnippet(existing), after: clipSnippet(opLine))
        return FrameOutcome(ok: writeRes.ok, badge: writeRes.badge, target: resolved.rel, detail: writeRes.detail, changes: [change], backupId: writeRes.backupId, wasNewFile: writeRes.wasNew)
    }
}
