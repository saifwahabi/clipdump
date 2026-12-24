import Foundation

enum CommandAction: ClipDumpAction {
    static let kind = "command"
    static let aliases = ["cmd", "run", "sh", "commande", "executer", "lancer"]
    static let group = "shell"
    static let usage = "@@command: <label|cmd> [#copy] [#quiet] [#allow-fail] [#timeout=N]"

    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        let spec = parseCommandSpec(ctx: ctx)
        guard spec.parseError.isEmpty else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: spec.parseError)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: spec.parseError)
        }
        guard !spec.command.isEmpty else {
            let msg = "empty command body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
        }

        let targetPreview = formatCommandPreview(label: spec.label, command: spec.command)
        let settings = WorkspaceStore.shared.effectiveSettings(for: ctx.root)
        let effectiveTimeout = spec.timeoutSeconds ?? settings.commandTimeoutSeconds
        let metaLine = "cwd: \(spec.relativeCwd) · runtime: \(spec.runtimeLabel) · timeout: \(Int(effectiveTimeout))s"

        if ctx.dryRun {
            logActionOk(badge: "CMD", target: targetPreview, detail: "dry-run · \(spec.runtimeLabel)")
            return FrameOutcome(ok: true, badge: "CMD", target: targetPreview, detail: "dry-run", outputLog: "\(metaLine)\n\n\(spec.command)")
        }

        let authCommandText = spec.runAsFile ? "\(spec.runtimeLabel) <script>\n\(spec.command)" : spec.command
        let auth = authorizeCommand(
            command: authCommandText,
            root: spec.workDir,
            isTerminal: false,
            allowInteractivePrompt: env.allowInteractivePrompt,
            batch: env.batch
        )
        guard auth.allowed else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: auth.reason)
            return FrameOutcome(ok: false, badge: "ERROR", target: targetPreview, detail: auth.reason, outputLog: "$ \(spec.command)\n\n[blocked: \(auth.reason)]")
        }

        env.onState?(.running)
        let res = runHeadlessCommandDetailed(
            root: spec.workDir,
            command: spec.command,
            timeout: effectiveTimeout,
            interpreterExe: spec.interpreterExe,
            interpreterArgs: spec.interpreterArgs,
            scriptExt: spec.scriptExt,
            runAsFile: spec.runAsFile,
            extraEnv: spec.extraEnv
        )

        let strictOk = (res.exitCode == 0 && !res.timedOut)
        let ok = strictOk || (spec.allowFail && !res.timedOut)
        let elapsedStr = res.elapsedMs >= 1000
            ? String(format: "%.2fs", Double(res.elapsedMs) / 1000.0)
            : "\(res.elapsedMs)ms"
        let exitLabel = res.timedOut ? "timed out (\(Int(effectiveTimeout))s)" : "exit \(res.exitCode)"
        let detailText = "\(exitLabel) · \(elapsedStr)"

        let shouldCopy: Bool = {
            if spec.forceQuiet { return false }
            if spec.forceCopy { return true }
            switch settings.commandCopyMode {
            case .always:     return true
            case .standalone: return env.isStandalone
            case .explicit:   return false
            }
        }()

        let outFence = res.output.contains("```") ? "````" : "```"
        let cmdFence = spec.command.contains("```") ? "````" : "```"
        var sections: [String] = [
            "# COMMAND OUTPUT (\(exitLabel) · \(elapsedStr))",
            "Source: dump-src",
            "**Target:** `\(targetPreview)` · **cwd:** `\(spec.relativeCwd)` · **runtime:** `\(spec.runtimeLabel)`"
        ]
        if !spec.label.isEmpty {
            sections.append("\(cmdFence)\(spec.runtimeLabel)\n\(spec.command)\n\(cmdFence)")
        } else {
            sections.append("\(cmdFence)\(spec.runtimeLabel)\n\(spec.command)\n\(cmdFence)")
        }
        if !res.stdout.isEmpty {
            sections.append("**stdout:**\n\(outFence)\n\(res.stdout)\n\(outFence)")
        }
        if !res.stderr.isEmpty {
            sections.append("**stderr:**\n\(outFence)\n\(res.stderr)\n\(outFence)")
        }
        if res.timedOut {
            sections.append("> Terminated after \(Int(effectiveTimeout))s timeout.")
        } else if res.stdout.isEmpty && res.stderr.isEmpty {
            sections.append("(no output)")
        }
        let clipboardPayload = shouldCopy ? sections.joined(separator: "\n\n") : ""
        let fullLog = "[\(metaLine) · \(detailText)]\n$ \(spec.command)\n\n\(res.output)"

        let cmdChanges = [ActionChangeItem(
            label: detailText,
            before: "[\(spec.runtimeLabel) @ \(spec.relativeCwd)]\n\(spec.command)",
            after: clipSnippet(res.output.isEmpty ? "(no output)" : res.output, maxLines: 18, maxChars: 1200)
        )]

        if ok {
            let finalDetail = shouldCopy ? "\(detailText) · copied" : detailText
            logActionOk(badge: "CMD", target: targetPreview, detail: finalDetail)
            return FrameOutcome(
                ok: true,
                badge: "CMD",
                target: targetPreview,
                detail: finalDetail,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: cmdChanges
            )
        } else {
            let errDetail = res.output.isEmpty ? detailText : "\(detailText)\n\(clipSnippet(res.output, maxLines: 14, maxChars: 1000))"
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
