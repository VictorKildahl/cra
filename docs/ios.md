# Cra for iPhone

The iPhone and iPad app. Where the Mac app matches Arc, this one matches Arc Search, Arc's
iOS browser: the same screens, measurements, gestures and motion. What it has and what is
still missing is in [ios-parity.md](ios-parity.md); what is known about Arc Search and where
it was learned is in [arc-search-reference.md](arc-search-reference.md).

## Layout

- `iOS/Cra.xcodeproj` — the Xcode project. It uses synchronized folders, so a file added
  under `iOS/Cra` or `iOS/CraUITests` is in the build without touching the project file.
- `iOS/Cra` — the app, UIKit on WKWebView (iOS requires WebKit, and Arc Search uses it too):
  `App` (delegates, launch options, settings file), `Browser` (the root controller and the
  bottom bar), `Search` (the search sheet and suggestions), `Tabs` (tab store, web view,
  tab switcher, favicons), `Theme`, `AI`.
- `iOS/Support/Info.plist` — the app's Info.plist. The build step "Permission prompts" writes its
  permission texts, translated, into the app's `<code>.lproj/InfoPlist.strings` (`scripts/l10n.py infoplist`).
- `iOS/CraUITests` — UI tests that drive the app with real taps in the simulator.
- `Packages/CraCore/Sources/CraCore/Mobile` — the app's decisions and its measured layout:
  `MobileChrome` (search sheet and bottom bar), `MobileTabCarousel` (the tab switcher's
  cards), `MobileSuggestions`, `MobileTabs` (tabs, archive), `MobileSettings`. The layer
  rules in [CLAUDE.md](../CLAUDE.md) apply as on the Mac: a decision that needs no view goes
  in CraCore with a test, and CraCore never imports UIKit.

The app shares CraCore with the Mac app (search engines, typed-address rules, cookie-banner
rules, the sidebar model for synced Spaces). CraCore therefore also builds for iOS 17; the two
pieces that start child processes are Mac-only.

The bundle identifier is `dk.kildahl.cra`, the Mac app's, so both can use the iCloud container
`iCloud.dk.kildahl.cra`.

## Build and run

    scripts/ios.sh run                       # build, install and launch in the simulator
    scripts/ios.sh run -CraDataDir fresh     # with an empty data folder
    scripts/ios.sh shot /tmp/cra.png         # screenshot
    scripts/ios.sh test                      # UI tests; screenshots in build/ios/test-screens; fails when a test fails or none ran
    scripts/ios.sh open                      # show the Simulator window
    swift test --package-path Packages/CraCore --filter Mobile   # the decisions, on the Mac

The simulator boots without a window. `CRA_IOS_SIM` picks the device ("Cra iPhone 17" by
default, created when missing). Xcode only builds for iOS when the iOS platform matching its
SDK is installed: `xcodebuild -downloadPlatform iOS`.

Launch arguments put the app in a state for a screenshot or a test:

