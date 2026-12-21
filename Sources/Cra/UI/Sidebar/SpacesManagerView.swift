import AppKit

/// Arc 1.171's Library ▸ Spaces, which "Manage Spaces…" opens (spaceManager). Measured from a 2x
/// capture of Arc's window (1 Nov): every space is a 240 pt card in its own theme, 24 pt apart,
/// starting 27 pt right of the rail, 48 pt below the window top and above its bottom. A card has
/// the space's icon, name and a brush (Edit Theme Color…) on a row 25 pt down, its pinned and
/// Today lists from 64 pt down, and a move handle and a ••• menu 21 pt above its bottom. A blue +
/// (New Space) sits 34 pt after the last card, centred.
enum SpacesManagerMetrics {
    static let card: CGFloat = 240
    static let gap: CGFloat = 24
    static let lead: CGFloat = 27
    static let inset: CGFloat = 48
    static let plus: CGFloat = 29
    static let plusGap: CGFloat = 34
    static let trail: CGFloat = 37.5

    /// The Library's width on this page: Arc widens the sidebar to fit every card.
    static func width(spaces n: Int) -> CGFloat {
        LibraryMetrics.rail + lead + CGFloat(n) * card + CGFloat(max(0, n - 1)) * gap + plusGap + plus + trail
    }
}

