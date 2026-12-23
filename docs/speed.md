# Speed: where Cra stands and what the next gains need

How fast Cra is against other Chromium browsers on this kind of Mac, what was done about it, and what
each of the next gains needs before it can happen. [performance.md](performance.md) is the recorder
that measures Cra on users' Macs; this is the lab side.

## Measuring

`scripts/perf/bench.sh` measures one build from outside the app, on a local bench page, in a
background copy with its own data folder; `scripts/perf/rounds.sh` interleaves several builds;
`scripts/perf/report.py` prints the table. The script headers say what each row is.

```sh
caffeinate -d scripts/perf/rounds.sh build/perf/gate 2 before=/tmp/before/Cra.app after=build/Cra.app
python3 scripts/perf/report.py build/perf/gate/*-[0-9]*
```

For growth over a long session, `scripts/perf/soak.sh` puts one copy through the same round of ordinary use over and
over, back to one page each time, and reads its memory there; `scripts/perf/soak.py` prints the slope per round once the
caches are warm, what a round wrote to disk and what a quiet minute costs. Run the two builds side by side, so they see
the same Mac, and `PARTS=windows` (or another part) to find which part of a round grows.

- **Interleave, and compare ranges.** The same build moves 10–20 % between runs on a Mac in use
  (Trend Micro, other builds, agents). Runs of the two builds alternate, and a row is different only
  when the min–max ranges separate. One run that disagrees with another is noise, not a finding.
- **The before build gets the same test-mode code.** Build it from the base commit plus any change to
  `HitchMonitor` the after build has, so only the change under test differs.
