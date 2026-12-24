```
(() => {
  if (globalThis.__aiClipDetectorVer === 3 && globalThis.AIClipDetector) return;
  globalThis.__aiClipDetectorVer = 3;

  const { hashText } = globalThis.AIClipProtocol;

  function createAutoCopyDetector({ getAdapter, extractTurn, onFinishedReply, isAlive = () => true }) {
    let enabled = false;
    let observer = null;
    let observedRoot = null;
    let settleTimer = null;
    let throttleTimer = null;
    let navTimer = null;
    let lastUrl = location.href;
    let navCooldownUntil = 0;
    let baselineHash = "";
    let lastCopiedHash = "";
    let pendingStableHash = "";
    let sawStreaming = false;

    function snapshotLastReply() {
      const adapter = getAdapter();
      const turns = adapter.getTurns();
      if (!turns.length) return { adapter, text: "", hash: "" };
      const lastTurn = turns[turns.length - 1];
      const text = extractTurn(lastTurn, adapter);
      return { adapter, text, hash: text ? hashText(text) : "" };
    }

    function resetBaseline(withCooldownMs = 0) {
      clearTimeout(settleTimer);
      clearTimeout(throttleTimer);
      settleTimer = null;
      throttleTimer = null;
      sawStreaming = false;
      pendingStableHash = "";
      if (withCooldownMs > 0) {
        navCooldownUntil = Date.now() + withCooldownMs;
      }
      const snap = snapshotLastReply();
      baselineHash = snap.hash;
    }

    function attachObserver() {
      const adapter = getAdapter();
      const targetRoot = adapter.getChatRoot?.() || document.body;
      if (observer && observedRoot === targetRoot) return;
      observer?.disconnect();
      observedRoot = targetRoot;
      observer = new MutationObserver(handleMutations);
      observer.observe(targetRoot, {
        childList: true,
        subtree: true,
        characterData: true
      });
    }

    function scheduleCheck(delayMs = 900) {
      if (!enabled || !isAlive()) {
        if (!isAlive()) stop();
        return;
      }
      clearTimeout(settleTimer);
      settleTimer = setTimeout(() => {
        if (!enabled || !isAlive()) {
          if (!isAlive()) stop();
          return;
        }
        const currentAdapter = getAdapter();

        // While in post-navigation cooldown, absorb loaded history silently into baseline
        if (Date.now() < navCooldownUntil) {
          if (!currentAdapter.isStreaming()) {
            const histSnap = snapshotLastReply();
            baselineHash = histSnap.hash;
            return;
          }
          // Streaming started immediately in the new chat — clear cooldown!
          navCooldownUntil = 0;
        }

        if (currentAdapter.isStreaming()) {
          sawStreaming = true;
          pendingStableHash = "";
          scheduleCheck(500);
          return;
        }

        const snap = snapshotLastReply();
        if (!snap.text || snap.text.length < 3) return;
        if (!sawStreaming && snap.hash === baselineHash) return;
        if (snap.hash === lastCopiedHash) return;

        // Require two consecutive stable reads before firing auto-copy
        // (avoids premature copies during Thinking -> Answer pauses)
        if (pendingStableHash !== snap.hash) {
          pendingStableHash = snap.hash;
          scheduleCheck(900);
          return;
        }

        pendingStableHash = "";
        lastCopiedHash = snap.hash;
        baselineHash = snap.hash;
        sawStreaming = false;
        onFinishedReply(snap.text, currentAdapter.name);
      }, delayMs);
    }

    function handleMutations(mutations) {
      if (!enabled || !isAlive()) {
        if (!isAlive()) stop();
        return;
      }
      let relevant = false;
      for (const m of mutations) {
        const target = m.target?.nodeType === Node.ELEMENT_NODE ? m.target : m.target?.parentElement;
        if (!target) continue;
        if (target.closest?.("textarea, input, [contenteditable='true'], nav, aside, header")) continue;
        relevant = true;
        break;
      }
      if (!relevant) return;
      if (throttleTimer) return;
      throttleTimer = setTimeout(() => {
        throttleTimer = null;
        scheduleCheck(900);
      }, 250);
    }

    function start() {
      if (!isAlive()) return;
      resetBaseline(0);
      attachObserver();
      if (!navTimer) {
        navTimer = setInterval(() => {
          if (!isAlive()) {
            stop();
            return;
          }
          if (location.href !== lastUrl) {
            lastUrl = location.href;
            resetBaseline(1800);
            attachObserver();
          } else if (observedRoot && !observedRoot.isConnected) {
            attachObserver();
          }
        }, 500);
      }
    }

    function stop() {
      clearTimeout(settleTimer);
      clearTimeout(throttleTimer);
      clearInterval(navTimer);
      settleTimer = null;
      throttleTimer = null;
      navTimer = null;
      sawStreaming = false;
      pendingStableHash = "";
      observer?.disconnect();
      observer = null;
      observedRoot = null;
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
      pendingStableHash = "";
    }

    return { setEnabled, markCopied };
  }

  globalThis.AIClipDetector = { createAutoCopyDetector };
})();
```
