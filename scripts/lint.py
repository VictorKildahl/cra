#!/usr/bin/env python3 -I
"""Cra's own lint: the bug classes that kept shipping, as rules over Sources/Cra and CraCore (and one over the iPhone widget).

Existing code is grandfathered in Tests/lint-baseline.txt (rule, file, count); a file that
gains a finding fails, one that loses one is reported so the baseline can come down
(scripts/lint.py --update-baseline). Rules:

  layer-colour-outside-transaction
      A colour or opacity set on a CALayer Cra made itself (not a view's backing layer)
      outside CATransaction.begin()/commit() with actions disabled animates for 0.25 s:
      a flash on every theme or window-activation change. Inits are exempt (not on screen), and
      so is a layer whose `actions` map the property to NSNull().
  timer-outside-scheduler
      Timer.scheduledTimer in App/ or Services/: decisions taken from time run on the
      injectable clock (Scheduler), or no test can reach them. UI animation timers are exempt.
  wall-clock-in-decision
      Date() in a file whose decisions run on the clock (store, tab sleep, live folders).
  wait-until-exit
      Process.waitUntilExit() in the app or CraCore: it looks for the child's end on a run-loop timer and returned about
      70 ms after it, every call, which a live folder's plugin paid on each refresh (7 Dec 2026). Use CraCore's
      ProcessExit, made before run(), which returns as the child ends.
  noescape-block-in-c-type
      A @convention(c) function type (a method called through unsafeBitCast) whose @convention(block) parameter isn't
      @escaping. Objective-C keeps such handlers past the call, and a non-escaping block it kept traps: "closure argument
      passed as @noescape to Objective-C has escaped" (WebKitBrowser's script without a click, 7 Dec 2026).
  raw-observation-tracking
      withObservationTracking reached directly. The closure must read properties of an
      @Observable class; a struct copied out before it (or a plain class) is never tracked and
      the view silently stops updating. New sites go through CraCore's observeChanges(of:apply:),
      where that is reviewed once.
  importer-without-fixture
      An importer (enum …Importer) without a checked-in profile under Tests/Fixtures/<Name>:
      parsers are tested against files in the source browser's format, not dictionaries.
  app-icon-without-png
      An AppIconManager preset without resources/app-icons/<id>.png (scripts/make-app-icons.swift
      writes them): the picker would show an empty tile and the Dock would keep the old icon.
  browser-logo-without-png
      A browser in the import list (Services/Import/BrowserSources.swift) without resources/browsers/<id>.png.
      A browser that isn't on this Mac shows that logo, dimmed, or else a globe: Phi and Crest did (7 Dec 2026).
      Safari is always on the Mac, and the bookmarks file shows the HTML file icon.
  app-icon-size
      A resources/app-icons PNG that isn't 512×512 px. The generator once followed the display's
      scale and wrote 256 px icons on a 1x screen, which the Dock would draw blurry.
  core-platform-import
      Packages/CraCore importing AppKit, Cocoa, SwiftUI, UIKit or CraEngine. The core is models and
      decisions that build and test without a window or Chromium (#51); what needs one stays in
      the app, with the pure part in CraCore (Shortcut over KeyChord, FaviconCache over FaviconKey).
  legacy-notifications-in-app
      NSUserNotificationCenter or NSUserNotification anywhere in Sources/Cra. macOS keeps an app on one kind of
      notification client and remembers it: once 0.1.65-0.1.67 had used UNUserNotificationCenter, it refused every
      NSUserNotificationCenter banner from Cra for good ("You can't mix modern clients with legacy clients", GitHub
      #1310). Notify Me and Chromium's page banners (CraModernNotifications) both go through UNUserNotificationCenter;
      Cra's own notices through SystemPageWatchNotificationCenter.
  page-capture-one-at-a-time
      Page.captureScreenshot sent straight to a page (sendDevToolsMethod) anywhere but Services/PageCapture.swift.
      Chromium takes a clipped or full-page capture by emulating a size on the live page, and a capture started inside
      another kept that size as the page's own and put it back last: MCP's full-page page_screenshot with the tab's
      thumbnail inside it left the page small in its corner (GitHub #1180). Use browser.captureScreenshot(params:),
      which waits for the page's earlier captures.
  perf-no-network
      Networking (URLSession, CFNetwork, Network.framework, sockets) under either Perf folder: the
      performance recorder never sends anything anywhere (#91); the export is the user's to share.
  sidebar-responsive-scrolling
      A plain NSScrollView() under UI/Sidebar. AppKit's responsive scrolling takes a gesture's
      events off the window's scroll monitor once it starts over such a view, so a space or
      Library swipe begun there never arrives, or loses its end and stays between two pages (the
      Library's Downloads list, 9 Nov 2026). Use SidebarListScrollView, which opts out.
  widget-voice-intent
      The iPhone widget's mic opened `cra://voice`, which iOS hands over with no source app, so
      since #1242 it only opened the search sheet. It runs the app's Voice Search intent instead:
      the widget declares VoiceSearchIntent again, with openAppWhenRun as the app's has, and
      links nowhere with `cra://voice`.
  widget-without-cracore
      The iPhone widget extension (iOS/CraWidgets) importing or linking CraCore. #1949 linked it for one enum and made
      the extension 20 MB of CraCore, and a widget extension has a small memory budget (about 30 MB). The widget target
      compiles the CraCore files it needs (Foundation only) itself. Found while looking into #2063's grey placeholders,
      whose cause was the mark's picture (MobileWidgetLookTests.theWidgetsPicturesFitTheRoundWidget).
  swiftpm-bin-guess
      A shell script spelling SwiftPM's bin folder (<scratch>/<arch>-apple-macosx/<config>) instead of
      asking `swift build … --show-bin-path`. With --arch, as build.sh builds, Xcode 27's SwiftPM puts
      products in <scratch>/out/Products/<Config>, and a checkout that built before keeps its old
      <arch>-apple-macosx folder: build.sh packaged an 11-day-old Cra from it (6 Dec 2026, after #1264).
  local-type-in-long-function
      A type declared inside a function body (struct, class, enum, actor, protocol, typealias) more than
      LONG_FUNCTION lines long. The compiler can't skip such a body when it emits the module, which every
      build does, even for one changed line: a typealias in AppDelegate.handleInternalURL (4,238 lines)
      cost each build about 4 s (6 Dec 2026). Declare the type outside the function, or spell its name out.
  observable-long-body
      An @Observable class whose body is more than OBSERVABLE_BODY lines. The macro's expansion reads the whole body,
      and every compile job of a file that looks up one of the class's members expands it again: SidebarStore's
      4,000-line body cost each such job about 10 G instructions, a second (6 Dec 2026). Keep stored properties and
      initializers in the body and move methods and computed properties into an extension in the same file, which
      sees its private members just the same.
  debug-url-part-not-called
      An AppDelegate+DebugURL<n>.swift part that AppDelegate.handleInternalURL's cra://debug case doesn't call, or
      calls out of order. The case was split into parts so that an edit compiles one of them, not 4,000 lines; a part
      it forgets would compile, and its commands would never run.
  behind-window-blur
      A blur of what is behind the window (`blendingMode = .behindWindow`, ShellView.makeBehindWindowCapture()). In a
      panel that is the browser window; in a view drawn in the browser window it is the desktop, and the view takes the
      wallpaper's colour: the command bar (#2286) and the floating sidebar (#2276) did once they moved into the window
      (#1927). Take the mode from CraCore's OverlayGround.material(drawnInWindow:), which knows both.
  perf-boundary
      The performance recorder stays removable (#91, docs/performance.md): outside its two folders
      only the files in PERF_CALLERS reach it, and inside Sources/Cra/Perf only PerfEngine.swift sees
      Chromium (CraEngine), so the facade and recorder compile in the test harnesses.
  design-circular-corner
      A rounded shape drawn with circular corners: NSBezierPath(roundedRect:) or CGPath(roundedRect:), or a layer given a
      cornerRadius (not a circle or capsule, `… / 2`) with no cornerCurve in its file. SwiftUI's RoundedRectangle,
      Path(roundedRect:) and .rect(cornerRadius:) are continuous by default (SDK 27), as Arc's and macOS' corners are,
      so a circular one beside them reads as a different shape (docs/design-system.md).
  design-raw-radius / design-raw-duration / design-raw-font-size / design-raw-ink
      A corner radius, animation duration, font size or ink alpha written as a number in a view under Sources/Cra/UI.
      The same role then drifts between screens (hover fills at 0.07, 0.08, 0.09, 0.1 and 0.11 in Dec 2026). Take it
      from CraCore's Design tokens, or from the surface's own measured enum in CraCore (…Tones, …Metrics), where the
      Arc measurement is written down once. Miniature drawings under UI/Settings/Pictures are drawn to scale and
      exempt. Existing code is in the baseline, which only comes down.
  reduce-motion-direct-read
      macOS' Reduce motion read straight from NSWorkspace or SwiftUI's accessibilityReduceMotion instead of
      ReduceMotion.isOn. Those miss cra://debug?reduceMotion and CRA_TEST_REDUCE, so no scenario can see what the view
      does with the switch on or off (GitHub's virtual Mac has it on).
  wait-before-readout
      A scenario's fixed `wait` right before one of READOUTS and its expect-log. It is too short on a busy Mac, which
      reads the state before it settled, and too long on any other: 223 minutes of waits in a full run, 22 Dec 2026. Write
      `until-log <readout> <regex>` (Discussion #1641). Where the passing time is the test (nothing may change, a tab
      sleeps), or the line would match before the step too, keep the wait and say why in a comment on it.
  lazy-view-is-hidden
      Setting `isHidden` on a `lazy var` view or layer to `true` or a boolean expression (`soundButton.isHidden = !sound`).
      Touching the property forces Swift to run the lazy initializer and build the view just to hide it (#2409). Store an
      optional view (`soundButton?.isHidden = true`), or only touch the lazy view when showing it (`isHidden = false`).
  mouse-moved-monitor
      `NSEvent.addLocalMonitorForEvents` or `addGlobalMonitorForEvents` with `.mouseMoved` in its matching mask.
      macOS delivers pointer moves at 120 to 240 Hz while the cursor moves, so every new monitor must be reviewed for
      visibility gating and throttling (#2550). Existing sites are baselined in Tests/lint-baseline.txt.
  cdp-page-enable
      `"Page.enable"` or `"Page.addScriptToEvaluateOnNewDocument"` in Sources/Cra or engine/chromium/cra. Enabling the
      Page domain attaches a DevTools session to the page or out-of-process iframe and keeps its bookkeeping alive across
      navigations. Existing sites are baselined in Tests/lint-baseline.txt.
"""
import collections
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = os.path.join(ROOT, "Sources", "Cra")
CORE = os.path.join(ROOT, "Packages", "CraCore", "Sources")
BASELINE = os.path.join(ROOT, "Tests", "lint-baseline.txt")

