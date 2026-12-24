```
if (!globalThis.AIClipProtocol && typeof importScripts === "function") {
  importScripts("../core/protocol.js");
}

const api = globalThis.browser ?? globalThis.chrome;
const {
  DEFAULTS,
  hashText,
  hasClipDumpFrames,
  shouldAutoPaste,
  normalizePrefs
} = globalThis.AIClipProtocol;

let badgeFlashTimer = null;
let lastClipHash = "";

async function loadPrefs() {
  const raw = await api.storage.local.get(DEFAULTS);
  return normalizePrefs(raw);
}

async function seedClipboardHash() {
  try {
    const res = await readClipboardFromBackground();
    if (res?.ok && res.text) {
      lastClipHash = hashText(res.text);
    }
  } catch {
    // ignore startup read failure
  }
}

async function renderBadge() {
  clearTimeout(badgeFlashTimer);
  try {
    const prefs = await loadPrefs();
    if (!prefs.autoCopyEnabled) {
      await api.action.setBadgeText({ text: "OFF" });
      await api.action.setBadgeBackgroundColor({ color: "#6b7280" });
    } else if (prefs.copyFormat === "commands-only") {
      await api.action.setBadgeText({ text: "@@" });
      await api.action.setBadgeBackgroundColor({ color: "#2563eb" });
    } else {
      await api.action.setBadgeText({ text: "" });
    }
  } catch {
    await api.action.setBadgeText({ text: "" }).catch(() => {});
  }
}

async function flashBadge(text, color) {
  clearTimeout(badgeFlashTimer);
  await api.action.setBadgeText({ text });
  await api.action.setBadgeBackgroundColor({ color });
  badgeFlashTimer = setTimeout(() => {
    renderBadge();
  }, 1500);
}

async function broadcastAllSettings() {
  try {
    const settings = await loadPrefs();
    const tabs = await api.tabs.query({});
    for (const tab of tabs) {
      if (tab?.id) {
        api.tabs.sendMessage(tab.id, { type: "SYNC_SETTINGS", settings }).catch(() => {});
      }
    }
  } catch {
    // ignore broadcast failures
  }
}

async function updatePrefs(patch, options = {}) {
  const cur = await loadPrefs();
  const next = normalizePrefs({ ...cur, ...patch });
  if (options.seedOnPasteEnable && next.autoPasteEnabled && !cur.autoPasteEnabled) {
    await seedClipboardHash();
  }
  await api.storage.local.set(next);
  await broadcastAllSettings();
  await renderBadge();
  return next;
}

async function toggleAutoCopy() {
  const cur = await loadPrefs();
  await updatePrefs({ autoCopyEnabled: !cur.autoCopyEnabled });
}

async function ensureOffscreenDocument() {
  if (!api.offscreen) return false;
  const offscreenUrl = api.runtime.getURL("offscreen/offscreen.html");
  if (api.runtime.getContexts) {
    try {
      const existing = await api.runtime.getContexts({
        contextTypes: ["OFFSCREEN_DOCUMENT"],
        documentUrls: [offscreenUrl]
      });
      if (existing.length > 0) return true;
    } catch {
      // Fall through to create attempt
    }
  }
  try {
    await api.offscreen.createDocument({
      url: "offscreen/offscreen.html",
      reasons: ["CLIPBOARD"],
      justification: "Copy finished AI reply to clipboard when AI tab is not focused."
    });
    return true;
  } catch (err) {
    if (String(err?.message || err).toLowerCase().includes("single offscreen")) {
      return true;
    }
    return false;
  }
}

async function writeClipboardFromBackground(text) {
  if (api.offscreen) {
    const ready = await ensureOffscreenDocument();
    if (!ready) return { ok: false, reason: "offscreen-unavailable" };
    try {
      const res = await api.runtime.sendMessage({ type: "OFFSCREEN_COPY", text });
      return { ok: Boolean(res?.ok), reason: res?.ok ? "" : "offscreen-copy-failed" };
    } catch (err) {
      return { ok: false, reason: err?.message || "offscreen-error" };
    }
  }
  if (navigator.clipboard?.writeText) {
    try {
      await navigator.clipboard.writeText(text);
      return { ok: true, reason: "" };
    } catch {
      return { ok: false, reason: "clipboard-permission-denied" };
    }
  }
  return { ok: false, reason: "no-clipboard-api" };
}

async function readClipboardFromBackground() {
  if (api.offscreen) {
    const ready = await ensureOffscreenDocument();
    if (!ready) return { ok: false, text: "" };
    try {
      const res = await api.runtime.sendMessage({ type: "OFFSCREEN_PASTE" });
      return res?.ok ? { ok: true, text: String(res.text || "") } : { ok: false, text: "" };
    } catch {
      return { ok: false, text: "" };
    }
  }
  if (navigator.clipboard?.readText) {
    try {
      const text = await navigator.clipboard.readText();
      return { ok: true, text: String(text || "") };
    } catch {
      return { ok: false, text: "" };
    }
  }
  return { ok: false, text: "" };
}

async function ensureContentScripts(tabId) {
  if (!api.scripting) return false;
  try {
    await api.scripting.executeScript({
      target: { tabId },
      files: [
        "core/protocol.js",
        "core/markdown.js",
        "core/adapters.js",
        "core/detector.js",
        "content/copy-engine.js",
        "content/paste-engine.js"
      ]
    });
    return true;
  } catch {
    return false;
  }
}

async function sendToActiveTab(payload) {
  const [tab] = await api.tabs.query({ active: true, currentWindow: true });
  if (!tab?.id) return { ok: false, reason: "no-tab" };

  try {
    return await api.tabs.sendMessage(tab.id, payload);
  } catch {
    const injected = await ensureContentScripts(tab.id);
    if (!injected) return { ok: false, reason: "restricted" };
    try {
      return await api.tabs.sendMessage(tab.id, payload);
    } catch {
      return { ok: false, reason: "restricted" };
    }
  }
}

async function triggerCopyOnActiveTab(modeOverride) {
  const res = await sendToActiveTab({
    type: "TRIGGER_MANUAL_COPY",
    modeOverride: modeOverride || null
  });
  if (res?.ok) {
    await flashBadge("✓", "#2563eb");
    return res;
  }
  await flashBadge("!", "#dc2626");
  return res || { ok: false, reason: "copy-failed" };
}

async function triggerPasteOnActiveTab(explicitText) {
  let clipText = typeof explicitText === "string" ? explicitText : "";
  if (!clipText) {
    const readRes = await readClipboardFromBackground();
    if (readRes.ok && readRes.text) {
      clipText = readRes.text;
    }
  }
  const res = await sendToActiveTab({
    type: "TRIGGER_PASTE_FROM_CLIPBOARD",
    text: clipText || undefined
  });
  if (res?.ok) {
    if (clipText) lastClipHash = hashText(clipText);
    await flashBadge("⏎", "#10b981");
    return res;
  }
  await flashBadge("!", "#dc2626");
  return res || { ok: false, reason: "paste-failed" };
}

const AI_TAB_PATTERNS = [
  "https://chatgpt.com/*",
  "https://chat.openai.com/*",
  "https://claude.ai/*",
  "https://gemini.google.com/*",
  "https://aistudio.google.com/*",
  "https://www.perplexity.ai/*",
  "https://perplexity.ai/*",
  "https://chat.deepseek.com/*",
  "https://grok.com/*",
  "https://x.com/*"
];

api.runtime.onInstalled.addListener(async () => {
  const cur = await api.storage.local.get(null);
  const normalized = normalizePrefs(cur);
  await api.storage.local.set(normalized);
  await seedClipboardHash();
  await renderBadge();
  try {
    const tabs = await api.tabs.query({ url: AI_TAB_PATTERNS });
    for (const tab of tabs) {
      if (tab?.id) await ensureContentScripts(tab.id);
    }
  } catch {
    // ignore tab injection errors on reload
  }
});

api.runtime.onStartup.addListener(async () => {
  await seedClipboardHash();
  await renderBadge();
});

api.commands.onCommand.addListener((command) => {
  if (command === "copy-reply") {
    triggerCopyOnActiveTab();
  } else if (command === "paste-prompt") {
    triggerPasteOnActiveTab();
  } else if (command === "toggle-auto-copy") {
    toggleAutoCopy();
  }
});

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (msg?.type === "SET_PREFS" && msg.patch) {
    updatePrefs(msg.patch, { seedOnPasteEnable: true })
      .then((next) => sendResponse({ ok: true, prefs: next }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "SET_AUTO_COPY_STATE") {
    updatePrefs({ autoCopyEnabled: msg.enabled === true })
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "SET_AUTO_PASTE_STATE") {
    updatePrefs({ autoPasteEnabled: msg.enabled === true }, { seedOnPasteEnable: true })
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "SET_COPY_FORMAT_STATE") {
    updatePrefs({ copyFormat: String(msg.copyFormat || DEFAULTS.copyFormat) })
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "CHECK_AUTO_PASTE") {
    (async () => {
      if (!sender?.tab?.active) return { ok: false, reason: "inactive-tab" };
      const prefs = await loadPrefs();
      if (!prefs.autoPasteEnabled) return { ok: false, reason: "disabled" };

      if (prefs.pasteTarget === "focused-tab") {
        let winFocused = msg.hasFocus === true;
        if (!winFocused && api.windows?.get && sender.tab.windowId) {
          try {
            const win = await api.windows.get(sender.tab.windowId);
            winFocused = Boolean(win?.focused);
          } catch {
            winFocused = false;
          }
        }
        if (!winFocused) return { ok: false, reason: "unfocused-tab" };
      }

      const clip = await readClipboardFromBackground();
      if (!clip.ok || !clip.text) return { ok: false };

      const h = hashText(clip.text);
      if (h === lastClipHash) return { ok: false };

      const verdict = shouldAutoPaste(clip.text, prefs.pasteMode);
      if (!verdict.ok) return { ok: false, reason: `filtered:${verdict.kind}` };

      lastClipHash = h;
      await flashBadge("⏎", "#8b5cf6");
      return { ok: true, text: clip.text, kind: verdict.kind };
    })()
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "GET_ACTIVE_TAB_STATUS") {
    sendToActiveTab({ type: "GET_TAB_STATUS" })
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false, reason: "restricted" }));
    return true;
  }

  if (msg?.type === "POPUP_TRIGGER_COPY") {
    triggerCopyOnActiveTab(msg.modeOverride)
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "POPUP_TRIGGER_PASTE") {
    triggerPasteOnActiveTab(msg.text)
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "READ_CLIPBOARD") {
    readClipboardFromBackground()
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false, text: "" }));
    return true;
  }

  if (msg?.type === "COPY_TO_CLIPBOARD") {
    const text = msg.text || "";
    (async () => {
      if (msg.source === "auto-finish") {
        const prefs = await loadPrefs();
        if (!prefs.autoCopyEnabled) return { ok: false, reason: "auto-copy-disabled" };
        if (prefs.copyFormat === "commands-only" && !hasClipDumpFrames(text)) {
          return { ok: false, reason: "no-commands" };
        }
      }
      const res = await writeClipboardFromBackground(text);
      if (res.ok && text) {
        lastClipHash = hashText(text);
        await flashBadge("✓", "#2563eb");
      }
      return res;
    })()
      .then((res) => sendResponse(res))
      .catch(() => sendResponse({ ok: false, reason: "worker-error" }));
    return true;
  }

  if (msg?.type === "COPY_SUCCEEDED") {
    if (msg.text) lastClipHash = hashText(msg.text);
    flashBadge("✓", "#2563eb").finally(() => sendResponse({ ok: true }));
    return true;
  }

  return false;
});
```
