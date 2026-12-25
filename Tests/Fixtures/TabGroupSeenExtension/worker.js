const pages = 'http://127.0.0.1/*';
const n = (tab) => new URL(tab.url || 'about:blank').searchParams.get('n');
// A fixture page by its ?n=, only while the extension reads its title too; any other tab is "other".
const name = (tab) => (n(tab) && tab.title === `Fixture ${n(tab)}` ? n(tab) : 'other');
const names = (tabs) => tabs.map(name).sort().join('.') || 'none';

async function report(said) {
  const [tab] = await chrome.tabs.query({ url: pages });
  await fetch(`${new URL(tab.url).origin}/page.html?n=${said}`, { cache: 'no-store' });
}

async function group() {
  const tabs = (await chrome.tabs.query({ url: pages })).filter((tab) => ['gamma', 'beta'].includes(n(tab)));
  const id = await chrome.tabs.group({ tabIds: tabs.map((tab) => tab.id) });
  await chrome.tabGroups.update(id, { title: 'Agent', color: 'orange' });
}

async function answer(label) {
  const [agent] = await chrome.tabGroups.query({ title: 'Agent' });
  const inside = await chrome.tabs.query({ groupId: agent.id });
  const beside = (await chrome.tabs.query({})).filter((tab) => tab.groupId !== agent.id);
  await report(`seen-${label}-${names(inside)}-beside-${names(beside)}`);
}

// The scenario waits for this before it opens a page, so that each page gets the content script.
chrome.runtime.onInstalled.addListener(() => fetch('http://127.0.0.1:47164/page.html?n=ready', { cache: 'no-store' }));

chrome.runtime.onMessage.addListener((message) => {
  (message === 'group' ? group() : answer(message.slice('ask-'.length))).catch(console.error);
});

// The index the event gives and the tab's own, for the scenario's server.log. Nothing checks them.
chrome.tabs.onMoved.addListener(async (id, { toIndex }) => {
  const tab = await chrome.tabs.get(id);
  await report(`moved-${n(tab)}-to-${toIndex}-at-${tab.index}`);
});
