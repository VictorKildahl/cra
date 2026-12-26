#!/bin/bash
# Drives the real Cra.app through a user journey (Tests/Scenarios/<name>.scenario) on a
# throwaway profile, behind your other windows, then checks the same invariants for every
# scenario: still running, no new crash report, no page crash ("Aw, Snap!") in the performance
# recorder's report, no fault in cra.log, the sidebar sound,
# main-thread stalls and memory inside the scenario's budget, helper processes back to
# baseline after tabs close, and a clean quit. Never asserts on pixels.
#
#   scripts/scenario.sh fifty-tabs        one scenario
#   scripts/scenario.sh all               every scenario, one after another
#   scripts/scenario.sh web-features      the web features' scenarios (Tests/web-features.tsv), a release's gate
#   scripts/scenario.sh snapshots         every scenario that takes a snapshot, compared strictly on a 2x screen, a release's gate
#
# CRA_APP (default build/Cra.app) picks the build; CRA_FLAGS (FeatureFlags) is passed on, so
# CRA_FLAGS=backdrop=material runs the NSVisualEffectView path. Scenarios marked
# "requires screen" (they take over a Space) run only with CRA_SCENARIO_SCREEN=1, as in CI.
# CRA_BUDGETS=report (the nightly on GitHub's runners) prints budgets and snapshot differences
# without failing on them: they were set on a Mac, and a runner VM's numbers differ. What the app
# does (expect-log, faults, crashes, helpers, quitting) fails everywhere. CRA_SNAPSHOTS=strict fails
# on a snapshot that differs or couldn't be compared (a 1x display) even then: the snapshots gate.
# Logs land in build/scenarios/<name>/.
#
# A line starting with # is a comment, and so is the rest of a line after a space, # and a space
# ("budget stalls50=6   # why"). A # with text right after it belongs to the line (expect-log
# fill #4B2323, a URL's fragment).
#
# Scenario lines: a cra:// command (sent through CRA_COMMAND_FILE, then `pace` seconds),
# or one of
#   wait <s>                    let the app work
#   pace <s>                    pause after each command (default 0.2)
#   repeat <n> <cra://…${i}…>   the command n times, ${i} = 1…n
#   budget rss=<MB> maxstall=<ms> stalls50=<n> launchstall=<ms> perfcpu=<% of a core>
#     stalls16=<n> (dropped frames: stalls over 16 ms; no budget unless a scenario sets one)
#     (stalls count from the first command; start-up has its own launchstall budget)
#   helpers baseline | helpers settle [slack] [seconds]
#   renderers <max>             at most that many renderer processes (within 5 s)
#   relaunch [<cra:// command>] cra://debug?relaunch=1 (or that command, which restarts Cra), then follow the new
#                               process
#   expect-log <regex>          a line Cra logged (cra.log, the engine's chromium.log or stdout), ${WS}'s "ws open" /
#                               "ws closed", or a request the fixture server answered ("GET /page.html?n=1 HTTP/1.1")
#   expect-file <file> <regex>  a line in a file written to the scenario's data folder
#   until-log <cra://…>… <regex>  sends those commands (no spaces in them) every half second until a line logged since
#                               matches, as for expect-log, for 30 s, and says how long that took. The way to read a state
#                               back: a fixed wait before a readout is too short on a busy Mac and too long on any other
#                               (Discussion #1641). Only for a command that reads: one that clicks would click again
#   reject-log <regex>          no such line logged so far
#   expect-exit <regex>         Cra quits by itself within 20 s, having logged such a line (the last line: nothing can
#                               follow it), as it does once the last app it stayed for closes (#2334)
#   snapshot <View[,n]> <name>  the nth visible view of that class drawn to PNG and compared with
#                               Tests/Snapshots/<name>.png (CRA_SNAPSHOT_RECORD=1 records it)
#   fresh                       no seeded settings: onboarding shows, as on a new Mac
#   seed <file> <json>          that data-folder file before launch (a seeded settings.json
#                               replaces the default one). CraCore's ScenarioSeedTests decodes each
#                               seeded data file as Cra does, on every pull request; one broken on
#                               purpose goes after a `# seed-unreadable` line
#   env <NAME=value>            passed to Cra
#   arg <--switch=value>        on Cra's command line, for Chromium (the first launch only: a
#                               relaunch drops it)
#   extension <folder>          copied into the data folder's Extensions/ before launch, as an
#                               import leaves an extension
#   profile <folder>            its contents copied into the data folder before launch: files an
#                               older Cra left (Tests/Fixtures/CEFProfile, Cra on CEF's cookies)
#   hold-fds                    Cra starts with descriptors 3 and 4 already open (/dev/null), as a launcher that leaks
#                               them, or macOS's own files opened before Chromium starts, leave them: where Chrome's
#                               --remote-debugging-pipe has to go (#752)
#   home                        a throwaway home folder (every run downloads into its Downloads, with or without it)
#   data-symlink                Cra's data folder given as a symbolic link to it (a folder moved to another disk, #906)
#   crash-report <file>         copied into the throwaway home's Library/Logs/DiagnosticReports
#                               before launch, as macOS leaves one (needs home)
#   home-file <file> <path>     copied to that path in the throwaway home before launch, keeping its mode, as an app
#                               installs a helper there (Claude Code's .claude/chrome/chrome-native-host) (needs home)
#   cover                       another app's window over the browser window, right above it in the window order
#                               (scripts/cover-window/cover.m); ${COVER} is its pid, for cra://debug?yieldTo=${COVER}
#   cover at <x,y,w,h>          the same app, its window at that frame (as cra://debug?littleFrame=) instead, clear of
#                               the browser window: Slack beside it, the app the user was in over it (bystander) (#659)
#   cover front                 the same app, its window over the browser window and right above the front one of Cra's
#                               windows, so every one of them is behind it (Settings too, #1411)
#   cover app                   the same app, its window over the open installed site's app's (its launcher's, #2334)
#   cover restarted             the same app as `cover`, restarted in place first, as Discord does after an update: macOS
#                               reports its process id as -1 from then on (#2570)
#   cover link                  that app, once in front, brings Cra forward, as for a link clicked in it (#607)
#   bystander                   a second app's window over the browser window, as `cover`, that nothing brings forward:
#                               the app in use on the browser window's display while a link comes from Slack (#659)
#   click little-close          a real click (through the window server, scripts/hid-click/click.m) on the newest
#                               Little Window's close button, only if that window is in front there; needs a screen
#                               (requires screen), as Cra comes forward for it as for a mouse (#659)
#   click little-puzzle         a real click the same way on the newest Little Window's puzzle piece (#1157)
#   click little-bar|little-page [n]  a real click the same way on the empty strip of a Little Window's bar or the
#                               middle of its page: the nth (oldest first), else the newest (#1698)
#   click peek-page [move]      a real click the same way on the middle of the shown Peek's page; with `move` the pointer
#                               only moves there (#2594)
#   space previous              a real ⌃← through the window server (scripts/hid-key/key.m), as a swipe does: from the copy's
#                               full-screen Space to the desktop beside it; needs a screen (requires screen) (#1275)
#   app previous                a real ⌘⇥ the same way, back to the app before the one in front: the copy, after `cover`
#                               took the front from it (requires screen) (#1280)
#   window next                 a real ⌘` the same way, with the copy in front: AppKit moves the keyboard to its next
#                               window in the cycle (requires screen) (#1051)
#   app front                   the copy comes forward from outside (scripts/front-app/front.m), as a click on its Dock icon
#                               brings it: AppKit gives the keyboard back to the window that had it (requires screen) (#1698)
#   app dock                    a click on the copy's Dock icon: the Dock's item for it pressed through Accessibility
#                               (scripts/front-app/dock.m), so the Dock and AppKit take their own reopen path, which
#                               cra://debug?reopen=1 skips (requires screen) (#2069)
#   app panel [close]           another app's floating panel (scripts/front-app/panel.m) takes the keyboard while the copy
#                               stays the active app, as a clipboard history or a launcher opened by its hotkey does; fails
#                               unless it has the keyboard. `close` takes it away again, and fails when the copy had already
#                               taken the keyboard back from it (requires screen) (#2793)
#   click toolbar-empty double  a real double click the same way on the focused page's toolbar where no button is (#685)
#   click page-top double       the same 5 pt into the focused page's top (#685)
#   click page-top move         the pointer only moves there: off the sidebar wherever the hand left it, for a scenario
#                               about what the pointer outside it does (#531)
#   click screen-top move       the pointer only moves to the middle of the top edge of the key window's screen, where
#                               macOS slides a full-screen window's title bar down (#1651)
#   click dev-extensions <row>  click a row of the developer bar's Extensions menu: add, manage, an extension's id, or
#                               pin:<id> (#2375)
#   click toolbar-button <key>  click the focused toolbar button, or append move to hover it (#1295)
#   click window-frame strip|top|right|bottom   a real click the same way on the browser window's own frame: the strip above
#                               its card, its very top edge, or the margin right of or under the card (#2848)
#   click content-empty         a real click the same way on the middle of the content area beside the sidebar, which
#                               shows nothing when the space has no tab open (#2278)
#   click elsewhere-page        a real click the same way on the middle of the page a window shows dimmed because another
#                               window has it; cra://debug?windowsSideBySide=1 first, so nothing covers it (#2290)
#   click sidebar-empty         a real click the same way on the docked sidebar's empty space, under its rows (#722)
#   click sidebar-edge move     the pointer only moves to the window's edge a hidden sidebar comes out at, as a hand brings
#                               it out (#2594)
#   click sidebar-sliders       a real click the same way on the sidebar address field's Site Control Center button (#1514)
#   click new-tab-row           a real click the same way on the middle of the sidebar's New Tab row, in the floating sidebar too
#   click today-clear [move]   a real click the same way on the shown space's Clear above Today (it shows while the
#                               pointer is in the sidebar); with `move`, on the New Tab row too, the pointer only moves there (#1748)
#   click space-name [move]    a real click the same way on the middle of the focused space's name, its header (#2116)
#   click pane <n> [move]       a real click the same way on the middle of the n-th split pane's page, from 1 (#1226); with
#                               `move` the pointer only moves there
#   click pip                   a real click the same way on the Picture in Picture window, clear of its buttons (#1411)
#   click pip-edge inside|outside  the pointer moved for real onto the PiP window's bottom edge zone, or out to Cra's window's middle (#1883)
#   click row <id> [move]       a real click the same way on the middle of the sidebar row (or favorite) for that item; with `move`
#                               the pointer only moves there, as a hand rests it on the row (#743)
#   click member-card <x>,<y> [move]  the same at that point of Settings' member card (its flat 240 × 360 points, from
#                               cra://debug?memberCardPoint=); with `move` the pointer only moves there, so the card reads it
#   drag row <id> <target> [dy]  a real drag the same way of that item's sidebar row onto the middle of <target>'s row, dy
#                               points lower (negative: higher), held there and let go, as a hand drags a row (#831)
#   drag little-edge <dx>       a real drag the same way of the newest Little Window's right edge, dx points sideways (#1698)
#   drag window-edge <dx>       the same on the browser window's right edge (#2747)
#   drag link <fx,fy> <url> [front|behind]  a real drag of a link from another app (a small window of
#                               scripts/hid-click/link-drag.m that comes to the front first) onto the window, let go at
#                               fractions fx,fy of its frame; with front or behind, a problem unless Cra then is (#1332)
#   drag theme-pad <dx,dy> <dx,dy>  a real drag the same way on the open theme editor's pad, from the first point to the
#   drag theme-slider|theme-dial <dx,dy> <dx,dy>  the same on its intensity slider or grain dial, from that control's
#                               centre (#1214)
#                               second, each that many points right of and below the pad's centre (#1196)
#   click bar-delete <text>     a real click the same way on the ✕ of the open command bar's row whose address holds
#                               <text>, after selecting that row (#779)
#   bare-helper <suffix>        runs the engine's "Cra Helper (<suffix>)" with no arguments, as macOS launches the
#                               Alerts helper for a notification click after it quit; fails unless it exits 0 in 10 s
#   helper-framework-gone <suffix>  runs the engine's "Cra Helper (<suffix>)" as a renderer (--type=renderer) while its
#                               framework's versioned folder has lost its ICU data, as when Cra.app is replaced under
#                               a helper that is starting (crash-helper-app-replaced); fails unless it exits in 10 s
#                               without a signal. The scenario runs its own copy of the app, as replace-app does
#   second-launch <address>     starts Cra's binary again on the scenario's own data folder with <address>, as `open -n --args`
#                               and a launcher do; fails unless that one ends by itself within 15 s, without an error
#   app-framework-gone          starts a second Cra from the scenario's copy (a data folder of its own) while the
#                               engine's versioned folder has lost its ICU data, as when Cra.app is replaced under a Cra
#                               that is starting (crash-app-replaced-at-launch), and puts the file back 3 s later; fails
#                               unless that Cra ends without a signal and a new one from the same bundle reads commands.
#                               The scenario runs its own copy of the app, as replace-app does
#   headless-external-launch    starts Cra without CRA_DATA_DIR, only --headless=new --no-first-run
#                               --remote-debugging-port=0 --user-data-dir=<dir>, as Playwright/Puppeteer do (#2658);
#                               checks <dir>/DevToolsActivePort and <dir>/Default sit directly in <dir>, Cra isolates
#                               its own files in <dir>/.cra, CDP target creation/activation works, and Browser.close exits 0
#   debug-tool <label> [hold|worker|targets|targets-close]  a developer's tool connects to Chromium's remote debugging server, as Playwright does, and
#                               logs "debug tool <label>: connected Chrome/…", "refused 403" or "no server"; with hold it
#                               stays until Cra ends the connection (scripts/scenario-debug-tool.py) (#2427); with worker
#                               it attaches to the page's shared worker, and again once that worker has ended
#   replace-app [chrome]        Cra.app replaced while Cra runs, as `brew upgrade --greedy` does: a scenario with this
#                               line runs its own copy of the app (an APFS clone in its output folder), which goes,
#                               and a copy of it one version on takes its place; with `chrome`, that copy's engine
#                               is on another Chrome too (Versions/<chrome> moved), so new pages can't start (the
#                               recorder's "launch failed" then counts as no crash)
#   info-plist-unreadable      Cra's Info.plist can't be read by the account running it (mode 000), as for an app copied
#                               in by another account without read access for this one: macOS then can't name the app
#                               (no bundle identifier). The scenario runs its own copy of the app, as replace-app does
#   ends-a-page                the scenario ends a page's process itself (Task Manager's End task, #855): a renderer
#                               the recorder saw "killed" then counts as no crash
#   launch-fails                a page's process can't start on purpose (no descriptor left for it): one the recorder saw
#                               "launch failed" then counts as no crash
#   expect-faults <regex>       Cra's own "fault:" lines matching this are caused on purpose and don't fail the scenario
#   requires screen            takes over the screen (CRA_SCENARIO_SCREEN=1); cra://debug?activate=1 there also brings the
#                               copy forward from outside (scripts/front-app/front.m), which Cra can't do over the app in use
#   requires real-mac <why>    can't pass on GitHub's virtual Mac (its GPU, display or timing): skipped where
#                               CRA_SCENARIO_VM=1 (the Nightly), run on a Mac
#   requires layer-backdrop <why>  reads what only the CABackdropLayer path draws: skipped with CRA_FLAGS=backdrop=material
#   requires macos <major> <why>  checks what only that macOS and later do: skipped on an older one (#1318)
#   requires alone <why>       runs by itself after the others in `all`, never beside them (runs_in_lane)
#   site-icon <file>           the server's /favicon.ico is that picture of Tests/Fixtures/Pages (else it has none)
#   port <n>                   serve ${PAGE} on a fixed port (snapshots show the address)
# The fixture server answers an address with ?delay=<s> (or &delay=<s>) that many seconds late, and /auth with an
# HTTP sign-in (401 Basic) until the browser sends a user name and password, and /redirect?to=<path> with a 302 there,
# and /fresh with a page titled "fresh <n>", n the times the server has answered it, that a browser must ask about again.
# ${DATA} (the run's own data folder, fresh each run), ${FIXTURES}, ${ORIGIN} (that server's http://127.0.0.1:<port>, which also answers a POST with 204,
# logs it to server.log and keeps its body in posts/), ${PAGE} (Tests/Fixtures/Pages/page.html from a local server, so it has a host
# for developer mode and tab sleep), ${WEBKIT} (that server as http://localhost:<port>, a host the
# run treats as a DRM service, so its pages open in WebKit), ${MUSIC} (that server as
# http://nts.live:<port>, a recognized music host, for a scenario whose `arg` maps the name to
# 127.0.0.1), ${EXTENSION_ID} (Tests/Fixtures/Extension) and
# ${WS}, a WebSocket server on 127.0.0.1 that keeps every connection open (ws://127.0.0.1:<port>), and
# ${SIDE_PANEL_EXTENSION_ID} (Tests/Fixtures/SidePanelExtension) and ${SIDE_PANEL_TABS_EXTENSION_ID}
# (Tests/Fixtures/SidePanelTabsExtension) and ${SIDE_PANEL_RULES_EXTENSION_ID}
# (Tests/Fixtures/SidePanelRulesExtension) and ${DOWNLOAD_EXTENSION_ID}
# (Tests/Fixtures/DownloadExtension) and ${WEB_STORE_COPY_ID} (Tests/Fixtures/WebStoreCopy) and
# ${TABS_CREATE_EXTENSION_ID} (Tests/Fixtures/TabsCreateExtension) and ${TABS_QUERY_EXTENSION_ID}
# (Tests/Fixtures/TabsQueryExtension) and ${CAPTURE_EXTENSION_ID} (Tests/Fixtures/CaptureExtension) and
# ${POPUP_CONTEXT_EXTENSION_ID} (Tests/Fixtures/PopupContextExtension) and ${COMMANDS_EXTENSION_ID}
# (Tests/Fixtures/CommandsExtension) and ${POPUP_ALERT_EXTENSION_ID} (Tests/Fixtures/PopupAlertExtension) and
# ${UNLOCK_POPUP_EXTENSION_ID} (Tests/Fixtures/UnlockPopupExtension) and ${SLOW_POPUP_EXTENSION_ID}
# (Tests/Fixtures/SlowPopupExtension) and ${POPUP_LAYOUT_EXTENSION_ID}
# (Tests/Fixtures/PopupLayoutExtension) expand,
# and ${STALL}, an address on 127.0.0.1 that takes connections and never answers (a download
# that never ends), and ${TRICKLE}, one that answers with a 10 MB file to save, sends the first
# 64 KB and holds the rest back (a download that stays in progress).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT="$PWD"
# shellcheck source=scenario-files.sh
source "$ROOT/scripts/scenario-files.sh"
# shellcheck source=scenario-helper.sh
source "$ROOT/scripts/scenario-helper.sh"
APP="${CRA_APP:-$ROOT/build/Cra.app}"
FIXTURES="$ROOT/Tests/Fixtures"
EXTENSION_ID="$(cat "$FIXTURES/Extension/ID")"
SIDE_PANEL_EXTENSION_ID="$(cat "$FIXTURES/SidePanelExtension/ID")"
SIDE_PANEL_TABS_EXTENSION_ID="$(cat "$FIXTURES/SidePanelTabsExtension/ID")"
SIDE_PANEL_RULES_EXTENSION_ID="$(cat "$FIXTURES/SidePanelRulesExtension/ID")"
DOWNLOAD_EXTENSION_ID="$(cat "$FIXTURES/DownloadExtension/ID")"
WEB_STORE_COPY_ID="$(cat "$FIXTURES/WebStoreCopy/ID")"
# A Chrome Web Store extension's folder copy, as Cra imports one (#660).
STORE_COPY_EXTENSION_ID="$(cat "$FIXTURES/StoreCopyExtension/ID")"
TABS_CREATE_EXTENSION_ID="$(cat "$FIXTURES/TabsCreateExtension/ID")"
TABS_QUERY_EXTENSION_ID="$(cat "$FIXTURES/TabsQueryExtension/ID")"
CAPTURE_EXTENSION_ID="$(cat "$FIXTURES/CaptureExtension/ID")"
POPUP_CONTEXT_EXTENSION_ID="$(cat "$FIXTURES/PopupContextExtension/ID")"
POPUP_LAYOUT_EXTENSION_ID="$(cat "$FIXTURES/PopupLayoutExtension/ID")"
COMMANDS_EXTENSION_ID="$(cat "$FIXTURES/CommandsExtension/ID")"
POPUP_ALERT_EXTENSION_ID="$(cat "$FIXTURES/PopupAlertExtension/ID")"
UNLOCK_POPUP_EXTENSION_ID="$(cat "$FIXTURES/UnlockPopupExtension/ID")"
SLOW_POPUP_EXTENSION_ID="$(cat "$FIXTURES/SlowPopupExtension/ID")"

