import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

struct LifeTimerRecord: Codable, Equatable {
    let id: String
    var label: String
    var totalSeconds: Int
    var remainingSeconds: Int
    var fireAt: Date?
    var isPaused: Bool
    var createdAt: Date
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
