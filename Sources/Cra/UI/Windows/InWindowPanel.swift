import AppKit

/// An overlay panel the browser window can draw inside itself (#1927): with CRA_FLAGS=sidebar=window, Arc's one window
/// draws its command bar, find bar and folder preview in the browser window, not in windows of their own, so Cra's
/// do too. Nothing of them is then ever ordered in: no window of theirs can join a Space or outlive its browser window.
///
/// The panel stays the overlay's model, so the code that shows it is unchanged: its frame, its delegate, whether it is
/// visible or has the keys, read as before. Its content moves into an InWindowPanelHost in the browser window's content,
/// where the panel's frame is. A browser window takes a panel in through `addChildWindow` (CraWindow); a panel never
/// added to one (a Little window's, the default `sidebar=panels`) is an ordinary panel, and every override below goes
/// straight to NSPanel.
class InWindowPanel: NSPanel {
    /// The browser window the panel is drawn in, once one took it in.
    private(set) weak var hostWindow: NSWindow?
    /// Whether it is that window's child now (`parent`).
    private var attached = false
    /// The view in the browser window that holds the panel's content, once it has been in one.
    private(set) var host: InWindowPanelHost?
    /// Whether the panel is drawn in a browser window now (shown or not).
    var hosted: Bool { hostWindow != nil }
    private var shown = false
    /// What had the browser window's keys before the panel took them, given back when it lets them go, as the browser
    /// window's own first responder came back when a key panel over it went.
    private weak var returnResponder: NSResponder?
    /// Whether the panel had the keys when the browser window last said (InWindowPanelRoster.syncKeys).
    var hadKeys = false

    /// The overlay's content, wherever it is drawn.
    var content: NSView? { host?.subviews.first ?? contentView }

    /// The panel this one is a child of, drawn beside it (`addChildWindow` on a hosted panel).
    private(set) weak var ownerPanel: InWindowPanel?
    /// The panels drawn beside this one, as its child windows were (`addChildWindow`).
    private let ownPanels = NSHashTable<InWindowPanel>.weakObjects()

