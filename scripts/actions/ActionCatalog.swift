import Foundation

struct ActionGroupMeta {
    let id: String
    let titleEN: String
    let titleFR: String
    let symbol: String

    var displayTitle: String { L10n.t(titleEN, titleFR) }
}

enum ActionCatalog {
    static let groups: [ActionGroupMeta] = [
        ActionGroupMeta(id: "files",     titleEN: "Files & Docs",     titleFR: "Fichiers & Docs",   symbol: "doc.text.fill"),
        ActionGroupMeta(id: "goals",     titleEN: "Goals",            titleFR: "Objectifs",         symbol: "target"),
        ActionGroupMeta(id: "skills",    titleEN: "Skills Library",   titleFR: "Compétences",       symbol: "sparkles"),
        ActionGroupMeta(id: "shell",     titleEN: "Shell & Git",      titleFR: "Shell & Git",       symbol: "terminal.fill"),
        ActionGroupMeta(id: "calendar",  titleEN: "Calendar",         titleFR: "Calendrier",        symbol: "calendar"),
        ActionGroupMeta(id: "reminders", titleEN: "Reminders",        titleFR: "Rappels",           symbol: "list.bullet.circle.fill"),
        ActionGroupMeta(id: "mail",      titleEN: "Mail",             titleFR: "Mail",              symbol: "envelope.fill"),
        ActionGroupMeta(id: "messages",  titleEN: "Messages",         titleFR: "Messages",          symbol: "message.fill"),
        ActionGroupMeta(id: "contacts",  titleEN: "Contacts",         titleFR: "Contacts",          symbol: "person.crop.circle.fill"),
        ActionGroupMeta(id: "launcher",  titleEN: "Launcher & Maps",  titleFR: "Lanceur & Plans",   symbol: "safari.fill"),
        ActionGroupMeta(id: "devtools",  titleEN: "API & WebSocket",  titleFR: "API & WebSocket",   symbol: "network"),
        ActionGroupMeta(id: "meta",      titleEN: "Meta & Reference", titleFR: "Méta & Référence",  symbol: "info.circle.fill")
    ]

    static func groupMeta(for id: String) -> ActionGroupMeta {
        return groups.first { $0.id == id }
            ?? ActionGroupMeta(id: id, titleEN: id.capitalized, titleFR: id.capitalized, symbol: "square.grid.2x2")
    }

