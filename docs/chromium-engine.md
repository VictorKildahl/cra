# Chromium engine: Cra on Chrome's own framework, without CEF

Decided 13 Nov 2026, merged 15 Nov. Cra runs on Chrome's own `//chrome:chrome_framework` with a thin layer of Cra's
own code linked in. The Swift app and CraCore drive it through the bridge in `Sources/CraEngine/include/CraEngine.h`,
which the layer implements. Until the switch CEF implemented the same bridge; CEF builds were removed on 17 Dec 2026
(#1793). Why, Steps and Before the switch ships are the plan as it was made; Status is the record.

## Why

- **Memory.** CEF makes every tab a Chrome browser with its own hidden window: ~4 MB a tab in the browser process
  (docs/speed.md, "Looked at 13 Nov 2026"). Chromium 156 from the same tree, 20 tabs in one window: 113 MB in the
  browser process against Cra's ~210 MB.
- **Engine version and security fixes.** CEF skipped Chromium 157, so Cra stayed on 156 and its extended-stable
  fixes. On Chrome's framework Cra builds any Chrome stable tag the day it ships.
- **Same cost to build.** Cra already builds Chromium for its codecs (scripts/build-cef.sh): ~2.5–4 h a CPU for a
  full build, ~2 h for a new tag, ~45 GB for the checkout and one output per CPU.

## Shape

- **One Chrome `Browser` per Cra window**, normal type, with Chrome's own (hidden) window: its tab strip holds the
  window's pages, so `chrome.tabs`, popups, extension popups, permission prompts, autofill and passkeys keep working
  as they do in Chrome. Cra shows each page's view in its own window (as EmbeddedPages does today) and tells
  Chromium which pages are on screen (split panes, Peek and Little Windows show more than the active tab).
- **The layer** (`engine/chromium/cra/`, copied into the tree as `//cra`): a `ChromeMainDelegate` and
  `ChromeContentBrowserClient` of Cra's own, the bridge's Objective-C classes, exported from the framework.
  `chrome/app/chrome_main.cc` takes Cra's delegate through one hook.
- **Patches** (`engine/chromium/patches/`, applied in `series` order): Cra's changes to Chrome's own code
  (extensions, fingerprinting, translate, keychain, freezing, live connections, spare pages, ...). The first were
  ported from Cra's CEF patches; the ones that fixed CEF itself became the layer's own code. Google's background
  services go with ungoogled-chromium's patches (BSD, taken one by one); never Helium's (GPL-3.0; Cra is MIT).
  Chrome's security updaters stay on: CRLSet, PKI metadata, Safe Browsing lists.
- **The hidden Browser's elements**: Chrome's views for a Browser are never seen, so Chrome's element tracker may
  not find them (its `BrowserView`, its toolbar's buttons). Chrome code that `CHECK`s it found one crashes Cra: Clear
  browsing data's Cancel did in 0.1.50 (`cra-browser-element-checks.patch`, scenario `clear-browsing-data-cancel`).
  `apply.sh` runs `engine/chromium/check-element-checks.py` after the patches, so a new Chrome that adds such a
  `CHECK` in `chrome/browser` stops the engine build until it is patched into a null check the same way.
- **CPUs**: arm64 and x64, as every release (docs/release.md).

## Steps

1. **Test build** in the CEF tree (Chromium 156.0.8078.96, `out/Chrome_arm64`, built 13 Nov with
   `scripts/perf/plain-chromium.patch`): a bare AppKit app on Chrome's framework and the layer that loads a page in
   two profiles, takes a popup as its own tab, shows an extension popup, and quits cleanly. Go or no-go.
2. **Engine tree** on Chrome 157.0.8103.81 (or the newest stable then): Cra's patches ported, ungoogled-chromium's
   service patches, codecs, official build with PGO. `scripts/build-chromium.sh`, publish like `publish-cef.sh`.
3. **The bridge**, method by method, in the order the scenarios need them: page lifecycle and navigation, popups and
   new tabs, keys and focus, downloads, permissions, DevTools, find, Picture in Picture, extensions, spare pages,
   agent pages, profiles and incognito, prefs and secure DNS, the browser DevTools pipe.
4. **Switch**: `scripts/test.sh`, every scenario and `Tests/promises/` on the new build, then `scripts/perf`
   against the CEF build, then the release.

## Start-up (step 3's first piece)

CEF let Cra drive Chromium: `CraEngineRuntime.initialize…` started it and `runMessageLoop` ran the loop. In Chrome's
framework `ChromeMain` owns the whole run, start to quit. So:

- `Sources/Cra/App/main.swift` keeps its order. The part after `initialize…` (Chromium's handlers, the perf
  recorder, `bootstrapIfNeeded`) moves into a block the bridge runs once Chromium is ready (`whenReady:`), and
  `runMessageLoop` runs `CraEngineMain`, which returns at quit.
- `CraApplication` subclasses Chrome's `BrowserCrApplication` and exists before `ChromeMain`, so Chrome uses it.
- Chrome's `AppController` (NSApp's delegate) and main menu must not replace Cra's `AppDelegate` and menus: a hook
  in `ChromeBrowserMainPartsMac` skips them when Cra's parts are present.
- The bridge's Objective-C classes live in the framework (`//cra`), exported in `framework.exports`; the SwiftPM
  `CraEngine` target keeps `include/CraEngine.h` and only links Chrome's framework.

## Waiting on the bridge

Fixes that needed a signal CEF didn't give Cra, made as part of switching over, each with its test.

- **The sidebar player follows the media session (#411's follow-up), done on this branch 13 Nov 2026.** Arc's
  card holds the media session's status. The layer's `MediaSessionWatch` sends Chromium's `MediaSessionInfo`
  state and `is_controllable` (`browser:didChangeMediaSessionState:controllable:`, `reportsMediaSession` YES),
  and CraCore's `PlayerCardSession` decides:
  - a controllable active session makes the card and plays it;
  - suspended shows it paused, however long;
  - a controllable session going inactive (Chromium removes an ended player from the session) removes the card
    2.5 s later, Chrome's `kFreezeTimerDelay`, and a next track within the wait calls that off;
  - anything uncontrollable leaves the card as it is. Chromium resets a paused session when a ding starts
    (`MediaSessionImpl::AddPlayer` clears its players), so the inactive state after a ding never removes a
    paused card.

  On WebKit pages the player still follows the audible state. Tests, locked to #411:
  `PlayerCardSessionTests`, the harness's `nowPlayingFollowsMediaSessionCase` and the scenario
  `player-follows-session`.
  Known difference from a plain reading of the issue: a page whose media session sets `playbackState`
  (YouTube) stays controllable through a ding, so its paused card shows playing during the ding, as Chrome's
  own media controls do.

## Before the switch ships

What the scenarios can't reach, checked by hand on a release build (`scripts/release.sh`, signed and notarized):

1. **An existing profile on a signed build.** Install the engine build over a CEF Cra with saved passwords and
   signed-in sites: the "Cra Safe Storage" Keychain item opens the same cookies and passwords (no sign-outs, no
   Keychain prompt). `scripts/engine-migration.sh` covers cookies and history on unsigned test copies only.
   Done 15 Nov on a copy of a real profile (signed engine build, no Keychain prompt): 3063 cookies on 1043 sites
   decrypt, the 2 saved passwords stay. The first try found every cookie deleted (below, 15 Nov).
2. **The update itself.** Sparkle from the last CEF release to the engine release: the app relaunches on the
   engine, and the CEF framework is gone from the bundle.
   Done 15 Nov with two Developer ID builds under a test bundle identifier (CEF 0.1.90, engine 0.1.91; LSEnvironment
   kept them on a test data folder and a local appcast signed with the release EdDSA key, their cra:// scheme
   removed): the CEF copy checked in the background, downloaded, installed and relaunched as 0.1.91 within 6 s
   (`launch: automaticUpdate`); the bundle then held Cra Framework.framework and no CEF framework, and its signature
   verified.
3. **A real Intel Mac.** The x64 build starts and loads pages; under Rosetta here its start-up stalled 1.7 s, so
   scenario budgets on Intel are open.
   15 Nov, under Rosetta (no Intel Mac here): the signed x64 build on engine -6 passes 156 of 177 scenarios
   (`CRA_BUDGETS=report`). The other 21 (full screen, Little Windows, menus, PiP placement, the permission card)
   need a live screen: the display slept at 03:18 and the session locked, after which the arm64 build fails the
   same ones. With the screen unlocked all 21 pass on x64 too: 177 of 177 under Rosetta.
   Victor's call, 15 Nov: no real Intel Mac before the release; Intel users report what doesn't work.
4. **Passkeys** with Touch ID (the keychain access group comes from the provisioning profile), and the Web Store
   install flow.
   15 Nov, partly: an engine build with the release profile (`CRA_PROVISIONING_PROFILE`) launches with the shipped
   app's entitlements, and `PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()` is true on it
   (false on the same build without the profile), so Chrome offers Touch ID passkeys. Creating and using one needs
   a finger. The real Chrome Web Store (past Google's consent page) offers "Add to Chrome" on the engine, with the
   same "Install Chrome" banner it shows CEF Cra.
   Victor's call, 15 Nov: the release ships without a Touch ID passkey made and used on the engine. On his
   profile copy the passkeys in chrome://settings/passkeys are the same as on CEF Cra.
5. **DRM sites**: Netflix and Disney+ open in their WebKit tabs; Spotify plays in Chromium (Widevine).
6. **Speed**: `scripts/perf/rounds.sh` engine against CEF (memory at 20 tabs, tab switch, new tab, start-up),
   results in docs/speed.md.
7. **Daily use on a real profile.** 15 Nov, Victor on -8 with a copy of his data (`CRA_DATA_DIR`, Sync to a scratch
   folder): signed in everywhere, saved passwords fill, extensions and their popups, tab switching, downloads,
   video, audio and calls, and windows, spaces and tabs back after a quit and relaunch. -7 hung at that profile's
   first launch (its download history, fixed in -8). 1Password trusts Cra only at /Applications/Cra.app, so the
   copy needed it added by hand; an installed update keeps that path.

## Status

**15 Nov 2026: merged into main** (engine-158.0.8127.37-8), not yet released. Nothing left before the release but
Victor's call: a real Intel Mac and the Touch ID passkey check are skipped (his call; Intel users report). The numbers the switch made worse (tab
switch, idle CPU, idle wakeups: "Speed, 14 Nov" below) are fixed ("15 Nov, -7"). CEF builds
(`CRA_ENGINE=cef`, `Sources/CraCEF/CraCEF.mm`, the CEF helper, `scripts/cef-patches` and the CEF scripts) were removed
on 17 Dec 2026 (#1793); the history below names them as they were.

- 13 Nov 2026: decided; CEF 158 not built.
- 13 Nov 2026, step 1 done, **go**. `engine/spike.sh` on Chromium 156.0.8078.96 (`out/Chrome_arm64`, the CEF tree with
  `scripts/perf/plain-chromium.patch` and `engine/chromium/apply.sh`): all 12 checks pass. Cra's code runs in Chrome's
  browser process; two profiles keep their storage apart; pages of two Browsers show in Cra's window at once and
  stay there; a popup arrives as a tab of its opener's Browser with `window.opener`; an extension's popup opens
  from a Browser whose Chrome window was never shown; Chrome's own exit quits with code 0; the app never took
  the focus. 20 tabs of scripts/perf's bench page, measured as `MODES=procs` measures Cra:

  | | Cra on CEF | Test build |
  |---|---|---|
  | Total | ~790–830 MB | 706 MB (two processes more: the second profile's page, the extension) |
  | Browser process | ~185–200 MB | 102 MB |
  | GPU | ~117–148 MB | 96 MB |
  | Each page | ~20 MB | ~20 MB |

  Learned:
  - **Aperitif helpers.** Chrome has two sets of helper apps; only the "Aperitif" ones link the framework at
    launch (its `__DATA_CONST` clean, as Cra's CraHelper does since 13 Nov). They're behind `AperitifHelpers`,
    off by default in 156 (Chrome turns it on by field trial): without it each page was 28 MB. The layer has to
    turn it on.
  - **An extension's popup shows its Browser's Chrome window** (1200×1366 here). Cra on CEF has the same window
    and keeps it out of sight; the layer will do the same.
  - The hooks are inert for CEF: the CEF build doesn't build `chrome_dll`, and `cra::g_extra_parts_factory` is
    only set by `CraEngineMain`.
- 13 Nov 2026, step 2's first build: Chrome 157.0.8103.81 from `scripts/build-chromium.sh` (official, ThinLTO + PGO,
  codecs; `~/chromium.noindex`, 3.5 h with other builds on the Mac). The layer built on 157 unchanged, and
  `engine/spike.sh` passes all 12 checks again. 20 tabs of the bench page: total 702 MB, browser process 101 MB,
  GPU 111 MB, pages 16 MB each (median), the framework's `__DATA_CONST` clean in the pages. Cra's patches and
  ungoogled-chromium's service patches are not in yet.
- 13 Nov 2026, step 3 started: **Cra's own app runs on Chrome's framework.** `CRA_ENGINE=chromium scripts/build.sh`
  builds `build/engine/Cra.app` (its own bundle id and executable, CraEngine, so it never meets an installed
  Cra) with the bridge, `engine/chromium/cra/bridge.mm`, inside Chrome's framework; `CRA_APP=… scripts/scenario.sh`
  runs scenarios on it. A framework relink after a change to the layer takes ~2 min.
  - Start-up: Cra makes NSApp (`CraApplication`, a `BrowserCrApplication`), its delegate and menus, then
    `runMessageLoop` runs `ChromeMain`; `+[CraEngineRuntime whenReady:]` runs main.swift's after-start part in
    `PostBrowserStart`. Chrome skips its AppController and main menu (`cra::g_embedder_owns_app`), the bridge holds
    the keep-alive AppController would, and quitting is Chrome's `CloseAllBrowsersAndQuit`.
  - Pages: a hidden Browser per profile holds them as background tabs behind a blank active one, so Chrome never
    takes a page's view; Cra shows `containerView` (the embedded-page path, `chromeHosting` NO). Load, address,
    title, loading, progress, back/forward, failures, sound, focus, popups (adopted through the opener's
    `popupHostForURL`) and close work; everything else answers "not yet".
  - Scenarios passing: fifty-tabs, restore-windows-off, library-width, solid-spaces. Failing: start-on-new-tab (the
    command bar stays open in a background test copy: CEF's page focus takes key from the non-activating panel,
    a plain `makeKeyWindow` doesn't in an inactive app), sleep-tabs (tab sleep not in the bridge yet).
  - Next: the methods the scenarios need, in the order of step 3; extensions see a blank active tab until Cra's
    selected page is Chrome's active tab without Chrome taking its view.
- 13 Nov 2026, evening: the bridge covers most of CraEngine.h. On top of start-up and pages: each page's DevTools
  protocol session with Cra.* (freezing, discard, history, translate, automatic PiP, spare, side panel), the
  browser DevTools pipe, the CEF bridge's switches and features, keys (Cra's shortcuts before and after the page,
  never Chrome's), favicons, theme and background colours, find, zoom, SSL status, element fullscreen and the
  link status line, prefs (HTTPS-only, fingerprinting, appearance, secure DNS, any pref as JSON), downloads
  (Cra's destination, progress, pause/resume/cancel), permission prompts (Cra's card), DevTools (Chrome's
  DevTools window hidden, its frontend docked in Cra's card), Picture in Picture and print, blocked pop-ups and the
  site's pop-up setting, ad and tracker blocking, the camera/microphone indicator, process events, browser
  fetches with a profile's cookies, Arc's page menu, document start scripts, restored history, spare and side
  panel pages, extension tabs and windows, stray windows, a second launch's URLs.
  - engine/chromium/patches: 20 of Cra's CEF patches (their CEF hooks now call Cra's layer) and 13 of the
    layer's own (cra-hosted-pages, cra-keys, cra-downloads, cra-download-tabs, cra-permissions,
    cra-fullscreen-status, cra-devtools, cra-content-blocking, cra-page-menu, cra-relaunch, cra-prefs, …).
    fingerprinting-protection is rebased and waits for a full rebuild; spare-pages isn't needed (spares stay out
    of the tab strip); gcm-enabled, extension-trigger-action-null-checks and extensions-normal-windows aren't
    needed on 157. context-menu-embedded-view came late (#466): 0.1.44 and 0.1.45 built page menus and never
    showed them, and only `page-menu-shows` checks that a menu opens (the other menu scenarios run a command
    instead).
  - Scenarios passing on the new engine: fifty-tabs, sleep-tabs, cookie-banners, restore-windows-off,
    library-width, solid-spaces, dev-mode, developer-bar, find-selection, app-shortcuts, devtools-close-tab,
    permission-card, download-actions, app-icon-download. Not yet: start-on-new-tab (background command bar),
    blocked-popups (fix in, not rerun). The whole suite runs whenever the Mac is idle.
  - Still to do: Cra.mediaSession and Cra.installFromWebStore, agent pages and agent downloads, extension
    popups (Chrome's hidden window still shows for one), runChromeCommand, ungoogled-chromium's service patches,
    the Intel build, then step 4.
- 13–14 Nov 2026, night: **Chrome 158.0.8127.37**, the Mac stable `scripts/check-engine-update.sh` reported. The
  sync now fetches only the new tag, one commit deep (gclient's `--with_tags` fetched every tag into the shallow
  checkout and never finished). Seven patches moved with 158's code (blocked-popups, page-activate,
  extension-popup-no-popout-wait, cra-permissions, fingerprinting-protection's OfflineAudioContext part, and
  ungoogled's avatar and intranet-redirect patches); the layer needed one change (Document Picture in Picture is
  `TYPE_FLOATING`). The sidebar player follows the media session (#411's follow-up, above), and
  `scripts/engine-migration.sh` checks that a Cra on CEF's data folder opens on the engine (its CEF half
  passes; the folder layout is the same, `Chromium/Default`, and so are the Keychain item's names).
  - On 158: the app builds and `scripts/engine-migration.sh` passes both halves (a CEF build's cookie and back
    and forward list open on the engine).
  - Audio scenarios (player-follows-session, player-skips-dings, music-notes) couldn't be judged overnight: with
    the displays asleep, this Mac's audio output stalled after the first render quantum for the CEF build as well
    (an AudioContext stayed at 5 ms, a playing `<audio>` at 0.064 s). They run again with the Mac in use.
  - Links Cra opens its own way were missing on the engine (the suite's boost-install found it):
    `+setAppLinkHandler:` did nothing and nothing asked Cra before Chrome opened a link. patches/cra-links.patch
    adds four hooks:
    - `g_link_open`, from `AddNewContents` and `OpenURLFromTab`: another app's address, a Little Window (⌥⌘), a
      split pane, a Peek, in OnBeforePopup's order;
    - `g_external_protocol`, from `HandleExternalProtocol`: cra-boost: and other apps' links ask in Cra, and
      cra: is refused;
    - `g_navigation_throttles`: a same-tab link that opens in a Peek, pages Cra hands to WebKit;
    - `g_download_intercept`, from `InterceptDownloadIfApplicable`: an Option-clicked link opens in Split View
      (#298).

    Click modifiers come from `-[CraApplication sendEvent:]`, as on CEF, and `browser:didChangeSoundPlaying:`
    from the page's audio players.
  - Quitting: until about 09:30 on 14 Nov most scenarios' quits ran into Chrome 158's Mac shutdown watchdog
    (10 s, then a dump and `RESULT_CODE_HUNG`): the browser waited for the network service to exit
    (`BrowserProcessIOThread::ProcessHostCleanUp`), then for the thread pool (`TaskTracker::CompleteShutdown`).
    Plain Chrome from the same tree quits in 0.1 s, also with Cra's switches and `--remote-debugging-pipe`. Since
    the app stopped acting on page windows the engine doesn't have (focus, find bar, Little Windows, Peek) no quit
    has (45 scenarios); `grep -l "Teardown watchdog" build/scenarios/*/stdout.log` tells if it comes back. The
    watchdog stays on.
  - The engine has no Chrome window per page (CEF's Chrome-style hosting has one over each card), so app code
    that read a page's place from `hostWindow` did nothing on it. `TabRuntime.pageWindow`, `pageScreenFrame` and
    `pageViews` fall back to the page's view; Peek, 5-Second Previews, page focus, the find bar, Little Windows
    (DevTools beside the page: `DevToolsPlaceholder.besidePage`) and extension side panels use them. Captures,
    probes, the focus ring and hidden-frame release already fell back to the view or are CEF's only.
  - Chrome's bars over a page ("<extension> started debugging this browser", #241) show in its hidden window on
    the engine: the bridge reports Chrome's yes/no bars (`infoBars`, `browser:didChangeInfoBars:`) and the card
    draws them (`InfoBarStrip`, `PageInfoBar` in CraCore) above the page.
  - A page's own pop-up (window.open with features) is a Cra tab, as on CEF (cra-links.patch), not a pop-up
    window of Chrome's.
  - DevTools report the panel they show (`devToolsShowsPanel`, for ⌥⌘J and Network, #138) from the same frontend
    script as on CEF. `devToolsPageBounds` stays CEF's: the engine's frontend is a window of its own, never docked
    over the page, and Cra puts it beside the page.
  - Speed, 14 Nov (scripts/perf/rounds.sh, 3 interleaved rounds, this branch on CEF 156 against the engine on
    158, local bench pages): memory at 20 tabs 784 → 735 MB, settled 795 → 763 MB; new tab to first paint
    103 → 69 ms; tab switch to shown 14 → 21 ms; idle CPU at 1 tab 2.6 → 4.4 %, at 20 tabs 6.0 → 8.6 %; idle
    wakeups at 20 tabs 60 → 116 /s. Per process at idle (top, 1 tab): the browser process 1.3 % against CEF's
    0.3 %, every helper ~0; a 10 s sample of it finds no hot spot (its main thread ~30 busy ms). The slower switch
    is open.
  - Not engine work, found on the way, both fixed: `solid-spaces`'s space-dock reference predated #399 (the open
    emoji cut off and 2 pt off its cell's centre) and #399's EmojiLabel drew nothing in component snapshots (its
    endless text rect); re-recorded with the emoji whole and centred. `unpacked-extension-copy` failed on any
    local test copy while the installed Cra ran: owning the data folder now means no live process holds its
    Chromium `SingletonLock` (DataFolderOwner), not "no other Cra runs"; the Keychain migration and the perf
    recorder keep "no other Cra runs".
  - `page-windows-open-on-cra` (#354) on the engine: pages count as they first show in a Cra window, and Chrome's
    windows for them (a profile's hidden window, a page's DevTools window) start on the Cra window in use without
    macOS's animation (`setPageWindowStartHandler`), as CEF's page windows do. It passes.
  - 14 Nov, end of day: every scenario (170, the six that take over the screen included) passes on the engine,
    on engine-158.0.8127.37-5. Last engine fixes: session cookies outlast a restart (cra-session-cookies.patch,
    session-cookies-relaunch), Safe Browsing's API key, an extension's window over a full-screen Cra joins its
    Space. What remains is the hand checks above (Before the switch ships), then the merge and a release.
  - 15 Nov: a copy of a real CEF profile on a signed engine build lost every cookie at the first launch. Chrome
    158 (`KeychainKeyProviderUserDataDirProtection`, on by default) makes the "v10" Keychain key unavailable
    outside Chrome's own data folder and encrypts with a "v11" key; every value Cra on CEF saved is v10, and a
    cookie that won't decrypt deletes its whole site's cookies. `scripts/engine-migration.sh` had passed on
    the 156 engine and wasn't run again on 158. The bridge turns the feature off (the item is Cra's own, so it
    protects nothing), and `cef-profile-cookies` opens a CEF build's cookie database (Tests/Fixtures/CEFProfile)
    in every run, so it needs no CEF build after the switch. Engine release -6.
  - 15 Nov, on -6: all 177 scenarios pass, the screen ones included. `component-snapshots`' `toolbar-split-pane`
    shot is the pointer's: with the test display (CRA_TEST_SCREEN) unplugged, the window opens under a resting
    pointer and the split pane draws its hover buttons (CEF and the -5 build alike). It passed on 14 Nov with the
    test display connected.
  - 15 Nov, -7: the three numbers the switch made worse, fixed (scripts/perf/bench.sh, 3 interleaved rounds against
    CEF 156). Idle wakeups: a profile's hidden Chrome window (on screen, transparent, so an extension's popup can
    show) kept its compositor drawing and the GPU process's display link ticking; its compositor is hidden now
    (`PageHost::StopDrawing`). Ordering the window out cut as much, but then no popup ever showed, and no scenario
    caught it: `extension-popup-shown` expects the popup Cra frames. Tab switch: Cra's pages draw with
    compositors of their own (they are views in Cra's windows, not Chrome's), which Chrome dropped on every hide
    and made again on every show, a new frame sink before the first frame, a display refresh late; a hidden page
    now keeps it, detached and shrunk to a pixel so the GPU process keeps no buffers of it
    (cra-page-compositor.patch, `tab-switch-first-frame`). Against CEF: idle wakeups at 20 tabs 70 → 42 /s
    (-6: 91), idle CPU at 20 tabs 5.3 → 4.9 % (-6: 5.9), tab switch to shown 11.3 → 11.1 ms (-6: 22.2), memory
    at 20 tabs 779 → 716 MB, back to 1 tab 296 → 271 MB, new tab to first paint 89 → 60 ms. Still above CEF:
    memory at 1 tab 236 → 258 MB (most of it a renderer for the hidden window's blank page) and idle CPU at 1 tab
    2.2 → 2.8 % (the runs' ranges overlap). Every scenario passes (`freezing-live-connection` once failed on
    timing and passed on both reruns); under Rosetta `extension-lifecycle` is over its stall budget on -6 and -7
    alike (first launches of a translated build).
  - 15 Nov, -8: a copy of a real profile hung at its first launch on -7: Chrome makes an item for every download
    in the profile's history as it starts, and the bridge reported each as a download that had just finished, so
    every one ran the download flight. Only a download made in progress is reported now
    (`download-history-quiet`). 1Password's helper refuses any Cra outside /Applications/Cra.app, CEF builds
    too (a test copy needs adding in 1Password ▸ Settings ▸ Browser); not the engine.
  - 16 Nov, -9: the hidden window that holds a profile's pages kept an about:blank tab, and with it a renderer
    process for as long as Cra ran. Its blank page is now a page that never loads, which has no renderer
    (`one-tab-renderers`).
  - 17 Nov, -18 (#484): Chrome hangs an extension's browser-modal dialogs (chrome://extensions' Remove asks
    first) on the current browser window, which is the hidden page host, so Remove did nothing at all. Such a
    dialog now gets no parent and Cra shows it over its own window, as on CEF (`cra-extension-dialogs-parent.patch`,
    `extension-remove`). And Chrome on macOS takes its language from the app bundle's translation folders, which
    Cra's doesn't have, so it ignored `--lang` and stayed English, extensions' chrome.i18n too; it reads `--lang`
    now (`cra-locale.patch`, `chromium-locale`).
  - 17 Nov, -18: a page's DevTools were a window of their own beside the page whose frontend believed itself
    undocked (no close button, no dock menu) and whose keys went to Chrome's hidden DevTools window (⌥⌘I did nothing
    inside DevTools). The frontend now loads dockable while Chrome's window stays undocked, its dock calls come back
    to Cra as on CEF, and its view goes into the card under the page (`cra-devtools.patch`, `EmbeddedDevTools`);
    Chrome's hidden DevTools window never becomes key, which had cost clicks and hover (`devtools-docked`,
    `devtools-docked-clicks`).
- 19–20 Nov 2026, night: **Chrome 159.0.8154.13** (#606), from engine-158.0.8127.37-33. Eight of the 67 patches
  moved with 159's code:
  - same hooks, new context: extension-side-panels (the organizer panel's branches are gone),
    cra-hidden-pages-tabs-query, cra-devtools (the dock CHECK is a DCHECK now, still after Cra's clamp) and
    cra-links (`OpenURLFromTab` builds its pop-up delegate in a helper; dispositions are
    `ui::mojom::WindowOpenDisposition`, with `WindowOpenDisposition` kept as an alias);
  - Chrome did part of the work: 159 turns text input off in `RenderWidgetHostViewMac::SetActive` for any view that
    goes inactive (crbug.com/577708579), which was half of secure-input-active-app (#511), and settings_utils
    goes through `BrowserElements::NotifyEvent`, which returns when the element is missing, which was half of
    cra-browser-element-checks. The other halves stay;
  - ungoogled: the DOM distiller viewer is gone (two fonts.googleapis hunks with it) and the Safe Browsing
    blocking page factory moved to `safe_browsing/interstitials/`.

  Two more things 159 changed that only the build found: the generated `WebSettingsImpl::SetFromStrings` calls a
  `WebSettingsImpl` setter for every setting in settings.json5, so fingerprinting-protection adds one for
  `craFingerprintingSeed`; and the bridge lost two of Chrome's names. `IDS_CONTENT_CONTEXT_SEARCHWEBFORIMAGE`
  ("Search $1 for Image") is gone with its translations, since Chrome labels every image search with the Lens
  string, so `chromiumString(.searchWebForImage)` is the old English template when Chromium runs in English
  (Arc's label stays) and nil in another language (Chrome's own label). `RequestType::kTopLevelStorageAccess` is
  gone; its permission bit goes unused. `check-element-checks.py` and `web-features.py --chromium` found nothing
  new (163 rows, every `WebContentsDelegate` method mapped).

  On 159 (local builds, arm64 and x64) every scenario passes on arm64, the 29 that take the screen too (run in the
  morning: with the screen locked overnight, boost-editor and site-controls-no-extensions failed on 158 and 159
  alike, since no window becomes key). A fingerprinting fixture called the largest audio noise loud on any engine
  (fixed: one float32 step of slack). The web-features gate passes (53 without the screen, 11 with it), `scripts/test.sh` passes, and `scripts/engine-migration.sh`
  with a 158 build as the writer passes (a 158 profile's cookie and back/forward list open on 159). The x64 build
  under Rosetta passes the functional checks of a smoke set (cookies from a CEF profile, downloads, extensions,
  fifty tabs, fingerprinting, live folders); first launches of a translated build go over their stall budgets, as
  on 158.
- 20 Nov 2026: **engine-159.0.8154.13-2**, two crashes from 0.1.50 and 0.1.51's reports. An extension popup's
  Settings that opens the options page as a tab (#626, #631; 52 reports): Chrome closes the popup while the tab
  goes into its tab strip, Cra's window becomes key again, and the bridge's `pageFocused` activated the focused
  page inside that change, which TabStripModel's reentrancy CHECK stops. `pageFocused` now runs once Chrome is
  done, and only for the page focused last: a stale one took the focus back and two pages traded it hundreds of times
  a second (the scenario's stall budget caught it). The view's `HasFocus()` is no test for that, since the window's
  key state reaches it later, and page fullscreen and Little Window fullscreen broke (scenario `extension-popup-opens-options`). A tab closed under its HTTP sign-in prompt (3 reports):
  `CraPageDialogHost` (cra-page-dialogs.patch) is the page's own data, so it told its dialogs it was going only
  after the page's parts were gone, and the prompt's `LoginHandler::CancelAuth` used them. It lets them go in
  `WebContentsDestroyed` now (scenario `page-dialog-sign-in-tab-closed`). Both scenarios crash on -1.
- 24 Nov 2026: **engine-159.0.8154.45-1**, Chrome 159.0.8154.45 (from engine-159.0.8154.13-21) for CVE-2026-134401
  (critical, Chrome Variations: 159.0.8154.13 lacked "[M159] Disable VariationsService HTTP fallback by default", #750),
  a patch release on the same branch: every patch applied unchanged. It also has #730's two engine parts. A profile's
  history is no longer deleted after 90 days (`cra-history-no-expiry.patch`: Chrome's `HistoryBackend` started
  `ExpireHistoryBackend` with `kExpireDaysThreshold`; Arc keeps the whole history), and `+searchHistory:` runs a text
  search of a profile's history for ⌘T (`cra/history.mm`: a `HistoryDBTask` that reads only the matching `urls` rows,
  since `QueryHistory` also reads every visit of every match, which takes seconds for one letter on a long history;
  a search a newer keystroke overtook skips its scan). Scenario `command-bar-whole-history`.
- 24 Nov 2026: **engine-159.0.8154.45-2**, the window a page sees (`cra-page-window-bounds.patch`). Chrome gave a page
  Cra hosts its whole NSWindow as its window, so `outerWidth - innerWidth` was the sidebar (338–345 pt). Discord reads
  more than 160 as DevTools being open and takes its sign-in token out of localStorage until its page goes, so every
  other Discord tab opened signed out while one was open. `RenderWidgetHostViewMac::GetBoundsInScreen` now gives a
  page without a parent `ui::Layer` (only Chrome's own windows set one) a window from the window's top to the page's
  bottom, as wide as the page, and `OnBoundsInWindowChanged` sends the screen rects again when the page moves in its
  window (⌘S). Scenario `page-window-size` (fails on engine-159.0.8154.13-21: first dx=338, second tab signed out).
- 25 Nov 2026: **engine-159.0.8154.45-3**, Delete Suggestion in ⌘T (#779). `+deleteHistoryURL:profilePath:` deletes a
  page from a profile's history, every visit (`cra/history.mm`: `HistoryService::DeleteURLs`, as Chrome's omnibox does
  for a deleted history row). It runs on the history thread before any later `+searchHistory:`, so the bar's next
  search doesn't find the page. Scenario `command-bar-delete-suggestion`.
- 25 Nov 2026: **engine-159.0.8154.45-4**, "Always allow <origin> to open links of this type" (#785):
  `cra-links.patch` passes the initiating origin to `ExternalProtocolHook`, and the bridge says which origin started an
  app link and whether Chrome may remember it (`ExternalProtocolHandler::GetBlockState`/`SetBlockState`). Scenario
  `app-link-always-allow`.
- 25 Nov 2026: **engine-159.0.8154.45-6** (-5 was published the same night with the Mission Control change on every
  hidden host window, a profile's page host too; that host is the parent of extension popups, and
  `extension-open-popup` then failed 2 of 3 runs against 2 of 2 on -4, so -6 keeps the change to DevTools windows
  and -5 was never pinned). DevTools take the keys back after the element picker (#778, PR #812 by
  rushelex). The frontend hooks report `InspectorFrontendHost.bringToFront` (`kDevToolsDockScript`) and the picker's
  action turning off (`kDevToolsPanelScript`) as `__cra_devtools_keys`, and the bridge passes it on as
  `browserDevToolsWantsKeys:`: a pick clicks the page, which kept the keys until DevTools were clicked. And
  Chrome's never-seen DevTools window (`StrayWindows`, `TYPE_DEVTOOLS`) is transient and out of the ⌘` cycle, so
  Mission Control no longer shows one empty window per page with DevTools. Scenario `devtools-picker-keys` (fails on -4: `chromeExposed=1`,
  `focus=page` after the pick).
- 26 Nov 2026: **engine-159.0.8154.45-11** (on -10's layer), no download arrow of Chrome's over a page Cra hosts (#774,
  `cra-download-started-animation.patch`). A download from a link ran Chrome's `DownloadBubbleStartedAnimationViews`,
  aimed at the download button of a toolbar nobody sees. Its popup widget is made without bounds and shown before its
  first frame moves it, so its window came up at the top left of the primary display, and with Cra on a second
  display and another app full screen on the primary one, macOS switched that display to a desktop on every download.
  Cra already throws Arc's download flight. The bridge also counts every `NativeWidgetMacNSWindow` ordered onto the
  screen and the ones that come up off every Cra window (`chrome=` `chrome-away=` `last-away=` in
  `cra://debug?pageWindows=`). Scenario `download-arrow-off-primary` (fails without the patch: `chrome-away=1
  last-away=NativeWidgetMacNSWindow@0,1439,1x1`).
- 30 Nov 2026: **engine-159.0.8154.45-25**, an extension can't discard a page Cra shows (#811,
  `cra-shown-pages-tabs-discard.patch`). Every page Cra shows is a tab of the profile's never-shown Browser, and only
  the focused one is its active tab, so a tab manager's memory saver (VertiTab: `chrome.tabs.update(id,
  {autoDiscardable: true})`, then `chrome.tabs.discard(id)` for tabs idle five minutes, the active one skipped)
  discarded a Little Window's page while the main window had focus. Its renderer ended, nothing loaded it again, and
  the window stayed white. `TabsDiscardFunction` now refuses a tab whose `WebContents` isn't `HIDDEN` (shown, or
  in a covered window) with Chrome's own "Cannot discard tab" error; a hidden tab still discards and loads again
  when shown. The bridge also names `TERMINATION_STATUS_NORMAL_TERMINATION` "normal exit" in `page process ended
  (…)`, which had said "unknown" for every discard. Scenario `extension-discard-shown-page` (fails on -24:
  `discard little: discarded`).
- 30 Nov 2026: **engine-159.0.8154.45-26**, a site's service worker answering a page in the back/forward cache that
  another of the site's workers controls no longer crashes Cra (crash-sw-postmessage-bfcache,
  `cra-service-worker-bfcache-evict.patch`). `PostMessageToClient` evicts a cached client, and
  `EvictBackForwardCachedControllee` took it out of the answering version's `bfcached_controllee_map_`, which only
  the client's controller fills: `CHECK_GT(count, 0u)` in `RemoveControlleeFromBackForwardCacheMap` (crbug.com/341322515),
  on the browser's main thread. The answering worker can be an update being installed or a worker with another scope
  (`clients.matchAll({includeUncontrolled: true})`, or a message's `source` kept until the page has gone on). The
  client's controller now evicts it, so its maps and `controllees_to_be_evicted_` stay right for `Uncontrol()`.
  Scenario `sw-postmessage-bfcache` (crashed on -25 with the 0.1.60 report's frames; the page now comes back loaded
  again).
- 1 Dec 2026: **engine-159.0.8154.45-27**, userscripts run again (#908). Chromium's crrev.com/1750554, in 159's
  branch, gave a `CustomEvent`'s `detail` object as `null` in every other world when the event was built with the
  `CustomEvent` of an iframe that has since been removed. Tampermonkey 5.5 builds its bridge's events that way (from
  a sandboxed iframe it removes after setup), so its `content.js` threw "String.prototype.indexOf called on null or
  undefined" on every page and no userscript ran. `blink-detached-realm-serialization.patch` is Chromium's own fix,
  crrev.com/c/8857303 (crbug.com/589373187, on main and 156's branch but not 159's): the detail is copied in the
  removed iframe's realm while its V8 context lives, and SharedArrayBuffers still aren't shared from it. Scenario
  `userscript-detached-event-detail` (on -26: `details live null`).
- 2 Dec 2026: **engine-159.0.8154.45-28**, a call's automatic Picture in Picture stays up after a space switch (#1044).
  With Settings ▸ Tabs & Links ▸ Behavior ▸ "Also when you switch to another space" on, Google Meet's window opened and Chrome closed
  it again 10–25 ms later: `AutoPictureInPictureTabHelper::MediaPictureInPictureChanged` shuts an automatic window
  whose tab is still active and visible, and on a switch to an empty space or to another profile's space nothing else
  became the active tab of the call's Chrome window. `auto-pip-tab-hidden.patch` now marks the tab hidden from
  `CraOnTabHidden()` until `OnTabBecameActive()`, so `IsTabActiveAndVisible()` and the occlusion observer leave the
  window alone until Cra shows the tab. Scenarios `meet-auto-pip-space-switch` (another profile) and
  `meet-auto-pip-empty-space` (on -27: `closed after 20 ms` / `17 ms`).
- 2 Dec 2026: **engine-159.0.8154.74-1**, Chrome 159.0.8154.74 for the security fixes of Chrome stable 158.0.8127.108
  (1 Dec, 131 CVEs, 16 critical; #1086). The tag has all but three, which Chromium merged to its branches after it;
  Cra carries those commits as patches, each with its CVE and Chromium's own `Bug:` line in its header:
  `blink-webxr-swap-chain-uaf.patch` (CVE-2026-141808, ae0318515aca on branch-heads/8154),
  `blink-xr-camera-update-uaf.patch` (CVE-2026-141848, M158's 9d087211a3ad) and
  `blink-replaced-selection-resource-subtree.patch` (CVE-2026-141727, M158's bae452ef1dd1). `scripts/engine-security.py`
  counts a fix a series patch names, so `scripts/check-engine-update.sh --check` (release.sh's gate) passes; drop
  each patch once a tag has its fix. `blink-detached-realm-serialization.patch` (#908) is gone: 159.0.8154.74 has
  Chromium's own merge of it (e924828a). `cra-links.patch` moved with 158's direct-launch change in
  `HandleExternalProtocol`; nothing else moved, and .74's outputs built on .45's.
- 2 Dec 2026: **engine-159.0.8154.74-3**, an extension's current window follows the page Cra focuses (#1066). Chrome
  takes an extension's current window (chrome.tabs.create with no window, windows.getCurrent, windows.onFocusChanged)
  to be the browser activated last, and Chrome's windows here are hidden page hosts that never activate, so Imagus
  Reborn's tab next to an incognito page (`openerTabId`) failed and its retry opened in a normal window.
  `makeChromeActiveTab` now makes the page's host the active browser (BrowserActiveStateManager), the host shown
  before resigning first. Scenario `extension-tab-from-incognito` (both a tab by its opener and one in the page's
  window land in the incognito window).
- 2 Dec 2026: **engine-159.0.8154.74-2**, closing a tab with a page dialog still open or waiting no longer crashes
  Cra (crash-page-dialog-pending-closed). WebContentsImpl clears its observers' `web_contents()` before it destroys
  its user data, so `~TabModalDialogManager` closing Cra's native page sheet (#951) or a background tab's waiting
  alert reached `LogDialogDismissalCause`'s UKM lookup on a null WebContents. Chrome's own dialogs are closed earlier
  by WebContentsModalDialogManager. `cra-dialog-dismissal-detached-contents.patch` skips the UKM record once the
  WebContents is gone (the dismissal callback still runs). Scenario `page-alert-pending-sleep` (a background tab's
  alert waits, the tab sleeps and its page closes, then Cra quits): signal 11 on -1, passes on -2.
- 30 Nov 2026, for the next engine release: **Cra's own sheet for Chromium's extension install prompt** (#998,
  `cra-extension-install-prompt.patch`). `ShowExtensionInstallDialogImpl` asks `cra::g_extension_install_prompt`
  (`hooks/cra_extension_install_hook.h`) before it makes its dialog, with the dialog's delay before Add takes a click.
  For a page of Cra's whose delegate answers `browser:asksExtensionInstall:…`, `cra/extension_install_prompt.mm` hands
  the prompt to the app as CraCore's `ExtensionInstallAsk` dictionary, and the app shows Arc's sheet with Dia's
  "It can:" box when it takes the prompt (a plain install; every other prompt stays Chromium's). The layer then holds
  what the dialog would have and runs `done` once, as the dialog does: Add Extension accepts; Cancel, Escape and the
  window closing cancel, and so do the extension being uninstalled and its profile shutting down, which take the
  sheet down on the next turn. An app without the method gets Chromium's dialog, and an app on an engine without the
  patch is never asked. Scenarios `extension-install-engine-prompt` (Cancel and Add Extension) and
  `extension-install-engine-prompt-escape-close` (Escape and the window closing), no line on an engine without the
  patch. On an engine with it, `extension-crx-drop` (#593) and `extension-crx-drop-mv2` (#1065) answer Cra's sheet and
  `extension-dialogs` (#349) reads it on the screen, where they met Chromium's dialog before.
- 2 Dec 2026: **engine-159.0.8154.74-4** = -3 + Cra's extension install sheet (#998, PR #1101) + WebRTC as in Chrome
  and Arc (#1046: mDNS-masked local address, Chrome's default IP policy) + a DevTools session that outlives its page
  no longer crashes Cra (crash-page-enable-no-host). When Chrome shows a prerendered page in a tab it moves that page's
  DevTools host onto the tab and disconnects the one there (`WillSwapFrameTreeNode` → `DisconnectWebContents`), whose
  sessions stay attached to no page; `PageHandler::Enable` is the one Page method that read the page without checking
  (`cra-page-enable-detached-host.patch`). Cra's own page session now follows the page to its host
  (`PageSession::LostItsPage`), and after a prerendered page is shown it puts Cra's page scripts on again. Cra's session
  keeps Chrome from prerendering in its tabs, so scenario `page-session-host-disconnected` disconnects the host
  through `cra://debug?pageSession=disconnect` and enables Page from a new client there: signal 11 without the fix.
- 3 Dec 2026: **engine-159.0.8154.74-8**, a page keeps taking keys, clicks and scrolling after an input event it can't
  read (#1173). Blink refuses a DispatchEvent whose event has a position that is not a finite number (gfx::PointF's
  reader) or a type that is no key, mouse, wheel, gesture or touch, and the renderer then drops the widget's
  WidgetInputHandler pipe for good: the page paints, takes no input, and ⌘R, which goes to the page first, never
  comes back to the menu. Reported coming back to a Google Doc with ⌘Tab ("Message 10 rejected by interface
  blink.mojom.WidgetInputHandler" in chromium.log). `cra-input-unreadable-events.patch` drops such an event in
  `InputRouterImpl::FilterAndSendWebInputEvent`, answered as if the page had no handler for it, and logs it; the Mac
  event builder logs the NSEvent and the page view's ancestors when it makes a position that is not a number, so the
  next report says where the event came from. Scenario `page-input-unreadable-event` hands the page view a mouse
  exit at a NaN point through `cra://debug?pageUnreadableMouse`: typing stops reaching the page on -7, passes on -8.
- 4 Dec 2026: **engine-159.0.8154.74-9**, no window of Chrome's find bar at the display's corner (#1108). Cra's Find
  runs the find session of the page in front, a tab of the profile's never-shown Browser, and Chrome builds its own
  find bar for a Browser when a tab comes in while the active tab's session runs (`Browser::OnTabStripModelChanged`):
  Live Calendar's hidden page every five minutes, a link opened in a new tab. Its `FindBarHost` is a 1×1 window, a
  child of the page host, that a resize left at the primary display's top-left corner, so Exposé and Mission Control
  outlined the whole window group from there. `cra-find-bar-hosted-page.patch` skips it for a page that carries
  `views::CraHostedPageKey`. Scenario `find-hidden-page-no-chrome-find-bar` (Find, a resize, `hiddenPageScript`):
  Chrome's window is on screen at (0,1116) 1×1 on -8, none on -9.
- 8 Dec 2026: **engine-159.0.8154.74-23**, answering an iframe's alert after its page removed the iframe no longer
  crashes Cra (crash-dialog-closed-frame-gone). `WebContentsImpl::OnDialogClosed` tells every enabled DevTools
  `PageHandler` the dialog closed with `rfh->devtools_frame_token()`, but `rfh` is looked up by id then and is null
  once the frame that asked is gone. A navigation cancels a page's dialogs; a removed cross-site iframe doesn't, so its
  sheet stays up until the user answers it. Cra enables DevTools' Page domain on its own for its document-start
  scripts, so no DevTools window is needed. `cra-dialog-closed-frame-gone.patch` binds the frame's token when the
  dialog opens and hands DevTools that. Scenario `dialog-closed-frame-gone` (a cross-site iframe's alert, the parent
  removes the iframe, OK): signal 11 at 0x1450 on -21, passes on -23. -23 also carries
  `cra-notifications-modern-client.patch` (#1310): page banners from the browser's process through
  UNUserNotificationCenter, behind the CraModernNotifications feature, off unless Cra enables it.
- 11 Dec 2026: **engine-159.0.8154.74-29**, a tab whose page went loads its page from the server when it's shown
  again, as Arc's tabs show the current page (#1533). A tab's saved back and forward list given back after a relaunch,
  a reopen or an unload (`Cra.restoreHistory`, `RestoreType::kRestored`) loaded as a `RESTORE` navigation, and a page
  kept through a discard (`Cra.load`) as `HISTORY_DIFFERENT_DOCUMENT`: both with `LOAD_SKIP_CACHE_VALIDATION`, so a
  sidebar tab showed what its page had when it went until ⌘R. `cra-returning-page-loads-fresh.patch` marks the entry
  that `NavigationController::LoadIfNecessary` loads (the controller's `needs_reload_`), and its main-frame request
  validates the cache instead, keeping the entry's page state (a reload would drop the scroll position, #273). Back and
  forward still take the cache; a form post's page still comes from the cache only. Scenario `restored-tab-loads-fresh`
  (/fresh, no-cache, titled with the server's count): "fresh 1" after sleep and after relaunch on -28, "fresh 2" and
  "fresh 3" with the scroll position kept on -29.
- 16 Dec 2026: **engine-159.0.8154.108-1**, Chrome 159.0.8154.108 for the security fixes of Chrome stable's 15 Dec
  update (236 CVEs, 11 critical; #1784), a newer build on the same branch, so the checkout was reused. Two of the three
  carried CVE patches are in the tag and are gone (`blink-webxr-swap-chain-uaf.patch`,
  `blink-replaced-selection-resource-subtree.patch`); `blink-xr-camera-update-uaf.patch` (CVE-2026-141848) still isn't
  on 159's branch and stays. `cra-cast-dialog.patch` moved with Chrome's change to `CastDialogCoordinator::Show`, which
  now returns whether the dialog is still up: `ShowDialogCentered` passes Cra's parent window into the call Chrome now
  wraps in an `if`. Every other patch applied unchanged. `scripts/check-engine-update.sh --check` passes.
- 17 Dec 2026: **engine -7** (#1768, Victor: "Rebrand it to Cra, and hide settings that conflict").
  - Chromium's product strings say Cra (`rebrand_strings.py`, run by `apply-patches.py` on its scratch copies of
    `chrome/app/chromium_strings.grd`, `settings_chromium_strings.grdp`, `components/components_chromium_strings.grd`
    and their 162 .xtb files): chrome://settings/help is About Cra, "Copyright 2026 The Cra Authors", and its license
    line still links the Chromium project ("Cra is made possible by the Chromium open source project…"). ChromiumOS
    keeps its name. The trap: grit finds a translation by an id fingerprinted from the English text, so changing the
    English alone would have put every language back to English; the .xtb ids are rewritten with grit's own ids from
    before and after. On Chrome's files 692 of chromium_strings' 1036 messages and 20 of components' 23 change id; in
    da, de, ja, fi, sv, ru and zh-CN all 945 and 23 translated messages still find their translation. The name is
    replaced inside translated words too (Danish "Chromiums" → "Cras", Finnish "Tietoja Chromiumista" → "Tietoja
    Craista"), since leaving them kept the old name on Finnish's About page. Scenario `chromium-about-cra-danish`.
  - The product logo (chrome://theme/current-channel-logo, IDR_PRODUCT_LOGO_16/32 and the unscaled 16–256) is Cra's
    icon from resources/AppIcon.icns (`branding/theme`, copied by apply.sh), without the eXIf chunk sips writes, which
    grit drops, so what chrome://theme serves is the committed file byte for byte.
  - `settings-cra-owns.patch` hides the chrome://settings rows Cra's own Settings control: Warn before quitting, the
    Default browser page, the default search engine row, Always use secure connections (Cra writes both HTTPS-First
    prefs from its switch at every profile load), Use secure DNS, the download location and Ask where to save (and so
    the Downloads page), and Spell check. Memory Saver stays: Cra's tab sleeping neither reads nor writes it, and its
    "Always keep these sites active" list is Cra's own (#458). Scenario `chromium-settings-cra-owns`.
  - `apply-patches.py` reads Chrome's copies with one `git cat-file --batch`: a `git show` a file took 0.2 s in this
    checkout, 97 s for the series and the translations, now 7 s.
- 17 Dec 2026: **engine-159.0.8154.108-8**, two crash fixes. `cra-accessibility-selection-no-node.patch`: an
  assistive app that sets a text range as a role=tab element's value (`-[AXPlatformNodeCocoa setAccessibilityValue:]`
  turns a tab's value into `kSetSelection`) sends a selection that names no node, and
  `BrowserAccessibility::AccessibilityPerformAction` read the missing node as a leaf (a 1.0.0 crash report); such a
  selection now selects nothing. `cra-helper-framework-gone.patch`: a helper started while Cra.app is being replaced
  runs from a versioned framework whose folder has lost its files, and stopped on Chrome's checks on its bundle
  (`SetOverrideFrameworkBundlePath`) or ICU data (`InitializeICU`), helper crash reports on 1.0.1's release day.
  `ChromeMain` now returns `CHROME_RESULT_CODE_MISSING_DATA` first when a child process's
  `Versions/<v>/Resources/icudtl.dat` is gone. Scenarios `accessibility-tab-set-selection` (SIGSEGV on -6) and
  `helper-framework-gone` (both renderer helpers on SIGTRAP on -6) pass on -8.
- 18 Dec 2026: **engine-159.0.8154.113-1**, Chrome 159.0.8154.113 for the security fixes of Chrome stable's 17 Dec
  update (16 CVEs, CVE-2026-155242 critical; #1925), a newer build on the same branch, so the checkout was reused after
  `git checkout -- .` put Chrome's own files back (the sync's tag checkout stops on files the patches changed;
  `apply-patches.py` rebuilds them from Chrome's copies either way). Every patch applied unchanged, with -9's history
  import, -10's and -11's changes; `blink-xr-camera-update-uaf.patch` still isn't on the branch and stays.
  `scripts/check-engine-update.sh --check` passes.
- 19 Dec 2026: **engine-159.0.8154.113-2**, the first engine built with the CraCEF → CraEngine rename (0308b8463; the
  class keeps its CraCEFRuntime runtime name). The page menu's Chrome commands Cra doesn't take over make the page
  right-clicked Chrome's active tab first, so Reload in a Little Window that isn't key reloads its own page, not the
  browser window's (#1979, scenario `page-menu-reload-little-window`; the test hook runs IDC_RELOAD, IDC_BACK and
  IDC_FORWARD). An extension's `chrome.downloads.download` path below Downloads reaches the app whole, folders and
  all (#1982, `extension-download-folders`). arm64 passed `web-features` (109 scenarios).
- 19 Dec 2026: **engine-159.0.8154.113-3**: a page a click opens in a Peek starts with that click, as the tab Chrome
  would have opened does, so its video may start with sound (YouTube's watch page; #2103, scenario `peek-autoplay`).
  The Peek loads the link itself, as if typed, and Chrome's autoplay rule (document-user-activation-required) never
  saw the click. The bridge notes a click that carries over by Chrome's own rule (ShouldPropagateUserActivation:
  same host or site, http(s)) when the app is asked whether a link peeks, and the Peek's first load of that address
  takes it as `was_activated`. Bridge only, no patch. arm64 passed `web-features` (92 run, the 19 that take the screen
  skipped; the only misses were the recorder's 0.1 % budget under peer load).
- 19 Dec 2026: **engine-159.0.8154.113-4**: the sidebar's spaces, folders and pinned tabs are in each profile's Chrome
  bookmarks, so chrome://bookmarks lists them and its Export writes them to a bookmarks file (@rei_notion on X;
  `cra/sidebar_bookmarks.mm`, CraCore `SidebarBookmarks`, scenario `sidebar-bookmarks`). The bridge class is exported
  as CraEngineRuntime now: the CraCEFRuntime runtime name it kept since the rename is gone from CraEngine.h and
  apply-patches.py's CLASSES, so an app from this pin needs this engine or a later one. Bridge only, no patch.
  arm64 passed `web-features`' functional checks (79 passed and 19 that take the screen skipped in the run; the 13
  misses passed every expect one at a time, and their recorder-cost misses (0.1 % budget) came out the same on -3 and -4
  in alternating runs, about 0.085 % each, under peer load).
- 19 Dec 2026: **engine-159.0.8154.113-5**: -4 crashed Cra at launch on GitHub's macOS runners (CHECK in
  PermanentFolderOrderingTracker::GetIndexOf from BookmarkMergedSurfaceService::BookmarkNodeAdded). The sidebar
  bookmarks mirror, waiting for a profile's bookmarks to load, added its folders from inside the model's load notice,
  so an observer told after it (the merged bookmarks service, started late on a slow Mac) saw nodes in a model it
  hadn't seen load. It now adds them in a task posted after the notice (crash-sidebar-bookmarks-before-load, scenario
  `sidebar-bookmarks-before-load`: a second profile loading after its tree came; the engine logs whether that apply ran
  inside the notice). Bridge only, no patch.
- 19 Dec 2026: **engine-159.0.8154.113-6**: two Blink patches and a bridge change.
  - Links between sites (#2070): `cra-paint-holding.patch` keeps the page left on screen until the next one draws
    content, for up to 4 s (`kCommitDelayDefaultInMs`, Chrome's 500 ms), and a contentful document's first empty
    paint doesn't end that wait. The bridge's `CraBrowser.handoverColor` paints the gap in the colour of the page
    left. Arc 1.178 holds the page left the same way. Scenario `cross-site-link-no-white`.
  - Dark websites (#2109): `cra-dark-site-own-theme.patch` leaves force dark off while a page's own background is
    dark, as for `color-scheme: dark` (YouTube declares `normal`). Scenario `dark-websites-undeclared-dark`.
- 20 Dec 2026: **engine-159.0.8154.113-7**: a Blink patch and a bridge change, both from pull requests.
  - Dark websites (#1921, Yegor Korobeynikov): `cra-dark-websites-background-threshold.patch` inverts a background
    from brightness 150, the threshold text uses, instead of Chrome's 205, so a mid-bright background (NS.nl's
    yellow, 196) is darkened with the dark text on it instead of staying bright under text made light. Scenario
    `dark-websites-mid-bright`.
  - Copy Image (#2058, PR #2129 by DuroCodes): the bridge adds `ImageCopiedToast` to `--disable-features`, so Copy
    Image shows no "Image copied" pill, as in Arc. Scenario `silent-copy-image` (the switch); the toast itself is a
    release-checklist line.
- 20 Dec 2026: **engine-159.0.8154.113-8**: test hooks for Copy Image (#2058) and a patch that keeps scenarios off the
  Mac's clipboard.
  - `cra-test-pasteboard.patch`: with `CRA_TEST_PASTEBOARD` set (a scenario's test copy), Chromium copies to and
    pastes from that named pasteboard, the one `cra://debug?pasteboard` reads, instead of the Mac's.
  - The bridge's page menu hook runs `IDC_CONTENT_CONTEXT_COPYIMAGE`, and `CraEngineRuntime.chromeToastState` reports
    Chrome's own toast over a page (`cra://debug?chromeToast=`). Scenario `copy-image-no-toast`: the image is on the
    pasteboard and no toast shows. Copy Link Address still shows Chrome's "Link copied" toast (`showing 0`), which is
    how the readout was checked.
- 21 Dec 2026: **engine-159.0.8154.113-9**: extension tab groups (#2096, PR #2122 by Toni Biocic).
  - The bridge watches each Browser's TabStripModel for group changes an extension makes (chrome.tabs.group,
    chrome.tabGroups.update, chrome.tabs.ungroup) and tells the app each changed group once the change is done, with
    its title, colour and pages (`+[CraEngineRuntime setExtensionTabGroupHandler:]`). BUILD.gn depends on
    `//chrome/browser/ui/tabs:tab_group`. Scenario `tab-group-from-extension`.
- 21 Dec 2026: **engine-159.0.8154.113-10**: Dark websites darkens a light page over a dark body again (#2326).
  - #2109's check (engine -8) took a dark body for a dark page, so a light app covering one stayed white; Gmail has
    themes that paint the body rgb(17,17,17). `cra-dark-site-own-theme.patch` still takes a dark body at once (no
    flash on YouTube's dark theme), then hit-tests five points of the window, at most every 250 ms and only on such
    pages, and leaves force dark off only when most of what shows there is dark. Scenario `dark-websites-light-app`.
  - Built before #2321's bridge change (Save Image As… asks where to save) landed: that needs -11.
- 21 Dec 2026: **engine-159.0.8154.113-11**: no blank frame between two pages of a site (#2332).
  - `cra-page-picture.patch`: the page a link leaves stays on screen until the next page's own compositor has drawn.
    Chromium shows it by hosting the old compositor's CAContext in the new page's view, and `cra-page-compositor.patch`
    had the old compositor draw an empty one-pixel frame as it was hidden, so about one link in five showed the
    page's bare background for a frame. The old compositor now stops as it is and is emptied a second later, one of a
    closed page lives that second too, and a page back from the back/forward cache borrows the picture as well.
  - The bridge turns off Core Animation's own cross-fade of the page area as Chromium adds and removes page views: it
    ran for a quarter of a second whenever a page left the back/forward cache.
  - Scenario `same-site-link-no-flash`; `cross-site-link-no-white` no longer allows the bare colour for a frame.
  - The first engine with #2321's bridge change (Save Image As… asks where to save, scenario `save-image-as-asks`) and
    with `cra-extension-tab-group-maker.patch` (which extension made a tab group, #2096).
- 22 Dec 2026: **engine-159.0.8154.113-12**: a web app's window comes forward when its page asks (#1914).
  - `page-activate.patch` answered for every window, web apps' own too, so a web app's `window.focus()` (from its
    picture in picture window) changed the menu bar but left its window behind Cra's. The page activation hook now
    says whether the page is Cra's; for a page in a web app's own window Chrome brings the window forward itself.
    Scenario `web-app-pip-focuses-window`.
  - `CraEngine setPageEndedHandler:` tells the app which page's process ended, how, and with what code, and when that
    page has a process again (#2360). An app that asks for it checks `respondsToSelector:` first.
- 22 Dec 2026: **engine-159.0.8154.113-13**: an extension Cra loads from its folder is loaded again at a launch, not
  installed again (#2402).
  - `extension-loaded-again.patch`: Chromium installs a `--load-extension` extension at every launch. That cleared its
    registered scripts, alarms, listeners and block lists, and sent `runtime.onInstalled` each time instead of
    `onStartup`: Tampermonkey's scripts were off and Chrono opened its welcome page. In the same version, from the
    same folder, it is now only loaded. A new version, a reload and a first load are still an install.
  - Its install checks end after Chromium has told the other extensions that the browser started, so
    `ProcessManager::CraOnExtensionLoadedAgain` tells it then. Scenario `extension-state-kept`.
- 22 Dec 2026: **engine-159.0.8154.113-14**: dead keys in password fields, a page's picture without a screenshot,
  remote debugging, Translate on selected text.
  - `cra-password-dead-keys.patch`: with a plain keyboard layout a password field takes dead keys (#2310). macOS still
    can't read its text, input methods stay off, and Show Password doesn't bring macOS' text changes in. Scenario
    `password-dead-keys`.
  - `-[CraBrowser copyPictureInRect:pixels:completion:]` copies part of the frame on screen at the size asked for;
    the toolbar's colour and the switcher's thumbnail took two full-size screenshots a load (#2230). Scenario
    `page-picture-copy`.
  - `copy-session-storage.patch`: a sign-in link's Peek starts with the tab's session storage (#2322). Scenario
    `peek-tab-session`.
  - `cra-remote-debugging.patch`: "Allow remote debugging" at chrome://inspect works beside Cra's own debugging pipe, and
    Cra asks before each connection (#2427). Scenario `remote-debugging-asks`.
- 22 Dec 2026: **engine-159.0.8154.113-15**: three crash fixes.
  - `cra-launch-without-descriptors.patch`: with no file descriptor left, starting a page's process quit the whole
    browser. Now that page fails to start and the others stay (crash-no-descriptors-left). Scenario `no-descriptors-left`.
  - `cra-shared-worker-attach-ended.patch`: a debugging tool that attached again to a shared worker that had ended quit
    Cra. It is refused now (crash-shared-worker-attach). Scenario `debug-ended-shared-worker`.
  - The debugging pipe goes straight over the /dev/null Cra holds on descriptors 3 and 4, so a file another thread
    opens at launch can't take one (crash-launch-pipe-race). Scenario `launch-opens-files`.
  - Translate "…" on selected text (#2131, notdanna), its popover placed right in another site's frame too. Scenario
    `translate-selection`. An agent's clean session gets an empty off-the-record profile (#2273, Zingzy).
- 23 Dec 2026: **engine-159.0.8154.113-16**: one crash fix, and a live folder can post.
  - `cra-crash-dump-rosetta.patch`: "Exit page" in "Page Unresponsive" quit the Intel Cra on an Apple silicon Mac.
    Chrome writes a crash report of the page first, and Crashpad expected the main program last in macOS's list of what
    a process has loaded; under Rosetta it is third (crash-hung-page-dump-rosetta). Scenario `hung-page-dump`, which
    fails without the patch on the Intel app only.
  - `+postPluginURL:json:headers:profilePath:completion:` sends a live folder's session request as a POST of JSON
    (`fetch.mm`), which is the only way Notion lists the pages you opened lately (#1918). `fetchPluginURL` still sends
    the same GET. Scenario `live-folder-post`.
- 23 Dec 2026: **engine-159.0.8154.113-17**: uBlock Origin can be shared across profiles (#2521).
  - `+installPackage:extension:manifest:profilePath:completion:` installs a signed .crx in a loaded profile without
    asking again (`cra::InstallPackage`, Chrome's own CrxInstaller). Chrome checks the signature, that the package is
    that extension's, and that it asks for no more than the copy the person has. Cra calls it for uBlock Origin only,
    whose releases are its one source since the Web Store took it down. Scenarios `ublock-origin-shared`,
    `ublock-origin-shared-refused`.
- 23 Dec 2026: **engine-159.0.8154.113-18**: an extension's side panel sends its requests without a tab (#2534), and
  see-through frames on a dark page stay see-through (#2541).
  - `extension-side-panels.patch` also covers `ChromeExtensionsBrowserClient::GetTabAndWindowIdForWebContents`, which
    names the tab of a request. A network rule for requests without a tab (`tabIds: [TAB_ID_NONE]`) skipped the panel,
    because Cra hosts it in a tab of its own, so Claude's dictation was refused. Scenario `extension-side-panel-rules`.
  - `cra-dark-page-frames.patch`: with Dark websites on, a page that is dark without declaring it (#2109) tells its frames
    it is dark. They were told it is light, so a see-through one painted a solid dark box over the page (#2541). A frame
    that paints its own dark background gets no canvas under it. Scenario `dark-websites-frames`.
- 23 Dec 2026: **engine-159.0.8154.113-19**: Picture in Picture takes a video whose page opted out, in a frame too (#2320).
  - `PictureInPictureScript` in the bridge, which View ▸ Picture in Picture and a player in an iframe go through, skipped a
    video made with `disablePictureInPicture`. The flag now comes off for the request and goes back on when the video is
    home or the page refuses, as Cra's own request already does for a video in the page. Scenarios `pip-opted-out-frame`,
    `pip-opted-out-menu`.
- 24 Dec 2026: **engine-159.0.8154.113-20**: a link Cra opens itself turns the visited colour on its page (#2609).
  - Chromium keeps visited links apart by link, page and frame, and learns the page and the frame from a LINK load with an
    opener and an initiator. A Peek, a Little Window, a split pane and the page menu's "Open Link in New Tab" load the
    address afresh, as if typed, so their links stayed unvisited. The bridge now keeps the link a click or the menu asked
    the app to open (`OpenedLink`, which was #2103's `PeekClick`), and that address's next load within five seconds goes as
    the link's own new tab would: LINK, the frame's origin, the referrer the page allows, and the page as its opener in
    `HistoryTabHelper`. A load in another profile (Open Link in Incognito Window) gets none of it. Such a visit no longer
    counts as a typed address, either.
  - `cra-links.patch`: `g_link_open` also gets the frame's origin and the referrer, and an Option-clicked link's download
    says which frame asked (`DownloadManagerImpl::InterceptDownload`). Scenario `peek-link-visited`.
- 24 Dec 2026: **engine-159.0.8154.113-21**: Arc's site searches go into the profile's keywords (#2563), Cra's own words
  in Chromium's menus follow the app's language (#2608), and the app can change an extension's tab group (#2622).
  - `site_search.mm`: `+[CraEngineRuntime seedSiteSearches:profilePath:completion:]` puts Arc's sites into a profile's
    TemplateURLService as active rows Chromium doesn't replace, so the search engines page lists them and removing one
    there ends its Tab. Which rows, and once per profile, is CraCore's `SiteSearchSeed`. Scenario
    `site-search-removed-stays-removed`.
  - `setSplitViewTitle:littleWindowTitle:captureImageTitle:` and `setManagedExtensionTitle:removalHint:` take the texts
    from the app. `extension-managed-by-cra.patch` sends the removal hint to chrome://extensions as
    `ControlledInfo.craRemovalHint`, in the WebIDL and in `tools/typescript/definitions/developer_private.d.ts`, which is
    kept by hand. Scenarios `l10n-page-menu`, `l10n-managed-extension`.
  - `+[CraEngineRuntime editTabGroup:title:color:addingPages:removingPages:]` changes a group's title and colour and
    takes pages in and out through the Browser's own TabStripModel, so an extension hears of it as of a change in
    Chrome's tab strip (chrome.tabGroups.onUpdated and onRemoved, chrome.tabs.onUpdated with `groupId`). No patch. The
    app (`EngineTabGroups`) checks `respondsToSelector:` first. Scenario `tab-group-edits-reach-extension`.
- 24 Dec 2026: **engine-159.0.8154.113-22**: Zingzy's three speed changes (#2231, #2635, #2636), and the app hears when
  graphics fall back to the CPU (#2637).
  - `cra-hidden-compositor-cap.patch`: at most two hidden pages keep a compositor, the ones hidden last. The others give
    their GPU buffers back at once rather than after the 30 s in `cra-page-compositor.patch`. A page that still lends its
    picture to the next one (`cra-page-picture.patch`) is left alone. Scenarios `tab-switch-first-frame`,
    `hidden-tabs-give-gpu-back`, `same-site-link-no-flash`.
  - `cra-prune-component-updater.patch` and `cra-no-persistent-histograms.patch`: no downloads for parts Cra doesn't use,
    and no mapped histogram file. The security lists stay, and so does ZxcvbnData, which the password Checkup needs. The
    stack profiler and the hang watcher are off, and so is background mode, at run time.
  - `cra-native-scripts.patch`: Cra's document-start scripts reach a page with its renderer's configuration, frames of
    other sites included, and a script in Cra's isolated world is one Mojo call. Before, every tab had a DevTools session
    with `Page.enable` for it. The scripts skip `chrome-extension:` pages, so the bridge runs the isolated one on an
    extension's page as it commits in a tab: tab sleeping asks it for typed text. Scenario
    `extension-page-typed-stays-awake`.
  - After three crashes of the GPU process close together (one is forgiven per five minutes), Chromium draws on the CPU
    until the app restarts. `+[CraEngineRuntime setGraphicsFallbackHandler:]` tells the app, once, from
    `GpuDataManagerObserver`. No patch. The app then offers to relaunch (`AppDelegate+GraphicsFallback.swift`). Scenario
    `graphics-fallback-relaunch`.
- 24 Dec 2026: **engine-159.0.8154.113-23**: Zingzy's faster paths for work done on every request and
  page load (#2639), and memory given back when Cra hides (#2638).
  - The content blocker (`CraContentBlocker.h`) looks hosts up in one flat table, without a lock or an allocation. A new
    list or a paused site swaps in a whole new table, and the old one goes once no lookup is running.
    `scripts/test-content-blocker.sh` runs it under the thread and address sanitizers too.
  - `fingerprinting-protection.patch`: the key for a page's noise is worked out once per page and seed, and WebGL's
    readback takes the pack settings Blink already holds instead of asking the GPU process. The same drawing still reads
    the same twice. Scenario `fingerprinting-protection`.
  - `-[CraBrowser sampleToolbarInRect:…]` reads the toolbar's colour off the copied pixels in the bridge, with no image
    made for the app. macOS converts them to sRGB: Skia's own conversion read #0D1117 as #0D1116 on a P3 screen. The app
    checks `respondsToSelector:` first and copies as before on an older engine. Scenarios `page-picture-copy`,
    `toolbar-colour-dark-canvas`.
  - `cra::TrimMemory` (`+[CraEngineRuntime trimMemoryWithAppHidden:immediate:]`, `Cra.reclaimMemory`): hiding Cra drops
    Chromium's spare renderer, asks background pages without sound to give memory back, and lets their frames go after
    15 s unless Cra comes back first. The back/forward cache stays. Real memory pressure also flushes that cache and
    trims the GPU's. The hidden DevTools and `windows.create` windows stop drawing, and a closed DevTools' window goes.
    Scenarios `app-hidden-trim-and-bfcache`, `devtools-host-window-closes`.
- 24 Dec 2026: **engine-159.0.8154.113-25**: a page Chromium has frozen answers Cra again (#2674). -24 was never
  published.
  - `cra-native-scripts.patch`: Blink keeps a script asked for with `RequestExecuteScript` back while its page is frozen,
    so since -22 hidden tabs went to sleep one at a time, each when Chromium thawed it, and kept their memory until then.
    `blink::WebScopedRunWhileFrozen` lets Cra's own scripts run at once, as DevTools' `Runtime.evaluate` does. A paused
    page (a dialog, the debugger) and one in the back/forward cache still wait. Scenarios
    `frozen-tabs-sleep-together`, `sleep-tabs`.
- 25 Dec 2026: **engine-159.0.8154.113-26**: Dark websites judges a page by its own layout, not by what scrolls in it
  (#2326).
  - Since -10 the five points of the window were read from whatever painted there. In a Gmail theme with a dark body that
    was the open mail, so a newsletter with black margins and dark boxes turned all of Gmail dark and white as it
    scrolled or the window was resized. `cra-dark-site-own-theme.patch` now starts at the outermost element that scrolls
    under each point and takes the background around it (Gmail's panel). Where only the body is painted around it, the
    nearest background counts as before.
  - A page that has been darkened goes back to its own look only when at least four of the five points are dark. Scenario
    `dark-websites-mail-scroll`.
- 25 Dec 2026: **engine-159.0.8154.113-27**: every tab index an extension hears or gives leaves out the pages it never
  sees (#2678).
  - The blank page that holds the hidden window open is first in Chrome's tab strip. `cra-tabs-shown-index.patch` (#1854)
    took it out of `tab.index` and `tabs.query` only: `onMoved` still sent the strip's numbers, one too high, and an index
    given to `tabs.move`, `tabs.create`, `tabs.highlight` or `tabGroups.move` landed one place too early.
  - `cra-tab-indexes-extensions.patch` counts them all the same way (`ExtensionTabUtil::CraShownIndex`, and
    `CraStripIndex` for the way back), `onAttached` and `onDetached` as well, and `chrome.windows` no longer lists the
    blank page among a window's tabs. Scenario `extension-tab-moves-index`.
- 25 Dec 2026: **engine-159.0.8154.113-28**: Zingzy's cheaper checks for dark websites, Boost colours and extension
  buttons (#2665).
  - `cra-dark-site-own-theme.patch`: whether a dark page is dark of its own is checked after restyles as before, at first
    every 250 ms, then slower, 1500 ms at most, while nothing changes. A new background, size or element at the five
    points starts over. The page's size comes from its view, so a style update no longer lays the page out.
    `cra-dark-page-frames.patch` tells the frames only when the answer changed. Scenario
    `dark-websites-delayed-light-app`.
  - `cra-dark-site-own-theme.patch`, a flash without end (X DM, LinkedIn): force dark makes the used color scheme dark, so
    `light-dark()` and system colours compute dark with it. LinkedIn's body, `light-dark(#f4f2ee, #000)`, was taken for a
    dark look of its own, force dark went off, the body turned light, force dark came back on. `TryOwnDarkLook` now turns
    force dark off and looks at the page again in one task, before anything paints, and turns it back on when the dark
    went with it. Scenario `dark-websites-light-dark`: the body changed colour 551 times in 3 s on -27.
  - `cra-boost-tint.patch`: the tint is parsed once per page and change. Plain shapes get their colour worked out on the
    CPU, with the same result as the filter; text keeps the filter, as colour emoji ignore a colour. Scenario
    `boost-tint-emoji`.
  - `extensions-action-updates.patch`: an extension's icon is encoded once, and setting the same icon again sends nothing.
    Scenario `extension-action-same-icon`.
  - `+[CraEngineRuntime setArguments:]`: Cra hands Chromium its command line without the `--remote-debugging-port` and
    `--remote-debugging-pipe` someone started the everyday profile with (`ChromiumArguments`, #2658). What follows a
    `--` now goes after Cra's own switches, which Chromium otherwise took as addresses. Scenario
    `remote-debugging-everyday-profile`.
- 25 Dec 2026: **engine-159.0.8154.113-29**: an agent's hidden tab no longer brings Cra in front of the app in use (#2714,
  gwsbhqt's #2713). `bridge.mm` only, no patch.
  - Chromium shows a new tab's window with `activateIgnoringOtherApps:`, and Cra's window for it is one nobody sees. That
    window now has activation independence, as a panel that doesn't activate, until DevTools take it over.
  - A pop-up from an agent's page that has no tab is dropped in `LinkOpen`: nothing in Cra could take it.
  - A tab a user's page or an extension opens in front still brings Cra forward, asked for by the app
    (`TabActivationRaise.newTabBringsCraForward`). Scenarios `agent-tabs-behind` and `new-tab-brings-cra-forward`.
- 26 Dec 2026: **engine-159.0.8154.113-30**: a page that fades in shows as its fade starts, not 4 s later (#2818).
  `cra-paint-holding.patch` only.
  - Chromium counts nothing drawn at opacity 0 as a contentful paint, so a page whose whole content fades in from 0
    (squig.link) kept #2070's hold on, and a fade doesn't start before its first frame is shown. Content drawn at
    opacity 0 while its opacity is animating now ends the hold; content that stays see-through still waits. Scenario
    `page-fades-in-at-once`.
