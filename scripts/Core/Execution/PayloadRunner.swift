import Foundation
import AppKit

func handleFrame(
    _ ctx: FrameContext,
    isStandalone: Bool = false,
    allowInteractivePrompt: Bool = true,
    aiActor: String = "",
    onState: ((RouterState) -> Void)? = nil,
    batch: BatchPermissionContext? = nil
) -> FrameOutcome {
    let env = ActionEnv(
        isStandalone: isStandalone,
        allowInteractivePrompt: allowInteractivePrompt,
        aiActor: aiActor,
        onState: onState,
        batch: batch
    )
    if let outcome = ActionRegistry.execute(ctx, env: env) {
        return outcome
    }
    let msg = "unknown action '@@\(ctx.kind)'"
    logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
    return FrameOutcome(ok: false, badge: "ERROR", target: "@@\(ctx.kind)", detail: msg)
}

let routerBatchQueue = DispatchQueue(label: "clipboard-router.batch", qos: .userInitiated)

@discardableResult
func runPayload(
    root: URL,
    text: String,
    dryRun: Bool,
    store: ClipboardSourceStore?,
    asyncCommands: Bool = false,
    allowInteractivePrompt: Bool = true,
    onState: ((RouterState) -> Void)? = nil,
    onRunningSummary: ((String) -> Void)? = nil,
    completion: ((Bool) -> Void)? = nil
) -> Bool {
    let clean = normalizeText(text)
    guard !clean.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines).isEmpty else {
        completion?(false)
        return false
    }

    let source = detectClipboardSource(text: clean)
    let preview = String(clean.components(separatedBy: "\n").first?.prefix(80) ?? "")
    let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
    let rawSnippet = String(clean.prefix(32_000))

    // Suppress yellow ignored flash when router's own clipboard output arrives
    if source == "dump-src" ||
       clean.hasPrefix("# SOURCE DUMP") ||
       clean.hasPrefix("# READ CONTEXT") ||
       clean.hasPrefix("# PROJECT FILE TREE") ||
       clean.hasPrefix("# SEARCH RESULTS") ||
       clean.hasPrefix("# COMMAND OUTPUT") ||
       clean.hasPrefix("# CONTEXT BUNDLE") ||
       clean.hasPrefix("# SKILLS") ||
       clean.hasPrefix("# SKILL") ||
       clean.hasPrefix("# PLAN") ||
       clean.hasPrefix("# CALENDAR") ||
       clean.hasPrefix("# REMINDERS") ||
       clean.hasPrefix("# MAIL") ||
       clean.hasPrefix("# TIMERS") ||
       clean.hasPrefix("# CONTACTS") ||
       clean.hasPrefix("# MESSAGES") ||
       clean.hasPrefix("# API ") ||
       clean.hasPrefix("# WEBSOCKET") {
        onState?(.copied)
        completion?(false)
        return false
    }

    if let st = store {
        st.load()
        if !st.recordSeen(source: source) {
            logIgnored(preview: preview, source: source, reason: "source '\(source)' disabled")
            EventHistoryStore.shared.append(RouterEvent(
                id: UUID().uuidString,
                timestamp: Date(),
                projectName: projectName,
                projectPath: root.path,
                sourceApp: source,
                status: "ignored",
                summary: "Blocked disabled source '\(source)'",
                actions: [],
                rawPreview: rawSnippet
            ))
            onState?(.ignored)
            completion?(false)
            return false
        }
    }

    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss-SSS"
    let stamp = f.string(from: Date())
    let frames = extractFrames(root: root, text: clean, stamp: stamp, dryRun: dryRun, source: source)
    if frames.isEmpty {
        logIgnored(preview: preview, source: source)
        EventHistoryStore.shared.append(RouterEvent(
            id: UUID().uuidString,
            timestamp: Date(),
            projectName: projectName,
            projectPath: root.path,
            sourceApp: source,
            status: "ignored",
            summary: "No @@<action> frames · \(preview)",
            actions: [],
            rawPreview: rawSnippet
        ))
        onState?(.ignored)
        completion?(false)
        return false
    }

    let aiBadgeName = frames.first(where: { $0.kind == "ai" && !$0.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
        .target.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let effectiveActor = aiBadgeName.isEmpty ? source : aiBadgeName
    let eventSourceLabel = aiBadgeName.isEmpty ? source : (source == "unknown" ? aiBadgeName : "\(aiBadgeName) (\(source))")

    let executeBatch: () -> Bool = {
        logBanner("Clipboard Payload · \(timestamp())", subtitle: "\(frames.count) frame(s) · src=\(eventSourceLabel)")
        var okCount = 0
        var errCount = 0
        var isClipboardInflow = false
        var eventActions: [RouterEventAction] = []
        var capturedOutputs: [String] = []
        var clipboardOutputs: [String] = []
        var clipboardImages: [URL] = []
        let standalone = (frames.count == 1)
        let batchContext = BatchPermissionContext(frames: frames)

        for frame in frames {
            if ActionRegistry.isReadAction(frame.kind) {
                isClipboardInflow = true
            }
            let outcome = handleFrame(
                frame,
                isStandalone: standalone,
                allowInteractivePrompt: allowInteractivePrompt,
                aiActor: effectiveActor,
                onState: onState,
                batch: batchContext
            )
            if outcome.copiedToClipboard {
                isClipboardInflow = true
            }
            if !outcome.clipboardOutput.isEmpty {
                clipboardOutputs.append(outcome.clipboardOutput)
            }
            if !outcome.clipboardImageURLs.isEmpty {
                clipboardImages.append(contentsOf: outcome.clipboardImageURLs)
            }
            if !outcome.outputLog.isEmpty {
                capturedOutputs.append(outcome.outputLog)
            }
            eventActions.append(RouterEventAction(
                badge: outcome.badge,
                kind: frame.kind,
                target: outcome.target,
                detail: outcome.detail,
                ok: outcome.ok,
                changes: outcome.changes,
                backupId: outcome.backupId,
                wasNewFile: outcome.wasNewFile
            ))
            if outcome.ok {
                okCount += 1
            } else {
                errCount += 1
            }
        }

        if !clipboardOutputs.isEmpty || !clipboardImages.isEmpty {
            let finalClipboardText: String?
            if clipboardOutputs.isEmpty {
                finalClipboardText = nil
            } else if clipboardOutputs.count == 1 {
                finalClipboardText = clipboardOutputs[0]
            } else {
                finalClipboardText = """
                # CONTEXT BUNDLE (\(clipboardOutputs.count) items)
                Source: dump-src

                \(clipboardOutputs.joined(separator: "\n\n---\n\n"))
                """
            }
            let writePB = {
                writeDumpToPasteboard(text: finalClipboardText, imageURLs: clipboardImages)
            }
            if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
        }

        logFooter(ok: okCount, err: errCount, dryRun: dryRun)

        let settings = WorkspaceStore.shared.effectiveSettings(for: root)
        let isMutatingBatch = eventActions.contains { ["NEW", "UPDATE", "MOVE", "DELETE"].contains($0.badge) }

        // Atomic Turn-Level Git Checkpoint: Single clean commit per AI response
        if okCount > 0 && errCount == 0 && !dryRun && !isClipboardInflow && isMutatingBatch {
            if settings.gitCheckpointMode == .turn && FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
                let mutatedTargets = eventActions
                    .filter { ["NEW", "UPDATE", "MOVE", "DELETE"].contains($0.badge) && $0.ok }
                    .map { $0.target }
                if !mutatedTargets.isEmpty {
                    var gitAddArgs = ["add"]
                    for t in mutatedTargets {
                        if t.contains("->") {
                            let parts = t.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces) }
                            gitAddArgs.append(contentsOf: parts)
                        } else {
                            gitAddArgs.append(t)
                        }
                    }
                    _ = runGit(root: root, args: gitAddArgs)
                    let (_, statusOut, _) = runGit(root: root, args: ["status", "--porcelain"])
                    if !statusOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let commitMsg = "clipdump(turn): updated \(mutatedTargets.count) file(s) [\(timestamp())]"
                        let (cCode, _, _) = runGit(root: root, args: ["commit", "-m", commitMsg])
                        if cCode == 0 {
                            logActionOk(badge: "GIT", target: commitMsg, detail: "checkpoint auto-saved")
                        }
                    }
                }
            }
        }

        let eventStatus: String
        if okCount > 0 && errCount == 0 {
            if isClipboardInflow {
                eventStatus = "copied"
                onState?(.copied)
            } else if dryRun {
                eventStatus = "dry-run"
                onState?(.success)
            } else {
                eventStatus = "written"
                onState?(.success)
            }
        } else {
            eventStatus = "error"
            onState?(.error)

            // Auto Error Bundle: Gather all action failures & closest block diagnostics into clipboard
            let failedActions = eventActions.filter { !$0.ok }
            if !failedActions.isEmpty {
                var errChunks: [String] = [
                    "# CLIPDUMP ACTION ERRORS (\(failedActions.count) failure(s) in \(projectName))",
                    "Source: dump-src",
                    "> The following action(s) could not be applied to the codebase. Review the closest matching file blocks below to supply an exact replacement."
                ]
                for (errIdx, fa) in failedActions.enumerated() {
                    errChunks.append("""
                    ======================================================================
                    ERROR #\(errIdx + 1): @@\(fa.kind) `\(fa.target)`
                    ======================================================================
                    \(fa.detail)
                    """)
                }
                let errorPayload = errChunks.joined(separator: "\n\n")
                let writePB = {
                    writeDumpToPasteboard(text: errorPayload, imageURLs: [])
                }
                if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
                logActionErr(index: 0, digest: "errs", msg: "Action failure diagnostics copied to clipboard for AI pasting.")
            }
        }

        let firstTarget = eventActions.first?.target ?? ""
        let firstBadge = eventActions.first?.badge ?? ""
        let summary: String
        if eventActions.count == 1 {
            summary = "\(firstBadge) \(firstTarget)"
        } else {
            summary = "\(eventActions.count) actions (\(okCount) ok, \(errCount) err) · \(firstBadge) \(firstTarget)"
        }

        _ = capturedOutputs
        EventHistoryStore.shared.append(RouterEvent(
            id: UUID().uuidString,
            timestamp: Date(),
            projectName: projectName,
            projectPath: root.path,
            sourceApp: eventSourceLabel,
            status: eventStatus,
            summary: summary,
            actions: eventActions,
            rawPreview: rawSnippet
        ))

        let success = (okCount > 0 && errCount == 0)
        if asyncCommands {
            DispatchQueue.main.async {
                completion?(success)
            }
        } else {
            completion?(success)
        }
        return success
    }

    let batchCommandSummary: String = {
        let items = frames.prefix(3).map { f -> String in
            let t = f.target.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? "@@\(f.kind)" : "@@\(f.kind): \(String(t.prefix(24)))"
        }
        return items.joined(separator: " · ") + (frames.count > 3 ? " (+\(frames.count - 3))" : "")
    }()
    if asyncCommands {
        onRunningSummary?(batchCommandSummary)
        onState?(.running)
        routerBatchQueue.async {
            _ = executeBatch()
        }
        return true
    } else {
        onRunningSummary?(batchCommandSummary)
        return executeBatch()
    }
}
