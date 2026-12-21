// Bitwarden's popup (GitHub #1378): its page takes its 320 px width only outside a tab; in a tab it fills the
// tab's width, so a window sized to the page's own width shrank to a sliver. Bitwarden closes its popup with
// window.close() once it has filled a login; this one does when asked.
chrome.tabs.getCurrent(async (tab) => {
  if (tab) document.documentElement.classList.add('in-tab');
  else document.body.style.width = '320px';
  const { origin, closeSelf, delayedLayout, keys } = await chrome.storage.local.get(['origin', 'closeSelf', 'delayedLayout', 'keys']);
  if (delayedLayout) setTimeout(() => { document.querySelector('.row').style.height = '120px'; }, 210);
  // Each key the page gets loads a fixture page naming it, as 1Password's takes Return on the login it has picked. The
  // first Esc is the page's own (preventDefault), as a popup that empties its search field on Esc keeps it.
  if (keys) {
    let keptEscape = false;
    addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && !keptEscape) { keptEscape = true; e.preventDefault(); }
      fetch(`${origin}/page.html?n=popup-layout-key-${e.key.toLowerCase()}${e.defaultPrevented ? '-kept' : ''}`, { mode: 'no-cors' });
    });
  }
  await fetch(`${origin}/page.html?n=popup-layout-${tab ? 'tab' : 'notab'}`, { mode: 'no-cors' });
  if (closeSelf) setTimeout(() => window.close(), 1500);
});
