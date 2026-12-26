import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension NSPasteboard.PasteboardType {
    static let craSidebarItem = NSPasteboard.PasteboardType(UTType.craSidebarItem.identifier)
    /// A link's text, next to its `.URL` (Chromium and Safari write it).
    static let urlName = NSPasteboard.PasteboardType("public.url-name")
}

/// A space's pinned and Today list, drawn by AppKit like Arc's sidebar (an AppKit list of
/// cells), not SwiftUI. Scrolling moves one clip view; nothing is laid out or diffed per frame.
/// The list reads the store inside an observation scope, rebuilds its flat row models when
/// anything it read changes (once per run loop turn), and hands each row view a new model only
/// when it differs. Hover is one tracking area for the whole list, so scrolling under a resting
/// pointer costs a lookup, not a tracking-area pass over every row.
@MainActor
final class SpaceListView: NSView, NSDraggingSource {
    enum RowKey: Hashable {
        case item(UUID)
        case liveStatus(UUID)
        case instantLinks(UUID)
        case placeholder
        case divider
        case newTab
        /// Dia's gap where a drag on Open folders on cards will land (SidebarDragGap).
        case gap
    }

    enum Content: Equatable {
        case tab(TabRowModel)
        case folder(FolderRowModel)
        case split(SplitRowModel)
        case liveStatus(LiveStatusModel)
        case instantLinks(InstantLinksRowModel)
        case placeholder(active: Bool)
        case divider(hasToday: Bool, tidy: DividerTidy)
        case groupHeader(GroupHeaderRowModel)
        case newTab(active: Bool, glassOpacity: CGFloat?)
    }

    /// What view a row gets, known without its model (#618).
    enum Kind: Equatable { case tab, folder, split, liveStatus, instantLinks, placeholder, divider, groupHeader, newTab, gap }

    struct Row {
        let key: RowKey
        var kind: Kind
        /// The model of a row that isn't a tab, folder or split. Theirs is built when the row gets a view
        /// (`content(of:)`): at 5,000 tabs a list rebuilt every one on each title or favicon a page reported (#618).
        var eager: Content?
        var decor = DropDecor()
        /// Item rows: where the item sits, for drops.
        var itemID: UUID?
        var parent: UUID?
        var index = 0
        var depth = 0
        var frame = CGRect.zero
        /// Item rows: what their model needs that the build works out anyway.
        var pinned = false
        var peeked = false
        /// The tab, or one of the split's tabs, is the one shown (selectedRow, activeRowKey).
        var selected = false
        /// A folder: open, shows a peeked tab, and its tab count when closed.
        var expanded = false
        var folderPeeks = false
        var folderTabCount = 0
        /// A folder's or a Tidy Tabs group's header on cards: the color of its card, name and chevron, its own or the
        /// nearest group's around it that has one (GroupColor.drawn). Neutral with cards off.
        var color = GroupColor.neutral
        /// The gap: as tall as the rows the drag lifted out.
        var height: CGFloat?

        init(key: RowKey, content: Content? = nil, kind: Kind? = nil, decor: DropDecor = DropDecor(), itemID: UUID? = nil,
             parent: UUID? = nil, index: Int = 0, depth: Int = 0) {
            self.key = key
            self.eager = content
            self.kind = kind ?? content.map(Self.kind(of:)) ?? .newTab
            self.decor = decor; self.itemID = itemID; self.parent = parent; self.index = index; self.depth = depth
        }

        static func kind(of c: Content) -> Kind {
            switch c {
            case .tab: return .tab
            case .folder: return .folder
            case .split: return .split
            case .liveStatus: return .liveStatus
            case .instantLinks: return .instantLinks
            case .placeholder: return .placeholder
            case .divider: return .divider
            case .groupHeader: return .groupHeader
            case .newTab: return .newTab
            }
        }
    }

    let spaceID: UUID
    /// The column's header: the list's menu opens the icon picker on it and renames there.
    weak var header: SpaceHeaderView?
    let store: SidebarStore
    let ui: SidebarUIState
    let actions: SidebarActions
    let favicons: FaviconCache
    private(set) var palette: SpacePalette
    private let scrollView = SidebarListScrollView()
    private let document = SpaceListDocument()
    /// Selected tab glow above the list, behind the space's name (#2102), made when a tab first glows there.
    private var glowSpill: GlowSpillView?
    private(set) var rows: [Row] = []
    /// Rows before the divider (pinned and its placeholder).
    private var pinnedCount = 0
    private var views: [RowKey: SidebarRowView] = [:]
    // Selection changes can update either row first. Keep one detached material for the next row.
    private var spareSelectionGlass: SidebarControlGlass?

    func takeSelectionGlass() -> SidebarControlGlass {
        defer { spareSelectionGlass = nil }
        return spareSelectionGlass ?? SidebarControlGlass()
    }

    func returnSelectionGlass(_ glass: SidebarControlGlass) {
        glass.background?.removeFromSuperview()
        if preparesControlGlass, SidebarControlGlass.rowOpacity(in: store.settings) != nil {
            spareSelectionGlass = glass
        }
    }

    var preparesControlGlass = false {
        didSet {
            guard preparesControlGlass != oldValue else { return }
            if !preparesControlGlass { spareSelectionGlass = nil }
            if let lastActive { views[lastActive]?.refreshBackground() }
        }
    }
    private var colors = SidebarColors()
    private var pinnedFrame = CGRect.zero
    private var todayFrame = CGRect.zero
    /// Bottom of the last row; the list keeps Arc's ~121 pt of empty space after it.
    private var contentBottom: CGFloat = 0
    private var highlightPinned = false
    private var highlightToday = false
    private var dropLineSpec: SidebarListDrop.Line?
    /// The place the drag was last offered, for its tick (#883).
    var reorderHaptics = SidebarReorderHaptics<SidebarListDrop.Target>()
    /// A tab rested on another tab's middle offers a split only after Arc's wait (#942).
    var splitHold = SidebarSplitHold()
    private let topHairline = NSView()
    private let bottomHairline = NSView()
    private var hairlineState = (top: false, bottom: false)
    private let pinnedHighlight = CALayer()
    private let todayHighlight = CALayer()
    private let dropLine = CAShapeLayer()
    /// Settings ▸ Tabs ▸ "Open folders on cards" (GitHub #971): the cards behind open folders, by their folder's row.
    private var folderCards = false
    private var cardPlan = SidebarFolderCards.Plan()
    private var cardLayers: [RowKey: CALayer] = [:]
    /// The color each card is painted in, so a card whose group takes another color is painted again (GroupColor).
    private var cardColors: [RowKey: GroupColor] = [:]
    /// The picker the ring after Dia's 8 swatches opened beside a group (showGroupColorPicker), that group, and where the
    /// right-click opened the group's menu that held the ring (SidebarRowView.menuPoint), for Back.
    private var colorPicker: (popover: NSPopover, picker: GroupColorPicker, id: UUID, menuAt: NSPoint?)?
    /// On cards, while a row's drag is over the list (SidebarDragGap): the rows and sections at rest, which the drop's
    /// place is found on, so the target under a still pointer stays as the rows move apart.
    private var restRows: [Row]?
    private var restPinnedFrame = CGRect.zero
    private var restTodayFrame = CGRect.zero
    /// The rows the drag lifted out of the list. Their views stay, hidden, and show at once where the gap was.
    private var liftedKeys = Set<RowKey>()
    /// While a row's drag is up on cards, one for the app, whichever list it began in: Dia's floating row, which takes
    /// the level where the gap is in the list under the pointer (moveFloating). Each Space and each window has a list of
    /// its own, and the drag goes on into another at the sidebar's edge (#499) or over another window's sidebar. nil off
    /// cards and for an open folder, which floats as its whole card.
    private static var floating: FloatingDrag?
    /// Scenarios: off cards, the item a kept drag (debugReorder) shows picked tabs' stack in, so dragItem= reads it.
    private static var lineDrag: LineDrag?
    private struct LineDrag {
        var item: NSDraggingItem
        var stack: LineStack
        weak var over: SpaceListView?
    }
    /// Scenarios: the whole card an open folder floats as in debugReorder's drag, which `floating` does not hold, and
    /// where dragGap= reads its fill (floatingImage), the rows it drew of the card's, and the views its drawing left
    /// in the list.
    private var debugCard: (image: NSImage, probe: CGPoint, color: GroupColor, drawn: Int, rows: Int, kept: Int)?

    /// Dia's floating row: a tab's, a split's, or a closed folder's or group's box, drawn once for each fill width the
    /// gap can give it in any list when the drag began, with the hover's ✕ (SidebarDragGap.fillWidths). Picked tabs
    /// float as one stack with their count (SidebarDragGap.stack).
    private struct FloatingRow {
        var header: Bool
        var color: GroupColor
        var fillLeading: CGFloat
        var rowHeight: CGFloat
        var count: Int
        /// The words the row's shots show in its title's place in a stack (SidebarDragGap.stackTitle); nil when they
        /// show its own title.
        var title: String?
        var shots: [(width: CGFloat, rep: NSBitmapImageRep)]
        /// Where it floats now, in the list `over`: the x and width of its level.
        var level: CGRect
        /// Where it began, in its own list (dragGap='s key=).
        var began: CGRect
    }

    /// A row's drag with Dia's floating row: the drag AppKit runs, or for a scenario's kept drag (debugReorder) an item
    /// that takes the frames the drag's item would (dragItem=), and the list the pointer is over, which floats the row.
    private struct FloatingDrag {
        var row: FloatingRow
        var session: NSDraggingSession?
        var item: NSDraggingItem?
        weak var over: SpaceListView?
    }
    private let jumpPill = SidebarJumpPill()
    /// The jump button's click is scrolling the open tab in (#1747).
    private var jumpScrolling = false
    private let observation = ObservationGate()
    private var synced = false
    /// Changes while hidden or paged offscreen defer rebuilds until this list comes into sight.
    private var stale = false
    private var windowObservers: [NSObjectProtocol] = []
    private(set) var pagerVisible = true

    @discardableResult
    func setPagerVisible(_ visible: Bool, catchUpNow: Bool = true) -> Bool {
        pagerVisible = visible
        guard visible else { return false }
        return catchUpNow ? catchUp() : stale
    }

    /// True once this list is synced, not stale, and laid out at a non-zero width.
    var isPagerReady: Bool {
        synced && !stale && laidOutWidth > 0 && bounds.width > 0
    }
    private var laidOutWidth: CGFloat = -1
    private var inLayout = false
    private weak var hovered: SidebarRowView?
    private weak var tipTarget: (any ArcTooltipTarget)?
    /// While the list scrolls, rows slide under the pointer: no tips until it has rested.
    private var scrolling = false
    private var scrollRest: Task<Void, Never>?
    private var lastRenaming: UUID?
    /// The active row at the last build: a change scrolls the new one into view.
    private var lastActive: RowKey?
    /// A tab made behind the page since the last build, whose row the next build scrolls into view (showOpenedTab).
    private var openedBehind: UUID?
    let autoscroller = DragAutoscroller()
    let edgePager = SidebarEdgePager()
    private static let all = NSHashTable<SpaceListView>.weakObjects()

    /// A swipe slides the lists under a resting pointer: their hover ends until it settles.
    static func endHover(for ui: SidebarUIState) {
        for l in all.allObjects where l.ui === ui { l.hoverAt(nil) }
    }

    /// Settings ▸ Tabs ▸ Tab height or Text size changed (Discussions #637): every list lays its rows out
    /// again and draws them afresh, since a row keeps the corner it was made with. Only a list in sight does it now: a
    /// slider's every step made the rows of every space in every window again (270 tabs in three windows: 250 ms a
    /// step). The others do it as they come into sight (sync).
    static func densityChanged() {
        for l in all.allObjects {
            if l.shouldSyncNow { l.redrawAtDensity() } else { l.staleDensity = true; l.stale = true }
        }
    }

    private func redrawAtDensity() {
        staleDensity = false
        for (key, v) in views where !v.resizeInPlace() {
            views[key] = nil
            retire(v)
            Self.densityRowsMade += 1
        }
        laidOutWidth = -1
        relayoutIfResized()
        Self.densityRedraws += 1
    }

    /// The rows' views are of another tab size than the one set (densityChanged).
    private var staleDensity = false
    /// For cra://debug?densityRedraws=<label>: how many lists have drawn their rows again for a new tab size.
    private(set) static var densityRedraws = 0
    /// For the same readout: how many rows those lists had to make again (SidebarRowView.resizeInPlace says no).
    private(set) static var densityRowsMade = 0

    /// For cra://debug?rowsAsNew=<label>: each row in sight drawn as it stands and as a row made now would be, so a row
    /// that took a new tab size in place (resizeInPlace) is the row it would have been: "same=<n> different=<n> …".
    static func debugRowsAsNew(ui: SidebarUIState) -> String {
        guard let list = shownList(ui: ui) else { return "no list" }
        list.layoutSubtreeIfNeeded()
        func picture(_ v: SidebarRowView) -> Data? {
            v.layoutSubtreeIfNeeded()
            guard let shot = v.bitmapImageRepForCachingDisplay(in: v.bounds), let bytes = shot.bitmapData else { return nil }
            v.cacheDisplay(in: v.bounds, to: shot)
            return Data(bytes: bytes, count: shot.bytesPerRow * shot.pixelsHigh)
        }
        var same = 0, different: [String] = []
        for row in list.rows {
            guard let v = list.views[row.key], v !== list.hovered else { continue }
            let new = list.makeView(row)
            list.document.addSubview(new)
            list.configure(new, list.content(of: row))
            new.applyDecor(row.decor, animated: false)
            new.frame = v.frame
            let (now, fresh) = (picture(v), picture(new))
            defer { new.removeFromSuperview() }
            // Up to 12 of 255 is how macOS draws a corner's edge: a capsule's comes out 8 apart from the same layers.
            let off = now?.count == fresh?.count ? zip(now ?? Data(), fresh ?? Data()).lazy.map { abs(Int($0) - Int($1)) }.filter { $0 > 12 } : [255]
            if now != nil, off.isEmpty { same += 1 } else { different.append("\(row.kind) (\(off.count) by \(off.max() ?? 0))") }
        }
        return "same=\(same) different=\(different.count) \(different.joined(separator: ","))"
    }

    static func refreshHover(for ui: SidebarUIState) {
        for l in all.allObjects where l.ui === ui { l.refreshHover() }
    }

    /// The pointer came into the window's sidebar or left it (SidebarUIState.pointerInSidebar): every line above Today in
    /// that window shows or hides ↓ Clear. A Library ▸ Spaces card's line keeps it whatever the pointer does.
    static func sidebarHoverChanged(for ui: SidebarUIState) {
        for l in all.allObjects where l.ui === ui { (l.views[.divider] as? DividerRowView)?.sidebarHoverChanged() }
    }

    /// Scenarios (cra://debug?todayClear=<label>): "sidebar=shown|hidden|no line" for the line above Today in the shown
    /// space's list, and "cards=<shown>/<lines>" for the Library ▸ Spaces cards' lines.
    static func debugTodayClear(ui: SidebarUIState) -> String {
        let line = { (l: SpaceListView) in (l.views[.divider] as? DividerRowView)?.debugClear ?? "no line" }
        let cards = all.allObjects.filter { $0.ui === ui && $0.window != nil && !$0.showsNewTab }.map(line).filter { $0 != "no line" }
        return "sidebar=\(shownList(ui: ui).map(line) ?? "no list") cards=\(cards.filter { $0 == "shown" }.count)/\(cards.count)"
    }

    /// Scenarios (cra://debug?todayClearLook=<label>): the shown space's ↓ Clear as drawn (DividerRowView.debugClearLook).
    static func debugTodayClearLook(ui: SidebarUIState, hover: Bool?) -> String {
        guard let line = shownList(ui: ui)?.views[.divider] as? DividerRowView else { return "no line" }
        return line.debugClearLook(hover: hover)
    }

    /// Scenarios (cra://debug?hoverReveal=, #1748): the shown space's Clear as it comes and goes (DividerRowView.debugReveal).
    static func debugHoverReveal(ui: SidebarUIState) -> String {
        (shownList(ui: ui)?.views[.divider] as? DividerRowView)?.debugReveal ?? "no line"
    }

    static func debugClickTodayClear(ui: SidebarUIState, press: String?) -> Bool {
        (shownList(ui: ui)?.views[.divider] as? DividerRowView)?.debugClickClear(press: press) ?? false
    }

    /// The shown space's list in the sidebar of `ui`'s window, not a Spaces card's.
    private static func shownList(ui: SidebarUIState) -> SpaceListView? {
        all.allObjects.first { $0.ui === ui && $0.window != nil && $0.showsNewTab && $0.store.showsSpace($0.spaceID, in: $0, window: ui.windowID) }
    }

    /// Measure only in the window that initiated the pin, using its layout at completion time.
    static func tidyTitleLayout(for id: UUID, window windowID: UUID) -> TidyTitleLayout? {
        for list in all.allObjects where TidyTitles.usesSidebarLayout(windowID: list.ui.windowID,
            originWindowID: windowID, hasWindow: list.window != nil, showsNewTab: list.showsNewTab) {
            list.catchUp()
            list.layoutSubtreeIfNeeded()
            if let row = list.views[.item(id)] as? TabRowView, row.model?.id == id {
                return row.tidyTitleLayout
            }
        }
        return nil
    }

