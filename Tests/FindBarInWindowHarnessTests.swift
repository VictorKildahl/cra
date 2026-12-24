import AppKit

/// The find bar drawn in the browser window (CRA_FLAGS=sidebar=window, #1927): the production FindBarPanel, FindBarView and
/// PeekInWindowHost. The panel stays for its callers and answers for the bar in the window; with the setting off it is the
/// bar's own window, as ever.
@MainActor
enum FindBarInWindowHarnessTests {
    private static var checks = 0

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    private static func turn(_ seconds: Double = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Until a slide is there: a busy CI Mac took longer than one turn to start it.
    private static func turn(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { turn(0.02) }
    }

    /// A page: it takes the keys.
    private final class Page: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private static func browserWindow() -> (window: NSWindow, page: Page) {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 800, height: 600), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = Page(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = NSView(frame: page.frame)
        window.contentView!.addSubview(page)
        window.orderBack(nil)
        return (window, page)
    }

    private static func bar(_ overlay: OverlayState, at frame: NSRect) -> (panel: FindBarPanel, view: FindBarView) {
        let panel = FindBarPanel(), view = FindBarView(overlay: overlay, onFind: { _, _ in }, onClose: {})
        panel.setFrame(frame, display: false)
        view.frame = panel.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        panel.contentView!.addSubview(view)
        return (panel, view)
    }

    static func run() {
        ownWindow()
        FloatingSidebarController.inWindow = true
        inBrowserWindow()
        peekUnderTheBar()
        inPeeksCard()
        FloatingSidebarController.inWindow = false
        print("Find bar in the window: \(checks) checks passed")
    }

    /// The setting off.
    private static func ownWindow() {
        let (window, _) = browserWindow()
        let overlay = OverlayState()
        let (panel, _) = bar(overlay, at: NSRect(x: -3600, y: -3500, width: 300, height: 32))
        panel.draw(in: window)
        expect(panel.inWindowHost == nil && panel.drawnIn === panel, "with the setting off the bar keeps its window")
        panel.attach(to: window)
        expect(panel.parent === window && panel.hangs(on: window) && panel.ownWindowShows, "a child of the browser window")
        panel.attach(to: window)
        expect(window.childWindows?.count == 1, "attached once")
        expect(panel.followWindow() == nil, "AppKit moves a child window itself")
        expect(!panel.holdsFirstResponder, "its keys are its window's, not key here")
        // The crash this slide had through AppKit's proxy shows in sidebar-dock-floating and sidebar-slide, not here.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.05
            panel.slide(to: NSRect(x: -3500, y: -3500, width: 300, height: 32))
        }
        turn { panel.frame.minX == -3500 }
        expect(panel.frame.minX == -3500, "the bar slides in its own window: \(panel.frame)")
        panel.detach()
        expect(panel.parent == nil && !panel.ownWindowShows, "and goes")
        window.close()
    }