@MainActor
final class SpacesManagerView: NSView, NSDraggingSource {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let favicons: FaviconCache
    private let scroll = SpacesStripScrollView()
    private let document = FlippedView()
    private var cards: [UUID: SpaceManagerCard] = [:]
    private var order: [UUID] = []
    private lazy var plus: NSButton = {
        let b = NSButton(image: SidebarSymbols.image("plus", size: 14, weight: .bold) ?? NSImage(), target: self, action: #selector(newSpace))
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = SpacesManagerMetrics.plus / 2
        b.layer?.backgroundColor = accent.fill.cgColor
        b.contentTintColor = accent.ink
        b.toolTip = "New Space"
        b.setAccessibilityLabel("New Space")
        return b
    }()

    /// The + takes the window's space colours (Arc 1.172.1, 8 Nov 2026: a cream disc with a dark +
    /// in an olive space; the blue one measured 1 Nov was a blue space's).
    var accent: (fill: NSColor, ink: NSColor) = (NSColor(hex: "#2147F5"), .white) {
        didSet { plus.layer?.backgroundColor = accent.fill.cgColor; plus.contentTintColor = accent.ink }
    }

    init(store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        super.init(frame: .zero)
        registerForDraggedTypes([Self.cardType])
        scroll.drawsBackground = false
        // The window's full-size content would otherwise push the cards down by the title bar.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.documentView = document
        addSubview(scroll)
        document.addSubview(plus)
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func sync() {
        let ids = withObservationTracking { store.orderedSpaces.filter { !store.isIncognito(space: $0.id) }.map(\.id) } onChange: { [weak self] in
            Task { @MainActor in self?.sync() }
        }
        for id in cards.keys where !ids.contains(id) { cards.removeValue(forKey: id)?.removeFromSuperview() }
        for id in ids where cards[id] == nil {
            let c = SpaceManagerCard(spaceID: id, store: store, ui: ui, actions: actions, favicons: favicons)
            c.onMove = { [weak self] event in self?.beginDrag(id, event: event) }
            cards[id] = c
            document.addSubview(c)
        }
        if ids != order { preview = nil }
        order = ids
        needsLayout = true
    }

    @objc private func newSpace() { actions.newSpace() }

    private static let cardType = NSPasteboard.PasteboardType("dk.kildahl.cra.space-card")
    private var dragging: UUID?
    private var preview: [UUID]?
    private var pendingReturn: DispatchWorkItem?

    /// AppKit carries the card in both axes, including outside the strip. Only the gap lives in the document.
    private func beginDrag(_ id: UUID, event: NSEvent) {
        guard dragging == nil, let card = cards[id], let image = card.dragImage() else { return }
        let pasteboard = NSPasteboardItem()
        pasteboard.setString(id.uuidString, forType: Self.cardType)
        let item = NSDraggingItem(pasteboardWriter: pasteboard)
        // The standard icon component shrinks to fit 200 pt outside the window and grows back on re-entry.
        item.setDraggingFrame(card.frame, contents: image)
        dragging = id
        let session = document.beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = !ReduceMotion.isOn
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        // On an outside release AppKit slides home for 250 ms, then fades the image
        // before notifying the source. Back it with the live card as it lands.
        if NSEvent.pressedMouseButtons & 1 == 0, let window, !window.frame.contains(screenPoint) {
            updatePreview(order)
            guard session.animatesToStartingPositionsOnCancelOrFail, pendingReturn == nil else { return }
            let reveal = DispatchWorkItem { [weak self] in self?.revealCard() }
            pendingReturn = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: reveal)
            return
        }
        // Keep the live card in place until the drag image starts moving.
        guard let dragging, let card = cards[dragging], !card.isHidden else { return }
        card.isHidden = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let id = dragging, cards[id] != nil, sender.draggingSource as? SpacesManagerView === self else { return [] }
        typealias M = SpacesManagerMetrics
        let x = document.convert(sender.draggingLocation, from: nil).x - M.lead
        updatePreview(SpaceCardReorder.preview(order, moving: id, x: x, width: M.card, gap: M.gap))
        return .move
    }

    private func updatePreview(_ next: [UUID]) {
        guard next != (preview ?? order) else { return }
        preview = next
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = ReduceMotion.isOn ? 0 : 0.15
            ctx.allowsImplicitAnimation = true
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard draggingUpdated(sender) == .move else { return false }
        // AppKit reads this between prepare and perform.
        sender.animatesToDestination = !ReduceMotion.isOn
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let id = dragging, let card = cards[id] else { return false }
        let destination = card.frame
        sender.enumerateDraggingItems(options: [], for: document, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            item.draggingFrame = destination
        }
        if let preview, let to = preview.firstIndex(of: id), order[to] != id,
           let target = store.spaceOrder.firstIndex(of: order[to]) {
            store.moveSpace(id, to: target)
            order = preview
        }
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        revealCard()
    }

    private func revealCard() {
        // Put the live card under AppKit's preview before it removes the drag window.
        guard let dragging, let card = cards[dragging] else { return }
        card.isHidden = false
        card.displayIfNeeded()
        CATransaction.flush()
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        pendingReturn?.cancel()
        pendingReturn = nil
        if let dragging { cards[dragging]?.isHidden = false }
        dragging = nil
        preview = nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        typealias M = SpacesManagerMetrics
        scroll.frame = bounds
        let h = bounds.height
        let cardH = max(0, h - 2 * M.inset)
        var x = M.lead
        for id in preview ?? order {
            cards[id]?.frame = NSRect(x: x, y: M.inset, width: M.card, height: cardH)
            x += M.card + M.gap
        }
        x += M.plusGap - M.gap
        plus.frame = NSRect(x: x, y: (h - M.plus) / 2, width: M.plus, height: M.plus)
        document.frame = NSRect(x: 0, y: 0, width: x + M.plus + M.trail, height: h)
    }
}

/// One space's card: its theme behind its header row, tab list and footer. Its icon and name edit in place, as
/// Arc 1.176's do (SpaceCardClick): the icon's box shows a dashed square on hover, and one click on the name
/// turns it into a field.
@MainActor
private final class SpaceManagerCard: NSView, NSTextFieldDelegate {
    private static let corner: CGFloat = 14
    private let spaceID: UUID
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let background: PaletteBackgroundView
    private let emoji = NSTextField.sidebarLabel(size: 14.5)
    private let symbol = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let list: SpaceListView
    private lazy var brush: SidebarGlyphButton = SidebarGlyphButton(symbol: "paintbrush.pointed.fill", size: 26, iconSize: 13,
                                                                    help: "Edit Theme Color", colors: colors) { [weak self] in
        guard let self, let s = self.store.space(self.spaceID) else { return }
        self.actions.editSpaceThemeBeside(s, self, self.brush)
    }
    /// Dragging it carries the card along the row; where it is let go is the space's new place.
    private let move = SpaceMoveHandle()
    var onMove: ((NSEvent) -> Void)?
    private lazy var more = SidebarGlyphButton(symbol: "ellipsis", size: 26, iconSize: 13, help: "", colors: colors) { [weak self] in
        self?.showMenu()
    }
    private var colors = SidebarColors()
    private let iconBox = SpaceCardIconBox()
    private var renameField: NSTextField?
    /// What the mouse-down was on, for its mouse-up to act only on the same target.
    private var pressed: SpaceCardClick?

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        self.actions = actions
        let palette = store.space(spaceID)?.theme.palette ?? SpaceTheme.presets[0].palette
        background = PaletteBackgroundView(palette: palette)
        list = SpaceListView(spaceID: spaceID, store: store, ui: ui, actions: actions, favicons: favicons)
        list.showsNewTab = false
        super.init(frame: .zero)
        move.onDrag = { [weak self] event in self?.onMove?(event) }
        wantsLayer = true
        layer?.cornerRadius = Self.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        symbol.imageScaling = .scaleNone
        for v in [background, emoji, symbol, iconBox, title, list, brush, move, more] as [NSView] { addSubview(v) }
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func sync() {
        withObservationTracking {
            guard let s = store.space(spaceID) else { return }
            emoji.stringValue = s.emoji
            symbol.image = SpaceIconImage.glyph(for: s, points: 13)
            title.stringValue = s.title
            background.palette = s.theme.palette
            colors = SidebarColors(s.theme.palette)
        } onChange: { [weak self] in
            Task { @MainActor in self?.sync() }
        }
        title.textColor = colors.textSecondary
        symbol.contentTintColor = colors.textSecondary
        for b in [brush, more] { b.colors = colors }
        iconBox.tint = colors.textSecondary
        move.tint = colors.isDark ? NSColor.white.withAlphaComponent(0.55) : colors.glyph
        needsLayout = true
    }

