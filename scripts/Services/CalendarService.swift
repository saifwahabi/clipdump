import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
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

    static func calendarAdd(spec: String, notes: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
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
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Add Calendar Event?", "Ajouter un événement au calendrier ?"),
            subtitle: L10n.t("Review details before saving to Apple Calendar.", "Vérifiez avant l'ajout au calendrier."),
            body: preview, confirmLabel: L10n.t("Add Event", "Ajouter"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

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

    static func calendarEdit(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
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
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Update Calendar Event?", "Modifier l'événement ?"),
            subtitle: L10n.t("Review changes before saving.", "Vérifiez les modifications."),
            body: before + after, confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        ev.title = newTitle; ev.startDate = newStart; ev.endDate = newEnd; ev.location = newLoc; ev.notes = newNotes
        if let calObj = store.calendars(for: .event).first(where: { $0.title.lowercased() == newCalName.lowercased() }) {
            ev.calendar = calObj
        }
        do { try store.save(ev, span: .thisEvent, commit: true); return (true, "\(newTitle) · \(df.string(from: newStart))", "") }
        catch { return (false, "", "failed to update event: \(error.localizedDescription)") }
    }

    static func calendarMove(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return (false, "", "calendar-move requires `<query> | <new_start> [| <new_duration_min>]`") }
        var body = "start: \(parts[1])"
        if parts.count >= 3 { body += "\nduration: \(parts[2])" }
        return calendarEdit(spec: parts[0], body: body, dryRun: dryRun, allowInteractive: allowInteractive, batch: batch)
    }

    static func calendarDelete(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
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
        let auth = authorizeAIAction(
            category: .calendarDelete,
            title: L10n.t("Delete Calendar Event?", "Supprimer l'événement ?"),
            subtitle: L10n.t("This removes the event from Apple Calendar.", "Supprime définitivement cet événement."),
            body: "\(ev.title ?? "Untitled")\n\(df.string(from: ev.startDate)) - \(df.string(from: ev.endDate))\nCalendar: \(ev.calendar?.title ?? "")",
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        do { try store.remove(ev, span: .thisEvent, commit: true); return (true, "deleted \(ev.title ?? query)", "") }
        catch { return (false, "", "failed to remove event: \(error.localizedDescription)") }
    }

}
