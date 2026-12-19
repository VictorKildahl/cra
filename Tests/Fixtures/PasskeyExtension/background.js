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
  const answer = (tabURL) => reply({ id: ["from-extension", "tab=" + (sender.tab ? "yes" : "none"), "frame=" + sender.frameId,
                                         "origin=" + (sender.origin === new URL(sender.url).origin ? "page" : String(sender.origin)),
                                         "tabURL=" + (tabURL === sender.url ? "page" : String(tabURL))].join(";") });
  if (!sender.tab) { answer("none"); return; }
  chrome.tabs.get(sender.tab.id).then((tab) => answer(tab.url), (error) => answer("error"));
  return true;
});