    /// The detached card loses the Library material behind its translucent palette.
    /// Restore a neutral backing in the snapshot only, leaving the live card untouched.
    func dragImage() -> NSImage? {
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        guard let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        context.setBlendMode(.destinationOver)
        context.setFillColor(NSColor(white: colors.isDark ? 0.2 : 0.75, alpha: 1).cgColor)
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil))
        context.fillPath()
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    private func showMenu() {
        guard let event = NSApp.currentEvent,
              let down = NSEvent.mouseEvent(with: .rightMouseDown, location: event.locationInWindow, modifierFlags: [],
                                            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1),
              let m = SpaceMenu.make(spaceID: spaceID, store: store, ui: ui, actions: actions, anchor: self, from: .library) else { return }
        NSMenu.popUpContextMenu(m, with: down, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        SpaceMenu.make(spaceID: spaceID, store: store, ui: ui, actions: actions, anchor: self, from: .library)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        background.frame = bounds
        let es = emoji.intrinsicContentSize
        let ew = ceil(emoji.attributedStringValue.size().width)
        emoji.frame = NSRect(x: 25.5 - ew / 2 - SidebarText.inset, y: 25 - es.height / 2, width: ew + 2 * SidebarText.inset, height: es.height)
        symbol.frame = NSRect(x: 12.5, y: 12, width: 26, height: 26)
        iconBox.frame = symbol.frame
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: 44 - SidebarText.inset, y: 25 - th / 2, width: max(0, 213 - 13 - 44) + 2 * SidebarText.inset, height: th)
        renameField?.frame = title.frame
        brush.frame = NSRect(x: 213 - 13, y: 12, width: 26, height: 26)
        // The first pinned row is centred 64 pt down: rows are 41 pt, 3 pt into the list.
        list.frame = NSRect(x: 0, y: 40.5, width: w, height: max(0, h - 40.5 - 42))
        move.frame = NSRect(x: 22 - 13, y: h - 21 - 13, width: 26, height: 26)
        more.frame = NSRect(x: 217.5 - 13, y: h - 21 - 13, width: 26, height: 26)
    }

    private func target(of event: NSEvent) -> SpaceCardClick? {
        let p = convert(event.locationInWindow, from: nil)
        return SpaceCardClick.action(inIconBox: iconBox.frame.contains(p), onName: renameField == nil && title.frame.contains(p))
    }

    override func mouseDown(with event: NSEvent) {
        pressed = target(of: event)
        if pressed == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let was = pressed else { return super.mouseUp(with: event) }
        pressed = nil
        guard target(of: event) == was, let s = store.space(spaceID) else { return }
        switch was {
        case .editIcon:
            CraLog.note("spaces card click: edit icon")
            actions.changeSpaceIcon(s, iconBox)
        case .rename:
            CraLog.note("spaces card click: rename")
            beginRename(s)
        }
    }

    // MARK: Rename in place

    private func beginRename(_ space: Space) {
        guard renameField == nil else { return }
        let f = NSTextField(string: space.title)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = title.font
        f.textColor = colors.textPrimary
        f.delegate = self
        f.cell?.isScrollable = true
        f.frame = title.frame
        renameField = f
        addSubview(f)
        title.isHidden = true
        DispatchQueue.main.async { [weak self, weak f] in
            guard let f, let w = self?.window else { return }
            w.makeKey()
            w.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
        }
    }