if [ "${1:-}" = "all" ]; then
  # CRA_SCENARIO_SHARD=k/n runs every n-th scenario from the k-th (1-based), so n jobs share the list: one job
  # ran out of Nightly's hour after 118 of 321, and the rest never ran.
  shard="${CRA_SCENARIO_SHARD:-1/1}"
  k="${shard%/*}"; n="${shard#*/}"
  [[ "$k" =~ ^[0-9]+$ && "$n" =~ ^[0-9]+$ && "$k" -ge 1 && "$k" -le "$n" ]] || { echo "CRA_SCENARIO_SHARD is k/n, 1 <= k <= n: $shard" >&2; exit 2; }
  # CRA_LANES=<n> runs those that need no screen, fixed port or snapshot n at a time, at most three of them starting at
  # once (as web-features does: most of a scenario is waiting), each one's output printed as it ends; the others run one
  # by one after them. Nightly's shards ran out of their 75 minutes about halfway down their lists, one at a time.
  failed=() quiet=() alone=()
  i=0
  for f in Tests/Scenarios/*.scenario; do
    i=$((i + 1))
    [ $(((i - 1) % n)) -eq $((k - 1)) ] || continue
    name="$(basename "$f" .scenario)"
    if [ "${CRA_LANES:-1}" -gt 1 ] && runs_in_lane "$f"; then quiet+=("$name"); else alone+=("$name"); fi
  done
  if [ ${#quiet[@]} -gt 0 ]; then
    mkdir -p build/scenarios
    RESULTS="$(mktemp /tmp/cra-scenarios.XXXXXX)"
    CRA_LAUNCH_DIR="$(mktemp -d /tmp/cra-launch-slots.XXXXXX)"
    export CRA_LAUNCH_DIR
    source scripts/scenario-wedge.sh
    lane_one() {
      local code=1 why
      if why="$(wedge_reason "$CRA_LAUNCH_DIR")"; then echo "$2: $why" > "build/scenarios/$2.out"
      else "$1" "$2" > "build/scenarios/$2.out" 2>&1; code=$?; wedge_note "$CRA_LAUNCH_DIR" "build/scenarios/$2.out"; fi
      until mkdir "$CRA_LAUNCH_DIR/print" 2>/dev/null; do sleep 0.05; done
      cat "build/scenarios/$2.out"; echo "$2 $code" >> "$3"
      rmdir "$CRA_LAUNCH_DIR/print"
    }
    export -f lane_one wedge_note wedge_reason
    export WEDGE_AFTER
    printf '%s\n' "${quiet[@]}" | xargs -P "$CRA_LANES" -I{} bash -c 'lane_one "$0" "$1" "$2"' "$0" {} "$RESULTS"
    while read -r name code; do [ "$code" = 0 ] || failed+=("$name"); done < "$RESULTS"
    # The count goes on into the screen ones below.
    WEDGE_DIR="$(mktemp -d /tmp/cra-wedge.XXXXXX)"
    cp "$CRA_LAUNCH_DIR"/no-start "$CRA_LAUNCH_DIR"/wedged "$WEDGE_DIR/" 2>/dev/null || true
    rm -rf "$RESULTS" "$CRA_LAUNCH_DIR"
    unset CRA_LAUNCH_DIR
  fi
  source scripts/scenario-wedge.sh
  WEDGE_DIR="${WEDGE_DIR:-$(mktemp -d /tmp/cra-wedge.XXXXXX)}"
  for name in ${alone[@]+"${alone[@]}"}; do
    if why="$(wedge_reason "$WEDGE_DIR")"; then echo "$name: $why"; failed+=("$name"); continue; fi
    mkdir -p build/scenarios
    "$0" "$name" 2>&1 | tee "build/scenarios/$name.out"; [ "${PIPESTATUS[0]}" = 0 ] || failed+=("$name")
    wedge_note "$WEDGE_DIR" "build/scenarios/$name.out"
  done
  rm -rf "$WEDGE_DIR"
  [ ${#failed[@]} -eq 0 ] && { echo "All scenarios passed"; exit 0; }
  echo "Failed: ${failed[*]}"; exit 1
fi

# web-features: every scenario Tests/web-features.tsv names (docs/web-features.md), what scripts/release.sh runs on
# a release's build. Those that may run beside others (runs_in_lane) go CRA_LANES at a time (default 6; most of a
# scenario is waiting, so 3 lanes took 552 s and 6 about half), at most three of them starting at once
# (CRA_LAUNCH_SLOTS); the screen ones (CRA_SCENARIO_SCREEN=1) and those that require alone, a fixed port or a snapshot
# one by one after them, as in `all`. build/scenarios/web-features.txt says how it went, with the engine.
if [ "${1:-}" = "web-features" ]; then
  names=$(python3 -I scripts/web-features.py --scenarios) || exit 2
  mkdir -p build/scenarios
  REPORT=build/scenarios/web-features.txt
  RESULTS="$(mktemp /tmp/cra-web-features.XXXXXX)"
  quiet=() screen=()
  for n in $names; do
    if runs_in_lane "Tests/Scenarios/$n.scenario"; then quiet+=("$n"); else screen+=("$n"); fi
  done
  run_one() { "$1" "$2" > "build/scenarios/$2.out" 2>&1; echo "$2 $?" >> "$3"; }
  export -f run_one
  CRA_LAUNCH_DIR="$(mktemp -d /tmp/cra-launch-slots.XXXXXX)"
  export CRA_LAUNCH_DIR
  printf '%s\n' ${quiet[@]+"${quiet[@]}"} | xargs -P "${CRA_LANES:-6}" -I{} bash -c 'run_one "$0" "$1" "$2"' "$0" {} "$RESULTS"
  for n in ${screen[@]+"${screen[@]}"}; do run_one "$0" "$n" "$RESULTS"; done
  rm -rf "$CRA_LAUNCH_DIR"
  failed=() skipped=() passed=()
  while read -r n code; do
    if [ "$code" != 0 ]; then failed+=("$n")
    elif grep -q ': skipped' "build/scenarios/$n.out"; then skipped+=("$n")
    else passed+=("$n"); fi
  done < "$RESULTS"
  rm -f "$RESULTS"
  APP_FOR_REPORT="${CRA_APP:-$ROOT/build/Cra.app}"
  {
    echo "web features on $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_FOR_REPORT/Contents/Info.plist" 2>/dev/null || echo '?')" \
         "($(cat "$APP_FOR_REPORT/Contents/Frameworks/Cra Framework.framework/Versions/Current/Resources/Info.plist" 2>/dev/null | plutil -extract CFBundleShortVersionString raw - 2>/dev/null || echo 'engine ?'), $(uname -m))"
    echo "passed ${#passed[@]}, skipped ${#skipped[@]} (they take the screen), failed ${#failed[@]}"
    [ ${#failed[@]} -eq 0 ] || echo "failed: ${failed[*]}"
    [ ${#skipped[@]} -eq 0 ] || echo "skipped: ${skipped[*]}"
    [ ${#failed[@]} -eq 0 ] && echo "result: passed" || echo "result: failed"
  } > "$REPORT"
  cat "$REPORT"
  for n in ${failed[@]+"${failed[@]}"}; do echo "--- $n"; grep -E '✗' "build/scenarios/$n.out"; done
  [ ${#failed[@]} -eq 0 ]
  exit
fi

# snapshots: every scenario with a snapshot line, one at a time (some serve their pages on a fixed port), with
# CRA_SNAPSHOTS=strict and CRA_BUDGETS=report: a snapshot that differs from Tests/Snapshots, or couldn't be compared,
# fails; budgets are only noted. References are 2x, so the copies open on a 2x display: CRA_TEST_SCREEN when it
# names one, else the first one connected, else the virtual 2x "Cra Test Display" (scripts/virtual-display.sh), taken
# away afterwards. What scripts/release.sh runs after the web features: component-snapshots broke on main when
# PR #678 gave the Arc fixture its icons (22 Nov 2026), and nothing ran it. build/scenarios/snapshots.txt says how it went.
if [ "${1:-}" = "snapshots" ]; then
  mkdir -p build/scenarios
  REPORT=build/scenarios/snapshots.txt
  xcrun swiftc -O scripts/retina-screen.swift -o build/scenarios/retina-screen 2>/dev/null || { echo "snapshots: can't build scripts/retina-screen.swift"; exit 2; }
  screens="$(build/scenarios/retina-screen)"
  VDISPLAY=""
  if [ -n "${CRA_TEST_SCREEN:-}" ] && grep -qiF -- "$CRA_TEST_SCREEN" <<< "$screens"; then SCREEN="$CRA_TEST_SCREEN"
  elif [ -n "$screens" ]; then SCREEN="$(head -1 <<< "$screens")"
  else
    scripts/virtual-display.sh >/dev/null || { echo "snapshots: no 2x display, and macOS wouldn't make the virtual one"; exit 2; }
    VDISPLAY="$(cat build/vdisplay.pid)"; SCREEN="Cra Test Display"
    trap 'kill "$VDISPLAY" 2>/dev/null' EXIT
  fi
  # A failure runs once more: sidebar-parity's dark tiles drew a pixel apart once in about ten runs (22 Nov 2026),
  # where a real change (a fixture's new icons) fails every time. One that passed only the second time is listed.
  failed=() passed=() flaky=()
  CRA_TEST_SCREEN="$SCREEN" CRA_SNAPSHOTS=strict CRA_BUDGETS=report run_snapshots Tests/Scenarios build/scenarios "$0"
  APP_FOR_REPORT="${CRA_APP:-$ROOT/build/Cra.app}"
  {
    echo "snapshots on $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_FOR_REPORT/Contents/Info.plist" 2>/dev/null || echo '?')" \
         "($(uname -m), on \"$SCREEN\"$([ -n "$VDISPLAY" ] && echo ', virtual'))"
    echo "passed ${#passed[@]}, failed ${#failed[@]}"
    [ ${#failed[@]} -eq 0 ] || echo "failed: ${failed[*]}"
    [ ${#flaky[@]} -eq 0 ] || echo "passed only the second time: ${flaky[*]}"
    [ ${#failed[@]} -eq 0 ] && echo "result: passed" || echo "result: failed"
  } > "$REPORT"
  cat "$REPORT"
  for n in ${failed[@]+"${failed[@]}"}; do echo "--- $n"; grep -E '✗' "build/scenarios/$n.out"; done
  for n in ${flaky[@]+"${flaky[@]}"}; do echo "--- $n, the first time"; grep -E '✗' "build/scenarios/$n.first.out"; done
  [ ${#failed[@]} -eq 0 ]
  exit
fi

NAME="${1:?usage: scripts/scenario.sh <name>|all|web-features|snapshots}"
FILE="Tests/Scenarios/$NAME.scenario"
[ -f "$FILE" ] || { echo "No scenario $FILE"; exit 2; }
# The app's executable: Cra, or CraEngine for a test app of its own (scripts/build.sh with CRA_ENGINE_TEST=1).
EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist" 2>/dev/null || echo Cra)"
[ -x "$EXE" ] || { echo "No Cra at $APP (scripts/build.sh; budgets are a release build's)"; exit 2; }
if why=$(real_mac_reason "$FILE"); then
  echo "$NAME: skipped on the virtual Mac ($why)"; exit 0
fi
if why=$(layer_backdrop_reason "$FILE"); then
  echo "$NAME: skipped on the material backdrop ($why)"; exit 0
fi
if why=$(older_macos_reason "$FILE"); then
  echo "$NAME: skipped on macOS $(sw_vers -productVersion) ($why)"; exit 0
fi
if grep -q '^requires screen' "$FILE" && [ "${CRA_SCENARIO_SCREEN:-}" != "1" ]; then
  echo "$NAME: skipped (takes over the screen; CRA_SCENARIO_SCREEN=1 runs it)"; exit 0
fi

OUT="$ROOT/build/scenarios/$NAME${CRA_FLAGS:+-${CRA_FLAGS//[^a-z]/}}"
rm -rf "$OUT" && mkdir -p "$OUT"
# replace-app replaces the app it runs and info-plist-unreadable, helper-framework-gone and app-framework-gone change
# it, so that is a copy
# of the build.
if grep -qE '^(replace-app|info-plist-unreadable|helper-framework-gone|app-framework-gone)' "$FILE"; then
  if ! mkdir -p "$OUT/app" || ! cp -c -R "$APP" "$OUT/app/Cra.app"; then
    echo "No copy of $APP"; exit 2
  fi
  APP="$OUT/app/Cra.app"; EXE="$APP/Contents/MacOS/$(basename "$EXE")"
  # Made readable again by cleanup, so the copy can be looked at after the run.
  grep -q '^info-plist-unreadable$' "$FILE" && chmod 000 "$APP/Contents/Info.plist"
fi
# The physical path: /tmp is a link to /private/tmp, and CEF took a profile's folder for one
# outside root_cache_path through it (in-memory storage instead), so spaces on a profile needed it.
# CRA_SCENARIO_DATA keeps the data folder for the next scenario (scripts/engine-migration.sh).
if [ -n "${CRA_SCENARIO_DATA:-}" ]; then
  mkdir -p "$CRA_SCENARIO_DATA" && DATA="$(cd "$CRA_SCENARIO_DATA" && pwd -P)"
else
  DATA="$(cd "$(mktemp -d /tmp/cra-scenario.XXXXXX)" && pwd -P)"
fi
CMD="$OUT/commands"
HITCH="$OUT/hitch.log"
LOG="$DATA/cra.log"
: > "$CMD"
STARTED="$OUT/started"
touch "$STARTED"
# The scenario's own data files, environment and home folder.
# Downloads land in the data folder's home/Downloads in every run, not only with `home`: a test copy never saves into
# the real ~/Downloads of whoever runs it (DownloadsFolder in CraCore; away.bin and here.bin, 9 Dec 2026). A scenario's
# own `env CRA_TEST_DOWNLOADS_DIR=` comes later and wins.
mkdir -p "$DATA/home/Downloads"
app_env=(env CRA_TEST_DOWNLOADS_DIR="$DATA/home/Downloads")
# Standard fetches EasyList for its $popup rules (StandardPopupRules). A run doesn't, unless it says which list to use
# (popup-filter-standard): the download landing mid-run rebuilt the filter set under popup-filter-rules' own rule.
app_env+=(CRA_STANDARD_POPUP_LISTS=)
while read -r _ seed json; do echo "$json" > "$DATA/$seed"; done < <(grep '^seed ' "$FILE")
while read -r _ kv; do app_env+=("$kv"); done < <(grep '^env ' "$FILE")
# Hover follows a resting pointer (#1546), so wherever the real one rests on this Mac would hover the copy's toolbar
# into a snapshot. A scenario that never moves it (no click or drag) gives the copy none; hoverPointer= still places one.
# One that takes the screen (requires screen) drives the real pointer and keys by its own hooks (dividerCursor=, space
# previous) and keeps it: ignoring it dropped split-divider-cursor's mouse events (hover=arrow, #1417).
grep -qE '^(click|drag|requires screen)( |$)' "$FILE" || app_env+=(CRA_TEST_IGNORE_POINTER=1)
if grep -q '^home$' "$FILE"; then
  app_env+=(CFFIXED_USER_HOME="$DATA/home")
fi
# data-symlink: Cra is given a symbolic link to its data folder, as when the folder was moved to another disk and a
# link left in its place (#906).
APP_DATA="$DATA"
if grep -q '^data-symlink$' "$FILE"; then
  APP_DATA="$OUT/data-link"
  rm -f "$APP_DATA" && ln -s "$DATA" "$APP_DATA"
fi
# Past onboarding, and nothing taken from this Mac's Arc (its toolbar default) unless asked.
if ! grep -q '^fresh' "$FILE" && [ ! -f "$DATA/settings.json" ]; then
  echo '{"hasSeenImportPrompt": true, "toolbarDefaultMigrated": true, "showToolbar": false}' > "$DATA/settings.json"
fi
# ${PAGE} is on 127.0.0.1, which starts in Developer Mode as in Arc (#228). Runs start with it
# turned off, as after ⌃D, so pages show the normal bar; a seeded settings.json that names
# disabledDefaultDeveloperHosts keeps its own.
# Auto-archive starts off too: a seeded tab's date is fixed and the clock isn't, so twelve hours after a
# scenario was written the launch's archive pass took its Today tabs and their rows were gone
# (split-without-panes, sidebar-option-click-split). A settings.json that names autoArchive,
# autoArchiveEnabled or profileAutoArchive keeps its own.
if [ -f "$DATA/settings.json" ]; then
  python3 -I -c '
import json, sys
p = sys.argv[1]; s = json.load(open(p))
s.setdefault("disabledDefaultDeveloperHosts", ["127.0.0.1"])
if not {"autoArchive", "autoArchiveEnabled", "profileAutoArchive"} & s.keys():
    s["autoArchiveEnabled"] = False
json.dump(s, open(p, "w"))' "$DATA/settings.json"
fi

PIDS=()
PID=""
FAULTS=0
LOG_OFFSET=0
PROBLEMS=()
problem() { PROBLEMS+=("$1"); echo "  ✗ $1"; }
NOTES=()
# A budget or a snapshot: a failure, or only a note under CRA_BUDGETS=report.
budget_problem() {
  if [ "${CRA_BUDGETS:-}" = "report" ]; then NOTES+=("$1"); echo "  ⚠ $1"; else problem "$1"; fi
}

# The fixture pages over http on a free port: a real host, no network.
FIXED_PORT=$(sed -n 's/^port \([0-9]*\).*/\1/p' "$FILE" | head -1)
# Not `python3 -m http.server`: it looks up 127.0.0.1's name before it says its port, and on a CI
# runner that lookup outlasted the wait for every scenario after the first (nightly, 3–6 Nov).
SITE_ICON=$(sed -n 's/^site-icon \([^ ]*\).*/\1/p' "$FILE" | head -1)
python3 -I -u - "$FIXTURES/Pages" "${FIXED_PORT:-0}" "$OUT/posts" "$SITE_ICON" >"$OUT/server.log" 2>&1 <<'PYTHON' &
import functools, http.server, os, socketserver, sys
class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "127.0.0.1", self.server_address[1]
class Handler(http.server.SimpleHTTPRequestHandler):
    # ?nostore=1 anywhere in the address: the answer says Cache-Control: no-store, as a signed-in site's pages do
    # (WordPress's admin), so the page a link leaves may be closed at once rather than kept for Back (#2332).
    def end_headers(self):
        if getattr(self, "no_store", False):
            self.send_header("Cache-Control", "no-store")
        super().end_headers()
    # ?delay=<s> anywhere in the address: the answer (a page, or a 404) comes that many seconds late.
    def do_GET(self):
        import base64, html, re, time, urllib.parse
        self.no_store = "nostore=1" in self.path
        if self.path == "/favicon.ico" and sys.argv[4]:
            self.path = "/" + sys.argv[4]
        # /auth: a page behind a user name and password (HTTP Basic), as a router or an intranet asks for one:
        # 401 until the browser sends credentials, then a page titled with the user it signed in as.
        if self.path.startswith("/auth"):
            sent = self.headers.get("Authorization", "")
            if not sent.startswith("Basic "):
                self.send_response(401)
                self.send_header("WWW-Authenticate", "Basic realm=\"Cra fixture\"")
                self.send_header("Content-Type", "text/html")
                self.end_headers()
                self.wfile.write(b"<title>needs sign-in</title>401")
                return
            user = base64.b64decode(sent[6:]).decode("utf-8", "replace").split(":", 1)[0]
            body = f"<title>signed in as {html.escape(user)}</title>ok".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        # /picture: a picture host as Reddit's preview.redd.it is (#1545): asked with the page it was clicked on as the
        # referrer, the picture; asked with none (an address loaded afresh), a redirect to the comment it's in.
        if self.path.startswith("/picture"):
            ref = self.headers.get("Referer", "")
            print(f"picture: referred by {ref}" if ref else "picture: no referrer", flush=True)
            if not ref:
                self.send_response(302)
                self.send_header("Location", "/page.html?n=comment-page")
                self.end_headers()
                return
            body = b"<title>the picture</title><img alt=picture>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        # /fresh: a page that changes on the server, as an inbox does, that browsers keep but must ask about again
        # (no-cache): titled with how many times the server has answered it, so a scenario sees whether a page
        # came from the server or from the cache; tall enough to scroll.
        if self.path.startswith("/fresh"):
            Handler.fresh = getattr(Handler, "fresh", 0) + 1
            body = f"<title>fresh {Handler.fresh}</title>answer {Handler.fresh}<div style=height:5000px></div>".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        # /redirect?to=<path>: a 302 to that path on this server, as a link shortener or a sign-in hop answers.
        if self.path.startswith("/redirect"):
            to = re.search(r"[?&]to=([^&]+)", self.path)
            self.send_response(302)
            self.send_header("Location", urllib.parse.unquote(to.group(1)) if to else "/page.html")
            self.end_headers()
            return
        m = re.search(r"[?&]delay=([0-9.]+)", self.path)
        if m:
            time.sleep(float(m.group(1)))
            self.path = self.path.split("?", 1)[0]
        super().do_GET()
    # Settings ▸ Privacy sharing posts here under CRA_SHARING_ENDPOINT=${ORIGIN}.
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        kind = self.headers.get("Content-Type")
        # The install check-in is three short fields: logged whole, so a scenario can expect its id.
        shown = " " + " ".join(body.decode("utf-8", "replace").split()) if self.path.endswith("/checkin") else ""
        print(f"POST {self.path} {len(body)} bytes {kind}{shown}", flush=True)
        # /echo: a form that posts and gets a page back (an order, a search), the page a reload asks about.
        if self.path.startswith("/echo"):
            text = body.decode("utf-8", "replace")
            page = f"<title>posted {len(body)} bytes</title>{text}".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)
            return
        os.makedirs(sys.argv[3], exist_ok=True)
        name = self.path.strip("/").replace("/", "-")
        open(os.path.join(sys.argv[3], f"{name}-{len(os.listdir(sys.argv[3])) + 1}.json"), "wb").write(body)
        self.send_response(204)
        self.end_headers()