    static let descriptions: [String: String] = [
        // devtools
        "api-secrets": "List stored macOS Keychain secret key names only (never reveals secret values). Add keys in Settings -> API Secrets.",
        "api": "Execute an HTTP/REST request (GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS) with Keychain {{secret:NAME}} substitution and automatic response redaction.",
        "ws": "Run a one-shot WebSocket session (ws:// or wss://) to send frames, collect replies until expect/timeout, and return a scrubbed transcript.",

        // meta
        "ai": "Attribute subsequent plan creations or edits in the current payload to a specific AI model name.",
        "audit": "Append a structured risk, invariant, or verification audit note to .clipboard-router/audits.log.",
        "resume": "Log a concise end-of-turn summary checkpoint into .clipboard-router/resume.log.",
        "actions-read": "Browse all Clip Dump @@ actions by group or inspect exact usage, aliases, permissions, and descriptions for any action or category.",

        // launcher
        "open": "Open a URL in the default browser or a specific macOS application.",
        "reveal": "Reveal and select a relative workspace file or folder inside Finder.",
        "app-open": "Launch or bring a macOS application to the foreground.",
        "maps": "Search or open a location in Google Maps (or Apple Maps with #apple).",
        "maps-route": "Open directions between two locations using transit, walking, or driving mode.",
        "web-search": "Run a web search on Google, YouTube, Maps, GitHub, or Perplexity in your browser.",
        "shortcut": "Trigger an Apple Shortcuts workflow by exact name.",


        // contacts
        "contacts-find": "Search macOS Contacts by name (or 'all') to discover phone numbers, emails, and companies.",
        "contacts-add": "Create a new contact in macOS Contacts with optional phone, email, and company.",
        "contacts-edit": "Update an existing contact's email, phone, name, nickname, or company using key: value lines.",
        "contacts-delete": "Delete a matching contact from macOS Contacts after confirmation.",

        // messages
        "messages-read": "Read recent iMessage/SMS conversations from chat.db including attributedBody text, attachments, image OCR, PDF text, and #images handoff.",
        "messages-find": "Search Messages history by contact or text query with optional count limit, OCR, and #images attachment export.",
        "messages-draft": "Compose a Messages draft to a contact or phone number with optional file attachments (never auto-sends).",
        "messages-send": "Send an iMessage directly via Messages.app (always gated by Permissions confirmation).",

        // calendar
        "calendar-list": "List all Apple EventKit calendars showing color hex, account source/type, default calendar, read-only status, and creatable sources.",
        "calendar-cal-create": "Create a new Apple Calendar in iCloud/CalDAV/Local with optional color (#RRGGBB or name) and source.",
        "calendar-cal-edit": "Rename or recolor an existing writable Apple Calendar.",
        "calendar-cal-delete": "Permanently delete a non-default writable Apple Calendar after confirmation.",
        "calendar-read": "Read calendar events across today, yesterday, tomorrow, weekdays, week/-Nd/Nd, or A..B ranges with [#hex] IDs, 🔁 recurrence info, and conflict flags.",
        "calendar-find": "Search calendar event titles, locations, notes, or id:<hex> across a date range.",
        "calendar-free": "Find interval-merged free time slots across one or more days inside a custom hour window.",
        "calendar-conflicts": "Detect overlapping events and tight transitions shorter than a specified buffer.",
        "calendar-add": "Create a calendar event (or recurring series: daily/weekly/biweekly/weekdays/monthly/yearly/every N.../days:/until:/count:) with overlap detection (#no-conflict).",
        "calendar-place": "Automatically fit a block (or recurring series) into the best free slot respecting buffer, day window, and preference.",
        "calendar-edit": "Modify an event or recurring series (by query or id:<hex>) using key: value lines (title, start, end, duration, calendar, location, notes, repeat, days, until, count, alert, span: this|future).",
        "calendar-move": "Reschedule an event (or recurring series with `| future`) to a new start time with overlap checking.",
        "calendar-delete": "Delete matching event(s) chronologically by query or id:<hex>, with date/calendar scoping, #all flag, and automatic undo backup.",
        "calendar-clear": "Clear all events in an explicit date or range (supporting exclude:/only:/calendar:/#preview) with automatic undo backup.",
        "calendar-undo": "Restore the most recent deleted or cleared batch of events from calendar-undo.json.",
        "calendar-batch": "Validate and apply multiple add:, move:, and delete: operations together with external and intra-batch conflict checking.",

        // reminders
        "reminders-lists": "List all macOS Reminders lists.",
        "reminders-read": "Read reminders filtered by all, today, tomorrow, overdue, completed, or list name.",
        "reminders-find": "Search open reminders (or include completed with #all).",
        "reminders-add": "Create a new reminder with optional due date, target list, priority (low/med/high), and notes.",
        "reminders-edit": "Update a reminder's title, due date, list, priority, notes, or completion status.",
        "reminders-move": "Move a reminder from its current list to another list.",
        "reminders-done": "Mark a matching reminder as completed.",
        "reminders-undo": "Reopen a completed reminder back to incomplete.",
        "reminders-delete": "Delete a matching reminder from Apple Reminders.",

        // mail
        "mail-read": "List recent emails in Mail.app (inbox or specified mailbox) with unread, flagged, and attachment badges.",
        "mail-find": "Search emails by subject or sender in Mail.app with optional count and mailbox filter.",
        "mail-open": "Read the full body of a matching email plus automatic image OCR, PDF extraction, and optional #images pasteboard export.",
        "mail-draft": "Open a ready-to-review Mail.app draft with optional file attachments (blocks .env* files automatically).",
        "mail-reply": "Open a Mail.app reply draft to the first matching inbox email with optional attachments.",
        "mail-send": "Send an email via Mail.app with optional attachments (gated by Permissions confirmation).",
        "mail-mark": "Mark a matching email as read, unread, flagged, or unflagged.",
        "mail-move": "Move a matching email to another Mail.app mailbox.",
        "mail-delete": "Move the first matching email to Trash in Mail.app.",

        // files
        "filetree": "Output a pruned project directory tree (keeps .obsidian visible; skips build/node_modules/cache folders).",
        "grep": "Case-insensitive regex search across the workspace (optionally scoped to a subfolder or glob) with context lines.",
        "read": "Read a file, symbol/Markdown section (::Symbol, ::S2.1, ::S2.p1), outline (::outline for code & Markdown), line range (:L1-L40), directory, #tag, PDF pages, or image OCR (::ocr).",
        "docs": "Write, append (#append), or section-insert (#section=<Heading>) Markdown notes under the configured docs/ folder.",
        "doc-ops": "Token-minimal structural edits on any Markdown file: add-title:, sub-title:, rename-title:, level:, move-section:, remove-section:, set-section:, para:, edit-para:, remove-para:, point:, sub-point:, edit-point:, remove-point:, table-add:, table-set:, table-del:, meta:, tags-add:, toc:.",
        "doc-add": "One-line append of a bullet point or paragraph (#para) into a specific Markdown heading, Section ID (S2), #top, or #end.",
        "doc-toc": "Insert or refresh a clickable Markdown Table of Contents from the file's headings.",
        "full": "Create or overwrite a workspace file safely (automatically strips outer code fences on non-Markdown files and creates undo backups).",
        "replace": "Patch an existing file using one or more exact 'change this :' / 'to this :' fenced blocks with fuzzy fallback diagnostics.",
        "insert": "Insert content before or after a unique anchor line inside an existing workspace file.",
        "move": "Rename or move a workspace file (uses 'git mv' automatically when tracked in git).",
        "delete": "Move a workspace file safely to the macOS Trash with undo backup support.",
        "restore": "Restore files from the latest undo batch or a specific backup filename.",

        // shell
        "command": "Run headless commands, named multi-step pipelines (step:), or fenced python3/node/swift/bash scripts with cwd, timeout, #copy, and #allow-fail.",
        "terminal": "Open and run a command visibly inside Terminal, Ghostty, iTerm2, or Warp.",
        "git": "Run safe git inspection or commit subcommands (status, diff, log, branch, add, commit, checkpoint).",

        // goals (also callable via legacy @@plan-* aliases)
        "goal-tree": "List all Markdown goals in the active folder with completion progress [done/total] and author.",
        "goal-read": "Read one or all goals with hierarchical Step Index (1, 1.1, 1.1.1), sub-goal summaries (#deep for full tree), and ~duration rollups.",
        "goal-next": "Return the next unchecked actionable leaf steps and remaining time for a goal.",
        "goal-search": "Regex-search across all goals in the active folder.",
        "goal": "Create or overwrite/append a rich Markdown goal supporting nested checkboxes, #parent=<Goal>, ~durations, charts, mermaid, and callouts.",
        "goal-child": "Create a child goal nested under a parent goal (Goal of Goals tree) with automatic parent rollup.",
        "goal-link": "Link an existing goal under a parent goal (with cycle protection).",
        "goal-unlink": "Detach a child goal back to a root-level goal.",
        "goal-check": "Check off steps by hierarchical ID (1, 1.1..1.4, 1.*), group:<Name>, or 'all' with #cascade & auto-parent sync.",
        "goal-uncheck": "Uncheck completed steps by hierarchical ID, range, subtree, or group.",
        "goal-toggle": "Toggle [ ] / [x] state for matching steps with automatic parent progress sync.",
        "goal-add": "Quickly add a top-level step or indented child step (under parent ID or group:<Name>) in one line (alias: @@goal-sub).",
        "goal-group": "Add a new step group heading (or append steps into an existing group) in one frame.",
        "goal-tasks": "Token-minimal batch ops on hierarchical steps: done:, todo:, toggle:, done-tree:, sub:, after:, before:, indent:, outdent:, move:, time:, add:, note:, rename:, remove:.",
        "goal-schedule": "Place unchecked timed leaf steps into real free Apple Calendar slots with prefer:/chunk:/buffer: and deduplication.",
        "goal-unschedule": "Remove future Calendar blocks tagged for a goal with calendar-undo.json backup.",
        "goal-remind": "Export unchecked leaf steps into Apple Reminders inheriting scheduled Calendar due dates.",
        "goal-sync": "Sync completed Apple Reminders (and optional #cal past blocks) back into [x] checkboxes.",
        "goal-time-report": "Show remaining vs total estimated time and unestimated steps grouped by section (alias: @@goal-time).",
        "goal-replace": "Patch prose or visual blocks inside a goal using 'change this :' / 'to this :' blocks.",
        "goal-insert": "Insert Markdown content before or after a unique anchor inside a goal.",
        "goal-move": "Rename or move a goal Markdown file within the folder's goals directory.",
        "goal-delete": "Move a goal Markdown file to macOS Trash.",

        // skills
        "skill-tree": "List all installed skills organized by folder with active/inactive badges.",
        "skill-read": "Read a skill Markdown file, folder of skills, #tag group, or all active skills.",
        "skill-search": "Search across installed skill names, descriptions, and bodies.",
        "skill-create": "Create or update a skill file under the skills library (supports #inactive flag).",
        "skill-edit": "Patch an existing skill file using 'change this :' / 'to this :' blocks.",
        "skill-insert": "Insert lines before or after a unique anchor inside a skill file.",
        "skill-move": "Move or rename a skill Markdown file.",
        "skill-delete": "Move a skill Markdown file to macOS Trash.",
        "skill-enable": "Enable a skill or folder of skills so it loads in active prompts.",
        "skill-disable": "Disable a skill or folder of skills without deleting it."
    ]

