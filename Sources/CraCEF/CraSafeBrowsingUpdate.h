// When the first Safe Browsing list update after a launch goes out (#1444). Plain C with no Chrome dependency, so
// scripts/test-safe-browsing-update.sh tests it on its own; engine/chromium/patches/safe-browsing-launch-update.patch
// calls it from Chrome's update scheduling (apply.sh copies this file to the checkout's cra/).
//
// Every Cra shares one Google API key and its daily quota of list updates (docs/release.md, Safe Browsing). While Cra
// runs, updates are a day apart (safe-browsing-update-interval.patch); Chrome also updates 1-5 minutes after every
// launch, so each relaunch cost one more. Cra keeps the time of the last successful update, and a launch within a day
// of it waits for the rest of that day instead.
#pragma once

#include <stdint.h>

// How long apart updates are, and how fresh lists must be for a launch to skip its own update.
static const int64_t kCraSafeBrowsingUpdateEveryMs = 24LL * 60 * 60 * 1000;

// The wait before the first update after a launch, in milliseconds. `launchDelayMs` is Chrome's own (1-5 minutes),
// `nowMs` and `lastUpdateMs` are milliseconds since 1970; `lastUpdateMs` is 0 when no update is known. An unknown
// update, or one after `nowMs` (the clock went back), can't be trusted, so the launch updates as Chrome does. So does
// a launch with a list that has nothing to check against (`listMissing`: a store just reset after a bad checksum, or
// one that never updated), as the time says nothing about it.
static inline int64_t CraSafeBrowsingFirstUpdateDelayMs(int64_t launchDelayMs, int64_t nowMs, int64_t lastUpdateMs,
                                                        int listMissing) {
  if (listMissing || lastUpdateMs <= 0 || lastUpdateMs > nowMs) {
    return launchDelayMs;
  }
  int64_t rest = lastUpdateMs + kCraSafeBrowsingUpdateEveryMs - nowMs;
  return rest > launchDelayMs ? rest : launchDelayMs;
}
