chrome.tabGroups.onUpdated.addListener(async (group) => {
  if (group.title !== 'Bare') return;
  const tabs = await chrome.tabs.query({ groupId: group.id });
  const addresses = tabs.filter((tab) => tab.url || tab.pendingUrl).length, titles = tabs.filter((tab) => tab.title).length;
  // A new tab needs no permission, as a request to the server would.
  await chrome.tabs.create({ url: `http://127.0.0.1:47164/page.html?n=bare-${tabs.length}-${addresses}-${titles}` });
});
