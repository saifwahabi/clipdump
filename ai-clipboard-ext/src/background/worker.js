const api = globalThis.browser ?? globalThis.chrome;
let badgeFlashTimer = null;
let lastClipHash = "";

function hashText(str) {
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return `${str.length}:${h >>> 0}`;
}

function hasClipDumpCommand(text) {
  return /(?:^|\n)\s*(?:#{1,6}\s*)?@@[a-z\u00C0-\u024F]/i.test(String(text || ""));
}

function isClipDumpResult(text) {
  const t = String(text || "").trimStart();
  if (!t) return false;
  if (
    /^# (CONTEXT BUNDLE|CLIPDUMP ACTION ERRORS|READ CONTEXT:|PROJECT FILE TREE:|PLANS TREE:|COMMAND OUTPUT|GREP|SEARCH|CALENDAR|REMINDERS|MAIL|CONTACTS|MESSAGES|TIMERS|SKILL|API|WEBSOCKET)/i.test(
      t
    )
  ) {
    return true;
  }
  const head = t.split("\n", 4).join("\n");
  return /^# [A-Z0-9 _-]{3,}\nSource:\s+\S+/m.test(head);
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

async function getAutoCopyState() {
  const res = await api.storage.local.get({ autoCopyEnabled: true });
  return Boolean(res.autoCopyEnabled);
}

async function renderBadge() {
  clearTimeout(badgeFlashTimer);
  await api.action.setBadgeText({ text: "" });
}

async function flashBadge(text, color) {
  clearTimeout(badgeFlashTimer);
  await api.action.setBadgeText({ text });
  await api.action.setBadgeBackgroundColor({ color });
  badgeFlashTimer = setTimeout(async () => {
    await renderBadge();
  }, 1500);
}

async function broadcastAllSettings() {
  try {
    const prefs = await api.storage.local.get({
      autoCopyEnabled: true,
      autoPasteClipDump: true,
      copyFormat: "clipdump"
    });
    const settings = {
      autoCopyEnabled: prefs.autoCopyEnabled === true,
      autoPasteClipDump: prefs.autoPasteClipDump === true,
      copyFormat: prefs.copyFormat || "clipdump"
    };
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

async function toggleAutoCopy() {
  const next = !(await getAutoCopyState());
  await api.storage.local.set({ autoCopyEnabled: next });
  await broadcastAllSettings();
  await renderBadge();
}

async function ensureOffscreenDocument() {
  if (!api.offscreen) return false;
  const offscreenUrl = api.runtime.getURL("offscreen/offscreen.html");
  if (api.runtime.getContexts) {
    const existing = await api.runtime.getContexts({
      contextTypes: ["OFFSCREEN_DOCUMENT"],
      documentUrls: [offscreenUrl]
    });
    if (existing.length > 0) return true;
  }
  try {
    await api.offscreen.createDocument({
      url: "offscreen/offscreen.html",
      reasons: ["CLIPBOARD"],
      justification: "Copy finished AI reply to clipboard when AI tab is not focused."
    });
    return true;
  } catch {
    return true;
  }
}

async function writeClipboardFromBackground(text) {
  if (api.offscreen) {
    await ensureOffscreenDocument();
    const res = await api.runtime.sendMessage({ type: "OFFSCREEN_COPY", text });
    return Boolean(res?.ok);
  }
  if (navigator.clipboard?.writeText) {
    await navigator.clipboard.writeText(text);
    return true;
  }
  return false;
}

async function readClipboardFromBackground() {
  if (api.offscreen) {
    await ensureOffscreenDocument();
    const res = await api.runtime.sendMessage({ type: "OFFSCREEN_PASTE" });
    return res?.ok ? { ok: true, text: String(res.text || "") } : { ok: false, text: "" };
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
  return res || { ok: false };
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
    await flashBadge("⏎", "#10b981");
    return res;
  }
  await flashBadge("!", "#dc2626");
  return res || { ok: false };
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
  const cur = await api.storage.local.get(["autoCopyEnabled", "autoPasteClipDump"]);
  const patch = {};
  if (typeof cur.autoCopyEnabled === "undefined") patch.autoCopyEnabled = true;
  if (typeof cur.autoPasteClipDump === "undefined") patch.autoPasteClipDump = true;
  if (Object.keys(patch).length > 0) {
    await api.storage.local.set(patch);
  }
  await seedClipboardHash();
  await renderBadge(await getAutoCopyState());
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
  await renderBadge(await getAutoCopyState());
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
  if (msg?.type === "SET_AUTO_COPY_STATE") {
    const enabled = msg.enabled === true;
    api.storage.local
      .set({ autoCopyEnabled: enabled })
      .then(() => broadcastAllSettings())
      .then(() => renderBadge())
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "SET_AUTO_PASTE_STATE") {
    const enabled = msg.enabled === true;
    (enabled ? seedClipboardHash() : Promise.resolve())
      .then(() => api.storage.local.set({ autoPasteClipDump: enabled }))
      .then(() => broadcastAllSettings())
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "SET_COPY_FORMAT_STATE") {
    const copyFormat = String(msg.copyFormat || "clipdump");
    api.storage.local
      .set({ copyFormat })
      .then(() => broadcastAllSettings())
      .then(() => sendResponse({ ok: true }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "CHECK_AUTO_PASTE") {
    (async () => {
      if (!sender?.tab?.active) return { ok: false, reason: "inactive-tab" };
      const prefs = await api.storage.local.get({ autoPasteClipDump: true });
      if (!prefs.autoPasteClipDump) return { ok: false, reason: "disabled" };

      const clip = await readClipboardFromBackground();
      if (!clip.ok || !clip.text) return { ok: false };

      const h = hashText(clip.text);
      if (h === lastClipHash) return { ok: false };
      if (!isClipDumpResult(clip.text)) return { ok: false };

      lastClipHash = h;
      await flashBadge("⏎", "#8b5cf6");
      return { ok: true, text: clip.text };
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
        const prefs = await api.storage.local.get({ autoCopyEnabled: false, copyFormat: "clipdump" });
        if (prefs.autoCopyEnabled !== true) {
          return false;
        }
        if (prefs.copyFormat === "commands-only" && !hasClipDumpCommand(text)) {
          return false;
        }
      }
      if (text) lastClipHash = hashText(text);
      const ok = await writeClipboardFromBackground(text);
      if (ok) await flashBadge("✓", "#2563eb");
      return ok;
    })()
      .then((ok) => sendResponse({ ok }))
      .catch(() => sendResponse({ ok: false }));
    return true;
  }

  if (msg?.type === "COPY_SUCCEEDED") {
    if (msg.text) lastClipHash = hashText(msg.text);
    flashBadge("✓", "#2563eb").finally(() => sendResponse({ ok: true }));
    return true;
  }

  return false;
});
