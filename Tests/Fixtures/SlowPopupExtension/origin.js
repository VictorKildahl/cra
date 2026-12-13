// The fixture server's origin, for the worker: its port changes with every run.
chrome.runtime.sendMessage({ origin: location.origin });
