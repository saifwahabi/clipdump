import Foundation

enum CommandAction: ClipDumpAction {
    static let kind = "command"
    static let aliases = ["cmd", "run", "sh", "commande", "executer", "lancer"]
    static let group = "shell"
    static let usage = "@@command: <label|cmd> [#copy] [#quiet] [#script] [#steps] [#continue] [#allow-fail] [#timeout=N]"

    private static func fmtMs(_ ms: Int) -> String {
        return ms >= 1000 ? String(format: "%.2fs", Double(ms) / 1000.0) : "\(ms)ms"
    }

    private static func executeSteps(_ spec: ParsedCommandSpec, targetPreview: String, effectiveTimeout: TimeInterval, shouldCopy: Bool, ctx: FrameContext, env: ActionEnv) -> FrameOutcome {
        env.onState?(.running)
        var tableRows: [String] = [
            "| # | Step | Status | Time |",
            "| :- | :--- | :--- | ---: |"
        ]
        var detailBlocks: [String] = []
        var changes: [ActionChangeItem] = []
        var logParts: [String] = []
        var passed = 0
        var failed = 0
        var totalMs = 0
        var aborted = false

        for (i, step) in spec.steps.enumerated() {
            let idxNum = i + 1
            if aborted {
                tableRows.append("| \(idxNum) | \(step.label) | — skipped | 0ms |")
                continue
            }
            let res = runHeadlessCommandDetailed(
                root: spec.workDir,
                command: step.command,
                timeout: effectiveTimeout,
                interpreterExe: spec.interpreterExe,
                interpreterArgs: spec.interpreterArgs,
                scriptExt: spec.scriptExt,
                runAsFile: false,
                extraEnv: spec.extraEnv
            )
            totalMs += res.elapsedMs
            let stepOk = (res.exitCode == 0 && !res.timedOut)
            let timeStr = fmtMs(res.elapsedMs)
            let statusStr = res.timedOut ? "⏱ timeout" : (stepOk ? "✓ exit 0" : "✖ exit \(res.exitCode)")
            tableRows.append("| \(idxNum) | \(step.label) | \(statusStr) | \(timeStr) |")

            if stepOk { passed += 1 } else { failed += 1 }

            let snippetOut = res.output.isEmpty ? "(no output)" : clipSnippet(res.output, maxLines: 24, maxChars: 3000)
            if !res.stdout.isEmpty || !res.stderr.isEmpty || res.timedOut {
                let fence = snippetOut.contains("```") ? "````" : "```"
                detailBlocks.append("### \(idxNum). \(step.label) (\(statusStr) · \(timeStr))\n\(fence)\n\(snippetOut)\n\(fence)")
            }
            changes.append(ActionChangeItem(
                label: "\(idxNum). \(step.label) · \(statusStr) · \(timeStr)",
                before: "$ \(step.command)",
                after: clipSnippet(res.output.isEmpty ? "(no output)" : res.output, maxLines: 14, maxChars: 900)
            ))
            logParts.append("[\(idxNum)/\(spec.steps.count) \(step.label)] \(statusStr) (\(timeStr))\n$ \(step.command)\n\(res.output)")

            if !stepOk && !spec.continueOnError {
                aborted = true
            }
        }

        let totalTime = fmtMs(totalMs)
        let overallOk = (failed == 0) || spec.allowFail
        let summaryLabel = "\(passed)/\(spec.steps.count) ok" + (failed > 0 ? " · \(failed) failed" : "") + " · \(totalTime)"
        var mdParts: [String] = [
            "# COMMAND STEPS (\(summaryLabel))",
            "Source: dump-src",
            "**Target:** `\(targetPreview)` · **cwd:** `\(spec.relativeCwd)` · **runtime:** `\(spec.runtimeLabel)`",
            tableRows.joined(separator: "\n")
        ]
        if !detailBlocks.isEmpty {
            mdParts.append(detailBlocks.joined(separator: "\n\n"))
        }
        let clipboardPayload = shouldCopy ? mdParts.joined(separator: "\n\n") : ""
        let fullLog = logParts.joined(separator: "\n\n---\n\n")

        if overallOk {
            let finalDetail = shouldCopy ? "\(summaryLabel) · copied" : summaryLabel
            logActionOk(badge: "CMD", target: targetPreview, detail: finalDetail)
            return FrameOutcome(
                ok: true,
                badge: "CMD",
                target: targetPreview,
                detail: finalDetail,
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: changes
            )
        } else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: "\(targetPreview) (\(summaryLabel))")
            return FrameOutcome(
                ok: false,
                badge: "ERROR",
                target: targetPreview,
                detail: "\(summaryLabel)\n\(tableRows.joined(separator: "\n"))",
                outputLog: fullLog,
                clipboardOutput: clipboardPayload,
                copiedToClipboard: shouldCopy,
                changes: changes
            )
        }
    }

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

        let shouldCopy: Bool = {
            if spec.forceQuiet { return false }
            if spec.forceCopy { return true }
            switch settings.commandCopyMode {
            case .always:     return true
            case .standalone: return env.isStandalone
            case .explicit:   return false
            }
        }()

        if ctx.dryRun {
            let det = spec.steps.isEmpty ? "dry-run" : "dry-run · \(spec.steps.count) steps"
            logActionOk(badge: "CMD", target: targetPreview, detail: det)
            return FrameOutcome(ok: true, badge: "CMD", target: targetPreview, detail: det, outputLog: "\(metaLine)\n\n\(spec.command)")
        }

        let authCommandText: String
        if !spec.steps.isEmpty {
            authCommandText = spec.steps.enumerated().map { "[\($0.offset + 1)] \($0.element.label): \($0.element.command)" }.joined(separator: "\n")
        } else {
            authCommandText = spec.runAsFile ? "\(spec.runtimeLabel) <script>\n\(spec.command)" : spec.command
        }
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

        if !spec.steps.isEmpty {
            return executeSteps(spec, targetPreview: targetPreview, effectiveTimeout: effectiveTimeout, shouldCopy: shouldCopy, ctx: ctx, env: env)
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
        let elapsedStr = fmtMs(res.elapsedMs)
        let exitLabel = res.timedOut ? "timed out (\(Int(effectiveTimeout))s)" : "exit \(res.exitCode)"
        let detailText = "\(exitLabel) · \(elapsedStr)"

        let outFence = res.output.contains("```") ? "````" : "```"
        let cmdFence = spec.command.contains("```") ? "````" : "```"
        var sections: [String] = [
            "# COMMAND OUTPUT (\(exitLabel) · \(elapsedStr))",
            "Source: dump-src",
            "**Target:** `\(targetPreview)` · **cwd:** `\(spec.relativeCwd)` · **runtime:** `\(spec.runtimeLabel)`",
            "\(cmdFence)\(spec.runtimeLabel)\n\(spec.command)\n\(cmdFence)"
        ]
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