- **The windows need frames.** Test copies open on `CRA_TEST_SCREEN`. A display asleep or showing
  another Space gives them none: no switch is ever "shown" (report.py's "switches shown" row) and the
  GPU process reads as a hidden browser's. `caffeinate -d`, a display that's on, and rerun when a
  switch is missing.
- **Idle rows need a quiet window.** The command-file poll (6.7 wakeups/s) is in every test copy and
  not in users' Cra; HitchMonitor (~250/s) is only in the latency launch.
- **A count that went down is not a speed-up** until a timed run shows it. Changes that saved nothing
  measurable come out again (the sidebar press's frame-clock wake, purge on freeze: below).

## Where it stands (12 Nov 2026, M2 Max, 20 bench tabs)

Against main the same day (interleaved runs):

| | Before | After this round |
|---|---|---|
| Idle wakeups, 20 tabs | 82–93 /s | 69–71 /s |
| GPU process, 20 tabs | 237 MB | 162 MB |
| Total memory, 20 tabs | ~1,200 MB | ~1,150 MB |
| Tab switch → shown | 15–17 ms | 12–15 ms (same within noise) |

Against another Chromium-based Arc-style browser on Chromium 157 with its own engine layer (no CEF),
same page and steps: Cra is ahead on idle CPU and even on idle wakeups, and behind on memory, ~1,150
against ~930 MB at 20 tabs and ~370 against ~320 MB back at one tab. Where the difference is:

| | Cra | The other browser | Why |
|---|---|---|---|
| Page processes | ~33 MB each | ~26.5 MB each | Not the engine: a dirty copy of the framework's `__DATA_CONST` (12.4 MB) in every Cra helper, fixed 13 Nov (below: ~20 MB each now). |
| Browser process | ~210 MB | ~155 MB | CEF makes every tab a Chrome browser with its own (hidden) window and toolbar. |
| GPU | ~160 MB | (with network, storage, its blocker: ~250 MB) | Even now that five hidden tabs keep their frame. |

For scale, Google Chrome 157 on the same steps (13 Nov 2026, `chromium-bench`-style CDP run with its own
profile): 417 MB at 1 tab, 827 at 10, ~1,200 at 20, 396 back at one. Cra (~309 / ~805 / ~1,150 / ~370) is
already below stock Chrome; the other browser's lower numbers come with a base that strips Chrome's
Google services as well as its newer engine and no CEF.

## Done this round

- **Tab freezing past the five tabs used last** (Chromium's InfiniteTabsFreezing, CraCEF.mm): frozen
  and thawed 5 s a minute, unless playing, capturing, holding a lock, using WebRTC or a device, allowed
  to notify, or holding a live connection. Most of the wakeup drop.
- **A page with a WebSocket or WebTransport connection is never frozen**
  (`page-live-connections.patch`, `freezing-live-connection.scenario`). A freeze closes its sockets,
  so before this a chat tab out of sight 30 minutes lost its connection.
- **Hidden tabs keep five frames, not ten** (ScalableFrameEviction off, `HiddenFrameRelease`): −75 MB
  of GPU memory at 20 tabs.
- **Closed tabs' memory goes back** (`Cra.reclaimMemory`, `MemoryReclaim`): the browser process's
  allocator returns freed pages 5 s after the last close.
- **No Touch ID check per new page** (AutofillAiWalletPrivatePasses off): a synchronous
  LocalAuthentication call before every page's first navigation. Not measurable in the bench.
- **The first launch after an update** (`UpdatePrewarm`): macOS checks a bundle it hasn't run before,
  2–3 s before any of Cra's code runs; the staged update now runs once, hidden, beforehand. Not
  measured on Cra yet: compare the first launch of a fresh copy of the notarized app with one that
  was started once and killed (`CRA_PREWARM=1` exits at the top of main.swift). macOS keeps its
  verdict on each file and Sparkle installs by moving the staged files, so a refusal would be
  installed too: a run whose Cra Framework didn't load exits 3, and its staged copy is swapped for a
  fresh clone before Sparkle installs it (crash-update-relaunch-library-denied).

Tried and taken out: waking Chromium's frame clock on a sidebar press (no gain: Cra's pages keep
their frame while hidden), and MemoryPurgeOnFreeze (no memory saved on these pages, and idle CPU
went up with tabs refreezing every minute).

## Done the night after (12–13 Nov 2026)

- **Spare pages** (`SparePages`, `spare-pages.patch`): a page per profile made ahead; a new tab, a link
  opened in a tab and the first visit to a restored tab take it. Page making 34 → 21 ms on average
  (15 of 26 pages from a spare at a click every 1–2 s), switch to a restored tab's page shown 30 → 12 ms,
  opening a site 36 → 16 ms. Extensions never see a spare (`spare-pages.scenario`).
- **Tabs switch on the press**, as Arc 1.173.1 does (checked live): the click's own length, ~90 ms,
  comes off every sidebar switch. Picks, renames and a pinned tab's icon act on the release.
- **Space switches** no longer ask the window server which window is under the pointer every frame of
  the spring (207 ms of the main thread over six switches).
- **Updates**: the warm-up runs the five helper apps too; a fresh copy's first launch 3.5 → 0.6 s.

What is left on a switch is Chromium's own work on the browser side as pages load (Chrome pays it too)
and ~8 ms of Cra's refresh per switch.

## The next gains

In order of what they're worth.

### 1. What users feel: making a page costs ~34 ms of the main thread

`scripts/perf/journeys.sh` times what a user waits for on a copy of a real sidebar (12 Nov 2026: 2
spaces, 96 items) and real sites; `journeys.py` prints it. Main-thread stall per action, median:

| Action | To page shown | Stalls |
|---|---|---|
| Tab switch | 30 ms | 75 ms |
| Open a site | 36 ms | 83 ms |
| Space switch | 15 ms | 57 ms |
| Close tab | 6 ms | 39 ms |
| Sidebar toggle | – | 30 ms |
| Command bar keystroke | – | ~0 ms |

The performance recorder (a copy with its own bundle id, so it owns its profile) splits a switch:
the switch itself ~9 ms, making the page for a tab that has none (a new tab, a link opened in a tab,
the first visit to a restored tab) **34 ms on average, up to 104 ms** (`pageCreate`), the rest the
page's load handled on the main thread, as in Chrome. The page's cost is CEF making a whole macOS
window per tab: NSWindow creation, Chromium asking the window server twice whether it is on the
active Space, and `ChromiumDialogs.patch`'s hook on `makeKeyAndOrderFront` (one more window-server
round trip). Two ways to take it off the click:

- **A spare page**, made in idle time and taken by the next tab that needs one (`BrowserManager.adopt`
  already hands a live page to a tab; a page made with a saved history starts with no address, as a
  spare would). The catch: in CEF every page is a Chrome tab, so extensions would see the spare
  (`chrome.tabs`) unless it is hidden from them until it is taken.
- **Leaving CEF** (3 below): a Chrome tab is a WebContents in an existing window, no new window.

Both done since: **spare pages** (SparePages; extensions don't see the spare, spare-pages.scenario) took
page making from 34 to 21 ms on average, the switch to a restored tab's page shown from 30 to 12 ms
and opening a site from 36 to 16 ms; and **tabs switch on the press**, as Arc does (checked on live Arc
1.173.1), which takes the click's own length (typically ~90 ms) off every sidebar switch.

### 2. A newer Chromium

Done by 3: on Chrome's own framework Cra builds Chrome's stable tags itself, and `scripts/check-engine-update.sh`
says when stable has a fix Cra lacks ([development.md](development.md)). The note from 13 Nov, when Cra was on CEF:

13 Nov 2026: CEF has a 158 branch (8127, Chromium 158.0.8127.18, 10 Nov), still a beta engine; Cra takes
stable CEF only (check-cef-update.sh, the release gate), so it waits for Chrome 158 stable unless Victor
decides otherwise. Building it needs ~80 GB beside the 156 checkout (44 GB free that day; the plain
Chromium output in out/Chrome_arm64, 12 GB, can go first).

CEF skipped 157: its master went from 156 to 158 (158.0.8127.0, 4 Nov 2026) and only 156 has a
release branch (8078). The daily CEF update check opens the issue when a stable 158 branch exists;
take it with `scripts/update-cef.sh` as soon as it does, and measure the page processes against 156.
Every engine round also needs the Intel build ([release.md](release.md)).

### Measured before deciding on 3: plain Chromium from the same tree (13 Nov 2026)

Chromium 156 built from the CEF checkout itself (`out/Chrome_arm64`: CEF's GN args plus
`enable_cef=false`; `scripts/perf/plain-chromium.patch` guards the seven places where CEF's patches use
CEF code unguarded; a stub `third_party/widevine/scripts/signature_generator.py` that writes an empty
signature, since that signer isn't in the checkout; ~4 h on the M2 Max at low priority) and run through
the same steps over CDP:

| 20 tabs, settled | Cra (CEF) | Plain Chromium 156 |
|---|---|---|
| Total | ~1,150–1,200 MB | 1,286 MB |
| Browser process | ~210 MB | 113 MB |
| GPU and other helpers | ~280 MB | 435 MB |
| Page processes | ~33.6 MB each | ~37 MB each |

On the same engine, Chromium without CEF uses more memory here than Cra does. CEF's cost per tab in the
browser process (~100 MB at 20 tabs) is real, and Chrome's own GPU and helper processes spend more than
that. So leaving CEF would not by itself bring Cra to the ~930 MB of the browser above; that one strips
Chrome's background services (its Helium-style base) and runs a newer engine. Before 3, the cheaper
lever is the same as theirs: turn off Chrome background features Cra doesn't use, one at a time,
measured with `scripts/perf/rounds.sh`.

Started 13 Nov 2026: OptimizationHints, PreloadingHeuristicsMLModel, HistoryEmbeddings, Glic and LensOverlay
off (Google services Cra never offers): 11–12 MB less in the browser process at 20 tabs, two rounds of
`MODES=procs` with `BENCH_ARGS`. Feature switches don't move a page process's own size; how the
framework is loaded does (next section).

### Done 13 Nov 2026: the framework is linked at launch (~14 MB less in every helper process)

A page process's 33 MB held 12.4 MB of the framework's `__DATA_CONST` as a private, dirty copy, and so
did the GPU process, every utility process and the browser process. Google Chrome's helpers have the
same 12 MB region clean (shared with the file). The difference was how the framework gets loaded, not
the engine: Chrome's helpers name their framework as a launch-time dependency, so dyld maps it before
libSystem is up and the kernel binds its pointers page by page as they are read (page-in linking). Cra's
helper (and our own plain Chromium 156, which loads its framework with dlopen too) mapped it later
with `CefScopedLibraryLoader`, after launch, where dyld binds every pointer itself and writes the whole
region. Ruled out on the way: signing (Developer ID with Chrome's flags), the sandbox, the SDK, the
pointer format.

Now `CraHelper` links `Sources/CraHelper/ChromiumEmbeddedFramework.tbd` (the framework's path as a
helper sees it) and `Cra` links the framework itself; the dlopen that follows gets the same image.
The seatbelt still goes on before any CEF code runs: mapping runs only the framework's 10 static
initializers (C++ globals, no I/O), and every helper reports sandboxed. `scripts/build.sh` fails when
the helper stops linking the framework or the path doesn't resolve.

Measured on a 0.1.42 copy with only the helper changed, two interleaved rounds, 20 bench tabs:

| | Before | After |
|---|---|---|
| Page process | 34–35 MB | 20–21 MB |
| Page processes, 20 tabs | ~700 MB | ~410 MB |
| Total, 20 tabs settled | 1,072–1,103 MB | 817–848 MB |
| Total, 1 tab | 248–293 MB | 220–223 MB |

That puts Cra's page processes below Chrome 157's and below the other browser's (~26.5 MB).

### Done 13 Nov 2026: hidden tabs' frames go 2 s after a switch, a few windows at a time

The GPU process held ~370 MB for up to a minute after twenty tabs were opened: the hidden tabs past
Chromium's five saved frames were only released (HiddenFrameRelease) on the once-a-minute tab
cleanup pass. The release now also runs 2 s after the page windows last changed
(`HiddenFrameRelease.afterPageChange`). 20 bench tabs, `MODES=procs`, 20 s after the last one:
GPU 371 → 148 MB, total ~1,000 → ~790 MB.

Each window that draws for a release goes in as a child of the browser window, and AppKit sorts all
of that window's children on every order in and out: with fifty tabs opened quickly, 45 windows at
once held the main thread 2.3–3.2 s (the minute pass did the same, at a random moment). It now draws
`perPass` (4) at a time, a pass every 0.65 s: fifty-tabs' longest stall 2,265 → ~120 ms.

Five more Google services off (SegmentationPlatform, PageInfoAboutThisSite, AutofillServerCommunication,
VisitedURLRankingService, ModelQualityLogging) measured no change in the browser process (199–205 MB
with and without, two interleaved rounds), so they stay on.

### Looked at 13 Nov 2026, nothing to take

- **Other privately copied libraries**: after the framework fix, the browser, GPU and page processes
  have no other dirty constant region (`__DATA_CONST`/`__AUTH_CONST`) apart from 16 KB in
  `libcef_sandbox.dylib` and the GPU driver's own.
- **The browser process per tab**: 1 → 20 tabs adds ~85 MB, almost all in Chromium's own heap
  (PartitionAlloc, vmmap's "Memory Tag 253"), ~4 MB a tab: the Chrome browser and window CEF makes for
  every tab. The hidden Chrome toolbar is ~0.3 MB of it (`CRA_NO_CHROME_TOOLBAR=1`, two rounds), and
  extension popups need it. Only leaving CEF (3 below) takes the rest. A test copy's 38 MB of
  CoreAnimation memory comes from running in the background on the test screen; the installed app has ~5 MB.
- **New window** (`MODES=launch`): ~270 ms from the command to the page's first paint, spread over the
  window's layout, Core Animation commits and the spare page made after it (~20 ms, a second later);
  no single cost to take. Start → window open: ~0.9 s.

### Done 6 Dec 2026: pages without a playing video aren't watched (Speedometer 3.1 +9–11 %)

Cra's isolated world (`PageScript.videoPlayback`, #1007) put a subtree MutationObserver on every document and open
shadow root, in every frame, and walked each inserted branch (`querySelectorAll('*')`) for videos and shadow roots.
Speedometer's workloads run in a frame and build and tear down thousands of nodes, so they paid for it on every change.
Now a document is only listened to for `playing` (capture, on the document and on each open shadow root as
`attachShadow` makes it, and once at DOMContentLoaded for the parser's shadow roots), and watched as before once a video
in it plays. A document between top and a playing frame watches only for that frame's removal. `video-watch-on-play.scenario`
pins it; the little-window scenarios (#1007) and pause-all-media still pass.

Speedometer 3.1 on a Devin macOS VM (12-core Apple silicon, 16 GB, Xcode 27 RC), `xbench`'s page and score hook driven
through `CRA_COMMAND_FILE`, the two builds interleaved, three sessions on different hours (the first two before the
removal watch for nested frames was added, which only runs in a frame with a playing video):

| Session | Before | After |
|---|---|---|
| 1 | 46.9–48.1 (n=5) | 51.8–53.2 (n=4, and 45.7 first after boot) |
| 2 | 48.2–49.5 (n=4) | 53.6–53.8 (n=3, and one 45.4) |
| 3 | 44.0–47.0 (n=4) | 48.8–51.4 (n=4) |

Tried in the same rounds and taken out, as their rows didn't separate from main's (3 interleaved `bench.sh` rounds, and
5 of `MODES="latency launch"`): the performance watchdog sleeping while the run loop does (the command-file poll wakes
the loop 6.7 times a second, and every wake woke the watchdog too), timer tolerance and no main-actor hop in
`LiveScheduler`, skipping PerfEngine's page and process-site reads while nothing changed, one page-window pass per switch
instead of one more for a page that joins it, and making a new window's command bar, tab switcher, toast and find
panels on first use (new window → first paint read 123–138 ms against 93–123).

### Done 12 Dec 2026: a see-through window's shadow is drawn once

The battery reports (#1068, #1402) came down to one cost, and it isn't Cra's own processes: macOS redraws the system
shadow of a non-opaque window whenever anything else on the screen changes, and every space theme but the flat ones
makes Cra's window non-opaque. Measured with WindowServer's `accumulatedGPUTime` (`ioreg -r -c AGXDeviceUserClient`)
over 15 s, a 1700 × 1050 Cra window in front of another one playing a 120 fps animation: a see-through window with the
system shadow kept WindowServer's GPU several times busier than an opaque window, Power saving mode (no shadow), or the
drawn shadow. A test app with nothing but windows showed the same: the cost is a non-opaque window's system shadow, and
a separate window holding a picture of the shadow costs nothing.

So a see-through window's shadow is now that picture (`WindowShadow.kind`, `DrawnShadowLook`, `DrawnWindowShadow`): a
click-through child window ordered right under the browser window, whose layer holds a nine-part image of the system's
shadow, made once per look, corner radius and scale and stretched to the window. The window server only places it. Its
two looks (key window and not) were fitted to captures of the system's, with continuous corners of
`NSWindow._cornerRadius` (16 pt on macOS 26); the shadow is cut out under the window, so the see-through sidebar isn't
darkened. Opaque windows, full screen and a live resize (where a picture would trail the window by a frame) keep the
system's. `window-drawn-shadow.scenario` and its screen twin pin it.

With the sidebar hidden and Cra in front, the floating sidebar sampled the pointer 30 times a second, most of an idle
front window's wake-ups in the browser process, and a window-server query each. Now mouse events bring the moves in
front as they already did behind (a local monitor, with Cra's own drags, and a global one). Activation and window moves
check a still pointer directly. The timer catches missed events at 2 Hz while hidden, 4 Hz when out or missing a
monitor, and 30 Hz only while the pointer waits at the edge (`inFrontEventsBringTheMoves`; #1229's wait still ends
on its own timer).

### Done 22 Dec 2026: what a long session adds up

- **Writes**: `history.json` and `commandbar.json` changed at every page or tab switch and were written each time. The
  first change now starts a wait the later ones join (`JSONStore.saveWithin`: 30 s and 10 s), so a crash can lose that
  much history; quitting writes both. A file whose bytes are what Cra last wrote isn't written again. Sync's history has
  no indentation, and what only the pages changed (address, title, icon, colour) goes up after 30 s
  (`SettingsSync.pagesSettleDelay`); what the user did still goes up after 3 s.
- **The archive**: every tab closed rewrote all of `archive.json`. What is only put in front of it now goes to
  `archive-recent.json` (`ArchiveRecent`), tied to the checksum of the `archive.json` it belongs to. The big file is
  written whole when an entry leaves it, past 200 new ones, and at quit, and the small one goes then.
- **Out of sight, at rest**: the floating sidebar's pointer monitors, the toolbar's poll and an easel's live pictures
  stop while the window is covered, minimised or on another Space. The recorder pauses while the displays sleep, and
  sync looks every 5 minutes with nobody at the Mac.
- **Endless animations** (the agent marks, the playing bars, the recording dot) run at 30 frames a second
  (`AmbientMotion`), not a 120 Hz display's; the update card's stars rest after half a minute.
- **What closed things kept**: a closed window's notification and model observers (`ObserverBag`, `observeChanges(for:)`),
  a closed tab's back and forward list and its file's encoder (`PageHistoryStore.closed`), a removed item's change
  counter (`ItemTable`), and the Library's, the downloads' and the players' pictures, which had no limit.
- Sleeping tabs ask Chromium to hand memory back as closed ones do, and critical memory pressure drops spare pages.
- **Tabs sleep while macOS is critically short of memory** (`AppSettings.tabSleepAtCriticalMemory`, on by default):
  memory follows the loaded tabs, and none slept while macOS was out of it. The pages out of sight longest go, never one
  left in the last 5 minutes; Settings ▸ System ▸ Memory can start at the first warning, or never. An agent's tab closes
  for good, so it goes only at the first.

Tried and left out, no difference: macOS grouping Chromium's timers (`AlignWakeUps` with `TimerSlackMac`; idle CPU and
wakeups at 1 and 12 tabs, against a control run with a switch that changes nothing) and compressing page strings
(`CompressParkableStrings`; memory at 20 settled bench tabs, whose page has few strings, so a heavy page could differ).
Trap: a process that ends during `bench.sh`'s idle stretch takes its whole CPU time out of the total, so the 1-tab idle
CPU can come out too low; compare the main process there, or wait until the process count stands still.

### 3. Leave CEF (browser process, ~50 MB at 20 tabs; any Chromium version)

Done: Cra runs on Chrome's own framework since 0.1.44, and CEF builds were removed on 17 Dec 2026 (#1793);
[chromium-engine.md](chromium-engine.md) has the switch and its numbers. The plan as it was:

Build Chrome's own framework with a thin Cra layer instead of CEF: one Chrome browser per profile
and window instead of one per tab, no hidden toolbar per tab, and Cra picks its Chromium version
instead of waiting for CEF's branches.

- **Shape**: a second implementation of the CraEngine bridge (`Sources/CraEngine/include/`) on
  `//chrome:chrome_framework`, so the Swift app doesn't change, in its own app build, switched over
  in one go once it does everything the CEF one does. The two can't share a process (each is a whole
  Chromium).
- **What carries over**: the codecs are GN arguments (`proprietary_codecs`, `ffmpeg_branding`). About
  18 of the 28 `scripts/cef-patches` change Chrome's own code (extensions, fingerprinting, speech,
  translate, the keychain, freezing) and come along; about 10 fix CEF itself (popups, downloads
  without a CEF browser, audible state, Cra.* DevTools methods) and become the layer's own code.
- **Acceptance**: `scripts/test.sh`, every scenario and `Tests/promises/` on the new build.
- **First step**: a one- to two-day spike, a bare host app on the Chrome framework that loads a page
  in two profiles, takes a popup as a Cra tab, shows an extension popup and quits cleanly. Go or no-go
  from that, before any migration.
- **Before starting**: a second Chromium checkout and build needs ~80 GB beside the CEF checkout,
  which has to stay until the switch (30 GB were free on 12 Nov). Free the space or use an external
  disk.
