import Foundation

enum DocsAction: ClipDumpAction {
    static let kind = "docs"
    static let aliases = ["doc", "notes", "rediger"]
    static let group = "files"
    static let usage = "@@docs: <subpath_under_docs> [#append] [#section=<Heading>]"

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
        let tagTokens = ctx.tag.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        let appendMode = tagTokens.contains { ["append", "add", "ajouter"].contains($0.lowercased()) }
        var sectionName = ""
        for tok in tagTokens {
            let low = tok.lowercased()
            if low.hasPrefix("section=") || low.hasPrefix("sec=") {
                if let eq = tok.firstIndex(of: "=") {
                    sectionName = String(tok[tok.index(after: eq)...]).replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
                }
            }
        }

        let tagInfo = ctx.tag.isEmpty ? "" : "#\(ctx.tag)"
        let prevDoc = (try? String(contentsOf: target, encoding: .utf8)) ?? ""
        var nextContent = ctx.body + "\n"

        if !sectionName.isEmpty {
            if !prevDoc.isEmpty {
                let parsed = MarkdownDocEngine.parse(prevDoc)
                if parsed.sections.contains(where: { $0.title.lowercased() == sectionName.lowercased() || $0.id.lowercased() == sectionName.lowercased() }) {
                    let escapedBody = ctx.body.replacingOccurrences(of: "\n", with: "\\n")
                    let opRes = MarkdownDocEngine.applyOps(existingContent: prevDoc, body: "append: \(sectionName) | \(escapedBody)")
                    if opRes.ok { nextContent = opRes.updatedContent }
                } else {
                    let base = prevDoc.trimmingCharacters(in: .newlines)
                    nextContent = (base.isEmpty ? "" : base + "\n\n") + "## \(sectionName)\n\n\(ctx.body)\n"
                }
            } else {
                nextContent = "## \(sectionName)\n\n\(ctx.body)\n"
            }
        } else if appendMode && !prevDoc.isEmpty {
            let base = prevDoc.trimmingCharacters(in: .newlines)
            nextContent = base + "\n\n" + ctx.body + "\n"
        }

        let res = writeFile(target: target, rel: rel, content: nextContent, info: tagInfo, dryRun: ctx.dryRun)
        if res.ok && !ctx.dryRun {
            appendAuditLog(root: ctx.root, file: "docs-audit.log", title: "## @@docs: \(rel) \(tagInfo)", body: ctx.body, source: ctx.source, dryRun: false)
        }
        let docChange = ActionChangeItem(label: res.badge, before: clipSnippet(prevDoc), after: clipSnippet(ctx.body))
        return FrameOutcome(ok: res.ok, badge: res.badge, target: rel, detail: res.detail, changes: [docChange], backupId: res.backupId, wasNewFile: res.wasNew)
    }
}