    /// The browser window takes the panel in (CraWindow.addChildWindow), over everything drawn there, or just under or
    /// over the panel `next` names.
    func adopt(by window: NSWindow, next: (InWindowPanel, NSWindow.OrderingMode)? = nil) {
        guard let contentRoot = window.contentView else { return }
        hostWindow = window
        ownerPanel = next?.0
        next?.0.ownPanels.add(self)
        attached = true
        let h = host ?? InWindowPanelHost(panel: self)
        host = h
        if !contentHosted, let c = super.contentView {
            super.contentView = NSView(frame: c.frame)
            c.frame = NSRect(origin: .zero, size: frame.size)
            c.autoresizingMask = [.width, .height]
            h.addSubview(c)
            contentHosted = true
        }
        syncHostAppearance()
        if appAppearance == nil {
            appAppearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncHostAppearance() }
            }
        }
        h.alphaValue = super.alphaValue
        h.hasShadow = hostDrawsShadow
        if let (other, place) = next, let o = other.host, o.superview === contentRoot {
            if h.superview !== contentRoot || (place == .below) != isDrawnBelow(other) {
                contentRoot.addSubview(h, positioned: place == .below ? .below : .above, relativeTo: o)
            }
        } else if h.superview !== contentRoot {
            contentRoot.addSubview(h, positioned: .above, relativeTo: nil)
        }
        syncHost()
        setShown(true)
    }

    /// A panel freed while it is drawn in a browser window takes its content with it: only the panel can hide the host,
    /// which stayed on screen for good, clicks going through it (#2372).
    deinit {
        guard let host, host.superview != nil else { return }
        MainActor.assumeIsolated { host.removeFromSuperview() }
    }

    /// Whether the panel's content is in its host, not in its own window.
    private var contentHosted = false

    /// Follows the app's appearance for a panel that has none of its own.
    private var appAppearance: NSKeyValueObservation?

    /// The host takes the appearance the panel's own window had: its own, else the app's, never the browser window's
    /// (a space's light or dark theme), which the panel was never under.
    private func syncHostAppearance() {
        guard let h = host else { return }
        let a = super.appearance ?? NSApp.effectiveAppearance
        if h.appearance !== a { h.appearance = a }
    }

    /// The panel is a window of its own again, its content back in it (a browser window with a Peek over it, which is a
    /// window, adds its overlays as child windows so they stay over the Peek, #379). Taken in again later, it is drawn there again.
    func leaveWindow() {
        guard hosted else { return }
        setShown(false)
        host?.removeFromSuperview()
        if contentHosted, let c = host?.subviews.first {
            c.removeFromSuperview()
            super.contentView = c
            contentHosted = false
        }
        hostWindow = nil
        attached = false
        ownerPanel = nil
        hadKeys = false
    }

    /// The browser window lets the panel go (CraWindow.removeChildWindow). A panel taken out and put straight back, to
    /// order it over its siblings, keeps its keys: it goes from the screen only if it is still out on the next turn.
    func release() {
        guard attached else { return }
        attached = false
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.attached else { return }
            self.setShown(false)
        }
    }

    private func setShown(_ on: Bool) {
        guard let h = host, let window = hostWindow else { return }
        let hadKeys = shown && ownsResponder(window.firstResponder)
        shown = on
        if !on, hadKeys {
            // The keys go back where they were, as when the panel left the screen with them.
            let back = returnResponder.flatMap { r -> NSResponder? in
                guard let v = r as? NSView else { return r }
                return v.window === window && !v.isDescendant(of: h) ? v : nil
            }
            window.makeFirstResponder(back)
        }
        h.isHidden = !on
        (window as? InWindowPanelHosting)?.inWindowPanels.syncKeys()
    }

    /// The browser window's keys came into the panel's content from `responder` (CraWindow.makeFirstResponder).
    func keysCame(from responder: NSResponder?) {
        if !ownsResponder(responder) { returnResponder = responder }
    }

    /// Where the panel's frame is, in the browser window's content.
    func syncHost() {
        guard let window = hostWindow, let h = host, let root = window.contentView, h.superview === root else { return }
        let f = root.convert(window.convertFromScreen(super.frame), from: nil)
        // The content is the host's size, as a content view is its window's. Not by autoresizing: the content took the
        // panel's size while the host was still empty, and growing the host to that size grew the content by as much.
        let content = contentHosted ? h.subviews.first : nil
        guard h.frame != f || content.map({ $0.frame != NSRect(origin: .zero, size: f.size) }) == true else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        h.frame = f
        if let c = content, c.frame != h.bounds { c.frame = h.bounds }
        CATransaction.commit()
    }

    /// Whether this responder is the panel's: a view in its content (a field's editor included).
    func ownsResponder(_ r: NSResponder?) -> Bool {
        guard let h = host, let v = r as? NSView else { return false }
        return v.isDescendant(of: h)
    }

    /// Whether a mouse event happened in the panel: on its own window, or in the browser window over its content.
    func owns(_ event: NSEvent) -> Bool {
        guard hosted, shown, let h = host, let w = event.window, w === hostWindow else { return event.window === self }
        let p = h.convert(event.locationInWindow, from: nil)
        return h.bounds.contains(p)
    }

    /// A mouse event's place in the panel's content, as `locationInWindow` gave it on the panel's own window.
    func location(of event: NSEvent) -> NSPoint {
        guard hosted, let h = host, event.window === hostWindow else { return event.locationInWindow }
        return h.convert(event.locationInWindow, from: nil)
    }

    /// Whether this panel's content is drawn under `other`'s, both in the same browser window.
    func isDrawnBelow(_ other: NSWindow) -> Bool {
        guard let h = host, let o = (other as? InWindowPanel)?.host, let root = h.superview, o.superview === root,
              let a = root.subviews.firstIndex(of: h), let b = root.subviews.firstIndex(of: o) else { return false }
        return a < b
    }

    /// A key the panel took as it arrived (CommandBarPanel's ⌥⌘⌫). True when it used it.
    func takesHostedKey(_ event: NSEvent) -> Bool { false }

    /// Whether the browser window draws the panel's window-server shadow round its content. The find bar draws its own.
    var hostDrawsShadow: Bool { hasShadow }

    /// Whether the content view itself is clear room around what it holds (the folder preview's shadow margin), which
    /// clicks go through as they went through a clear panel's empty pixels. False: the content view is the overlay.
    var contentIsClearRoom: Bool { false }

    // MARK: NSWindow, while hosted

    /// A panel of this panel's own (the command bar's shadow and glow) is drawn in the browser window too, just under or
    /// over this one.
    override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
        guard hosted, let window = hostWindow, let child = childWin as? InWindowPanel else {
            (childWin as? InWindowPanel)?.leaveWindow()
            return super.addChildWindow(childWin, ordered: place)
        }
        child.adopt(by: window, next: place == .below ? (self, .below) : (self, .above))
    }

    override func removeChildWindow(_ childWin: NSWindow) {
        guard let child = childWin as? InWindowPanel, child.hosted, child.ownerPanel === self else { return super.removeChildWindow(childWin) }
        child.release()
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        guard hosted else { return super.order(place, relativeTo: otherWin) }
        setShown(place != .out)
    }

    // Shown, the overlay brings its browser window forward, as a child window brought its parent's whole group: ⌘N's window
    // opens with its ⌘T bar, and it stayed behind a Little Window in front.
    override func orderFront(_ sender: Any?) {
        guard hosted else { return super.orderFront(sender) }
        setShown(true)
        hostWindow?.orderFront(sender)
    }

    override func orderFrontRegardless() {
        guard hosted else { return super.orderFrontRegardless() }
        setShown(true)
        hostWindow?.orderFrontRegardless()
    }

    override func orderOut(_ sender: Any?) {
        guard hosted else { return super.orderOut(sender) }
        setShown(false)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        guard hosted else { return super.makeKeyAndOrderFront(sender) }
        setShown(true)
        hostWindow?.orderFront(sender)
        makeKey()
    }

    override func makeKey() {
        guard hosted, let window = hostWindow else { return super.makeKey() }
        if !ownsResponder(window.firstResponder) { returnResponder = window.firstResponder }
        if !window.isKeyWindow { window.makeKey() }
        if !ownsResponder(window.firstResponder) {
            let first = initialFirstResponder ?? content?.nextValidKeyView ?? content
            window.makeFirstResponder(first)
        }
        (window as? InWindowPanelHosting)?.inWindowPanels.syncKeys()
    }

    override func close() {
        guard hosted else { return super.close() }
        setShown(false)
        host?.removeFromSuperview()
        hostWindow = nil
        attached = false
    }

    override var isVisible: Bool {
        guard hosted else { return super.isVisible }
        return shown && hostWindow?.isVisible == true
    }

    override var isKeyWindow: Bool {
        guard hosted, let window = hostWindow else { return super.isKeyWindow }
        return shown && window.isKeyWindow && ownsResponder(window.firstResponder)
    }

    override var firstResponder: NSResponder? {
        guard hosted, let window = hostWindow else { return super.firstResponder }
        return ownsResponder(window.firstResponder) ? window.firstResponder : nil
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard hosted, let window = hostWindow else { return super.makeFirstResponder(responder) }
        if !ownsResponder(window.firstResponder) { returnResponder = window.firstResponder }
        // nil (a field ending its edit) or the panel itself: the panel was its own first responder then, still key. Here
        // its host is, which hands keys on to it.
        let made = window.makeFirstResponder(responder == nil || responder === self ? host : responder)
        (window as? InWindowPanelHosting)?.inWindowPanels.syncKeys()
        return made
    }

    override var parent: NSWindow? {
        get { hosted ? (attached ? ownerPanel ?? hostWindow : nil) : super.parent }
        set { super.parent = newValue }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        let old = super.frame.origin
        super.setFrame(frameRect, display: flag && !hosted)
        syncHost()
        moveOwnPanels(from: old)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        let old = super.frame.origin
        super.setFrame(frameRect, display: displayFlag && !hosted, animate: animateFlag && !hosted)
        syncHost()
        moveOwnPanels(from: old)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        let old = super.frame.origin
        super.setFrameOrigin(point)
        syncHost()
        moveOwnPanels(from: old)
    }

    /// The panels beside this one go where it goes, as AppKit moves a window's child windows. Drawn in the browser window
    /// they aren't windows, and the ⌘T bar's shadow stayed behind while the window was resized: the bar moved without
    /// changing size, so it was never laid out, which is when it places its shadow (#2747).
    private func moveOwnPanels(from old: NSPoint) {
        guard hosted else { return }
        let to = super.frame.origin
        for panel in ownPanels.allObjects where panel.ownerPanel === self && panel.attached {
            panel.setFrameOrigin(NSPoint(x: panel.frame.minX + to.x - old.x, y: panel.frame.minY + to.y - old.y))
        }
    }

    override var alphaValue: CGFloat {
        get { super.alphaValue }
        set {
            super.alphaValue = newValue
            host?.alphaValue = newValue
        }
    }

    override var appearance: NSAppearance? {
        get { super.appearance }
        set {
            super.appearance = newValue
            syncHostAppearance()
        }
    }

    override var effectiveAppearance: NSAppearance { host?.effectiveAppearance ?? super.effectiveAppearance }
}