s = Server(("127.0.0.1", int(sys.argv[2])), functools.partial(Handler, directory=sys.argv[1]))
print(f"Serving HTTP on 127.0.0.1 port {s.server_address[1]}", flush=True)
s.serve_forever()
PYTHON
SERVER=$!
disown "$SERVER"  # killed at the end without a "Terminated" line
for _ in $(seq 1 1500); do PORT=$(sed -n 's/.*port \([0-9]*\).*/\1/p' "$OUT/server.log" | head -1); [ -n "$PORT" ] && break; sleep 0.02; done
PAGE="http://127.0.0.1:${PORT:?http server did not start}/page.html"
ORIGIN="http://127.0.0.1:$PORT"
# The same server under another host, which the run lists as a DRM service (CRA_WEBKIT_HOSTS):
# its pages open in WebKit, the way Spotify and Netflix do (ProtectedMediaSites).
WEBKIT="http://localhost:${PORT}"
# A music host recognized by MusicNotes, mapped to this Mac by the scenario:
#   arg --host-resolver-rules=MAP nts.live 127.0.0.1
MUSIC="http://nts.live:${PORT}"
# A name on the user's own network (#625), mapped to this Mac by the scenario:
#   arg --host-resolver-rules=MAP nas.local 127.0.0.1
LOCALNET="http://nas.local:${PORT}"
# A Cyrillic name, мысдобройодежды.рф in Punycode (#1148), mapped to this Mac by the scenario:
#   arg --host-resolver-rules=MAP xn--90afbaegsvtbbvj3lm.xn--p1ai 127.0.0.1
IDN="http://xn--90afbaegsvtbbvj3lm.xn--p1ai:${PORT}"
# The same address as people read and type it.
IDN_UNICODE="http://мысдобройодежды.рф:${PORT}"
# A public-looking name for the page Notify Me watches (it refuses 127.0.0.1 and names on the local network), mapped to
# this Mac by the scenario:
#   arg --host-resolver-rules=MAP watch.example 127.0.0.1
WATCHED="http://watch.example:${PORT}"
# A port that accepts connections (the kernel's backlog does) and never answers one.
python3 -I -u -c '
import socket, time
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(64)
print(s.getsockname()[1], flush=True)
time.sleep(86400)' >"$OUT/stall.log" 2>&1 &
STALLER=$!
disown "$STALLER"
for _ in $(seq 1 250); do STALL_PORT=$(head -1 "$OUT/stall.log"); [ -n "$STALL_PORT" ] && break; sleep 0.02; done
STALL="http://127.0.0.1:${STALL_PORT:?stalling port did not open}"
python3 -I -u -c '
import socket, threading, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(16)
print(s.getsockname()[1], flush=True)
held = []
def serve(c):
    try:
        c.recv(65536)
        c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: 10000000\r\n"
                  b"Content-Disposition: attachment; filename=\"trickle.bin\"\r\n\r\n" + b"\0" * 65536)
        held.append(c)
    except OSError:
        c.close()
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()' >"$OUT/trickle.log" 2>&1 &
TRICKLER=$!
disown "$TRICKLER"
for _ in $(seq 1 250); do TRICKLE_PORT=$(head -1 "$OUT/trickle.log"); [ -n "$TRICKLE_PORT" ] && break; sleep 0.02; done
TRICKLE="http://127.0.0.1:${TRICKLE_PORT:?trickle port did not open}"
# A WebSocket server that answers the handshake and holds the connection, logging opens and closes.
python3 -I -u -c '
import base64, hashlib, socket, threading
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(16)
print(s.getsockname()[1], flush=True)
def serve(c):
    try:
        req = c.recv(65536).decode("latin-1")
        key = next(l.split(":", 1)[1].strip() for l in req.split("\r\n") if l.lower().startswith("sec-websocket-key:"))
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        c.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   "Sec-WebSocket-Accept: " + accept + "\r\n\r\n").encode())
        print("ws open", flush=True)
        while c.recv(65536):
            pass
    except (OSError, StopIteration):
        pass
    print("ws closed", flush=True)
    c.close()
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()' >"$OUT/ws.log" 2>&1 &
WS_SERVER=$!
disown "$WS_SERVER"
for _ in $(seq 1 250); do WS_PORT=$(head -1 "$OUT/ws.log"); [ -n "$WS_PORT" ] && break; sleep 0.02; done
WS="ws://127.0.0.1:${WS_PORT:?WebSocket server did not start}"
expand() { local s="$1"; s="${s//\$\{DATA\}/$DATA}"; s="${s//\$\{FIXTURES\}/$FIXTURES}"; s="${s//\$\{ORIGIN\}/$ORIGIN}"; s="${s//\$\{PAGE\}/$PAGE}"; s="${s//\$\{WEBKIT\}/$WEBKIT}"; s="${s//\$\{MUSIC\}/$MUSIC}"; s="${s//\$\{WATCHED\}/$WATCHED}"; s="${s//\$\{LOCALNET\}/$LOCALNET}"; s="${s//\$\{IDN\}/$IDN}"; s="${s//\$\{IDN_UNICODE\}/$IDN_UNICODE}"; s="${s//\$\{STALL\}/$STALL}"; s="${s//\$\{TRICKLE\}/$TRICKLE}"; s="${s//\$\{WS\}/$WS}"; s="${s//\$\{COVER\}/${COVER:-}}"; s="${s//\$\{EXTENSION_ID\}/$EXTENSION_ID}"; s="${s//\$\{SIDE_PANEL_EXTENSION_ID\}/$SIDE_PANEL_EXTENSION_ID}"; s="${s//\$\{SIDE_PANEL_TABS_EXTENSION_ID\}/$SIDE_PANEL_TABS_EXTENSION_ID}"; s="${s//\$\{SIDE_PANEL_RULES_EXTENSION_ID\}/$SIDE_PANEL_RULES_EXTENSION_ID}"; s="${s//\$\{DOWNLOAD_EXTENSION_ID\}/$DOWNLOAD_EXTENSION_ID}"; s="${s//\$\{WEB_STORE_COPY_ID\}/$WEB_STORE_COPY_ID}"; s="${s//\$\{STORE_COPY_EXTENSION_ID\}/$STORE_COPY_EXTENSION_ID}"; s="${s//\$\{TABS_CREATE_EXTENSION_ID\}/$TABS_CREATE_EXTENSION_ID}"; s="${s//\$\{TABS_QUERY_EXTENSION_ID\}/$TABS_QUERY_EXTENSION_ID}"; s="${s//\$\{CAPTURE_EXTENSION_ID\}/$CAPTURE_EXTENSION_ID}"; s="${s//\$\{POPUP_CONTEXT_EXTENSION_ID\}/$POPUP_CONTEXT_EXTENSION_ID}"; s="${s//\$\{COMMANDS_EXTENSION_ID\}/$COMMANDS_EXTENSION_ID}"; s="${s//\$\{POPUP_ALERT_EXTENSION_ID\}/$POPUP_ALERT_EXTENSION_ID}"; s="${s//\$\{UNLOCK_POPUP_EXTENSION_ID\}/$UNLOCK_POPUP_EXTENSION_ID}"; s="${s//\$\{SLOW_POPUP_EXTENSION_ID\}/$SLOW_POPUP_EXTENSION_ID}"; s="${s//\$\{POPUP_LAYOUT_EXTENSION_ID\}/$POPUP_LAYOUT_EXTENSION_ID}"; printf '%s' "$s"; }
# AppKit asks "reopen windows?" after a test copy was killed, and that modal blocks every command;
# Cra restores its own windows from windows.json, so AppKit's restoration is off.
app_args=(-ApplePersistenceIgnoreState YES)
while read -r _ a; do app_args+=("$(expand "$a")"); done < <(grep '^arg ' "$FILE")
while read -r _ f; do mkdir -p "$DATA/Extensions" && cp -R "$(expand "$f")" "$DATA/Extensions/"; done < <(grep '^extension ' "$FILE")
while read -r _ f; do cp -R "$(expand "$f")/." "$DATA/"; done < <(grep '^profile ' "$FILE")
while read -r _ f; do mkdir -p "$DATA/home/Library/Logs/DiagnosticReports" && cp "$(expand "$f")" "$DATA/home/Library/Logs/DiagnosticReports/"; done < <(grep '^crash-report ' "$FILE")
while read -r _ f to; do mkdir -p "$(dirname "$DATA/home/$to")" && cp -p "$(expand "$f")" "$DATA/home/$to"; done < <(grep '^home-file ' "$FILE")
for i in "${!app_env[@]}"; do app_env[i]="$(expand "${app_env[i]}")"; done

