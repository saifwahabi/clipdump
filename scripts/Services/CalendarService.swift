import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

private struct CalendarUndoEntry: Codable {
    let title: String
    let startDate: Date
    let endDate: Date
    let calendarTitle: String
    let location: String
    let notes: String
    let isAllDay: Bool
}

private struct CalendarUndoBatch: Codable {
    let savedAt: Date
    let sourceAction: String
    let entries: [CalendarUndoEntry]
}

extension NativeLifeBridge {
    // --- HELPERS ---

    private static var calendarUndoURL: URL {
        appSupportDirectory().appendingPathComponent("calendar-undo.json")
    }

    private static func shortEventID(_ ev: EKEvent) -> String {
        let minuteEpoch = Int(ev.startDate.timeIntervalSince1970 / 60)
        let raw = "\(ev.eventIdentifier ?? "")|\(minuteEpoch)"
        return String(sha256Hex(raw).prefix(6))
    }

    private static func extractFlags(spec: String, tag: String) -> (cleanSpec: String, flags: Set<String>) {
        var flags: Set<String> = []
        let tagTokens = tag
            .lowercased()
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        for tok in tagTokens {
            let clean = tok.hasPrefix("#") ? String(tok.dropFirst()) : tok
            if !clean.isEmpty { flags.insert(clean) }
        }
        var clean = spec
        let knownFlags = ["all", "preview", "dry-run", "dryrun", "no-conflict", "noconflict"]
        for name in knownFlags {
            let pattern = "(?i)(?:^|\\s)#\(NSRegularExpression.escapedPattern(for: name))(?=\\s|$)"
            if let rx = try? NSRegularExpression(pattern: pattern),
               rx.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)) != nil {
                flags.insert(name)
                clean = rx.stringByReplacingMatches(in: clean, range: NSRange(clean.startIndex..., in: clean), withTemplate: "")
            }
        }
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), flags)
    }

    private static func parseDurationMinutes(_ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        if let bare = Int(s), bare > 0 { return bare }
        if let rx = try? NSRegularExpression(pattern: #"^(?:(\d+)h)?(?:(\d+)m?)?$"#),
           let m = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           (m.range(at: 1).location != NSNotFound || m.range(at: 2).location != NSNotFound) {
            let h = m.range(at: 1).location != NSNotFound ? (Int((s as NSString).substring(with: m.range(at: 1))) ?? 0) : 0
            let mins = m.range(at: 2).location != NSNotFound ? (Int((s as NSString).substring(with: m.range(at: 2))) ?? 0) : 0
            let total = h * 60 + mins
            return total > 0 ? total : nil
        }
        if s.hasSuffix("h"), let hrs = Double(s.dropLast()), hrs > 0 {
            return Int((hrs * 60.0).rounded())
        }
        if s.hasSuffix("m"), let mins = Int(s.dropLast()), mins > 0 {
            return mins
        }
        return nil
    }

    private static func parseBool(_ raw: String, default defaultValue: Bool) -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "y", "oui": return true
        case "false", "0", "no", "n", "non": return false
        default: return defaultValue
        }
    }

    private static func parseCSV(_ raw: String) -> [String] {
        raw.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    private static func parseWindow(_ raw: String) -> (startH: Int, startM: Int, endH: Int, endM: Int)? {
        let parts = raw.trimmingCharacters(in: .whitespaces).components(separatedBy: "-")
        guard parts.count == 2 else { return nil }
        let sP = parts[0].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
        let eP = parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: ":").compactMap { Int($0) }
        guard sP.count >= 2, eP.count >= 2,
              (0...23).contains(sP[0]), (0...59).contains(sP[1]),
              (0...23).contains(eP[0]), (0...59).contains(eP[1]) else { return nil }
        return (sP[0], sP[1], eP[0], eP[1])
    }

    static func saveUndoBatch(action: String, events: [EKEvent]) {
        guard !events.isEmpty else { return }
        let entries = events.map { ev in
            CalendarUndoEntry(
                title: ev.title ?? "Untitled",
                startDate: ev.startDate,
                endDate: ev.endDate,
                calendarTitle: ev.calendar?.title ?? "",
                location: ev.location ?? "",
                notes: ev.notes ?? "",
                isAllDay: ev.isAllDay
            )
        }
        let batch = CalendarUndoBatch(savedAt: Date(), sourceAction: action, entries: entries)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(batch) {
            try? data.write(to: calendarUndoURL, options: .atomic)
        }
    }

    private static func loadUndoBatch() -> CalendarUndoBatch? {
        guard let data = try? Data(contentsOf: calendarUndoURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(CalendarUndoBatch.self, from: data)
    }

    private static func eventsSorted(_ store: EKEventStore, start: Date, end: Date, calendarName: String = "") -> [EKEvent] {
        var cals: [EKCalendar]? = nil
        let calFilter = calendarName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !calFilter.isEmpty {
            let matched = store.calendars(for: .event).filter { $0.title.lowercased().contains(calFilter) }
            if matched.isEmpty { return [] }
            cals = matched
        }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: cals))
            .sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                return ($0.title ?? "").lowercased() < ($1.title ?? "").lowercased()
            }
    }

    private static func overlappingEvents(_ store: EKEventStore, start: Date, end: Date, excludingIdentifier: String? = nil, excludingStart: Date? = nil) -> [EKEvent] {
        return eventsSorted(store, start: start, end: end).filter { ev in
            guard !ev.isAllDay else { return false }
            if let exId = excludingIdentifier, ev.eventIdentifier == exId {
                if let exS = excludingStart {
                    if abs(ev.startDate.timeIntervalSince(exS)) < 60 { return false }
                } else {
                    return false
                }
            }
            return ev.startDate < end && ev.endDate > start
        }
    }

    private static func detectConflictIDs(_ events: [EKEvent]) -> Set<String> {
        let timed = events.filter { !$0.isAllDay }
        var ids: Set<String> = []
        for i in 0..<timed.count {
            for j in (i + 1)..<timed.count {
                if timed[j].startDate < timed[i].endDate {
                    ids.insert(shortEventID(timed[i]))
                    ids.insert(shortEventID(timed[j]))
                } else {
                    break
                }
            }
        }
        return ids
    }

    private static func formatEvents(_ events: [EKEvent], showIDs: Bool = true, conflictIDs: Set<String> = []) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        return events.map { ev in
            let calName = ev.calendar?.title ?? "Calendar"
            let sid = shortEventID(ev)
            let idTag = showIDs ? " `[#\(sid)]`" : ""
            let timeStr = ev.isAllDay
                ? "\(String(df.string(from: ev.startDate).prefix(10))) (all day)"
                : "\(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
            let loc = (ev.location ?? "").isEmpty ? "" : " @ \(ev.location!)"
            let recSummary = describeRecurrence(ev.recurrenceRules)
            let recTag = recSummary.isEmpty ? "" : " 🔁 \(recSummary)"
            let warn = conflictIDs.contains(sid) ? " ⚠️ conflict" : ""
            let note = (ev.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "- [\(calName)] **\(ev.title ?? "Untitled")** · \(timeStr)\(loc)\(idTag)\(recTag)\(warn)" + (note.isEmpty ? "" : "\n  \(note.prefix(200))")
        }.joined(separator: "\n")
    }

    private static func matchesTimeFilter(_ ev: EKEvent, targetDate: Date) -> Bool {
        let cal = Calendar.current
        let eC = cal.dateComponents([.year, .month, .day, .hour, .minute], from: ev.startDate)
        let tC = cal.dateComponents([.year, .month, .day, .hour, .minute], from: targetDate)
        return eC.year == tC.year && eC.month == tC.month && eC.day == tC.day && eC.hour == tC.hour && eC.minute == tC.minute
    }

    private static func parseEKWeekday(_ raw: String) -> EKWeekday? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mon", "monday", "lundi", "lun", "mo": return .monday
        case "tue", "tues", "tuesday", "mardi", "mar", "tu": return .tuesday
        case "wed", "wednesday", "mercredi", "mer", "we": return .wednesday
        case "thu", "thur", "thurs", "thursday", "jeudi", "jeu", "th": return .thursday
        case "fri", "friday", "vendredi", "ven", "fr": return .friday
        case "sat", "saturday", "samedi", "sam", "sa": return .saturday
        case "sun", "sunday", "dimanche", "dim", "su": return .sunday
        default: return nil
        }
    }

    private static func weekdayShortLabel(_ wd: EKWeekday) -> String {
        switch wd {
        case .monday: return "Mon"
        case .tuesday: return "Tue"
        case .wednesday: return "Wed"
        case .thursday: return "Thu"
        case .friday: return "Fri"
        case .saturday: return "Sat"
        case .sunday: return "Sun"
        @unknown default: return "?"
        }
    }

    private static func describeRecurrence(_ rules: [EKRecurrenceRule]?) -> String {
        guard let rule = rules?.first else { return "" }
        let iv = max(1, rule.interval)
        let freqLabel: String = {
            switch rule.frequency {
            case .daily:   return iv == 1 ? "Daily" : "Every \(iv)d"
            case .weekly:  return iv == 1 ? "Weekly" : (iv == 2 ? "Biweekly" : "Every \(iv)w")
            case .monthly: return iv == 1 ? "Monthly" : "Every \(iv)mo"
            case .yearly:  return iv == 1 ? "Yearly" : "Every \(iv)y"
            @unknown default: return "Recurring"
            }
        }()
        var extra: [String] = []
        if let days = rule.daysOfTheWeek, !days.isEmpty {
            extra.append(days.map { weekdayShortLabel($0.dayOfTheWeek) }.joined(separator: ","))
        }
        if let end = rule.recurrenceEnd {
            if let d = end.endDate {
                let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                extra.append("until \(df.string(from: d))")
            } else if end.occurrenceCount > 0 {
                extra.append("x\(end.occurrenceCount)")
            }
        }
        return extra.isEmpty ? freqLabel : "\(freqLabel) (\(extra.joined(separator: " · ")))"
    }

    private static func buildRecurrenceRule(_ raw: String, daysRaw: String = "", untilRaw: String = "", countRaw: String = "") -> EKRecurrenceRule? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, !["none", "off", "clear", "false", "0"].contains(clean) else { return nil }

        var recEnd: EKRecurrenceEnd? = nil
        if !untilRaw.trimmingCharacters(in: .whitespaces).isEmpty, let endDate = parseDateFlexible(untilRaw) {
            let eod = Calendar.current.date(bySettingHour: 23, minute: 59, second: 59, of: endDate) ?? endDate
            recEnd = EKRecurrenceEnd(end: eod)
        } else if let cnt = Int(countRaw.trimmingCharacters(in: .whitespaces)), cnt > 0 {
            recEnd = EKRecurrenceEnd(occurrenceCount: cnt)
        }

        var parsedDays: [EKRecurrenceDayOfWeek]? = nil
        if !daysRaw.trimmingCharacters(in: .whitespaces).isEmpty {
            let list = daysRaw.components(separatedBy: CharacterSet(charactersIn: ", "))
                .compactMap { parseEKWeekday($0) }
                .map { EKRecurrenceDayOfWeek($0) }
            if !list.isEmpty { parsedDays = list }
        }

        switch clean {
        case "daily", "quotidien":
            return EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: recEnd)
        case "weekly", "hebdomadaire":
            return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: parsedDays, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
        case "biweekly", "2w", "fortnightly":
            return EKRecurrenceRule(recurrenceWith: .weekly, interval: 2, daysOfTheWeek: parsedDays, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
        case "weekdays", "semaine":
            let days = parsedDays ?? [.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) }
            return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
        case "weekends":
            let days = parsedDays ?? [.saturday, .sunday].map { EKRecurrenceDayOfWeek($0) }
            return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
        case "monthly", "mensuel":
            return EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: recEnd)
        case "yearly", "annual", "annuel":
            return EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: recEnd)
        default:
            if let rx = try? NSRegularExpression(pattern: #"^(?:every\s+)?(\d+)\s*(d|day|days|w|wk|week|weeks|m|mo|month|months|y|yr|year|years)$"#),
               let m = rx.firstMatch(in: clean, range: NSRange(location: 0, length: (clean as NSString).length)) {
                let ns = clean as NSString
                let iv = max(1, Int(ns.substring(with: m.range(at: 1))) ?? 1)
                let unit = ns.substring(with: m.range(at: 2))
                let freq: EKRecurrenceFrequency = unit.hasPrefix("d") ? .daily : (unit.hasPrefix("w") ? .weekly : (unit.hasPrefix("m") ? .monthly : .yearly))
                return EKRecurrenceRule(recurrenceWith: freq, interval: iv, daysOfTheWeek: freq == .weekly ? parsedDays : nil, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
            }
            let directDays = clean.components(separatedBy: CharacterSet(charactersIn: ", "))
                .compactMap { parseEKWeekday($0) }
                .map { EKRecurrenceDayOfWeek($0) }
            if !directDays.isEmpty {
                return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: directDays, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: recEnd)
            }
            return nil
        }
    }

    private static func parseCalendarColor(_ raw: String) -> CGColor? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }
        let named: [String: NSColor] = [
            "red": .systemRed, "rouge": .systemRed,
            "orange": .systemOrange,
            "amber": .systemYellow, "yellow": .systemYellow, "jaune": .systemYellow,
            "green": .systemGreen, "vert": .systemGreen,
            "teal": .systemTeal,
            "blue": .systemBlue, "bleu": .systemBlue,
            "indigo": .systemIndigo,
            "purple": .systemPurple, "violet": .systemPurple,
            "pink": .systemPink, "rose": .systemPink,
            "gray": .systemGray, "grey": .systemGray
        ]
        if let col = named[s] { return col.cgColor }
        let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
        if hex.count == 6, let val = UInt32(hex, radix: 16) {
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0).cgColor
        }
        return nil
    }

    private static func cgColorToHex(_ cg: CGColor?) -> String {
        guard let cg = cg, let c = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) else { return "" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    private static func sourceTypeLabel(_ t: EKSourceType) -> String {
        switch t {
        case .local:      return "Local"
        case .exchange:   return "Exchange"
        case .calDAV:     return "iCloud/CalDAV"
        case .mobileMe:   return "MobileMe"
        case .subscribed: return "Subscribed"
        case .birthdays:  return "Birthdays"
        @unknown default: return "Other"
        }
    }

    private static func parseAddBody(_ rawBody: String) -> (notes: String, bufferMin: Int, alertMin: Int?, isAllDay: Bool, repeatRule: String, daysRaw: String, untilRaw: String, countRaw: String, calendar: String, location: String) {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", 0, nil, false, "", "", "", "", "", "") }
        let kv = parseKeyValueBody(trimmed)
        let structuredKeys: Set<String> = ["notes", "buffer", "alert", "all_day", "repeat", "days", "until", "count", "calendar", "location"]
        let hasStructured = kv.keys.contains(where: { structuredKeys.contains($0) })
        guard hasStructured else {
            return (trimmed, 0, nil, false, "", "", "", "", "", "")
        }
        let notes = kv["notes"] ?? ""
        let bufferMin = max(0, kv["buffer"].flatMap { parseDurationMinutes($0) } ?? 0)
        let alertMin = kv["alert"].flatMap { Int($0.replacingOccurrences(of: "m", with: "").trimmingCharacters(in: .whitespaces)) }
        let isAllDay = kv["all_day"].map { parseBool($0, default: false) } ?? false
        return (notes, bufferMin, alertMin, isAllDay, kv["repeat"] ?? "", kv["days"] ?? "", kv["until"] ?? "", kv["count"] ?? "", kv["calendar"] ?? "", kv["location"] ?? "")
    }

    private static func resolveWideEventSearchRange() -> (start: Date, end: Date, label: String) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let start = cal.date(byAdding: .day, value: -180, to: today)!
        let end = cal.date(byAdding: .day, value: 180, to: today)!
        return (start, end, "±180d")
    }

    private static func resolveEventsMatchingQuery(store: EKEventStore, query: String, rangeSpec: String?, calendarFilter: String, defaultForwardDays: Int = 30) -> (ok: Bool, events: [EKEvent], rangeLabel: String, error: String) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return (false, [], "", "empty event query") }

        let isIDQuery = trimmedQuery.lowercased().hasPrefix("id:")
        let idPrefix = isIDQuery ? String(trimmedQuery.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased() : ""
        let rawRange = (rangeSpec ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let range: (start: Date, end: Date, label: String)
        let hasExactTime: Bool
        let exactTimeDate: Date?

        if !rawRange.isEmpty {
            if !rawRange.contains(".."), dateHasExplicitTime(rawRange), let dt = parseDateFlexible(rawRange) {
                let cal = Calendar.current
                let dayStart = cal.startOfDay(for: dt)
                let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
                range = (dayStart, dayEnd, rawRange)
                hasExactTime = true
                exactTimeDate = dt
            } else if let explicit = resolveExplicitDateRange(rawRange) {
                range = explicit
                hasExactTime = false
                exactTimeDate = nil
            } else {
                return (false, [], "", "invalid date/range '\(rawRange)' — use today, yesterday, tomorrow, weekday, YYYY-MM-DD, YYYY-MM-DD HH:mm, -7d, 7d, or A..B")
            }
        } else if isIDQuery {
            range = resolveWideEventSearchRange()
            hasExactTime = false
            exactTimeDate = nil
        } else {
            range = resolveDateRange("\(defaultForwardDays)d")
            hasExactTime = false
            exactTimeDate = nil
        }

        let candidates = eventsSorted(store, start: range.start, end: range.end, calendarName: calendarFilter)
        let matched = candidates.filter { ev in
            if hasExactTime, let dt = exactTimeDate, !matchesTimeFilter(ev, targetDate: dt) {
                return false
            }
            if isIDQuery {
                return shortEventID(ev).hasPrefix(idPrefix)
            }
            return (ev.title ?? "").lowercased().contains(trimmedQuery.lowercased())
        }
        return (true, matched, range.label, "")
    }

    // --- CALENDAR ACTIONS ---

    static func calendarList() -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let cals = store.calendars(for: .event).sorted { $0.title.lowercased() < $1.title.lowercased() }
        let lines = cals.map { c in
            let rw = c.allowsContentModifications ? "" : " *(read-only)*"
            let def = c == store.defaultCalendarForNewEvents ? " *(default)*" : ""
            let hex = cgColorToHex(c.cgColor)
            let hexTag = hex.isEmpty ? "" : " `\(hex)`"
            let srcName = c.source?.title ?? "Local"
            let srcType = c.source.map { sourceTypeLabel($0.sourceType) } ?? "Local"
            return "- **\(c.title)**\(hexTag) · \(srcName) (\(srcType))\(def)\(rw)"
        }
        let creatableSources = store.sources.filter { $0.sourceType == .calDAV || $0.sourceType == .local || $0.sourceType == .exchange }
            .map { "\($0.title) (\(sourceTypeLabel($0.sourceType)))" }
        let srcFooter = creatableSources.isEmpty ? "" : "\n\n> Sources for `@@calendar-cal-create`: " + creatableSources.joined(separator: ", ")
        return (true, "# CALENDARS (\(cals.count))\nSource: dump-src\n\n\(lines.joined(separator: "\n"))\(srcFooter)", "\(cals.count) calendar(s)", "")
    }

    static func calendarCreateCalendar(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let kv = parseKeyValueBody(body)
        let title = (parts.first ?? "").isEmpty ? (kv["title"] ?? kv["name"] ?? "") : parts[0]
        guard !title.isEmpty else {
            return (false, "", "calendar-cal-create requires `<Name> [| <color>] [| <source>]`")
        }
        let colorRaw = (parts.count >= 2 && !parts[1].isEmpty) ? parts[1] : (kv["color"] ?? "")
        let sourceQuery = (parts.count >= 3 && !parts[2].isEmpty) ? parts[2] : (kv["source"] ?? "")

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }

        let targetSource: EKSource? = {
            if !sourceQuery.isEmpty {
                return store.sources.first { $0.title.lowercased().contains(sourceQuery.lowercased()) }
            }
            return store.defaultCalendarForNewEvents?.source
                ?? store.sources.first(where: { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") })
                ?? store.sources.first(where: { $0.sourceType == .calDAV || $0.sourceType == .local })
        }()
        guard let src = targetSource else {
            return (false, "", "no writable Calendar source found\(sourceQuery.isEmpty ? "" : " matching '\(sourceQuery)'")")
        }
        if store.calendars(for: .event).contains(where: { $0.title.lowercased() == title.lowercased() && $0.source == src }) {
            return (false, "", "calendar '\(title)' already exists in '\(src.title)'")
        }

        if dryRun { return (true, "dry-run cal-create: \(title) (\(src.title))", "") }

        let preview = "New Calendar: \(title)\nSource: \(src.title) (\(sourceTypeLabel(src.sourceType)))\nColor: \(colorRaw.isEmpty ? "(system default)" : colorRaw)"
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Create New Calendar?", "Créer un nouveau calendrier ?"),
            subtitle: L10n.t("Adds a calendar to \(src.title).", "Ajoute un calendrier dans \(src.title)."),
            body: preview, confirmLabel: L10n.t("Create Calendar", "Créer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let newCal = EKCalendar(for: .event, eventStore: store)
        newCal.title = title
        newCal.source = src
        if let cg = parseCalendarColor(colorRaw) { newCal.cgColor = cg }
        do {
            try store.saveCalendar(newCal, commit: true)
            return (true, "\(title) (\(src.title))", "")
        } catch {
            return (false, "", "failed to create calendar '\(title)': \(error.localizedDescription)")
        }
    }

    static func calendarEditCalendar(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let query = parts.first, !query.isEmpty else {
            return (false, "", "calendar-cal-edit requires `<CalendarName> [| <new_name>]` (or body `title:`, `color:`)")
        }
        let kv = parseKeyValueBody(body)
        let newName = (parts.count >= 2 && !parts[1].isEmpty) ? parts[1] : (kv["title"] ?? kv["name"] ?? "")
        let colorRaw = (parts.count >= 3 && !parts[2].isEmpty) ? parts[2] : (kv["color"] ?? "")
        guard !newName.isEmpty || !colorRaw.isEmpty else {
            return (false, "", "calendar-cal-edit needs a new name or color")
        }

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        guard let cal = store.calendars(for: .event).first(where: { $0.title.lowercased() == query.lowercased() })
                ?? store.calendars(for: .event).first(where: { $0.title.lowercased().contains(query.lowercased()) }) else {
            return (false, "", "calendar not found: '\(query)'")
        }
        guard cal.allowsContentModifications else {
            return (false, "", "calendar '\(cal.title)' is read-only")
        }
        if dryRun { return (true, "dry-run cal-edit: \(cal.title)", "") }

        let preview = "Calendar: \(cal.title)\n" + (!newName.isEmpty ? "New Title: \(newName)\n" : "") + (!colorRaw.isEmpty ? "New Color: \(colorRaw)\n" : "")
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Update Calendar '\(cal.title)'?", "Modifier le calendrier « \(cal.title) » ?"),
            subtitle: L10n.t("Updates calendar metadata.", "Met à jour le calendrier."),
            body: preview, confirmLabel: L10n.t("Save", "Enregistrer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let oldTitle = cal.title
        if !newName.isEmpty { cal.title = newName }
        if let cg = parseCalendarColor(colorRaw) { cal.cgColor = cg }
        do {
            try store.saveCalendar(cal, commit: true)
            return (true, "\(oldTitle) -> \(cal.title)", "")
        } catch {
            return (false, "", "failed to update calendar: \(error.localizedDescription)")
        }
    }

    static func calendarDeleteCalendar(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let query = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return (false, "", "calendar-cal-delete requires `<CalendarName>`")
        }
        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        guard let cal = store.calendars(for: .event).first(where: { $0.title.lowercased() == query.lowercased() }) else {
            return (false, "", "exact calendar name not found: '\(query)'")
        }
        guard cal.allowsContentModifications else {
            return (false, "", "calendar '\(cal.title)' is read-only")
        }
        if cal == store.defaultCalendarForNewEvents {
            return (false, "", "refusing to delete the default calendar '\(cal.title)'")
        }
        if dryRun { return (true, "dry-run cal-delete: \(cal.title)", "") }

        let preview = "Permanently delete calendar '\(cal.title)' (\(cal.source?.title ?? "Local")) and all its events."
        let auth = authorizeAIAction(
            category: .calendarDelete,
            title: L10n.t("Delete Calendar '\(cal.title)'?", "Supprimer le calendrier « \(cal.title) » ?"),
            subtitle: L10n.t("Removes the entire calendar and its events.", "Supprime tout le calendrier et ses événements."),
            body: preview, confirmLabel: L10n.t("Delete Calendar", "Supprimer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let name = cal.title
        do {
            try store.removeCalendar(cal, commit: true)
            return (true, "deleted calendar '\(name)'", "")
        } catch {
            return (false, "", "failed to delete calendar: \(error.localizedDescription)")
        }
    }

    static func calendarRead(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let store = sharedEventStore
        guard requestEventsAccess(store) else {
            return (false, "", "", "Calendar access denied - grant permission in System Settings > Privacy & Security > Calendars.")
        }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let (start, end, label) = resolveDateRange(clean)
        let events = eventsSorted(store, start: start, end: end)
        let conflicts = detectConflictIDs(events)

        if events.isEmpty {
            return (true, "# CALENDAR EVENTS (\(label) · 0 event(s))\nSource: dump-src\n\n(no calendar events found for \(label))", "0 event(s) · \(label)", "")
        }

        let cal = Calendar.current
        let dayFmt = DateFormatter(); dayFmt.dateFormat = "yyyy-MM-dd (EEE)"
        let grouped = Dictionary(grouping: events) { cal.startOfDay(for: $0.startDate) }
        let sortedDays = grouped.keys.sorted()

        var sections: [String] = []
        var totalBookedMin = 0
        for day in sortedDays {
            let dayEvents = grouped[day] ?? []
            for ev in dayEvents where !ev.isAllDay {
                totalBookedMin += max(0, Int(ev.endDate.timeIntervalSince(ev.startDate) / 60))
            }
            sections.append("### \(dayFmt.string(from: day))\n\(formatEvents(dayEvents, showIDs: true, conflictIDs: conflicts))")
        }

        let bookedHrs = String(format: "%.1fh", Double(totalBookedMin) / 60.0)
        var footer = "\n\n---\n**Summary:** \(events.count) event(s) · \(bookedHrs) booked"
        if !conflicts.isEmpty {
            footer += " · ⚠️ \(conflicts.count) conflicting event(s)"
        }
        footer += "\n*Tip: Target any exact occurrence with `id:<hex>` (e.g. `@@calendar-delete: id:\(shortEventID(events[0]))`).*"

        let payload = "# CALENDAR EVENTS (\(label) · \(events.count) event(s))\nSource: dump-src\n\n\(sections.joined(separator: "\n\n"))\(footer)"
        let summary = "\(events.count) event(s) · \(label)" + (conflicts.isEmpty ? "" : " · \(conflicts.count) conflict")
        return (true, payload, summary, "")
    }

    static func calendarFind(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let q = parts.first, !q.isEmpty else { return (false, "", "", "calendar-find requires `<query> [| <range>]`") }
        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let (start, end, label): (Date, Date, String)
        if parts.count >= 2 && !parts[1].isEmpty {
            guard let explicit = resolveExplicitDateRange(parts[1]) else {
                return (false, "", "", "invalid range '\(parts[1])'")
            }
            (start, end, label) = explicit
        } else {
            (start, end, label) = resolveDateRange("90d")
        }
        let ql = q.lowercased()
        let matches = eventsSorted(store, start: start, end: end).filter {
            ($0.title ?? "").lowercased().contains(ql)
            || ($0.location ?? "").lowercased().contains(ql)
            || ($0.notes ?? "").lowercased().contains(ql)
            || shortEventID($0).hasPrefix(ql.hasPrefix("id:") ? String(ql.dropFirst(3)) : "__none__")
        }
        let conflicts = detectConflictIDs(matches)
        let body = matches.isEmpty ? "(no events matched '\(q)' in \(label))" : formatEvents(matches, showIDs: true, conflictIDs: conflicts)
        return (true, "# CALENDAR SEARCH: `\(q)` (\(label) · \(matches.count) match(es))\nSource: dump-src\n\n\(body)", "\(matches.count) match(es)", "")
    }

    static func calendarFree(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let rangeRaw = parts.first ?? "today"
        let minMinutes = (parts.count >= 2 ? parseDurationMinutes(parts[1]) : nil) ?? 30
        var winStartHour = 7, winStartMin = 0, winEndHour = 22, winEndMin = 0
        if parts.count >= 3, let win = parseWindow(parts[2]) {
            winStartHour = win.startH; winStartMin = win.startM
            winEndHour = win.endH; winEndMin = win.endM
        }

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let (start, end, label) = resolveDateRange(rangeRaw, defaultDays: 1)
        let cal = Calendar.current
        let allEvents = eventsSorted(store, start: start, end: end).filter { !$0.isAllDay }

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

    static func calendarConflicts(spec: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let rangeRaw = (parts.first ?? "").isEmpty ? "7d" : parts[0]
        let minBuffer = parts.count >= 2 ? (parseDurationMinutes(parts[1]) ?? Int(parts[1]) ?? 0) : 0
        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", "Calendar access denied.") }
        let (start, end, label) = resolveDateRange(rangeRaw, defaultDays: 7)
        let timed = eventsSorted(store, start: start, end: end).filter { !$0.isAllDay }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"

        var overlapLines: [String] = []
        var tightLines: [String] = []
        for i in 0..<timed.count {
            let a = timed[i]
            for j in (i + 1)..<timed.count {
                let b = timed[j]
                let gapMin = Int(b.startDate.timeIntervalSince(a.endDate) / 60)
                if gapMin < 0 {
                    overlapLines.append("- **OVERLAP (\(-gapMin)m):** \(a.title ?? "Untitled") (`#\(shortEventID(a))` \(df.string(from: a.startDate))) ↔ \(b.title ?? "Untitled") (`#\(shortEventID(b))` \(df.string(from: b.startDate)))")
                } else if minBuffer > 0 && gapMin < minBuffer {
                    tightLines.append("- **TIGHT (\(gapMin)m gap < \(minBuffer)m):** \(a.title ?? "Untitled") (`#\(shortEventID(a))` ends \(String(df.string(from: a.endDate).suffix(5)))) → \(b.title ?? "Untitled") (`#\(shortEventID(b))` starts \(df.string(from: b.startDate)))")
                } else if gapMin >= minBuffer {
                    break
                }
            }
        }

        var bodyParts: [String] = []
        if !overlapLines.isEmpty { bodyParts.append("### Overlaps (\(overlapLines.count))\n" + overlapLines.joined(separator: "\n")) }
        if !tightLines.isEmpty { bodyParts.append("### Tight Transitions (< \(minBuffer)m · \(tightLines.count))\n" + tightLines.joined(separator: "\n")) }
        let body = bodyParts.isEmpty ? "(no conflicts or tight transitions in \(label))" : bodyParts.joined(separator: "\n\n")
        let payload = "# CALENDAR CONFLICTS (\(label))\nSource: dump-src\n\n\(body)"
        let summary = "\(overlapLines.count) overlap(s)" + (minBuffer > 0 ? " · \(tightLines.count) tight" : "")
        return (true, payload, summary, "")
    }

    static func calendarAdd(spec: String, notes rawNotes: String, tag: String = "", dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let extracted = extractFlags(spec: spec, tag: tag)
        let blockOnConflict = extracted.flags.contains("no-conflict") || extracted.flags.contains("noconflict")
        let parts = extracted.cleanSpec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty, let start = parseDateFlexible(parts[1]) else {
            return (false, "", "calendar-add requires `<Title> | <YYYY-MM-DD HH:mm> [| <duration_min>] [| <calendar>] [| <location>]`")
        }
        let parsedBody = parseAddBody(rawNotes)
        let title = parts[0]
        let durationMin = (parts.count >= 3 ? parseDurationMinutes(parts[2]) : nil) ?? 60
        let calendarName = (parts.count >= 4 && !parts[3].isEmpty) ? parts[3] : parsedBody.calendar
        let location = (parts.count >= 5 && !parts[4].isEmpty) ? parts[4] : parsedBody.location
        let end = start.addingTimeInterval(TimeInterval(max(5, durationMin) * 60))
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"

        let store = sharedEventStore
        var conflictWarning = ""
        if !dryRun && !parsedBody.isAllDay {
            if requestEventsAccess(store) {
                let conflicts = overlappingEvents(store, start: start, end: end)
                if !conflicts.isEmpty {
                    let lines = conflicts.map { "  - \($0.title ?? "Untitled") (\(df.string(from: $0.startDate)) - \(String(df.string(from: $0.endDate).suffix(5))))" }.joined(separator: "\n")
                    if blockOnConflict {
                        return (false, "", "blocked by #no-conflict — overlaps:\n\(lines)")
                    }
                    conflictWarning = "\n\n⚠️ OVERLAPS WITH:\n\(lines)"
                }
            } else {
                return (false, "", "Calendar access denied.")
            }
        }

        var preview = "Title: \(title)\nStart: \(df.string(from: start))\nEnd:   \(df.string(from: end)) (\(durationMin)m)\nCalendar: \(calendarName.isEmpty ? "(default)" : calendarName)"
        if parsedBody.isAllDay { preview += "\nAll day: yes" }
        if !location.isEmpty { preview += "\nLocation: \(location)" }
        if let alertMin = parsedBody.alertMin { preview += "\nAlert: \(alertMin)m before" }
        if !parsedBody.repeatRule.isEmpty { preview += "\nRepeat: \(parsedBody.repeatRule)" }
        if !parsedBody.notes.isEmpty { preview += "\n\nNotes:\n\(parsedBody.notes)" }
        preview += conflictWarning

        if dryRun { return (true, "dry-run: \(title)", "") }
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: conflictWarning.isEmpty
                ? L10n.t("Add Calendar Event?", "Ajouter un événement au calendrier ?")
                : L10n.t("Add Conflicting Event?", "Ajouter un événement en conflit ?"),
            subtitle: L10n.t("Review details before saving to Apple Calendar.", "Vérifiez avant l'ajout au calendrier."),
            body: preview, confirmLabel: L10n.t("Add Event", "Ajouter"), allowInteractive: allowInteractive, isWarning: !conflictWarning.isEmpty, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let ev = EKEvent(eventStore: store)
        ev.title = title; ev.startDate = start; ev.endDate = end; ev.isAllDay = parsedBody.isAllDay
        if !location.isEmpty { ev.location = location }
        if !parsedBody.notes.isEmpty { ev.notes = parsedBody.notes }
        if let alertMin = parsedBody.alertMin { ev.addAlarm(EKAlarm(relativeOffset: TimeInterval(-alertMin * 60))) }
        if !parsedBody.repeatRule.isEmpty,
           let rule = buildRecurrenceRule(parsedBody.repeatRule, daysRaw: parsedBody.daysRaw, untilRaw: parsedBody.untilRaw, countRaw: parsedBody.countRaw) {
            ev.addRecurrenceRule(rule)
        }
        ev.calendar = (!calendarName.isEmpty ? store.calendars(for: .event).first { $0.title.lowercased() == calendarName.lowercased() } : nil) ?? store.defaultCalendarForNewEvents
        do { try store.save(ev, span: .thisEvent, commit: true); return (true, "\(title) · \(df.string(from: start))", "") }
        catch { return (false, "", "failed to save event: \(error.localizedDescription)") }
    }

    static func calendarPlace(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, !parts[0].isEmpty, let durMin = parseDurationMinutes(parts[1]) else {
            return (false, "", "calendar-place requires `<Title> | <duration> [| <range>] [| <HH:mm-HH:mm>]`")
        }
        let title = parts[0]
        let rangeRaw = (parts.count >= 3 && !parts[2].isEmpty) ? parts[2] : "today"
        guard let range = resolveExplicitDateRange(rangeRaw) else {
            return (false, "", "invalid range '\(rangeRaw)'")
        }
        let winRaw = parts.count >= 4 ? parts[3] : "08:00-22:00"
        let win = parseWindow(winRaw) ?? (8, 0, 22, 0)
        let kv = parseKeyValueBody(body)
        let bufferMin = max(0, kv["buffer"].flatMap { parseDurationMinutes($0) } ?? 15)
        let prefer = (kv["prefer"] ?? "earliest").lowercased()
        let calendarName = kv["calendar"] ?? ""
        let location = kv["location"] ?? ""
        let notes = kv["notes"] ?? ""
        let alertMin = kv["alert"].flatMap { Int($0.replacingOccurrences(of: "m", with: "").trimmingCharacters(in: .whitespaces)) }
        let repeatRaw = kv["repeat"] ?? ""
        let daysRaw = kv["days"] ?? ""
        let untilRaw = kv["until"] ?? ""
        let countRaw = kv["count"] ?? ""

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let cal = Calendar.current
        let allEvents = eventsSorted(store, start: range.start, end: range.end).filter { !$0.isAllDay }
        let nowRounded: Date = {
            let now = Date()
            let t = Int(now.timeIntervalSince1970)
            let rem = t % 300
            return Date(timeIntervalSince1970: TimeInterval(rem == 0 ? t : t + (300 - rem)))
        }()

        // Build all candidate free windows (already shrunk by buffer around existing events)
        var candidates: [(start: Date, end: Date)] = []
        var cursorDay = cal.startOfDay(for: range.start)
        while cursorDay < range.end {
            let dayWinStart = cal.date(bySettingHour: win.startH, minute: win.startM, second: 0, of: cursorDay)!
            let dayWinEnd = cal.date(bySettingHour: win.endH, minute: win.endM, second: 0, of: cursorDay)!
            let effectiveStart = max(dayWinStart, nowRounded)
            if effectiveStart < dayWinEnd {
                let busy: [(Date, Date)] = allEvents
                    .compactMap { ev -> (Date, Date)? in
                        let s = max(ev.startDate.addingTimeInterval(TimeInterval(-bufferMin * 60)), effectiveStart)
                        let e = min(ev.endDate.addingTimeInterval(TimeInterval(bufferMin * 60)), dayWinEnd)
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
                var ptr = effectiveStart
                for iv in merged {
                    if Int(iv.0.timeIntervalSince(ptr) / 60) >= durMin {
                        candidates.append((ptr, iv.0))
                    }
                    ptr = max(ptr, iv.1)
                }
                if Int(dayWinEnd.timeIntervalSince(ptr) / 60) >= durMin {
                    candidates.append((ptr, dayWinEnd))
                }
            }
            cursorDay = cal.date(byAdding: .day, value: 1, to: cursorDay)!
        }

        func pickSlot() -> Date? {
            guard !candidates.isEmpty else { return nil }
            let preferredHours: ClosedRange<Int>? = {
                switch prefer {
                case "morning", "matin": return 6...11
                case "afternoon", "apres-midi", "après-midi": return 12...17
                case "evening", "soir": return 18...23
                default: return nil
                }
            }()
            if prefer == "latest" || prefer == "dernier" {
                let last = candidates.last!
                return last.end.addingTimeInterval(TimeInterval(-durMin * 60))
            }
            if let ph = preferredHours {
                for slot in candidates {
                    let sDay = cal.startOfDay(for: slot.start)
                    let pStart = cal.date(bySettingHour: ph.lowerBound, minute: 0, second: 0, of: sDay)!
                    let pEnd = cal.date(bySettingHour: min(23, ph.upperBound), minute: 59, second: 0, of: sDay)!
                    let clampedS = max(slot.start, pStart)
                    let clampedE = min(slot.end, pEnd)
                    if Int(clampedE.timeIntervalSince(clampedS) / 60) >= durMin {
                        return clampedS
                    }
                }
            }
            return candidates.first!.start
        }

        guard let chosenStart = pickSlot() else {
            return (false, "", "no free \(durMin)m slot (buffer \(bufferMin)m) in \(range.label) within \(winRaw)")
        }
        let chosenEnd = chosenStart.addingTimeInterval(TimeInterval(durMin * 60))
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"

        if dryRun { return (true, "dry-run place: \(title) @ \(df.string(from: chosenStart))", "") }
        var preview = "Auto-placed: \(title)\nStart: \(df.string(from: chosenStart))\nEnd:   \(df.string(from: chosenEnd)) (\(durMin)m)\nPreference: \(prefer) · Buffer: \(bufferMin)m\nCalendar: \(calendarName.isEmpty ? "(default)" : calendarName)"
        if !location.isEmpty { preview += "\nLocation: \(location)" }
        if let a = alertMin { preview += "\nAlert: \(a)m before" }
        if !notes.isEmpty { preview += "\n\nNotes:\n\(notes)" }

        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Place Calendar Block?", "Placer le bloc dans le calendrier ?"),
            subtitle: L10n.t("Chosen automatically from free slots.", "Choisi automatiquement selon vos créneaux libres."),
            body: preview, confirmLabel: L10n.t("Place Block", "Placer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let ev = EKEvent(eventStore: store)
        ev.title = title; ev.startDate = chosenStart; ev.endDate = chosenEnd
        if !location.isEmpty { ev.location = location }
        if !notes.isEmpty { ev.notes = notes }
        if let a = alertMin { ev.addAlarm(EKAlarm(relativeOffset: TimeInterval(-a * 60))) }
        if !repeatRaw.isEmpty,
           let rule = buildRecurrenceRule(repeatRaw, daysRaw: daysRaw, untilRaw: untilRaw, countRaw: countRaw) {
            ev.addRecurrenceRule(rule)
        }
        ev.calendar = (!calendarName.isEmpty ? store.calendars(for: .event).first { $0.title.lowercased() == calendarName.lowercased() } : nil) ?? store.defaultCalendarForNewEvents
        do { try store.save(ev, span: .thisEvent, commit: true); return (true, "\(title) · \(df.string(from: chosenStart))", "") }
        catch { return (false, "", "failed to place event: \(error.localizedDescription)") }
    }

    static func calendarEdit(spec: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let query = parts.first, !query.isEmpty else {
            return (false, "", "calendar-edit requires `<query|id:hex> [| <date_scope>]` with `key: value` body")
        }
        let kv = parseKeyValueBody(body)
        guard !kv.isEmpty else {
            return (false, "", "calendar-edit body needs key: value lines (title, start, end, duration, calendar, location, notes)")
        }
        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let rangeSpec = parts.count >= 2 && !parts[1].isEmpty ? parts[1] : kv["scope"]
        let resolved = resolveEventsMatchingQuery(store: store, query: query, rangeSpec: rangeSpec, calendarFilter: "")
        guard resolved.ok else { return (false, "", resolved.error) }
        guard let ev = resolved.events.first else {
            return (false, "", "no calendar event matched '\(query)' in \(resolved.rangeLabel)")
        }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let before = "BEFORE [#\(shortEventID(ev))]:\n\(ev.title ?? "") · \(df.string(from: ev.startDate)) - \(df.string(from: ev.endDate))\nCal: \(ev.calendar?.title ?? "") | Loc: \(ev.location ?? "")"

        let newTitle = kv["title"] ?? ev.title ?? ""
        let newStart = kv["start"].flatMap { parseDateFlexible($0) } ?? ev.startDate!
        let oldDur = max(5, Int(ev.endDate.timeIntervalSince(ev.startDate) / 60))
        let newDur = kv["duration"].flatMap { parseDurationMinutes($0) } ?? oldDur
        let newEnd = kv["end"].flatMap { parseDateFlexible($0) } ?? newStart.addingTimeInterval(TimeInterval(newDur * 60))
        let newCalName = kv["calendar"] ?? ev.calendar?.title ?? ""
        let newLoc = kv["location"] ?? ev.location ?? ""
        let newNotes = kv["notes"] ?? ev.notes ?? ""
        let newAllDay = kv["all_day"].map { parseBool($0, default: ev.isAllDay) } ?? ev.isAllDay
        let spanRaw = (kv["span"] ?? "this").trimmingCharacters(in: .whitespaces).lowercased()
        let span: EKSpan = ["future", "all_future", "series", "futur"].contains(spanRaw) ? .futureEvents : .thisEvent
        let repeatRaw = kv["repeat"] ?? ""
        let daysRaw = kv["days"] ?? ""
        let untilRaw = kv["until"] ?? ""
        let countRaw = kv["count"] ?? ""
        let alertRaw = kv["alert"] ?? ""

        var after = "\n\nAFTER:\n\(newTitle) · \(df.string(from: newStart)) - \(df.string(from: newEnd))\nCal: \(newCalName) | Loc: \(newLoc)"
        if ev.hasRecurrenceRules || !repeatRaw.isEmpty {
            after += "\nSpan: \(span == .futureEvents ? "future events" : "this event")"
        }
        if !repeatRaw.isEmpty {
            after += "\nRepeat: \(repeatRaw)"
        }

        if !dryRun && !newAllDay {
            let conflicts = overlappingEvents(store, start: newStart, end: newEnd, excludingIdentifier: ev.eventIdentifier, excludingStart: ev.startDate)
            if !conflicts.isEmpty {
                let cLines = conflicts.map { "  - \($0.title ?? "Untitled") (\(df.string(from: $0.startDate)) - \(String(df.string(from: $0.endDate).suffix(5))))" }.joined(separator: "\n")
                after += "\n\n⚠️ OVERLAPS WITH:\n\(cLines)"
            }
        }

        if dryRun { return (true, "dry-run edit: \(newTitle)", "") }
        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Update Calendar Event?", "Modifier l'événement ?"),
            subtitle: L10n.t("Review changes before saving.", "Vérifiez les modifications."),
            body: before + after, confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        ev.title = newTitle; ev.startDate = newStart; ev.endDate = newEnd; ev.isAllDay = newAllDay; ev.location = newLoc; ev.notes = newNotes
        if let calObj = store.calendars(for: .event).first(where: { $0.title.lowercased() == newCalName.lowercased() }) {
            ev.calendar = calObj
        }
        if !repeatRaw.isEmpty {
            if let existingRules = ev.recurrenceRules {
                for r in existingRules { ev.removeRecurrenceRule(r) }
            }
            if let newRule = buildRecurrenceRule(repeatRaw, daysRaw: daysRaw, untilRaw: untilRaw, countRaw: countRaw) {
                ev.addRecurrenceRule(newRule)
            }
        }
        if !alertRaw.isEmpty {
            if let existingAlarms = ev.alarms {
                for a in existingAlarms { ev.removeAlarm(a) }
            }
            let lowAlert = alertRaw.trimmingCharacters(in: .whitespaces).lowercased()
            if !["none", "off", "clear", "0"].contains(lowAlert),
               let mins = Int(lowAlert.replacingOccurrences(of: "m", with: "").trimmingCharacters(in: .whitespaces)) {
                ev.addAlarm(EKAlarm(relativeOffset: TimeInterval(-mins * 60)))
            }
        }
        do { try store.save(ev, span: span, commit: true); return (true, "\(newTitle) · \(df.string(from: newStart))", "") }
        catch { return (false, "", "failed to update event: \(error.localizedDescription)") }
    }

    static func calendarMove(spec: String, tag: String = "", dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return (false, "", "calendar-move requires `<query|id:hex> | <new_start> [| <new_duration_min>] [| this|future]`") }
        var body = "start: \(parts[1])"
        if parts.count >= 3 && !parts[2].isEmpty {
            let p2 = parts[2].lowercased()
            if ["this", "future", "series", "futur"].contains(p2) {
                body += "\nspan: \(p2)"
            } else {
                body += "\nduration: \(parts[2])"
            }
        }
        if parts.count >= 4 && !parts[3].isEmpty {
            body += "\nspan: \(parts[3])"
        } else if tag.lowercased().contains("future") || tag.lowercased().contains("series") {
            body += "\nspan: future"
        }
        return calendarEdit(spec: parts[0], body: body, dryRun: dryRun, allowInteractive: allowInteractive, batch: batch)
    }

    static func calendarDelete(spec: String, tag: String = "", dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let extracted = extractFlags(spec: spec, tag: tag)
        let deleteAll = extracted.flags.contains("all")
        let parts = extracted.cleanSpec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let query = parts.first ?? ""
        guard !query.isEmpty else {
            return (false, "", "calendar-delete requires `<title_substring|id:hex> [| <date|range>] [| <calendar>] [#all]`")
        }
        let rangeSpec = parts.count >= 2 && !parts[1].isEmpty ? parts[1] : nil
        let calFilter = parts.count >= 3 ? parts[2] : ""

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        let resolved = resolveEventsMatchingQuery(store: store, query: query, rangeSpec: rangeSpec, calendarFilter: calFilter)
        guard resolved.ok else { return (false, "", resolved.error) }
        guard !resolved.events.isEmpty else {
            return (false, "", "no calendar event matched '\(query)' in \(resolved.rangeLabel)")
        }

        let targets = deleteAll ? resolved.events : [resolved.events[0]]
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        if dryRun { return (true, "dry-run delete: \(targets.count) event(s)", "") }

        let lines = targets.map { ev -> String in
            let t = ev.isAllDay ? "\(String(df.string(from: ev.startDate).prefix(10))) (all day)" : "\(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
            return "- [#\(shortEventID(ev))] \(ev.title ?? "Untitled") · \(t) [\(ev.calendar?.title ?? "")]"
        }.joined(separator: "\n")

        let titleText = targets.count == 1
            ? L10n.t("Delete Calendar Event?", "Supprimer l'événement ?")
            : L10n.t("Delete \(targets.count) Calendar Events?", "Supprimer \(targets.count) événements ?")
        let auth = authorizeAIAction(
            category: .calendarDelete,
            title: titleText,
            subtitle: L10n.t("Saved to calendar-undo.json before removal.", "Sauvegardé dans calendar-undo.json avant suppression."),
            body: lines,
            confirmLabel: targets.count == 1 ? L10n.t("Delete", "Supprimer") : L10n.t("Delete All (\(targets.count))", "Tout supprimer (\(targets.count))"),
            allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        saveUndoBatch(action: "calendar-delete", events: targets)
        var deleted = 0
        var errs: [String] = []
        for ev in targets {
            do {
                try store.remove(ev, span: .thisEvent, commit: false)
                deleted += 1
            } catch {
                errs.append("\(ev.title ?? query): \(error.localizedDescription)")
            }
        }
        do { try store.commit() } catch { errs.append("commit: \(error.localizedDescription)") }
        if !errs.isEmpty && deleted == 0 {
            return (false, "", errs.joined(separator: "; "))
        }
        let remaining = max(0, resolved.events.count - targets.count)
        let detail = targets.count == 1
            ? "deleted \(targets[0].title ?? query) [#\(shortEventID(targets[0]))]" + (remaining > 0 ? " (\(remaining) more match(es))" : "")
            : "deleted \(deleted)/\(targets.count) event(s) matching '\(query)'"
        return (true, detail, "")
    }

    static func calendarClear(spec: String, body: String, tag: String = "", dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, summary: String, payload: String, copied: Bool, error: String) {
        let extracted = extractFlags(spec: spec, tag: tag)
        let previewOnly = dryRun || extracted.flags.contains("preview") || extracted.flags.contains("dry-run") || extracted.flags.contains("dryrun")
        let parts = extracted.cleanSpec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let rangeRaw = parts.first ?? ""
        guard !rangeRaw.isEmpty else {
            return (false, "", "", false, "calendar-clear requires an explicit date or range (e.g. today, yesterday, tomorrow, today..sunday, 2026-12-24..2026-12-27, -7d)")
        }
        guard let range = resolveExplicitDateRange(rangeRaw) else {
            return (false, "", "", false, "invalid date/range '\(rangeRaw)' — calendar-clear never falls back to a default range")
        }

        let kv = parseKeyValueBody(body)
        let calFilter = (parts.count >= 2 && !parts[1].isEmpty) ? parts[1] : (kv["calendar"] ?? "")
        let excludeTerms = kv["exclude"].map(parseCSV) ?? []
        let onlyTerms = kv["only"].map(parseCSV) ?? []
        let includeAllDay = kv["include_all_day"].map { parseBool($0, default: true) } ?? true
        let span: EKSpan = ((kv["span"] ?? "this").lowercased().hasPrefix("future")) ? .futureEvents : .thisEvent

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", false, "Calendar access denied.") }
        let all = eventsSorted(store, start: range.start, end: range.end, calendarName: calFilter)

        var toDelete: [EKEvent] = []
        var skipped: [EKEvent] = []
        for ev in all {
            let t = (ev.title ?? "").lowercased()
            if !includeAllDay && ev.isAllDay { skipped.append(ev); continue }
            if !onlyTerms.isEmpty && !onlyTerms.contains(where: { t.contains($0) }) { skipped.append(ev); continue }
            if !excludeTerms.isEmpty && excludeTerms.contains(where: { t.contains($0) }) { skipped.append(ev); continue }
            toDelete.append(ev)
        }

        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        let previewLines = toDelete.map { ev -> String in
            let t = ev.isAllDay ? "\(String(df.string(from: ev.startDate).prefix(10))) (all day)" : "\(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
            return "- [#\(shortEventID(ev))] **\(ev.title ?? "Untitled")** · \(t) [\(ev.calendar?.title ?? "")]"
        }

        if previewOnly {
            let payload = "# CALENDAR CLEAR PREVIEW (\(range.label) · \(toDelete.count) to delete · \(skipped.count) kept)\nSource: dump-src\n\n" + (previewLines.isEmpty ? "(no events would be deleted)" : previewLines.joined(separator: "\n"))
            return (true, "preview: \(toDelete.count) to clear", payload, true, "")
        }

        if toDelete.isEmpty {
            return (true, "0 events to clear in \(range.label)", "", false, "")
        }

        let plainList = toDelete.map { ev -> String in
            let t = ev.isAllDay ? "\(String(df.string(from: ev.startDate).prefix(10))) (all day)" : "\(df.string(from: ev.startDate)) - \(String(df.string(from: ev.endDate).suffix(5)))"
            return "[\(ev.calendar?.title ?? "")] \(ev.title ?? "Untitled") · \(t) [#\(shortEventID(ev))]"
        }.joined(separator: "\n")

        let auth = authorizeAIAction(
            category: .calendarDelete,
            title: L10n.t("Clear \(toDelete.count) Event(s) in \(range.label)?", "Vider \(toDelete.count) événement(s) (\(range.label)) ?"),
            subtitle: L10n.t("Saved to calendar-undo.json before removal. Span: \(span == .thisEvent ? "this event" : "future events").", "Sauvegardé dans calendar-undo.json avant suppression."),
            body: plainList + (skipped.isEmpty ? "" : "\n\n(Kept/excluded: \(skipped.count) event(s))"),
            confirmLabel: L10n.t("Clear \(toDelete.count) Event(s)", "Vider (\(toDelete.count))"),
            allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", "", false, auth.reason) }

        saveUndoBatch(action: "calendar-clear \(range.label)", events: toDelete)
        var deleted = 0
        var errs: [String] = []
        for ev in toDelete {
            do {
                try store.remove(ev, span: span, commit: false)
                deleted += 1
            } catch {
                errs.append("\(ev.title ?? "Untitled"): \(error.localizedDescription)")
            }
        }
        do { try store.commit() } catch { errs.append("commit: \(error.localizedDescription)") }
        if !errs.isEmpty && deleted == 0 {
            return (false, "", "", false, errs.joined(separator: "; "))
        }
        let summary = "cleared \(deleted)/\(toDelete.count) · \(range.label)" + (skipped.isEmpty ? "" : " (\(skipped.count) kept)")
        return (true, summary, "", false, "")
    }

    static func calendarUndo(dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        guard let undoBatch = loadUndoBatch(), !undoBatch.entries.isEmpty else {
            return (false, "", "no calendar-undo snapshot found")
        }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        if dryRun { return (true, "dry-run undo: \(undoBatch.entries.count) event(s)", "") }

        let lines = undoBatch.entries.map { e in
            let t = e.isAllDay ? "\(String(df.string(from: e.startDate).prefix(10))) (all day)" : "\(df.string(from: e.startDate)) - \(String(df.string(from: e.endDate).suffix(5)))"
            return "[\(e.calendarTitle)] \(e.title) · \(t)"
        }.joined(separator: "\n")

        let auth = authorizeAIAction(
            category: .calendarWrite,
            title: L10n.t("Restore \(undoBatch.entries.count) Deleted Event(s)?", "Restaurer \(undoBatch.entries.count) événement(s) supprimé(s) ?"),
            subtitle: L10n.t("Recreates single events from \(undoBatch.sourceAction) snapshot.", "Recrée les événements individuels depuis la sauvegarde."),
            body: lines,
            confirmLabel: L10n.t("Restore All", "Tout restaurer"),
            allowInteractive: allowInteractive, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "Calendar access denied.") }
        var restored = 0
        for e in undoBatch.entries {
            let ev = EKEvent(eventStore: store)
            ev.title = e.title; ev.startDate = e.startDate; ev.endDate = e.endDate; ev.isAllDay = e.isAllDay
            if !e.location.isEmpty { ev.location = e.location }
            if !e.notes.isEmpty { ev.notes = e.notes }
            ev.calendar = store.calendars(for: .event).first { $0.title.lowercased() == e.calendarTitle.lowercased() } ?? store.defaultCalendarForNewEvents
            do { try store.save(ev, span: .thisEvent, commit: false); restored += 1 } catch {}
        }
        do { try store.commit() } catch { return (false, "", "failed to commit restore: \(error.localizedDescription)") }
        return (true, "restored \(restored)/\(undoBatch.entries.count) event(s)", "")
    }

    static func calendarBatch(body: String, tag: String = "", dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, summary: String, payload: String, copied: Bool, error: String) {
        let extracted = extractFlags(spec: "", tag: tag)
        let previewOnly = dryRun || extracted.flags.contains("preview") || extracted.flags.contains("dry-run") || extracted.flags.contains("dryrun")
        let rawLines = body.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !rawLines.isEmpty else {
            return (false, "", "", false, "calendar-batch needs lines starting with `add:`, `move:`, or `delete:`")
        }

        let store = sharedEventStore
        guard requestEventsAccess(store) else { return (false, "", "", false, "Calendar access denied.") }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"

        enum Op {
            case add(title: String, start: Date, end: Date, cal: String, loc: String)
            case move(ev: EKEvent, newStart: Date, newEnd: Date)
            case delete(ev: EKEvent)
        }

        var ops: [Op] = []
        var previewLines: [String] = []
        var parseErrors: [String] = []
        var plannedBlocks: [(title: String, start: Date, end: Date)] = []

        for line in rawLines {
            guard let colon = line.firstIndex(of: ":") else { parseErrors.append("missing ':' in '\(line)'"); continue }
            let verb = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let arg = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let parts = arg.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }

            switch verb {
            case "add":
                guard parts.count >= 2, !parts[0].isEmpty, let start = parseDateFlexible(parts[1]) else {
                    parseErrors.append("bad add: \(arg)"); continue
                }
                let dur = (parts.count >= 3 ? parseDurationMinutes(parts[2]) : nil) ?? 60
                let end = start.addingTimeInterval(TimeInterval(max(5, dur) * 60))
                let calName = parts.count >= 4 ? parts[3] : ""
                let loc = parts.count >= 5 ? parts[4] : ""
                let extConf = overlappingEvents(store, start: start, end: end)
                let intraConf = plannedBlocks.filter { $0.start < end && $0.end > start }
                let warn = (!extConf.isEmpty || !intraConf.isEmpty) ? " ⚠️ conflict" : ""
                plannedBlocks.append((parts[0], start, end))
                ops.append(.add(title: parts[0], start: start, end: end, cal: calName, loc: loc))
                previewLines.append("+ ADD: \(parts[0]) · \(df.string(from: start)) - \(String(df.string(from: end).suffix(5)))\(warn)")
            case "move":
                guard parts.count >= 2, let newStart = parseDateFlexible(parts[1]) else {
                    parseErrors.append("bad move: \(arg)"); continue
                }
                let resolved = resolveEventsMatchingQuery(store: store, query: parts[0], rangeSpec: nil, calendarFilter: "")
                guard resolved.ok, let ev = resolved.events.first else {
                    parseErrors.append("move target not found: \(parts[0])"); continue
                }
                let oldDur = max(5, Int(ev.endDate.timeIntervalSince(ev.startDate) / 60))
                let dur = (parts.count >= 3 ? parseDurationMinutes(parts[2]) : nil) ?? oldDur
                let newEnd = newStart.addingTimeInterval(TimeInterval(dur * 60))
                let extConf = overlappingEvents(store, start: newStart, end: newEnd, excludingIdentifier: ev.eventIdentifier, excludingStart: ev.startDate)
                let warn = !extConf.isEmpty ? " ⚠️ conflict" : ""
                plannedBlocks.append((ev.title ?? "", newStart, newEnd))
                ops.append(.move(ev: ev, newStart: newStart, newEnd: newEnd))
                previewLines.append("~ MOVE: \(ev.title ?? "") [#\(shortEventID(ev))] -> \(df.string(from: newStart))\(warn)")
            case "delete", "del", "rm":
                let ex = extractFlags(spec: arg, tag: "")
                let dp = ex.cleanSpec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                let rangeSpec = dp.count >= 2 && !dp[1].isEmpty ? dp[1] : nil
                let calF = dp.count >= 3 ? dp[2] : ""
                let resolved = resolveEventsMatchingQuery(store: store, query: dp[0], rangeSpec: rangeSpec, calendarFilter: calF)
                guard resolved.ok, !resolved.events.isEmpty else {
                    parseErrors.append("delete target not found: \(arg)"); continue
                }
                let targets = ex.flags.contains("all") ? resolved.events : [resolved.events[0]]
                for ev in targets {
                    ops.append(.delete(ev: ev))
                    previewLines.append("- DEL: \(ev.title ?? "") [#\(shortEventID(ev))] · \(df.string(from: ev.startDate))")
                }
            default:
                parseErrors.append("unknown op '\(verb)' in '\(line)'")
            }
        }

        if !parseErrors.isEmpty && ops.isEmpty {
            return (false, "", "", false, parseErrors.joined(separator: "; "))
        }
        let hasDeletes = ops.contains { if case .delete = $0 { return true }; return false }
        let noteErr = parseErrors.isEmpty ? "" : "\n\nSkipped lines:\n" + parseErrors.joined(separator: "\n")

        if previewOnly {
            let payload = "# CALENDAR BATCH PREVIEW (\(ops.count) op(s))\nSource: dump-src\n\n" + previewLines.joined(separator: "\n") + noteErr
            return (true, "preview: \(ops.count) op(s)", payload, true, "")
        }

        let auth = authorizeAIAction(
            category: hasDeletes ? .calendarDelete : .calendarWrite,
            title: L10n.t("Apply \(ops.count) Calendar Operation(s)?", "Appliquer \(ops.count) opération(s) ?"),
            subtitle: L10n.t("Review batch operations and conflict warnings.", "Vérifiez le lot et les conflits."),
            body: previewLines.joined(separator: "\n") + noteErr,
            confirmLabel: L10n.t("Apply Batch", "Appliquer"),
            allowInteractive: allowInteractive, isWarning: hasDeletes, batch: batch
        )
        guard auth.allowed else { return (false, "", "", false, auth.reason) }

        let deletedEvents: [EKEvent] = ops.compactMap { if case .delete(let ev) = $0 { return ev }; return nil }
        if !deletedEvents.isEmpty { saveUndoBatch(action: "calendar-batch", events: deletedEvents) }

        var applied = 0
        for op in ops {
            switch op {
            case .add(let title, let start, let end, let calName, let loc):
                let ev = EKEvent(eventStore: store)
                ev.title = title; ev.startDate = start; ev.endDate = end
                if !loc.isEmpty { ev.location = loc }
                ev.calendar = (!calName.isEmpty ? store.calendars(for: .event).first { $0.title.lowercased() == calName.lowercased() } : nil) ?? store.defaultCalendarForNewEvents
                do { try store.save(ev, span: .thisEvent, commit: false); applied += 1 } catch {}
            case .move(let ev, let newStart, let newEnd):
                ev.startDate = newStart; ev.endDate = newEnd
                do { try store.save(ev, span: .thisEvent, commit: false); applied += 1 } catch {}
            case .delete(let ev):
                do { try store.remove(ev, span: .thisEvent, commit: false); applied += 1 } catch {}
            }
        }
        do { try store.commit() } catch { return (false, "", "", false, "batch commit failed: \(error.localizedDescription)") }
        return (true, "batch applied \(applied)/\(ops.count)", "", false, "")
    }
}
