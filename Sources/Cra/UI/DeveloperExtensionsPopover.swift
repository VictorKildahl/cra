import AppKit

/// The puzzle piece on a developer bar: its button, and where that is on screen now (nil once the bar doesn't show it).
@MainActor
struct DeveloperExtensionsAnchor {
    weak var button: NSView?
    let frameOnScreen: () -> NSRect?
}

/// Developer toolbar menu for the current page’s profile. Pin changes keep the menu open.
@MainActor
final class DeveloperExtensionsPopover: NSObject {
    private var panel: LittleExtensionsPanel?
    private weak var content: DeveloperExtensionsView?
    private var monitor: Any?
    private var closing: LittleExtensionsPanel?
    private var anchor: DeveloperExtensionsAnchor?
    private weak var window: NSWindow?
    var isShown: Bool { panel?.isVisible == true }

    func show(anchor: DeveloperExtensionsAnchor, in window: NSWindow, profile: String, incognito: Bool, tab: UUID?,
              dark: Bool, run: @escaping (String) -> Void, open: @escaping (String) -> Void) {
        if isShown { close(); return }
        guard anchor.frameOnScreen() != nil else { return }
        // A quick second press must not leave the outgoing panel behind the new one.
        closing?.orderOut(nil)
        closing = nil
        let panel = LittleExtensionsPanel()
        panel.title = L10n.tr("Extensions")
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let content = DeveloperExtensionsView(profile: profile, incognito: incognito, tab: tab, dark: dark,
                                              run: { [weak self] id in self?.close(); run(id) },
                                              open: { [weak self] url in self?.close(); open(url) })
        let menu = DeveloperMenuSurface(content: content, dark: dark)
        panel.contentView = menu
        self.panel = panel
        self.content = content
        self.anchor = anchor
        self.window = window
        content.onResize = { [weak self] _ in self?.place() }
        place()
        window.addChildWindow(panel, ordered: .above)
        menu.layoutSubtreeIfNeeded()
        menu.animate(opening: true)
        panel.orderFront(nil)
        // Arc dismisses on mouse-down. Consume the puzzle press so its mouse-up cannot reopen the menu.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self, weak window] event in
            guard let self else { return event }
            // Escape closes it from either window: after a click in the menu the panel has the keyboard.
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }
                self.close()
                return nil
            }
            guard event.window !== self.panel else { return event }
            // Where the puzzle is now, not where the menu opened: a pin moves it.
            let press = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) }
            let toggle = event.type == .leftMouseDown && event.window === window
                && press.map { self.anchor?.frameOnScreen()?.contains($0) == true } == true
            self.close()
            return toggle ? nil : event
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(close), name: NSApplication.didResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(close), name: NSWindow.willCloseNotification, object: window)
        if let button = anchor.button {
            center.addObserver(self, selector: #selector(puzzleMoved), name: NSView.frameDidChangeNotification, object: button)
        }
    }

    /// The bar laid the puzzle piece out somewhere else, or put it away. After that layout, not inside it.
    @objc private func puzzleMoved() {
        DispatchQueue.main.async { [weak self] in self?.place() }
    }

    private func place() {
        guard let panel, let content, let window else { return }
        guard let button = anchor?.frameOnScreen() else { close(); return }
        let place = DeveloperExtensionsList.placement(button: button, size: content.frame.size, window: window.frame,
                                                      screen: window.screen?.visibleFrame ?? window.frame)
        (panel.contentView as? DeveloperMenuSurface)?.arrowX = place.arrowX
        panel.popoverFrame = place.frame
    }

    @objc func close() {
        guard let panel else { return }
        self.panel = nil
        anchor = nil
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

    /// Scenarios: how far the arrow's tip is from the middle of the puzzle piece the bar shows at `button`, in whole points.
    func debugArrowOffset(from button: NSRect?) -> String {
        guard isShown, let panel, let menu = panel.contentView as? DeveloperMenuSurface, let button else { return "-" }
        return "\(Int((panel.popoverFrame.minX + menu.arrowX - button.midX).rounded()))"
    }

    /// Scenarios: the menu's own window has the keyboard.
    var debugHasKeys: Bool { panel?.isKeyWindow == true }

    /// Scenarios: a row's middle on screen (y up): "add", "manage", an extension's id, or its pin as "pin:<id>".
    func debugPoint(_ target: String) -> NSPoint? {
        guard isShown, let panel, let content, let r = content.rect(of: target) else { return nil }
        return panel.convertPoint(toScreen: content.convert(NSPoint(x: r.midX, y: r.midY), to: nil))
    }
}

