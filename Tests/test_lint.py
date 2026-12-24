#!/usr/bin/env python3
"""scripts/lint.py's local-type-in-long-function: a type declared inside a long function body is found (the compiler
then type-checks the whole body on every build), and string braces or short functions don't confuse it. And
debug-url-part-not-called: every part of cra://debug's case is called, in order. And observable-long-body: an
@Observable class keeps its body short."""
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("lint", ROOT / "scripts/lint.py")
lint = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lint)



_findings = None


def findings():
    """scripts/lint.py's findings on the whole tree, run once for the tests that read them (each run reads every file)."""
    global _findings
    if _findings is None:
        _findings = lint.findings()
    return _findings

def function(body_lines, local=None, name="handle"):
    lines = [f"    func {name}(_ u: URL) {{"]
    lines += [f"        let x{i} = \"{{ not a brace }}\" // }}" for i in range(body_lines)]
    if local:
        lines.insert(len(lines) // 2, f"        {local}")
    return lines + ["    }"]


class LocalTypeTests(unittest.TestCase):
    def test_a_local_typealias_in_a_long_function_is_found(self):
        found = lint.long_functions_with_local_types(["final class A {"] + function(300, "typealias Key = B.Key") + ["}"])
        self.assertEqual([start for start, _ in found], [2])

    def test_every_kind_of_local_type(self):
        for local in ("struct S {}", "final class C {}", "enum E { case a }", "private struct P {}", "protocol Q {}"):
            self.assertTrue(lint.long_functions_with_local_types(function(250, local)), local)

    def test_a_short_function_or_one_without_a_type_is_fine(self):
        self.assertEqual(lint.long_functions_with_local_types(function(50, "typealias Key = B.Key")), [])
        self.assertEqual(lint.long_functions_with_local_types(function(500)), [])

    def test_the_function_ends_where_its_braces_do(self):
        # Two functions: the long one has no local type, the short one after it does. Neither is found.
        lines = function(300) + function(10, "struct S {}", name="other")
        self.assertEqual(lint.long_functions_with_local_types(lines), [])

    def test_multiline_strings_hide_their_braces(self):
        lines = ["    func f() {", '        let js = """', "        }}}} {", '        """'] + ["        _ = 1"] * 250 + \
                ["        typealias K = Int", "    }"]
        self.assertEqual([start for start, _ in lint.long_functions_with_local_types(lines)], [1])

    def test_the_app_has_none(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "local-type-in-long-function"}
        self.assertEqual(hits, {}, "a long function declares a type inside it (scripts/lint.py local-type-in-long-function)")


def part(n):
    return f"extension AppDelegate {{\n    func debugURL{n}(_ u: URL, _ dict: [String: String]) -> Bool {{\n        return false\n    }}\n}}\n"


class DebugURLPartTests(unittest.TestCase):
    def test_every_part_called_in_order_is_fine(self):
        app = "        case \"debug\":\n            if debugURL1(u, dict) || debugURL2(u, dict) || debugURL3(u, dict) { return }\n"
        self.assertEqual(lint.debug_url_parts_not_called({f"p{n}": part(n) for n in (1, 2, 3)}, app), [])

    def test_a_part_the_case_forgets_is_found(self):
        app = "            if debugURL1(u, dict) || debugURL2(u, dict) { return }\n"
        self.assertEqual(lint.debug_url_parts_not_called({f"p{n}": part(n) for n in (1, 2, 3)}, app), ["debugURL3"])

    def test_parts_out_of_order_are_found(self):
        app = "            if debugURL2(u, dict) || debugURL1(u, dict) { return }\n"
        self.assertEqual(lint.debug_url_parts_not_called({f"p{n}": part(n) for n in (1, 2)}, app), ["debugURL1", "debugURL2"])

    def test_the_app_calls_every_part(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "debug-url-part-not-called"}
        self.assertEqual(hits, {}, "a cra://debug part isn't called (scripts/lint.py debug-url-part-not-called)")




def observable(body_lines, attribute="@Observable"):
    return [attribute, "final class Store {"] + [f"    var x{i} = 0" for i in range(body_lines)] + ["}"]


class ObservableBodyTests(unittest.TestCase):
    def test_a_long_observable_body_is_found(self):
        self.assertEqual([start for start, _ in lint.observable_long_bodies(observable(400))], [2])
        self.assertTrue(lint.observable_long_bodies(observable(400, "@MainActor @Observable")))
        self.assertTrue(lint.observable_long_bodies(["@MainActor", "@Observable"] + observable(400)[1:]))

    def test_a_short_body_or_a_plain_class_is_fine(self):
        self.assertEqual(lint.observable_long_bodies(observable(100)), [])
        self.assertEqual(lint.observable_long_bodies(observable(400, "@MainActor")), [])

    def test_the_body_ends_at_its_brace_and_extensions_dont_count(self):
        lines = observable(50) + ["", "extension Store {"] + [f"    func f{i}() {{}}" for i in range(500)] + ["}"]
        self.assertEqual(lint.observable_long_bodies(lines), [])

    def test_the_app_has_none(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "observable-long-body"}
        self.assertEqual(hits, {}, "an @Observable class has a long body (scripts/lint.py observable-long-body)")

class WaitUntilExitTests(unittest.TestCase):
    def test_the_app_and_cracore_have_none(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "wait-until-exit"}
        self.assertEqual(hits, {}, "Process.waitUntilExit() returns 70 ms late: use CraCore's ProcessExit")

    def test_a_call_is_found_and_a_comment_is_not(self):
        self.assertTrue(lint.waits_until_exit("        process.waitUntilExit()\n"))
        self.assertTrue(lint.waits_until_exit("        try p.run(); p.waitUntilExit()\n"))
        self.assertFalse(lint.waits_until_exit("        exit.wait()  // not process.waitUntilExit(), 70 ms late\n"))

class NoescapeBlockInCTypeTests(unittest.TestCase):
    def test_the_app_has_none(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "noescape-block-in-c-type"}
        self.assertEqual(hits, {}, "a @convention(c) type takes a block that isn't @escaping (noescape-block-in-c-type)")

    def test_a_block_without_escaping_is_found(self):
        self.assertTrue(lint.noescape_block_in_c_type(
            "typealias E = @convention(c) (AnyObject, Selector, NSString, @convention(block) (Any?, Error?) -> Void) -> Void\n"))
        self.assertFalse(lint.noescape_block_in_c_type(
            "typealias E = @convention(c) (AnyObject, Selector, NSString, @escaping @convention(block) (Any?, Error?) -> Void) -> Void\n"))
        self.assertFalse(lint.noescape_block_in_c_type("let b: @convention(block) () -> Void = {}\n"))
        self.assertFalse(lint.noescape_block_in_c_type("// @convention(c) (@convention(block) () -> Void) -> Void\n"))

class BehindWindowBlurTests(unittest.TestCase):
    # promise: #2276
    def test_a_blur_of_the_desktop_is_found(self):
        found = lambda line: bool(lint.BEHIND_WINDOW.search(lint.code(line)))
        self.assertTrue(found("        blur.blendingMode = .behindWindow\n"))
        self.assertTrue(found("        guard let c = ShellView.makeBehindWindowCapture() else { return }\n"))
        self.assertFalse(found("    static func makeBehindWindowCapture() -> CALayer? {\n"))
        self.assertFalse(found("        blur.blendingMode = OverlayGround.material(drawnInWindow: inWindow).blending\n"))
        self.assertFalse(found("        blur.blendingMode = .withinWindow  // not .behindWindow: that is the desktop\n"))

class LegacyNotificationsInAppTests(unittest.TestCase):
    def test_the_app_has_none(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "legacy-notifications-in-app"}
        self.assertEqual(hits, {}, "NSUserNotificationCenter in Cra's process: macOS refuses it once Cra is a modern client (#1310)")

    def test_the_types_are_found_and_comments_are_not(self):
        found = lambda line: bool(lint.LEGACY_NOTIFICATIONS.search(lint.code(line)))
        self.assertTrue(found("    let note = NSUserNotification()\n"))
        self.assertTrue(found("    NSUserNotificationCenter.default.deliver(note)\n"))
        self.assertTrue(found("final class R: NSObject, NSUserNotificationCenterDelegate {\n"))
        self.assertFalse(found("    let center = UNUserNotificationCenter.current()  // not NSUserNotificationCenter (#1310)\n"))
        self.assertFalse(found("@preconcurrency import UserNotifications\n"))

class WidgetWithoutCraCoreTests(unittest.TestCase):
    # promise: #2063
    def test_the_widget_takes_in_no_cracore(self):
        found, where = findings()
        hits = {k: where[k] for k in found if k[0] == "widget-without-cracore"}
        self.assertEqual(hits, {}, "the iPhone widget imports or links CraCore: 20 MB in an extension with a 30 MB budget (#2063)")

    def test_an_import_or_a_package_link_is_found(self):
        target = ("\t\tC0A0000000000000000000A4 /* CraWidgets */ = {\n\t\t\tisa = PBXNativeTarget;\n"
                  "\t\t\tname = CraWidgets;\n\t\t\tpackageProductDependencies = (\n"
                  "\t\t\t\tC0A0000000000000000000C2 /* CraCore */,\n\t\t\t);\n\t\t};\n")
        app = ("\t\tC0A000000000000000000010 /* Cra */ = {\n\t\t\tisa = PBXNativeTarget;\n"
               "\t\t\tpackageProductDependencies = (\n\t\t\t\tC0A000000000000000000031 /* CraCore */,\n\t\t\t);\n\t\t};\n")
        self.assertEqual(len(lint.widget_cracore_links({}, app + target)), 1)
        self.assertEqual(lint.widget_cracore_links({}, app), [])
        self.assertEqual(lint.widget_cracore_links({"w.swift": "import SwiftUI\nimport CraCore\n"}, ""), [("w.swift", 2)])
        self.assertEqual(lint.widget_cracore_links({"w.swift": "// No `import CraCore` here (#2063)\n"}, ""), [])


class DesignRuleTests(unittest.TestCase):
    """The design rules (docs/design-system.md): numbers in views and circular corners are found; tokens, circles and
    the miniature drawings are not."""

    def rules(self, line, rel="UI/Sidebar/Row.swift", text=""):
        return sorted(lint.design_findings(rel, line, text))

    def test_raw_numbers_in_a_view_are_found(self):
        self.assertEqual(self.rules(".animation(.easeOut(duration: 0.12), value: hot)"), ["design-raw-duration"])
        self.assertEqual(self.rules("fade.duration = 0.2"), ["design-raw-duration"])
        self.assertEqual(self.rules(".font(.system(size: 12.5, weight: .medium))"), ["design-raw-font-size"])
        self.assertEqual(self.rules("label.font = .systemFont(ofSize: 13)"), ["design-raw-font-size"])
        self.assertEqual(self.rules(".fill(Color.primary.opacity(0.08))"), ["design-raw-ink"])
        self.assertEqual(self.rules("NSColor.black.withAlphaComponent(0.1)"), ["design-raw-ink"])
        self.assertEqual(self.rules("NSColor(white: 1, alpha: 0.11)"), ["design-raw-ink"])
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: 6, style: .continuous)"), ["design-raw-radius"])

    def test_tokens_zeros_and_computed_values_are_fine(self):
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)"), [])
        self.assertEqual(self.rules(".animation(.easeOut(duration: Design.Motion.hover), value: hot)"), [])
        self.assertEqual(self.rules("fade.duration = 0"), [])
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: 0)"), [])
        self.assertEqual(self.rules(".font(.system(size: 13 * scale))"), [])
        self.assertEqual(self.rules(".fill(Color.primary.opacity(hot ? ink.hover : 0))"), [])

    def test_circular_corners_are_found(self):
        self.assertEqual(self.rules("let p = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)"),
                         ["design-circular-corner"])
        self.assertEqual(self.rules("NSBezierPath(roundedRect: b, xRadius: r, yRadius: r).fill()"), ["design-circular-corner"])
        self.assertEqual(self.rules("layer?.cornerRadius = r", text="layer?.cornerRadius = r"), ["design-circular-corner"])

    def test_continuous_corners_and_circles_are_fine(self):
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: r, style: .continuous)"), [])
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: r).fill(x)"), [])  # continuous by default (SDK 27)
        self.assertEqual(self.rules("dot.cornerRadius = d / 2"), [])
        self.assertEqual(self.rules("pill.layer?.cornerRadius = L.pillHeight / 2"), [])
        self.assertEqual(self.rules("card.cornerRadius = r", text="card.cornerRadius = r\ncard.cornerCurve = .continuous"), [])

    def test_reduce_motion_is_read_through_one_switch(self):
        self.assertEqual(self.rules("guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }"),
                         ["reduce-motion-direct-read"])
        self.assertEqual(self.rules("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"), ["reduce-motion-direct-read"])
        self.assertEqual(self.rules("guard !ReduceMotion.isOn else { return }"), [])
        self.assertEqual(self.rules("static var isOn: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }",
                                    rel="UI/ReduceMotion.swift"), [])

    def test_outside_the_ui_and_in_miniature_drawings_nothing_is_found(self):
        self.assertEqual(self.rules("RoundedRectangle(cornerRadius: 3)", rel="UI/Settings/Pictures/LinksPictures.swift"), [])
        self.assertEqual(self.rules("let timeout = Timer(duration: 0.5)", rel="Services/Wait.swift"), [])

    def test_the_app_adds_none(self):
        found, where = findings()
        base = lint.load_baseline()
        over = {k: where[k] for k, n in found.items() if k[0].startswith(("design-", "reduce-motion-")) and n > base.get(k, 0)}
        self.assertEqual(over, {}, "a view writes a number or a circular corner: take it from CraCore's Design tokens")


