import AppKit

/// Developer toolbar menu for the current page’s profile. Pin changes keep the menu open.
@MainActor
final class DeveloperExtensionsPopover: NSObject {
    private var panel: LittleExtensionsPanel?
    private weak var content: DeveloperExtensionsView?
    private var monitor: Any?
    private var closing: LittleExtensionsPanel?
    var isShown: Bool { panel?.isVisible == true }

    func show(anchor: NSRect, in window: NSWindow, profile: String, incognito: Bool, tab: UUID?,
              dark: Bool, run: @escaping (String) -> Void, open: @escaping (String) -> Void) {
        if isShown { close(); return }
        // A quick second press must not leave the outgoing panel behind the new one.
        closing?.orderOut(nil)
        closing = nil
        let panel = LittleExtensionsPanel()
        panel.title = "Extensions"
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let content = DeveloperExtensionsView(profile: profile, incognito: incognito, tab: tab, dark: dark,
                                              run: { [weak self] id in self?.close(); run(id) },
                                              open: { [weak self] url in self?.close(); open(url) })
        let menu = DeveloperMenuSurface(content: content, dark: dark)
        panel.contentView = menu
        let point = window.convertPoint(fromScreen: NSPoint(x: anchor.midX, y: anchor.midY))
        content.onResize = { [weak panel, weak window, weak menu] size in
            guard let panel, let window, let menu else { return }
            let button = window.convertPoint(toScreen: point)
            let screen = window.screen?.visibleFrame ?? window.frame
            let left = min(max(button.x - size.width / 2, window.frame.minX), window.frame.maxX - size.width)
            let x = min(max(left, screen.minX), screen.maxX - size.width)
            let top = button.y - CGFloat(DeveloperBarPanel.inputHeight) / 2 - 4
            let height = min(size.height + DeveloperMenuSurface.arrowHeight, max(0, top - screen.minY))
            menu.arrowX = LittleExtensionsMenu.arrowX(buttonMidX: button.x, popoverMinX: x)
            panel.popoverFrame = NSRect(x: x, y: top - height, width: size.width, height: height)
        }
        content.onResize(content.frame.size)
        self.panel = panel
        self.content = content
        window.addChildWindow(panel, ordered: .above)
        menu.layoutSubtreeIfNeeded()
        menu.animate(opening: true)
        panel.orderFront(nil)
        // Arc dismisses on mouse-down. Consume the puzzle press so its mouse-up cannot reopen the menu.
        let button = window.convertFromScreen(anchor)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self, weak window] event in
            guard let self, event.window !== self.panel else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }
                self.close()
                return nil
            }
            let toggle = event.type == .leftMouseDown && event.window === window && button.contains(event.locationInWindow)
            self.close()
            return toggle ? nil : event
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(close), name: NSApplication.didResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(close), name: NSWindow.willCloseNotification, object: window)
    }

    @objc func close() {
        guard let panel else { return }
        self.panel = nil
        NotificationCenter.default.removeObserver(self)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        panel.ignoresMouseEvents = true
        closing = panel
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            if self?.closing === panel { self?.closing = nil }
        }
        (panel.contentView as? DeveloperMenuSurface)?.animate(opening: false)
        CATransaction.commit()
    }

    /// Scenarios: what the popover shows, "closed" when it isn't up.
    var debugReadout: String {
        guard let content, isShown else { return "closed" }
        return content.readout
    }

    /// Scenarios: the row whose extension is `id` pressed, or its pin.
    func debugPress(_ id: String, pin: Bool) -> Bool { content?.press(id, pin: pin) ?? false }

}

/// Draw the arrow and body with the same opaque fill, independent of the system popover material.
private final class DeveloperMenuSurface: NSView {
    private typealias M = LittleExtensionsMenu
    static let arrowHeight: CGFloat = 6
    private let scroll = NSScrollView()
    private let shape = CAShapeLayer()
    var arrowX: CGFloat = 0

