if (new URL(location.href).searchParams.get('n') === 'gamma') chrome.runtime.sendMessage('group').catch(console.error);
addEventListener('message', (event) => {
  if (String(event.data).startsWith('ask-')) chrome.runtime.sendMessage(event.data).catch(console.error);
});
