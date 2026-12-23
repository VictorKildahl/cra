// Set up on install and never again: what is gone at the next launch was cleared by the browser (GitHub #2402).
chrome.runtime.onInstalled.addListener(async () => {
  const { installs = 0 } = await chrome.storage.local.get('installs');
  await chrome.storage.local.set({ installs: installs + 1 });
  if (installs) return;
  await chrome.scripting.registerContentScripts([
    { id: 'kept', js: ['content.js'], matches: ['http://127.0.0.1/*'], persistAcrossSessions: true },
  ]);
  await chrome.alarms.create('kept', { delayInMinutes: 600 });
  await chrome.declarativeNetRequest.updateEnabledRulesets({ enableRulesetIds: ['kept'] });
});

// storage.session is empty at each launch, so this counts the events of this one.
chrome.runtime.onStartup.addListener(async () => {
  const { startups = 0 } = await chrome.storage.session.get('startups');
  await chrome.storage.session.set({ startups: startups + 1 });
});

chrome.runtime.onMessage.addListener((_, __, reply) => {
  Promise.all([chrome.storage.local.get('installs'), chrome.alarms.get('kept'), chrome.storage.session.get('startups'),
    chrome.declarativeNetRequest.getEnabledRulesets()])
    .then(([{ installs = 0 }, alarm, { startups = 0 }, lists]) =>
      reply(`installs=${installs} alarm=${alarm ? 'yes' : 'no'} lists=${lists.length ? 'yes' : 'no'} startups=${startups}`));
  return true;
});
