(() => {
  if (globalThis.__aiClipAdaptersVer === 7 && globalThis.AIClipAdapters) return;
  globalThis.__aiClipAdaptersVer = 7;

  function uniqueTopLevel(elements) {
    const list = Array.from(elements).filter((el) => {
      if (!el || !el.isConnected) return false;
      if (el.closest("textarea, [contenteditable='true']")) return false;
      return true;
    });
    return list.filter((el) => !list.some((other) => other !== el && other.contains(el)));
  }

  function firstVisible(selectors, excludeSelector) {
    for (const sel of selectors) {
      const nodes = document.querySelectorAll(sel);
      for (const el of nodes) {
        if (!el || !el.isConnected || el.disabled) continue;
        if (excludeSelector && el.closest(excludeSelector)) continue;
        const rect = el.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) return el;
      }
    }
    return null;
  }

  function hasStopButton(selectors) {
    return Boolean(firstVisible(selectors));
  }

  const STOP_I18N_SELECTORS = [
    'button[aria-label*="Stop" i]',
    'button[aria-label*="Arrêt" i]',
    'button[aria-label*="Arret" i]',
    'button[aria-label*="Interrompre" i]',
    'button[aria-label*="Cancel" i]',
    'button[aria-label*="Annuler" i]'
  ];

  const ADAPTERS = [
    {
      id: "chatgpt",
      name: "ChatGPT",
      matches: (host) => /(^|\.)chatgpt\.com$|(^|\.)chat\.openai\.com$/.test(host),
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () =>
        uniqueTopLevel(document.querySelectorAll('[data-message-author-role="assistant"]'))
          .filter((el) => (el.textContent || "").trim().length > 0),
      getContentElements: (turn) => {
        const mds = Array.from(turn.querySelectorAll(".markdown")).filter((el) => (el.textContent || "").trim().length > 0);
        return mds.length ? mds : [turn];
      },
      getContentElement: (turn) => turn.querySelector(".markdown") || turn,
      getPromptInput: () =>
        firstVisible([
          "#prompt-textarea",
          'div[contenteditable="true"][id="prompt-textarea"]',
          "form textarea",
          'form div[contenteditable="true"]'
        ]),
      getSendButton: () =>
        firstVisible([
          '[data-testid="send-button"]',
          'button[aria-label*="Send prompt" i]',
          'button[aria-label*="Envoyer" i]',
          'form button[type="submit"]'
        ]),
      
      isStreaming: () =>
        hasStopButton([
          '[data-testid="stop-button"]',
          'button[aria-label*="Stop streaming" i]',
          'button[aria-label*="Stop generating" i]',
          'button[aria-label*="Arrêter" i]',
          ".result-streaming"
        ])
    },
    {
      id: "claude",
      name: "Claude",
      matches: (host) => /(^|\.)claude\.ai$/.test(host),
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () =>
        uniqueTopLevel(
          document.querySelectorAll('.font-claude-response, [class*="font-claude-message"], [data-is-streaming]')
        ).filter((el) => (el.textContent || "").trim().length > 0),
      getContentElements: (turn) => {
        const blocks = uniqueTopLevel(turn.querySelectorAll(".standard-markdown, .prose"));
        return blocks.length ? blocks : [turn];
      },
      getContentElement: (turn) => turn.querySelector(".standard-markdown, .prose") || turn,
      getPromptInput: () =>
        firstVisible([
          'div.ProseMirror[contenteditable="true"]',
          '[data-testid="chat-input"]',
          'fieldset div[contenteditable="true"]',
          'div[contenteditable="true"][role="textbox"]'
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Send Message" i]',
          'button[aria-label*="Send" i]',
          'button[aria-label*="Envoyer" i]'
        ]),
      
      isStreaming: () =>
        Boolean(document.querySelector('[data-is-streaming="true"]')) ||
        hasStopButton([
          'button[aria-label*="Stop response" i]',
          'button[aria-label*="Stop generating" i]',
          'button[aria-label*="Arrêter" i]',
          'button[aria-label*="Stop" i]'
        ])
    },
    {
      id: "aistudio",
      name: "AI Studio",
      matches: (host) => /(^|\.)aistudio\.google\.com$/.test(host),
      getChatRoot: () => document.querySelector("ms-autoscroll-container, main") || document.body,
      getTurns: () => {
        const turns = Array.from(document.querySelectorAll("ms-chat-turn")).filter((turn) => {
          if (turn.querySelector('[data-turn-role="User" i], .user-prompt-container')) return false;
          return Boolean(
            turn.querySelector('[data-turn-role="Model" i], .model-prompt-container, .chat-turn-container.model, .model')
          );
        });
        if (turns.length > 0) return uniqueTopLevel(turns);
        const chunks = Array.from(document.querySelectorAll("ms-text-chunk ms-cmark-node:not(.user-chunk)")).filter(
          (el) => !el.closest("ms-system-instructions, ms-thought-chunk, .thought-panel")
        );
        return uniqueTopLevel(chunks);
      },
      getContentElements: (turn) => {
        // Return the whole model response container so NO sibling lists, code blocks, or custom task nodes are ever skipped
        const container = turn.querySelector('.model-prompt-container .turn-content, .turn-content, .model-prompt-container');
        if (container && (container.textContent || "").trim().length > 0) {
          return [container];
        }
        const nodes = uniqueTopLevel(
          Array.from(turn.querySelectorAll("ms-text-chunk, ms-code-block, ms-cmark-node:not(.user-chunk)")).filter(
            (el) => !el.closest("ms-thought-chunk, .thought-panel") && (el.textContent || "").trim().length > 0
          )
        );
        return nodes.length > 0 ? nodes : [turn];
      },
      getContentElement: (turn) =>
        turn.querySelector('.model-prompt-container .turn-content, .turn-content, .model-prompt-container, ms-cmark-node:not(.user-chunk), [data-turn-role="Model" i]') || turn,
      getPromptInput: () =>
        firstVisible(
          [
            "ms-prompt-input-wrapper textarea",
            "ms-autosize-textarea textarea",
            "ms-chunk-editor footer textarea",
            'textarea[aria-label*="Type something" i]',
            'textarea[placeholder*="Type something" i]',
            'textarea[aria-label*="prompt" i]',
            'ms-prompt-input-wrapper [contenteditable="true"]',
            'div[contenteditable="true"][role="textbox"]',
            "main textarea:not([readonly])",
            "textarea:not([readonly])"
          ],
          "ms-system-instructions, ms-chat-turn, .system-instructions"
        ),
      getSendButton: () =>
        firstVisible([
          'button.run-button[aria-label="Run" i]',
          'ms-run-button button:not([aria-label*="Stop" i])',
          'button[aria-label="Run" i]'
        ]),
      
      isStreaming: () => {
        if (
          hasStopButton([
            'button.run-button[aria-label*="Stop" i]',
            'button[aria-label*="Stop" i]',
            'button[aria-label*="Arrêter" i]',
            "ms-run-button .stoppable"
          ])
        ) {
          return true;
        }
        const runBtns = document.querySelectorAll("button.run-button, ms-run-button button");
        for (const btn of runBtns) {
          const rect = btn.getBoundingClientRect();
          if (rect.width === 0 || rect.height === 0) continue;
          const txt = (btn.textContent || "").toLowerCase();
          if (/\bstop\b|\bcancel\b|\barrêter\b|\bannuler\b|stop_circle/.test(txt)) return true;
        }
        return Boolean(
          document.querySelector(
            "ms-chat-turn:last-of-type mat-progress-spinner, ms-chat-turn:last-of-type .thinking-progress, ms-chat-turn:last-of-type .loading-indicator"
          )
        );
      }
    },
    {
      id: "gemini",
      name: "Gemini",
      matches: (host) => /(^|\.)gemini\.google\.com$/.test(host),
      getChatRoot: () => document.querySelector("chat-window, main") || document.body,
      getTurns: () => {
        const responses = uniqueTopLevel(document.querySelectorAll("model-response"));
        if (responses.length > 0) return responses.filter((el) => (el.textContent || "").trim().length > 0);
        return uniqueTopLevel(document.querySelectorAll(".model-response-text, model-response message-content"))
          .filter((el) => (el.textContent || "").trim().length > 0);
      },
      getContentElements: (turn) => {
        const panel = turn.querySelector("message-content .markdown-main-panel, message-content .markdown, message-content, .markdown-main-panel, .markdown");
        return [panel || turn];
      },
      getContentElement: (turn) =>
        turn.querySelector("message-content .markdown, .markdown-main-panel, .markdown") || turn,
      getPromptInput: () =>
        firstVisible([
          'rich-textarea div[contenteditable="true"]',
          '.ql-editor[contenteditable="true"]',
          'div[role="textbox"][contenteditable="true"]',
          "textarea"
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Send message" i]',
          'button[aria-label*="Envoyer" i]',
          "button.send-button"
        ]),
      
      isStreaming: () =>
        hasStopButton([
          'button[aria-label*="Stop response" i]',
          'button[aria-label*="Stop generating" i]',
          'button[aria-label*="Arrêter" i]',
          'button[mattooltip*="Stop" i]',
          'button[mattooltip*="Arrêter" i]'
        ])
    },
    {
      id: "perplexity",
      name: "Perplexity",
      matches: (host) => /(^|\.)perplexity\.ai$/.test(host),
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () =>
        uniqueTopLevel(document.querySelectorAll('[id^="markdown-content-"], .prose'))
          .filter((el) => (el.textContent || "").trim().length > 0),
      getContentElements: (turn) => [turn],
      getContentElement: (turn) => turn,
      getPromptInput: () =>
        firstVisible([
          'textarea[placeholder*="Ask" i]',
          'textarea[placeholder*="Demander" i]',
          'div[contenteditable="true"][role="textbox"]',
          "main textarea",
          "textarea"
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Submit" i]',
          'button[aria-label*="Send" i]',
          'button[aria-label*="Envoyer" i]'
        ]),
      isStreaming: () =>
        hasStopButton(['[data-testid="stop-generating-button"]', ...STOP_I18N_SELECTORS])
    },
    {
      id: "deepseek",
      name: "DeepSeek",
      matches: (host) => /(^|\.)chat\.deepseek\.com$/.test(host),
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () => uniqueTopLevel(document.querySelectorAll(".ds-markdown")),
      getContentElements: (turn) => [turn],
      getContentElement: (turn) => turn,
      getPromptInput: () =>
        firstVisible([
          "textarea#chat-input",
          'textarea[placeholder*="Message" i]',
          "textarea"
        ]),
      getSendButton: () =>
        firstVisible([
          'div[role="button"][aria-label*="Send" i]',
          'button[aria-label*="Send" i]',
          'button[aria-label*="Envoyer" i]'
        ]),
      isStreaming: () =>
        hasStopButton(['[role="button"][aria-label*="Stop" i]', ...STOP_I18N_SELECTORS])
    },
    {
      id: "grok",
      name: "Grok",
      matches: (host) => /(^|\.)grok\.com$/.test(host) || (/(^|\.)x\.com$/.test(host) && location.pathname.includes("/grok")),
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () =>
        uniqueTopLevel(
          document.querySelectorAll('.response-content-markdown, [data-testid="grok-response"], .message-bubble .markdown')
        ),
      getContentElements: (turn) => [turn],
      getContentElement: (turn) => turn,
      getPromptInput: () =>
        firstVisible([
          "textarea",
          'div[contenteditable="true"][role="textbox"]'
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Send" i]',
          'button[aria-label*="Envoyer" i]',
          'button[type="submit"]'
        ]),
      isStreaming: () => hasStopButton(STOP_I18N_SELECTORS)
    },
    {
      id: "generic",
      name: "Generic AI",
      matches: () => true,
      getChatRoot: () => document.querySelector("main") || document.body,
      getTurns: () => {
        const candidates = document.querySelectorAll(
          '[data-message-author-role="assistant"], [data-role="assistant"], .assistant-message, .markdown-body, .prose, .markdown, article'
        );
        return uniqueTopLevel(candidates).filter((el) => (el.textContent || "").trim().length > 0);
      },
      getContentElements: (turn) => {
        const blocks = uniqueTopLevel(turn.querySelectorAll(".markdown, .markdown-body, .prose"));
        return blocks.length ? blocks : [turn];
      },
      getContentElement: (turn) => turn.querySelector(".markdown, .markdown-body, .prose") || turn,
      getPromptInput: () =>
        firstVisible([
          "textarea:not([readonly])",
          'div[contenteditable="true"][role="textbox"]',
          '[contenteditable="true"]'
        ]),
      getSendButton: () =>
        firstVisible([
          'button[type="submit"]',
          'button[aria-label*="Send" i]',
          'button[aria-label*="Envoyer" i]'
        ]),
      isStreaming: () => hasStopButton(['[data-testid*="stop" i]', ...STOP_I18N_SELECTORS])
    }
  ];

  function getActiveAdapter() {
    const host = location.hostname.toLowerCase();
    return ADAPTERS.find((adapter) => adapter.matches(host)) || ADAPTERS[ADAPTERS.length - 1];
  }

  function findTurnContaining(node, adapter) {
    if (!node) return null;
    const el = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
    if (!el) return null;
    const turns = adapter.getTurns();
    for (let i = turns.length - 1; i >= 0; i--) {
      if (turns[i].contains(el)) return turns[i];
    }
    return null;
  }

  function extractTurnWithMeta(turn, adapter) {
    if (!turn) return { text: "", warnings: [] };
    const { toMarkdown, toMarkdownMulti, checkExtractionIntegrity } = globalThis.AIClipMarkdown;
    const els = adapter.getContentElements ? adapter.getContentElements(turn) : [adapter.getContentElement(turn)];
    const md = toMarkdownMulti ? toMarkdownMulti(els) : toMarkdown(els[0]);
    const check = checkExtractionIntegrity ? checkExtractionIntegrity(els, md) : { ok: true, warnings: [] };
    return { text: md, warnings: check.warnings };
  }

  function extractTurnMarkdown(turn, adapter) {
    return extractTurnWithMeta(turn, adapter).text;
  }

  globalThis.AIClipAdapters = {
    getActiveAdapter,
    findTurnContaining,
    extractTurnMarkdown,
    extractTurnWithMeta
  };
})();
