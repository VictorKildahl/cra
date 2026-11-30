// Which tab the extension is told is the user's, as Claude in Chrome's panel asks: the active tab
// of the current and of the last focused window (chrome.tabs.query), and the last
// tabs.onActivated. Each tab is named by its page's ?n=; the panel page itself is "panel".
// `for` is the tab the panel was opened for (its ?tabId=). report(label) starts the questions,
// and the scenario reads `answer` a moment later (cra://debug?sidePanelJS=).
const openedFor = Number(new URLSearchParams(location.search).get('tabId'));
let activated = 'none';
var answer = 'pending';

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
