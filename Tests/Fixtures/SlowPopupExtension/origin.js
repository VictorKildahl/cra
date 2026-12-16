// The fixture server's origin, for the worker: its port changes with every run. A page opened with ?popupRoute=<route>
// asks for a popup address with that #<route>, as Bitwarden's chrome.action.setPopup({popup: "popup/index.html#/"}) (#1710).
chrome.runtime.sendMessage({ origin: location.origin, route: new URLSearchParams(location.search).get('popupRoute') });
