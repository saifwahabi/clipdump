import Foundation

enum DocsAction: ClipDumpAction {
    static let kind = "docs"
    static let aliases = ["doc", "notes", "rediger"]
    static let group = "files"
    static let usage = "@@docs: <subpath_under_docs>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        if ctx.body.isEmpty {
            let msg = "empty docs body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.target, detail: msg)
        }
        let docsFolder = sanitizeDocsFolder(WorkspaceStore.shared.effectiveSettings(for: ctx.root).docsFolderName)
        var rel = ""
        if !ctx.target.isEmpty {
            var sub = ctx.target
            if sub.hasPrefix("\(docsFolder)/") { sub = String(sub.dropFirst(docsFolder.count + 1)) }
            let ext = (sub as NSString).pathExtension
            if !ext.isEmpty && !allowedDocExts.contains(".\(ext.lowercased())") {
                rel = "\(docsFolder)/\((sub as NSString).deletingPathExtension).md"
            } else if !ext.isEmpty {
                rel = "\(docsFolder)/\(sub)"
            } else {
                rel = "\(docsFolder)/\(sub).md"
            }
        } else {
            var heading = ""
            for line in ctx.body.components(separatedBy: "\n") {
                let s = line.trimmingCharacters(in: CharacterSet.whitespaces)
                if s.hasPrefix("# ") {
                    heading = String(s.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: "\\/:*?\"<>| "))
                    break
                }
                if !s.isEmpty { break }
            }
            rel = heading.isEmpty ? "\(docsFolder)/inbox/\(ctx.stamp).md" : "\(docsFolder)/\(heading).md"
        }

        let target = ctx.root.appendingPathComponent(rel).standardizedFileURL
        guard target.path.hasPrefix(ctx.root.appendingPathComponent(docsFolder).standardizedFileURL.path + "/") else {
            let msg = "doc escapes \(docsFolder)/: \(rel)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: rel, detail: msg)
        }
        let tagInfo = ctx.tag.isEmpty ? "" : "#\(ctx.tag)"
        let prevDoc = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        let res = writeFile(target: target, rel: rel, content: ctx.body + "\n", info: tagInfo, dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            appendAuditLog(root: ctx.root, file: "docs-audit.log", title: "## @@docs: \(rel) \(tagInfo)", body: ctx.body, source: ctx.source, dryRun: false)
        }
        let docChange = ActionChangeItem(label: res.badge, before: clipSnippet(prevDoc), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [docChange], backupId: res.backupId, wasNewFile: res.wasNew)
    }
}
