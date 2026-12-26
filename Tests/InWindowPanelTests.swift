import AppKit

/// Overlay panels drawn in their browser window (InWindowPanel, InWindowPanelRoster; #1927): with
/// CRA_FLAGS=sidebar=window the command bar, find bar and folder preview are drawn in the browser window, as Arc's are,
/// while the code that shows them still talks to their panels.
@main
enum InWindowPanelTests {
    private static var checks = 0

    /// A browser window as CraWindow takes overlay panels in. Its key state is the test's: a harness's window is never key.
    final class BrowserWindow: NSWindow, InWindowPanelHosting {
        lazy var inWindowPanels = InWindowPanelRoster(window: self)
        var key = true
        override var isKeyWindow: Bool { key }

        override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
            guard inWindowPanels.add(childWin) else { return super.addChildWindow(childWin, ordered: place) }
        }

        override func removeChildWindow(_ childWin: NSWindow) {
            guard inWindowPanels.remove(childWin) else { return super.removeChildWindow(childWin) }
        }

        override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
            inWindowPanels.makeFirstResponder(responder) { super.makeFirstResponder($0) }
        }
    }

    /// The page: a view that takes the keys.
    final class PageView: NSView {
        override var acceptsFirstResponder: Bool { true }
        /// Whether it was last told it has the focus (Chrome's page: becomeFirstResponder focuses it, resign blurs it).
        var focused = false
        override func becomeFirstResponder() -> Bool { focused = true; return true }
        override func resignFirstResponder() -> Bool { focused = false; return true }
    }

    final class Panel: InWindowPanel {
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        var clearRoom = false
        override var contentIsClearRoom: Bool { clearRoom }
        override var canBecomeKey: Bool { true }

        init() {
            super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
            content.addSubview(field)
            contentView = content
        }
    }

    /// Counts the key notifications a panel's delegate hears.
    final class KeyCounter {
        var became = 0, resigned = 0
        private var tokens: [Any] = []
        init(_ panel: NSWindow) {
            tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: nil) { [weak self] _ in
                self?.became += 1
            })
            tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: nil) { [weak self] _ in
                self?.resigned += 1
            })
        }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        drawnInTheWindow()
        showsAndHidesInPlace()
        followsTheAppsAppearance()
        reorderingKeepsItUp()
        aFreedPanelLeavesNothing()
        takesAndGivesBackTheKeys()
        aRenameTakesTheKeys()
        aClosedOverlayTakesNoKeys()
        bringsItsWindowForward()
        pressesGoToTheOverlay()
        aPressOnAViewThatTakesNoKeysTakesThem()
        clearRoomLetsClicksThrough()
        ownPanelsDrawnBesideIt()
        ownPanelsGoWhereItGoes()
        aPressThatResizesTheWindowTakesNoKeys()
        aPressInAWindowWithoutTheKeysStillCounts()
        anOrdinaryPanelElsewhere()
        windowsWhileAPeekIsOver()
        print("In-window panels: \(checks) checks passed")
    }

    @MainActor
    private static func browserWindow() -> (BrowserWindow, PageView) {
        let w = BrowserWindow(contentRect: NSRect(x: 200, y: 200, width: 800, height: 600), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let page = PageView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        w.contentView = NSView(frame: page.frame)
        w.contentView?.addSubview(page)
        w.orderFront(nil)
        _ = w.makeFirstResponder(page)
        return (w, page)
    }

    /// Lets the next turn happen: everything queued on the main queue so far has run when it returns, also on a busy
    /// machine, where 0.02 s alone can pass without a turn.
    private static func spin() {
        var turned = false
        DispatchQueue.main.async { turned = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        let end = Date().addingTimeInterval(5)
        while !turned, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(turned, "the main queue had its turn")
    }

    /// Added to the browser window, the panel is never a window on screen: its content is drawn in the window, where its
    /// frame is, and it is the window's child as before.
    @MainActor
    // promise: #1927
    private static func drawnInTheWindow() {
        let (w, _) = browserWindow()
        let panel = Panel()
        let content = panel.contentView
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        expect(panel.hosted, "the browser window takes the panel in")
        expect((w.childWindows ?? []).isEmpty, "as no child window: nothing of it can join a Space")
        expect(!CGWindowIsOnScreen(panel), "and its own window never goes on screen")
        expect(panel.content === content && content?.superview is InWindowPanelHost, "its content is drawn in the window")
        expect(panel.host?.superview === w.contentView, "over the window's content")
        expect(panel.host?.frame == NSRect(x: 250, y: 400, width: 300, height: 60), "where its frame is")
        expect(content?.frame == NSRect(x: 0, y: 0, width: 300, height: 60), "its content the panel's size, as in its own window")
        expect(panel.parent === w, "it is the window's child")
        expect(panel.isVisible, "and shown, as a child ordered in with its window")
        panel.setFrame(NSRect(x: w.frame.minX + 100, y: w.frame.minY + 300, width: 320, height: 80), display: true)
        expect(panel.host?.frame == NSRect(x: 100, y: 300, width: 320, height: 80), "a new frame moves it in the window")
        expect(content?.frame == NSRect(x: 0, y: 0, width: 320, height: 80), "and sizes its content")
        panel.setFrameOrigin(NSPoint(x: w.frame.minX + 120, y: w.frame.minY + 310))
        expect(panel.host?.frame.origin == NSPoint(x: 120, y: 310), "so does a new origin")
        panel.close()
        w.close()
    }

    @MainActor
    private static func showsAndHidesInPlace() {
        let (w, _) = browserWindow()
        let panel = Panel()
        w.addChildWindow(panel, ordered: .above)
        panel.orderOut(nil)
        expect(!panel.isVisible && panel.host?.isHidden == true, "orderOut hides it in the window")
        panel.orderFront(nil)
        expect(panel.isVisible && panel.host?.isHidden == false, "orderFront shows it again")
        panel.alphaValue = 0.4
        expect(panel.host?.alphaValue == 0.4, "its alpha is its drawing's")
        panel.appearance = NSAppearance(named: .darkAqua)
        expect(panel.host?.appearance?.name == .darkAqua, "and its appearance")
        w.orderOut(nil)
        expect(!panel.isVisible, "a hidden browser window hides it with it")
        w.orderFront(nil)
        panel.close()
        expect(panel.host?.superview == nil && !panel.hosted && panel.parent == nil, "closed, it leaves the window")
        w.close()
    }

    /// A panel with no appearance of its own looks as the app does, as its own window did, never as the browser window
    /// it is drawn in (a light space's window, the app dark: the folder preview stayed light).
    @MainActor
    private static func followsTheAppsAppearance() {
        let before = NSApp.appearance
        let (w, _) = browserWindow()
        w.appearance = NSAppearance(named: .aqua)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let panel = Panel()
        w.addChildWindow(panel, ordered: .above)
        expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "drawn in a light window, it is dark as the app is")
        NSApp.appearance = NSAppearance(named: .aqua)
        expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua, "and turns light with the app")
        w.appearance = NSAppearance(named: .darkAqua)
        expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua, "whatever the window's appearance")
        panel.appearance = NSAppearance(named: .darkAqua)
        expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "its own appearance comes first")
        NSApp.appearance = before
        panel.close()
        w.close()
    }

    /// Taken out and straight back in, to order it over its siblings, it stays up and keeps the keys; taken out and left
    /// out, it goes on the next turn, as a child window taken off its parent.
    @MainActor
    private static func reorderingKeepsItUp() {
        let (w, page) = browserWindow()
        let panel = Panel()
        w.addChildWindow(panel, ordered: .above)
        panel.makeKey()
        w.removeChildWindow(panel)
        expect(panel.parent == nil, "taken out, it is no longer the window's child")
        w.addChildWindow(panel, ordered: .above)
        spin()
        expect(panel.isVisible && panel.isKeyWindow, "put straight back, it stays up with the keys")
        w.removeChildWindow(panel)
        spin()
        expect(!panel.isVisible, "left out, it goes on the next turn")
        expect(w.firstResponder === page, "and the keys go back to the page")
        panel.close()
        w.close()
    }

    /// A panel freed while it is up (a Peek's address bar, its Peek closed by its page) takes what it drew with it.
    @MainActor
    // promise: #2372
    private static func aFreedPanelLeavesNothing() {
        let (w, _) = browserWindow()
        let before = w.contentView!.subviews.count
        weak var freed: Panel?
        autoreleasepool {
            let panel = Panel()
            panel.isReleasedWhenClosed = false
            w.addChildWindow(panel, ordered: .above)
            freed = panel
            expect(w.contentView!.subviews.count == before + 1, "it is drawn in the window")
        }
        spin()
        expect(freed == nil, "nothing keeps the panel")
        expect(w.contentView!.subviews.count == before, "and nothing of it stays in the window")
        w.close()
    }

    /// The panel takes the keys as its own window took them, and gives them back to what had them when it goes, as the
    /// browser window's own first responder came back when a key panel over it went. Its delegate hears both.
    @MainActor
    // promise: #1927
    private static func takesAndGivesBackTheKeys() {
        let (w, page) = browserWindow()
        let panel = Panel()
        let counter = KeyCounter(panel)
        w.addChildWindow(panel, ordered: .above)
        expect(!panel.isKeyWindow && counter.became == 0, "shown, it doesn't take the keys by itself")
        panel.makeKeyAndOrderFront(nil)
        expect(panel.isKeyWindow, "makeKeyAndOrderFront gives it the keys")
        expect(counter.became == 1, "and its delegate hears it became key")
        _ = panel.makeFirstResponder(panel.field)
        expect(panel.isKeyWindow && (panel.firstResponder as? NSTextView)?.delegate === panel.field,
               "its field has the keys, read from the panel as before")
        expect(counter.became == 1 && counter.resigned == 0, "moving the keys inside it is no change of key")
        w.key = false
        w.inWindowPanels.syncKeys()
        expect(!panel.isKeyWindow && counter.resigned == 1, "the browser window losing the keys takes them from it")
        w.key = true
        w.inWindowPanels.syncKeys()
        expect(panel.isKeyWindow && counter.became == 2, "and gives them back")
        let other = PageView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        w.contentView?.addSubview(other)
        _ = w.makeFirstResponder(other)
        expect(panel.isKeyWindow && w.firstResponder !== other && counter.resigned == 1,
               "a view of the window asking for the keys by itself (a page focusing as it loads) doesn't take them from it")
        _ = w.makeFirstResponder(nil)
        expect(panel.isKeyWindow && counter.resigned == 1, "nor does the window letting go of its own view (a page released, an edit ended)")
        _ = w.makeFirstResponder(other)
        _ = panel.makeFirstResponder(nil)
        expect(panel.isKeyWindow && panel.firstResponder === panel.host && counter.resigned == 1,
               "the panel ending its own field's edit keeps the keys, as a panel that was its own first responder")
        _ = panel.makeFirstResponder(panel.field)
        panel.field.placeholderAttributedString = NSAttributedString(string: "Search")
        spin()
        expect(panel.isKeyWindow && (panel.firstResponder as? NSTextView)?.delegate === panel.field && counter.resigned == 1,
               "its field restarting its edit (a new placeholder: AppKit takes the editor out and puts it back) keeps the keys")
        panel.orderOut(nil)
        expect(w.firstResponder === other && counter.resigned == 2, "going, it gives them to the view that asked meanwhile")
        panel.makeKeyAndOrderFront(nil)
        _ = panel.makeFirstResponder(panel.field)
        expect(panel.isKeyWindow && counter.became == 3, "back with the keys")
        w.inWindowPanels.isPage = { $0 is PageView }
        let loaded = PageView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        w.contentView?.addSubview(loaded)
        _ = w.makeFirstResponder(loaded)
        expect(panel.isKeyWindow && loaded.focused,
               "a page asking for the keys meanwhile (one that loaded) still hears it has the focus, as under the overlay's own window")
        clickOnPage(w) { _ = w.makeFirstResponder(page) }
        expect(!loaded.focused, "and hears it lost it when the keys go past it, to another view")
        expect(!panel.isKeyWindow && w.firstResponder === page && counter.resigned == 3, "a click on the page takes them: its delegate hears it")
        _ = w.makeFirstResponder(panel.field)
        expect(panel.isKeyWindow && counter.became == 4, "a click in its field takes them back")
        panel.orderOut(nil)
        expect(w.firstResponder === page, "going, it gives the keys back to the page")
        expect(counter.resigned == 4, "and its delegate hears it")
        panel.close()
        w.close()
    }

    /// A rename the person started (the split's Rename from its menu or a key, with the command bar filling the split's
    /// empty pane) takes the keys from an overlay that has them, as a click in the field would: before, the bar kept
    /// them, and the sidebar's field showed the name while every key went to the bar (component-snapshots,
    /// split-row-renaming, with the overlays drawn in the window by default).
    @MainActor
    // promise: #1927
    private static func aRenameTakesTheKeys() {
        let (w, _) = browserWindow()
        let panel = Panel()
        let counter = KeyCounter(panel)
        w.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        _ = panel.makeFirstResponder(panel.field)
        expect(panel.isKeyWindow, "the bar has the keys")
        let rename = NSTextField(frame: NSRect(x: 0, y: 500, width: 200, height: 24))
        w.contentView?.addSubview(rename)
        _ = w.makeFirstResponder(rename)
        expect(panel.isKeyWindow, "a field of the window asking by itself still doesn't take them")
        expect(w.makeFirstResponderTakingKeys(rename), "a rename gives the keys to its field")
        expect((w.firstResponder as? NSTextView)?.delegate === rename, "its field has them")
        expect(!panel.isKeyWindow && counter.resigned == 1, "the bar lost them, and its delegate hears it")
        panel.orderOut(nil)
        expect((w.firstResponder as? NSTextView)?.delegate === rename, "the bar going leaves them in the field")
        panel.close()
        w.close()
    }

    /// A press in the panel goes to it, past the browser window's own handling of presses; one beside it doesn't; one in
    /// a panel that ignores the mouse goes through it.
    @MainActor
    /// A view of an overlay that has closed doesn't take the window's keys: the ⌘T bar's field asks for them a turn after the
    /// bar opens, and a split's new page had closed the bar by then, so every key went to the hidden bar and ⌃⌘← moved no
    /// pane (split-keyboard, with the overlays drawn in the window by default).
    // promise: #1927
    private static func aClosedOverlayTakesNoKeys() {
        let (w, page) = browserWindow()
        let panel = Panel()
        w.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.orderOut(nil)
        expect(w.firstResponder === page, "closed, it gives the keys back to the page")
        let took = w.makeFirstResponder(panel.field)
        expect(!took && w.firstResponder === page, "its field asking for them afterwards doesn't take them from the page")
        panel.makeKeyAndOrderFront(nil)
        expect(w.makeFirstResponder(panel.field) && panel.isKeyWindow, "shown again, its field takes them")
        w.close()
    }

    /// makeKeyAndOrderFront brings the browser window forward with it, as a child window's brought its parent's group: ⌘N's
    /// window opens with its ⌘T bar, and it stayed behind a Little Window in front (little-window-screenshot-pick).
    @MainActor
    // promise: #1927
    private static func bringsItsWindowForward() {
        let (w, _) = browserWindow()
        let panel = Panel()
        w.addChildWindow(panel, ordered: .above)
        let other = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderFront(nil)
        expect(other.orderedIndex < w.orderedIndex, "another window is in front of the browser window")
        panel.makeKeyAndOrderFront(nil)
        expect(w.orderedIndex < other.orderedIndex, "the overlay shown with the keys brings its browser window in front of it")
        other.close()
        w.close()
    }

    @MainActor
    // promise: #1927
    private static func pressesGoToTheOverlay() {
        let (w, _) = browserWindow()
        let panel = Panel()
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        func press(_ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        expect(w.inWindowPanels.panel(taking: press(270, 420)) === panel, "a press on the overlay is the overlay's")
        expect(panel.owns(press(270, 420)), "the panel knows the press as its own")
        expect(panel.location(of: press(270, 420)) == NSPoint(x: 20, y: 20), "at its place in the panel")
        expect(w.inWindowPanels.panel(taking: press(100, 100)) == nil && !panel.owns(press(100, 100)), "a press beside it isn't")
        panel.ignoresMouseEvents = true
        expect(w.inWindowPanels.panel(taking: press(270, 420)) == nil, "a panel that ignores the mouse lets presses through")
        panel.ignoresMouseEvents = false
        panel.orderOut(nil)
        expect(w.inWindowPanels.panel(taking: press(270, 420)) == nil && !panel.owns(press(270, 420)), "and so does a hidden one")
        panel.makeKeyAndOrderFront(nil)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                   context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        expect(w.inWindowPanels.panel(taking: key) === panel, "with the keys, a key is the overlay's")
        let command = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber,
                                       context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
        expect(command.window === w && command.overlayOrWindow === panel,
               "and the app's shortcut watch sees the overlay's panel as its window, not the browser window's commands (⌘Z, ⌘←)")
        panel.orderOut(nil)
        expect(w.inWindowPanels.panel(taking: key) == nil, "gone, the keys are the window's again")
        expect(command.overlayOrWindow === w, "and a ⌘ key is the browser window's")
        panel.close()
        w.close()
    }

    /// A press outside the overlay with the keys takes them before it goes on, on a view that asks for none as well: a
    /// window or space with no tab, whose card is an empty page (#2278). The bar was its own window, which lost the keys to
    /// the press on the browser window; drawn in it, only a view that asked for them took them, and Arc's ⌘T bar stayed
    /// open over the empty card.
    @MainActor
    // promise: #2278
    private static func aPressOnAViewThatTakesNoKeysTakesThem() {
        let (w, page) = browserWindow()
        let empty = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        page.removeFromSuperview()
        w.contentView?.addSubview(empty)
        let panel = Panel()
        let counter = KeyCounter(panel)
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        _ = panel.makeFirstResponder(panel.field)
        func press(_ x: CGFloat, _ y: CGFloat, _ type: NSEvent.EventType = .leftMouseDown) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func pressed(_ e: NSEvent) {
            InWindowPanelRoster.debugCurrentEvent = e
            w.inWindowPanels.pressOutside(e)
            InWindowPanelRoster.debugCurrentEvent = nil
        }
        pressed(press(270, 420))
        expect(panel.isKeyWindow && counter.resigned == 0, "a press on the overlay leaves it the keys")
        pressed(press(100, 100, .leftMouseUp))
        expect(panel.isKeyWindow && counter.resigned == 0, "a release beside it is no press")
        pressed(press(100, 100))
        expect(!panel.isKeyWindow && counter.resigned == 1,
               "a press on the empty card beside it, a view that takes no keys, takes them: its delegate hears it before the press goes on (the bar closes)")
        spin()
        expect(counter.resigned == 1 && w.firstResponder === w, "once, and they stay with the window, as nothing under the press asked for them")
        pressed(press(100, 100))
        expect(counter.resigned == 1 && w.firstResponder === w, "with no overlay holding the keys, a press changes nothing")
        panel.close()
        w.close()
    }

    /// The folder preview's content is a clear margin round its card, for the shadow: clicks there go through, as they went
    /// through the clear pixels of its panel.
    @MainActor
    private static func clearRoomLetsClicksThrough() {
        let (w, _) = browserWindow()
        let panel = Panel()
        panel.clearRoom = true
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        func press(_ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        expect(w.inWindowPanels.panel(taking: press(500, 450)) == nil, "a press on the clear margin goes through")
        expect(w.inWindowPanels.panel(taking: press(270, 420)) === panel, "one on the card is the overlay's")
        panel.clearRoom = false
        expect(w.inWindowPanels.panel(taking: press(500, 450)) === panel, "a panel whose content is the overlay takes all of it")
        panel.close()
        w.close()
    }

    /// The command bar's shadow and glow are panels of the bar's own: drawn in the browser window too, just under the bar.
    @MainActor
    private static func ownPanelsDrawnBesideIt() {
        let (w, _) = browserWindow()
        let bar = Panel()
        let other = Panel()
        let shadow = Panel()
        shadow.ignoresMouseEvents = true
        w.addChildWindow(other, ordered: .above)
        w.addChildWindow(bar, ordered: .above)
        bar.addChildWindow(shadow, ordered: .below)
        expect(shadow.hosted && shadow.host?.superview === w.contentView, "the bar's own panel is drawn in the window")
        expect(shadow.isDrawnBelow(bar) && other.isDrawnBelow(shadow), "just under the bar, over what was there before")
        expect(shadow.parent === bar, "the bar's child, as before")
        bar.removeChildWindow(shadow)
        shadow.orderOut(nil)
        expect(!shadow.isVisible && shadow.parent == nil, "taken off the bar, it goes")
        expect(bar.isVisible, "the bar stays")
        for p in [bar, other, shadow] { p.close() }
        w.close()
    }

    /// The bar's shadow goes where the bar goes, as a child window goes with its parent: while the window is resized the bar
    /// moves without changing size, so nothing lays it out, and its shadow stayed behind until the resize ended.
    @MainActor
    // promise: #2747
    private static func ownPanelsGoWhereItGoes() {
        let (w, _) = browserWindow()
        let bar = Panel()
        let shadow = Panel()
        bar.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 300, width: 300, height: 60), display: false)
        w.addChildWindow(bar, ordered: .above)
        shadow.setFrame(bar.frame.insetBy(dx: -50, dy: -50), display: false)
        bar.addChildWindow(shadow, ordered: .below)
        func round(_ what: String) {
            expect(shadow.frame == bar.frame.insetBy(dx: -50, dy: -50), "\(what), the shadow's frame is round the bar's: \(shadow.frame), \(bar.frame)")
            let b = bar.host?.frame ?? .zero, s = shadow.host?.frame ?? .zero
            expect(s == b.insetBy(dx: -50, dy: -50), "\(what), it is drawn round the bar: \(s), \(b)")
        }
        round("shown")
        // The window grows to the right: the bar moves to its new middle, its size unchanged.
        w.setFrame(NSRect(x: w.frame.minX, y: w.frame.minY, width: w.frame.width + 200, height: w.frame.height), display: false)
        bar.setFrame(bar.frame.offsetBy(dx: 100, dy: 0), display: true)
        round("the window resized by its right edge")
        // By its left and bottom edges, so that the bar stays where it is on the screen: only its place in the window changes.
        w.setFrame(NSRect(x: w.frame.minX - 80, y: w.frame.minY - 40, width: w.frame.width + 80, height: w.frame.height + 40), display: false)
        bar.setFrame(bar.frame, display: true)
        round("the window resized under a bar that stays")
        bar.setFrameOrigin(NSPoint(x: bar.frame.minX - 30, y: bar.frame.minY + 20))
        round("moved")
        let last = shadow.frame
        bar.removeChildWindow(shadow)
        bar.setFrameOrigin(NSPoint(x: bar.frame.minX + 10, y: bar.frame.minY))
        expect(shadow.frame == last, "taken off the bar, it no longer follows")
        for p in [bar, shadow] { p.close() }
        w.close()
    }

    /// A press on the window's edge resizes it: the overlay with the keys keeps them, so the ⌘T bar stays open, as Arc's.
    @MainActor
    // promise: #2747
    private static func aPressThatResizesTheWindowTakesNoKeys() {
        let (w, _) = browserWindow()
        w.inWindowPanels.startsResize = { $0.locationInWindow.x > 796 }
        let panel = Panel()
        let counter = KeyCounter(panel)
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        _ = panel.makeFirstResponder(panel.field)
        func press(_ x: CGFloat) {
            let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: 100), modifierFlags: [], timestamp: 0,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            InWindowPanelRoster.debugCurrentEvent = e
            w.inWindowPanels.pressOutside(e)
            InWindowPanelRoster.debugCurrentEvent = nil
        }
        press(799)
        expect(panel.isKeyWindow && counter.resigned == 0, "a press on the window's edge, which resizes it, leaves the overlay the keys")
        press(700)
        expect(!panel.isKeyWindow && counter.resigned == 1, "a press inside the window takes them")
        panel.close()
        w.close()
    }

    /// The browser window itself wasn't key, though Cra was in front: the overlay in it never had the keys to lose, so a press
    /// beside it told its delegate nothing and the ⌘T bar stayed open, for that press and every later one (#2849).
    @MainActor
    // promise: #2849
    private static func aPressInAWindowWithoutTheKeysStillCounts() {
        let (w, _) = browserWindow()
        w.key = false
        let panel = Panel()
        let counter = KeyCounter(panel)
        panel.setFrame(NSRect(x: w.frame.minX + 250, y: w.frame.minY + 400, width: 300, height: 60), display: false)
        w.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        _ = panel.makeFirstResponder(panel.field)
        expect(!panel.isKeyWindow && counter.became == 0, "in a window that isn't key the overlay isn't either")
        func press(_ x: CGFloat, _ y: CGFloat) {
            let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            InWindowPanelRoster.debugCurrentEvent = e
            w.inWindowPanels.pressOutside(e)
            InWindowPanelRoster.debugCurrentEvent = nil
        }
        press(100, 100)
        expect(counter.resigned == 1, "a press beside it is told to its delegate all the same (the bar closes)")
        press(100, 100)
        expect(counter.resigned == 1, "once")
        panel.close()
        w.close()
    }

    /// A panel no browser window took in (a Little window's command bar, the default sidebar=panels) is a panel as ever.
    @MainActor
    private static func anOrdinaryPanelElsewhere() {
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderFront(nil)
        let panel = Panel()
        other.addChildWindow(panel, ordered: .above)
        expect(!panel.hosted && panel.host == nil, "a window that isn't a browser window adds it as its child window")
        expect(other.childWindows?.contains(panel) == true && panel.parent === other, "as AppKit does")
        expect(panel.content === panel.contentView, "with its content in its own window")
        other.removeChildWindow(panel)
        panel.orderOut(nil)
        expect(!panel.isVisible, "and orders out as a window")
        panel.close()
        other.close()
    }

    /// A Peek is still a window over the browser window: an overlay opened meanwhile is a child window again, its content
    /// back in its own window, so the ⌘T bar opened from the Peek stays over it (#379). Opened once the Peek is gone, it is
    /// drawn in the window again.
    @MainActor
    // promise: #1927
    private static func windowsWhileAPeekIsOver() {
        let (w, page) = browserWindow()
        let panel = Panel()
        let content = panel.contentView
        w.addChildWindow(panel, ordered: .above)
        expect(panel.hosted, "without a Peek the panel is drawn in the window")
        panel.makeKeyAndOrderFront(nil)
        w.removeChildWindow(panel)
        panel.orderOut(nil)
        var peek = true
        w.inWindowPanels.drawsOverlays = { !peek }
        w.addChildWindow(panel, ordered: .above)
        expect(!panel.hosted && panel.host?.superview == nil, "with a Peek over the window it is not drawn in it")
        expect(w.childWindows?.contains(panel) == true && panel.parent === w, "but its child window, as before")
        expect(panel.contentView === content && content?.window === panel, "its content back in its own window")
        expect(w.firstResponder === page, "and the page kept its keys")
        w.removeChildWindow(panel)
        panel.orderOut(nil)
        peek = false
        w.addChildWindow(panel, ordered: .above)
        expect(panel.hosted && panel.content === content && content?.window === w, "the Peek gone, it is drawn in the window again")
        expect((w.childWindows ?? []).isEmpty, "with no child window")
        panel.close()
        w.close()
    }

    /// Runs `body` while a press on the page at the window's bottom left is the current event, as AppKit's own click does.
    @MainActor
    private static func clickOnPage(_ w: NSWindow, _ body: () -> Void) {
        let press = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: 0,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        InWindowPanelRoster.debugCurrentEvent = press
        body()
        InWindowPanelRoster.debugCurrentEvent = nil
    }

    private static func CGWindowIsOnScreen(_ w: NSWindow) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.windowNumber)) as? [[String: Any]]
        return (info?.first?[kCGWindowIsOnscreen as String] as? Bool) == true
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        checks += 1
    }
}
