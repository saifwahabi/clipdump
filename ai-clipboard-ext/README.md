````markdown
# AI Clipboard Bridge (`v0.4.1`)

Zero-noise, isolated-world cross-browser MV3 extension connecting AI web chats (**Google AI Studio, ChatGPT, Claude, Gemini, Perplexity, DeepSeek, Grok**) to **Clip Dump for macOS**.

## Design Principles (`v0.4.1`)
- **Zero detection / zero interference:** Pure isolated-world DOM extraction—no `MAIN`-world scripts, no `fetch` interception, no synthetic Copy/menu clicks, and no `1.2s` background clipboard polling.
- **Fast auto-copy (`~350ms`):** Captures finished AI replies silently after streaming stops (`1200ms` chat-switch cooldown avoids false copies when changing threads).
- **Raw-Mode friendly:** Unwraps untagged `<pre>` replies containing `## @@` frames automatically (use Raw Mode on Google AI Studio when you need exact ` ```mermaid ` source).
- **Smart Clip Dump paste:** Classifies `# CLIP DUMP REPORT`, `# COMMAND STEPS`, errors, and legacy `# CONTEXT BUNDLE` outputs on tab focus or `⌥⇧V`—**never** auto-sends.

## Keyboard Shortcuts
- **`⌥⇧C` (`Alt+Shift+C`):** Manual copy (`Smart`: selection → latest · `Hover`: hovered turn · `Latest`).
- **`⌥⇧V` (`Alt+Shift+V`):** Manual paste into the active AI prompt box.
- **`⌥⇧A` (`Alt+Shift+A`):** Toggle Auto-Copy `On` / `Off`.

## Popup Controls
- **Copy Format:** `@@ Only` · `Clip Dump` · `@@docs` · `Raw MD`
- **Manual Copy Target:** `Smart` · `Hover` · `Latest`
- **Paste Filter:** `Dump Only` · `Bundles+Err` · `Any Text`
- **Insert / Scope:** `Append` / `Replace` · `Focused` / `Active`
- **Quick Buttons:** `Copy Now (⌥⇧C)` · `Paste Now (⌥⇧V)`

## Build
```sh
sh ai-clipboard-ext/scripts/build.sh
```

## Load
- **Chromium (Helium, Chrome, Edge, Brave, Arc):** `chrome://extensions` → **Developer mode** → **Load unpacked** → `ai-clipboard-ext/dist/chromium`.
- **Firefox:** `npx web-ext run --source-dir ai-clipboard-ext/dist/firefox` (or temporary load in `about:debugging`).
````
