import AppKit

@main
enum AgentCursorTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        checkPanelLeavesWithADroppedCursor(window)
        window.close()
        print("Agent cursor: \(checks) checks passed")
    }

    // promise: #2213
    /// The window drops a tab's cursor as it hides it (the tab closed, the agent's session ended): its panel still
    /// leaves the window once the fade ends, and the cursor goes with it. A cursor held only weakly by its fade left
    /// a page-sized see-through panel over the page for every agent session.
    @MainActor
    private static func checkPanelLeavesWithADroppedCursor(_ window: NSWindow) {
        let page = NSRect(x: window.frame.minX + 200, y: window.frame.minY, width: 600, height: 560)
        var cursor: AgentCursor? = AgentCursor(pageFrame: { page }, isWatched: { true })
        weak var dropped: AgentCursor?
        dropped = cursor
        cursor?.move(to: CGPoint(x: 40, y: 40), zoom: 1, duration: 0, in: window)
        expect(cursor?.isShown == true, "the cursor shows over the watched page")
        expect(window.childWindows?.count == 1, "its panel is the window's child")
        // The fade without its 0.25 s, so the test waits for the fade's end rather than for time.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cursor?.hide()
        cursor = nil
        CATransaction.commit()
        CATransaction.flush()
        RunLoop.current.run(until: Date())
        expect(window.childWindows?.isEmpty ?? true, "the dropped cursor's panel leaves the window: \(window.childWindows?.count ?? 0) left")
        expect(AgentCursor.panels(over: window).isEmpty, "no cursor panel shows over the window")
        expect(dropped == nil, "the cursor itself goes once its fade is over")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}
