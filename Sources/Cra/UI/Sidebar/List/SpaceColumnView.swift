import AppKit
import SwiftUI

/// One space's page in the pager: Arc's favorites grid and space header, fixed, over the
/// space's tab list, which scrolls (Arc 1.170). All AppKit: a space switch or swipe moves this
/// view's layer and nothing in it lays out or re-renders.
@MainActor
final class SpaceColumnView: NSView {
    let spaceID: UUID
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let favicons: FaviconCache
    private let favorites: FavoritesGridView
    private let header: SpaceHeaderView
    private let list: SpaceListView
    /// In the favorites' and the list's place while the space is locked (#929).
    private var lockView: LockedSpaceView?
    private let lockObservation = ObservationGate()
    func prepareControlGlass(_ prepare: Bool) {
        favorites.preparesControlGlass = prepare
        list.preparesControlGlass = prepare
    }

    @discardableResult
    func setPagerVisible(_ visible: Bool, catchUpNow: Bool = true) -> Bool {
        list.setPagerVisible(visible, catchUpNow: catchUpNow)
    }

    /// True once this column is laid out at a non-zero size and its list is synced and current.
    var isPagerReady: Bool {
        bounds.width > 0 && bounds.height > 0 && list.isPagerReady
    }

    /// How far SpacePagerView holds the favorites left of their place (see holdFavorites).
    private var favoritesShift: CGFloat = 0

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache,
         frame: NSRect = .zero, pagerVisible: Bool = true) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        favorites = FavoritesGridView(spaceID: spaceID, store: store, ui: ui, actions: actions, favicons: favicons)
        header = SpaceHeaderView(spaceID: spaceID, store: store, ui: ui, actions: actions)
        // Defer first list sync until layout gives the column non-zero bounds so rows materialize once.
        list = SpaceListView(spaceID: spaceID, store: store, ui: ui, actions: actions, favicons: favicons,
                             pagerVisible: pagerVisible, deferInitialSync: true)
        super.init(frame: frame)
        wantsLayer = true
        favorites.onHeightChange = { [weak self] animated in self?.relayout(animated: animated) }
        header.onHiddenChange = { [weak self] in self?.relayout(animated: true) }
        header.onDragOver = { [weak self] id in self?.favorites.dragOverName(id) }
        list.header = header
        addSubview(list)
        addSubview(header)
        // Over the header: with no favorites the header is laid out at the column's top, over the 8 pt "Add to
        // Favorites" strip, and as the frontmost view taking sidebar items it got every drag there, so a space whose
        // empty-state card was closed took no first favorite (#1095). Clicks still reach the header: the grid lets
        // them through where it has no tile.
        addSubview(favorites)
        syncLock()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func syncLock() {
        var name: String?, light = true
        lockObservation.track({
            guard let space = store.space(spaceID) else { return }
            if store.isLocked(space: spaceID) { name = space.title }
            light = !ui.shownPalette(of: space).isDark
        }) { [weak self] in self?.syncLock() }
        guard let name else {
            guard let lockView else { return }
            lockView.removeFromSuperview()
            self.lockView = nil
            favorites.isHidden = false
            list.isHidden = false
            return place(animated: false)
        }
        if lockView == nil {
            let v = LockedSpaceView(.sidebar) { [weak self] in
                guard let self else { return }
                self.actions.unlockSpace(self.spaceID)
            }
            addSubview(v)
            lockView = v
            favorites.isHidden = true
            list.isHidden = true
        }
        lockView?.show(space: name, light: light)
        place(animated: false)
    }

    /// Scenarios (#1095): the row `id` dragged over the space's name, handed on as the header's draggingUpdated does.
    func debugDragOverName(_ id: UUID) { header.onDragOver?(id) }

    override var isFlipped: Bool { true }

    // A press between the favorites, the header and the list (or in the favorites' gaps, which pass
    // it on) moves the window once it moves 3 pt, as the list's empty space does (#547).
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var press = WindowDragGesture(source: "sidebar column")
    private var allowsWindowDrag: Bool {
        SidebarWindowDrag.movesWindow(in: .emptySpace,
                                      disableEmptySpaceDrag: store.settings.disableSidebarEmptyWindowDrag)
    }
    override func mouseDown(with event: NSEvent) {
        if allowsWindowDrag { press.begin(event) } else { _ = press.finish() }
    }
    override func mouseDragged(with event: NSEvent) {
        if allowsWindowDrag { press.drag(event) } else { _ = press.finish() }
    }
    override func mouseUp(with event: NSEvent) { _ = press.finish() }

    private func relayout(animated: Bool) {
        guard animated, window != nil else { needsLayout = true; return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            place(animated: true)
        }
    }

    override func layout() {
        super.layout()
        place(animated: false)
    }

    /// Arc's favorites sit beside its space pager, not on a page (AX tree, 25 Oct), so a swipe
    /// between spaces that share them (#154) leaves the tiles still. SpacePagerView shifts each
    /// of the two pages' copies back by the page's offset and shows the nearer page's one.
    func holdFavorites(shift: CGFloat, shown: Bool) {
        let alpha: CGFloat = shown ? 1 : 0
        guard shift != favoritesShift || favorites.alphaValue != alpha else { return }
        favoritesShift = shift
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        favorites.setFrameOrigin(NSPoint(x: 8 + shift, y: favorites.frame.minY))
        favorites.alphaValue = alpha
        CATransaction.commit()
    }

    /// While the strip settles onto this page from one with the same favorites on the render server, the tiles
    /// run the strip's spring the other way, from `x` back, so they stay still on screen (#154, #1069).
    func holdFavoritesStill(against spring: CASpringAnimation, from x: CGFloat) {
        guard let still = spring.copy() as? CASpringAnimation else { return }
        still.fromValue = -x
        favorites.layer?.add(still, forKey: Self.holdKey)
    }

    /// The favorites' copy on this page shows (a settle hides the ones on pages it crosses, #1488).
    var showsFavorites: Bool { !favorites.isHidden && favorites.alphaValue > 0 && favorites.frame.height > 1 }

    func endFavoritesHold() { favorites.layer?.removeAnimation(forKey: Self.holdKey) }

    var debugFavoriteSwipeFill: String? { favorites.debugSwipeFill }

    func setFavoriteSwipeTint(_ tint: FavoriteSwipeTint?, settlingTo palette: SpacePalette? = nil, velocity: Double? = nil) {
        favorites.setSwipeTint(tint, settlingTo: palette, velocity: velocity)
    }

    /// How far right of their place the favorites show now, mid-hold.
    var favoritesHoldOffset: CGFloat {
        guard let layer = favorites.layer, let shown = layer.presentation() else { return 0 }
        return shown.position.x - layer.position.x
    }

    private static let holdKey = "settle hold"

    /// Arc 1.171 (one space, live, 31 Oct) places everything under the favorites from the tiles'
    /// bottom, or with no favorites from the URL field's (the column starts 8 pt under it, where
    /// the first tile's top goes): the header's hover fill 8–44 pt below, 8 pt in from both
    /// sides like the tiles (measured 1 Nov), the divider line 54.5 pt below. With the header
    /// hidden the line is 18.5 pt under the tiles, 15.5 pt under the URL field.
    private func place(animated: Bool) {
        let w = bounds.width
        let fh = favorites.height(forWidth: w - 16)
        let set = { (v: NSView, f: NSRect) in if v.frame != f { animated ? (v.animator().frame = f) : (v.frame = f) } }
        set(favorites, NSRect(x: 8 + favoritesShift, y: 0, width: w - 16, height: fh))
        let tiles = lockView == nil ? favorites.tilesBottom(forWidth: w - 16) : nil
        // Keep empty columns clipped at their own top; only favorite notes use the pager's overhang.
        layer?.masksToBounds = tiles == nil
        // A Blank Window (Arc 1.172 captures, 6 Nov): its header sits 5 pt higher than a space's
        // with no favorites, and its tabs 1.5 pt closer under it.
        let blank = store.isBlank(space: spaceID)
        let base = tiles ?? (blank ? -13 : -8)
        set(header, NSRect(x: 8, y: base + 8, width: w - 16, height: header.isHidden ? 0 : 36))
        // The list's line sits 11.5 pt into it (3 pt inset, then halfway down the 18 pt divider).
        let top = base + (!header.isHidden ? (blank ? 41.5 : 43) : tiles == nil ? 4 : 7)
        set(list, NSRect(x: 0, y: top, width: w, height: max(0, bounds.height - top)))
        lockView?.frame = NSRect(x: 0, y: top, width: w, height: max(0, bounds.height - top))
    }
}

// MARK: - Space header

/// The space's emoji and name. Arc 1.171 (live, 1 Nov): a click collapses or expands the pinned
/// tabs; on hover the fill comes in, the chevron takes the icon's place and the ••• button
/// (sidebarSpaceEditButton) shows at the trailing edge, all in one frame. The ••• and a
/// right-click open the same space menu at the pointer. Collapsed, the chevron points right. Arc keeps
/// it in the icon's place while collapsed; Cra shows the icon at rest and the chevron only on hover
/// (X DM, 4 Nov), except for a space without an icon, where the chevron is all that shows the state.
/// Arc 1.176.0 (Toni's captures, 1 Dec 2026) does the same, a double-click on the name only collapses
/// and expands, and a space with nothing pinned has nothing to collapse: one click on its name renames
/// it in place, and the pointer on it shows only the ••• (SpaceHeaderLook).
/// A Blank Window's header, Arc 1.172 2x captures (6 Nov): the name's glyphs 16.5 pt from the
/// window's edge, "Move to…" (grey, 11 pt medium, 49 pt wide) ending 25.5 pt from the sidebar's
/// edge. The offsets are fitted on Cra's own captures of the same points. Arc 1.176.0 puts a space's
/// name there too while the space has no icon and no chevron shows (about 17 pt in, 30 Nov, 1 Dec).
enum BlankHeader {
    static let titleX: CGFloat = 16.5 - 10 + 1.5
    static let moveToEnd: CGFloat = 25.5 - 10.5
}

