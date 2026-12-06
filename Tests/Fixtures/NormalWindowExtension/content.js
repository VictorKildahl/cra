const n = new URL(location.href).searchParams.get('n');
if (n === 'normal-window' || n === 'adopted') {
  chrome.runtime.sendMessage(n).catch(console.error);
}
