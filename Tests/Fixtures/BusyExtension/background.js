// A request whose address holds "cra-held" waits 35 seconds for this listener's answer, and keeps the background
// page's only thread busy meanwhile, as a hung extension does. "cra-hung" is one that never comes back by itself.
chrome.webRequest.onBeforeRequest.addListener(
  details => {
    const seconds = details.url.includes("cra-held") ? 35 : details.url.includes("cra-hung") ? 600 : 0;
    if (seconds) {
      const end = Date.now() + seconds * 1000;
      while (Date.now() < end);
    }
    return {};
  },
  { urls: ["http://127.0.0.1/*"] },
  ["blocking"]
);