final class SpaceHeaderView: NSView, NSTextFieldDelegate {
    let spaceID: UUID
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let emoji = EmojiLabel.sidebar(size: 14)
    private let title = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    /// An Icon-tab glyph in the emoji's place.
    private let symbol = NSImageView()
    private let chevron = ChevronTurnView()
    /// Holds the chevron at a fixed 20 pt frame, so it turns about its own centre while layout
    /// moves the box.
    private let chevronBox = NSView()
    private lazy var more = SidebarGlyphButton(symbol: "ellipsis", size: 24, height: 24, iconSize: 13, weight: .semibold, help: "", colors: colors) { [weak self] in
        self?.showMenu(NSApp.currentEvent)
    }
    /// Rename Space…: the name turns into a field and the ••• into Arc's "Done".
    private let done = NSTextField.sidebarLabel(size: 10, weight: .semibold)
    private var renameField: NSTextField?
    /// A Blank Window's header (Arc 1.172, #220): "This Window" with no icon or chevron, and
    /// "Move to…" at its end while the pointer is over the sidebar, which sends the window's tabs
    /// to a space.
    private var blank = false
    private let moveTo = NSTextField.sidebarLabel(size: 11, weight: .medium)
    /// Arc's pressed "Move to…": a pill behind it while its menu is open (white 10 % over the dark
    /// sidebar, 27.5 pt tall, 11 pt before the text and 12.5 pt after it).
    private let moveToPill = NSView()
    private var columnHovering = false { didSet { if columnHovering != oldValue { refresh() } } }
    private var hovering = false { didSet { if hovering != oldValue { refresh() } } }
    /// Arc keeps the hover look while the space menu is open.
    private var menuOpen = false { didSet { if menuOpen != oldValue { refresh() } } }
    /// A Today tab is dragged over the name of a collapsed pinned section, and the tab let go here is pinned (#1014,
    /// CollapsedPinnedDrop). Arc 1.17x (offline copy, real drag, 30 Nov 2026) lights a band the header's height across
    /// the whole sidebar, edge to edge with square corners, lighter than the sidebar (+24/+24/+20 on a light yellow
    /// theme), the chevron showing and the ••• hidden, in place of the hover's rounded fill.
    private var dropTargeted = false { didSet { if dropTargeted != oldValue { refresh() } } }
    private let dropBand = CALayer()
    private var collapsed = false
    /// The space has something pinned, which the header collapses; with nothing pinned it renames.
    private var hasPinned = false
    private var colors = SidebarColors()
    private let observation = ObservationGate()
    /// The column lays out again when Arc's single-space mode hides or shows the header.
    var onHiddenChange: (() -> Void)?
    /// A sidebar row is dragged over the name: the closed Favorites card comes back for it (FavoritesEmptyCardDrop).
    var onDragOver: ((UUID) -> Void)?

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        self.actions = actions
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        // Pixel-fitted to Arc's 2x capture (chevron.down 12.5 bold, ellipsis 13 semibold; #57).
        chevron.image = SidebarSymbols.image("chevron.down", size: 12.5, weight: .bold)
        chevron.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
        chevronBox.addSubview(chevron)
        done.stringValue = L10n.tr("Done")
        done.isHidden = true
        symbol.imageScaling = .scaleNone
        moveTo.stringValue = L10n.tr("Move to…")
        moveTo.isHidden = true
        moveToPill.wantsLayer = true
        moveToPill.layer?.cornerRadius = 8
        moveToPill.isHidden = true
        for v in [emoji, symbol, title, chevronBox, more, done, moveToPill, moveTo] { addSubview(v) }
        dropBand.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
        dropBand.isHidden = true
        layer?.insertSublayer(dropBand, at: 0)
        // The band reaches past the header's 8 pt insets to the column's edges.
        clipsToBounds = false
        layer?.masksToBounds = false
        registerForDraggedTypes([.craSidebarItem])
        Self.all.add(self)
        sync()
    }

    private var columnTracking: NSTrackingArea?
    private weak var trackedColumn: NSView?
    /// "Move to…" follows the pointer over the whole column, not just the header.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let t = columnTracking { trackedColumn?.removeTrackingArea(t) }
        columnTracking = nil
        guard let column = superview else { return }
        trackedColumn = column
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
                               userInfo: ["column": true])
        column.addTrackingArea(t)
        columnTracking = t
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func sync() {
        var hide = false
        let wasCollapsed = collapsed
        observation.track({
            guard let space = store.space(spaceID) else { return }
            emoji.stringValue = space.emoji
            symbol.image = SpaceIconImage.glyph(for: space, points: 13)
            title.stringValue = space.title
            blank = space.standaloneWindowID != nil
            colors = SidebarColors(ui.shownPalette(of: space))
            collapsed = store.isPinnedCollapsed(spaceID)
            hasPinned = !store.isLocked(space: spaceID) && store.item(space.pinnedContainerID)?.children.isEmpty == false
            hide = store.hidesSpaceHeader(spaceID)
        }) { [weak self] in self?.sync() }
        if collapsed != wasCollapsed { turnChevron() }
        refresh()
        if hide != isHidden {
            isHidden = hide
            onHiddenChange?()
        }
    }

    private func refresh() {
        let look = self.look, lit = look.lit
        title.textColor = colors.sectionTitle
        done.textColor = colors.textTertiary
        chevron.contentTintColor = colors.textSecondary
        more.tint = colors.textSecondary
        let showsChevron = look.showsChevron
        chevron.alphaValue = showsChevron ? 1 : 0
        emoji.alphaValue = showsChevron ? 0 : 1
        symbol.alphaValue = showsChevron ? 0 : 1
        symbol.contentTintColor = colors.textSecondary
        more.colors = colors
        more.isHidden = !lit || renameField != nil || blank || dropTargeted
        done.isHidden = renameField == nil
        moveTo.textColor = colors.textTertiary
        moveTo.isHidden = !blank || !(columnHovering || hovering || menuOpen)
        moveToPill.isHidden = !blank || !menuOpen
        moveToPill.layer?.backgroundColor = (colors.isDark ? NSColor.white.withAlphaComponent(0.1) : colors.hoverFill).cgColor
        if blank {
            chevron.alphaValue = 0
            layer?.backgroundColor = .clear
            needsLayout = true
            return
        }
        // Arc's dark header fill is white 0.10, a little lighter than its rows' (1 Nov).
        let fill = colors.isDark ? NSColor.white.withAlphaComponent(0.1) : colors.hoverFill
        layer?.backgroundColor = (look.showsFill && !dropTargeted ? fill : .clear).cgColor
        // The drop band: white 0.32 measured on a light theme; dark themes weren't measured (Cra's hover white 0.1 there).
        dropBand.isHidden = !dropTargeted
        if dropTargeted { placeDropBand() }
        dropBand.backgroundColor = NSColor.white.withAlphaComponent(colors.isDark ? 0.1 : 0.32).cgColor
        needsLayout = true
    }

    /// A drag over the collapsed name lights the header as the pointer does: the band shows the chevron (#1014).
    private var look: SpaceHeaderLook {
        SpaceHeaderLook(hasIcon: !(emoji.stringValue.isEmpty && symbol.image == nil), hasPinned: hasPinned,
                        collapsed: collapsed, lit: hovering || menuOpen || renameField != nil || dropTargeted)
    }

    /// Arc points the chevron down while the pinned tabs show and right while they are collapsed,
    /// and turns it a quarter over about 0.12 s (a 60 fps capture, 1 Nov), about the chevron's own
    /// centre (#944; ChevronTurnView).
    private func turnChevron() {
        chevron.turn(to: collapsed ? .pi / 2 : 0, duration: window != nil ? 0.12 : nil)
    }

    /// For the harness: the chevron's resting angle in radians and where it turns about (its layer's centre).
    var debugChevronTurn: CGFloat { chevron.angle }

    /// `cra://debug?hover=SpaceHeaderView`: hovered as if the pointer were on it, until it moves.
    func debugHover() { hovering = true }
    /// `cra://debug?spaceHeaderHover=` (#2116): whether it draws as under the pointer.
    var debugHovering: Bool { hovering }

    private static let all = NSHashTable<SpaceHeaderView>.weakObjects()
    /// Settings ▸ Tabs ▸ Text size changed: the names take their size (#1919).
    static func densityChanged() { for h in all.allObjects { h.needsLayout = true } }
    /// `cra://debug?favoritesScale=` (#1919): the name's size in points.
    var debugNameSize: CGFloat { title.font?.pointSize ?? 0 }

    /// `cra://debug?spaceHeaderLook=`: where the name's glyphs start, whether the icon's box, the chevron, a
    /// row fill, the ••• and the name field show.
    var debugLook: String {
        let fill = (layer?.backgroundColor?.alpha ?? 0) > 0
        return String(format: "name=%g box=%d chevron=%d fill=%d more=%d field=%d", title.frame.minX + SidebarText.inset,
                      look.showsIconBox ? 1 : 0, chevron.alphaValue > 0 ? 1 : 0, fill ? 1 : 0, more.isHidden ? 0 : 1,
                      renameField == nil ? 0 : 1)
    }

    /// Arc 1.171, 2x captures (1 Nov): a 14.5 pt emoji centred in the icon's 26 pt box 5 pt in (its
    /// line box sits 0.75 pt low), the chevron (13 pt semibold) in the icon's place, the name (13 pt
    /// semibold) 36 pt in, the ••• (24 pt fill in a 26 pt frame) centred 18.5 pt from the trailing edge.
    /// The name stops 2 pt before that frame, or 8.5 pt from the edge while the button is hidden. With
    /// nothing in the icon's box (no icon and no chevron) the name starts where a Blank Window's does.
    override func layout() {
        super.layout()
        // Text size past Arc's grows the name with the titles (TabSize.spaceNameSize, #1919).
        let nameSize = SidebarDensitySetting.current.spaceNameSize
        if title.font?.pointSize != nameSize { title.font = .systemFont(ofSize: nameSize, weight: .semibold) }
        let h = bounds.height, w = bounds.width
        let es = emoji.intrinsicContentSize
        let ew = emoji.attributedStringValue.size().width
        emoji.frame = emoji.frameHoldingInk(NSRect(x: 18.25 - ew / 2 - SidebarText.inset, y: (h - es.height) / 2 - 1.25,
                                                   width: ew + 2 * SidebarText.inset, height: es.height))
        symbol.frame = iconRect
        // Turned right, Arc's chevron sits a little higher than chevron.down turned about its centre.
        let (cx, cy): (CGFloat, CGFloat) = collapsed ? (18.5, h / 2 - 0.25) : (18.25, h / 2 + 0.5)
        chevronBox.frame = NSRect(x: cx - 10, y: cy - 10, width: 20, height: 20)
        more.frame = NSRect(x: w - 18.5 - 12, y: (h - 24) / 2 + 0.5, width: 24, height: 24)
        let dw = ceil(done.attributedStringValue.size().width) + 2 * SidebarText.inset
        let dh = done.intrinsicContentSize.height
        done.frame = NSRect(x: w - 5.5 - dw + SidebarText.inset, y: (h - dh) / 2, width: dw, height: dh)
        let mw = ceil(moveTo.attributedStringValue.size().width) + 2 * SidebarText.inset
        let mh = moveTo.intrinsicContentSize.height
        moveTo.frame = NSRect(x: w - BlankHeader.moveToEnd - mw + SidebarText.inset, y: (h - mh) / 2, width: mw, height: mh)
        let glyphs = moveTo.frame.insetBy(dx: SidebarText.inset, dy: 0)
        moveToPill.frame = NSRect(x: glyphs.minX - 11, y: (h - 27.5) / 2, width: glyphs.width + 23.5, height: 27.5)
        let x: CGFloat = blank || !look.showsIconBox ? BlankHeader.titleX : 36
        let end = blank ? (moveTo.isHidden ? w - 8.5 : moveTo.frame.minX - 6)
            : renameField != nil ? done.frame.minX - 6 : (more.isHidden ? w - 8.5 : w - 18.5 - 13 - 2)
        let th = title.intrinsicContentSize.height
        let tw = min(ceil(title.attributedStringValue.size().width), max(0, end - x))
        title.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: tw + 2 * SidebarText.inset, height: th)
        renameField?.frame = NSRect(x: x - SidebarText.inset, y: (h - th) / 2, width: max(0, end - x) + 2 * SidebarText.inset, height: th)
        placeDropBand()
    }

    // MARK: Drop on the name (#1014)

    /// The rows a drag of `id` pins when let go on this name, or nil when the name doesn't take it: the pinned tabs
    /// collapsed, and a Today tab (with the other picks) of this space dragged (CollapsedPinnedDrop).
    func dropRows(for id: UUID) -> [UUID]? {
        let section: CollapsedPinnedDrop.Section? = store.item(id) == nil ? nil
            : store.isFavorite(id) ? .favorites : store.isPinned(id) ? .pinned : .today
        guard CollapsedPinnedDrop.accepts(pinnedCollapsed: collapsed, blankWindow: blank, dragged: section,
                                          sameSpace: store.spaceID(ofItem: id) == spaceID) else { return nil }
        return ui.group(for: id, in: store)
    }

    /// Pins the dropped rows; the section stays collapsed.
    func pinDropped(_ rows: [UUID]) {
        store.pinDropped(rows, in: spaceID)
        CraLog.note("space name drop: pinned \(rows.count), collapsed=\(store.isPinnedCollapsed(spaceID) ? 1 : 0)")
    }

    private func draggedID(_ info: NSDraggingInfo) -> UUID? {
        guard let data = info.draggingPasteboard.data(forType: .craSidebarItem) else { return nil }
        return (try? JSONDecoder().decode(SidebarDragItem.self, from: data))?.id
    }

    private func dropRows(_ info: NSDraggingInfo) -> [UUID]? { draggedID(info).flatMap(dropRows(for:)) }

    private func dropOperation(_ info: NSDraggingInfo) -> NSDragOperation {
        let id = draggedID(info)
        if let id { onDragOver?(id) }
        dropTargeted = id.flatMap(dropRows(for:)) != nil
        return dropTargeted ? .move : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropTargeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { dropTargeted = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropTargeted = false
        guard let rows = dropRows(sender) else { return false }
        pinDropped(rows)
        return true
    }

    /// The drop band spans the column, past the header's 8 pt insets.
    private func placeDropBand() {
        dropBand.frame = CGRect(x: -frame.minX, y: 0, width: superview?.bounds.width ?? bounds.width, height: bounds.height)
    }

    /// The icon's 26 pt box: Change Space Icon… points its popover at it.
    var iconRect: NSRect { NSRect(x: 5, y: (bounds.height - 26) / 2, width: 26, height: 26) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        // From the pointer, as Clear does: the header shown again with the pointer elsewhere (the sidebar hidden and shown,
        // #2116) got no mouseExited and stayed lit until the pointer passed over it again; one made under a resting pointer
        // lights at once, and assumeInside brings its mouseExited.
        let inside = pointerIsOn
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        if inside { options.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
        if hovering != inside { hovering = inside }
    }

    private var pointerIsOn: Bool {
        guard !isHiddenOrHasHiddenAncestor, let w = window else { return false }
        let p = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        return bounds.contains(p) && visibleRect.contains(p)
    }

    // Hidden, or out of the window, with the sidebar (#2116): no longer under the pointer; back, as the pointer is now.
    override func viewDidHide() { super.viewDidHide(); hovering = false }
    override func viewDidUnhide() { super.viewDidUnhide(); hovering = pointerIsOn }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); hovering = pointerIsOn }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === columnTracking { columnHovering = true } else { hovering = true }
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === columnTracking { columnHovering = false } else { hovering = false }
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        // A Blank Window has nothing pinned to collapse; its one button is "Move to…".
        if blank {
            if !moveTo.isHidden, moveTo.frame.insetBy(dx: -6, dy: -6).contains(p) { showMenu(event) }
            return
        }
        if renameField != nil {
            if done.frame.insetBy(dx: -6, dy: -6).contains(p) { commitRename() }
            return
        }
        // With nothing pinned the first click opens the field, and a double-click's second lands in it. With
        // something pinned a click collapses or expands; a double-click on the name puts back what its first click
        // did and renames. The pair's first click toggled here only if it came within the double-click interval
        // (the first could have been the •••'s, which keeps its clicks).
        let firstToggled = toggledAt.map { event.timestamp - $0 <= NSEvent.doubleClickInterval } ?? false
        switch look.click(clickCount: event.clickCount, onName: p.x >= iconRect.maxX, firstClickToggled: firstToggled) {
        case .toggle:
            store.togglePinnedCollapsed(spaceID)
            toggledAt = event.timestamp
        case .rename(let undoToggle):
            toggledAt = nil
            if undoToggle { store.togglePinnedCollapsed(spaceID) }
            CraLog.note(event.clickCount == 2 ? "space header double-click: rename\(undoToggle ? ", pinned tabs put back" : "")"
                        : "space header click: rename")
            beginRename()
        }
    }

    /// When this header's last click collapsed or expanded the pinned tabs, for a double-click's
    /// second click to put them back.
    private var toggledAt: TimeInterval?

    override func menu(for event: NSEvent) -> NSMenu? {
        renameField == nil ? makeSpaceMenu() : nil
    }

    /// The ••• opens the menu where it was clicked, as a right-click does (Arc pops it up at the
    /// pointer, not under the button). The button acts on mouse-up, and a context menu needs a
    /// mouse-down to place itself, so it gets one at the same point.
    private func showMenu(_ event: NSEvent?) {
        guard let event, let m = makeSpaceMenu(),
              let down = NSEvent.mouseEvent(with: .rightMouseDown, location: event.locationInWindow, modifierFlags: [],
                                            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        menuOpen = true
        NSMenu.popUpContextMenu(m, with: down, for: self)
        menuOpen = false
        if let w = window { hovering = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menuOpen = true }
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        menuOpen = false
        if let w = window { hovering = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    /// "Move to…": the spaces, in the sidebar's order, each taking this window's tabs (#220).
    private func moveToMenu() -> NSMenu {
        let m = NSMenu()
        for space in store.orderedSpaces {
            MenuItems.add(m, space: space) { [store, actions, spaceID] in
                guard store.isBlank(space: spaceID) else { return }
                actions.moveBlankWindow(space.id)
            }
        }
        return m
    }

    /// The menu a right-click or the ••• opens, whose Rename Space… turns the name into a field; also
    /// `cra://debug?spaceMenu=` (#413). A right-click on the list's empty part opens the same menu with
    /// `renamesInPlace` off, as Arc 1.176.0 does: Rename Space… there opens Arc's dialog.
    func makeSpaceMenu(renamesInPlace: Bool = true) -> NSMenu? {
        if blank { return moveToMenu() }
        return SpaceMenu.make(spaceID: spaceID, store: store, ui: ui, actions: actions, anchor: self,
                              rename: renamesInPlace ? { [weak self] in self?.beginRename() } : nil)
    }

    // MARK: Rename (Arc: isEditingSpaceHeader, "Sidebar space header done button")

    func beginRename() {
        guard renameField == nil, let space = store.space(spaceID) else { return }
        let f = NSTextField(string: space.title)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = title.font
        f.textColor = colors.textPrimary
        f.delegate = self
        f.cell?.isScrollable = true
        renameField = f
        addSubview(f)
        title.isHidden = true
        refresh()
        DispatchQueue.main.async { [weak self, weak f] in
            guard let f, let w = self?.window else { return }
            // The sidebar sliding out at the edge is a panel that becomes key only when a click needs
            // it, and a click on a row doesn't: the field showed selected while keys went to the page (#424).
            w.makeKey()
            w.makeFirstResponderTakingKeys(f)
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
        if let w = window { hovering = bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
        refresh()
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
}

/// The native menu lives in a separate AppKit window. Moving into that window
/// must not retract the floating sidebar that owns the menu.
@MainActor
final class SpaceContextMenu: NSMenu, NSMenuDelegate {
    private weak var sidebar: FloatingSidebarPanel?

    init(sidebar: FloatingSidebarPanel?) {
        self.sidebar = sidebar
        super.init(title: "")
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("Space menus are built from the current Space") }

    func menuWillOpen(_ menu: NSMenu) { sidebar?.spaceMenuWillOpen(menu) }
    func menuDidClose(_ menu: NSMenu) { sidebar?.spaceMenuDidClose(menu) }
}

/// Arc 1.171's space menu (SpaceMenu.swift), item for item (SpaceMenuLayout), for the space
/// header's ••• and right-click, the list's empty part, the sidebar's top bar, the Library's Spaces
/// page and the dock's icons (#339). `rename` renames in place, as the header's own menu does;
/// without it Rename Space… opens Arc 1.176.0's dialog (SpaceRenameDialog).
@MainActor
enum SpaceMenu {
    static func make(spaceID id: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, anchor: NSView,
                     from origin: SpaceMenuLayout.Origin = .header, rename: (() -> Void)? = nil) -> NSMenu? {
        guard let space = store.space(id) else { return nil }
        let isOpen = store.focusedSpaceID(window: ui.windowID) == id
        let m = SpaceContextMenu(sidebar: anchor.floatingSidebarPanel)
        m.autoenablesItems = false
        let containers = SpaceContainerRule.offers(spaceProfile: space.profileID, incognito: store.isIncognito(space: id),
                                                   enabled: store.settings.tabContainersEnabled)
            && !store.containers(forSpace: id).isEmpty
        let sections = SpaceMenuLayout.sections(spaceCount: store.orderedSpaces.count, incognito: store.isIncognito(space: id),
                                                headerHidden: store.hidesSpaceHeader(id), from: origin, containers: containers,
                                                lock: store.lockState(space: id))
        for (i, section) in sections.enumerated() {
            if i > 0 { m.addItem(.separator()) }
            for item in section {
                // From the dock, a space that isn't open opens first for what shows in its sidebar.
                let open: () -> Void = SpaceMenuLayout.opensSpaceFirst(item, from: origin, spaceIsOpen: isOpen)
                    ? { store.focusSpace(id, window: ui.windowID) } : {}
                add(item, to: m, space: space, store: store, ui: ui, actions: actions, anchor: anchor, open: open, rename: rename)
            }
        }
        return m
    }

    private static func add(_ item: SpaceMenuLayout.Item, to m: NSMenu, space: Space, store: SidebarStore, ui: SidebarUIState,
                            actions: SidebarActions, anchor: NSView, open: @escaping () -> Void, rename: (() -> Void)?) {
        let id = space.id
        let lockTitle = { (command: String) in L10n.lookup(SpaceLockCommand.name(command, name: "", state: store.lockState(space: id))) }
        switch item {
        case .changeIcon:
            MenuItems.add(m, L10n.tr("Change Space Icon…")) { [weak anchor] in if let anchor { actions.changeSpaceIcon(space, anchor) } }
        case .rename:
            MenuItems.add(m, L10n.tr("Rename Space…")) {
                open()
                if let rename { rename() } else { actions.renameSpace(space) }
            }
        case .editTheme:
            MenuItems.add(m, L10n.tr("Edit Theme Color…")) { open(); actions.editSpaceTheme(space) }
        case .setProfile:
            let profiles = MenuItems.submenu(m, L10n.tr("Set Profile"))
            MenuItems.add(profiles, store.profileName(nil), on: space.profileID == nil) { store.setProfile(nil, forSpace: id) }
            for p in store.profiles {
                MenuItems.add(profiles, p.name, on: space.profileID == p.id) { store.setProfile(p.id, forSpace: id) }
            }
            profiles.addItem(.separator())
            MenuItems.add(profiles, L10n.tr("New Profile…")) { actions.newProfile(id) }
        case .defaultContainer:
            addDefaultContainers(to: MenuItems.submenu(m, L10n.tr("Default Container")), space: space, store: store)
        case .searchEngine:
            let tab = store.focusedSpaceID(window: ui.windowID) == id ? store.selectedTabID(window: ui.windowID) : nil
            addEngines(to: m, tab: tab, space: space, store: store, actions: actions)
        case .newFolder where store.settings.folderCards:
            // On Open folders on cards Dia's New Group: an empty Group N at the top of the space's Today.
            MenuItems.add(m, action: "newFolder", title: L10n.lookup(TabGroupEdits.commandName("newFolder", name: L10n.key("New Folder"), cards: true)),
                          enabled: store.newGroupPlace(inSpace: id) != nil) {
                open()
                if let group = store.newGroup(inSpace: id) { ui.renamingID = group }
            }
        case .newFolder:
            MenuItems.add(m, action: "newFolder") {
                open()
                ui.renamingID = store.newFolder(inSpace: id)?.id
            }
        case .liveFolders:
            SidebarMenus.addLiveFolderPlugins(to: MenuItems.submenu(m, L10n.tr("Live Folders")), space: id, store: store, window: anchor.sheetWindow)
        case .lock:
            MenuItems.add(m, action: SpaceLockCommand.toggle, title: lockTitle(SpaceLockCommand.toggle)) { actions.lockSpace(space) }
        case .lockNow:
            MenuItems.add(m, action: SpaceLockCommand.toggle, title: lockTitle(SpaceLockCommand.toggle)) { store.lock(space: id) }
        case .unlock:
            MenuItems.add(m, action: SpaceLockCommand.toggle, title: lockTitle(SpaceLockCommand.toggle)) { actions.unlockSpace(id) }
        case .removeLock:
            MenuItems.add(m, action: SpaceLockCommand.remove, title: lockTitle(SpaceLockCommand.remove)) { actions.removeSpaceLock(id) }
        case .export:
            let cards = store.settings.folderCards
            let title = SpaceMenuTitle.named(space.title, in: TabGroupEdits.exportRow(cards: cards, space: L10nSlots.at(0)))
            let export = MenuItems.submenu(m, title)
            for s in store.orderedSpaces {
                MenuItems.add(export, space: s, enabled: s.id != id) {
                    store.exportSpace(id, intoFolderIn: s.id)
                }
            }
        case .manageSpaces:
            MenuItems.add(m, action: "manageSpaces") { actions.manageSpaces() }
        case .hideSpaceHeader:
            MenuItems.add(m, L10n.tr("Hide Space Header")) { store.settings.showSpaceHeaderOnSingleSpace = false }
        case .showSpaceHeader:
            // Turns back on whichever hid it: Settings ▸ Tabs ▸ Space header, or Arc's single-space mode.
            MenuItems.add(m, L10n.tr("Show Space Header")) { store.showSpaceHeader() }
        case .delete:
            MenuItems.add(m, action: "deleteSpace", title: L10n.tr("Delete Space")) { actions.deleteSpace(space) }
        }
    }
}

extension SpaceMenu {
    /// Discussion #1749, not in Arc: the container new tabs in this space open in (⌘T, the command bar, links from other
    /// apps), in Move to Container ▸'s form: No Container, then each container with its dot, ✓ on the space's.
    static func addDefaultContainers(to menu: NSMenu, space: Space, store: SidebarStore) {
        let current = SpaceContainerRule.defaultContainer(space.defaultContainerID, spaceProfile: space.profileID,
                                                         incognito: store.isIncognito(space: space.id), in: store.tabContainers)
        MenuItems.add(menu, L10n.tr("No Container"), on: current == nil) { store.setDefaultContainer(nil, forSpace: space.id) }
        menu.addItem(.separator())
        for c in store.containers(forSpace: space.id) {
            MenuItems.add(menu, c.name, on: c.id == current, image: SidebarMenus.containerDot(c.color)) {
                store.setDefaultContainer(c.id, forSpace: space.id)
            }
        }
    }

    /// The Space menu targets its selected page. A tab menu always targets the clicked row.
    static func addEngines(to menu: NSMenu, tab: UUID?, space: Space, store: SidebarStore, actions: SidebarActions) {
        guard let page = tab.flatMap(actions.pageEngine) else {
            addSearchEngines(to: MenuItems.submenu(menu, L10n.tr("Search Engine")), space: space, store: store)
            return
        }
        let engines = MenuItems.submenu(menu, L10n.tr("Engines"))
        engines.addItem(.sectionHeader(title: L10n.tr("Web Engine for This Page")))
        for item in WebEngineMenu.items {
            MenuItems.add(engines, item.title, on: page.current == item.engine, image: WebEngineMenu.logo(item.logo)) {
                page.choose(item.engine)
            }
        }
        engines.addItem(.separator())
        engines.addItem(.sectionHeader(title: L10n.tr("Search Engine for This Space")))
        addSearchEngines(to: engines, space: space, store: store)
    }

    /// GitHub #306, not in Arc: the engine the command bar searches in this space, in the Set Profile
    /// submenu's form. "Default" follows Settings ▸ Advanced's engine (the profile's).
    static func addSearchEngines(to menu: NSMenu, space: Space, store: SidebarStore) {
        let profile = store.profilePath(space: space.id)
        let fallback = SearchEngines.shared.defaultEngine(profilePath: profile, legacy: store.settings.searchEngine)
        let choices = ChromiumSearchEngine.spaceChoices(among: SearchEngines.shared.keywords(profilePath: profile, custom: store.settings.customSearchEngines))
        let current = space.searchEngine?.lowercased()
        MenuItems.add(menu, L10n.tr("Default (\(fallback.name))"), on: current == nil) { store.setSearchEngine(nil, forSpace: space.id) }
        menu.addItem(.separator())
        for e in choices {
            MenuItems.add(menu, e.name, on: current == e.keyword.lowercased()) { store.setSearchEngine(e.keyword, forSpace: space.id) }
        }
    }
}

/// Closure-backed menu items for AppKit menus.
@MainActor
enum MenuItems {
    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    @discardableResult
    static func add(_ menu: NSMenu, _ title: String, enabled: Bool = true, on: Bool? = nil, image: NSImage? = nil, _ run: @escaping () -> Void) -> NSMenuItem {
        let a = Action(run)
        let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: "")
        item.target = a
        item.representedObject = a
        item.isEnabled = enabled
        item.image = image
        if let on { item.state = on ? .on : .off }
        menu.addItem(item)
        return item
    }

    @discardableResult
    static func add(_ menu: NSMenu, space: Space, enabled: Bool = true, on: Bool? = nil,
                    _ run: @escaping () -> Void) -> NSMenuItem {
        let title = SpaceMenuTitle.plain(space.title)
        let item = add(menu, title.title, enabled: enabled, on: on, run)
        item.setVisibleImage(SpaceMenuIcon.image(for: space))
        SpaceMenuTitle.apply(title, to: item)
        return item
    }

    /// A row for a KeyBindings command: its name, unless the menu words it its own way (Arc's
    /// "Pin Tab" for pinTab), and its shortcut on the right, as in the menu bar (#89).
    @discardableResult
    static func add(_ menu: NSMenu, action id: String, title: String? = nil, enabled: Bool = true, on: Bool? = nil,
                    _ run: @escaping () -> Void) -> NSMenuItem {
        let item = add(menu, title ?? L10n.lookup(KeyBindingRegistry.shared.action(id)?.name ?? id), enabled: enabled, on: on, run)
        item.showShortcut(of: id)
        return item
    }

    static func submenu(_ menu: NSMenu, _ title: String) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = sub
        menu.addItem(item)
        return sub
    }

    static func submenu(_ menu: NSMenu, _ title: SpaceMenuTitle.Value) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let item = NSMenuItem(title: title.title, action: nil, keyEquivalent: "")
        SpaceMenuTitle.apply(title, to: item)
        item.submenu = sub
        menu.addItem(item)
        return sub
    }
}

// MARK: - Favorites

struct FavoriteSwipeTint: Equatable {
    let from: SpacePalette
    let to: SpacePalette
    let progress: Double
}

/// Arc's "top apps": a 4-wide grid of favorite tiles, 8 pt apart, and under it a strip that
/// opens into "Add to Favorites" while a tab is dragged over it. With none, Arc's empty-state
/// card stands in for the tiles until its × closes it. Arc shares them between spaces; in Cra
/// every space has its own. While the toolbar is hidden the profile's pinned extensions sit
/// over the tiles in a grid of their own (PinnedExtensionGrid), as in Arc.
final class FavoritesGridView: NSView {
    private static let all = NSHashTable<FavoritesGridView>.weakObjects()
    var preparesControlGlass = false {
        didSet {
            guard preparesControlGlass != oldValue else { return }
            for tile in tiles.values { tile.refreshGlassPreparation() }
        }
    }

    /// `cra://debug?favoriteSlot=<n>|none`: the focused space's tiles open slot `n` as a tab dragged over them does, or
    /// close it again, with the drag's slide.
    static func debugOpenSlot(space: UUID, slot: Int?) {
        guard let grid = all.allObjects.first(where: { $0.spaceID == space && $0.window?.isVisible == true }) else { return }
        grid.drop = slot.map { Drop(id: UUID(), slot: $0) }
    }

    /// `cra://debug?favoritesDropTarget=<label>` (#1095): what a tab dragged to the middle of the focused space's
    /// "Add to Favorites" strip is offered to, as AppKit picks it: the frontmost view there that takes sidebar items.
    static func debugDropTarget(space: UUID) -> String {
        guard let grid = all.allObjects.first(where: { $0.spaceID == space && $0.window?.isVisible == true }),
              let root = grid.window?.contentView, !grid.strip.isHidden else { return "no strip" }
        let p = grid.convert(NSPoint(x: grid.strip.frame.midX, y: grid.strip.frame.midY), to: nil)
        return debugDestination(at: p, in: root)
    }

    /// The frontmost view under `p` (window coordinates) that takes sidebar items, as AppKit picks a drag's destination.
    private static func debugDestination(at p: NSPoint, in root: NSView) -> String {
        func destination(_ v: NSView) -> NSView? {
            guard !v.isHidden, v.bounds.contains(v.convert(p, from: nil)) else { return nil }
            for child in v.subviews.reversed() { if let d = destination(child) { return d } }
            return v.registeredDraggedTypes.contains(.craSidebarItem) ? v : nil
        }
        return destination(root).map { String(describing: type(of: $0)) } ?? "none"
    }

    /// `cra://debug?favoritesNameDrag=<label>&row=<id>|end` (#1095): the row `id` dragged over the focused space's name,
    /// handed on as the header does, or `end` the drag ending. Reads whether the "Drag to add Favorites" card shows,
    /// and what a drag at its middle is offered to.
    static func debugNameDrag(space: UUID, row: String) -> String {
        guard let grid = all.allObjects.first(where: { $0.spaceID == space && $0.window?.isVisible == true }),
              let root = grid.window?.contentView else { return "no favorites" }
        if row == "end" { sidebarDragEnded() } else if let id = UUID(uuidString: row) {
            (grid.superview as? SpaceColumnView)?.debugDragOverName(id)
        }
        guard !grid.card.isHidden else { return "card=0" }
        root.layoutSubtreeIfNeeded()
        let p = grid.card.convert(NSPoint(x: grid.card.bounds.midX, y: grid.card.bounds.midY), to: nil)
        return "card=1 target=\(debugDestination(at: p, in: root))"
    }

    /// The drag that `debugCardDrag` makes, from `start` until it is let go.
    private static var debugDrag: PageFileDrop.Info?

    /// `cra://debug?favoritesCardDrag=<label>&step=<step>` (#1095): the focused space's open tab dragged over its
    /// Favorites through the views' own dragging methods, as AppKit calls them for a pointer drag, which a scenario
    /// cannot make. `start` begins the drag as the tab's row does; `name` brings it over the space's name and `strip`
    /// over the drop strip in front of the name's top; `card` onto the card and `list` off it again; `drop` lets go on
    /// the card and `end` anywhere else, as the row's session ends. `through` is another window's drag crossing this
    /// window's list, and `away` its end in that window; `look` changes nothing. Then the card as drawn, "hidden", or its look
    /// (FavoritesEmptyCard.debugLook) and the size of the image the drag shows, "<w>x<h>".
    static func debugCardDrag(space: UUID, tab: UUID?, step: String) -> String {
        guard let grid = all.allObjects.first(where: { $0.spaceID == space && $0.window?.isVisible == true }),
              let window = grid.window, let tab, let data = try? JSONEncoder().encode(SidebarDragItem(id: tab)) else { return "no grid" }
        let card = grid.card
        func centre(_ v: NSView) -> NSPoint { v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil) }
        let info = debugDrag ?? {
            let pb = NSPasteboard(name: .init("dk.kildahl.cra.test-sidebar-drag"))
            pb.clearContents()
            pb.setData(data, forType: .craSidebarItem)
            let writer = NSPasteboardItem()
            writer.setData(data, forType: .craSidebarItem)
            let item = NSDraggingItem(pasteboardWriter: writer)
            // The row at its own size, as SpaceListView.beginDrag gives it.
            let row = NSSize(width: grid.bounds.width, height: 36)
            item.setDraggingFrame(NSRect(origin: .zero, size: row), unscaled: NSImage(size: row))
            return PageFileDrop.Info(pasteboard: pb, location: .zero, window: window, mask: [.move, .copy, .generic, .private], items: [item])
        }()
        debugDrag = info
        func letGo() {
            grid.ui.draggingID = nil
            sidebarDragEnded()
            debugDrag = nil
        }
        switch step {
        case "look":
            break
        case "start":
            grid.ui.draggingID = tab
        case "name":
            guard let header = grid.superview?.subviews.lazy.compactMap({ $0 as? SpaceHeaderView }).first else { return "no name" }
            info.draggingLocation = centre(header)
            _ = header.draggingEntered(info)
        case "strip":
            info.draggingLocation = centre(grid.strip)
            _ = grid.strip.draggingEntered(info)
        case "card":
            info.draggingLocation = centre(card)
            _ = card.draggingEntered(info)
        case "list":
            info.draggingLocation.y -= FavoritesEmptyCard.height
            card.draggingExited(info)
        case "drop":
            _ = card.performDragOperation(info)
            card.draggingEnded(info)
            letGo()
        case "end":
            letGo()
        case "through":
            // A drag from another window crosses this window's list and goes back: the list keeps the dragged id
            // (SpaceListView.dragUpdated), as it does for a drag that starts in it.
            func listDocument(in v: NSView) -> SpaceListDocument? {
                if let d = v as? SpaceListDocument, !d.isHiddenOrHasHiddenAncestor { return d }
                return v.subviews.lazy.compactMap(listDocument).first
            }
            guard let document = window.contentView.flatMap(listDocument) else { return "no list" }
            info.draggingLocation = centre(document)
            _ = document.draggingEntered(info)
            document.draggingExited(info)
        case "away":
            // That drag ends in its own window: its source clears its own window's drag and tells every grid.
            sidebarDragEnded()
            debugDrag = nil
        default:
            return "no step \(step)"
        }
        guard !card.isHidden else { return "hidden" }
        let image = info.items.first.map { "\(Int($0.draggingFrame.width))x\(Int($0.draggingFrame.height))" } ?? "none"
        return "\(card.debugLook) \(image)"
    }

    /// Settings ▸ Tabs ▸ Tab height or Text size changed (Discussions #637): the tiles take their new
    /// height, and the column moves the list under them. "Fit more in a narrow sidebar" (#988) also sizes the
    /// pinned extensions' icons again.
    static func densityChanged() {
        for g in all.allObjects {
            if g.window != nil, g.window?.isVisible != true { g.stale = true } else { g.sync() }
            g.needsLayout = true
            // Corners (CornerRoundness) can change with no tile changing size, so every tile lays out again.
            for t in g.tiles.values { t.needsLayout = true }
            g.onHeightChange(false)
        }
    }

    /// Scenarios (cra://debug?corners=<label>, Ideas #1755): the shown grid's first tile's corner as drawn, as
    /// "tile=<r>", or nil without one.
    static func debugTileCorner(ui: SidebarUIState) -> String? {
        for g in all.allObjects where g.ui === ui {
            guard let w = g.window, w.isVisible, !g.isHiddenOrHasHiddenAncestor,
                  let t = g.order.lazy.compactMap({ g.tiles[$0] }).first(where: { $0.frame.height > 0 }) else { continue }
            return String(format: "tile=%.0f", t.layer?.cornerRadius ?? -1)
        }
        return nil
    }

    /// Scenarios (cra://debug?sidebarRowMetrics=<label>, Discussions #637): the shown grid's first tile, as
    /// "tile=<width>x<height>", or nil without one.
    static func debugTileMetrics(ui: SidebarUIState) -> String? {
        for g in all.allObjects where g.ui === ui {
            guard let w = g.window, w.isVisible, !g.isHiddenOrHasHiddenAncestor,
                  let t = g.order.lazy.compactMap({ g.tiles[$0] }).first(where: { $0.frame.height > 0 }) else { continue }
            return String(format: "tile=%.0fx%.0f", t.frame.width, t.frame.height)
        }
        return nil
    }

    /// Scenarios (cra://debug?rowPoint=<id>, #1124): the middle of the shown favorite's tile, top-left screen coordinates
    /// as SpaceListView.debugRowPoint gives a row's, or nil when it isn't shown.
    static func debugTileWindowPoint(_ itemID: UUID, ui: SidebarUIState) -> (NSPoint, NSWindow)? {
        for grid in all.allObjects where grid.ui === ui {
            guard let t = grid.tiles[itemID], let w = t.window, w.isVisible, !t.isHiddenOrHasHiddenAncestor else { continue }
            return (t.convert(NSPoint(x: t.bounds.midX, y: t.bounds.midY), to: nil), w)
        }
        return nil
    }

    static func debugTilePoint(_ itemID: UUID, ui: SidebarUIState) -> NSPoint? {
        for g in all.allObjects where g.ui === ui {
            guard let t = g.tiles[itemID], let w = t.window, w.isVisible, !t.isHiddenOrHasHiddenAncestor,
                  let top = NSScreen.screens.first?.frame.maxY else { continue }
            let p = w.convertPoint(toScreen: t.convert(NSPoint(x: t.bounds.midX, y: t.bounds.midY), to: nil))
            return NSPoint(x: p.x, y: top - p.y)
        }
        return nil
    }

    /// Scenarios (cra://debug?favoritesGrid=<label>, Discussions #988): the shown grid as drawn, "tiles=<n> perRow=<k>
    /// tile=<w>x<h>", "tiles=0" when no space's grid has a tile. Every space's column has a grid, so it is the one with tiles.
    /// ⌃Space's first stops (SidebarKeyRing, #1387): the space's favorites as the grid shows them.
    static func keyRingFavorites(ui: SidebarUIState, space: UUID) -> [UUID] {
        guard let g = all.allObjects.first(where: { $0.ui === ui && $0.spaceID == space && $0.window != nil }) else { return [] }
        return g.order.filter { (g.tiles[$0]?.frame.height ?? 0) > 0 && g.tiles[$0]?.isHidden == false }
    }

    /// Scenarios (cra://debug?keyRing=, #1387): the favorites that draw ⌃Space's ring, by title.
    static func debugKeyRing(ui: SidebarUIState, space: UUID) -> [String] {
        guard let g = all.allObjects.first(where: { $0.ui === ui && $0.spaceID == space && $0.window != nil }) else { return [] }
        return g.order.compactMap { id in g.tiles[id]?.keyRingLayer != nil ? g.store.item(id)?.displayTitle ?? "?" : nil }
    }

    static func debugGrid(ui: SidebarUIState) -> String? {
        for g in all.allObjects where g.ui === ui {
            guard let w = g.window, w.isVisible, !g.isHiddenOrHasHiddenAncestor else { continue }
            let shown = g.order.compactMap { g.tiles[$0] }.filter { $0.frame.height > 0 }
            guard let first = shown.first else { continue }
            let perRow = shown.filter { abs($0.frame.minY - first.frame.minY) < 0.5 }.count
            return String(format: "tiles=%d perRow=%d tile=%.0fx%.0f", shown.count, perRow, first.frame.width, first.frame.height)
        }
        return "tiles=0"
    }

    /// Scenarios (cra://debug?favoritesLastRow=, Discussions #1456): the shown favorites' last row as drawn,
    /// "tiles=<n> tile=<w>x<h>" with its leftmost tile's size, or "tiles=0" when no shown grid has a tile.
    static func debugLastRow(ui: SidebarUIState) -> String? {
        for grid in all.allObjects where grid.ui === ui {
            guard grid.window?.isVisible == true, !grid.isHiddenOrHasHiddenAncestor else { continue }
            let shown = grid.order.compactMap { grid.tiles[$0] }.filter { $0.frame.height > 0 }
            guard let last = shown.max(by: { $0.frame.minY < $1.frame.minY }) else { continue }
            let row = shown.filter { abs($0.frame.minY - last.frame.minY) < 0.5 }
            let first = row.min { $0.frame.minX < $1.frame.minX } ?? last
            return String(format: "tiles=%d tile=%.0fx%.0f", row.count, first.frame.width, first.frame.height)
        }
        return "tiles=0"
    }

    /// Scenarios (cra://debug?favoritesIcons=, #1763): "pixels=<on>/<n> off=<px>", the shown favorites' icons that start
    /// on a whole device pixel and the farthest any sits from its cell's middle, or "tiles=0" when no shown grid has a tile.
    static func debugIcons(ui: SidebarUIState) -> String? {
        for grid in all.allObjects where grid.ui === ui {
            guard grid.window?.isVisible == true, !grid.isHiddenOrHasHiddenAncestor else { continue }
            let shown = grid.order.compactMap { grid.tiles[$0] }.filter { $0.frame.height > 0 }
            guard !shown.isEmpty else { continue }
            var on = 0, total = 0, off: CGFloat = 0
            for t in shown {
                t.layoutSubtreeIfNeeded()
                let p = t.debugIconPixels
                on += p.onPixel; total += p.total; off = max(off, p.off)
            }
            return String(format: "pixels=%d/%d off=%.2f", on, total, off)
        }
        return "tiles=0"
    }

    private let spaceID: UUID
    let store: SidebarStore
    let ui: SidebarUIState
    let actions: SidebarActions
    let favicons: FaviconCache
    var onHeightChange: (Bool) -> Void = { _ in }
    private var tiles: [UUID: FavoriteTileView] = [:]
    private var order: [UUID] = []
    private let strip = FavoritesDropStrip()
    private let card = FavoritesEmptyCard()
    private var extensionButtons: [String: ToolbarGlyphButton] = [:]
    private var extensionPins: [Pin] = []
    private var extensionAppearance: PinAppearance?
    private var extensionsStale = false
    private var favoritesID: UUID?
    private(set) var palette: SpacePalette?
    private var swipeTint: FavoriteSwipeTint?

    var debugSwipeFill: String? { order.first.flatMap { tiles[$0]?.debugFillReadout } }

    func setSwipeTint(_ tint: FavoriteSwipeTint?, settlingTo palette: SpacePalette?, velocity: Double?) {
        swipeTint = tint
        for tile in tiles.values { tile.setSwipeTint(tint, settlingTo: palette, velocity: velocity) }
    }
    private let gridObservation = ObservationGate()
    private let extensionsObservation = ObservationGate()
    /// A change came while the grid's window wasn't on screen: it syncs when the window shows (#1077).
    private var stale = false
    private var windowObservers: [NSObjectProtocol] = []
    /// Keep notes above the tiles and pinned extensions so they can drift over the row above.
    private let notesHost = MusicNotesHost()
    private var notes: [UUID: MusicNotesView] = [:]
    private var playing: [UUID: Playing] = [:]
    /// The pane of a tile that plays, among how many and cut which way.
    private struct Playing: Equatable {
        let cell: Int
        let count: Int
        let vertical: Bool
    }
    /// A drag that these favorites take came over the space's name: the card shows again, closed or not, until the drag
    /// ends (FavoritesEmptyCardDrop).
    private var nameDragged = false { didSet { if nameDragged != oldValue { sync() } } }
    /// A sidebar item dragged over the tiles and the slot held open for it (#176).
    private var drop: Drop? { didSet { if drop != oldValue { dropChanged(from: oldValue) } } }
    private struct Drop: Equatable {
        let id: UUID
        let slot: Int
    }

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        super.init(frame: .zero)
        Self.all.add(self)
        strip.onDrop = { [weak self] id in
            guard let self else { return false }
            self.store.addToFavorites(id, in: self.spaceID)
            return true
        }
        strip.onTargetChange = { [weak self] _ in self?.onHeightChange(true) }
        // A Blank Window has no favorites (Arc, #220).
        strip.accepts = { [weak self] id in
            guard let self else { return false }
            return !self.isFavorite(id) && !self.store.isBlank(space: self.spaceID)
        }
        // With no favorites and the card closed, the strip in front of the name's top gives way to the card (#1095).
        strip.givesWay = { [weak self] id in self?.dragOverName(id) ?? false }
        card.accepts = strip.accepts
        card.onDrop = strip.onDrop
        card.onDismiss = { [weak self] in
            guard let self, let id = self.favoritesID else { return }
            self.store.dismissFavoritesEmptyState(id)
        }
        // Over the card the row becomes a tile with its site's icon; a split's tile, its first pane's.
        card.tileIcon = { [weak self] id in
            guard let self, let item = self.store.item(id) else { return nil }
            let tab = item.isSplit ? self.store.children(of: id).first(where: \.isTab) : item
            return self.favicons.image(forKey: tab?.tab?.iconKey)
        }
        card.isHidden = true
        addSubview(strip)
        addSubview(card)
        addSubview(notesHost)
        registerForDraggedTypes([.craSidebarItem])
        sync()
        syncExtensions()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// A stale grid catches up as its window comes on screen (ordered in, out of the Dock), or moves to another window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        catchUp()
        guard let window else { return }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeMainNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.catchUp() }
            })
        }
    }

    private func catchUp() {
        guard window?.isVisible == true else { return }
        if stale {
            stale = false
            sync()
        }
        if extensionsStale { syncExtensions() }
    }

    /// Scenarios: count only this grid's syncs between setting the badge and reading its button.
    private var debugPinUpdate: (image: NSImage, syncs: Int)?

    static func debugPinBadge(_ id: String, text: String?, ui: SidebarUIState, space: UUID) {
        guard let grid = all.allObjects.first(where: { $0.ui === ui && $0.spaceID == space && $0.window?.isVisible == true }),
              let button = grid.extensionButtons[id], !button.isHidden,
              let image = button.subviews.compactMap({ $0 as? NSImageView }).first?.image else {
            CraLog.note("pin badge: no button image")
            return
        }
        if let text {
            grid.debugPinUpdate = (image, 0)
            let profile = grid.store.profileDirectoryName(space: space)
            let update = ExtensionActionUpdate(extensionID: id, profile: profile, targetID: nil, state: .init(badgeText: text))
            ExtensionStore.shared.applyActionUpdate(update, tab: nil)
        } else if let before = grid.debugPinUpdate {
            CraLog.note("pin badge: changed=\(image !== before.image) template=\(image.isTemplate) gridSyncs=\(before.syncs)")
        }
    }

    /// Every grid's syncs since launch, and those that ran while the grid's window wasn't on screen, for
    /// cra://debug?favoritesGrids= (#1077).
    nonisolated(unsafe) static var syncCount = 0
    nonisolated(unsafe) static var hiddenSyncCount = 0

    /// Scenarios (cra://debug?favoritesGrids=<label>, #1077): "grids=<n> inWindow=<m> shown=<k> syncs=<total since launch>
    /// hiddenSyncs=<those while their window wasn't on screen>".
    static var debugCounts: String {
        let grids = all.allObjects
        return "grids=\(grids.count) inWindow=\(grids.filter { $0.window != nil }.count) "
            + "shown=\(grids.filter { $0.window?.isVisible == true }.count) syncs=\(syncCount) hiddenSyncs=\(hiddenSyncCount)"
    }

    private func sync() {
        Self.syncCount += 1
        debugPinUpdate?.syncs += 1
        if window != nil, window?.isVisible != true { Self.hiddenSyncCount += 1 }
        var models: [(UUID, FavoriteTileModel)] = []
        var palette: SpacePalette?
        var standalone = true
        var closed = true
        var playing: [UUID: Playing] = [:]
        var draggingID: UUID?
        gridObservation.track({
            // A row's drag in this window starts or ends: the card takes or drops its drag look.
            draggingID = ui.draggingID
            guard let space = store.space(spaceID) else { return }
            palette = ui.shownPalette(of: space)
            favoritesID = space.favoritesContainerID
            standalone = store.isStandalone(space: spaceID)
            closed = store.isFavoritesEmptyStateDismissed(space.favoritesContainerID)
            let activeOnly = store.settings.sidebarGlassActiveOnly
            let monochromeTint = store.settings.usesMonochromeFavoriteGlass
            let newTabSelected = activeOnly && ui.newTabPlaceholderActive && store.focusedSpaceID(window: ui.windowID) == spaceID
            // Glass style ▸ Clear: every tile wears the clear glass at half strength, the open one lit (ClearGlass).
            let clearGlass = SidebarControlGlass.isClear(in: store.settings)
            let glassOpacity = clearGlass ? CGFloat(ClearGlass.controlStrength)
                : SidebarControlGlass.opacity(in: store.settings)
            let logoOutline = store.settings.favoriteLogoOutline
            let soundPlaying = ui.soundPlayingTabIDs
            let agents = ui.agentTabIDs
            let agentMark = MCPServer.shared.sidebarMark
            // "Fade tabs that aren’t loaded" ▸ Favorites (#1715): which favorites have a live page. Read only with the
            // tick on, so a tab loading or sleeping doesn't rebuild the grid when nothing on it fades.
            let fadeFavorites = store.settings.fadeUnloadedFavorites
            let awake = fadeFavorites ? ui.awakeTabIDs : []
            // A favorite split is one tile with a cell per pane (Arc: AppItem.childItems).
            // A dragged-out window can show those of the space its tab came from (#2589); a tile is open while the tab it
            // opened here is.
            let shownList = store.shownFavoritesID(of: space), lookedUp = shownList != space.favoritesContainerID
            for item in store.children(of: shownList) where item.isTab || item.isSplit {
                let panes = item.isSplit ? store.children(of: item.id).filter(\.isTab) : [item]
                guard !panes.isEmpty else { continue }
                // A split emits notes from its first playing music pane.
                if let cell = panes.firstIndex(where: { p in
                    p.tab.map { MusicNotes.plays(url: $0.url, soundPlaying: soundPlaying.contains(p.id)) } ?? false
                }) {
                    playing[item.id] = Playing(cell: cell, count: panes.count, vertical: item.split?.orientation == .vertical)
                }
                let open = panes.first {
                    lookedUp ? store.showsDraggedOutFavorite($0.id, window: ui.windowID)
                        : store.isSelected($0.id, inSpace: spaceID, window: ui.windowID)
                }?.id
                let cells = panes.map { p in
                    let key = p.tab?.iconKey
                    let icon = favicons.image(forKey: key)
                    if !favicons.hasOwnImage(forKey: key), let tab = p.tab {
                        // A favorite that never loaded here: its site's icon, after those of the space on screen
                        // when this space is paged out of view.
                        SiteIconLoader.shared.want(.init(
                            url: tab.url, iconKey: key, visible: store.showsSpace(spaceID, in: self, window: ui.windowID),
                            incognito: store.isIncognito(space: spaceID)), into: favicons)
                    }
                    return FavoriteTileModel.Cell(id: p.id, title: p.displayTitle, icon: icon,
                                                  glyphDark: icon == nil ? nil : favicons.glyphIsDark(forKey: key),
                                                  selectionColors: logoOutline ? favicons.selectionColors(forKey: key) : nil,
                                                  rimColor: favicons.mainColor(forKey: key),
                                                  fade: UnloadedTabFade.favoriteOpacity(fadeFavorites: fadeFavorites,
                                                                                        awake: awake.contains(p.id),
                                                                                        selected: open != nil))
                }
                let peek = panes.lazy.compactMap { self.ui.peekBadges[$0.id] }.first.map { badge -> FavoriteTileModel.Peek in
                    let icon = favicons.image(forKey: badge.iconKey)
                    return .init(icon: icon, flip: icon != nil && favicons.glyphIsDark(forKey: badge.iconKey) == self.ui.shownPalette(of: space).isDark)
                }
                let glass = FavoriteGlass(open: open != nil, newTabTakesGlass: newTabSelected, activeOnly: activeOnly,
                                          monochromeTint: monochromeTint, clear: clearGlass, controlOpacity: glassOpacity.map(Double.init))
                let title = item.isSplit && item.title == nil ? panes.map(\.displayTitle).joined(separator: " | ") : item.displayTitle
                models.append((item.id, FavoriteTileModel(title: title, cells: cells, vertical: item.split?.orientation == .vertical,
                                                          tileColor: item.tab?.tileColor, selected: open != nil, openCell: open,
                                                          unread: panes.contains(where: \.isUnread), focus: ui.keyboardFocusID == item.id,
                                                          glassOpacity: glass.opacity.map { CGFloat($0) },
                                                          monochromeGlass: glass.monochrome,
                                                          clearGlass: clearGlass,
                                                          logoOutline: logoOutline, peek: peek,
                                                          agent: MCPAgentPresence.tileShowsFace(panes: panes.map(\.id), working: agents),
                                                          agentMark: agentMark, keyRing: ui.keyRing == .item(item.id),
                                                          badge: FavoriteBadge.badge(
                                                            pages: panes.compactMap { p in p.tab.map { (url: $0.url, title: $0.savedTitle) } },
                                                            offHosts: store.settings.favoriteBadgeOffHosts ?? [],
                                                            alsoHosts: FavoriteTileView.badgeHostsForScenarios))))
            }
        }) { [weak self] in
            guard let self else { return }
            guard self.window?.isVisible == true else { self.stale = true; return }
            self.sync()
        }
        self.palette = palette
        let ids = models.map(\.0)
        let showsCard = FavoritesEmptyCardDrop.shows(hasFavorites: !ids.isEmpty, standalone: standalone, closed: closed,
                                                     draggedOverName: nameDragged)
        // Arc drops the card and moves the list up in one frame, like a first tile coming in.
        let countChanged = ids.count != order.count || showsCard == card.isHidden
        for (id, t) in tiles where !ids.contains(id) {
            t.removeFromSuperview()
            tiles[id] = nil
        }
        for (id, m) in models {
            let t = tiles[id] ?? {
                let t = FavoriteTileView(itemID: id, spaceID: spaceID, grid: self)
                tiles[id] = t
                addSubview(t, positioned: .below, relativeTo: notesHost)
                return t
            }()
            if let palette {
                t.swipeTint = swipeTint
                t.show(m, palette: palette)
            }
        }
        showNotes(playing)
        order = ids
        if let palette { strip.palette = palette; card.palette = palette }
        strip.hasFavorites = !ids.isEmpty
        // The card takes the strip's drops while it shows.
        strip.isHidden = showsCard
        card.isHidden = !showsCard
        // Arc's card under a drag that the favorites take, wherever the pointer is: no ×, its edge in the space's colour.
        card.dragging = nameDragged || draggingID.map(takes) == true
        showExtensions(extensionPins)
        needsLayout = true
        if countChanged { onHeightChange(false) }
    }

    /// Keep an overlay only while its favorite plays; `placeTiles` positions it over the playing pane.
    private func showNotes(_ playing: [UUID: Playing]) {
        self.playing = playing
        for (id, v) in notes where playing[id] == nil {
            v.removeFromSuperview()
            notes[id] = nil
        }
        for id in playing.keys {
            guard let dark = tiles[id]?.tileIsDark else { continue }
            if let v = notes[id] {
                v.dark = dark
            } else {
                let v = MusicNotesView(dark: dark)
                notes[id] = v
                notesHost.addSubview(v)
            }
        }
    }

    private struct Pin: Equatable {
        let id: String
        let icon: NSImage?
        let badge: ExtensionBadge?
        let help: String
        let enabled: Bool

        static func == (lhs: Pin, rhs: Pin) -> Bool {
            lhs.id == rhs.id && lhs.icon === rhs.icon && lhs.badge == rhs.badge
                && lhs.help == rhs.help && lhs.enabled == rhs.enabled
        }
    }

    private struct PinAppearance: Equatable {
        let tint: Color?
        let restFill: Color?
        let dark: Bool
        let iconSize: CGFloat
    }

    /// Extension actions can change frequently. Track the pins apart from the favorites so an
    /// action updates only the affected buttons and leaves the tile models and layout alone.
    private func syncExtensions() {
        extensionsStale = false
        let pins = extensionsObservation.track({ readExtensions() }) { [weak self] in
            guard let self else { return }
            guard self.window?.isVisible == true else { self.extensionsStale = true; return }
            self.syncExtensions()
        }
        showExtensions(pins)
    }

    private func readExtensions() -> [Pin] {
        // Arc (4 Nov): with the URL field in the sidebar, the pins leave it for this grid.
        guard store.space(spaceID) != nil, !store.settings.showToolbar, !store.isIncognito(space: spaceID) else { return [] }
        let ext = ExtensionStore.shared
        let profile = store.profileDirectoryName(space: spaceID)
        let ids = ext.pinnedIDs(inProfile: profile)
        guard !ids.isEmpty else { return [] }
        // The default badge colour follows the Mac even when the space has a fixed theme.
        _ = SystemAppearance.shared.isDark
        let entries = ext.entries(inProfile: profile)
        let tab = store.selectedTabID(in: spaceID, window: ui.windowID)
        let protectedMedia = tab.flatMap { ui.navState(for: $0).protectedMedia }
        return ids.compactMap { id in
            guard let entry = entries.first(where: { $0.extensionID == id }) else { return nil }
            // On a WebKit page those without a popup dim and say why (docs/protected-media.md).
            let state = ext.pinButton(id, protectedMedia: protectedMedia, help: entry.name)
            return Pin(id: id, icon: ext.toolbarIcon(for: entry, profile: profile, tab: tab),
                       badge: ext.badge(for: entry, profile: profile, tab: tab), help: state.help, enabled: state.enabled)
        }
    }

    /// The pinned extensions' buttons, in pin order; none while the toolbar shows them. Arc 1.171
    /// (4 Nov) draws each cell like a favorite tile, the tile's fill at rest and its hover fill,
    /// the 18 pt icon centred, and names it in a tooltip (its toolbar pins have none, #106).
    private func showExtensions(_ pins: [Pin]) {
        guard !pins.isEmpty || !extensionPins.isEmpty else { return }
        let appearance = PinAppearance(tint: palette?.textSecondary, restFill: palette?.pillFill, dark: palette?.isDark ?? false,
                                       iconSize: extensionGrid(forWidth: bounds.width).iconSize)
        let styleChanged = appearance != extensionAppearance
        guard styleChanged || pins != extensionPins else { return }
        let countChanged = pins.count != extensionPins.count
        let orderChanged = !pins.elementsEqual(extensionPins) { $0.id == $1.id }
        let oldPinsByID = orderChanged ? Dictionary(extensionPins.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }) : [:]
        if orderChanged {
            let ids = Set(pins.map(\.id))
            for (id, b) in extensionButtons where !ids.contains(id) {
                b.removeFromSuperview()
                extensionButtons[id] = nil
            }
        }
        let ext = ExtensionStore.shared
        let tint = appearance.tint.map(NSColor.init) ?? .secondaryLabelColor
        let restFill = appearance.restFill.map(NSColor.init) ?? .clear
        let hover = appearance.dark ? NSColor.white.withAlphaComponent(0.15) : NSColor.black.withAlphaComponent(0.09)
        for (i, p) in pins.enumerated() {
            let id = p.id
            let oldPin = orderChanged ? oldPinsByID[id] : extensionPins[i]
            guard styleChanged || oldPin != p else { continue }
            let b = extensionButtons[id] ?? {
                let b = ToolbarGlyphButton()
                b.cornerRadius = 10
                b.iconRowHeight = PinnedExtensionGrid.cellHeight
                b.action = { [weak self] in self?.actions.runExtension(id) }
                b.pinIdentity = { [weak self] in
                    self.map { .init(id: id, profile: $0.store.profileDirectoryName(space: $0.spaceID)) }
                }
                // Arc's menu for the pinned extension (#695).
                b.menuProvider = { [weak self] in
                    guard let self else { return nil }
                    let profile = self.store.profileDirectoryName(space: self.spaceID)
                    return ExtensionStore.shared.entries.first { $0.extensionID == id }.map {
                        ExtensionsMenu.actionMenu(for: $0, profile: profile, open: { [weak self] in self?.actions.openURL($0) })
                    }
                }
                extensionButtons[id] = b
                addSubview(b, positioned: .below, relativeTo: notesHost)
                return b
            }()
            b.configure(symbol: nil, image: ext.badged(p.icon, p.badge, tint: tint),
                        help: p.help, enabled: p.enabled, width: 28, iconSize: appearance.iconSize,
                        tint: tint, hover: hover)
            b.restFill = restFill
        }
        extensionPins = pins
        extensionAppearance = appearance
        if orderChanged { needsLayout = true }
        if countChanged { onHeightChange(false) }
    }

    /// None while they all fit in the URL field (`w` is its width too).
    private func extensionGrid(forWidth w: CGFloat) -> PinnedExtensionGrid {
        let n = extensionPins.count
        return PinnedExtensionGrid(count: PinnedExtensionGrid.fitsInURLField(count: n, fieldWidth: w) ? 0 : n, width: w,
                                   narrow: SidebarDensitySetting.current.narrow)
    }

    /// Arc's columns and tile frames (FavoritesLayout, #29). A drag over the tiles counts the slot
    /// it holds open, so a tab brought in from the list can add a row.
    private func grid(forWidth w: CGFloat) -> FavoritesLayout { FavoritesLayout(count: slotCount(drop), width: w, size: SidebarDensitySetting.current) }

    /// The tiles that keep a place of their own: all but the one being dragged over the grid.
    private func restingOrder(_ drop: Drop?) -> [UUID] { drop.map { d in order.filter { $0 != d.id } } ?? order }

    private func slotCount(_ drop: Drop?) -> Int { restingOrder(drop).count + (drop == nil ? 0 : 1) }

    func height(forWidth w: CGFloat) -> CGFloat {
        let top = extensionGrid(forWidth: w).favoritesOffset
        if !card.isHidden { return top + FavoritesEmptyCard.height }
        return top + grid(forWidth: w).gridHeight + (order.isEmpty ? 0 : 4) + strip.height
    }

    /// Where the header and list are placed from: the tiles' bottom (the empty-state card's
    /// while it stands in for them), the open "Add to Favorites" strip's while a tab is dragged
    /// over it, the pinned extensions' with no favorites, nil with neither.
    func tilesBottom(forWidth w: CGFloat) -> CGFloat? {
        let ext = extensionGrid(forWidth: w)
        let top = ext.favoritesOffset
        if !card.isHidden { return top + FavoritesEmptyCard.height }
        if strip.targeted { return height(forWidth: w) }
        if order.isEmpty { return ext.count == 0 ? nil : ext.height }
        return top + grid(forWidth: w).gridHeight
    }

    /// The resting strip only takes drops (AppKit finds drop targets apart from hitTest). With
    /// the header hidden and no favorites the divider sits under it, and its Clear gets the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self || v === strip ? nil : v
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let ext = extensionGrid(forWidth: w)
        // "Fit more in a narrow sidebar" draws Arc's icon size again once the sidebar is wide enough.
        if let shown = extensionAppearance, shown.iconSize != ext.iconSize { showExtensions(extensionPins) }
        for (i, pin) in extensionPins.enumerated() {
            extensionButtons[pin.id]?.isHidden = ext.count == 0
            if ext.count > 0 { extensionButtons[pin.id]?.frame = ext.frame(at: i) }
        }
        let top = ext.favoritesOffset
        let grid = grid(forWidth: w)
        notesHost.frame = bounds
        placeTiles(grid, top: top, animated: false)
        strip.frame = NSRect(x: 0, y: top + grid.gridHeight + (order.isEmpty ? 0 : 4), width: w, height: strip.height)
        card.frame = NSRect(x: 0, y: top, width: w, height: FavoritesEmptyCard.height)
    }

    /// Every tile in its slot. While a drag holds a slot open the tiles after it sit one slot
    /// along, and a favorite being dragged waits, hidden, in the open slot.
    private func placeTiles(_ grid: FavoritesLayout, top: CGFloat, animated: Bool) {
        let open = drop?.slot
        for (i, id) in restingOrder(drop).enumerated() {
            guard let t = tiles[id] else { continue }
            let f = grid.frame(at: FavoritesLayout.slot(ofTile: i, opening: open)).offsetBy(dx: 0, dy: top)
            // A tile that just came in, or was hidden, has no place to move from.
            if animated && t.frame != .zero && t.alphaValue > 0 { t.animator().frame = f } else { t.frame = f }
            if let v = notes[id], let p = playing[id] {
                // The notes rise from the playing pane's icon and slide along with their tile.
                let cells = FavoriteTileMetrics.cellFrames(in: NSRect(origin: .zero, size: f.size), count: p.count, vertical: p.vertical)
                let field = MusicNotes.field(over: cells[min(p.cell, cells.count - 1)].offsetBy(dx: f.minX, dy: f.minY))
                if animated && v.frame != .zero && !v.isHidden { v.animator().frame = field } else { v.frame = field }
            }
        }
        for (id, t) in tiles {
            let dragged = drop?.id == id
            if dragged, let open { t.frame = grid.frame(at: open).offsetBy(dx: 0, dy: top) }
            t.alphaValue = dragged ? 0 : 1
            notes[id]?.isHidden = dragged
        }
    }

    private func dropChanged(from old: Drop?) {
        let w = bounds.width
        guard window != nil, w > 0 else { needsLayout = true; return }
        let grid = grid(forWidth: w)
        // Arc 1.171 (60 fps capture, 4 Nov): the tiles slide over ~0.15 s, fast at first.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            placeTiles(grid, top: extensionGrid(forWidth: w).favoritesOffset, animated: true)
        }
        // A tab from the list can open a row, and leaving gives it back.
        if grid.rows != FavoritesLayout(count: slotCount(old), width: w, size: SidebarDensitySetting.current).rows { onHeightChange(true) }
    }

    // MARK: Drops (#176)

    /// Arc's top apps take a drop between their tiles: the tile or tab dragged over them opens a
    /// slot under the pointer, the others move aside, and letting go puts it there.
    private func dropSlot(_ info: NSDraggingInfo) -> Drop? {
        guard !order.isEmpty,
              let data = info.draggingPasteboard.data(forType: .craSidebarItem),
              let id = (try? JSONDecoder().decode(SidebarDragItem.self, from: data))?.id,
              let item = store.item(id), item.isTab || item.isSplit,
              store.isIncognito(item: id) == store.isIncognito(space: spaceID), !store.isBlank(space: spaceID) else { return nil }
        let w = bounds.width
        let top = extensionGrid(forWidth: w).favoritesOffset
        let p = convert(info.draggingLocation, from: nil)
        // The pinned extensions over the tiles take nothing.
        guard p.y >= top - FavoritesLayout.gap / 2 else { return nil }
        let grid = FavoritesLayout(count: order.filter { $0 != id }.count + 1, width: w, size: SidebarDensitySetting.current)
        return Drop(id: id, slot: grid.slot(at: CGPoint(x: p.x, y: p.y - top)))
    }

    private func dragOperation(_ info: NSDraggingInfo) -> NSDragOperation {
        drop = dropSlot(info)
        guard drop != nil else { return [] }
        return info.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dragOperation(sender) }
    /// Arc keeps a dragged favorite's slot open after it leaves the tiles (down over the header,
    /// 4 Nov); the slot closes when the drag ends or lands elsewhere. A tab from the list gives
    /// its slot back as it leaves.
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let d = drop, !order.contains(d.id) { drop = nil }
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { drop = nil }

    /// The strip and the card only add: a favorite of this grid dragged over them is not offered
    /// "Add to Favorites" (Arc shows none under its tiles).
    func isFavorite(_ id: UUID) -> Bool { order.contains(id) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let d = drop ?? dropSlot(sender), let space = store.space(spaceID) else { drop = nil; return false }
        let container = space.favoritesContainerID
        let children = store.item(container)?.children ?? []
        let resting = order.filter { $0 != d.id }
        let index = d.slot < resting.count ? (children.firstIndex(of: resting[d.slot]) ?? children.count) : children.count
        if order.contains(d.id) {
            store.moveItem(d.id, to: container, index: index)
        } else {
            ProfileMoveDialog.ask([d.id], toSpace: spaceID, in: store, over: window) { [store, spaceID] in
                store.addToFavorites(d.id, in: spaceID, at: index)
            }
        }
        if store.settings.hapticFeedbackOnReorder {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        }
        // The new order lands with the slot closing, so nothing jumps.
        sync()
        drop = nil
        return true
    }

    /// The dragged favorite's session ended: dropped elsewhere, or let go outside the sidebar.
    func favoriteDragEnded() { drop = nil }

    /// The space's name, or the strip in front of its top (#1095), has the row `id` dragged over it. Arc brings its
    /// closed card back under the pointer then, and the first favorite lands on the card. Whether the card shows now.
    @discardableResult func dragOverName(_ id: UUID) -> Bool {
        if takes(id) { nameDragged = true }
        return !card.isHidden
    }

    /// Whether these favorites take the row `id`: a tab, or a split as one tile. A folder or a group leaves the card
    /// closed.
    private func takes(_ id: UUID) -> Bool {
        let item = store.items[store.splitContaining(id)?.id ?? id]
        let row: FavoritesEmptyCardDrop.DraggedRow = item?.isTab == true ? .tab : item?.isSplit == true ? .split : .other
        return FavoritesEmptyCardDrop.comesBack(for: row, accepted: strip.accepts(id))
    }

    /// A sidebar row's or a favorite's drag session ended, wherever it was let go: every card it brought back closes
    /// again. The drag source says so for every drag; the name may not hear the end once the drag has left it.
    static func sidebarDragEnded() {
        for g in all.allObjects {
            g.nameDragged = false
            // A drag from another window that crossed this window's list left its id here (SpaceListView.dragUpdated),
            // and the source clears only its own window's: the session is over in every window, so no card keeps its
            // drag look (no ×) and no folder preview stays shut.
            if g.ui.draggingID != nil { g.ui.draggingID = nil }
        }
    }

    func spaceFavoriteIDs() -> [UUID] {
        guard let space = store.space(spaceID) else { return [] }
        return store.favoriteTabs(in: space).map(\.id)
    }
}