    /// Arc's Spaces page lists a space's tabs without the New Tab row.
    var showsNewTab = true { didSet { if showsNewTab != oldValue { scheduleSync() } } }

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache,
         pagerVisible: Bool = true, deferInitialSync: Bool = false) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        self.pagerVisible = pagerVisible
        palette = ui.shownPalette(of: store.space(spaceID) ?? store.focusedSpace(window: ui.windowID))
        super.init(frame: .zero)
        wantsLayer = true
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.verticalScroller = SidebarScroller()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .allowed
        scrollView.automaticallyAdjustsContentInsets = false
        document.list = self
        document.wantsLayer = true
        scrollView.documentView = document
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        // A legacy scroller narrows the clip view when it appears or goes (rows added, the
        // "Show scroll bars" setting, a mouse plugged in) without the list resizing.
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(relayoutIfResized), name: NSView.frameDidChangeNotification, object: scrollView.contentView)
        addSubview(scrollView)
        for h in [topHairline, bottomHairline] {
            h.wantsLayer = true
            h.alphaValue = 0
            addSubview(h)
        }
        jumpPill.onClick = { [weak self] in self?.scrollToSelected() }
        addSubview(jumpPill)
        for l in [pinnedHighlight, todayHighlight] {
            l.cornerRadius = 10
            l.zPosition = -1
            l.opacity = 0
            document.layer?.addSublayer(l)
        }
        dropLine.fillColor = nil
        dropLine.lineWidth = SidebarListMetrics.dropLineWidth
        dropLine.actions = ["path": NSNull(), "strokeColor": NSNull()]
        dropLine.zPosition = 5
        dropLine.opacity = 0
        document.layer?.addSublayer(dropLine)
        // A link from a page or another app opens as a tab where it is let go (#419), and so does a
        // file Chromium shows (an image, a PDF) dragged out of the downloads tray or the Finder.
        document.registerForDraggedTypes([.craSidebarItem, .URL, .string, .fileURL])
        autoscroller.anchor = document
        edgePager.anchor = self
        edgePager.onPage = { [weak self] in self?.pageSpace($0) }
        NotificationCenter.default.addObserver(self, selector: #selector(faviconsChanged(_:)), name: FaviconCache.keysDidChange, object: favicons)
        Self.all.add(self)
        if deferInitialSync {
            stale = true
        } else {
            sync()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        if scrollView.frame != bounds {
            inLayout = true
            scrollView.frame = bounds
            inLayout = false
        }
        catchUp()
        topHairline.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        bottomHairline.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        relayoutIfResized()
        updateHairlines(animated: false)
        updateJumpPill(animated: false)
        followGradient()
        // The room over the list follows the name's: it may have come or gone.
        for v in views.values { v.listScrolled() }
    }

    /// The part of the gradient under this list's sidebar, docked in the window or in the floating panel, which has a
    /// gradient of its own though it is drawn in the same window (floatingSidebarPanel); all of it in a Spaces card.
    private var gradientStretch: ClosedRange<Double> {
        let right = store.settings.sidebarSide == .right
        guard showsNewTab, bounds.width > 0, let size = window?.contentView?.bounds.size else { return 0...1 }
        return SpaceGradient.stretch(sidebar: bounds.width, right: right, floating: floatingSidebarPanel != nil,
                                     width: size.width, height: size.height)
    }

    /// The window or the sidebar was resized, or the sidebar went to the floating panel or back: a colored group's name
    /// reads against the part of the gradient now under it (#1268).
    private func followGradient() {
        guard synced, folderCards else { return }
        let grounds = palette.grounds(along: gradientStretch)
        guard grounds != colors.grounds else { return }
        colors.grounds = grounds
        for v in views.values { v.setColors(colors) }
    }

    // MARK: Selected tab glow above the list (#2102)

    /// The points over the list that hold only the space's name, for the glow to go on into: none with the name hidden,
    /// or in a list that isn't the sidebar's column.
    var glowRoom: Double {
        guard let header, !header.isHidden, header.superview === superview else { return 0 }
        return Double(frame.minY)
    }

    /// `fill` is the open row's, in the row's coordinates.
    func placeGlowSpill(for row: SidebarRowView, fill: CGRect, corner: CGFloat, look: SelectedTabLook, strength: Double) {
        guard strength > 0, !row.isLeaving else {
            glowSpill?.hide(for: row)
            return
        }
        let spill = glowSpill ?? GlowSpillView()
        if glowSpill == nil {
            glowSpill = spill
            addSubview(spill, positioned: .below, relativeTo: scrollView)
        }
        spill.show(row, fill: convert(fill, from: row), corner: corner, look: look, strength: strength, width: bounds.width)
    }

    func hideGlowSpill(for row: SidebarRowView) { glowSpill?.hide(for: row) }

    func debugGlowSpill(for row: SidebarRowView) -> Double? { glowSpill?.debugStrength(for: row) }

    /// The rows are in their new places: the glow above the list goes to the open row's, with the row when it slides
    /// there, and goes out with a row that left.
    private func settleGlowSpill(motion: SidebarRowMotion?) {
        if let row = glowSpill?.row as? SidebarRowView, row.isLeaving || row.superview == nil { hideGlowSpill(for: row) }
        let owner = glowSpill?.row, from = glowSpill?.shownPosition
        for v in views.values { v.listScrolled() }
        if let motion, let from, let owner, glowSpill?.row === owner {
            glowSpill?.slide(from: from, duration: motion.duration, timing: motion.timing)
        }
    }

    /// A legacy scroller ("Show scroll bars: Always") takes its width from the clip view; the clip
    /// view also rounds itself to pixels, so a fraction of a point less is still no scroller.
    private var legacyScrollerShown: Bool {
        let clip = scrollView.contentView.frame.width
        return clip > 0 && bounds.width - clip > 1
    }

    /// Arc's rows give up 8 pt to a legacy scroller, none to an overlay one.
    private var rowsWidth: CGFloat { legacyScrollerShown ? bounds.width - 8 : bounds.width }

    @objc private func relayoutIfResized() {
        guard !inLayout, synced else { return }
        guard rowsWidth != laidOutWidth else { return fitDocumentHeight() }
        laidOutWidth = rowsWidth
        layoutRows()
        placeViews(motion: nil, fresh: [], gone: [])
        materialize()
        // The cards take the rows' new width too, or they keep the last apply's frames (#971).
        updateFolderCards(motion: nil, recolor: false)
    }

    /// The list got taller or shorter without a new width (the window resized, the list laid out before the sidebar
    /// had its height): the document follows, or a short list kept a taller sidebar's height, overflowed, and showed
    /// a legacy knob nearly as tall as the sidebar (#1319).
    ///
    /// The resize can scroll the list, and a scroll fits again (scrolled()). A fit inside a fit leaves the document to the
    /// outer one: in a 1.0.1 crash report each resize scrolled the list, each scroll resized it again inside the last
    /// one, and Cra ran out of stack as the sidebar docked back (crash-sidebar-list-fit-recursion).
    private func fitDocumentHeight() {
        guard fitting == 0 else { return }
        fitting += 1
        defer { fitting -= 1 }
        Self.deepestFit = max(Self.deepestFit, fitting)
        let height = documentHeight
        if document.frame.height != height { document.setFrameSize(NSSize(width: document.frame.width, height: height)) }
        showScrollerIfOverflowing()
    }

    /// How many fitDocumentHeight calls are running in this list, the outer one included, and the most cra://debug?listChase
    /// has seen at once.
    private var fitting = 0
    private static var deepestFit = 0

    /// For cra://debug?listChase=<step>: the shown space's list as it was in a 1.0.1 crash report
    /// (crash-sidebar-list-fit-recursion). It keeps room below its rows, as after a group near its end closed, and it is
    /// scrolled to its end. Each resize of its document scrolls it up by `step`, as AppKit's clip view did on every
    /// resize in the report. Then it is scrolled up by `step` once, and the readout says how many fits ran inside each
    /// other: "list chase: depth=<n> doc=<pt> fit=<pt>".
    static func debugChase(step: CGFloat, ui: SidebarUIState) -> String {
        guard let list = shownList(ui: ui) else { return "no list" }
        let clip = list.scrollView.contentView
        let visible = clip.bounds.height
        let fit = SidebarListHeight.document(contentBottom: list.contentBottom, visible: visible)
        // Rows still show at the end (contentBottom below the top of what shows), so the room is kept, not dropped.
        let room = min(visible * 0.8, list.contentBottom + visible - fit - 1)
        guard room > step else { return "list too short (fit=\(Int(fit)) visible=\(Int(visible)))" }
        list.document.setFrameSize(NSSize(width: list.document.frame.width, height: fit + room))
        _ = debugScroll(toEnd: true, ui: ui)
        let chase = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: list.document, queue: nil) { _ in
            MainActor.assumeIsolated { clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - step)) }
        }
        deepestFit = 0
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY - step))
        NotificationCenter.default.removeObserver(chase)
        list.scrollView.reflectScrolledClipView(clip)
        return "depth=\(deepestFit) doc=\(Int(list.document.frame.height)) fit=\(Int(fit))"
    }

    /// The document's height for the rows as laid out, never shorter than the bottom of what the list shows: a group or
    /// folder that closes near the end leaves the rows above it in place (SidebarListHeight.document).
    private var documentHeight: CGFloat {
        let clip = scrollView.contentView.bounds
        return SidebarListHeight.document(contentBottom: contentBottom, visible: clip.height, shownTop: clip.minY,
                                          current: document.frame.height)
    }

    /// For cra://debug?listHeight: the shown space's list, its document's height against the list's, and whether the
    /// scroller shows, and whether a legacy knob is hidden for a swipe (#1319), e.g.
    /// `doc=760 visible=760 scrolls=no scroller=hidden legacy=yes legacyKnob=shown`.
    static func heightReadout(in window: NSWindow?) -> String {
        let knob = " legacyKnob=\(SidebarScroller.legacyHiddenForSwipe ? "hidden" : "shown")"
        guard let list = all.allObjects.first(where: { $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.visibleRect.width > 0 }) else { return "none" + knob }
        let clip = list.scrollView.contentView.bounds.height
        let scroller = list.scrollView.verticalScroller
        return String(format: "doc=%.0f visible=%.0f", list.document.frame.height, clip)
            + " scrolls=\(list.document.frame.height > clip + 0.5 ? "yes" : "no")"
            + " scroller=\(list.scrollView.hasVerticalScroller && scroller?.isHidden == false ? "shown" : "hidden")"
            + " legacy=\(scroller?.scrollerStyle == .legacy ? "yes" : "no")" + knob
    }

    /// For cra://debug?listLines (#2839): whether the lines at the shown space's list's edges show, "top=0 bottom=1".
    static func linesReadout(ui: SidebarUIState) -> String {
        guard let list = shownList(ui: ui) else { return "none" }
        return "top=\(list.topHairline.alphaValue > 0.5 ? 1 : 0) bottom=\(list.bottomHairline.alphaValue > 0.5 ? 1 : 0)"
    }

    /// For cra://debug?listScroll=end|top: the shown space's list scrolled to its document's end or its top at once, as
    /// the scroll hook moves a clip view (TestGesture.scroll). False when no list shows.
    static func debugScroll(toEnd: Bool, ui: SidebarUIState) -> Bool {
        guard let list = shownList(ui: ui) else { return false }
        let clip = list.scrollView.contentView
        let y = toEnd ? list.document.frame.height - clip.bounds.height : 0
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 0, y: y), size: clip.bounds.size)).origin)
        list.scrollView.reflectScrolledClipView(clip)
        return true
    }

    /// Where each row read by cra://debug?listRow= showed last, by item.
    private static var debugRowTops: [UUID: CGFloat] = [:]

    /// For cra://debug?listRow=<id>: where the row for `id` shows in the shown space's list, from the list's top edge,
    /// how far it moved since the last readout of it, the list's scroll, whether that is the document's end, and how much
    /// taller the document is kept than its rows and Arc's space after them (SidebarListHeight.document), e.g.
    /// `top=212 moved=-4 origin=371 end=yes held=74`.
    static func debugRowReadout(_ id: UUID, ui: SidebarUIState) -> String {
        guard let list = shownList(ui: ui) else { return "no list" }
        guard let row = list.rows.first(where: { $0.key == .item(id) }) else { return "no row" }
        let clip = list.scrollView.contentView.bounds
        let top = list.placed(row).minY - clip.minY
        let moved = debugRowTops[id].map { String(format: "%.0f", top - $0) } ?? "none"
        debugRowTops[id] = top
        let fit = SidebarListHeight.document(contentBottom: list.contentBottom, visible: clip.height)
        let end = clip.minY >= list.document.frame.height - clip.height - 0.5
        return String(format: "top=%.0f moved=", top) + moved + String(format: " origin=%.0f end=", clip.minY)
            + (end ? "yes" : "no") + String(format: " held=%.0f", list.document.frame.height - fit)
    }

    // MARK: Model

    private var shouldSyncNow: Bool {
        guard pagerVisible, !isHiddenOrHasHiddenAncestor else { return false }
        guard let window else { return !synced }
        return window.isVisible
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        catchUp()
        guard let window else { return }
        windowObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followGradient() }
        })
        followGradient()
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeMainNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.catchUp() }
            })
        }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        catchUp()
    }

    @discardableResult
    func catchUp() -> Bool {
        guard stale, shouldSyncNow else { return false }
        stale = false
        sync()
        return true
    }

    private func scheduleSync() {
        guard shouldSyncNow else { stale = true; return }
        observation.schedule { [weak self] in self?.sync() }
    }

    private func sync() {
        guard shouldSyncNow else { stale = true; return }
        stale = false
        if staleDensity { redrawAtDensity() }
        let t0 = DispatchTime.now().uptimeNanoseconds
        let built = observation.track({ build() }) { [weak self] in
            guard let self else { return }
            if self.shouldSyncNow {
                self.sync()
            } else {
                self.stale = true
            }
        }
        let t1 = DispatchTime.now().uptimeNanoseconds
        if let built { apply(built) }
        let t2 = DispatchTime.now().uptimeNanoseconds
        Self.stats.add(rows: built?.rows.count ?? 0, build: Double(t1 - t0) / 1e6, apply: Double(t2 - t1) / 1e6, models: Self.modelsBuilt)
        Self.modelsBuilt = 0
    }

    /// For cra://debug?sidebarBuild (#618): what the list rebuilds cost since the last readout.
    struct BuildStats {
        var count = 0, rows = 0, models = 0
        var build = 0.0, buildMax = 0.0, apply = 0.0, applyMax = 0.0
        mutating func add(rows: Int, build: Double, apply: Double, models: Int) {
            count += 1; self.rows = max(self.rows, rows); self.models = max(self.models, models)
            self.build += build; buildMax = max(buildMax, build); self.apply += apply; applyMax = max(applyMax, apply)
        }
        var line: String {
            guard count > 0 else { return "no rebuilds" }
            return String(format: "%d rebuilds, up to %d rows, up to %d row models a rebuild: build %.2f ms avg (max %.2f), apply %.2f ms avg (max %.2f)",
                          count, rows, models, build / Double(count), buildMax, apply / Double(count), applyMax)
        }
    }
    static var stats = BuildStats()
    /// Tab, folder and split models built since the last rebuild was counted.
    static var modelsBuilt = 0

    private struct Built {
        var rows: [Row]
        var pinnedCount: Int
        var palette: SpacePalette
        var highlightPinned: Bool
        var highlightToday: Bool
        var line: SidebarListDrop.Line?
        var folderCards = false
        /// Builds a tab's, folder's or split's model from what this build read (#618).
        var model: @MainActor (Row) -> Content?
        var gap: GapPlan?
        /// ⌃Space's ringed stop (SidebarKeyRing, #1387).
        var keyRing: SidebarKeyRing.Stop? = nil
        /// Settings ▸ Design ▸ Sidebar ▸ Selected tab glow, read in the build so a change rebuilds the list.
        var glow: SelectedTabGlow = .off
        /// Read in the build too, so that Sidebar on the right rebuilds the list.
        var stretch: ClosedRange<Double> = 0...1
    }

    /// Dia's gap for a drag over the list on cards (SidebarDragGap): the rows it lifts out, where the gap opens, and how
    /// many items the drag carries, which folds 5 or more into one stack.
    struct GapPlan {
        var lifted: [Int]
        var place: SidebarDragGap.Place
        var items: Int
        /// Where the lifted rows were, where 5 or more fold (SidebarDragGap.ownPlace).
        var own: SidebarDragGap.Place?
    }

    /// The last build's model maker, for rows that get a view after it (scrolling, `materialize`).
    private var model: @MainActor (Row) -> Content? = { _ in nil }

    /// A row's model: its own, or built now from the store (#618).
    private func content(of row: Row) -> Content { row.eager ?? model(row) ?? .newTab(active: false, glassOpacity: nil) }

    /// A tab's title as its row shows it. Arc's tidy titles: a known site's page shows a shorter title unless the tab
    /// has a name.
    /// `showsPage`: a renamed pinned tab away from its pinned page shows the page's title (RenamedTabTitle, #1560).
    private static func shownTitle(_ item: SidebarItem, showsPage: Bool = false) -> String {
        guard let tab = item.tab, item.title == nil || showsPage else { return item.displayTitle }
        return TidyTitleRules.arc.tidy(item.pageTitle, url: tab.url)
    }

    private func build() -> Built? {
        guard let space = store.space(spaceID) else { return nil }
        let palette = ui.shownPalette(of: space)
        let window = ui.windowID
        let drop = ui.listDrop
        let picks = ui.multiSelection
        let renaming = ui.renamingID
        let focusID = ui.keyboardFocusID
        let keyRing = ui.keyRing
        let capturing = ui.capturingTabIDs
        let shared = ui.sharedTabIDs
        let shareInstead = ui.shareInsteadTabIDs
        let agents = ui.agentTabIDs
        // Settings ▸ AI ▸ Agents ▸ Mark in the sidebar (Discussion #1123): a ring or a tint on an agent tab's row as well.
        let agentMark = MCPServer.shared.sidebarMark
        let audible = ui.audibleTabIDs
        let awake = ui.awakeTabIDs
        let fadeUnloaded = store.settings.fadeUnloadedPinnedTabs
        let fadeUnloadedToday = store.settings.fadeUnloadedTodayTabs
        let showLoaded = store.settings.showLoadedTabsInClosedFolders
        // Settings ▸ Max ▸ Responsive tab titles, while Apple Intelligence can run: read here, so turning either off
        // rebuilds the rows on their page titles.
        let responsiveSwitch = store.settings.responsiveTabTitles
        let responsiveModel = responsiveSwitch && TidyTabsService.shared.modelAvailable
        let refreshing = LiveFolderManager.shared.refreshing
        let tidyEffects = TidyTitlesService.shared.effects
        let incognito = store.isIncognito(space: spaceID)
        // What the models read, read here so a change still rebuilds the list: the models themselves are built
        // only for rows that get a view, outside this observation (#618). Favicon updates refresh matching
        // materialized rows directly via FaviconCache.keysDidChange instead of rebuilding every mounted list.
        _ = store.settings
        let cards = store.settings.folderCards
        let peekBadges = ui.peekBadges
        _ = LiveFolderPluginStore.shared.entries
        // The ⌘T bar's New Tab row takes the selection's fill while it is open.
        let placeholder = showsNewTab && ui.newTabPlaceholderActive && store.focusedSpaceID(window: window) == spaceID
        var out: [Row] = []
        // The window's open tab, once: `isSelected` per row looked the window up again for each of 5,000 (#618).
        let openTab = store.openTabID(window: window)
        // On cards a row's drag opens Dia's gap where it lands (SidebarDragGap): no line, no nudge, and a folder takes the
        // drop with its box, not a badge. Off cards, and for a link from a page, the rows stay in place under Arc's line.
        let gapping = drop.map { d in
            SidebarDragGap.look(count: picks.count > 1 && picks.contains(d.draggedID) ? picks.count : 1, cards: cards, link: d.isLink).gap
        } == true

        let springLit = ui.springLit
        func decor(_ id: UUID) -> DropDecor {
            var d = DropDecor()
            guard let drop else {
                d.springLit = springLit == id
                return d
            }
            if !gapping { d.nudge = drop.rowAbove == id ? -SidebarListMetrics.nudge : (drop.rowBelow == id ? SidebarListMetrics.nudge : 0) }
            d.dimmed = drop.draggedID == id || (picks.count > 1 && picks.contains(drop.draggedID) && picks.contains(id))
            switch drop.target {
            case .into(let t)? where t == id:
                let folder = store.item(id)?.isFolder == true
                guard !(folder && gapping) else { break }
                d.badge = folder ? .init(symbol: "folder", label: L10n.tr("Move to Folder")) : .init(symbol: "rectangle.split.3x1", label: L10n.tr("Add to Split"))
            case .split(let t, let leading)? where t == id:
                d.splitLeading = leading
            // A link on a tab's middle, or a file, has no place in the list.
            case nil: d.springLit = springLit == id
            default: break
            }
            return d
        }

        // What a closed folder or group lists under itself: its peeked tabs, and with Settings ▸ General ▸ "Show loaded tabs
        // in closed folders" every tab inside it whose page is loaded as well, in sidebar order (FolderPeek.shown, #1031).
        func peekedOrLoaded(in folder: UUID) -> [SidebarItem] {
            let peeked = store.peekedTabs(in: folder, window: ui.windowID)
            let shown = FolderPeek.shown(peeked: peeked.map(\.id), showsLoaded: showLoaded, isLoaded: awake.contains) {
                store.tabs(under: folder).map(\.id)
            }
            return shown.compactMap { store.item($0) }
        }

        // Arc keeps the open tab of a closed folder in sight, one level in (FolderPeek). With every loaded tab of a big
        // folder in sight (#1031), each parent's children are indexed once (SidebarChildOrder), not searched per row.
        var peekIndexes: [UUID: [UUID: Int]] = [:]
        func peekIndex(of t: SidebarItem) -> Int {
            guard let p = t.parentID else { return 0 }
            if peekIndexes[p] == nil { peekIndexes[p] = SidebarChildOrder.indexes(store.item(p)?.children ?? []) }
            return peekIndexes[p]?[t.id] ?? 0
        }
        func addPeeked(_ tabs: [SidebarItem], under folder: UUID, depth: Int, pinned: Bool) {
            for t in tabs {
                let index = peekIndex(of: t)
                add(t, depth: depth, pinned: pinned, parent: t.parentID ?? folder, index: index, peeked: true)
            }
        }

        func add(_ item: SidebarItem, depth: Int, pinned: Bool, parent: UUID, index: Int, peeked: Bool = false) {
            var row = Row(key: .item(item.id), kind: .newTab, decor: decor(item.id), itemID: item.id, parent: parent, index: index, depth: depth)
            if item.isTabGroup {
                // Arc lists a group's tabs under its header without an indent and always open. On Open folders on cards
                // they sit one level in, on the group's card, and the group opens and closes as a folder does (#1093).
                let expanded = store.isExpanded(item.id, window: ui.windowID)
                let peeked = expanded ? [] : peekedOrLoaded(in: item.id)
                let tones = palette.folderColors(nil)
                row.color = GroupColor.drawn(item.id, cards: cards, item: store.item)
                row.eager = .groupHeader(GroupHeaderRowModel(id: item.id, title: item.title ?? L10n.tr("Untitled"), cards: cards, expanded: expanded,
                                                             peeked: !peeked.isEmpty, tint: NSColor(tones.tint), fill: NSColor(tones.fill),
                                                             back: NSColor(tones.back), color: row.color))
                row.kind = .groupHeader
                row.expanded = expanded
                out.append(row)
                let inner = TabGroupCards.childDepth(tabGroup: true, depth: depth, cards: cards)
                // Closed, which only cards allow, it keeps the open tab in sight as a closed folder does.
                guard expanded else { return addPeeked(peeked, under: item.id, depth: inner, pinned: pinned) }
                for (index, c) in SidebarChildOrder.listed(item.children, lookup: store.item) {
                    add(c, depth: inner, pinned: pinned, parent: item.id, index: index)
                }
            } else if item.isFolder {
                let expanded = store.isExpanded(item.id, window: ui.windowID)
                let peeked = expanded ? [] : peekedOrLoaded(in: item.id)
                row.kind = .folder
                row.pinned = pinned
                row.color = GroupColor.drawn(item.id, cards: cards, item: store.item)
                // Its extension's icon goes once the extension is removed, and follows the style picked for it (GroupIcon).
                if cards, item.groupMaker != nil { _ = (ExtensionStore.shared.entries, ExtensionStore.shared.iconStyles) }
                row.expanded = expanded
                row.folderPeeks = !peeked.isEmpty
                row.folderTabCount = expanded ? 0 : store.tabCount(under: item.id)
                out.append(row)
                guard expanded else { return addPeeked(peeked, under: item.id, depth: depth + 1, pinned: pinned) }
                for (index, c) in SidebarChildOrder.listed(item.children, lookup: store.item) {
                    add(c, depth: depth + 1, pinned: pinned, parent: item.id, index: index)
                }
                if item.isLiveFolder, let m = Self.liveStatus(item, hasTabs: store.hasTabs(under: item.id)) {
                    out.append(Row(key: .liveStatus(item.id), content: .liveStatus(LiveStatusModel(text: m.text, url: m.url, depth: depth + 1)),
                                   depth: depth + 1))
                }
            } else if item.tab != nil {
                row.kind = .tab
                row.pinned = pinned
                row.peeked = peeked
                row.selected = item.id == openTab
                out.append(row)
            } else if item.isSplit {
                row.kind = .split
                row.pinned = pinned
                // Its tabs are read here, so a change to one rebuilds the list.
                row.selected = store.children(of: item.id).contains { $0.isTab && $0.id == openTab }
                out.append(row)
            }
        }

        let glassOpacity = SidebarControlGlass.rowOpacity(in: store.settings)
        if glassOpacity == nil { spareSelectionGlass = nil }

        // The models, built only for the rows that get a view (#618): the same models the build made for every row.
        let model: @MainActor (Row) -> Content? = { [weak self] row in
            guard let self, let id = row.itemID, let item = self.store.item(id) else { return nil }
            Self.modelsBuilt += 1
            let store = self.store
            @MainActor func icon(_ key: String?) -> (NSImage?, Bool) {
                guard let img = self.favicons.image(forKey: key) else { return (nil, false) }
                return (img, self.favicons.glyphIsDark(forKey: key) == palette.isDark)
            }
            switch row.kind {
            case .folder:
                let glyph = palette.folderColors(item.folderIcon)
                let look = FolderIconLook.drawn(item, enabled: store.settings.moreFolderIcons)
                let icon = self.groupIcon(item, cards: cards, palette: palette, incognito: incognito,
                                          visible: self.placed(row).intersects(self.scrollView.contentView.bounds)
                                              && store.showsSpace(self.spaceID, in: self, window: window))
                return .folder(FolderRowModel(
                    id: item.id, depth: row.depth, title: item.title ?? TabGroupEdits.containerName(cards: cards),
                    renameText: item.title ?? "",
                    editing: renaming == item.id, expanded: row.expanded, peeked: row.folderPeeks, live: item.isLiveFolder,
                    linkGroup: item.isLinkGroup, belowLine: !row.pinned,
                    tint: NSColor(glyph.tint), fill: NSColor(glyph.fill), back: NSColor(glyph.back),
                    tabCount: row.folderTabCount,
                    liveBusy: refreshing.contains(item.id), liveWarning: item.liveFolder.flatMap(LiveFolderText.warning),
                    liveHelp: LiveFolderText.refreshHelp(item.liveFolder), liveIcon: item.liveFolder.flatMap { LiveFolderPluginStore.shared.entry(for: $0)?.icon },
                    symbol: look.pick, replacesFolder: look.replacesFolder, cards: cards, color: row.color,
                    icon: icon.icon, iconImage: icon.image, iconFlip: icon.flip, picked: picks.contains(item.id),
                    fade: fadeUnloaded || fadeUnloadedToday
                        ? UnloadedTabFade.folderOpacity(fadePinned: fadeUnloaded, fadeToday: fadeUnloadedToday, pinned: row.pinned,
                                                        tabs: store.tabs(under: item.id).map { (awake: awake.contains($0.id), selected: $0.id == openTab) })
                        : 1))
            case .tab:
                guard let tab = item.tab else { return nil }
                let selected = row.selected, pinned = row.pinned
                let pickLook = SidebarRowPicks.look(picked: picks.contains(item.id), open: selected && !placeholder, picking: !picks.isEmpty)
                let navigatedAway = pinned && tab.url != tab.savedURL && !tab.savedURL.isEmpty
                // An easel's row has an easel glyph, not a favicon (Arc's EaselCellView).
                let (img, flip) = Easel.id(fromURL: tab.url) != nil && tab.customIconKey == nil
                    ? (Self.easelGlyph, false) : icon(tab.iconKey)
                if !self.favicons.hasOwnImage(forKey: tab.iconKey) {
                    // A tab that never loaded here, or shows only its host's icon (#909): its site's icon, the rows on screen before those near it
                    // and those of spaces paged out of view.
                    let visible = self.placed(row).intersects(self.scrollView.contentView.bounds)
                        && store.showsSpace(self.spaceID, in: self, window: window)
                    SiteIconLoader.shared.want(.init(url: tab.url, iconKey: tab.iconKey, visible: visible, incognito: incognito),
                                               into: self.favicons)
                }
                let (homeImg, homeFlip) = navigatedAway ? icon(tab.customIconKey ?? FaviconKey.sectionKey(for: tab.savedURL)) : (img, flip)
                let developerMode = store.settings.isDeveloperMode(url: tab.url)
                // Tidy Tab Titles' rename: "Double-click to rename" under the new name for a few seconds.
                let tidyRename = tidyEffects[item.id]
                let subtitle = tidyRename != nil ? TidyTitlesService.subtitle : tab.sidebarSubtitle(developerMode: developerMode)
                let title = Self.shownTitle(item, showsPage: RenamedTabTitle.showsPage(
                    enabled: store.settings.renamedPinnedTabsShowPage, renamed: item.title != nil, pinned: pinned, navigatedAway: navigatedAway))
                let liveIcon = tab.liveItemURL != nil && tab.customIconKey == nil
                    ? row.parent.flatMap { store.liveFolder(containing: $0) }?.liveFolder.flatMap { LiveFolderPluginStore.shared.entry(for: $0)?.icon }
                    : HomePage.rowShowsMark(opens: store.settings.newTabOpens, emptyTab: item.isEmptyTab, customIcon: tab.customIconKey != nil) ? HomeRowMark.image : nil
                return .tab(TabRowModel(
                    id: item.id, depth: row.depth, pinned: pinned, title: title, customTitle: item.title != nil,
                    tabColor: store.settings.tabColors ? item.tabColor : nil,
                    renameText: item.title ?? title, subtitle: subtitle,
                    icon: img, flipIcon: flip, liveIcon: liveIcon,
                    editing: renaming == item.id, selected: selected,
                    highlighted: pickLook == .open, picked: pickLook == .picked,
                    glassOpacity: selected ? glassOpacity : nil,
                    capturing: capturing.contains(item.id), shared: shared.contains(item.id),
                    canShareInstead: shareInstead.contains(item.id), agent: agents.contains(item.id),
                    agentMark: agents.contains(item.id) ? agentMark : .none, audible: audible.contains(item.id), muted: tab.muted, unread: item.isUnread,
                    navigatedAway: navigatedAway,
                    focusRing: focusID == item.id, developerMode: developerMode, peeked: row.peeked,
                    homeIcon: homeImg, homeFlipIcon: homeFlip,
                    peekIcon: peekBadges[item.id].flatMap { icon($0.iconKey).0 },
                    tidyRename: tidyRename,
                    fade: UnloadedTabFade.opacity(fadePinned: fadeUnloaded, fadeToday: fadeUnloadedToday, pinned: pinned,
                                                  awake: awake.contains(item.id), selected: selected),
                    containerColor: store.container(ofItem: item.id)?.color.hex,
                    responsiveTitle: ResponsiveTitle.rewrites(switchOn: responsiveSwitch, modelAvailable: responsiveModel,
                                                              customTitle: item.title != nil, editing: renaming == item.id),
                    page: tab.url, opensInToday: store.pinnedTodayURL(item.id) != nil))
            case .split:
                let children = store.children(of: item.id).filter(\.isTab)
                let fade = UnloadedTabFade.splitOpacity(fadePinned: fadeUnloaded, fadeToday: fadeUnloadedToday, pinned: row.pinned,
                                                        selected: row.selected, awake: children.map { awake.contains($0.id) })
                let cells = zip(children, fade.panes).map { c, fade -> SplitRowModel.Cell in
                    let (img, flip) = icon(c.tab?.iconKey)
                    let title = c.title == nil ? c.tab.map { TidyTitleRules.arc.tidy(c.displayTitle, url: $0.url) } ?? c.displayTitle : c.displayTitle
                    return .init(id: c.id, title: title, icon: img, flipIcon: flip, fade: fade)
                }
                let selected = row.selected
                return .split(SplitRowModel(
                    id: item.id, depth: row.depth, today: !row.pinned,
                    // Arc offers "2 Tabs" to a split with no name yet.
                    title: item.title, renameText: item.title ?? L10n.plural("%lld Tabs", cells.count), editing: renaming == item.id,
                    selected: selected, highlighted: selected && !placeholder, glassOpacity: selected ? glassOpacity : nil,
                    focusRing: focusID.map { f in children.contains { $0.id == f } } ?? false,
                    cells: cells,
                    icon: item.split.flatMap { SpaceMenuIcon.image(emoji: $0.emoji ?? "", symbol: $0.symbol) },
                    fade: fade.name))
            default:
                return nil
            }
        }

        // A Blank Window's sidebar is its tabs only: no pinned section, no line (Arc, #220).
        let blank = store.isBlank(space: spaceID)
        let pinnedKids = blank ? [] : store.item(space.pinnedContainerID)?.children ?? []
        let pinnedItems = blank ? [] : store.listedPinnedItems(in: space, window: window)
        // Each child's stored index in one pass, not a firstIndex(of:) per row (#618).
        let pinnedIndex = SidebarChildOrder.indexes(pinnedKids)
        for item in pinnedItems {
            add(item, depth: 0, pinned: true, parent: space.pinnedContainerID, index: pinnedIndex[item.id] ?? 0)
        }
        let section = dropSection(drop)
        // With nothing pinned the list takes no room; a drag opens a real target. Not when
        // collapsed: the placeholder would claim an empty list and open under the pointer,
        // taking drops meant for the top of Today.
        if pinnedKids.isEmpty && drop != nil && !blank {
            out.append(Row(key: .placeholder, content: .placeholder(active: section == .pinned)))
        }
        let pinnedCount = out.count
        let todayKids = store.item(space.todayContainerID)?.children ?? []
        out.reserveCapacity(out.count + todayKids.count + 4)
        let tidy: DividerTidy = blank ? .none : store.tidyingSpaces.contains(spaceID) ? .running
            : TidyTabsService.shared.offers(spaceID, store: store) ? .offered : .none
        out.append(Row(key: .divider, content: .divider(hasToday: !todayKids.isEmpty && !blank, tidy: tidy)))
        let newTab = Content.newTab(active: placeholder, glassOpacity: placeholder ? glassOpacity : nil)
        let atTop = store.settings.newTabButtonAtTop
        if atTop && showsNewTab { out.append(Row(key: .newTab, content: newTab)) }
        // Instant Links' "Searching the web for you…" (#407): transient, at the top of Today.
        for r in InstantLinksService.shared.pending(in: spaceID) {
            out.append(Row(key: .instantLinks(r.id), content: .instantLinks(InstantLinksRowModel(id: r.id, failed: r.failed, current: r.current))))
        }
        // Where Today's first tab goes, and Pinned's at the top: an empty Today opens Dia's gap there, and an empty
        // Pinned's Drop to Pin box takes the drop with no gap (SidebarDragGap.Place.box).
        let starts = [space.pinnedContainerID: 0, space.todayContainerID: out.count]
        for (index, item) in SidebarChildOrder.listed(todayKids, lookup: store.item) {
            add(item, depth: 0, pinned: false, parent: space.todayContainerID, index: index)
        }
        if !atTop && showsNewTab { out.append(Row(key: .newTab, content: newTab)) }
        return Built(rows: out, pinnedCount: pinnedCount, palette: palette,
                     highlightPinned: section == .pinned && !pinnedItems.isEmpty, highlightToday: section == .today,
                     line: gapping ? nil : drop?.line, folderCards: store.settings.folderCards, model: model,
                     gap: gapping ? drop.flatMap { gapPlan($0, rows: out, starts: starts) } : nil, keyRing: keyRing,
                     glow: store.settings.selectedTabGlow, stretch: gradientStretch)
    }

    /// Where Dia's gap opens for `drop`: at the place the drop's target names, else where the lifted rows were. nil when
    /// the drag neither lifts a row from this list nor lands in it. `starts`: the row where each section's first child
    /// goes, where an empty section opens the gap, or where an empty Pinned's Drop to Pin box takes the drop with none.
    private func gapPlan(_ drop: SidebarListDrop, rows: [Row], starts: [UUID: Int]) -> GapPlan? {
        let list = rows.map { SidebarDragGap.Row(item: $0.itemID, depth: $0.itemID != nil || $0.kind == .liveStatus ? $0.depth : nil,
                                                 box: $0.kind == .placeholder) }
        let dragged = ui.group(for: drop.draggedID, in: store)
        let lifted = SidebarDragGap.lifted(Set(dragged), rows: list)
        var place: SidebarDragGap.Place?
        switch drop.target {
        case .insert(let parent, let index)?:
            place = SidebarDragGap.place(insertAt: index, children: store.item(parent)?.children ?? [], parent: parent, rows: list,
                                         start: starts[parent])
        case .into(let id)? where store.item(id)?.isFolder == true:
            place = SidebarDragGap.place(into: id, open: store.isExpanded(id, window: ui.windowID), rows: list)
        default:
            break
        }
        let own = SidebarDragGap.ownPlace(lifted: lifted, rows: list)
        return (place ?? own).map { GapPlan(lifted: lifted, place: $0, items: dragged.count, own: own) }
    }

    /// An easel's glyph, where its row would show a favicon (Arc's EaselCellView): one image for the easel's row and a
    /// group it heads, so cra://debug?groupIcons= can tell the picture the group draws.
    static let easelGlyph = NSImage(systemSymbolName: "pencil.and.scribble", accessibilityDescription: L10n.tr("Easel"))

    /// The icon of the extension that made `group`, in the style picked for its toolbar button (GroupIcon).
    static func makerIcon(_ extensionID: String, group: UUID, store: SidebarStore) -> NSImage? {
        ExtensionStore.shared.groupIcon(extensionID, inProfile: store.profileDirectoryName(item: group))
    }

    /// On cards, a group's icon as a tab's row draws the same key (GroupIcon). A tab's icon not on hand is
    /// asked for as that tab's row asks, `visible` the group's row on screen: a closed group lists no row for its first
    /// tab.
    private func groupIcon(_ item: SidebarItem, cards: Bool, palette: SpacePalette, incognito: Bool,
                           visible: @autoclosure () -> Bool) -> (icon: GroupIcon, image: NSImage?, flip: Bool) {
        let shown = GroupIcon.shown(item, item: store.item, cards: cards, siteIcons: store.settings.siteIconsOnFolders,
                                    makerIcon: { Self.makerIcon($0, group: item.id, store: store) != nil })
        let key: String?
        switch shown {
        case .maker(let id):
            // A monochrome icon or a symbol is a template, drawn in the sidebar's ink.
            let image = Self.makerIcon(id, group: item.id, store: store)
            return (shown, image, image?.isTemplate == true)
        case .picked(let k): key = k
        case .tab(let id, let k):
            key = k
            if !favicons.hasOwnImage(forKey: k), let tab = store.item(id)?.tab {
                SiteIconLoader.shared.want(.init(url: tab.url, iconKey: k, visible: visible(), incognito: incognito),
                                           into: favicons)
            }
        case .easel: return (shown, Self.easelGlyph, false)
        case .folder, .empty: return (shown, nil, false)
        }
        guard let image = favicons.image(forKey: key) else { return (shown, nil, false) }
        return (shown, image, favicons.glyphIsDark(forKey: key) == palette.isDark)
    }

    /// A line inside the open live folder when there are no pull requests to show, or GitHub
    /// can't be read (Arc: "Sign back in to GitHub.", "Login with SSO to unlock this folder").
    private static func liveStatus(_ item: SidebarItem, hasTabs: Bool) -> (text: String, url: String?)? {
        guard let live = item.liveFolder, !hasTabs else { return nil }
        guard let plugin = live.plugin?.localized else { return nil }
        if live.lastError == .notSignedIn, let text = plugin.signInWarning { return (text, plugin.signIn?.url) }
        if live.lastError != nil, let text = plugin.failureText { return (text, plugin.failureURL) }
        if let text = plugin.heldBackWarning { return (text, plugin.heldBackActions.first?.url) }
        guard live.lastFetch != nil, let text = plugin.emptyText else { return nil }
        return (text, nil)
    }

    /// Which list a drop lands in, when that pins or unpins the dragged item; that list
    /// lights up while the drag hovers.
    private func dropSection(_ drop: SidebarListDrop?) -> SidebarSection? {
        guard let drop, let target = drop.target else { return nil }
        let lands: SidebarSection
        switch target {
        case .insert(let parent, _): lands = isPinnedList(parent) ? .pinned : .today
        case .into(let id): lands = isPinnedList(id) ? .pinned : .today
        case .split: lands = .today
        }
        return lands == (isPinnedList(drop.draggedID) ? .pinned : .today) ? nil : lands
    }

    private func isPinnedList(_ id: UUID) -> Bool {
        if case .pinned? = store.rootContainer(of: id) { return true }
        return false
    }

    private func apply(_ b: Built) {
        let wasSynced = synced
        palette = b.palette
        (scrollView.verticalScroller as? SidebarScroller)?.isDarkTheme = b.palette.isDark
        let newColors = SidebarColors(b.palette, glow: b.glow, along: b.stretch)
        let recolor = newColors != colors
        colors = newColors
        // Only rows near the screen have views, so only theirs are compared, decorated and placed (#618).
        let previousRows = rows[nearRows.clamped(to: rows.indices)]
        let oldRows = Dictionary(previousRows.map { row in
            (row.key, (frame: row.frame, folderExpanded: row.kind == .folder ? row.expanded : nil))
        }, uniquingKeysWith: { first, _ in first })
        rows = b.rows
        model = b.model
        pinnedCount = b.pinnedCount
        highlightPinned = b.highlightPinned
        highlightToday = b.highlightToday
        dropLineSpec = b.line
        folderCards = b.folderCards
        keyRing = b.keyRing
        laidOutWidth = rowsWidth
        layoutRows()
        let wasLifted = liftedKeys, hadGap = restRows != nil
        restRows = nil
        liftedKeys = []
        if let gap = b.gap { openGap(gap) }
        moveFloating()
        // Let go, a lifted row shows at once where its gap was, as Dia's dropped row does.
        let landed = wasLifted.subtracting(liftedKeys)

        var fresh: [SidebarRowView] = []
        var keep = Set<RowKey>()
        let range = wantedRange()
        let near = rowIndices(near: range)
        nearRows = near
        let toggledFolders = rows[near].filter { row in
            guard row.kind == .folder, let old = oldRows[row.key]?.folderExpanded else { return false }
            return row.expanded != old
        }
        let folderExpanded = toggledFolders.first?.expanded
        let motion: SidebarRowMotion? = if wasSynced && window != nil && ui.spaceSwipe == 0
            && (folderExpanded == nil || !ReduceMotion.isOn) {
            SidebarListMetrics.motion(slide: hadGap || restRows != nil, folderExpanded: folderExpanded)
        } else {
            nil
        }
        for row in rows[near] where Self.inRange(placed(row), range) {
            keep.insert(row.key)
            var view = views[row.key]
            if let v = view, !Self.fits(v, row.kind) {
                retire(v)
                view = nil
            }
            if view == nil {
                let v = makeView(row)
                views[row.key] = v
                document.addSubview(v)
                fresh.append(v)
                view = v
            }
            guard let view else { continue }
            if recolor { view.setColors(colors) }
            configure(view, content(of: row), folderMotion: motion)
            view.setKeyRing(keyRing != nil && Self.keyRingStop(row) == keyRing)
        }
        // Arc hides the contents of a closing folder before the rows below it move.
        let closingFolders = Set(toggledFolders.lazy.filter { !$0.expanded }.map(\.key))
        var closingChildren = Set<RowKey>()
        if !closingFolders.isEmpty {
            var closingDepth: Int?
            for row in previousRows {
                if let closingDepth, row.depth > closingDepth {
                    closingChildren.insert(row.key)
                } else {
                    closingDepth = closingFolders.contains(row.key) ? row.depth : nil
                }
            }
        }
        var gone: [SidebarRowView] = []
        for (k, v) in views where !keep.contains(k) {
            if liftedKeys.contains(k) {
                v.alphaValue = 0
                continue
            }
            views[k] = nil
            if closingChildren.contains(k) {
                retire(v)
                continue
            }
            v.isLeaving = true
            // A row closed from its own ✕ never gets a press (the button takes it), and its view fades out instead of
            // being retired: its card goes now, not when the pointer next clicks elsewhere.
            TabHoverCardController.shared.cancel(v)
            gone.append(v)
        }
        let moved = rows[near].contains { row in oldRows[row.key].map { $0.frame != row.frame } ?? false }
        let layoutMotion = !fresh.isEmpty || !gone.isEmpty || moved ? motion : nil
        for row in rows[near] { views[row.key]?.applyDecor(row.decor, animated: synced) }
        placeViews(motion: layoutMotion, fresh: fresh, gone: gone, landed: landed)
        settleGlowSpill(motion: layoutMotion)
        updateFolderCards(motion: layoutMotion, recolor: recolor, landed: landed)
        materializedAt = scrollView.contentView.bounds.minY
        updateDropChrome()
        synced = true
        if let h = hovered, h.superview == nil || gone.contains(h) { hovered = nil }
        refreshHover()
        TabHoverCardController.shared.refresh(in: self)
        scrollToRenaming()
        if wasSynced { glideSelection(motion: layoutMotion, glow: b.glow) }
        if wasSynced { revealActiveRow() } else { lastActive = activeRowKey() }
        // Rows that came or left can hide or show the last one without a scroll or a layout (#2839).
        updateHairlines(animated: wasSynced)
        updateJumpPill(animated: synced)
    }

    private static func fits(_ v: SidebarRowView, _ k: Kind) -> Bool {
        switch k {
        case .tab: return v is TabRowView
        case .folder: return v is FolderRowView
        case .split: return v is SplitRowView
        case .liveStatus: return v is LiveStatusRowView
        case .instantLinks: return v is InstantLinksRowView
        case .placeholder: return v is PinPlaceholderRowView
        case .divider: return v is DividerRowView
        case .groupHeader: return v is GroupHeaderRowView
        case .newTab: return v is NewTabRowView
        case .gap: return v is DragGapRowView
        }
    }

    private func makeView(_ row: Row) -> SidebarRowView {
        switch row.kind {
        case .tab: return TabRowView(key: row.key, list: self, colors: colors)
        case .folder: return FolderRowView(key: row.key, list: self, colors: colors)
        case .split: return SplitRowView(key: row.key, list: self, colors: colors)
        case .liveStatus: return LiveStatusRowView(key: row.key, list: self, colors: colors)
        case .instantLinks: return InstantLinksRowView(key: row.key, list: self, colors: colors)
        case .placeholder: return PinPlaceholderRowView(key: row.key, list: self, colors: colors)
        case .divider: return DividerRowView(key: row.key, list: self, colors: colors)
        case .groupHeader: return GroupHeaderRowView(key: row.key, list: self, colors: colors)
        case .newTab: return NewTabRowView(key: row.key, list: self, colors: colors)
        case .gap: return DragGapRowView(key: row.key, list: self, colors: colors)
        }
    }

    /// ⌃Space's ringed stop as of the last apply (SidebarKeyRing, #1387).
    private var keyRing: SidebarKeyRing.Stop?

    /// The stop a row is for the ring: a tab, split or folder (on cards too), and Today's New Tab row; nil for the rest.
    static func keyRingStop(_ row: Row) -> SidebarKeyRing.Stop? {
        switch (row.key, row.kind) {
        case (.item(let id), .tab), (.item(let id), .split), (.item(let id), .folder), (.item(let id), .groupHeader): return .item(id)
        case (.newTab, _): return .newTab
        default: return nil
        }
    }

    private func configure(_ v: SidebarRowView, _ c: Content, folderMotion: SidebarRowMotion? = nil) {
        switch c {
        case .tab(let m): (v as? TabRowView)?.apply(m)
        case .folder(let m): (v as? FolderRowView)?.apply(m, motion: folderMotion)
        case .split(let m): (v as? SplitRowView)?.apply(m)
        case .liveStatus(let m): (v as? LiveStatusRowView)?.apply(m)
        case .instantLinks(let m): (v as? InstantLinksRowView)?.apply(m)
        case .placeholder(let active): (v as? PinPlaceholderRowView)?.apply(active: active)
        case .divider(let hasToday, let tidy): (v as? DividerRowView)?.apply(hasToday: hasToday, tidy: tidy)
        case .groupHeader(let m): (v as? GroupHeaderRowView)?.apply(m)
        case .newTab(let active, let opacity): (v as? NewTabRowView)?.apply(active: active, glassOpacity: opacity)
        }
    }

    // MARK: Rows near the screen

    /// Rows get views only within a screen or so of what shows, like NSTableView's cells: on
    /// every frame of a scroll AppKit walks every view in the list to update tracking areas.
    private var materializedAt: CGFloat = 0

    private func wantedRange() -> (CGFloat, CGFloat) {
        let clip = scrollView.contentView.bounds
        let margin = max(400, clip.height)
        return (clip.minY - margin, clip.maxY + margin)
    }

    private static func inRange(_ f: CGRect, _ r: (CGFloat, CGFloat)) -> Bool { f.maxY >= r.0 && f.minY <= r.1 }

    private func materialize() {
        materializedAt = scrollView.contentView.bounds.minY
        let range = wantedRange()
        let near = rowIndices(near: range)
        nearRows = near
        var inside = Set<RowKey>()
        for row in rows[near] where Self.inRange(placed(row), range) {
            inside.insert(row.key)
            guard views[row.key] == nil else { continue }
            let v = makeView(row)
            views[row.key] = v
            document.addSubview(v)
            configure(v, content(of: row))
            v.setKeyRing(keyRing != nil && Self.keyRingStop(row) == keyRing)
            v.applyDecor(row.decor, animated: false)
            v.frame = placed(row)
        }
        // A lifted row's view stays, hidden, as in apply: the drag began on it.
        for (k, v) in views where !inside.contains(k) && !liftedKeys.contains(k) {
            views[k] = nil
            retire(v)
        }
    }

    /// The rows the last apply or scroll put views on, or could have: near the screen.
    private var nearRows: Range<Int> = 0..<0

    /// The rows whose frames reach into `range`, give or take a drop's nudge. Frames grow down the list
    /// (layoutRows), so the first and last are found by bisection, not by walking 5,000 rows (#618).
    private func rowIndices(near range: (CGFloat, CGFloat)) -> Range<Int> {
        let slack = abs(SidebarListMetrics.nudge) + 1
        func first(_ past: (Row) -> Bool) -> Int {
            var lo = 0, hi = rows.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if past(rows[mid]) { hi = mid } else { lo = mid + 1 }
            }
            return lo
        }
        let lo = first { $0.frame.maxY >= range.0 - slack }
        let hi = first { $0.frame.minY > range.1 + slack }
        return lo..<max(lo, hi)
    }

    private func retire(_ v: SidebarRowView) {
        if hovered === v { hovered = nil }
        TabHoverCardController.shared.cancel(v)
        // Its responsive title goes with it: the key there is the view's address, so a row made where this one stood
        // would take over its short title (ResponsiveTitles).
        (v as? TabRowView)?.forgetResponsiveTitleIfUsed()
        v.removeFromSuperview()
    }

    @objc private func faviconsChanged(_ note: Notification) {
        guard synced else { return }
        let changed = note.userInfo?[FaviconCache.changedKeysUserInfoKey] as? Set<String>
        guard shouldSyncNow else {
            if changed == nil || materializedRowsMatch(changed!) { stale = true }
            return
        }
        let range = nearRows.clamped(to: rows.indices)
        for row in rows[range] {
            guard let v = views[row.key] else { continue }
            if let changed, !rowUsesFaviconKeys(row, changed) { continue }
            if let content = model(row) { configure(v, content) }
        }
    }

    private func materializedRowsMatch(_ changed: Set<String>) -> Bool {
        for row in rows[nearRows.clamped(to: rows.indices)] where views[row.key] != nil {
            if rowUsesFaviconKeys(row, changed) { return true }
        }
        return false
    }

    private func rowUsesFaviconKeys(_ row: Row, _ changed: Set<String>) -> Bool {
        guard let id = row.itemID, let item = store.item(id) else { return false }
        return SidebarFaviconMatch.rowMatches(
            item: item,
            pinned: row.pinned,
            peekBadgeIconKey: ui.peekBadges[id]?.iconKey,
            folderCards: folderCards,
            siteIconsOnFolders: store.settings.siteIconsOnFolders,
            changed: changed,
            lookup: store.item,
            children: store.children(of:)
        )
    }

    func depth(of key: RowKey) -> Int { rows.first { $0.key == key }?.depth ?? 0 }

    // MARK: Layout

    /// SpaceSectionView's stacks: 3 pt on top, pinned rows, the 18 pt divider, then Today; rows
    /// 1 pt apart and 10 pt in from the sides. Arc 1.171 (31 Oct): every pinned row takes 41 pt,
    /// the first one too, so the first sits 1 pt lower than Today's; nothing pinned takes none.
    /// With Today empty the divider takes no room either: Arc 1.171 (2 Nov) puts New Tab one
    /// pinned row (41 pt) under the last pinned tab, and Cra's line left an 18 pt gap there
    /// (reported on X, 2 Nov 2026, with the pinned tabs collapsed).
    private func layoutRows() {
        let width = rowsWidth
        let inner = max(0, width - 2 * CraMetrics.rowInset)
        var y: CGFloat = 3
        let pinnedTop = y
        var afterLine = false
        // An open folder's card needs room above its header and below its last row (SidebarFolderCards); an open Tidy
        // Tabs group's too (#1093).
        cardPlan = folderCards ? SidebarFolderCards.plan(depths: rows.map { $0.itemID != nil || $0.kind == .liveStatus || $0.kind == .gap ? $0.depth : nil },
                                                         open: rows.map { ($0.kind == .folder || $0.kind == .groupHeader) && $0.expanded })
                               : SidebarFolderCards.Plan()
        let carded = !cardPlan.cards.isEmpty
        for i in 0..<rows.count {
            let isDivider = rows[i].key == .divider
            if i == pinnedCount {
                pinnedFrame = NSRect(x: CraMetrics.rowInset, y: pinnedTop, width: inner, height: y - pinnedTop)
            }
            if isDivider {
                if case .divider(true, _)? = rows[i].eager { afterLine = true } else { afterLine = false }
                let h: CGFloat = afterLine ? 18 : 0
                rows[i].frame = NSRect(x: 0, y: y, width: width, height: h)
                y += h
                continue
            }
            if !(afterLine && i == pinnedCount + 1) { y += CraMetrics.rowSpacing }
            let inset = carded ? cardPlan.inset[i] : 0
            if carded { y += cardPlan.above[i] }
            let h: CGFloat
            if case .liveStatus(let m)? = rows[i].eager { h = LiveStatusRowView.height(m, width: inner - 2 * inset) } else { h = rows[i].height ?? CraMetrics.rowHeight }
            rows[i].frame = NSRect(x: CraMetrics.rowInset + inset, y: y, width: inner - 2 * inset, height: h)
            y += h
            if carded { y += cardPlan.below[i] }
        }
        let todayTop = rows.indices.contains(pinnedCount) ? rows[pinnedCount].frame.maxY : y
        todayFrame = NSRect(x: CraMetrics.rowInset, y: todayTop, width: inner, height: max(0, y - todayTop))
        contentBottom = y
        let height = documentHeight
        let docWidth = legacyScrollerShown ? scrollView.contentView.frame.width : width
        if document.frame.size != NSSize(width: docWidth, height: height) {
            document.frame = NSRect(x: 0, y: 0, width: docWidth, height: height)
        }
        showScrollerIfOverflowing()
    }

    /// Arc's list has a scroller only while its rows overflow (#48). AppKit's autohiding kept a legacy one for a
    /// document exactly as tall as the list, or half a point taller once the clip view rounded itself to pixels: a
    /// list of one tab showed a knob as tall as the sidebar (#1319). The list decides from its rows instead.
    private func showScrollerIfOverflowing() {
        let overflows = SidebarListHeight.overflows(contentBottom: contentBottom, visible: scrollView.contentView.bounds.height)
        if scrollView.hasVerticalScroller != overflows { scrollView.hasVerticalScroller = overflows }
    }

    /// Dia's gap (SidebarDragGap): the lifted rows leave, the rows behind them close up, and a gap as tall as what left
    /// opens at the drop's place, laid out as a row that deep, on the cards it falls in, which grow by it. A closed
    /// folder that takes the drop grows its row's box over the gap instead. The rows at rest stay for the hit test.
    /// 5 or more items fold into one stack: the gap is one row tall, and the rows at rest are the list folded where the
    /// lifted rows were, so the drop is found on the rows the list shows there.
    private func openGap(_ gap: GapPlan) {
        let atRest = rows, pinnedAtRest = pinnedCount
        restRows = rows
        restPinnedFrame = pinnedFrame
        restTodayFrame = todayFrame
        let height = SidebarDragGap.height(lifted: gap.lifted, frames: rows.map(\.frame), plan: cardPlan,
                                           spacing: CraMetrics.rowSpacing, row: CraMetrics.rowHeight, items: gap.items)
        liftedKeys = Set(gap.lifted.map { rows[$0].key })
        func lay(at place: SidebarDragGap.Place) {
            var drawn: [Row] = []
            drawn.reserveCapacity(atRest.count + 1)
            for i in SidebarDragGap.order(count: atRest.count, lifted: gap.lifted, place: place) {
                guard let i else {
                    var r = Row(key: .gap, kind: .gap, depth: place.depth)
                    r.height = height
                    drawn.append(r)
                    continue
                }
                var r = atRest[i]
                if i == place.opens { r.decor.growBox = SidebarDragGap.boxGrowth(gap: height, spacing: CraMetrics.rowSpacing) }
                drawn.append(r)
            }
            rows = drawn
            pinnedCount = rows.firstIndex { $0.key == .divider } ?? pinnedAtRest
            layoutRows()
        }
        if SidebarDragGap.folds(gap.items), let own = gap.own {
            lay(at: own)
            // The lifted rows all sit in the folded gap, so a pointer on it is over the dragged rows.
            restRows = rows.flatMap { r in
                r.key == .gap ? gap.lifted.map { i in var l = atRest[i]; l.frame = r.frame; return l } : [r]
            }
            restPinnedFrame = pinnedFrame
            restTodayFrame = todayFrame
        }
        lay(at: gap.place)
    }

    /// The rows a drop is found on: at rest while Dia's gap moves them apart.
    private var hitRows: [Row] { restRows ?? rows }

    private func placed(_ row: Row) -> NSRect { row.frame.offsetBy(dx: 0, dy: row.decor.nudge) }

    /// A row a drag lifted out shows at once when it lands back in the list.
    private func placeViews(motion: SidebarRowMotion?, fresh: [SidebarRowView], gone: [SidebarRowView], landed: Set<RowKey> = []) {
        let near = nearRows.clamped(to: rows.indices)
        for row in rows[near] where landed.contains(row.key) {
            guard let v = views[row.key] else { continue }
            v.frame = placed(row)
            v.alphaValue = 1
        }
        guard let motion else {
            for row in rows[near] { views[row.key]?.frame = placed(row) }
            gone.forEach { $0.removeFromSuperview() }
            return
        }
        let freshSet = Set(fresh.filter { !landed.contains($0.key) }.map(ObjectIdentifier.init))
        for row in rows[near] {
            guard let v = views[row.key], freshSet.contains(ObjectIdentifier(v)) else { continue }
            // Rows opening inside a folder drop in from just above; others fade in place.
            v.frame = placed(row).offsetBy(dx: 0, dy: row.depth > 0 ? -6 : 0)
            v.alphaValue = 0
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = motion.duration
            ctx.timingFunction = motion.timing
            ctx.allowsImplicitAnimation = true
            for row in rows[near] {
                guard let v = views[row.key] else { continue }
                if v.frame != placed(row) { v.animator().frame = placed(row) }
                if freshSet.contains(ObjectIdentifier(v)) { v.animator().alphaValue = 1 }
            }
            for v in gone { v.animator().alphaValue = 0 }
        } completionHandler: {
            gone.forEach { $0.removeFromSuperview() }
        }
    }

    /// The cards behind open folders (GitHub #971, Settings ▸ Tabs ▸ "Open folders on cards"): Dia's tab group card, a
    /// faint fill with a hairline edge and no shadow, a folder open inside one on a card of its own. They move with the
    /// rows, and a card comes and goes with its folder opening and closing.
    private func updateFolderCards(motion: SidebarRowMotion?, recolor: Bool, landed: Set<RowKey> = []) {
        let area = NSRect(x: CraMetrics.rowInset, y: 0, width: max(0, rowsWidth - 2 * CraMetrics.rowInset), height: 0)
        let frames = rows.map(\.frame)
        var wanted: [RowKey: (CGRect, SidebarFolderCards.Card)] = [:]
        for card in cardPlan.cards where rows.indices.contains(card.first) {
            wanted[rows[card.first].key] = (SidebarFolderCards.frame(of: card, rows: frames, area: area, indent: CraMetrics.indent), card)
        }
        CATransaction.begin()
        if let motion {
            // The rows' own move, curve and all: on ease-in-out a card set off slower than its folder's row, which eases
            // out, and trailed it whenever the list shifted (#1477).
            CATransaction.setAnimationDuration(motion.duration)
            CATransaction.setAnimationTimingFunction(motion.timing)
        } else {
            CATransaction.setDisableActions(true)
        }
        for (key, layer) in cardLayers where wanted[key] == nil {
            cardLayers[key] = nil
            cardColors[key] = nil
            // A lifted folder's card goes with it at once: the drag carries the box.
            if let motion, !liftedKeys.contains(key) {
                layer.opacity = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + motion.duration) { layer.removeFromSuperlayer() }
            } else {
                layer.removeFromSuperlayer()
            }
        }
        let dark = colors.isDark
        for (key, (frame, card)) in wanted {
            let layer: CALayer
            let color = rows[card.first].color
            if let existing = cardLayers[key] {
                layer = existing
                if recolor || cardColors[key] != color { Self.paintCard(layer, dark: dark, color: color) }
            } else {
                layer = CALayer()
                layer.zPosition = -2
                Self.paintCard(layer, dark: dark, color: color)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                // A card opens from its folder's row and grows with the rows dropping in under it; a dropped folder's
                // is there at once, with its rows.
                let opens = motion != nil && !landed.contains(key)
                let header = rows[card.first].frame.insetBy(dx: -SidebarFolderCards.pad, dy: -SidebarFolderCards.pad)
                layer.frame = opens ? NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: header.height) : frame
                layer.opacity = opens ? 0 : 1
                CATransaction.commit()
                document.layer?.addSublayer(layer)
                cardLayers[key] = layer
            }
            cardColors[key] = color
            layer.cornerRadius = card.cornerRadius
            layer.frame = frame
            layer.opacity = 1
        }
        CATransaction.commit()
    }

    /// Dia 1.58.1's own colours for an open tab group (BoostBrowser_TabUI's asset catalog, measured on a running Dia
    /// on 30 Nov 2026): TabGroupNeutralBackgroundEmphasized, white 12 % over a dark space and black 7 % over a light
    /// one, edged with TabGroupSidebarStroke, white or black 10 %, 1 pt. No shadow: Dia's card lies flat. A group's
    /// color fills it with its own tone instead. The fill is the color's box (GroupColor), neutral's too.
    static func paintCard(_ layer: CALayer, dark: Bool, color: GroupColor) {
        layer.backgroundColor = color.boxFill(dark: dark).cgColor
        layer.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.1).cgColor
        layer.borderWidth = 1
        layer.shadowOpacity = 0
    }

    /// cra://debug?folderCards=: each card as "<folder title> L<level> x,y wxh", top to bottom, with the rows' insets.
    static func debugFolderCards(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let cards = list.cardPlan.cards.sorted { $0.first < $1.first }.compactMap { card -> String? in
            guard list.rows.indices.contains(card.first), let id = list.rows[card.first].itemID,
                  let f = list.cardLayers[list.rows[card.first].key]?.frame else { return nil }
            return "\(list.store.item(id)?.title ?? "?") L\(card.level) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
        }
        let insets = list.rows.compactMap { r -> String? in
            guard let id = r.itemID, r.frame.minX > CraMetrics.rowInset else { return nil }
            return "\(list.store.item(id)?.title ?? list.store.item(id)?.tab?.savedTitle ?? "?")+\(Int(r.frame.minX - CraMetrics.rowInset))"
        }
        return (cards.isEmpty ? "none" : cards.joined(separator: " | ")) + " rows: " + (insets.isEmpty ? "none" : insets.joined(separator: ", "))
    }

    /// cra://debug?folderCardLag= (#1477): how far each card is, as drawn this frame (the layers' presentation), from where
    /// it sits against its folder's row: 0 while a card moves with its folder. The largest, in points; nil with no card.
    static func debugFolderCardLag(ui: SidebarUIState) -> CGFloat? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        var worst: CGFloat?
        for card in list.cardPlan.cards where list.rows.indices.contains(card.first) {
            let key = list.rows[card.first].key
            guard let layer = list.cardLayers[key], let row = list.views[key]?.layer else { continue }
            let drawn = (layer.presentation() ?? layer).frame.minY - (row.presentation() ?? row).frame.minY
            let lag = abs(drawn - (layer.frame.minY - row.frame.minY))
            worst = max(worst ?? 0, lag)
        }
        return worst
    }

    /// Toggle a folder through the store and read the queued layer animations before they finish.
    static func debugFolderMotion(_ folderID: UUID, rowID: UUID, ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: {
            $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor && $0.views[.item(folderID)] != nil
        }), let folder = list.views[.item(folderID)] as? FolderRowView else { return nil }
        let wasOpen = list.store.isExpanded(folderID, window: ui.windowID)
        list.store.setExpanded(folderID, !wasOpen, window: ui.windowID)
        list.sync()
        guard let row = list.views[.item(rowID)]?.layer else { return nil }
        func read(_ animation: CAAnimation?) -> String {
            guard let animation else { return "none" }
            let curve = animation.timingFunction ?? CAMediaTimingFunction(name: .default)
            var first = [Float](repeating: 0, count: 2), second = first
            curve.getControlPoint(at: 1, values: &first)
            curve.getControlPoint(at: 2, values: &second)
            return String(format: "%.0f/%.2f,%.2f,%.2f,%.2f", animation.duration * 1000,
                          first[0], first[1], second[0], second[1])
        }
        let leaving = list.document.subviews.lazy.compactMap { $0 as? SidebarRowView }.filter(\.isLeaving).count
        return "rows=\(read(row.animation(forKey: "position"))) icon=\(read(folder.debugTurnAnimation)) leaving=\(leaving)"
    }

    /// cra://debug?groupRows=: each item row of the shown list as "<title> d<depth>", top to bottom, a Tidy Tabs header with
    /// " glyph=open|closed|none", the folder glyph its row draws (#1093).
    static func debugGroupRows(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let rows = list.rows.compactMap { r -> String? in
            guard let id = r.itemID else { return nil }
            let glyph = r.kind == .groupHeader ? " glyph=\((list.views[r.key] as? GroupHeaderRowView)?.debugGlyph ?? "?")" : ""
            return "\(list.store.item(id)?.title ?? list.store.item(id)?.tab?.savedTitle ?? "?") d\(r.depth)" + glyph
        }
        return rows.isEmpty ? "none" : rows.joined(separator: ", ")
    }

    /// cra://debug?closedFolderTabs=: each closed folder and group of the shown list, top to bottom, as "<title>: <tab>
    /// shown|hidden[ loaded], …", every tab inside it with whether it has a row under the closed header and whether its
    /// page is loaded ("Show loaded tabs in closed folders", FolderPeek.shown, Discussion #1031).
    static func debugClosedFolderTabs(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let listed = Set(list.rows.compactMap(\.itemID))
        func title(_ id: UUID) -> String { list.store.item(id)?.title ?? list.store.item(id)?.tab?.savedTitle ?? "?" }
        let closed = list.rows.compactMap { r -> String? in
            guard let id = r.itemID, r.kind == .folder || r.kind == .groupHeader, !r.expanded else { return nil }
            let tabs = list.store.tabs(under: id).map { t in
                "\(title(t.id)) \(listed.contains(t.id) ? "shown" : "hidden")" + (ui.awakeTabIDs.contains(t.id) ? " loaded" : "")
            }
            return "\(title(id)): " + tabs.joined(separator: ", ")
        }
        return closed.isEmpty ? "none" : closed.joined(separator: " | ")
    }

    /// cra://debug?groupIcons=: each folder header with a view in the shown list, top to bottom, and the icon its row
    /// draws (GroupIconReadout). Only rows near the screen have views (#618).
    static func debugGroupIcons(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let icons = list.rows.compactMap { r in (list.views[r.key] as? FolderRowView)?.debugIcon }
        return icons.isEmpty ? "none" : icons.joined(separator: ", ")
    }

    /// cra://debug?folderGlyphs=: each folder header with a view in the shown list, top to bottom, its glyph as drawn
    /// (FolderRowView.debugGlyph). Only rows near the screen have views (#618).
    static func debugFolderGlyphs(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let glyphs = list.rows.compactMap { r in (list.views[r.key] as? FolderRowView)?.debugGlyph }
        return glyphs.isEmpty ? "none" : glyphs.joined(separator: ", ")
    }

    /// cra://debug?groupHeaders=: each folder and Tidy Tabs header with a view in the shown list, top to bottom, as drawn
    /// (GroupChevronView.readout). Only rows near the screen have views (#618).
    static func debugGroupHeaders(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let headers = list.rows.compactMap { r -> String? in
            switch list.views[r.key] {
            case let v as FolderRowView: return v.debugHeader
            case let v as GroupHeaderRowView: return v.debugHeader
            default: return nil
            }
        }
        return headers.isEmpty ? "none" : headers.joined(separator: " ")
    }

    /// cra://debug?groupNamesAfterHover=: each folder and Tidy Tabs header's name after the pointer came onto it and left
    /// (GroupNameHoverReadout, #1479).
    static func debugGroupNamesAfterHover(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let names = list.rows.compactMap { r -> String? in
            switch list.views[r.key] {
            case let v as FolderRowView: return v.debugNameAfterHover
            case let v as GroupHeaderRowView: return v.debugNameAfterHover
            default: return nil
            }
        }
        return names.isEmpty ? "none" : names.joined(separator: " ")
    }

    /// cra://debug?pressGroupClose=: the ✕ on the header of the folder or group called `title` in the shown list pressed.
    static func debugPressGroupClose(ui: SidebarUIState, title: String) -> String {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return "no list" }
        for r in list.rows {
            guard let id = r.itemID, list.store.item(id)?.title == title else { continue }
            switch list.views[r.key] {
            case let v as FolderRowView: return v.debugPressClose() ? "pressed" : "no close"
            case let v as GroupHeaderRowView: return v.debugPressClose() ? "pressed" : "no close"
            default: continue
            }
        }
        return "no header"
    }

    /// cra://debug?groupColorPicker=: the ring's picker open in the shown list, as "<group title> color=… recent=… ring=…
    /// x=…" (GroupColorPicker.debugReadout), or "none". `enter` types a hex in it and presses Return, `type` types one and
    /// ends the editing without Return, as the picker closing does, `recent` clicks the n-th color under Recent, each
    /// before the readout; `back` presses Back, and reads the menu it opens again as "back to <menu> at <where>"
    /// (MainWindowController.menuReadout) instead of opening it: "the right-click" when it opens where the right-click on
    /// the group's row opened its menu (SidebarRowView.menuPoint), else "<x>,<y>, the right-click at <x>,<y>|none".
    static func debugGroupColorPicker(ui: SidebarUIState, enter: String?, type: String?, recent: Int?, back: Bool) -> String {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor }),
              let open = list.colorPicker else { return "none" }
        if back {
            let rightClick = list.views[.item(open.id)]?.menuPoint
            guard let again = list.groupMenuAgain(open.id, popUp: false) else { return "back to no menu" }
            func xy(_ p: NSPoint) -> String { String(format: "%.0f,%.0f", p.x, p.y) }
            let at = again.at == rightClick ? "the right-click" : "\(xy(again.at)), the right-click at \(rightClick.map(xy) ?? "none")"
            return "back to \(MainWindowController.menuReadout(again.menu)) at \(at)"
        }
        if let enter { open.picker.debugEnter(enter) }
        if let type { open.picker.debugType(type) }
        if let recent, !open.picker.debugRecent(recent) { return "no recent \(recent)" }
        return "\(list.store.item(open.id)?.title ?? "?") \(open.picker.debugReadout)"
    }

    /// cra://debug?groupColors=: each folder and Tidy Tabs header with a view in the shown list, top to bottom, as
    /// "<title> card=<c> name=<c> chevron=<c>": the GroupColor whose tone its card, its name and its chevron are drawn
    /// in, read from the card's layer, the label and the chevron's layer; "none" for no card or no chevron, and "other"
    /// for a tone of no color (Arc's grey Tidy Tabs name); a custom color is its hex. Neutral is the card's own fill and
    /// the row's text tones. A closed folder or group adds " box=<c>", the box the pointer gives it, read with the
    /// pointer put on it, and " rest=<c|none>", the box it draws with the pointer away (TabGroupCards.Header.showsBox).
    /// Then " | tab <title> name=<own|c|other>": the first tab in a folder or group, and whether its title keeps the
    /// tone a tab's title has outside one.
    static func debugGroupColors(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let colors = list.colors, dark = colors.isDark
        // Dia's 8, then the custom colors the list draws.
        let candidates = GroupColor.dias + Set(list.rows.map(\.color).filter(\.isCustom)).sorted { $0.rawValue < $1.rawValue }
        func named(_ drawn: NSColor?, _ tone: (GroupColor) -> NSColor) -> String {
            // In Display P3, where the colors are held and drawn: several lie outside sRGB.
            guard let d = drawn?.usingColorSpace(.displayP3) else { return "none" }
            func same(_ c: NSColor) -> Bool {
                guard let c = c.usingColorSpace(.displayP3) else { return false }
                return [d.redComponent - c.redComponent, d.greenComponent - c.greenComponent, d.blueComponent - c.blueComponent,
                        d.alphaComponent - c.alphaComponent].allSatisfy { abs($0) < 0.5 / 255 }
            }
            return candidates.first { same(tone($0)) }?.rawValue ?? "other"
        }
        let headers = list.rows.compactMap { r -> String? in
            let view = list.views[r.key]
            guard let t = (view as? FolderRowView)?.debugTones ?? (view as? GroupHeaderRowView)?.debugTones else { return nil }
            let card = named(list.cardLayers[r.key]?.backgroundColor.flatMap(NSColor.init(cgColor:))) { $0.boxFill(dark: dark) }
            let name = named(t.name) { $0.titleColor(on: colors) ?? colors.textPrimary }
            let chevron = named(t.chevron) { $0.titleColor(on: colors) ?? colors.textTertiary }
            let box = t.box.map { fill in
                " box=" + named(fill) { $0.boxFill(dark: dark) } + " rest=" + named(t.rest) { $0.boxFill(dark: dark) }
            } ?? ""
            return "\(t.title) card=\(card) name=\(name) chevron=\(chevron)\(box)"
        }
        let tab = list.rows.compactMap { r -> String? in
            guard let id = r.itemID, let parent = list.store.item(id)?.parentID, list.store.item(parent)?.isFolder == true,
                  let t = (list.views[r.key] as? TabRowView)?.debugTitleTone else { return nil }
            let tone = named(t.tone) { $0.titleColor(on: colors) ?? colors.textPrimary }
            return "tab \(t.title) name=\(tone == GroupColor.neutral.rawValue ? "own" : tone)"
        }.first ?? "tab none"
        return (headers.isEmpty ? "none" : headers.joined(separator: ", ")) + " | " + tab
    }

    /// cra://debug?groupNameContrast=: each folder and Tidy Tabs header with a view and a card in the shown list, top to
    /// bottom, as "<title> name=#RRGGBB ratio=<r>": its name as the label draws it, in Display P3, and the least WCAG
    /// ratio it reaches on its card's fill laid over the space where its sidebar begins and ends (SidebarColors.grounds),
    /// which GroupColor.title makes 3 : 1 where the space allows (#1268). "ratio=none" with no space to lay it over.
    static func debugGroupNameContrast(ui: SidebarUIState) -> String? {
        guard let list = all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let headers = list.rows.compactMap { r -> String? in
            let view = list.views[r.key]
            guard let t = (view as? FolderRowView)?.debugTones ?? (view as? GroupHeaderRowView)?.debugTones,
                  let name = t.name?.displayP3,
                  let fill = list.cardLayers[r.key]?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.displayP3),
                  let box = fill.displayP3 else { return nil }
            let least = list.colors.grounds.map { GroupColor.contrast(name, $0.mixed(with: box, Double(fill.alphaComponent))) }.min()
            let hex = String(format: "#%02X%02X%02X", Int((name.r * 255).rounded()), Int((name.g * 255).rounded()), Int((name.b * 255).rounded()))
            return "\(t.title) name=\(hex) ratio=\(least.map { String(format: "%.2f", $0) } ?? "none")"
        }
        return headers.isEmpty ? "none" : headers.joined(separator: ", ")
    }

    private func updateDropChrome() {
        let fill = colors.hoverFill.cgColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        pinnedHighlight.backgroundColor = fill
        todayHighlight.backgroundColor = fill
        pinnedHighlight.frame = pinnedFrame.insetBy(dx: -2, dy: 0)
        todayHighlight.frame = todayFrame.insetBy(dx: -2, dy: 0)
        pinnedHighlight.opacity = highlightPinned ? 1 : 0
        todayHighlight.opacity = highlightToday ? 1 : 0
        if let line = dropLineSpec {
            dropLine.strokeColor = colors.textPrimary.withAlphaComponent(SidebarListMetrics.dropLineAlpha).cgColor
            let ring = SidebarListMetrics.dropRing
            let frame = NSRect(x: line.minX, y: line.y - ring / 2, width: max(ring, line.maxX - line.minX), height: ring)
            if dropLine.opacity == 0 {
                CATransaction.setDisableActions(true)
                dropLine.frame = frame
                CATransaction.setDisableActions(false)
            } else {
                dropLine.frame = frame
            }
            dropLine.path = Self.dropLinePath(width: frame.width)
            dropLine.opacity = 1
        } else {
            dropLine.opacity = 0
        }
        CATransaction.commit()
    }

    /// Arc's insertion line is AppKit's between-rows drop indicator: a hollow ring where the row's
    /// content starts, then the line (Arc 1.172.1, 2x capture, 13 Nov 2026, measured by Hritish
    /// Mahajan in #422). Tab drags and link drops (#419) share it.
    private static func dropLinePath(width: CGFloat) -> CGPath {
        let ring = SidebarListMetrics.dropRing, stroke = SidebarListMetrics.dropLineWidth
        let p = CGMutablePath()
        p.addEllipse(in: CGRect(x: stroke / 2, y: stroke / 2, width: ring - stroke, height: ring - stroke))
        p.move(to: CGPoint(x: ring, y: ring / 2))
        p.addLine(to: CGPoint(x: width, y: ring / 2))
        return p
    }

    // MARK: Scrolling

    @objc private func scrolled() {
        // Selected tab glow fades at the list's edges where the open row is now (#2102).
        for v in views.values { v.listScrolled() }
        // The room that kept the rows in place when rows left near the end (documentHeight) goes as the list scrolls up.
        fitDocumentHeight()
        if abs(scrollView.contentView.bounds.minY - materializedAt) > 120 { materialize() }
        if !scrolling {
            scrolling = true
            if let t = tipTarget { ArcTooltipController.shared.mouseExited(t) }
            tipTarget = nil
            ArcTooltipController.shared.paused = true
        }
        TabHoverCardController.shared.dismiss(in: self)
        scrollRest?.cancel()
        scrollRest = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            ArcTooltipController.shared.paused = false
            self?.scrolling = false
            self?.refreshHover()
            // The row the pointer rests on now gets its card, as it would had the pointer moved onto it.
            self?.tabHoverCard(self?.hovered)
        }
        updateHairlines(animated: true)
        updateJumpPill(animated: true)
        refreshHover()
    }

    // MARK: Jump to the open tab (Arc's disc, #1747)

    /// The selected tab's row (a split row when the tab is in one) and the item IDs whose
    /// favicons stand for it. A tab in a closed folder has no row: the folder stands in for it.
    private func selectedRow() -> (row: Row, tabs: [UUID])? {
        for row in rows where row.selected {
            guard let id = row.itemID else { continue }
            if row.kind == .tab { return (row, [id]) }
            if row.kind == .split { return (row, store.children(of: id).filter(\.isTab).map(\.id)) }
        }
        guard let id = store.selectedTabID(in: spaceID, window: ui.windowID) else { return nil }
        var parent = store.item(id)?.parentID
        while let p = parent {
            if let row = rows.first(where: { $0.key == .item(p) }) { return (row, [id]) }
            parent = store.item(p)?.parentID
        }
        return nil
    }

    /// The button shows while the selected row is wholly past an edge of the visible list, at that edge, and not
    /// while its own click scrolls the tab in (Arc's disc goes at once).
    private func updateJumpPill(animated: Bool) {
        let visible = scrollView.contentView.bounds
        var edge: SidebarJumpPill.Edge?
        var tabs: [UUID] = []
        if !jumpScrolling, let (row, ids) = selectedRow(), visible.height > 0 {
            let f = placed(row)
            if f.maxY <= visible.minY { edge = .top } else if f.minY >= visible.maxY { edge = .bottom }
            tabs = ids
        }
        // Its tip is the open tab's title (a split's first tab's).
        let title = tabs.first.flatMap { store.item($0).map(\.displayTitle) }
        jumpPill.show(edge: edge, title: title, animated: animated && window != nil)
        guard let edge else { return }
        let size = SidebarJumpPill.size
        let y = edge == .top ? SidebarJumpPill.inset : bounds.height - SidebarJumpPill.inset - size.height
        let frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: y, width: size.width, height: size.height)
        if jumpPill.frame != frame { jumpPill.frame = frame }
    }

    static func jumpToFolder(_ id: UUID, for ui: SidebarUIState, space: UUID) {
        for list in all.allObjects where list.ui === ui && list.spaceID == space {
            if let row = list.rows.first(where: { $0.key == .item(id) }) { list.scrollTo(row) }
        }
    }

    /// Testing: the jump pill's click on the focused space's list.
    /// ⌃Space's stops in the space's list, top to bottom, nil for rows the ring passes over (SidebarKeyRing, #1387).
    static func keyRingRows(ui: SidebarUIState, space: UUID) -> [SidebarKeyRing.Stop?] {
        keyRingList(ui: ui, space: space)?.rows.map(keyRingStop) ?? []
    }

    /// The ringed row scrolled into sight, the least that shows it whole, at once as Arc's moves.
    static func showKeyRing(_ stop: SidebarKeyRing.Stop, ui: SidebarUIState, space: UUID) {
        guard let l = keyRingList(ui: ui, space: space), let row = l.rows.first(where: { keyRingStop($0) == stop }) else { return }
        let clip = l.scrollView.contentView
        let shown = clip.bounds, f = l.placed(row)
        let y: CGFloat
        if f.minY < shown.minY { y = f.minY } else if f.maxY > shown.maxY { y = f.maxY - shown.height } else { return }
        clip.setBoundsOrigin(NSPoint(x: 0, y: min(max(0, y), max(0, l.document.frame.height - shown.height))))
        l.scrollView.reflectScrolledClipView(clip)
    }

    /// Scenarios (cra://debug?keyRing=, #1387): the rows that draw ⌃Space's ring, by title ("New Tab" for its row).
    static func debugKeyRing(ui: SidebarUIState, space: UUID) -> [String] {
        guard let l = keyRingList(ui: ui, space: space) else { return [] }
        return l.rows.compactMap { row -> String? in
            guard let v = l.views[row.key], v.showsKeyRing else { return nil }
            if row.key == .newTab { return L10n.tr("New Tab") }
            return row.itemID.flatMap { l.store.item($0)?.displayTitle } ?? "?"
        }
    }

    private static func keyRingList(ui: SidebarUIState, space: UUID) -> SpaceListView? {
        all.allObjects.first { $0.ui === ui && $0.spaceID == space && $0.window != nil && $0.showsNewTab }
    }

    static func jumpToSelected(for ui: SidebarUIState, space: UUID) {
        for l in all.allObjects where l.ui === ui && l.spaceID == space { l.scrollToSelected() }
    }

    /// Scenarios (cra://debug?jumpButton=…, #1747): the jump button under the pointer's states, or clicked.
    static func debugJumpButton(for ui: SidebarUIState, space: UUID, hover: Bool, press: Bool, click: Bool) -> String {
        guard let l = all.allObjects.first(where: { $0.ui === ui && $0.spaceID == space }) else { return "no list" }
        if click {
            guard !l.jumpPill.isHidden else { return "nothing to click" }
            l.jumpPill.click()
            return "clicked " + l.jumpPill.debugReadout(hover: false, press: false)
        }
        return l.jumpPill.debugReadout(hover: hover, press: press)
    }

    /// Scenarios (cra://debug?rowPoint=<id>, #743): where a real pointer goes to rest on the middle of the
    /// shown list's row for `itemID`, in top-left screen points, for scripts/scenario.sh's `click row <id> move`.
    /// Scenarios (cra://debug?clickRow=<id>): the middle of the row for that item in its window, AppKit's
    /// coordinates, for a click through the event queue; nil when the row isn't shown.
    static func debugRowWindowPoint(_ itemID: UUID, ui: SidebarUIState) -> (NSPoint, NSWindow)? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor else { continue }
            return (row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil), w)
        }
        return nil
    }

    /// Scenarios (cra://debug?splitPaneButtons=<label>, #1539): the first shown split row, hovered, as its panes in order,
    /// each "<title> <xmark|separate|none>".
    static func debugSplitPaneButtons(ui: SidebarUIState) -> [SplitCellView]? {
        for l in all.allObjects where l.ui === ui {
            guard let w = l.window, w.isVisible, !l.isHiddenOrHasHiddenAncestor else { continue }
            let splits = l.views.values.compactMap { $0 as? SplitRowView }.filter { !$0.isHiddenOrHasHiddenAncestor }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            guard let row = splits.first else { continue }
            if l.hovered !== row { l.debugHover(row) }
            w.contentView?.layoutSubtreeIfNeeded()
            return row.cells
        }
        return nil
    }

    /// Scenarios (cra://debug?sidebarRowMetrics=<label>, Discussions #637): two tabs one under the other in the
    /// shown list, as "row=<height> pitch=<top to top> corner=<the row's>", so Tab height is measured on
    /// the rows drawn, not on the constants. Nil without two such rows.
    static func debugRowMetrics(ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let w = l.window, w.isVisible, !l.isHiddenOrHasHiddenAncestor else { continue }
            let rows = l.rows
            for (a, b) in zip(rows, rows.dropFirst()) {
                guard case .item(let id) = a.key, case .item = b.key, a.parent == b.parent, b.index == a.index + 1,
                      let view = l.views[.item(id)] else { continue }
                return String(format: "row=%.0f pitch=%.0f corner=%.0f", a.frame.height, abs(b.frame.minY - a.frame.minY),
                              view.layer?.cornerRadius ?? -1)
            }
        }
        return nil
    }

    /// Scenarios (cra://debug?sidebarRowMetrics=<label>): the shown list's first tab row's title as drawn
    /// (Settings ▸ Tabs ▸ Text size), as "text=<pt>": the largest label in it, since its subtitle and badges are smaller.
    static func debugTitleSize(ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let w = l.window, w.isVisible, !l.isHiddenOrHasHiddenAncestor else { continue }
            for r in l.rows {
                guard case .item(let id) = r.key, let row = l.views[.item(id)] as? TabRowView,
                      let size = row.subviews.compactMap({ ($0 as? NSTextField)?.font?.pointSize }).max() else { continue }
                return String(format: "text=%.0f", size)
            }
        }
        return nil
    }

    /// Scenarios (cra://debug?developerRow=<label>, #1174): the shown list's first tab row in developer mode, its
    /// lines and ring (TabRowView.debugTextReadout).
    static func debugDeveloperRow(ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let w = l.window, w.isVisible, !l.isHiddenOrHasHiddenAncestor else { continue }
            for r in l.rows {
                guard case .item(let id) = r.key, let row = l.views[.item(id)] as? TabRowView, row.isDeveloperRow else { continue }
                return row.debugTextReadout
            }
        }
        return nil
    }

    /// Scenarios (cra://debug?spaceHeader=<label>): "header=shown|hidden" for the shown list's space header.
    static func debugHeader(ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let w = l.window, w.isVisible, !l.isHiddenOrHasHiddenAncestor, let h = l.header else { continue }
            return "header=" + (h.isHidden ? "hidden" : "shown")
        }
        return nil
    }

    /// `cra://debug?rowAx=<id>&label=<l>`: what accessibility reads on the row (#1084 #1085); with `action`, that custom
    /// action run first, as an assistive app runs it, or with `Press` the row pressed, as VoiceOver presses a button.
    static func debugRowAccessibility(_ itemID: UUID, action: String?, ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)] else { continue }
            if action == "Press" { _ = row.accessibilityPerformPress() }
            if let action, let a = row.accessibilityCustomActions()?.first(where: { $0.name == action }) { _ = a.handler?() }
            let actions = (row.accessibilityCustomActions() ?? []).map(\.name).joined(separator: ",")
            return "role=\(row.accessibilityRole()?.rawValue ?? "-") selected=\(row.isAccessibilitySelected()) "
                + "expanded=\(row.isAccessibilityExpanded()) actions=\(actions.isEmpty ? "-" : actions) label=\(row.accessibilityLabel() ?? "-")"
        }
        return nil
    }

    static func debugRowPoint(_ itemID: UUID, ui: SidebarUIState) -> NSPoint? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor,
                  let top = NSScreen.screens.first?.frame.maxY else { continue }
            let p = w.convertPoint(toScreen: row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil))
            return NSPoint(x: p.x, y: top - p.y)
        }
        return nil
    }

    /// cra://debug?rowLook=<id> (#831): how that item's row draws now (SidebarRowView.debugDrawnLook), nil when no list
    /// of the window shows it.
    static func debugRowLook(_ itemID: UUID, ui: SidebarUIState, includeFillCorner: Bool) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor else { continue }
            let look = row.debugDrawnLook
            return includeFillCorner ? "\(look) corner=\(row.debugDrawnFillCorner)" : look
        }
        return nil
    }

    /// cra://debug?rowShadow=<id> (#831): the shadow that item's row casts now (SidebarRowView.debugShadow), nil when no
    /// list of the window shows it.
    static func debugRowShadow(_ itemID: UUID, ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor else { continue }
            return row.debugShadow
        }
        return nil
    }

    /// Scenarios (cra://debug?splitLine=<id>, #1817): that split's row, "row=<h> line=<y>+<h> icon=<y>+<h>": its first
    /// line between panes and its first pane's site icon, in the row's points from its bottom.
    static func debugSplitLine(_ itemID: UUID, ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)] as? SplitRowView, let w = row.window, w.isVisible,
                  !row.isHiddenOrHasHiddenAncestor else { continue }
            w.contentView?.layoutSubtreeIfNeeded()
            return row.debugSplitLine
        }
        return nil
    }

    /// Scenarios (cra://debug?rowGlowFade=<id>, #2102): where that item's row's glow fades at the list's edges.
    static func debugRowGlowFade(_ itemID: UUID, ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor else { continue }
            return row.debugGlowFade
        }
        return nil
    }

    /// Scenarios (cra://debug?rowShadowFalls=<id>, #831): where that item's row casts its shadow.
    static func debugRowShadowFalls(_ itemID: UUID, ui: SidebarUIState) -> String? {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(itemID)], let w = row.window, w.isVisible, !row.isHiddenOrHasHiddenAncestor else { continue }
            return row.debugShadowFalls
        }
        return nil
    }

    /// Scenarios (cra://debug?reorder=<label>&drag=<id>&path=<row id>:<f>,…, #883): `itemID` dragged over
    /// each row in turn, `f` of the way down it, offered the place there as `dragUpdated` does. The pointer
    /// rests `hold` seconds at each step (on a clock of its own, offered again when the rest is over;
    /// SidebarSplitHold's wait unless given, 0 for a pass that doesn't stop, #942). Returns the ticks that
    /// played and each place it ended on ("none" over its own place), or nil when the row isn't shown.
    /// `apply`: the last place is then dropped on, as `performDrop` does. `keep`: the drag stays over the last place,
    /// so the list draws it (Dia's gap on cards, the line off them) until `debugDropKept`. While Dia's gap moves the
    /// rows, a step's `f` is of the row at rest, where the drop is found; a step on the gap or on an empty Pinned's
    /// Drop to Pin row (`.gap`, `.placeholder`) is `f` of the way down that row as drawn, where a pointer that aims at it is.
    static func debugReorder(_ itemID: UUID, path: [(row: RowKey, f: CGFloat)], hold: TimeInterval = SidebarSplitHold.delay,
                             apply: Bool = false, option: Bool = false, keep: Bool = false,
                             ui: SidebarUIState) -> (ticks: Int, places: [String])? {
        for l in all.allObjects where l.ui === ui {
            guard let dragged = l.views[.item(itemID)], dragged.window != nil, !dragged.isHiddenOrHasHiddenAncestor else { continue }
            let before = SidebarReorderTick.count
            // On cards, Dia's floating row as beginDrag draws it, or an open folder's whole card, so dragGap= reads the
            // fill it shows.
            floating = nil
            lineDrag = nil
            l.debugCard = nil
            let look = SidebarDragGap.look(count: ui.group(for: itemID, in: l.store).count, cards: l.store.settings.folderCards)
            if look.gap {
                let subviews = l.document.subviews.count
                let shot = l.floatingImage(of: dragged, press: NSPoint(x: dragged.bounds.midX, y: dragged.bounds.midY))
                let kept = l.document.subviews.count - subviews
                l.debugCard = shot.card.map { (shot.image, $0.probe, $0.color, $0.drawn, $0.rows, kept) }
                // The item the drag would show it in, with the frame beginDrag gives it, in the list (dragItem=).
                if floating != nil {
                    let item = NSDraggingItem(pasteboardWriter: NSPasteboardItem())
                    item.setDraggingFrame(l.document.convert(shot.frame, from: dragged), unscaled: shot.image)
                    floating?.item = item
                }
            } else if look.stack, let stacked = l.lineStack(of: dragged) {
                // Off cards, the stack beginDrag floats picked tabs as, with the frame it gives it, in the list.
                let item = NSDraggingItem(pasteboardWriter: NSPasteboardItem())
                item.setDraggingFrame(l.document.convert(stacked.frame, from: dragged), unscaled: stacked.image)
                lineDrag = LineDrag(item: item, stack: stacked, over: l)
            }
            l.dragBegan(itemID, lifts: look.gap)
            var places: [String] = []
            var clock = ProcessInfo.processInfo.systemUptime
            for step in path {
                guard let point = l.debugDragPoint(step.row, f: step.f) else { places.append("no row"); continue }
                var drop = l.resolve(dragged: itemID, at: point, now: clock)
                l.offer(drop)
                if hold > 0 {
                    clock += hold
                    drop = l.resolve(dragged: itemID, at: point, now: clock)
                    l.offer(drop)
                }
                clock += 0.05
                places.append(drop.target.map(debugPlace) ?? "none")
            }
            if keep { return (SidebarReorderTick.count - before, places) }
            if apply, let drop = ui.listDrop { l.applyDrop(drop, copying: option && l.copies(drop, operations: .copy)) }
            ui.listDrop = nil
            ui.draggingID = nil
            floating = nil
            lineDrag = nil
            l.debugCard = nil
            l.reorderHaptics = .init()
            l.splitHold = .init()
            return (SidebarReorderTick.count - before, places)
        }
        return nil
    }

    /// Scenarios: where a drag over the row of `key` is, `f` of the way down it, in the list: an item's row at rest
    /// while Dia's gap moves the rows apart; a row with no item (Dia's gap, Drop to Pin) as drawn. nil when the list
    /// does not show it.
    private func debugDragPoint(_ key: RowKey, f: CGFloat) -> NSPoint? {
        guard case .item(let id) = key else {
            return rows.first { $0.key == key }.map { NSPoint(x: $0.frame.midX, y: $0.frame.minY + $0.frame.height * f) }
        }
        if let rest = restRows?.first(where: { $0.itemID == id })?.frame {
            return NSPoint(x: rest.midX, y: rest.minY + rest.height * f)
        }
        guard let row = views[.item(id)] else { return nil }
        let y = row.isFlipped ? row.bounds.height * f : row.bounds.height * (1 - f)
        return document.convert(NSPoint(x: row.bounds.midX, y: y), from: row)
    }

    /// Scenarios (cra://debug?dragOver=<label>&drag=<id>&path=<row id>:<f>): the drag `debugReorder` kept goes on over
    /// the shown list of `ui`'s window, onto that row `f` of the way down, as AppKit brings a drag there: another
    /// window's list it leaves gets dragExited, and this window takes the dragged item from the drag, as dragUpdated
    /// does. The place it is offered ("none" over its own place), or nil when the shown list has no such row.
    static func debugDragOver(_ itemID: UUID, row: UUID, f: CGFloat, ui: SidebarUIState) -> String? {
        guard let l = shownList(ui: ui), let point = l.debugDragPoint(.item(row), f: f) else { return nil }
        for other in all.allObjects where other.ui !== ui && other.ui.listDrop != nil { other.dragExited() }
        if ui.draggingID != itemID { ui.draggingID = itemID }
        l.takeFloating()
        let drop = l.resolve(dragged: itemID, at: point)
        l.offer(drop)
        return drop.target.map(debugPlace) ?? "none"
    }

    /// How `debugSpringRest` lets go: outside the list, on the last row, or on it as soon as it blinks.
    enum SpringRelease { case outside, onLast, whileItBlinks }

    /// Scenarios (cra://debug?springRest=<label>&drag=<id>|file=<path>&path=<row id>:<f>,…[&drop=1|blink]): a sidebar row
    /// or a file from the Finder rests on each row in turn, `f` of the way down it, through the list's own dragging methods
    /// in AppKit's order (macOS 27.3): the light when the drag stops, the light again and a stronger one when the Mac's
    /// spring-loading wait is over, then the opening. For each row "stays <title>", "opens <title>" once its blink is over,
    /// "opens at once <title>" when it did not blink, or "blinks <title>" when it did not open; then the folders of the path
    /// that are open a blink after the drag. nil when the shown list has no such row.
    static func debugSpringRest(_ itemID: UUID?, file: String?, path: [(row: UUID, f: CGFloat)], release: SpringRelease, ui: SidebarUIState) async -> String? {
        guard let l = shownList(ui: ui), let window = l.window else { return nil }
        let pb = NSPasteboard(name: .init("dk.kildahl.cra.test-spring-rest"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        if let itemID, let data = try? JSONEncoder().encode(SidebarDragItem(id: itemID)) {
            pb.setData(data, forType: .craSidebarItem)
        } else if let file {
            pb.writeObjects([URL(fileURLWithPath: file) as NSURL])
        }
        let info = PageFileDrop.Info(pasteboard: pb, location: .zero, window: window, mask: [.move, .copy])
        let blink = Duration.seconds(SidebarSpring.blink + 0.1)
        // Every drag of the hook has the same sequence number.
        l.linkDrag = nil
        var steps: [String] = []
        for (i, step) in path.enumerated() {
            guard let point = l.debugDragPoint(.item(step.row), f: step.f) else { return nil }
            info.draggingLocation = l.document.convert(point, to: nil)
            _ = i == 0 ? l.document.draggingEntered(info) : l.document.draggingUpdated(info)
            var did = "stays"
            if l.document.springLoadingUpdated(info) != .disabled {
                for light: NSSpringLoadingHighlight in [.standard, .standard, .emphasized] {
                    info.springLoadingHighlight = light
                    l.document.springLoadingHighlightChanged(info)
                }
                l.document.springLoadingActivated(true, draggingInfo: info)
                did = "opens at once"
                if ui.spring.row == step.row {
                    if release != .whileItBlinks || i < path.count - 1 { try? await Task.sleep(for: blink) }
                    did = ui.spring.row == step.row ? "blinks" : "opens"
                }
                info.springLoadingHighlight = .none
            }
            l.sync()
            steps.append("\(did) \(l.store.item(step.row)?.displayTitle ?? "?")")
        }
        if release == .outside {
            l.document.springLoadingExited(info)
            l.document.draggingExited(info)
        } else {
            _ = l.document.performDragOperation(info)
        }
        l.document.draggingEnded(info)
        ui.draggingID = nil
        try? await Task.sleep(for: blink)
        let open = path.filter { l.store.item($0.row)?.isFolder == true && l.store.isExpanded($0.row, window: ui.windowID) }
        return "\(steps.joined(separator: ", ")) open=\(open.isEmpty ? "none" : open.compactMap { l.store.item($0.row)?.displayTitle }.joined(separator: ","))"
    }

    /// Scenarios (cra://debug?dragItem=<label>): the frame the kept drag's item was last given, "l<left> r<right>
    /// h<height> key=<component> space=<title> window=this|other": its edges from the left and right of the list that
    /// gave it, the image component it shows it in, and that list's space and window, `ui`'s or another. Off cards,
    /// picked tabs' stack adds " stack=<count> cards=<cards behind the row> badge=<red|clear|other> [title="<words>"]",
    /// as dragGap= reads it on cards. "none" with no floating row: off cards with one item, or an open folder's whole
    /// card.
    static func debugDragItem(ui: SidebarUIState) -> String {
        func frame(_ item: NSDraggingItem, _ l: SpaceListView) -> String {
            let f = item.draggingFrame
            let key = (item.imageComponents ?? []).map(\.key.rawValue).joined(separator: "+")
            return String(format: "l%g r%g h%g", Double(f.minX), Double(l.rowsWidth - f.maxX), Double(f.height))
                + " key=\(key) space=\(l.store.space(l.spaceID)?.title ?? "?") window=\(l.ui === ui ? "this" : "other")"
        }
        if floating == nil, let line = lineDrag, let l = line.over {
            let s = line.stack
            let seen = l.debugPixel(s.image, at: CGPoint(x: s.stack.badge.minX - s.frame.minX + 3, y: s.stack.badge.midY - s.frame.minY))
            return frame(line.item, l) + " stack=\(s.count) cards=\(s.stack.cards.count) badge="
                + debugMatch(seen, NSColor.systemRed, named: "red") + (s.title.map { " title=\"\($0)\"" } ?? "")
        }
        guard let drag = floating, let item = drag.item, let l = drag.over else { return "none" }
        return frame(item, l)
    }

    /// Scenarios (cra://debug?dragDrop=): the drag `debugReorder` kept over the list let go there, as `performDrop` does;
    /// the place it landed on, "none" where it stayed, or "nothing kept".
    static func debugDropKept(ui: SidebarUIState) -> String {
        guard let drop = ui.listDrop, ui.draggingID != nil,
              let l = shownList(ui: ui)
                ?? all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return "nothing kept" }
        ui.listDrop = nil
        l.letGo(drop)
        // The drag ends in the window it began in too (dragOver= took it to another one), as dragEnded ends it there.
        for other in all.allObjects where other.ui.draggingID != nil { other.ui.draggingID = nil }
        floating = nil
        lineDrag = nil
        l.debugCard = nil
        l.reorderHaptics = .init()
        l.splitHold = .init()
        return drop.target.map(debugPlace) ?? "none"
    }

    /// Scenarios (cra://debug?dragGap=): Dia's gap in the shown list as drawn, "gap <pitch>|pin box d<depth> after <row>
    /// before <row> moved=<row><dy>,… [box=<folder> <height> <color> slide=<s>] float=l<left> r<right> h<height> [fill=<fill>
    /// [stack=<count> cards=<cards> badge=<badge> [title="<words>"]] [key=<key>|rows=<drawn>/<rows> kept=<views>]]
    /// line=none", where pitch is the gap with the space above it, "pin box" in its place an empty Pinned's Drop to Pin
    /// that takes the drop with no gap, and moved lists the rows drawn away from their place at rest; box is a closed
    /// folder's box grown over the gap, the GroupColor its fill is drawn in ("other" for none of its own) and how long
    /// its last change of height slid; float is where Dia's floating row floats at the gap's level, its edges from the
    /// list's left and right and its height, and the fill its image shows there, with picked tabs' stack
    /// (debugFloatingFill), while the drag has one, with the image component the drag shows it in once it took another
    /// level (debugFloatingKey). An open folder's whole card adds how many of the card's rows, its folder's row too, it
    /// drew of all of them, and how many views drawing them left in the list (0: a row with no view near the screen got
    /// one for the picture alone). "none line=shown|none" with no gap.
    /// Scenarios (cra://debug?dragRest=, #1760): under a kept drag, the rows drawn off their place either side of Arc's
    /// line ("A-3,B+3", or none) and the row that has the hover (its title, or none).
    static func debugDragRest(ui: SidebarUIState) -> String? {
        guard let l = shownList(ui: ui)
                ?? all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        func title(_ r: Row) -> String { r.itemID.flatMap { l.store.item($0) }.map { $0.title ?? $0.tab?.savedTitle ?? "?" } ?? "?" }
        let nudged = l.rows.filter { $0.itemID != nil && $0.decor.nudge != 0 }
            .map { title($0) + String(format: "%+g", Double($0.decor.nudge)) }
        let hover = l.hovered.flatMap { h in l.rows.first { l.views[$0.key] === h } }.map(title) ?? "none"
        return "nudged=\(nudged.isEmpty ? "none" : nudged.joined(separator: ",")) hover=\(hover)"
    }

    static func debugDragGap(ui: SidebarUIState) -> String? {
        guard let l = shownList(ui: ui)
                ?? all.allObjects.first(where: { $0.ui === ui && $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor })
        else { return nil }
        let line = l.dropLineSpec != nil && l.dropLine.opacity > 0 ? "shown" : "none"
        guard let rest = l.restRows, let g = l.dropRoom else { return "none line=\(line)" }
        func title(_ r: Row) -> String { r.itemID.flatMap { l.store.item($0) }.map { $0.title ?? $0.tab?.savedTitle ?? "?" } ?? "?" }
        let gap = l.rows[g]
        let above = l.rows[..<g].last { $0.itemID != nil }.map(title) ?? "top"
        let below = l.rows[(g + 1)...].first { $0.itemID != nil }.map(title) ?? "end"
        let at = Dictionary(rest.map { ($0.key, $0.frame.minY) }, uniquingKeysWith: { a, _ in a })
        let moved = l.rows.compactMap { r -> String? in
            guard r.itemID != nil, let y = at[r.key], r.frame.minY != y else { return nil }
            return title(r) + String(format: "%+g", Double(r.frame.minY - y))
        }
        let dark = l.colors.isDark
        func same(_ a: NSColor?, _ b: NSColor) -> Bool {
            guard let a = a?.usingColorSpace(.displayP3), let b = b.usingColorSpace(.displayP3) else { return false }
            return [a.redComponent - b.redComponent, a.greenComponent - b.greenComponent, a.blueComponent - b.blueComponent,
                    a.alphaComponent - b.alphaComponent].allSatisfy { abs($0) < 0.5 / 255 }
        }
        let box = l.rows.first { $0.decor.growBox > 0 }.flatMap { r in
            l.views[r.key].flatMap { v in
                v.debugBoxHeight.map { h in
                    let color = same(v.debugBoxFill, v.boxColor.boxFill(dark: dark)) ? v.boxColor.rawValue : "other"
                    return " box=\(title(r)) \(Int(h)) \(color) slide=" + String(format: "%g", v.debugBoxSlide)
                }
            }
        } ?? ""
        let float = l.floatingLevel(pointerY: 0).map { f -> String in
            let fill: String
            if let row = floating?.row {
                fill = " fill=" + l.debugFloatingFill(row, level: f) + l.debugFloatingKey(row)
            } else if let card = l.debugCard {
                fill = " fill=" + l.debugFill(card.image, at: card.probe, header: true, color: card.color)
                    + " rows=\(card.drawn)/\(card.rows) kept=\(card.kept)"
            } else {
                fill = ""
            }
            return " float=l" + String(format: "%g r%g h%g", Double(f.frame.minX), Double(l.rowsWidth - f.frame.maxX), Double(f.frame.height))
                + fill
        } ?? ""
        let room = gap.key == .gap ? "gap \(Int(gap.frame.height + CraMetrics.rowSpacing))" : "pin box"
        return "\(room) d\(gap.depth) after \(above) before \(below) "
            + "moved=\(moved.isEmpty ? "none" : moved.joined(separator: ","))\(box)\(float) line=\(line)"
    }

    /// cra://debug?dragGap=: the fill the floating row's image shows at `level`, read from the image as drawn, 2 pt
    /// under the row's top edge in its middle, where the row draws nothing over the fill: "selected" for the open tab's
    /// look, the GroupColor of a folder's or group's box, "clear", "other", or "unshot" when the row was not drawn at
    /// that level's width. Picked tabs' stack adds " stack=<count> cards=<cards behind the row> badge=<red|clear|other>",
    /// the badge read from the image 3 pt in from its left end, where its digits leave the fill, and ` title="<words>"`,
    /// the words the row was drawn with in its title's place (SidebarDragGap.stackTitle).
    private func debugFloatingFill(_ f: FloatingRow, level: (frame: CGRect, depth: Int)) -> String {
        guard let image = floatingRowImage(f, width: level.frame.width, depth: level.depth) else { return "unshot" }
        let stack = Self.floatingStack(f, width: level.frame.width)
        // The row's top left in the image: a stack's badge reaches above it.
        let top = CGPoint(x: -(stack?.frame.minX ?? 0), y: -(stack?.frame.minY ?? 0))
        let fill = debugFill(image, at: CGPoint(x: top.x + level.frame.width / 2, y: top.y + 2), header: f.header, color: f.color)
        guard let stack else { return fill }
        let seen = debugPixel(image, at: CGPoint(x: top.x + stack.badge.minX + 3, y: top.y + stack.badge.midY))
        return fill + " stack=\(f.count) cards=\(stack.cards.count) badge=" + Self.debugMatch(seen, NSColor.systemRed, named: "red")
            + (f.title.map { " title=\"\($0)\"" } ?? "")
    }

    /// The fill a floating image shows at `probe`, in points from its top left: "selected" for the open tab's look, the
    /// GroupColor of a folder's or group's box (`header`), "clear" or "other".
    private func debugFill(_ image: NSImage, at probe: CGPoint, header: Bool, color: GroupColor) -> String {
        let fill = Self.floatingFill(header: header, color: color, dark: colors.isDark, selected: colors.selectedFill)
        return Self.debugMatch(debugPixel(image, at: probe), fill, alpha: SidebarDragGap.opacity, named: header ? color.rawValue : "selected")
    }

    /// The pixel an image shows at `probe`, in points from its top left: premultiplied red, green, blue and alpha, 0 to
    /// 255, in Display P3. nil off the image.
    private func debugPixel(_ image: NSImage, at probe: CGPoint) -> [Int]? {
        let w = Int(image.size.width.rounded(.up)), h = Int(image.size.height.rounded(.up))
        let x = Int(probe.x), y = Int(probe.y)
        guard w > 0, h > 4, (0..<w).contains(x), (0..<h).contains(y), let space = CGColorSpace(name: CGColorSpace.displayP3),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        // The bitmap's first row is the image's top.
        let pixel = data.assumingMemoryBound(to: UInt8.self) + y * 4 * w + x * 4
        return (0..<4).map { Int(pixel[$0]) }
    }

    /// `name` when the pixel `seen` is `color` drawn at `alpha`, "clear" when it is empty, else "other".
    private static func debugMatch(_ seen: [Int]?, _ color: NSColor, alpha: CGFloat = 1, named name: String) -> String {
        guard let seen else { return "other" }
        guard seen[3] > 0 else { return "clear" }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3),
              let c = color.cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count == 4
        else { return "other" }
        let a = c[3] * alpha
        let want = [c[0] * a, c[1] * a, c[2] * a, a].map { Int(($0 * 255).rounded()) }
        return zip(seen, want).allSatisfy { abs($0 - $1) <= 2 } ? name : "other"
    }

    /// cra://debug?dragGap=: " key=<key>" once the gap took the floating row to another level, the image component a
    /// drag's item shows it in after refloat: Cra's own "row", which keeps its size, or AppKit's "icon", which AppKit
    /// shrinks to 200 pt. Empty while the gap's level is the one the row began at.
    private func debugFloatingKey(_ f: FloatingRow) -> String {
        let item = NSDraggingItem(pasteboardWriter: NSPasteboardItem())
        var start = f
        start.level = f.began
        guard refloat(item, start, pointerY: 0) != nil else { return "" }
        return " key=" + (item.imageComponents ?? []).map(\.key.rawValue).joined(separator: "+")
    }

    private static func debugPlace(_ t: SidebarListDrop.Target) -> String {
        switch t {
        case .insert(_, let index): "insert \(index)"
        case .split: "split"
        case .into: "into"
        }
    }

    /// Tests without the pointer (cra://debug?folderPreview=<id>): the folder's or group's preview as if hovered.
    static func debugFolderPreview(_ folderID: UUID, ui: SidebarUIState) {
        for l in all.allObjects where l.ui === ui {
            guard let row = l.views[.item(folderID)] else { continue }
            FolderPreviewController.shared.debugOpen(folderID, row: row, list: l)
        }
    }

    /// Scenarios (cra://debug?folderPreviewRest=<id>): the pointer coming to rest on the folder's row.
    static func debugRest(on folderID: UUID, ui: SidebarUIState) {
        for l in all.allObjects where l.ui === ui {
            if let row = l.views[.item(folderID)] { l.debugHover(row, restForCard: true) }
        }
    }

    /// Arc's Change Icon… on a split (#600): the Emoji / Icon picker under the row's icon.
    func showSplitIconPicker(_ id: UUID) {
        guard let row = views[.item(id)] as? SplitRowView, let split = store.item(id)?.split,
              let content = row.window?.contentView else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let store = self.store
        let set: (SpaceIcon) -> Void = { [weak popover] icon in
            store.setSplitIcon(id, icon)
            popover?.performClose(nil)
        }
        let picker = SpaceIconPicker(current: split.emoji ?? "", currentSymbol: split.symbol, showsImage: false,
                                     onPick: { set(.emoji($0)) }, onPickSymbol: { set(.symbol($0)) }, onRemove: { set(.none) })
        let host = NSHostingController(rootView: picker)
        host.sizingOptions = []
        host.preferredContentSize = picker.size
        popover.contentViewController = host
        popover.contentSize = host.preferredContentSize
        // A split showing its panes has no icon yet: the arrow points at the row's start, as Arc's does.
        let rect = row.model?.named == true ? row.iconRect : NSRect(x: CraMetrics.rowLeading, y: 0, width: CraMetrics.favicon, height: row.bounds.height)
        popover.show(relativeTo: row.convert(rect, to: content), of: content, preferredEdge: content.isFlipped ? .maxY : .minY)
    }

    /// Change Icon… on a tab's row (#640): the picker under the row's icon.
    func showTabIconPicker(_ id: UUID) {
        guard let row = views[.item(id)] else { return }
        let rect = NSRect(x: CraMetrics.rowLeading, y: 0, width: CraMetrics.favicon, height: row.bounds.height)
        TabIconPicker.show(for: id, store: store, favicons: favicons, anchor: row, rect: rect)
    }

    /// Change Icon… on a group on Open folders on cards: a tab's Emoji | Icon picker under the group's icon, its
    /// pick the group's icon (GroupIcon).
    func showGroupIconPicker(_ id: UUID) {
        guard let row = views[.item(id)] as? FolderRowView else { return }
        TabIconPicker.show(for: id, store: store, favicons: favicons, anchor: row, rect: row.iconRect)
    }

    /// Change Icon… on a folder that shows Arc's glyph: Arc's folder picker with the search, or under More folder icons a
    /// tab's Emoji | Icon picker with Inside Folder | Replace Folder (FolderIconPicker.showMore).
    func showFolderIconPicker(_ id: UUID) {
        guard let row = views[.item(id)] as? FolderRowView, let item = store.item(id) else { return }
        if store.settings.moreFolderIcons {
            return FolderIconPicker.showMore(for: id, store: store, anchor: row, rect: row.iconRect)
        }
        FolderIconPicker.show(current: item.folderIconPick, anchor: row, rect: row.iconRect) { [store] pick in
            store.setFolderIconPick(pick, for: id)
        }
    }

    /// The ring after Dia's 8 swatches in a group's menu, on Open folders on cards: the picker beside the group's row,
    /// opened on the color the group draws (GroupColorPicker). A color picked there is the group's own and goes first
    /// under Recent (SidebarStore.pickGroupColor). It stays open while the color panel of its More Colors… is used, and
    /// closes on a click in the window; Back closes it and opens the group's menu again (groupMenuAgain). A tab's Tab Color
    /// (#2178) opens the same picker on the tab's own colour, never its folder's.
    func showGroupColorPicker(_ id: UUID) {
        guard let row = views[.item(id)], row.window != nil else { return }
        colorPicker?.popover.close()
        let store = self.store
        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.delegate = self
        // Tabs share the picker and its recent colors, but never inherit a folder's color.
        let tab = store.item(id)?.isTab == true
        let start = tab ? (store.item(id)?.tabColor ?? .neutral) : GroupColor.drawn(id, cards: true, item: store.item)
        let picker = GroupColorPicker(start: start.swatch(dark: colors.isDark),
                                      state: { (tab ? store.item(id)?.tabColor : store.item(id)?.groupColor, store.settings.recentGroupColors) },
                                      pick: { color in
                                          if tab { store.setTabColor(color, for: id) }
                                          else { store.pickGroupColor(color, for: id) }
                                      },
                                      back: { [weak self] in self?.groupMenuAgain(id) },
                                      resized: { [weak popover] in popover?.contentSize = $0 })
        let host = NSViewController()
        host.view = picker
        popover.contentViewController = host
        popover.contentSize = picker.frame.size
        popover.show(relativeTo: row.bounds, of: row, preferredEdge: .maxX)
        // The popover gives its first field, the hex, the focus with its text selected, which reads as a selection.
        // Nothing has the focus until the hex field is clicked.
        picker.window?.makeFirstResponder(nil)
        colorPicker = (popover, picker, id, row.menuPoint)
    }

    /// The picker's Back: it closes, and the group's menu opens again where the right-click opened it, so it comes back
    /// in its place; at the row's start when that point is not known. Returns that menu and its point; `popUp` false only
    /// builds it, for cra://debug?groupColorPicker=.
    @discardableResult
    private func groupMenuAgain(_ id: UUID, popUp: Bool = true) -> (menu: NSMenu, at: NSPoint)? {
        let menuAt = colorPicker?.menuAt
        colorPicker?.popover.close()
        colorPicker = nil
        guard let row = views[.item(id)] else { return nil }
        let point = menuAt ?? NSPoint(x: row.bounds.minX + CraMetrics.rowLeading, y: row.bounds.midY)
        guard let menu = row.contextMenu(at: point) else { return nil }
        // Once the popover has closed, so the menu does not open under it.
        if popUp { DispatchQueue.main.async { menu.popUp(positioning: nil, at: point, in: row) } }
        return (menu, point)
    }

    /// Scrolls the selected tab to the middle of the list (as far as the list allows).
    private func scrollToSelected() {
        guard let (row, _) = selectedRow() else { return }
        // Arc's jump scrolls in 0.2 s (#1747), with the button gone until the scroll ends.
        jumpScrolling = true
        scrollTo(row, duration: SidebarJumpButton.scrollDuration) { [weak self] in
            self?.jumpScrolling = false
            self?.updateJumpPill(animated: true)
        }
    }

    private func scrollTo(_ row: Row, duration: TimeInterval = 0.45, done: (() -> Void)? = nil) {
        let clip = scrollView.contentView
        let visible = clip.bounds
        let f = placed(row)
        let y = min(max(0, f.midY - visible.height / 2), max(0, document.frame.height - visible.height))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.scrollView.reflectScrolledClipView(clip)
                done?()
            }
        }
    }

    /// Arc 1.170 draws a full-width 1 pt hairline (~5% black over the light theme) at an edge of
    /// the list only while rows are hidden past it, fading over ~0.25 s.
    private func updateHairlines(animated: Bool) {
        let clip = scrollView.contentView.bounds
        let hidden = SidebarListHeight.hidesRows(contentBottom: contentBottom, visible: clip.height, shownTop: clip.minY)
        let state = (top: hidden.above, bottom: hidden.below)
        let color = (colors.isDark ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.05)).cgColor
        topHairline.layer?.backgroundColor = color
        bottomHairline.layer?.backgroundColor = color
        guard state != hairlineState || !animated else { return }
        hairlineState = state
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.25 : 0
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            topHairline.animator().alphaValue = state.top ? 1 : 0
            bottomHairline.animator().alphaValue = state.bottom ? 1 : 0
        }
    }

    /// A new folder starts renaming at the top of pinned, maybe scrolled away.
    private func scrollToRenaming() {
        let id = ui.renamingID
        defer { lastRenaming = id }
        guard let id, id != lastRenaming, let row = rows.first(where: { $0.key == .item(id) }) else { return }
        let clip = scrollView.contentView
        let visible = clip.bounds
        guard row.frame.minY < visible.minY || row.frame.maxY > visible.maxY else { return }
        let y = min(max(0, row.frame.midY - visible.height / 2), max(0, document.frame.height - visible.height))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = SidebarListMetrics.timing
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        }
    }

    /// The row standing for what is open: the ⌘T bar's New Tab row, else the selected tab's
    /// row or its split's. A tab in a closed folder has none (Arc leaves the list alone then).
    private func activeRowKey() -> RowKey? {
        if ui.newTabPlaceholderActive, rows.contains(where: { row in
            if case .newTab(true, _)? = row.eager { return true }
            return false
        }) { return .newTab }
        return rows.first { $0.selected && ($0.kind == .tab || $0.kind == .split) }?.key
    }

    /// cra://debug?selectionGlide: what the last change of the open tab's row drew, "glide <ms>/<curve> dy=<points the fill
    /// came from, negative above>" or "jump".
    private(set) var debugLastGlide = "none"

    /// Selected tab glow's glide (CraCore SelectionGlide): the open tab changed from one tab row to another, and the new
    /// row's fill slides in from where the old one's shows, mid-glide or at rest.
    private func glideSelection(motion: SidebarRowMotion?, glow: SelectedTabGlow) {
        let active = activeRowKey()
        guard active != lastActive else { return }
        let old = lastActive.flatMap { views[$0] }
        let oldShown = old.map { $0.convert($0.shownFillRect, to: document) }
        old?.stopGlide()
        glowSpill?.stopGlide()
        guard let active, let new = views[active] as? TabRowView else { return }
        new.stopGlide()
        let moment = SelectionGlide.Moment(
            glow: glow, from: old is TabRowView ? oldShown : nil,
            to: new.convert(new.shownFillRect, to: document), shown: scrollView.contentView.bounds,
            rowGlass: !new.canGlide, dragging: ui.listDrop != nil || !liftedKeys.isEmpty, paging: ui.spaceSwipe != 0,
            listMoving: motion != nil, reduceMotion: ReduceMotion.isOn)
        guard window != nil, let from = SelectionGlide.start(moment) else {
            debugLastGlide = "jump"
            return
        }
        let slide = new.glide(from: new.convert(from, from: document))
        if glowSpill?.row === new { glowSpill?.glide(slide) }
        let c = SelectionGlide.controlPoints
        debugLastGlide = String(format: "glide %.0f/%.2f,%.2f,%.2f,%.2f dy=%.0f", SelectionGlide.duration * 1000,
                                c.x1, c.y1, c.x2, c.y2, from.midY - moment.to.midY)
    }

    static func debugSelectionGlide(ui: SidebarUIState) -> String? { shownList(ui: ui)?.debugLastGlide }

    /// A tab made behind the page (a ⌘-click, a middle click, ⌘Return in the command bar): the shown list brings its row,
    /// or its closed group's, into view at its next build, and the selection stays, as Arc 1.177 and Dia 1.61 do
    /// (SidebarReveal).
    static func showOpenedTab(_ id: UUID, ui: SidebarUIState) {
        guard let list = shownList(ui: ui) else { return }
        list.openedBehind = id
        list.scheduleSync()
    }

    /// Arc 1.171 (1 Nov 2026) brings whatever becomes active into view, whatever made it so: ⌘T's
    /// New Tab row, the tab a commit opens, the tab Escape goes back to, Next Tab, a tab picked
    /// anywhere. Arc 1.177 does the same for a tab made behind the page (showOpenedTab). It scrolls
    /// as little as shows the whole row, which lands on the top or bottom edge, and not at all when
    /// the row already shows, so a scroll by hand stays put (SidebarReveal).
    private func revealActiveRow() {
        let active = activeRowKey()
        let opened = openedBehind.flatMap { id in
            SidebarReveal.shownItem(for: id, parent: { store.item($0)?.parentID },
                                    hasRow: { item in rows.contains { $0.key == .item(item) } })
        }
        defer {
            lastActive = active
            openedBehind = nil
        }
        guard showsNewTab,
              let key = SidebarReveal.row(active: active, lastActive: lastActive, openedBehind: opened.map(RowKey.item),
                                          dragging: ui.listDrop != nil),
              let row = rows.first(where: { $0.key == key }) else { return }
        let clip = scrollView.contentView
        let visible = clip.bounds
        guard let y = SidebarReveal.origin(top: row.frame.minY, bottom: row.frame.maxY, shownTop: visible.minY,
                                           shownHeight: visible.height, documentHeight: document.frame.height) else { return }
        guard window != nil else {
            clip.setBoundsOrigin(NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SidebarListMetrics.duration
            ctx.timingFunction = SidebarListMetrics.timing
            clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.scrollView.reflectScrolledClipView(clip) }
        }
    }

    // MARK: Hover

    func pointerMoved(_ event: NSEvent?) {
        guard !Self.hasDebugPointer else { return }
        hoverAt(event?.locationInWindow)
    }

    // tabHoverCardRow rests at one point in the test window until the next card command.
    // A rebuild can move a different row under that point.
    private static weak var debugCardList: SpaceListView?
    private static var debugCardPoint = NSPoint.zero

    static var hasDebugPointer: Bool { debugCardList != nil }
    static func endCardRest() { debugCardList = nil }

    fileprivate func refreshHover() {
        guard let w = window else { return }
        if Self.hasDebugPointer {
            hoverAt(Self.debugCardList === self && w.isVisible ? Self.debugCardPoint : nil)
            return
        }
        let p = w.mouseLocationOutsideOfEventStream
        let inside = document.shownRect.contains(document.convert(p, from: nil)) && w.isVisible
        hoverAt(inside && document.isMouseInside ? p : nil)
    }

    /// Scenarios (cra://debug?hover=): `row` takes the hover as if the pointer were on its middle.
    /// A background card scenario holds that point through a sync. Other hovers last until the next move or sync.
    func debugHover(_ row: SidebarRowView, restForCard: Bool = false) {
        let point = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        // Opening a window can briefly activate even a background test instance.
        if restForCard, HitchMonitor.background {
            Self.debugCardList = self
            Self.debugCardPoint = point
            // Crossing windows leaves the other list even when neither window has rebuilt.
            for list in Self.all.allObjects where list !== self && list.hovered != nil { list.hoverAt(nil) }
        }
        hoverAt(point)
    }

    // A press in the foreground app doesn't belong to the scenario's pointer.
    private var isButtonDown: Bool { !Self.hasDebugPointer && NSEvent.pressedMouseButtons != 0 }

    /// Scenarios (cra://debug?pointerOn=): the title of the hovered tab row, or "none" (#527).
    var debugHoveredTitle: String {
        guard let h = hovered else { return "none" }
        return (h as? TabRowView)?.text ?? "\(type(of: h))"
    }

    /// Scenarios (cra://debug?tabHoverCardRow=): whether the list handed `row` to Arc's tip controller, whose name tip then
    /// waits for the pointer to rest. A background copy never shows that tip: the controller checks the real pointer.
    func debugAsksTip(for row: SidebarRowView) -> Bool { tipTarget === row }

    /// Recrossing the same row after a cancelled swipe must begin a fresh preview hover.
    func clearFolderPreviewHover() {
        guard hovered?.previewFolderID != nil else { return }
        hovered?.isHovered = false
        hovered = nil
    }

    private func hoverAt(_ windowPoint: NSPoint?) {
        var target: SidebarRowView?
        var local = NSPoint.zero
        // A swipe slides the strip under the pointer: no hover until it settles. Nor under a list hung over the
        // tabs (Library's downloads): its rows, not the tabs under them, are what the pointer is on (#770).
        // Nor under a drag: the rows hold still, as Arc's do, and none shows its ✕ (SidebarDragStill, #1760).
        // The Spaces page uses this same list inside each card. Only the visible copy owns the hover.
        let visiblePage = showsNewTab ? ui.libraryPage == nil : ui.libraryPage == .spaces
        if let wp = windowPoint, ui.spaceSwipe == 0, !ui.spaceSwipeTracking, ui.libraryReveal == nil, visiblePage,
           SidebarDragStill.hovers(dragging: ui.draggingID != nil || ui.listDrop != nil),
           let window, isUncovered(atScreenPoint: window.convertPoint(toScreen: wp)) {
            let p = document.convert(wp, from: nil)
            if document.shownRect.contains(p), let row = rows.first(where: { placed($0).contains(p) }), let v = views[row.key] {
                target = v
                local = v.convert(wp, from: nil)
            }
        }
        if hovered !== target {
            hovered?.isHovered = false
            hovered = target
            target?.isHovered = true
            FolderPreviewController.shared.hover(target, in: self)
            tabPreviewHover(target)
            tabHoverCard(target)
        }
        target?.hoverMoved(to: local)
        // A pinned tab with a Previews card shows the card instead of its name, as a favorite does; so does a tab with
        // Dia's card, while it is up or on its way.
        let tip = scrolling || (target != nil && (target === previewRow || target === TabHoverCardController.shared.row))
            ? nil : target?.tooltipTarget(at: local)
        if let old = tipTarget, old !== tip { ArcTooltipController.shared.mouseExited(old) }
        tipTarget = tip
        if let tip { ArcTooltipController.shared.mouseMoved(in: tip) }
    }

    /// The pinned tab whose Previews card is up or on its way.
    private weak var previewRow: TabRowView?

    /// Arc's Previews on a pinned tab ("Hover your mouse over an Arc Folder, Pinned, or Favorited
    /// tab"): Gmail, Calendar or a site's recent pages (CraCore SidebarTabPreview), right of the
    /// sidebar, not on the open tab.
    private func tabPreviewHover(_ row: SidebarRowView?) {
        if let old = previewRow, old !== row {
            FavoritePreviewCard.shared.leave(old)
            previewRow = nil
        }
        guard let tab = row as? TabRowView, tab !== previewRow, let m = tab.model, m.pinned, !m.selected, !m.editing,
              ui.draggingID == nil, !isButtonDown, let tabURL = store.item(m.id)?.tab?.url else { return }
        let item = LiveFolderManager.shared.pullRequestItem(for: m.id)
        let url = item?.url ?? tabURL
        guard let kind = SidebarTabPreview.kind(for: url, settings: store.settings),
              kind != .pullRequest || item != nil else { return }
        previewRow = tab
        let id = m.id
        FavoritePreviewCard.shared.hover(tab, target: .sidebarTab(
            id, url: url, store: store, favicons: favicons, beside: self,
            open: { [weak self] u in
                guard let self else { return }
                self.store.selectTab(id, window: self.ui.windowID)
                (self.window?.windowController as? MainWindowController)?.loadInSelectedTab(u)
            },
            openNewTab: { [weak self] u in self?.actions.openURL(u) }))
    }

    /// Dia's card beside a resting tab (Settings ▸ Tabs ▸ "Tab card on hover", CraCore TabHoverCard): any tab row, the
    /// open one too, unless the row gets a Previews card. Called after tabPreviewHover, which sets previewRow.
    private func tabHoverCard(_ row: SidebarRowView?) {
        let tab = (row as? TabRowView).flatMap { tabHoverCardOpens($0) ? $0 : nil }
        TabHoverCardController.shared.hover(tab, list: self)
    }

    /// Whether `tab`'s card may open now (TabHoverCard.opens). Asked when the hovered row changes, again when the row's
    /// rename begins or ends, and right before a card that waited for the rest shows: a rename from the keyboard, a drag
    /// or a pick can come while the pointer stays on the row. Off, the row's facts aren't even read. On, only what the
    /// row's own model and the list hold: this runs on every change of the hovered row. The buttons' facts wait for the
    /// card to show (tabHoverCardTab).
    func tabHoverCardOpens(_ tab: TabRowView) -> Bool {
        let setting = store.settings.tabHoverCard
        guard setting, let m = tab.model else { return false }
        return TabHoverCard.opens(setting: setting, row: TabHoverCard.Row(
            renaming: m.editing, dragging: ui.draggingID != nil, buttonDown: isButtonDown,
            scrolling: scrolling, picks: closeGroup(for: m.id).count, previewCard: tab === previewRow))
    }

    /// A tab row's rename began or ended, as Rename Tab does from the keyboard while the pointer rests on the row, so the
    /// hovered row stays the same. A rename takes the row: its card, up or on its way, goes at once, not through the grace,
    /// which would leave it beside the field. Then the hovered row's card is asked for again, so it comes back once the
    /// rename ends.
    func tabRowRenameChanged(_ row: TabRowView) {
        if row.model?.editing == true { TabHoverCardController.shared.cancel(row) }
        if hovered === row { tabHoverCard(row) }
    }

    /// What a tab row's card decides its buttons from, read once as the card shows. Where the tab lives is the store's
    /// answer, as ⌘D's and Add to Favorites' are. Split and the open tab follow the tab menu's rule (SidebarMenus.tab). Ask
    /// on Page shows where ⌘F would ask, and as syncAskOnPage does, the model is asked for only while the setting is on,
    /// the cached status before the system's.
    func tabHoverCardTab(_ tab: TabRowView) -> TabHoverCard.Tab? {
        guard let m = tab.model else { return nil }
        let space = store.spaceID(ofItem: m.id)
        let ask = store.settings.askOnPage
        return TabHoverCard.Tab(
            pinned: store.isPinned(m.id),
            open: store.isSelected(m.id, window: ui.windowID),
            canSplit: store.selectedTabID(window: ui.windowID) != nil && space == store.focusedSpaceID(window: ui.windowID),
            blank: store.isBlank(space: space), askOnPage: ask,
            appleIntelligence: ask && TidyTabsService.shared.modelAvailable && AskOnPageLocalModel.isAvailable)
    }

    // MARK: Clicks

    /// The tab whose sidebar row or Favorite tile is under a mouse event, if any: a split row's panes, a page and
    /// everything else that isn't a tab row or tile give nil.
    static func tabID(under event: NSEvent) -> UUID? {
        guard let content = event.window?.contentView else { return nil }
        let root = content.superview ?? content
        guard let hit = root.hitTest(root.convert(event.locationInWindow, from: nil)) else { return nil }
        return sequence(first: hit, next: \.superview).lazy.compactMap { ($0 as? TabRowView)?.model?.id ?? ($0 as? FavoriteTileView)?.itemID }.first
    }

    func clickTab(_ id: UUID, event: NSEvent) {
        let flags = event.modifierFlags
        let modified = !flags.intersection([.command, .shift, .control, .option]).isEmpty
        if store.openPinnedTabInToday(id, modified: modified, window: ui.windowID) {
            ui.clearPicks()
            ui.keyboardFocusID = nil
            return
        }

        let open = store.selectedTabID(window: ui.windowID)
        // What the tab menu's Open in Split View needs (SidebarMenus.tab): a tab with a page open in this space.
        let canSplit = open.map { store.item($0)?.isEmptyTab == false && store.spaceID(ofItem: id) == store.focusedSpaceID(window: ui.windowID) } ?? false
        switch SidebarRowPress.tabClick(command: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option),
                                        clickCount: event.clickCount, isOpen: id == open, canSplit: canSplit) {
        case .pick(let range):
            ui.pick(id, range: range, in: store)
        case .rename:
            CraLog.note("sidebar double-click: rename")
            ui.renamingID = id
        case .openInSplit:
            CraLog.note("sidebar option-click: open in split view")
            ui.clearPicks(anchor: id)
            if ui.keyboardFocusID != nil { ui.keyboardFocusID = nil }
            actions.performAction("openInSplit:\(id.uuidString)")
        case .select:
            ui.clearPicks(anchor: id)
            if ui.keyboardFocusID != nil { ui.keyboardFocusID = nil }
            store.selectTab(id, window: ui.windowID)
        }
    }

    /// The window shows a split and `id` isn't one of its panes: a press on it waits for the release, so a drag
    /// from it can aim at the split (SidebarRowPress.selectsOnPress).
    func outsideShownSplit(_ id: UUID) -> Bool {
        guard let open = store.selectedTabID(window: ui.windowID), store.splitContaining(open) != nil else { return false }
        return !store.paneTabIDs(for: open).contains(id)
    }

    /// Close acts on every picked tab when this row is one of them.
    func closeGroup(for id: UUID) -> [UUID] {
        ui.multiSelection.contains(id) && ui.multiSelection.count > 1 ? Array(ui.multiSelection) : [id]
    }

    func closeTabs(_ ids: [UUID]) {
        // The open tab goes last so closing it doesn't hop through tabs about to close.
        let open = store.selectedTabID(window: ui.windowID)
        let ordered = ids.filter { $0 != open } + ids.filter { $0 == open }
        for id in ordered { actions.closeTab(id) }
        ui.multiSelection.subtract(ids)
    }

    /// A group's header ✕ (a ⌘-click group's or a Tidy Tabs group's, Discussion #1104): its tabs close as closeTabs closes
    /// them, and ⇧⌘T or ⌘Z then builds the group again in its place with them, as Dia does (SidebarStore.keepClosedGroup).
    func closeTabGroup(_ id: UUID) {
        store.keepClosedGroup(id)
        closeTabs(store.tabs(under: id).map(\.id))
    }

    /// Arc's − on a closed folder, "Close This Folder" (#1493): the tabs it keeps in sight under it, the rows the list
    /// draws there (FolderPeek.shown: its peeked tabs, and its loaded ones with "Show loaded tabs in closed folders" on),
    /// and every other loaded tab inside it (FolderPeek.closedByMinus, as Arc's) close as closeTabs closes them, so a
    /// pinned one goes back inside, still pinned, the folder stays closed, and one press leaves none of its tabs in sight.
    func closeTabsInSight(of folder: UUID) {
        let inside = store.tabs(under: folder).map(\.id)
        let shown = FolderPeek.shown(peeked: store.peekedTabs(in: folder, window: ui.windowID).map(\.id), showsLoaded: store.settings.showLoadedTabsInClosedFolders,
                                     isLoaded: ui.awakeTabIDs.contains) { inside }
        let closing = FolderPeek.closedByMinus(inSight: shown, isLoaded: ui.awakeTabIDs.contains, tabsInside: inside)
        CraLog.note("close this folder: \(closing.count) tab\(closing.count == 1 ? "" : "s")")
        closeTabs(closing)
    }

    func listMenu() -> NSMenu? { SidebarMenus.spaceList(self) }

    // MARK: Drag source

    func beginDrag(_ id: UUID, from row: SidebarRowView, event: NSEvent) {
        // On cards, Dia's floating row, taken while the row still shows its hover's ✕. Off them, picked tabs float as
        // Arc's stack with their count, and the rows stay in place.
        Self.floating = nil
        let look = SidebarDragGap.look(count: ui.group(for: id, in: store).count, cards: store.settings.folderCards)
        let floating = look.gap ? floatingImage(of: row, press: row.convert(event.locationInWindow, from: nil)) : nil
        let stacked = look.gap || !look.stack ? nil : lineStack(of: row)
        hoverAt(nil)
        dragBegan(id, lifts: look.gap)
        let pb = NSPasteboardItem()
        if let data = try? JSONEncoder().encode(SidebarDragItem(id: id)) { pb.setData(data, forType: .craSidebarItem) }
        let item = NSDraggingItem(pasteboardWriter: pb)
        // The row follows the pointer at its own size, as in Arc (#942).
        if let floating {
            item.setDraggingFrame(floating.frame, unscaled: floating.image)
        } else if let stacked {
            item.setDraggingFrame(stacked.frame, unscaled: stacked.image)
        } else {
            item.setDraggingFrame(row.bounds, unscaled: dragImage(of: row))
        }
        let session = row.beginDraggingSession(with: [item], event: event, source: self)
        Self.floating?.session = session
        edgePager.start()
    }

    /// A row's drag begins, from the pointer (beginDrag) or a scenario (debugReorder). A folder's preview goes at once,
    /// not with its fade, which a busy main thread kept over the floating row into the drag. On cards (`lifts`) the row
    /// leaves the list now, in the pass that floats it, as Dia's does: it left at the first dragUpdated, and the row
    /// showed twice until then, in the list and floating. A scenario's kept drag of the same row goes on where it is.
    private func dragBegan(_ id: UUID, lifts: Bool) {
        FolderPreviewController.shared.close(restoreFocus: false, animated: false)
        ui.draggingID = id
        reorderHaptics = .init()
        splitHold = .init()
        guard lifts, ui.listDrop?.draggedID != id else { return }
        ui.listDrop = SidebarListDrop(draggedID: id)
        sync()
    }

    /// A row held at the sidebar's edge pages to the space on that side (#499); the drag goes on
    /// in that space's list.
    func pageSpace(_ direction: SidebarEdgeDrag.Direction) {
        guard ui.spaceSwipe == 0, ui.libraryPage == nil else { return }
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        guard let i = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)),
              let j = SidebarEdgeDrag.target(from: i, count: ids.count, direction) else { return }
        store.focusSpace(ids[j], window: ui.windowID)
    }

    /// `cra://debug?edgeDrag`: a drag held `hold` seconds just past the sidebar's left or right
    /// edge, without the pointer (#499); `done` once it lets go.
    func testEdgeDrag(_ direction: SidebarEdgeDrag.Direction, hold: TimeInterval, done: @escaping () -> Void) {
        guard let f = edgePager.pagerFrame else { CraLog.note("edgeDrag: no pager"); done(); return }
        edgePager.testPoint = CGPoint(x: direction == .next ? f.maxX + 10 : f.minX - 10, y: f.midY)
        edgePager.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
            self?.edgePager.stop()
            done()
        }
    }

    /// The row as it looks at rest, on a rounded card.
    private func dragImage(of row: SidebarRowView) -> NSImage {
        let size = row.bounds.size
        let rep = row.bitmapImageRepForCachingDisplay(in: row.bounds)
        if let rep { row.cacheDisplay(in: row.bounds, to: rep) }
        let fill = dragFill
        return NSImage(size: size, flipped: false) { r in
            fill.setFill()
            NSBezierPath(roundedRect: r, xRadius: CraMetrics.rowCorner, yRadius: CraMetrics.rowCorner).fill()
            rep?.draw(in: r)
            return true
        }
    }

    /// The rounded card a row floats on off cards.
    private var dragFill: NSColor { colors.isDark ? NSColor(white: 0.18, alpha: 0.92) : NSColor(white: 1, alpha: 0.92) }

    /// Off cards, picked tabs float as Arc's stack with their count (SidebarDragGap.look): the row as it looks at rest
    /// on its rounded card in front, naming the picked tabs in its title's place (SidebarDragGap.stackTitle), the cards
    /// behind it in the same look, and the count on a red badge (SidebarDragGap.stack), as on cards. `frame` is in the
    /// row's coordinates. nil for one item, which floats its row alone.
    private struct LineStack {
        var image: NSImage
        var frame: NSRect
        var count: Int
        var title: String?
        var stack: SidebarDragGap.Stack
    }

    /// The stack `row`'s picked tabs float as off cards; nil for one item.
    private func lineStack(of row: SidebarRowView) -> LineStack? {
        let picks: [UUID] = if case .item(let id) = row.key { ui.group(for: id, in: store) } else { [] }
        let size = row.bounds.size
        let label = Self.countLabel(picks.count)
        guard let stack = SidebarDragGap.stack(row: size, count: picks.count, label: label.size().width) else { return nil }
        let words = SidebarDragGap.stackTitle(picks.compactMap { store.item($0) }.map { Self.shownTitle($0) })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let own = words.flatMap(row.swapTitle)
        let rep = row.bitmapImageRepForCachingDisplay(in: row.bounds)
        if let rep { row.cacheDisplay(in: row.bounds, to: rep) }
        if let own { _ = row.swapTitle(own) }
        CATransaction.commit()
        let whole = stack.frame
        // The stack's rects are y down from the row's top left, as the row's own; the image draws y up from its bottom left.
        func up(_ r: CGRect) -> NSRect { NSRect(x: r.minX - whole.minX, y: whole.maxY - r.maxY, width: r.width, height: r.height) }
        let front = up(CGRect(origin: .zero, size: size))
        let cards = stack.cards.map(up)
        let badge = up(stack.badge)
        let fill = dragFill, edge = (colors.isDark ? NSColor.white : NSColor.black).withAlphaComponent(0.1)
        let corner = CraMetrics.rowCorner
        let image = NSImage(size: whole.size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            for r in cards + [front] {
                fill.setFill()
                NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner).fill()
                edge.setStroke()
                NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5).stroke()
            }
            rep?.draw(in: front)
            ctx.setFillColor(NSColor.systemRed.cgColor)
            ctx.addPath(CGPath(roundedRect: badge, cornerWidth: badge.height / 2, cornerHeight: badge.height / 2, transform: nil))
            ctx.fillPath()
            let s = label.size()
            label.draw(at: NSPoint(x: badge.midX - s.width / 2, y: badge.midY - s.height / 2))
            return true
        }
        return LineStack(image: image, frame: whole, count: picks.count, title: own == nil ? nil : words, stack: stack)
    }

    /// Dia's floating row on cards (SidebarDragGap), in the row's coordinates: a tab's or split's fill in the open
    /// tab's look, a folder's or group's box in its color (its whole card with its rows when it is open), 83 % opaque
    /// and with no shadow, the row's middle `lift` above the pointer. A row is Dia's 38 pt high and is drawn at each
    /// width the gap can give it, so it takes the level where it will land as the gap moves (moveFloating); an open
    /// folder's card keeps its own size. `card`, for an open folder's whole card: where its fill shows under the
    /// folder's row, 1 pt under the row's top in its middle, in points from the image's top left, its color, and how
    /// many of the card's rows, its folder's row too, it drew of all of them.
    private func floatingImage(of row: SidebarRowView, press: NSPoint)
        -> (image: NSImage, frame: NSRect, card: (probe: CGPoint, color: GroupColor, drawn: Int, rows: Int)?) {
        let index = rows.firstIndex { $0.key == row.key }
        let depth = index.map { rows[$0].depth } ?? 0
        let header = index.map { rows[$0].kind == .folder || rows[$0].kind == .groupHeader } ?? false
        let color = index.map { rows[$0].color } ?? .neutral
        if cardLayers[row.key] == nil || !header {
            let box = SidebarDragGap.floatingFrame(gap: row.bounds, depth: depth, indent: CraMetrics.indent,
                                                   height: SidebarDragGap.floatingHeight(row: row.bounds.height), pointerY: press.y)
            // Each list the drag can go on into, each Space's and each window's, floats it at its own gap's level.
            let lists = Self.all.allObjects.filter { $0 === self || $0.window != nil }.map { l in
                (width: max(0, l.rowsWidth - 2 * CraMetrics.rowInset), maxDepth: l.rows.lazy.filter { $0.itemID != nil }.map(\.depth).max() ?? 0)
            }
            var widths = SidebarDragGap.fillWidths(lists: lists, indent: CraMetrics.indent)
            if !widths.contains(where: { abs($0 - box.width) < 0.5 }) { widths.append(box.width) }
            let level = CGRect(x: row.frame.minX + box.minX, y: 0, width: box.width, height: box.height)
            // From the row's key: a scenario's second kept drag finds the row lifted out of `rows`.
            let picks: [UUID] = if case .item(let id) = row.key { ui.group(for: id, in: store) } else { [] }
            // A stack's row names the picked tabs in its title's place while it is shot, then shows its own again.
            let words = SidebarDragGap.stackTitle(picks.compactMap { store.item($0) }.map { Self.shownTitle($0) })
            let own = words.flatMap(row.swapTitle)
            let shots = widths.compactMap { w in row.floatingShot(fillWidth: w).map { (w, $0) } }
            if let own { _ = row.swapTitle(own) }
            let float = FloatingRow(header: header, color: color, fillLeading: row.fillLeading, rowHeight: row.bounds.height,
                                    count: max(1, picks.count), title: own == nil ? nil : words, shots: shots,
                                    level: level, began: level)
            if let image = floatingRowImage(float, width: box.width, depth: depth) {
                Self.floating = FloatingDrag(row: float, over: self)
                return (image, Self.floatingFrame(float, row: box), nil)
            }
        }
        var box = SidebarDragGap.floatingFrame(gap: row.bounds, depth: depth, indent: CraMetrics.indent,
                                               height: row.fillRect.height, pointerY: press.y)
        let lift = box.minY - row.fillRect.minY
        box.origin.y = row.fillRect.minY
        var parts: [SidebarRowView] = [row]
        // Views made for the picture alone: a tall folder's rows past the ones near the screen, which have none.
        var drawnOnly: [SidebarRowView] = []
        var corner = header ? SidebarFolderCards.cornerRadius(level: depth, roundness: CraMetrics.roundness) : CraMetrics.rowCorner
        var whole = false
        var cardRows = 1
        if header, let i = index, let card = cardLayers[row.key] {
            whole = true
            box = row.convert(card.frame, from: document)
            corner = card.cornerRadius
            let held = rows[(i + 1)...].prefix { r in r.itemID == nil ? r.kind == .liveStatus : r.depth > depth }
            cardRows += held.count
            for r in held {
                if let v = views[r.key] {
                    parts.append(v)
                    continue
                }
                // As materialize makes one, but kept out of `views` and gone once the row is drawn.
                let v = makeView(r)
                document.addSubview(v)
                configure(v, content(of: r))
                v.applyDecor(r.decor, animated: false)
                v.frame = placed(r)
                v.layoutSubtreeIfNeeded()
                parts.append(v)
                drawnOnly.append(v)
            }
        }
        // Each row as it looks at rest, where it sits in the box, y up as the image draws.
        let shots = parts.map { v -> (NSBitmapImageRep?, NSRect) in
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
            let f = row.convert(v.bounds, from: v).offsetBy(dx: -box.minX, dy: -box.minY)
            return (rep, NSRect(x: f.minX, y: box.height - f.maxY, width: f.width, height: f.height))
        }
        drawnOnly.forEach(retire)
        let dark = colors.isDark, selected = colors.selectedFill
        let image = NSImage(size: box.size, flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setAlpha(SidebarDragGap.opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            Self.paintFloatingBox(r, corner: corner, header: header, color: color, dark: dark, selected: selected, edge: false)
            // Over the box: draw(in:) copies, so a row's clear pixels cleared the box under it, and the card's fill
            // showed only between its rows.
            for (rep, frame) in shots {
                rep?.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
            ctx.endTransparencyLayer()
            return true
        }
        let drawn = shots.filter { $0.0 != nil }.count
        let card = whole ? shots.first.map { (probe: CGPoint(x: $0.1.midX, y: box.height - $0.1.maxY + 1), color: color, drawn: drawn,
                                               rows: cardRows) } : nil
        return (image, box.offsetBy(dx: 0, dy: lift), card)
    }

    /// Dia's floating row `width` wide, from the row drawn at that width when the drag began, Dia's 38 pt high with the
    /// row in its middle; a folder's or group's box has the corners of a box `depth` cards deep. Picked tabs float as
    /// one stack with their count around it (SidebarDragGap.stack). nil when the row was not drawn at that width.
    private func floatingRowImage(_ f: FloatingRow, width: CGFloat, depth: Int) -> NSImage? {
        guard let shot = f.shots.first(where: { abs($0.width - width) < 0.5 }) else { return nil }
        let height = SidebarDragGap.floatingHeight(row: f.rowHeight)
        let corner = f.header ? SidebarFolderCards.cornerRadius(level: depth, roundness: CraMetrics.roundness) : CraMetrics.rowCorner
        let stack = Self.floatingStack(f, width: shot.width)
        let whole = stack?.frame ?? CGRect(x: 0, y: 0, width: shot.width, height: height)
        // The stack's rects are y down from the row's top left; the image draws y up from its own bottom left.
        func up(_ r: CGRect) -> NSRect { NSRect(x: r.minX - whole.minX, y: whole.maxY - r.maxY, width: r.width, height: r.height) }
        let front = up(CGRect(x: 0, y: 0, width: shot.width, height: height))
        let cards = (stack?.cards ?? []).map(up)
        let badge = stack.map { up($0.badge) }
        let label = Self.countLabel(f.count)
        let content = NSRect(x: front.minX - f.fillLeading, y: front.minY + (height - f.rowHeight) / 2,
                             width: f.fillLeading + shot.width, height: f.rowHeight)
        let dark = colors.isDark, selected = colors.selectedFill, header = f.header, color = f.color
        let red = NSColor.systemRed.cgColor
        return NSImage(size: whole.size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.setAlpha(SidebarDragGap.opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            // The cards behind take the row's fill and an edge, as the row in front does in a stack.
            for card in cards {
                Self.paintFloatingBox(card, corner: corner, header: header, color: color, dark: dark, selected: selected, edge: true)
            }
            Self.paintFloatingBox(front, corner: corner, header: header, color: color, dark: dark, selected: selected, edge: !cards.isEmpty)
            // Over the box: the shot is the row without its fill, and draw(in:) copies, which clears the box under it.
            shot.rep.draw(in: content, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            // The count, opaque, as the badge on Arc's and Dia's drag of picked tabs.
            if let badge {
                ctx.setFillColor(red)
                ctx.addPath(CGPath(roundedRect: badge, cornerWidth: badge.height / 2, cornerHeight: badge.height / 2, transform: nil))
                ctx.fillPath()
                let size = label.size()
                label.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
            }
            return true
        }
    }

    /// The stack picked tabs float as, around the floating row `width` wide; nil for one item.
    private static func floatingStack(_ f: FloatingRow, width: CGFloat) -> SidebarDragGap.Stack? {
        SidebarDragGap.stack(row: CGSize(width: width, height: SidebarDragGap.floatingHeight(row: f.rowHeight)), count: f.count,
                             label: countLabel(f.count).size().width)
    }

    /// The frame the floating image takes around the floating row's frame `row`: the row's own, or the stack's.
    private static func floatingFrame(_ f: FloatingRow, row: CGRect) -> CGRect {
        floatingStack(f, width: row.width).map { $0.frame.offsetBy(dx: row.minX, dy: row.minY) } ?? row
    }

    /// The count on a stack's badge: white digits, bold, as on Arc's and Dia's.
    private static func countLabel(_ count: Int) -> NSAttributedString {
        NSAttributedString(string: "\(count)", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white])
    }

    /// The floating row's fill: the open tab's for a tab or a split, a folder's or group's box in its color.
    private static func floatingFill(header: Bool, color: GroupColor, dark: Bool, selected: NSColor) -> NSColor {
        header ? color.boxFill(dark: dark) : selected
    }

    /// The floating row's box: a tab's fill in the open tab's look, or a folder's or group's card in its color with its
    /// hairline, as paintCard paints one. `edge`: a tab's box in a stack takes the hairline too, so each card shows.
    private static func paintFloatingBox(_ r: NSRect, corner: CGFloat, header: Bool, color: GroupColor, dark: Bool, selected: NSColor,
                                         edge: Bool) {
        let shape = NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner)
        floatingFill(header: header, color: color, dark: dark, selected: selected).setFill()
        shape.fill()
        guard header || edge else { return }
        (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.1).setStroke()
        NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5).stroke()
    }

    /// The row the drop lands in as drawn while Dia's gap is up: the gap, or with none an empty Pinned's Drop to Pin
    /// box, which is the room itself (SidebarDragGap.Place.box). nil with no gap plan.
    private var dropRoom: Int? {
        guard restRows != nil else { return nil }
        return rows.firstIndex { $0.key == .gap } ?? rows.firstIndex { $0.key == .placeholder }
    }

    /// Where Dia's floating row is in the list for the gap as drawn, or the Drop to Pin box that takes the drop in its
    /// place: the width and indent of that row's level, its middle `lift` above `pointerY`, and that level's depth. nil
    /// with neither.
    private func floatingLevel(pointerY: CGFloat) -> (frame: CGRect, depth: Int)? {
        guard let room = dropRoom else { return nil }
        let gap = rows[room]
        let frame = SidebarDragGap.floatingFrame(gap: gap.frame, depth: gap.depth, indent: CraMetrics.indent,
                                                 height: SidebarDragGap.floatingHeight(row: CraMetrics.rowHeight), pointerY: pointerY)
        return (frame, gap.depth)
    }

    /// The gap opened at another level in the list the drag is over: the drag's floating row takes that level's width
    /// and indent at the pointer, as Dia's does (refloat), whichever list the drag began in. A scenario's kept drag has
    /// no pointer; its item takes the level alone.
    private func moveFloating() {
        guard let drag = Self.floating, drag.over === self, let window else { return }
        if let item = drag.item {
            if let moved = refloat(item, drag.row, pointerY: 0) { Self.floating?.row = moved }
            return
        }
        guard let session = drag.session else { return }
        let pointer = document.convert(window.convertPoint(fromScreen: session.draggingLocation), from: nil)
        session.enumerateDraggingItems(options: [], for: document, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, _, _ in
            if let moved = self.refloat(item, drag.row, pointerY: pointer.y) { Self.floating?.row = moved }
        }
    }

    /// The drag's pointer is over this list: from now on its gap's level is the one the floating row takes, at once and
    /// at each gap after, even at the width it has, since the level it had was in another list.
    private func takeFloating() {
        guard let drag = Self.floating, drag.over !== self else { return }
        Self.floating?.over = self
        Self.floating?.row.level = .null
        moveFloating()
    }

    /// The drag's `item` with floating row `f` at the level of the gap as drawn, the pointer at `pointerY`: drawn from
    /// the row drawn at that level's width when the drag began, and at its own size the whole drag, as beginDrag put it.
    /// setDraggingFrame(_:contents:) made it AppKit's `.icon` component, which AppKit shrinks to 200 pt once the pointer
    /// leaves the row's view. Returns the row at its new level, nil while the level is the one it has.
    private func refloat(_ item: NSDraggingItem, _ f: FloatingRow, pointerY: CGFloat) -> FloatingRow? {
        guard let level = floatingLevel(pointerY: pointerY),
              abs(level.frame.minX - f.level.minX) >= 0.5 || abs(level.frame.width - f.level.width) >= 0.5,
              let image = floatingRowImage(f, width: level.frame.width, depth: level.depth) else { return nil }
        item.setDraggingFrame(Self.floatingFrame(f, row: level.frame), unscaled: image)
        var moved = f
        moved.level = level.frame
        return moved
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .generic, .private] : []
    }

    /// Outside every Cra window a tab doesn't slide back to its row: let go, it opens there (#219).
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let back = Self.isOverAppWindow(screenPoint)
        if session.animatesToStartingPositionsOnCancelOrFail != back { session.animatesToStartingPositionsOnCancelOrFail = back }
    }

    /// Whether the window under a screen point, any app's, is one of Cra's.
    static func isOverAppWindow(_ point: NSPoint) -> Bool {
        let n = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        return n > 0 && NSApp.window(withWindowNumber: n) != nil
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragEnded(ui.draggingID, at: screenPoint, operation: operation)
    }

    /// A row's drag is over (`cra://debug?dragEnd` ends one the same way).
    func dragEnded(_ dragged: UUID?, at screenPoint: NSPoint, operation: NSDragOperation) {
        autoscroller.stop()
        edgePager.stop()
        Self.floating = nil
        Self.lineDrag = nil
        // Let go outside every Cra window where nothing took it: Arc opens the tab in a Blank Window there.
        if let id = dragged, TabTearOff.tearsOff(isTab: store.item(id)?.isTab == true, incognito: store.isIncognito(item: id),
                                                       dropAccepted: !operation.isEmpty, overAppWindow: Self.isOverAppWindow(screenPoint)) {
            actions.tearOffTab(id, screenPoint)
        }
        ui.draggingID = nil
        FavoritesGridView.sidebarDragEnded()
        // The drag switched spaces; picks don't outlive leaving their space.
        if store.focusedSpaceID(window: ui.windowID) != spaceID { ui.clearPicks() }
        if ui.listDrop != nil { ui.listDrop = nil }
        springEnded()
    }

    // MARK: Drop target

    /// The tab a link dragged in from a page or another app would open (#419), read once per drag;
    /// nil for a sidebar row's drag and for anything that isn't a web page's address.
    private var linkDrag: (sequence: Int, tab: SidebarLinkDrop.Tab?)?
    private func draggedLink(_ info: NSDraggingInfo) -> SidebarLinkDrop.Tab? {
        if let l = linkDrag, l.sequence == info.draggingSequenceNumber { return l.tab }
        let tab = Self.link(on: info.draggingPasteboard)
        linkDrag = (info.draggingSequenceNumber, tab)
        return tab
    }

    /// The tab a drag would open; selected text searches with the default engine, as in Arc (#926).
    static func link(on pb: NSPasteboard) -> SidebarLinkDrop.Tab? {
        guard pb.availableType(from: [.craSidebarItem]) == nil else { return nil }
        let engine = (NSApp.delegate as? AppDelegate)?.engine
        return SidebarLinkDrop.tab(from: (pb.pasteboardItems ?? []).map {
            SidebarLinkDrop.Item(url: $0.string(forType: .URL), name: $0.string(forType: .urlName), text: $0.string(forType: .string),
                                 file: $0.string(forType: .fileURL))
        }, search: engine.map { e in { e.searchURL($0) } }, searchName: engine?.searchEngine.name)
    }

    /// `cra://debug?dropLink`: where a link is let go, in the list's coordinates: on the upper
    /// part of the row whose tab's address holds `text` (or the folder named `text`), on its middle
    /// (`onto`), or below the last row.
    func testDropPoint(row text: String?, onto: Bool) -> CGPoint? {
        if let text {
            guard let r = rows.first(where: { $0.itemID.flatMap(store.item).map { $0.tab?.url.contains(text) ?? ($0.isFolder && $0.title == text) } == true })
            else { return nil }
            return CGPoint(x: r.frame.midX, y: onto ? r.frame.midY : r.frame.minY + r.frame.height * 0.1)
        }
        return CGPoint(x: todayFrame.midX, y: (rows.map(\.frame.maxY).max() ?? todayFrame.maxY) + 40)
    }

    /// `cra://debug?dropLink`: where the insertion line for `drop` starts and ends, from the left of
    /// a top-level row's favicon and from the row's right edge (Arc: 2 before, 3 inside).
    func testLineInsets(_ drop: SidebarListDrop) -> String {
        guard let line = drop.line else { return "none" }
        let fmt = { (v: CGFloat) in String(format: "%g", Double(v)) }
        return "lead=\(fmt(todayFrame.minX + CraMetrics.rowLeading - line.minX)) trail=\(fmt(todayFrame.maxX - line.maxX))"
    }

    func dragUpdated(_ info: NSDraggingInfo, entered: Bool) -> NSDragOperation {
        // A link has no row: it lands where a row would, between rows, in Pinned or at the end of Today.
        if draggedLink(info) != nil {
            autoscroller.update()
            let drop = resolve(dragged: SidebarListDrop.link, at: document.convert(info.draggingLocation, from: nil))
            if drop != ui.listDrop { ui.listDrop = drop }
            return drop.target == nil ? [] : .copy
        }
        // Rows here set draggingID when the drag starts; a drag from another window only says
        // what it carries through the pasteboard.
        if entered, let data = info.draggingPasteboard.data(forType: .craSidebarItem),
           let d = try? JSONDecoder().decode(SidebarDragItem.self, from: data), ui.draggingID != d.id {
            ui.draggingID = d.id
        }
        autoscroller.update()
        if entered { reorderHaptics = .init(); splitHold = .init() }
        guard let id = ui.draggingID, store.item(id) != nil else { return [] }
        takeFloating()
        let drop = resolve(dragged: id, at: document.convert(info.draggingLocation, from: nil))
        offer(drop)
        return info.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }

    /// The dragged row is offered `drop`: a tick each time that's a new place, for a tab, a folder
    /// or a split alike, as in Arc (#883: only a tab offering to combine into a split ticked).
    func offer(_ drop: SidebarListDrop) {
        guard drop != ui.listDrop else { return }
        ui.listDrop = drop
        if reorderHaptics.offer(drop.target), store.settings.hapticFeedbackOnReorder { SidebarReorderTick.play() }
    }

    func dragExited() {
        autoscroller.stop()
        splitHold = .init()
        _ = reorderHaptics.offer(nil)
        if ui.listDrop != nil { ui.listDrop = nil }
    }

    // MARK: Spring loading (SidebarSpring)

    /// Where a drag rests, asked by AppKit on every move. Arc 1.172 left a closed folder closed however long a tab rested
    /// on it (#266). Cra opens it after the Mac's own spring-loading wait, as the Finder does (#2320, item 24).
    func springUpdated(_ info: NSDraggingInfo) -> NSSpringLoadingOptions {
        let row = springRow(at: document.convert(info.draggingLocation, from: nil), info)
        if ui.spring.over(row) {
            if ui.springLit != nil { ui.springLit = nil }
            info.resetSpringLoading()
        }
        return row == nil ? .disabled : .enabled
    }

    /// The row at `p` that a rest opens; nil for every other place.
    private func springRow(at p: CGPoint, _ info: NSDraggingInfo) -> UUID? {
        guard let row = hitRows.first(where: { $0.itemID != nil && p.y >= $0.frame.minY && p.y < $0.frame.maxY }),
              let id = row.itemID, let item = store.item(id) else { return nil }
        let sidebarItem = info.draggingPasteboard.availableType(from: [.craSidebarItem]) != nil
        let kind: SidebarSpring.Row
        if item.isFolder {
            let open = store.isExpanded(id, window: ui.windowID)
            let takes = !open && sidebarItem && ui.draggingID.map { resolve(dragged: $0, at: p).target == .into(id) } == true
            kind = .folder(open: open, takes: takes)
        } else {
            let shown = store.openTabID(window: ui.windowID)
            kind = .page(shown: shown.map { $0 == id || item.children.contains($0) } == true)
        }
        return SidebarSpring.opens(kind, fraction: (p.y - row.frame.minY) / max(1, row.frame.height), sidebarItem: sidebarItem) ? id : nil
    }

    /// AppKit lights the row while the drag rests on it. When the wait is over it gives the light again, then a stronger
    /// one, just before `springActivated` (macOS 27.3): the row blinks from the first of those.
    func springHighlightChanged(_ info: NSDraggingInfo) {
        guard info.springLoadingHighlight != .none, let row = ui.spring.row else {
            if ui.springLit != nil { ui.springLit = nil }
            return
        }
        let waited = info.springLoadingHighlight == .emphasized || ui.springLit == row
        if ui.springLit != row { ui.springLit = row }
        if waited, ui.spring.blinks(at: ProcessInfo.processInfo.systemUptime, reduceMotion: ReduceMotion.isOn) { views[.item(row)]?.blinkFill() }
    }

    /// The Mac's wait is over: the row opens once it has blinked, when the drag is still on it.
    func springActivated() {
        guard let rest = ui.spring.rest else { return }
        let left = ui.spring.opensIn(at: ProcessInfo.processInfo.systemUptime)
        guard left > 0 else { return springOpen(after: rest) }
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in self?.springOpen(after: rest) }
    }

    private func springOpen(after rest: UUID) {
        guard let row = ui.spring.rowToOpen(after: rest), let item = store.item(row),
              store.prefs.windows.contains(where: { $0.id == ui.windowID }) else { return }
        _ = ui.spring.over(nil)
        ui.springLit = nil
        if item.isFolder {
            let inSight = store.peekedTabs(in: row, window: ui.windowID).map(\.id)
            store.setExpanded(row, true, window: ui.windowID)
            ui.spring.didOpen(row, inSight: inSight)
        } else if let tab = item.isSplit ? store.focusedPane(of: item) : row {
            store.selectTab(tab, window: ui.windowID)
        }
        CraLog.note("sidebar spring: \(item.isFolder ? "folder" : "tab") opened under a drag")
    }

    func springExited() {
        _ = ui.spring.over(nil)
        if ui.springLit != nil { ui.springLit = nil }
    }

    /// The folders around the place `drop` names stay open after the drag.
    private func springDropped(_ drop: SidebarListDrop) {
        let place: UUID? = switch drop.target {
        case .insert(let parent, _)?: parent
        case .into(let id)?: id
        case .split(let tab, _)?: tab
        case nil: nil
        }
        if let place { ui.spring.dropped(in: store.folderChain(of: place) + [place]) }
    }

    /// The drag is over, wherever it was let go: what it opened closes again, but the folders it was let go in.
    func springEnded() {
        for opened in ui.spring.ended() { store.closeAgain(opened, window: ui.windowID) }
        if ui.springLit != nil { ui.springLit = nil }
    }

    func performDrop(_ info: NSDraggingInfo) -> Bool {
        autoscroller.stop()
        if let link = draggedLink(info) {
            let point = document.convert(info.draggingLocation, from: nil)
            let drop = ui.listDrop.flatMap { $0.isLink ? $0 : nil } ?? resolve(dragged: SidebarListDrop.link, at: point)
            springDropped(drop)
            return dropLink(link, drop: drop) != nil
        }
        guard let id = ui.draggingID, store.item(id) != nil else { return false }
        let point = document.convert(info.draggingLocation, from: nil)
        let drop = ui.listDrop ?? resolve(dragged: id, at: point)
        ui.listDrop = nil
        reorderHaptics = .init()
        springDropped(drop)
        // ⌥ held: a copy goes there and the dragged tab stays, in its own window too (#1067).
        let copying = copies(drop, operations: info.draggingSourceOperationMask)
        letGo(drop, copying: copying) { [weak self] group, selectedBefore in
            self?.settleDrop(drop, group: group, copying: copying, selectedBefore: selectedBefore, at: point)
        }
        ui.draggingID = nil
        return true
    }

    /// `drop` applied, once the person agrees when it takes tabs to a space on another profile (ProfileMoveDialog, #2320),
    /// then `settle` with the rows that moved and the tab this window had open before.
    func letGo(_ drop: SidebarListDrop, copying: Bool = false, settle: @escaping @MainActor ([UUID], UUID?) -> Void = { _, _ in }) {
        // Read before the drop, which ends the picks when they go into a split (PicksAfterDrop).
        let group = ui.group(for: drop.draggedID, in: store)
        ProfileMoveDialog.ask(copying || drop.target == nil ? [] : group, toSpace: spaceID, in: store, over: window) { [weak self] in
            guard let self else { return }
            let selectedBefore = store.selectedTabID(window: ui.windowID)
            applyDrop(drop, copying: copying)
            settle(group, selectedBefore)
        }
    }

    private func settleDrop(_ drop: SidebarListDrop, group: [UUID], copying: Bool, selectedBefore: UUID?, at point: NSPoint) {
        let id = drop.draggedID
        // The copy opens here, so this window comes forward for it too.
        let before = copying ? selectedBefore : store.selectedTabID(window: ui.windowID)
        // From another window's space (a Blank Window's, or across windows and spaces): the tab
        // leaves the window that showed it and opens here; this window comes forward, so its page
        // moves in at once.
        if !copying { for t in group where store.item(t)?.isTab == true { store.tookTab(t, into: ui.windowID) } }
        if store.selectedTabID(window: ui.windowID) != before { window?.makeKeyAndOrderFront(nil) }
        // A click whose pointer slipped 3 pt became a drag; let go on its own row it is still a
        // click, so the tab opens (GitHub #7: "a single click on a tab sometimes did nothing").
        if drop.target == nil, store.item(id)?.isTab == true, ui.multiSelection.count <= 1,
           hitRows.first(where: { $0.itemID == id })?.frame.contains(point) == true {
            ui.clearPicks(anchor: id)
            store.selectTab(id, window: ui.windowID)
        }
        // Dia: Tabs ▸ "Haptic feedback when reordering tabs".
        if drop.target != nil, store.settings.hapticFeedbackOnReorder {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        }
    }

    /// A link let go on the list opens there as a new tab, behind the page you're on (Arc 1.172.1, #419).
    @discardableResult
    func dropLink(_ link: SidebarLinkDrop.Tab, drop: SidebarListDrop) -> SidebarItem? {
        ui.listDrop = nil
        let place: (parent: UUID, index: Int)
        switch drop.target {
        case .insert(let parent, let index)?: place = (parent, index)
        // Into a folder at the top, which stays as it was, as a tab dropped there goes (#266).
        case .into(let folder)? where store.item(folder)?.isFolder == true: place = (folder, 0)
        default: return nil
        }
        return store.createTab(url: link.url, title: link.title, in: spaceID, select: false, parent: place.parent, index: place.index, window: ui.windowID,
                               fresh: true)
    }


    private func isInside(_ id: UUID, _ ancestor: UUID) -> Bool {
        var cur = store.item(id)?.parentID
        var hops = 0
        while let c = cur, hops < 64 {
            if c == ancestor { return true }
            cur = store.item(c)?.parentID
            hops += 1
        }
        return false
    }

    /// Top and bottom quarters of a row insert before/after it; the middle combines: a folder
    /// takes the item, a tab, pinned or not, makes a split in its place (the dragged tab goes on
    /// the side of the row it hovers), a split row takes a pane. A link (`SidebarListDrop.link`)
    /// combines with nothing: a tab's or split's middle takes nothing, a folder's middle takes it in
    /// at the top (Arc 1.173.1, measured on a closed folder). A tab's middle offers its split only once
    /// the dragged tab has rested there for SidebarSplitHold's wait (`now`, system uptime); until then the
    /// row's halves reorder, as in Arc (#942). AppKit sends draggingUpdated while the pointer rests, so the
    /// split shows without a move.
    func resolve(dragged id: UUID, at p: CGPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> SidebarListDrop {
        guard let space = store.space(spaceID) else { return SidebarListDrop(draggedID: id) }
        let items = hitRows.filter { $0.itemID != nil }
        // While Dia's gap moves the rows, the drop is found on them at rest.
        let pinnedFrame = restRows == nil ? self.pinnedFrame : restPinnedFrame
        let todayFrame = restRows == nil ? self.todayFrame : restTodayFrame
        let group = ui.group(for: id, in: store)
        // A picked folder among the dragged rows makes no split (#1972): only tabs go into one.
        let isTab = store.item(id)?.isTab == true && group.allSatisfy { store.item($0)?.isTab == true }
        let combines = id != SidebarListDrop.link
        let half = CraMetrics.rowSpacing / 2
        var target: SidebarListDrop.Target?
        var holding: UUID?
        // Over the dragged rows themselves: the drop would leave them where they are.
        var overOwn = false
        defer { if id != SidebarListDrop.link { _ = splitHold.over(holding, at: now) } }

        if let r = items.first(where: { p.y >= $0.frame.minY - half && p.y < $0.frame.maxY + half }),
           let rid = r.itemID, let parent = r.parent, let item = store.item(rid) {
            let f = (p.y - r.frame.minY) / max(1, r.frame.height)
            let middle = (0.25..<0.75).contains(f)
            let before = SidebarListDrop.Target.insert(parent: parent, index: r.index)
            let after = SidebarListDrop.Target.insert(parent: parent, index: r.index + 1)
            // Inside a dragged folder too, a picked one's as well (#1972).
            if group.contains(rid) || group.contains(where: { isInside(rid, $0) }) {
                target = nil
                overOwn = true
            } else if item.isFolder {
                if f < 0.25 { target = before }
                else if f >= 0.75 { target = store.isExpanded(rid, window: ui.windowID) ? .insert(parent: rid, index: 0) : after }
                else { target = .into(rid) }
            } else if middle && isTab && item.isTab && SplitDropPicks.fit(group.count, into: 1, limit: store.splitPaneLimit) {
                // Arc combines two tabs into a split wherever the target sits (#191), in the
                // target's place: on a pinned tab it is a pinned split (#180). Only after a rest on
                // the row (#942); passing over it reorders. Picked tabs go in together, so more than
                // the split holds reorder instead (SplitDropPicks).
                holding = rid
                var hold = splitHold
                target = hold.over(rid, at: now) ? .split(with: rid, leading: p.x < r.frame.midX) : (f < 0.5 ? before : after)
            } else if middle && isTab && item.isSplit {
                // A full split takes no more (#498): Arc's four, or eight with more panes on. Picked tabs go in
                // together or not at all (SplitDropPicks).
                target = SplitDropPicks.fit(group.count, into: item.children.count, limit: store.splitPaneLimit) ? .into(rid) : nil
            } else if middle && !combines {
                // Arc 1.173.1 takes nothing on a tab's middle (measured: no line, no tab, the tab kept its page).
                target = nil
            } else {
                target = f < 0.5 ? before : after
            }
        } else {
            // Between sections or past the last row: the divider splits pinned from today.
            if p.y < (pinnedFrame.maxY + todayFrame.minY) / 2, !store.isBlank(space: spaceID) {
                target = .insert(parent: space.pinnedContainerID, index: p.y < pinnedFrame.minY ? 0 : store.children(of: space.pinnedContainerID).count)
            } else {
                // The New Tab row may lead Today, so its first tab, not the section, marks the top.
                let firstToday = items.first { $0.parent == space.todayContainerID }?.frame.minY ?? todayFrame.minY
                target = .insert(parent: space.todayContainerID, index: p.y < firstToday ? 0 : store.children(of: space.todayContainerID).count)
            }
        }

        // On cards, a drop between two open folders' cards as drawn goes between them at their parent's level
        // (SidebarDragGap.between), save Dia's band at each card's edge, and a drop on an open folder's card goes in that
        // folder (SidebarDragGap.keep): the gap moves the cards off the rows at rest, and the space between cards and
        // each card's pad hold no row.
        if folderCards && !cardPlan.cards.isEmpty {
            let drawnFrames = rows.map(\.frame)
            let drawnItems = rows.map(\.itemID)
            let gapIndex = rows.firstIndex { $0.key == .gap }
            if let next = SidebarDragGap.between(pointerY: p.y, plan: cardPlan, frames: drawnFrames, items: drawnItems,
                                                 gap: gapIndex, group: store.item(id)?.isFolder == true, restTop: { folder in
                                                     hitRows.first(where: { $0.itemID == folder }).map { $0.frame.minY - SidebarFolderCards.pad }
                                                 }),
               let row = rows.first(where: { $0.itemID == next }), let parent = row.parent {
                holding = nil
                target = .insert(parent: parent, index: row.index)
            } else if combines {
                let place: UUID? = switch target {
                case .insert(let parent, _)?: parent
                case .into(let folder)?: folder
                case .split(let tab, _)?: tab
                case nil: overOwn ? id : nil
                }
                if let place, let kept = SidebarDragGap.keep(pointerY: p.y, plan: cardPlan, frames: drawnFrames, items: drawnItems,
                                                             inside: { place == $0 || isInside(place, $0) }) {
                    target = .insert(parent: kept.folder, index: kept.end == .top ? 0 : store.item(kept.folder)?.children.count ?? 0)
                }
            }
        }

        // Dropping next to itself, or a folder into itself, changes nothing.
        if case .insert(let parent, let index)? = target {
            if group.contains(where: { parent == $0 || isInside(parent, $0) }) {
                target = nil
            } else if group.count == 1, store.item(id)?.parentID == parent, let old = store.item(parent)?.children.firstIndex(of: id), index == old || index == old + 1 {
                target = nil
            }
        }

        // A live folder fills itself: nothing goes into it from outside, and its tabs make no new folders.
        switch target {
        case .into(let f)? where store.liveFolder(containing: f) != nil: target = nil
        case .insert(let parent, _)? where store.liveFolder(containing: parent) != nil && store.item(id)?.parentID != parent: target = nil
        case .split(let tab, _)? where store.liveFolder(containing: tab) != nil: target = nil
        default: break
        }
        // On cards a Tidy Tabs group is drawn as every group, and a group goes into a group, but a Tidy Tabs group holds
        // only tabs and splits and goes into no group (GroupNesting.holds): no place the store refuses.
        if store.settings.folderCards, let dragged = store.item(id) {
            switch target {
            case .into(let g)?, .insert(let g, _)?:
                if let group = store.item(g), group.isFolder, !GroupNesting.holds(dragged, in: group) { target = nil }
            default: break
            }
        }

        var drop = SidebarListDrop(draggedID: id, target: target)
        guard case .insert(let parent, let index)? = target else { return drop }
        let kids = store.item(parent)?.children ?? []
        var y: CGFloat?
        if index < kids.count, let f = items.first(where: { $0.itemID == kids[index] })?.frame {
            y = f.minY - half
        } else if index > 0, let r = items.last(where: { $0.itemID == kids[index - 1] || ($0.itemID.map { isInside($0, kids[index - 1]) } ?? false) }) {
            y = r.frame.maxY + half
        } else if store.item(parent)?.isFolder == true, let f = items.first(where: { $0.itemID == parent })?.frame {
            y = f.maxY + half
        }
        // An empty pinned list shows its own placeholder instead of a line.
        guard let y else { return drop }
        // A group's tabs sit at its header's depth (Arc doesn't indent them), one level in on Open folders on cards.
        let depth = items.first { $0.itemID == parent }
            .map { TabGroupCards.childDepth(tabGroup: store.item(parent)?.isTabGroup == true, depth: $0.depth, cards: folderCards) } ?? 0
        // Arc: the ring's outer edge 2 pt before the favicon, the line's end 3 pt inside the row.
        drop.line = .init(y: y, minX: todayFrame.minX + CraMetrics.rowLeading - SidebarListMetrics.dropLead + CGFloat(depth) * CraMetrics.indent,
                          maxX: todayFrame.maxX - SidebarListMetrics.dropTrail)
        drop.rowAbove = items.last { $0.frame.maxY <= y + 1 }?.itemID
        drop.rowBelow = items.first { $0.frame.minY >= y - 1 }?.itemID
        return drop
    }
}

