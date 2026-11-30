import AppKit

/// The grab strip on the DevTools divider and before an extension's side panel: its column-resize cursor goes with
/// it. A window keeps the cursor rects it last collected until something asks for new ones, and it applies them by
/// position, also over the page windows above it; the strip only hid when the side panel closed, so the old spot
/// kept the resize cursor over the page (GitHub #994).
@main
enum ResizeHandleCursorTests {
    private static var checks = 0

    private static func expect(_ ok: Bool, _ what: String) {
        guard ok else { print("FAIL: \(what)"); exit(1) }
        checks += 1
    }

    /// Records which views asked the window for new cursor rects.
    private final class Window: NSWindow {
        var invalidated: [NSView] = []
        override func invalidateCursorRects(for view: NSView) {
            invalidated.append(view)
            super.invalidateCursorRects(for: view)
        }
    }

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        hidingTheStripTakesItsCursorAway()
        print("Resize handle cursor: \(checks) checks passed")
    }

    // promise: #994
    /// Shown, the strip asks for the column-resize cursor over itself; hidden (the side panel or DevTools closed) it
    /// asks the window to collect cursor rects again, gives none and isn't hit, and shown again it asks again.
    @MainActor
    private static func hidingTheStripTakesItsCursorAway() {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        let handle = DevToolsResizeHandle(frame: NSRect(x: 290, y: 0, width: 18, height: 300))
        window.contentView?.addSubview(handle)
        expect(handle.cursorArea == handle.bounds, "a shown strip wants the resize cursor over itself")
        let spot = NSPoint(x: 299, y: 150)
        expect(window.contentView?.hitTest(spot) === handle, "a shown strip takes the pointer at its spot")

        window.invalidated = []
        handle.isHidden = true
        expect(window.invalidated.contains { $0 === handle }, "hiding the strip asks the window for new cursor rects")
        expect(handle.cursorArea == nil, "a hidden strip gives no cursor rect, so the spot is the page's again")
        expect(window.contentView?.hitTest(spot) !== handle, "nor does it take the pointer there: its own hitTest skipped hiding")

        window.invalidated = []
        handle.isHidden = true
        expect(window.invalidated.isEmpty, "hiding it again changes nothing")

        handle.isHidden = false
        expect(window.invalidated.contains { $0 === handle } && handle.cursorArea == handle.bounds, "shown again, the cursor comes back")
    }
}
