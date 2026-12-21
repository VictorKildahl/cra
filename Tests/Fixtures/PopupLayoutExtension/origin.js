// Where the fixture server is, for the popup to report to, and whether the popup closes itself once it has
// (a page whose address has "closeself" in it says so), and whether it reports the keys its page gets ("keys").
chrome.storage.local.set({ origin: location.origin, closeSelf: location.search.includes('closeself'), delayedLayout: location.search.includes('delayedlayout'), keys: location.search.includes('keys') });
