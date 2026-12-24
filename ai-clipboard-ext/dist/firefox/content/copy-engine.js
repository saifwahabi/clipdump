(() => {
  if (globalThis.__aiClipEngineVersion === 5) return;
  if (typeof globalThis.__aiClipCleanup === "function") {
    try {
      globalThis.__aiClipCleanup();
    } catch {
      // ignore cleanup errors from invalidated context
    }
  }
  globalThis.__aiClipEngineVersion = 5;
  let disposed = false;
  let autoCopyAllowed = false;

  const apiRef = globalThis.browser ?? globalThis.chrome;
  function isExtensionAlive() {
    try {
      return !disposed && Boolean(apiRef?.runtime?.id);
    } catch {
      return false;
    }
  }

  const api = globalThis.browser ?? globalThis.chrome;
  const { toMarkdown, selectionToMarkdown } = globalThis.AIClipMarkdown;
  const { getActiveAdapter, findTurnContaining } = globalThis.AIClipAdapters;
  const { createAutoCopyDetector } = globalThis.AIClipDetector;

  let lastPointerTarget = null;
  let lastFocusedTarget = null;
  let currentCopyFormat = "clipdump";

  function sanitizeForClipDump(text) {
    return String(text || "")
      .replace(/[\u200B-\u200D\uFEFF]/g, "")
      .replace(/\r\n?/g, "\n")
      .replace(/\u00A0/g, " ")
      .replace(/[ \t]+\n/g, "\n")
      .trim();
  }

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
    return `${header}\n\n${clean}`;
  }

  function hasClipDumpFrames(text) {
    return /(?:^|\n)\s*(?:#{1,6}\s*)?@@[a-z\u00C0-\u024F]/i.test(text || "");
  }

  function formatOutput(rawMd, siteName, modeOverride) {
    const mode = modeOverride || currentCopyFormat || "clipdump";
    if (mode === "markdown") return rawMd;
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

  document.addEventListener("pointermove", onPointerMove, { passive: true, capture: true });
  document.addEventListener("focusin", onFocusIn, { passive: true, capture: true });

  function resolveTargetMarkdown() {
    const adapter = getActiveAdapter();

    // 1. Exact user highlight / text selection
    const selection = window.getSelection();
    if (selection && !selection.isCollapsed && selection.toString().trim()) {
      const selectedMd = selectionToMarkdown(selection);
      if (selectedMd) return { text: selectedMd, source: "selection", site: adapter.name };
    }

    // 2. "The thing you're on": hovered or focused assistant reply turn
    const hoveredTurn =
      findTurnContaining(lastPointerTarget, adapter) ||
      findTurnContaining(lastFocusedTarget, adapter) ||
      findTurnContaining(document.activeElement, adapter);

    if (hoveredTurn) {
      const md = toMarkdown(adapter.getContentElement(hoveredTurn));
      if (md) return { text: md, source: "hovered-turn", site: adapter.name };
    }

    // 3. Fallback: latest assistant reply
    const turns = adapter.getTurns();
    if (turns.length > 0) {
      const lastTurn = turns[turns.length - 1];
      const md = toMarkdown(adapter.getContentElement(lastTurn));
      if (md) return { text: md, source: "last-reply", site: adapter.name };
    }

    return { text: "", source: "none", site: adapter.name };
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
      return false;
    }
    if (source === "auto-finish" && !autoCopyAllowed) {
      return false;
    }

    if (document.hasFocus() && navigator.clipboard?.writeText) {
      try {
        if (!isExtensionAlive() || (source === "auto-finish" && !autoCopyAllowed)) {
          return false;
        }
        await navigator.clipboard.writeText(text);
        await saveLastMeta(text, source, site);
        api.runtime.sendMessage({ type: "COPY_SUCCEEDED", text, length: text.length, source }).catch(() => {});
        return true;
      } catch {
        // Fall through to background / offscreen clipboard write
      }
    }

    if (source === "auto-finish" && (disposed || !autoCopyAllowed)) {
      return false;
    }
    try {
      const res = await api.runtime.sendMessage({
        type: "COPY_TO_CLIPBOARD",
        text,
        source
      });
      if (res?.ok) {
        await saveLastMeta(text, source, site);
      }
      return Boolean(res?.ok);
    } catch {
      return false;
    }
  }

  function applyAutoCopyFlag(val) {
    autoCopyAllowed = val === true;
    detector.setEnabled(autoCopyAllowed);
  }

  const detector = createAutoCopyDetector({
    getAdapter: getActiveAdapter,
    extractMarkdown: (el) => toMarkdown(el),
    isAlive: isExtensionAlive,
    onFinishedReply: async (rawMd, siteName) => {
      if (!isExtensionAlive() || !autoCopyAllowed) {
        if (!isExtensionAlive()) globalThis.__aiClipCleanup?.();
        return;
      }
      let prefs;
      try {
        prefs = await api.storage.local.get({ autoCopyEnabled: false, copyFormat: "clipdump" });
      } catch {
        globalThis.__aiClipCleanup?.();
        return;
      }
      if (prefs.autoCopyEnabled !== true || !isExtensionAlive() || !autoCopyAllowed) {
        applyAutoCopyFlag(false);
        return;
      }
      const mode = prefs.copyFormat || "clipdump";
      currentCopyFormat = mode;
      const cleaned = sanitizeForClipDump(rawMd);
      if (mode === "commands-only" && !hasClipDumpFrames(cleaned)) {
        return;
      }
      const formatted = formatOutput(rawMd, siteName, mode);
      await writeClipboard(formatted, "auto-finish", siteName);
    }
  });

  globalThis.__aiClipCleanup = () => {
    disposed = true;
    autoCopyAllowed = false;
    detector.setEnabled(false);
    document.removeEventListener("pointermove", onPointerMove, true);
    document.removeEventListener("focusin", onFocusIn, true);
  };

  api.storage.local.get({ autoCopyEnabled: true, copyFormat: "clipdump" }).then((res) => {
    if (disposed) return;
    currentCopyFormat = res.copyFormat || "clipdump";
    applyAutoCopyFlag(res.autoCopyEnabled === true);
  }).catch(() => {
    if (!disposed) applyAutoCopyFlag(false);
  });

  api.storage.onChanged.addListener((changes, area) => {
    if (disposed || area !== "local") return;
    if (changes.autoCopyEnabled) {
      applyAutoCopyFlag(changes.autoCopyEnabled.newValue === true);
    }
    if (changes.copyFormat) {
      currentCopyFormat = changes.copyFormat.newValue || "clipdump";
    }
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
      const target = resolveTargetMarkdown();
      if (!target.text) {
        sendResponse({ ok: false, reason: "no-reply-found" });
        return false;
      }
      detector.markCopied(target.text);
      const formatted = formatOutput(target.text, target.site || adapter.name, msg.modeOverride);
      writeClipboard(formatted, target.source, target.site || adapter.name).then((ok) =>
        sendResponse({ ok, source: target.source, length: formatted.length })
      );
      return true;
    }

    if (msg?.type === "SYNC_SETTINGS" && msg.settings) {
      if (typeof msg.settings.autoCopyEnabled === "boolean") {
        applyAutoCopyFlag(msg.settings.autoCopyEnabled === true);
      }
      if (typeof msg.settings.copyFormat === "string" && msg.settings.copyFormat) {
        currentCopyFormat = msg.settings.copyFormat;
      }
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_AUTO_COPY") {
      applyAutoCopyFlag(msg.enabled === true);
      sendResponse({ ok: true });
      return false;
    }

    if (msg?.type === "SET_COPY_FORMAT" && msg.copyFormat) {
      currentCopyFormat = String(msg.copyFormat);
      sendResponse({ ok: true });
      return false;
    }
    return false;
  });
})();
