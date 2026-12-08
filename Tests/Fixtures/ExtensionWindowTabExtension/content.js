const n = new URL(location.href).searchParams.get('n');
if (n === 'window-tab' || n === 'window-tab-host') {
  chrome.runtime.sendMessage(n).catch(console.error);
}