LAYER_SET = re.compile(r"\b(?!layer\b)(\w*[Ll]ayer)\.(backgroundColor|borderColor|colors|opacity|shadowColor|fillColor|strokeColor)\s*=")
FUNC_START = re.compile(r"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|internal|public|override|static|final|class|nonisolated|convenience|required|@objc)\s+)*(func\s|init[(?!])")
CORE_IMPORT = re.compile(r"^\s*(?:@\w+\s+)*import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?(AppKit|Cocoa|SwiftUI|UIKit|CraEngine)\b")
PERF_DIRS = ("Perf/",)
PERF_CORE = os.path.join("Packages", "CraCore", "Sources", "CraCore", "Perf") + os.sep
PERF_CALLERS = {"App/main.swift", "App/AppDelegate.swift", *(f"App/AppDelegate+DebugURL{n}.swift" for n in range(1, 7)),
                "Services/BrowserManager.swift", "Services/Persistence.swift",
                "Services/HitchMonitor.swift", "Services/Diagnostics.swift", "Services/ExtensionActions.swift",
                "UI/Settings/SettingsWindowController.swift"}
PERF_NAME = re.compile(r"\b(?:Perf(?:[A-Z]\w*)?|PerformancePane)\b")
LEGACY_NOTIFICATIONS = re.compile(r"\bNSUserNotification\w*\b")
NETWORK = re.compile(r"\bURLSession\b|\bCFNetwork\b|\bNWConnection\b|\bNWPathMonitor\b|^\s*import\s+Network\b|\bCFSocket\w*|\bCFStream\w*|\bsocket\(")
CLOCK_FILES = {"Services/SidebarStore.swift", "Services/BrowserManager.swift", "Services/LiveFolderManager.swift",
               "Services/SidebarIntegrity.swift", "App/AppComposition.swift"}


