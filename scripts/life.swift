// ./scripts/life.swift
// Zero-idle native macOS life suite: Calendar, Reminders, Timers/Pomodoro, Mail, Contacts, Messages, Links, Maps & Shortcuts.
// Compile together with clipdump.swift:
//   swiftc -O scripts/clipdump.swift scripts/life.swift -o bin/clipdump

import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

let lifeReadKinds: Set<String> = [
    "calendar-read", "calendar-find", "calendar-free", "calendar-list",
    "reminders-read", "reminders-find", "reminders-lists",
    "timer-list",
    "mail-read", "mail-find", "mail-open",
    "contacts-find",
    "messages-read", "messages-find"
]

let lifeAllKinds: Set<String> = lifeReadKinds.union([
    "calendar-add", "calendar-edit", "calendar-move", "calendar-delete",
    "reminders-add", "reminders-edit", "reminders-move", "reminders-done", "reminders-undo", "reminders-delete",
    "timer-start", "timer-pause", "timer-resume", "timer-edit", "timer-stop",
    "mail-draft", "mail-reply", "mail-send", "mail-mark", "mail-move", "mail-delete",
    "contacts-add", "contacts-edit", "contacts-delete",
    "messages-draft", "messages-send", "open", "reveal", "app-open", "maps", "maps-route", "web-search", "shortcut"
])

// MARK: - 1. Persistent Zero-Idle Focus / Pomodoro Timer Manager

struct LifeTimerRecord: Codable, Equatable {
    let id: String
    var label: String
    var totalSeconds: Int
    var remainingSeconds: Int
    var fireAt: Date?
    var isPaused: Bool
    var createdAt: Date
}


final class LifeNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LifeNotificationDelegate()
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(macOS 11.0, *) {
            completionHandler([.banner, .sound, .list])
        } else {
            completionHandler([.alert, .sound])
        }
    }
}

final class TimerManager {
    static let shared = TimerManager()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "clipdump.timers")
    private var timers: [LifeTimerRecord] = []
    private var sources: [String: DispatchSourceTimer] = [:]
    private var nextSeq: Int = 1

    private init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("timers.json")
        loadLocked()
    }

    private func loadLocked() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            timers = []
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([LifeTimerRecord].self, from: data) {
            timers = list
            let maxId = list.compactMap { Int($0.id.trimmingCharacters(in: CharacterSet(charactersIn: "Tt"))) }.max() ?? 0
            nextSeq = maxId + 1
        }
    }

    private func saveLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(timers) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    static func parseDurationSeconds(_ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        // Clock format: HH:MM:SS or MM:SS
        if s.contains(":") {
            let parts = s.components(separatedBy: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2 { return max(1, parts[0] * 60 + parts[1]) }
            if parts.count == 3 { return max(1, parts[0] * 3600 + parts[1] * 60 + parts[2]) }
        }

        // Unit tokens: 1h30m, 25m, 90s, 2h 15m
        if let rx = try? NSRegularExpression(pattern: #"(\d+)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes|s|sec|secs|second|seconds)"#) {
            let ns = s as NSString
            let matches = rx.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var total = 0
                for m in matches {
                    let val = Int(ns.substring(with: m.range(at: 1))) ?? 0
                    let unit = ns.substring(with: m.range(at: 2))
                    if unit.hasPrefix("h") { total += val * 3600 }
                    else if unit.hasPrefix("m") { total += val * 60 }
                    else { total += val }
                }
                return total > 0 ? total : nil
            }
        }

        // Bare integer defaults to minutes
        if let mins = Int(s), mins > 0 {
            return mins * 60
        }
        return nil
    }

    static func formatDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%dh%02dm%02ds", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }

    private func fireNotification(label: String) {
        let playChime = {
            if CommandSettingsStore.shared.settings.soundEnabled {
                if let sound = NSSound(named: NSSound.Name("Glass")) {
                    sound.stop()
                    sound.currentTime = 0
                    sound.play()
                }
            }
            let title = L10n.t("Clip Dump Timer Done", "Minuteur Clip Dump termine")
            let msg = label.isEmpty ? L10n.t("Time is up!", "Temps ecoule !") : label

            if Bundle.main.bundlePath.hasSuffix(".app") {
                let center = UNUserNotificationCenter.current()
                center.delegate = LifeNotificationDelegate.shared
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        let content = UNMutableNotificationContent()
                        content.title = title
                        content.body = msg
                        content.sound = .default
                        let req = UNNotificationRequest(
                            identifier: "clipdump.timer.\(UUID().uuidString)",
                            content: content,
                            trigger: nil
                        )
                        center.add(req, withCompletionHandler: nil)
                    } else {
                        DispatchQueue.global(qos: .utility).async {
                            let script = "display notification \"\(escapeAppleScriptString(msg))\" with title \"\(escapeAppleScriptString(title))\" sound name \"Glass\""
                            _ = NativeLifeBridge.runAppleScript(script)
                        }
                    }
                }
            } else {
                DispatchQueue.global(qos: .utility).async {
                    let script = "display notification \"\(escapeAppleScriptString(msg))\" with title \"\(escapeAppleScriptString(title))\" sound name \"Glass\""
                    _ = NativeLifeBridge.runAppleScript(script)
                }
            }
        }
        if Thread.isMainThread { playChime() } else { DispatchQueue.main.async { playChime() } }
    }
    private func scheduleSourceLocked(for rec: LifeTimerRecord) {
        cancelSourceLocked(id: rec.id)
        guard !rec.isPaused, let fireAt = rec.fireAt else { return }
        let delay = max(0.05, fireAt.timeIntervalSinceNow)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler { [weak self] in
            self?.handleTimerFired(id: rec.id)
        }
        sources[rec.id] = timer
        timer.resume()
    }

    private func cancelSourceLocked(id: String) {
        if let src = sources.removeValue(forKey: id) {
            src.cancel()
        }
    }

    private func handleTimerFired(id: String) {
        guard let idx = timers.firstIndex(where: { $0.id == id }) else {
            cancelSourceLocked(id: id)
            return
        }
        let finished = timers.remove(at: idx)
        cancelSourceLocked(id: id)
        saveLocked()
        fireNotification(label: finished.label)
    }

    private func findIndicesLocked(query: String) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty || q == "all" || q == "tous" {
            return Array(timers.indices)
        }
        if let exactId = timers.firstIndex(where: { $0.id.lowercased() == q }) {
            return [exactId]
        }
        return timers.indices.filter {
            timers[$0].label.lowercased().contains(q) || timers[$0].id.lowercased().contains(q)
        }
    }

    func restoreOnLaunch() {
        queue.async {
            let now = Date()
            var expiredLabels: [String] = []
            var keep: [LifeTimerRecord] = []
            for rec in self.timers {
                if rec.isPaused {
                    keep.append(rec)
                } else if let fire = rec.fireAt {
                    if fire <= now {
                        if now.timeIntervalSince(fire) < 86_400 {
                            expiredLabels.append(rec.label)
                        }
                    } else {
                        keep.append(rec)
                    }
                }
            }
            self.timers = keep
            self.saveLocked()
            for rec in self.timers where !rec.isPaused {
                self.scheduleSourceLocked(for: rec)
            }
            for lbl in expiredLabels {
                self.fireNotification(label: "\(lbl) (elapsed while closed)")
            }
        }
    }

    func start(spec: String) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, !first.isEmpty else {
            return (false, "", "timer-start requires `<duration> [| <label>]` (e.g. `25m | Physics`)")
        }

        // Support either `25m | Physics` or `25m Physics`
        let durToken: String
        let label: String
        if parts.count >= 2 {
            durToken = first
            label = parts.dropFirst().joined(separator: " | ")
        } else {
            let tokens = first.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            durToken = tokens.first ?? first
            label = tokens.count > 1 ? tokens.dropFirst().joined(separator: " ") : "Focus"
        }

        guard let seconds = Self.parseDurationSeconds(durToken) else {
            return (false, "", "could not parse timer duration '\(durToken)' (try 25m, 90s, 1h30m)")
        }

        let created: LifeTimerRecord = queue.sync {
            let id = "T\(nextSeq)"
            nextSeq += 1
            let now = Date()
            let rec = LifeTimerRecord(
                id: id,
                label: label,
                totalSeconds: seconds,
                remainingSeconds: seconds,
                fireAt: now.addingTimeInterval(TimeInterval(seconds)),
                isPaused: false,
                createdAt: now
            )
            timers.append(rec)
            saveLocked()
            scheduleSourceLocked(for: rec)
            return rec
        }

        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let endStr = created.fireAt.map { df.string(from: $0) } ?? ""
        return (true, "[\(created.id)] \(created.label) · \(Self.formatDuration(seconds)) (ends \(endStr))", "")
    }

    func list() -> (payload: String, summary: String) {
        return queue.sync {
            let now = Date()
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            var lines: [String] = []
            for rec in timers {
                if rec.isPaused {
                    lines.append("- [\(rec.id)] **\(rec.label)** · PAUSED · \(Self.formatDuration(rec.remainingSeconds)) left")
                } else {
                    let rem = max(0, Int((rec.fireAt ?? now).timeIntervalSince(now)))
                    let endStr = rec.fireAt.map { df.string(from: $0) } ?? "?"
                    lines.append("- [\(rec.id)] **\(rec.label)** · RUNNING · \(Self.formatDuration(rem)) left (ends \(endStr))")
                }
            }
            let body = lines.isEmpty ? "(no active timers)" : lines.joined(separator: "\n")
            return ("# TIMERS (\(timers.count) active)\nSource: dump-src\n\n\(body)", "\(timers.count) timer(s)")
        }
    }

    func pause(query: String) -> (ok: Bool, detail: String, error: String) {
        return queue.sync {
            let idxs = findIndicesLocked(query: query)
            guard !idxs.isEmpty else { return (false, "", "no timer matched '\(query)'") }
            let now = Date()
            var count = 0
            for i in idxs where !timers[i].isPaused {
                let rem = max(1, Int((timers[i].fireAt ?? now).timeIntervalSince(now)))
                timers[i].remainingSeconds = rem
                timers[i].fireAt = nil
                timers[i].isPaused = true
                cancelSourceLocked(id: timers[i].id)
                count += 1
            }
            saveLocked()
            return (true, "paused \(count) timer(s)", "")
        }
    }

    func resume(query: String) -> (ok: Bool, detail: String, error: String) {
        return queue.sync {
            let idxs = findIndicesLocked(query: query)
            guard !idxs.isEmpty else { return (false, "", "no timer matched '\(query)'") }
            let now = Date()
            var count = 0
            for i in idxs where timers[i].isPaused {
                timers[i].isPaused = false
                timers[i].fireAt = now.addingTimeInterval(TimeInterval(max(1, timers[i].remainingSeconds)))
                scheduleSourceLocked(for: timers[i])
                count += 1
            }
            saveLocked()
            return (true, "resumed \(count) timer(s)", "")
        }
    }

    func edit(spec: String) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else {
            return (false, "", "timer-edit requires `<id_or_label> | <+5m|-2m|new_duration> [| <new_label>]`")
        }
        let targetQ = parts[0]
        let durRaw = parts[1]
        let newLabel = parts.count >= 3 ? parts[2] : ""

        return queue.sync {
            guard let i = findIndicesLocked(query: targetQ).first else {
                return (false, "", "no timer matched '\(targetQ)'")
            }
            let now = Date()
            let curRem = timers[i].isPaused ? timers[i].remainingSeconds : max(0, Int((timers[i].fireAt ?? now).timeIntervalSince(now)))
            let updatedRem: Int
            if durRaw.hasPrefix("+") || durRaw.hasPrefix("-") {
                let sign = durRaw.hasPrefix("-") ? -1 : 1
                guard let delta = Self.parseDurationSeconds(String(durRaw.dropFirst())) else {
                    return (false, "", "invalid duration delta '\(durRaw)'")
                }
                updatedRem = max(1, curRem + sign * delta)
            } else {
                guard let absSec = Self.parseDurationSeconds(durRaw) else {
                    return (false, "", "invalid duration '\(durRaw)'")
                }
                updatedRem = absSec
                timers[i].totalSeconds = absSec
            }
            timers[i].remainingSeconds = updatedRem
            if !newLabel.isEmpty { timers[i].label = newLabel }
            if !timers[i].isPaused {
                timers[i].fireAt = now.addingTimeInterval(TimeInterval(updatedRem))
                scheduleSourceLocked(for: timers[i])
            }
            saveLocked()
            return (true, "[\(timers[i].id)] \(timers[i].label) · \(Self.formatDuration(updatedRem)) left", "")
        }
    }

    func stop(query: String) -> (ok: Bool, detail: String, error: String) {
        return queue.sync {
            let idxs = findIndicesLocked(query: query)
            guard !idxs.isEmpty else { return (false, "", "no timer matched '\(query)'") }
            for i in idxs.reversed() {
                let removed = timers.remove(at: i)
                cancelSourceLocked(id: removed.id)
            }
            saveLocked()
            return (true, "stopped \(idxs.count) timer(s)", "")
        }
    }
}