# web-features runs several scenarios at once, and a Cra starting beside too many others stalls its main thread past the
# start-up budget (six at once on a release build: 1180 ms of 1000; three at once stay inside it). With
# CRA_LAUNCH_DIR set, at most CRA_LAUNCH_SLOTS (default 3) start at a time: a slot is held from here until this one reads
# commands and has settled. One held for over a minute (a killed run's) is waited for no longer.
LAUNCH_SLOT=""
if [ -n "${CRA_LAUNCH_DIR:-}" ]; then
  for _ in $(seq 1 300); do
    for i in $(seq 1 "${CRA_LAUNCH_SLOTS:-3}"); do mkdir "$CRA_LAUNCH_DIR/$i" 2>/dev/null && { LAUNCH_SLOT="$CRA_LAUNCH_DIR/$i"; break; }; done
    [ -n "$LAUNCH_SLOT" ] && break
    sleep 0.2
  done
fi
# hold-fds: this shell holds 3 and 4 open while it starts Cra, so Cra inherits them (#752).
grep -q '^hold-fds' "$FILE" && exec 3</dev/null 4</dev/null
CRA_DATA_DIR="$APP_DATA" CRA_COMMAND_FILE="$CMD" CRA_HITCH_LOG="$HITCH" CRA_TEST_BACKGROUND=1 CRA_WEBKIT_HOSTS=localhost \
  CRA_ARC_DIR="$FIXTURES/Arc" CRA_FLAGS="${CRA_FLAGS:-}" \
  "${app_env[@]}" "$EXE" ${app_args[@]+"${app_args[@]}"} >"$OUT/stdout.log" 2>&1 &