/// Takes a sidebar item dropped on it into the favorites: the strip under the grid, or the
/// empty-state card in its place.
class FavoritesDropTarget: NSView {
    var onDrop: (UUID) -> Bool = { _ in false }
    var accepts: (UUID) -> Bool = { _ in true }
    var onTargetChange: (Bool) -> Void = { _ in }
    /// Set at every sync of the grid, so at every settings change: only another colour paints again.
    var palette: SpacePalette? { didSet { if palette != oldValue { refresh() } } }
    private(set) var targeted = false { didSet { if targeted != oldValue { refresh(); onTargetChange(targeted) } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes([.craSidebarItem])
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {}

    fileprivate func draggedID(_ info: NSDraggingInfo) -> UUID? {
        guard let data = info.draggingPasteboard.data(forType: .craSidebarItem),
              let d = try? JSONDecoder().decode(SidebarDragItem.self, from: data), accepts(d.id) else { return nil }
        return d.id
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedID(sender) != nil else { return [] }
        targeted = true
        return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedID(sender) == nil ? [] : (sender.draggingSourceOperationMask.contains(.move) ? .move : .copy)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { targeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { targeted = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        targeted = false
        guard let id = draggedID(sender) else { return false }
        return onDrop(id)
    }
}

/// The drop strip under the grid: 6–8 pt of nothing, 36 pt "Add to Favorites" while targeted.
final class FavoritesDropStrip: FavoritesDropTarget {
    var hasFavorites = true
    private let border = CAShapeLayer()
    private let label = NSTextField.sidebarLabel(size: 11, weight: .medium)

    /// With no favorites and the card closed, a drag that reaches the strip before the space's name brings the card
    /// back in its place, as the name does (FavoritesEmptyCardDrop): the strip stays shut, and the card under the
    /// pointer takes the drag from the next move. Whether the card came back.
    var givesWay: (UUID) -> Bool = { _ in false }

    var height: CGFloat { targeted ? 36 : (hasFavorites ? 6 : 8) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = 10
        border.fillColor = nil
        border.lineWidth = 1
        border.lineDashPattern = [4, 3]
        layer?.addSublayer(border)
        label.stringValue = L10n.tr("Add to Favorites")
        label.alignment = .center
        addSubview(label)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let id = draggedID(sender), givesWay(id) { return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy }
        return super.draggingEntered(sender)
    }

    override func refresh() {
        guard let p = palette else { return }
        let colors = SidebarColors(p)
        border.strokeColor = colors.textTertiary.withAlphaComponent(targeted ? 0.6 : 0).cgColor
        layer?.backgroundColor = (targeted ? colors.hoverFill : .clear).cgColor
        label.textColor = colors.textSecondary
        label.isHidden = !targeted
    }

    override func layout() {
        super.layout()
        border.frame = bounds
        border.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 10, cornerHeight: 10, transform: nil)
        let lh = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - lh) / 2, width: bounds.width, height: lh)
    }
}

/// Arc's empty Favorites (Arc 1.171, live, 3 Nov, #157): a card where the tiles go, a star badge,
/// "Drag to add Favorites" and a line on what they are, in the space's own ink. It takes a dragged
/// tab, and its × (sidebarFavoritesEmptyStateDismissButton) closes it for good, but for a drag over the space's name
/// (FavoritesEmptyCardDrop). Measured at 2x:
/// the fill sits where the first tile would (8 pt in, 12 pt corners) and is 93.5 pt tall; a 1 pt
/// dashed line (5.5 on, 4.5 off) runs just outside it (in Cra, on its edge: see layout); the header goes 4 pt further down than
/// under a row of tiles. No hover state; a tab dragged over it makes the line solid, lightens the
/// fill and dims the rest to half. Under a drag Arc also hides the ×, tints the fill's edge and, over the card, shows
/// the dragged row as a favorite tile (FavoritesEmptyCardDrop.Look, 2x captures, 2 Dec 2026).
final class FavoritesEmptyCard: FavoritesDropTarget {
    static let fillHeight: CGFloat = 93.5
    /// Where the header is placed from, like the tiles' bottom.
    static let height: CGFloat = fillHeight + 4
    var onDismiss: () -> Void = {}
    /// A sidebar drag that the favorites take goes on, wherever the pointer is.
    var dragging = false { didSet { if dragging != oldValue { refresh() } } }
    /// The site's icon of the dragged row `id`, for the tile it becomes over the card.
    var tileIcon: (UUID) -> NSImage? = { _ in nil }
    private let fill = CAShapeLayer()
    private let border = CAShapeLayer()
    /// Arc's fill edge in the space's colour under a drag, just inside the dashed line, faint at the top and near full
    /// at the bottom (2x, dark theme: the star's colour at ~0.2 at the top, ~0.85 at the bottom, evenly between).
    private let edge = CAGradientLayer()
    private let edgeLine = CAShapeLayer()
    /// The dragged row's image components, and its frame from the pointer, per item, while the tile stands in for
    /// them; given back when the drag leaves the card. `drag` is the session's NSDraggingInfo.draggingSequenceNumber.
    private var rows: (drag: Int, items: [Int: (components: [NSDraggingImageComponent], frame: NSRect)])?
    private let content = FlippedView()
    private let badge = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let subtitle = NSTextField(wrappingLabelWithString: "")
    private let close = FavoritesEmptyCardClose()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.masksToBounds = false
        fill.lineWidth = 0
        border.fillColor = nil
        border.lineWidth = 1
        for l in [fill, border] {
            l.actions = ["path": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(), "lineDashPattern": NSNull()]
            layer?.addSublayer(l)
        }
        edgeLine.fillColor = nil
        edgeLine.strokeColor = NSColor.black.cgColor
        edgeLine.lineWidth = 1
        edgeLine.actions = ["path": NSNull()]
        edge.mask = edgeLine
        edge.actions = ["colors": NSNull(), "hidden": NSNull(), "startPoint": NSNull(), "endPoint": NSNull()]
        layer?.addSublayer(edge)
        content.wantsLayer = true
        badge.imageScaling = .scaleNone
        badge.wantsLayer = true
        badge.shadow = NSShadow()
        title.stringValue = L10n.tr("Drag to add Favorites")
        title.alignment = .center
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.maximumNumberOfLines = 2
        subtitle.alignment = .center
        subtitle.isSelectable = false
        close.onPress = { [weak self] in self?.onDismiss() }
        for v in [badge, title, subtitle, close] { content.addSubview(v) }
        addSubview(content)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func updateBorderPattern() {
        let width = bounds.width - 1
        let look = FavoritesEmptyCardDrop.Look(dragging: dragging, over: targeted)
        border.lineDashPattern = look.dashedLine && width > 0
            ? FavoritesEmptyCardDrop.borderPattern(width: width, height: Self.fillHeight - 1, radius: min(11.5, width / 2)).map { NSNumber(value: $0) }
            : nil
    }

