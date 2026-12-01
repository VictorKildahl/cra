// Controls a/page.html (sw-postmessage-bfcache): takes the page over as soon as it's active.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
