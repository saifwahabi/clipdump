import Foundation
import AppKit

func stripOptionalCodeFence(_ raw: String) -> String {
    let lines = raw.components(separatedBy: "\n")
    guard lines.count >= 2 else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
    let first = lines.first!.trimmingCharacters(in: .whitespaces)
    let last = lines.last!.trimmingCharacters(in: .whitespaces)
    if (first.hasPrefix("```") && last.hasPrefix("```")) || (first.hasPrefix("~~~") && last.hasPrefix("~~~")) {
        return lines.dropFirst().dropLast().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
}

func extractCommandText(ctx: FrameContext) -> String {
    let head = ctx.rawRest.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = stripOptionalCodeFence(ctx.body)
    if !head.isEmpty && !body.isEmpty {
        return "\(head)\n\(body)"
    }
    return head.isEmpty ? body : head
}

func isDangerousCommand(_ command: String) -> Bool {
    let low = command.lowercased()
    let patterns = [
        #"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/|~|\$home)(\s|$)"#,
        #"\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/|~|\$home)(\s|$)"#,
        #":\(\)\s*\{\s*:\s*\|\s*:\s*&\s*\}\s*;\s*:"#,
        #"\bmkfs(\.[a-z0-9]+)?\b"#,
        #"\bdd\s+if=/dev/"#,
        #"\bshutdown\b|\breboot\b|\bhalt\b"#
    ]
    for p in patterns {
        if low.range(of: p, options: .regularExpression) != nil {
            return true
        }
    }
    return false
}

func hasShellChaining(_ command: String) -> Bool {
    return command.contains("\n") ||
        command.contains("&&") ||
        command.contains("||") ||
        command.contains(";") ||
        command.contains("|") ||
        command.contains("$(") ||
        command.contains("`")
}

func matchesAllowedPrefixes(_ command: String, prefixes: [String]) -> Bool {
    let cleanPrefixes = prefixes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !cleanPrefixes.isEmpty else { return false }

    if command.contains("$(") || command.contains("`") {
        return false
    }

    let splitter = try! NSRegularExpression(pattern: #"\s*(?:&&|\|\||;|\||\n)\s*"#)
    let ns = command as NSString
    let replaced = splitter.stringByReplacingMatches(in: command, range: NSRange(location: 0, length: ns.length), withTemplate: "\u{001F}")
    let segments = replaced.components(separatedBy: "\u{001F}")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    guard !segments.isEmpty else { return false }
    return segments.allSatisfy { seg in
        cleanPrefixes.contains { prefix in
            seg == prefix || seg.hasPrefix(prefix + " ") || seg.hasPrefix(prefix + "\t")
        }
    }
}

func basePrefixCandidate(for command: String) -> String {
    let tokens = parseShellArgs(command.trimmingCharacters(in: .whitespacesAndNewlines))
    guard let first = tokens.first, !first.isEmpty else { return "" }
    if tokens.count >= 2 && ["npm", "pnpm", "yarn", "cargo", "swift", "git", "python", "python3", "uv", "bun"].contains(first) {
        let sub = tokens[1]
        if !sub.hasPrefix("-") {
            return "\(first) \(sub)"
        }
    }
    return first
}

func authorizeCommand(
    command: String,
    root: URL,
    isTerminal: Bool,
    allowInteractivePrompt: Bool,
    batch: BatchPermissionContext? = nil
) -> (allowed: Bool, reason: String) {
    if isDangerousCommand(command) {
        return (false, "blocked catastrophic command pattern")
    }

    let settings = WorkspaceStore.shared.effectiveSettings(for: root)
    let globalSettings = CommandSettingsStore.shared.settings
    let allowlisted = matchesAllowedPrefixes(command, prefixes: settings.allowedCommandPrefixes)

    switch settings.commandSecurityMode {
    case .auto:
        if globalSettings.notifyOnAutoActions {
            let title = isTerminal ? L10n.t("Terminal Command", "Commande Terminal") : L10n.t("Shell Command", "Commande Shell")
            NativeLifeBridge.postLifeNotification(title: title, body: String(command.prefix(100)))
        }
        return (true, "auto")
    case .allowlist:
        if allowlisted { return (true, "allowlist") }
        return (false, "blocked by Settings (Allowlist Only)")
    case .prompt:
        if allowlisted { return (true, "allowlist") }
        if globalSettings.batchConfirmEnabled && (batch?.isShellApprovedInBatch() == true) {
            batch?.markShellConsumed()
            if globalSettings.notifyOnAutoActions {
                NativeLifeBridge.postLifeNotification(
                    title: L10n.t("Batch Command Allowed", "Commande autorisée (lot)"),
                    body: String(command.prefix(100))
                )
            }
            return (true, "batch-approved")
        }
        guard allowInteractivePrompt else {
            return (false, "requires interactive approval or Settings allowlist")
        }

        let projectName = root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent
        let canAlwaysAllow = !hasShellChaining(command)
        let candidate = canAlwaysAllow ? basePrefixCandidate(for: command) : ""
        let remaining = batch?.peekShellRemaining() ?? 1
        let offerBatch = globalSettings.batchConfirmEnabled && remaining > 1

        let promptBlock: () -> (Bool, String) = {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = isTerminal
                ? L10n.t("Open Command in Terminal?", "Ouvrir la commande dans le Terminal ?")
                : L10n.t("Run Shell Command?", "Exécuter une commande ?")
            let lineCount = max(1, command.components(separatedBy: "\n").count)
            let sizeHint = lineCount > 1
                ? " · \(lineCount) \(L10n.t("lines", "lignes"))"
                : ""
            let previewCmd = command.replacingOccurrences(of: "\n", with: " ; ").trimmingCharacters(in: .whitespaces)
            let shortCmd = previewCmd.count > 96 ? String(previewCmd.prefix(96)) + "…" : previewCmd
            let keyHint = offerBatch
                ? L10n.t("Return: Run · ⌘Return: Allow All · Esc: Cancel", "Entrée : Exécuter · ⌘Entrée : Tout · Échap : Annuler")
                : L10n.t("Return: Run · Esc: Cancel", "Entrée : Exécuter · Échap : Annuler")
            alert.informativeText = "\(shortCmd)\n(\(projectName)\(sizeHint))\n\(keyHint)"

            let boxW: CGFloat = 480
            let estimatedH = CGFloat(lineCount) * 16.5 + 24
            let boxH: CGFloat = min(260, max(72, estimatedH))

            let container = NSView(frame: NSRect(x: 0, y: 0, width: boxW, height: boxH))
            container.wantsLayer = true
            container.layer?.cornerRadius = 8
            container.layer?.borderWidth = 1
            container.layer?.borderColor = NSColor.separatorColor.cgColor
            container.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.10).cgColor

            let cmdScroll = NSScrollView(frame: NSRect(x: 1, y: 1, width: boxW - 2, height: boxH - 2))
            cmdScroll.hasVerticalScroller = true
            cmdScroll.hasHorizontalScroller = true
            cmdScroll.autohidesScrollers = true
            cmdScroll.drawsBackground = false
            cmdScroll.borderType = .noBorder

            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: boxW - 12, height: boxH - 12))
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tv.textColor = .labelColor
            tv.textContainerInset = NSSize(width: 10, height: 8)
            tv.isVerticallyResizable = true
            tv.isHorizontallyResizable = true
            tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            tv.string = command
            cmdScroll.documentView = tv

            container.addSubview(cmdScroll)
            alert.accessoryView = container

            let runBtn = alert.addButton(withTitle: L10n.t("Run", "Exécuter"))
            runBtn.keyEquivalent = "\r"
            var nextTag = 1001
            var batchTag: Int? = nil
            var alwaysTag: Int? = nil
            if offerBatch {
                let bBtn = alert.addButton(withTitle: L10n.t("Allow All (\(remaining))", "Tout autoriser (\(remaining))"))
                bBtn.keyEquivalent = "\r"
                bBtn.keyEquivalentModifierMask = [.command]
                batchTag = nextTag
                nextTag += 1
            }
            if !candidate.isEmpty {
                let aBtn = alert.addButton(withTitle: L10n.t("Always Allow '\(candidate)'", "Toujours autoriser « \(candidate) »"))
                aBtn.keyEquivalent = "a"
                aBtn.keyEquivalentModifierMask = [.command]
                alwaysTag = nextTag
                nextTag += 1
            }
            let cancelBtn = alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
            cancelBtn.keyEquivalent = "\u{1b}"

            alert.layout()
            alert.window.initialFirstResponder = runBtn
            NSApp.activate(ignoringOtherApps: true)
            alert.window.makeKeyAndOrderFront(nil)
            let response = alert.runModal()
            batch?.markShellConsumed()

            if response == .alertFirstButtonReturn {
                return (true, "approved")
            }
            if let bt = batchTag, response.rawValue == bt {
                batch?.approveShellBatch()
                return (true, "batch-approved")
            }
            if let at = alwaysTag, response.rawValue == at {
                WorkspaceStore.shared.addAllowedPrefix(candidate, for: root)
                return (true, "allowed+saved")
            }
            return (false, "cancelled by user")
        }

        if Thread.isMainThread {
            return promptBlock()
        } else {
            var res: (Bool, String) = (false, "cancelled")
            DispatchQueue.main.sync {
                res = promptBlock()
            }
            return res
        }
    }
}

