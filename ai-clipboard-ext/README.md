````markdown
# AI Clipboard Bridge — System 1 (Flexible Copy Engine)

Zero-dependency cross-browser MV3 extension that puts the AI's Markdown output onto your clipboard without opening any settings page.

## Controls (No Settings Menu Needed)

- **`Alt + Shift + C`** (`Option + Shift + C` on macOS): Copies in priority order:
  1. Your highlighted text selection (converted to Markdown)
  2. The AI reply you are currently hovering over or focused inside ("the thing you're on")
  3. Fallback: the latest AI reply in the chat
- **Click Toolbar Icon** or **`Alt + Shift + A`**: Toggles **Auto-Copy on AI Render Finish** (`ON` green badge / `OFF` grey badge).
- Badge flashes **`✓`** when copied (and works even if the AI tab finishes while you are in another tab/app on Chromium & Firefox).

## Build

```sh
sh ai-clipboard-ext/scripts/build.sh
```

## Run

- **Chrome / Edge / Brave / Arc:** Open `chrome://extensions` → enable **Developer mode** → **Load unpacked** → select `ai-clipboard-ext/dist/chromium`.
- **Firefox (1-command CLI):**
  ```sh
  npx web-ext run --source-dir ai-clipboard-ext/dist/firefox
  ```
  *(Or load `ai-clipboard-ext/dist/firefox/manifest.json` temporarily in `about:debugging`.)*
- **Safari (macOS):**
  ```sh
  xcrun safari-web-extension-packager ai-clipboard-ext/dist/firefox --project-location ai-clipboard-ext/dist/safari
  ```
````
