````markdown
# Clip Dump

**A zero-idle macOS AI clipboard control plane — not a clipboard history list.**

Built by **Saif Wahabi** in native **Swift & AppKit**, Clip Dump turns your clipboard into a fast, transparent bridge between **any AI** (Google AI Studio, Gemini, Claude, ChatGPT, Grok, local LLMs) and your Mac: read & patch files, run multi-step shell/Python/Node/Swift commands, inspect APIs/WebSockets with Keychain secrets, render interactive Markdown Plans, and control Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps—with **0% background idle overhead**.

---

## How the 30-Second Loop Works

1. **Pick context in 1 shortcut:**
   - **`⌘⇧D`** — Files, folders, `#tags`, PDFs, and Vision OCR images (`dump-src`)
   - **`⌘⇧S`** — Reusable Skills library
   - **`⌘⇧P`** — Project Plans
   - **`⌘⇧A`** — Timestamped Activity & Resume Picker (inspect, filter, stage, copy)
2. **Paste into any AI** (with the System Master Prompt loaded).
3. **Copy the AI's reply** (or let **`ai-clipboard-ext` v0.4.1** copy it automatically in `~350ms`):
   - **Reads / Searches / Commands** merge into a single unified **`# CLIP DUMP REPORT`** (preserving all successful results alongside any errors + local timestamp).
   - **File edits (`@@replace`, `@@full`, `@@insert`)** save atomic undo snapshots (`@@restore`) and optional Git turn checkpoints.
   - **Risky actions** (shell commands, deletes, emails, messages, API writes) open a keyboard-first scrollable confirmation (`Return` allow · `⌘Return` allow batch · `Esc` cancel).

---

## Key Capabilities

- **Code, Files & Docs:** `@@filetree`, `@@read` (`::outline`, `::Symbol`, `:L1-L50`, PDF pages, `::ocr`), `@@grep`, `@@replace` (4-tier fuzzy matching), `@@full`, `@@insert`, `@@move`, `@@delete`, `@@restore`, `@@docs`.
- **Command v2.1 (`@@command`):** Named multi-step pipelines (`step: Label | cmd` → summary table + per-step cards), native fenced `python3` / `node` / `swift` / `bash` execution, `cwd:`, `timeout:`, `#copy`, `#allow-fail`, `#timeout=N`, plus visible `@@terminal` (`Terminal`, `Ghostty`, `iTerm2`, `Warp`).
- **Plans v2 & Rich Dashboard:** Single-frame `@@plan-check`, `@@plan-uncheck`, `@@plan-group`, `@@plan-tasks` (`done:` / `todo:` / `add:` / `note:` / `remove:`), web-safe `-todo:` / `done:` task prefixes, interactive checkboxes, `chart` JSON visuals, `mermaid` diagrams, runnable script cards, and callouts.
- **Native macOS Life Suite (Zero-Idle):**
  - **Calendar v2:** `read` (`[#id]`, conflict flags), `free`, `conflicts`, `add`, `place` (auto-fit with buffers), `edit`, `move`, `delete`, `clear` (days/ranges/sub-day windows with `exclude:`/`only:`/`#preview`), `undo`, and `batch`.
  - **Mail v2 & Messages v2:** Mailbox scoping, attachment metadata, Vision OCR on images, PDF extraction (p1–3), `#images` pasteboard handoff, and modern `attributedBody` iMessage decoding.
  - **Reminders, Contacts, Timers & Launcher:** Full CRUD for Reminders/Contacts, persistent Pomodoro timers, Maps, Web Search, and Apple Shortcuts.
- **API, WebSocket & Keychain Vault:** `@@api` and `@@ws` with macOS Keychain `{{secret:NAME}}` substitution and automatic `[REDACTED:NAME]` response scrubbing.
- **Actions Gallery & Unified Security:** Browse all **95+ built-in `@@` actions** with descriptions and one-click copy (`@@actions-read` / `@@help`), and manage **Trusted Apps**, **AI Action Permissions** (`Allow` / `Notify` / `Ask` / `Block`), and **macOS System Privacy** in one view.
- **Zero-Noise Browser Companion (`ai-clipboard-ext` v0.4.1):** Pure isolated-world Chromium & Firefox extension (`~350ms` auto-copy, zero `fetch` hooks or synthetic clicks, smart `# CLIP DUMP REPORT` auto-paste).

---

## Fast Install

```bash
git clone https://github.com/saifwahabi/clipdump.git && cd clipdump && ./install && cd .. && clipdump/cleanup
```

*(Requires macOS 12+ and Xcode Command Line Tools. Default `--fast` builds and installs `/Applications/ClipDump.app`, clears quarantine, registers LaunchServices, links `clipdump` in `PATH`, and cleans up the clone folder. Pass `./install --release` for an optimized `-O` build.)*

## Browser Extension Setup

```bash
sh ai-clipboard-ext/scripts/build.sh
```
- **Chromium (Helium / Chrome / Brave / Arc):** `chrome://extensions` → Developer mode → **Load unpacked** → `ai-clipboard-ext/dist/chromium`.
- **Firefox:** See [`ai-clipboard-ext/README.md`](ai-clipboard-ext/README.md).

## Uninstall

```bash
pkill -x ClipDump 2>/dev/null; command rm -rf /Applications/ClipDump.app ~/Applications/ClipDump.app /opt/homebrew/bin/clipdump /usr/local/bin/clipdump ~/.local/bin/clipdump
```

## Documentation

- **[How-To Guide, Shortcuts, Colors & Troubleshooting](docs/how-to-use.md)** — Complete walkthrough of every command, shortcut, security setting, and troubleshooting tip.
- **[System Instruction Master Prompt](docs/master-prompt.md)** — Copy-paste straight into Google AI Studio, Claude Projects, or ChatGPT Custom Instructions.
- **[AI Clipboard Bridge Extension](ai-clipboard-ext/README.md)** — Browser extension controls, modes, and build steps.

## License

[Created by **Saif Wahabi**.](LICENSE)
````