LONG_FUNCTION = 200
OBSERVABLE_BODY = 300
OBSERVABLE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*@Observable\b")
OBSERVABLE_TYPE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|public|final)\s+)*(?:class|struct)\s+\w")
LOCAL_FUNC = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|internal|public|override|static|final|class|"
                        r"nonisolated|convenience|required|mutating)\s+)*(?:func\s|init[(?!<]|deinit\b)")
LOCAL_TYPE = re.compile(r"^\s*(?:(?:private|fileprivate|final|indirect)\s+)*(?:struct|class|enum|actor|typealias|protocol)\s+\w")


DESIGN_EXEMPT = ("UI/Settings/Pictures/",)
_NUM = r"-?\d+(?:\.\d+)?\b(?!\s*[*/+-]\s*[A-Za-z_(])"
DESIGN_RAW = {
    "design-raw-radius": re.compile(r"(?:\bcornerRadius:\s*|\.cornerRadius\s*=\s*|\.cornerRadius\(\s*|\b[xy]Radius:\s*)(?!0+(?:\.0+)?(?![\d.]))" + _NUM),
    "design-raw-duration": re.compile(r"(?:\(duration:\s*|withDuration:\s*|\.duration\s*=\s*|\banimationDuration\s*=\s*)(?!0+(?:\.0+)?(?![\d.]))" + _NUM),
    "design-raw-font-size": re.compile(r"(?:\.system\(size:\s*|[sS]ystemFont\(ofSize:\s*|monospaced(?:Digit)?SystemFont\(ofSize:\s*|\.custom\([^,]+,\s*size:\s*)" + _NUM),
    "design-raw-ink": re.compile(r"(?:\.(?:primary|secondary|white|black|gray|accentColor|labelColor|textColor)\.opacity\(\s*" + _NUM
                                 + r"|withAlphaComponent\(\s*" + _NUM + r"|\b(?:NS)?Color\(white:\s*" + _NUM + r",\s*(?:alpha|opacity):\s*" + _NUM + r")"),
}
CIRCULAR_SHAPE = re.compile(r"\bNSBezierPath\(roundedRect:|\bCGPath\(roundedRect:|\bCGMutablePath\(\)\.addRoundedRect|\.addRoundedRect\(in:")
REDUCE_MOTION_DIRECT = re.compile(r"accessibilityDisplayShouldReduceMotion|\\\.accessibilityReduceMotion\b")
LAYER_RADIUS = re.compile(r"\b(\w+(?:\.layer)?\??)\.cornerRadius\s*=\s*([^\n;]+)")


