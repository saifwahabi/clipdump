(() => {
  if (globalThis.__aiClipPasteVersion === 3) return;
  if (typeof globalThis.__aiClipPasteCleanup === "function") {
    try {
      globalThis.__aiClipPasteCleanup();
    } catch {
      // ignore cleanup errors from invalidated context
    }
  }
  globalThis.__aiClipPasteVersion = 3;
  let disposed = false;

  const api = globalThis.browser ?? globalThis.chrome;
  const { getActiveAdapter } = globalThis.AIClipAdapters;

  function isExtensionAlive() {
    try {
      return !disposed && Boolean(api?.runtime?.id);
    } catch {
      return false;
    }
  }

  function setNativeTextareaValue(el, nextValue) {
    const proto = el.tagName === "INPUT" ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, "value")?.set;
    if (setter) {
      setter.call(el, nextValue);
    } else {
      el.value = nextValue;
    }
  }

  function insertIntoTextarea(el, text, replaceExisting) {
    el.focus();
    const cur = el.value || "";
    let payload = text;
    if (replaceExisting || !cur.trim()) {
      setNativeTextareaValue(el, text);
      el.setSelectionRange(text.length, text.length);
    } else {
      const start = typeof el.selectionStart === "number" ? el.selectionStart : cur.length;
      const end = typeof el.selectionEnd === "number" ? el.selectionEnd : cur.length;
      const before = cur.slice(0, start);
      const needsGap = before.length > 0 && !/\s$/.test(before) && !/^\s/.test(text);
      payload = (needsGap ? "\n" : "") + text;
      const next = before + payload + cur.slice(end);
      setNativeTextareaValue(el, next);
      const caret = before.length + payload.length;
      el.setSelectionRange(caret, caret);
    }
    el.dispatchEvent(new InputEvent("input", { bubbles: true, data: payload, inputType: "insertText" }));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    return true;
  }

  function insertIntoContentEditable(el, text, replaceExisting) {
    el.focus();
    const sel = window.getSelection();
    const range = document.createRange();

    if (replaceExisting) {
      range.selectNodeContents(el);
      sel.removeAllRanges();
      sel.addRange(range);
    } else if (!sel || sel.rangeCount === 0 || !el.contains(sel.anchorNode)) {
      range.selectNodeContents(el);
      range.collapse(false);
      sel.removeAllRanges();
      sel.addRange(range);
    }

    const existing = el.textContent || "";
    const needsGap = !replaceExisting && existing.trim().length > 0 && !/\s$/.test(existing) && !/^\s/.test(text);
    const payload = (needsGap ? "\n" : "") + text;
    const beforeLen = existing.length;

    let ok = false;
    try {
      ok = document.execCommand("insertText", false, payload);
    } catch {
      ok = false;
    }

    const afterLen = (el.textContent || "").length;
    if (!ok || (afterLen === beforeLen && payload.length > 0)) {
      try {
        const dt = new DataTransfer();
        dt.setData("text/plain", payload);
        const pasteEvt = new ClipboardEvent("paste", {
          bubbles: true,
          cancelable: true,
          clipboardData: dt
        });
        el.dispatchEvent(pasteEvt);
      } catch {
        // Ignore if ClipboardEvent constructor is restricted
      }
    }

    if ((el.textContent || "").length === beforeLen && payload.length > 0) {
      if (replaceExisting) el.textContent = "";
      const node = document.createTextNode(payload);
      const curRange = sel && sel.rangeCount > 0 && el.contains(sel.anchorNode) ? sel.getRangeAt(0) : null;
      if (curRange) {
        curRange.deleteContents();
        curRange.insertNode(node);
        curRange.setStartAfter(node);
        curRange.collapse(true);
        sel.removeAllRanges();
        sel.addRange(curRange);
      } else {
        el.appendChild(node);
      }
      el.dispatchEvent(new InputEvent("input", { bubbles: true, data: payload, inputType: "insertFromPaste" }));
    }

    return true;
  }

  async function resolveClipboardText(explicitText) {
    if (typeof explicitText === "string" && explicitText.length > 0) {
      return explicitText;
    }
    if (document.hasFocus() && navigator.clipboard?.readText) {
      try {
        const txt = await navigator.clipboard.readText();
        if (txt) return txt;
      } catch {
        // Fall back to background / offscreen paste reader
      }
    }
    try {
      const res = await api.runtime.sendMessage({ type: "READ_CLIPBOARD" });
      return res?.ok ? String(res.text || "") : "";
    } catch {
      return "";
    }
  }

  async function pasteToPrompt({ text, replaceExisting = false }) {
    const adapter = getActiveAdapter();
    const promptEl = adapter.getPromptInput?.();
    if (!promptEl) {
      return { ok: false, reason: "no-prompt-input", site: adapter.name };
    }

    const clipText = await resolveClipboardText(text);
    if (!clipText) {
      return { ok: false, reason: "empty-clipboard", site: adapter.name };
    }

    const ok = promptEl.isContentEditable
      ? insertIntoContentEditable(promptEl, clipText, replaceExisting)
      : insertIntoTextarea(promptEl, clipText, replaceExisting);

    return { ok, length: clipText.length, site: adapter.name };
  }

  let autoPasteEnabled = false;
  let pollTimer = null;
  let checkInFlight = false;

  async function checkClipboardForAutoPaste() {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (!autoPasteEnabled || checkInFlight) return;
    if (document.visibilityState !== "visible") return;

    const adapter = getActiveAdapter();
    if (adapter.isStreaming?.()) return;
    const promptEl = adapter.getPromptInput?.();
    if (!promptEl) return;

    checkInFlight = true;
    try {
      const res = await api.runtime.sendMessage({ type: "CHECK_AUTO_PASTE" });
      if (!isExtensionAlive() || !autoPasteEnabled) return;
      if (res?.ok && res.text) {
        const isEditable = promptEl.isContentEditable;
        if (isEditable) {
          insertIntoContentEditable(promptEl, res.text, false);
        } else {
          insertIntoTextarea(promptEl, res.text, false);
        }
      }
    } catch {
      if (!isExtensionAlive()) globalThis.__aiClipPasteCleanup?.();
    } finally {
      checkInFlight = false;
    }
  }

  function startWatcher() {
    if (pollTimer || !isExtensionAlive()) return;
    pollTimer = setInterval(checkClipboardForAutoPaste, 1200);
  }

  function stopWatcher() {
    clearInterval(pollTimer);
    pollTimer = null;
  }

  function setAutoPaste(next) {
    autoPasteEnabled = next === true && isExtensionAlive();
    if (autoPasteEnabled) {
      startWatcher();
    } else {
      stopWatcher();
    }
  }

  const onWindowFocus = () => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (autoPasteEnabled) setTimeout(checkClipboardForAutoPaste, 180);
  };

  const onVisibilityChange = () => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (autoPasteEnabled && document.visibilityState === "visible") {
      setTimeout(checkClipboardForAutoPaste, 180);
    }
  };

  globalThis.__aiClipPasteCleanup = () => {
    disposed = true;
    autoPasteEnabled = false;
    stopWatcher();
    window.removeEventListener("focus", onWindowFocus);
    document.removeEventListener("visibilitychange", onVisibilityChange);
  };

  window.addEventListener("focus", onWindowFocus);
  document.addEventListener("visibilitychange", onVisibilityChange);

  api.storage.local
    .get({ autoPasteClipDump: true })
    .then((res) => {
      if (isExtensionAlive()) setAutoPaste(res.autoPasteClipDump === true);
    })
    .catch(() => setAutoPaste(false));

  api.storage.onChanged.addListener((changes, area) => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (area === "local" && changes.autoPasteClipDump) {
      setAutoPaste(changes.autoPasteClipDump.newValue === true);
    }
  });

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!isExtensionAlive()) return false;
    if (msg?.type === "SYNC_SETTINGS" && msg.settings) {
      if (typeof msg.settings.autoPasteClipDump === "boolean") {
        setAutoPaste(msg.settings.autoPasteClipDump === true);
      }
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_AUTO_PASTE") {
      setAutoPaste(msg.enabled === true);
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "TRIGGER_PASTE_FROM_CLIPBOARD") {
      api.storage.local
        .get({ replaceOnPaste: false })
        .then((prefs) =>
          pasteToPrompt({
            text: msg.text,
            replaceExisting: typeof msg.replaceExisting === "boolean" ? msg.replaceExisting : Boolean(prefs.replaceOnPaste)
          })
        )
        .then((res) => sendResponse(res))
        .catch(() => sendResponse({ ok: false, reason: "paste-failed" }));
      return true;
    }
    return false;
  });
})();