/// An InWindowPanel's content, drawn in its browser window over the page and the sidebar. Clicks reach it only while
/// its panel takes them, and never its clear room around the content, as a click on a clear pixel of a panel went
/// through it.
final class InWindowPanelHost: NSView {
    weak var panel: InWindowPanel?

    init(panel: InWindowPanel) {
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        // Over the page and the floating sidebar (FloatingSidebarInWindowHost, 900).
        layer?.zPosition = 1000
    }

    required init?(coder: NSCoder) { nil }

    /// A panel's window-server shadow, drawn: from its content's shape.
    var hasShadow = false {
        didSet {
            guard hasShadow != oldValue || layer?.shadowOpacity == 0 else { return }
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = hasShadow ? 0.28 : 0
            layer?.shadowRadius = 12
            layer?.shadowOffset = CGSize(width: 0, height: -5)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let panel, !panel.ignoresMouseEvents, !isHidden else { return nil }
        let hit = super.hitTest(point)
        if hit === self { return nil }
        return hit === subviews.first && panel.contentIsClearRoom ? nil : hit
    }

    override var isOpaque: Bool { false }

    /// It stands in for its panel as first responder (InWindowPanel.makeFirstResponder(nil)); never a stop of the key
    /// view loop.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    /// Esc and keys nothing in the content used went to the panel, never to the browser window under it (whose Esc
    /// leaves full screen or the Library).
    override func cancelOperation(_ sender: Any?) {
        guard let panel else { return super.cancelOperation(sender) }
        panel.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        guard let panel else { return super.keyDown(with: event) }
        panel.keyDown(with: event)
    }
}

extension NSEvent {
    /// The window the event went to before overlays could be drawn in their browser window (#1927): the overlay's panel
    /// when one drawn in the event's window has the keys (a key) or is under it (a press), else that window. Code that
    /// tells a key typed in an overlay from one typed in the browser window (the app's shortcut watch) reads this.
    @MainActor var overlayOrWindow: NSWindow? {
        guard let w = window else { return nil }
        return (w as? InWindowPanelHosting)?.inWindowPanels.panel(taking: self) ?? w
    }
}

extension NSView {
    /// The in-window panel this view is drawn in, if any.
    var inWindowPanel: InWindowPanel? {
        var v: NSView? = self
        while let s = v {
            if let host = s as? InWindowPanelHost { return host.panel }
            v = s.superview
        }
        return nil
    }
}

/// A window that draws InWindowPanels in itself (CraWindow, a harness's window).
@MainActor protocol InWindowPanelHosting: NSWindow {
    var inWindowPanels: InWindowPanelRoster { get }
}

extension NSWindow {
    /// makeFirstResponder for a field the person asked to edit (a sidebar rename): an overlay drawn in this window that
    /// has the keys gives them up to it (InWindowPanelRoster.give).
    @MainActor @discardableResult func makeFirstResponderTakingKeys(_ responder: NSResponder?) -> Bool {
        (self as? InWindowPanelHosting)?.inWindowPanels.give(responder) ?? makeFirstResponder(responder)
    }
}

/// The browser window's side (#1927): which overlays it draws, telling each when it took or lost the keys, and which one a
/// press or key goes to. Its window calls in from addChildWindow, removeChildWindow, makeFirstResponder, becomeKey,
/// resignKey and sendEvent.
@MainActor final class InWindowPanelRoster {
    private let panels = NSHashTable<InWindowPanel>.weakObjects()
    unowned let window: NSWindow