enum SidebarListMetrics {
    /// Rows either side of the insertion line ease this far apart: not at all, as in Arc (SidebarDragStill, #1760).
    static let nudge: CGFloat = SidebarDragStill.lineNudge
    /// The insertion line's ring (outer size) and stroke, and its ink over the sidebar: Arc 1.172.1
    /// draws #EFEFEC over a #383830 fill, 92 % of the way to white (2x capture, 13 Nov 2026, #422).
    static let dropRing: CGFloat = 8
    static let dropLineWidth: CGFloat = 2
    static let dropLineAlpha: CGFloat = 0.92
    /// The ring starts this far before a row's favicon; the line stops this far inside the row.
    static let dropLead: CGFloat = 2
    static let dropTrail: CGFloat = 3
    /// SwiftUI's .snappy(duration: 0.22, extraBounce: 0), which the list's changes used.
    static let duration: TimeInterval = 0.22
    static let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
    /// Dia 1.60.1's rows sliding for its drag gap (SidebarDragGap): 41 pt in 0.125 s, easing out, measured frame by frame
    /// (28 % of the way at 25 ms, 91 % at 92 ms, 98 % at 108 ms), which is Core Animation's ease-out over 0.125 s.
    static let gapSlide: TimeInterval = 0.125
    static let gapTiming = CAMediaTimingFunction(name: .easeOut)

