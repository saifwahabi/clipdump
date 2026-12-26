(() => {
  if (globalThis.__aiClipPasteVersion === 5) return;
  if (typeof globalThis.__aiClipPasteCleanup === "function") {
    try {
      globalThis.__aiClipPasteCleanup();
    } catch {
      // ignore cleanup errors from invalidated context
    }
  }
  globalThis.__aiClipPasteVersion = 5;
  let disposed = false;

  const api = globalThis.browser ?? globalThis.chrome;
  const { DEFAULTS, normalizePrefs, hashText } = globalThis.AIClipProtocol;
  const { getActiveAdapter } = globalThis.AIClipAdapters;

  function isExtensionAlive() {
    try {
      return !disposed && Boolean(api?.runtime?.id);
    } catch {
      return false;
    }
  }

  let prefs = normalizePrefs(DEFAULTS);
  let lastAutoPastedHash = "";

  function setNativeTextareaValue(el, nextValue) {
    const proto = el.tagName === "INPUT" ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, "value")?.set;
    if (setter) {
      setter.call(el, nextValue);
    } else {
      el.value = nextValue;
    }
  }

  function readPromptText(el) {
    if (!el) return "";
    return el.isContentEditable ? (el.textContent || "") : (el.value || "");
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
      payload = (needsGap ? "\n\n" : "") + text;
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
    const payload = (needsGap ? "\n\n" : "") + text;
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

  async function saveStatus(kind, text) {
    try {
      await api.storage.local.set({
        lastActionStatus: { kind, text, ts: Date.now() }
      });
    } catch {
      // ignore storage errors
    }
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

  async function pasteToPrompt({ text, replaceExisting }) {
    const adapter = getActiveAdapter();
    const promptEl = adapter.getPromptInput?.();
    if (!promptEl) {
      await saveStatus("err", "No prompt input found");
      return { ok: false, reason: "no-prompt-input", site: adapter.name };
    }

    const clipText = await resolveClipboardText(text);
    if (!clipText) {
      await saveStatus("err", "Clipboard is empty");
      return { ok: false, reason: "empty-clipboard", site: adapter.name };
    }

    const useReplace = typeof replaceExisting === "boolean"
      ? replaceExisting
      : prefs.pasteBehavior === "replace";
    const ok = promptEl.isContentEditable
      ? insertIntoContentEditable(promptEl, clipText, useReplace)
      : insertIntoTextarea(promptEl, clipText, useReplace);

    if (ok) {
      lastAutoPastedHash = hashText(clipText);
      await saveStatus("ok", `Pasted ${clipText.length} chars (${useReplace ? "replace" : "append"})`);
    }
    return { ok, length: clipText.length, site: adapter.name };
  }

  let pollTimer = null;
  let checkInFlight = false;

  async function checkClipboardForAutoPaste() {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (!prefs.autoPasteEnabled || checkInFlight) return;
    if (document.visibilityState !== "visible") return;
    if (prefs.pasteTarget === "focused-tab" && !document.hasFocus()) return;

    const adapter = getActiveAdapter();
    if (adapter.isStreaming?.()) return;
    const promptEl = adapter.getPromptInput?.();
    if (!promptEl) return;

    checkInFlight = true;
    try {
      const res = await api.runtime.sendMessage({
        type: "CHECK_AUTO_PASTE",
        hasFocus: document.hasFocus()
      });
      if (!isExtensionAlive() || !prefs.autoPasteEnabled) return;
      if (res?.ok && res.text) {
        const h = hashText(res.text);
        const existing = readPromptText(promptEl);
        if (h === lastAutoPastedHash || existing.includes(res.text.trim())) {
          return;
        }
        const useReplace = prefs.pasteBehavior === "replace";
        const ok = promptEl.isContentEditable
          ? insertIntoContentEditable(promptEl, res.text, useReplace)
          : insertIntoTextarea(promptEl, res.text, useReplace);
        if (ok) {
          lastAutoPastedHash = h;
          const kindLabel = {
            report: "Clip Dump report",
            error: "error report",
            bundle: "context bundle",
            read: "file/read output",
            "dump-other": "Clip Dump output",
            plain: "clipboard text"
          }[res.kind] || "output";
          await saveStatus("ok", `Auto-pasted ${kindLabel} (${useReplace ? "replace" : "append"})`);
        }
      }
    } catch {
      if (!isExtensionAlive()) globalThis.__aiClipPasteCleanup?.();
    } finally {
      checkInFlight = false;
    }
  }

  function startWatcher() {
    // Zero-noise: no 1.2s background polling loop!
    // Auto-paste runs strictly on tab focus / visibilitychange (when user switches back from Clip Dump) or manual ⌥⇧V.
  }

  function stopWatcher() {
    clearInterval(pollTimer);
    pollTimer = null;
  }

  function applyPrefs(nextRaw) {
    prefs = normalizePrefs(nextRaw);
    stopWatcher();
  }

  const onWindowFocus = () => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (prefs.autoPasteEnabled) setTimeout(checkClipboardForAutoPaste, 180);
  };

  const onVisibilityChange = () => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (prefs.autoPasteEnabled && document.visibilityState === "visible") {
      setTimeout(checkClipboardForAutoPaste, 180);
    }
  };

  globalThis.__aiClipPasteCleanup = () => {
    disposed = true;
    prefs = { ...prefs, autoPasteEnabled: false };
    stopWatcher();
    window.removeEventListener("focus", onWindowFocus);
    document.removeEventListener("visibilitychange", onVisibilityChange);
  };

  window.addEventListener("focus", onWindowFocus);
  document.addEventListener("visibilitychange", onVisibilityChange);

  api.storage.local
    .get(DEFAULTS)
    .then((res) => {
      if (isExtensionAlive()) applyPrefs(res);
    })
    .catch(() => applyPrefs({ ...DEFAULTS, autoPasteEnabled: false }));

  api.storage.onChanged.addListener((changes, area) => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipPasteCleanup?.();
      return;
    }
    if (area !== "local") return;
    const next = { ...prefs };
    for (const [k, v] of Object.entries(changes)) {
      if (k in next || k === "autoPasteClipDump" || k === "replaceOnPaste") {
        next[k] = v.newValue;
      }
    }
    applyPrefs(next);
  });

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!isExtensionAlive()) return false;
    if (msg?.type === "SYNC_SETTINGS" && msg.settings) {
      applyPrefs({ ...prefs, ...msg.settings });
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_AUTO_PASTE") {
      applyPrefs({ ...prefs, autoPasteEnabled: msg.enabled === true });
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "TRIGGER_PASTE_FROM_CLIPBOARD") {
      pasteToPrompt({
        text: msg.text,
        replaceExisting: typeof msg.replaceExisting === "boolean" ? msg.replaceExisting : undefined
      })
        .then((res) => sendResponse(res))
        .catch(() => sendResponse({ ok: false, reason: "paste-failed" }));
      return true;
    }
    return false;
  });
})();