/// Draw the arrow and body with the same opaque fill, independent of the system popover material.
private final class DeveloperMenuSurface: NSView {
    private typealias M = LittleExtensionsMenu
    private static let arrowHeight = DeveloperExtensionsList.arrowHeight
    private let scroll = NSScrollView()
    /// Holds the body and the arrow, and draws the shadow of the two as one shape.
    private let plate = CALayer()
    private let body = CALayer()
    private let arrow = CAShapeLayer()
    var arrowX: CGFloat = 0 { didSet { if arrowX != oldValue { needsLayout = true } } }

    init(content: NSView, dark: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        let fill = (dark ? NSColor.black : NSColor.white).cgColor
        body.backgroundColor = fill
        body.cornerRadius = M.cornerRadius
        body.cornerCurve = .continuous
        arrow.fillColor = fill
        plate.addSublayer(body)
        plate.addSublayer(arrow)
        plate.shadowOpacity = 0.25
        plate.shadowRadius = 6
        plate.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(plate)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = M.cornerRadius
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
        scroll.documentView = content
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func animate(opening: Bool) {
        guard let layer else { return }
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
        group.animations = ReduceMotion.isOn ? [fade] : [transform, fade]
        group.duration = opening ? 0.14 : 0.08
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = opening
        layer.add(group, forKey: "menu")
    }

    override func layout() {
        super.layout()
        let margin = LittleExtensionsPanel.shadowMargin
        var card = bounds.insetBy(dx: margin, dy: margin)
        card.size.height = max(0, card.height - Self.arrowHeight)
        scroll.frame = card
        let x = margin + arrowX
        let tip = CGMutablePath()
        tip.move(to: CGPoint(x: x + Self.arrowHeight, y: card.maxY - 0.5))
        tip.addLine(to: CGPoint(x: x, y: card.maxY + Self.arrowHeight))
        tip.addLine(to: CGPoint(x: x - Self.arrowHeight, y: card.maxY - 0.5))
        tip.closeSubpath()
        // At once: the menu follows the puzzle piece, and the panel under it doesn't animate.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.frame = bounds
        body.frame = card
        arrow.frame = bounds
        arrow.path = tip
        CATransaction.commit()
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
    private var actionRows: [String: DeveloperMenuRow] = [:]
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
            divider.layer?.backgroundColor = colors.text.withAlphaComponent(L.separatorOpacity).cgColor
            addSubview(divider)
        }
        addAction("add", L10n.tr("Add Extension…"), frame: L.addRow(rows: rows.count), url: "https://chromewebstore.google.com/category/extensions")
        addAction("manage", L10n.tr("Manage Extensions…"), frame: L.manageRow(rows: rows.count), url: "chrome://extensions")
        let size = NSSize(width: L.width, height: L.height(rows: rows.count))
        if frame.size != size {
            setFrameSize(size)
            onResize(size)
        }
    }

    private func addAction(_ key: String, _ title: String, frame: NSRect, url: String) {
        let row = DeveloperMenuRow(frame: frame)
        row.configure(title: title, colors: colors, x: L.inset, end: L.width - L.inset)
        row.onClick = { [open] in open(url) }
        addSubview(row)
        actionRows[key] = row
    }

    var readout: String {
        "rows=" + rows.map { "\($0.name)(\($0.pinned ? "pinned" : "unpinned"))" }.joined(separator: ";")
            + " size=\(Int(frame.width))x\(Int(frame.height)) icons=\(rows.map { $0.hasIcon ? "1" : "0" }.joined())"
    }

    /// For DeveloperExtensionsPopover.debugPoint, in this view.
    func rect(of target: String) -> NSRect? {
        if let row = actionRows[target] { return row.frame }
        if target.hasPrefix("pin:") {
            return rows.first { $0.extensionID == target.dropFirst(4) }.map { $0.convert($0.pinFrame, to: self) }
        }
        return rows.first { $0.extensionID == target }?.frame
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
    var pinFrame: NSRect { pinButton.frame }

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
    private let fill = CALayer()

    func configure(title: String, colors: SiteControlCenterColors, x: CGFloat, end: CGFloat) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: Design.TypeSize.body, weight: .semibold)
        label.textColor = colors.text
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        label.frame = NSRect(x: x, y: (bounds.height - label.frame.height) / 2, width: end - x, height: label.frame.height)
        addSubview(label)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        wantsLayer = true
        fill.frame = bounds.insetBy(dx: LittleExtensionsMenu.rowInset, dy: 0)
        fill.cornerRadius = LittleExtensionsMenu.rowRadius
        fill.cornerCurve = .continuous
        fill.backgroundColor = (colors.dark ? NSColor.white : NSColor.black).withAlphaComponent(DeveloperExtensionsList.rowHoverOpacity).cgColor
        fill.isHidden = true
        layer?.insertSublayer(fill, at: 0)
    }

    override func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.isHidden = !hovered
        CATransaction.commit()
    }
}
