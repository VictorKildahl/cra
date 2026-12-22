// From the manifest, so it runs also when the registered script is gone and says what else is.
chrome.runtime.sendMessage('state').then((state) => { document.documentElement.dataset.state = state; });