def design_findings(rel, line, text=""):
    """The design rules that a code line of Sources/Cra/<rel> breaks (scripts/lint.py's header has them). `text` is the
    whole file, where a layer's cornerCurve may be set apart from its radius."""
    if not rel.startswith("UI/") or rel.startswith(DESIGN_EXEMPT):
        return []
    rules = [rule for rule, pattern in DESIGN_RAW.items() if pattern.search(line)]
    if rel != "UI/ReduceMotion.swift" and REDUCE_MOTION_DIRECT.search(line):
        rules.append("reduce-motion-direct-read")
    if CIRCULAR_SHAPE.search(line):
        rules.append("design-circular-corner")
    for receiver, value in LAYER_RADIUS.findall(line):
        value = value.strip()
        round_end = re.search(r"/\s*2(?:\.0)?\s*$", value) or re.fullmatch(r"0(?:\.0)?", value) or ": 0" in value
        if not round_end and f"{receiver}.cornerCurve" not in text and ".cornerCurve" not in line:
            rules.append("design-circular-corner")
    return rules


def brace_delta(line, state):
    """{ minus } outside string literals and // comments; state["multi"] carries an open \"\"\" string across lines."""
    n, i = 0, 0
    while i < len(line):
        if state["multi"]:
            j = line.find('"""', i)
            if j < 0:
                return n
            state["multi"], i = False, j + 3
            continue
        if line.startswith('"""', i):
            state["multi"], i = True, i + 3
            continue
        c = line[i]
        if c == '"':
            j = i + 1
            while j < len(line) and line[j] != '"':
                j += 2 if line[j] == "\\" else 1
            i = j + 1
            continue
        if line.startswith("//", i):
            return n
        n += (c == "{") - (c == "}")
        i += 1
    return n


def long_functions_with_local_types(lines, limit=LONG_FUNCTION):
    """(first line, length) of each function body longer than `limit` lines that declares a type inside it."""
    out = []
    for i, line in enumerate(lines):
        if not LOCAL_FUNC.match(line):
            continue
        state, depth, opened, has_type, j = {"multi": False}, 0, False, False, i
        while j < len(lines):
            if j > i and depth >= 1 and LOCAL_TYPE.match(lines[j]):
                has_type = True
            depth += brace_delta(lines[j], state)
            opened = opened or depth > 0
            if (opened and depth <= 0) or (not opened and j > i + 5):  # the end, or a requirement with no body
                break
            j += 1
        if opened and has_type and j - i + 1 > limit:
            out.append((i + 1, j - i + 1))
    return out


def observable_long_bodies(lines, limit=OBSERVABLE_BODY):
    """(line of the type, body length) of each @Observable class or struct whose body is longer than `limit` lines."""
    out = []
    for i, line in enumerate(lines):
        if not OBSERVABLE.match(code(line)):
            continue
        j = i
        while j < len(lines) and j < i + 3 and not OBSERVABLE_TYPE.match(code(lines[j])):
            j += 1
        if j >= len(lines) or not OBSERVABLE_TYPE.match(code(lines[j])):
            continue
        state, depth, opened, k = {"multi": False}, 0, False, j
        while k < len(lines):
            depth += brace_delta(lines[k], state)
            opened = opened or depth > 0
            if opened and depth <= 0:
                break
            k += 1
        if k - j - 1 > limit:
            out.append((j + 1, k - j - 1))
    return out


def debug_url_parts_not_called(parts, app):
    """The debugURL<n> functions of `parts` ({file name: text}) that `app` (AppDelegate.swift) doesn't call, in order."""
    declared = sorted((int(n), name) for text in parts.values() for name, n in re.findall(r"\bfunc (debugURL(\d+))\(", text))
    chain = re.search(r"if (debugURL\d+\(u, dict\)(?: \|\| debugURL\d+\(u, dict\))*) \{ return \}", app)
    called = re.findall(r"(debugURL\d+)\(", chain.group(1)) if chain else []
    want = [name for _, name in declared]
    return [] if called == want else [name for name in want if name not in called] or want


# cra://debug commands that only read, so until-log can send them again (checked in AppDelegate+DebugURL*.swift).
READOUTS = {"browserWindows", "commandBarRows", "currentSpace", "libraryShown", "littleFocus", "littleOrder", "peeks",
            "peekShown", "selectedTab", "sidebarShown", "themeShown", "todayOrder", "windowState"}