    override func refresh() {
        guard let p = palette else { return }
        let dark = p.isDark
        // Arc's badge is the darkest ink on a light theme (the toolbar's shade) and the brightest on
        // a dark one; the star inside takes the other end, with a glow of its colour on dark themes.
        let ink = NSColor(dark ? p.textPrimary : p.toolbarFill)
        let star = NSColor(dark ? p.toolbarFill : p.folderFill)
        let text = dark ? NSColor.white.withAlphaComponent(0.85) : NSColor(p.textPrimary)
        let look = FavoritesEmptyCardDrop.Look(dragging: dragging, over: targeted)
        let lighter = look.dimmed ? 0.32 : 0.14
        fill.fillColor = (dark ? NSColor.black.withAlphaComponent(look.dimmed ? 0 : 0.135) : NSColor.white.withAlphaComponent(lighter)).cgColor
        border.strokeColor = ink.withAlphaComponent(0.3).cgColor
        updateBorderPattern()
        content.alphaValue = look.dimmed ? 0.5 : 1
        close.isHidden = !look.showsClose
        // The space's colour as the card shows it: the star's on a dark theme, the badge's own on a light one.
        let tint = NSColor(p.toolbarFill)
        edge.colors = [tint.withAlphaComponent(0.2).cgColor, tint.withAlphaComponent(0.85).cgColor]
        edge.isHidden = !look.tintedEdge
        badge.image = NSImage(systemSymbolName: "star.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [star, ink])))
        badge.shadow?.shadowColor = dark ? star : .clear
        badge.shadow?.shadowBlurRadius = 6
        title.textColor = text
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.minimumLineHeight = 15
        para.maximumLineHeight = 15
        subtitle.attributedStringValue = NSAttributedString(string: L10n.tr("Favorites keep your most used sites and apps close"),
                                                            attributes: [.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: para,
                                                                         .foregroundColor: text.withAlphaComponent(text.alphaComponent * 0.7)])
        close.color = text.withAlphaComponent(text.alphaComponent * 0.7)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let card = NSRect(x: 0, y: 0, width: w, height: Self.fillHeight)
        fill.frame = bounds
        border.frame = bounds
        fill.path = CGPath(roundedRect: card, cornerWidth: 12, cornerHeight: 12, transform: nil)
        // Arc's line runs just outside the fill, but the card sits at the top of the space pager,
        // which clips its pages for swipes, so a line outside the fill loses its top edge. It runs
        // on the fill's outer point instead, 1 pt in from Arc's.
        let outline = card.insetBy(dx: 0.5, dy: 0.5)
        border.path = CGPath(roundedRect: outline, cornerWidth: 11.5, cornerHeight: 11.5, transform: nil)
        updateBorderPattern()
        // Arc's edge runs just inside its line, so here 1 pt further in than the line.
        edge.frame = card
        edgeLine.frame = edge.bounds
        edgeLine.path = CGPath(roundedRect: edge.bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 10.5, cornerHeight: 10.5, transform: nil)
        // Faint at the top, whichever way the layer tree is flipped.
        let top: CGFloat = edge.contentsAreFlipped() ? 0 : 1
        edge.startPoint = CGPoint(x: 0.5, y: top)
        edge.endPoint = CGPoint(x: 0.5, y: 1 - top)
        content.frame = card
        // Arc's centres and frames, from the fill's top-left: badge centre 19.75 pt down, title 33.5–49.5,
        // subtitle 53–83 (two 15 pt lines, 150 pt wide), × centred 15 pt in from the top-right corner.
        let b = badge.image?.size ?? NSSize(width: 16, height: 16)
        badge.frame = NSRect(x: ((w - b.width) / 2).rounded(.down), y: (19.75 - b.height / 2).rounded(), width: b.width, height: b.height)
        title.frame = NSRect(x: 10, y: 33.5, width: max(0, w - 20), height: 16)
        let sw = FavoritesEmptyCardDrop.subtitleWidth(card: w) { [text = subtitle.attributedStringValue] width in
            let inside = NSSize(width: max(1, width - 4), height: .greatestFiniteMagnitude)
            return Int((text.boundingRect(with: inside, options: .usesLineFragmentOrigin).height / 15).rounded())
        }
        subtitle.frame = NSRect(x: ((w - sw) / 2).rounded(), y: 53, width: sw, height: 30)
        close.frame = NSRect(x: w - 15 - 7, y: 15 - 7, width: 14, height: 14)
    }

    // MARK: The dragged row over the card

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        if targeted { showTile(sender) }
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender { showRow(sender) }
        super.draggingExited(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        rows = nil
        super.draggingEnded(sender)
    }

    /// Arc over the card: the row that follows the pointer becomes a favorite tile with its site's icon, centred
    /// under the pointer. The row's own image is kept for when the drag leaves.
    private func showTile(_ info: NSDraggingInfo) {
        guard rows?.drag != info.draggingSequenceNumber, let id = draggedID(info) else { return }
        let image = Self.tile(icon: tileIcon(id))
        let p = convert(info.draggingLocation, from: nil), size = image.size
        var items: [Int: (components: [NSDraggingImageComponent], frame: NSRect)] = [:]
        info.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            items[index] = (item.imageComponents ?? [], item.draggingFrame.offsetBy(dx: -p.x, dy: -p.y))
            item.setDraggingFrame(NSRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
                                  unscaled: image)
        }
        rows = (info.draggingSequenceNumber, items)
    }