class WaitBeforeReadoutTests(unittest.TestCase):
    """A scenario polls a readout instead of sleeping before it (Discussion #1641)."""

    def found(self, *lines):
        return lint.waits_before_readouts([line + "\n" for line in lines])

    def test_a_fixed_wait_before_a_readout_is_found(self):
        self.assertEqual(self.found("cra://action/newTab", "wait 1.5", "# the tab", "cra://debug?selectedTab=a", "expect-log selected tab a: x"), [2])
        self.assertEqual(self.found("wait 1", "cra://debug?currentSpace=a&settled=1", "expect-log current space a: Work"), [1])

    def test_a_wait_that_says_why_stays(self):
        self.assertEqual(self.found("wait 3   # nothing may change", "cra://debug?selectedTab=a", "expect-log selected tab a: x"), [])

    def test_a_command_that_does_something_or_that_nothing_reads_is_fine(self):
        self.assertEqual(self.found("wait 1", "cra://debug?selectTab=2", "expect-log selected"), [])
        self.assertEqual(self.found("wait 1", "cra://debug?selectedTab=a&press=1", "expect-log selected"), [])
        self.assertEqual(self.found("wait 1", "cra://debug?selectedTab=a", "wait 1"), [])


class LazyViewIsHiddenTests(unittest.TestCase):
    """Setting isHidden on a lazy var view materializes it just to hide it (#2409)."""

    def found(self, text):
        return lint.lazy_view_is_hidden(text.splitlines(keepends=True))

    def test_hiding_a_lazy_view_is_found(self):
        code = """\
final class TabRowView: NSView {
    private lazy var soundButton: NSButton = {
        let b = NSButton()
        b.isHidden = true
        return b
    }()
    func update(sound: Bool) {
        soundButton.isHidden = !sound
        self.soundButton.isHidden = true
    }
}
"""
        self.assertEqual(self.found(code), [8, 9])

    def test_extension_in_same_file_is_found(self):
        code = """\
final class TileView: NSView {
    private lazy var ring = CALayer()
}
extension TileView {
    func setRinged(_ on: Bool) {
        ring.isHidden = !on
    }
}
"""
        self.assertEqual(self.found(code), [6])

    def test_showing_optional_non_lazy_and_sibling_types_are_fine(self):
        code = """\
final class TabRowView: NSView {
    private lazy var soundButton = NSButton()
    private var optionalButton: NSButton?
    private let eagerLabel = NSTextField()
    class func helper() -> Bool { true }
    func update(sound: Bool) {
        if sound { soundButton.isHidden = false }
        optionalButton?.isHidden = true
        eagerLabel.isHidden = !sound
        // soundButton.isHidden = !sound
    }
}
final class OtherRowView: NSView {
    private let soundButton = NSButton()
    func hide() {
        soundButton.isHidden = true
    }
}
"""
        self.assertEqual(self.found(code), [])

    def test_the_app_adds_none(self):
        found, where = findings()
        base = lint.load_baseline()
        over = {k: where[k] for k, n in found.items() if k[0] == "lazy-view-is-hidden" and n > base.get(k, 0)}
        self.assertEqual(over, {}, "setting isHidden on a lazy var view materializes it just to hide it (scripts/lint.py lazy-view-is-hidden)")