    init(window: NSWindow) { self.window = window }

    var isEmpty: Bool { panels.count == 0 }

    /// The harness's stand-in for NSApp.currentEvent, which a test can't set.
    static var debugCurrentEvent: NSEvent?

    /// Whether the window draws its overlays in itself now (CraWindow: not while a Peek, a window, is over it).
    var drawsOverlays: () -> Bool = { true }

    /// Whether a press starts a resize of the window (CraWindow: on its edge or corner).
    var startsResize: (NSEvent) -> Bool = { _ in false }

    /// Whether a view is a page's (CraWindow: Chrome's view of a page). A page that asks for the keys while an overlay
    /// keeps them still hears it has the focus, as it had it in its window under the overlay's own: a page that loaded
    /// meanwhile and never heard it found nothing for the find bar's words (find-bar-new-page).
    var isPage: (NSView) -> Bool = { _ in false }
    /// The page told so, until the keys go to it or past it.
    private weak var pageToldFocus: NSView?

    /// addChildWindow: a panel added is drawn in the window. False: not one of these, or not now; the window adds it as a
    /// child window, its content back in its own window.
    func add(_ child: NSWindow) -> Bool {
        guard let panel = child as? InWindowPanel else { return false }
        guard drawsOverlays() else {
            panel.leaveWindow()
            return false
        }
        if panel.parent !== window { panel.parent?.removeChildWindow(panel) }
        panels.add(panel)
        panel.adopt(by: window)
        return true
    }

