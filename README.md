# Clip Dump

**A fast, local-first, zero-idle macOS AI control plane powered by your clipboard.**

Built by **Saif Wahabi** in native **Swift & AppKit**, Clip Dump connects **any AI** (Google AI Studio / Gemini, Claude, ChatGPT, Grok, local LLMs) directly to your codebase, Obsidian vault, Terminal, Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps—without API keys, Electron bloat, or hidden background loops.

## Fast Install

```bash
git clone https://github.com/saifwahabi/clipdump.git && cd clipdump && ./install
```

1. Drag **`ClipDump`** into **Applications** inside the opened `ClipDump.dmg` window.
2. Open **Clip Dump** once — it automatically installs the `clipdump` command in your `PATH` (also configurable anytime in **Settings → Terminal Command** or the menu bar, just like VS Code).
3. Run **`./cleanup`** afterwards to eject the DMG and delete the temporary installer/repo folder.

*(Requires macOS 12+ and Xcode Command Line Tools. Pass `./install --fast` for faster local compilation. Automatically signs with a Keychain `Code Signing` certificate named `clipdump` if present so macOS permissions persist across rebuilds.)*

## Documentation

- **[How-To Guide & Full Command + Color Reference](docs/how-to-use.md)** — Every `@@` command, AI state colors, shortcuts, Plan rich UI blocks, and macOS permissions explained.
- **[System Instruction Master Prompt](docs/master-prompt.md)** — Copy-paste directly into Google AI Studio, Claude Projects, or ChatGPT Custom Instructions.

## License

[Created by **Saif Wahabi**.](LICENSE)
