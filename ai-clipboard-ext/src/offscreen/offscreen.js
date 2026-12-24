```
chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  const area = document.getElementById("clipboard-buffer");

  if (msg?.type === "OFFSCREEN_COPY") {
    const text = String(msg.text || "");
    area.value = text;
    area.focus();
    area.select();

    let ok = false;
    try {
      ok = document.execCommand("copy");
    } catch {
      ok = false;
    }

    if (!ok && navigator.clipboard?.writeText) {
      navigator.clipboard
        .writeText(text)
        .then(() => {
          area.value = "";
          sendResponse({ ok: true });
        })
        .catch(() => {
          area.value = "";
          sendResponse({ ok: false });
        });
      return true;
    }

    area.value = "";
    sendResponse({ ok });
    return false;
  }

  if (msg?.type === "OFFSCREEN_PASTE") {
    area.value = "";
    area.focus();
    area.select();

    let pasted = "";
    let ok = false;
    try {
      ok = document.execCommand("paste");
      pasted = area.value || "";
    } catch {
      ok = false;
    }
    area.value = "";

    if ((!ok || !pasted) && navigator.clipboard?.readText) {
      navigator.clipboard
        .readText()
        .then((txt) => sendResponse({ ok: true, text: txt || "" }))
        .catch(() => sendResponse({ ok: false, text: "" }));
      return true;
    }

    sendResponse({ ok: Boolean(ok || pasted), text: pasted });
    return false;
  }

  return false;
});
```
