// Bitwarden registers its passkey page script at run time, in the page's main world (fido2-page-script.js).
async function register() {
  try {
    await chrome.scripting.unregisterContentScripts({ ids: ["cra-passkey-main"] }).catch(() => {});
    await chrome.scripting.registerContentScripts([{
      id: "cra-passkey-main", matches: ["<all_urls>"], js: ["dynamic-main.js"],
      runAt: "document_start", world: "MAIN", allFrames: true, persistAcrossSessions: false
    }]);
  } catch (e) { console.error("cra passkey fixture: register failed", e); }
}
chrome.runtime.onInstalled.addListener(register);
chrome.runtime.onStartup.addListener(register);
// The vault: the isolated script asks for the page's credential, and the extension answers it. Bitwarden reads who
// asked from the sender (its tab, frame and origin) and the tab itself, to match the site and place its prompt.
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (!message || message.kind !== "cra-passkey-get") return;
  const answer = (tabURL, popup) => reply({ id: ["from-extension", "tab=" + (sender.tab ? "yes" : "none"), "frame=" + sender.frameId,
                                                "origin=" + (sender.origin === new URL(sender.url).origin ? "page" : String(sender.origin)),
                                                "tabURL=" + (tabURL === sender.url ? "page" : String(tabURL))]
                                                .concat(popup ? ["popup=" + popup] : []).join(";") });
  if (!sender.tab) { answer("none"); return; }
  // The page asks for Bitwarden's popout too with ?popout (extension-passkey-popout).
  chrome.tabs.get(sender.tab.id).then((tab) => message.popout ? popout(tab).then((popup) => answer(tab.url, popup)) : answer(tab.url),
                                      (error) => answer("error"));
  return true;
});

// Bitwarden shows the passkeys in a popout window (BrowserPopupUtils.openPopout): a popup placed from the asking tab's
// window, near its top right corner. Its session waits for the popout's page to say it is ready, and if the window is
// removed while the user picks, it gives the request back to the browser, which on a Mac is macOS's passkey sheet.
// The answer says what became of the popout: "stayed" when it opened, its page ran and it was still there 1.5 s later.
async function popout(tab) {
  let created;
  try {
    const sender = await chrome.windows.get(tab.windowId);
    const width = 380;
    created = await chrome.windows.create({ type: "popup", focused: true, width, height: 570,
                                            left: sender.left + sender.width - width - 15, top: sender.top + 90,
                                            url: chrome.runtime.getURL("picker.html") });
  } catch (error) {
    console.error("cra passkey fixture: popout failed", error);
    return "failed";
  }
  let removed = false;
  const onRemoved = (id) => { if (id === created.id) removed = true; };
  chrome.windows.onRemoved.addListener(onRemoved);
  const ready = await new Promise((resolve) => {
    const timer = setTimeout(() => { chrome.runtime.onMessage.removeListener(listen); resolve(false); }, 8000);
    const listen = (message) => {
      if (!message || message.kind !== "cra-passkey-picker-ready") return;
      clearTimeout(timer);
      chrome.runtime.onMessage.removeListener(listen);
      resolve(true);
    };
    chrome.runtime.onMessage.addListener(listen);
  });
  await new Promise((resolve) => setTimeout(resolve, 1500));
  chrome.windows.onRemoved.removeListener(onRemoved);
  const result = removed ? (ready ? "removed-after-ready" : "removed") : (ready ? "stayed" : "never-ready");
  if (!removed) await chrome.windows.remove(created.id).catch(() => {});
  return result;
}