    /// Arc 1.177 opens folders in 0.2 s with ease-out and closes them with Core Animation's default 0.25 s curve.
    /// The list, glyph and card share the chosen motion. A drag gap uses Dia's slide.
    static func motion(slide: Bool, folderExpanded: Bool?) -> SidebarRowMotion {
        if slide { return SidebarRowMotion(duration: gapSlide, timing: gapTiming) }
        if let folderExpanded {
            return folderExpanded ? SidebarRowMotion(duration: 0.2, timing: gapTiming) : .standard
        }
        return SidebarRowMotion(duration: duration, timing: timing)
    }
}

/// Dia's gap in the list while a drag is over it on cards (SidebarDragGap): an empty row the pointer passes through.
final class DragGapRowView: SidebarRowView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The scroll view of every list in the sidebar: a space's tabs and the Library's pages. Space
/// and Library swipes are read by the window controller's scroll monitor, which has to see every
/// event of a gesture: responsive scrolling takes a gesture's events off that path once it starts
/// over the list, and the swipe then never arrives, or loses its end and stays between two pages
/// (over Library ▸ Downloads, 9 Nov 2026). A horizontal gesture never scrolls a list.
/// It goes on up instead: on the Library's Spaces page the cards scroll sideways under the
/// fingers, or under Shift and a mouse wheel, over a card's list too (Arc 1.171). A whole gesture
/// goes one way (ScrollGestureAxis): decided event by event, a sideways swipe's events that moved
/// more down than across stayed with the list, and the cards jerked (#1022).
final class SidebarListScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    private var axis = ScrollGestureAxis()
    /// For cra://debug?spacesStripSwipe: the events lists kept and sent on since the last reset.
    static var debugRoutes = (own: 0, up: 0)

    override func scrollWheel(with event: NSEvent) {
        let route = axis.route(phase: .init(event.phase), momentum: .init(event.momentumPhase),
                               dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY))
        if route == .up {
            Self.debugRoutes.up += 1
            nextResponder?.scrollWheel(with: event)
            return
        }
        Self.debugRoutes.own += 1
        super.scrollWheel(with: event)
    }
}

