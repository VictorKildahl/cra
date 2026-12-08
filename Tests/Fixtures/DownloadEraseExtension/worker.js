// A download manager extension takes a download over: it cancels Chrome's download and erases it from Chrome's
// list (chrome.downloads.cancel, then chrome.downloads.erase), as Free Download Manager's does (GitHub #1382).
// Chrome's own list is then clean, and Cra's must be too: no "Cancelled" row left in the tray or Library.
chrome.downloads.onCreated.addListener(async (item) => {
  await chrome.downloads.cancel(item.id).catch(() => {});
  await chrome.downloads.erase({ id: item.id }).catch(() => {});
});
