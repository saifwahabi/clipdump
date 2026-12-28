import Foundation
import AppKit
import EventKit

// ── Plan/Goal v3 ↔ Calendar, Reminders & Timers Bridge ──
// Schedules timed leaf tasks into real free Calendar slots, exports tasks to
// Apple Reminders, syncs completed Reminders/Calendar blocks back, and launches Timers.

extension NativeLifeBridge {
    private static func resolve_plan_task_indices(
        plan: ProjectPlan,
        raw_selector: String,
        default_timed_only: Bool,
        prefer_leaves: Bool = true
    ) -> [Int] {
        let tasks = plan.tasks
        let clean = raw_selector.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = clean.lowercased()

        let baseIndices: [Int] = prefer_leaves
            ? tasks.indices.filter { !tasks[$0].done && plan.isLeafTask(at: $0) }
            : tasks.indices.filter { !tasks[$0].done }

        if clean.isEmpty || low == "timed" {
            if default_timed_only {
                let timed = baseIndices.filter { tasks[$0].estimatedMinutes > 0 }
                if !timed.isEmpty { return timed }
            }
            return baseIndices
        }
        if low == "leaves" || low == "feuilles" {
            return tasks.indices.filter { !tasks[$0].done && plan.isLeafTask(at: $0) }
        }
        if low == "next" || low == "suivant" {
            if let firstLeaf = tasks.indices.first(where: { !tasks[$0].done && plan.isLeafTask(at: $0) }) {
                return [firstLeaf]
            }
            if let firstAny = tasks.indices.first(where: { !tasks[$0].done }) {
                return [firstAny]
            }
            return []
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
                for idx in baseIndices where tasks[idx].group.lowercased().contains(group_q) {
                    selected_set.insert(idx)
                }
                continue
            }
            if tok_low.hasSuffix(".*") {
                let baseId = String(token.dropLast(2)).trimmingCharacters(in: .whitespaces)
                if let pIdx = tasks.firstIndex(where: { $0.id == baseId }) {
                    let sub = plan.subtreeIndices(of: pIdx)
                    let candidates = sub.isEmpty ? [pIdx] : sub.filter { plan.isLeafTask(at: $0) }
                    for k in candidates where !tasks[k].done { selected_set.insert(k) }
                    continue
                }
            }
            if token.contains("..") {
                let rawBounds = token.components(separatedBy: "..").map { $0.trimmingCharacters(in: .whitespaces) }
                if rawBounds.count == 2 {
                    if let idxA = tasks.firstIndex(where: { $0.id == rawBounds[0] }),
                       let idxB = tasks.firstIndex(where: { $0.id == rawBounds[1] }) {
                        let lo = min(idxA, idxB)
                        let hi = max(idxA, idxB)
                        for k in lo...hi where !tasks[k].done && (!prefer_leaves || plan.isLeafTask(at: k)) {
                            selected_set.insert(k)
                        }
                        continue
                    }
                    let bounds = rawBounds.map { $0.uppercased().replacingOccurrences(of: "T", with: "") }
                    if let a = Int(bounds[0]), let b = Int(bounds[1]) {
                        let lo = max(1, min(a, b))
                        let hi = min(tasks.count, max(a, b))
                        if lo <= hi {
                            for num in lo...hi where !tasks[num - 1].done { selected_set.insert(num - 1) }
                        }
                        continue
                    }
                }
            }
            let cleanTok = token.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            if let exactIdx = tasks.firstIndex(where: { $0.id == cleanTok }) {
                if !tasks[exactIdx].done { selected_set.insert(exactIdx) }
                continue
            }
            if let rx = try? NSRegularExpression(pattern: #"^T?(\d+)$"#, options: .caseInsensitive),
               let match = rx.firstMatch(in: cleanTok, range: NSRange(location: 0, length: (cleanTok as NSString).length)) {
                let num_str = (cleanTok as NSString).substring(with: match.range(at: 1))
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

    // ── @@plan-schedule / @@goal-schedule ──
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
            return (false, "", "", false, title_query.isEmpty ? "no active goal/plan found" : "no goal/plan matched '\(title_query)'")
        }

        let kv = parseKeyValueBody(body)
        let selector = parts.count >= 2 ? parts[1] : ""
        let range_raw = (parts.count >= 3 && !parts[2].isEmpty) ? parts[2] : "today..7d"
        let win_raw = (parts.count >= 4 && !parts[3].isEmpty) ? parts[3] : "08:00-22:00"
        let win = parse_hour_window(win_raw)
        let buffer_min = max(0, kv["buffer"].flatMap { Int($0.replacingOccurrences(of: "m", with: "")) } ?? 10)
        let cal_name = kv["calendar"] ?? ""
        let prefer = (kv["prefer"] ?? "earliest").trimmingCharacters(in: .whitespaces).lowercased()
        let chunk_min = max(0, kv["chunk"].flatMap { parse_plan_duration_minutes($0) ?? Int($0.replacingOccurrences(of: "m", with: "")) } ?? 0)
        let default_task_min = max(15, kv["default_duration"].flatMap { parse_plan_duration_minutes($0) ?? Int($0.replacingOccurrences(of: "m", with: "")) } ?? 30)

        guard let range = resolveExplicitDateRange(range_raw) else {
            return (false, "", "", false, "invalid schedule range '\(range_raw)'")
        }

        let task_indices = resolve_plan_task_indices(
            plan: plan,
            raw_selector: selector,
            default_timed_only: selector.isEmpty || selector.lowercased() == "timed",
            prefer_leaves: true
        )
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

        // Order windows by preference if requested (morning / afternoon / evening / latest)
        if prefer == "morning" || prefer == "afternoon" || prefer == "evening" || prefer == "latest" {
            free_windows.sort { a, b in
                let ha = calendar.component(.hour, from: a.start)
                let hb = calendar.component(.hour, from: b.start)
                func rank(_ h: Int) -> Int {
                    switch prefer {
                    case "morning":   return (h >= 6 && h < 12) ? 0 : 1
                    case "afternoon": return (h >= 12 && h < 17) ? 0 : 1
                    case "evening":   return (h >= 17 && h <= 23) ? 0 : 1
                    default:          return 0
                    }
                }
                let ra = rank(ha)
                let rb = rank(hb)
                if ra != rb { return ra < rb }
                return prefer == "latest" ? (a.start > b.start) : (a.start < b.start)
            }
        }

        struct WorkBlock {
            let task: PlanTask
            let labelTitle: String
            let duration_min: Int
        }

        var blocks_to_place: [WorkBlock] = []
        var skipped_already_scheduled: [String] = []
        for ti in task_indices {
            let task = plan.tasks[ti]
            if already_tagged_ids.contains(task.id) {
                skipped_already_scheduled.append("\(task.id) (\(task.title))")
                continue
            }
            let total_min = task.estimatedMinutes > 0 ? task.estimatedMinutes : default_task_min
            if chunk_min >= 15 && total_min > chunk_min {
                let total_parts = Int(ceil(Double(total_min) / Double(chunk_min)))
                var rem = total_min
                var part = 1
                while rem > 0 {
                    let slice = min(rem, chunk_min)
                    blocks_to_place.append(WorkBlock(task: task, labelTitle: "\(task.title) (\(part)/\(total_parts))", duration_min: slice))
                    rem -= slice
                    part += 1
                }
            } else {
                blocks_to_place.append(WorkBlock(task: task, labelTitle: task.title, duration_min: total_min))
            }
        }

        struct PlannedSlot {
            let task: PlanTask
            let labelTitle: String
            let duration_min: Int
            let start: Date
            let end: Date
        }

        var planned_slots: [PlannedSlot] = []
        var unplaced_tasks: [String] = []
        var window_cursors = free_windows.map { $0.start }

        for blk in blocks_to_place {
            let dur_sec = TimeInterval(blk.duration_min * 60)
            var placed = false
            for idx in free_windows.indices {
                let slot_start = window_cursors[idx]
                let slot_end = slot_start.addingTimeInterval(dur_sec)
                if slot_end <= free_windows[idx].end {
                    planned_slots.append(PlannedSlot(task: blk.task, labelTitle: blk.labelTitle, duration_min: blk.duration_min, start: slot_start, end: slot_end))
                    window_cursors[idx] = slot_end.addingTimeInterval(TimeInterval(buffer_min * 60))
                    placed = true
                    break
                }
            }
            if !placed {
                unplaced_tasks.append("\(blk.task.id) (\(blk.labelTitle) · \(blk.duration_min)m)")
            }
        }

        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let slot_lines = planned_slots.map { s in
            "- `\(s.task.id)` **\(s.labelTitle)** · \(df.string(from: s.start)) - \(String(df.string(from: s.end).suffix(5))) (\(s.duration_min)m)"
        }

        if preview_only {
            var parts_out = ["# GOAL SCHEDULE PREVIEW: \(plan.title) (\(planned_slots.count) block(s))", "Source: dump-src"]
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
            "[\(s.task.id)] \(s.labelTitle) -> \(df.string(from: s.start)) - \(String(df.string(from: s.end).suffix(5))) (\(s.duration_min)m)"
        }.joined(separator: "\n")
            + (skipped_already_scheduled.isEmpty ? "" : "\n\nSkipped (already scheduled): \(skipped_already_scheduled.count)")
            + (unplaced_tasks.isEmpty ? "" : "\nUnplaced (no room): \(unplaced_tasks.joined(separator: ", "))")

        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Schedule \(planned_slots.count) Step(s)?", "Planifier \(planned_slots.count) étape(s) ?"),
            subtitle: "Goal: \(plan.title) · \(range.label)",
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
            ev.title = s.labelTitle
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

    // ── @@plan-unschedule / @@goal-unschedule ──
    static func planUnschedule(
        projectPath: String,
        spec: String,
        dryRun: Bool,
        allowInteractive: Bool,
        batch: BatchPermissionContext? = nil
    ) -> (ok: Bool, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title_query = parts.first ?? ""
        let selector = parts.count >= 2 ? parts[1] : "all"
        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: title_query)
        guard let plan = matches.first else {
            return (false, "", title_query.isEmpty ? "no active goal/plan found" : "no goal/plan matched '\(title_query)'")
        }

        let store = EKEventStore()
        guard requestEventsAccess(store) else {
            return (false, "", "Calendar access denied.")
        }

        let start = Date().addingTimeInterval(-3600)
        let end = Calendar.current.date(byAdding: .day, value: 90, to: start)!
        let allEvents = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }

        let markerPrefix = "[Plan: \(plan.title) · "
        var targetIds: Set<String>? = nil
        let cleanSel = selector.trimmingCharacters(in: .whitespaces).lowercased()
        if !cleanSel.isEmpty && !["all", "*", "tous"].contains(cleanSel) {
            let indices = resolve_plan_task_indices(plan: plan, raw_selector: selector, default_timed_only: false, prefer_leaves: false)
            targetIds = Set(indices.map { plan.tasks[$0].id })
        }

        var toDelete: [EKEvent] = []
        for ev in allEvents {
            let n = ev.notes ?? ""
            guard let s = n.range(of: markerPrefix) else { continue }
            let tail = n[s.upperBound...]
            guard let e = tail.firstIndex(of: "]") else { continue }
            let tid = String(tail[..<e]).trimmingCharacters(in: .whitespaces)
            if let filter = targetIds, !filter.contains(tid) { continue }
            toDelete.append(ev)
        }

        guard !toDelete.isEmpty else {
            return (true, "no scheduled Calendar blocks matched '\(plan.title)'", "")
        }

        if dryRun {
            return (true, "dry-run unschedule: \(toDelete.count) event(s)", "")
        }

        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let previewBody = toDelete.map { ev in
            "[\(ev.calendar?.title ?? "Cal")] \(ev.title ?? "Untitled") · \(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
        }.joined(separator: "\n")

        let auth = authorizeAIAction(
            category: .calendarDelete,
            title: L10n.t("Unschedule \(toDelete.count) Goal Event(s)?", "Déplanifier \(toDelete.count) événement(s) ?"),
            subtitle: L10n.t("Saved to calendar-undo.json before removal.", "Sauvegardé dans calendar-undo.json avant suppression."),
            body: previewBody,
            confirmLabel: L10n.t("Remove All", "Tout supprimer"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        CalendarService.saveUndoBatch(action: "plan-unschedule \(plan.title)", events: toDelete)
        var removed = 0
        for ev in toDelete {
            do { try store.remove(ev, span: .thisEvent, commit: false); removed += 1 } catch {}
        }
        do { try store.commit() } catch {
            return (false, "", "failed to remove events: \(error.localizedDescription)")
        }
        return (true, "unscheduled \(removed) event(s) from '\(plan.title)'", "")
    }

    // ── @@plan-remind / @@goal-remind ──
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
            return (false, "", title_query.isEmpty ? "no active goal/plan found" : "no goal/plan matched '\(title_query)'")
        }
        let selector = parts.count >= 2 ? parts[1] : "leaves"
        let list_name = parts.count >= 3 ? parts[2] : ""
        let prio_raw = (parts.count >= 4 ? parts[3] : "").lowercased()
        let prio_val = (prio_raw == "high" || prio_raw == "1") ? 1 : ((prio_raw == "med" || prio_raw == "medium" || prio_raw == "5") ? 5 : ((prio_raw == "low" || prio_raw == "9") ? 9 : 0))

        let task_indices = resolve_plan_task_indices(plan: plan, raw_selector: selector, default_timed_only: false, prefer_leaves: true)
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
            title: L10n.t("Add \(to_create.count) Step(s) to Reminders?", "Ajouter \(to_create.count) étape(s) aux Rappels ?"),
            subtitle: "Goal: \(plan.title) -> List: \(target_list?.title ?? "Default")",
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

    // ── @@plan-sync / @@goal-sync ──
    static func planSync(projectPath: String, titleQuery: String, tag: String = "", dryRun: Bool) -> (ok: Bool, summary: String, payload: String, error: String) {
        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: titleQuery)
        guard let plan = matches.first else {
            return (false, "", "", titleQuery.isEmpty ? "no active goal/plan found" : "no goal/plan matched '\(titleQuery)'")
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

        let includeCal = tag.lowercased().contains("cal")
        if includeCal && requestEventsAccess(store) {
            let now = Date()
            let pastStart = Calendar.current.date(byAdding: .day, value: -14, to: now)!
            for ev in store.events(matching: store.predicateForEvents(withStart: pastStart, end: now, calendars: nil)) where ev.endDate <= now {
                let n = ev.notes ?? ""
                if let s = n.range(of: prefix) {
                    let tail = n[s.upperBound...]
                    if let e = tail.firstIndex(of: "]") {
                        completed_ids.insert(String(tail[..<e]).trimmingCharacters(in: .whitespaces).uppercased())
                    }
                }
            }
        }

        var refs_to_check: [String] = []
        for t in plan.tasks where !t.done {
            if completed_ids.contains(t.id.uppercased()) || completed_titles.contains(t.title.lowercased()) {
                refs_to_check.append(t.id)
            }
        }

        if refs_to_check.isEmpty {
            let payload = "# GOAL SYNC: \(plan.title)\nSource: dump-src\n\nNo newly completed Reminders matched unchecked steps in this goal."
            return (true, "0 tasks synced", payload, "")
        }

        let ref_spec = refs_to_check.joined(separator: ", ")
        if !dryRun {
            _ = PlanStore.shared.setTasksState(projectPath: projectPath, titleQuery: plan.title, rawRefs: ref_spec, done: true, byAI: "Reminders Sync")
        }
        let updated_plan = PlanStore.shared.matchingPlans(projectPath: projectPath, query: plan.title).first ?? plan
        let rem_str = updated_plan.remainingMinutes > 0 ? " · ~\(format_plan_duration_label(updated_plan.remainingMinutes)) left" : ""
        let payload = """
        # GOAL SYNC: \(plan.title)
        Source: dump-src

        Checked off **\(refs_to_check.count)** step(s) completed in Reminders\(includeCal ? "/Calendar" : ""): `\(ref_spec)`
        Progress: **\(updated_plan.doneCount)/\(updated_plan.tasks.count)**\(rem_str)
        """
        return (true, "synced \(refs_to_check.count) task(s)", payload, "")
    }

    // ── @@plan-timer / @@goal-timer ──
    static func planTimer(projectPath: String, spec: String, dryRun: Bool) -> (ok: Bool, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let title_query: String
        let ref_query: String
        let dur_override: String
        if parts.count >= 3 {
            title_query = parts[0]
            ref_query = parts[1]
            dur_override = parts[2]
        } else if parts.count == 2 {
            title_query = parts[0]
            ref_query = parts[1]
            dur_override = ""
        } else {
            title_query = ""
            ref_query = parts.first?.isEmpty == false ? parts[0] : "next"
            dur_override = ""
        }

        let matches = PlanStore.shared.matchingPlans(projectPath: projectPath, query: title_query)
        guard let plan = matches.first else {
            return (false, "", title_query.isEmpty ? "no active goal/plan found" : "no goal/plan matched '\(title_query)'")
        }

        let indices = resolve_plan_task_indices(plan: plan, raw_selector: ref_query.isEmpty ? "next" : ref_query, default_timed_only: false, prefer_leaves: false)
        guard let ti = indices.first else {
            return (false, "", "no unchecked step matched '\(ref_query)' in '\(plan.title)'")
        }
        let task = plan.tasks[ti]
        let durToken: String
        if !dur_override.isEmpty {
            durToken = dur_override
        } else {
            let eff = plan.effectiveRemainingMinutes(at: ti)
            let mins = task.estimatedMinutes > 0 ? task.estimatedMinutes : (eff > 0 ? eff : 25)
            durToken = "\(mins)m"
        }

        if dryRun {
            return (true, "dry-run timer: \(durToken) | \(task.id): \(task.title)", "")
        }

        let res = TimerManager.shared.start(spec: "\(durToken) | \(task.id): \(task.title)")
        return (res.ok, res.detail, res.error)
    }
}
