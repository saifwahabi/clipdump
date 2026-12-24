import Foundation

enum TerminalAction: ClipDumpAction {
    static let kind = "terminal"
    static let aliases = ["term"]
    static let group = "shell"
    static let usage = "@@terminal: <cmd>"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let cmd = extractCommandText(ctx: ctx)
        guard !cmd.isEmpty else {
            let msg = "empty terminal command"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
        }
        let targetPreview = String(cmd.replacingOccurrences(of: "\n", with: " ; ").prefix(90))
        if ctx.dryRun {
            logActionOk(badge: "TERM", target: targetPreview, detail: "dry-run")
            return FrameOutcome(ok: true, badge: "TERM", target: targetPreview, detail: "dry-run", outputLog: cmd)
        }

        let auth = authorizeCommand(
            command: cmd,
            root: ctx.root,
            isTerminal: true,
            allowInteractivePrompt: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard auth.allowed else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: auth.reason, outputLog: "$ \(cmd)\n\n[blocked: \(auth.reason)]")
        }

        let settings = WorkspaceStore.shared.effectiveSettings(for: ctx.root)
        let launch = launchCommandInTerminal(root: ctx.root, command: cmd, preference: settings.terminalApp)
        if launch.ok {
            logActionOk(badge: "TERM", target: targetPreview, detail: "opened in \(launch.appName)")
            return FrameOutcome(
                ok: true,
                badge: "TERM",
                target: targetPreview,
                detail: "opened in \(launch.appName)",
                outputLog: "$ \(cmd)\n\nOpened in \(launch.appName)",
                changes: [ActionChangeItem(label: launch.appName, before: "", after: "$ \(cmd)")]
            )
        } else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: launch.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: launch.error, outputLog: "$ \(cmd)\n\n[error: \(launch.error)]")
        }
    }
}