    /// The ⌘T bar's view stays in the window once it has been open. A Peek opened later goes in under it, as it is drawn;
    /// it went in over it, and the hidden sidebar, which goes in under the bar, was then under the Peek for clicks.
    // promise: #2594
    private static func peekUnderTheBar() {
        let (window, _) = browserWindow()
        let root = window.contentView!
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.zPosition = 1000
        root.addSubview(bar)
        let peek = NSPanel(contentRect: NSRect(x: -3900, y: -3900, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        let card = PeekInWindowHost(NSView(), level: .card, panel: peek), dim = PeekInWindowHost(NSView(), level: .dim, panel: peek)
        card.attach(to: window)
        dim.attach(to: window)
        let order = root.subviews.suffix(3)
        expect(order.elementsEqual([dim, card, bar], by: ===), "a Peek's click catcher, its card, then the bar already there: \(order)")
        window.close()
    }

    private static func inBrowserWindow() {
        let (window, page) = browserWindow()
        let overlay = OverlayState()
        let (panel, view) = bar(overlay, at: NSRect(x: -3600, y: -3500, width: 300, height: 32))
        let content = panel.contentView
        panel.draw(in: window)
        panel.draw(in: window)
        guard let host = panel.inWindowHost else { expect(false, "the bar has a host view"); return }
        expect(panel.drawnIn === window && panel.contentView === content && host.content === content, "its content is in the host")
        expect(!panel.isVisible && panel.parent == nil && host.onScreen == nil, "in no window before it is attached")

        // One over it (a Peek's) and the floating sidebar's, there first.
        let peek = NSPanel(contentRect: NSRect(x: -3900, y: -3900, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        let card = PeekInWindowHost(NSView(), level: .card, panel: peek), sidebar = FloatingSidebarInWindowHost()
        window.contentView!.addSubview(sidebar)
        card.attach(to: window)
        panel.attach(to: window)
        let order = window.contentView!.subviews
        expect(order.firstIndex(of: host)! < order.firstIndex(of: card)! && order.firstIndex(of: card)! < order.firstIndex(of: sidebar)!,
               "the page's bar is under a Peek, and both under the sidebar")
        expect(host.layer!.zPosition < card.layer!.zPosition, "in their layers too")
        expect(card.frame == NSRect(x: 100, y: 100, width: 600, height: 400), "a host is at its panel's frame: \(card.frame)")
        card.removeFromSuperview()

        panel.orderFront(nil)
        expect(panel.isVisible && !panel.ownWindowShows && panel.parent === window && panel.hangs(on: window), "shown, with no window of its own")
        expect(host.frame == NSRect(x: 400, y: 500, width: 300, height: 32), "the bar is where its panel would be: \(host.frame)")
        panel.setFrame(NSRect(x: -3700, y: -3500, width: 300, height: 32), display: false)
        expect(host.frame.minX == 300 && host.onScreen == panel.frame, "and follows its frame")

        // The keys: the field has them when Find asks, and the page's press takes them.
        overlay.findVisible = true
        turn()
        window.makeFirstResponder(page)
        expect(!panel.holdsFirstResponder && panel.firstResponder == nil && !panel.isKeyWindow, "the page has the window's keys")
        overlay.findQuery = "row"
        panel.makeKey()
        expect(panel.holdsFirstResponder && panel.firstResponder === window.firstResponder, "⌘F gives them to the bar at once")
        expect((window.firstResponder as? NSTextView)?.string == "row", "with the last search in it")
        let editor = NSTextView(), tab = #selector(NSResponder.insertTab(_:))
        _ = view.control(NSTextField(), textView: editor, doCommandBy: tab)
        expect(panel.holdsFirstResponder, "Tab doesn't leave the bar for the page")
        panel.makeKeyAndOrderFront(nil)
        expect(panel.holdsFirstResponder && !panel.ownWindowShows, "asked again, the same")

        // Its shadow is its layer's here, and none of it lies under the card.
        view.layoutSubtreeIfNeeded()
        view.layout()
        let look = view.lookReadout(corner: "")
        expect(look.hasPrefix("panelShadow=0 layerShadow=1") && look.contains("under=0"), "the bar draws its own shadow, round the card: \(look)")

        // Clicks: the bar's are its own, and none while its panel lets them through.
        let over = NSPoint(x: host.frame.midX, y: host.frame.midY)
        expect(window.contentView!.hitTest(over)?.isDescendant(of: host) == true, "a click on the bar is the bar's")
        panel.ignoresMouseEvents = true
        expect(window.contentView!.hitTest(over) === page, "and the page's while the panel lets it through")
        panel.ignoresMouseEvents = false
        expect(host.nonWebContentView() && !card.nonWebContentView() && !host.mouseDownCanMoveWindow && !host.acceptsFirstResponder && card.acceptsFirstResponder,
               "the pointer over the bar isn't the page's; over a Peek's card it is")

        // The window moves, and the bar with it.
        window.setFrameOrigin(NSPoint(x: -3990, y: -3980))
        expect(panel.followWindow() == NSPoint(x: 10, y: 20), "the panel hears how far")
        expect(panel.frame == NSRect(x: -3690, y: -3480, width: 300, height: 32) && host.frame.minX == 300, "and the bar stays put in the window")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.05
            panel.slide(to: NSRect(x: -3590, y: -3480, width: 300, height: 32))
        }
        turn { host.frame.minX == 400 }
        expect(panel.frame.minX == -3590 && host.frame.minX == 400, "the bar slides in the window: \(host.frame)")

        panel.appearance = NSAppearance(named: .darkAqua)
        expect(host.appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, "the bar looks as its panel would")

        panel.detach()
        expect(host.superview == nil && !panel.isVisible && panel.parent == nil, "gone with Esc")
        window.close()
    }

    private static func inPeeksCard() {
        let (window, _) = browserWindow()
        let peek = LittleWindow(contentRect: NSRect(x: -3900, y: -3900, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        let (early, _) = bar(OverlayState(), at: .zero)
        early.draw(in: peek)
        expect(early.inWindowHost == nil, "a Peek in a window of its own has its bar in one too")
        let page = Page(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), card = PeekInWindowHost(page, level: .card, panel: peek)
        peek.host = card
        peek.browserWindow = window
        card.attach(to: window)
        let (panel, view) = bar(OverlayState(), at: NSRect(x: -3650, y: -3540, width: 300, height: 32))
        panel.draw(in: peek)
        panel.attach(to: peek)
        panel.attach(to: peek)
        expect(panel.inWindowHost?.superview === card && panel.drawnIn === window, "a Peek's bar is in its card")
        expect(panel.inWindowHost?.frame == NSRect(x: 250, y: 360, width: 300, height: 32), "at its frame there: \(panel.inWindowHost?.frame ?? .zero)")
        expect(panel.hangs(on: peek), "and is the Peek's")
        expect(peek.holds(view) && !window.holds(NSView()) && window.holds(page), "the Peek holds it")
        expect(PeekInWindowHost.around(view) === panel.inWindowHost && PeekInWindowHost.around(page) === card && PeekInWindowHost.around(window.contentView) == nil,
               "each view knows its host")
        // A menu of the Peek's is the browser window's child, kept as the Peek's.
        let menu = NSPanel(contentRect: NSRect(x: -3800, y: -3800, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: false)
        window.addChildWindow(menu, ordered: .above)
        PeekChildWindows.set(peek, for: menu)
        expect(menu.hangs(on: peek) && PeekChildWindows.owner(of: menu) === peek, "a Peek's menu is the Peek's")
        PeekChildWindows.set(nil, for: menu)
        expect(!menu.hangs(on: peek) && menu.hangs(on: window), "or the window's")
        window.removeChildWindow(menu)
        window.close()
    }
}