extension ScrollGestureAxis.Phase {
    init(_ phase: NSEvent.Phase) {
        if phase.contains(.began) { self = .began }
        else if phase.contains(.changed) { self = .changed }
        else if phase.contains(.ended) { self = .ended }
        else if phase.contains(.cancelled) { self = .cancelled }
        else if phase.contains(.stationary) { self = .stationary }
        else if phase.contains(.mayBegin) { self = .mayBegin }
        else { self = .none }
    }
}

/// Arc 1.171's list scroller (31 Oct 2026, issue #31): AppKit's overlay scroller, shown while
/// scrolling and faded out after, with no track and a 4 pt knob 3 pt in from the sidebar's
/// edge, white at 49 % on dark themes. It is only as wide as the 10 pt gutter right of the rows,
/// so it never covers a row's trailing buttons.
/// With "Show scroll bars: Always" (or Automatic with a mouse) Arc follows the system to a legacy
/// scroller instead (1 Nov 2026, issue #48): always shown, no track, AppKit's legacy knob (5 pt
/// wide, 3 pt in, 1 pt inside its knob rect, 50 % white or black), and its rows give up 8 pt.
/// Forcing overlay there hid the knob: AppKit never fades an overlay knob in while the system
/// prefers legacy. The legacy knob snaps to pixels, as the sidebar can be any width.
final class SidebarScroller: NSScroller {
    var isDarkTheme = true { didSet { if isDarkTheme != oldValue { needsDisplay = true } } }

