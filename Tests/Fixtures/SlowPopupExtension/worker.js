// The popup's page loads an image the fixture server answers 5 s late, so Chrome shows the popup about 5 s after the
// click: longer than the 3 s Cra waits for an action that turns out to have no popup.
chrome.runtime.onMessage.addListener(async ({ origin }) => {
  if (!origin) return;
  await chrome.action.setPopup({ popup: `popup.html?slow=${encodeURIComponent(origin)}` });
  fetch(`${origin}/page.html?n=slow-armed`).catch(console.error);
});
