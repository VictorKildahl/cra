// Dashlane's device check (GitHub #292): open a page with tabs.create, wait for the returned
// tab to finish loading, then talk to that tab by its id. In Chrome and Arc the returned id is
// the tab that loads the page. The toolbar button runs it, and the answer opens as a tab of its
// own: <page>?n=answer-loaded-<bool>-get-<found|missing>-created-<n>, n being how many tabs
// tabs.onCreated announced for the one tabs.create (Chrome: 1).
chrome.action.onClicked.addListener(async (tab) => {
  const origin = new URL(tab.url).origin;
  let created = 0;
  const count = () => { created += 1; };
  chrome.tabs.onCreated.addListener(count);
  // Listening before tabs.create: on a slow Mac the page can finish loading before the worker runs again
  // after the await, and a listener added then never hears it (GitHub's virtual Mac, Nightly 48131039272).
  const complete = new Set();
  let heard = () => {};
  const update = (id, info) => { if (info.status === 'complete') { complete.add(id); heard(); } };
  chrome.tabs.onUpdated.addListener(update);
  const opened = await chrome.tabs.create({ url: origin + '/page.html?n=opened' });
  const loaded = await new Promise((resolve) => {
    const timer = setTimeout(() => resolve(false), 5000);
    heard = () => { if (complete.has(opened.id)) { clearTimeout(timer); resolve(true); } };
    heard();
  });
  chrome.tabs.onUpdated.removeListener(update);
  chrome.tabs.onCreated.removeListener(count);
  const found = await chrome.tabs.get(opened.id).then(() => 'found', () => 'missing');
  await chrome.tabs.create({ url: `${origin}/page.html?n=answer-loaded-${loaded}-get-${found}-created-${created}` });
});

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  // GitHub #653: Tampermonkey's popup buttons send the worker a "buttonPress" and close the popup on its answer.
  if (message === 'button-press' && !sender.tab) { reply(true); return; }
  if (message === 'open-options-tab' && !sender.tab) {
    chrome.tabs.create({ url: chrome.runtime.getURL('options.html') }).then(() => reply(true), () => reply(false));
    return true;
  }
  if (!sender.tab) return;
  // GitHub #1792: Browsec's sale page. Asked from a page in one space, the worker opens a page on its own 6 s later, a
  // tab of no window and no opener, as a promotion does, by which time the scenario is in another space.
  if (message === 'promo-later') {
    const url = new URL(sender.tab.url).origin + '/page.html?n=promo';
    setTimeout(() => chrome.tabs.create({ url }).catch(console.error), 6000);
    reply(true);
    return;
  }
  // GitHub #1066: Imagus Reborn opens a hovered picture next to the page it is on, by the page's tab (no window named),
  // or in the page's own window. From an incognito page it opens there.
  if (message === 'open-tab' || message === 'open-tab-window') {
    const url = new URL(sender.tab.url).origin + '/page.html?n=opened-' + message;
    const options = message === 'open-tab' ? { url, index: sender.tab.index + 1, openerTabId: sender.tab.id } : { url, windowId: sender.tab.windowId };
    chrome.tabs.create(options).then(() => reply(true), (e) => { console.error(e); reply(false); });
    return true;
  }
  let action;
  if (message === 'popup-window') {
    action = chrome.windows.create({ url: chrome.runtime.getURL('popup.html'), type: 'popup', width: 400, height: 300 });
  } else if (message === 'popup-fullscreen') {
    action = chrome.windows.getAll({ windowTypes: ['popup'] }).then((windows) =>
      Promise.all(windows.map((window) => chrome.windows.update(window.id, { state: 'fullscreen' }))));
  } else if (message === 'badge') {
    // GitHub #106: what an extension sets on its toolbar action reaches Cra's button.
    action = Promise.all([chrome.action.setBadgeText({ text: '7' }), chrome.action.setTitle({ title: 'Seven' })]);
  } else if (message === 'same-icon-twice') {
    const origin = new URL(sender.tab.url).origin;
    const makeIcon = () => {
      const bytes = new Uint8ClampedArray(16 * 16 * 4);
      for (let i = 0; i < bytes.length; i += 4) {
        bytes[i] = 20;
        bytes[i + 1] = 120;
        bytes[i + 2] = 220;
        bytes[i + 3] = 255;
      }
      return { 16: new ImageData(bytes, 16, 16) };
    };
    const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    action = chrome.action.setIcon({ imageData: makeIcon() })
      .then(() => pause(400))
      .then(() => chrome.action.setIcon({ imageData: makeIcon() }))
      .then(() => pause(400))
      .then(() => chrome.action.setIcon({ imageData: makeIcon() }))
      .then(() => fetch(`${origin}/page.html?n=same-icon-done`, { mode: 'no-cors' }));
  } else if (message === 'settings-popup-worker' || message === 'settings-popup-runtime' || message === 'settings-popup-close') {
    // GitHub #626, #631: the toolbar button shows a popup whose Settings opens the options page. Each step
    // asks the fixture server for page.html?n=settings-<step>-<how>, which a scenario waits for.
    const how = message.slice('settings-popup-'.length);
    const origin = new URL(sender.tab.url).origin;
    action = chrome.storage.session.set({ settings: { how, origin } })
      .then(() => chrome.action.setPopup({ popup: 'settings-popup.html' }))
      .then(() => fetch(`${origin}/page.html?n=settings-set-${how}`, { mode: 'no-cors' }));
  } else if (message === 'close-popup') {
    action = chrome.windows.getAll({ windowTypes: ['popup'] }).then((windows) =>
      Promise.all(windows.map((window) => chrome.windows.remove(window.id))));
  } else {
    return;
  }
  action.then(() => reply(true), (error) => { console.error(error); reply(false); });
  return true;
});
