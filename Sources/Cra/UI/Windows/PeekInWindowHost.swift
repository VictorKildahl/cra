import AppKit

/// Peek inside the browser window (CRA_FLAGS=sidebar=window, #1927). Arc's Peek is a card in its one window; Cra's is
/// three windows over the browser window: the click catcher (PeekDimPanel), the card (LittleWindow) and its buttons
/// (PeekControlsPanel), and a fourth while it opens, closes or follows a swipe (PeekTransition). With the setting on, each
/// one's content goes into a host view on the browser window's content instead, under the floating sidebar's hosts, so
/// the hidden sidebar slides out over the Peek (#295). The window objects stay, for their frames and their callers, and are
/// never ordered in; the card's answers for the browser window where a caller asks it about the screen, the keyboard or
/// its child windows (LittleWindow's overrides).
final class PeekInWindowHost: NSView {
    /// Where each goes, bottom first; the floating sidebar's hosts are at 900. `find` is the page's find bar, under the
    /// Peek, or a Peek's own, in its card. `glow` is an agent's page glow (AgentGlow), over the Peek and under the sidebar
    /// slid out over the page, as #1719 has it.
    enum Level: CGFloat { case find = 790, dim = 800, card, controls, transition, glow = 850 }

    static var isOn: Bool { FloatingSidebarController.inWindow }

    let level: Level
    let content: NSView
    weak var panel: NSWindow?
    private var look: NSKeyValueObservation?

    init(_ content: NSView, level: Level, panel: NSWindow?) {
        self.content = content
        self.level = level
        self.panel = panel
        super.init(frame: content.frame)
        wantsLayer = true
        layer?.zPosition = level.rawValue
        // As its panel would look: macOS's light or dark unless the panel has its own. The window's content has the space's
        // (MainWindowController.applyTheme), which made the find bar light over a dark page in a light space.
        appearance = panel?.effectiveAppearance
        look = panel?.observe(\.effectiveAppearance) { [weak self] panel, _ in
            MainActor.assumeIsolated { self?.appearance = panel.effectiveAppearance }
        }
        content.removeFromSuperview()
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }
    /// The card takes the keys itself until its page has a view to take them.
    override var acceptsFirstResponder: Bool { level == .card }

    /// Clicks go where they went with windows: none to a transition's pictures, none while the panel lets them through or
    /// can't be seen, and none to the clear room round the buttons.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard level != .transition, let panel, !panel.ignoresMouseEvents, alphaValue > 0 else { return nil }
        let hit = super.hitTest(point)
        return hit === self || (level == .controls && hit === content) ? nil : hit
    }

    /// Into `window`, in its place among the hosts. One that is in already stays: Chromium hides a page whose view leaves
    /// its window and scrolls it to the top when it is back (parkPeek).
    func attach(to window: NSWindow) {
        guard let root = window.contentView else { return }
        if superview !== root {
            // Under the sidebar and the overlays already there (the ⌘T bar's view stays once it has been open), as it is drawn.
            let siblings = root.subviews
            let over = InWindowOrder.under(level.rawValue, siblings: siblings.map { $0.layer?.zPosition ?? 0 })
            root.addSubview(self, positioned: over == nil ? .above : .below, relativeTo: over.map { siblings[$0] })
        }
        follow()
    }

    /// The pointer over the find bar isn't over the page under it, in the same window: Chromium asks the views under the
    /// pointer, by this name, whether to leave the move alone. Never for the card, whose page it would leave without hover.
    @objc func nonWebContentView() -> Bool { level == .find }

    /// The panel's frame, in the view this is in.
    var target: NSRect? {
        guard let panel, let root = superview, let window = root.window else { return nil }
        return root.convert(window.convertFromScreen(panel.frame), from: nil)
    }

    /// Where this is drawn, on screen.
    var onScreen: NSRect? { superview.flatMap { root in root.window?.convertToScreen(root.convert(frame, to: nil)) } }

    /// To the panel's frame.
    func follow() {
        guard let f = target, frame != f else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = f
        CATransaction.commit()
    }

    /// The host `view` is in, itself included.
    static func around(_ view: NSView?) -> PeekInWindowHost? {
        var v = view
        while let current = v {
            if let host = current as? PeekInWindowHost { return host }
            v = current.superview
        }
        return nil
    }
}

/// The child windows a Peek drawn in the browser window hung there (its command bar, find bar, menus): they are the browser
/// window's children, so who they belong to is kept here.
@MainActor enum PeekChildWindows {
    private static let owners = NSMapTable<NSWindow, LittleWindow>.weakToWeakObjects()
    static func owner(of w: NSWindow?) -> LittleWindow? { w.flatMap { owners.object(forKey: $0) } }
    static func set(_ owner: LittleWindow?, for w: NSWindow) {
        if let owner { owners.setObject(owner, forKey: w) } else { owners.removeObject(forKey: w) }
    }
}

extension NSWindow {
    /// The window this one is drawn in: the browser window for a Peek's card or a find bar inside it, else itself.
    var drawnIn: NSWindow { (self as? LittleWindow)?.browserWindow ?? (self as? FindBarPanel)?.browserWindow ?? self }

    /// Whether this is a child of `window`, or of the browser window on behalf of the Peek `window` stands for.
    func hangs(on window: NSWindow?) -> Bool {
        guard let window, let parent else { return false }
        if let host = (self as? FindBarPanel)?.inWindowHost, let card = (window as? LittleWindow)?.host { return host.superview === card }
        return parent === window || (parent === window.drawnIn && PeekChildWindows.owner(of: self) === window)
    }

    /// Whether `view` is in this window, or in this Peek's card in the browser window.
    func holds(_ view: NSView) -> Bool {
        guard let host = (self as? LittleWindow)?.host else { return view.window === self }
        return view.isDescendant(of: host)
    }
}