PID=$!
grep -q '^hold-fds' "$FILE" && exec 3<&- 4<&-
PIDS+=("$PID")

cleanup() {
  [ -n "$LAUNCH_SLOT" ] && rmdir "$LAUNCH_SLOT" 2>/dev/null
  for p in "${PIDS[@]}"; do kill -KILL "$p" 2>/dev/null; done
  # Waited for, so bash reaps them quietly: unwaited, its "Terminated: 15" line came after the scenario's result.
  [ -n "${COVER:-}" ] && { kill "$COVER"; wait "$COVER"; } 2>/dev/null
  [ -n "${BYSTANDER:-}" ] && { kill "$BYSTANDER"; wait "$BYSTANDER"; } 2>/dev/null
  [ -n "${PANEL:-}" ] && { kill "$PANEL"; wait "$PANEL"; } 2>/dev/null
  kill "$SERVER" "$STALLER" "$TRICKLER" "$WS_SERVER" 2>/dev/null
  cp "$DATA"/cra*.log "$OUT/" 2>/dev/null
  [ -f "$OUT/app/Cra.app/Contents/Info.plist" ] && chmod 644 "$OUT/app/Cra.app/Contents/Info.plist"
  [ -n "${CRA_SCENARIO_DATA:-}" ] || rm -rf "$DATA"
}
trap cleanup EXIT

# The fault lines a scenario causes on purpose (expect-faults); without one, a pattern no line matches.
EXPECTED_FAULTS=$(sed -n 's/^expect-faults //p' "$FILE" | head -1); EXPECTED_FAULTS="${EXPECTED_FAULTS:-^$}"
# Faults since the last count; a relaunch that rotated cra.log starts the count over.
count_faults() {
  [ -f "$LOG" ] || return
  local lines; lines=$(wc -l < "$LOG" | tr -d ' ')
  [ "$lines" -lt "$LOG_OFFSET" ] && LOG_OFFSET=0
  local found; found=$(tail -n +$((LOG_OFFSET + 1)) "$LOG" | grep ' fault: ' | grep -Ev "$EXPECTED_FAULTS")
  [ -n "$found" ] && { FAULTS=$((FAULTS + $(wc -l <<<"$found"))); echo "$found" >> "$OUT/faults.txt"; }
  LOG_OFFSET=$lines
}
send() { printf '%s\n' "$1" >> "$CMD"; }
helpers() { pgrep -P "$PID" 2>/dev/null | wc -l | tr -d ' '; }
# Cra's renderer processes, as Chrome names them on their command lines.
renderers() {
  local n=0 c
  for c in $(pgrep -P "$PID" 2>/dev/null); do
    grep -q -- '--type=renderer' < <(ps -ww -o command= -p "$c") && n=$((n + 1))
  done
  echo "$n"
}
alive() { kill -0 "$PID" 2>/dev/null; }

# The recorder and hitch log both start over with Cra. Compare each pair while its process is alive.
check_recorded_stalls() {
  local report="$1" agreement seen hitch mismatch
  send "cra://debug?perfReport=$report"
  for _ in $(seq 1 100); do [ -s "$report" ] && break; sleep 0.05; done
  if [ ! -s "$report" ]; then problem "no ${report##*/} from the performance recorder"; return 1; fi
  if ! agreement=$(python3 -I "$ROOT/scripts/stall-agreement.py" "$report" "$HITCH"); then
    problem "could not compare ${report##*/} with the hitch log for pid $PID"; return 1
  fi
  read -r seen hitch mismatch <<< "$agreement"
  echo "  stalls ≥250 ms (pid $PID): recorder $seen, HitchMonitor $hitch"
  if [ "$mismatch" = 1 ]; then
    budget_problem "the recorder and HitchMonitor disagree about when Cra stalled for 250 ms or more (pid $PID): perf-$PID.json, hitch.log"
  fi
}

# Ready once Cra reads the command file (it empties the file when it starts reading).
ready() {
  for _ in $(seq 1 600); do grep -q "pid $1 reads commands" "$DATA"/cra*.log 2>/dev/null && return 0; sleep 0.05; done
  return 1
}
# Where a Cra that doesn't start or quit is stuck (on 10 Dec 2026 one hung and none started after it), for the logs.
where_stuck() {
  sample "$PID" 2 -file "$OUT/$1" > /dev/null 2>&1 || return 0
  echo "  where it was: $OUT/$1"
  # The main thread's deepest frames: where it waits.
  awk '/com\.apple\.main-thread/ { on = 1; next } on && (/^    [0-9]+ Thread_/ || /^ *$/) { exit } on' "$OUT/$1" | tail -8 |
    sed -E 's/^ +/    /' | cut -c1-160
}
ready "$PID" || { problem "Cra did not start reading commands in 30 s"; where_stuck sample-start.txt; }
sleep 2
[ -n "$LAUNCH_SLOT" ] && rmdir "$LAUNCH_SLOT" 2>/dev/null; LAUNCH_SLOT=""

PACE=0.2
EXPECTED_EXIT=""
RSS_BUDGET=1500 MAXSTALL=1500 STALLS50=10 STALLS16='' LAUNCHSTALL=1000 PERFCPU=0.1
BASELINE=""

