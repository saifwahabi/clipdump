import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

enum NativeLifeBridge {
    static let sharedEventStore = EKEventStore()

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
        let allowedKeys: Set<String> = [
            "title", "name", "start", "end", "duration", "calendar", "location", "notes",
            "due", "list", "priority", "done",
            "exclude", "only", "include_all_day", "span",
            "buffer", "alert", "all_day", "repeat", "days", "until", "count",
            "color", "source", "chunk", "default_duration", "prefer", "scope"
        ]
        for rawLine in body.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let colon = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                if allowedKeys.contains(k) {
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
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            if status == .fullAccess || status == .authorized { return true }
            if status == .denied || status == .restricted { return false }
        } else {
            if status == .authorized { return true }
            if status == .denied || status == .restricted { return false }
        }
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToEvents { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .event) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func requestRemindersAccess(_ store: EKEventStore) -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) {
            if status == .fullAccess || status == .authorized { return true }
            if status == .denied || status == .restricted { return false }
        } else {
            if status == .authorized { return true }
            if status == .denied || status == .restricted { return false }
        }
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToReminders { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .reminder) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func requestContactsAccess(_ store: CNContactStore) -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if status == .denied || status == .restricted { return false }
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        store.requestAccess(for: .contacts) { ok, _ in granted = ok; sem.signal() }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    static func dateHasExplicitTime(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.range(of: #"\b\d{1,2}:\d{2}\b"#, options: .regularExpression) != nil
    }

    private static let weekdayMap: [String: Int] = [
        "sunday": 1, "sun": 1, "dimanche": 1, "dim": 1,
        "monday": 2, "mon": 2, "lundi": 2, "lun": 2,
        "tuesday": 3, "tue": 3, "tues": 3, "mardi": 3, "mar": 3,
        "wednesday": 4, "wed": 4, "mercredi": 4, "mer": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "jeudi": 5, "jeu": 5,
        "friday": 6, "fri": 6, "vendredi": 6, "ven": 6,
        "saturday": 7, "sat": 7, "samedi": 7, "sam": 7
    ]

    private static func resolveWeekdayToken(_ token: String, baseToday: Date, cal: Calendar) -> Date? {
        let folded = token
            .folding(options: .diacriticInsensitive, locale: nil)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var mode = 0 // 0 = upcoming (including today), -1 = last/past, 1 = strictly next
        var name = folded
        for prefix in ["last ", "past ", "prev ", "dernier ", "derniere "] {
            if folded.hasPrefix(prefix) { mode = -1; name = String(folded.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break }
        }
        if mode == 0 {
            for prefix in ["next ", "prochain ", "prochaine "] {
                if folded.hasPrefix(prefix) { mode = 1; name = String(folded.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break }
            }
        }
        if mode == 0 {
            for prefix in ["this ", "ce ", "cette "] {
                if folded.hasPrefix(prefix) { name = String(folded.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break }
            }
        }
        if mode == 0 {
            for suffix in [" dernier", " derniere"] {
                if folded.hasSuffix(suffix) { mode = -1; name = String(folded.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces); break }
            }
        }
        if mode == 0 {
            for suffix in [" prochain", " prochaine"] {
                if folded.hasSuffix(suffix) { mode = 1; name = String(folded.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces); break }
            }
        }
        guard let targetWeekday = weekdayMap[name] else { return nil }
        let currentWeekday = cal.component(.weekday, from: baseToday)
        var diff = targetWeekday - currentWeekday
        if mode == -1 {
            if diff >= 0 { diff -= 7 }
        } else if mode == 1 {
            if diff <= 0 { diff += 7 }
        } else {
            if diff < 0 { diff += 7 }
        }
        return cal.date(byAdding: .day, value: diff, to: baseToday)
    }

    static func parseDateFlexible(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let low = s.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        if low == "today" || low == "aujourd'hui" || low == "aujourdhui" { return today }
        if low == "tomorrow" || low == "demain" { return cal.date(byAdding: .day, value: 1, to: today) }
        if low == "yesterday" || low == "hier" { return cal.date(byAdding: .day, value: -1, to: today) }

        for (prefix, dayOffset) in [
            ("today ", 0), ("aujourd'hui ", 0), ("aujourdhui ", 0),
            ("tomorrow ", 1), ("demain ", 1),
            ("yesterday ", -1), ("hier ", -1)
        ] {
            if low.hasPrefix(prefix), let base = cal.date(byAdding: .day, value: dayOffset, to: today) {
                let timePart = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                let tParts = timePart.components(separatedBy: ":").compactMap { Int($0) }
                if tParts.count >= 2, (0...23).contains(tParts[0]), (0...59).contains(tParts[1]) {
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
        // Weekday with optional trailing HH:mm
        if let range = s.range(of: #"\s+(\d{1,2}):(\d{2})$"#, options: .regularExpression) {
            let dayPart = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let timePart = String(s[range]).trimmingCharacters(in: .whitespaces)
            let tParts = timePart.components(separatedBy: ":").compactMap { Int($0) }
            if let base = resolveWeekdayToken(dayPart, baseToday: today, cal: cal),
               tParts.count >= 2, (0...23).contains(tParts[0]), (0...59).contains(tParts[1]) {
                return cal.date(bySettingHour: tParts[0], minute: tParts[1], second: 0, of: base)
            }
        }
        if let base = resolveWeekdayToken(s, baseToday: today, cal: cal) {
            return base
        }
        return nil
    }

    static func resolveExplicitDateRange(_ raw: String) -> (start: Date, end: Date, label: String)? {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let q = clean.folding(options: .diacriticInsensitive, locale: nil).lowercased()

        if clean.contains("..") {
            let parts = clean.components(separatedBy: "..").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2,
                  let rawD1 = parseDateFlexible(parts[0]),
                  let rawD2 = parseDateFlexible(parts[1]) else { return nil }
            let hasT1 = dateHasExplicitTime(parts[0])
            let hasT2 = dateHasExplicitTime(parts[1])
            let d1 = hasT1 ? rawD1 : cal.startOfDay(for: rawD1)
            let d2 = hasT2 ? rawD2 : cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: rawD2))!
            let start = min(d1, d2)
            let end = max(d1, d2)
            let finalEnd = end <= start ? start.addingTimeInterval(3600) : end
            return (start, finalEnd, clean)
        }
        if q == "today" || q == "aujourd'hui" || q == "aujourdhui" {
            return (todayStart, cal.date(byAdding: .day, value: 1, to: todayStart)!, "today")
        }
        if q == "tomorrow" || q == "demain" {
            let s = cal.date(byAdding: .day, value: 1, to: todayStart)!
            return (s, cal.date(byAdding: .day, value: 1, to: s)!, "tomorrow")
        }
        if q == "yesterday" || q == "hier" {
            let s = cal.date(byAdding: .day, value: -1, to: todayStart)!
            return (s, todayStart, "yesterday")
        }
        if q == "week" || q == "this-week" || q == "this week" || q == "cette-semaine" || q == "cette semaine" {
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: todayStart)
            let weekStart = cal.date(from: comps) ?? todayStart
            return (weekStart, cal.date(byAdding: .day, value: 7, to: weekStart)!, "this week")
        }
        if q == "next-week" || q == "next week" || q == "semaine-prochaine" || q == "semaine prochaine" {
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: todayStart)
            let weekStart = cal.date(byAdding: .day, value: 7, to: cal.date(from: comps) ?? todayStart)!
            return (weekStart, cal.date(byAdding: .day, value: 7, to: weekStart)!, "next week")
        }
        if q == "last-week" || q == "last week" || q == "semaine-derniere" || q == "semaine derniere" {
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: todayStart)
            let weekStart = cal.date(byAdding: .day, value: -7, to: cal.date(from: comps) ?? todayStart)!
            return (weekStart, cal.date(byAdding: .day, value: 7, to: weekStart)!, "last week")
        }
        if q.hasPrefix("-") && q.hasSuffix("d") {
            let numStr = String(q.dropFirst().dropLast())
            if let days = Int(numStr), days > 0 && days <= 365 {
                let s = cal.date(byAdding: .day, value: -days, to: todayStart)!
                return (s, todayStart, "past \(days)d")
            }
        }
        if q.hasSuffix("d"), let days = Int(q.dropLast()), days > 0 && days <= 365 {
            return (todayStart, cal.date(byAdding: .day, value: days, to: todayStart)!, "next \(days)d")
        }
        if let d = parseDateFlexible(clean) {
            if dateHasExplicitTime(clean) {
                return (d, d.addingTimeInterval(60), clean)
            }
            let s = cal.startOfDay(for: d)
            return (s, cal.date(byAdding: .day, value: 1, to: s)!, clean)
        }
        return nil
    }

    static func resolveDateRange(_ raw: String, defaultDays: Int = 7) -> (start: Date, end: Date, label: String) {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            return (todayStart, cal.date(byAdding: .day, value: 1, to: todayStart)!, "today")
        }
        if let explicit = resolveExplicitDateRange(clean) {
            return explicit
        }
        return (todayStart, cal.date(byAdding: .day, value: defaultDays, to: todayStart)!, "next \(defaultDays)d")
    }

}
