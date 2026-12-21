import AppKit

/// Arc's Extensions popover on the developer bar (giladgd, #944): the puzzle-piece button before the pinned
/// extensions opens the page's profile in a pill, then the profile's extensions by name, each row running its
/// extension and carrying a pin that puts it on the bar or takes it off (the popover stays up for that).
/// Measures in CraCore's DeveloperExtensionsList.
@MainActor
final class DeveloperExtensionsPopover: NSObject, NSPopoverDelegate {
    private typealias L = DeveloperExtensionsList
    private var popover: NSPopover?
    /// When the mouse-down that closed the popover from outside happened (event time).
    private var closingClick: TimeInterval?

    var isShown: Bool { popover?.isShown == true }

    /// The puzzle piece pressed while the popover is up, or by the click that just closed it: it stays closed,
    /// as the Site Control Center's sliders do.
    func closesInstead() -> Bool {
        let closedByThisClick = closingClick.map { t in
            NSApp.currentEvent?.type == .leftMouseUp
                && abs(ProcessInfo.processInfo.systemUptime - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) - t) < 0.05
        } ?? false
        closingClick = nil
        if let popover, popover.isShown { popover.performClose(nil); return true }
        return closedByThisClick
    }

    func show(relativeTo rect: NSRect, of view: NSView, profile: String, profileName: String, incognito: Bool, tab: UUID?,
              dark: Bool, run: @escaping (String) -> Void) {
        if closesInstead() { return }
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let content = DeveloperExtensionsView(profile: profile, profileName: profileName, incognito: incognito, tab: tab, dark: dark,
                                              run: { [weak p] id in p?.performClose(nil); run(id) })
        let host = NSViewController()
        host.view = content
        host.preferredContentSize = content.frame.size
        content.onResize = { [weak host] in host?.preferredContentSize = $0 }
        p.contentViewController = host
        popover = p
        p.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    func close() { popover?.performClose(nil) }

    private var content: DeveloperExtensionsView? { popover?.contentViewController?.view as? DeveloperExtensionsView }

    /// Scenarios: what the popover shows, "closed" when it isn't up.
    var debugReadout: String {
        guard let content, isShown else { return "closed" }
        return content.readout
    }

    /// Scenarios: the row whose extension is `id` pressed, or its pin.
    func debugPress(_ id: String, pin: Bool) -> Bool { content?.press(id, pin: pin) ?? false }

    func popoverWillClose(_ notification: Notification) {
        if let e = NSApp.currentEvent, e.type == .leftMouseDown { closingClick = e.timestamp }
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
    }
}

/// The popover's content: the profile pill and a row per extension, rebuilt when extensions or pins change.
@MainActor
private final class DeveloperExtensionsView: NSView {
    private typealias L = DeveloperExtensionsList
    private let profile: String
    private let profileName: String
    private let incognito: Bool
    private let tab: UUID?
    private let colors: SiteControlCenterColors
    private let run: (String) -> Void
    private var rows: [DeveloperExtensionRow] = []
    var onResize: (NSSize) -> Void = { _ in }

    override var isFlipped: Bool { true }

    init(profile: String, profileName: String, incognito: Bool, tab: UUID?, dark: Bool, run: @escaping (String) -> Void) {
        self.profile = profile
        self.profileName = profileName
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
        addSubview(pill())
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
        let size = NSSize(width: L.width, height: L.height(rows: rows.count))
        if frame.size != size {
            setFrameSize(size)
            onResize(size)
        }
    }

    /// The profile's pill: its glyph (Cra's profile face, as Arc's) and name on a grey capsule.
    private func pill() -> NSView {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let label = NSTextField(labelWithString: profileName)
        label.font = font
        label.textColor = colors.text
        label.sizeToFit()
        let glyph = NSImageView()
        glyph.image = NSImage(systemSymbolName: "face.smiling", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        glyph.contentTintColor = colors.text
        let width = L.pillPadding + L.pillGlyph + 3 + ceil(label.frame.width) + 7
        let pill = NSView(frame: NSRect(x: L.inset, y: L.pillTop, width: width, height: L.pillHeight))
        pill.wantsLayer = true
        pill.layer?.backgroundColor = (colors.dark ? NSColor(white: 0.18, alpha: 1) : NSColor.black.withAlphaComponent(0.07)).cgColor
        pill.layer?.cornerRadius = L.pillHeight / 2
        glyph.frame = NSRect(x: L.pillPadding, y: (L.pillHeight - L.pillGlyph) / 2, width: L.pillGlyph, height: L.pillGlyph)
        label.frame.origin = NSPoint(x: glyph.frame.maxX + 3, y: (L.pillHeight - label.frame.height) / 2)
        pill.addSubview(glyph)
        pill.addSubview(label)
        pill.setAccessibilityRole(.staticText)
        pill.setAccessibilityLabel(L10n.tr("Profile: \(profileName)"))
        return pill
    }

    var readout: String {
        "profile=\(profileName) rows=" + rows.map { "\($0.name)(\($0.pinned ? "pinned" : "unpinned"))" }.joined(separator: ";")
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
private final class DeveloperExtensionRow: NSView {
    private typealias L = DeveloperExtensionsList
    let extensionID: String
    let name: String
    let pinned: Bool
    let run: () -> Void
    let togglePin: () -> Void
    /// It shows an icon, its own or the puzzle piece.
    private(set) var hasIcon = false
    private let colors: SiteControlCenterColors
    private let pinButton = NSButton()
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    init(entry: ExtensionStore.Entry, icon: NSImage?, pinned: Bool, colors: SiteControlCenterColors,
         run: @escaping () -> Void, togglePin: @escaping () -> Void) {
        extensionID = entry.extensionID
        name = entry.name
        self.pinned = pinned
        self.run = run
        self.togglePin = togglePin
        self.colors = colors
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
        let label = NSTextField(labelWithString: entry.name)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = colors.text
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        let x = iconView.frame.maxX + L.nameGap
        label.frame = NSRect(x: x, y: (L.rowHeight - label.frame.height) / 2,
                             width: min(label.frame.width, L.width - L.pinCentreFromEnd - 14 - x), height: label.frame.height)
        addSubview(label)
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
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityRole(.button)
        setAccessibilityLabel(entry.name)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Arc's pin, leaning 45° to the right as the Site Control Center's badge pin does.
    private static func pinImage(filled: Bool, color: NSColor) -> NSImage? {
        guard let pin = NSImage(systemSymbolName: filled ? "pin.fill" : "pin", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [color]))) else { return nil }
        return NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let t = NSAffineTransform()
            t.translateX(by: r.midX, yBy: r.midY)
            t.rotate(byDegrees: -45)
            t.concat()
            pin.draw(in: NSRect(x: -pin.size.width / 2, y: -pin.size.height / 2, width: pin.size.width, height: pin.size.height))
            return true
        }
    }

    @objc private func pinPressed() { togglePin() }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        colors.tileHover.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 8, yRadius: 8).fill()
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        run()
    }
}