# shellcheck source=scenario-line.sh
source "$ROOT/scripts/scenario-line.sh"
# shellcheck source=until-log.sh
source "$ROOT/scripts/until-log.sh"
# shellcheck source=scenario-stalls.sh
source "$ROOT/scripts/scenario-stalls.sh"
echo "$NAME (pid $PID, logs in ${OUT#"$ROOT"/})"
while IFS= read -r raw || [ -n "$raw" ]; do
  line="$(scenario_line "$raw")" || continue
  line="$(expand "$line")"
  [ -z "$line" ] && continue
  [ -n "$EXPECTED_EXIT" ] && { problem "a line after expect-exit: $line"; break; }
  # Cra may have quit already, between this line and the one before it, where expect-exit waits for that (it looks for a crash).
  [ "${line%% *}" = expect-exit ] || alive || { problem "Cra exited during: $line"; break; }
  read -r -a words <<< "$line"
  set -- "${words[@]}"
  case "$1" in
    cra://*)
      send "$line"; sleep "$PACE"
      # Cra can't take the front from the app in use on macOS 14 and later, so in a scenario that takes the screen the
      # copy is brought forward from outside, as a person's click does (scripts/front-app/front.m). Only there: a copy
      # kept in the background stays behind.
      if [ "$line" = "cra://debug?activate=1" ] && grep -q '^requires screen' "$FILE"; then
        helper front front-build.log "$ROOT/scripts/front-app/front.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
        if [ -x "$OUT/front" ]; then out=$("$OUT/front" "$PID") || echo "  activate: $out"
        else problem "the front helper did not build (front-build.log)"; fi
      fi ;;
    wait) sleep "$2" ;;
    pace) PACE="$2" ;;
    repeat)
      n="$2"; shift 2; tmpl="$*"
      for i in $(seq 1 "$n"); do send "${tmpl//\$\{i\}/$i}"; sleep "$PACE"; done ;;
    budget)
      shift
      for kv in "$@"; do
        case "$kv" in rss=*) RSS_BUDGET="${kv#*=}" ;; perfcpu=*) PERFCPU="${kv#*=}" ;; launchstall=*) LAUNCHSTALL="${kv#*=}" ;; maxstall=*) MAXSTALL="${kv#*=}" ;; stalls50=*) STALLS50="${kv#*=}" ;; stalls16=*) STALLS16="${kv#*=}" ;; esac
      done ;;
    helpers)
      if [ "$2" = "baseline" ]; then BASELINE=$(helpers); echo "  helpers: baseline $BASELINE"
      else
        slack="${3:-1}"; secs="${4:-5}"; now=$(helpers)
        for _ in $(seq 1 $((secs * 5))); do now=$(helpers); [ "$now" -le $((BASELINE + slack)) ] && break; sleep 0.2; done
        [ "$now" -le $((BASELINE + slack)) ] || problem "helper processes: $now, baseline $BASELINE (+$slack) after $secs s"
      fi ;;
    renderers)
      now=$(renderers)
      for _ in $(seq 1 25); do now=$(renderers); [ "$now" -le "$2" ] && break; sleep 0.2; done
      echo "  renderers: $now (at most $2)"
      [ "$now" -le "$2" ] || problem "renderer processes: $now, at most $2" ;;
    relaunch)
      count_faults
      # The next Cra starts its hitch log afresh: keep this one's.
      { cat "$HITCH" 2>/dev/null; echo "0 relaunch"; } >> "$OUT/hitch.earlier"
      check_recorded_stalls "$OUT/perf-$PID.json"
      old="$PID"; send "${2:-cra://debug?relaunch=1}"
      PID=""
      for _ in $(seq 1 200); do
        p=$(grep -ho 'starts, pid [0-9]*' "$DATA"/cra*.log 2>/dev/null | awk '{print $3}' | grep -vx "$old" | grep -vxF "$(printf '%s\n' "${PIDS[@]}")" | tail -1)
        [ -n "$p" ] && kill -0 "$p" 2>/dev/null && { PID="$p"; break; }
        sleep 0.2
      done
      [ -n "$PID" ] || { problem "no new Cra after relaunch"; PID="$old"; break; }
      PIDS+=("$PID"); echo "  relaunched: pid $PID"
      ready "$PID" || problem "the relaunched Cra did not read commands in 30 s"
      sleep 2 ;;
    debug-tool)
      python3 -I -u "$ROOT/scripts/scenario-debug-tool.py" "$DATA" "$2" "${3:-}" >>"$OUT/tool.log" 2>&1 &
      disown $! ;;
    expect-log)
      shift; re="$*"; found=""
      # chromium.log has the engine's own LOG lines (bridge hooks and patches; the app's go to stdout.log).
      for _ in $(seq 1 150); do grep -Eq "$re" "$DATA"/cra*.log "$DATA/chromium.log" "$OUT/stdout.log" "$OUT/ws.log" "$OUT/server.log" "$OUT/tool.log" 2>/dev/null && { found=1; break; }; sleep 0.2; done
      [ -n "$found" ] || problem "no log line matching: $re" ;;
    until-log)
      shift; cmds=()
      while [[ "${1:-}" == cra://* ]]; do cmds+=("$1"); shift; done
      re="$*"
      until_log "$re" 30 "$(printf '%s\n' "$DATA"/cra*.log "$DATA/chromium.log" "$OUT/stdout.log" "$OUT/ws.log" "$OUT/server.log" "$OUT/tool.log")" "${cmds[@]}" \
        || problem "no log line matching: $re (after ${cmds[*]} every half second for 30 s)" ;;
    expect-exit)
      shift; re="$*"
      [ -n "$re" ] || { problem "expect-exit: give the line Cra logs as it decides to quit"; break; }
      for _ in $(seq 1 400); do alive || break; sleep 0.05; done
      grep -Eq "$re" "$DATA"/cra*.log "$OUT/stdout.log" 2>/dev/null || problem "no log line matching: $re"
      if alive; then problem "Cra did not quit by itself within 20 s"; else EXPECTED_EXIT=1; echo "  Cra quit by itself"; fi
      # Its helpers (the network service writing its cache) end a moment later, before the data folder is removed.
      for _ in $(seq 1 200); do pgrep -f -- "$DATA" >/dev/null || break; sleep 0.05; done
      # A crash is no quit. A relaunched Cra isn't this shell's child, so its signal shows only as Crashpad's dump. Chrome's
      # shutdown watchdog writes one too, for a quit that took over 10 s on a loaded Mac, and says so.
      [ -z "$(find "$DATA" -name '*.dmp' -print -quit 2>/dev/null)" ] || grep -q "Teardown watchdog expired" "$OUT/stdout.log" || problem "Cra crashed instead of quitting (a minidump in its data folder)" ;;
    reject-log)
      shift; re="$*"
      ! grep -Eq "$re" "$DATA"/cra*.log "$OUT/stdout.log" "$OUT/ws.log" "$OUT/server.log" "$OUT/tool.log" 2>/dev/null || problem "a log line matching: $re" ;;
    expect-file)
      file="$2"; shift 2; re="$*"; found=""
      for _ in $(seq 1 150); do
        [[ "$DATA/$file" -nt "$STARTED" ]] && grep -Eq -- "$re" "$DATA/$file" && { found=1; break; }
        sleep 0.2
      done
      [ -n "$found" ] || problem "no line in $file matching: $re" ;;
    snapshot)
      shot="$OUT/snapshots/$3.png"; ref="$ROOT/Tests/Snapshots/$3.png"
      # A name shot twice (before and after a relaunch) must not find the first file and stop waiting.
      shot1x="$OUT/snapshots/$3.1x.png"
      mkdir -p "$OUT/snapshots"; rm -f "$shot" "$shot1x"; send "cra://debug?snapshot=$2&out=$shot"
      for _ in $(seq 1 25); do [ -s "$shot" ] || [ -s "$shot1x" ] && break; sleep 0.2; done
      # References are 2x. On a 1x display (an external monitor, CRA_TEST_SCREEN) text and images
      # are only scaled up, so every one would differ; say that instead, and never record it.
      if [ -s "$shot1x" ]; then
        if [ "${CRA_SNAPSHOT_RECORD:-}" = "1" ]; then problem "snapshot $3: the window is on a 1x display; record on a Retina one"
        elif [ "${CRA_SNAPSHOTS:-}" = "strict" ]; then problem "snapshot $3: not compared, the window is on a 1x display (references are 2x; use a Retina screen)"
        else budget_problem "snapshot $3: not compared, the window is on a 1x display (references are 2x; use a Retina screen)"; fi
      elif [ ! -s "$shot" ]; then problem "no snapshot of $2"
      elif [ "${CRA_SNAPSHOT_RECORD:-}" = "1" ]; then mkdir -p "$ROOT/Tests/Snapshots"; cp "$shot" "$ref"; echo "  recorded $3"
      elif [ ! -f "$ref" ]; then problem "no reference Tests/Snapshots/$3.png (CRA_SNAPSHOT_RECORD=1 records one)"
      else
        helper compare-png compare-png.log "$ROOT/scripts/compare-png.swift" xcrun swiftc -O
        if ! verdict=$("$OUT/compare-png" "$ref" "$shot" "$OUT/snapshots/$3.diff.png" 2>&1); then
          if [ "${CRA_SNAPSHOTS:-}" = "strict" ]; then problem "snapshot $3: $verdict"; else budget_problem "snapshot $3: $verdict"; fi
        fi
      fi ;;
    cover)
      if [ "${2:-}" = "link" ]; then
        if [ -n "${COVER:-}" ] && kill -USR1 "$COVER" 2>/dev/null; then sleep 0.3; else problem "cover link: no cover window"; fi
        continue
      fi
      [ "${2:-}" = "at" ] && [ -z "${3:-}" ] && { problem "cover at: no frame"; continue; }
      helper cover cover-build.log "$ROOT/scripts/cover-window/cover.m" clang -fobjc-arc -framework AppKit
      if [ ! -x "$OUT/cover" ]; then problem "the cover window did not build (cover-build.log)"
      else
        if [ "${2:-}" = "at" ]; then "$OUT/cover" "$PID" "$3" >"$OUT/cover.log" 2>&1 & COVER=$!
        elif [ "${2:-}" = "front" ]; then "$OUT/cover" "$PID" front >"$OUT/cover.log" 2>&1 & COVER=$!
        elif [ "${2:-}" = "app" ]; then "$OUT/cover" "$(pgrep -f "$(basename "$DATA")/home/Applications/.*app_mode_loader" | head -1)" >"$OUT/cover.log" 2>&1 & COVER=$!
        elif [ "${2:-}" = "restarted" ]; then CRA_COVER_RESTART=1 "$OUT/cover" "$PID" >"$OUT/cover.log" 2>&1 & COVER=$!
        else "$OUT/cover" "$PID" >"$OUT/cover.log" 2>&1 & COVER=$!; fi
        for _ in $(seq 1 50); do grep -q '^covering' "$OUT/cover.log" && break; sleep 0.2; done
        if grep -q '^covering' "$OUT/cover.log"; then
          echo "  $(head -1 "$OUT/cover.log")"
          if [ "${2:-}" = "restarted" ] && ! grep -q '^restarted: pid=-1$' "$OUT/cover.log"; then
            problem "cover restarted: macOS still knows its process id ($(tail -1 "$OUT/cover.log"))"
          fi
        else
          problem "no cover window: $(cat "$OUT/cover.log")"
        fi
      fi ;;
    bystander)
      helper cover cover-build.log "$ROOT/scripts/cover-window/cover.m" clang -fobjc-arc -framework AppKit
      if [ ! -x "$OUT/cover" ]; then problem "the cover window did not build (cover-build.log)"
      else
        "$OUT/cover" "$PID" >"$OUT/bystander.log" 2>&1 & BYSTANDER=$!
        for _ in $(seq 1 50); do grep -q '^covering' "$OUT/bystander.log" && break; sleep 0.2; done
        if grep -q '^covering' "$OUT/bystander.log"; then
          echo "  bystander $(head -1 "$OUT/bystander.log")"
        else
          problem "no bystander window: $(cat "$OUT/bystander.log")"
        fi
      fi ;;
    app)
      [ "${2:-}" = front ] || [ "${2:-}" = previous ] || [ "${2:-}" = dock ] || [ "${2:-}" = panel ] || { problem "app: unknown move ${2:-}"; continue; }
      grep -q '^requires screen' "$FILE" || { problem "app: needs a scenario that requires the screen"; continue; }
      if [ "$2" = panel ] && [ "${3:-}" = close ]; then
        [ -n "${PANEL:-}" ] || { problem "app panel close: no panel"; continue; }
        kill "$PANEL"; wait "$PANEL" 2>/dev/null; PANEL=""
        echo "  $(grep '^panel: closed' "$OUT/panel.log")"
        grep -q '^panel: closed with the keys$' "$OUT/panel.log" || problem "app panel close: the panel had lost the keyboard"
        continue
      fi
      if [ "$2" = panel ]; then
        # app panel (#2793): another app's panel takes the keyboard, and the copy stays the active app.
        helper panel panel-build.log "$ROOT/scripts/front-app/panel.m" clang -fobjc-arc -framework AppKit
        [ -x "$OUT/panel" ] || { problem "the panel helper did not build (panel-build.log)"; continue; }
        "$OUT/panel" "$PID" >"$OUT/panel.log" 2>&1 & PANEL=$!
        for _ in $(seq 1 25); do grep -q '^panel: has the keys' "$OUT/panel.log" && break; sleep 0.2; done
        echo "  $(head -1 "$OUT/panel.log")"
        grep -q '^panel: has the keys, cra in front$' "$OUT/panel.log" || problem "app panel: no panel with the keyboard over the copy"
        continue
      fi
      if [ "$2" = dock ]; then
        # app dock (#2069): the Dock's item for the copy pressed, as a click on its icon.
        helper dock dock-build.log "$ROOT/scripts/front-app/dock.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
        [ -x "$OUT/dock" ] || { problem "the dock helper did not build (dock-build.log)"; continue; }
        out=$("$OUT/dock" "$PID") || problem "app dock: $out"
        echo "  $out"
        continue
      fi
      if [ "$2" = front ]; then
        # app front (#1698): Cra comes forward from outside, as a click on its Dock icon brings it, and AppKit gives the
        # keyboard back to the window that had it (not the browser window, as cra://debug?activate=1 makes key).
        helper front front-build.log "$ROOT/scripts/front-app/front.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
        [ -x "$OUT/front" ] || { problem "the front helper did not build (front-build.log)"; continue; }
        out=$("$OUT/front" "$PID") || problem "app front: $out"
        echo "  $out"
        continue
      fi
      helper key key-build.log "$ROOT/scripts/hid-key/key.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
      [ -x "$OUT/key" ] || { problem "the key helper did not build (key-build.log)"; continue; }
      out=$("$OUT/key" previous-app "$PID") || problem "app previous: $out"
      echo "  $out" ;;
    window)
      # window next (#1051): a real ⌘` through the window server, with the copy in front: AppKit's own window cycle.
      [ "${2:-}" = next ] || { problem "window: unknown move ${2:-}"; continue; }
      grep -q '^requires screen' "$FILE" || { problem "window: needs a scenario that requires the screen"; continue; }
      helper key key-build.log "$ROOT/scripts/hid-key/key.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
      [ -x "$OUT/key" ] || { problem "the key helper did not build (key-build.log)"; continue; }
      out=$("$OUT/key" next-window "$PID") || problem "window next: $out"
      echo "  $out" ;;
    space)
      [ "${2:-}" = previous ] || { problem "$1: unknown move ${2:-}"; continue; }
      grep -q '^requires screen' "$FILE" || { problem "$1: needs a scenario that requires the screen"; continue; }
      helper key key-build.log "$ROOT/scripts/hid-key/key.m" clang -fobjc-arc -framework AppKit -framework ApplicationServices
      [ -x "$OUT/key" ] || { problem "the key helper did not build (key-build.log)"; continue; }
      out=$("$OUT/key" "previous-$1" "$PID") || problem "$1 previous: $out"
      echo "  $out" ;;
    click)
      case "${2:-}" in
        little-close) ask="littleClose=point"; mark="little close point:" ;;
        little-puzzle) ask="littlePuzzle=point"; mark="little puzzle point:" ;;
        little-bar|little-page) ask="littleSpot=${2#little-}${3:+&window=$3}"; mark="little spot point:" ;;
        peek-page) ask="littleSpot=peek"; mark="little spot point:" ;;
        toolbar-empty) ask="toolbarDoubleClick=point"; mark="toolbar empty point:" ;;
        page-top) ask="pageTop=point"; mark="page top point:" ;;
        window-frame) ask="windowFrameSpot=${3:-strip}"; mark="window frame spot point:" ;;
        content-empty) ask="contentEmpty=point"; mark="content empty point:" ;;
        elsewhere-page) ask="elsewherePage=point"; mark="elsewhere page point:" ;;
        screen-top) ask="screenTop=point"; mark="screen top point:" ;;
        sidebar-empty) ask="sidebarEmpty=point"; mark="sidebar empty point:" ;;
        sidebar-edge) ask="floatingSidebar=edgePoint"; mark="sidebar edge point:" ;;
        sidebar-sliders) ask="sidebarSliders=point"; mark="sidebar sliders point:" ;;
        new-tab-row) ask="newTabRowPoint=1"; mark="new tab row point:" ;;
        today-clear) ask="todayClearPoint=1"; mark="today clear point:" ;;
        space-name) ask="spaceNamePoint=1"; mark="space name point:" ;;
        pane) ask="paneMiddle=${3:-}"; mark="pane middle point:" ;;
        row) ask="rowPoint=${3:-}"; mark="row point:" ;;
        pip) ask="pipPoint=1"; mark="pip point:" ;;
        pip-edge) ask="pipEdgePoint=${3:-inside}"; mark="pip edge point:" ;;
        member-card) ask="memberCardPoint=${3:-}"; mark="member card point:" ;;
        bar-delete) ask="commandBarDelete=${3:-}"; mark="command bar delete point:" ;;
        toolbar-button) ask="toolbarButton=${3:-}"; mark="toolbar button point:" ;;
        dev-extensions) ask="devExtensionsPoint=${3:-}"; mark="dev extensions point:" ;;
        *) problem "click: unknown target ${2:-}"; continue ;;
      esac
      count=1; [ "${3:-}" = "double" ] && count=2
      case "${2:-}" in row|pane|member-card|toolbar-button) [ "${4:-}" = "move" ] && count=0 ;; page-top|screen-top|new-tab-row|today-clear|space-name|sidebar-edge|peek-page) [ "${3:-}" = "move" ] && count=0 ;; pip-edge) count=0 ;; esac
      helper click click-build.log "$ROOT/scripts/hid-click/click.m" clang -fobjc-arc -framework AppKit
      [ -x "$OUT/click" ] || { problem "the click helper did not build (click-build.log)"; continue; }
      seen=$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "$mark")
      send "cra://debug?$ask"
      xy=""
      for _ in $(seq 1 50); do
        [ "$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "$mark")" -gt "$seen" ] && \
          { xy=$(cat "$DATA"/cra*.log | grep "$mark" | tail -1 | sed "s/.*$mark //"); break; }
        sleep 0.2
      done
      case "$xy" in
        [0-9-]*" "[0-9-]*)
          read -r -a coordinates <<< "$xy"
          out=$("$OUT/click" "$PID" "${coordinates[@]}" "$count") || problem "click $2: $out"
          echo "  $out" ;;
        *) problem "click $2: nowhere to click (${xy:-no answer})" ;;
      esac ;;
    drag)
      if [ "${2:-}" = link ]; then
        # drag link <fx,fy> <url>: a real drag of a link from another app onto the window (#1332).
        helper link-drag link-drag-build.log "$ROOT/scripts/hid-click/link-drag.m" clang -fobjc-arc -framework AppKit
        [ -x "$OUT/link-drag" ] || { problem "the link-drag helper did not build (link-drag-build.log)"; continue; }
        out=$("$OUT/link-drag" "$PID" "${3%%,*}" "${3##*,}" "${4:-}" ${5:+"$5"}) || problem "drag link: $out"
        echo "  $out"
        continue
      fi
      if [ "${2:-}" = little-edge ] || [ "${2:-}" = window-edge ]; then
        # drag little-edge <dx> (#1698): the newest Little Window's right edge, pressed and dragged dx points sideways
        # for real, as a hand resizes it; drag window-edge <dx> (#2747): the browser window's.
        edge="${2%-edge}"
        helper click click-build.log "$ROOT/scripts/hid-click/click.m" clang -fobjc-arc -framework AppKit
        [ -x "$OUT/click" ] || { problem "the click helper did not build (click-build.log)"; continue; }
        seen=$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "$edge edge point:")
        send "cra://debug?${edge}Edge=point"
        xy=""
        for _ in $(seq 1 50); do
          [ "$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "$edge edge point:")" -gt "$seen" ] && \
            { xy=$(cat "$DATA"/cra*.log | grep "$edge edge point:" | tail -1 | sed "s/.*$edge edge point: //"); break; }
          sleep 0.2
        done
        case "$xy" in
          [-0-9]*" "[-0-9]*)
            read -r -a from <<< "$xy"
            out=$("$OUT/click" "$PID" "${from[0]}" "${from[1]}" drag "$((from[0] + ${3:-0}))" "${from[1]}") || problem "drag $2: $out"
            echo "  $out" ;;
          *) problem "drag $2: nowhere to drag (${xy:-no answer})" ;;
        esac
        continue
      fi
      case "${2:-}" in row|theme-pad|theme-slider|theme-dial) ;; *) problem "drag: unknown target ${2:-}"; continue ;; esac
      helper click click-build.log "$ROOT/scripts/hid-click/click.m" clang -fobjc-arc -framework AppKit
      [ -x "$OUT/click" ] || { problem "the click helper did not build (click-build.log)"; continue; }
      if [ "${2:-}" != row ]; then
        # theme-slider and theme-dial: their offsets measure from that control's centre (#1214).
        control=""; [ "${2:-}" = theme-pad ] || control="${2#theme-}:"
        ends=()
        for offset in "${3:-}" "${4:-}"; do
          seen=$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "theme pad point:")
          send "cra://debug?themePadPoint=$control$offset"
          xy=""
          for _ in $(seq 1 50); do
            [ "$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "theme pad point:")" -gt "$seen" ] && \
              { xy=$(cat "$DATA"/cra*.log | grep "theme pad point:" | tail -1 | sed "s/.*theme pad point: //"); break; }
            sleep 0.2
          done
          ends+=("$xy")
        done
        case "${ends[0]}|${ends[1]}" in
          [-0-9]*" "[-0-9]*"|"[-0-9]*" "[-0-9]*)
            read -r -a from <<< "${ends[0]}"
            read -r -a to <<< "${ends[1]}"
            out=$("$OUT/click" "$PID" "${from[@]}" drag "${to[@]}") || problem "drag $2: $out"
            echo "  $out" ;;
          *) problem "drag $2: nowhere to drag (${ends[0]:-no answer} to ${ends[1]:-no answer})" ;;
        esac
        continue
      fi
      ends=()
      for item in "${3:-}" "${4:-}"; do
        seen=$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "row point:")
        send "cra://debug?rowPoint=$item"
        xy=""
        for _ in $(seq 1 50); do
          [ "$(cat "$DATA"/cra*.log 2>/dev/null | grep -c "row point:")" -gt "$seen" ] && \
            { xy=$(cat "$DATA"/cra*.log | grep "row point:" | tail -1 | sed "s/.*row point: //"); break; }
          sleep 0.2
        done
        ends+=("$xy")
      done
      case "${ends[0]}|${ends[1]}" in
        [-0-9]*" "[-0-9]*"|"[-0-9]*" "[-0-9]*)
          read -r -a from <<< "${ends[0]}"
          read -r -a to <<< "${ends[1]}"
          out=$("$OUT/click" "$PID" "${from[@]}" drag "${to[0]}" "$((to[1] + ${5:-0}))") || problem "drag row: $out"
          echo "  $out" ;;
        *) problem "drag row: nowhere to drag (${ends[0]:-no answer} to ${ends[1]:-no answer})" ;;
      esac ;;
    bare-helper)
      helper="Cra Helper (${line#bare-helper })"
      exe="$APP/Contents/Frameworks/Cra Framework.framework/Versions/Current/Helpers/$helper.app/Contents/MacOS/$helper"
      if [ ! -x "$exe" ]; then problem "no $helper in the engine"
      else
        "$exe" >"$OUT/bare-helper.log" 2>&1 & hp=$!
        for _ in $(seq 1 50); do kill -0 "$hp" 2>/dev/null || break; sleep 0.2; done
        if kill -0 "$hp" 2>/dev/null; then kill -9 "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; problem "$helper launched bare still runs after 10 s"
        else
          wait "$hp"; hs=$?
          echo "  $helper launched bare: exit $hs"
          [ "$hs" -eq 0 ] || problem "$helper launched bare exited $hs$([ "$hs" -gt 128 ] && echo " (signal $((hs - 128)))")"
        fi
      fi ;;
    second-launch)
      env -u CRA_COMMAND_FILE CRA_TEST_BACKGROUND=1 CRA_DATA_DIR="$DATA" "$EXE" -ApplePersistenceIgnoreState YES \
        "${line#second-launch }" >"$OUT/second-launch.log" 2>&1 & hp=$!
      for _ in $(seq 1 75); do kill -0 "$hp" 2>/dev/null || break; sleep 0.2; done
      if kill -0 "$hp" 2>/dev/null; then
        kill -9 "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; problem "the second launch still runs after 15 s (a dialog waits for a click)"
      else
        wait "$hp"; hs=$?
        echo "  second launch: exit $hs"
        [ "$hs" -eq 0 ] || problem "the second launch exited $hs"
      fi ;;
    helper-framework-gone)
      helper="Cra Helper (${line#helper-framework-gone })"
      version="$APP/Contents/Frameworks/Cra Framework.framework/Versions/Current"
      exe="$version/Helpers/$helper.app/Contents/MacOS/$helper"
      icu="$version/Resources/icudtl.dat"
      if [ ! -x "$exe" ] || [ ! -f "$icu" ]; then problem "no $helper or ICU data in the engine"
      else
        mv "$icu" "$icu.gone"
        "$exe" --type=renderer >"$OUT/helper-framework-gone.log" 2>&1 & hp=$!
        for _ in $(seq 1 50); do kill -0 "$hp" 2>/dev/null || break; sleep 0.2; done
        if kill -0 "$hp" 2>/dev/null; then kill -9 "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; hs=-1; else wait "$hp"; hs=$?; fi
        mv "$icu.gone" "$icu"
        echo "  $helper with its framework gone: exit $hs"
        if [ "$hs" -lt 0 ]; then problem "$helper with its framework gone still runs after 10 s"
        elif [ "$hs" -gt 128 ]; then problem "$helper with its framework gone ended on signal $((hs - 128))"
        fi
      fi ;;
    app-framework-gone)
      icu="$APP/Contents/Frameworks/Cra Framework.framework/Versions/Current/Resources/icudtl.dat"
      second="$DATA/second"; mkdir -p "$second"; : > "$OUT/second-commands"
      if [ ! -f "$icu" ]; then problem "no ICU data in the engine"
      else
        mv "$icu" "$icu.gone"
        CRA_DATA_DIR="$second" CRA_COMMAND_FILE="$OUT/second-commands" CRA_TEST_BACKGROUND=1 \
          "$EXE" -ApplePersistenceIgnoreState YES >"$OUT/app-framework-gone.log" 2>&1 & ap=$!
        PIDS+=("$ap")
        sleep 3
        mv "$icu.gone" "$icu"
        for _ in $(seq 1 100); do kill -0 "$ap" 2>/dev/null || break; sleep 0.2; done
        if kill -0 "$ap" 2>/dev/null; then as=-1; else wait "$ap"; as=$?; fi
        echo "  Cra starting with its framework gone: exit $as"
        if [ "$as" -lt 0 ]; then problem "Cra starting with its framework gone still runs 20 s after the files came back"
        elif [ "$as" -gt 128 ]; then problem "Cra starting with its framework gone ended on signal $((as - 128))"
        else
          np=""
          for _ in $(seq 1 150); do
            np=$(grep -ho 'starts, pid [0-9]*' "$second"/cra*.log 2>/dev/null | awk '{print $3}' | grep -vx "$ap" | tail -1)
            [ -n "$np" ] && grep -q "pid $np reads commands" "$second"/cra*.log 2>/dev/null && break
            sleep 0.2
          done
          if [ -z "$np" ] || ! grep -q "pid $np reads commands" "$second"/cra*.log 2>/dev/null; then
            problem "no new Cra read commands after its framework came back"
          else
            PIDS+=("$np"); echo "  reopened: pid $np"
            printf '%s\n' "cra://debug?quit=1" >> "$OUT/second-commands"
            for _ in $(seq 1 400); do kill -0 "$np" 2>/dev/null || break; sleep 0.05; done
            kill -0 "$np" 2>/dev/null && problem "the reopened Cra did not quit within 20 s"
          fi
        fi
        for f in "$second"/cra*.log; do [ -f "$f" ] && cp "$f" "$OUT/second-$(basename "$f")"; done
      fi ;;
    headless-external-launch)
      ext="$DATA/external-pw"; mkdir -p "$ext"
      env -u CRA_DATA_DIR -u CRA_COMMAND_FILE -u CRA_HITCH_LOG -u CRA_TEST_BACKGROUND \
        "$EXE" -ApplePersistenceIgnoreState YES --headless=new --no-first-run \
        --remote-debugging-port=0 --user-data-dir="$ext" >"$OUT/external-pw.log" 2>&1 & hp=$!
      PIDS+=("$hp")
      for _ in $(seq 1 150); do
        [ -s "$ext/DevToolsActivePort" ] && [ -d "$ext/Default" ] && break
        kill -0 "$hp" 2>/dev/null || break
        sleep 0.2
      done
      if ! kill -0 "$hp" 2>/dev/null; then
        problem "headless external launch exited before writing DevToolsActivePort (external-pw.log)"
      else
        [ -s "$ext/DevToolsActivePort" ] || problem "headless external launch: missing $ext/DevToolsActivePort"
        [ -d "$ext/Default" ] || problem "headless external launch: missing $ext/Default"
        [ ! -e "$ext/Chromium" ] || problem "headless external launch: unexpected nested $ext/Chromium"
        python3 -I -u "$ROOT/scripts/scenario-debug-tool.py" "$ext" external targets-close >>"$OUT/tool.log" 2>&1
        grep -q "debug tool external: connected Chrome/" "$OUT/tool.log" 2>/dev/null || \
          problem "headless external launch: CDP did not connect (tool.log)"
        grep -q "debug tool external: targets ok" "$OUT/tool.log" 2>/dev/null || \
          problem "headless external launch: CDP target lifecycle failed (tool.log)"
        for _ in $(seq 1 400); do kill -0 "$hp" 2>/dev/null || break; sleep 0.05; done
        if kill -0 "$hp" 2>/dev/null; then
          kill -9 "$hp" 2>/dev/null; wait "$hp" 2>/dev/null
          problem "headless external launch did not quit within 20 s after Browser.close"
        else
          wait "$hp"; hs=$?
          echo "  headless external launch: exit $hs"
          [ "$hs" -eq 0 ] || problem "headless external launch exited $hs$([ "$hs" -gt 128 ] && echo " (signal $((hs - 128)))")"
        fi
        [ -f "$ext/.cra/cra.log" ] || problem "headless external launch: Cra data not isolated in $ext/.cra"
        grep -q "launch: headless mode, skipping browser windows" "$ext/.cra/cra.log" 2>/dev/null || \
          problem "headless external launch: missing headless launch log in $ext/.cra/cra.log"
        grep -q "Cra quits" "$ext/.cra/cra.log" 2>/dev/null || \
          problem "headless external launch: missing clean quit log in $ext/.cra/cra.log"
        if grep -q ' fault: ' "$ext/.cra"/cra*.log 2>/dev/null; then
          problem "headless external launch logged a fault (external-cra.log)"
        fi
        for f in "$ext/.cra"/cra*.log; do [ -f "$f" ] && cp "$f" "$OUT/external-$(basename "$f")"; done
      fi ;;
    replace-app)
      next="$OUT/app-next/Cra.app"
      rm -rf "$OUT/app-next" && mkdir -p "$OUT/app-next" && cp -c -R "$APP" "$next"
      plist="$next/Contents/Info.plist"
      version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist").1"
      /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" -c "Set :CFBundleVersion 999999999999" "$plist"
      # Its seal covers Info.plist; the app's own signature again (not the engine's), so it starts like the build.
      # The running copy may carry its picked icon (Icon\r and Finder info, AppIconManager), which codesign refuses.
      rm -f "$next/Icon"$'\r' && xattr -cr "$next"
      codesign --force -s - --preserve-metadata=entitlements,flags "$next" >"$OUT/replace-app.log" 2>&1 ||
        problem "replace-app: codesign failed: $(tail -1 "$OUT/replace-app.log")"
      if [ "${2:-}" = chrome ]; then
        versions="$next/Contents/Frameworks/Cra Framework.framework/Versions"
        mv "$versions/$(readlink "$versions/Current")" "$versions/999.0.0.0" && ln -sfn 999.0.0.0 "$versions/Current"
      fi
      rm -rf "$APP" && mv "$next" "$APP"
      echo "  Cra.app replaced by $version${2:+ on another Chrome}" ;;
    fresh|requires|port|site-icon|seed|env|arg|extension|profile|home|home-file|data-symlink|crash-report|hold-fds|ends-a-page|launch-fails|expect-faults|info-plist-unreadable) ;;
    *) problem "unknown scenario line: $line" ;;
  esac