// MARK: - 2. Complete Native macOS Life Bridge (Calendar, Reminders, Mail, Contacts, Messages)

enum NativeLifeBridge {
    private static func runProcess(_ executable: String, args: [String], timeout: TimeInterval = 20) -> (ok: Bool, out: String, err: String) {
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

    static func confirmWithScrollablePreview(
        title: String,
        subtitle: String,
        body: String,
        confirmLabel: String,
        allowInteractive: Bool,
        isWarning: Bool = false
    ) -> Bool {
        guard allowInteractive else { return false }
        let runBlock: () -> Bool = {
            let alert = NSAlert()
            alert.alertStyle = isWarning ? .warning : .informational
            alert.messageText = title
            alert.informativeText = subtitle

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

            alert.addButton(withTitle: confirmLabel)
            alert.addButton(withTitle: L10n.t("Cancel", "Annuler"))
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
        if Thread.isMainThread { return runBlock() }
        var approved = false
        DispatchQueue.main.sync { approved = runBlock() }
        return approved
    }

    private static func parseKeyValueBody(_ body: String) -> [String: String] {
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

    private static func requestEventsAccess(_ store: EKEventStore) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToEvents { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .event) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    private static func requestRemindersAccess(_ store: EKEventStore) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        var granted = false
        if #available(macOS 14.0, *) { store.requestFullAccessToReminders { ok, _ in granted = ok; sem.signal() } }
        else { store.requestAccess(to: .reminder) { ok, _ in granted = ok; sem.signal() } }
        _ = sem.wait(timeout: .now() + 20)
        return granted
    }

    private static func requestContactsAccess(_ store: CNContactStore) -> Bool {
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

    // --- CALENDAR ---

    static func calendarList() -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let cals = store.calendars(for: .event).sorted { $0.title.lowercased() < $1.title.lowercased() }
        let lines = cals.map { c in "- **\(c.title)** · \(c.source?.title ?? "Local")" + (c == store.defaultCalendarForNewEvents ? " *(default)*" : "") }
        return (true, "# CALENDARS (\(cals.count))\nSource: dump-src\n\n\(lines.joined(separator: "\n"))", "\(cals.count) calendar(s)", "")
    }

    private static func formatEvents(_ events: [EKEvent]) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        return events.map { ev in
            let calName = ev.calendar?.title ?? "Calendar"
            let timeStr = ev.isAllDay ? "\(String(df.string(from: ev.startDate).prefix(10))) (all day)" : "\(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
            let loc = (ev.location ?? "").isEmpty ? "" : " @ \(ev.location!)"
            let note = (ev.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "- [\(calName)] **\(ev.title ?? "Untitled")** · \(timeStr)\(loc)" + (note.isEmpty ? "" : "\n  \(note.prefix(200))")
        }.joined(separator: "\n")
    }

    static func calendarRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = EKEventStore()
        guard requestEventsAccess(store) else {
            return (false, "", "", "Calendar access denied - grant permission in System Settings > Privacy & Security > Calendars.")
        }
        let (start, end, label) = resolveDateRange(query)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).sorted { $0.startDate < $1.startDate }
        let body = events.isEmpty ? "(no calendar events found for \(label))" : formatEvents(events)
        return (true, "# CALENDAR EVENTS (\(label) · \(events.count) event(s))\nSource: dump-src\n\n\(body)", "\(events.count) event(s) · \(label)", "")
    }

    static func calendarFind(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else { return (false, "", "", "calendar-find requires `<query> [| <range>]`") }
        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let (start, end, label) = parts.count >= 2 ? resolveDateRange(parts[1]) : resolveDateRange("90d")
        let ql = q.lowercased()
        let matches = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter {
                ($0.title ?? "").lowercased().contains(ql)
                || ($0.location ?? "").lowercased().contains(ql)
                || ($0.notes ?? "").lowercased().contains(ql)
            }
            .sorted { $0.startDate < $1.startDate }
        let body = matches.isEmpty ? "(no events matched '\(q)' in \(label))" : formatEvents(matches)
        return (true, "# CALENDAR SEARCH: `\(q)` (\(label) · \(matches.count) match(es))\nSource: dump-src\n\n\(body)", "\(matches.count) match(es)", "")
    }

    static func calendarFree(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let rangeRaw = parts.first ?? "today"
        let minMinutes = (parts.count >= 2 ? Int(parts[1].replacingOccurrences(of: "m", with: "")) : nil) ?? 30
        var winStartHour = 7, winStartMin = 0, winEndHour = 22, winEndMin = 0
        if parts.count >= 3, parts[2].contains("-") {
            let wp = parts[2].components(separatedBy: "-")
            if wp.count == 2 {
                let sP = wp[0].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
                let eP = wp[1].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
                if sP.count >= 2 { winStartHour = sP[0]; winStartMin = sP[1] }
                if eP.count >= 2 { winEndHour = eP[0]; winEndMin = eP[1] }
            }
        }

        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let (start, end, label) = resolveDateRange(rangeRaw, defaultDays: 1)
        let cal = Calendar.current
        let allEvents = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).filter { !$0.isAllDay }

        let dayFmt = DateFormatter(); dayFmt.dateFormat = "yyyy-MM-dd (EEE)"
        let hmFmt = DateFormatter(); hmFmt.dateFormat = "HH:mm"
        var daySections: [String] = []
        var totalSlots = 0
        var totalFreeMinutes = 0

