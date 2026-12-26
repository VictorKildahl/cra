const pages = 'http://127.0.0.1/*';
const name = (tab) => new URL(tab.url).searchParams.get('n');

async function report(heard) {
  const [tab] = await chrome.tabs.query({ url: pages });
  await fetch(`${new URL(tab.url).origin}/page.html?n=heard-${heard}`);
}

chrome.tabGroups.onUpdated.addListener((group) => report(`${group.title}-${group.color}`).catch(console.error));
chrome.tabGroups.onRemoved.addListener(() => report('closed').catch(console.error));
chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (change.groupId === undefined) return;
  report(`${change.groupId === chrome.tabGroups.TAB_GROUP_ID_NONE ? 'out' : 'in'}-${name(tab)}`).catch(console.error);
});

chrome.runtime.onMessage.addListener((message) => {
  if (message !== 'group') return;
  (async () => {
    const tabs = (await chrome.tabs.query({ url: pages })).filter((tab) => ['gamma', 'beta'].includes(name(tab)));
    const group = await chrome.tabs.group({ tabIds: tabs.map((tab) => tab.id) });
    await chrome.tabGroups.update(group, { title: 'Agent', color: 'orange' });
  })().catch(console.error);
});
