# Clip Dump

**A fast, local-first, zero-idle macOS AI control plane powered by your clipboard.**

Built by **Saif Wahabi** in native **Swift & AppKit**, Clip Dump connects **any AI** (Google AI Studio / Gemini, Claude, ChatGPT, Grok, local LLMs) directly to your codebase, Obsidian vault, Terminal, HTTP/WebSocket APIs (with Keychain secret vaulting), Calendar, Reminders, Focus Timers, Mail, Messages, Contacts, and Maps—without Electron bloat or hidden background loops.

## Fast Install

```bash
git clone https://github.com/saifwahabi/clipdump.git && cd clipdump && ./install && cd .. && clipdump/cleanup
```

*(Requires macOS 12+ and Xcode Command Line Tools. Fast build `--fast` / `-Onone` is enabled by default — compiles and installs `/Applications/ClipDump.app`, runs `xattr -dr com.apple.quarantine`, registers with LaunchServices, installs the `clipdump` Terminal command in your `PATH`, steps back out, and deletes the cloned folder cleanly. Pass `./install --release` for an optimized `-O` build if installing manually.)*

## Uninstall

To remove both `ClipDump.app` and the `clipdump` Terminal command:

```bash
pkill -x ClipDump 2>/dev/null; command rm -rf /Applications/ClipDump.app ~/Applications/ClipDump.app /opt/homebrew/bin/clipdump /usr/local/bin/clipdump ~/.local/bin/clipdump
```

## Documentation

- **[How-To Guide & Full Command + Color Reference](docs/how-to-use.md)** — Every `@@` command (including `@@api`, `@@ws`, and Keychain secrets), AI state colors, shortcuts, Plan rich UI blocks, and macOS permissions explained.
- **[System Instruction Master Prompt](docs/master-prompt.md)** — Copy-paste directly into Google AI Studio, Claude Projects, or ChatGPT Custom Instructions.

## License

[Created by **Saif Wahabi**.](LICENSE)
