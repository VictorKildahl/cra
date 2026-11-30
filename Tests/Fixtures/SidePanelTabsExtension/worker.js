// What Claude in Chrome's toolbar button does (1.0.109): the panel is the clicked tab's own, with
// that tab's id in its address, and it opens for that tab.
chrome.action.onClicked.addListener((tab) => {
  chrome.sidePanel.setOptions({ tabId: tab.id, path: `panel.html?tabId=${tab.id}`, enabled: true });
  chrome.sidePanel.open({ tabId: tab.id });
});