        var cursorDay = cal.startOfDay(for: start)
        while cursorDay < end {
            let dayWinStart = cal.date(bySettingHour: winStartHour, minute: winStartMin, second: 0, of: cursorDay)!
            let dayWinEnd = cal.date(bySettingHour: winEndHour, minute: winEndMin, second: 0, of: cursorDay)!

            let busy: [(Date, Date)] = allEvents
                .compactMap { ev -> (Date, Date)? in
                    let s = max(ev.startDate, dayWinStart)
                    let e = min(ev.endDate, dayWinEnd)
                    return s < e ? (s, e) : nil
                }
                .sorted { $0.0 < $1.0 }

            var merged: [(Date, Date)] = []
            for iv in busy {
                if let last = merged.last, iv.0 <= last.1 {
                    merged[merged.count - 1].1 = max(last.1, iv.1)
                } else {
                    merged.append(iv)
                }
            }

            var freeLines: [String] = []
            var ptr = dayWinStart
            for iv in merged {
                let mins = Int(iv.0.timeIntervalSince(ptr) / 60)
                if mins >= minMinutes {
                    freeLines.append("  - **\(hmFmt.string(from: ptr)) - \(hmFmt.string(from: iv.0))** (\(mins >= 60 ? String(format: "%.1fh", Double(mins)/60.0) : "\(mins)m"))")
                    totalSlots += 1
                    totalFreeMinutes += mins
                }
                ptr = max(ptr, iv.1)
            }
            let tailMins = Int(dayWinEnd.timeIntervalSince(ptr) / 60)
            if tailMins >= minMinutes {
                freeLines.append("  - **\(hmFmt.string(from: ptr)) - \(hmFmt.string(from: dayWinEnd))** (\(tailMins >= 60 ? String(format: "%.1fh", Double(tailMins)/60.0) : "\(tailMins)m"))")
                totalSlots += 1
                totalFreeMinutes += tailMins
            }

            let sectionBody = freeLines.isEmpty ? "  - (no free slot >= \(minMinutes)m)" : freeLines.joined(separator: "\n")
            daySections.append("### \(dayFmt.string(from: cursorDay))\n\(sectionBody)")
            cursorDay = cal.date(byAdding: .day, value: 1, to: cursorDay)!
        }

