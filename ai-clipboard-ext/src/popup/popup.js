const api = globalThis.browser ?? globalThis.chrome;
const { DEFAULTS, normalizePrefs } = globalThis.AIClipProtocol;

const MODE_HINTS = {
  "commands-only": "Only auto-copies replies with root-level ## @@ frames (ignores fenced examples).",
  "clipdump": "Copies all replies with fence-safe Clip Dump normalization.",
  "clipdump-docs": "Wraps replies in @@docs (fences embedded @@ commands safely).",
  "markdown": "Copies plain Markdown without Clip Dump sanitization."
};

const PASTE_HINTS = {
  "dump-only": "Auto-pastes verified Clip Dump reports, reads, and errors.",
  "bundles-and-errors": "Only auto-pastes multi-action # CLIP DUMP REPORT and error reports.",
  "all-text": "Auto-pastes any newly copied clipboard text."
};

const btnAutoCopy = document.getElementById("btn-auto-copy");
const btnAutoPaste = document.getElementById("btn-auto-paste");
const btnCopyNow = document.getElementById("btn-copy-now");
const btnPasteNow = document.getElementById("btn-paste-now");
const btnShortcuts = document.getElementById("btn-shortcuts");
const modeButtons = Array.from(document.querySelectorAll("[data-mode]"));
const copyTargetButtons = Array.from(document.querySelectorAll("[data-copy-target]"));
const pasteModeButtons = Array.from(document.querySelectorAll("[data-paste-mode]"));
const pasteBehaviorButtons = Array.from(document.querySelectorAll("[data-paste-behavior]"));
const pasteTargetButtons = Array.from(document.querySelectorAll("[data-paste-target]"));
const modeHint = document.getElementById("mode-hint");
const pasteHint = document.getElementById("paste-hint");
const sitePill = document.getElementById("site-pill");
const siteLabel = document.getElementById("site-label");
const statusToast = document.getElementById("status-toast");

let currentPrefs = normalizePrefs(DEFAULTS);

function setToast(text, kind = "") {
  statusToast.textContent = text;
  statusToast.className = kind ? ("status-toast " + kind) : "status-toast";
}

function renderSnapButton(btn, enabled) {
  const on = Boolean(enabled);
  btn.setAttribute("aria-pressed", on ? "true" : "false");
  const label = btn.querySelector(".snap-label");
  if (label) label.textContent = on ? "On" : "Off";
}

function renderPrefs(prefs) {
  currentPrefs = normalizePrefs(prefs);
  renderSnapButton(btnAutoCopy, currentPrefs.autoCopyEnabled);
  renderSnapButton(btnAutoPaste, currentPrefs.autoPasteEnabled);

  modeButtons.forEach((b) => b.classList.toggle("active", b.dataset.mode === currentPrefs.copyFormat));
  copyTargetButtons.forEach((b) => b.classList.toggle("active", b.dataset.copyTarget === currentPrefs.copyTarget));
  pasteModeButtons.forEach((b) => b.classList.toggle("active", b.dataset.pasteMode === currentPrefs.pasteMode));
  pasteBehaviorButtons.forEach((b) => b.classList.toggle("active", b.dataset.pasteBehavior === currentPrefs.pasteBehavior));
  pasteTargetButtons.forEach((b) => b.classList.toggle("active", b.dataset.pasteTarget === currentPrefs.pasteTarget));

  modeHint.textContent = MODE_HINTS[currentPrefs.copyFormat] || MODE_HINTS["commands-only"];
  pasteHint.textContent = PASTE_HINTS[currentPrefs.pasteMode] || PASTE_HINTS["dump-only"];
}

async function patchPrefs(patch, toastMsg) {
  renderPrefs({ ...currentPrefs, ...patch });
  const res = await api.runtime.sendMessage({ type: "SET_PREFS", patch });
  if (res?.ok && res.prefs) renderPrefs(res.prefs);
  if (toastMsg) setToast(toastMsg, "ok");
}

