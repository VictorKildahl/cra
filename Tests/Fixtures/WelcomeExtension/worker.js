// A welcome page on install (GitHub #1558): Chromium counts a --load-extension extension as installed again each time a
// profile loads it, so this opens in every profile on every launch unless Cra drops it.
chrome.runtime.onInstalled.addListener(({ reason }) => {
  if (reason === 'install') chrome.tabs.create({ url: chrome.runtime.getURL('welcome.html') });
});