    /// AppKit flashes an overlay knob as soon as two fingers touch the trackpad over a list, and
    /// a swipe between spaces starts like that: the window's scroll monitor hides the knob until
    /// a gesture turns out to scroll the list (the legacy scroller always shows).
    static var hiddenForSwipe = false {
        didSet { if hiddenForSwipe != oldValue { for s in all.allObjects { s.needsDisplay = true } } }
    }
    /// A legacy knob hides while a swipe between spaces is under way, as Arc's does, instead of sliding along with
    /// the lists (#1319, ListKnobGate.shows).
    static var legacyHiddenForSwipe = false {
        didSet { if legacyHiddenForSwipe != oldValue { for s in all.allObjects { s.needsDisplay = true } } }
    }
    private static let all = NSHashTable<SidebarScroller>.weakObjects()

    override init(frame: NSRect) {
        super.init(frame: frame)
        Self.all.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 10 }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.height > 0 else { return }
        if scrollerStyle == .legacy {
            guard !Self.legacyHiddenForSwipe else { return }
            let r = NSRect(x: bounds.maxX - 8, y: knob.minY + 1, width: 5, height: max(0, knob.height - 2))
            NSColor(white: isDarkTheme ? 1 : 0, alpha: 0.5).setFill()
            NSBezierPath(roundedRect: backingAlignedRect(r, options: .alignAllEdgesNearest), xRadius: 2.5, yRadius: 2.5).fill()
            return
        }
        guard !Self.hiddenForSwipe else { return }
        let r = NSRect(x: bounds.maxX - 7, y: knob.minY + 2, width: 4, height: max(0, knob.height - 4))
        (isDarkTheme ? NSColor.white.withAlphaComponent(0.49) : NSColor.black.withAlphaComponent(0.3)).setFill()
        NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
    }
}

