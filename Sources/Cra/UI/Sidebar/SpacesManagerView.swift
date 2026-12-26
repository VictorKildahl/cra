import AppKit

/// Arc 1.171's Library ▸ Spaces, which "Manage Spaces…" opens (spaceManager). Measured from a 2x
/// capture of Arc's window (1 Nov): every space is a 240 pt card in its own theme, 24 pt apart,
/// starting 27 pt right of the rail, 48 pt below the window top and above its bottom. A card has
/// the space's icon, name and a brush (Edit Theme Color…) on a row 25 pt down, its pinned and
/// Today lists from 64 pt down, and a move handle and a ••• menu 22 pt above its bottom. A +
/// (New Space) sits 33 pt after the last card, centred.
enum SpacesManagerMetrics {
    static let card: CGFloat = 240
    static let gap: CGFloat = 24
    static let lead: CGFloat = 27
    static let inset: CGFloat = 48
    static let plus: CGFloat = 30
    static let plusGap: CGFloat = 33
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
    private lazy var plus = SpaceManagerAddButton(target: self, action: #selector(newSpace))

    /// The + takes the window's space colours (Arc 1.172.1, 8 Nov 2026: a cream disc with a dark +
    /// in an olive space; the blue one measured 1 Nov was a blue space's).
    var accent: (fill: NSColor, ink: NSColor) {
        get { plus.colors }
        set { plus.colors = newValue }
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
/// Arc's do (SpaceCardClick): the header reveals the icon's dashed square on hover, and one click on the name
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
    /// Only while the space is locked.
    private var lockView: LockedSpaceView?
    private lazy var brush: SidebarGlyphButton = SidebarGlyphButton(
        symbol: "paintbrush.pointed.fill", size: 30, height: 30, iconSize: 12, help: L10n.tr("Edit Theme Color"), colors: colors) { [weak self] in
        guard let self, let s = self.store.space(self.spaceID) else { return }
        self.actions.editSpaceThemeBeside(s, self, self.brush)
    }
    /// Dragging it carries the card along the row; where it is let go is the space's new place.
    private let move = SpaceMoveHandle()
    var onMove: ((NSEvent) -> Void)?
    private lazy var more = SidebarGlyphButton(
        symbol: "ellipsis", size: 30, height: 30, iconSize: 14, help: "", colors: colors) { [weak self] in
        self?.showMenu()
    }
    private var colors = SidebarColors()
    private let header = SpaceCardHover()
    private let iconBox = SpaceCardIconBox()
    private var renameField: NSTextField?
    private var renameMonitor: Any?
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
        // Clip the palette to the card, leaving the shadow outside it.
        background.layer?.cornerRadius = Self.corner
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        clipsToBounds = false
        layer?.shadowOpacity = 0.15
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: 1)
        symbol.imageScaling = .scaleNone
        header.layer?.cornerRadius = 9
        header.onHover = { [weak self] inside in self?.iconBox.showDash(inside) }
        for button in [brush, more] { button.hoverFillFrame = NSRect(x: 1, y: 1, width: 28, height: 28) }
        for v in [background, header, iconBox, emoji, symbol, title, list, brush, move, more] as [NSView] { addSubview(v) }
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
            let locked = store.isLocked(space: spaceID)
            list.isHidden = locked
            if locked {
                let shown = lockView ?? LockedSpaceView(.sidebar) { [weak self] in
                    guard let self else { return }
                    actions.unlockSpace(spaceID)
                }
                if lockView == nil {
                    addSubview(shown)
                    lockView = shown
                }
                shown.show(space: s.title, light: !colors.isDark)
            } else if let shown = lockView {
                shown.removeFromSuperview()
                lockView = nil
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.sync() }
        }
        let ink = colors.isDark ? NSColor.white : .black
        title.textColor = colors.sectionTitle
        symbol.contentTintColor = colors.textPrimary.withAlphaComponent(1)
        header.fill = ink.withAlphaComponent(colors.isDark ? 0.1 : 0.06)
        iconBox.fill = colors.hoverFill
        iconBox.tint = ink.withAlphaComponent(0.3)
        brush.colors = colors
        brush.tint = iconBox.tint
        brush.hoverTint = ink.withAlphaComponent(0.82)
        more.colors = colors
        more.tint = colors.glyph
        move.tint = colors.glyph
        move.fill = colors.hoverFill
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
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil)
        header.frame = NSRect(x: 8, y: 7, width: w - 16, height: 36)
        let es = emoji.intrinsicContentSize
        let ew = ceil(emoji.attributedStringValue.size().width)
        emoji.frame = NSRect(x: 26 - ew / 2 - SidebarText.inset, y: 25 - es.height / 2, width: ew + 2 * SidebarText.inset, height: es.height)
        symbol.frame = NSRect(x: 13, y: 12, width: 26, height: 26)
        iconBox.frame = symbol.frame.insetBy(dx: 1, dy: 1)
        brush.frame = NSRect(origin: NSPoint(x: w - 41, y: 10), size: brush.size)
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: 44 - SidebarText.inset, y: 25 - th / 2, width: max(0, brush.frame.minX - 44) + 2 * SidebarText.inset, height: th)
        renameField?.frame = title.frame
        // The first pinned row is centred 64 pt down: rows are 41 pt, 3 pt into the list.
        list.frame = NSRect(x: 0, y: 40.5, width: w, height: max(0, h - 40.5 - 42))
        lockView?.frame = list.frame
        move.frame = NSRect(x: 8, y: h - 36, width: 28, height: 28)
        more.frame = NSRect(origin: NSPoint(x: w - 37, y: h - 37), size: more.size)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let visibleTitle = title.frame.intersection(visibleRect)
        if !visibleTitle.isEmpty { addCursorRect(visibleTitle, cursor: .iBeam) }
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
        f.textColor = title.textColor
        f.delegate = self
        f.cell?.isScrollable = true
        f.frame = title.frame
        renameField = f
        addSubview(f)
        title.isHidden = true
        // Clicking an empty part of the Library doesn't move first responder.
        renameMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak f] event in
            if let f, event.window === f.window, !f.bounds.contains(f.convert(event.locationInWindow, from: nil)) {
                self?.commitRename()
            }
            return event
        }
        DispatchQueue.main.async { [weak f] in
            guard let f, let w = f.window else { return }
            w.makeKey()
            w.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endRename() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func endRename() {
        guard let f = renameField else { return }
        if let renameMonitor { NSEvent.removeMonitor(renameMonitor) }
        renameMonitor = nil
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
    func debugHoverIcon() { header.pointerHoverChecked(true) }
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

/// The header, icon and move handle each track their own visible area as the strip scrolls.
private class SpaceCardHover: NSView, PointerHovering {
    var onHover: ((Bool) -> Void)?
    var fill = NSColor.clear { didSet { if pointerHovered { layer?.backgroundColor = fill.cgColor } } }
    private(set) var pointerHovered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() { super.updateTrackingAreas(); trackPointer() }
    override func mouseEntered(with event: NSEvent) { pointerHoverChecked(true) }
    override func mouseExited(with event: NSEvent) { pointerHoverChecked(false) }
    override func viewDidHide() { pointerHoverChecked(false) }
    override func viewDidUnhide() { recheckPointer() }

    func pointerHoverChecked(_ inside: Bool) {
        guard inside != pointerHovered else { return }
        pointerHovered = inside
        SidebarHoverFade.fill((inside ? fill : .clear).cgColor, on: layer, fade: .tabRowButton)
        onHover?(inside)
    }
}

/// Change Space Icon… points its popover here.
private final class SpaceCardIconBox: SpaceCardHover {
    var tint: NSColor = .secondaryLabelColor { didSet { dash.strokeColor = tint.cgColor } }
    private let dash = CAShapeLayer()
    func showDash(_ show: Bool) { dash.isHidden = !show }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = 6
        dash.fillColor = nil
        dash.lineWidth = 1
        dash.lineDashPattern = [3, 2]
        dash.isHidden = true
        dash.actions = ["strokeColor": NSNull(), "hidden": NSNull(), "path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(dash)
        _ = ArcTooltipAnchorView.attach(to: self, help: L10n.tr("Edit Space icon"))
        setAccessibilityLabel(L10n.tr("Edit Space icon"))
    }

    required init?(coder: NSCoder) { fatalError() }

    // The card takes the click; the tip and the hover come from tracking areas.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        dash.frame = bounds
        dash.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6, cornerHeight: 6, transform: nil)
    }

    var debugDashShown: Bool { !dash.isHidden }
}

