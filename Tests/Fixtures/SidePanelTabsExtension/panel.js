// Which tab the extension is told is the user's, as Claude in Chrome's panel asks: the active tab
// of the current and of the last focused window (chrome.tabs.query), and the last
// tabs.onActivated. Each tab is named by its page's ?n=; the panel page itself is "panel".
// `for` is the tab the panel was opened for (its ?tabId=). report(label) starts the questions,
// and the scenario reads `answer` a moment later (cra://debug?sidePanelJS=).
const openedFor = Number(new URLSearchParams(location.search).get('tabId'));
let activated = 'none';
var answer = 'pending';

// panel.html?…&wait=1: Cra's question about this page, chrome.sidePanel.getOptions({}) asked once
// it has loaded, gets no answer while the page lives, so the next page loads while it waits and
// the question fails as this page goes. Any other page answers it. `asked` says whether Cra has
// asked this page.
var asked = 'no';
if (new URLSearchParams(location.search).has('wait')) {
  chrome.sidePanel.getOptions = () => {
    asked = 'waits';
    return new Promise(() => {});
  };
} else {
  const getOptions = chrome.sidePanel.getOptions.bind(chrome.sidePanel);
  chrome.sidePanel.getOptions = (options) => {
    asked = 'answers';
    return getOptions(options);
  };
}

function tabName(tab) {
  if (!tab) return 'none';
  const url = tab.url || tab.pendingUrl || '';
  if (url.startsWith('chrome-extension:')) return 'panel';
  try {
    return new URL(url).searchParams.get('n') || 'other';
  } catch {
    return 'other';
  }
}

chrome.tabs.onActivated.addListener(async ({ tabId }) => {
  activated = tabName(await chrome.tabs.get(tabId).catch(() => null));
});

function report(label) {
  answer = 'pending';
  (async () => {
    const [current] = await chrome.tabs.query({ active: true, currentWindow: true });
    const [last] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    const own = await chrome.tabs.get(openedFor).catch(() => null);
    answer = `${label} for=${tabName(own)} current=${tabName(current)} last=${tabName(last)} activated=${activated}`;
  })().catch((error) => {
    answer = `${label} error=${error.message}`;
  });
  return label;
}

// setButton(true) makes the toolbar button toggle the panel, as MetaMask's does (setPanelBehavior
// with openPanelOnActionClick), and gives the tab named n=second a panel page of its own, as a
// click there would. setButton(false) puts the button back. The scenario reads `button` after.
var button = 'none';

function setButton(toggles) {
  button = 'pending';
  (async () => {
    if (toggles) {
      const second = (await chrome.tabs.query({})).find((tab) => tabName(tab) === 'second');
      await chrome.sidePanel.setOptions({ tabId: second.id, path: `panel.html?tabId=${second.id}`, enabled: true });
    }
    await chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: toggles });
    button = toggles ? 'toggles' : 'opens';
  })().catch((error) => {
    button = `error=${error.message}`;
  });
  return 'set';
}
