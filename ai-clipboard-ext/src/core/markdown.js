(() => {
  if (globalThis.__aiClipMarkdownVer === 7 && globalThis.AIClipMarkdown) return;
  globalThis.__aiClipMarkdownVer = 7;

  const { makeFence, makeInlineCode } = globalThis.AIClipProtocol || {
    makeFence: (code) => {
      const m = String(code || "").match(/`+/g) || [];
      const max = m.reduce((a, b) => Math.max(a, b.length), 0);
      return "`".repeat(Math.max(3, max + 1));
    },
    makeInlineCode: (txt) => {
      const s = String(txt || "");
      const m = s.match(/`+/g) || [];
      const tick = "`".repeat(m.reduce((a, b) => Math.max(a, b.length), 0) + 1);
      return s.startsWith("`") || s.endsWith("`") ? `${tick} ${s} ${tick}` : `${tick}${s}${tick}`;
    }
  };

  const IGNORED_TAGS = new Set([
    "BUTTON",
    "SVG",
    "STYLE",
    "SCRIPT",
    "NOSCRIPT",
    "TEXTAREA",
    "SELECT",
    "MAT-ICON",
    "MS-THOUGHT-CHUNK"
  ]);

  const PROTECTED_INSIDE_SELECTOR = "li, ul, ol, pre, code, input[type='checkbox'], [role='checkbox'], mat-checkbox, annotation[encoding='application/x-tex']";

  const CODE_JUNK_SELECTOR = [
    "button",
    "[role='button']",
    "svg",
    ".hljs-ln-numbers",
    ".hljs-ln-n",
    ".line-number",
    ".line-numbers-rows",
    ".gutter",
    "td.rouge-gutter",
    ".code-block-header",
    ".code-header",
    ".code-block-decoration",
    ".footer",
    ".actions-container",
    ".turn-footer"
  ].join(", ");

  function isCheckboxElement(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    if (el.tagName === "INPUT" && (el.type === "checkbox" || el.getAttribute("type") === "checkbox")) return true;
    if (el.getAttribute("role") === "checkbox") return true;
    if (el.tagName === "MAT-CHECKBOX") return true;
    return false;
  }

  function checkboxIconToken(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return "";
    const isIcon =
      el.tagName === "MAT-ICON" ||
      el.classList?.contains("material-symbols-outlined") ||
      el.classList?.contains("material-symbols-rounded") ||
      el.classList?.contains("material-icons");
    if (!isIcon) return "";
    const glyph = (el.textContent || "").trim().toLowerCase();
    if (glyph === "check_box_outline_blank" || glyph === "indeterminate_check_box" || glyph === "radio_button_unchecked" || glyph === "☐" || glyph === "□") {
      return "[ ] ";
    }
    if (glyph === "check_box" || glyph === "task_alt" || glyph === "check_circle" || glyph === "☑" || glyph === "☒") {
      return "[x] ";
    }
    return "";
  }

  function isCheckboxChecked(el) {
    if (el.checked === true || el.hasAttribute("checked")) return true;
    if (el.getAttribute("aria-checked") === "true") return true;
    if (el.classList?.contains("mat-mdc-checkbox-checked") || el.classList?.contains("is-checked")) return true;
    const innerInput = el.querySelector?.("input[type='checkbox']");
    if (innerInput && (innerInput.checked === true || innerInput.hasAttribute("checked"))) return true;
    return false;
  }

  function isIgnoredElement(el) {
    if (!el || el.nodeType !== Node.ELEMENT_NODE) return false;
    if (isCheckboxElement(el)) return false;
    if (el.tagName === "INPUT") return true;
    if (IGNORED_TAGS.has(el.tagName)) return true;
    if (
      el.classList?.contains("sr-only") ||
      el.classList?.contains("visually-hidden") ||
      el.classList?.contains("material-symbols-outlined") ||
      el.classList?.contains("material-symbols-rounded") ||
      el.classList?.contains("material-icons") ||
      el.classList?.contains("thought-panel") ||
      el.classList?.contains("turn-footer") ||
      el.classList?.contains("actions-container")
    ) {
      return true;
    }
    if (el.getAttribute("role") === "button" && !el.querySelector?.(PROTECTED_INSIDE_SELECTOR)) {
      return true;
    }
    if (el.getAttribute("aria-hidden") === "true" && !el.querySelector?.(PROTECTED_INSIDE_SELECTOR)) {
      return true;
    }
    return false;
  }

  function extractTex(el) {
    const ann = el.querySelector?.("annotation[encoding='application/x-tex']");
    if (!ann) return null;
    const tex = (ann.textContent || "").trim();
    if (!tex) return null;
    const isDisplay = el.classList?.contains("katex-display") || (el.tagName === "MJX-CONTAINER" && el.getAttribute("display") === "true");
    return isDisplay ? `\n\n$$\n${tex}\n$$\n\n` : `$${tex}$`;
  }

  const CHART_TYPES = new Set(["bar", "hbar", "line", "area", "donut", "pie", "progress", "kpi", "radar"]);

  function inferLangFromContent(code) {
    const t = String(code || "").trim();
    if (!t) return "";
    if (t.startsWith("{") && t.endsWith("}")) {
      try {
        const obj = JSON.parse(t);
        if (obj && typeof obj.type === "string" && CHART_TYPES.has(obj.type.toLowerCase()) && (Array.isArray(obj.values) || Array.isArray(obj.data) || Array.isArray(obj.series) || typeof obj.value === "number")) {
          return "chart";
        }
      } catch {
        // not valid JSON
      }
    }
    if (/^(?:flowchart|sequenceDiagram|pie|xychart-beta|gantt|quadrantChart|mindmap|graph\s+(?:LR|RL|TD|TB|BT))\b/.test(t)) {
      return "mermaid";
    }
    return "";
  }

  function detectCodeLang(preEl, codeEl, codeText) {
    const classSource = `${codeEl?.className || ""} ${preEl?.className || ""}`;
    const match = classSource.match(/(?:language|lang)-([a-z0-9_+-]+)/i);
    if (match) return match[1].toLowerCase();

    const header = preEl?.querySelector(":scope > div:first-child, :scope > .code-block-header, :scope > .code-header");
    if (header && (!codeEl || !header.contains(codeEl))) {
      const label = (header.textContent || "").replace(/copy code|copy|copied|edit|wrap|download/gi, "").trim();
      if (label && /^[a-z0-9_+-]{1,20}$/i.test(label)) {
        return label.toLowerCase();
      }
    }
    return inferLangFromContent(codeText);
  }

  function extractCodeTextFromNode(node) {
    if (!node) return "";
    if (node.nodeType === Node.TEXT_NODE) {
      return (node.nodeValue || "").replace(/\u00A0/g, " ");
    }
    if (node.nodeType !== Node.ELEMENT_NODE) return "";
    const el = node;
    if (el.tagName === "BR") return "\n";
    let out = "";
    for (const child of el.childNodes) {
      out += extractCodeTextFromNode(child);
    }
    const isLineBlock =
      el.tagName === "TR" ||
      el.classList?.contains("code-line") ||
      (el.tagName === "DIV" && (el.classList?.contains("line") || el.classList?.contains("cm-line") || el.parentElement?.tagName === "CODE"));
    if (isLineBlock && !out.endsWith("\n")) {
      out += "\n";
    }
    return out;
  }

  function extractCodeText(codeEl, preEl) {
    const target = codeEl || preEl;
    if (!target) return "";
    const clone = target.cloneNode(true);
    clone.querySelectorAll?.(CODE_JUNK_SELECTOR).forEach((n) => n.remove());
    if (!codeEl) {
      const header = clone.querySelector?.(":scope > div:first-child");
      if (header && /copy|download|wrap/i.test(header.textContent || "") && (header.textContent || "").length < 48) {
        header.remove();
      }
    }
    const text = extractCodeTextFromNode(clone)
      .replace(/[\u200B-\u200D\uFEFF]/g, "")
      .replace(/\r\n?/g, "\n")
      .replace(/\n$/, "");
    return text;
  }

  function serializeChildren(node, ctx) {
    let out = "";
    if (node.shadowRoot && node.shadowRoot.childNodes?.length) {
      for (const child of node.shadowRoot.childNodes) {
        out += serializeNode(child, ctx);
      }
    }
    for (const child of node.childNodes) {
      out += serializeNode(child, ctx);
    }
    return out;
  }

  function collectListItems(listEl) {
    const items = [];
    const roots = [];
    if (listEl.shadowRoot?.children?.length) roots.push(...listEl.shadowRoot.children);
    if (listEl.children?.length) roots.push(...listEl.children);

    for (const child of roots) {
      const t = child.tagName;
      if (
        t === "LI" ||
        t === "MAT-LIST-ITEM" ||
        t === "MAT-LIST-OPTION" ||
        child.getAttribute?.("role") === "listitem"
      ) {
        items.push(child);
      } else if (t === "DIV" || t === "SPAN" || t === "SECTION" || (t && t.includes("-"))) {
        // Recurse through wrapper divs or custom Web Components (e.g. Angular task-list wrappers)
        items.push(...collectListItems(child));
      }
    }
    return items;
  }

  function serializeList(listEl, ordered, ctx) {
    const indent = "  ".repeat(ctx.listDepth);
    let idx = Number(listEl.getAttribute("start") || 1);
    let out = "";
    const liNodes = collectListItems(listEl);

    for (const child of liNodes) {
      const prefix = ordered ? `${idx++}. ` : "- ";
      let inner = serializeChildren(child, { ...ctx, listDepth: ctx.listDepth + 1 })
        .replace(/^\n+|\n+$/g, "");
      // Normalize Unicode checkbox symbols at start of list items back into Markdown [ ] / [x]
      inner = inner.replace(/^(?:☐|□|▢)\s*/u, "[ ] ");
      inner = inner.replace(/^(?:☑|☒)\s*/u, "[x] ");
      // Collapse accidental newline separating a checkbox token from its label text
      inner = inner.replace(/^(\[(?: |x)\])\s*\n+\s*/i, "$1 ");
      inner = inner.replace(/^\[( |x)\]\s+/i, "[$1] ");

      // Preserve task checkbox state if the <li> itself has a class/data marker without a parsed [ ]
      const isTaskLi =
        child.classList?.contains("task-list-item") ||
        child.hasAttribute("data-task") ||
        Boolean(child.querySelector?.(":scope > input[type='checkbox'], :scope > label > input[type='checkbox'], :scope > [role='checkbox'], :scope > mat-checkbox"));
      if (isTaskLi && !/^\[[ xX]\]/.test(inner.trimStart())) {
        const cbEl = child.querySelector?.("input[type='checkbox'], [role='checkbox'], mat-checkbox");
        const checked = cbEl ? isCheckboxChecked(cbEl) : false;
        inner = `[${checked ? "x" : " "}] ${inner.trimStart()}`;
      }

      const lines = inner.split("\n");
      const first = (lines.shift() || "").trimStart();
      if (!first && lines.length === 0) continue;
      out += `${indent}${prefix}${first}\n`;
      for (const line of lines) {
        out += line ? `${indent}  ${line}\n` : "\n";
      }
    }
    return ctx.listDepth === 0 ? `\n\n${out}\n` : `\n${out}`;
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

  function trimBlankEdges(str) {
    return String(str || "").replace(/^\n+/, "").replace(/[ \t\n]+$/, "");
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
    const iconCb = checkboxIconToken(el);
    if (iconCb) return iconCb;
    if (isCheckboxElement(el)) {
      if (el.tagName === "MAT-CHECKBOX") {
        const mark = isCheckboxChecked(el) ? "[x] " : "[ ] ";
        const labelEl = el.querySelector?.("label, .mdc-label");
        const labelTxt = labelEl ? serializeChildren(labelEl, ctx).trim() : "";
        return labelTxt ? `${mark}${labelTxt}` : mark;
      }
      return isCheckboxChecked(el) ? "[x] " : "[ ] ";
    }
    if (isIgnoredElement(el)) return "";

    if (el.classList?.contains("katex") || el.classList?.contains("katex-display") || el.tagName === "MJX-CONTAINER") {
      const tex = extractTex(el);
      if (tex) return tex;
    }

    const tag = el.tagName;

    if (tag === "BR") return "\n";
    if (tag === "HR") return "\n\n---\n\n";

    if (tag === "MS-CODE-BLOCK" || tag === "CODE-BLOCK") {
      const preEl = el.querySelector?.("pre");
      const codeEl = preEl?.querySelector?.("code") || el.querySelector?.("code");
      const code = extractCodeText(codeEl, preEl || el);
      let lang = detectCodeLang(preEl || el, codeEl, code);
      if (!lang) {
        const hdr = el.querySelector?.(".code-block-decoration, .code-block-header, header, .header, span.language");
        const rawLbl = (hdr?.textContent || "").replace(/copy code|copy|copied|download|expand|collapse|wrap|edit/gi, "").trim();
        if (rawLbl && /^[a-z0-9_+-]{1,20}$/i.test(rawLbl)) lang = rawLbl.toLowerCase();
      }
      const fence = makeFence(code, 3);
      return `\n\n${fence}${lang}\n${code}\n${fence}\n\n`;
    }

    if (tag === "PRE") {
      const codeEl = el.querySelector("code");
      const code = extractCodeText(codeEl, el);
      const lang = detectCodeLang(el, codeEl, code);
      // If AI Studio Raw Mode wraps an entire raw reply in an untagged <pre>, unwrap instead of double-fencing
      if (!lang && /(?:^|\n)#{1,6}[ \t]+@@[a-z]/i.test(code) && !el.closest("li, blockquote, ms-code-block, code-block")) {
        return `\n\n${code}\n\n`;
      }
      const fence = makeFence(code, 3);
      return `\n\n${fence}${lang}\n${code}\n${fence}\n\n`;
    }

    if (tag === "CODE") {
      const text = (el.textContent || "").replace(/\u00A0/g, " ");
      if (text.includes("\n")) {
        const clean = text.replace(/\n$/, "");
        const fence = makeFence(clean, 3);
        return `\n\n${fence}\n${clean}\n${fence}\n\n`;
      }
      return makeInlineCode(text);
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
      const inner = trimBlankEdges(serializeChildren(el, ctx));
      if (!inner) return "";
      const quoted = inner
        .split("\n")
        .map((line) => (line.trim() ? `> ${line}` : ">"))
        .join("\n");
      return `\n\n${quoted}\n\n`;
    }

    if (tag === "UL" || tag === "MAT-LIST" || tag === "MAT-SELECTION-LIST" || el.getAttribute?.("role") === "list") {
      return serializeList(el, false, ctx);
    }
    if (tag === "OL") return serializeList(el, true, ctx);
    if (tag === "LI" || tag === "MAT-LIST-ITEM" || tag === "MAT-LIST-OPTION" || el.getAttribute?.("role") === "listitem") {
      // Standalone list/task item outside a <ul>
      let inner = serializeChildren(el, { ...ctx, listDepth: ctx.listDepth + 1 }).replace(/^\n+|\n+$/g, "");
      inner = inner.replace(/^(?:☐|□|▢)\s*/u, "[ ] ").replace(/^(?:☑|☒)\s*/u, "[x] ").replace(/^(\[(?: |x)\])\s*\n+\s*/i, "$1 ");
      return inner.trim() ? `- ${inner.trimStart()}\n` : "";
    }
    if (tag === "TABLE") return serializeTable(el, ctx);

    if (tag === "P") {
      let text = trimBlankEdges(serializeChildren(el, ctx));
      text = text.replace(/^(?:☐|□|▢)\s*/u, "- [ ] ").replace(/^(?:☑|☒)\s*/u, "- [x] ");
      if (/^\[(?: |x)\]\s+/i.test(text) && !/^[-*+]\s+/.test(text)) text = `- ${text}`;
      return text.trim() ? `${text}\n\n` : "";
    }

    if (tag === "DIV" || tag === "SECTION" || tag === "ARTICLE") {
      let inner = serializeChildren(el, ctx);
      const trimmedLead = inner.replace(/^\n+/, "");
      if (/^\[(?: |x)\]\s+/i.test(trimmedLead) && !trimmedLead.includes("\n")) {
        return `- ${trimmedLead}\n`;
      }
      const isBlock = inner.includes("\n");
      return isBlock ? `${trimmedLead}\n` : inner;
    }

    return serializeChildren(el, ctx);
  }

  function toMarkdown(root) {
    if (!root) return "";
    const raw = serializeNode(root, { listDepth: 0, inlineOnly: false });
    return raw
      .replace(/\r\n?/g, "\n")
      .replace(/\n{3,}/g, "\n\n")
      .replace(/^\n+|\n+$/g, "");
  }

  function toMarkdownMulti(elements) {
    if (!elements || !elements.length) return "";
    if (elements.length === 1) return toMarkdown(elements[0]);
    const parts = [];
    for (const el of elements) {
      const md = toMarkdown(el);
      if (md) parts.push(md);
    }
    return parts.join("\n\n");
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
        const body = plain.replace(/\n$/, "");
        const fence = makeFence(body, 3);
        return `${fence}${lang}\n${body}\n${fence}`;
      }
      return plain.trim();
    }

    const fragment = range.cloneContents();
    const md = toMarkdown(fragment);
    return md || selection.toString().trim();
  }

  function checkExtractionIntegrity(elements, markdownText) {
    const els = Array.isArray(elements) ? elements : (elements ? [elements] : []);
    let expectedListItems = 0;
    let expectedCheckboxes = 0;
    let expectedCodeBlocks = 0;
    let rawVisibleLen = 0;

    for (const el of els) {
      if (!el || !el.querySelectorAll) continue;
      for (const li of el.querySelectorAll("li")) {
        if (li.closest?.("ms-thought-chunk, .thought-panel")) continue;
        if ((li.textContent || "").trim().length > 0) expectedListItems += 1;
      }
      for (const cb of el.querySelectorAll("input[type='checkbox'], [role='checkbox'], mat-checkbox")) {
        if (cb.closest?.("ms-thought-chunk, .thought-panel")) continue;
        expectedCheckboxes += 1;
      }
      for (const pre of el.querySelectorAll("pre")) {
        if (pre.closest?.("ms-thought-chunk, .thought-panel")) continue;
        if ((pre.textContent || "").trim().length > 0) expectedCodeBlocks += 1;
      }
      rawVisibleLen += (el.textContent || "").trim().length;
    }

    const md = String(markdownText || "");
    const foundListItems = (md.match(/^[ \t]*(?:[-*+]|\d+[.)])\s+/gm) || []).length;
    const foundCheckboxes = (md.match(/^[ \t]*(?:[-*+]|\d+[.)])\s+\[[ xX]\]/gm) || []).length;
    const foundFences = Math.floor((md.match(/^[ \t]*(?:`{3,}|~{3,})/gm) || []).length / 2);

    const warnings = [];
    if (expectedListItems > 0 && foundListItems < Math.max(1, Math.floor(expectedListItems * 0.7))) {
      warnings.push(`lost-list-items(${foundListItems}/${expectedListItems})`);
    }
    if (expectedCheckboxes > 0 && foundCheckboxes < expectedCheckboxes) {
      warnings.push(`lost-checkboxes(${foundCheckboxes}/${expectedCheckboxes})`);
    }
    if (expectedCodeBlocks > 0 && foundFences < expectedCodeBlocks) {
      warnings.push(`lost-code-blocks(${foundFences}/${expectedCodeBlocks})`);
    }
    if (rawVisibleLen > 120 && md.trim().length < rawVisibleLen * 0.35) {
      warnings.push(`truncated(${md.trim().length}/${rawVisibleLen})`);
    }
    return { ok: warnings.length === 0, warnings };
  }

  globalThis.AIClipMarkdown = { toMarkdown, toMarkdownMulti, selectionToMarkdown, checkExtractionIntegrity };
})();
