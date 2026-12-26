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

    // Suppress yellow ignored flash strictly when Clip Dump's own output re-enters the clipboard
    let headerWindow = String(clean.prefix(400))
    let isOwnDump = source == "dump-src"
        || clean.hasPrefix("# CLIP DUMP REPORT")
        || clean.hasPrefix("# CONTEXT BUNDLE")
        || clean.hasPrefix("# CLIPDUMP ACTION ERRORS")
        || (clean.hasPrefix("# ") && headerWindow.contains("\nSource: dump-src"))
    if isOwnDump {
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

        let localFmt = DateFormatter()
        localFmt.dateFormat = "yyyy-MM-dd HH:mm ZZZZ"
        let localStamp = localFmt.string(from: Date())
        let failedActions = eventActions.filter { !$0.ok }

        func buildUnifiedReport() -> String {
            let statusPart = errCount == 0 ? "\(okCount) ok" : "\(okCount) ok, \(errCount) error(s)"
            var sections: [String] = [
                "# CLIP DUMP REPORT · \(projectName) · \(statusPart)",
                "Source: dump-src",
                "Local: \(localStamp) · Workspace: \(projectName)"
            ]

            let actionLines = eventActions.map { act -> String in
                let icon = act.ok ? "✓" : "✖"
                let t = act.target.isEmpty ? "" : " `\(act.target)`"
                let d = act.detail.isEmpty ? "" : " — \(act.detail.replacingOccurrences(of: "\n", with: " "))"
                return "- \(icon) `@@\(act.kind)`\(t)\(d)"
            }.joined(separator: "\n")
            if !actionLines.isEmpty {
                sections.append("## Actions\n\(actionLines)")
            }

            if !clipboardOutputs.isEmpty {
                sections.append("## Results (\(clipboardOutputs.count))\n\n\(clipboardOutputs.joined(separator: "\n\n---\n\n"))")
            }

            if !failedActions.isEmpty {
                let errBlocks = failedActions.enumerated().map { idx, fa in
                    "### \(idx + 1). `@@\(fa.kind)` `\(fa.target)`\n\(fa.detail)"
                }.joined(separator: "\n\n")
                sections.append("## Errors (\(failedActions.count))\n\n\(errBlocks)")
            }
            return sections.joined(separator: "\n\n")
        }

        if errCount == 0 && (!clipboardOutputs.isEmpty || !clipboardImages.isEmpty) {
            let finalClipboardText: String?
            if clipboardOutputs.isEmpty {
                finalClipboardText = nil
            } else if clipboardOutputs.count == 1 {
                finalClipboardText = clipboardOutputs[0]
            } else {
                finalClipboardText = buildUnifiedReport()
            }
            let writePB = {
                writeDumpToPasteboard(text: finalClipboardText, imageURLs: clipboardImages)
            }
            if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
        }

        logFooter(ok: okCount, err: errCount, dryRun: dryRun)

        let settings = WorkspaceStore.shared.effectiveSettings(for: root)
        let isMutatingBatch = eventActions.contains { ["NEW", "UPDATE", "MOVE", "DELETE"].contains($0.badge) }

        // Atomic Turn-Level Git Checkpoint: run even when edits are mixed with reads or #copy commands
        if okCount > 0 && errCount == 0 && !dryRun && isMutatingBatch {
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

            // Preserve ALL successful read/command results alongside clear action status & error diagnostics
            if !failedActions.isEmpty {
                let reportPayload = buildUnifiedReport()
                let writePB = {
                    writeDumpToPasteboard(text: reportPayload, imageURLs: clipboardImages)
                }
                if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }
                logActionErr(index: 0, digest: "errs", msg: "Unified Clip Dump Report (results + error diagnostics) copied to clipboard.")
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