    static func description(for kind: String) -> String {
        return descriptions[kind] ?? "Built-in Clip Dump action (@@\(kind))."
    }

    static func permissionBadgeText(for action: ClipDumpAction.Type) -> String {
        if action.isReadAction { return "READ" }
        guard let perm = action.permission else { return "EXEC" }
        let mode = CommandSettingsStore.shared.permissionMode(for: perm)
        switch mode {
        case .allow:  return "ALLOW"
        case .notify: return "NOTIFY"
        case .ask:    return "ASK"
        case .block:  return "BLOCK"
        }
    }

    static func exportCatalogMarkdown(query rawQuery: String) -> (ok: Bool, summary: String, payload: String, error: String) {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = q.lowercased()

        // 1. Exact or alias match for a single action
        if !low.isEmpty && !["all", "*"].contains(low) {
            let cleanName = low.hasPrefix("@@") ? String(low.dropFirst(2)) : low
            if let exact = ActionRegistry.resolve(cleanName) {
                let gm = groupMeta(for: exact.group)
                let perm = exact.isReadAction ? "Read-only (auto-copied)" : (exact.permission?.displayTitle ?? "Workspace / Shell")
                let aliasesStr = exact.aliases.isEmpty ? "none" : exact.aliases.map { "`@@\($0)`" }.joined(separator: ", ")
                let payload = """
                # ACTION REFERENCE: `@@\(exact.kind)`
                Source: dump-src

                - **Group:** \(gm.titleEN) (`\(exact.group)`)
                - **Description:** \(exact.description)
                - **Usage:** `\(exact.usage)`
                - **Aliases:** \(aliasesStr)
                - **Permission:** \(perm) (\(permissionBadgeText(for: exact)))
                """
                return (true, "@@\(exact.kind)", payload, "")
            }

            // 2. Group or keyword filter
            let groupMatches = ActionRegistry.all.filter { $0.group.lowercased() == cleanName }
            let matchedActions: [ClipDumpAction.Type]
            let headerLabel: String
            if !groupMatches.isEmpty {
                matchedActions = groupMatches
                headerLabel = "\(groupMeta(for: cleanName).titleEN) (\(groupMatches.count))"
            } else {
                let hits = ActionRegistry.all.filter { act in
                    act.kind.lowercased().contains(cleanName)
                        || act.group.lowercased().contains(cleanName)
                        || act.description.lowercased().contains(cleanName)
                        || act.usage.lowercased().contains(cleanName)
                        || act.aliases.contains(where: { $0.lowercased().contains(cleanName) })
                }
                guard !hits.isEmpty else {
                    return (false, "", "", "no action or group matched '\(q)' — run `@@actions-read` to list all groups")
                }
                matchedActions = hits
                headerLabel = "search '\(q)' (\(hits.count))"
            }

            let lines = matchedActions.map { act -> String in
                let badge = permissionBadgeText(for: act)
                let aliases = act.aliases.isEmpty ? "" : " *(aliases: \(act.aliases.prefix(3).joined(separator: ", ")))*"
                return "- **`@@\(act.kind)`** `[\(badge)]` — \(act.description)\n  - Usage: `\(act.usage)`\(aliases)"
            }
            let payload = """
            # ACTIONS REFERENCE: \(headerLabel)
            Source: dump-src

            \(lines.joined(separator: "\n"))
            """
            return (true, headerLabel, payload, "")
        }

        // 3. Full grouped catalog
        let byGroup = Dictionary(grouping: ActionRegistry.all, by: { $0.group })
        var sections: [String] = []
        for g in groups {
            guard let list = byGroup[g.id], !list.isEmpty else { continue }
            let rows = list.map { act -> String in
                let badge = permissionBadgeText(for: act)
                return "- **`@@\(act.kind)`** `[\(badge)]` — \(act.description) · `\(act.usage)`"
            }.joined(separator: "\n")
            sections.append("## \(g.titleEN) (`\(g.id)` · \(list.count))\n\(rows)")
        }
        let payload = """
        # CLIP DUMP ACTIONS CATALOG (\(ActionRegistry.all.count) actions)
        Source: dump-src

        > Filter by group or inspect any action with `@@actions-read: <group|action>` (e.g. `@@actions-read: calendar` or `@@actions-read: goal-tasks`).

        \(sections.joined(separator: "\n\n"))
        """
        return (true, "\(ActionRegistry.all.count) actions", payload, "")
    }
}
