// A fixture page opened with ?native=<label> asks the worker to connect, and hands it the page's origin to report to.
const label = new URLSearchParams(location.search).get('native');
if (label) chrome.runtime.sendMessage({ type: 'connect', label, origin: location.origin });