    init(content: NSView, dark: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        shape.fillColor = (dark ? NSColor.black : NSColor.white).cgColor
        shape.shadowOpacity = 0.25
        shape.shadowRadius = 6
        shape.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(shape)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = M.cornerRadius
        scroll.layer?.masksToBounds = true
        scroll.documentView = content
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func animate(opening: Bool) {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // Both the arrow and the scrolling rows are sublayers. Keep the arrow tip fixed
        // in the backing layer’s coordinates, including when the window clamps the menu.
        let margin = LittleExtensionsPanel.shadowMargin
        let tip = CGPoint(x: margin + arrowX, y: bounds.maxY - margin)
        let scale: CGFloat = opening ? 0.9 : 0.95
        var small = CATransform3DMakeScale(scale, scale, 1)
        small.m41 = (tip.x - bounds.width * layer.anchorPoint.x) * (1 - scale)
        small.m42 = (tip.y - bounds.height * layer.anchorPoint.y) * (1 - scale)
        let transform = CABasicAnimation(keyPath: "sublayerTransform")
        transform.fromValue = opening ? small : (layer.presentation()?.sublayerTransform ?? CATransform3DIdentity)
        transform.toValue = opening ? CATransform3DIdentity : small
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opening ? 0 : (layer.presentation()?.opacity ?? 1)
        fade.toValue = opening ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [transform, fade]
        group.duration = opening ? 0.14 : 0.08
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = opening
        layer.add(group, forKey: "menu")
    }

    override func layout() {
        super.layout()
        let margin = LittleExtensionsPanel.shadowMargin
        var body = bounds.insetBy(dx: margin, dy: margin)
        body.size.height = max(0, body.height - Self.arrowHeight)
        scroll.frame = body
        let x = margin + arrowX
        let path = CGMutablePath()
        path.addRoundedRect(in: body, cornerWidth: M.cornerRadius, cornerHeight: M.cornerRadius)
        // Match the body’s winding so the overlap stays opaque.
        path.move(to: CGPoint(x: x + Self.arrowHeight, y: body.maxY - 0.5))
        path.addLine(to: CGPoint(x: x, y: body.maxY + Self.arrowHeight))
        path.addLine(to: CGPoint(x: x - Self.arrowHeight, y: body.maxY - 0.5))
        path.closeSubpath()
        shape.path = path
    }
}

/// The popover's content: extensions and management actions, rebuilt when extensions or pins change.
@MainActor
private final class DeveloperExtensionsView: NSView {
    private typealias L = DeveloperExtensionsList
    private let profile: String
    private let open: (String) -> Void
    private let incognito: Bool
    private let tab: UUID?
    private let colors: SiteControlCenterColors
    private let run: (String) -> Void
    private var rows: [DeveloperExtensionRow] = []
    var onResize: (NSSize) -> Void = { _ in }

    override var isFlipped: Bool { true }

