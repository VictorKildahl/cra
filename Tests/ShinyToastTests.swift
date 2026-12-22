import AppKit

/// The toast's own layers, read from its panel on a window that is never ordered in. A toast wider than its window is
/// cut (ToastPlacement), and its text ends in "…" before its buttons; laid out again in a wider window, it is whole and
/// its text is drawn as before. The scenario toast-width-cap checks the pill's frame in the app, not its text.
@main
enum ShinyToastTests {
    private static var checks = 0
    private static let colors: ShinyToast.Colors = (.white, .white, .white, .gray, .black)

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        aCutToastsTextEndsInAnEllipsisBeforeItsButtons()
        theWordsAfterAKeyCapEndInAnEllipsisFirst()
        aTimedToastGoesAtOnceAsTheWindowLeavesFullScreen()
        theHintsAccessoryHangsUnderItAndRunsItsAction()
        aDarkGreyThemesToastIsArcs()
        twoFingersUpSendATimedToastAway()
        aDragUpSendsATimedToastAwayAndPressesNothing()
        theEngineNoticeHangsUnderItsIconAndFoldsIntoIt()
        withReduceMotionAToastOnlyFades()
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

    // promise: #1531
    /// The reporter's #1A1A1A theme (#1531): Arc 1.177's toast, not 1.171's. The pill is Arc's colour for the theme at 80 % over
    /// white at 30 % (the page shows through, lightened), a black sheen from 20 % at the top to 40 % at the bottom, a one-pixel black outline at 30 %,
    /// 12 pt continuous corners and semibold white text. Cra's was an opaque grey of 118 → 99 with 10 pt corners and
    /// medium text, far lighter than the window.
    @MainActor
    private static func aDarkGreyThemesToastIsArcs() {
        let window = offscreenWindow(width: 1280)
        let toast = ShinyToast()
        toast.show("New Tab Created", page: page(window), in: window, colors: ShinyToast.colors(ToastTones(colors: ["#1A1A1A"])))
        let pill = self.pill(window) as! CAGradientLayer
        func rgba(_ c: CGColor?) -> [Int] {
            guard let c = c.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return [] }
            return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
        }
        // Arc's fill, #1A1A1A moved to 13 at 80 % over white at 30 %, as one layer: 30 at 86 %. Over a page of 65 under the
        // sheen's 20 % that reads 28 at the top, as offline Arc 1.177 did.
        let fill = rgba(pill.backgroundColor)
        expect(fill == [30, 30, 30, 219], "the fill is Arc's, 30 at 86 % (\(fill))")
        let top = fill.count == 4 ? (65 * (255 - Double(fill[3])) / 255 + Double(fill[0]) * Double(fill[3]) / 255) * 0.8 : 0
        expect(abs(top - 28) <= 2, "over a page of 65 its top reads Arc's 28 (\(top))")
        let sheen = (pill.colors as? [CGColor] ?? []).map(rgba)
        // A layer's y runs up: the bottom's colour comes first.
        expect(sheen == [[0, 0, 0, 102], [0, 0, 0, 51]], "a black sheen from 20 % at the top to 40 % at the bottom (\(sheen))")
        expect(rgba(pill.borderColor) == [0, 0, 0, 77], "a black outline at 30 % (\(rgba(pill.borderColor)))")
        expect(pill.borderWidth == 1 / window.backingScaleFactor, "one pixel wide (\(pill.borderWidth) pt)")
        expect(pill.cornerRadius == 12 && pill.cornerCurve == .continuous, "12 pt continuous corners (\(pill.cornerRadius))")
        let label = layer(pill, "New Tab Created")
        expect(rgba(label.foregroundColor) == [255, 255, 255, 255], "white text")
        let weight = ((label.font as? NSFont)?.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
        expect(weight == NSFont.Weight.semibold.rawValue, "semibold text (weight \(weight ?? -1))")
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

    // promise: #1512
    /// Arc's "Edit the shortcut ↗" under "[⎋] again to exit fullscreen": a capsule under the pill, its right edge 12 pt in
    /// from the pill's, 2 pt below it; the toast's frame is still the pill's; a press runs its action and the toast goes.
    /// A toast without one has no room under it.
    @MainActor
    private static func theHintsAccessoryHangsUnderItAndRunsItsAction() {
        let window = offscreenWindow(width: 1280)
        let plain = ShinyToast()
        plain.show("", keyCap: ("⎋", "again to exit fullscreen"), page: page(window), in: window, colors: colors)
        let plainFrame = plain.frame
        expect(!plain.debugButtons.contains("↗"), "without an accessory the hint has no button")
        plain.dismiss()

        var ran = 0
        let toast = ShinyToast()
        toast.show("", keyCap: ("⎋", "again to exit fullscreen"), accessory: .init(title: "Edit the shortcut", run: { ran += 1 }),
                   page: page(window), in: window, colors: colors)
        let pill = (window.childWindows ?? []).compactMap { $0.contentView?.layer?.sublayers?.first(where: { $0 is CAGradientLayer }) }
            .first { !($0.sublayers ?? []).filter { $0 is CAGradientLayer && !$0.isHidden }.isEmpty }
        guard let pill, let accessory = pill.sublayers?.first(where: { $0 is CAGradientLayer && !$0.isHidden }) else {
            return expect(false, "the accessory shows in the pill's layer")
        }
        expect(accessory.frame.maxY == -ShinyToast.accessoryGap, "the accessory is 2 pt under the pill (top at \(accessory.frame.maxY))")
        expect(accessory.frame.height == ShinyToast.accessoryHeight, "18 pt tall")
        expect(pill.bounds.width - accessory.frame.maxX == ShinyToast.accessoryInset, "its right edge 12 pt in from the pill's")
        expect(accessory.cornerRadius == ShinyToast.accessoryHeight / 2, "a capsule")
        let words = accessory.sublayers?.compactMap { $0 as? CATextLayer }.first
        expect(words?.string as? String == "Edit the shortcut", "it says Edit the shortcut")
        expect(toast.frame == plainFrame, "the toast's frame is the pill's, as without one (\(toast.frame) vs \(plainFrame))")
        expect(toast.debugButtons == "Edit the shortcut ↗", "its button reads \"Edit the shortcut ↗\" (\(toast.debugButtons))")
        expect(!toast.debugPress("Something else"), "another title presses nothing")
        expect(toast.debugPress("Edit the shortcut"), "the accessory is pressed")
        expect(ran == 1, "its action ran once (\(ran))")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        expect(!toast.isShown, "and the toast went (after its 0.08 s fade)")
        window.close()
    }

    // promise: #1966
    /// Two fingers up on "Copied Current URL" send it away, fingers down leave it up; a toast that waits for its ✕ goes
    /// as the ✕ sends it, its onClose run once (#1966: any toast swipes away, as Arc's).
    @MainActor
    private static func twoFingersUpSendATimedToastAway() {
        let window = offscreenWindow(width: 1280)
        func swipe(_ toast: ShinyToast, up: Bool) {
            let inverted = TestGesture.trackpadScroll(.began, at: .zero)?.isDirectionInvertedFromDevice ?? true
            let dy: Double = up == inverted ? -12 : 12
            let panel = window.childWindows?.last
            for phase in [TestGesture.TrackpadPhase.began, .changed, .changed, .ended] {
                guard let e = TestGesture.trackpadScroll(phase, dy: phase == .changed ? dy : 0, at: .zero) else { fatalError("no scroll event") }
                panel?.contentView?.scrollWheel(with: e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        let toast = ShinyToast()
        toast.show("Copied Current URL", action: .share("https://example.com"), page: page(window), in: window, colors: colors)
        swipe(toast, up: false)
        expect(toast.isShown, "two fingers down leave the toast up")
        swipe(toast, up: true)
        expect(!toast.isShown, "two fingers up send it away")
        let stays = ShinyToast()
        var closed = 0
        stays.show("Slow to respond", action: .init(title: "Stop Loading", run: {}), page: page(window), in: window, colors: colors,
                   onClose: { closed += 1 })
        swipe(stays, up: true)
        expect(!stays.isShown, "a toast that waits for its ✕ goes on a swipe too")
        expect(closed == 1, "and is told it closed, once (\(closed))")
        // A plain toast at the top right ("Page Saved", no button) takes the pointer too, so it swipes away (#1966).
        let plain = ShinyToast()
        plain.show("Page Saved", page: page(window), in: window, colors: colors)
        expect(window.childWindows?.last?.ignoresMouseEvents == false, "a plain toast at the top right takes the pointer")
        swipe(plain, up: true)
        expect(!plain.isShown, "and two fingers up send it away")
        // Toward its edge (right) it goes too; toward the page (left) it stays.
        let edge = ShinyToast()
        edge.show("Page Saved", page: page(window), in: window, colors: colors)
        edge.debugSwipe("left", points: 60)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        expect(edge.isShown, "two fingers toward the page leave it up")
        edge.debugSwipe("right", points: 40)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        expect(!edge.isShown, "two fingers toward its edge send it away")
        window.close()
    }

    /// Dragged up from its button, the toast goes and the button isn't pressed; a press that barely moves still presses it.
    @MainActor
    private static func aDragUpSendsATimedToastAwayAndPressesNothing() {
        let window = offscreenWindow(width: 1280)
        var ran = 0
        func drag(up: CGFloat) -> ShinyToast {
            let toast = ShinyToast()
            toast.show("Screenshot Copied to Clipboard", action: .init(title: "Save", run: { ran += 1 }), page: page(window), in: window, colors: colors)
            guard let panel = window.childWindows?.last, let view = panel.contentView,
                  let button = buttons(pill(window)).first else { fatalError("no toast with a button") }
            let start = view.layer!.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), from: button)
            func send(_ type: NSEvent.EventType, _ dy: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: NSPoint(x: start.x, y: start.y + dy), modifierFlags: [], timestamp: 0,
                                   windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: send(.leftMouseDown, 0))
            view.mouseDragged(with: send(.leftMouseDragged, up / 2))
            view.mouseDragged(with: send(.leftMouseDragged, up))
            view.mouseExited(with: send(.leftMouseDragged, up))
            // Let go back over the button, still fading: the press must not count.
            view.mouseUp(with: send(.leftMouseUp, 0))
            return toast
        }
        let away = drag(up: 20)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        expect(!away.isShown, "a drag up sends the toast away, and off the window")
        expect(ran == 0, "letting go after the drag doesn't press Save")
        let pressed = drag(up: 2)
        expect(ran == 1, "a press that moves 2 pt still presses Save")
        pressed.dismiss()
        window.close()
    }

    /// The Safari engine notice hangs under the compass in the address field, not at the page's top right, where it
    /// covered the site's Sign In: centred under the icon, 8 pt into the page, a caret on its top edge pointing up at the
    /// icon, words only (no Why? and no ✕), clicks going through to the page, and no timer of its own. fold() takes it
    /// into the icon. A toast at the top right has no caret.
    @MainActor
    private static func theEngineNoticeHangsUnderItsIconAndFoldsIntoIt() {
        let window = offscreenWindow(width: 1280)
        // The toolbar's 32 pt over the page, the compass's 24 pt box 4 pt from its top and bottom.
        let page = NSRect(x: 0, y: 0, width: 1280, height: 388)
        let compass = NSRect(x: 600, y: 392, width: 24, height: 24)
        let toast = ShinyToast()
        toast.show("Apple TV plays with Safari's engine", page: page, in: window, colors: colors, hanging: compass)
        expect(toast.isShown, "the notice is up on its window")
        let icon = window.convertToScreen(compass), top = window.convertToScreen(page).maxY
        guard let tip = toast.caretTip else { return expect(false, "the notice has a caret") }
        expect(tip.x == icon.midX, "its caret points at the compass's middle (\(tip.x) against \(icon.midX))")
        expect(tip.y <= icon.minY, "its caret's tip is under the compass (\(tip.y) against \(icon.minY))")
        // Its window starts on a whole point, so a pill of an odd width is centred to half a point; its caret is exact.
        expect(abs(toast.frame.midX - icon.midX) <= 0.5, "the pill is centred under the compass (\(toast.frame))")
        expect(toast.frame.maxY == top - 8, "its top is 8 pt into the page (\(toast.frame.maxY) against \(top - 8))")
        expect(toast.frame.height == ShinyToast.height, "the pill is the toast's 42 pt, the caret over it (\(toast.frame.height))")
        expect(toast.debugButtons.isEmpty, "words only: no Why? and no ✕ (\(toast.debugButtons))")
        expect(window.childWindows?.first?.ignoresMouseEvents == true, "a click goes through it to the page")
        let words = layer(pill(window), "Apple TV plays with Safari's engine")
        expect(words.frame.maxX <= toast.frame.width, "its words fit the pill")
        toast.fold()
        expect(toast.caretTip == nil, "folding, it hangs no more")
        RunLoop.main.run(until: Date().addingTimeInterval(ShinyToast.foldDuration + 0.3))
        expect(!toast.isShown, "folded into the compass, it is off the window")

        let plain = ShinyToast()
        plain.show("New Tab Created", page: page, in: window, colors: colors)
        expect(plain.caretTip == nil, "a toast at the top right has no caret")
        plain.dismiss()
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

    /// Reduce Motion on: the toast fades in at its size, doesn't bump for a second message, and fades away. Off: Arc's
    /// spring, bump and shrink. It sprang whatever the setting said (design system audit, 21 Dec 2026).
    @MainActor
    private static func withReduceMotionAToastOnlyFades() {
        defer { ReduceMotion.force(nil) }
        for reduced in [false, true] {
            ReduceMotion.force(reduced)
            let state = "Reduce Motion \(reduced ? "on" : "off")", moved = reduced ? [] : ["transform.scale"]
            let window = offscreenWindow(width: 1280)
            let toast = ShinyToast()
            toast.show("Copied", page: page(window), in: window, colors: colors)
            // Its clock stands still while it is read: on a busy Mac a 0.2 s bump was over before the check came.
            pill(window).speed = 0
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            expect(pill(window).movingKeyPaths == moved, "\(state): coming in moves \(moved), got \(pill(window).movingKeyPaths)")
            expect(!(pill(window).animationKeys() ?? []).isEmpty, "\(state): it doesn't just appear")
            expect(pill(window).opacity == 1, "\(state): it is there")
            pill(window).removeAllAnimations()
            toast.show("Copied again", page: page(window), in: window, colors: colors)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            expect(pill(window).movingKeyPaths == moved, "\(state): a second message moves \(moved), got \(pill(window).movingKeyPaths)")
            pill(window).removeAllAnimations()
            let layer = pill(window)
            layer.speed = 1
            toast.dismiss()
            expect(layer.movingKeyPaths == moved, "\(state): going moves \(moved), got \(layer.movingKeyPaths)")
            expect(layer.animation(forKey: "fade") != nil, "\(state): it fades away")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            expect(!toast.isShown, "\(state): it is gone")
            window.close()
        }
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

    /// What isn't so yet gets up to 5 s to come true: a toast leaves its window when Core Animation says its fade ended,
    /// which on a busy CI runner took longer than the 0.4 s the tests wait.
    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        let end = Date().addingTimeInterval(5)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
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
