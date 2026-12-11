import AppKit

/// The toast's own layers, read from its panel on a window that is never ordered in. A toast wider than its window is
/// cut (ToastPlacement), and its text ends in "…" before its buttons; laid out again in a wider window, it is whole and
/// its text is drawn as before. The scenario toast-width-cap checks the pill's frame in the app, not its text.
@main
enum ShinyToastTests {
    private static var checks = 0
    private static let colors: ShinyToast.Colors = (.white, .white, .gray, .black)

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        aCutToastsTextEndsInAnEllipsisBeforeItsButtons()
        theWordsAfterAKeyCapEndInAnEllipsisFirst()
        aTimedToastGoesAtOnceAsTheWindowLeavesFullScreen()
        print("Shiny toast: \(checks) checks passed")
    }

    /// The slow-response notice with Stop Loading and its ✕ (about 400 pt) in a 300 pt window, then 1280 pt, then 300 pt
    /// again: a toast that stays follows the window (follow(page:in:)) and is laid out again each time.
    @MainActor
    private static func aCutToastsTextEndsInAnEllipsisBeforeItsButtons() {
        let text = "Still waiting for 127.0.0.1 to respond"
        let window = offscreenWindow(width: 300)
        let toast = ShinyToast()
        toast.show(text, action: .init(title: "Stop Loading", run: {}), page: page(window), in: window, colors: colors, onClose: {})
        expect(toast.isShown, "the toast is up on its window")
        expectCut(window, text: text, size: "300 pt")

        window.setFrame(NSRect(x: -10000, y: -10000, width: 1280, height: 800), display: false)
        toast.follow(page: page(window), in: window)
        let pill = self.pill(window), label = layer(pill, text)
        expect(label.truncationMode == .none, "whole in a 1280 pt window, the text is drawn as before, without \"…\"")
        expect(label.frame.width == width(text), "whole in a 1280 pt window, the text has its full width back "
               + "(\(label.frame.width) pt, measured \(width(text)) pt)")
        expectClear(label, of: buttons(pill), size: "1280 pt")

        window.setFrame(NSRect(x: -10000, y: -10000, width: 300, height: 420), display: false)
        toast.follow(page: page(window), in: window)
        expectCut(window, text: text, size: "300 pt again")
        window.close()
    }

    /// Arc's tip after hiding the sidebar by dragging, in a 300 pt window: the words after the cap give up their width
    /// first and end in "…"; in a 1280 pt window they are whole and drawn as before.
    @MainActor
    private static func theWordsAfterAKeyCapEndInAnEllipsisFirst() {
        let after = "to easily show and hide your Sidebar!"
        let window = offscreenWindow(width: 300)
        let toast = ShinyToast()
        toast.show("You can use", keyCap: ("⌘S", after), page: page(window), in: window, colors: colors)
        var pill = self.pill(window), words = layer(pill, after)
        expect(words.frame.width < width(after), "in a 300 pt window, the words after the cap are cut")
        expect(words.truncationMode == .end, "in a 300 pt window, the words after the cap end in \"…\"")
        expect(words.frame.maxX <= pill.bounds.width - ShinyToast.padding, "in a 300 pt window, the words after the cap end inside the pill")

        window.setFrame(NSRect(x: -10000, y: -10000, width: 1280, height: 800), display: false)
        toast.show("You can use", keyCap: ("⌘S", after), page: page(window), in: window, colors: colors)
        pill = self.pill(window)
        words = layer(pill, after)
        expect(words.truncationMode == .none, "in a 1280 pt window, the words after the cap are drawn as before, without \"…\"")
        expect(words.frame.width == width(after), "in a 1280 pt window, the words after the cap have their full width back")
        window.close()
    }

    // promise: #1398
    /// "[⎋] again to exit fullscreen" as the second Esc leaves full screen: it is off the window before macOS draws the
    /// way out, not still fading as a child window there (a small dark square where the hint was, Victor 10 Dec 2026).
    /// A toast that stays until its ✕ (onClose) stays.
    @MainActor
    private static func aTimedToastGoesAtOnceAsTheWindowLeavesFullScreen() {
        let window = offscreenWindow(width: 1280)
        let toast = ShinyToast()
        toast.show("", keyCap: ("⎋", "again to exit fullscreen"), page: page(window), in: window, colors: colors)
        expect(toast.isShown, "the hint is up on its window")
        toast.windowWillLeaveFullScreen()
        expect(!toast.isShown, "the hint is off the window as soon as it starts out of full screen")
        expect(window.childWindows?.isEmpty ?? true, "no toast panel is left a child of the window")
        let stays = ShinyToast()
        stays.show("Slow to respond", action: .init(title: "Stop Loading", run: {}), page: page(window), in: window, colors: colors, onClose: {})
        stays.windowWillLeaveFullScreen()
        expect(stays.isShown, "a toast that stays until its ✕ stays")
        stays.dismiss()
        window.close()
    }

    /// Cut to the window: the pill starts 9 pt in from its left edge, the text is narrower than it measures and ends in
    /// "…", and it ends before Stop Loading and the ✕.
    @MainActor
    private static func expectCut(_ window: NSWindow, text: String, size: String) {
        let pill = self.pill(window), label = layer(pill, text)
        expect(pill.bounds.width == window.frame.width - 2 * 9, "in a \(size) window, the toast is cut to 9 pt in from either edge "
               + "(\(pill.bounds.width) pt)")
        expect(label.frame.width < width(text), "in a \(size) window, the text is cut (\(label.frame.width) pt of \(width(text)) pt)")
        expect(label.truncationMode == .end, "in a \(size) window, the cut text ends in \"…\" (truncationMode \(label.truncationMode.rawValue))")
        expectClear(label, of: buttons(pill), size: size)
    }

    @MainActor
    private static func expectClear(_ label: CATextLayer, of buttons: [CALayer], size: String) {
        expect(buttons.count == 2, "in a \(size) window, Stop Loading and the ✕ show (\(buttons.count) buttons)")
        for b in buttons {
            expect(label.frame.maxX <= b.frame.minX, "in a \(size) window, the text ends at \(label.frame.maxX) pt, "
                   + "before a button at \(b.frame.minX) pt")
        }
        expect(buttons.allSatisfy { $0.frame.maxX <= label.superlayer!.bounds.width }, "in a \(size) window, the buttons stay inside the pill")
    }

    @MainActor
    private static func offscreenWindow(width: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: width, height: 420), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    /// The page fills the window, in window coordinates.
    @MainActor
    private static func page(_ window: NSWindow) -> NSRect { NSRect(origin: .zero, size: window.frame.size) }

    /// The toast's pill, through its panel: the window's child.
    @MainActor
    private static func pill(_ window: NSWindow) -> CALayer {
        guard let panel = window.childWindows?.first, let pill = panel.contentView?.layer?.sublayers?.first(where: { $0 is CAGradientLayer })
        else { fatalError("no toast panel with a pill on the window") }
        return pill
    }

    private static func layer(_ pill: CALayer, _ string: String) -> CATextLayer {
        guard let text = pill.sublayers?.compactMap({ $0 as? CATextLayer }).first(where: { $0.string as? String == string })
        else { fatalError("no text layer says \"\(string)\"") }
        return text
    }

    /// The buttons that show: the layers holding a title or a glyph (the text button, a second one, the ✕).
    private static func buttons(_ pill: CALayer) -> [CALayer] {
        (pill.sublayers ?? []).filter { !($0 is CATextLayer) && !$0.isHidden && !($0.sublayers ?? []).isEmpty }
    }

    @MainActor
    private static func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: ShinyToast.font]).width)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        checks += 1
    }
}

/// TestGesture's log line, which the toast never reaches here.
enum CraLog {
    static func note(_ message: String) {}
}

/// The app's (Theme.swift) follows macOS' appearance; these toasts are given their colours.
extension SpaceTheme {
    var shown: SpaceTheme { self }
}