| Argument | Effect |
|---|---|
| `-CraDataDir <path>` or `fresh` | A data folder of its own, or a new empty one |
| `-CraOpenURL <address>` | Starts with that page in a tab |
| `-CraType <text>` | Starts with that typed in the search field |
| `-CraSearch NO` | Launches without the search sheet |
| `-CraOpenTo spaces` or `search` | App Settings ▸ Open To for this launch: `spaces` opens on the Mac's Spaces when they are on the phone |
| `-CraShortcut <type>` | Starts as the home-screen quick action of that type would (`change-icon`, `voice-search`, `search`) |
| `-CraFakeModel YES` | Canned answers in place of the on-device model |
| `-CraSummarize YES` | Summarizes the first page once it has loaded |
| `-CraSyncDir <folder>` or `demo` | The folder the Mac's sidebar syncs into, or a made-up sidebar |
| `-CraCloudZone <folder>` | A folder standing in for the CloudKit zone a Mac syncs through (docs/sync-cloudkit.md, #2814) |
| `-CraHoldConnecting YES` | Keeps the Spaces sheet on "Connecting", for a screenshot |
| `-CraDemoSpaces <n>` | With `-CraSyncDir demo`, n more empty Spaces, more than the icon bar fits (#885) |
| `-CraHoldPill YES` | Keeps the New Tab pill pressed in, as under a finger |
| `-CraSyncDelay <seconds>` | Makes each read of the synced sidebar take that long |
| `-CraFakeVoice <text>` | What voice search hears instead of the microphone |
| `-CraShowVoice YES` | Holds the voice overlay up, for a screenshot |
| `-CraOnboarding YES` | Shows onboarding on a test's data folder |
| `-CraCountHaptics YES` | Counts each haptic tick in its control's accessibility value and a hidden `haptic-count` element, for UI tests; pull to refresh has no control, so it only adds to the total |
| `-CraTraceNewTabDrawer YES` | Keeps the new tab drawer's rise, field morph, material, side-button state and plus visibility in hidden `new-tab-drawer-trace` and `new-tab-drawer-drag-trace` elements, for UI tests |
| `-CraTracePrivateDisk YES` | Lists, in a hidden `private-disk-trace` element, every file written since launch that names an open incognito tab's id or site, and whether its icon and picture are in memory, for UI tests |

Writing a UI test (`iOS/CraUITests`): pages are `data:` addresses passed with `-CraOpenURL`, so
no test needs the network. The exceptions are the tests that need a real http(s) page (`PopupTests`' form POSTs, `PlainHTTPTests`, `CertificateTests`, `ExternalLinkTests`, `TabSwitcherIconTests`):
`scripts/ios.sh test` starts `iOS/Tests/popup_server.py` on two free plain-HTTP loopback ports for the run (`RecentTabsTests` uses both), plus an untrusted HTTPS port for `CertificateTests`. XCUITest drops quotes from launch arguments, so a test page has none
(`<button onclick=alert(1234)>`, not `alert('hi')`), and typed addresses have no spaces
(attributes separated by slashes). Web content changed by script does not reach the test's view
of the page: assert on native UI instead (a menu label, a tab card's title).

Data lives in the app's `Application Support/Cra`: `tabs.json` (open and archived tabs),
`settings.json`, and `Snapshots/` with each tab's last picture.

## Matching Arc Search

Arc Search can't run on a Mac: the simulator has no App Store, App Store builds only run on
devices, and there is no Mac version. The reference is recorded footage, measured:

1. The App Store preview video is real footage from an iPhone 15 Pro, 886 × 1920 px at 30 fps,
   so **2.2545 px per point** (393 × 852 pt). `ffmpeg` extracts a frame; runs of colour along
   a row or column give edges to the pixel.
2. The same state is put up in an iPhone 15 Pro simulator (3 px per point), and the same band
   of both is stacked at one scale to compare.
3. The number goes into `Packages/CraCore/Sources/CraCore/Mobile` with a test that states it.

Motion is measured the same way: an edge is followed frame by frame (30 a second) and a spring
is fitted to how fast its distance to rest shrinks (`MobileMotion` has the fitted springs and
the test that states the rate).

That footage is from early 2024. Later builds changed some screens (the tab switcher's left
button became Spaces, the page menu grew rows); for those the reference is the screenshots and
videos listed in arc-search-reference.md, section F. iOS 26 draws a taller keyboard than the
footage's, so bands are compared from the sheet's top edge, not from the screen's.

AI features follow the Mac app's rule: only the device's own Apple Intelligence model, and
hidden where it isn't available. Arc Search's own AI features (Browse for Me, Pinch to
Summarize) used a cloud service that ends on 23 November 2026.

## TestFlight

`scripts/ios-testflight.sh` archives a Release build signed for team 673A7J2J54 and uploads it
to App Store Connect; the build number is the commit count. It signs with the Apple ID in
Xcode ▸ Settings ▸ Accounts, or with an App Store Connect API key given as `ASC_KEY_PATH`,
`ASC_KEY_ID` and `ASC_ISSUER_ID` (the .p8 stays in `~/.appstoreconnect/private_keys`, never in
the repo). The app record for `dk.kildahl.cra` has to exist in App Store Connect before the
first upload. Builds are for iPhone and iPad (`TARGETED_DEVICE_FAMILY = 1,2`); `CRA_IOS_SIM="Cra iPad" scripts/ios.sh test …` runs the UI tests on an iPad simulator.
Create other iPads (13-inch, mini) by hand with `xcrun simctl create "<name>" <type id>`; names must not contain parentheses.

### On the iPhone Duo

The Duo needs the app linked against the iOS 27.1 SDK or newer. iOS keeps an app linked on an older SDK in
compatibility mode there: App Store 0.1.2 (build 1478, iOS 26.5 SDK, Xcode 26.6) showed a black column beside every
page on the closed screen and a phone-sized window in the middle of the open one, while builds from source filled
both. `scripts/ios-testflight.sh` runs `scripts/ios-sdk-check.sh` on the archive and won't upload an older one.

On the Duo, the Spaces sheet's backgrounds (sync intro, Connecting, share prompt, icon bar) run under the status column, while its content stays in the safe area.

The open Duo is treated like a small iPad (#866, Victor's call on 0xJeu's proposal, 27 Nov 2026), decided by
`MobileScreenClass` (an iPhone whose screen's short side is at least 600 pt is `wide`): App Settings and the App Icon
picker open at full height, the bottom bar's tab and menu buttons keep within 540 pt in the middle, the onboarding
Next button and the Spaces buttons are no wider than 540 pt (SheetHost's cap), and the tab switcher stays a carousel
laid out as on the widest iPhone (440 pt) in the middle of the screen. The closed Duo keeps its status icons following
the page, and neither screen has a status band. iPads and iPhones keep their layouts.

On the closed screen held upright and on the open screen, Cra's controls stand in a rail beside the status column
(#1682, `MobileSideRail`; on branch `issue-1682-duo-rail` for Victor to try): the rail is as wide as the column's safe
area (84 pt closed, 69 pt open), the tabs button, the plus (on its end) and the menu stand one above the other at its
bottom, and the page is laid out on the rest of the screen, its whole height, with no bar under it and none to collapse.
The new tab drawer and the page menu come in as sheets of their own rather than growing out of a bar. The closed Duo on
its side keeps the bottom bar (#1230). The column's clock and signal stand on the rail, so they take the rail's ink
(`MobileSideRail.lightStatusText`): dark on the light rail beside a light page even under a black header such as
GitHub's. On a simulator without the Duo runtime, `-CraFakeSideColumn 84` adds the column as a right safe area
(`left:84` for the left), which `SideRailTests` uses; its clock test needs the Duo itself.

App Settings ▸ Duo Layout (#1734, `MobileDuoLayout`, shown only where `MobileSideRail.column` finds the Duo's column)
picks between that Side Column (the default) and Bottom Bar: no rail, the page the full width with the bar along the
bottom as on other iPhones, the column over the page's side. Either way a page gets no side scroll room from the
column (`MobileSideInsets.pageScroll`), so it can't slide over by its width. Bar When Closed (#1916) takes the rail on the
open screen and the bar on the closed one, where the column would cut the page short.

On the closed screen, the search field and the tab switcher’s cards stay left of the status column; the rule applies only to a portrait-shaped window with a side inset, so iPhones keep their layout.

The icon grid's width cap (54074522) already fixed the open-screen icon-step overflow; the onboarding fit rule fixes the demo steps.

Onboarding keeps the iPhone layout and scales down only a step's phone or icon grid when the step would otherwise leave the screen, as on the Duo's open and closed screens.
On the Duo, onboarding's demo phone is a miniature of the Duo's closed or unfolded screen, chosen by a short screen with a one-sided safe-area inset; iPhones and iPads keep the iPhone mock. The Duo status cluster is inset 20 logical points from the top and 26 from the trailing edge to clear the rounded corner and white border. The Duo-only Pinch article continues through the miniature to its clipped bottom edge. Blocking keeps the closed page blank below the photo; on the unfolded page, its article starts below the switch and continues past the clipped bottom edge. The switch keeps the iPhone's proportional bottom offset. Blocking’s outer screen width and white fill apply only to the Duo miniatures, preserving the iPhone’s rounded edges.

The closed-screen harness repro is these two tests, run together on the existing Duo:

```sh
CRA_IOS_SIM="Cra Duo" scripts/ios.sh test CraUITests/GestureTests/testFlickingUpFromTheTabButtonTogglesTheTwoLatestTabs CraUITests/BrowseToggleTests/testBrowseForMeCanBeTheSearchEngine
```

On the unfixed harness the focused card is sought at an iPhone 17's fixed left edge, and
the search-engine row is tapped without scrolling the short Settings sheet into view.

Create the Duo explicitly on the installed iOS 27.1 runtime (find its id with
`xcrun simctl list runtimes`):

```sh
xcrun simctl create "Cra Duo" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo <iOS 27.1 runtime id>
CRA_IOS_SIM="Cra Duo" scripts/ios.sh test CraUITests/GestureTests CraUITests/SettingsTests
```

`scripts/ios.sh` would otherwise create an iPhone 17 under that name. Set posture (closed,
half open, open) in Simulator, not in the script. With Xcode 27.2, `xcodebuild -downloadPlatform iOS` also installs
the Duo's own runtime (`com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4`), Simulator is
`Xcode.app/Contents/Applications/DeviceHub.app`, and its posture buttons (help "Closed", "Partially Open", "Open") can
be pressed through Accessibility without the pointer. The closed and open screens are separate `--display` UUIDs in
`simctl io <udid> enumerate` (1398 × 2034 and 2007 × 2853 px), listed once DeviceHub shows the device. To see what an
older SDK does, stamp a copy of the built app with `vtool -set-build-version iossim 17.0 26.5 -replace` and re-sign it
ad hoc with its entitlements. The harness takes geometry from the app's
window because `app.frame` is portrait-swapped when open. XCTest screenshots can be black on
the inner screen; `CRA_IOS_SIM="Cra Duo" scripts/ios.sh shot /tmp/duo.png` is the picture to
trust. Pass `--display` to `simctl io screenshot` too, or it can return the Duo's unlit display.
On the open screen, `app.windows.firstMatch.screenshot()` produces pixels. The colour check
tries screen, window, then app captures and reports which produced pixels. If all are blank,
it skips, except the promised Spaces background test, which fails on blank or mismatched captures.

StatusBandTests skips on the Duo: the right-hand column or
top-right status cluster has no top safe area, and band placement is an open product question
(duo research, finding 8). StickyHeaderTests also skips on the Duo: with no top safe area,
its "below the band" check means nothing. PageUnderBarTests skips before iOS 26 (no obscured
content insets) and on the Duo (the pixel check).

Expected failures on the **closed** Duo (app bugs and unresolved iOS 27 behaviour; these tests
remain enabled):

| Test | Cause |
| --- | --- |
| `LinkMenuTests/testAPrivateBackgroundTabWaitsInTheRow` | Link long-press menu does not open (unresolved, as Save to Photos) |
| `LinkMenuTests/testAPrivateTabsLinksStayPrivate` | Link long-press menu does not open (unresolved, as Save to Photos) |
| `LinkMenuTests/testSaveToPhotosFromAnImageKeepsTheAppRunning` | Image long-press menu does not open (unresolved) |
| `AppLinkTests/testALinkNoAppClaimsLoadsHere` | iOS 27/unresolved app-link handoff |
| `CustomSearchEngineTests/testACustomEngineTakesTheSearch` | Custom engine not saved after the alert's Save (unresolved) |
| `ExternalLinkTests/testATappedMessageLinkOpensMessages` | iOS 27 Messages handoff |
| `PageRestoreTests/testAScrolledPageOpensWhereItWasAfterTheAppIsClosed` | Page restore unresolved |
| `PlainHTTPTests/testBackFromARefusedAddressReturnsToThePageBefore` | Menu below the 678 pt screen after typing, on a reused simulator only; passes on a fresh Duo (unresolved) |
| `ShareExtensionTests/testTheShareSheetSavesThroughTheExtension` | iOS 27 extension unresolved |
| `AppIconDockTests/testChangeAppIconShowsTheDock` | Intermittent in research; passed rerun |
| `TabSwitcherIconTests/testALoneCardSitsInTheMiddle` | Cards stay left of the status column (closed-screen rule); the test centres on the whole window |
| `TabSwitcherIconTests/testTheFirstAndTheLastCardRestInTheMiddle` | Cards stay left of the status column (closed-screen rule); the test centres on the whole window |
| `TabSwitcherIconTests/testWithTwoTabsBothCardsRestInTheMiddle` | Cards stay left of the status column (closed-screen rule); the test centres on the whole window |
| `GestureTests/testSwipingBackOnAFirstPageArchivesTheTabAndTheOppositeSwipeReopensIt` | The first reopen swipe after the tab row closes is dropped; a second swipe reopens. Unresolved, possibly an app bug, so there is no retry |
| `KeyCommandTests/testCommandLEditsTheAddress` | ⌘L does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |
| `KeyCommandTests/testCommandLSearchesOnTheEmptyHome` | ⌘L does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |
| `KeyCommandTests/testCommandTSearchesForANewTab` | ⌘T does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |

Expected failures on the **open and half-open** Duo:

| Test | Cause |
| --- | --- |
| `AppLinkTests/testALinkNoAppClaimsLoadsHere` | iOS 27/unresolved app-link handoff |
| `ExternalLinkTests/testATappedMessageLinkOpensMessages` | iOS 27 Messages handoff |
| `PageRestoreTests/testAScrolledPageOpensWhereItWasAfterTheAppIsClosed` | Page restore unresolved |
| `ShareExtensionTests/testTheShareSheetSavesThroughTheExtension` | iOS 27 extension unresolved |
| `PlainHTTPTests/testBackFromARefusedAddressReturnsToThePageBefore` | HTTP/keyboard unresolved |
| `LinkMenuTests/testAPrivateBackgroundTabWaitsInTheRow` | Title never arrives |
| `PageBasicsTests/testADownloadIsSavedAnnouncedAndListed` | Download name numbering |
| `SpacesTests/testTheMacsSpacesOpenFromTheTabRow` | Synced Spaces unresolved |
| `SpacesTests/testManySpacesKeepTheSheetOnScreen` | Spaces sheet extends beyond the screen |
| `TabSwitcherIconTests/testATabCardShowsTheSitesOwnIconInItsOwnShape` | Icon pixel check samples the row background on the wide screen |
| `SpacesTests/testSpacesBackgroundsReachTheWindowEdges` | XCTest inner-screen capture does not match the window |
| `CustomSearchEngineTests/testACustomEngineTakesTheSearch` | Alert Save |
| `GestureTests/testSwipingBackOnAFirstPageArchivesTheTabAndTheOppositeSwipeReopensIt` | The first reopen swipe after the tab row closes is dropped; a second swipe reopens. Unresolved, possibly an app bug, so there is no retry |
| `KeyCommandTests/testCommandLEditsTheAddress` | ⌘L does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |
| `KeyCommandTests/testCommandLSearchesOnTheEmptyHome` | ⌘L does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |
| `KeyCommandTests/testCommandTSearchesForANewTab` | ⌘T does not open the search sheet on the Duo; passes on an iPhone on iOS 27.0. Cause undetermined |
| `GestureTests/testFlickingUpBesideTheTabButtonStillSwitches` | Locked #537. `MobileBottomBar.previousTabZone` ignores the wide-screen band, so the zone ends at x=248 while the tabs button spans 223-270. App issue for the maintainer |
| `MenuHapticsTests/testTheMenusControlsTickOnPressAndRelease` | Locked #675. Tapping `menu-host` opens the address sheet without its press tick. Cause undetermined, app side |
| `SearchFieldTests/testTheClearButtonsCrossIsCutOut` | XCTest inner-screen capture is rotated against the window, so the pixel check samples the wrong spot |
| `SearchFieldTests/testTheIncognitoMaskIsHollowUntilItIsOn` | XCTest inner-screen capture is rotated against the window, so the pixel check samples the wrong spot |

These lists record the research expectations, not exemptions in the harness. Other failures
need hierarchy or `simctl` screenshot evidence to distinguish a harness miss from a Cra bug.
Locked test bodies and `Tests/promises/` stay unchanged.

## App Store

Cra for iPhone is on the App Store (app 6834101298, "Cra Browser"): 0.1.0 (build 1265) was
released on 23 November 2026. Every upload goes to TestFlight first; an App Store version takes
one of those builds. Once a version is released, Apple takes no more builds with its number, so
the next submission starts by raising `MARKETING_VERSION` in `iOS/Cra.xcodeproj` (all eight
build settings, the app and its extensions alike) before archiving. App Store versions keep the
listing, screenshots and age rating of the last one; only the release notes are new.
Within half an hour of a version going live, the Cra bot posts it in the Discord server's
#announcements with its release notes (docs/release.md, "Discord"), so write them for people.

## Share extension

`iOS/CraShare` is "Cra" in other apps' share sheets. Done writes the link into
`share-inbox.json` in the App Group `group.dk.kildahl.cra` (`MobileShareInbox`, a coordinated
read-change-write); the app takes it each time it becomes active (`SharedLinks.swift`). A test
can put a link in the inbox as the extension would with `-CraFakeShare <url>` (and
`-CraFakeShareTo favorites`). Signing registers the App Group through the API key, like the
iCloud container.

## Looking at the widgets

A UI test can open the simulator's widget gallery: `XCUIDevice.shared.press(.home)`, then on
`XCUIApplication(bundleIdentifier: "com.apple.springboard")` long-press an empty spot, tap Edit,
Add Widget, type "Cra" into the gallery's search field, tap the result and take screenshots
(swipe left for the medium one). Keep such a test out of the suite: it leaves the home screen in
edit mode.

The Lock Screen's gallery: `perform(NSSelectorFromString("pressLockButton"))` on `XCUIDevice.shared`, press home,
long-press the Lock Screen, tap Customise (on SpringBoard), then on `com.apple.PosterBoard` wait for the button
`grouped-widgets-reticle-view`, tap it and tap the "Cra" row.

A widget that stays a grey placeholder failed to draw. `xcrun simctl spawn <udid> log stream --level debug --predicate
'subsystem == "com.apple.chrono" AND process CONTAINS "CraWidgets"'` says why. A picture with too many pixels for the
widget's size is one reason, and one size that fails ends the reload the others share (#2063). An extension already
running keeps the old build: uninstall Cra before installing the new one.

A UI test that leaves SpringBoard in home-screen edit mode makes the next run fail with "Busy
(Application failed preflight checks)" for the test runner: `xcrun simctl shutdown` and `boot`
the simulator, then run again.