    init(profile: String, incognito: Bool, tab: UUID?, dark: Bool, run: @escaping (String) -> Void, open: @escaping (String) -> Void) {
        self.profile = profile
        self.open = open
        self.incognito = incognito
        self.tab = tab
        colors = SiteControlCenterColors(dark: dark)
        self.run = run
        super.init(frame: NSRect(x: 0, y: 0, width: L.width, height: L.height(rows: 0)))
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var entries: [ExtensionStore.Entry] {
        L.order(ExtensionStore.shared.entries(inProfile: profile, incognito: incognito), name: \.name)
    }

    /// Rebuilt when an extension comes, goes, is renamed or is pinned or unpinned.
    private func observe() {
        observeChanges(of: { [weak self] in self?.listKey ?? [] }) { [weak self] _ in self?.build() }
    }

    private var listKey: [String] {
        entries.map { "\($0.extensionID) \(ExtensionStore.shared.isPinned($0.extensionID, inProfile: profile)) \($0.name)" }
    }

    private func build() {
        subviews.forEach { $0.removeFromSuperview() }
        let store = ExtensionStore.shared
        rows = entries.enumerated().map { index, e in
            let pinned = store.isPinned(e.extensionID, inProfile: profile)
            let row = DeveloperExtensionRow(entry: e, icon: store.liveIcon(for: e, profile: profile, tab: tab), pinned: pinned, colors: colors,
                                            run: { [run] in run(e.extensionID) },
                                            togglePin: { [profile] in
                                                ExtensionStore.shared.setPinned(e.extensionID, !ExtensionStore.shared.isPinned(e.extensionID, inProfile: profile),
                                                                                inProfile: profile)
                                            })
            row.frame = L.rowRect(index)
            addSubview(row)
            return row
        }
        if let frame = L.separator(rows: rows.count) {
            let divider = NSView(frame: frame)
            divider.wantsLayer = true
            divider.layer?.backgroundColor = colors.text.withAlphaComponent(0.22).cgColor
            addSubview(divider)
        }
        addAction(L10n.tr("Add Extension…"), frame: L.addRow(rows: rows.count), url: "https://chromewebstore.google.com/category/extensions")
        addAction(L10n.tr("Manage Extensions…"), frame: L.manageRow(rows: rows.count), url: "chrome://extensions")
        let size = NSSize(width: L.width, height: L.height(rows: rows.count))
        if frame.size != size {
            setFrameSize(size)
            onResize(size)
        }
    }

    private func addAction(_ title: String, frame: NSRect, url: String) {
        let row = DeveloperMenuRow(frame: frame)
        row.configure(title: title, colors: colors, x: L.inset, end: L.width - L.inset)
        row.onClick = { [open] in open(url) }
        addSubview(row)
    }

    var readout: String {
        "rows=" + rows.map { "\($0.name)(\($0.pinned ? "pinned" : "unpinned"))" }.joined(separator: ";")
            + " size=\(Int(frame.width))x\(Int(frame.height)) icons=\(rows.map { $0.hasIcon ? "1" : "0" }.joined())"
    }

    func press(_ id: String, pin: Bool) -> Bool {
        guard let row = rows.first(where: { $0.extensionID == id }) else { return false }
        if pin { row.togglePin() } else { row.run() }
        return true
    }
}

/// One extension: its icon, its name, and Arc's pin at the end (outlined, filled when pinned).
@MainActor
private final class DeveloperExtensionRow: DeveloperMenuRow {
    private typealias L = DeveloperExtensionsList
    let extensionID: String
    let name: String
    let pinned: Bool
    let run: () -> Void
    let togglePin: () -> Void
    /// It shows an icon, its own or the puzzle piece.
    private(set) var hasIcon = false
    private let pinButton = NSButton()
    init(entry: ExtensionStore.Entry, icon: NSImage?, pinned: Bool, colors: SiteControlCenterColors,
         run: @escaping () -> Void, togglePin: @escaping () -> Void) {
        extensionID = entry.extensionID
        name = entry.name
        self.pinned = pinned
        self.run = run
        self.togglePin = togglePin
        super.init(frame: NSRect(x: 0, y: 0, width: L.width, height: L.rowHeight))
        let iconView = NSImageView(frame: NSRect(x: L.inset, y: (L.rowHeight - L.iconSize) / 2, width: L.iconSize, height: L.iconSize))
        // An extension without an icon gets the bar's puzzle piece (PaneToolbarView), in the row's grey.
        if let icon {
            iconView.image = icon
            iconView.imageScaling = .scaleProportionallyUpOrDown
        } else {
            iconView.image = SidebarSymbols.image("puzzlepiece.extension", size: 18)
            iconView.contentTintColor = colors.secondary
            iconView.imageScaling = .scaleNone
        }
        hasIcon = iconView.image != nil
        addSubview(iconView)
        configure(title: entry.name, colors: colors, x: iconView.frame.maxX + L.nameGap, end: L.width - L.pinCentreFromEnd - 14)
        onClick = run
        pinButton.isBordered = false
        pinButton.bezelStyle = .regularSquare
        pinButton.imagePosition = .imageOnly
        pinButton.image = Self.pinImage(filled: pinned, color: pinned ? colors.text : colors.secondary)
        pinButton.frame = NSRect(x: L.width - L.pinCentreFromEnd - 12, y: (L.rowHeight - 24) / 2, width: 24, height: 24)
        pinButton.target = self
        pinButton.action = #selector(pinPressed)
        pinButton.setAccessibilityLabel(pinned ? L10n.tr("Unpin") : L10n.tr("Pin"))
        _ = ArcTooltipAnchorView.attach(to: pinButton, help: pinned ? L10n.tr("Unpin") : L10n.tr("Pin"))
        addSubview(pinButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func pinImage(filled: Bool, color: NSColor) -> NSImage? {
        NSImage(systemSymbolName: filled ? "pin.fill" : "pin", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [color])))
    }

    @objc private func pinPressed() { togglePin() }
}

private class DeveloperMenuRow: SiteHoverView {
    func configure(title: String, colors: SiteControlCenterColors, x: CGFloat, end: CGFloat) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = colors.text
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        label.frame = NSRect(x: x, y: (bounds.height - label.frame.height) / 2, width: end - x, height: label.frame.height)
        addSubview(label)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    override func refresh() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white : NSColor.black).withAlphaComponent(0.14).setFill()
        let radius = LittleExtensionsMenu.rowRadius
        NSBezierPath(roundedRect: bounds.insetBy(dx: LittleExtensionsMenu.rowInset, dy: 0), xRadius: radius, yRadius: radius).fill()
    }
}
