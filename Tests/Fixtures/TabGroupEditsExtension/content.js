if (new URL(location.href).searchParams.get('n') === 'gamma') chrome.runtime.sendMessage('group').catch(console.error);
