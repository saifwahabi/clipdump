# Clip Dump

**A fast, local-first, zero-idle macOS AI control plane powered by your clipboard.**

Built by **Saif Wahabi** in native **Swift & AppKit**, Clip Dump connects **any AI** (Google AI Studio / Gemini, Claude, ChatGPT, Grok, local LLMs) directly to your codebase, Obsidian vault, Terminal, Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps—without API keys, Electron bloat, or hidden background loops.

## Fast Install

```bash
git clone https://github.com/saifwahabi/clipdump.git && cd clipdump && ./install
```

*(Requires macOS 12+ and Xcode Command Line Tools. Compiles and installs `/Applications/ClipDump.app`, runs `xattr -dr com.apple.quarantine`, registers with LaunchServices, and installs the `clipdump` Terminal command in your `PATH`. Pass `./install --fast` for faster local compilation, and run `./cleanup` afterwards to delete the temporary repo folder.)*

## Documentation

- **[How-To Guide & Full Command + Color Reference](docs/how-to-use.md)** — Every `@@` command, AI state colors, shortcuts, Plan rich UI blocks, and macOS permissions explained.
- **[System Instruction Master Prompt](docs/master-prompt.md)** — Copy-paste directly into Google AI Studio, Claude Projects, or ChatGPT Custom Instructions.

## License

[Created by **Saif Wahabi**.](LICENSE)
