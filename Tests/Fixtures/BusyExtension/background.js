// A request whose address holds "cra-held" waits 35 seconds for this listener's answer, and keeps the background
// page's only thread busy meanwhile, as a hung extension does.
chrome.webRequest.onBeforeRequest.addListener(
  details => {
    if (details.url.includes("cra-held")) {
      const end = Date.now() + 35000;
      while (Date.now() < end);
    }
    return {};
  },
  { urls: ["http://127.0.0.1/*"] },
  ["blocking"]
);