READOUT_LINE = re.compile(r"cra://debug\?(\w+)=[^&\s]*(?:&(?:icons|section|settled)=[^&\s]*)*(?:\s+#\s.*)?$")


def waits_before_readouts(lines):
    """Line numbers of the scenario's bare waits that a readout and its expect-log follow."""
    steps = [(i, line.strip()) for i, line in enumerate(lines, 1) if line.strip() and not line.lstrip().startswith("#")]
    found = []
    for (i, wait), (_, ask), (_, expect) in zip(steps, steps[1:], steps[2:]):
        readout = READOUT_LINE.match(ask)
        if re.fullmatch(r"wait\s+[\d.]+", wait) and readout and readout.group(1) in READOUTS and expect.startswith("expect-log "):
            found.append(i)
    return found


def waits_until_exit(line):
    """Process.waitUntilExit() called on this line, outside a comment (wait-until-exit)."""
    return ".waitUntilExit()" in code(line)


NOESCAPE_BLOCK = re.compile(r"@convention\(c\).*?(?<!@escaping )@convention\(block\)")


def noescape_block_in_c_type(line):
    """A @convention(c) type on this line with a block parameter that isn't @escaping (noescape-block-in-c-type)."""
    return bool(NOESCAPE_BLOCK.search(code(line)))


TYPE_DECL = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:private|fileprivate|internal|public|open|final|indirect|nonisolated)\s+)*"
    r"(class|struct|actor|extension)\s+(?!func\b|var\b|let\b|subscript\b)(\w+)\b"
)
LAZY_VAR = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:private|fileprivate|internal|public|override|final|nonisolated)\s+)*"
    r"lazy\s+(?:(?:private|fileprivate|internal|public|override|final|nonisolated)\s+)*"
    r"var\s+(\w+)\b"
)


def lazy_view_is_hidden(lines):
    """Line numbers where a type sets `isHidden` on one of its `lazy var` properties to anything other than `false`."""
    lazy_by_type = collections.defaultdict(set)
    init_lines = set()
    state, depth, stack, pending = {"multi": False}, 0, [], None
    lazy_init_depth = None
    for i, raw in enumerate(lines, 1):
        line = code(raw)
        if lazy_init_depth is not None:
            init_lines.add(i)
        else:
            m = TYPE_DECL.match(line)
            if m:
                pending = (m.group(1), m.group(2), depth, i)
            elif stack and depth == stack[-1][2] and stack[-1][0] != "extension":
                lm = LAZY_VAR.match(line)
                if lm:
                    lazy_by_type[stack[-1][1]].add(lm.group(1))
                    init_lines.add(i)
                    if brace_delta(raw, dict(state)) > 0:
                        lazy_init_depth = depth
        depth += brace_delta(raw, state)
        if pending:
            if depth > pending[2]:
                stack.append((pending[0], pending[1], pending[2] + 1))
                pending = None
            elif i - pending[3] > 5:
                pending = None
        if lazy_init_depth is not None and depth <= lazy_init_depth:
            lazy_init_depth = None
        while stack and depth < stack[-1][2]:
            stack.pop()
    if not lazy_by_type:
        return []
    out = []
    state, depth, stack, pending = {"multi": False}, 0, [], None
    for i, raw in enumerate(lines, 1):
        line = code(raw)
        m = TYPE_DECL.match(line)
        if m:
            pending = (m.group(1), m.group(2), depth, i)
        if i not in init_lines and stack:
            names = lazy_by_type.get(stack[-1][1])
            if names:
                for name in sorted(names):
                    for m_hit in re.finditer(rf"(?<![.\w])(?:self\.)?{re.escape(name)}\.isHidden\s*=\s*([^;}}\n]+)", line):
                        if m_hit.group(1).strip() != "false":
                            out.append(i)
        depth += brace_delta(raw, state)
        if pending:
            if depth > pending[2]:
                stack.append((pending[0], pending[1], pending[2] + 1))
                pending = None
            elif i - pending[3] > 5:
                pending = None
        while stack and depth < stack[-1][2]:
            stack.pop()
    return out


MONITOR_CALL = re.compile(r"\badd(?:Local|Global)MonitorForEvents\s*\(")
MASK_BIND = re.compile(r"^\s*(?:let|var)\s+(\w+)\b[^=]*=(?!=)(.*)")
MASK_MUTATE = re.compile(r"\b(\w+)\.(?:insert|formUnion)\s*\((.*)")


def _balanced_expr(lines, start_idx, first_part):
    parts = [first_part]
    bal = first_part.count("(") + first_part.count("[") - first_part.count(")") - first_part.count("]")
    j = start_idx + 1
    while bal > 0 and j < len(lines) and j < start_idx + 12:
        c = code(lines[j])
        parts.append(c)
        bal += c.count("(") + c.count("[") - c.count(")") - c.count("]")
        j += 1
    return " ".join(parts)