        let hrs = String(format: "%.1fh", Double(totalFreeMinutes) / 60.0)
        let payload = "# FREE CALENDAR SLOTS (\(label) · min \(minMinutes)m · \(hrs) total)\nSource: dump-src\n\n\(daySections.joined(separator: "\n\n"))"
        return (true, payload, "\(totalSlots) slot(s) · \(hrs) free", "")
    }

    static func calendarAdd(spec: String, notes: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty, let start = parseDateFlexible(parts[1]) else {
            return (false, "", "calendar-add requires `<Title> | <YYYY-MM-DD HH:mm> [| <duration_min>] [| <calendar>] [| <location>]`")
        }
        let title = parts[0]
        let durationMin = (parts.count >= 3 ? Int(parts[2]) : nil) ?? 60
        let calendarName = parts.count >= 4 ? parts[3] : ""
        let location = parts.count >= 5 ? parts[4] : ""
        let end = start.addingTimeInterval(TimeInterval(max(5, durationMin) * 60))
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        var preview = "Title: \(title)\nStart: \(df.string(from: start))\nEnd:   \(df.string(from: end)) (\(durationMin)m)\nCalendar: \(calendarName.isEmpty ? "(default)" : calendarName)"
        if !location.isEmpty { preview += "\nLocation: \(location)" }
        if !notes.isEmpty { preview += "\n\nNotes:\n\(notes)" }
        if dryRun { return (true, "dry-run: \(title)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Add Calendar Event?", "Ajouter un événement au calendrier ?"),
            subtitle: L10n.t("Review details before saving to Apple Calendar.", "Vérifiez avant l'ajout au calendrier."),
            body: preview, confirmLabel: L10n.t("Add Event", "Ajouter"), allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }

        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let ev = EKEvent(eventStore: store)
        ev.title = title; ev.startDate = start; ev.endDate = end
        if !location.isEmpty { ev.location = location }
        if !notes.isEmpty { ev.notes = notes }
        ev.calendar = (!calendarName.isEmpty ? store.calendars(for: .event).first { $0.title.lowercased() == calendarName.lowercased() } : nil) ?? store.defaultCalendarForNewEvents
        do { try store.save(ev, span: .thisEvent, commit: true); return (true, "\(title) · \(df.string(from: start))", "") }
        catch { return (false, "", "failed to save event: \(error.localizedDescription)") }
    }

    static func calendarEdit(spec: String, body: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let query = parts.first, !query.isEmpty else {
            return (false, "", "calendar-edit requires `<query> [| <date_scope>]` with `key: value` body")
        }
        let kv = parseKeyValueBody(body)
        guard !kv.isEmpty else {
            return (false, "", "calendar-edit body needs key: value lines (title, start, end, duration, calendar, location, notes)")
        }
        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let range = parts.count >= 2 ? resolveDateRange(parts[1]) : resolveDateRange("30d")
        guard let ev = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil))
            .first(where: { ($0.title ?? "").lowercased().contains(query.lowercased()) }) else {
            return (false, "", "no calendar event matched '\(query)' in \(range.label)")
        }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let before = "BEFORE:\n\(ev.title ?? "") · \(df.string(from: ev.startDate)) - \(df.string(from: ev.endDate))\nCal: \(ev.calendar?.title ?? "") | Loc: \(ev.location ?? "")"

        let newTitle = kv["title"] ?? ev.title ?? ""
        let newStart = kv["start"].flatMap { parseDateFlexible($0) } ?? ev.startDate!
        let oldDur = max(5, Int(ev.endDate.timeIntervalSince(ev.startDate) / 60))
        let newDur = kv["duration"].flatMap { Int($0.replacingOccurrences(of: "m", with: "")) } ?? oldDur
        let newEnd = kv["end"].flatMap { parseDateFlexible($0) } ?? newStart.addingTimeInterval(TimeInterval(newDur * 60))
        let newCalName = kv["calendar"] ?? ev.calendar?.title ?? ""
        let newLoc = kv["location"] ?? ev.location ?? ""
        let newNotes = kv["notes"] ?? ev.notes ?? ""
        let after = "\n\nAFTER:\n\(newTitle) · \(df.string(from: newStart)) - \(df.string(from: newEnd))\nCal: \(newCalName) | Loc: \(newLoc)"

        if dryRun { return (true, "dry-run edit: \(newTitle)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Update Calendar Event?", "Modifier l'événement ?"),
            subtitle: L10n.t("Review changes before saving.", "Vérifiez les modifications."),
            body: before + after, confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }

        ev.title = newTitle; ev.startDate = newStart; ev.endDate = newEnd; ev.location = newLoc; ev.notes = newNotes
        if let calObj = store.calendars(for: .event).first(where: { $0.title.lowercased() == newCalName.lowercased() }) {
            ev.calendar = calObj
        }
        do { try store.save(ev, span: .thisEvent, commit: true); return (true, "\(newTitle) · \(df.string(from: newStart))", "") }
        catch { return (false, "", "failed to update event: \(error.localizedDescription)") }
    }

    static func calendarMove(spec: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return (false, "", "calendar-move requires `<query> | <new_start> [| <new_duration_min>]`") }
        var body = "start: \(parts[1])"
        if parts.count >= 3 { body += "\nduration: \(parts[2])" }
        return calendarEdit(spec: parts[0], body: body, dryRun: dryRun, allowInteractive: allowInteractive)
    }

    static func calendarDelete(spec: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let query = parts.first ?? ""
        guard !query.isEmpty else { return (false, "", "calendar-delete requires `<title_substring> [| <YYYY-MM-DD>]`") }
        let store = EKEventStore()
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let range = parts.count >= 2 ? resolveDateRange(parts[1]) : resolveDateRange("30d")
        guard let ev = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil))
            .first(where: { ($0.title ?? "").lowercased().contains(query.lowercased()) }) else {
            return (false, "", "no calendar event matched '\(query)' in \(range.label)")
        }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        if dryRun { return (true, "dry-run delete: \(ev.title ?? "")", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Delete Calendar Event?", "Supprimer l'événement ?"),
            subtitle: L10n.t("This removes the event from Apple Calendar.", "Supprime définitivement cet événement."),
            body: "\(ev.title ?? "Untitled")\n\(df.string(from: ev.startDate)) - \(df.string(from: ev.endDate))\nCalendar: \(ev.calendar?.title ?? "")",
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user") }
        do { try store.remove(ev, span: .thisEvent, commit: true); return (true, "deleted \(ev.title ?? query)", "") }
        catch { return (false, "", "failed to remove event: \(error.localizedDescription)") }
    }

    // --- REMINDERS ---

    private static func fetchRemindersSync(_ store: EKEventStore, predicate: NSPredicate) -> [EKReminder] {
        let sem = DispatchSemaphore(value: 0)
        var out: [EKReminder] = []
        store.fetchReminders(matching: predicate) { rems in out = rems ?? []; sem.signal() }
        _ = sem.wait(timeout: .now() + 15)
        return out
    }

    private static func parsePriority(_ raw: String) -> Int {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "high", "haute", "1": return 1
        case "med", "medium", "moyenne", "5": return 5
        case "low", "basse", "9": return 9
        default: return 0
        }
    }

    private static func formatReminders(_ rems: [EKReminder]) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        return rems.map { r in
            let box = r.isCompleted ? "[x]" : "[ ]"
            let listName = r.calendar?.title ?? "Reminders"
            let dueStr = r.dueDateComponents?.date.map { " · due \(df.string(from: $0))" } ?? ""
            let prio = r.priority == 1 ? " [HIGH]" : (r.priority == 5 ? " [MED]" : (r.priority == 9 ? " [LOW]" : ""))
            let note = (r.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "- \(box) [\(listName)] \(r.title ?? "Untitled")\(prio)\(dueStr)" + (note.isEmpty ? "" : "\n  \(note.prefix(160))")
        }.joined(separator: "\n")
    }

    static func remindersLists() -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "", "Reminders access denied.") }
        let lists = store.calendars(for: .reminder).sorted { $0.title.lowercased() < $1.title.lowercased() }
        let lines = lists.map { "- **\($0.title)**" + ($0 == store.defaultCalendarForNewReminders() ? " *(default)*" : "") }
        return (true, "# REMINDER LISTS (\(lists.count))\nSource: dump-src\n\n\(lines.joined(separator: "\n"))", "\(lists.count) list(s)", "")
    }

    static func remindersRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "", "Reminders access denied.") }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = q.lowercased()
        let isCompleted = (low == "completed" || low == "done" || low == "termines")
        let calendars: [EKCalendar]? = (!q.isEmpty && !["all", "tous", "today", "aujourd'hui", "tomorrow", "demain", "overdue", "completed", "done", "termines"].contains(low))
            ? store.calendars(for: .reminder).filter { $0.title.lowercased().contains(low) } : nil
        let pred = isCompleted
            ? store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: calendars)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        var fetched = fetchRemindersSync(store, predicate: pred)

        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let endOfToday = cal.date(byAdding: .day, value: 1, to: todayStart)!
        let endOfTomorrow = cal.date(byAdding: .day, value: 2, to: todayStart)!
        if low == "today" || low == "aujourd'hui" {
            fetched = fetched.filter { ($0.dueDateComponents?.date ?? .distantFuture) < endOfToday }
        } else if low == "tomorrow" || low == "demain" {
            fetched = fetched.filter {
                guard let d = $0.dueDateComponents?.date else { return false }
                return d >= endOfToday && d < endOfTomorrow
            }
        } else if low == "overdue" {
            let now = Date()
            fetched = fetched.filter { ($0.dueDateComponents?.date ?? .distantFuture) < now }
        }
        let label = q.isEmpty ? "all open" : q
        let body = fetched.isEmpty ? "(no matching reminders)" : formatReminders(fetched)
        return (true, "# REMINDERS (\(label) · \(fetched.count) item(s))\nSource: dump-src\n\n\(body)", "\(fetched.count) reminder(s) · \(label)", "")
    }

    static func remindersFind(spec: String, tag: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "", "reminders-find requires `<query>`") }
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "", "Reminders access denied.") }
        let includeAll = (tag.lowercased() == "all")
        let pred = includeAll
            ? store.predicateForReminders(in: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let ql = q.lowercased()
        let matches = fetchRemindersSync(store, predicate: pred).filter {
            ($0.title ?? "").lowercased().contains(ql) || ($0.notes ?? "").lowercased().contains(ql)
        }
        let body = matches.isEmpty ? "(no reminders matched '\(q)')" : formatReminders(matches)
        return (true, "# REMINDERS SEARCH: `\(q)` (\(matches.count) match(es))\nSource: dump-src\n\n\(body)", "\(matches.count) match(es)", "")
    }

    static func remindersAdd(spec: String, notes: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let title = parts.first, !title.isEmpty else {
            return (false, "", "reminders-add requires `<Title> [| <due>] [| <list>] [| <low|med|high>]`")
        }
        let dueDate = parts.count >= 2 && !parts[1].isEmpty ? parseDateFlexible(parts[1]) : nil
        let listName = parts.count >= 3 ? parts[2] : ""
        let prio = parts.count >= 4 ? parsePriority(parts[3]) : 0
        let preview = "Title: \(title)\nDue: \(parts.count >= 2 && !parts[1].isEmpty ? parts[1] : "(none)")\nList: \(listName.isEmpty ? "(default)" : listName)\nPriority: \(parts.count >= 4 ? parts[3] : "none")" + (notes.isEmpty ? "" : "\n\nNotes:\n\(notes)")
        if dryRun { return (true, "dry-run: \(title)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Add Reminder?", "Ajouter un rappel ?"),
            subtitle: L10n.t("Review details before saving to Apple Reminders.", "Vérifiez avant d'ajouter aux Rappels."),
            body: preview, confirmLabel: L10n.t("Add Reminder", "Ajouter"), allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }

        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "Reminders access denied.") }
        let rem = EKReminder(eventStore: store)
        rem.title = title; rem.priority = prio
        if !notes.isEmpty { rem.notes = notes }
        if let due = dueDate {
            rem.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        }
        rem.calendar = (!listName.isEmpty ? store.calendars(for: .reminder).first { $0.title.lowercased() == listName.lowercased() } : nil) ?? store.defaultCalendarForNewReminders()
        do { try store.save(rem, commit: true); return (true, title, "") }
        catch { return (false, "", "failed to save reminder: \(error.localizedDescription)") }
    }

    static func remindersEdit(spec: String, body: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        let kv = parseKeyValueBody(body)
        guard !q.isEmpty, !kv.isEmpty else {
            return (false, "", "reminders-edit requires `<query>` with `key: value` body (title, due, list, priority, notes, done)")
        }
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "Reminders access denied.") }
        let all = fetchRemindersSync(store, predicate: store.predicateForReminders(in: nil))
        guard let rem = all.first(where: { ($0.title ?? "").lowercased().contains(q.lowercased()) }) else {
            return (false, "", "no reminder matched '\(q)'")
        }
        let before = "BEFORE:\n\(rem.title ?? "") · List: \(rem.calendar?.title ?? "") · Done: \(rem.isCompleted)"
        let newTitle = kv["title"] ?? rem.title ?? ""
        let newList = kv["list"] ?? rem.calendar?.title ?? ""
        let newDone = kv["done"].map { ["true", "yes", "1", "oui"].contains($0.lowercased()) } ?? rem.isCompleted
        let after = "\n\nAFTER:\n\(newTitle) · List: \(newList) · Done: \(newDone)"
        if dryRun { return (true, "dry-run edit: \(newTitle)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Update Reminder?", "Modifier le rappel ?"),
            subtitle: L10n.t("Review changes before saving.", "Vérifiez les modifications."),
            body: before + after, confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }

        rem.title = newTitle
        rem.isCompleted = newDone
        if let dStr = kv["due"] {
            rem.dueDateComponents = dStr.isEmpty ? nil : parseDateFlexible(dStr).map { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
        }
        if let pStr = kv["priority"] { rem.priority = parsePriority(pStr) }
        if let nStr = kv["notes"] { rem.notes = nStr }
        if let listObj = store.calendars(for: .reminder).first(where: { $0.title.lowercased() == newList.lowercased() }) {
            rem.calendar = listObj
        }
        do { try store.save(rem, commit: true); return (true, newTitle, "") }
        catch { return (false, "", "failed to update reminder: \(error.localizedDescription)") }
    }

    static func remindersMove(spec: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let sep = spec.contains("->") ? "->" : (spec.contains(" vers ") ? " vers " : "|")
        let parts = spec.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return (false, "", "reminders-move requires `<query> -> <target_list>`")
        }
        return remindersEdit(spec: parts[0], body: "list: \(parts[1])", dryRun: dryRun, allowInteractive: allowInteractive)
    }

    static func remindersDone(query: String, done: Bool, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "requires a reminder title substring") }
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "Reminders access denied.") }
        let pred = done
            ? store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            : store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil)
        guard let rem = fetchRemindersSync(store, predicate: pred).first(where: { ($0.title ?? "").lowercased().contains(q.lowercased()) }) else {
            return (false, "", "no matching reminder for '\(q)'")
        }
        if dryRun { return (true, "dry-run: \(rem.title ?? q)", "") }
        rem.isCompleted = done
        do { try store.save(rem, commit: true); return (true, "\(done ? "completed" : "reopened") \(rem.title ?? q)", "") }
        catch { return (false, "", "failed to update reminder: \(error.localizedDescription)") }
    }

    static func remindersDelete(query: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "reminders-delete requires a title substring") }
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "Reminders access denied.") }
        guard let rem = fetchRemindersSync(store, predicate: store.predicateForReminders(in: nil)).first(where: { ($0.title ?? "").lowercased().contains(q.lowercased()) }) else {
            return (false, "", "no reminder matched '\(q)'")
        }
        if dryRun { return (true, "dry-run delete: \(rem.title ?? q)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Delete Reminder?", "Supprimer le rappel ?"),
            subtitle: L10n.t("Removes this reminder from Apple Reminders.", "Supprime définitivement ce rappel."),
            body: "\(rem.title ?? q)\nList: \(rem.calendar?.title ?? "")",
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user") }
        do { try store.remove(rem, commit: true); return (true, "deleted \(rem.title ?? q)", "") }
        catch { return (false, "", "failed to delete reminder: \(error.localizedDescription)") }
    }

    // --- MAIL (Mail.app) ---

    static func mailRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unreadOnly = (q == "unread" || q == "non-lus")
        let flaggedOnly = (q == "flagged" || q == "favoris")
        let count = max(1, min(30, Int(q) ?? 10))
        let filterClause = unreadOnly
            ? "(messages of inbox whose read status is false)"
            : (flaggedOnly ? "(messages of inbox whose flagged status is true)" : "(messages of inbox)")
        let script = """
        tell application "Mail"
            set msgs to \(filterClause)
            set totalCount to count of msgs
            if totalCount is 0 then return ""
            set lim to \(count)
            if totalCount < lim then set lim to totalCount
            set out to ""
            repeat with i from 1 to lim
                set m to item i of msgs
                set subj to subject of m
                set snd to sender of m
                set dt to date received of m as string
                set flg to ""
                if flagged status of m is true then set flg to " [FLAG]"
                set unreadTag to ""
                if read status of m is false then set unreadTag to " [UNREAD]"
                set out to out & "- **" & subj & "**" & unreadTag & flg & " | " & snd & " | " & dt & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail read failed: \(res.err)") }
        let label = unreadOnly ? "unread" : (flaggedOnly ? "flagged" : "latest \(count)")
        return (true, "# MAIL INBOX (\(label))\nSource: dump-src\n\n\(res.out.isEmpty ? "(no messages found)" : res.out)", label, "")
    }

    static func mailFind(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else { return (false, "", "", "mail-find requires `<query> [| <count>]`") }
        let limit = max(1, min(30, (parts.count >= 2 ? Int(parts[1]) : nil) ?? 15))
        let eq = escapeAppleScriptString(q)
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            set totalCount to count of msgs
            if totalCount is 0 then return ""
            set lim to \(limit)
            if totalCount < lim then set lim to totalCount
            set out to ""
            repeat with i from 1 to lim
                set m to item i of msgs
                set out to out & "- **" & (subject of m) & "** | " & (sender of m) & " | " & (date received of m as string) & linefeed
            end repeat
            return out
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail search failed: \(res.err)") }
        return (true, "# MAIL SEARCH: `\(q)`\nSource: dump-src\n\n\(res.out.isEmpty ? "(no matching emails)" : res.out)", "search '\(q)'", "")
    }

    static func mailOpen(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "", "mail-open requires `<subject_or_sender>`") }
        let eq = escapeAppleScriptString(q)
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            return "Subject: " & (subject of m) & linefeed & "From: " & (sender of m) & linefeed & "Date: " & (date received of m as string) & linefeed & "---" & linefeed & (content of m)
        end tell
        """
        let res = runAppleScript(script)
        guard res.ok else { return (false, "", "", "Mail open failed: \(res.err)") }
        let clipped = String(res.out.prefix(12_000))
        return (true, "# MAIL MESSAGE\nSource: dump-src\n\n\(clipped)", "opened '\(q)'", "")
    }

    static func mailDraft(spec: String, body: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty else { return (false, "", "mail-draft requires `<to> | <subject>`") }
        var toAddr = parts[0]
        if !toAddr.contains("@"), let firstEmail = resolveContactHandles(query: toAddr).first?.emails.first {
            toAddr = firstEmail
        }
        let subject = parts[1]
        if dryRun { return (true, "dry-run draft to \(toAddr)", "") }
        let script = """
        tell application "Mail"
            activate
            set msg to make new outgoing message with properties {subject:"\(escapeAppleScriptString(subject))", content:"\(escapeAppleScriptString(body))", visible:true}
            tell msg
                make new to recipient at end of to recipients with properties {address:"\(escapeAppleScriptString(toAddr))"}
            end tell
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "draft to \(toAddr): \(subject)", "") : (false, "", "Mail draft failed: \(res.err)")
    }

    static func mailReply(query: String, body: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "mail-reply requires `<subject_or_sender>` with reply body below") }
        if dryRun { return (true, "dry-run reply to \(q)", "") }
        let eq = escapeAppleScriptString(q)
        let eb = escapeAppleScriptString(body)
        let script = """
        tell application "Mail"
            activate
            set msgs to (messages of inbox whose subject contains "\(eq)" or sender contains "\(eq)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set r to reply m with opening window
            set content of r to ("\(eb)" & return & return & (content of r))
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "reply draft opened: \(res.out)", "") : (false, "", "Mail reply failed: \(res.err)")
    }

    static func mailSend(spec: String, body: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty else { return (false, "", "mail-send requires `<to> | <subject>`") }
        var toAddr = parts[0]
        if !toAddr.contains("@"), let firstEmail = resolveContactHandles(query: toAddr).first?.emails.first {
            toAddr = firstEmail
        }
        let subject = parts[1]
        if dryRun { return (true, "dry-run send to \(toAddr)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Send Email via Mail.app?", "Envoyer cet email via Mail.app ?"),
            subtitle: L10n.t("External email cannot be undone. Verify recipient, subject, and body.", "Un email envoyé est irréversible."),
            body: "To: \(toAddr)\nSubject: \(subject)\n\n\(body)",
            confirmLabel: L10n.t("Send Email", "Envoyer"), allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user (prefer @@mail-draft)") }
        let script = """
        tell application "Mail"
            set msg to make new outgoing message with properties {subject:"\(escapeAppleScriptString(subject))", content:"\(escapeAppleScriptString(body))", visible:false}
            tell msg
                make new to recipient at end of to recipients with properties {address:"\(escapeAppleScriptString(toAddr))"}
                send
            end tell
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "sent to \(toAddr): \(subject)", "") : (false, "", "Mail send failed: \(res.err)")
    }

    static func mailMark(spec: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return (false, "", "mail-mark requires `<subject_or_sender> | read|unread|flag|unflag`") }
        let q = escapeAppleScriptString(parts[0])
        let propStmt: String
        switch parts[1].lowercased() {
        case "read", "lu":         propStmt = "set read status of m to true"
        case "unread", "non-lu":   propStmt = "set read status of m to false"
        case "flag", "favori":     propStmt = "set flagged status of m to true"
        case "unflag":             propStmt = "set flagged status of m to false"
        default: return (false, "", "unknown mail mark '\(parts[1])' (use read|unread|flag|unflag)")
        }
        if dryRun { return (true, "dry-run mark \(parts[1])", "") }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(q)" or sender contains "\(q)")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            \(propStmt)
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "\(parts[1]): \(res.out)", "") : (false, "", "Mail mark failed: \(res.err)")
    }

    static func mailMove(spec: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let sep = spec.contains("->") ? "->" : (spec.contains(" vers ") ? " vers " : "|")
        let parts = spec.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return (false, "", "mail-move requires `<subject_or_sender> -> <mailbox>`") }
        if dryRun { return (true, "dry-run move '\(parts[0])' -> \(parts[1])", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Move Email?", "Déplacer l'email ?"),
            subtitle: "-> \(parts[1])", body: "Match: \(parts[0])\nTarget mailbox: \(parts[1])",
            confirmLabel: L10n.t("Move", "Déplacer"), allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(escapeAppleScriptString(parts[0]))" or sender contains "\(escapeAppleScriptString(parts[0]))")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set mailbox of m to mailbox "\(escapeAppleScriptString(parts[1]))"
            return subject of m
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "moved '\(res.out)' -> \(parts[1])", "") : (false, "", "Mail move failed: \(res.err)")
    }

    static func mailDelete(query: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "mail-delete requires `<subject_or_sender>`") }
        if dryRun { return (true, "dry-run delete: \(q)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Move Email to Trash?", "Mettre l'email à la corbeille ?"),
            subtitle: L10n.t("Deletes first matching inbox email.", "Supprime le premier email correspondant."),
            body: "Match: \(q)", confirmLabel: L10n.t("Trash Email", "Supprimer"),
            allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user") }
        let script = """
        tell application "Mail"
            set msgs to (messages of inbox whose subject contains "\(escapeAppleScriptString(q))" or sender contains "\(escapeAppleScriptString(q))")
            if (count of msgs) is 0 then error "No matching message found"
            set m to item 1 of msgs
            set s to subject of m
            delete m
            return s
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "trashed '\(res.out)'", "") : (false, "", "Mail delete failed: \(res.err)")
    }

    // --- CONTACTS (CNContactStore) ---

    static func resolveContactHandles(query: String) -> [(name: String, emails: [String], phones: [String])] {
        let store = CNContactStore()
        guard requestContactsAccess(store) else { return [] }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: query)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        return matches.map { c in
            let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let display = full.isEmpty ? c.nickname : full
            let emails = c.emailAddresses.map { $0.value as String }
            let phones = c.phoneNumbers.map { $0.value.stringValue }
            return (display, emails, phones)
        }
    }

    static func contactsFind(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "", "contacts-find requires `<name|all>`") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let lower = q.lowercased()
        let hits: [(name: String, emails: [String], phones: [String])]
        if lower == "all" || lower == "tous" {
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let req = CNContactFetchRequest(keysToFetch: keys)
            req.sortOrder = .userDefault
            var collected: [(name: String, emails: [String], phones: [String])] = []
            do {
                try store.enumerateContacts(with: req) { c, stop in
                    let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                    let display = full.isEmpty ? c.nickname : full
                    guard !display.isEmpty else { return }
                    let emails = c.emailAddresses.map { $0.value as String }
                    let phones = c.phoneNumbers.map { $0.value.stringValue }
                    collected.append((display, emails, phones))
                    if collected.count >= 100 { stop.pointee = true }
                }
            } catch {
                return (false, "", "", "Contacts list failed: \(error.localizedDescription)")
            }
            hits = collected.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } else {
            hits = resolveContactHandles(query: q)
        }
        let lines = hits.map { h in
            var bits: [String] = []
            if !h.phones.isEmpty { bits.append("phone: \(h.phones.joined(separator: ", "))") }
            if !h.emails.isEmpty { bits.append("email: \(h.emails.joined(separator: ", "))") }
            return "- **\(h.name)**" + (bits.isEmpty ? "" : " · \(bits.joined(separator: " | "))")
        }
        let body = lines.isEmpty ? "(no contacts matched '\(q)')" : lines.joined(separator: "\n")
        return (true, "# CONTACTS: `\(q)` (\(hits.count))\nSource: dump-src\n\n\(body)", "\(hits.count) contact(s)", "")
    }

    static func contactsAdd(spec: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let fullName = parts.first, !fullName.isEmpty else {
            return (false, "", "contacts-add requires `<Full Name> [| <phone>] [| <email>] [| <company>]`")
        }
        var phone = parts.count >= 2 ? parts[1] : ""
        var email = parts.count >= 3 ? parts[2] : ""
        let company = parts.count >= 4 ? parts[3] : ""
        if email.isEmpty && phone.contains("@") {
            email = phone
            phone = ""
        }
        let nameParts = fullName.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let given = nameParts.first ?? fullName
        let family = nameParts.count > 1 ? nameParts.dropFirst().joined(separator: " ") : ""
        if dryRun { return (true, "dry-run add contact: \(fullName)", "") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        var previewLines = ["Name: \(fullName)"]
        if !phone.isEmpty { previewLines.append("Phone: \(phone)") }
        if !email.isEmpty { previewLines.append("Email: \(email)") }
        if !company.isEmpty { previewLines.append("Company: \(company)") }
        let existing = resolveContactHandles(query: fullName)
        if !existing.isEmpty {
            previewLines.append("Warning: \(existing.count) existing contact(s) already match '\(fullName)'.")
        }
        guard confirmWithScrollablePreview(
            title: L10n.t("Add Contact?", "Ajouter ce contact ?"),
            subtitle: L10n.t("Creates a new card in Apple Contacts.", "Crée une nouvelle fiche dans Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Add Contact", "Ajouter"), allowInteractive: allowInteractive, isWarning: false
        ) else { return (false, "", "cancelled by user") }
        let contact = CNMutableContact()
        contact.givenName = given
        contact.familyName = family
        if !company.isEmpty { contact.organizationName = company }
        if !phone.isEmpty {
            contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))]
        }
        if !email.isEmpty {
            contact.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: email as NSString)]
        }
        let saveReq = CNSaveRequest()
        saveReq.add(contact, toContainerWithIdentifier: nil)
        do {
            try store.execute(saveReq)
            var bits: [String] = []
            if !phone.isEmpty { bits.append(phone) }
            if !email.isEmpty { bits.append(email) }
            let detail = bits.isEmpty ? fullName : "\(fullName) (\(bits.joined(separator: ", ")))"
            return (true, detail, "")
        } catch {
            return (false, "", "failed to add contact: \(error.localizedDescription)")
        }
    }

    static func contactsEdit(query: String, body: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "contacts-edit requires `<name>` with `key: value` lines below (email:, phone:, name:, first:, last:, nickname:, company:, set email:, set phone:)") }
        let kvLines = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.contains(":") }
        guard !kvLines.isEmpty else { return (false, "", "contacts-edit requires `key: value` lines below (e.g. `email: user@example.com`, `phone: +216...`, `company: Acme`)") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: q)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        guard !matches.isEmpty else { return (false, "", "no contact matched '\(q)'") }
        let target = matches.first(where: {
            let full = [$0.givenName, $0.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return full.caseInsensitiveCompare(q) == .orderedSame || $0.nickname.caseInsensitiveCompare(q) == .orderedSame
        }) ?? matches[0]
        guard let mutable = target.mutableCopy() as? CNMutableContact else {
            return (false, "", "failed to prepare contact for editing")
        }
        let currentFull = [target.givenName, target.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let display = currentFull.isEmpty ? (target.nickname.isEmpty ? q : target.nickname) : currentFull
        var changes: [String] = []
        for line in kvLines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !val.isEmpty else { continue }
            switch key {
            case "name", "full name", "fullname", "nom":
                let parts = val.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                mutable.givenName = parts.first ?? val
                mutable.familyName = parts.count > 1 ? parts.dropFirst().joined(separator: " ") : ""
                changes.append("name -> \(val)")
            case "first", "first name", "given", "prenom", "prénom":
                mutable.givenName = val
                changes.append("first -> \(val)")
            case "last", "last name", "family":
                mutable.familyName = val
                changes.append("last -> \(val)")
            case "nickname", "surnom":
                mutable.nickname = val
                changes.append("nickname -> \(val)")
            case "company", "org", "organization", "societe", "société":
                mutable.organizationName = val
                changes.append("company -> \(val)")
            case "email", "mail", "add email", "e-mail":
                let exists = mutable.emailAddresses.contains { ($0.value as String).caseInsensitiveCompare(val) == .orderedSame }
                if !exists {
                    mutable.emailAddresses.append(CNLabeledValue(label: CNLabelHome, value: val as NSString))
                    changes.append("add email -> \(val)")
                }
            case "set email", "replace email":
                mutable.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: val as NSString)]
                changes.append("set email -> \(val)")
            case "phone", "tel", "add phone", "tél":
                let digits = val.filter { $0.isNumber }
                let exists = mutable.phoneNumbers.contains {
                    $0.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == val ||
                    (!digits.isEmpty && $0.value.stringValue.filter { $0.isNumber } == digits)
                }
                if !exists {
                    mutable.phoneNumbers.append(CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: val)))
                    changes.append("add phone -> \(val)")
                }
            case "set phone", "replace phone":
                mutable.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: val))]
                changes.append("set phone -> \(val)")
            default:
                return (false, "", "unknown contacts-edit key '\(key)' (use email:, set email:, phone:, set phone:, name:, first:, last:, nickname:, company:)")
            }
        }
        guard !changes.isEmpty else { return (false, "", "no new changes to apply for '\(display)' (values may already exist)") }
        if dryRun { return (true, "dry-run edit \(display): \(changes.joined(separator: ", "))", "") }
        var previewLines = ["Contact: \(display)"]
        if matches.count > 1 {
            previewLines.append("Warning: \(matches.count) contacts matched '\(q)'; updating '\(display)'.")
        }
        previewLines.append(contentsOf: changes.map { "• \($0)" })
        guard confirmWithScrollablePreview(
            title: L10n.t("Update Contact?", "Modifier ce contact ?"),
            subtitle: L10n.t("Updates this card in Apple Contacts.", "Met à jour cette fiche dans Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive, isWarning: false
        ) else { return (false, "", "cancelled by user") }
        let saveReq = CNSaveRequest()
        saveReq.update(mutable)
        do {
            try store.execute(saveReq)
            return (true, "\(display) (\(changes.joined(separator: ", ")))", "")
        } catch {
            return (false, "", "failed to update contact: \(error.localizedDescription)")
        }
    }

    static func contactsDelete(query: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "contacts-delete requires `<name>`") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: q)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        guard !matches.isEmpty else { return (false, "", "no contact matched '\(q)'") }
        let target = matches.first(where: {
            let full = [$0.givenName, $0.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return full.caseInsensitiveCompare(q) == .orderedSame || $0.nickname.caseInsensitiveCompare(q) == .orderedSame
        }) ?? matches[0]
        let currentFull = [target.givenName, target.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let display = currentFull.isEmpty ? (target.nickname.isEmpty ? q : target.nickname) : currentFull
        if dryRun { return (true, "dry-run delete contact: \(display)", "") }
        let phones = target.phoneNumbers.map { $0.value.stringValue }
        let emails = target.emailAddresses.map { $0.value as String }
        var previewLines = ["Name: \(display)"]
        if !phones.isEmpty { previewLines.append("Phone: \(phones.joined(separator: ", "))") }
        if !emails.isEmpty { previewLines.append("Email: \(emails.joined(separator: ", "))") }
        if matches.count > 1 {
            previewLines.append("Warning: \(matches.count) contacts matched '\(q)'; deleting only '\(display)'.")
        }
        guard confirmWithScrollablePreview(
            title: L10n.t("Delete Contact?", "Supprimer ce contact ?"),
            subtitle: L10n.t("Removes this card from Apple Contacts.", "Supprime définitivement cette fiche de Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user") }
        guard let mutable = target.mutableCopy() as? CNMutableContact else {
            return (false, "", "failed to prepare contact for deletion")
        }
        let saveReq = CNSaveRequest()
        saveReq.delete(mutable)
        do {
            try store.execute(saveReq)
            return (true, "deleted \(display)", "")
        } catch {
            return (false, "", "failed to delete contact: \(error.localizedDescription)")
        }
    }

    // --- MESSAGES (Messages.app + optional read-only chat.db) ---

    private static func resolveMessageRecipient(_ raw: String) -> (handle: String, displayName: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") || trimmed.range(of: #"^\+?[\d\s()-]{6,}$"#, options: .regularExpression) != nil {
            return (trimmed.replacingOccurrences(of: " ", with: ""), trimmed)
        }
        if let first = resolveContactHandles(query: trimmed).first {
            if let phone = first.phones.first { return (phone.replacingOccurrences(of: " ", with: ""), "\(first.name) (\(phone))") }
            if let email = first.emails.first { return (email, "\(first.name) (\(email))") }
        }
        return (trimmed, trimmed)
    }

    static func messagesDraft(target: String, body: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let rec = resolveMessageRecipient(target)
        guard !rec.handle.isEmpty else { return (false, "", "messages-draft requires `<name_or_phone>` with body below") }
        if dryRun { return (true, "dry-run draft to \(rec.displayName)", "") }
        var comps = URLComponents()
        comps.scheme = "sms"
        comps.host = "open"
        comps.queryItems = [
            URLQueryItem(name: "addresses", value: rec.handle),
            URLQueryItem(name: "body", value: body)
        ]
        guard let url = comps.url else { return (false, "", "could not build sms:// URL for '\(rec.handle)'") }
        let ok = NSWorkspace.shared.open(url)
        return ok ? (true, "draft opened for \(rec.displayName)", "") : (false, "", "failed to open Messages.app")
    }

    static func messagesSend(target: String, body: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let rec = resolveMessageRecipient(target)
        guard !rec.handle.isEmpty, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (false, "", "messages-send requires `<name_or_phone>` with message text below")
        }
        if dryRun { return (true, "dry-run send to \(rec.displayName)", "") }
        guard confirmWithScrollablePreview(
            title: L10n.t("Send Message via Messages.app?", "Envoyer ce message via Messages ?"),
            subtitle: L10n.t("Messages cannot be undone. Confirm exact recipient and text.", "Vérifiez le destinataire et le texte exact."),
            body: "To: \(rec.displayName)\nHandle: \(rec.handle)\n\n\(body)",
            confirmLabel: L10n.t("Send Message", "Envoyer"), allowInteractive: allowInteractive, isWarning: true
        ) else { return (false, "", "cancelled by user (prefer @@messages-draft)") }

        let script = """
        tell application "Messages"
            set targetService to 1st account whose service type = iMessage
            set targetBuddy to participant "\(escapeAppleScriptString(rec.handle))" of targetService
            send "\(escapeAppleScriptString(body))" to targetBuddy
        end tell
        """
        let res = runAppleScript(script)
        return res.ok ? (true, "sent to \(rec.displayName)", "") : (false, "", "Messages send failed (try @@messages-draft for SMS): \(res.err)")
    }

    static func messagesQuerySQLite(filter: String, limit: Int) -> (ok: Bool, payload: String, summary: String, error: String) {
        let dbPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db").path
        guard FileManager.default.isReadableFile(atPath: dbPath) else {
            return (false, "", "", "Messages history requires Full Disk Access (System Settings > Privacy & Security > Full Disk Access > enable Clip Dump/Terminal). Drafts & sends work without it.")
        }
        let safeFilter = filter.replacingOccurrences(of: "'", with: "''")
        let whereClause = safeFilter.isEmpty ? "" : "AND (m.text LIKE '%\(safeFilter)%' OR h.id LIKE '%\(safeFilter)%')"
        let sql = """
        SELECT datetime(m.date/1000000000 + strftime('%s','2001-01-01'), 'unixepoch', 'localtime'),
               CASE WHEN m.is_from_me=1 THEN 'Me' ELSE COALESCE(h.id,'Unknown') END,
               REPLACE(REPLACE(COALESCE(m.text,''), char(10), ' '), char(13), ' ')
        FROM message m
        LEFT JOIN handle h ON m.handle_id = h.ROWID
        WHERE m.text IS NOT NULL AND m.text != '' \(whereClause)
        ORDER BY m.date DESC
        LIMIT \(max(1, min(50, limit)));
        """
        let res = runProcess("/usr/bin/sqlite3", args: ["-readonly", "-separator", "\u{001F}", dbPath, sql], timeout: 10)
        guard res.ok else {
            return (false, "", "", "Messages read blocked (enable Full Disk Access): \(res.err)")
        }
        var lines: [String] = []
        for row in res.out.components(separatedBy: "\n") where !row.isEmpty {
            let cols = row.components(separatedBy: "\u{001F}")
            guard cols.count >= 3 else { continue }
            lines.append("- [\(cols[0])] **\(cols[1])**: \(cols[2].prefix(240))")
        }
        let label = filter.isEmpty ? "latest \(limit)" : "search '\(filter)'"
        return (true, "# MESSAGES (\(label) · \(lines.count))\nSource: dump-src\n\n\(lines.isEmpty ? "(no messages found)" : lines.joined(separator: "\n"))", "\(lines.count) msg(s)", "")
    }
}


