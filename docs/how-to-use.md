# Clip Dump — Complete User Guide, Commands & Color System

> **Clip Dump** (created by **Saif Wahabi**) turns your macOS clipboard into a transparent, zero-idle bridge between **any AI** and your Mac.

---

## 1. How the Clipboard Control Loop Works

1. **Teach the AI once:** Open **Skills** or **About** and click **Copy Master Prompt** (or paste `docs/master-prompt.md` into your AI's System Instructions).
2. **Share context (`⌘⇧A` / `⌘⇧S` / `⌘⇧D` / `⌘⇧F` / `⌘⇧G`):** Switch active folders, pick project files, PDFs, images (with Vision OCR), skills, goals, or timestamped activity entries and copy them into your clipboard, then paste into your AI chat.
3. **Copy the AI's reply:** Whenever the AI outputs root-level `## @@<action>` frames, Clip Dump automatically detects them on your clipboard:
   - **Read / search / calendar-free / mail-read** commands run on a background queue and merge into a single **`# CLIP DUMP REPORT`** (`Local:` timestamp, `## Actions`, `## Results`, and `## Errors`—never losing successful reads on partial failures)—just press `⌘V` into the AI chat.
   - **File edits (`@@replace`, `@@full`, `@@insert`)** save an atomic undo snapshot first, update the file cleanly, and optionally create an atomic Git turn checkpoint.
   - **Commands, external sends, links & deletes** open a bounded, scrollable confirmation preview so nothing risky executes without your approval.

### Global Keyboard Shortcuts (`A · S · D · F · G`)

| Shortcut | Action |
| :--- | :--- |
| **`⌘⇧A`** | Open Timestamped Activity & Resume Picker (filter, stage, live preview, `Copy Resume` / `Copy Full`) |
| **`⌘⇧S`** | Open Skills Picker / Copy Master Prompt |
| **`⌘⇧D`** | Open File, Folder, `#tag`, PDF & Image OCR Picker (`dump-src`) |
| **`⌘⇧F`** | Open Folders Switcher (`DumpFoldersController`) |
| **`⌘⇧G`** | Open Goals Picker (`DumpPlansController`) |
| **`⌘O`** | Open Clip Dump Main Window |
| **`⌘,`** | Open Settings |

### AI Clipboard Bridge Browser Shortcuts (Helium / Chrome / Firefox)

| Shortcut | Action |
| :--- | :--- |
| **`⌥⇧C`** (`Alt+Shift+C`) | Copy Selection → Hovered Reply → Latest AI Reply to clipboard |
| **`⌥⇧V`** (`Alt+Shift+V`) | Paste system clipboard directly into the active AI prompt box |
| **`⌥⇧A`** (`Alt+Shift+A`) | Toggle **Auto-Copy Last Response** `On` / `Off` instantly |

---

## 2. All AI Colors, Sounds & Dome Bot Expressions Explained

Both the **Menu Bar Tray Icon**, the **Sidebar Gem & Status Dot**, and the **Dashboard Dome Bot (`AIDomeBotView`)** use GPU-composited colors so you always know what Clip Dump is doing at a glance:

| State Color | Status Name | Meaning | Chime | Dome Bot Expression |
| :--- | :--- | :--- | :--- | :--- |
| **Electric Blue** | `Watching` | Active and listening to your clipboard (default idle state). | Silent | Tall pill eyes smoothly tracking your cursor. |
| **Greenish-Blue Blink** | `Running / Thinking` | Processing in the background (reads, greps, replacements, shell scripts, Calendar, Mail, Reminders). Wait for the pulse to finish! | `Tink` | Focused pulsing pill eyes scanning while `Dashboard` shows the exact running command. |
| **Radiant Purple** | `Copied` | A `# CLIP DUMP REPORT`, file dump, skill, or activity export is in your clipboard ready to `⌘V` into AI. | `Pop` | Quick blink + subtle bounce. |
| **Emerald Green** | `Written / Success` | Files, plans, Git checkpoints, Calendar/Reminder edits, or timers succeeded cleanly. | `Glass` | Happy smiling arch eyes + bounce. |
| **Ruby Red** | `Error / Blocked` | An action failed or was cancelled/blocked. Unified `# CLIP DUMP REPORT` keeps any successful outputs alongside `## Errors` for instant AI self-repair. | `Basso` | Slanted angry brow eyes + horizontal shake. |
| **Amber Yellow** | `Ignored` | Regular human copy (no `## @@` frames) or from a disabled app in **Trusted Apps**. | Silent | Flat half-lidded deadpan eyes. |
| **Silver-White** | `Paused` | Clipboard monitoring is paused (`Watch Clipboard` toggled off). | Silent | White dome with calm dark eyes. |

*Tip:* In **Settings → Clipboard & Safety → Action State Color**, you can customize the accent preset (`Luminous Cyan-Teal`, `Electric Gemini Blue`, `Radiant Purple`, `Emerald Green`, `Amber Gold`, `Coral Pink`).

---

## 3. Code, Files & Documentation Commands

Multiple read commands in a single AI reply merge automatically into one `# CONTEXT BUNDLE`.

### Read & Search
- `## @@filetree[: <dir> depth=<N>]` *(FR: `@@arborescence`)* — Pruned directory tree (skips `node_modules`/`.git`, keeps `.obsidian`).
- `## @@read: <target>` *(FR: `@@lire`)* — Reads any of:
  - `<path>` — Full file contents
  - `<path>::outline` — Function/class/struct signatures with line numbers (`L<n>:`)
  - `<path>::<SymbolName>` — Extracts a single function/class/struct/method (supports `Outer.inner`)
  - `<path>:L<start>-L<end>` — Exact line range (e.g. `src/app.ts:L10-L80`)
  - `<dir>/` or `#tag` — Multiple files or tagged docs
  - `<file.pdf>:L1-L5` — PDF page text (with Vision OCR fallback on scanned PDFs)
  - `<image.png>::ocr` — Extracts text from images via macOS Vision OCR (or copies photo directly without `::ocr`)
- `## @@grep: <pattern> [in <dir_or_glob>]` *(FR: `@@chercher`)* — Case-insensitive regex search (with literal fallback) returning `+/-2` context lines.

### Create, Edit, Move, Delete & Restore
- `## @@full: <relative_path>` *(FR: `@@créer`)* — Create or overwrite a file with the frame body.
- `## @@replace: <relative_path>` *(FR: `@@remplacer`)* — Patch an existing file using one or more `change this :` / `to this :` fenced blocks (4-tier matching: exact → trimmed → token-collapsed → blank-line-tolerant, plus automatic indent delta preservation). Wrap edits to Markdown files in 4+ backticks (```` ```` ````).
- `## @@insert: <relative_path> after <unique_line>` *(or `before`; FR: `@@insérer`)* — Insert lines relative to a unique anchor line.
- `## @@move: <old_path> -> <new_path>` *(FR: `@@déplacer`)* — Move/rename (`git mv` when tracked).
- `## @@delete: <relative_path>` *(FR: `@@supprimer`)* — Safely moves file to macOS Trash (saves undo snapshot first).
- `## @@restore[: latest|<filename>]` *(FR: `@@restaurer`)* — Rolls back the last mutated batch or a specific file from atomic undo snapshots.
- `## @@docs: <subpath_under_docs> [#append] [#section=<Heading>]` *(FR: `@@notes`)* — Saves, appends, or inserts Markdown notes under a heading inside your project's configured docs folder.
- `## @@doc-ops: <file.md>` *(aliases: `@@doc-edit`, `@@md-ops`)* — Token-minimal structural Markdown edits (`add-title:`, `sub-title:`, `rename-title:`, `level:`, `move-section:`, `remove-section:`, `set-section:`, `para:`, `edit-para:`, `remove-para:`, `point:`, `sub-point:`, `edit-point:`, `remove-point:`, `table-add:`, `table-set:`, `table-del:`, `meta:`, `tags-add:`, `toc:`) with automatic undo snapshots; pair with `@@read: file.md::outline` and `::S2.1` / `::S2.p1`.
- `## @@doc-add: <file.md> | <Section|S2|#end> | <text>` · `## @@doc-toc: <file.md>` — One-line bullet/paragraph append (`#para`) and Table of Contents refresh.

---

## 4. Shell Commands, Terminal & Git

- `## @@command: <label|cmd> [#copy] [#quiet] [#script] [#steps] [#continue] [#allow-fail] [#timeout=N]` *(aliases: `cmd`, `run`, `sh`, `@@commande`)* — Multi-line shell commands automatically run each line as its own step in `# COMMAND STEPS` (falling back to single-script mode for stateful blocks like `cd`, `export`, `if`/`for`, `#script`, or fenced `python3`/`node`/`swift`). Supports bracketed `[#flag]` tokens, `cwd:`, `timeout:` (up to 600s), `runtime:`, `env: KEY=VAL`, and named **`step: <Label> | <cmd>`** pipelines.
- `## @@terminal: <cmd>` *(alias: `@@term`)* — Opens visibly in your configured terminal app (`Terminal.app`, `Ghostty`, `iTerm2`, or `Warp`).
- `## @@git: <subcommand>` — Supports `status`, `diff`, `log`, `branch <name>`, `add <paths>`, `commit -m "<msg>"`, and `checkpoint "<msg>"` (`git add -A && git commit`).

---

## 5. Goals v3 (`@@goal*`) & Rich UI Blocks

Goals are stored as real `.md` files (default App Support or custom folder per folder in **Settings**) and render natively as a clean, read-only view on the **Goals** tab with breadcrumb & Sub-Goal drill-down cards (mutated strictly via AI `@@goal*` actions).

- `## @@ai: <Name>` — Attributes goal edits to an AI name.
- `## @@goal: <Title> [#append] [#parent=<ParentGoal>]` · `## @@goal-child: <ParentGoal> | <ChildTitle>` · `## @@goal-link: <ParentGoal> -> <ChildGoal>` · `## @@goal-unlink: <ChildGoal>` — Create & organize nested **Goal of Goals** trees (`Parent Goal -> Child Goal -> Step Bundle`).
- `## @@goal-tree` *(recursive tree with rolled-up counts & time)* · `## @@goal-read[: <Title|all>] [#deep]` *(hierarchical Step Index `1`, `1.1`, `1.1.1`, sub-goals & `~duration` rollups)* · `## @@goal-next[: Title]` · `## @@goal-search: <query>`.
- `## @@goal-check: [Title] | <1,1.1..1.4|1.*|group:Name|all|query> [| note] [#cascade]` · `## @@goal-uncheck` · `## @@goal-toggle` — Tick/untick/toggle steps with auto-parent sync.
- `## @@goal-add: [Title] | <parent_id|group:Name> | <Step ~dur> [| note]` · `## @@goal-group: [Title] | <Group Name>` — Add top-level or tab-indented child steps in one line.
- `## @@goal-tasks[: Title]` — Token-minimal batch ops (no `replace` needed): `done:`, `todo:`, `toggle:`, `done-tree:`, `todo-tree:`, `sub:`, `after:`, `before:`, `indent:`, `outdent:`, `move:`, `time:` (`45m`/`+15m`/`-10m`/`0`), `add:`, `note:`, `rename:`, `remove:`, `group:`, `done-group:`, `done-all`.
- **Calendar & Reminders Bridge:** `## @@goal-schedule: [Title] [| timed|leaves|refs] [| range] [| HH:mm-HH:mm] [#preview]` *(supports `buffer:`, `calendar:`, `prefer: morning|afternoon|evening`, `chunk:`, `default_duration:`)* · `## @@goal-unschedule: [Title] [| refs|all]` · `## @@goal-remind: [Title] [| refs|leaves|all] [| list] [| low|med|high]` · `## @@goal-sync[: Title] [#cal]` · `## @@goal-time-report[: Title]`.
- `## @@goal-replace: <Title>` · `## @@goal-insert: <Title> after <anchor>` · `## @@goal-move: <old> -> <new>` · `## @@goal-delete: <Title>` *(legacy `@@plan*` aliases are also supported)*.
### Rich UI Elements Supported Inside Goals
- Tab-indented (`\t`) `- [ ]` / `- [x]` nested checkboxes (`1 → 1.1 → 1.1.1`) with optional `~45m` / `~1h30m` duration badges (plus `- []`, `-todo:`, `task:`, `done:` normalization).
- ```` ```chart ```` JSON charts (`bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`; accepts both `"data": [{"label","value"}]` and `"labels"`+`"values"` arrays) that reflow automatically with window width.
- ```` ```mermaid ```` diagrams (`flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`) with **Fit / 100%** toggle.
- **Runnable Script Cards (`▶ Run` + Terminal button):** ```` ```zsh ````, ```` ```bash ````, ```` ```sh ````, ```` ```python ````, ```` ```node ````, ```` ```swift ````, ```` ```ruby ```` render a Play button gated by Security Policy with an inline collapsible output console.
- **Action Button Strips:** ```` ```actions ```` blocks with lines like `Run Tests | cmd: swift test`, `Open Terminal | term: ls`, `Open Site | url: https://...`, `Copy Tag | copy: ## @@resume`.
- **Collapsible Sections & Dividers:** `<details><summary>Title</summary>...</details>` and `---`.

---

## 6. Skills Library

Reusable prompt files stored in `~/Library/Application Support/ClipDump/skills/` and toggleable per folder or skill:
- `## @@skill-tree[: <folder|active>]` — List folders, active status, and summaries.
- `## @@skill-read: <folder>/<file>.md` *(or `folder/`, `#tag`, `active`)* — Load skill prompt(s) into clipboard.
- `## @@skill-search: <pattern>` — Search across skills.
- `## @@skill-create: <folder>/<file>.md [#inactive]` — Create/update a skill (supports YAML frontmatter `name`, `description`, `language`, `tags`).
- `## @@skill-edit: <path>` · `## @@skill-insert: <path> after <anchor>` · `## @@skill-move: <old> -> <new>` · `## @@skill-delete: <path>` · `## @@skill-enable: <target>` · `## @@skill-disable: <target>`.
- `## @@actions-read[: <group|action>]` *(alias: `@@help`)* — Browse the full Actions Gallery reference (descriptions, usage, aliases, permissions) right from AI chat.

---

## 7. Zero-Idle Native macOS Life Suite

All integrations spin up only when called (**0% background RAM/CPU**). All reads merge into `# CONTEXT BUNDLE`; external sends and deletes always require explicit scrollable confirmation.

### Calendar (`EventKit` — Synced Google & iCloud Calendars)
All date/range params accept `today`, `yesterday`, `tomorrow`, weekdays (`monday`, `last monday`, `next sunday`), `week` / `last-week` / `next-week`, `Nd`, `-Nd`, `YYYY-MM-DD`, `YYYY-MM-DD HH:mm`, and `A..B` ranges (including sub-day windows like `2026-12-24 12:00..2026-12-24 19:00`).
- `## @@calendar-list` — List available calendars with color hex, account source/type, default/read-only badges, and creatable sources.
- `## @@calendar-cal-create: <Name> [| <color>] [| <source>]` — Create a new Apple Calendar (supports named colors or `#RRGGBB`).
- `## @@calendar-cal-edit: <Name> [| <new_name>] [| <color>]` — Rename or recolor an existing writable calendar.
- `## @@calendar-cal-delete: <Name>` — Delete a non-default writable calendar after confirmation.
- `## @@calendar-read[: <range>]` — Read events grouped by day with `[#hex]` IDs, `🔁` recurrence info, conflict warnings, and booked-hours summary.
- `## @@calendar-find: <query|id:hex> [| <range>]` — Search title, location, notes, or exact occurrence ID.
- `## @@calendar-free[: <range>] [| <min_min>] [| <HH:mm-HH:mm>]` — Exact Swift interval-merging gap finder (e.g., `## @@calendar-free: tomorrow | 30 | 07:00-22:00`).
- `## @@calendar-conflicts[: <range> | <min_buffer_min>]` — Surface overlapping events and tight transitions.
- `## @@calendar-add: <Title> | <YYYY-MM-DD HH:mm> [| <dur>] [| <calendar>] [| <location>] [#no-conflict]` — Warns on overlap (blocks with `#no-conflict`). Body accepts plain notes or `key: value` (`buffer:`, `alert:`, `all_day:`, `repeat: daily|weekly|biweekly|weekdays|weekends|monthly|yearly|every N...`, `days: mon,wed,fri`, `until: YYYY-MM-DD`, `count: N`, `notes:`).
- `## @@calendar-place: <Title> | <dur> [| <range>] [| <HH:mm-HH:mm>]` — Auto-places into the best free slot respecting `buffer:`, `prefer: morning|afternoon|evening|earliest|latest`, `calendar:`, `location:`, `alert:`, `repeat:`, `notes:`.
- `## @@calendar-edit: <query|id:hex> [| <scope>]` — Body `key: value` lines (`title:`, `start:`, `end:`, `duration:`, `calendar:`, `location:`, `notes:`, `repeat:` or `repeat: none`, `days:`, `until:`, `count:`, `alert:`, `all_day:`, `span: this|future`, `scope:`).
- `## @@calendar-move: <query|id:hex> | <new_start> [| <new_duration_min>] [| <this|future>]` — Reschedule single event or recurring series (`| future` / `#future`) with conflict check.
- `## @@calendar-delete: <query|id:hex> [| <date|range>] [| <calendar>] [#all]` — Chronologically sorted delete (saves snapshot to `calendar-undo.json`).
- `## @@calendar-clear: <date|range> [| <calendar>] [#preview]` — Clear a day, weekday span, or sub-day window (requires explicit range; optional body `exclude:`, `only:`, `include_all_day:`, `span: this|future`; saves snapshot to `calendar-undo.json`).
- `## @@calendar-undo` — Restore the last deleted/cleared calendar batch.
- `## @@calendar-batch [#preview]` — Preview and apply multiple `add:`, `move:`, `delete:` lines together with external and intra-batch conflict checks.
### Reminders (`EventKit`)
- `## @@reminders-lists` — List all reminder lists.
- `## @@reminders-read[: all|today|tomorrow|overdue|completed|<list>]` — Read reminders.
- `## @@reminders-find: <query> [#all]` — Search open (or all with `#all`) reminders.
- `## @@reminders-add: <Title> [| <due>] [| <list>] [| <low|med|high>]` — Body = notes.
- `## @@reminders-edit: <query>` — Body `key: value` lines (`title:`, `due:`, `list:`, `priority:`, `notes:`, `done:`).
- `## @@reminders-move: <query> -> <target_list>` — Move between lists.
- `## @@reminders-done: <query>` / `## @@reminders-undo: <query>` / `## @@reminders-delete: <query>`.

### Mail (`Mail.app`) & Messages with File Attachments
File attachments are fully supported across **Mail** and **Messages**. You can attach files using body lines (`attach: <path>`, `file: <path>`, `pj: <path>`) or trailing pipe syntax (`to | subject | file1, file2`). Paths can be workspace-relative (`docs/report.pdf`), home-relative (`~/Documents/notes.pdf`), absolute, or raw Finder `file://` URLs (with `%20` auto-decoded). Secret `.env*` files are blocked automatically.

- `## @@mail-read[: <count|unread|flagged>] [| <mailbox>]` · `## @@mail-find: <query> [| <count>] [| <mailbox>]` · `## @@mail-open: <query> [| <mailbox>] [#ocr] [#images] [#no-ocr]` *(lists attachments, auto-OCRs images & PDFs, `#images` exports photos to pasteboard)*
- `## @@mail-draft: <to_or_name> | <subject> [| attach_path]` *(body below)* — Opens visible draft in Mail.app with files attached.
- `## @@mail-reply: <subject_or_sender> [| attach_path]` *(body below)* — Opens visible reply draft with attachments.
- `## @@mail-send: <to_or_name> | <subject> [| attach_path]` *(body below)* — Sends email directly (gated by Permissions tab; displays attached files & sizes in confirmation preview).
- `## @@mail-mark: <query> | read|unread|flag|unflag` · `## @@mail-move: <query> -> <mailbox>` · `## @@mail-delete: <query>`

```markdown
## @@mail-draft: team@example.com | Project Update
attach: docs/how-to-use.md
attach: ~/Downloads/invoice.pdf

Hi team,

Attached are the latest guides and documentation for review.
```

- `## @@contacts-find: <name|all>` *(aliases: `contact-find`, `contact`, `contacts`, `contact-chercher`)* — Local Apple Contacts lookup (or `all` / `tous` to list up to 100 contacts alphabetically).
- `## @@contacts-add: <Full Name> [| <phone>] [| <email>] [| <company>]` *(aliases: `contact-add`, `contact-create`, `contacts-create`, `contact-ajouter`)* — Creates a new Apple Contacts card (always confirms, warns on matching names, auto-detects `@` in slot 2).
- `## @@contacts-edit: <name>` *(aliases: `contact-edit`, `contacts-update`, `contact-update`, `contact-modifier`; body `key: value`)* — Updates an existing card (`email:`, `set email:`, `phone:`, `set phone:`, `name:`, `first:`, `last:`, `nickname:`, `company:`; always confirms, deduplicates appended phone/email values).
- `## @@contacts-delete: <name>` *(aliases: `contact-delete`, `contacts-rm`, `contact-rm`, `contact-supprimer`)* — Removes a card from Apple Contacts (warning confirmation preview).

- `## @@messages-draft: <name_or_phone> [| attach_path]` *(body below)* — Resolves contact & opens a native macOS message compose window pre-filled with recipient, text, and files via `NSSharingService`.
- `## @@messages-send: <name_or_phone> [| attach_path]` *(body below)* — Sends message and attached files via Messages.app (gated by Permissions tab).
- `## @@messages-read[: <count|contact>] [| <count>] [#ocr] [#images] [#no-ocr]` / `## @@messages-find: <query> [| <count>] [#ocr] [#images] [#no-ocr]` — Reads `~/Library/Messages/chat.db` including `attributedBody` text, contact display names, attachment metadata, image OCR, PDF text, and `#images` export *(requires Full Disk Access)*.

```markdown
## @@messages-draft: Dad
attach: docs/dump/2026-12-23_brainstorm-clipdump-features.md

Here is the plan we talked about!
```

### Links, Maps, Web Search & Apple Shortcuts
- `## @@open: <url_or_deeplink> [| <AppName>]` — Safe scheme allowlist + host confirmation on `http(s)://`.
- `## @@reveal: <relative_path>` — Reveals file/folder in Finder.
- `## @@app-open: <AppName>` — Launches/focuses any macOS app.
- `## @@maps: <place> [#apple]` — Opens place in Google Maps (or Apple Maps with `#apple`).
- `## @@maps-route: <from> -> <to> [| transit|walk|drive] [#apple]` — Opens directions (`transit` default).
- `## @@web-search: <query> [| <AppName>] [#google|#youtube|#maps|#github|#perplexity]` — Instant browser search.
- `## @@shortcut: <ShortcutName>` *(optional stdin body)* — Runs macOS Apple Shortcuts after confirmation.

---

## 8. API, WebSocket & Keychain Secret Vault

Test REST/HTTP APIs, JWTs, and WebSockets directly from AI responses — with raw secrets kept inside the macOS Keychain so the AI **never** sees them.

- **Add Keys:** Open **Clip Dump → Settings → API Secrets (Keychain Vault)** and save keys like `TEST_JWT` or `OPENAI_KEY`. Values are stored encrypted in macOS Keychain (`com.local.clip-dump.api-secrets`), substituted in memory only, hidden from confirmation previews/logs, and automatically scrubbed from responses as `[REDACTED:NAME]`.
- `## @@api-secrets` *(aliases: `secrets`, `secret-list`)* — Lists stored Keychain key **names only** (never values).
- `## @@api: <METHOD> <URL> [#confirm]` *(aliases: `http`, `rest`, `fetch-api`)* — Supports `GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD`, and `OPTIONS` (defaults to `GET` if omitted; mutating methods always prompt for confirmation). Optional body directives: `header Name: Value`, `query k=v`, `timeout: 20`, and `body:` (JSON/text). Reference secrets with `{{secret:NAME}}`. Responses merge into `# CONTEXT BUNDLE` (pretty JSON, capped at 32 KB).
- `## @@ws: <ws://|wss://URL> [#confirm]` *(alias: `websocket`)* — One-shot WebSocket session (optional `header ...`, `timeout: 5`, `expect: 1`, and `send:` / message body). Sends, collects incoming messages until `expect` or `timeout` (max 15s), disconnects cleanly, scrubs secrets, and returns the transcript to `# CONTEXT BUNDLE`.

```markdown
## @@api: POST https://api.example.com/v1/items
header Authorization: Bearer {{secret:TEST_JWT}}
header Content-Type: application/json
query dryRun=true
body:
{"name": "demo"}
```

---

## 9. Unified Security & Access + Actions Gallery

Clip Dump features a unified **Security** tab pinned at the bottom of the sidebar (`lock.shield.fill`) containing **Behavior toggles**, **Trusted Apps**, **AI Action Permissions**, and live **macOS System Privacy** (`Granted` / `Write Only` / `Not Requested` / `Denied` with `Grant` & `Refresh`) in one single scrollable view—plus a virtualized **Actions** gallery tab with search, descriptions, `Copy @@`, and `Copy Reference for AI`.

### Granular Action Policies (`Allow` · `Notify` · `Ask` · `Block`)
Every external and mutating action is governed by a policy you can tune per category:
- **`Allow`:** Executes silently without interruption.
- **`Notify`:** Executes immediately and displays a non-blocking macOS notification banner with the action details (zero window-stealing!).
- **`Ask`:** Displays a keyboard-first scrollable confirmation modal.
- **`Block`:** Denies the action immediately and returns an error diagnostic to the clipboard.

| Category | Commands Covered | Default Preset |
| :--- | :--- | :--- |
| **Calendar Add / Edit / Move** | `@@calendar-add`, `edit`, `move` | `Notify` |
| **Calendar Delete** | `@@calendar-delete` | `Ask` |
| **Reminders Add / Edit / Done** | `@@reminders-add`, `edit`, `move`, `done`, `undo` | `Notify` |
| **Reminders Delete** | `@@reminders-delete` | `Ask` |
| **Mail Drafts & Replies** | `@@mail-draft`, `reply`, `mark` | `Allow` |
| **Mail Send / Move / Delete** | `@@mail-send`, `move`, `delete` | `Ask` |
| **Messages Draft** | `@@messages-draft` | `Allow` |
| **Messages Send** | `@@messages-send` | `Ask` |
| **Contacts** | `@@contacts-add`, `edit`, `delete` | `Ask` |
| **Links & Shortcuts** | `@@open` (external URLs), `@@shortcut` | `Ask` |
| **API & WebSocket** | Mutating `@@api` (POST/PUT/DELETE), `@@ws` | `Ask` |
| **Shell & Terminal** | `@@command`, `@@terminal` | Synced with Security Policy (`Prompt` / `Allowlist` / `Auto`) |

### One-Click Presets
- **`Fluid (Notify)`:** Turns all routine actions to `Notify` so multi-action AI loops run smoothly without modal popups while sending gentle macOS banners.
- **`Balanced`:** Safe defaults (destructive sends/deletes ask; routine adds/edits notify).
- **`Ask All`:** Maximum strictness for sensitive environments.

### Batch Approvals (`⌘Return`)
When an AI proposes multiple actions (such as cleaning up 5 calendar events), Clip Dump groups them into a batch:
- Press **`Return`**: Approves the current item once.
- Press **`⌘Return`** (`Allow All (N)`): Approves all remaining actions in the batch in one stroke—no repetitive popup loops!
- Press **`⌘A`** (`Always Notify`): Automatically flips that category to `Notify` in your settings.
- Press **`Esc`**: Cancels execution safely.

### Live macOS Privacy Status
The Permissions tab includes live TCC diagnostic rows for **Calendars**, **Reminders**, **Contacts**, and **Full Disk Access** (for reading Messages history), with one-click buttons to open the exact macOS System Settings pane.

---

## 10. AI Clipboard Bridge (Browser Extension Companion)

Located under `ai-clipboard-ext/`, the extension connects **Google AI Studio, ChatGPT, Claude, Gemini, Perplexity, DeepSeek, and Grok** directly into Clip Dump:

- **Auto-Copy Last Response:** Copies the AI's final Markdown reply to your system clipboard automatically as soon as rendering finishes.
- **Copy Format Modes:**
  - **`@@ Only`:** Only auto-copies replies containing `## @@<command>` blocks, leaving regular conversational chats in the browser untouched.
  - **`Clip Dump`:** Normalizes root-level `@@` frames and strips UI noise (e.g. "Copy code", SVG buttons).
  - **`@@docs`:** Wraps the entire reply in a Clip Dump note frame (`## @@docs: dump/YYYY-MM-DD_<site>-<slug>.md`).
  - **`Raw MD`:** Copies raw Markdown without header normalization.
- **Zero-Noise Isolated World (`v0.4.1`):** Pure isolated-world DOM extraction (`~350ms` settle after streaming finishes)—no background polling, no synthetic button/menu clicking, no `MAIN`-world hooks, and no `fetch` interception. Use **Raw Mode** on Google AI Studio when copying complex Mermaid diagrams.
- **Auto-Paste Clip Dump:** Classifies incoming `# CLIP DUMP REPORT`, `# COMMAND STEPS`, errors, and legacy `# CONTEXT BUNDLE` outputs (`Dump Only` / `Bundles+Err` / `Any Text`, `Append` / `Replace`, `Focused` / `Active`) and fills the prompt box on tab focus or `⌥⇧V`—**never** auto-sends.
- **AppKit UI & Snap Buttons:** Compact macOS-styled popover with Copy Target (`Smart`/`Hover`/`Latest`), `Copy Now` / `Paste Now`, and live status feedback.

---

## 11. Modular Architecture & Adding Custom Commands

Every `@@` action in Clip Dump is a standalone, single-responsibility Swift file located under `scripts/actions/<group>/<Name>Action.swift` conforming to `ClipDumpAction`:

```swift
protocol ClipDumpAction {
    static var kind: String { get }
    static var aliases: [String] { get }
    static var group: String { get }
    static var permission: AIPermissionCategory? { get }
    static var isReadAction: Bool { get }
    static var usage: String { get }
    static var description: String { get }
    static func execute(_ ctx: FrameContext, env: ActionEnv) -> FrameOutcome
}
```

### Adding a New Command in 2 Minutes:
1. Create `scripts/actions/<group>/<New>Action.swift` implementing `ClipDumpAction` (add `static let description = "..."` or register in `ActionCatalog.swift`).
2. Add `<New>Action.self` to `ActionRegistry.all` in `scripts/actions/ActionRegistry.swift`.
3. Run `./install --fast` — `scripts/build-app.sh` auto-discovers all files under `scripts/` and the command instantly gets alias resolution, Security tab mapping, report bundling, `@@actions-read` discovery, and an automatic card in the **Actions** gallery!

---

## 12. Quick Troubleshooting

- **Calendar / Reminders / Contacts says denied after reinstalling:** Ad-hoc builds (`codesign --sign -`) can occasionally require re-toggling **Clip Dump** in **System Settings → Privacy & Security**, then clicking **Refresh** in the **Security** tab (or **Grant** if status is `Not Requested`).
- **Messages history (`@@messages-read` / `@@messages-find`) blocked:** Enable **Full Disk Access** for `ClipDump.app` (and your Terminal if running CLI). Drafts & sends (`@@messages-draft` / `@@messages-send`) work without Full Disk Access.
- **Google AI Studio Mermaid diagrams copy as `Diagram`:** Extension `v0.4.1` stays pure isolated-world (`0` clicks, `0` detection). Toggle **Raw Mode** on AI Studio for that turn when you need raw ` ```mermaid ` source; `-todo:` / `done:` tasks and `chart` JSON copy cleanly in Rendered Mode too.
- **Keep prose safe from accidental execution:** Never start a normal sentence with bare `@@action`—wrap syntax mentions in backticks (`` `@@plan-read` ``).
