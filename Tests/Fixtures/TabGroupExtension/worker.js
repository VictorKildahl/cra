// Once for the extension's life: the page loads again after a relaunch, and a second group would hide whether the first
// one kept its icon.
chrome.runtime.onMessage.addListener((message, sender) => {
  if (message !== 'group' || !sender.tab) return;
  (async () => {
    if ((await chrome.storage.local.get('grouped')).grouped) return;
    await chrome.storage.local.set({ grouped: true });
    const group = await chrome.tabs.group({ tabIds: [sender.tab.id] });
    await chrome.tabGroups.update(group, { title: 'Agent', color: 'orange' });
  })().catch(console.error);
});
