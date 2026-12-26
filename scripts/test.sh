#!/bin/bash
# Every test that runs without Chromium, a window server session or a profile: what CI runs
# on each pull request. Seconds, and no vendor/engine needed.
#   scripts/test.sh           all of them
#   scripts/test.sh core      only Packages/CraCore (swift test)
# A new harness is one more `suite` line below.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cra-test-sh.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# Most suites wait (on launches, the file coordinator, a clock) more than they compute: 8 at once ran the whole list in
# 67 s on the M2 Max where 4 took 94 s, and 12 no faster than 8 (6 Dec 2026).
JOBS="${CRA_TEST_JOBS:-$(sysctl -n hw.ncpu)}"
[ "$JOBS" -gt 8 ] && [ -z "${CRA_TEST_JOBS:-}" ] && JOBS=8
# Each `suite` line only lists the suite; scripts/suites.py runs them, JOBS at a time, longest first, and the
# on-screen ones (scripts/coverage.py's SERIAL) one at a time beside them.
LIST="$WORK/suites"
: > "$LIST"
suite() {
  local name="$1"; shift
  { printf '%s' "$name"; printf '\x1f%s' "$@"; printf '\n'; } >> "$LIST"
}

suite "CraCore" swift test --package-path Packages/CraCore
suite "Shipped-issue tests" scripts/promises.py
suite "Shipped-issue lock" python3 Tests/test_promises.py
suite "Engine element checks" python3 Tests/test_element_checks.py
suite "Engine patches apply again" python3 Tests/test_apply_patches.py
suite "Engine strings say Cra in every language (#1768)" python3 Tests/test_rebrand_strings.py
suite "Adaptive dark mode engine" python3 Tests/test_adaptive_dark_engine.py
suite "Chromium filter worker and loader" Tests/test-filter-worker.sh
suite "Filter list scriptlets (#845)" node --test Tests/ScriptletTests.js
suite "Procedural element hiding" node --test Tests/ProceduralTests.js
suite "Page recovery and sleep probe" node --test Tests/PageRecoveryTests.js
suite "Engine security check" python3 Tests/test_engine_security.py
suite "Web features map" python3 -I scripts/web-features.py
suite "Settings search index (#1089)" python3 -I scripts/settings-index.py --check
suite "Translations: stale keys, placeholders, shipped list (#240)" python3 -I scripts/l10n.py check
suite "Translation checker (#240)" python3 Tests/test_l10n.py
suite "Web features check" python3 Tests/test_web_features.py
suite "Harness list" python3 Tests/test_harnesses.py
suite "CI workflow" python3 Tests/test_ci_workflow.py
suite "Draft housekeeping" python3 Tests/test_draft_housekeeping.py
suite "Ideas housekeeping" python3 Tests/test_ideas_housekeeping.py
suite "Test runner (scripts/suites.py)" python3 Tests/test_suites.py
suite "Perf harness sample check" python3 Tests/test_perf_harness.py
suite "Virtual display wrapper" python3 Tests/test_virtual_display.py
suite "Exception diagnostics harness name" python3 Tests/test_exception_diagnostics_harness.py
suite "Discord release post" python3 Tests/test_discord_release.py
suite "Discord iPhone release post" python3 Tests/test_discord_release_ios.py
suite "Taking an issue (/take, /drop)" python3 Tests/test_issue_take.py
suite "iPhone UI test result (scripts/ios.sh test)" python3 Tests/test_ios_test_result.py
suite "Notarize dist (#720)" scripts/test-notarize-dist.sh
suite "Load paths (#720)" scripts/test-load-paths.sh
suite "Strip release binaries and dSYMs" scripts/test-strip-release-binaries.sh
suite "Mach-O files (one file call)" scripts/test-macho-files.sh
suite "Install app (CRA_INSTALL_DIR)" scripts/test-install-app.sh
suite "Linked SDK (#876)" scripts/test-sdk-version.sh
suite "Release entitlements (passkeys, sync)" scripts/test-entitlements.sh
suite "SwiftPM bin folder, asked once" scripts/test-swift-bin-path.sh
suite "Dev app (dev.sh on the engine)" scripts/test-dev-app.sh
suite "Back-deployed Date operators (crash-date-compare-27-2-beta)" scripts/test-weak-imports.sh
suite "Scenario files" scripts/test-scenario-files.sh
suite "Scenario helpers, built once" scripts/test-scenario-helper.sh
suite "Scenario runs stop when the Mac starts no Cra" scripts/test-scenario-wedge.sh
suite "Scenario lines" scripts/test-scenario-line.sh
suite "Scenario until-log (Discussion #1641)" scripts/test-until-log.sh
suite "Scenario stalls" scripts/test-scenario-stalls.sh
if [ "${1:-}" != core ]; then
  suite "Browser manager" Tests/test-browser-manager.sh
  suite "Filter group disclosure" scripts/test-filter-group-card.sh
  suite "Settings switches" scripts/test-settings-switches.sh
  suite "Ask on Page DOM" scripts/test-ask-on-page-content.sh
  suite "Ask on Page quote scripts" scripts/test-ask-on-page-quotes.sh
  suite "Ask on Page service" scripts/test-ask-on-page-service.sh
  suite "Ask on Page lifecycle" scripts/test-ask-on-page-lifecycle.sh
  suite "Live Calendar lifecycle" scripts/test-live-calendar-lifecycle.sh
  suite "iOS popup ownership" scripts/test-mobile-popup.sh
  suite "iPhone SDK check" scripts/test-ios-sdk-check.sh
  suite "CraCore for iPhone" scripts/test-cracore-ios.sh
  suite "CraCore for iPhone check" scripts/test-cracore-ios-check.sh
  suite "TestFlight upload" scripts/test-ios-testflight.sh
  suite "Floating sidebar" scripts/test-floating-sidebar.sh
  suite "Overlays drawn in the browser window (#1927)" scripts/test-in-window-panel.sh
  suite "Space pages mask" scripts/test-pager-mask.sh
  suite "Space pager window" scripts/test-space-pager.sh
  suite "Sidebar button repeated presses (crash-sidebar-button-press-loop)" scripts/test-repeat-press.sh
  suite "Sidebar row layers and jump pill" scripts/test-sidebar-row-layers.sh
  suite "Global shortcut next to Chrome's (crash-global-hotkey-chrome-listener)" scripts/test-global-hotkey.sh
  suite "Extension popup candidate" scripts/test-extension-popup-candidate.sh
  suite "Extension popup window" scripts/test-extension-popup-window.sh
  suite "Peek dismiss panel" scripts/test-peek-dim-panel.sh
  suite "Shiny toast" scripts/test-shiny-toast.sh
  suite "Docked window accessibility" scripts/test-docked-window-accessibility.sh
  suite "Page host strip (crash-page-host-layout-loop)" scripts/test-page-host-windows.sh
  suite "Exception diagnostics" scripts/test-exception-diagnostics.sh
  suite "Window content grabber" scripts/test-window-content-grabber.sh
  suite "5-Second Previews copy" scripts/test-link-summary-share.sh
  suite "5-Second Previews card" scripts/test-link-summary-panel.sh
  suite "5-Second Previews lifecycle" scripts/test-link-summary-service.sh
  suite "5-Second Previews eligibility hooks" scripts/test-link-summary-hooks.sh
  suite "5-Second Previews image transport" scripts/test-link-summary-image.sh
  suite "Capture overlay" scripts/test-capture-overlay.sh
  suite "Dialogs" scripts/test-dialogs.sh
  suite "Certificate sheet (crash-certificate-sheet-unreadable)" scripts/test-certificate-window.sh
  suite "Sidebar creation menu" scripts/test-sidebar-creation-menu.sh
  suite "Back and Forward history menu" scripts/test-back-forward-menu.sh
  suite "Easel canvas" scripts/test-easel-canvas.sh
  suite "Extension state" scripts/test-extension-state.sh
  suite "Extension store migration" scripts/test-extension-store-migration.sh
  suite "Native messaging hosts" scripts/test-native-messaging-hosts.sh
  suite "SafeStorage migration" scripts/test-safe-storage.sh
  suite "Store and importers" scripts/test-store.sh
  suite "Site icons" scripts/test-site-icons.sh
  suite "Tidy Downloads lifecycle" scripts/test-tidy-downloads.sh
  suite "Tidy Tabs model" scripts/test-tidy-tabs-model.sh
  suite "Tidy Tabs lifecycle" scripts/test-tidy-tabs.sh
  suite "DNS provider menu" scripts/test-dns-provider-menu.sh
  suite "Policies" scripts/test-policies.sh
  suite "CloudKit sync mirror (#1670)" scripts/test-cloud-sync.sh
  suite "Import skipped list" scripts/test-skipped-list.sh
  suite "Import lists" scripts/test-import-list.sh
  suite "Content blocker" scripts/test-content-blocker.sh
  suite "Safe Browsing launch update (#1444)" scripts/test-safe-browsing-update.sh
  suite "WebKit stores" scripts/test-webkit-stores.sh
  suite "WebKit content blocking" scripts/test-webkit-content-blocking.sh
  suite "WebKit media presentations" scripts/test-webkit-media.sh
  suite "Update channels" scripts/test-update-channels.sh
  suite "Appcast deltas" scripts/test-appcast-deltas.sh
  suite "Sparkle fetch lock" scripts/test-fetch-sparkle.sh
  suite "Feed counts kept on promote" scripts/test-feed-counts.sh
  suite "Command bar glyph" scripts/test-command-bar-glyph.sh
  suite "Command bar index" scripts/test-command-bar-index.sh
  suite "Command bar address selection" scripts/test-field-editor-selection.sh
  suite "Command bar typing undo" scripts/test-field-typing-undo.sh
  suite "No AutoFill panel over fields" scripts/test-autofill-heuristics.sh
  suite "Folder glyph" scripts/test-folder-glyph.sh
  suite "Arc glass" scripts/test-arc-glass.sh
  suite "Tidy title layout" scripts/test-tidy-title-layout.sh
  suite "Responsive tab titles" scripts/test-responsive-titles.sh
  suite "Tidy title requests" scripts/test-tidy-titles.sh
  suite "Tidy title model" scripts/test-tidy-titles-model.sh
  suite "Tidy group names" scripts/test-tidy-group-names.sh
  suite "Notify Me" scripts/test-page-watch.sh
  suite "Idle timers and prefs" scripts/test-idle-timers-prefs.sh
  suite "Emoji label" scripts/test-emoji-label.sh
  suite "Sidebar names on whole pixels (#2374)" scripts/test-sidebar-label.sh
  suite "Resize handle cursor (#994)" scripts/test-resize-handle-cursor.sh
  suite "Sidebar blur layer (#2459)" scripts/test-behind-window-capture.sh
  suite "Theme noise" scripts/test-theme-noise.sh
  suite "Drawn window shadow" scripts/test-drawn-window-shadow.sh
  suite "Chromium window corners" scripts/test-chromium-window-corners.sh
  suite "Tooltip cover (#770)" scripts/test-tooltip-cover.sh
  suite "Picture in Picture corners" scripts/test-pip-corners.sh
  suite "Picture in Picture overlay" scripts/test-pip-overlay.sh
  suite "Music notes pixels" scripts/test-music-notes.sh
  suite "Live folder plugins" scripts/test-live-folder-plugins.sh
  suite "Key bindings" scripts/test-key-bindings.sh
  suite "Perf recorder" scripts/test-perf.sh
  suite "MCP transport" scripts/test-mcp-transport.sh
  suite "MCP input cleanup" scripts/test-mcp-input.sh
  suite "MCP transfers" scripts/test-mcp-transfers.sh
  suite "MCP peer" scripts/test-mcp-peer.sh
  suite "MCP bridge in an agent's sandbox (crash-mcp-bridge-sandboxed-launch)" scripts/test-mcp-bridge-launch.sh
  suite "MCP agent row" scripts/test-mcp-agent-row.sh
  suite "MCP agent installer" scripts/test-mcp-agent-installer.sh
  suite "MCP REPL host" scripts/test-mcp-repl-host.sh
  suite "MCP handoff service" scripts/test-mcp-handoff.sh
  suite "Agent cursor leaves with its tab (#2213)" scripts/test-agent-cursor.sh
  suite "Release download" python3 Tests/test_release_download.py
  suite "Sponsors" python3 Tests/test_sponsors.py
  suite "CI retry of jobs no runner took" python3 Tests/test_ci_unstarted_jobs.py
  suite "Harness compile cache" scripts/test-harness-cache.sh
  suite "Harness incremental builds" scripts/test-harness-incremental.sh
  suite "App icon cache" scripts/test-app-icon-cache.sh
  suite "Composed app icons (#1399)" scripts/test-layered-app-icons.sh
  suite "Composed app icon cache (#1399)" scripts/test-layered-app-icon-cache.sh
  suite "Dock tile plug-in (#1399)" scripts/test-dock-tile-plugin.sh
  suite "Slim app module (debug builds)" scripts/test-slim-app-module.sh
  suite "Lint rules" python3 Tests/test_lint.py
  suite "Lint" scripts/lint.py
fi

# Without `core`, CraCore's library for the harnesses builds once, as the first suite (scripts/harness-cracore.sh).
python3 -I scripts/suites.py "$LIST" "$JOBS" $([ "${1:-}" != core ] && echo --library)