// MARK: - 2B. Navigation & Launcher Suite (Open Links, Maps, Web Search, Reveal, Apps, Shortcuts)

extension NativeLifeBridge {
    private static let allowedOpenSchemes: Set<String> = [
        "http", "https", "obsidian", "maps", "mailto",
        "x-apple.systempreferences", "sms", "imessage", "facetime", "tel"
    ]

    private static func openOnMain(_ url: URL, appName: String = "") -> (ok: Bool, err: String) {
        let cleanApp = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanApp.isEmpty {
            let res = runProcess("/usr/bin/open", args: ["-a", cleanApp, url.absoluteString], timeout: 10)
            return (res.ok, res.err)
        }
        var ok = false
        let block = { ok = NSWorkspace.shared.open(url) }
        if Thread.isMainThread { block() } else { DispatchQueue.main.sync { block() } }
        return (ok, ok ? "" : "macOS could not open URL")
    }

    private static func urlEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func openLink(spec: String, root: URL, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard var rawURL = parts.first, !rawURL.isEmpty else {
            return (false, "", "open requires `<url_or_deeplink> [| <AppName>]`")
        }
        let appName = parts.count >= 2 ? parts[1] : ""
        // Auto-prefix https:// for bare domains like "github.com/user"
        if !rawURL.contains("://") && !rawURL.hasPrefix("mailto:") && !rawURL.hasPrefix("tel:") && !rawURL.hasPrefix("sms:") && rawURL.contains(".") && !rawURL.contains(" ") {
            rawURL = "https://" + rawURL
        }
        guard let url = URL(string: rawURL), let scheme = url.scheme?.lowercased() else {
            return (false, "", "invalid URL: '\(rawURL)'")
        }
        guard allowedOpenSchemes.contains(scheme) else {
            return (false, "", "blocked URL scheme '\(scheme):' for safety")
        }
        if dryRun {
            return (true, "dry-run open: \(url.absoluteString)", "")
        }
        // Always confirm external http(s) links to guard against phishing/redirects
        if scheme == "http" || scheme == "https" {
            let host = url.host ?? "(unknown host)"
            let targetApp = appName.isEmpty ? "default browser" : appName
            guard confirmWithScrollablePreview(
                title: L10n.t("Open External Link?", "Ouvrir ce lien externe ?"),
                subtitle: L10n.t("Host: \(host) -> \(targetApp)", "Domaine : \(host) -> \(targetApp)"),
                body: url.absoluteString,
                confirmLabel: L10n.t("Open Link", "Ouvrir"),
                allowInteractive: allowInteractive
            ) else {
                return (false, "", "cancelled by user")
            }
        }
        let res = openOnMain(url, appName: appName)
        return res.ok ? (true, url.absoluteString, "") : (false, "", "failed to open link: \(res.err)")
    }

