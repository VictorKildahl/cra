// What Claude in Chrome's toolbar button does (1.0.109): the panel is the clicked tab's own, with
// that tab's id in its address, and it opens for that tab.
// On the tab named n=late the first click opens panel.html?…&wait=1, a page that leaves Cra's
// question about it unanswered (panel.js), and the next click loads the usual page in its place.
const waited = new Set();
chrome.action.onClicked.addListener((tab) => {
  const wait = /[?&]n=late(&|$)/.test(tab.url ?? '') && !waited.has(tab.id);
  if (wait) waited.add(tab.id);
  const path = `panel.html?tabId=${tab.id}${wait ? '&wait=1' : ''}`;
  chrome.sidePanel.setOptions({ tabId: tab.id, path, enabled: true });
  chrome.sidePanel.open({ tabId: tab.id });
});
