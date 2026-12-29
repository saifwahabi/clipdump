import Foundation
import AppKit

struct CommandStep {
    let label: String
    let command: String
}

struct ParsedCommandSpec {
    let label: String
    let command: String
    let steps: [CommandStep]
    let continueOnError: Bool
    let runtimeLabel: String
    let interpreterExe: String
    let interpreterArgs: [String]
    let scriptExt: String
    let runAsFile: Bool
    let workDir: URL
    let relativeCwd: String
    let timeoutSeconds: TimeInterval?
    let extraEnv: [String: String]
    let forceCopy: Bool
    let forceQuiet: Bool
    let allowFail: Bool
    let parseError: String
}

struct CommandRunResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let output: String
    let timedOut: Bool
    let elapsedMs: Int
}

func stripOptionalCodeFenceWithLang(_ raw: String) -> (code: String, lang: String, wasFenced: Bool) {
    let lines = raw.components(separatedBy: "\n")
    guard lines.count >= 2 else {
        return (raw.trimmingCharacters(in: .whitespacesAndNewlines), "", false)
    }
    let firstTrimmed = lines.first!.trimmingCharacters(in: .whitespaces)
    let fenceChars = firstTrimmed.prefix { $0 == "`" || $0 == "~" }
    guard fenceChars.count >= 3 else {
        return (raw.trimmingCharacters(in: .whitespacesAndNewlines), "", false)
    }
    let fChar = fenceChars.first!
    let fLen = fenceChars.count
    let lang = String(firstTrimmed.dropFirst(fLen)).trimmingCharacters(in: .whitespaces).lowercased()
    let lastTrimmed = lines.last!.trimmingCharacters(in: .whitespaces)
    let closesCleanly = lastTrimmed.count >= fLen && lastTrimmed.allSatisfy { $0 == fChar }
    guard closesCleanly else {
        return (raw.trimmingCharacters(in: .whitespacesAndNewlines), "", false)
    }
    let inner = lines.dropFirst().dropLast().joined(separator: "\n")
    return (inner.trimmingCharacters(in: .newlines), lang, true)
}

func stripOptionalCodeFence(_ raw: String) -> String {
    return stripOptionalCodeFenceWithLang(raw).code.trimmingCharacters(in: .whitespacesAndNewlines)
}

func extractCommandText(ctx: FrameContext) -> String {
    let head = ctx.rawRest.trimmingCharacters(in: .whitespacesAndNewlines)
    let body = stripOptionalCodeFence(ctx.body)
    if !head.isEmpty && !body.isEmpty {
        return "\(head)\n\(body)"
    }
    return head.isEmpty ? body : head
}

private func resolveCommandRuntime(_ rawLang: String) -> (label: String, exe: String, args: [String], ext: String, runAsFile: Bool)? {
    switch rawLang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "", "sh", "zsh", "shell":
        return ("zsh", "/bin/zsh", ["-lc"], "zsh", false)
    case "bash":
        return ("bash", "/bin/bash", ["-lc"], "sh", false)
    case "py", "python", "python3":
        return ("python3", "/usr/bin/env", ["python3"], "py", true)
    case "js", "node", "mjs", "javascript":
        return ("node", "/usr/bin/env", ["node"], "js", true)
    case "swift":
        return ("swift", "/usr/bin/env", ["swift"], "swift", true)
    default:
        return nil
    }
}

private func resolveSafeWorkDir(root: URL, rawCwd: String) -> (url: URL, rel: String)? {
    let clean = rawCwd.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty, clean != "." else { return (root, ".") }
    if clean.hasPrefix("/") || clean.hasPrefix("~") { return nil }
    let parts = clean.components(separatedBy: "/").filter { !$0.isEmpty }
    if parts.contains("..") { return nil }
    let candidate = root.appendingPathComponent(parts.joined(separator: "/"), isDirectory: true).standardizedFileURL
    let stdRoot = root.standardizedFileURL.path
    guard candidate.path == stdRoot || candidate.path.hasPrefix(stdRoot + "/") else { return nil }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else { return nil }
    return (candidate, parts.joined(separator: "/"))
}