    static func revealInFinder(pathRaw: String, root: URL, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        var clean = pathRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        if clean.isEmpty { clean = "." }
        if clean.hasPrefix("./") { clean = String(clean.dropFirst(2)) }
        guard !clean.hasPrefix("/"), !clean.components(separatedBy: "/").contains("..") else {
            return (false, "", "reveal path must stay relative inside workspace")
        }
        let target = root.appendingPathComponent(clean).standardizedFileURL
        guard target.path.hasPrefix(root.standardizedFileURL.path) else {
            return (false, "", "reveal target escapes workspace")
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            return (false, "", "file/folder does not exist: \(clean)")
        }
        if dryRun { return (true, "dry-run reveal: \(clean)", "") }
        let block = { NSWorkspace.shared.activateFileViewerSelecting([target]) }
        if Thread.isMainThread { block() } else { DispatchQueue.main.sync { block() } }
        return (true, clean, "")
    }

    static func openApp(nameRaw: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let appName = nameRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        guard !appName.isEmpty else { return (false, "", "app-open requires `<AppName>`") }
        if dryRun { return (true, "dry-run launch: \(appName)", "") }
        let res = runProcess("/usr/bin/open", args: ["-a", appName], timeout: 10)
        return res.ok ? (true, "launched \(appName)", "") : (false, "", "could not open app '\(appName)': \(res.err)")
    }

