# Clip Dump

**Turn your macOS clipboard into a fast, local-first, zero-idle AI control plane.**

Built by **Saif Wahabi** in pure native **Swift & AppKit**, Clip Dump connects **any AI** (Google AI Studio / Gemini, Claude, ChatGPT, Grok, local LLMs) directly to your codebase, Obsidian vault, Terminal, and native macOS apps—without burning API tokens on hidden agent loops, without Electron bloat, and with transparent human review before anything runs.

---

## Why Clip Dump?

- **Works with any AI (even free web chats):** Paste files/context in, copy the AI's `## @@` instructions back—no API keys, subscriptions, or rate-limit lockups.
- **Zero idle overhead:** No Electron runtime, no always-on MCP server processes, and no background CPU/RAM drain. Integrations spin up only on call.
- **Human-in-the-loop by design:** You see the AI's full reasoning and exact blocks before copying, and dangerous/external actions (`@@command`, `@@mail-send`, `@@messages-send`, `@@open`, deletes) open a bounded, scrollable confirmation preview.
- **Performance first:** $O(1)$ cached tray icons, GPU-composited Core Animation color transitions (including a greenish-blue thinking pulse), background SHA-256 clipboard hashing, and instant 4-tier file patching.

---

## Key Features

### 1. Bidirectional Code & File Router
- **Spotlight Pickers:** `⌘⇧D` (Files, Folders, `#tags`, PDFs, Image OCR via Vision), `⌘⇧S` (Skills), `⌘⇧P` (Project Plans).
- **Smart Context Reads (`@@read`, `@@filetree`, `@@grep`):** Pulls full files, `::outline` signatures, `::Symbol` bodies, `:L1-L50` ranges, PDF pages, or image OCR—automatically bundled into one `# CONTEXT BUNDLE`.
- **Safe Editing & Rollback (`@@replace`, `@@full`, `@@insert`, `@@move`, `@@delete`, `@@restore`):** 4-tier matching (exact, trimmed, token-collapsed, blank-line-tolerant) with automatic indent-delta preservation, atomic undo snapshots, macOS Trash safety, and optional per-turn Git checkpoints.

### 2. Native Interactive Plans & Rich Visuals
- Plans live as plain `.md` files (per-project configurable folder) and render natively inside the Dashboard:
  - Interactive `- [ ]` checkboxes + progress bar
  - Native JSON charts (```` ```chart ````: `bar`, `hbar`, `line`, `area`, `donut`, `pie`, `progress`, `kpi`, `radar`)
  - Native Mermaid diagrams (```` ```mermaid ````: `flowchart`, `sequenceDiagram`, `pie`, `xychart-beta`, `gantt`, `quadrantChart`, `mindmap`) with **Fit / 100%** scaling
  - Runnable script cards (`zsh`, `bash`, `python`, `node`, `swift`, `ruby`) with a **`▶ Run`** button and inline collapsible output console
  - Action button strips (```` ```actions ````), collapsible `<details>` blocks, callouts, and tables

### 3. Zero-Idle Native macOS Life Suite
- **Calendar (`EventKit` — works with synced Google & iCloud calendars):** `@@calendar-list`, `@@calendar-read`, `@@calendar-find`, `@@calendar-free` (exact Swift free-slot gap finder), `@@calendar-add`, `@@calendar-edit`, `@@calendar-move`, `@@calendar-delete`.
- **Reminders (`EventKit`):** `@@reminders-lists`, `@@reminders-read`, `@@reminders-find`, `@@reminders-add`, `@@reminders-edit`, `@@reminders-move`, `@@reminders-done`, `@@reminders-undo`, `@@reminders-delete`.
- **Focus / Pomodoro Timers:** Persistent timers (`@@timer-start`, `@@timer-list`, `@@timer-pause`, `@@timer-resume`, `@@timer-edit`, `@@timer-stop`) with native macOS notification + chime.
- **Mail, Contacts & Messages:** `@@mail-read/find/open/draft/reply/send/mark/move/delete`, `@@contacts-find`, `@@messages-draft/send/read/find`.
- **Navigation & Shortcuts:** `@@open`, `@@reveal`, `@@app-open`, `@@maps`, `@@maps-route` (`transit`/`walk`/`drive`), `@@web-search`, `@@shortcut`.

### 4. Native Apple Glass App
- Resizable, tiling-friendly window with top-left collapsible sidebar
- **Dashboard** (Plans + live interactive `AIDomeBotView`), **Projects**, **Activity** (searchable diffs + 1-click file/batch Restore), **Git** (branch rail graph + colored diff inspector), **Skills**, **Trusted Apps**, **Settings** (Light/Dark/Auto, EN/FR bilingual UI & aliases, per-project security policies), and **About**.

---

## Requirements

- **macOS 12+** (macOS 14+ recommended for granular Calendar/Reminders permissions)
- **Xcode Command Line Tools** (`xcode-select --install`) for building from source

---

## Quick Start (Build From Source — Zero Gatekeeper Warnings)

```bash
git clone https://github.com/saifwahabi/clipdump.git
cd clipdump

chmod +x scripts/build-app.sh scripts/build-dmg.sh
./scripts/build-app.sh
```

This compiles `scripts/clipdump.swift` + `scripts/life.swift` into `bin/clipdump`, links `clipdump` onto your Terminal `PATH`, and bundles `build/ClipDump.app`.

- **Launch the app:** `open build/ClipDump.app`
- **Or run from Terminal anywhere:** `clipdump`
- **Build `.dmg` installer:** `./scripts/build-dmg.sh` → `build/ClipDump.dmg`

### Optional: Keep Permissions Across Rebuilds (Free Local Signing)
Ad-hoc builds (`--sign -`) re-hash on every compile, which can cause macOS to re-prompt for permissions. Create a free local **Self Signed Root → Code Signing** certificate in **Keychain Access** (e.g., `ClipDumpLocal`), then build with:

```bash
CODESIGN_IDENTITY="ClipDumpLocal" ./scripts/build-app.sh
```

### Installing a Downloaded Prebuilt Release (Unnotarized)
If you download a prebuilt `.app`/`.dmg` from GitHub Releases on macOS 15+ (Sequoia / Tahoe):
- **GUI:** Double-click once (dismiss the warning) → **System Settings → Privacy & Security → Open Anyway**, or
- **Terminal:** `xattr -dr com.apple.quarantine "/Applications/ClipDump.app"`

---

## Basic Usage

1. Open **Clip Dump**, add a project folder or Obsidian vault in **Projects**.
2. Click **Copy Master Prompt** (in **Skills** or **About**) and paste it once at the start of an AI chat.
3. Press **`⌘⇧D`** to pick files/PDFs/images to send to the AI.
4. Copy the AI's reply containing root-level `## @@<action>` frames—Clip Dump routes them automatically:

````markdown
## @@read: src/app.ts::outline

## @@calendar-free: tomorrow | 30 | 07:00-22:00

## @@timer-start: 25m | Deep Work
````

See [`docs/how-to-use.md`](docs/how-to-use.md) for the complete command reference.

---

## Project Structure

```text
scripts/
├── clipdump.swift   # Core router, UI, Plans, Skills, Git Graph, Settings & About
├── life.swift       # Zero-idle native Calendar, Reminders, Timers, Mail, Messages, Maps & Shortcuts
├── build-app.sh     # Compiles CLI binary + ClipDump.app bundle + Info.plist + signing
└── build-dmg.sh     # Packages ClipDump.dmg with Retina drag-to-Applications installer
docs/
└── how-to-use.md    # Complete user & @@ command guide
```

---

## Author
Created by **Saif Wahabi**.  
