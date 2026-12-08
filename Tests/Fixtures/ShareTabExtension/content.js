if (new URL(location.href).searchParams.get('n') === 'share') chrome.runtime.sendMessage('share').catch(console.error);
