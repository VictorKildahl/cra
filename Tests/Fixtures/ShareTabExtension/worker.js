// GitHub #1182: Muse from Meta lets its agent control a tab the way this does. It attaches chrome.debugger to the tab,
// turns on focus emulation and reads the page, then puts the tab in a tab group of its own in the tab's window (only
// when windows.get says the window is normal) and names it. In Chrome every step works. Each answer is a word, so the
// fixture server's log says which step a browser fails.
const word = (promise, ok) => promise.then((v) => (ok ? ok(v) : 'ok'), (e) => 'error');
chrome.runtime.onMessage.addListener((message, sender) => {
  if (message !== 'share' || !sender.tab) return;
  const tabId = sender.tab.id;
  const origin = new URL(sender.tab.url).origin;
  (async () => {
    const answers = [];
    const target = (await chrome.debugger.getTargets()).find((t) => t.tabId === tabId);
    answers.push('attached-' + (target ? target.attached : 'none'));
    answers.push('attach-' + await word(chrome.debugger.attach({ tabId }, '1.3')));
    answers.push('focus-' + await word(chrome.debugger.sendCommand({ tabId }, 'Emulation.setFocusEmulationEnabled', { enabled: true })));
    answers.push('read-' + await word(chrome.debugger.sendCommand({ tabId }, 'Runtime.evaluate', { expression: 'new URL(location.href).searchParams.get("n")', returnByValue: true }),
      (r) => (r.result && r.result.value === 'share' ? 'ok' : 'wrong')));
    const tab = await chrome.tabs.get(tabId);
    // The tab on screen, as Muse looks for it: the last focused normal window, and the active tab there.
    answers.push('focused-' + await word(chrome.windows.getLastFocused({ windowTypes: ['normal'] }),
      (w) => (w.id === tab.windowId ? 'same' : 'other')));
    answers.push('active-' + await word(chrome.tabs.query({ active: true, lastFocusedWindow: true }),
      (tabs) => (tabs.some((t) => t.id === tabId) ? 'same' : tabs.length ? 'other' : 'none')));
    answers.push('current-' + await word(chrome.windows.getCurrent(), (w) => (w.id === tab.windowId ? 'same' : 'other')));
    answers.push('window-' + await word(chrome.windows.get(tab.windowId), (w) => w.type));
    let group = null;
    answers.push('group-' + await word(chrome.tabs.group({ tabIds: [tabId], createProperties: { windowId: tab.windowId } }), (g) => { group = g; return 'ok'; }));
    if (group !== null) {
      answers.push('name-' + await word(chrome.tabGroups.update(group, { title: 'Agent', color: 'blue' })));
      answers.push('in-' + await word(chrome.tabs.get(tabId), (t) => (t.groupId === group ? 'group' : 'none')));
      answers.push('listed-' + (await chrome.tabGroups.query({})).some((g) => g.id === group));
    }
    const send = (method, params = {}) => chrome.debugger.sendCommand({ tabId }, method, params);
    answers.push('page-' + await word(send('Page.enable')));
    let frame = null;
    answers.push('frames-' + await word(send('Page.getFrameTree'), (r) => { frame = r.frameTree.frame.id; return 'ok'; }));
    answers.push('world-' + await word(send('Page.createIsolatedWorld', { frameId: frame, worldName: 'agent' }),
      (r) => (r.executionContextId ? 'ok' : 'none')));
    answers.push('script-' + await word(send('Page.addScriptToEvaluateOnNewDocument', { source: '1', runImmediately: true })));
    const frames = new Promise((resolve) => {
      const listener = (source, method) => {
        if (source.tabId === tabId && method === 'Page.screencastFrame') { chrome.debugger.onEvent.removeListener(listener); resolve('ok'); }
      };
      chrome.debugger.onEvent.addListener(listener);
      setTimeout(() => resolve('none'), 3000);
    });
    answers.push('cast-' + await word(send('Page.startScreencast', { format: 'jpeg', quality: 50, everyNthFrame: 1 })));
    answers.push('frame-' + await frames);
    answers.push('uncast-' + await word(send('Page.stopScreencast')));
    answers.push('input-' + await word(send('Input.setIgnoreInputEvents', { ignore: false })));
    answers.push('webauthn-' + await word(send('WebAuthn.enable', { enableUI: false })));
    answers.push('detach-' + await word(chrome.debugger.detach({ tabId })));
    await fetch(`${origin}/page.html?n=share-${answers.join('-')}`).catch(console.error);
  })();
});