    private func endRename() {
        guard let f = renameField else { return }
        renameField = nil
        f.delegate = nil
        if let w = window, let editor = f.currentEditor(), w.firstResponder === editor { w.makeFirstResponder(nil) }
        f.removeFromSuperview()
        title.isHidden = false
    }

    private func commitRename() {
        guard let f = renameField, var space = store.space(spaceID) else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        endRename()
        guard !name.isEmpty, name != space.title else { return }
        space.rename(to: name)
        store.updateSpace(space)
    }

    func control(_ control: NSControl, textView: NSTextView, shouldChangeCharactersIn range: NSRange,
                 replacementString string: String?) -> Bool {
        let next = (textView.string as NSString).replacingCharacters(in: range, with: string ?? "")
        return next.count <= Space.maximumTitleLength
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { endRename(); return true }
        if sel == #selector(NSResponder.insertNewline(_:)) { commitRename(); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitRename() }

    /// For `cra://debug?spacesCard=`: the centre of the name or the icon's box in window points, and what shows.
    func debugPoint(_ part: String) -> NSPoint? {
        let r = part == "icon" ? iconBox.frame : part == "name" ? title.frame : nil
        return r.map { convert(NSPoint(x: $0.midX, y: $0.midY), to: nil) }
    }
    func debugHoverIcon() { iconBox.debugHover() }
    var debugLook: String { "field=\(renameField == nil ? 0 : 1) dash=\(iconBox.debugDashShown ? 1 : 0)" }
}

extension SpacesManagerView {
    /// `cra://debug?spacesCard=`: Library ▸ Spaces' first card, which takes a click on its name or icon box (`part`),
    /// the pointer on its icon box, or tells what shows.
    static func debugFirstCard(in window: NSWindow?) -> (point: (String) -> NSPoint?, hoverIcon: () -> Void, look: () -> String)? {
        guard let card = ViewSnapshot.find("SpaceManagerCard", in: window) as? SpaceManagerCard else { return nil }
        return ({ card.debugPoint($0) }, { card.debugHoverIcon() }, { card.debugLook })
    }
}

/// A Spaces card's icon box: Arc 1.176 draws a dashed square around it while the pointer is on it, with the tip
/// "Edit Space icon" (Toni's capture, 30 Nov 2026). The card takes the click (SpaceCardClick); Change Space Icon…
/// points its popover here.
private final class SpaceCardIconBox: NSView {
    var tint: NSColor = .secondaryLabelColor { didSet { dash.strokeColor = tint.cgColor } }
    private let dash = CAShapeLayer()
    private var hovering = false { didSet { dash.isHidden = !hovering } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dash.fillColor = nil
        dash.lineWidth = 1
        dash.lineDashPattern = [3, 2]
        dash.isHidden = true
        dash.actions = ["strokeColor": NSNull(), "hidden": NSNull(), "path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(dash)
        _ = ArcTooltipAnchorView.attach(to: self, help: "Edit Space icon")
        setAccessibilityLabel("Edit Space icon")
    }

    required init?(coder: NSCoder) { fatalError() }

    // The card takes the click; the tip and the hover come from tracking areas.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        dash.frame = bounds
        dash.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    func debugHover() { hovering = true }
    var debugDashShown: Bool { !dash.isHidden }
}

/// The card's four-way arrow starts a native drag from the original grab point.
private final class SpaceMoveHandle: NSView {
    var onDrag: (NSEvent) -> Void = { _ in }
    var tint: NSColor = .secondaryLabelColor { didSet { glyph.contentTintColor = tint } }
    private let glyph = NSImageView()
    private var press: NSEvent?

    override init(frame: NSRect) {
        super.init(frame: frame)
        glyph.image = SidebarSymbols.image("arrow.up.and.down.and.arrow.left.and.right", size: 13, weight: .medium)
        glyph.imageScaling = .scaleNone
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
        setAccessibilityLabel("Move Space")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glyph.frame = bounds
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { press = event }
    override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        self.press = nil
        onDrag(press)
    }
    override func mouseUp(with event: NSEvent) { press = nil }
}

/// The cards' row. Like the tab lists (SidebarListScrollView) it stays off responsive scrolling,
/// which would take a gesture's events past the window's scroll monitor once it starts here:
/// a swipe that starts with the cards at their end has to reach the monitor to leave the Library.
final class SpacesStripScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
}
