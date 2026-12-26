import AppKit

/// CRA_TEST_SCREEN's AppKit side (the rule is CraCore's `TestScreen`): the display a test
/// instance's windows open on, read from the environment once.
extension TestScreen {
    /// The display CRA_TEST_SCREEN names, nil when it is unset or names no connected display.
    @MainActor static var screen: NSScreen? {
        let screens = NSScreen.screens
        return pick(ProcessInfo.processInfo.environment[environmentKey], among: screens.map(\.testDisplay)).map { screens[$0] }
    }

    /// The display CRA_TEST_LITTLE_SCREEN names, for Little Windows (#607); nil when unset or not connected.
    @MainActor static var littleScreen: NSScreen? {
        let screens = NSScreen.screens
        return pick(ProcessInfo.processInfo.environment[littleEnvironmentKey], among: screens.map(\.testDisplay)).map { screens[$0] }
    }

    /// `frame` moved onto the test display, or unchanged without one.
    @MainActor static func place(_ frame: NSRect) -> NSRect {
        guard let screen else { return frame }
        return place(frame, on: screen.testDisplay, among: NSScreen.screens.map(\.testDisplay))
    }
}

extension NSScreen {
    var testDisplay: TestScreen.Display { .init(name: localizedName, frame: frame, visibleFrame: visibleFrame) }
}

extension NSWindow {
    /// center(), on the CRA_TEST_SCREEN display when there is one.
    @MainActor func centerOnTestScreen() {
        guard let screen = TestScreen.screen else { return center() }
        setFrame(TestScreen.centre(frame.size, on: screen.testDisplay), display: false)
    }
}

extension NSWindow {
    /// Centred over `parent` (the browser window in use) and kept on its display. Lays the content out first: a
    /// SwiftUI window sized by its content is still its first guess until then, and centring that guess left the
    /// grown window low and to the left.
    @MainActor func centre(over parent: NSWindow) {
        contentView?.layoutSubtreeIfNeeded()
        guard let visible = (parent.screen ?? screen)?.visibleFrame else { return center() }
        setFrame(DialogPlacement.centre(frame.size, over: parent.frame, within: visible), display: false)
    }
}
