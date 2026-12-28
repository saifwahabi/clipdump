import Foundation
import AppKit
import EventKit

// ── Plan v3 ↔ Calendar & Reminders Bridge ──
// Schedules timed plan tasks into real free Calendar slots, exports tasks to
// Apple Reminders, and syncs completed Reminders back into the plan Markdown.

extension NativeLifeBridge {
    private static func resolve_plan_task_indices(
        tasks: [PlanTask],
        raw_selector: String,
        default_timed_only: Bool
    ) -> [Int] {
        let clean = raw_selector.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = clean.lowercased()

        if clean.isEmpty || low == "timed" {
            if default_timed_only {
                let timed = tasks.indices.filter { !tasks[$0].done && tasks[$0].estimatedMinutes > 0 }
                if !timed.isEmpty { return timed }
            }
            return tasks.indices.filter { !tasks[$0].done }
        }
        if ["all", "*", "tous"].contains(low) {
            return tasks.indices.filter { !tasks[$0].done }
        }

        var selected_set = Set<Int>()
        for token in clean.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }) {
            let tok_low = token.lowercased()
            if tok_low.hasPrefix("group:") || tok_low.hasPrefix("groupe:") {
                let group_q = String(token.dropFirst(token.firstIndex(of: ":")!.utf16Offset(in: token) + 1))
                    .trimmingCharacters(in: .whitespaces).lowercased()
                for idx in tasks.indices where !tasks[idx].done && tasks[idx].group.lowercased().contains(group_q) {
                    selected_set.insert(idx)
                }
                continue
            }
            if token.contains("..") {
                let bounds = token.components(separatedBy: "..").map {
                    $0.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: "T", with: "")
                }
                if bounds.count == 2, let a = Int(bounds[0]), let b = Int(bounds[1]) {
                    let lo = max(1, min(a, b))
                    let hi = min(tasks.count, max(a, b))
                    if lo <= hi {
                        for num in lo...hi where !tasks[num - 1].done { selected_set.insert(num - 1) }
                    }
                    continue
                }
            }
            if let rx = try? NSRegularExpression(pattern: #"^T?(\d+)$"#, options: .caseInsensitive),
               let match = rx.firstMatch(in: token, range: NSRange(location: 0, length: (token as NSString).length)) {
                let num_str = (token as NSString).substring(with: match.range(at: 1))
                if let num = Int(num_str), num >= 1 && num <= tasks.count && !tasks[num - 1].done {
                    selected_set.insert(num - 1)
                    continue
                }
            }
            for idx in tasks.indices where !tasks[idx].done && tasks[idx].title.lowercased().contains(tok_low) {
                selected_set.insert(idx)
            }
        }
        return selected_set.sorted()
    }

    private static func parse_hour_window(_ raw: String) -> (start_h: Int, start_m: Int, end_h: Int, end_m: Int) {
        let parts = raw.trimmingCharacters(in: .whitespaces).components(separatedBy: "-")
        if parts.count == 2 {
            let start_parts = parts[0].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
            let end_parts = parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
            if start_parts.count >= 2, end_parts.count >= 2,
               (0...23).contains(start_parts[0]), (0...59).contains(start_parts[1]),
               (0...23).contains(end_parts[0]), (0...59).contains(end_parts[1]) {
                return (start_parts[0], start_parts[1], end_parts[0], end_parts[1])
            }
        }
        return (8, 0, 22, 0)
    }

    private static func fetch_reminders_sync(_ store: EKEventStore, predicate: NSPredicate) -> [EKReminder] {
        let sem = DispatchSemaphore(value: 0)
        var result: [EKReminder] = []
        store.fetchReminders(matching: predicate) { list in
            result = list ?? []
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15)
        return result
    }

    // ── @@plan-schedule ──
    static func planSchedule(
        projectPath: String,
        spec: String,
        body: String,
        tag: String,
        dryRun: Bool,
        allowInteractive: Bool,
        batch: BatchPermissionContext? = nil
    ) -> (ok: Bool, summary: String, payload: String, copied: Bool, error: String) {
        let clean_tag = tag.lowercased()
        let preview_only = dryRun || clean_tag.contains("preview") || clean_tag.contains("dry")
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title_query = parts.first ?? ""
        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: title_query)
        guard let plan = matches.first else {
            return (false, "", "", false, title_query.isEmpty ? "no active plan found" : "no plan matched '\(title_query)'")
        }

        let kv = parseKeyValueBody(body)
        let selector = parts.count >= 2 ? parts[1] : ""
        let range_raw = (parts.count >= 3 && !parts[2].isEmpty) ? parts[2] : "today..7d"
        let win_raw = (parts.count >= 4 && !parts[3].isEmpty) ? parts[3] : "08:00-22:00"
        let win = parse_hour_window(win_raw)
        let buffer_min = max(0, kv["buffer"].flatMap { Int($0.replacingOccurrences(of: "m", with: "")) } ?? 10)
        let cal_name = kv["calendar"] ?? ""
        let default_task_min = max(15, kv["default_duration"].flatMap { Int($0.replacingOccurrences(of: "m", with: "")) } ?? 30)

        guard let range = resolveExplicitDateRange(range_raw) else {
            return (false, "", "", false, "invalid schedule range '\(range_raw)'")
        }

        let task_indices = resolve_plan_task_indices(tasks: plan.tasks, raw_selector: selector, default_timed_only: selector.isEmpty || selector.lowercased() == "timed")
        guard !task_indices.isEmpty else {
            return (true, "no unchecked tasks to schedule in '\(plan.title)'", "", false, "")
        }

        let store = EKEventStore()
        guard requestEventsAccess(store) else {
            return (false, "", "", false, "Calendar access denied.")
        }

        let existing_events = store.events(matching: store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }

        let plan_marker_prefix = "[Plan: \(plan.title) · "
        let already_tagged_ids: Set<String> = Set(existing_events.compactMap { ev in
            let notes = ev.notes ?? ""
            guard let start_rng = notes.range(of: plan_marker_prefix) else { return nil }
            let tail = notes[start_rng.upperBound...]
            if let end_rng = tail.firstIndex(of: "]") {
                return String(tail[..<end_rng]).trimmingCharacters(in: .whitespaces)
            }
            return nil
        })

        let calendar = Calendar.current
        let now_rounded: Date = {
            let epoch = Int(Date().timeIntervalSince1970)
            let rem = epoch % 300
            return Date(timeIntervalSince1970: TimeInterval(rem == 0 ? epoch : epoch + (300 - rem)))
        }()

        var free_windows: [(start: Date, end: Date)] = []
        var cursor_day = calendar.startOfDay(for: range.start)
        let timed_existing = existing_events.filter { !$0.isAllDay }
        while cursor_day < range.end {
            let day_start = calendar.date(bySettingHour: win.start_h, minute: win.start_m, second: 0, of: cursor_day)!
            let day_end = calendar.date(bySettingHour: win.end_h, minute: win.end_m, second: 0, of: cursor_day)!
            let effective_start = max(day_start, max(range.start, now_rounded))
            let effective_end = min(day_end, range.end)
            if effective_start < effective_end {
                let busy: [(Date, Date)] = timed_existing.compactMap { ev in
                    let s = max(ev.startDate.addingTimeInterval(TimeInterval(-buffer_min * 60)), effective_start)
                    let e = min(ev.endDate.addingTimeInterval(TimeInterval(buffer_min * 60)), effective_end)
                    return s < e ? (s, e) : nil
                }.sorted { $0.0 < $1.0 }

                var merged: [(Date, Date)] = []
                for interval in busy {
                    if let last = merged.last, interval.0 <= last.1 {
                        merged[merged.count - 1].1 = max(last.1, interval.1)
                    } else {
                        merged.append(interval)
                    }
                }
                var cursor = effective_start
                for interval in merged {
                    if interval.0 > cursor { free_windows.append((cursor, interval.0)) }
                    cursor = max(cursor, interval.1)
                }
                if effective_end > cursor { free_windows.append((cursor, effective_end)) }
            }
            cursor_day = calendar.date(byAdding: .day, value: 1, to: cursor_day)!
        }

        struct PlannedSlot {
            let task: PlanTask
            let duration_min: Int
            let start: Date
            let end: Date
        }

        var planned_slots: [PlannedSlot] = []
        var skipped_already_scheduled: [String] = []
        var unplaced_tasks: [String] = []
        var window_idx = 0
        var window_cursor = free_windows.first?.start ?? range.start

        for ti in task_indices {
            let task = plan.tasks[ti]
            if already_tagged_ids.contains(task.id) {
                skipped_already_scheduled.append("\(task.id) (\(task.title))")
                continue
            }
            let dur_min = task.estimatedMinutes > 0 ? task.estimatedMinutes : default_task_min
            let dur_sec = TimeInterval(dur_min * 60)
            var placed = false

            while window_idx < free_windows.count {
                let win_end = free_windows[window_idx].end
                let slot_start = max(window_cursor, free_windows[window_idx].start)
                let slot_end = slot_start.addingTimeInterval(dur_sec)
                if slot_end <= win_end {
                    planned_slots.append(PlannedSlot(task: task, duration_min: dur_min, start: slot_start, end: slot_end))
                    window_cursor = slot_end.addingTimeInterval(TimeInterval(buffer_min * 60))
                    placed = true
                    break
                } else {
                    window_idx += 1
                    if window_idx < free_windows.count {
                        window_cursor = free_windows[window_idx].start
                    }
                }
            }
            if !placed {
                unplaced_tasks.append("\(task.id) (\(task.title) · \(dur_min)m)")
            }
        }

        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let slot_lines = planned_slots.map { s in
            "- `\(s.task.id)` **\(s.task.title)** · \(df.string(from: s.start)) - \(String(df.string(from: s.end).suffix(5))) (\(s.duration_min)m)"
        }

        if preview_only {
            var parts_out = ["# PLAN SCHEDULE PREVIEW: \(plan.title) (\(planned_slots.count) block(s))", "Source: dump-src"]
            parts_out.append(slot_lines.isEmpty ? "(no slots could be placed)" : slot_lines.joined(separator: "\n"))
            if !skipped_already_scheduled.isEmpty {
                parts_out.append("Already scheduled: " + skipped_already_scheduled.joined(separator: ", "))
            }
            if !unplaced_tasks.isEmpty {
                parts_out.append("Did not fit in \(range.label): " + unplaced_tasks.joined(separator: ", "))
            }
            return (true, "preview: \(planned_slots.count) block(s)", parts_out.joined(separator: "\n\n"), true, "")
        }

        guard !planned_slots.isEmpty else {
            let reason = !skipped_already_scheduled.isEmpty
                ? "all matching tasks are already scheduled in \(range.label)"
                : "no free slots large enough in \(range.label) (\(win_raw))"
            return (false, "", "", false, reason)
        }

        let preview_text = planned_slots.map { s in
            "[\(s.task.id)] \(s.task.title) -> \(df.string(from: s.start)) - \(String(df.string(from: s.end).suffix(5))) (\(s.duration_min)m)"
        }.joined(separator: "\n")
            + (skipped_already_scheduled.isEmpty ? "" : "\n\nSkipped (already scheduled): \(skipped_already_scheduled.count)")
            + (unplaced_tasks.isEmpty ? "" : "\nUnplaced (no room): \(unplaced_tasks.joined(separator: ", "))")

        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Schedule \(planned_slots.count) Plan Task(s)?", "Planifier \(planned_slots.count) tâche(s) ?"),
            subtitle: "Plan: \(plan.title) · \(range.label)",
            body: preview_text,
            confirmLabel: L10n.t("Schedule All", "Tout planifier"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", "", false, auth.reason) }

        let target_cal = (!cal_name.isEmpty ? store.calendars(for: .event).first { $0.title.lowercased() == cal_name.lowercased() } : nil)
            ?? store.defaultCalendarForNewEvents

        var saved_count = 0
        for s in planned_slots {
            let ev = EKEvent(eventStore: store)
            ev.title = s.task.title
            ev.startDate = s.start
            ev.endDate = s.end
            ev.calendar = target_cal
            ev.notes = "[Plan: \(plan.title) · \(s.task.id)]" + (s.task.group.isEmpty ? "" : "\nGroup: \(s.task.group)") + (s.task.note.isEmpty ? "" : "\n\(s.task.note)")
            do { try store.save(ev, span: .thisEvent, commit: false); saved_count += 1 } catch {}
        }
        do { try store.commit() } catch {
            return (false, "", "", false, "failed to save scheduled tasks: \(error.localizedDescription)")
        }
        let summary = "scheduled \(saved_count)/\(planned_slots.count) task(s) from '\(plan.title)'"
        return (true, summary, "", false, "")
    }

    // ── @@plan-remind ──
    static func planRemind(
        projectPath: String,
        spec: String,
        dryRun: Bool,
        allowInteractive: Bool,
        batch: BatchPermissionContext? = nil
    ) -> (ok: Bool, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title_query = parts.first ?? ""
        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: title_query)
        guard let plan = matches.first else {
            return (false, "", title_query.isEmpty ? "no active plan found" : "no plan matched '\(title_query)'")
        }
        let selector = parts.count >= 2 ? parts[1] : "all"
        let list_name = parts.count >= 3 ? parts[2] : ""
        let prio_raw = (parts.count >= 4 ? parts[3] : "").lowercased()
        let prio_val = (prio_raw == "high" || prio_raw == "1") ? 1 : ((prio_raw == "med" || prio_raw == "medium" || prio_raw == "5") ? 5 : ((prio_raw == "low" || prio_raw == "9") ? 9 : 0))

        let task_indices = resolve_plan_task_indices(tasks: plan.tasks, raw_selector: selector, default_timed_only: false)
        guard !task_indices.isEmpty else {
            return (true, "no unchecked tasks to export to Reminders", "")
        }

        let store = EKEventStore()
        guard requestRemindersAccess(store) else {
            return (false, "", "Reminders access denied.")
        }

        let target_list = (!list_name.isEmpty ? store.calendars(for: .reminder).first { $0.title.lowercased() == list_name.lowercased() } : nil)
            ?? store.defaultCalendarForNewReminders()
        let existing_open = fetch_reminders_sync(store, predicate: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: target_list.map { [$0] }))
        let existing_markers = Set(existing_open.compactMap { rem -> String? in
            let n = rem.notes ?? ""
            let prefix = "[Plan: \(plan.title) · "
            guard let s = n.range(of: prefix) else { return nil }
            let tail = n[s.upperBound...]
            return tail.firstIndex(of: "]").map { String(tail[..<$0]).trimmingCharacters(in: .whitespaces) }
        })
        let existing_titles = Set(existing_open.map { ($0.title ?? "").lowercased() })

        var scheduled_due_by_id: [String: Date] = [:]
        if requestEventsAccess(store) {
            let cal = Calendar.current
            let start = cal.startOfDay(for: Date())
            let end = cal.date(byAdding: .day, value: 30, to: start)!
            let prefix = "[Plan: \(plan.title) · "
            for ev in store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)) {
                let n = ev.notes ?? ""
                if let s = n.range(of: prefix) {
                    let tail = n[s.upperBound...]
                    if let e = tail.firstIndex(of: "]") {
                        let tid = String(tail[..<e]).trimmingCharacters(in: .whitespaces)
                        if scheduled_due_by_id[tid] == nil { scheduled_due_by_id[tid] = ev.startDate }
                    }
                }
            }
        }

        var to_create: [PlanTask] = []
        for ti in task_indices {
            let task = plan.tasks[ti]
            if existing_markers.contains(task.id) || existing_titles.contains(task.title.lowercased()) {
                continue
            }
            to_create.append(task)
        }

        guard !to_create.isEmpty else {
            return (true, "all matching tasks already exist in Reminders", "")
        }

        if dryRun {
            return (true, "dry-run remind: \(to_create.count) task(s)", "")
        }

        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let preview_lines = to_create.map { t in
            let dur = t.estimatedMinutes > 0 ? " (~\(format_plan_duration_label(t.estimatedMinutes)))" : ""
            let due = scheduled_due_by_id[t.id].map { " · due \(df.string(from: $0))" } ?? ""
            return "- [\(t.id)] \(t.title)\(dur)\(due)"
        }.joined(separator: "\n")

        let auth = authorizeAIAction(
            category: .remindersWrite,
            title: L10n.t("Add \(to_create.count) Plan Task(s) to Reminders?", "Ajouter \(to_create.count) tâche(s) aux Rappels ?"),
            subtitle: "Plan: \(plan.title) -> List: \(target_list?.title ?? "Default")",
            body: preview_lines,
            confirmLabel: L10n.t("Add Reminders", "Ajouter"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        var added = 0
        for t in to_create {
            let rem = EKReminder(eventStore: store)
            rem.title = t.title
            rem.priority = prio_val
            rem.calendar = target_list
            if let due = scheduled_due_by_id[t.id] {
                rem.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            }
            var note_parts = ["[Plan: \(plan.title) · \(t.id)]"]
            if t.estimatedMinutes > 0 { note_parts.append("Est: ~\(format_plan_duration_label(t.estimatedMinutes))") }
            if !t.group.isEmpty { note_parts.append("Group: \(t.group)") }
            if !t.note.isEmpty { note_parts.append(t.note) }
            rem.notes = note_parts.joined(separator: "\n")
            do { try store.save(rem, commit: false); added += 1 } catch {}
        }
        do { try store.commit() } catch {
            return (false, "", "failed to commit reminders: \(error.localizedDescription)")
        }
        return (true, "added \(added) reminder(s) from '\(plan.title)'", "")
    }

    // ── @@plan-sync ──
    static func planSync(projectPath: String, titleQuery: String, dryRun: Bool) -> (ok: Bool, summary: String, payload: String, error: String) {
        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: titleQuery)
        guard let plan = matches.first else {
            return (false, "", "", titleQuery.isEmpty ? "no active plan found" : "no plan matched '\(titleQuery)'")
        }

        let store = EKEventStore()
        guard requestRemindersAccess(store) else {
            return (false, "", "", "Reminders access denied.")
        }

        let completed = fetch_reminders_sync(store, predicate: store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil))
        let prefix = "[Plan: \(plan.title) · "
        var completed_ids = Set<String>()
        var completed_titles = Set<String>()
        for rem in completed {
            let n = rem.notes ?? ""
            if let s = n.range(of: prefix) {
                let tail = n[s.upperBound...]
                if let e = tail.firstIndex(of: "]") {
                    completed_ids.insert(String(tail[..<e]).trimmingCharacters(in: .whitespaces).uppercased())
                }
            }
            let rt = (rem.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !rt.isEmpty { completed_titles.insert(rt) }
        }

        var refs_to_check: [String] = []
        for t in plan.tasks where !t.done {
            if completed_ids.contains(t.id.uppercased()) || completed_titles.contains(t.title.lowercased()) {
                refs_to_check.append(t.id)
            }
        }

        if refs_to_check.isEmpty {
            let payload = "# PLAN SYNC: \(plan.title)\nSource: dump-src\n\nNo newly completed Reminders matched unchecked tasks in this plan."
            return (true, "0 tasks synced", payload, "")
        }

        let ref_spec = refs_to_check.joined(separator: ", ")
        if !dryRun {
            _ = PlanStore.shared.setTasksState(projectPath: projectPath, titleQuery: plan.title, rawRefs: ref_spec, done: true, byAI: "Reminders Sync")
        }
        let updated_plan = PlanStore.shared.matchingPlans(projectPath: projectPath, query: plan.title).first ?? plan
        let rem_str = updated_plan.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(updated_plan.remainingMinutes)) left" : ""
        let payload = """
        # PLAN SYNC: \(plan.title)
        Source: dump-src

        Checked off **\(refs_to_check.count)** task(s) completed in Apple Reminders: `\(ref_spec)`
        Progress: **\(updated_plan.doneCount)/\(updated_plan.tasks.count)**\(rem_str)
        """
        return (true, "synced \(refs_to_check.count) task(s)", payload, "")
    }
}