def _matching_arg(lines, start_idx, after_open):
    text = _balanced_expr(lines, start_idx, "(" + after_open)[1:]
    m = re.search(r"\bmatching\s*:\s*", text)
    if not m:
        return ""
    s = text[m.end():]
    depth = 0
    for idx, ch in enumerate(s):
        if ch in "([":
            depth += 1
        elif ch in ")]":
            if depth == 0:
                return s[:idx]
            depth -= 1
        elif ch == "," and depth == 0:
            return s[:idx]
    return s


def mouse_moved_monitors(lines):
    """Line numbers of addLocalMonitorForEvents or addGlobalMonitorForEvents calls whose mask includes .mouseMoved."""
    out = []
    state = {"multi": False}
    scopes = [{}]

    def has_moved(expr):
        if re.search(r"\.mouseMoved\b", expr):
            return True
        seen = set()
        for scope in reversed(scopes):
            for name, val in scope.items():
                if name in seen:
                    continue
                seen.add(name)
                if val and re.search(rf"\b{re.escape(name)}\b", expr):
                    return True
        return False

    for idx, raw in enumerate(lines):
        line = code(raw)
        bm = MASK_BIND.match(line)
        if bm:
            scopes[-1][bm.group(1)] = has_moved(_balanced_expr(lines, idx, bm.group(2)))
        for mm in MASK_MUTATE.finditer(line):
            if has_moved(_balanced_expr(lines, idx, mm.group(2))):
                scopes[-1][mm.group(1)] = True
        for cm in MONITOR_CALL.finditer(line):
            if has_moved(_matching_arg(lines, idx, line[cm.end():])):
                out.append(idx + 1)
        delta = brace_delta(raw, state)
        if delta > 0:
            scopes.extend({} for _ in range(delta))
        elif delta < 0:
            for _ in range(min(-delta, len(scopes) - 1)):
                scopes.pop()
    return out


CDP_PAGE_ENABLE = re.compile(r'"Page\.(?:enable|addScriptToEvaluateOnNewDocument)"')


def cdp_page_enable(line):
    """A Page.enable or Page.addScriptToEvaluateOnNewDocument literal on this line (cdp-page-enable)."""
    return bool(CDP_PAGE_ENABLE.search(code(line)))


WIDGET_IMPORTS_CORE = re.compile(r"^\s*(@\w+\s+)*import\s+CraCore\b")
WIDGET_TARGET = re.compile(r"/\* CraWidgets \*/ = \{\s*isa = PBXNativeTarget;.*?\n\t\t\};", re.S)


def widget_cracore_links(sources, pbxproj):
    """(file, line) of each place the widget extension takes in CraCore (widget-without-cracore): an import in one of
    its `sources` ({path: text}) or CraCore among the CraWidgets target's package products in `pbxproj`."""
    out = []
    for rel, text in sources.items():
        for i, line in enumerate(text.splitlines(), 1):
            if WIDGET_IMPORTS_CORE.match(code(line)):
                out.append((rel, i))
    target = WIDGET_TARGET.search(pbxproj)
    if target:
        deps = re.search(r"packageProductDependencies = \((.*?)\);", target.group(0), re.S)
        if deps and "CraCore" in deps.group(1):
            out.append((os.path.join("iOS", "Cra.xcodeproj", "project.pbxproj"), pbxproj[:target.start()].count("\n") + 1))
    return out


def widget_sources():
    folder = os.path.join(ROOT, "iOS", "CraWidgets")
    out = {}
    for dirpath, _, names in os.walk(folder):
        for n in sorted(names):
            if n.endswith(".swift"):
                full = os.path.join(dirpath, n)
                with open(full, encoding="utf-8") as f:
                    out[os.path.relpath(full, ROOT)] = f.read()
    return out


def swift_files():
    for dirpath, _, names in os.walk(SOURCES):
        for n in sorted(names):
            if n.endswith(".swift"):
                full = os.path.join(dirpath, n)
                yield os.path.relpath(full, SOURCES), full


def code(line):
    """The line without a trailing // comment (good enough: no rule matches inside strings)."""
    return line.split("//", 1)[0]


BEHIND_WINDOW = re.compile(r"\bblendingMode\s*=\s*\.behindWindow\b|(?<!func )\bmakeBehindWindowCapture\(\)")