    /// removeChildWindow: false for a window that isn't one drawn here.
    func remove(_ child: NSWindow) -> Bool {
        guard let panel = child as? InWindowPanel, panel.hostWindow === window, panel.ownerPanel == nil else { return false }
        panel.release()
        return true
    }

    /// How deep the window is in its own makeFirstResponder: AppKit's own calls inside one (a field's editor taken out,
    /// the window then first responder) must go through, or it ends the edit again and again.
    private var changing = 0

    /// The window's makeFirstResponder (`change` is NSWindow's): an overlay drawn here may keep the keys (`keepsKeys`),
    /// else the window changes its first responder and the overlays hear whether they took or lost the keys.
    func makeFirstResponder(_ responder: NSResponder?, change: (NSResponder?) -> Bool) -> Bool {
        // A view of an overlay that has closed takes no keys, as a view of a window ordered out took none: the ⌘T bar's
        // field asks for them a turn after it opens, by when something (a split's new page) can have closed it.
        if let panel = (responder as? NSView)?.inWindowPanel, panel.hosted, !panel.isVisible { return false }
        if changing == 0, keepsKeys(from: responder) { return true }
        let before = window.firstResponder
        // Whose it was, read now: a field's editor is out of the window once its edit has ended.
        let beforeIn = (before as? NSView)?.inWindowPanel
        changing += 1
        let made = change(responder)
        changing -= 1
        // Once, when AppKit is done: not for its steps in between (the window first responder while a field's editor goes).
        if changing == 0 { firstResponderChanged(from: before, in: beforeIn) }
        return made
    }

    /// The keys went from `before` (an overlay's, `beforeIn`, or the window's) into an overlay drawn here, which gives them
    /// back there when it goes.
    private func firstResponderChanged(from before: NSResponder?, in beforeIn: InWindowPanel?) {
        guard !isEmpty else { return }
        // The window itself, as AppKit leaves it between taking a field's editor out and putting it back (a field
        // restarting its edit): the overlay hears on the next turn, by when its field has the keys again. A panel was its
        // own first responder then, and still key.
        if window.firstResponder === window {
            DispatchQueue.main.async { [weak self] in self?.syncKeys() }
            return
        }
        // The page told it has the focus: it has it now, or the keys went past it to a view outside the overlays.
        if let told = pageToldFocus, window.firstResponder === told || (window.firstResponder as? NSView)?.inWindowPanel == nil {
            pageToldFocus = nil
            if window.firstResponder !== told { _ = told.resignFirstResponder() }
        }
        // From the window itself: back from AppKit's step above, or from nothing; where the keys go back stays.
        if let panel = (window.firstResponder as? NSView)?.inWindowPanel, panel !== beforeIn, before !== window { panel.keysCame(from: before) }
        syncKeys()
    }