private func parseCommandFlags(rawRest: String, tag: String) -> (cleanRest: String, forceCopy: Bool, forceQuiet: Bool, allowFail: Bool, stepMode: Bool, scriptMode: Bool, continueOnError: Bool, timeoutSeconds: TimeInterval?) {
    var forceCopy = false
    var forceQuiet = false
    var allowFail = false
    var stepMode = false
    var scriptMode = false
    var continueOnError = false
    var timeoutSeconds: TimeInterval? = nil

    func applyToken(_ rawTok: String) {
        let low = rawTok.trimmingCharacters(in: CharacterSet(charactersIn: "[]# \t")).lowercased()
        if low == "copy" || low == "copier" { forceCopy = true }
        else if low == "quiet" || low == "nocopy" || low == "no-copy" { forceQuiet = true }
        else if low == "allow-fail" || low == "allowfail" || low == "ignore-exit" { allowFail = true }
        else if low == "steps" || low == "batch" { stepMode = true }
        else if low == "script" || low == "raw-script" { scriptMode = true }
        else if low == "continue" || low == "keep-going" || low == "keepgoing" { continueOnError = true }
        else if low.hasPrefix("timeout="), let val = Double(low.dropFirst("timeout=".count)), val > 0 {
            timeoutSeconds = min(600, max(1, val))
        }
    }

    if !tag.isEmpty {
        for tok in tag.components(separatedBy: CharacterSet.whitespacesAndNewlines) where !tok.isEmpty {
            applyToken(tok)
        }
    }

    var clean = rawRest
    let rx = try! NSRegularExpression(pattern: #"(?i)(?:^|\s)\[?#?(copy|copier|quiet|nocopy|no-copy|allow-fail|allowfail|ignore-exit|steps|batch|script|raw-script|continue|keep-going|keepgoing|timeout=[0-9]+(?:\.[0-9]+)?)\]?(?=\s|$)"#)
    let matches = rx.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).reversed()
    for m in matches {
        let fullStr = (clean as NSString).substring(with: m.range).trimmingCharacters(in: .whitespaces)
        // Require either leading '#' or '[#' so normal words like "copy" in a label aren't stripped
        guard fullStr.hasPrefix("#") || fullStr.hasPrefix("[#") else { continue }
        if m.range(at: 1).location != NSNotFound {
            applyToken((clean as NSString).substring(with: m.range(at: 1)))
        }
        if let r = Range(m.range, in: clean) {
            clean.removeSubrange(r)
        }
    }
    return (clean.trimmingCharacters(in: .whitespacesAndNewlines), forceCopy, forceQuiet, allowFail, stepMode, scriptMode, continueOnError, timeoutSeconds)
}

