// Bitwarden's popup (GitHub #1378): its page takes its 320 px width only outside a tab; in a tab it fills the
// tab's width, so a window sized to the page's own width shrank to a sliver. Bitwarden closes its popup with
// window.close() once it has filled a login; this one does when asked.
chrome.tabs.getCurrent(async (tab) => {
  if (tab) document.documentElement.classList.add('in-tab');
  else document.body.style.width = '320px';
  const { origin, closeSelf, delayedLayout } = await chrome.storage.local.get(['origin', 'closeSelf', 'delayedLayout']);
  if (delayedLayout) setTimeout(() => { document.querySelector('.row').style.height = '120px'; }, 210);
  await fetch(`${origin}/page.html?n=popup-layout-${tab ? 'tab' : 'notab'}`, { mode: 'no-cors' });
  if (closeSelf) setTimeout(() => window.close(), 1500);
});
