(() => {
  if (globalThis.AIClipAdapters) return;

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

  const ADAPTERS = [
    {
      id: "chatgpt",
      name: "ChatGPT",
      matches: (host) => /(^|\.)chatgpt\.com$|(^|\.)chat\.openai\.com$/.test(host),
      getTurns: () => uniqueTopLevel(document.querySelectorAll('[data-message-author-role="assistant"]')),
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
          'form button[type="submit"]'
        ]),
      isStreaming: () =>
        hasStopButton([
          '[data-testid="stop-button"]',
          'button[aria-label*="Stop streaming" i]',
          'button[aria-label*="Stop generating" i]',
          ".result-streaming"
        ])
    },
    {
      id: "claude",
      name: "Claude",
      matches: (host) => /(^|\.)claude\.ai$/.test(host),
      getTurns: () =>
        uniqueTopLevel(
          document.querySelectorAll(
            '[data-is-streaming], .font-claude-response, [class*="font-claude-message"], [data-testid*="assistant" i]'
          )
        ),
      getContentElement: (turn) =>
        turn.querySelector(".standard-markdown, .prose") || turn,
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
          'button[aria-label*="Send" i]'
        ]),
      isStreaming: () =>
        Boolean(document.querySelector('[data-is-streaming="true"]')) ||
        hasStopButton([
          'button[aria-label*="Stop response" i]',
          'button[aria-label*="Stop generating" i]',
          'button[aria-label*="Stop" i]'
        ])
    },
    {
      id: "aistudio",
      name: "AI Studio",
      matches: (host) => /(^|\.)aistudio\.google\.com$/.test(host),
      getTurns: () => {
        const turns = Array.from(document.querySelectorAll("ms-chat-turn")).filter((turn) => {
          if (turn.querySelector('[data-turn-role="User" i], .user-prompt-container')) return false;
          return Boolean(
            turn.querySelector('[data-turn-role="Model" i], .model-prompt-container, .chat-turn-container.model, .model')
          );
        });
        if (turns.length > 0) return uniqueTopLevel(turns);
        const chunks = Array.from(document.querySelectorAll("ms-text-chunk ms-cmark-node:not(.user-chunk)")).filter(
          (el) => !el.closest("ms-system-instructions")
        );
        return uniqueTopLevel(chunks);
      },
      getContentElement: (turn) =>
        turn.querySelector(
          '.model-prompt-container .turn-content, .turn-content, .model-prompt-container, ms-cmark-node:not(.user-chunk), [data-turn-role="Model" i]'
        ) || turn,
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
          if (/\bstop\b|\bcancel\b|stop_circle/.test(txt)) return true;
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
      getTurns: () =>
        uniqueTopLevel(document.querySelectorAll("model-response, message-content, .model-response-text")),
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
          "button.send-button"
        ]),
      isStreaming: () =>
        hasStopButton([
          'button[aria-label*="Stop response" i]',
          'button[aria-label*="Stop generating" i]',
          'button[mattooltip*="Stop" i]'
        ])
    },
    {
      id: "perplexity",
      name: "Perplexity",
      matches: (host) => /(^|\.)perplexity\.ai$/.test(host),
      getTurns: () =>
        uniqueTopLevel(document.querySelectorAll('[id^="markdown-content-"], .prose')),
      getContentElement: (turn) => turn,
      getPromptInput: () =>
        firstVisible([
          'textarea[placeholder*="Ask" i]',
          'div[contenteditable="true"][role="textbox"]',
          "main textarea",
          "textarea"
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Submit" i]',
          'button[aria-label*="Send" i]'
        ]),
      isStreaming: () =>
        hasStopButton([
          '[data-testid="stop-generating-button"]',
          'button[aria-label*="Stop" i]'
        ])
    },
    {
      id: "deepseek",
      name: "DeepSeek",
      matches: (host) => /(^|\.)chat\.deepseek\.com$/.test(host),
      getTurns: () => uniqueTopLevel(document.querySelectorAll(".ds-markdown")),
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
          'button[aria-label*="Send" i]'
        ]),
      isStreaming: () =>
        hasStopButton([
          'button[aria-label*="Stop" i]',
          '[role="button"][aria-label*="Stop" i]'
        ])
    },
    {
      id: "grok",
      name: "Grok",
      matches: (host) => /(^|\.)grok\.com$/.test(host) || (/(^|\.)x\.com$/.test(host) && location.pathname.includes("/grok")),
      getTurns: () =>
        uniqueTopLevel(
          document.querySelectorAll('.response-content-markdown, [data-testid="grok-response"], .message-bubble .markdown')
        ),
      getContentElement: (turn) => turn,
      getPromptInput: () =>
        firstVisible([
          "textarea",
          'div[contenteditable="true"][role="textbox"]'
        ]),
      getSendButton: () =>
        firstVisible([
          'button[aria-label*="Send" i]',
          'button[type="submit"]'
        ]),
      isStreaming: () =>
        hasStopButton([
          'button[aria-label*="Stop" i]'
        ])
    },
    {
      id: "generic",
      name: "Generic AI",
      matches: () => true,
      getTurns: () => {
        const candidates = document.querySelectorAll(
          '[data-message-author-role="assistant"], [data-role="assistant"], .assistant-message, .markdown-body, .prose, .markdown, article'
        );
        return uniqueTopLevel(candidates).filter((el) => (el.textContent || "").trim().length > 0);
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
          'button[aria-label*="Send" i]'
        ]),
      isStreaming: () =>
        hasStopButton([
          'button[aria-label*="Stop" i]',
          'button[aria-label*="Cancel" i]',
          '[data-testid*="stop" i]'
        ])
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

  globalThis.AIClipAdapters = {
    getActiveAdapter,
    findTurnContaining
  };
})();
