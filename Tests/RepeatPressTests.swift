import AppKit

/// A sidebar button's repeated presses (RepeatPress): they go on to the view under the pointer now (#1347), and one
/// that view hands back stops at the button instead of going round until Cra runs out of stack.
@main
enum RepeatPressTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        aFirstPressStaysWithTheButton()
        aRepeatedPressGoesToTheViewUnderIt()
        aPressTheViewUnderHandsBackStops()
        print("RepeatPressTests: \(checks) checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        guard condition else {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    /// A button as SidebarGlyphButton takes its presses: RepeatPress first, then its own.
    @MainActor
    final class Button: NSView {
        let repeatPress = RepeatPress()
        var downs = 0, ups = 0
        override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
        override func mouseDown(with event: NSEvent) {
            if repeatPress.down(event, owner: self) { return }
            downs += 1
        }
        override func mouseDragged(with event: NSEvent) { _ = repeatPress.dragged(event) }
        override func mouseUp(with event: NSEvent) {
            if repeatPress.up(event) { return }
            ups += 1
        }
    }

    /// The view the pointer is over by the second press. `handsBack` sends the press to the button that took the first,
    /// as a row's name label did on macOS 27.
    @MainActor
    final class Under: NSView {
        weak var button: Button?
        var handsBack = false
        var downs = 0, drags = 0, ups = 0
        override func mouseDown(with event: NSEvent) {
            downs += 1
            // Without the guard the press goes round for ever; stop well before the stack runs out.
            guard downs < 50 else { return }
            if handsBack { button?.mouseDown(with: event) }
        }
        override func mouseDragged(with event: NSEvent) {
            drags += 1
            guard drags < 50 else { return }
            if handsBack { button?.mouseDragged(with: event) }
        }
        override func mouseUp(with event: NSEvent) {
            ups += 1
            guard ups < 50 else { return }
            if handsBack { button?.mouseUp(with: event) }
        }
    }

    /// A window with the button at the right and the view under the pointer at the left.
    @MainActor
    private static func setUp(handsBack: Bool) -> (NSWindow, Button, Under) {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 300, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        window.contentView = content
        let under = Under(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        let button = Button(frame: NSRect(x: 260, y: 8, width: 24, height: 24))
        content.addSubview(under)
        content.addSubview(button)
        under.button = button
        under.handsBack = handsBack
        return (window, button, under)
    }

    @MainActor
    private static func event(_ type: NSEvent.EventType, in window: NSWindow, clicks: Int) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: 40, y: 20), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    @MainActor
    private static func click(_ button: Button, in window: NSWindow, clicks: Int) {
        button.mouseDown(with: event(.leftMouseDown, in: window, clicks: clicks))
        button.mouseDragged(with: event(.leftMouseDragged, in: window, clicks: clicks))
        button.mouseUp(with: event(.leftMouseUp, in: window, clicks: clicks))
    }

    /// The first press of a click is the button's own, wherever the pointer is.
    @MainActor
    static func aFirstPressStaysWithTheButton() {
        let (window, button, under) = setUp(handsBack: false)
        click(button, in: window, clicks: 1)
        expect(button.downs == 1 && button.ups == 1, "the button took its own first press (\(button.downs), \(button.ups))")
        expect(under.downs == 0 && under.ups == 0, "the view under the pointer got none of it")
        window.close()
    }

    /// AppKit sends the second press to the button that took the first; the view under the pointer gets it (#1347).
    // promise: #1347
    @MainActor
    static func aRepeatedPressGoesToTheViewUnderIt() {
        let (window, button, under) = setUp(handsBack: false)
        click(button, in: window, clicks: 2)
        expect(under.downs == 1 && under.drags == 1 && under.ups == 1,
               "the view under the pointer took the press, drag and release (\(under.downs), \(under.drags), \(under.ups))")
        expect(button.downs == 0 && button.ups == 0, "the button the pointer left did nothing")
        window.close()
    }

    /// A row's name label handed the press back to the button on macOS 27, and the two passed it to each other until
    /// Cra ran out of stack. It stops at the button now, which leaves it alone too.
    // promise: crash-sidebar-button-press-loop
    @MainActor
    static func aPressTheViewUnderHandsBackStops() {
        let (window, button, under) = setUp(handsBack: true)
        click(button, in: window, clicks: 2)
        expect(under.downs == 1, "the press went to the view under the pointer once, not round and round (\(under.downs))")
        expect(under.drags == 1, "so did the drag (\(under.drags))")
        expect(under.ups == 1, "and the release (\(under.ups))")
        expect(button.downs == 0 && button.ups == 0, "the button didn't take the press that came back (\(button.downs), \(button.ups))")
        // The next click is a fresh one: the button takes it again.
        click(button, in: window, clicks: 1)
        expect(button.downs == 1 && button.ups == 1, "the next click is the button's own again")
        window.close()
    }
}