    static func openMapsPlace(query: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "maps requires `<place_or_address>`") }
        let useApple = (tag.lowercased() == "apple")
        let urlStr = useApple
            ? "maps://?q=\(urlEncode(q))"
            : "https://www.google.com/maps/search/?api=1&query=\(urlEncode(q))"
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode maps URL") }
        if dryRun { return (true, "dry-run maps: \(q)", "") }
        let res = openOnMain(url)
        let provider = useApple ? "Apple Maps" : "Google Maps"
        return res.ok ? (true, "\(provider): \(q)", "") : (false, "", "failed to open \(provider): \(res.err)")
    }

    static func openMapsRoute(spec: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let routePart = parts.first, !routePart.isEmpty else {
            return (false, "", "maps-route requires `<from> -> <to> [| transit|walk|drive]` (or just `<to>`)")
        }
        let rawMode = (parts.count >= 2 ? parts[1] : "transit").lowercased()
        let mode: String
        let appleFlag: String
        switch rawMode {
        case "walk", "walking", "pied", "marche", "w":
            mode = "walking"; appleFlag = "w"
        case "drive", "driving", "car", "voiture", "d":
            mode = "driving"; appleFlag = "d"
        default:
            mode = "transit"; appleFlag = "r"
        }

        let origin: String
        let dest: String
        if let r = routePart.range(of: "->") {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else if let r = routePart.range(of: " to ", options: .caseInsensitive) {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else if let r = routePart.range(of: " vers ", options: .caseInsensitive) {
            origin = String(routePart[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            dest = String(routePart[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        } else {
            origin = ""
            dest = routePart
        }
        guard !dest.isEmpty else { return (false, "", "maps-route destination cannot be empty") }

        let useApple = (tag.lowercased() == "apple")
        let urlStr: String
        if useApple {
            urlStr = origin.isEmpty
                ? "maps://?daddr=\(urlEncode(dest))&dirflg=\(appleFlag)"
                : "maps://?saddr=\(urlEncode(origin))&daddr=\(urlEncode(dest))&dirflg=\(appleFlag)"
        } else {
            urlStr = origin.isEmpty
                ? "https://www.google.com/maps/dir/?api=1&destination=\(urlEncode(dest))&travelmode=\(mode)"
                : "https://www.google.com/maps/dir/?api=1&origin=\(urlEncode(origin))&destination=\(urlEncode(dest))&travelmode=\(mode)"
        }
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode directions URL") }
        let label = origin.isEmpty ? "-> \(dest) (\(mode))" : "\(origin) -> \(dest) (\(mode))"
        if dryRun { return (true, "dry-run route: \(label)", "") }
        let res = openOnMain(url)
        let provider = useApple ? "Apple Maps" : "Google Maps"
        return res.ok ? (true, "\(provider): \(label)", "") : (false, "", "failed to open \(provider): \(res.err)")
    }

    static func openWebSearch(spec: String, tag: String, dryRun: Bool) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else {
            return (false, "", "web-search requires `<query> [| <AppName>] [#google|#youtube|#maps|#github|#perplexity]`")
        }
        let appName = parts.count >= 2 ? parts[1] : ""
        let engine = tag.lowercased()
        let urlStr: String
        switch engine {
        case "youtube", "yt":
            urlStr = "https://www.youtube.com/results?search_query=\(urlEncode(q))"
        case "maps", "map":
            urlStr = "https://www.google.com/maps/search/?api=1&query=\(urlEncode(q))"
        case "github", "gh":
            urlStr = "https://github.com/search?q=\(urlEncode(q))"
        case "perplexity", "pplx":
            urlStr = "https://www.perplexity.ai/search?q=\(urlEncode(q))"
        default:
            urlStr = "https://www.google.com/search?q=\(urlEncode(q))"
        }
        guard let url = URL(string: urlStr) else { return (false, "", "could not encode search URL") }
        if dryRun { return (true, "dry-run search: \(q)", "") }
        let res = openOnMain(url, appName: appName)
        return res.ok ? (true, "\(engine.isEmpty ? "google" : engine): \(q)", "") : (false, "", "web search failed: \(res.err)")
    }

    static func runAppleShortcut(nameRaw: String, inputText: String, dryRun: Bool, allowInteractive: Bool) -> (ok: Bool, detail: String, error: String) {
        let name = nameRaw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\n"))
        guard !name.isEmpty else { return (false, "", "shortcut requires `<ShortcutName>`") }
        if dryRun { return (true, "dry-run shortcut: \(name)", "") }
        let bodyPreview = inputText.isEmpty ? "Shortcut: \(name)" : "Shortcut: \(name)\n\nInput:\n\(inputText)"
        guard confirmWithScrollablePreview(
            title: L10n.t("Run Apple Shortcut?", "Exécuter le raccourci Apple ?"),
            subtitle: L10n.t("Executes '\(name)' via macOS Shortcuts.", "Lance « \(name) » via Raccourcis macOS."),
            body: bodyPreview,
            confirmLabel: L10n.t("Run Shortcut", "Exécuter"),
            allowInteractive: allowInteractive
        ) else { return (false, "", "cancelled by user") }

        var args = ["run", name]
        var tempURL: URL? = nil
        if !inputText.isEmpty {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("clipdump-sc-\(UUID().uuidString.prefix(8)).txt")
            do {
                try inputText.write(to: tmp, atomically: true, encoding: .utf8)
                args.append(contentsOf: ["--input-path", tmp.path])
                tempURL = tmp
            } catch {
                return (false, "", "could not prepare shortcut input: \(error.localizedDescription)")
            }
        }
        defer {
            if let tmp = tempURL { try? FileManager.default.removeItem(at: tmp) }
        }
        let res = runProcess("/usr/bin/shortcuts", args: args, timeout: 60)
        return res.ok ? (true, "ran shortcut '\(name)'", "") : (false, "", "shortcut failed: \(res.err)")
    }
}

// MARK: - 3. Unified Dispatcher for Router handleFrame

func handleLifeFrame(_ ctx: FrameContext, allowInteractivePrompt: Bool) -> FrameOutcome? {
    let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest

    switch ctx.kind {
    case "calendar-list":
        let res = NativeLifeBridge.calendarList()
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "calendar-read":
        let res = NativeLifeBridge.calendarRead(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "calendar-find":
        let res = NativeLifeBridge.calendarFind(spec: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "calendar-free":
        let res = NativeLifeBridge.calendarFree(spec: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CAL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "calendar-add":
        let res = NativeLifeBridge.calendarAdd(spec: spec, notes: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "added")

    case "calendar-edit":
        let res = NativeLifeBridge.calendarEdit(spec: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "updated")

    case "calendar-move":
        let res = NativeLifeBridge.calendarMove(spec: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "moved")

    case "calendar-delete":
        let res = NativeLifeBridge.calendarDelete(spec: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CAL", target: res.detail, detail: "deleted")
        return FrameOutcome(ok: true, badge: "CAL", target: res.detail, detail: "deleted")

    case "reminders-lists":
        let res = NativeLifeBridge.remindersLists()
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "reminders-read":
        let res = NativeLifeBridge.remindersRead(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "reminders-find":
        let res = NativeLifeBridge.remindersFind(spec: spec, tag: ctx.tag)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "REM", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "reminders-add":
        let res = NativeLifeBridge.remindersAdd(spec: spec, notes: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "added")

    case "reminders-edit":
        let res = NativeLifeBridge.remindersEdit(spec: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "updated")

    case "reminders-move":
        let res = NativeLifeBridge.remindersMove(spec: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "moved")

    case "reminders-done":
        let res = NativeLifeBridge.remindersDone(query: spec, done: true, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "completed")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "completed")

    case "reminders-undo":
        let res = NativeLifeBridge.remindersDone(query: spec, done: false, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "reopened")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "reopened")

    case "reminders-delete":
        let res = NativeLifeBridge.remindersDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "REM", target: res.detail, detail: "deleted")
        return FrameOutcome(ok: true, badge: "REM", target: res.detail, detail: "deleted")

    case "timer-start":
        let res = TimerManager.shared.start(spec: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "TIMER", target: res.detail, detail: "started")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "started")

    case "timer-list":
        let res = TimerManager.shared.list()
        logActionOk(badge: "TIMER", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "timer-pause":
        let res = TimerManager.shared.pause(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "TIMER", target: res.detail, detail: "paused")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "paused")

    case "timer-resume":
        let res = TimerManager.shared.resume(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "TIMER", target: res.detail, detail: "resumed")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "resumed")

    case "timer-edit":
        let res = TimerManager.shared.edit(spec: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "TIMER", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "updated")

    case "timer-stop":
        let res = TimerManager.shared.stop(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "TIMER", target: res.detail, detail: "stopped")
        return FrameOutcome(ok: true, badge: "TIMER", target: res.detail, detail: "stopped")

    case "mail-read":
        let res = NativeLifeBridge.mailRead(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "mail-find":
        let res = NativeLifeBridge.mailFind(spec: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "mail-open":
        let res = NativeLifeBridge.mailOpen(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "mail-draft":
        let res = NativeLifeBridge.mailDraft(spec: spec, body: ctx.body, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "draft opened")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "draft opened")

    case "mail-reply":
        let res = NativeLifeBridge.mailReply(query: spec, body: ctx.body, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "reply draft opened")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "reply draft opened")

    case "mail-send":
        let res = NativeLifeBridge.mailSend(spec: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "sent")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "sent")

    case "mail-mark":
        let res = NativeLifeBridge.mailMark(spec: spec, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "marked")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "marked")

    case "mail-move":
        let res = NativeLifeBridge.mailMove(spec: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "moved")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "moved")

    case "mail-delete":
        let res = NativeLifeBridge.mailDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAIL", target: res.detail, detail: "trashed")
        return FrameOutcome(ok: true, badge: "MAIL", target: res.detail, detail: "trashed")

    case "contacts-find":
        let res = NativeLifeBridge.contactsFind(query: spec)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CONT", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "CONT", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "contacts-add":
        let res = NativeLifeBridge.contactsAdd(spec: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CONT", target: res.detail, detail: "added")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "added")

    case "contacts-edit":
        let res = NativeLifeBridge.contactsEdit(query: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CONT", target: res.detail, detail: "updated")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "updated")

    case "contacts-delete":
        let res = NativeLifeBridge.contactsDelete(query: spec, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "CONT", target: res.detail, detail: "deleted")
        return FrameOutcome(ok: true, badge: "CONT", target: res.detail, detail: "deleted")

    case "messages-draft":
        let res = NativeLifeBridge.messagesDraft(target: spec, body: ctx.body, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MSG", target: res.detail, detail: "draft opened")
        return FrameOutcome(ok: true, badge: "MSG", target: res.detail, detail: "draft opened")

    case "messages-send":
        let res = NativeLifeBridge.messagesSend(target: spec, body: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MSG", target: res.detail, detail: "sent")
        return FrameOutcome(ok: true, badge: "MSG", target: res.detail, detail: "sent")

    case "messages-read":
        let limit = max(1, min(50, Int(spec.trimmingCharacters(in: .whitespaces)) ?? 15))
        let filter = Int(spec.trimmingCharacters(in: .whitespaces)) == nil ? spec : ""
        let res = NativeLifeBridge.messagesQuerySQLite(filter: filter, limit: limit)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MSG", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MSG", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "messages-find":
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let q = parts.first ?? ""
        let limit = max(1, min(50, (parts.count >= 2 ? Int(parts[1]) : nil) ?? 20))
        let res = NativeLifeBridge.messagesQuerySQLite(filter: q, limit: limit)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MSG", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "MSG", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    case "open":
        let res = NativeLifeBridge.openLink(spec: spec, root: ctx.root, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "OPEN", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "OPEN", target: res.detail, detail: "opened")

    case "reveal":
        let res = NativeLifeBridge.revealInFinder(pathRaw: spec, root: ctx.root, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "FINDER", target: res.detail, detail: "revealed")
        return FrameOutcome(ok: true, badge: "FINDER", target: res.detail, detail: "revealed")

    case "app-open":
        let res = NativeLifeBridge.openApp(nameRaw: spec, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "APP", target: res.detail, detail: "launched")
        return FrameOutcome(ok: true, badge: "APP", target: res.detail, detail: "launched")

    case "maps":
        let res = NativeLifeBridge.openMapsPlace(query: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "MAPS", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "MAPS", target: res.detail, detail: "opened")

    case "maps-route":
        let res = NativeLifeBridge.openMapsRoute(spec: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "ROUTE", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "ROUTE", target: res.detail, detail: "opened")

    case "web-search":
        let res = NativeLifeBridge.openWebSearch(spec: spec, tag: ctx.tag, dryRun: ctx.dryRun)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "WEB", target: res.detail, detail: "opened")
        return FrameOutcome(ok: true, badge: "WEB", target: res.detail, detail: "opened")

    case "shortcut":
        let res = NativeLifeBridge.runAppleShortcut(nameRaw: spec, inputText: ctx.body, dryRun: ctx.dryRun, allowInteractive: allowInteractivePrompt)
        guard res.ok else { logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error); return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error) }
        logActionOk(badge: "SHORT", target: res.detail, detail: "done")
        return FrameOutcome(ok: true, badge: "SHORT", target: res.detail, detail: "done")

    default:
        return nil
    }
}
