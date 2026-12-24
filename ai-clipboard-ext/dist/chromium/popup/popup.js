const api = globalThis.browser ?? globalThis.chrome;

const MODE_HINTS = {
"commands-only": "Only auto-copies replies that contain ## @@ commands.",
"clipdump": "Copies all replies, normalizing root-level @@ frames cleanly.",
"clipdump-docs": "Wraps every copied reply in a Clip Dump @@docs note frame.",
"markdown": "Copies plain Markdown without Clip Dump formatting."
};

const btnAutoCopy = document.getElementById("btn-auto-copy");
const btnAutoPaste = document.getElementById("btn-auto-paste");
const modeButtons = Array.from(document.querySelectorAll("[data-mode]"));
const modeHint = document.getElementById("mode-hint");
const sitePill = document.getElementById("site-pill");
const siteLabel = document.getElementById("site-label");
const btnShortcuts = document.getElementById("btn-shortcuts");
const statusToast = document.getElementById("status-toast");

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

function renderAutoCopy(enabled) {
  renderSnapButton(btnAutoCopy, enabled);
}

function renderAutoPaste(enabled) {
  renderSnapButton(btnAutoPaste, enabled);
}

function renderMode(mode) {
modeButtons.forEach((btn) => {
btn.classList.toggle("active", btn.dataset.mode === mode);
});
modeHint.textContent = MODE_HINTS[mode] || MODE_HINTS.clipdump;
}

async function refreshTabStatus() {
try {
const res = await api.runtime.sendMessage({ type: "GET_ACTIVE_TAB_STATUS" });
if (!res?.ok) {
sitePill.className = "pill pill-muted";
siteLabel.textContent = res?.reason === "restricted" ? "Browser page" : "No AI reply yet";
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
const stored = await api.storage.local.get({
autoCopyEnabled: true,
autoPasteClipDump: true,
copyFormat: "clipdump"
});
renderAutoCopy(stored.autoCopyEnabled);
renderAutoPaste(stored.autoPasteClipDump);
renderMode(stored.copyFormat || "clipdump");
refreshTabStatus();
}

btnAutoCopy.addEventListener("click", async () => {
  const enabled = btnAutoCopy.getAttribute("aria-pressed") !== "true";
  renderAutoCopy(enabled);
  await api.runtime.sendMessage({ type: "SET_AUTO_COPY_STATE", enabled });
  setToast(enabled ? "Auto-Copy armed (On)" : "Auto-Copy paused (Off)", enabled ? "ok" : "");
});

btnAutoPaste.addEventListener("click", async () => {
  const enabled = btnAutoPaste.getAttribute("aria-pressed") !== "true";
  renderAutoPaste(enabled);
  await api.runtime.sendMessage({ type: "SET_AUTO_PASTE_STATE", enabled });
  setToast(enabled ? "Auto-Paste Clip Dump On" : "Auto-Paste Clip Dump Off", enabled ? "ok" : "");
});

modeButtons.forEach((btn) => {
  btn.addEventListener("click", async () => {
    const mode = btn.dataset.mode;
    renderMode(mode);
    await api.runtime.sendMessage({ type: "SET_COPY_FORMAT_STATE", copyFormat: mode });
    setToast("Mode: " + btn.textContent, "ok");
  });
});

btnShortcuts.addEventListener("click", () => {
const isFirefox = navigator.userAgent.includes("Firefox");
const url = isFirefox ? "about:addons" : "chrome://extensions/shortcuts";
api.tabs.create({ url });
});

api.storage.onChanged.addListener((changes, area) => {
if (area !== "local") return;
if (changes.autoCopyEnabled) {
renderAutoCopy(changes.autoCopyEnabled.newValue);
}
if (changes.autoPasteClipDump) {
renderAutoPaste(changes.autoPasteClipDump.newValue);
}
if (changes.copyFormat) {
renderMode(changes.copyFormat.newValue || "clipdump");
}
});

init();