    /// The drag left the card: the full row comes back, held where it was held from the pointer.
    private func showRow(_ info: NSDraggingInfo) {
        guard let saved = rows else { return }
        rows = nil
        guard saved.drag == info.draggingSequenceNumber else { return }
        let p = convert(info.draggingLocation, from: nil)
        info.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            guard let row = saved.items[index] else { return }
            item.draggingFrame = row.frame.offsetBy(dx: p.x, dy: p.y)
            item.imageComponentsProvider = { row.components }
        }
    }

    /// Arc's dragged row over the card (2x capture, dark theme, 2 Dec 2026): a favorite tile as tall as the tiles
    /// (47 pt at Arc's tab height) and as wide, with rounded corners, white at ~47 % so the card shows through, a
    /// 2 pt rim of white at ~77 %, and the site's 16 pt icon in the middle, 10 % darker. No shadow.
    static func tile(icon: NSImage?) -> NSImage {
        let side = SidebarDensitySetting.current.tileHeight
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            NSColor.white.withAlphaComponent(0.47).setFill()
            NSBezierPath(cgPath: FavoriteTileMetrics.outline(in: r, inset: 2)).fill()
            let rim = NSBezierPath(cgPath: FavoriteTileMetrics.outline(in: r, inset: 1))
            rim.lineWidth = 2
            NSColor.white.withAlphaComponent(0.77).setStroke()
            rim.stroke()
            let s = FavoriteTileMetrics.favicon
            let at = NSRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s)
            guard let icon, let cg = NSGraphicsContext.current?.cgContext else {
                NSColor.white.withAlphaComponent(0.25).setFill()
                NSBezierPath(roundedRect: at, xRadius: 3, yRadius: 3).fill()
                return true
            }
            // Darkened on its own pixels only: the layer starts clear, so the tile under it stays as it is.
            cg.beginTransparencyLayer(in: at, auxiliaryInfo: nil)
            icon.draw(in: at)
            NSColor.black.withAlphaComponent(0.1).setFill()
            at.fill(using: .sourceAtop)
            cg.endTransparencyLayer()
            return true
        }
    }

    /// `cra://debug?favoritesCardDrag` (#1095): the card as drawn, "look=<rest|drag|over> line=<dashed|solid>
    /// close=<0|1> edge=<0|1> image=<row|tile>", the image being what this card gave the drag.
    var debugLook: String {
        let look = FavoritesEmptyCardDrop.Look(dragging: dragging, over: targeted)
        return "look=\(look.rawValue) line=\(border.lineDashPattern == nil ? "solid" : "dashed") close=\(close.isHidden ? 0 : 1) "
            + "edge=\(edge.isHidden ? 0 : 1) image=\(rows == nil ? FavoritesEmptyCardDrop.DragImage.row : .tile)"
    }
}

/// The card's ×: a plain glyph in the subtitle's tone, no hover fill (Arc).
final class FavoritesEmptyCardClose: NSView {
    var onPress: () -> Void = {}
    var color: NSColor = .labelColor { didSet { glyph.contentTintColor = color } }
    private let glyph = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        glyph.image = SidebarSymbols.image("xmark", size: 10, weight: .semibold)
        glyph.imageScaling = .scaleNone
        glyph.autoresizingMask = [.width, .height]
        addSubview(glyph)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("Dismiss"))
        setAccessibilityIdentifier("sidebarFavoritesEmptyStateDismissButton")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glyph.frame = bounds
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
}

/// What a favorite tile shows: one page, or a split's panes. Arc keeps a split in its top apps as
/// one tile cut into a cell per pane (AppItem.childItems, AppTrayItemMaskShape), side by side or,
/// for a vertical split, stacked.
struct FavoriteTileModel: Equatable {
    struct Cell: Equatable {
        var id: UUID
        var title: String
        var icon: NSImage?
        var glyphDark: Bool?
        var selectionColors: [String]?
        /// The icon's main colour, for Arc's rim on the open favorite (#1048) and its fill on a dark space (#1396).
        var rimColor: String?
        /// Below 1, the icon is drawn faded: its pane has no live page ("Fade tabs that aren’t loaded" ▸ Favorites, #1715).
        var fade: Double = 1
    }
    var title: String
    var cells: [Cell]
    var vertical: Bool
    var tileColor: String?
    var selected: Bool
    /// The pane open in the window while this favorite is the open one.
    var openCell: UUID?
    var unread: Bool
    var focus: Bool
    var glassOpacity: CGFloat?
    var monochromeGlass = false
    /// Glass style ▸ Clear (ClearGlass): no fill or Arc rim; the glass, lit as the pointer and the selection light it,
    /// and a ring, a wash of the icon's colour and a sheen on the open tile.
    var clearGlass = false
    /// Settings ▸ Tabs "Outline the open favorite in its logo’s colors" (off: Arc's rim in the icon's main colour, #1048).
    var logoOutline = false
    /// A Peek open or waiting on one of the favorite's panes: the peeked page's favicon, worn as
    /// a badge on the tile's top right corner (Arc's AppItem.badgeIcon, GitHub #381).
    var peek: Peek?
    struct Peek: Equatable {
        var icon: NSImage?
        /// A one-colour glyph that would vanish into the badge's fill is drawn in the other tone.
        var flip: Bool
    }
    /// An MCP agent works in the favorite's tab or one of its panes: the tile wears the face a row would
    /// (MCPAgentPresence.tileShowsFace).
    var agent = false
    /// Settings ▸ AI ▸ Agents ▸ Mark in the sidebar (Discussion #1123): with an agent at work, a glow round the tile (Glow
    /// around the row, Discussion #1227) or a rim in Dia's gradient (Tinted row).
    var agentMark: MCPAgentPresence.SidebarMark = .none
    /// ⌃Space's ring stands on the tile (SidebarKeyRing, #1387).
    var keyRing = false
    /// Arc's Top App badging: Gmail, X, WhatsApp or Messenger counts something unread in its title (FavoriteBadge).
    var badge: FavoriteBadge.App?
}

/// The Peek's favicon on a favorite's tile (GitHub #381), Arc 1.172.2's AppTrayItemBadgeView as its
/// code sets it up (12 Nov 2026): a 20 pt square 16 pt in from the tile's right edge and 4 pt above
/// its top, so it sticks out 4 pt past the corner; 6 pt continuous corners filled with
/// FullOpacityBackgroundPrimary (white, black in dark), a black shadow at 0.25, 4 pt blur, 1.5 pt
/// offset, and the 16 pt favicon centred. It springs out of the tile's middle to its corner from a tenth of its size
/// and clear (response 0.4 s, damping ratio 0.6), and eases back into the middle in 0.1 s (FavoritePeekBadgeMotion,
/// #1767). Before the page has an icon it holds Arc's grey square.
final class FavoritePeekBadge: NSView {
    static let side: CGFloat = 20
    static func frame(inTile tile: CGRect) -> CGRect {
        CGRect(x: tile.width - 16, y: -4, width: side, height: side)
    }
    /// Scenarios (cra://debug?favoriteBadgeSlow=<n>): the badge moves n times slower, so a readout can catch it on its way.
    static var debugSlow: Float = 1

    private let icon = SidebarFaviconView(size: FavoriteTileMetrics.favicon)
    private let placeholder = CALayer()
    private(set) var hasIcon = false

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        // Not clipped, so the shadow shows (a layer corner radius turns clipping on, macOS 26).
        clipsToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.25
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: 1.5)
        layer?.zPosition = 20
        placeholder.cornerRadius = FavoritePeekBadgeMotion.placeholderCorner
        placeholder.cornerCurve = .continuous
        placeholder.isHidden = true
        layer?.addSublayer(placeholder)
        addSubview(icon)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ image: NSImage?, flip: Bool, dark: Bool, colors: SidebarColors) {
        hasIcon = image != nil
        layer?.backgroundColor = (dark ? NSColor.black : NSColor.white).cgColor
        // No icon yet: Arc's grey square where it will be, not a globe (#1767).
        placeholder.backgroundColor = (dark ? NSColor.white : NSColor.black)
            .withAlphaComponent(FavoritePeekBadgeMotion.placeholderOpacity).cgColor
        placeholder.isHidden = image != nil
        icon.isHidden = image == nil
        if let image { icon.show(image, flip: flip, colors: colors) }
    }

    /// Scenarios: whether the grey square stands in for the icon.
    var showsPlaceholder: Bool { !placeholder.isHidden }

    override func layout() {
        super.layout()
        let side = FavoriteTileMetrics.favicon
        icon.frame = backingAlignedRect(CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side),
                                        options: .alignAllEdgesNearest)
        let p = FavoritePeekBadgeMotion.placeholderSide
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholder.frame = CGRect(x: bounds.midX - p / 2, y: bounds.midY - p / 2, width: p, height: p)
        CATransaction.commit()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 6, cornerHeight: 6, transform: nil)
    }

    func enter() { move(in: true) }

    /// Eases back into the tile's middle, then goes.
    func leave(then done: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            self?.removeFromSuperview()
            done()
        }
        move(in: false)
        CATransaction.commit()
    }

    /// Whether the layer's y runs the other way from the tile view's (a flipped view on an unflipped layer). By its
    /// position, which its transform leaves alone (its frame doesn't).
    private var layerFlipped: Bool {
        guard let layer else { return false }
        return abs(layer.position.y - (frame.minY + frame.height * layer.anchorPoint.y)) > 0.5
    }

    /// The badge a tenth of its size at the tile's middle, as a transform of its layer.
    private var small: CATransform3D {
        guard let layer, let tile = superview else { return CATransform3DIdentity }
        let o = FavoritePeekBadgeMotion.offset(badge: frame, tile: tile.bounds)
        let c = CGPoint(x: bounds.width * (0.5 - layer.anchorPoint.x), y: bounds.height * (0.5 - layer.anchorPoint.y))
        let s = FavoritePeekBadgeMotion.smallScale
        let scaled = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), s, s, 1), -c.x, -c.y, 0)
        return CATransform3DConcat(scaled, CATransform3DMakeTranslation(o.dx, layerFlipped ? -o.dy : o.dy, 0))
    }

    private func move(in entering: Bool) {
        guard let layer else { return }
        layer.speed = 1 / max(Self.debugSlow, 1)
        let (from, to) = entering ? (small, CATransform3DIdentity) : (layer.presentation()?.transform ?? CATransform3DIdentity, small)
        let fromOpacity = entering ? 0 : layer.presentation()?.opacity ?? 1
        let toOpacity: Float = entering ? 1 : 0
        layer.transform = to
        layer.opacity = toOpacity
        for (key, a, b) in [("transform", NSValue(caTransform3D: from), NSValue(caTransform3D: to)),
                            ("opacity", NSNumber(value: fromOpacity), NSNumber(value: toOpacity))] as [(String, Any, Any)] {
            let animation: CABasicAnimation
            if entering {
                let spring = CASpringAnimation(keyPath: key)
                spring.mass = 1
                spring.stiffness = FavoritePeekBadgeMotion.inStiffness
                spring.damping = FavoritePeekBadgeMotion.inDamping
                spring.duration = spring.settlingDuration
                animation = spring
            } else {
                animation = CABasicAnimation(keyPath: key)
                animation.duration = FavoritePeekBadgeMotion.outDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            }
            animation.fromValue = a
            animation.toValue = b
            layer.add(animation, forKey: "peek_badge_" + key)
        }
    }

    /// Scenarios: where the badge is on its way, its middle from its corner place in the tile's points (y down) and
    /// its size against its own.
    var motionReadout: String {
        guard let layer else { return "" }
        let p = layer.presentation() ?? layer
        let dx = p.position.x - layer.position.x, dy = p.position.y - layer.position.y
        // Where the transform takes the badge's middle (AppKit anchors a view's layer at its corner, so scaling about
        // the middle moves the anchor too).
        let c = CGPoint(x: layer.bounds.width * (0.5 - layer.anchorPoint.x), y: layer.bounds.height * (0.5 - layer.anchorPoint.y))
        let t = p.transform
        let tx = c.x * t.m11 + c.y * t.m21 + t.m41 - c.x + dx
        let ty = (c.x * t.m12 + c.y * t.m22 + t.m42 - c.y + dy) * (layerFlipped ? -1 : 1)
        return String(format: "off=%.0f,%.0f scale=%.2f", tx, ty, p.transform.m11)
    }
}

