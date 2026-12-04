// A popup that asks with alert() a moment after it opens, as a popup's button that confirms something does. Each
// step loads a fixture page the scenario waits for: ?n=popup-alert-asking before the alert, ?n=popup-alert-answered
// once it's gone.
(async () => {
  const { origin } = await chrome.storage.local.get('origin');
  const step = (n) => fetch(`${origin}/page.html?n=popup-alert-${n}`, { mode: 'no-cors' }).catch(() => {});
  await new Promise((done) => setTimeout(done, 1000));
  await step('asking');
  alert('Alert from the popup');
  await step('answered');
})();
