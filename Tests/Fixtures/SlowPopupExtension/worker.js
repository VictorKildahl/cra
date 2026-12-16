// The popup's page loads an image the fixture server answers 5 s late, so Chrome shows the popup about 5 s after the
// click: longer than the 3 s Cra waits for an action that turns out to have no popup. With a route the popup's address
// ends in #<route>, as Bitwarden's does once it has set its popup to "popup/index.html#/" (#1710).
chrome.runtime.onMessage.addListener(async ({ origin, route }) => {
  if (!origin) return;
  const fragment = route ? `#${route}` : '';
  await chrome.action.setPopup({ popup: `popup.html?slow=${encodeURIComponent(origin)}${fragment}` });
  fetch(`${origin}/page.html?n=slow-armed${route ? '-route' : ''}`).catch(console.error);
});