def findings():
    out = collections.Counter()
    where = collections.defaultdict(list)

    def hit(rule, rel, lineno):
        out[(rule, rel)] += 1
        where[(rule, rel)].append(lineno)

    for rel, full in swift_files():
        with open(full, encoding="utf-8") as f:
            lines = f.readlines()
        depth, in_init = 0, False
        top = rel.split("/", 1)[0]
        # Layers with the animation turned off for good: fillLayer.actions = ["backgroundColor": NSNull(), …]
        quiet = {(name, prop) for name, body in re.findall(r"\b(\w+)\.actions\s*=\s*\[([^\]]*)\]", "".join(lines))
                 for prop in re.findall(r'"(\w+)"\s*:\s*NSNull\(\)', body)}
        for start, _ in long_functions_with_local_types(lines):
            hit("local-type-in-long-function", rel, start)
        for start, _ in observable_long_bodies(lines):
            hit("observable-long-body", rel, start)
        for lineno in lazy_view_is_hidden(lines):
            hit("lazy-view-is-hidden", rel, lineno)
        for lineno in mouse_moved_monitors(lines):
            hit("mouse-moved-monitor", rel, lineno)
        text = "".join(lines)
        for i, raw in enumerate(lines, 1):
            line = code(raw)
            for rule in design_findings(rel, line, text):
                hit(rule, rel, i)
            m = FUNC_START.match(line)
            if m:
                depth, in_init = 0, m.group(1).startswith("init")
            depth += line.count("CATransaction.begin()") - line.count("CATransaction.commit()")
            for m in LAYER_SET.finditer(line):
                if depth <= 0 and not in_init and "setDisableActions" not in line and (m.group(1), m.group(2)) not in quiet:
                    hit("layer-colour-outside-transaction", rel, i)
            if "Timer.scheduledTimer" in line and top in ("App", "Services") and rel != "Services/Scheduler.swift":
                hit("timer-outside-scheduler", rel, i)
            if rel in CLOCK_FILES and re.search(r"\bDate\(\)", line):
                hit("wall-clock-in-decision", rel, i)
            if "withObservationTracking" in line:
                hit("raw-observation-tracking", rel, i)
            if waits_until_exit(raw):
                hit("wait-until-exit", rel, i)
            if noescape_block_in_c_type(raw):
                hit("noescape-block-in-c-type", rel, i)
            if BEHIND_WINDOW.search(line):
                hit("behind-window-blur", rel, i)
            if LEGACY_NOTIFICATIONS.search(line):
                hit("legacy-notifications-in-app", rel, i)
            if 'sendDevToolsMethod("Page.captureScreenshot"' in line and rel != "Services/PageCapture.swift":
                hit("page-capture-one-at-a-time", rel, i)
            if cdp_page_enable(raw):
                hit("cdp-page-enable", rel, i)
            if rel.startswith(PERF_DIRS):
                if NETWORK.search(line):
                    hit("perf-no-network", rel, i)
                if CORE_IMPORT.match(line) and re.search(r"\bCraEngine\b", line) and rel != "Perf/PerfEngine.swift":
                    hit("perf-boundary", rel, i)
            elif rel not in PERF_CALLERS and PERF_NAME.search(line):
                hit("perf-boundary", rel, i)
            if rel.startswith("UI/Sidebar/") and re.search(r"\bNSScrollView\(\)", line):
                hit("sidebar-responsive-scrolling", rel, i)
            for name in re.findall(r"\benum (\w+)Importer\b", line):
                if not os.path.isdir(os.path.join(ROOT, "Tests", "Fixtures", name)):
                    hit("importer-without-fixture", f"{rel}:{name}", i)
            if rel == "Services/Import/BrowserSources.swift":
                for browser in re.findall(r'\b(?:ImportSource\(id: |chromium\()"([\w-]+)"', line):
                    if browser not in ("safari", "bookmarks-file") and \
                            not os.path.isfile(os.path.join(ROOT, "resources", "browsers", f"{browser}.png")):
                        hit("browser-logo-without-png", f"{rel}:{browser}", i)
            if rel == "Services/AppIconManager.swift":
                for icon in re.findall(r'\bOption\(id: "([\w-]+)"', line):
                    if not os.path.isfile(os.path.join(ROOT, "resources", "app-icons", f"{icon}.png")):
                        hit("app-icon-without-png", f"{rel}:{icon}", i)
    app_dir = os.path.join(SOURCES, "App")
    parts = {n: open(os.path.join(app_dir, n), encoding="utf-8").read()
             for n in sorted(os.listdir(app_dir)) if re.fullmatch(r"AppDelegate\+DebugURL\d+\.swift", n)}
    if parts:
        with open(os.path.join(app_dir, "AppDelegate.swift"), encoding="utf-8") as f:
            app = f.read()
        for name in debug_url_parts_not_called(parts, app):
            hit("debug-url-part-not-called", f"App/AppDelegate.swift:{name}", 1)
    icons = os.path.join(ROOT, "resources", "app-icons")
    for n in sorted(os.listdir(icons)) if os.path.isdir(icons) else []:
        if n.endswith(".png"):
            with open(os.path.join(icons, n), "rb") as f:
                head = f.read(24)  # PNG signature, IHDR length + type, then width and height
            if head[12:16] != b"IHDR" or head[16:24] != (512).to_bytes(4, "big") * 2:
                hit("app-icon-size", f"resources/app-icons/{n}", 1)
    for dirpath, _, names in os.walk(CORE):
        for n in sorted(names):
            if n.endswith(".swift"):
                full = os.path.join(dirpath, n)
                with open(full, encoding="utf-8") as f:
                    core_lines = f.readlines()
                for start, _ in long_functions_with_local_types(core_lines):
                    hit("local-type-in-long-function", os.path.relpath(full, ROOT), start)
                for start, _ in observable_long_bodies(core_lines):
                    hit("observable-long-body", os.path.relpath(full, ROOT), start)
                for i, line in enumerate(core_lines, 1):
                    if CORE_IMPORT.match(code(line)):
                        hit("core-platform-import", os.path.relpath(full, ROOT), i)
                    if waits_until_exit(line):
                        hit("wait-until-exit", os.path.relpath(full, ROOT), i)
                    if os.path.relpath(full, ROOT).startswith(PERF_CORE) and NETWORK.search(code(line)):
                        hit("perf-no-network", os.path.relpath(full, ROOT), i)
    for folder in ("scripts", "Tests"):
        for n in sorted(os.listdir(os.path.join(ROOT, folder))):
            if n.endswith(".sh"):
                rel = os.path.join(folder, n)
                with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
                    for i, line in enumerate(f, 1):
                        if not line.lstrip().startswith("#") and re.search(r"-apple-macosx/", line):
                            hit("swiftpm-bin-guess", rel, i)
    widget = os.path.join("iOS", "CraWidgets", "CraWidgets.swift")
    intents = os.path.join("iOS", "Cra", "Intents", "AppShortcuts.swift")
    texts = {}
    for rel in (widget, intents):
        if os.path.isfile(os.path.join(ROOT, rel)):
            with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
                texts[rel] = f.read()
    if len(texts) == 2:
        for rel, text in texts.items():
            body = re.search(r"struct VoiceSearchIntent: AppIntent \{(.*?)\n\}", text, re.S)
            if not body or not re.search(r"static let openAppWhenRun = true", body.group(1)):
                hit("widget-voice-intent", rel, 1)
        for i, line in enumerate(texts[widget].splitlines(), 1):
            if "cra://voice" in line and not line.lstrip().startswith("///"):
                hit("widget-voice-intent", widget, i)
    project = os.path.join(ROOT, "iOS", "Cra.xcodeproj", "project.pbxproj")
    if os.path.isfile(project):
        with open(project, encoding="utf-8") as f:
            for rel, i in widget_cracore_links(widget_sources(), f.read()):
                hit("widget-without-cracore", rel, i)
    scenarios = os.path.join("Tests", "Scenarios")
    for n in sorted(os.listdir(os.path.join(ROOT, scenarios))):
        if n.endswith(".scenario"):
            with open(os.path.join(ROOT, scenarios, n), encoding="utf-8") as f:
                for i in waits_before_readouts(f):
                    hit("wait-before-readout", os.path.join(scenarios, n), i)
    engine_cra = os.path.join(ROOT, "engine", "chromium", "cra")
    for dirpath, _, names in os.walk(engine_cra) if os.path.isdir(engine_cra) else []:
        for n in sorted(names):
            if n.endswith((".mm", ".m", ".cc", ".cpp", ".h")):
                full = os.path.join(dirpath, n)
                rel = os.path.relpath(full, ROOT)
                with open(full, encoding="utf-8") as f:
                    for i, raw in enumerate(f, 1):
                        if cdp_page_enable(raw):
                            hit("cdp-page-enable", rel, i)
    return out, where