class MouseMovedMonitorTests(unittest.TestCase):
    """Local or global NSEvent monitors matching .mouseMoved run on every pointer move (#2550)."""

    def found(self, text):
        return lint.mouse_moved_monitors(text.splitlines(keepends=True))

    def test_inline_and_variable_mouse_moved_monitors_are_found(self):
        code = """\
final class HoverController {
    func start() {
        _ = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { $0 }
        _ = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in }
        let moves: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseUp,
        ]
        let localMoves = moves.union([.leftMouseDragged])
        _ = NSEvent.addLocalMonitorForEvents(matching: localMoves) { $0 }
        _ = NSEvent.addGlobalMonitorForEvents(matching: moves) { _ in }
        var extra: NSEvent.EventTypeMask = .leftMouseDown
        extra.insert(.mouseMoved)
        _ = NSEvent.addLocalMonitorForEvents(matching: extra) { $0 }
        _ = NSEvent.addLocalMonitorForEvents(
            matching: [
                .keyDown,
                .mouseMoved,
            ]
        ) { $0 }
    }
}
"""
        self.assertEqual(self.found(code), [3, 4, 10, 11, 14, 15])

    def test_other_monitors_tracking_areas_and_other_scopes_are_fine(self):
        code = """\
final class HoverController {
    func one() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved]
        _ = mask
    }
    func two() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown]
        _ = NSEvent.addLocalMonitorForEvents(matching: mask) { $0 }
        _ = NSEvent.addGlobalMonitorForEvents(matching: .magnify) { _ in }
        _ = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways], owner: self)
        // NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { $0 }
    }
}
"""
        self.assertEqual(self.found(code), [])

    def test_the_app_adds_none(self):
        found, where = findings()
        base = lint.load_baseline()
        over = {k: where[k] for k, n in found.items() if k[0] == "mouse-moved-monitor" and n > base.get(k, 0)}
        self.assertEqual(over, {}, "new .mouseMoved event monitor (scripts/lint.py mouse-moved-monitor)")


