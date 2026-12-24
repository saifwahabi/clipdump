(() => {
  if (globalThis.AIClipMarkdown) return;

  const IGNORED_TAGS = new Set([
    "BUTTON",
    "SVG",
    "STYLE",
    "SCRIPT",
    "NOSCRIPT",
    "TEXTAREA",
    "INPUT",
    "SELECT",
    "MAT-ICON",
    "MS-THOUGHT-CHUNK"
  ]);

  function isIgnoredElement(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    if (IGNORED_TAGS.has(el.tagName)) return true;
    if (el.getAttribute("role") === "button") return true;
    if (el.getAttribute("aria-hidden") === "true" && !el.querySelector("annotation[encoding='application/x-tex']")) {
      return true;
    }
    if (
      el.classList?.contains("sr-only") ||
      el.classList?.contains("visually-hidden") ||
      el.classList?.contains("material-symbols-outlined") ||
      el.classList?.contains("material-symbols-rounded") ||
      el.classList?.contains("material-icons") ||
      el.classList?.contains("thought-panel")
    ) {
      return true;
    }
    return false;
  }

  function extractTex(el) {
    const ann = el.querySelector?.("annotation[encoding='application/x-tex']");
    if (!ann) return null;
    const tex = (ann.textContent || "").trim();
    if (!tex) return null;
    const isDisplay = el.classList?.contains("katex-display") || el.tagName === "MJX-CONTAINER" && el.getAttribute("display") === "true";
    return isDisplay ? `\n\n$$\n${tex}\n$$\n\n` : `$${tex}$`;
  }

  function detectCodeLang(preEl, codeEl) {
    const classSource = `${codeEl?.className || ""} ${preEl?.className || ""}`;
    const match = classSource.match(/(?:language|lang)-([a-z0-9_+-]+)/i);
    if (match) return match[1].toLowerCase();

    // Check common UI code-block headers (e.g. ChatGPT / Claude / DeepSeek top bar)
    const header = preEl?.querySelector(":scope > div:first-child");
    if (header && !header.contains(codeEl)) {
      const label = (header.textContent || "").replace(/copy code|copy|copied|edit|wrap/gi, "").trim();
      if (label && /^[a-z0-9_+-]{1,20}$/i.test(label)) {
        return label.toLowerCase();
      }
    }
    return "";
  }

  function extractCodeText(codeEl, preEl) {
    const target = codeEl || preEl;
    if (!target) return "";
    // Clone and strip any copy/edit buttons inside the code block
    const clone = target.cloneNode(true);
    clone.querySelectorAll?.("button, [role='button'], svg").forEach((n) => n.remove());
    if (!codeEl) {
      const header = clone.querySelector?.(":scope > div:first-child");
      if (header && /copy/i.test(header.textContent || "")) header.remove();
    }
    return (clone.textContent || "").replace(/\u00A0/g, " ").replace(/\n$/, "");
  }

  function serializeChildren(node, ctx) {
    let out = "";
    for (const child of node.childNodes) {
      out += serializeNode(child, ctx);
    }
    return out;
  }

  function serializeList(listEl, ordered, ctx) {
    const indent = "  ".repeat(ctx.listDepth);
    let idx = Number(listEl.getAttribute("start") || 1);
    let out = "";

    for (const child of listEl.children) {
      if (child.tagName !== "LI") continue;
      const prefix = ordered ? `${idx++}. ` : "- ";
      const inner = serializeChildren(child, { ...ctx, listDepth: ctx.listDepth + 1 })
        .replace(/^\[( |x)\]\s+/i, "[$1] ")
        .trim();
      const lines = inner.split("\n");
      const first = lines.shift() || "";
      out += `${indent}${prefix}${first}\n`;
      for (const line of lines) {
        out += line ? `${indent}  ${line}\n` : "\n";
      }
    }
    return ctx.listDepth === 0 ? `\n${out}\n` : `\n${out}`;
  }

  function serializeTable(tableEl, ctx) {
    const rows = Array.from(tableEl.querySelectorAll("tr"));
    if (!rows.length) return "";

    const parsed = rows.map((tr) =>
      Array.from(tr.children)
        .filter((cell) => cell.tagName === "TH" || cell.tagName === "TD")
        .map((cell) => serializeChildren(cell, { ...ctx, inlineOnly: true }).replace(/\s+/g, " ").trim().replace(/\|/g, "\\|"))
    ).filter((r) => r.length > 0);

    if (!parsed.length) return "";
    const colCount = Math.max(...parsed.map((r) => r.length));
    const padRow = (r) => Array.from({ length: colCount }, (_, i) => r[i] ?? "");

    const header = padRow(parsed[0]);
    const divider = Array(colCount).fill("---");
    const body = parsed.slice(1).map(padRow);

    const formatLine = (cells) => `| ${cells.join(" | ")} |`;
    return `\n\n${[formatLine(header), formatLine(divider), ...body.map(formatLine)].join("\n")}\n\n`;
  }

  function serializeNode(node, ctx = { listDepth: 0, inlineOnly: false }) {
    if (!node) return "";

    if (node.nodeType === Node.TEXT_NODE) {
      return (node.nodeValue || "").replace(/\u00A0/g, " ");
    }

    if (node.nodeType !== Node.ELEMENT_NODE && node.nodeType !== Node.DOCUMENT_FRAGMENT_NODE) {
      return "";
    }

    if (node.nodeType === Node.DOCUMENT_FRAGMENT_NODE) {
      return serializeChildren(node, ctx);
    }

    const el = node;
    if (el.tagName === "INPUT" && (el.type === "checkbox" || el.getAttribute("type") === "checkbox")) {
      return (el.checked || el.hasAttribute("checked")) ? "[x] " : "[ ] ";
    }
    if (isIgnoredElement(el)) return "";

    if (el.classList?.contains("katex") || el.classList?.contains("katex-display") || el.tagName === "MJX-CONTAINER") {
      const tex = extractTex(el);
      if (tex) return tex;
    }

    const tag = el.tagName;

    if (tag === "BR") return "\n";
    if (tag === "HR") return "\n\n---\n\n";

    if (tag === "PRE") {
      const codeEl = el.querySelector("code");
      const lang = detectCodeLang(el, codeEl);
      const code = extractCodeText(codeEl, el);
      const fence = code.includes("```") ? "````" : "```";
      return `\n\n${fence}${lang}\n${code}\n${fence}\n\n`;
    }

    if (tag === "CODE") {
      const text = (el.textContent || "").replace(/\u00A0/g, " ");
      if (text.includes("\n")) {
        const fence = text.includes("```") ? "````" : "```";
        return `\n\n${fence}\n${text.replace(/\n$/, "")}\n${fence}\n\n`;
      }
      const tick = text.includes("`") ? "``" : "`";
      return `${tick}${text}${tick}`;
    }

    if (/^H[1-6]$/.test(tag)) {
      const level = "#".repeat(Number(tag[1]));
      const text = serializeChildren(el, { ...ctx, inlineOnly: true }).trim();
      return text ? `\n\n${level} ${text}\n\n` : "";
    }

    if (tag === "STRONG" || tag === "B") {
      const text = serializeChildren(el, ctx);
      return text.trim() ? `**${text.trim()}**` : "";
    }

    if (tag === "EM" || tag === "I") {
      const text = serializeChildren(el, ctx);
      return text.trim() ? `*${text.trim()}*` : "";
    }

    if (tag === "DEL" || tag === "S") {
      const text = serializeChildren(el, ctx);
      return text.trim() ? `~~${text.trim()}~~` : "";
    }

    if (tag === "A") {
      const href = el.getAttribute("href") || "";
      const text = serializeChildren(el, { ...ctx, inlineOnly: true }).trim();
      if (!text) return "";
      if (!href || href.startsWith("#") || href.startsWith("javascript:")) return text;
      return `[${text}](${href})`;
    }

    if (tag === "BLOCKQUOTE") {
      const inner = serializeChildren(el, ctx).trim();
      if (!inner) return "";
      const quoted = inner
        .split("\n")
        .map((line) => (line.trim() ? `> ${line}` : ">"))
        .join("\n");
      return `\n\n${quoted}\n\n`;
    }

    if (tag === "UL") return serializeList(el, false, ctx);
    if (tag === "OL") return serializeList(el, true, ctx);
    if (tag === "TABLE") return serializeTable(el, ctx);

    if (tag === "P") {
      const text = serializeChildren(el, ctx).trim();
      return text ? `${text}\n\n` : "";
    }

    if (tag === "DIV" || tag === "SECTION" || tag === "ARTICLE") {
      const inner = serializeChildren(el, ctx);
      const isBlock = inner.includes("\n");
      return isBlock ? `${inner.replace(/^\n+/, "")}\n` : inner;
    }

    return serializeChildren(el, ctx);
  }

  function toMarkdown(root) {
    if (!root) return "";
    const raw = serializeNode(root, { listDepth: 0, inlineOnly: false });
    return raw
      .replace(/[ \t]+\n/g, "\n")
      .replace(/\n{3,}/g, "\n\n")
      .trim();
  }

  function selectionToMarkdown(selection) {
    if (!selection || selection.rangeCount === 0 || selection.isCollapsed) return "";
    const range = selection.getRangeAt(0);
    const commonEl = range.commonAncestorContainer.nodeType === Node.ELEMENT_NODE
      ? range.commonAncestorContainer
      : range.commonAncestorContainer.parentElement;

    const preAncestor = commonEl?.closest?.("pre");
    if (preAncestor && !preAncestor.contains(commonEl.querySelector?.("pre"))) {
      const plain = selection.toString();
      if (plain.includes("\n")) {
        const codeEl = preAncestor.querySelector("code");
        const lang = detectCodeLang(preAncestor, codeEl);
        const fence = plain.includes("```") ? "````" : "```";
        return `${fence}${lang}\n${plain.replace(/\n$/, "")}\n${fence}`;
      }
      return plain.trim();
    }

    const fragment = range.cloneContents();
    const md = toMarkdown(fragment);
    return md || selection.toString().trim();
  }

  globalThis.AIClipMarkdown = { toMarkdown, selectionToMarkdown };
})();
