// Every place chrome.tabs, chrome.tabGroups and chrome.windows speak of a tab's index (#2678). Cra keeps a blank page
// of its own first in Chrome's tab strip; an extension never sees it, so no index may count it.
const moves = [];
const others = [];
const opened = [];
chrome.tabs.onCreated.addListener((tab) => opened.push(`${tab.id}@${tab.index}`));
chrome.tabs.onMoved.addListener((id, info) => moves.push({ id, from: info.fromIndex, to: info.toIndex }));
chrome.tabs.onDetached.addListener((id, info) => others.push(`detached:${info.oldPosition}`));
chrome.tabs.onAttached.addListener((id, info) => others.push(`attached:${info.newPosition}`));

const settle = () => new Promise((resolve) => setTimeout(resolve, 300));
const at = async (id) => (await chrome.tabs.get(id)).index;

// The window's tabs by the end of their address, to read a wrong answer by.
const listed = async (windowId) => (await chrome.tabs.query({ windowId })).map((t) => `${t.id}:${(t.url || t.pendingUrl).slice(-6)}`).join(' ');

// Moves the last tab to `index`: `asked` is where it was told to go, `from`/`to` what onMoved said, `is` where it is.
async function moved(tab, index) {
  const was = await at(tab.id);
  moves.length = 0;
  const answer = await chrome.tabs.move(tab.id, { index });
  await settle();
  const event = moves.find((m) => m.id === tab.id);
  const is = await at(tab.id);
  const right = event && event.from === was && event.to === is && answer.index === is && is === index;
  return `${right ? 'right' : 'wrong'} was=${was} asked=${index} from=${event?.from} to=${event?.to} answer=${answer.index} is=${is}`;
}

const checks = {
  async move(own) {
    const tabs = await chrome.tabs.query({ windowId: own.windowId });
    const last = tabs[tabs.length - 1];
    const first = await moved(last, 0);
    const second = await moved(last, 1);
    const back = await moved(last, tabs.length - 1);
    return `${first} | ${second} | ${back}`;
  },
  async create(own) {
    moves.length = 0;
    opened.length = 0;
    const tab = await chrome.tabs.create({ windowId: own.windowId, index: 1, active: false, url: 'about:blank#made' });
    await settle();
    const is = await at(tab.id);
    const after = await listed(own.windowId);
    await chrome.tabs.remove(tab.id);
    return `${tab.index === 1 && is === 1 ? 'right' : 'wrong'} answer=${tab.index} is=${is} tabs=${after} opened=${opened} moves=${moves.map((m) => `${m.id}:${m.from}>${m.to}`)}`;
  },
  async highlight(own) {
    const index = await at(own.id);
    const window = await chrome.tabs.highlight({ windowId: own.windowId, tabs: index });
    const active = window.tabs.find((t) => t.active);
    return `${active?.id === own.id ? 'right' : 'wrong'} own=${index} active=${active?.index}`;
  },
  async window(own) {
    const listed = (await chrome.windows.get(own.windowId, { populate: true })).tabs;
    const tabs = await chrome.tabs.query({ windowId: own.windowId });
    const same = listed.length === tabs.length && listed.every((t, i) => t.index === i && t.id === tabs[i].id);
    return `${same ? 'right' : 'wrong'} window=${listed.map((t) => t.index)} query=${tabs.map((t) => t.index)}`;
  },
  async group(own) {
    const tabs = await chrome.tabs.query({ windowId: own.windowId });
    const last = tabs[tabs.length - 1];
    const groupId = await chrome.tabs.group({ tabIds: [last.id] });
    await settle();
    await chrome.tabGroups.move(groupId, { index: 1 });
    await settle();
    const is = await at(last.id);
    await chrome.tabs.ungroup([last.id]);
    return `${is === 1 ? 'right' : 'wrong'} is=${is}`;
  },
  // Into a window of its own and back, to index 1.
  async windows(own) {
    const tabs = await chrome.tabs.query({ windowId: own.windowId });
    const last = tabs[tabs.length - 1];
    others.length = 0;
    await chrome.windows.create({ tabId: last.id, focused: false });
    await settle();
    const answer = await chrome.tabs.move(last.id, { windowId: own.windowId, index: 1 });
    await settle();
    const is = await at(last.id);
    const right = others[0] === `detached:${last.index}` && others[others.length - 1] === 'attached:1' && answer.index === 1 && is === 1;
    return `${right ? 'right' : 'wrong'} was=${last.index} answer=${answer.index} is=${is} ${others}`;
  },
};

// One check at a time: on a slow start the next one could begin before the last was done, and move its tabs.
let running = Promise.resolve();
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  running = running.then(() => checks[message.check](sender.tab)).then(
    (result) => reply(`${message.check}: ${result}`), (error) => reply(`${message.check}: error ${error.message}`));
  return true;
});
