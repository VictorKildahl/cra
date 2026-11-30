// Another worker on the same site (sw-postmessage-bfcache). It answers a page's message `after` ms late, by which
// time the page has gone on and is in the back/forward cache, controlled by a/sw.js, not by this worker.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("message", (e) => {
  const { round, after } = e.data;
  e.waitUntil(new Promise((done) => setTimeout(done, after)).then(() => {
    e.source.postMessage("late");
    return fetch(`/sw-bfcache/posted?round=${round}`, { cache: "no-store" });
  }));
});
