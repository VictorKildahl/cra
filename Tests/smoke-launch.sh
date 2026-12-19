#!/bin/bash
# Launch the built app three times on a throwaway data folder (no pages, a page opened, the page
# restored) and quit it each time like ⌘Q, just after a settings write or resize. Fails if it dies, hangs,
# exits with an error or leaves a crash report: the only check that sees a CHECK inside Chromium.
# A quit that Chromium's own shutdown watchdog ends (over 10 s, exit status 2) starts the three launches
# again from a new data folder, up to three times: on a loaded Mac, Chromium's shutdown waits on background
# work that macOS starved (a profile database's fsync, the policy file watcher, the GPU process exiting).
#   Tests/smoke-launch.sh [path/to/Cra.app]     (default build/Cra.app)
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Cra.app}"
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
TEST_DIR="$(mktemp -d /tmp/cra-smoke.XXXXXX)"
DATA="$TEST_DIR/data"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
mkdir -p "$DATA"
touch "$TEST_DIR/started"
PID=""
cleanup() {
  [ -n "$PID" ] && kill -9 "$PID" 2>/dev/null || true
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

fail() {
  echo "Smoke: FAIL: $*"
  echo "--- last lines of the app's output"
  tail -40 "$TEST_DIR/run-"*.log 2>/dev/null || true
  exit 1
}

# Seeds an off-centre frame on the secondary display when present, or quits like
# ⌘Q: an Apple event to this pid only, never to the installed Cra. JavaScript for Automation, which needs no compile:
# the Swift helper this was took 15 s to compile on CI's fresh runner (8 Dec 2026), longer than a launch.
cat > "$TEST_DIR/helper.js" <<'EOF'
ObjC.import("AppKit");
function run(argv) {
  if (argv[0] === "frame") {
    var screens = $.NSScreen.screens;
    var screen = screens.objectAtIndex(screens.count - 1).visibleFrame;
    var width = Math.min(1000, Math.max(640, screen.size.width - 160));
    var height = Math.min(700, Math.max(420, screen.size.height - 180));
    var x = screen.origin.x + Math.floor((screen.size.width - width) / 3);
    var y = screen.origin.y + Math.floor((screen.size.height - height) / 3);
    return JSON.stringify({windows: [{frame: "{{" + x + ", " + y + "}, {" + width + ", " + height + "}}"}]});
  }
  var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(parseInt(argv[0], 10));
  if (app.isNil() || !app.terminate) { throw new Error("no app took the quit event"); }
  return "";
}
EOF
helper() { osascript -l JavaScript "$TEST_DIR/helper.js" "$@"; }

# A new data folder: past onboarding, no quit warning, and not reading Arc's preferences on this machine.
fresh_data() {
  rm -rf "$DATA"
  mkdir -p "$DATA"
  cat > "$DATA/settings.json" <<'EOF'
{"hasSeenImportPrompt": true, "warnBeforeQuitting": false, "warnBeforeQuittingDefaultMigrated": true, "toolbarDefaultMigrated": true, "showToolbar": false}
EOF
  helper frame > "$DATA/windows.json"
}
cat > "$TEST_DIR/page.html" <<'EOF'
<!doctype html><title>Smoke</title><p>Cra smoke test</p>
EOF

run() {
  local n="$1" what="$2"
  cp "$DATA/windows.json" "$TEST_DIR/expected-$n.json"
  CRA_DATA_DIR="$DATA" CRA_COMMAND_FILE="$TEST_DIR/commands" CRA_TEST_BACKGROUND=1 \
    "$APP/Contents/MacOS/$EXE" > "$TEST_DIR/run-$n.log" 2>&1 &
  PID=$!
  local launched=$SECONDS
  # The command file appears once the app has finished launching.
  for _ in $(seq 120); do
    [ -e "$TEST_DIR/commands" ] && break
    kill -0 "$PID" 2>/dev/null || fail "launch $n ($what): the app exited while starting"
    sleep 0.5
  done
  [ -e "$TEST_DIR/commands" ] || fail "launch $n ($what): not ready after 60 s"
  echo "Smoke: launch $n ready after $((SECONDS - launched)) s"
  [ "$what" = "opens a page" ] && echo "cra://open?url=file://$TEST_DIR/page.html" >> "$TEST_DIR/commands"
  sleep 8
  kill -0 "$PID" 2>/dev/null || fail "launch $n ($what): the app died before quitting"
  echo "cra://debug?windows=1" >> "$TEST_DIR/commands"
  for _ in $(seq 50); do
    grep -q 'Cra windows: MainWindowController' "$TEST_DIR/run-$n.log" && break
    sleep 0.1
  done
  python3 - "$TEST_DIR/expected-$n.json" "$TEST_DIR/run-$n.log" <<'PY' || fail "launch $n ($what): the window moved or resized on launch"
import json, re, sys
expected = json.load(open(sys.argv[1]))["windows"][0]["frame"]
match = re.search(r"Cra windows: MainWindowController .*? frame=(.*?) parent=", open(sys.argv[2]).read())
def numbers(frame):
    return [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", frame)]
assert match, "No browser window"
assert numbers(match[1]) == numbers(expected), (expected, match[1])
PY
  # A settings write just before quitting (#36 crashed on one at quit).
  echo "cra://action/toggleToolbar" >> "$TEST_DIR/commands"
  sleep 0.3
  if [ "$n" = 2 ]; then
    # Both commands run in the same poll, before the 300 ms frame debounce.
    local resized
    resized=$(python3 - "$TEST_DIR/expected-$n.json" <<'PY'
import json, re, sys
value = json.load(open(sys.argv[1]))["windows"][0]["frame"]
x, y, width, height = [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", value)]
print(f"{max(640, width - 87):g}x{max(420, height - 53):g}")
PY
)
    printf '%s\n' "cra://debug?windowSize=$resized" 'cra://debug?quit=1' >> "$TEST_DIR/commands"
  else
    helper "$PID" > /dev/null || fail "launch $n ($what): the app did not take the quit event"
  fi
  for _ in $(seq 60); do
    kill -0 "$PID" 2>/dev/null || break
    sleep 0.5
  done
  kill -0 "$PID" 2>/dev/null && fail "launch $n ($what): still running 30 s after quitting"
  local status=0
  wait "$PID" || status=$?
  PID=""
  rm -f "$TEST_DIR/commands"
  # Chromium's teardown watchdog (shutdown_watchdog_mac.cc): its shutdown ran past 10 s, so it exited with
  # RESULT_CODE_HUNG. Started over below; a quit that hangs every time still fails.
  if [ "$status" = 2 ] && grep -q 'Teardown watchdog expired' "$TEST_DIR/run-$n.log"; then
    echo "Smoke: launch $n ($what): Chromium's shutdown watchdog ended the quit after 10 s ($(uptime | sed 's/.*load/load/'))"
    tail -5 "$TEST_DIR/run-$n.log"
    watchdog="launch $n ($what)"
    return 0
  fi
  [ "$status" = 0 ] || fail "launch $n ($what): exited with status $status"
  if [ "$n" = 2 ]; then
    python3 - "$DATA/windows.json" "$TEST_DIR/expected-$n.json" <<'PY' || fail "the last resize was lost at quit"
import json, re, sys
def frame(path):
    value = json.load(open(path))["windows"][0]["frame"]
    return [float(n) for n in re.findall(r"-?[0-9]+(?:\.[0-9]+)?", value)]
before = frame(sys.argv[2])
width, height = max(640, before[2] - 87), max(420, before[3] - 53)
expected = [before[0], before[1] + before[3] - height, width, height]
assert frame(sys.argv[1]) == expected, (frame(sys.argv[1]), expected)
PY
  fi
  echo "Smoke: launch $n $what and quits cleanly"
}

attempt=1
while :; do
  fresh_data
  watchdog=""
  run 1 "starts with no pages"
  [ -n "$watchdog" ] || run 2 "opens a page"
  [ -n "$watchdog" ] || run 3 "restores the page"
  [ -n "$watchdog" ] || break
  [ "$attempt" -lt 3 ] || fail "$watchdog: Chromium's shutdown watchdog ended the quit in all 3 attempts"
  attempt=$((attempt + 1))
  # A burst of load passes first (up to a minute): while every core is busy, those background threads barely run.
  for _ in $(seq 12); do
    sysctl -n vm.loadavg | tr -d '{}' | awk -v cores="$(sysctl -n hw.ncpu)" '{ exit !($1 < cores) }' && break
    sleep 5
  done
  echo "Smoke: starting over from a new data folder (attempt $attempt of 3)"
done
sleep 3  # ReportCrash writes a moment after the process is gone
CRASHES="$(find "$REPORTS" -maxdepth 1 -name "$EXE*.ips" -newer "$TEST_DIR/started" 2>/dev/null || true)"
[ -z "$CRASHES" ] || fail "crash reports were written:"$'\n'"$CRASHES"
echo "Smoke: passed"
