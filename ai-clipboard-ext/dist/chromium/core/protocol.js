(() => {
  if (globalThis.__aiClipProtocolVer === 1 && globalThis.AIClipProtocol) return;
  globalThis.__aiClipProtocolVer = 1;

  const DEFAULTS = Object.freeze({
    autoCopyEnabled: true,
    copyFormat: "commands-only",   // "commands-only" | "clipdump" | "clipdump-docs" | "markdown"
    copyTarget: "smart",           // "smart" | "hover" | "last-only"
    autoPasteEnabled: true,
    pasteMode: "dump-only",        // "dump-only" | "bundles-and-errors" | "all-text"
    pasteBehavior: "append",       // "append" | "replace"
    pasteTarget: "focused-tab",    // "focused-tab" | "active-tab"
    replaceOnPaste: false
  });

  function hashText(str) {
    const s = String(str || "");
    let h = 2166136261;
    for (let i = 0; i < s.length; i++) {
      h ^= s.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return `${s.length}:${h >>> 0}`;
  }

  function maxBacktickRun(text) {
    let max = 0;
    const matches = String(text || "").match(/`+/g);
    if (!matches) return 0;
    for (const m of matches) {
      if (m.length > max) max = m.length;
    }
    return max;
  }

  function makeFence(code, minLen = 3) {
    const len = Math.max(minLen, maxBacktickRun(code) + 1);
    return "`".repeat(len);
  }

  function makeInlineCode(text) {
    const s = String(text || "");
    const tick = "`".repeat(maxBacktickRun(s) + 1);
    const needsPad = s.startsWith("`") || s.endsWith("`") || (s.startsWith(" ") && s.endsWith(" ") && s.trim().length > 0);
    return needsPad ? `${tick} ${s} ${tick}` : `${tick}${s}${tick}`;
  }

  function parseFenceOpen(line) {
    const m = String(line || "").match(/^[ \t]*(`{3,}|~{3,})/);
    if (!m) return null;
    return { char: m[1][0], len: m[1].length };
  }

  function isFenceClose(line, char, minLen) {
    const trimmed = String(line || "").trim();
    if (trimmed.length < minLen) return false;
    for (let i = 0; i < trimmed.length; i++) {
      if (trimmed[i] !== char) return false;
    }
    return true;
  }

  function stripFencedBlocks(text) {
    const lines = String(text || "").replace(/\r\n?/g, "\n").split("\n");
    const out = [];
    let fenceChar = "";
    let fenceLen = 0;
    for (const line of lines) {
      if (fenceChar) {
        if (isFenceClose(line, fenceChar, fenceLen)) {
          fenceChar = "";
          fenceLen = 0;
        }
        continue;
      }
      const opened = parseFenceOpen(line);
      if (opened) {
        fenceChar = opened.char;
        fenceLen = opened.len;
        continue;
      }
      out.push(line);
    }
    return out.join("\n");
  }

  function sanitizeForClipDump(text) {
    const lines = String(text || "")
      .replace(/[\u200B-\u200D\uFEFF]/g, "")
      .replace(/\r\n?/g, "\n")
      .replace(/\u00A0/g, " ")
      .split("\n");

    const out = [];
    let fenceChar = "";
    let fenceLen = 0;
    for (const line of lines) {
      if (fenceChar) {
        out.push(line);
        if (isFenceClose(line, fenceChar, fenceLen)) {
          fenceChar = "";
          fenceLen = 0;
        }
        continue;
      }
      const opened = parseFenceOpen(line);
      if (opened) {
        fenceChar = opened.char;
        fenceLen = opened.len;
        out.push(line.replace(/[ \t]+$/, ""));
        continue;
      }
      out.push(line.replace(/[ \t]+$/, ""));
    }
    return out.join("\n").trim();
  }

  function hasClipDumpFrames(text) {
    const outside = stripFencedBlocks(text);
    const lines = outside.split("\n");
    for (const line of lines) {
      // Ignore blockquoted examples
      if (/^[ \t]*>/.test(line)) continue;
      if (/^[ \t]*(?:#{1,6}[ \t]+)?@@[a-z\u00C0-\u024F][a-z0-9_\u00C0-\u024F-]*(?:[ \t]*(?::|[ \t]|$))/i.test(line)) {
        return true;
      }
    }
    return false;
  }

  function unwrapEnvelope(text) {
    let t = String(text || "").replace(/\r\n?/g, "\n").trimStart();
    if (/^---\s*START OF FILE\b[^\n]*---\s*\n+/i.test(t)) {
      t = t.replace(/^---\s*START OF FILE\b[^\n]*---\s*\n+/i, "");
    }
    return t;
  }

  function classifyClipboardText(rawText) {
    const text = unwrapEnvelope(rawText);
    if (!text.trim()) return "empty";

    const headLines = text.split("\n", 8);
    const first = headLines[0].trim();
    const hasDumpSource = headLines.some((l) => /^Source:\s*dump-src\s*$/i.test(l.trim()));

    if (hasDumpSource) {
      if (/^#\s+CLIP DUMP REPORT\b/i.test(first)) {
        if (/\b\d+\s+error\(s\)/i.test(first) || /^##\s+Errors\b/im.test(text)) return "error";
        return "report";
      }
      if (/^#\s+CLIPDUMP ACTION ERRORS\b/i.test(first)) return "error";
      if (/^#\s+CONTEXT BUNDLE\b/i.test(first)) return "bundle";
      if (/^#\s+(READ CONTEXT:|SOURCE DUMP\b|PROJECT FILE TREE:|SEARCH RESULTS:|COMMAND (?:OUTPUT|STEPS)\b|SKILLS TREE:|SKILL:|PLANS? TREE:|PLAN:|ACTION(?:S)? REFERENCE:|CLIP DUMP ACTIONS CATALOG|CALENDARS?\b|CALENDAR EVENTS\b|CALENDAR SEARCH:|CALENDAR CONFLICTS\b|CALENDAR CLEAR PREVIEW\b|CALENDAR BATCH PREVIEW\b|FREE CALENDAR SLOTS\b|REMINDERS\b|MAIL\b|CONTACTS\b|MESSAGES\b|TIMERS\b|API\b|WEBSOCKET\b)/i.test(first)) {
        return "read";
      }
      if (/^#\s+[A-Z0-9][A-Z0-9 _:-]{2,}/.test(first)) {
        return "dump-other";
      }
    }

    // Fallback for bare Clip Dump error banners even if Source line shifted
    if (/^#\s+CLIPDUMP ACTION ERRORS\b/i.test(first) && /ERROR\s+#\d+:\s*@@/i.test(text.slice(0, 1200))) {
      return "error";
    }
    return "plain";
  }

  function isClipDumpResult(rawText) {
    const kind = classifyClipboardText(rawText);
    return kind === "report" || kind === "bundle" || kind === "error" || kind === "read" || kind === "dump-other";
  }

  function shouldAutoPaste(rawText, pasteMode) {
    const mode = pasteMode || DEFAULTS.pasteMode;
    const kind = classifyClipboardText(rawText);
    if (kind === "empty") return { ok: false, kind };
    if (mode === "all-text") return { ok: true, kind };
    if (mode === "bundles-and-errors") {
      return { ok: kind === "report" || kind === "bundle" || kind === "error", kind };
    }
    // "dump-only"
    return { ok: kind === "report" || kind === "bundle" || kind === "error" || kind === "read" || kind === "dump-other", kind };
  }

  function normalizePrefs(raw) {
    const src = raw || {};
    const pasteBehavior = src.pasteBehavior === "replace" || src.replaceOnPaste === true ? "replace" : "append";
    const autoPasteEnabled = typeof src.autoPasteEnabled === "boolean"
      ? src.autoPasteEnabled
      : (typeof src.autoPasteClipDump === "boolean" ? src.autoPasteClipDump : DEFAULTS.autoPasteEnabled);
    const copyFormat = ["commands-only", "clipdump", "clipdump-docs", "markdown"].includes(src.copyFormat)
      ? src.copyFormat
      : DEFAULTS.copyFormat;
    const copyTarget = ["smart", "hover", "last-only"].includes(src.copyTarget)
      ? src.copyTarget
      : DEFAULTS.copyTarget;
    const pasteMode = ["dump-only", "bundles-and-errors", "all-text"].includes(src.pasteMode)
      ? src.pasteMode
      : DEFAULTS.pasteMode;
    const pasteTarget = ["focused-tab", "active-tab"].includes(src.pasteTarget)
      ? src.pasteTarget
      : DEFAULTS.pasteTarget;
    return {
      autoCopyEnabled: typeof src.autoCopyEnabled === "boolean" ? src.autoCopyEnabled : DEFAULTS.autoCopyEnabled,
      copyFormat,
      copyTarget,
      autoPasteEnabled,
      autoPasteClipDump: autoPasteEnabled,
      pasteMode,
      pasteBehavior,
      pasteTarget,
      replaceOnPaste: pasteBehavior === "replace"
    };
  }

  globalThis.AIClipProtocol = {
    DEFAULTS,
    hashText,
    maxBacktickRun,
    makeFence,
    makeInlineCode,
    parseFenceOpen,
    isFenceClose,
    stripFencedBlocks,
    sanitizeForClipDump,
    hasClipDumpFrames,
    unwrapEnvelope,
    classifyClipboardText,
    isClipDumpResult,
    shouldAutoPaste,
    normalizePrefs
  };
})();