class CDPPageEnableTests(unittest.TestCase):
    """Page.enable and Page.addScriptToEvaluateOnNewDocument attach persistent DevTools sessions."""

    def test_page_enable_and_new_document_script_are_found(self):
        self.assertTrue(lint.cdp_page_enable('        _ = try? await cdp.call("Page.enable", cleanup: true)\n'))
        self.assertTrue(lint.cdp_page_enable('        _ = try await call("Page.addScriptToEvaluateOnNewDocument", params)\n'))
        self.assertTrue(lint.cdp_page_enable('  [self sendDevToolsMethod:@"Page.enable" params:@"{}" completion:nil];\n'))
        self.assertTrue(lint.cdp_page_enable('  [self sendDevToolsMethod:@"Page.addScriptToEvaluateOnNewDocument"\n'))
        self.assertTrue(lint.cdp_page_enable('    constexpr std::string_view k = R"({"id":1,"method":"Page.enable","params":{}})";\n'))

    def test_other_methods_logs_and_comments_are_fine(self):
        self.assertFalse(lint.cdp_page_enable('        browser.sendDevToolsMethod("Page.close", params: "{}") { _, _ in }\n'))
        self.assertFalse(lint.cdp_page_enable('        browser.sendDevToolsMethod("Page.captureScreenshot", params: "{}") { _, _ in }\n'))
        self.assertFalse(lint.cdp_page_enable('        CraLog.note("disconnected: Page.enable on the old host")\n'))
        self.assertFalse(lint.cdp_page_enable('        // never touching "Page.enable" on the shared PageSession\n'))

    def test_the_app_adds_none(self):
        found, where = findings()
        base = lint.load_baseline()
        over = {k: where[k] for k, n in found.items() if k[0] == "cdp-page-enable" and n > base.get(k, 0)}
        self.assertEqual(over, {}, "new Page.enable or Page.addScriptToEvaluateOnNewDocument site (scripts/lint.py cdp-page-enable)")


if __name__ == "__main__":
    unittest.main()
