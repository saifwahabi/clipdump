(() => {
  if (globalThis.__aiClipDetectorVer === 2 && globalThis.AIClipDetector) return;
  globalThis.__aiClipDetectorVer = 2;

  function hashText(str) {
    let h = 2166136261;
    for (let i = 0; i < str.length; i++) {
      h ^= str.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return `${str.length}:${h >>> 0}`;
  }

  function createAutoCopyDetector({ getAdapter, extractMarkdown, onFinishedReply, isAlive = () => true }) {
    let enabled = false;
    let observer = null;
    let settleTimer = null;
    let navTimer = null;
    let lastUrl = location.href;
    let baselineHash = "";
    let lastCopiedHash = "";
    let sawStreaming = false;

    function snapshotLastReply() {
      const adapter = getAdapter();
      const turns = adapter.getTurns();
      if (!turns.length) return { adapter, text: "", hash: "" };
      const lastTurn = turns[turns.length - 1];
      const text = extractMarkdown(adapter.getContentElement(lastTurn));
      return { adapter, text, hash: text ? hashText(text) : "" };
    }

    function resetBaseline() {
      clearTimeout(settleTimer);
      sawStreaming = false;
      const snap = snapshotLastReply();
      baselineHash = snap.hash;
    }

    function scheduleCheck() {
      if (!enabled || !isAlive()) {
        if (!isAlive()) stop();
        return;
      }
      const adapter = getAdapter();
      if (adapter.isStreaming()) {
        sawStreaming = true;
        clearTimeout(settleTimer);
        settleTimer = setTimeout(scheduleCheck, 450);
        return;
      }

      clearTimeout(settleTimer);
      settleTimer = setTimeout(() => {
        if (!enabled || !isAlive()) {
          if (!isAlive()) stop();
          return;
        }
        const currentAdapter = getAdapter();
        if (currentAdapter.isStreaming()) {
          sawStreaming = true;
          scheduleCheck();
          return;
        }

        const snap = snapshotLastReply();
        if (!snap.text || snap.text.length < 3) return;
        if (!sawStreaming && snap.hash === baselineHash) return;
        if (snap.hash === lastCopiedHash) return;

        lastCopiedHash = snap.hash;
        baselineHash = snap.hash;
        sawStreaming = false;
        onFinishedReply(snap.text, currentAdapter.name);
      }, 750);
    }

    function handleMutations(mutations) {
      if (!enabled || !isAlive()) {
        if (!isAlive()) stop();
        return;
      }
      for (const m of mutations) {
        const target = m.target?.nodeType === Node.ELEMENT_NODE ? m.target : m.target?.parentElement;
        if (target?.closest?.("textarea, input, [contenteditable='true']")) continue;
        scheduleCheck();
        return;
      }
    }

    function start() {
      if (observer || !isAlive()) return;
      resetBaseline();
      observer = new MutationObserver(handleMutations);
      observer.observe(document.body, {
        childList: true,
        subtree: true,
        characterData: true
      });
      navTimer = setInterval(() => {
        if (!isAlive()) {
          stop();
          return;
        }
        if (location.href !== lastUrl) {
          lastUrl = location.href;
          resetBaseline();
        }
      }, 600);
    }

    function stop() {
      clearTimeout(settleTimer);
      clearInterval(navTimer);
      settleTimer = null;
      sawStreaming = false;
      observer?.disconnect();
      observer = null;
      navTimer = null;
    }

    function setEnabled(next) {
      enabled = Boolean(next);
      if (enabled) {
        start();
      } else {
        stop();
      }
    }

    function markCopied(text) {
      if (!text) return;
      const h = hashText(text);
      lastCopiedHash = h;
      baselineHash = h;
    }

    return { setEnabled, markCopied };
  }

  globalThis.AIClipDetector = { createAutoCopyDetector };
})();
