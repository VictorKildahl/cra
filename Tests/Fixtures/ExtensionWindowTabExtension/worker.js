// GitHub #1354: Trezor Connect's popup is a normal window an extension made on a page; Cra shows the page as a tab and
// keeps Chrome's window as the window that tab is in (#1269). From that page the extension opens its USB permissions
// page, an extension page of its own, with tabs.create and no window id, which Chrome puts in the window in front:
// the popup's. That page asks for a USB device.
const settle = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
let origin = null;
let popup = null;

chrome.runtime.onMessage.addListener((message, sender) => {
  if (!sender.tab) return;
  if (message === 'window-tab') {
    origin = new URL(sender.tab.url).origin;
    chrome.windows.create({ type: 'normal', url: `${origin}/page.html?n=window-tab-host` }).then((w) => { popup = w; });
  }
  if (message === 'window-tab-host') {
    (async () => {
      for (let i = 0; i < 30 && popup === null; i++) await settle(100);
      await settle(1000);
      const tab = await chrome.tabs.create({ url: chrome.runtime.getURL('usb.html') });
      const where = popup && tab.windowId === popup.id ? 'popup' : 'other';
      await fetch(`${origin}/page.html?n=window-tab-created-in-${where}`).catch(console.error);
    })();
  }
});
