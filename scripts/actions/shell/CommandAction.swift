import Foundation

enum CommandAction: ClipDumpAction {
    static let kind = "command"
    static let aliases = ["cmd", "run", "sh", "commande", "executer", "lancer"]
    static let group = "shell"
    static let usage = "@@command: <cmd> [#copy]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let cmd = extractCommandText(ctx: ctx)
        guard !cmd.isEmpty else {
            let msg = "empty command body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
        }
        let targetPreview = String(cmd.replacingOccurrences(of: "\n", with: " ; ").prefix(90))
        if ctx.dryRun {
            logActionOk(badge: "CMD", target: targetPreview, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "CMD", target: targetPreview, detail: "dry-run", outputLog: cmd)
        }

        let auth = authorizeCommand(
            command: cmd,
            root: ctx.root,
            isTerminal: false,
            allowInteractivePrompt: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard auth.allowed else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: auth.reason, outputLog: "$ \(cmd)\n\n[blocked: \(auth.reason)]")
        }

        env.onState?(.running)
        let settings = WorkspaceStore.shared.effectiveSettings(for: ctx.root)
        let res = runHeadlessCommand(root: ctx.root, command: cmd, timeout: settings.commandTimeoutSeconds)
        let ok = (res.exitCode == 0 && !res.timedOut)
        let detailText = res.timedOut ? "timed out (\(Int(settings.commandTimeoutSeconds))s)" : "exit \(res.exitCode)"

        let fullLog = "$ \(cmd)\n[exit \(res.exitCode)]\n\n\(res.output)"
        let hasCopyTag = ["copy", "copier"].contains(ctx.tag.lowercased())
        let shouldCopy: Bool = {
            if hasCopyTag { return true }
            switch settings.commandCopyMode {
            case .always:     return true
            case .standalone: return env.isStandalone
            case .explicit:   return false
            }
        }()

        let clipboardPayload: String = shouldCopy ? """
        # COMMAND OUTPUT (exit \(res.exitCode))
        Source: dump-src

        ```sh
        $ \(cmd)
        ```

        ```
        \(res.output.isEmpty ? "(no output)" : res.output)
        ```
        """ : ""

        let cmdChanges = [ActionChangeItem(
            label: "exit \(res.exitCode)",
            before: "$ \(cmd)",
            after: clipSnippet(res.output.isEmpty ? "(no output)" : res.output, maxLines: 18, maxChars: 1200)
        )]
        if ok {
            logActionOk(badge: "CMD", target: targetPreview, detail: shouldCopy ? "\(detailText) · copied" : detailText)
            return FrameOutcome(
                ok: true,
                badge: "CMD",
                target: targetPreview,
                detail: shouldCopy ? "\(detailText) · copied" : detailText,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: cmdChanges
            )
        } else {
            let errDetail = res.output.isEmpty ? detailText : "\(detailText)\n\(clipSnippet(res.output, maxLines: 12, maxChars: 800))"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: "\(targetPreview) (\(detailText))")
            return FrameOutcome(
                ok: false,
                badge: "ERROR",
                target: targetPreview,
                detail: errDetail,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: cmdChanges
            )
        }
    }
}
