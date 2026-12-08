// GitHub #578: an extension makes a normal window on about:blank and goes on using its id, as BrowserSkill's
// Agent Window does. In Chrome the id names a window until the extension (or the user) closes it. Cra keeps
// the window out of sight, but the id has to keep working: windows.get finds it, windows.getAll lists it,
// tabs.create puts a tab in it, tabs.query finds that tab there and windows.remove closes it (onRemoved fires).
// A normal window on a page is the other case: its page becomes a Cra tab, and Chrome's window stays as the window
// that tab is in until the tab closes (#1269).
const settle = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The tab the adopted page runs in, as its content script reports it.
let adoptedTab = null;

chrome.runtime.onMessage.addListener((message, sender) => {
  if (message === 'adopted' && sender.tab) adoptedTab = sender.tab.id;
  if (message !== 'normal-window' || !sender.tab) return;
  const origin = new URL(sender.tab.url).origin;
  (async () => {
    const answers = [];
    let removed = false;
    let blank = null;
    chrome.windows.onRemoved.addListener((id) => {
      if (blank && id === blank.id) removed = true;
    });
    blank = await chrome.windows.create({ type: 'normal', focused: false, url: 'about:blank' });
    // Past the bridge's look at the window's pages, which ran right after Chrome made it.
    await settle(1000);
    answers.push('get-' + await chrome.windows.get(blank.id).then((w) => (w.id === blank.id ? 'ok' : 'other'), () => 'missing'));
    answers.push('listed-' + (await chrome.windows.getAll()).some((w) => w.id === blank.id));
    const tab = await chrome.tabs.create({ windowId: blank.id, url: `${origin}/page.html?n=in-window`, active: true })
      .then((t) => (t.windowId === blank.id ? 'ok' : 'elsewhere'), () => 'error');
    answers.push('tab-' + tab);
    answers.push('query-' + (await chrome.tabs.query({ windowId: blank.id })).length);
    answers.push('remove-' + await chrome.windows.remove(blank.id).then(() => 'ok', () => 'error'));
    for (let i = 0; i < 30 && !removed; i++) await settle(100);
    answers.push('removed-' + removed);

    // GitHub #1269: the window stays, unseen, and lists the tab its page runs in, which Cra shows as one of its own
    // tabs. An extension that finds its tab by the window's id (Trezor Connect's) looks it up there; the page's own
    // tab id (from its content script) has to be the one tabs.query gives. Closing that tab closes the window.
    // Focused, as Trezor Connect's: Chrome shows the window and attaches its page to it before Cra takes the page, which
    // switched the page's own drawing off for good (white tab on 0.1.67).
    const page = await chrome.windows.create({ type: 'normal', url: `${origin}/page.html?n=adopted` });
    chrome.windows.onRemoved.addListener((id) => {
      if (id === page.id) fetch(`${origin}/page.html?n=adopted-window-removed`).catch(console.error);
    });
    for (let i = 0; i < 30 && adoptedTab === null; i++) await settle(100);
    await settle(1000);
    answers.push('adopted-' + await chrome.windows.get(page.id).then(() => 'open', () => 'closed'));
    const inWindow = await chrome.tabs.query({ windowId: page.id });
    answers.push('tabs-' + inWindow.length);
    answers.push('url-' + (inWindow.length && inWindow[0].url.includes('n=adopted') ? 'ok' : 'other'));
    answers.push('same-' + (inWindow.length > 0 && inWindow[0].id === adoptedTab));
    await fetch(`${origin}/page.html?n=normal-window-${answers.join('-')}`).catch(console.error);
  })();
});
