// Claude in Chrome signs its panel's dictation socket with a session rule limited to requests of no tab
// (tabIds: [TAB_ID_NONE]), which a side panel's are in Chrome (#2534). The scenario calls ask() with its server and
// reads `signed`: the page's title with the rule's user, or 401 when the rule missed the panel's request.
var signed = 'pending';
function ask(origin) {
  (async () => {
    await chrome.declarativeNetRequest.updateSessionRules({
      removeRuleIds: [1],
      addRules: [{
        id: 1,
        action: { type: 'modifyHeaders', requestHeaders: [{ header: 'Authorization', operation: 'set', value: `Basic ${btoa('panel:x')}` }] },
        condition: { urlFilter: '/auth', resourceTypes: ['xmlhttprequest'], tabIds: [chrome.tabs?.TAB_ID_NONE ?? -1] },
      }],
    });
    const answer = await fetch(`${origin}/auth`, { credentials: 'omit' });
    signed = (await answer.text()).match(/<title>(.*)<\/title>/)[1];
  })().catch((error) => { signed = String(error); });
  return 'asked';
}