    /// The window's makeFirstResponder for a field the person asked to edit (a rename from a row's menu or a key): an
    /// overlay with the keys gives them up to it, as to a press outside the overlay, where a view asking by itself (a
    /// page focusing as it loads) leaves them with the overlay. Before, the command bar filling a split's empty pane
    /// kept them, and the sidebar's rename field showed the name while every key went to the bar.
    func give(_ responder: NSResponder?) -> Bool {
        giving += 1
        defer { giving -= 1 }
        return window.makeFirstResponder(responder)
    }

    /// Inside give: no overlay keeps the keys.
    private var giving = 0

    /// makeFirstResponder, before it: whether an overlay drawn here keeps the keys from `responder`, a view of the window
    /// outside it. A panel with the keys kept them while the browser window's own first responder changed under it (a
    /// page focusing itself as it loads, the page a closing bar focuses): that view becomes where the keys go back to when
    /// the overlay goes. Only a press outside it takes them, as a click on the browser window took them from the panel.
    /// The window's own letting go of a view (nil: a page released, an edit ended) keeps them as well: it never touched
    /// the panel's window. The window itself goes through: AppKit asks for it while it takes a field's editor out (a field
    /// restarting its edit), and refused, it asks again and again.
    func keepsKeys(from responder: NSResponder?) -> Bool {
        let view = responder as? NSView
        guard !isEmpty, giving == 0, responder == nil || view?.window === window,
              let panel = panels.allObjects.first(where: { $0.hosted && $0.isVisible && $0.ownsResponder(window.firstResponder) }),
              !panel.ownsResponder(view) else { return false }
        if let e = Self.debugCurrentEvent ?? NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type), e.window === window, !panel.owns(e) {
            return false
        }
        panel.keysCame(from: view)
        if let view, isPage(view), pageToldFocus !== view {
            if let told = pageToldFocus { _ = told.resignFirstResponder() }
            pageToldFocus = view
            _ = view.becomeFirstResponder()
        }
        return true
    }

    /// A press in the window that no overlay takes (CraWindow.sendEvent, before the press goes on): the overlay with the keys
    /// loses them, as the overlay's own window lost them to a press on the browser window, which AppKit made key first.
    /// Drawn here, only a view that asked for the keys took them, and a press on one that asks for none (a window or space
    /// with no tab, whose card is an empty page) left the ⌘T bar open, where Arc closes it (#2278). A press that resizes
    /// the window is none: Arc's bar stays open and moves along (#2747).
    func pressOutside(_ event: NSEvent) {
        guard !isEmpty, event.type == .leftMouseDown, event.window === window, !startsResize(event),
              let holder = panels.allObjects.first(where: { $0.hosted && $0.isVisible && $0.ownsResponder(window.firstResponder) }) else { return }
        // In a window that isn't key itself the overlay never had the keys to lose, and its delegate heard nothing: the ⌘T
        // bar stayed open for this press and, its field no longer the first responder, for every later one (#2849).
        let heardOfNoKeys = !window.isKeyWindow && !holder.hadKeys
        _ = window.makeFirstResponder(nil)
        // Now, while the press is the current event: the bar closing on it knows the click (CommandBarClosingClick), and
        // the view under it hears the press after, as it did after the window became key.
        syncKeys()
        if heardOfNoKeys { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: holder) }
    }

    /// Tells each overlay drawn here that it took or lost the keys, as its own window told its delegate when it was key.
    func syncKeys() {
        for panel in panels.allObjects {
            let keys = panel.hosted && panel.isKeyWindow
            guard keys != panel.hadKeys else { continue }
            panel.hadKeys = keys
            NotificationCenter.default.post(name: keys ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: panel)
        }
    }

    /// The overlay drawn here a press lands in, or the one with the keys for a key: such an event went to the overlay's own
    /// window before, past the browser window's handling of its own presses and keys.
    func panel(taking event: NSEvent) -> InWindowPanel? {
        guard !isEmpty else { return nil }
        switch event.type {
        case .keyDown, .keyUp, .flagsChanged:
            return panels.allObjects.first { $0.hosted && $0.isVisible && $0.ownsResponder(window.firstResponder) }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard let frameView = window.contentView?.superview else { return nil }
            return frameView.hitTest(event.locationInWindow)?.inWindowPanel
        default: return nil
        }
    }
}