async function refreshTabStatus() {
  try {
    const res = await api.runtime.sendMessage({ type: "GET_ACTIVE_TAB_STATUS" });
    if (!res?.ok) {
      sitePill.className = "pill pill-muted";
      siteLabel.textContent = res?.reason === "restricted" ? "Browser page" : "No AI tab";
      return;
    }
    if (res.streaming) {
      sitePill.className = "pill pill-streaming";
      siteLabel.textContent = res.site + " • Streaming";
    } else if (res.turnCount > 0) {
      sitePill.className = "pill pill-ready";
      siteLabel.textContent = res.site + " • " + res.turnCount + " replies";
    } else if (res.hasPrompt) {
      sitePill.className = "pill pill-ready";
      siteLabel.textContent = res.site + " • Ready";
    } else {
      sitePill.className = "pill pill-muted";
      siteLabel.textContent = res.site + " • Waiting";
    }
  } catch {
    sitePill.className = "pill pill-muted";
    siteLabel.textContent = "Ready";
  }
}

async function init() {
  const stored = await api.storage.local.get(null);
  renderPrefs(stored);
  if (stored?.lastActionStatus?.text) {
    setToast(stored.lastActionStatus.text, stored.lastActionStatus.kind || "");
  }
  refreshTabStatus();
}

btnAutoCopy.addEventListener("click", () => {
  const enabled = !currentPrefs.autoCopyEnabled;
  patchPrefs({ autoCopyEnabled: enabled }, enabled ? "Auto-Copy On" : "Auto-Copy Off");
});

btnAutoPaste.addEventListener("click", () => {
  const enabled = !currentPrefs.autoPasteEnabled;
  patchPrefs({ autoPasteEnabled: enabled }, enabled ? "Auto-Paste On" : "Auto-Paste Off");
});

modeButtons.forEach((btn) => {
  btn.addEventListener("click", () => patchPrefs({ copyFormat: btn.dataset.mode }, `Copy: ${btn.textContent}`));
});

copyTargetButtons.forEach((btn) => {
  btn.addEventListener("click", () => patchPrefs({ copyTarget: btn.dataset.copyTarget }, `Target: ${btn.textContent}`));
});

pasteModeButtons.forEach((btn) => {
  btn.addEventListener("click", () => patchPrefs({ pasteMode: btn.dataset.pasteMode }, `Paste: ${btn.textContent}`));
});

pasteBehaviorButtons.forEach((btn) => {
  btn.addEventListener("click", () => patchPrefs({ pasteBehavior: btn.dataset.pasteBehavior }, `Insert: ${btn.textContent}`));
});

pasteTargetButtons.forEach((btn) => {
  btn.addEventListener("click", () => patchPrefs({ pasteTarget: btn.dataset.pasteTarget }, `Scope: ${btn.textContent}`));
});

btnCopyNow.addEventListener("click", async () => {
  setToast("Copying…", "");
  const res = await api.runtime.sendMessage({ type: "POPUP_TRIGGER_COPY" });
  if (res?.ok) {
    setToast(`Copied ${res.length} chars (${res.source})`, "ok");
  } else {
    setToast(`Copy failed: ${res?.reason || "unknown"}`, "err");
  }
});

btnPasteNow.addEventListener("click", async () => {
  setToast("Pasting…", "");
  const res = await api.runtime.sendMessage({ type: "POPUP_TRIGGER_PASTE" });
  if (res?.ok) {
    setToast(`Pasted ${res.length} chars`, "ok");
  } else {
    setToast(`Paste failed: ${res?.reason || "unknown"}`, "err");
  }
});

btnShortcuts.addEventListener("click", () => {
  const isFirefox = navigator.userAgent.includes("Firefox");
  const url = isFirefox ? "about:addons" : "chrome://extensions/shortcuts";
  api.tabs.create({ url });
});

api.storage.onChanged.addListener((changes, area) => {
  if (area !== "local") return;
  const next = { ...currentPrefs };
  let prefsChanged = false;
  for (const [k, v] of Object.entries(changes)) {
    if (k === "lastActionStatus" && v.newValue?.text) {
      setToast(v.newValue.text, v.newValue.kind || "");
    } else if (k in next || k === "autoPasteClipDump" || k === "replaceOnPaste") {
      next[k] = v.newValue;
      prefsChanged = true;
    }
  }
  if (prefsChanged) renderPrefs(next);
});

init();