/// The list's document: rows sit on it, it takes drops, hovers and the list's own menu.
final class SpaceListDocument: NSView, NSSpringLoadingDestination {
    weak var list: SpaceListView?
    private(set) var isMouseInside = false

    override var isFlipped: Bool { true }
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        // activeAlways: the key window is often a page, not the sidebar's. A new area under the
        // pointer gets no mouseEntered, so without assumeInside it never sends the mouseExited
        // either (SidebarGlyphButton does the same).
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
        if pointerIsOver { options.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    /// The pointer is on the list's shown part, and a click there would land in this window.
    private var pointerIsOver: Bool {
        guard let w = window, w.isVisible, !NSApp.isHidden,
              shownRect.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) else { return false }
        return Self.topWindowNumber(at: NSEvent.mouseLocation) == w.windowNumber
    }

    /// The window under the pointer is a synchronous window-server call (~1 ms), and AppKit asks for
    /// tracking areas every frame of a space switch, once per space in the strip: 207 ms of the main
    /// thread over six switches. The answer is kept while the pointer stays put, for 0.1 s at most.
    private static var topWindow: (point: NSPoint, at: CFTimeInterval, number: Int)?
    private static func topWindowNumber(at point: NSPoint) -> Int {
        let now = CACurrentMediaTime()
        if let t = topWindow, t.point == point, now - t.at < 0.1 { return t.number }
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        topWindow = (point, now, number)
        return number
    }