done < "$FILE"

# Invariants.
# A data file Cra can't read is set aside and Cra starts fresh, so a seed that doesn't decode runs the scenario on
# a setup it never meant (#621's other-profile scenarios ran on Default only until 25 Nov 2026).
if grep -q "unreadable, set aside as \.corrupt" "$DATA"/cra*.log "$OUT/stdout.log" 2>/dev/null; then
  problem "a data file didn't load: $(grep -ho '[A-Za-z.-]* unreadable, set aside' "$DATA"/cra*.log "$OUT/stdout.log" 2>/dev/null | head -1)"
fi
if alive; then
  # The sidebar's integrity (a fault line per problem), done when Cra logs "store checked"; an older Cra that
  # doesn't say so gets 1.5 s. A second went to every scenario before (7 Dec 2026).
  checked() { cat "$DATA"/cra*.log "$OUT/stdout.log" 2>/dev/null | grep -c "store checked"; }
  before=$(checked)
  send "cra://debug?checkStore=1"
  for _ in $(seq 1 30); do sleep 0.05; [ "$(checked)" -gt "$before" ] && break; done
  rss=$(ps -o rss= -p "$PID" | tr -d ' ')
  total=$(( rss + $(ps -o rss= -p "$(pgrep -P "$PID" | paste -sd, -)" 2>/dev/null | awk '{s+=$1} END {print s+0}') ))
  echo "  memory: Cra $((rss / 1024)) MB, with helpers $((total / 1024)) MB (budget $RSS_BUDGET MB for Cra)"
  [ $((rss / 1024)) -le "$RSS_BUDGET" ] || budget_problem "Cra uses $((rss / 1024)) MB, budget $RSS_BUDGET MB"