def load_baseline():
    base = collections.Counter()
    if os.path.exists(BASELINE):
        with open(BASELINE, encoding="utf-8") as f:
            for line in f:
                if line.strip() and not line.startswith("#"):
                    rule, rel, n = line.rstrip("\n").split("\t")
                    base[(rule, rel)] = int(n)
    return base


def main():
    found, where = findings()
    if "--update-baseline" in sys.argv:
        with open(BASELINE, "w", encoding="utf-8") as f:
            f.write("# scripts/lint.py findings in code older than the rule. Only ever lower these.\n")
            for (rule, rel), n in sorted(found.items()):
                f.write(f"{rule}\t{rel}\t{n}\n")
        print(f"Baseline: {sum(found.values())} findings in {len(found)} files")
        return 0
    base = load_baseline()
    failed = False
    for key, n in sorted(found.items()):
        if n > base.get(key, 0):
            failed = True
            rule, rel = key
            lines = ", ".join(map(str, where[key]))
            path = rel.split(":")[0]
            print(f"{path if path.startswith(('Packages/', 'resources/', 'iOS/', 'scripts/', 'Tests/', 'engine/')) else 'Sources/Cra/' + path}: {rule}: {n} (baseline {base.get(key, 0)}), lines {lines}")
    lower = [(k, base[k], found.get(k, 0)) for k in sorted(base) if found.get(k, 0) < base[k]]
    for (rule, rel), was, now in lower:
        print(f"note: {rel}: {rule} down from {was} to {now}; run scripts/lint.py --update-baseline")
    if failed:
        print("lint: new findings (see the rule descriptions at the top of scripts/lint.py)")
        return 1
    print(f"lint: clean ({sum(found.values())} grandfathered findings)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
