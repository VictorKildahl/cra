const action = new URL(location.href).searchParams.get('n');
if (action === 'popup-window' || action === 'popup-fullscreen' || action === 'close-popup' || action === 'badge'
    || action === 'same-icon-twice'
    || action === 'settings-popup-worker' || action === 'settings-popup-runtime' || action === 'settings-popup-close'
    || action === 'open-tab' || action === 'open-tab-window' || action === 'promo-later') {
  chrome.runtime.sendMessage(action).catch(console.error);
}
