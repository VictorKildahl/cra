if (new URL(location.href).searchParams.get('n') === 'group') chrome.runtime.sendMessage('group').catch(console.error);
