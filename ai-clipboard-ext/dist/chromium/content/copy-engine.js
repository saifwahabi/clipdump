(() => {
  if (globalThis.__aiClipEngineVersion === 12) return;
  if (typeof globalThis.__aiClipCleanup === "function") {
    try {
      globalThis.__aiClipCleanup();
    } catch {
      // ignore cleanup errors from invalidated context
    }
  }
  globalThis.__aiClipEngineVersion = 12;
  let disposed = false;

  const api = globalThis.browser ?? globalThis.chrome;
  function isExtensionAlive() {
    try {
      return !disposed && Boolean(api?.runtime?.id);
    } catch {
      return false;
    }
  }

  const {
    DEFAULTS,
    sanitizeForClipDump,
    hasClipDumpFrames,
    makeFence,
    normalizePrefs
  } = globalThis.AIClipProtocol;
  const { selectionToMarkdown } = globalThis.AIClipMarkdown;
  const { getActiveAdapter, findTurnContaining, extractTurnMarkdown, extractTurnWithMeta } = globalThis.AIClipAdapters;
  const { createAutoCopyDetector } = globalThis.AIClipDetector;

  let prefs = normalizePrefs(DEFAULTS);
  let lastPointerTarget = null;
  let lastFocusedTarget = null;

  function buildClipDumpDocsFrame(text, siteName) {
    const clean = sanitizeForClipDump(text);
    const date = new Date().toISOString().slice(0, 10);
    const siteSlug = String(siteName || "ai")
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-|-$/g, "") || "ai";
    const firstLine = (clean.split("\n").find((l) => l.trim()) || "note")
      .replace(/^#+\s*/, "")
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-|-$/g, "")
      .slice(0, 32) || "reply";
    const header = "## " + "@@docs: dump/" + date + "_" + siteSlug + "-" + firstLine + ".md";
    if (hasClipDumpFrames(clean)) {
      const fence = makeFence(clean, 4);
      return `${header}\n\n${fence}markdown\n${clean}\n${fence}`;
    }
    return `${header}\n\n${clean}`;
  }

  function formatOutput(rawMd, siteName, modeOverride) {
    const mode = modeOverride || prefs.copyFormat || DEFAULTS.copyFormat;
    if (mode === "markdown") return String(rawMd || "").replace(/\r\n?/g, "\n").trim();
    const cleaned = sanitizeForClipDump(rawMd);
    if (mode === "clipdump-docs") {
      return buildClipDumpDocsFrame(cleaned, siteName);
    }
    return cleaned;
  }

  const onPointerMove = (e) => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipCleanup?.();
      return;
    }
    lastPointerTarget = e.target;
  };
  const onFocusIn = (e) => {
    if (!isExtensionAlive()) {
      globalThis.__aiClipCleanup?.();
      return;
    }
    lastFocusedTarget = e.target;
  };
  const onScroll = () => {
    lastPointerTarget = null;
  };

  let hoverListenersAttached = false;
  function syncHoverListeners() {
    const want = prefs.copyTarget === "hover" && isExtensionAlive();
    if (want && !hoverListenersAttached) {
      document.addEventListener("pointermove", onPointerMove, { passive: true, capture: true });
      document.addEventListener("focusin", onFocusIn, { passive: true, capture: true });
      window.addEventListener("scroll", onScroll, { passive: true, capture: true });
      hoverListenersAttached = true;
    } else if (!want && hoverListenersAttached) {
      document.removeEventListener("pointermove", onPointerMove, true);
      document.removeEventListener("focusin", onFocusIn, true);
      window.removeEventListener("scroll", onScroll, true);
      lastPointerTarget = null;
      lastFocusedTarget = null;
      hoverListenersAttached = false;
    }
  }

  function resolveTargetMarkdown() {
    const adapter = getActiveAdapter();
    const targetMode = prefs.copyTarget || DEFAULTS.copyTarget;

    if (targetMode !== "last-only") {
      const selection = window.getSelection();
      if (selection && !selection.isCollapsed && selection.toString().trim()) {
        const selectedMd = selectionToMarkdown(selection);
        if (selectedMd) return { text: selectedMd, warnings: [], turn: null, source: "selection", site: adapter.name };
      }
    }

    if (targetMode === "hover") {
      const hoveredTurn =
        findTurnContaining(lastPointerTarget, adapter) ||
        findTurnContaining(lastFocusedTarget, adapter) ||
        findTurnContaining(document.activeElement, adapter);

      if (hoveredTurn) {
        const res = extractTurnWithMeta ? extractTurnWithMeta(hoveredTurn, adapter) : { text: extractTurnMarkdown(hoveredTurn, adapter), warnings: [] };
        if (res.text) return { text: res.text, warnings: res.warnings || [], turn: hoveredTurn, source: "hovered-turn", site: adapter.name };
      }
    }

    const turns = adapter.getTurns();
    if (turns.length > 0) {
      const lastTurn = turns[turns.length - 1];
      const res = extractTurnWithMeta ? extractTurnWithMeta(lastTurn, adapter) : { text: extractTurnMarkdown(lastTurn, adapter), warnings: [] };
      if (res.text) return { text: res.text, warnings: res.warnings || [], turn: lastTurn, source: "last-reply", site: adapter.name };
    }

    return { text: "", warnings: [], turn: null, source: "none", site: adapter.name };
  }

  async function saveStatus(patch) {
    try {
      await api.storage.local.set({
        lastActionStatus: { ...patch, ts: Date.now() }
      });
    } catch {
      // ignore storage errors
    }
  }

  async function saveLastMeta(text, source, site) {
    const meta = {
      text,
      source,
      site: site || getActiveAdapter().name,
      length: text.length,
      hasClipDumpFrames: hasClipDumpFrames(text),
      ts: Date.now()
    };
    try {
      await api.storage.local.set({ lastCopyMeta: meta });
    } catch {
      // ignore storage errors
    }
  }

  async function writeClipboard(text, source, site) {
    if (!text || !isExtensionAlive()) {
      if (!isExtensionAlive()) globalThis.__aiClipCleanup?.();
      return { ok: false, reason: "empty-or-disposed" };
    }
    if (source === "auto-finish" && !prefs.autoCopyEnabled) {
      return { ok: false, reason: "auto-copy-disabled" };
    }

    if (document.hasFocus() && navigator.clipboard?.writeText) {
      try {
        if (!isExtensionAlive() || (source === "auto-finish" && !prefs.autoCopyEnabled)) {
          return { ok: false, reason: "auto-copy-disabled" };
        }
        await navigator.clipboard.writeText(text);
        await saveLastMeta(text, source, site);
        await saveStatus({ kind: "ok", text: `Copied ${text.length} chars (${source})` });
        api.runtime.sendMessage({ type: "COPY_SUCCEEDED", text, length: text.length, source }).catch(() => {});
        return { ok: true, method: "navigator" };
      } catch {
        // Fall through to background / offscreen clipboard write
      }
    }

    if (source === "auto-finish" && (disposed || !prefs.autoCopyEnabled)) {
      return { ok: false, reason: "auto-copy-disabled" };
    }
    try {
      const res = await api.runtime.sendMessage({
        type: "COPY_TO_CLIPBOARD",
        text,
        source
      });
      if (res?.ok) {
        await saveLastMeta(text, source, site);
        await saveStatus({ kind: "ok", text: `Copied ${text.length} chars (${source})` });
        return { ok: true, method: "background" };
      }
      const reason = res?.reason || "clipboard-write-failed";
      await saveStatus({ kind: "err", text: `Copy failed: ${reason}` });
      return { ok: false, reason };
    } catch (err) {
      await saveStatus({ kind: "err", text: "Copy failed: background unavailable" });
      return { ok: false, reason: err?.message || "runtime-error" };
    }
  }

  function applyPrefs(nextRaw) {
    prefs = normalizePrefs(nextRaw);
    syncHoverListeners();
    detector.setEnabled(prefs.autoCopyEnabled);
  }

  const detector = createAutoCopyDetector({
    getAdapter: getActiveAdapter,
    extractTurn: extractTurnMarkdown,
    isAlive: isExtensionAlive,
    onFinishedReply: async (rawMd, siteName) => {
      if (!isExtensionAlive() || !prefs.autoCopyEnabled) {
        if (!isExtensionAlive()) globalThis.__aiClipCleanup?.();
        return;
      }
      let stored;
      try {
        stored = await api.storage.local.get(DEFAULTS);
      } catch {
        globalThis.__aiClipCleanup?.();
        return;
      }
      applyPrefs(stored);
      if (!prefs.autoCopyEnabled || !isExtensionAlive()) return;

      const mode = prefs.copyFormat;
      const cleaned = sanitizeForClipDump(rawMd);
      if (mode === "commands-only" && !hasClipDumpFrames(cleaned)) {
        await saveStatus({ kind: "", text: "Skipped auto-copy (no @@ frames)" });
        return;
      }

      const adapter = getActiveAdapter();
      const turns = adapter.getTurns();
      const lastTurn = turns.length > 0 ? turns[turns.length - 1] : null;
      const checkMeta = lastTurn && extractTurnWithMeta ? extractTurnWithMeta(lastTurn, adapter) : { warnings: [] };

      const formatted = formatOutput(rawMd, siteName, mode);
      await writeClipboard(formatted, "auto-finish", siteName);
      if (checkMeta.warnings && checkMeta.warnings.length > 0) {
        await saveStatus({ kind: "err", text: `Copied ⚠ ${checkMeta.warnings.join(", ")}` });
      }
    }
  });

  globalThis.__aiClipCleanup = () => {
    disposed = true;
    prefs = { ...prefs, autoCopyEnabled: false };
    detector.setEnabled(false);
    syncHoverListeners();
  };

  api.storage.local.get(DEFAULTS).then((res) => {
    if (disposed) return;
    applyPrefs(res);
  }).catch(() => {
    if (!disposed) applyPrefs({ ...DEFAULTS, autoCopyEnabled: false });
  });

  api.storage.onChanged.addListener((changes, area) => {
    if (disposed || area !== "local") return;
    const next = { ...prefs };
    for (const [k, v] of Object.entries(changes)) {
      if (k in next || k === "autoPasteClipDump" || k === "replaceOnPaste") {
        next[k] = v.newValue;
      }
    }
    applyPrefs(next);
  });

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (disposed) return false;
    if (msg?.type === "GET_TAB_STATUS") {
      const adapter = getActiveAdapter();
      sendResponse({
        ok: true,
        site: adapter.name,
        streaming: adapter.isStreaming(),
        turnCount: adapter.getTurns().length,
        hasPrompt: Boolean(adapter.getPromptInput?.())
      });
      return false;
    }

    if (msg?.type === "TRIGGER_MANUAL_COPY") {
      const adapter = getActiveAdapter();
      const mode = msg.modeOverride || prefs.copyFormat;
      const target = resolveTargetMarkdown();
      if (!target.text) {
        saveStatus({ kind: "err", text: "No AI reply found to copy" });
        sendResponse({ ok: false, reason: "no-reply-found" });
        return false;
      }
      detector.markCopied(target.text);
      const formatted = formatOutput(target.text, target.site || adapter.name, mode);
      writeClipboard(formatted, target.source, target.site || adapter.name)
        .then((res) => {
          if (res.ok && target.warnings && target.warnings.length > 0) {
            saveStatus({ kind: "err", text: `Copied ⚠ ${target.warnings.join(", ")}` });
          }
          sendResponse({ ok: res.ok, reason: res.reason, source: target.source, length: formatted.length, warnings: target.warnings || [] });
        })
        .catch((err) => sendResponse({ ok: false, reason: err?.message || "copy-error" }));
      return true;
    }

    if (msg?.type === "SYNC_SETTINGS" && msg.settings) {
      applyPrefs({ ...prefs, ...msg.settings });
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_AUTO_COPY") {
      applyPrefs({ ...prefs, autoCopyEnabled: msg.enabled === true });
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_COPY_FORMAT" && msg.copyFormat) {
      applyPrefs({ ...prefs, copyFormat: String(msg.copyFormat) });
      sendResponse({ ok: true });
      return false;
    }
    return false;
  });
})();
