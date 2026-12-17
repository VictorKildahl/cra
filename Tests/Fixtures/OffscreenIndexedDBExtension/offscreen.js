// A connection that never closes, and a second one asking for a newer version: the first gets a versionchange event
// it ignores, so its frame holds a lock that blocks the other (Chrome's HoldingBlockingIDBLockHandle) until it goes.
// The document's address says how far it got, for Target.getTargets: #blocked once the newer version waits.
const first = indexedDB.open("cra-fixture-" + Date.now(), 1);
first.onupgradeneeded = () => first.result.createObjectStore("s");
first.onsuccess = () => {
  location.hash = "open";
  const newer = indexedDB.open(first.result.name, 2);
  newer.onblocked = () => { location.hash = "blocked"; };
};
