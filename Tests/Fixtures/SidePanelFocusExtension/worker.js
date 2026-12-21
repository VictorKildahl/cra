chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true });
chrome.commands.onCommand.addListener(async (command, tab) => {
  if (command === 'open-panel' && tab?.id != null) {
    await chrome.sidePanel.open({ tabId: tab.id });
  }
});