    override func mouseEntered(with event: NSEvent) { pointerAt(event) }
    override func mouseMoved(with event: NSEvent) { pointerAt(event) }

    /// The tracking area covers the visible rect, which for another space's list on the strip lies
    /// beside the sidebar, under the page: a pointer there is not on the list (#527).
    private func pointerAt(_ event: NSEvent) {
        guard shows(event) else {
            if isMouseInside { isMouseInside = false; list?.pointerMoved(nil) }
            return
        }
        isMouseInside = true
        list?.pointerMoved(event)
    }

    override func mouseExited(with event: NSEvent) {
        // AppKit sends stray exits while the pointer rests on the list, as a row's buttons show
        // under it. The row lost its hover and hid its ✕ just as the pointer reached it (#196).
        // Keep the hover, and re-arm the area so the real exit still comes.
        if pointerIsOver {
            updateTrackingAreas()
            list?.refreshHover()
            return
        }
        isMouseInside = false
        list?.pointerMoved(nil)
    }

    // Right-click on empty list space; rows have their own menus.
    override func menu(for event: NSEvent) -> NSMenu? { list?.listMenu() }

    /// A double click on empty list space opens the New Tab bar, as Arc's does
    /// (onDidDoubleClickSidebarBackground, command bar source sidebarEmptySpaceDoubleClick, #446).
    /// A press there that moves 3 pt moves the window, as Arc's sidebar background does (#547), an
    /// inactive window's too, as a title bar's press does. The press is this view's own, not AppKit's
    /// background drag, which the floating sidebar's panel can't use (it would tear off the panel).
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var press = WindowDragGesture(source: "sidebar empty space")
    private var allowsWindowDrag: Bool {
        SidebarWindowDrag.movesWindow(in: .emptySpace,
                                      disableEmptySpaceDrag: list?.store.settings.disableSidebarEmptyWindowDrag ?? false)
    }
    override func mouseDown(with event: NSEvent) {
        list?.actions.pressEmptySpace()
        guard event.clickCount == 2, let list else {
            if allowsWindowDrag { press.begin(event) } else { _ = press.finish() }
            return
        }
        _ = press.finish()
        CraLog.note("sidebar empty space double-click: new tab")
        list.actions.openCommandBar(.newTab)
    }
    override func mouseDragged(with event: NSEvent) {
        if allowsWindowDrag { press.drag(event) } else { _ = press.finish() }
    }
    override func mouseUp(with event: NSEvent) { _ = press.finish() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { list?.dragUpdated(sender, entered: true) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { list?.dragUpdated(sender, entered: false) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { list?.dragExited() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { list?.performDrop(sender) ?? false }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        list?.dragExited()
        list?.springEnded()
    }

    func springLoadingUpdated(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions { list?.springUpdated(draggingInfo) ?? .disabled }
    func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) { list?.springHighlightChanged(draggingInfo) }
    func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) { if activated { list?.springActivated() } }
    func springLoadingExited(_ draggingInfo: NSDraggingInfo) { list?.springExited() }
}

extension SidebarStore {
    /// Whether `view`, a sidebar view of `space`, is where the user can see it: in a window that shows that
    /// space, not a page the pager keeps to one side. Rows on screen ask for site icons first.
    func showsSpace(_ space: UUID, in view: NSView, window: UUID?) -> Bool {
        view.window != nil && focusedSpaceID(window: window) == space
    }
}

/// The sidebar's reorder tick: a generic haptic, now (#883). It counts for scenarios, as `SpaceStyleTick` does.
@MainActor
enum SidebarReorderTick {
    static var count = 0

    static func play() {
        count += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

extension NSDraggingItem {
    /// The drag image at `frame`, at its own size the whole drag (#942). setDraggingFrame(_:contents:)
    /// makes the image the item's `.icon` component, which AppKit shrinks to 200 pt wide once the pointer
    /// leaves the view the drag began in; a component of Cra's own key keeps its size (measured on macOS 26
    /// with a 312 pt row: `.icon` 200 pt, two halves or one "row" component 312 pt).
    func setDraggingFrame(_ frame: NSRect, unscaled image: NSImage) {
        draggingFrame = frame
        let size = frame.size
        imageComponentsProvider = {
            let c = NSDraggingImageComponent(key: NSDraggingItem.ImageComponentKey(SidebarDragImage.componentKey))
            c.contents = image
            c.frame = NSRect(origin: .zero, size: size)
            return [c]
        }
    }
}

extension SpaceListView: NSPopoverDelegate {
    /// The ring's picker closed, by a click in the window, Esc or Back: it is no longer open.
    func popoverDidClose(_ notification: Notification) {
        if (notification.object as? NSPopover) === colorPicker?.popover { colorPicker = nil }
    }
}