// ── Line-Step Detection ──
// Returns true when a shell block uses control flow, continuations, heredocs,
// or state mutations (cd/export/var=) so it executes safely as a single script.
private func is_stateful_or_multiline_shell(_ command_text: String) -> Bool {
    let shell_lines = command_text.components(separatedBy: "\n")
    let stateful_prefix_rx = try! NSRegularExpression(pattern: #"^(?:cd|pushd|popd|export|unset|alias|source|\.|if|then|elif|else|fi|for|while|until|do|done|case|esac|function)\b"#)
    let assign_rx = try! NSRegularExpression(pattern: #"^[A-Za-z_][A-Za-z0-9_]*="#)

    for raw_line in shell_lines {
        let trimmed_line = raw_line.trimmingCharacters(in: .whitespaces)
        if trimmed_line.isEmpty || trimmed_line.hasPrefix("#") { continue }
        if trimmed_line.hasSuffix("\\") || trimmed_line.contains("<<") { return true }
        if trimmed_line.hasSuffix("{") || trimmed_line == "}" || trimmed_line.hasPrefix("} ") { return true }
        let ns_line = trimmed_line as NSString
        let full_range = NSRange(location: 0, length: ns_line.length)
        if stateful_prefix_rx.firstMatch(in: trimmed_line, range: full_range) != nil { return true }
        if assign_rx.firstMatch(in: trimmed_line, range: full_range) != nil { return true }
    }
    return false
}

private func parseStepLine(_ arg: String) -> CommandStep? {
    let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let pipe = trimmed.firstIndex(of: "|") {
        let left = String(trimmed[..<pipe]).trimmingCharacters(in: .whitespaces)
        let right = String(trimmed[trimmed.index(after: pipe)...]).trimmingCharacters(in: .whitespaces)
        if !right.isEmpty {
            let lbl = left.isEmpty ? String(right.prefix(48)) : left
            return CommandStep(label: lbl, command: right)
        }
    }
    let lbl = trimmed.count > 48 ? String(trimmed.prefix(48)) + "…" : trimmed
    return CommandStep(label: lbl, command: trimmed)
}

func parseCommandSpec(ctx: FrameContext) -> ParsedCommandSpec {
    let flagRes = parseCommandFlags(rawRest: ctx.rawRest, tag: ctx.tag)
    let head = flagRes.cleanRest
    let rawBodyLines = ctx.body.components(separatedBy: "\n")

    var cwdRaw = ""
    var runtimeOverride = ""
    var timeoutSeconds = flagRes.timeoutSeconds
    var extraEnv: [String: String] = [:]
    var allowFail = flagRes.allowFail
    var forceCopy = flagRes.forceCopy
    var forceQuiet = flagRes.forceQuiet
    var forceScriptMode = flagRes.scriptMode
    var forceStepMode = flagRes.stepMode
    var continueOnError = flagRes.continueOnError
    var explicitSteps: [CommandStep] = []
    var scriptLines: [String] = []
    var bodyStarted = false

    let blockedEnvPrefixes = ["DYLD_", "LD_"]
    let blockedEnvExact: Set<String> = ["PATH", "IFS", "BASH_ENV", "ENV", "SHELLOPTS"]

    for line in rawBodyLines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !bodyStarted {
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                bodyStarted = true
                scriptLines.append(line)
                continue
            }
            if let colon = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if k == "cwd" || k == "dir" {
                    cwdRaw = v; continue
                } else if k == "timeout" {
                    let num = v.replacingOccurrences(of: "s", with: "").trimmingCharacters(in: .whitespaces)
                    if let d = Double(num), d > 0 { timeoutSeconds = min(600, max(1, d)) }
                    continue
                } else if k == "lang" || k == "runtime" || k == "shell" {
                    runtimeOverride = v; continue
                } else if k == "copy" {
                    let b = ["true", "1", "yes", "oui"].contains(v.lowercased())
                    if b { forceCopy = true } else { forceQuiet = true }
                    continue
                } else if k == "allow_fail" || k == "allow-fail" {
                    allowFail = ["true", "1", "yes", "oui"].contains(v.lowercased())
                    continue
                } else if k == "mode" {
                    let mode_low = v.lowercased()
                    if mode_low == "script" { forceScriptMode = true }
                    else if mode_low == "steps" { forceStepMode = true }
                    continue
                } else if k == "continue" || k == "continue_on_error" || k == "keep_going" {
                    continueOnError = ["true", "1", "yes", "oui"].contains(v.lowercased())
                    continue
                } else if k == "step" || k == "cmd" || k == "run" {
                    if let step = parseStepLine(v) { explicitSteps.append(step) }
                    continue
                } else if k == "env", let eq = v.firstIndex(of: "=") {
                    let ek = String(v[..<eq]).trimmingCharacters(in: .whitespaces)
                    let ev = String(v[v.index(after: eq)...])
                    let up = ek.uppercased()
                    let isSafeKey = ek.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
                        && !blockedEnvExact.contains(up)
                        && !blockedEnvPrefixes.contains(where: { up.hasPrefix($0) })
                    if isSafeKey { extraEnv[ek] = ev }
                    continue
                }
            }
            bodyStarted = true
        }
        // Allow trailing `step:` lines cleanly too
        if !explicitSteps.isEmpty, let colon = trimmed.firstIndex(of: ":") {
            let k = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if k == "step" || k == "cmd" || k == "run" {
                if let step = parseStepLine(v) { explicitSteps.append(step) }
                continue
            }
        }
        scriptLines.append(line)
    }

    let fencedBody = stripOptionalCodeFenceWithLang(scriptLines.joined(separator: "\n"))
    let bodyCode = fencedBody.code
    let detectedLang = !runtimeOverride.isEmpty ? runtimeOverride : fencedBody.lang

    let runtime = resolveCommandRuntime(detectedLang)
    guard let rt = runtime else {
        return ParsedCommandSpec(
            label: head, command: "", steps: [], continueOnError: continueOnError, runtimeLabel: detectedLang,
            interpreterExe: "", interpreterArgs: [], scriptExt: "", runAsFile: false,
            workDir: ctx.root, relativeCwd: ".", timeoutSeconds: timeoutSeconds,
            extraEnv: extraEnv, forceCopy: forceCopy, forceQuiet: forceQuiet, allowFail: allowFail,
            parseError: "unsupported runtime '\(detectedLang)' (use sh, zsh, bash, python3, node, swift)"
        )
    }

    guard let safeCwd = resolveSafeWorkDir(root: ctx.root, rawCwd: cwdRaw) else {
        return ParsedCommandSpec(
            label: head, command: "", steps: [], continueOnError: continueOnError, runtimeLabel: rt.label,
            interpreterExe: rt.exe, interpreterArgs: rt.args, scriptExt: rt.ext, runAsFile: rt.runAsFile,
            workDir: ctx.root, relativeCwd: cwdRaw, timeoutSeconds: timeoutSeconds,
            extraEnv: extraEnv, forceCopy: forceCopy, forceQuiet: forceQuiet, allowFail: allowFail,
            parseError: "invalid or unsafe cwd '\(cwdRaw)' (must be an existing relative folder inside workspace)"
        )
    }

    if !explicitSteps.isEmpty {
        let joined = explicitSteps.map { $0.command }.joined(separator: "\n")
        return ParsedCommandSpec(
            label: head, command: joined, steps: explicitSteps, continueOnError: continueOnError,
            runtimeLabel: rt.label, interpreterExe: rt.exe, interpreterArgs: rt.args,
            scriptExt: rt.ext, runAsFile: false, workDir: safeCwd.url, relativeCwd: safeCwd.rel,
            timeoutSeconds: timeoutSeconds, extraEnv: extraEnv, forceCopy: forceCopy,
            forceQuiet: forceQuiet, allowFail: allowFail, parseError: ""
        )
    }

    let hasStructuredBody = fencedBody.wasFenced || !cwdRaw.isEmpty || !runtimeOverride.isEmpty || !extraEnv.isEmpty || timeoutSeconds != flagRes.timeoutSeconds
    let label: String
    let command: String
    if !bodyCode.isEmpty && hasStructuredBody {
        label = head
        command = bodyCode
    } else if !head.isEmpty && !bodyCode.isEmpty {
        label = ""
        command = "\(head)\n\(bodyCode)"
    } else {
        label = ""
        command = head.isEmpty ? bodyCode : head
    }

    let cleanCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
    var steps: [CommandStep] = []
    if !rt.runAsFile && !forceScriptMode {
        let raw_lines = cleanCmd.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        if forceStepMode || (raw_lines.count >= 2 && !is_stateful_or_multiline_shell(cleanCmd)) {
            steps = raw_lines.compactMap { parseStepLine($0) }
        }
    }

    return ParsedCommandSpec(
        label: label,
        command: cleanCmd,
        steps: steps,
        continueOnError: continueOnError,
        runtimeLabel: rt.label,
        interpreterExe: rt.exe,
        interpreterArgs: rt.args,
        scriptExt: rt.ext,
        runAsFile: rt.runAsFile,
        workDir: safeCwd.url,
        relativeCwd: safeCwd.rel,
        timeoutSeconds: timeoutSeconds,
        extraEnv: extraEnv,
        forceCopy: forceCopy,
        forceQuiet: forceQuiet,
        allowFail: allowFail,
        parseError: ""
    )
}