func runHeadlessCommand(root: URL, command: String, timeout: TimeInterval) -> (exitCode: Int32, output: String, timedOut: Bool) {
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", command]

    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe

    let doneSem = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in
        doneSem.signal()
    }

    do {
        try p.run()
    } catch {
        return (1, "failed to launch /bin/zsh: \(error)", false)
    }

    let ioGroup = DispatchGroup()
    var outData = Data()
    var errData = Data()

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        ioGroup.leave()
    }

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        ioGroup.leave()
    }

    var timedOut = false
    if doneSem.wait(timeout: .now() + max(1.0, timeout)) == .timedOut {
        timedOut = true
        p.terminate()
        _ = doneSem.wait(timeout: .now() + 2.0)
    }

    ioGroup.wait()

    let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
    let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""

    var combinedParts: [String] = []
    if !outStr.isEmpty { combinedParts.append(outStr) }
    if !errStr.isEmpty { combinedParts.append("[stderr]\n\(errStr)") }
    if timedOut { combinedParts.append("[terminated after \(Int(timeout))s timeout]") }

    let maxChars = 24_000
    var combined = combinedParts.joined(separator: "\n\n")
    if combined.count > maxChars {
        combined = String(combined.prefix(maxChars)) + "\n\n... [truncated]"
    }

    return (timedOut ? 124 : p.terminationStatus, combined, timedOut)
}