enum FavoriteTileMetrics {
    /// Arc 1.177 uses the same continuous corner on every tile, including the last row: 12 pt, times Settings ▸
    /// Design ▸ Sidebar ▸ Tab size ▸ Corners (TabSize.tileCorner). The grid remakes its tiles when it changes (densityChanged).
    static var corner: CGFloat { CraMetrics.tileCorner }

    static func outline(in rect: CGRect, inset: CGFloat = 0) -> CGPath {
        Path(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: corner - inset, style: .continuous).cgPath
    }

    /// A site's icon on a tile (Arc 1.172.1 at 1x, 9 Nov 2026, GitHub #293): 16 pt, centred with the
    /// half point dropped, so 15 pt under the top of a 47 pt tile. Cra drew 20 pt, which looked heavy. A Text size past
    /// Arc's grows it with the tile (TabSize.tileFavicon, #1919).
    static var favicon: CGFloat { SidebarDensitySetting.current.tileFavicon }
    /// The cut between a split's cells (AppTrayItemMaskShape.lineWidth).
    static let cut: CGFloat = FavoriteTileCells.cut

    /// Cell frames along the tile, whole points, the last cell taking what rounding leaves (FavoriteTileCells).
    static func cellFrames(in bounds: CGRect, count n: Int, vertical: Bool) -> [CGRect] {
        FavoriteTileCells.frames(in: bounds, count: n, vertical: vertical)
    }
}

/// A favorite tile. The active tile is the hover fill with a 2 pt rim in its icon's main colour at half strength (Arc 1.175, #1048),
/// darker for an icon without colour, over Arc's soft shadow (#1237); inactive tiles sit ~4.5% darker than the sidebar. A picked tile colour keeps
/// its hue in every state; hover and selection shade it. With the logo outline setting on, the
/// rim is a Dia-like gradient of the open site's logo colours instead (PR #267).
final class FavoriteTileView: NSView, ArcTooltipTarget, NSDraggingSource {
    let itemID: UUID
    private let spaceID: UUID
    private weak var grid: FavoritesGridView?
    private let glassBackground = SidebarControlGlass()
    private let shade = CALayer()
    /// The open tile's soft shadow (#1237), cast from the tile's shape on a layer of its own and masked to around the
    /// tile (FavoriteTileShadow.area): the tile's fill is translucent, so a shadow under it greyed the fill.
    private let shadowCaster = CALayer()
    private let shadowArea = CAShapeLayer()
    /// The selected tile's colored rim stays under the keyboard focus ring.
    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private var innerRim: CAGradientLayer?
    private var favicons: [SidebarFaviconView] = []
    /// `cra://debug?favoritesScale=` (#1919): the first icon's side as laid out.
    var debugIconSide: CGFloat { favicons.first?.frame.width ?? 0 }
    /// Cuts a split's tile into its cells.
    private let cutMask = CAShapeLayer()
    /// The tile's mask while it is cut: the cut shape, and room for the Peek badge and its
    /// shadow past the tile's corner.
    private let tileMask = CALayer()
    private let badgeRoom = CALayer()
    private var peekBadge: FavoritePeekBadge?
    /// The badge on its way out, for scenarios.
    private weak var leavingPeekBadge: FavoritePeekBadge?
    /// The tile's own clipping while a badge sticks out past it (a layer corner radius turns
    /// clipping on, macOS 26), put back once the badge has gone.
    private var clipsWithoutBadge: Bool?
    private let unreadDot = CALayer()
    /// Arc's Top App badge in the bottom right corner (FavoriteBadge).
    private let badgeDot = CALayer()
    private var badgeHex = ""
    /// Whether the dot is on (or fading in), and whether the tile has been drawn once: a tile that appears with the dot
    /// just shows it, later changes fade (FavoriteBadge.fadeDuration).
    private var badgeShown = false
    private var badgeConfigured = false
    /// Scenarios (cra://debug?favoriteBadgeHost=127.0.0.1:gmail): a test page's host counted as one of Arc's apps.
    static var badgeHostsForScenarios: [String: FavoriteBadge.App] = [:]
    /// The face of an agent at work in the favorite's tab, made the first time one is.
    private var agentFace: AgentFaceView?
    /// Mark in the sidebar ▸ Glow around the row: a glow round the tile while an agent works there (Discussion #1227).
    private var agentGlow: AgentRowGlowLayer?

    private func syncAgentGlow(_ on: Bool) {
        if on, agentGlow == nil {
            // Under the tile's own layers: its fill covers the glow's middle.
            let glow = AgentRowGlowLayer()
            glow.zPosition = -1
            layer?.insertSublayer(glow, at: 0)
            agentGlow = glow
        }
        if !on, let glow = agentGlow {
            glow.removeFromSuperlayer()
            agentGlow = nil
        }
        if on { needsLayout = true }
    }

