// Cra's spare page (SparePages): made ahead for the next tab, with no address, and hidden from
// extensions until a tab takes it. The toolbar button opens
// <page>?n=tabs-<n>-blank-<n>-windows-<n>: every tab chrome.tabs.query reports, those of them with
// no address (url and pendingUrl empty or about:blank), and every window chrome.windows.getAll does.
chrome.action.onClicked.addListener(async (tab) => {
  const origin = new URL(tab.url).origin;
  const tabs = await chrome.tabs.query({});
  const blank = tabs.filter((t) => !(t.url || t.pendingUrl) || (t.url || t.pendingUrl) === 'about:blank').length;
  const windows = await chrome.windows.getAll({});
  await chrome.tabs.create({ url: `${origin}/page.html?n=tabs-${tabs.length}-blank-${blank}-windows-${windows.length}` });
});

// What a tab manager's memory saver does (VertiTab, #811): mark a tab discardable and discard it. The page asks for
// the tab whose address ends in ?n=<n>; the answer is `discard <n>: discarded` or `discard <n>: refused (<error>)`.
async function discardTab(n) {
  const tabs = await chrome.tabs.query({});
  const tab = tabs.find((t) => new URL(t.url || t.pendingUrl || 'about:blank').searchParams.get('n') === n);
  if (!tab) return `discard ${n}: no such tab`;
  try {
    await chrome.tabs.update(tab.id, { autoDiscardable: true });
    const discarded = await chrome.tabs.discard(tab.id);
    return `discard ${n}: ${discarded?.discarded ? 'discarded' : 'not discarded'}`;
  } catch (error) {
    return `discard ${n}: refused (${error.message})`;
  }
}

// What Surfingkeys does for r and x (#1854): take its own tab's index into chrome.tabs.query's list of its window.
// Answers `index <label>: at=<n of the tab at that place> query=<n of the tab query({index}) finds> contiguous=<1|0>`.
async function indexCheck(label, sender) {
  const tabs = await chrome.tabs.query({ windowId: sender.tab.windowId });
  const n = (t) => (t?.url ? new URL(t.url).searchParams.get('n') : 'missing');
  const byIndex = await chrome.tabs.query({ windowId: sender.tab.windowId, index: sender.tab.index });
  const contiguous = tabs.every((t, i) => t.index === i) ? 1 : 0;
  return `index ${label}: at=${n(tabs[sender.tab.index])} query=${n(byIndex[0])} contiguous=${contiguous}`;
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message?.type === 'index' && sender.tab) {
    indexCheck(message.label, sender).then(reply, (error) => reply(`index ${message.label}: error ${error.message}`));
    return true;
  }
  if (message?.type === 'discard') {
    discardTab(message.n).then(reply, (error) => reply(`discard ${message.n}: error ${error.message}`));
    return true;
  }
  if (message?.type !== 'context' || !sender.tab) return;
  (async () => {
    if (message.label === 'background') {
      await chrome.tabs.create({ url: `${new URL(sender.tab.url).origin}/extension-context.html?n=unselected`, active: false });
    }
    const byId = await chrome.tabs.query({ active: true, windowId: chrome.windows.WINDOW_ID_CURRENT });
    const current = await chrome.tabs.query({ active: true, currentWindow: true });
    const last = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    const window = await chrome.windows.get(sender.tab.windowId);
    const page = new URL(sender.tab.url).searchParams.get('n');
    const active = byId[0]?.url ? new URL(byId[0].url).searchParams.get('n') : 'missing';
    return `${message.label} current=${byId[0]?.id === sender.tab.id} currentWindow=${current[0]?.id === sender.tab.id} last=${last[0]?.id === sender.tab.id} type=${window.type} page=${page} active=${active}`;
  })().then(reply, (error) => reply(`error: ${error.message}`));
  return true;
});