elif [ -z "$EXPECTED_EXIT" ]; then
  problem "Cra is not running at the end"
fi
# Start-up, then what counts from the first command (scenario-stalls.sh).
read -r launch maxstall over50 over16 < <(cat "$OUT/hitch.earlier" "$HITCH" 2>/dev/null | scenario_stalls || echo "0 0 0 0")
echo "  stalls: start-up ${launch} ms (budget ${LAUNCHSTALL}); then longest ${maxstall} ms, ${over50} over 50 ms (budget ${MAXSTALL} ms, ${STALLS50})"
[ "${launch:-0}" -le "$LAUNCHSTALL" ] || budget_problem "a ${launch} ms main-thread stall at start-up, budget ${LAUNCHSTALL} ms"
[ "${maxstall:-0}" -le "$MAXSTALL" ] || budget_problem "a ${maxstall} ms main-thread stall, budget ${MAXSTALL} ms"
[ "${over50:-0}" -le "$STALLS50" ] || budget_problem "${over50} stalls over 50 ms, budget ${STALLS50}"
if [ -n "$STALLS16" ]; then
  echo "  dropped frames: ${over16} stalls over 16 ms (budget ${STALLS16})"
  [ "${over16:-0}" -le "$STALLS16" ] || budget_problem "${over16} stalls over 16 ms, budget ${STALLS16}"
fi

# Check the final launch and its recorder cost and page terminations (#91).
if alive; then check_recorded_stalls "$OUT/perf.json"; fi
if [ -s "$OUT/perf.json" ]; then
  other_chrome=$(grep -c '^replace-app chrome' "$FILE")
  ends_a_page=$(grep -c '^ends-a-page' "$FILE")
  # A new page that couldn't start because the scenario left Cra no descriptor (launch-fails) didn't crash either.
  grep -q '^launch-fails' "$FILE" && other_chrome=1
  if ! verdict=$(python3 -I - "$OUT/perf.json" "$PERFCPU" "$other_chrome" "$ends_a_page" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
cpu, budget = r["selfCost"]["cpuPct"], float(sys.argv[2])
print(f"perf: recording costs {cpu:.3f} % of a core (budget {budget})")
if cpu > budget: print(f"PROBLEM the performance recorder costs {cpu:.3f} % of a core, budget {budget} %")
# What the app does, so never a budget: no scenario crashes a page, and a renderer Cra let go
# (tab sleep's discard) is no crash either (0.1.44 counted each one).
ended = r["counters"].get("rendererTerminated", {})
# A Cra.app replaced by one on another Chrome (replace-app chrome) has no helpers for this copy: that is the case.
if sys.argv[3] != "0": ended.pop("launch failed", None)
# A page the scenario ended itself (ends-a-page: Task Manager's End task) was killed, not crashed.
if sys.argv[4] != "0": ended.pop("killed", None)
if ended: print("CRASH pages crashed (“Aw, Snap!”) per the recorder: " + ", ".join(f"{k} ×{n}" for k, n in sorted(ended.items())))
PY
  ); then
    problem "could not read costs and page terminations from perf.json"
  else
    echo "  $(head -1 <<< "$verdict")"
    while IFS= read -r l; do
      [[ "$l" == PROBLEM* ]] && budget_problem "${l#PROBLEM }"
      [[ "$l" == CRASH* ]] && problem "${l#CRASH }"
    done <<< "$verdict"
  fi
fi

# A clean quit, within 20 s.
if alive; then
  send "cra://debug?quit=1"
  for _ in $(seq 1 400); do alive || break; sleep 0.05; done
  alive && { problem "Cra did not quit within 20 s"; where_stuck sample-quit.txt; }
fi
# How the Cra this script started ended: a crash on the way out (#227) shows here at once, while
# ReportCrash can take longer than the wait below to write its report. A relaunched Cra isn't
# this shell's child; its crash shows only as a report.
if [ "$PID" = "${PIDS[0]}" ] && ! alive; then
  wait "$PID" 2>/dev/null; status=$?
  [ "$status" -gt 128 ] && problem "Cra ended on signal $((status - 128)) (a crash; while quitting unless reported above)"
fi
count_faults
[ "$FAULTS" -eq 0 ] || problem "$FAULTS fault line(s) in cra.log (faults.txt)"

# Crash reports written for any of this run's processes (ReportCrash needs a moment).
sleep 3
collect_crash_reports "$HOME/Library/Logs/DiagnosticReports" "$STARTED" "$OUT" "${PIDS[@]}"

result="passed"; [ ${#PROBLEMS[@]} -eq 0 ] || result="FAILED"
echo "$NAME: $result"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "| $NAME${CRA_FLAGS:+ ($CRA_FLAGS)} | $result | ${maxstall:-?} ms / ${over50:-?} | ${rss:+$((rss / 1024)) MB} | ${PROBLEMS[*]:-} ${NOTES[*]:+(over budget: ${NOTES[*]})} |" >> "$GITHUB_STEP_SUMMARY"
fi
[ ${#PROBLEMS[@]} -eq 0 ]
