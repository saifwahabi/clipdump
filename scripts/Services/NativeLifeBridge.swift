import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

enum NativeLifeBridge {
    static func runProcess(_ executable: String, args: [String], timeout: TimeInterval = 20) -> (ok: Bool, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do { try p.run() } catch { return (false, "", "\(error)") }

        var outData = Data()
        var errData = Data()
        let grp = DispatchGroup()
        grp.enter(); DispatchQueue.global(qos: .utility).async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); grp.leave() }
        grp.enter(); DispatchQueue.global(qos: .utility).async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); grp.leave() }

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = sem.wait(timeout: .now() + 2)
            grp.wait()
            return (false, "", "timed out after \(Int(timeout))s")
        }
        grp.wait()
        let out = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let err = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (p.terminationStatus == 0, out, err)
    }

    static func runAppleScript(_ script: String) -> (ok: Bool, out: String, err: String) {
        return runProcess("/usr/bin/osascript", args: ["-e", script], timeout: 25)
    }

    static func authorizeAIAction(
        category: AIPermissionCategory,
        title: String,
        subtitle: String,
        body: String,
        confirmLabel: String,
        allowInteractive: Bool,
        isWarning: Bool = false,
        batch: BatchPermissionContext? = nil
    ) -> (allowed: Bool, reason: String) {
        let store = CommandSettingsStore.shared
        let mode = store.permissionMode(for: category)
        let batchEnabled = store.settings.batchConfirmEnabled
        let notifyEnabled = store.settings.notifyOnAutoActions

        switch mode {
        case .block:
            batch?.markConsumed(for: category)
            return (false, "blocked by Permissions (\(category.displayTitle))")
        case .allow:
            batch?.markConsumed(for: category)
            return (true, "allowed")
        case .notify:
            batch?.markConsumed(for: category)
            if notifyEnabled {
                let firstLine = body.components(separatedBy: "\n").first ?? subtitle
                postLifeNotification(title: category.displayTitle, body: firstLine)
            }
            return (true, "notify")
        case .ask:
            if batchEnabled && (batch?.isApprovedInBatch(category) == true) {
                batch?.markConsumed(for: category)
                if notifyEnabled {
                    let firstLine = body.components(separatedBy: "\n").first ?? subtitle
                    postLifeNotification(title: "\(category.displayTitle) (batch)", body: firstLine)
                }
                return (true, "batch-approved")
            }
            let remaining = batch?.peekRemaining(for: category) ?? 1
            let ok = confirmWithScrollablePreview(
                title: title,
                subtitle: subtitle,
                body: body,
                confirmLabel: confirmLabel,
                allowInteractive: allowInteractive,
                isWarning: isWarning,
                category: category,
                remainingInBatch: remaining,
                batch: batch
            )
            batch?.markConsumed(for: category)
            return ok ? (true, "approved") : (false, "cancelled by user")
        }
    }

    static func confirmWithScrollablePreview(
        title: String,
        subtitle: String,
        body: String,
        confirmLabel: String,
        allowInteractive: Bool,
        isWarning: Bool = false,
        category: AIPermissionCategory? = nil,
        remainingInBatch: Int = 1,
        batch: BatchPermissionContext? = nil
    ) -> Bool {
        guard allowInteractive else { return false }
        let offerBatch = CommandSettingsStore.shared.settings.batchConfirmEnabled && remainingInBatch > 1 && category != nil

        let runBlock: () -> Bool = {
            let alert = NSAlert()
            alert.alertStyle = isWarning ? .warning : .informational
            alert.messageText = title
            let keyHint: String
            if offerBatch {
                keyHint = L10n.t("Return: Once · ⌘Return: Allow All · ⌘A: Always Notify · Esc: Cancel", "Entrée : 1× · ⌘Entrée : Tout · ⌘A : Toujours · Échap : Annuler")
            } else if category != nil {
                keyHint = L10n.t("Return: Allow · ⌘A: Always Notify · Esc: Cancel", "Entrée : Autoriser · ⌘A : Toujours · Échap : Annuler")
            } else {
                keyHint = L10n.t("Return: Allow · Esc: Cancel", "Entrée : Autoriser · Échap : Annuler")
            }
            alert.informativeText = subtitle.isEmpty ? keyHint : "\(subtitle)\n\(keyHint)"

            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lineCount = max(1, body.components(separatedBy: "\n").count)
                let boxW: CGFloat = 480
                let boxH: CGFloat = min(260, max(68, CGFloat(lineCount) * 16.5 + 22))
                let container = NSView(frame: NSRect(x: 0, y: 0, width: boxW, height: boxH))
                container.wantsLayer = true
                container.layer?.cornerRadius = 8
                container.layer?.borderWidth = 1
                container.layer?.borderColor = NSColor.separatorColor.cgColor
                container.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isLightThemeActive() ? 0.045 : 0.10).cgColor

                let scroll = NSScrollView(frame: NSRect(x: 1, y: 1, width: boxW - 2, height: boxH - 2))
                scroll.hasVerticalScroller = true
                scroll.hasHorizontalScroller = true
                scroll.autohidesScrollers = true
                scroll.drawsBackground = false
                scroll.borderType = .noBorder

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
                tv.string = body
                scroll.documentView = tv
                container.addSubview(scroll)
                alert.accessoryView = container
            }

            let primaryBtn = alert.addButton(withTitle: confirmLabel)
            primaryBtn.keyEquivalent = "\r"
            var nextTag = 1001
            var batchTag: Int? = nil
            var alwaysTag: Int? = nil

            if offerBatch {
                let bBtn = alert.addButton(withTitle: L10n.t("Allow All (\(remainingInBatch))", "Tout autoriser (\(remainingInBatch))"))
                bBtn.keyEquivalent = "\r"
                bBtn.keyEquivalentModifierMask = [.command]
                batchTag = nextTag
                nextTag += 1
            }
            if category != nil {
                let aBtn = alert.addButton(withTitle: L10n.t("Always Notify", "Toujours notifier"))
                aBtn.keyEquivalent = "a"
                aBtn.keyEquivalentModifierMask = [.command]
                alwaysTag = nextTag
                nextTag += 1
            }
            let cancelBtn = alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
            cancelBtn.keyEquivalent = "\u{1b}"

            alert.layout()
            alert.window.initialFirstResponder = primaryBtn
            NSApp.activate(ignoringOtherApps: true)
            alert.window.makeKeyAndOrderFront(nil)
            let response = alert.runModal()

            if response == .alertFirstButtonReturn {
                return true
            }
            if let bt = batchTag, response.rawValue == bt, let cat = category {
                batch?.approveBatch(for: cat)
                return true
            }
            if let at = alwaysTag, response.rawValue == at, let cat = category {
                CommandSettingsStore.shared.setPermissionMode(.notify, for: cat)
                if CommandSettingsStore.shared.settings.notifyOnAutoActions {
                    postLifeNotification(title: L10n.t("Permission Updated", "Permission mise à jour"), body: "\(cat.displayTitle) → Notify")
                }
                return true
            }
            return false
        }
        if Thread.isMainThread { return runBlock() }
        var approved = false
        DispatchQueue.main.sync { approved = runBlock() }
        return approved
    }

    static func parseKeyValueBody(_ body: String) -> [String: String] {
        var map: [String: String] = [:]
        var lastKey: String? = nil
        for rawLine in body.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let colon = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                if ["title", "start", "end", "duration", "calendar", "location", "notes", "due", "list", "priority", "done"].contains(k) {
                    let v = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    map[k] = v
                    lastKey = k
                    continue
                }
            }
            if lastKey == "notes" {
                map["notes"] = (map["notes"] ?? "") + "\n" + rawLine
            }
        }
        return map
    }

    static func requestEventsAccess(_ store: EKEventStore) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToEvents { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .event) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func requestRemindersAccess(_ store: EKEventStore) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToReminders { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .reminder) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func requestContactsAccess(_ store: CNContactStore) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        store.requestAccess(for: .contacts) { ok, _ in granted = ok; sem.signal() }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func parseDateFlexible(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = s.lowercased()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        if low == "today" || low == "aujourd'hui" { return today }
        if low == "tomorrow" || low == "demain" { return cal.date(byAdding: .day, value: 1, to: today) }

        for (prefix, dayOffset) in [("today ", 0), ("aujourd'hui ", 0), ("tomorrow ", 1), ("demain ", 1)] {
            if low.hasPrefix(prefix), let base = cal.date(byAdding: .day, value: dayOffset, to: today) {
                let timePart = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                let tParts = timePart.components(separatedBy: ":").compactMap { Int($0) }
                if tParts.count >= 2 {
                    return cal.date(bySettingHour: tParts[0], minute: tParts[1], second: 0, of: base)
                }
            }
        }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    static func resolveDateRange(_ raw: String, defaultDays: Int = 7) -> (start: Date, end: Date, label: String) {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let q = clean.lowercased()

        if clean.contains("..") {
            let parts = clean.components(separatedBy: "..").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let d1 = parseDateFlexible(parts[0]), let d2 = parseDateFlexible(parts[1]) {
                let s = cal.startOfDay(for: d1)
                let e = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: d2))!
                return (s, max(s.addingTimeInterval(3600), e), clean)
            }
        }
        if q.isEmpty || q == "today" || q == "aujourd'hui" {
            return (todayStart, cal.date(byAdding: .day, value: 1, to: todayStart)!, "today")
        }
        if q == "tomorrow" || q == "demain" {
            let s = cal.date(byAdding: .day, value: 1, to: todayStart)!
            return (s, cal.date(byAdding: .day, value: 1, to: s)!, "tomorrow")
        }
        if q.hasSuffix("d"), let days = Int(q.dropLast()), days > 0 && days <= 180 {
            return (todayStart, cal.date(byAdding: .day, value: days, to: todayStart)!, "next \(days)d")
        }
        if let d = parseDateFlexible(clean) {
            let s = cal.startOfDay(for: d)
            return (s, cal.date(byAdding: .day, value: 1, to: s)!, clean)
        }
        return (todayStart, cal.date(byAdding: .day, value: defaultDays, to: todayStart)!, "next \(defaultDays)d")
    }

}
