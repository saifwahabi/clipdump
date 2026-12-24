import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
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

    static func remindersAdd(spec: String, notes: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let title = parts.first, !title.isEmpty else {
            return (false, "", "reminders-add requires `<Title> [| <due>] [| <list>] [| <low|med|high>]`")
        }
        let dueDate = parts.count >= 2 && !parts[1].isEmpty ? parseDateFlexible(parts[1]) : nil
        let listName = parts.count >= 3 ? parts[2] : ""
        let prio = parts.count >= 4 ? parsePriority(parts[3]) : 0
        let preview = "Title: \(title)\nDue: \(parts.count >= 2 && !parts[1].isEmpty ? parts[1] : "(none)")\nList: \(listName.isEmpty ? "(default)" : listName)\nPriority: \(parts.count >= 4 ? parts[3] : "none")" + (notes.isEmpty ? "" : "\n\nNotes:\n\(notes)")
        if dryRun { return (true, "dry-run: \(title)", "") }
        let auth = authorizeAIAction(
            category: .remindersWrite,
            title: L10n.t("Add Reminder?", "Ajouter un rappel ?"),
            subtitle: L10n.t("Review details before saving to Apple Reminders.", "Vérifiez avant d'ajouter aux Rappels."),
            body: preview, confirmLabel: L10n.t("Add Reminder", "Ajouter"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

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

    static func remindersEdit(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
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
        let auth = authorizeAIAction(
            category: .remindersWrite,
            title: L10n.t("Update Reminder?", "Modifier le rappel ?"),
            subtitle: L10n.t("Review changes before saving.", "Vérifiez les modifications."),
            body: before + after, confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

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

    static func remindersMove(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let sep = spec.contains("->") ? "->" : (spec.contains(" vers ") ? " vers " : "|")
        let parts = spec.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else {
            return (false, "", "reminders-move requires `<query> -> <target_list>`")
        }
        return remindersEdit(spec: parts[0], body: "list: \(parts[1])", dryRun: dryRun, allowInteractive: allowInteractive, batch: batch)
    }

    static func remindersDone(query: String, done: Bool, dryRun: Bool, allowInteractive: Bool = true, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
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
        let auth = authorizeAIAction(
            category: .remindersWrite,
            title: done ? L10n.t("Complete Reminder?", "Terminer le rappel ?") : L10n.t("Reopen Reminder?", "Rouvrir le rappel ?"),
            subtitle: rem.calendar?.title ?? "Reminders",
            body: rem.title ?? q,
            confirmLabel: done ? L10n.t("Complete", "Terminer") : L10n.t("Reopen", "Rouvrir"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        rem.isCompleted = done
        do { try store.save(rem, commit: true); return (true, "\(done ? "completed" : "reopened") \(rem.title ?? q)", "") }
        catch { return (false, "", "failed to update reminder: \(error.localizedDescription)") }
    }

    static func remindersDelete(query: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "reminders-delete requires a title substring") }
        let store = EKEventStore()
        guard requestRemindersAccess(store) else { return (false, "", "Reminders access denied.") }
        guard let rem = fetchRemindersSync(store, predicate: store.predicateForReminders(in: nil)).first(where: { ($0.title ?? "").lowercased().contains(q.lowercased()) }) else {
            return (false, "", "no reminder matched '\(q)'")
        }
        if dryRun { return (true, "dry-run delete: \(rem.title ?? q)", "") }
        let auth = authorizeAIAction(
            category: .remindersDelete,
            title: L10n.t("Delete Reminder?", "Supprimer le rappel ?"),
            subtitle: L10n.t("Removes this reminder from Apple Reminders.", "Supprime définitivement ce rappel."),
            body: "\(rem.title ?? q)\nList: \(rem.calendar?.title ?? "")",
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        do { try store.remove(rem, commit: true); return (true, "deleted \(rem.title ?? q)", "") }
        catch { return (false, "", "failed to delete reminder: \(error.localizedDescription)") }
    }

}
