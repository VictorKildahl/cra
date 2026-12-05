// Locked: no popup, so the button's click comes here (1Password: setPopup("") until its app is connected).
const lock = () => chrome.action.setPopup({ popup: '' });
chrome.runtime.onInstalled.addListener(lock);
chrome.runtime.onStartup.addListener(lock);
lock();
chrome.action.onClicked.addListener((tab) => {
  const origin = new URL(tab.url).origin;
  const report = (step) => fetch(`${origin}/page.html?n=unlock-${step}`).catch(console.error);
  report('clicked');
  // "Unlocked" a moment later: the popup comes back and opens on its own (1Password's openPopupOnUnlock).
  setTimeout(async () => {
    let result = 'opened';
    try {
      // 1Password's popup needs the vault it just unlocked before its page finishes loading: here an image the fixture
      // server answers 4 s late keeps the page loading, and Chrome shows a popup only once its page has loaded.
      await chrome.action.setPopup({ popup: `popup.html?slow=${encodeURIComponent(origin)}` });
      await chrome.action.openPopup();
    } catch (e) {
      result = 'error-' + String(e.message || e).toLowerCase().replace(/[^a-z]+/g, '-');
    }
    await report(result);
    lock();
  }, 3000);
});