/// The card's four-way arrow starts a native drag from the original grab point.
private final class SpaceMoveHandle: SpaceCardHover {
    var onDrag: (NSEvent) -> Void = { _ in }
    var tint: NSColor = .secondaryLabelColor { didSet { glyph.contentTintColor = tint } }
    private let glyph = NSImageView()
    private var press: NSEvent?

    override init(frame: NSRect) {
        super.init(frame: frame)
        glyph.image = SidebarSymbols.image("arrow.up.and.down.and.arrow.left.and.right", size: 13, weight: .semibold)
        glyph.imageScaling = .scaleNone
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
        _ = ArcTooltipAnchorView.attach(to: self, help: L10n.tr("Drag to Reorder Space"))
        setAccessibilityLabel(L10n.tr("Move Space"))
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

/// Arc 1.177 fills the disc from the rim in, with a small pulse on entry only.
private final class SpaceManagerAddButton: NSButton, PointerHovering {
    private let core = CALayer()
    var colors: (fill: NSColor, ink: NSColor) = (.white, .black) {
        didSet { core.backgroundColor = colors.fill.cgColor; refresh() }
    }
    private(set) var pointerHovered = false

    init(target: AnyObject, action: Selector) {
        let side = SpacesManagerMetrics.plus
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        self.target = target
        self.action = action
        isBordered = false
        image = SidebarSymbols.image("plus", size: 15, weight: .semibold)
        imagePosition = .imageOnly
        toolTip = L10n.tr("New Space")
        setAccessibilityLabel(L10n.tr("New Space"))
        wantsLayer = true
        layer?.cornerRadius = side / 2
        core.frame = bounds
        core.cornerRadius = side / 2
        core.transform = CATransform3DMakeScale(0, 0, 1)
        layer?.addSublayer(core)
        core.backgroundColor = colors.fill.cgColor
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        layer?.backgroundColor = (pointerHovered ? colors.ink : colors.fill).cgColor
        contentTintColor = pointerHovered ? colors.fill : colors.ink
    }

    override func updateTrackingAreas() { super.updateTrackingAreas(); trackPointer() }
    override func mouseEntered(with event: NSEvent) { pointerHoverChecked(true) }
    override func mouseExited(with event: NSEvent) { pointerHoverChecked(false) }
    override func viewDidHide() { pointerHoverChecked(false) }
    override func viewDidUnhide() { recheckPointer() }

    func pointerHoverChecked(_ inside: Bool) {
        guard inside != pointerHovered else { return }
        pointerHovered = inside
        refresh()
        core.removeAnimation(forKey: "fill")
        layer?.removeAnimation(forKey: "pulse")
        guard inside, !ReduceMotion.isOn, let layer else { return }
        let fill = CABasicAnimation(keyPath: "transform.scale")
        fill.fromValue = 1
        fill.toValue = 0
        fill.duration = 0.15
        fill.timingFunction = CAMediaTimingFunction(name: .linear)
        core.add(fill, forKey: "fill")

        // AppKit places the button layer's anchor at its corner. Keep its centre still.
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [1.0, 1, 1.13, 1].map { (scale: CGFloat) in
            let shift = bounds.midX * (1 - scale)
            return NSValue(caTransform3D: CATransform3DMakeAffineTransform(
                CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: shift, ty: shift)))
        }
        pulse.keyTimes = [0, 0.25, 0.62, 1]
        pulse.duration = 0.20
        pulse.calculationMode = .cubic
        layer.add(pulse, forKey: "pulse")
    }
}