func formatCommandPreview(label: String, command: String) -> String {
    if !label.isEmpty { return String(label.prefix(90)) }
    let lines = command.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard let first = lines.first else { return "" }
    let clipped = first.count > 72 ? String(first.prefix(72)) + "…" : first
    return lines.count > 1 ? "\(clipped) (+\(lines.count - 1) lines)" : clipped
}

func isDangerousCommand(_ command: String) -> Bool {
    let low = command.lowercased()
    let patterns = [
        #"\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(/|~|\$home|\.|\*)(\s|$)"#,
        #"\brm\s+-[a-z]*f[a-z]*r[a-z]*\s+(/|~|\$home|\.|\*)(\s|$)"#,
        #"\bsudo\s+rm\b"#,
        #"\bgit\s+reset\s+--hard\b"#,
        #"\bgit\s+push\b[^\n]*(--force|-f)\b"#,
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

private func splitShellSegmentsQuoteAware(_ command: String) -> (segments: [String], hasChaining: Bool, hasRedirectOrSub: Bool) {
    var segments: [String] = []
    var current = ""
    var inSingle = false
    var inDouble = false
    var escaped = false
    var hasChaining = false
    var hasRedirectOrSub = false
    let chars = Array(command)
    var i = 0

    while i < chars.count {
        let ch = chars[i]
        let next = i + 1 < chars.count ? chars[i + 1] : Character("\0")
        if escaped {
            current.append(ch); escaped = false; i += 1; continue
        }
        if ch == "\\" && !inSingle {
            current.append(ch); escaped = true; i += 1; continue
        }
        if ch == "'" && !inDouble {
            inSingle.toggle(); current.append(ch); i += 1; continue
        }
        if ch == "\"" && !inSingle {
            inDouble.toggle(); current.append(ch); i += 1; continue
        }
        if !inSingle {
            if ch == "`" || (ch == "$" && next == "(") {
                hasChaining = true
                hasRedirectOrSub = true
            }
        }
        if !inSingle && !inDouble {
            if ch == ">" {
                hasRedirectOrSub = true
            }
            if ch == "\n" || ch == ";" || ch == "|" || (ch == "&" && next == "&") {
                hasChaining = true
                let seg = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !seg.isEmpty { segments.append(seg) }
                current = ""
                if (ch == "&" && next == "&") || (ch == "|" && next == "|") { i += 2 } else { i += 1 }
                continue
            }
        }
        current.append(ch)
        i += 1
    }
    let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
    if !tail.isEmpty { segments.append(tail) }
    return (segments, hasChaining, hasRedirectOrSub)
}

func hasShellChaining(_ command: String) -> Bool {
    let parsed = splitShellSegmentsQuoteAware(command)
    return parsed.hasChaining || parsed.hasRedirectOrSub
}

func matchesAllowedPrefixes(_ command: String, prefixes: [String]) -> Bool {
    let cleanPrefixes = prefixes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !cleanPrefixes.isEmpty else { return false }

    let parsed = splitShellSegmentsQuoteAware(command)
    if parsed.hasRedirectOrSub || parsed.segments.isEmpty {
        return false
    }
    return parsed.segments.allSatisfy { seg in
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

func runHeadlessCommandDetailed(
    root: URL,
    command: String,
    timeout: TimeInterval,
    interpreterExe: String = "/bin/zsh",
    interpreterArgs: [String] = ["-lc"],
    scriptExt: String = "zsh",
    runAsFile: Bool = false,
    extraEnv: [String: String] = [:]
) -> CommandRunResult {
    let startTime = Date()
    let p = Process()
    p.currentDirectoryURL = root
    p.executableURL = URL(fileURLWithPath: interpreterExe)

    var tempScript: URL? = nil
    if runAsFile {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipdump-cmd-\(UUID().uuidString.prefix(8)).\(scriptExt)")
        do {
            try (command + "\n").write(to: tmp, atomically: true, encoding: .utf8)
            tempScript = tmp
        } catch {
            return CommandRunResult(exitCode: 1, stdout: "", stderr: "failed to write temp script: \(error)", output: "failed to write temp script: \(error)", timedOut: false, elapsedMs: 0)
        }
        p.arguments = interpreterArgs + [tmp.path]
    } else {
        p.arguments = interpreterArgs + [command]
    }
    defer {
        if let tmp = tempScript {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    if !extraEnv.isEmpty {
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extraEnv { env[k] = v }
        p.environment = env
    }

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
        let msg = "failed to launch \(interpreterExe): \(error)"
        return CommandRunResult(exitCode: 1, stdout: "", stderr: msg, output: msg, timedOut: false, elapsedMs: 0)
    }

    let ioGroup = DispatchGroup()
    let ioLock = NSLock()
    var outData = Data()
    var errData = Data()

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        let d = outPipe.fileHandleForReading.readDataToEndOfFile()
        ioLock.lock(); outData = d; ioLock.unlock()
        ioGroup.leave()
    }

    ioGroup.enter()
    DispatchQueue.global(qos: .utility).async {
        let d = errPipe.fileHandleForReading.readDataToEndOfFile()
        ioLock.lock(); errData = d; ioLock.unlock()
        ioGroup.leave()
    }

    var timedOut = false
    if doneSem.wait(timeout: .now() + max(1.0, timeout)) == .timedOut {
        timedOut = true
        p.terminate()
        if doneSem.wait(timeout: .now() + 1.5) == .timedOut {
            kill(p.processIdentifier, SIGKILL)
            _ = doneSem.wait(timeout: .now() + 1.0)
        }
    }

    // Avoid hanging forever if a forked child inherited stdout/stderr pipes
    _ = ioGroup.wait(timeout: .now() + 1.5)
    try? outPipe.fileHandleForReading.close()
    try? errPipe.fileHandleForReading.close()

    ioLock.lock()
    let outRaw = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
    let errRaw = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
    ioLock.unlock()

    let elapsedMs = max(0, Int(Date().timeIntervalSince(startTime) * 1000))
    let maxChars = 24_000
    let outStr = outRaw.count > maxChars ? String(outRaw.prefix(maxChars)) + "\n... [truncated]" : outRaw
    let errStr = errRaw.count > maxChars ? String(errRaw.prefix(maxChars)) + "\n... [truncated]" : errRaw

    var combinedParts: [String] = []
    if !outStr.isEmpty { combinedParts.append(outStr) }
    if !errStr.isEmpty { combinedParts.append("[stderr]\n\(errStr)") }
    if timedOut { combinedParts.append("[terminated after \(Int(timeout))s timeout]") }
    let combined = combinedParts.joined(separator: "\n\n")

    return CommandRunResult(
        exitCode: timedOut ? 124 : p.terminationStatus,
        stdout: outStr,
        stderr: errStr,
        output: combined,
        timedOut: timedOut,
        elapsedMs: elapsedMs
    )
}

func runHeadlessCommand(root: URL, command: String, timeout: TimeInterval) -> (exitCode: Int32, output: String, timedOut: Bool) {
    let res = runHeadlessCommandDetailed(root: root, command: command, timeout: timeout)
    return (res.exitCode, res.output, res.timedOut)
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