func escapeAppleScriptString(_ s: String) -> String {
    return s
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

func shellSingleQuote(_ s: String) -> String {
    return "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

func resolveTerminalApp(preference: TerminalAppChoice) -> String {
    if preference != .auto {
        return preference.rawValue
    }
    let runningApps = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() })
    if runningApps.contains("ghostty") { return "Ghostty" }
    if runningApps.contains("iterm2") || runningApps.contains("iterm") { return "iTerm" }
    if runningApps.contains("warp") { return "Warp" }
    return "Terminal"
}

func launchCommandInTerminal(root: URL, command: String, preference: TerminalAppChoice) -> (ok: Bool, appName: String, error: String) {
    let appName = resolveTerminalApp(preference: preference)
    let fullShellCmd = "cd \(shellSingleQuote(root.path)) && \(command)"

    if appName == "Terminal" {
        let script = """
        tell application "Terminal"
            activate
            do script "\(escapeAppleScriptString(fullShellCmd))"
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let errPipe = Pipe()
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return (true, "Terminal.app", "")
            }
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "osascript error"
            return (false, "Terminal.app", errStr.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (false, "Terminal.app", "\(error)")
        }
    }

    if appName == "iTerm" {
        let script = """
        tell application "iTerm"
            activate
            if (count of windows) = 0 then
                create window with default profile
            else
                tell current window to create tab with default profile
            end if
            tell current session of current window
                write text "\(escapeAppleScriptString(fullShellCmd))"
            end tell
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let errPipe = Pipe()
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 {
                return (true, "iTerm2", "")
            }
        } catch {}
    }

    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("clipboard-router-\(UUID().uuidString.prefix(8)).command")
    let scriptBody = "#!/bin/zsh\nset -e\ncd \(shellSingleQuote(root.path))\n\(command)\n"
    do {
        try scriptBody.write(to: tempURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempURL.path)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", appName, tempURL.path]
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus == 0 {
            return (true, appName, "")
        }
        return (false, appName, "failed to open \(appName)")
    } catch {
        return (false, appName, "\(error)")
    }
}