    /// Scenarios (cra://debug?favoriteAgentFaces=): the tile's mark besides the face, " mark=glow", " mark=rim" or "".
    var agentMarkReadout: String {
        if agentGlow != nil { return " mark=glow" + (clipsToBounds ? " clipped" : "") }
        if model?.agent == true, model?.agentMark == .tint, !rim.isHidden { return " mark=rim" }
        return ""
    }
    /// Live Calendar's Show Time to Next Meeting ("12m", "Now") at the tile's top right.
    private let countdown = CATextLayer()
    nonisolated(unsafe) private var calendarObserver: NSObjectProtocol?
    private var focusRing: FocusRingLayer?
    private var model: FavoriteTileModel?
    private var palette: SpacePalette?
    var swipeTint: FavoriteSwipeTint?
    private static let swipeFillKey = "favorite swipe fill"
    private var hoveredCell: Int? { didSet { if hoveredCell != oldValue { ArcTooltipController.shared.mouseExited(self) } } }
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            refreshFill(hoverChanged: true)
            if model?.clearGlass == true { refreshGlass() }
        }
    }
    private var press: NSEvent?
    private var pushedIn = false
    /// Scenarios (cra://debug?hover=FavoriteTileView,n): the tile as the pointer leaves it hovered (#293).
    func debugHover(_ on: Bool = true) {
        guard on else { pointerHoverChecked(false); return }
        hovering = true
        // Its Previews card comes as for the pointer (#376).
        if let url = previewURL, let store = grid?.store { FavoritePreviewCard.shared.hover(self, target: previewTarget(url, store: store)) }
    }
    /// Scenarios (cra://debug?pointerOn=…&tile=1): whether the tile has the pointer (#527).
    var debugHovering: Bool { hovering }
    /// Scenarios (cra://debug?favoriteRims=): the open tile's rim colours and opacity, nil while it shows none (#1048).
    var rimReadout: String? {
        guard !rim.isHidden, let colors = rim.colors as? [CGColor] else { return nil }
        let hex = Set(colors.compactMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }.map {
            String(format: "#%02X%02X%02X", Int(($0.redComponent * 255).rounded()), Int(($0.greenComponent * 255).rounded()), Int(($0.blueComponent * 255).rounded()))
        }).sorted()
        return String(format: "%@ %.2f", hex.joined(separator: ","), rim.opacity)
    }
    /// Scenarios (cra://debug?favoriteFills=): the open tile's fill as "#RRGGBB 0.56", nil for a tile that isn't open (#1396).
    var debugFillReadout: String? {
        guard let c = layer?.backgroundColor.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return nil }
        return String(format: "%.2f/%.3f", c.redComponent, c.alphaComponent)
    }

    var fillReadout: String? {
        guard model?.selected == true, let c = layer?.backgroundColor.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return nil }
        return String(format: "#%02X%02X%02X %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()), c.alphaComponent)
    }
    /// Scenarios (cra://debug?favoriteShadows=): the shadow the tile casts, "none" or "opacity=0.10 radius=2.0 down=1.0
    /// clipped=0 under=0" (#1237). `down` is how far below the tile it falls on screen (the layer's flip resolved);
    /// `clipped` says whether the tile or a view it sits in cuts it off within 4 pt of the tile's edge; `under` whether it
    /// can show through the tile's own translucent fill (any shadow on the tile's layer, or one not masked to around it).
    /// On screen a 2x capture checked these values against Arc's pixels (FavoriteTileShadow); a layer-tree render
    /// draws shadows narrower than the screen does and ignores masks, so it can't read them.
    var shadowReadout: String {
        let tileCasts = (layer?.shadowOpacity ?? 0) > 0
        guard tileCasts || (!shadowCaster.isHidden && shadowCaster.shadowOpacity > 0) else { return "none" }
        let l = tileCasts ? layer! : shadowCaster
        let down = l.contentsAreFlipped() ? l.shadowOffset.height : -l.shadowOffset.height
        var clipped = clipsToBounds || layer?.masksToBounds == true
        var v: NSView? = superview
        let reach = bounds.insetBy(dx: -4, dy: -4)
        while let cur = v, cur !== window?.contentView, !clipped {
            if cur.clipsToBounds || cur.layer?.masksToBounds == true, !cur.bounds.contains(cur.convert(reach, from: self)) { clipped = true }
            v = cur.superview
        }
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        let masked = !tileCasts && shadowCaster.mask === shadowArea && shadowArea.path?.contains(centre, using: shadowArea.fillRule == .evenOdd ? .evenOdd : .winding) == false
        return String(format: "opacity=%.2f radius=%.1f down=%.1f clipped=%d under=%d", l.shadowOpacity, l.shadowRadius, down,
                      clipped ? 1 : 0, masked ? 0 : 1)
    }
    /// Scenarios (cra://debug?favoriteBadges=): the Peek badge's frame in the tile, nil without one (#381).
    var peekBadgeReadout: String? {
        if peekBadge == nil, let b = leavingPeekBadge, FavoritePeekBadge.debugSlow > 1 { return "leaving " + b.motionReadout }
        guard let b = peekBadge else { return nil }
        let f = b.frame
        // Anything clipping the tile or the badge cuts the badge (or its shadow) at the tile's edge.
        let clipped = clipsToBounds || layer?.masksToBounds == true || (layer?.mask != nil && badgeRoom.isHidden)
            || b.clipsToBounds || b.layer?.masksToBounds == true
        return String(format: "frame=%.0f,%.0f,%.0fx%.0f inset=%.0f icon=%d clipped=%d", f.minX, f.minY, f.width, f.height,
                      f.maxX - bounds.maxX, b.hasIcon ? 1 : 0, clipped ? 1 : 0)
            + (b.showsPlaceholder ? " placeholder=1" : "") + (FavoritePeekBadge.debugSlow > 1 ? " " + b.motionReadout : "")
    }
    /// Scenarios (cra://debug?favoriteAgentFaces=): the agent's face in the tile, how far in from the bottom right, whether
    /// it keeps clear of the icons, and what a click on it reaches; nil while the tile wears none.
    var agentFaceReadout: String? {
        guard let f = agentFace, !f.isHidden, let root = window?.contentView else { return nil }
        let r = f.frame
        let clear = favicons.allSatisfy { !$0.frame.intersects(r) }
        let at = convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        let hit = root.hitTest(root.superview?.convert(at, from: nil) ?? at)
        let reached = hit === self ? "tile" : hit === f ? "face" : hit.map { String(describing: type(of: $0)) } ?? "none"
        return String(format: "frame=%.0f,%.0f,%.0fx%.0f inset=%.0f,%.0f clear=%d hit=%@", r.minX, r.minY, r.width, r.height,
                      bounds.maxX - r.maxX, bounds.maxY - r.maxY, clear ? 1 : 0, reached) + agentMarkReadout
    }

    /// Arc fades the dot from where it is now to on or off: opacity, 0.3 s, ease-out (FavoriteBadge.fadeDuration).
    private func showBadge(_ shown: Bool, animated: Bool) {
        guard shown != badgeShown else { return }
        badgeShown = shown
        let to: Float = shown ? 1 : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = (badgeDot.presentation() ?? badgeDot).opacity
            fade.toValue = to
            fade.duration = FavoriteBadge.fadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            badgeDot.add(fade, forKey: FavoriteBadge.fadeKey)
        }
        badgeDot.opacity = to
        CATransaction.commit()
    }

    /// Scenarios (cra://debug?favoriteBadgeFade=): the dot's fade as it runs, sampled every 50 ms for a second: the
    /// animation's key, duration and curve when one is seen, and the opacity on screen at each sample.
    func sampleBadgeFade(_ done: @escaping (String) -> Void) {
        var seen: String?
        var samples: [String] = []
        func sample(_ n: Int) {
            if seen == nil, let a = badgeDot.animation(forKey: FavoriteBadge.fadeKey) as? CABasicAnimation {
                // Ease-out is (0, 0) (0.58, 1).
                var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
                a.timingFunction?.getControlPoint(at: 1, values: &c1)
                a.timingFunction?.getControlPoint(at: 2, values: &c2)
                let curve = String(format: "%.2f,%.2f,%.2f,%.2f", c1[0], c1[1], c2[0], c2[1])
                seen = String(format: "key=%@ duration=%.2f timing=%@", FavoriteBadge.fadeKey, a.duration, curve)
            }
            samples.append(String(format: "%.2f", (badgeDot.presentation() ?? badgeDot).opacity))
            if n == 0 { done("\(seen ?? "no fade") opacity \(samples.joined(separator: ","))"); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { sample(n - 1) }
        }
        sample(20)
    }

    /// Scenarios (cra://debug?favoriteBadgeDots=): the Top App badge on the tile, its frame, how far in from the bottom
    /// right and its colour; nil while the tile wears none.
    var badgeDotReadout: String? {
        guard badgeShown, let app = model?.badge else { return nil }
        let r = badgeDot.frame
        return String(format: "app=%@ frame=%.1f,%.1f,%.0fx%.0f inset=%.1f,%.1f color=%@", app.rawValue, r.minX, r.minY, r.width, r.height,
                      bounds.maxX - r.maxX, bounds.maxY - r.maxY, badgeHex)
    }

    init(itemID: UUID, spaceID: UUID, grid: FavoritesGridView) {
        self.itemID = itemID
        self.spaceID = spaceID
        self.grid = grid
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = FavoriteTileMetrics.corner
        layer?.cornerCurve = .continuous
        shadowCaster.shadowColor = NSColor.black.cgColor
        shadowArea.fillRule = .evenOdd
        shadowCaster.mask = shadowArea
        shadowCaster.isHidden = true
        layer?.addSublayer(shadowCaster)
        shade.cornerRadius = FavoriteTileMetrics.corner
        shade.cornerCurve = .continuous
        layer?.addSublayer(shade)
        rim.type = .conic
        rim.startPoint = CGPoint(x: 0.5, y: 0.5)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.black.cgColor
        rimMask.lineWidth = 2
        rim.mask = rimMask
        rim.zPosition = 5
        layer?.addSublayer(rim)
        cutMask.fillRule = .evenOdd
        tileMask.addSublayer(cutMask)
        badgeRoom.backgroundColor = NSColor.black.cgColor
        badgeRoom.isHidden = true
        tileMask.addSublayer(badgeRoom)
        unreadDot.cornerRadius = 3
        layer?.addSublayer(unreadDot)
        badgeDot.cornerRadius = FavoriteBadge.side / 2
        badgeDot.opacity = 0
        layer?.addSublayer(badgeDot)
        countdown.fontSize = 9
        countdown.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        countdown.alignmentMode = .right
        countdown.contentsScale = 2
        countdown.isHidden = true
        layer?.addSublayer(countdown)
        calendarObserver = NotificationCenter.default.addObserver(forName: LiveCalendarClient.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.calendarChanged() }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = calendarObserver { NotificationCenter.default.removeObserver(o) }
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// `cra://debug?fadedFavorites`: an icon on the tile is drawn faded (UnloadedTabFade, #1715).
    var drawsFaded: Bool { favicons.contains { $0.shownOpacity < 1 } }

    /// The time to the next meeting the tile was last painted with.
    private var shownCountdown: String?
    /// The swipe's colours the tile was last painted with (show).
    private var shownTint: FavoriteSwipeTint?
    /// For cra://debug?tilesPainted=<label>: how many times a sync has painted a tile.
    static var painted = 0

    func show(_ m: FavoriteTileModel, palette: SpacePalette) {
        if let url = liveCalendarURL, let store = grid?.store {
            LiveCalendarClient.shared.watch(favorite: url, profilePath: store.profilePath(item: itemID))
        }
        // Every settings change syncs the grid; a tile that shows the same is left as it is. The time to the next
        // meeting isn't in the model: Live Calendar's settings and the calendar decide it.
        guard m != model || palette != self.palette || swipeTint != shownTint || countdownText != shownCountdown else { return }
        shownTint = swipeTint
        Self.painted += 1
        model = m
        self.palette = palette
        setAccessibilityLabel(m.title)
        while favicons.count < m.cells.count {
            let f = SidebarFaviconView(size: FavoriteTileMetrics.favicon)
            favicons.append(f)
            addSubview(f)
        }
        while favicons.count > m.cells.count { favicons.removeLast().removeFromSuperview() }
        // Arc 1.171: the open split's tile is one selected tile; the cut shows while it is closed.
        layer?.mask = m.cells.count > 1 && !m.selected ? tileMask : nil
        refreshGlass()
        refresh()
    }

    fileprivate func refreshGlassPreparation() {
        let oldOpacity = glassStyle?.opacity
        refreshGlass()
        if model?.selected == true, oldOpacity != glassStyle?.opacity || model?.monochromeGlass == true { refresh() }
    }

    private struct GlassStyle: Equatable {
        var opacity: CGFloat
        var dark: Bool
        var tint: String?
        var customColor: Bool
        /// Clear glass: the state the pointer and the selection put the tile in.
        var clearState: ClearGlass.State? = nil
    }
    private var glassStyle: GlassStyle?

    private func refreshGlass() {
        guard grid?.preparesControlGlass == true, let m = model, let opacity = m.glassOpacity else {
            if glassStyle != nil {
                glassBackground.remove()
                glassStyle = nil
            }
            return
        }
        if m.clearGlass {
            let state: ClearGlass.State = m.selected ? .active : hovering ? .lit : .rest
            let style = GlassStyle(opacity: opacity, dark: tileIsDark, tint: nil, customColor: false, clearState: state)
            guard style != glassStyle else { return }
            glassStyle = style
            glassBackground.show(in: self, opacity: opacity, dark: style.dark,
                                 tint: NSColor(ClearGlass.controlTint(state, dark: style.dark)))
            return
        }
        let tint = m.monochromeGlass ? nil : (m.tileColor ?? m.openCell.flatMap { id in m.cells.first { $0.id == id }?.rimColor })
        let style = GlassStyle(opacity: opacity, dark: tileIsDark, tint: tint, customColor: m.tileColor != nil)
        guard style != glassStyle else { return }
        glassStyle = style
        glassBackground.show(in: self, opacity: opacity, dark: style.dark,
                             tint: tint.map { NSColor(hex: $0).withAlphaComponent(style.customColor ? 0.65 : 0.20) })
    }

    /// Share the tile's effective tone with its note overlay.
    var tileIsDark: Bool {
        guard let m = model, let palette else { return false }
        if m.monochromeGlass && grid?.preparesControlGlass == true { return palette.isDark }
        return m.tileColor.flatMap(HexColor.luminance).map { $0 < 0.5 } ?? palette.isDark
    }

    /// Only the theme-derived fill follows the swipe. A custom fill stays put.
    func setSwipeTint(_ tint: FavoriteSwipeTint?, settlingTo destination: SpacePalette?, velocity: Double?) {
        swipeTint = tint
        guard let layer, let model, model.tileColor == nil || usesMonochromeGlass, let palette else { return }
        let previous = velocity.flatMap { _ in layer.presentation()?.backgroundColor ?? layer.backgroundColor }
        let fill = resolvedFill(model, palette: destination ?? palette).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: SidebarHoverFade.key)
        layer.removeAnimation(forKey: Self.swipeFillKey)
        layer.backgroundColor = fill
        if let velocity, let previous, previous != fill {
            let spring = SpacePagerView.settleSpring(from: 0, velocity: velocity)
            spring.keyPath = "backgroundColor"
            spring.isAdditive = false
            spring.fromValue = previous
            spring.toValue = fill
            layer.add(spring, forKey: Self.swipeFillKey)
        }
        CATransaction.commit()
    }

    /// The neutral look, with the glass or, while the New Tab row has it, without (FavoriteGlass, #2704).
    private var usesMonochromeGlass: Bool { model?.monochromeGlass == true && grid?.preparesControlGlass == true }

    private func resolvedFill(_ model: FavoriteTileModel, palette: SpacePalette) -> NSColor {
        func fill(_ palette: SpacePalette) -> NSColor {
            // Clear glass: no fill under the glass; a hovered tile that isn't open takes a wash over it.
            if model.clearGlass, glassStyle != nil {
                return model.selected || !hovering ? NSColor(ClearGlass.tileRest(dark: palette.isDark))
                    : NSColor(ClearGlass.tileHover(dark: palette.isDark))
            }
            if usesMonochromeGlass { return NSColor(palette.selectedFill) }
            guard model.selected else { return NSColor(hovering ? palette.pillHoverFill : palette.pillFill) }
            // Arc's selected fill is white on a light Space and leans to the icon's color on a dark one (#1396).
            let cell = model.cells.first { $0.id == model.openCell } ?? model.cells.first
            let appearance = FavoriteFill.arc(mainColor: cell?.rimColor, dark: palette.isDark)
            return NSColor(hex: appearance.color).withAlphaComponent(CGFloat(appearance.alpha))
        }
        guard let tint = swipeTint else { return fill(palette) }
        let start = fill(tint.from)
        let end = fill(tint.to)
        // SwiftUI can supply named colors. Resolve both before asking AppKit to interpolate.
        guard let a = start.usingColorSpace(.sRGB), let b = end.usingColorSpace(.sRGB) else { return start }
        return a.blended(withFraction: CGFloat(tint.progress), of: b) ?? start
    }

    private func refreshFill(hoverChanged: Bool = false) {
        guard let m = model, let palette else { return }
        let fade: SidebarHoverFade? = hoverChanged && window != nil ? .field : nil
        if let hex = m.tileColor, !usesMonochromeGlass {
            let ink = tileIsDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.07)
            SidebarHoverFade.fill(NSColor(hex: hex).cgColor, on: layer)
            SidebarHoverFade.fill((m.selected || hovering ? ink : .clear).cgColor, on: shade, fade: fade)
        } else {
            // While paging, the swipe and its settle own the theme-derived fill.
            let swiping = swipeTint != nil || layer?.animation(forKey: Self.swipeFillKey) != nil
            SidebarHoverFade.fill(resolvedFill(m, palette: palette).cgColor, on: layer, fade: swiping ? nil : fade)
            SidebarHoverFade.fill(NSColor.clear.cgColor, on: shade)
        }
    }

    private func refresh() {
        guard let m = model, let palette else { return }
        let dark = tileIsDark
        let colors = SidebarColors(palette)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let monochrome = usesMonochromeGlass
        refreshFill()
        if m.logoOutline {
            let selectedCell = m.cells.first { $0.id == m.openCell } ?? m.cells.first
            rim.colors = FavoriteSelectionTint.colors(iconColors: selectedCell?.selectionColors, dark: dark)
                .map { NSColor(hex: $0).cgColor }
            rim.opacity = 0.72
        } else {
            // Arc 1.175: the icon's main colour at half strength, or the neutral rim for an icon without one (#1048).
            let selectedCell = m.cells.first { $0.id == m.openCell } ?? m.cells.first
            let arcRim = FavoriteRim.arc(mainColor: selectedCell?.rimColor, dark: dark)
            rim.colors = arcRim.colors.map { NSColor(hex: $0).cgColor }
            rim.opacity = Float(arcRim.opacity)
        }
        // Mark in the sidebar ▸ Tinted row: an agent at work gives the tile a rim in Dia's gradient (Discussion #1123).
        let agentRim = m.agent && m.agentMark == .tint
        if agentRim {
            let dia = AgentMarkColors.dia
            rim.colors = dia + [dia[0]]
            rim.opacity = 0.9
        }
        let clear = m.clearGlass && glassStyle != nil
        let openCell = m.cells.first { $0.id == m.openCell } ?? m.cells.first
        let art = clear && m.selected ? openCell?.icon.map(ClearTileIconArt.of) : nil
        if clear && !agentRim {
            // Clear glass: the soft white ring on the open tile's edge for an icon that isn't colourful; a colourful
            // one's ring is its blurred icon (updateClearSelection).
            let ring = NSColor(ClearGlass.ring(mainColor: nil)).cgColor
            rim.colors = [ring, ring]
            rim.opacity = 1
        }
        rim.isHidden = (!m.selected || monochrome || (clear && art?.blurred != nil)) && !agentRim
        let glassOpacity = m.selected && !agentRim && !monochrome && !clear ? glassStyle?.opacity : nil
        // The glass sits at -0.5. Keep the colored outline beneath it and the agent mark above it.
        rim.zPosition = glassOpacity == nil ? 5 : SidebarControlGlass.outlineZ
        updateInnerRim(glassOpacity: glassOpacity)
        updateClearSelection(art, on: clear && m.selected, ring: !agentRim, dark: dark)
        // Arc's soft shadow under the open tile (#1237), down whichever way the layer is flipped; under clear glass the
        // glass's own tight shadow under every tile.
        let shadow: FavoriteTileShadow? = clear
            ? ClearGlass.controlShadows(dark: dark).first.map { FavoriteTileShadow(opacity: $0.alpha, radius: $0.radius, offsetDown: $0.drop) }
            : FavoriteTileShadow.arc(selected: m.selected)
        shadowCaster.isHidden = shadow == nil
        shadowCaster.shadowOpacity = Float(shadow?.opacity ?? 0)
        shadowCaster.shadowRadius = shadow?.radius ?? 0
        shadowCaster.shadowOffset = CGSize(width: 0, height: (shadow?.offsetDown ?? 0) * (shadowCaster.contentsAreFlipped() ? 1 : -1))
        // It falls past the tile's edges, so the open tile doesn't clip (its contents stay inside it); the others keep
        // their clipping. While a Peek badge is on (or leaving), the badge puts this back when it goes.
        // The glow falls past the tile's edges too (Discussion #1227).
        let glows = m.agent && m.agentMark == .glow
        if peekBadge != nil || clipsWithoutBadge != nil { clipsWithoutBadge = shadow == nil && !glows } else { clipsToBounds = shadow == nil && !glows }
        syncAgentGlow(glows)
        var faviconColors = colors
        faviconColors.isDark = dark
        for (f, c) in zip(favicons, m.cells) {
            f.show(c.icon, flip: c.icon != nil && c.glyphDark == dark, colors: faviconColors, opacity: c.fade)
        }
        unreadDot.isHidden = !(m.unread && !m.selected)
        unreadDot.backgroundColor = (m.tileColor == nil ? colors.textPrimary : (dark ? NSColor.white : NSColor.black)).withAlphaComponent(0.6).cgColor
        let ink = (m.tileColor == nil ? colors.textPrimary : (dark ? NSColor.white : NSColor.black)).withAlphaComponent(0.7)
        shownCountdown = countdownText
        countdown.string = shownCountdown.map { NSAttributedString(string: $0, attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .semibold), .foregroundColor: ink]) }
        countdown.isHidden = countdownText == nil
        if countdownText != nil { unreadDot.isHidden = true }
        // An agent at work in it: the face its row would wear, in the tile's ink. A row's face makes way for its × on
        // hover; a tile has no ×, so its face stays.
        if m.agent, agentFace == nil {
            let face = AgentFaceView(side: MCPAgentPresence.tileFaceSide, ownsPointer: false)
            addSubview(face)
            agentFace = face
        }
        agentFace?.isHidden = !m.agent
        // The agent's face takes the same corner while an agent works in the favorite.
        // A dot fading out keeps its colour.
        if let app = m.badge {
            badgeHex = FavoriteBadge.color(app, dark: dark)
            badgeDot.backgroundColor = NSColor(hex: badgeHex).cgColor
        }
        showBadge(m.badge != nil && !m.agent, animated: badgeConfigured)
        badgeConfigured = true
        if m.agent { agentFace?.show(fill: m.tileColor == nil ? colors.textPrimary : (dark ? NSColor.white : NSColor.black)) }
        showPeekBadge(m.peek, dark: palette.isDark, colors: colors)
        if m.focus != (focusRing != nil) {
            if m.focus {
                let r = FocusRingLayer(radius: FavoriteTileMetrics.corner)
                r.zPosition = 10
                layer?.addSublayer(r)
                focusRing = r
            } else {
                focusRing?.removeFromSuperlayer()
                focusRing = nil
            }
        }
        if m.keyRing != (keyRingLayer != nil) {
            if m.keyRing {
                let r = FocusRingLayer(ink: colors.textPrimary, radius: FavoriteTileMetrics.corner)
                r.zPosition = 11
                layer?.addSublayer(r)
                keyRingLayer = r
            } else {
                keyRingLayer?.removeFromSuperlayer()
                keyRingLayer = nil
            }
        }
        keyRingLayer?.setInk(colors.textPrimary)
        CATransaction.commit()
        needsLayout = true
    }

    /// ⌃Space's ring on the tile (SidebarKeyRing, #1387).
    private(set) var keyRingLayer: FocusRingLayer?

    /// Crossfade from the normal rim beneath the glass to the 52% accent at full glass.
    /// Account for the backing still showing through so the two strokes don't add a bright band.
    private var clearWash: CALayer?
    private var clearSheen: CAGradientLayer?
    /// A colourful icon's ring: its blurred icon spread round the tile, seen only through the ring's band.
    private var clearRing: CALayer?
    private var clearRingImage: CALayer?
    private let clearRingBand = CAShapeLayer()

    /// Clear glass's open tile: a wash of the icon's mean colour inside the tile, over its glass, the blurred icon as
    /// the ring of a colourful one, and a sheen over it all.
    private func updateClearSelection(_ art: ClearTileIconArt?, on: Bool, ring: Bool, dark: Bool) {
        guard on else {
            clearWash?.removeFromSuperlayer(); clearWash = nil
            clearSheen?.removeFromSuperlayer(); clearSheen = nil
            clearRing?.removeFromSuperlayer(); clearRing = nil; clearRingImage = nil
            return
        }
        if let mean = art?.icon?.mean, let wash = ClearGlass.washColour(mean: mean) {
            let layer = clearWash ?? {
                let l = CALayer()
                l.cornerCurve = .continuous
                l.masksToBounds = true
                l.zPosition = -0.4
                self.layer?.addSublayer(l)
                clearWash = l
                return l
            }()
            layer.backgroundColor = NSColor(wash).cgColor
            layer.opacity = Float(ClearGlass.washOpacity(dark: dark))
        } else {
            clearWash?.removeFromSuperlayer(); clearWash = nil
        }
        if ring, let blurred = art?.blurred {
            let holder = clearRing ?? {
                let l = CALayer()
                clearRingBand.fillColor = nil
                clearRingBand.strokeColor = NSColor.black.cgColor
                clearRingBand.lineWidth = CGFloat(ClearGlass.ringWidth)
                l.mask = clearRingBand
                l.zPosition = 5
                let image = CALayer()
                image.contentsGravity = .resizeAspectFill
                image.minificationFilter = .linear
                image.magnificationFilter = .linear
                l.addSublayer(image)
                clearRingImage = image
                self.layer?.addSublayer(l)
                clearRing = l
                return l
            }()
            clearRingImage?.contents = blurred
            holder.isHidden = false
        } else {
            clearRing?.removeFromSuperlayer(); clearRing = nil; clearRingImage = nil
        }
        let sheen = clearSheen ?? {
            let l = CAGradientLayer()
            l.cornerCurve = .continuous
            l.zPosition = 1
            self.layer?.addSublayer(l)
            clearSheen = l
            return l
        }()
        sheen.colors = [NSColor.white.withAlphaComponent(ClearGlass.sheenTop(dark: dark)).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        sheen.locations = [0, NSNumber(value: ClearGlass.sheenEnd)]
        placeClearSelection()
    }

    private func placeClearSelection() {
        let b = bounds, corner = FavoriteTileMetrics.corner
        if let wash = clearWash {
            wash.frame = b
            wash.cornerRadius = corner
        }
        if let ring = clearRing {
            ring.frame = b
            clearRingBand.frame = b
            let w = CGFloat(ClearGlass.ringWidth)
            clearRingBand.path = FavoriteTileMetrics.outline(in: b, inset: w / 2)
            let spread = CGFloat(ClearGlass.ringSpread)
            clearRingImage?.frame = b.insetBy(dx: -b.width * (spread - 1) / 2, dy: -b.height * (spread - 1) / 2)
        }
        if let sheen = clearSheen {
            sheen.frame = b
            sheen.cornerRadius = corner
            // Top to bottom whichever way the layer is flipped.
            let flipped = layer?.contentsAreFlipped() ?? true
            sheen.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
            sheen.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        }
    }

    /// cra://debug?favoriteLayers=: the tile's size, then every view and layer in it wider than 20 pt whose frame isn't the
    /// tile's own bounds, as "<class> x,y wxh" (a glass or a wash left at an old size shows here).
    var debugOddFrames: String {
        var odd: [String] = []
        func note(_ name: String, _ f: CGRect) {
            guard f.width > 20, f.integral != bounds.integral else { return }
            odd.append(String(format: "%@ %.0f,%.0f %.0fx%.0f", name, f.minX, f.minY, f.width, f.height))
        }
        for v in subviews where !v.isHidden { note(String(describing: type(of: v)), v.frame) }
        for l in layer?.sublayers ?? [] where !l.isHidden && l.delegate == nil { note(String(describing: type(of: l)), l.frame) }
        return String(format: "%.0fx%.0f", bounds.width, bounds.height) + (odd.isEmpty ? " ok" : " " + odd.joined(separator: " | "))
    }

    /// cra://debug?favoriteRims=: under Clear, the open tile's ring and wash, "ring=<icon|soft|none> wash=<alpha|none>".
    var debugClearSelection: String? {
        guard clearSheen != nil else { return nil }
        let ring = clearRing != nil ? "icon" : rim.isHidden ? "none" : "soft"
        let wash = clearWash.flatMap { $0.backgroundColor.flatMap(NSColor.init(cgColor:)) }
            .map { String(format: "%.2f", $0.alphaComponent) } ?? "none"
        return "ring=\(ring) wash=\(wash)"
    }

    private func updateInnerRim(glassOpacity: CGFloat?) {
        guard let glassOpacity else {
            innerRim?.removeFromSuperlayer()
            innerRim = nil
            return
        }
        let accent: CAGradientLayer
        if let innerRim {
            accent = innerRim
        } else {
            accent = CAGradientLayer()
            accent.type = rim.type
            accent.startPoint = rim.startPoint
            accent.endPoint = rim.endPoint
            accent.zPosition = 5
            let mask = CAShapeLayer()
            mask.fillColor = nil
            mask.strokeColor = NSColor.black.cgColor
            mask.lineWidth = rimMask.lineWidth
            accent.mask = mask
            layer?.addSublayer(accent)
            innerRim = accent
        }
        accent.colors = rim.colors
        let glass = Float(glassOpacity)
        let visibleBacking = rim.opacity * (1 - glass)
        accent.opacity = SidebarControlGlass.outlineAccent * glass / (1 - visibleBacking)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let corner = FavoriteTileMetrics.corner
        if layer?.cornerRadius != corner { layer?.cornerRadius = corner }
        if shade.cornerRadius != corner { shade.cornerRadius = corner }
        keyRingLayer?.frame = bounds
        shade.frame = bounds
        let outline = FavoriteTileMetrics.outline(in: bounds)
        shadowCaster.frame = bounds
        shadowCaster.shadowPath = outline
        shadowArea.frame = bounds
        shadowArea.path = FavoriteTileShadow.area(tile: bounds, outline: outline)
        rim.frame = bounds
        rimMask.frame = bounds
        // The glass takes the tile's size here, at once: carried along by autoresizing while the tiles slid aside for a
        // drag, it could be left drawn at a size the tile had on the way.
        glassBackground.fit(to: bounds)
        placeClearSelection()
        // At full glass leave one point around the outline for the native bezel.
        let inset = rimMask.lineWidth / 2 + (innerRim == nil ? 0 : glassStyle?.opacity ?? 0)
        rimMask.path = FavoriteTileMetrics.outline(in: bounds, inset: inset)
        if let innerRim, let mask = innerRim.mask as? CAShapeLayer {
            innerRim.frame = bounds
            mask.frame = bounds
            mask.path = rimMask.path
        }
        let cells = cellFrames
        let side = FavoriteTileMetrics.favicon
        // On whole device pixels at the cell's middle, as Arc's: floored in the tile's own points, an icon in a tile at a
        // fractional point blurred and sat up to a pixel left (#1763, giladgd's 1x captures).
        let scale = window?.backingScaleFactor ?? 2
        for (f, r) in zip(favicons, cells) {
            let centred = NSRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side)
            f.frame = convert(PixelGrid.snapped(convert(centred, to: nil), scale: scale), from: nil)
        }
        if cells.count > 1, layer?.mask != nil {
            // The cuts are holes in the tile (even-odd), so fill, rim and focus ring all stop at them.
            let path = CGMutablePath()
            path.addPath(outline)
            let vertical = model?.vertical == true
            for (a, b) in zip(cells, cells.dropFirst()) {
                path.addRect(vertical ? CGRect(x: 0, y: a.maxY, width: bounds.width, height: b.minY - a.maxY)
                                      : CGRect(x: a.maxX, y: 0, width: b.minX - a.maxX, height: bounds.height))
            }
            tileMask.frame = bounds
            cutMask.frame = bounds
            cutMask.path = path
        }
        if let b = peekBadge {
            b.frame = FavoritePeekBadge.frame(inTile: bounds)
            badgeRoom.frame = b.frame.insetBy(dx: -8, dy: -8)
        }
        badgeRoom.isHidden = peekBadge == nil
        unreadDot.frame = CGRect(x: bounds.width - 5 - 6, y: 5, width: 6, height: 6)
        badgeDot.frame = FavoriteBadge.frame(tile: bounds.size)
        // Clear of every pane's icon on a split favorite (MCPAgentPresence.tileFaceFrame).
        agentFace?.frame = MCPAgentPresence.tileFaceFrame(tile: bounds.size, icons: favicons.map(\.frame))
        agentGlow?.place(around: bounds, radius: FavoriteTileMetrics.corner)
        countdown.frame = CGRect(x: 4, y: 3, width: bounds.width - 9, height: 12)
        focusRing?.frame = bounds
        CATransaction.commit()
    }

    /// Arc puts the badge on when a Peek starts from the favorite and takes it off when the
    /// Peek ends, out of and back into the tile's middle (#1767).
    private func showPeekBadge(_ peek: FavoriteTileModel.Peek?, dark: Bool, colors: SidebarColors) {
        guard let peek else {
            guard let b = peekBadge else { return }
            peekBadge = nil
            leavingPeekBadge = b
            badgeRoom.isHidden = true
            b.leave { [weak self] in
                guard let self, self.peekBadge == nil, let clips = self.clipsWithoutBadge else { return }
                self.clipsToBounds = clips
                self.clipsWithoutBadge = nil
            }
            return
        }
        let b = peekBadge ?? {
            let b = FavoritePeekBadge()
            peekBadge = b
            if clipsWithoutBadge == nil { clipsWithoutBadge = clipsToBounds }
            clipsToBounds = false
            addSubview(b)
            b.frame = FavoritePeekBadge.frame(inTile: bounds)
            badgeRoom.frame = b.frame.insetBy(dx: -8, dy: -8)
            badgeRoom.isHidden = false
            b.enter()
            return b
        }()
        var iconColors = colors
        iconColors.isDark = dark
        b.show(peek.icon, flip: peek.flip, dark: dark, colors: iconColors)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    /// A tile that moves without changing size, or a window that moves to a screen of another scale, lays its icons
    /// out again, so they stay on whole pixels (#1763).
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        let moved = newOrigin != frame.origin
        super.setFrameOrigin(newOrigin)
        if moved { needsLayout = true }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// Scenarios (cra://debug?favoritesIcons=, #1763): how many of the tile's icons start on a whole device pixel, and
    /// the farthest one sits from its cell's middle, in device pixels.
    var debugIconPixels: (onPixel: Int, total: Int, off: CGFloat) {
        let scale = window?.backingScaleFactor ?? 2
        var on = 0, off: CGFloat = 0
        for (f, r) in zip(favicons, cellFrames) {
            let w = convert(f.frame, to: nil)
            let x = w.minX * scale, y = w.minY * scale
            if abs(x - x.rounded()) < 0.01, abs(y - y.rounded()) < 0.01 { on += 1 }
            off = max(off, abs(f.frame.midX - r.midX) * scale, abs(f.frame.midY - r.midY) * scale)
        }
        return (on, min(favicons.count, cellFrames.count), off)
    }

    private var cellFrames: [CGRect] {
        FavoriteTileMetrics.cellFrames(in: bounds, count: model?.cells.count ?? 1, vertical: model?.vertical == true)
    }

    /// The cell under a point; a cut belongs to the cell before it.
    private func cellIndex(at p: NSPoint) -> Int {
        let vertical = model?.vertical == true
        return cellFrames.lastIndex { vertical ? $0.minY <= p.y : $0.minX <= p.x } ?? 0
    }

    private func trackPointer(_ event: NSEvent) {
        hoveredCell = cellIndex(at: convert(event.locationInWindow, from: nil))
        ArcTooltipController.shared.mouseMoved(in: self)
    }

    override func mouseEntered(with event: NSEvent) { pointerAt(event) }
    override func mouseMoved(with event: NSEvent) { pointerAt(event) }

    /// The tracking area covers the visible rect, which for another space's tile on the strip lies
    /// beside the sidebar, under the page: a pointer there is not on the tile (#527).
    private func pointerAt(_ event: NSEvent) {
        guard shows(event) else {
            if hovering { mouseExited(with: event) }
            return
        }
        let entering = !hovering
        hovering = true
        trackPointer(event)
        if entering, let url = previewURL, let store = grid?.store {
            FavoritePreviewCard.shared.hover(self, target: previewTarget(url, store: store))
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        hoveredCell = nil
        ArcTooltipController.shared.mouseExited(self)
        FavoritePreviewCard.shared.leave(self)
    }

    /// A favorite with one of Arc's Previews on (CraCore SidebarTabPreview: Gmail, Live Calendar's
    /// hover preview, recent pages): Arc shows the card instead of the name tooltip, and none on the open tab.
    private var previewURL: String? {
        // Not while the Library covers the sidebar (the tile is still under the pointer's path there).
        guard let store = grid?.store, grid?.ui.libraryPage == nil, grid?.ui.libraryReveal == nil, !isHiddenOrHasHiddenAncestor,
              model?.selected != true, model?.cells.count == 1, let url = store.item(itemID)?.tab?.url,
              let kind = SidebarTabPreview.kind(for: url, settings: store.settings), kind != .pullRequest else { return nil }
        return url
    }

    /// The favorite's Google Calendar address while Live Calendar is on for it.
    private var liveCalendarURL: String? {
        guard let store = grid?.store, store.settings.liveCalendar, let url = store.item(itemID)?.tab?.url,
              CalendarPreview.isCalendar(url) else { return nil }
        return url
    }

    private var calendarEvents: [CalendarPreview.Event] {
        guard let url = liveCalendarURL, let store = grid?.store else { return [] }
        return LiveCalendarClient.shared.state(for: url, profilePath: store.profilePath(item: itemID))?.events ?? []
    }

    private var countdownText: String? {
        guard let store = grid?.store, store.settings.calendarTimeToNextMeeting, liveCalendarURL != nil else { return nil }
        return CalendarPreview.timeToNext(in: calendarEvents, now: Date())
    }

    private func previewTarget(_ url: String, store: SidebarStore) -> FavoritePreviewCard.Target {
        .sidebarTab(itemID, url: url, store: store, favicons: grid?.favicons,
                    open: { [weak self] u in self?.openInFavorite(u) },
                    openNewTab: { [weak grid] u in grid?.actions.openURL(u) })
    }

    /// A mail, event or new draft from the card: the favorite opens on it.
    private func openInFavorite(_ url: String) {
        guard let grid else { return }
        if !grid.store.openDraggedOutFavorite(itemID, window: grid.ui.windowID) { grid.store.selectTab(itemID, window: grid.ui.windowID) }
        (window?.windowController as? MainWindowController)?.loadInSelectedTab(url)
    }

    /// The Join card follows this tile between the docked sidebar and the floating one, each its own window (#1983).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        MeetingReminder.shared.tileMoved(self) { DispatchQueue.main.async { [weak self] in self?.calendarChanged() } }
    }

    private func calendarChanged() {
        guard liveCalendarURL != nil else { return }
        refresh()
        MeetingReminder.shared.update(tile: self, favorite: liveCalendarURL, events: calendarEvents,
                                      timing: grid?.store.settings.calendarMeetingLink ?? .twoMinutes) { [weak grid] in grid?.actions.openURL($0) }
    }

    private func push(in down: Bool) {
        guard down != pushedIn else { return }
        pushedIn = down
        springPress(down, scale: SidebarRowPress.scale(.favorite))
    }

    /// A click while a Peek or another of Cra's windows has the keys opens the favorite, as a row's does (#1124); the one
    /// that brings Cra forward from behind another app only does that.
    /// A press a test posted is taken, as on the rows.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        !PageFirstClickPatch.bringsCraForward(event) || event.map(TestGesture.posted) == true
    }

    override func mouseDown(with event: NSEvent) {
        FavoritePreviewCard.shared.cancel(self)
        press = event
        if SidebarRowPress.pushesIn(.favorite, clickCount: event.clickCount) { push(in: true) }
    }
    override func mouseDragged(with event: NSEvent) {
        // A dragged-out window only looks its Favorites up (#2589): a drop there would take one out of its own window.
        guard let p = press, let grid, !grid.store.isBlank(space: spaceID) else { return }
        guard hypot(event.locationInWindow.x - p.locationInWindow.x, event.locationInWindow.y - p.locationInWindow.y) > 3 else { return }
        press = nil
        push(in: false)
        grid.ui.draggingID = itemID
        let pb = NSPasteboardItem()
        if let data = try? JSONEncoder().encode(SidebarDragItem(id: itemID)) { pb.setData(data, forType: .craSidebarItem) }
        let item = NSDraggingItem(pasteboardWriter: pb)
        // At the tile's own size the whole way, as a tab's row (#942).
        item.setDraggingFrame(bounds.insetBy(dx: -Self.dragShadow, dy: -Self.dragShadow), unscaled: dragImage())
        beginDraggingSession(with: [item], event: p, source: self)
    }
    override func mouseUp(with event: NSEvent) {
        push(in: false)
        guard let p = press, let grid else { return }
        press = nil
        grid.ui.keyboardFocusID = nil
        // A split opens with the pressed pane focused.
        let cells = model?.cells ?? []
        let i = cellIndex(at: convert(p.locationInWindow, from: nil))
        let id = cells.indices.contains(i) ? cells[i].id : itemID
        // In a dragged-out window it opens as a tab of that window (#2589).
        if grid.store.openDraggedOutFavorite(id, window: grid.ui.windowID) { return }
        // A double-click on a favorite away from its pinned page goes back there (#264) and closes its Peeks, a sign-in
        // pop-up's (#1460); a ⌘-click
        // separates its page into a new Today tab and keeps the favorite open (#801, Arc 1.174.2); an ⌥-click opens
        // it in Split View with the open tab, as on a tab's row (#922). In a split, all act on the pressed pane.
        let away = grid.store.item(id)?.tab.map { $0.url != $0.savedURL } ?? false
        // What the tile menu's Open in Split View needs: another tab, with a page, open in this window.
        let canSplit = grid.store.selectedTabID(window: grid.ui.windowID).map { $0 != id && grid.store.item($0)?.isEmptyTab == false } ?? false
        let action = FavoriteClick.action(clickCount: event.clickCount, navigatedAway: away, modifiers: event.modifierFlags.rawValue, canSplit: canSplit)
        switch action {
        case .openInSplit:
            CraLog.note("favorite option-click: open in split view")
            grid.ui.clearPicks(anchor: id)
            grid.actions.performAction("openInSplit:\(id.uuidString)")
        case .ignore:
            break
        case .separateFromFavorite:
            grid.ui.clearPicks(anchor: id)
            grid.actions.separateFavorite(id)
        case .select:
            grid.store.selectTab(id, window: grid.ui.windowID)
        case .backToPinnedPage:
            grid.store.selectTab(id, window: grid.ui.windowID)
            CraLog.note("favorite double-click: back to pinned page")
            grid.actions.resetPinnedTab(id)
            if action.closesPeeks { grid.actions.dropPeeks(id) }
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .generic, .private] : []
    }

    /// Room around the drag image for its shadow.
    private static let dragShadow: CGFloat = 6

    /// Arc 1.171 (4 Nov): the tile follows the pointer as a light card, white at about two thirds
    /// over the sidebar, the tile's corners and a soft shadow under it, with the icons on it.
    private func dragImage() -> NSImage {
        let icons = favicons.map { f -> (NSRect, NSBitmapImageRep?) in
            let rep = f.bitmapImageRepForCachingDisplay(in: f.bounds)
            if let rep { f.cacheDisplay(in: f.bounds, to: rep) }
            return (f.frame, rep)
        }
        let size = bounds.size, pad = Self.dragShadow
        return NSImage(size: NSSize(width: size.width + 2 * pad, height: size.height + 2 * pad), flipped: true) { _ in
            let card = NSRect(x: pad, y: pad, width: size.width, height: size.height)
            let shape = NSBezierPath(cgPath: FavoriteTileMetrics.outline(in: card))
            // The shadow only outside the card, so it doesn't show through the see-through fill.
            NSGraphicsContext.saveGraphicsState()
            let outside = NSBezierPath(rect: NSRect(x: 0, y: 0, width: card.maxX + pad, height: card.maxY + pad))
            outside.append(shape)
            outside.windingRule = .evenOdd
            outside.addClip()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            NSColor.black.setFill()
            shape.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(0.67).setFill()
            shape.fill()
            for (f, rep) in icons { rep?.draw(in: f.offsetBy(dx: pad, dy: pad), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
            return true
        }
    }

    /// Outside every Cra window a favorite doesn't slide back to its tile: let go, it opens there (#1005).
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let back = SpaceListView.isOverAppWindow(screenPoint)
        if session.animatesToStartingPositionsOnCancelOrFail != back { session.animatesToStartingPositionsOnCancelOrFail = back }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragEnded(at: screenPoint, operation: operation)
    }

    /// The tile's drag is over (`cra://debug?dragEnd` ends one the same way). Let go outside every Cra window where
    /// nothing took it, the favorite stays and a new Blank Window there opens its page, as Arc's does (#1005, TabTearOff).
    func dragEnded(at screenPoint: NSPoint, operation: NSDragOperation) {
        grid?.ui.draggingID = nil
        if grid?.ui.listDrop != nil { grid?.ui.listDrop = nil }
        grid?.favoriteDragEnded()
        FavoritesGridView.sidebarDragEnded()
        guard let grid else { return }
        if TabTearOff.tearsOff(isTab: grid.store.item(itemID)?.isTab == true, incognito: grid.store.isIncognito(item: itemID),
                               dropAccepted: !operation.isEmpty, overAppWindow: SpaceListView.isOverAppWindow(screenPoint)) {
            grid.actions.tearOffTab(itemID, screenPoint)
        }
    }

    // MARK: Menu

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu() }

    /// The tile's right-click menu, also read by `cra://debug?favoriteMenu=` (#387).
    func contextMenu() -> NSMenu? {
        guard let grid, let item = grid.store.item(itemID) else { return nil }
        let store = grid.store, ui = grid.ui, actions = grid.actions, favicons = grid.favicons
        let id = itemID
        // A dragged-out window's Favorites are changed in the window they live in (#2589): here the link only.
        if store.isBlank(space: spaceID) {
            guard let t = item.tab else { return nil }
            let m = NSMenu()
            m.autoenablesItems = false
            MenuItems.add(m, action: "copyURL", title: L10n.tr("Copy Link")) {
                CopyURL.put(CleanURL.withoutTrackers(t.url), on: AppDelegate.pasteboard)
            }
            return m
        }
        if item.isSplit, let m = model {
            return SidebarMenus.split(id, panes: m.cells.map { ($0.id, $0.title) }, open: m.selected, store: store, ui: ui, actions: actions,
                                      window: window, leading: {
                MenuItems.add($0, action: "favoriteTab", title: Self.removeTitle(id, store)) {
                    // A shared split is deleted (⌘Z brings it back, #806); a space's own goes to Pinned.
                    if store.profileList(ofItem: id) != nil { store.removeFavorite(id) } else { store.withPinningWindow(ui.windowID) { store.removeFromFavorites(id) } }
                }
                Self.moveToProfile($0, id, store)
                $0.addItem(.separator())
            })
        }
        let tileColor = item.tab?.tileColor
        let m = NSMenu()
        m.autoenablesItems = false
        if let url = item.tab?.url, CalendarPreview.isCalendar(url) {
            Self.liveCalendarMenu(m, url: url, profilePath: store.profilePath(item: id), store: store)
            m.addItem(.separator())
        }
        // Arc's ✓Show Unread Badge on a Gmail, X, WhatsApp or Messenger favorite, kept per host (FavoriteBadge).
        if let url = item.tab?.url, FavoriteBadge.app(for: url, alsoHosts: FavoriteTileView.badgeHostsForScenarios) != nil,
           let host = FavoriteBadge.host(of: url) {
            MenuItems.add(m, L10n.tr("Show Unread Badge"), on: store.settings.showsFavoriteBadge(host: host)) {
                store.settings.toggleFavoriteBadge(host: host)
            }
            m.addItem(.separator())
        }
        // Arc 1.173.1's favorite menu, read live 19 Nov 2026 (#600): Copy Link, Share ▸ | Change Icon…,
        // Rename…, Mute, Customize Page… (open), Edit Pinned Page ▸ | Add/Open in Split View, Duplicate,
        // Move to ▸ | Close Tab (open), Remove Favorite. Cra keeps Use Site Icon and Tile Color ▸, which
        // have no other way in, by Change Icon…, and lists Edit Pinned Page ▸ flat after Rename… (#76).
        guard let t = item.tab else { return m }
        let open = store.isSelected(id, window: ui.windowID)
        MenuItems.add(m, action: "copyURL", title: L10n.tr("Copy Link")) {
            CopyURL.put(CleanURL.withoutTrackers(t.url), on: AppDelegate.pasteboard)
        }
        let web = SerializedURL.parse(CleanURL.withoutTrackers(t.url)).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }
        if let web { SharePicker.addMenu(to: m, url: web) }
        m.addItem(.separator())
        MenuItems.add(m, L10n.tr("Change Icon…")) { [weak self] in self?.pickIcon() }
        if let key = t.customIconKey {
            MenuItems.add(m, L10n.tr("Use Site Icon")) {
                store.setCustomIcon(nil, for: id)
                favicons.removeCustomIcon(key)
            }
        }
        let colors = MenuItems.submenu(m, L10n.tr("Tile Color"))
        MenuItems.add(colors, L10n.tr("Default"), on: tileColor == nil, image: TileColor.swatch(nil)) { store.setTileColor(nil, for: [id]) }
        for p in TileColor.presets {
            MenuItems.add(colors, L10n.lookup(p.name), on: tileColor == p.hex, image: TileColor.swatch(p.hex)) { store.setTileColor(p.hex, for: [id]) }
        }
        if let tileColor, !TileColor.presets.contains(where: { $0.hex == tileColor }) {
            MenuItems.add(colors, L10n.tr("Custom"), on: true, image: TileColor.swatch(tileColor)) { store.setTileColor(tileColor, for: [id]) }
        }
        MenuItems.add(colors, L10n.tr("Other Color…")) {
            TileColorPanel.shared.show(tileColor) { hex in store.setTileColor(hex, for: [id]) }
        }
        colors.addItem(.separator())
        MenuItems.add(colors, L10n.tr("Use This Color for All Favorites")) { [weak grid] in
            guard let grid else { return }
            store.setTileColor(tileColor, for: grid.spaceFavoriteIDs())
        }
        // Arc's Rename Tab… dialog: the tile has no name to edit in place (#1372).
        MenuItems.add(m, action: "renameTab", title: L10n.tr("Rename…")) { actions.performAction("renameFavorite:\(id.uuidString)") }
        // Edit Pinned URL… and Replace Pinned URL with Current beside Rename…, flat (#76).
        if t.liveItemURL == nil {
            SidebarMenus.pinnedURLItems(m, id, navigatedAway: t.url != t.savedURL, store: store, actions: actions)
        }
        SidebarMenus.muteItem(m, id, t, ui: ui, store: store, actions: actions)
        if open, web?.host != nil { MenuItems.add(m, L10n.tr("Customize Page…")) { actions.performAction("newBoost") } }
        m.addItem(.separator())
        if open {
            MenuItems.add(m, action: "addSplitView", title: L10n.tr("Add Split View")) { actions.performAction("addSplitView") }
        } else if store.selectedTabID(window: ui.windowID) != nil {
            MenuItems.add(m, L10n.tr("Open in Split View")) { actions.performAction("openInSplit:\(id.uuidString)") }
        }
        // The copy is a Today tab of the page, in the background, as in Arc.
        MenuItems.add(m, action: "duplicateTab", title: L10n.tr("Duplicate")) { store.duplicateTab(id, window: ui.windowID) }
        Self.moveToProfile(m, id, store)
        m.addItem(.separator())
        // Not in Arc: the row menu's Unload Tab (TabUnload, SidebarMenus.tab), dimmed while the page isn't live. Unlike
        // Close Tab, the Favorite stays on the page it was on, with its back and forward list.
        MenuItems.add(m, action: "unloadTab", title: L10n.tr("Unload Tab"), enabled: TabUnload.isEnabled(awake: ui.awakeTabIDs.contains(id))) {
            actions.performAction("unloadTab:\(id.uuidString)")
        }
        if open || ui.loadedTabIDs.contains(id) {
            MenuItems.add(m, action: "closeTab", title: L10n.tr("Close Tab")) { actions.closeTabFromItsMenu(id) }
        }
        // Arc deletes the favorite. A shared one goes as before; a space's own goes to the archive,
        // where Library can bring it back. ⌘Z puts either back in its place (#806).
        MenuItems.add(m, L10n.tr("Remove Favorite")) { store.removeFavorite(id) }
        return m
    }

    /// Arc 1.172.1's Live Calendar ▸ at the top of a Calendar favorite's menu: the last fetch,
    /// Refresh, then ✓Show Hover Preview, ✓Show Time to Next Meeting and Show Next Meeting Link ▸
    /// (Never … Ten Minutes Before). With Live Calendar off it offers to turn it back on.
    private static func liveCalendarMenu(_ m: NSMenu, url: String, profilePath: String?, store: SidebarStore) {
        let sub = MenuItems.submenu(m, L10n.tr("Live Calendar"))
        m.items.last?.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        guard store.settings.liveCalendar else {
            MenuItems.add(sub, L10n.tr("Enable Live Calendar")) { store.settings.liveCalendar = true }
            return
        }
        let state = LiveCalendarClient.shared.state(for: url, profilePath: profilePath)
        let status = state?.failed == true ? L10n.tr("Failed to update") : state?.signedOut == true ? L10n.tr("Not signed in") : CalendarPreview.lastFetch(state?.fetched, now: Date())
        MenuItems.add(sub, status, enabled: false) {}
        MenuItems.add(sub, L10n.tr("Refresh")) { LiveCalendarClient.shared.refresh(favorite: url, profilePath: profilePath) }
        sub.addItem(.separator())
        MenuItems.add(sub, L10n.tr("Show Hover Preview"), on: store.settings.calendarHoverPreview) { store.settings.calendarHoverPreview.toggle() }
        MenuItems.add(sub, L10n.tr("Show Time to Next Meeting"), on: store.settings.calendarTimeToNextMeeting) {
            store.settings.calendarTimeToNextMeeting.toggle()
            NotificationCenter.default.post(name: LiveCalendarClient.changed, object: nil)
        }
        let link = MenuItems.submenu(sub, L10n.tr("Show Next Meeting Link"))
        for t in CalendarPreview.LinkTiming.allCases {
            MenuItems.add(link, t.title, on: store.settings.calendarMeetingLink == t) {
                store.settings.calendarMeetingLink = t
                NotificationCenter.default.post(name: LiveCalendarClient.changed, object: nil)
            }
        }
    }

    /// Shared favorites (#154) take Arc's words: Remove Favorite deletes the favorite.
    private static func removeTitle(_ id: UUID, _ store: SidebarStore) -> String {
        store.profileList(ofItem: id) == nil ? L10n.tr("Remove from Favorites") : L10n.tr("Remove Favorite")
    }

    /// Arc 1.171's Move to ▸ Profile ▸ ✓Default / <profile>… on a shared favorite.
    private static func moveToProfile(_ menu: NSMenu, _ id: UUID, _ store: SidebarStore) {
        guard let list = store.profileList(ofItem: id) else { return }
        let profiles = MenuItems.submenu(MenuItems.submenu(menu, L10n.tr("Move to")), L10n.tr("Profile"))
        MenuItems.add(profiles, store.profileName(nil), on: list.profileID == nil) { store.moveFavorite(id, toProfile: nil) }
        for p in store.profiles {
            MenuItems.add(profiles, p.name, on: list.profileID == p.id) { store.moveFavorite(id, toProfile: p.id) }
        }
    }

    /// Change Icon… (#640): Arc's Emoji | Icon picker under the tile.
    private func pickIcon() {
        guard let grid else { return }
        TabIconPicker.show(for: itemID, store: grid.store, favicons: grid.favicons, anchor: self, rect: bounds)
    }

    // ArcTooltipTarget: the title by the pointer.
    var text: String {
        guard let m = model, previewURL == nil else { return "" }
        if let i = hoveredCell, m.cells.count > 1, m.cells.indices.contains(i) { return m.cells[i].title }
        return m.title
    }
    var keys: [String] { [] }
    var followsCursor: Bool { true }
    var subtitle: String? { nil }
    var optionText: String? { nil }
    var onShow: (() -> Void)? { nil }
    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }
}


/// Only the leaving half (#1546): entering also picks the hovered cell and may open a Preview, which the next
/// mouseMoved decides from the pointer.
extension FavoriteTileView: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard !inside, hovering || hoveredCell != nil else { return }
        hovering = false
        hoveredCell = nil
        ArcTooltipController.shared.mouseExited(self)
        FavoritePreviewCard.shared.leave(self)
    }
}
