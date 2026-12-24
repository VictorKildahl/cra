import AppKit

/// Arc's folder preview (Arc 1.171: Previews.FolderPreviewState / FolderPreviewItem /
/// FolderPreviewAction, Arc.FolderPreviewView, setting `folderPreviewEnabled`). Resting the
/// pointer on a closed folder lists every tab in it, nested folders included, most recently used
/// first, each with how long ago it was used, under a "Search <folder>…" field that already has
/// the keys. ↑↓ and ↩ pick a tab, Escape, leaving or a click elsewhere closes it; a row's menu has
/// Copy Link, Open in Split View, Duplicate and Archive (FolderPreviewAction.ContextMenuAction).
/// Timing and geometry: docs/arc-reverse-engineering.md, "Folder previews". On Open folders on cards a closed Tidy
/// Tabs group has one too, and the list ends in Dia's + row, which opens a new tab at the group's end (TabGroupCards);
/// ↑↓ reach it as the last row and ↩ there opens the new tab (FolderPreviewRows.pick).
@MainActor
final class FolderPreviewController {
    static let shared = FolderPreviewController()

    private var panel: FolderPreviewPanel?
    private weak var list: SpaceListView?
    private weak var anchor: SidebarRowView?
    private(set) var folderID: UUID?
    private var showWork: DispatchWorkItem?
    private weak var pendingList: SpaceListView?
    private var closeWork: DispatchWorkItem?
    private weak var returnKeyWindow: NSWindow?
    private var clickMonitor: Any?
    private var resignObserver: Any?
    /// Typing or arrowing keeps the preview open after the pointer leaves; then only Escape, a
    /// pick or a click elsewhere closes it.
    var extended = false

    var isOpen: Bool { panel?.isVisible == true && folderID != nil }
    /// Scenarios: the open preview's content.
    var preview: FolderPreviewView? { isOpen ? panel?.preview : nil }

    /// The list's hovered row changed (nil: the pointer left the rows).
    func hover(_ row: SidebarRowView?, in list: SpaceListView) {
        let folder = row.flatMap { r in r.previewFolderID.map { (r, $0) } }
        showWork?.cancel()
        showWork = nil
        pendingList = nil
        if let (row, id) = folder, id == folderID, isOpen {
            anchor = row
            closeWork?.cancel()
            return
        }
        if isOpen, !panelHovered { scheduleClose() }
        guard let (row, id) = folder, list.store.settings.folderPreviews, list.ui.draggingID == nil,
              Self.canPreview(in: list),
              NSEvent.pressedMouseButtons == 0 else { return }
        let work = DispatchWorkItem { [weak self, weak row, weak list] in
            MainActor.assumeIsolated {
                // A press during the wait may be a drag's: the preview would open under the row it lifts.
                guard let self, let row, let list, row.isHovered, row.previewFolderID == id,
                      Self.canPreview(in: list), !list.store.isExpanded(id, window: list.ui.windowID),
                      NSEvent.pressedMouseButtons == 0, list.ui.draggingID == nil else { return }
                self.open(id, row: row, list: list)
            }
        }
        showWork = work
        pendingList = list
        DispatchQueue.main.asyncAfter(deadline: .now() + FolderPreviewMetrics.openDelay, execute: work)
    }

    private static func canPreview(in list: SpaceListView) -> Bool {
        let ui = list.ui
        return FolderPreviewPresence.opensOnHover(naming: isNaming(in: list.window),
                                                  sidebarMoving: ui.spaceSwipeTracking || ui.spaceSwipe != 0,
                                                  libraryShown: ui.libraryReveal != nil || ui.libraryPage != nil)
    }

    /// A row's or the space's name field has the keys in the sidebar's window.
    private static func isNaming(in window: NSWindow?) -> Bool {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField else { return false }
        return field.delegate is SidebarRowView || field.delegate is SpaceHeaderView
    }

    /// The preview does not move with its folder row; remove it before the sidebar moves.
    /// The controller is shared, so a transition in another browser window leaves it alone.
    func sidebarWillMove(_ ui: SidebarUIState) {
        if pendingList?.ui === ui {
            pendingList?.clearFolderPreviewHover()
            showWork?.cancel()
            showWork = nil
            pendingList = nil
        }
        if list?.ui === ui {
            list?.clearFolderPreviewHover()
            close(keepingNext: true, animated: false)
        }
    }

    func folderDidExpand(_ id: UUID) {
        if folderID == id { close(keepingNext: true) }
    }

    private var panelHovered: Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.cardFrame.contains(NSEvent.mouseLocation)
    }

    func pointerEnteredPanel() { closeWork?.cancel() }

    func pointerLeftPanel() {
        if anchor?.isHovered == true { return }
        scheduleClose()
    }

    private func scheduleClose() {
        guard !extended else { return }
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.panelHovered, self.anchor?.isHovered != true, !self.extended else { return }
                // The pointer moved on, maybe to the next folder, whose preview is on its way: let it come (#743).
                self.close(keepingNext: true)
            }
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FolderPreviewMetrics.closeGrace, execute: work)
    }

    private func open(_ id: UUID, row: SidebarRowView, list: SpaceListView) {
        guard let host = row.window, let folder = list.store.item(id) else { return }
        let items = Self.items(in: id, store: list.store, favicons: list.favicons)
        guard !items.isEmpty else { return }
        let group: TabGroupCards.Group = folder.isLiveFolder ? .liveFolder : folder.isTabGroup ? .tidyTabs
            : folder.isLinkGroup ? .linkGroup : .folder
        let adds = TabGroupCards.previewAddsTab(group, cards: list.store.settings.folderCards)
        let wasOpen = isOpen
        closeWork?.cancel()
        self.list = list
        anchor = row
        folderID = id
        extended = false
        let panel = self.panel ?? FolderPreviewPanel()
        self.panel = panel
        let untitled = TabGroupEdits.containerName(cards: list.store.settings.folderCards)
        panel.preview.show(title: folder.title ?? untitled, items: items, adds: adds)
        // Right of the sidebar (left of one on the right, #464), centred on the folder, kept 18 pt inside the window.
        let size = NSSize(width: FolderPreviewMetrics.width, height: FolderPreviewMetrics.height(rows: items.count + (adds ? 1 : 0)))
        let rowRect = host.convertToScreen(row.convert(row.bounds, to: nil))
        let sidebarRect = host.convertToScreen(list.convert(list.bounds, to: nil))
        let inset = FolderPreviewMetrics.windowInset
        let x = host.sidebarSide.cardMinX(beside: sidebarRect, gap: FolderPreviewMetrics.gapFromSidebar, width: size.width)
        var origin = NSPoint(x: x, y: rowRect.midY - size.height / 2)
        let bounds = host.parent?.frame ?? host.frame
        origin.y = max(min(origin.y, bounds.maxY - inset - size.height), bounds.minY + inset)
        panel.place(card: NSRect(origin: origin, size: size))
        if panel.parent !== host {
            panel.parent?.removeChildWindow(panel)
            host.addChildWindow(panel, ordered: .above)
        }
        if !wasOpen { returnKeyWindow = NSApp.keyWindow === panel ? returnKeyWindow : NSApp.keyWindow }
        panel.present(beside: host.sidebarSide)
        // The field takes the keys at once, as in Arc (its caret blinks as the preview opens).
        panel.makeKey()
        panel.preview.focusSearch()
        installMonitors()
    }

    /// Scenarios (#1527): "open=<0|1> attached=<0|1> visible=<0|1>", whether the controller holds a preview open, and
    /// whether its panel still hangs from a window or is on screen.
    var debugPanelState: String {
        "open=\(isOpen ? 1 : 0) attached=\(panel?.parent != nil ? 1 : 0) visible=\(panel?.isVisible == true ? 1 : 0)"
    }

    /// The window the preview hangs from is going away (the floating sidebar hiding, #1527): the preview goes with it
    /// for good, instead of hiding with it and coming back on the next reveal.
    func hostGoesAway(_ host: NSWindow?) {
        guard let host, panel?.parent === host else { return }
        close(restoreFocus: false)
    }

    func debugOpen(_ id: UUID, row: SidebarRowView, list: SpaceListView) {
        open(id, row: row, list: list)
        extended = true
        if folderID == id { panel?.debugLogMotion(opening: true) }
    }

    func debugClose() {
        preview?.debugPointer(onRow: -1)
        close()
        panel?.debugLogMotion(opening: false)
    }

    /// `keepingNext`: a preview another folder's hover has on its way still comes. Moving straight to the
    /// folder above or below lost it, as closing this one cancelled the next one's open (#743).
    func close(restoreFocus: Bool = true, keepingNext: Bool = false, animated: Bool = true) {
        if !keepingNext {
            showWork?.cancel()
            showWork = nil
            pendingList = nil
        }
        closeWork?.cancel()
        // Off screen with the floating sidebar but still hanging from it, it would come back with the next reveal (#1527).
        guard let panel, FolderPreviewPresence.hasPanelToTakeAway(open: isOpen, visible: panel.isVisible, attached: panel.parent != nil)
        else { folderID = nil; return }
        let wasKey = panel.isKeyWindow
        folderID = nil
        extended = false
        removeMonitors()
        panel.dismiss(animated: animated)
        if restoreFocus, wasKey, let w = returnKeyWindow, w.isVisible { w.makeKey() }
        returnKeyWindow = nil
    }

    private func installMonitors() {
        if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, let panel = self.panel,
                          !panel.owns(e) || !panel.preview.frame.contains(panel.location(of: e)) else { return }
                    // A click on the folder itself opens it; the preview just goes.
                    self.close(restoreFocus: false)
                }
                return e
            }
        }
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close(restoreFocus: false) }
            }
        }
    }

    private func removeMonitors() {
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
        if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
        resignObserver = nil
    }

    /// Every tab under the folder (nested folders included), most recently used first
    /// (FolderPreviewState.allPossibleChildren, sorted by lastVisitDate). A split's panes share one row (#2488).
    static func items(in folderID: UUID, store: SidebarStore, favicons: FaviconCache) -> [FolderPreviewItem] {
        FolderPreviewEntry.rows(store.tabs(under: folderID).map { t in
            (.init(id: t.id, title: t.displayTitle, url: t.tab?.url ?? "",
                   lastVisit: t.tab?.timeLastActiveAt ?? t.createdAt, unread: t.isUnread),
             store.splitContaining(t.id).map { .init(id: $0.id, name: $0.title, focus: $0.split?.focusTabID) })
        })
        .map { entry in
            FolderPreviewItem(entry: entry, icons: entry.panes.map { pane in
                let key = store.item(pane.id)?.tab?.iconKey
                let icon = favicons.image(forKey: key)
                return .init(image: icon, glyphDark: icon == nil ? nil : favicons.glyphIsDark(forKey: key))
            })
        }
    }

    // MARK: Actions

    func pick(_ id: UUID) {
        guard let list else { return }
        close()
        list.ui.keyboardFocusID = nil
        list.store.selectTab(id, window: list.ui.windowID)
    }

    /// The + row: ⌘T's bar, whose tab goes at the end of the group (TypedDestination.group).
    func newTab() {
        guard let list, let id = folderID else { return }
        close()
        list.actions.newTabInGroup(id)
    }

    func openInSplitView(_ id: UUID) {
        guard let list else { return }
        let store = list.store
        close()
        guard let current = store.selectedTabID(window: list.ui.windowID), current != id else {
            store.selectTab(id, window: list.ui.windowID)
            return
        }
        let split: SidebarItem?
        if let s = store.splitContaining(current) {
            store.addToSplit(s.id, tabID: id, at: nil)
            split = store.item(s.id)
        } else {
            split = store.createSplit(with: [current, id], at: current)
        }
        let pane = split.flatMap { store.paneID(for: id, in: $0) } ?? id
        store.selectTab(pane, window: list.ui.windowID)
    }

    func duplicate(_ id: UUID) {
        guard let list else { return }
        close()
        if let copy = list.store.duplicateTab(id) { list.store.selectTab(copy.id, window: list.ui.windowID) }
    }

    func duplicateSplit(_ id: UUID) {
        guard let list else { return }
        close()
        guard let copy = list.store.duplicateSplit(id, window: list.ui.windowID) else { return }
        list.store.selectTab(copy.split?.focusTabID ?? copy.children.first, window: list.ui.windowID)
    }

    /// A tab, or every pane of a split.
    func archive(_ tabs: [UUID]) {
        guard let list else { return }
        for id in tabs { list.store.archiveTab(id, reason: .manual) }
        guard let folderID, list.store.item(folderID) != nil else { return close() }
        let items = Self.items(in: folderID, store: list.store, favicons: list.favicons)
        if items.isEmpty { close() } else { panel?.preview.replaceItems(items) }
    }
}

struct FolderPreviewItem: Equatable {
    struct Icon: Equatable {
        var image: NSImage?
        var glyphDark: Bool?
    }
    var entry: FolderPreviewEntry
    /// One for each pane.
    var icons: [Icon]
    var id: UUID { entry.id }
}

/// Measured on Arc 1.171 (2x window captures and 120 fps recordings, 31 Oct 2026).
enum FolderPreviewMetrics {
    static let width: CGFloat = 240
    static let maxHeight: CGFloat = 320
    static let corner: CGFloat = 10
    static let searchHeight: CGFloat = 48
    /// From the hairline under the search field to the first row.
    static let listInset = FolderPreviewRows.listInset
    static let rowPitch = FolderPreviewRows.rowPitch
    static let rowFill: CGFloat = 44
    static let rowCorner: CGFloat = 4
    static let sideInset: CGFloat = 4
    /// Favicon and magnifier centre, and where the text starts, from the panel's left edge.
    static let iconCenter: CGFloat = 20
    static let textX: CGFloat = 36
    /// From one of a split's favicons to the next, and the room its hairline takes between two titles.
    static let iconPitch: CGFloat = 20
    static let titleGap: CGFloat = 13
    static let gapFromSidebar: CGFloat = 4
    static let windowInset: CGFloat = 18
    // Leave time for the AppKit panel to appear within the observed hover delay.
    static let openDelay: TimeInterval = 0.38
    // At 2x in Arc 1.177, 80% size and zero opacity share one endpoint, full size and opacity the other.
    static let motionDuration: TimeInterval = 0.1
    static let hiddenScale: CGFloat = 0.8
    /// Crossing from the folder to the preview leaves both for a moment.
    static let closeGrace: TimeInterval = 0.1

    /// One row is 98 pt; six and more stop at 320 and scroll. Filtering keeps the size.
    static func height(rows n: Int) -> CGFloat {
        min(searchHeight + 1 + listInset + CGFloat(max(n, 1)) * rowPitch, maxHeight)
    }

    /// "15 hours ago", "1 week ago", as Arc words lastVisitDate.
    static func age(of date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return L10n.tr("Just now") }
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.locale
        f.unitsStyle = .full
        f.dateTimeStyle = .numeric
        return f.localizedString(for: date, relativeTo: now)
    }
}

/// A borderless panel that can take the search field's keys without activating anything else.
final class FolderPreviewPanel: InWindowPanel {
    let preview = FolderPreviewView()
    private var side = SidebarSide.left
    private var dismissal: UUID?
    private static let motionKey = "folderPreviewMotion"
    private static let shadowMargin: CGFloat = 24

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: FolderPreviewMetrics.width, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let container = NSView()
        container.wantsLayer = true
        container.addSubview(preview)
        contentView = container
        // The panel has no WindowServer shadow. This one scales and fades with the card.
        preview.layer?.opacity = 0
        preview.layer?.shadowColor = NSColor.black.cgColor
        preview.layer?.shadowOpacity = 0.32
        preview.layer?.shadowRadius = 10
        preview.layer?.shadowOffset = CGSize(width: 0, height: -4)
    }

    override func cancelOperation(_ sender: Any?) { FolderPreviewController.shared.close() }

    /// The content view is the shadow's margin around the card (#1927).
    override var contentIsClearRoom: Bool { true }

    var cardFrame: NSRect { frame.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin) }

    func place(card: NSRect) {
        let margin = Self.shadowMargin
        setFrame(card.insetBy(dx: -margin, dy: -margin), display: false)
        preview.frame = NSRect(origin: NSPoint(x: margin, y: margin), size: card.size)
        let corner = FolderPreviewMetrics.corner
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.layer?.shadowPath = CGPath(roundedRect: preview.bounds, cornerWidth: corner, cornerHeight: corner, transform: nil)
        CATransaction.commit()
    }

    func present(beside side: SidebarSide) {
        self.side = side
        dismissal = nil
        ignoresMouseEvents = false
        if let layer = preview.layer {
            animate(layer, from: (hiddenTransform(of: layer), 0), to: (CATransform3DIdentity, 1))
        }
        orderFront(nil)
    }

    private func hiddenTransform(of layer: CALayer) -> CATransform3D {
        guard !ReduceMotion.isOn else { return CATransform3DIdentity }
        let scale = FolderPreviewMetrics.hiddenScale
        let edgeX: CGFloat = side == .left ? 0 : 1
        // Keep the edge midpoint fixed relative to AppKit's backing-layer anchor.
        var transform = CATransform3DMakeScale(scale, scale, 1)
        transform.m41 = (edgeX - layer.anchorPoint.x) * layer.bounds.width * (1 - scale)
        transform.m42 = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - scale)
        return transform
    }

    private func animate(_ layer: CALayer, from: (transform: CATransform3D, opacity: Float),
                         to: (transform: CATransform3D, opacity: Float),
                         completion: (() -> Void)? = nil) {
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = from.transform
        scale.toValue = to.transform
        scale.duration = FolderPreviewMetrics.motionDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from.opacity
        fade.toValue = to.opacity
        fade.duration = FolderPreviewMetrics.motionDuration
        let motion = CAAnimationGroup()
        motion.animations = [scale, fade]
        motion.duration = FolderPreviewMetrics.motionDuration
        motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        CATransaction.setDisableActions(true)
        layer.opacity = to.opacity
        layer.add(motion, forKey: Self.motionKey)
        CATransaction.commit()
    }

    /// Scenarios: read the actual animation on the layer before its first frame.
    func debugLogMotion(opening: Bool) {
        guard let layer = preview.layer, let group = layer.animation(forKey: Self.motionKey) as? CAAnimationGroup,
              let tracks = group.animations?.compactMap({ $0 as? CABasicAnimation }),
              let scale = tracks.first(where: { $0.keyPath == "transform" }),
              let fade = tracks.first(where: { $0.keyPath == "opacity" }),
              let hidden = (opening ? scale.fromValue : scale.toValue) as? NSValue else { return }
        let transform = hidden.caTransform3DValue
        let midpoint = CGPoint(x: (side == .left ? 0 : layer.bounds.width) - layer.anchorPoint.x * layer.bounds.width,
                              y: (0.5 - layer.anchorPoint.y) * layer.bounds.height)
        let moved = midpoint.applying(CATransform3DGetAffineTransform(transform))
        let fixed = abs(transform.m11 - 0.8) < 0.001 && hypot(moved.x - midpoint.x, moved.y - midpoint.y) < 0.01
        let hiddenOpacity = (opening ? fade.fromValue : fade.toValue) as? Float
        let coupled = hiddenOpacity == 0 && scale.duration == group.duration && fade.duration == group.duration
        CraLog.note("folder preview \(opening ? "open" : "close") \(side.rawValue): fixed=\(fixed ? 1 : 0) coupled=\(coupled ? 1 : 0) visible=\(isVisible ? 1 : 0)")
    }

    func dismiss(animated: Bool) {
        // Off screen (its sidebar hid with it) there is nothing to fade, and a fade would leave it hanging from the
        // sidebar's panel until it ended (#1527).
        guard animated, !FolderPreviewPresence.goesAtOnce(visible: isVisible), let layer = preview.layer else {
            finishDismissal()
            return
        }
        guard dismissal == nil else { return }
        let id = UUID()
        dismissal = id
        ignoresMouseEvents = true
        let current = layer.presentation() ?? layer
        animate(layer, from: (current.transform, current.opacity), to: (hiddenTransform(of: layer), 0)) { [weak self] in
            MainActor.assumeIsolated {
                // Opened again while it faded: leave it up.
                guard let self, self.dismissal == id else { return }
                self.finishDismissal()
            }
        }
    }

    private func finishDismissal() {
        dismissal = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.layer?.opacity = 0
        preview.layer?.removeAnimation(forKey: Self.motionKey)
        CATransaction.commit()
    }
}

/// The preview's content: the search field, a hairline, then the rows (scrolling past six).
@MainActor
final class FolderPreviewView: NSView, NSTextFieldDelegate {
    private let blur = NSVisualEffectView()
    private let shade = NSView()
    private let outline = CAShapeLayer()
    private let highlight = CAShapeLayer()
    private let searchIcon = NSImageView()
    private let field = NSTextField()
    private let line = NSView()
    private let scroll = NSScrollView()
    private let rowsView = FlippedRowsView()
    private let empty = NSTextField(wrappingLabelWithString: "")
    private var rows: [FolderPreviewRowView] = []
    private var items: [FolderPreviewItem] = []
    private var shown: [FolderPreviewItem] = []
    /// Dia's + row after the tabs, which stays whatever the search finds.
    private var adds = false
    private var selected = 0
    /// Scenarios: where the pointer rests, in window points, in place of the real one. It stays
    /// until a scenario closes the preview, so a real pointer reopening it changes nothing.
    private var debugPointerAt: NSPoint?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: FolderPreviewMetrics.width, height: 200))
        wantsLayer = true
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = NSImage.roundedMask(radius: FolderPreviewMetrics.corner)
        addSubview(blur)
        shade.wantsLayer = true
        shade.layer?.cornerRadius = FolderPreviewMetrics.corner
        shade.layer?.cornerCurve = .circular
        addSubview(shade)
        searchIcon.image = SidebarSymbols.image("magnifyingglass", size: 12, weight: .semibold)
        searchIcon.contentTintColor = FolderPreviewColors.secondary
        addSubview(searchIcon)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = FolderPreviewColors.title
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        addSubview(field)
        line.wantsLayer = true
        addSubview(line)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = rowsView
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(listScrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        // Arc: "No tabs matching that search 🤔", wrapping the emoji onto a second line.
        empty.stringValue = L10n.tr("No tabs matching that search 🤔")
        empty.font = .systemFont(ofSize: 13)
        empty.textColor = FolderPreviewColors.secondary
        empty.alignment = .center
        empty.isHidden = true
        addSubview(empty)
        // Two half-point rims: a grey outline, a faint light line inside it.
        for rim in [outline, highlight] {
            rim.fillColor = nil
            rim.lineWidth = 0.5
            rim.zPosition = 20
            layer?.addSublayer(rim)
        }
        updateLayerColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerColors()
    }

    private func updateLayerColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shade.layer?.backgroundColor = FolderPreviewColors.shade.cgColor
            line.layer?.backgroundColor = FolderPreviewColors.hairline.cgColor
            outline.strokeColor = FolderPreviewColors.edge.cgColor
            highlight.strokeColor = FolderPreviewColors.highlight.cgColor
        }
    }

    func show(title: String, items: [FolderPreviewItem], adds: Bool) {
        field.placeholderAttributedString = NSAttributedString(string: L10n.tr("Search \(title)…"), attributes: [
            .foregroundColor: FolderPreviewColors.secondary, .font: NSFont.systemFont(ofSize: 13),
        ])
        field.stringValue = ""
        self.items = items
        self.adds = adds
        filter()
        scroll.contentView.scroll(to: .zero)
        refreshHover()
    }

    func replaceItems(_ items: [FolderPreviewItem]) {
        self.items = items
        filter(keepSelection: true)
    }

    func focusSearch() { window?.makeFirstResponder(field) }

    // MARK: Filtering

    private func filter(keepSelection: Bool = false) {
        let previous = shown.indices.contains(selected) ? shown[selected].id : nil
        shown = items.filter { $0.entry.matches(field.stringValue) }
        selected = keepSelection ? (shown.firstIndex { $0.id == previous } ?? FolderPreviewRows.keyboardRow(selected, tabs: shown.count, adds: adds) ?? 0) : 0
        let count = shown.count + (adds ? 1 : 0)
        while rows.count < count {
            let r = FolderPreviewRowView(preview: self)
            rows.append(r)
            rowsView.addSubview(r)
        }
        while rows.count > count { rows.removeLast().removeFromSuperview() }
        let now = Date()
        for (i, (r, item)) in zip(rows, shown).enumerated() { r.show(item, now: now, selected: i == selected) }
        if adds { rows[shown.count].showNewTab(selected: selected == shown.count) }
        empty.isHidden = !shown.isEmpty
        needsLayout = true
        refreshHover()
    }

    func controlTextDidChange(_ obj: Notification) {
        FolderPreviewController.shared.extended = true
        filter()
        scroll.contentView.scroll(to: .zero)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            switch FolderPreviewRows.pick(selected, tabs: shown.count, adds: adds) {
            case .tab(let i): FolderPreviewController.shared.pick(shown[i].entry.opens)
            case .newTab: FolderPreviewController.shared.newTab()
            case nil: break
            }
        case #selector(NSResponder.cancelOperation(_:)): FolderPreviewController.shared.close()
        default: return false
        }
        return true
    }

    private func move(by delta: Int) {
        guard let i = FolderPreviewRows.step(from: selected, by: delta, tabs: shown.count, adds: adds) else { return }
        FolderPreviewController.shared.extended = true
        selected = i
        for (j, r) in rows.enumerated() { r.isSelected = j == i }
        rowsView.scrollToVisible(rows[i].frame.insetBy(dx: 0, dy: -FolderPreviewMetrics.listInset))
    }

    // MARK: Layout

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Drawn in the browser window (#1927) the material blurs the page under the preview, not the desktop (#2286).
        blur.groundForOverlay(self)
    }

    /// cra://debug?overlayGround (#2286), its folder= part: what the material blurs, "within" the browser window or "behind" it.
    var debugGround: String { blur.groundReadout }

    override func layout() {
        super.layout()
        let w = bounds.width
        let m = FolderPreviewMetrics.self
        blur.frame = bounds
        shade.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let r = m.corner
        outline.path = CGPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), cornerWidth: r - 0.25, cornerHeight: r - 0.25, transform: nil)
        highlight.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: r - 0.75, cornerHeight: r - 0.75, transform: nil)
        CATransaction.commit()
        let sh = m.searchHeight
        searchIcon.frame = NSRect(x: m.iconCenter - 8, y: (sh - 16) / 2, width: 16, height: 16)
        let fh = field.intrinsicContentSize.height
        // The caret sits at 36 pt; NSTextField draws its text 1 pt inside its frame.
        field.frame = NSRect(x: m.textX - 1, y: (sh - fh) / 2, width: w - m.textX - 12, height: fh)
        line.frame = NSRect(x: 0, y: sh, width: w, height: 1)
        let top = sh + 1
        scroll.frame = NSRect(x: 0, y: top, width: w, height: bounds.height - top)
        rowsView.frame = NSRect(x: 0, y: 0, width: w, height: m.listInset + CGFloat(rows.count) * m.rowPitch)
        for (i, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: m.listInset + CGFloat(i) * m.rowPitch, width: w, height: m.rowPitch)
        }
        let ew: CGFloat = 192
        let eh = empty.sizeThatFits(NSSize(width: ew, height: 200)).height
        // With no tab found, the + row leads the list and the line sits under it.
        let listTop = top + (adds ? m.listInset + m.rowPitch : 0)
        empty.frame = NSRect(x: (w - ew) / 2, y: listTop + (bounds.height - listTop - eh) / 2, width: ew, height: eh)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        FolderPreviewController.shared.pointerEnteredPanel()
        refreshHover()
    }

    override func mouseMoved(with event: NSEvent) { refreshHover() }

    override func mouseExited(with event: NSEvent) {
        FolderPreviewController.shared.pointerLeftPanel()
        refreshHover()
    }

    @objc private func listScrolled() { refreshHover() }

    /// Lights the one row under the pointer, if any, and no other. The preview works it out whenever
    /// the pointer moves or the list scrolls: rows that tracked the pointer themselves stayed lit as
    /// the list scrolled under a still pointer, several at once (#544).
    private func refreshHover() {
        var row: Int?
        if let w = window, w.isVisible {
            let clip = scroll.contentView
            let p = clip.convert(debugPointerAt ?? w.mouseLocationOutsideOfEventStream, from: nil)
            if p.x >= clip.bounds.minX, p.x < clip.bounds.maxX {
                row = FolderPreviewRows.row(atY: p.y - clip.bounds.minY, offset: clip.bounds.minY,
                                            height: clip.bounds.height, count: rows.count)
            }
        }
        for (i, r) in rows.enumerated() { r.isHovered = i == row }
    }

    fileprivate func menu(for row: FolderPreviewRowView) -> NSMenu? {
        guard let i = rows.firstIndex(where: { $0 === row }), shown.indices.contains(i) else { return nil }
        let entry = shown[i].entry
        let c = FolderPreviewController.shared
        let m = NSMenu()
        m.autoenablesItems = false
        c.extended = true
        MenuItems.add(m, action: "copyURL", title: entry.isSplit ? L10n.tr("Copy Links") : L10n.tr("Copy Link")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(CleanURL.links(entry.panes.map(\.url).filter { !$0.isEmpty }), forType: .string)
        }
        if entry.isSplit {
            MenuItems.add(m, L10n.tr("Duplicate")) { c.duplicateSplit(entry.id) }
        } else {
            MenuItems.add(m, L10n.tr("Open in Split View")) { c.openInSplitView(entry.id) }
            MenuItems.add(m, action: "duplicateTab", title: L10n.tr("Duplicate")) { c.duplicate(entry.id) }
        }
        m.addItem(.separator())
        MenuItems.add(m, FolderPreviewEntry.archiveTitle) { c.archive(entry.panes.map(\.id)) }
        return m
    }

    // MARK: Scenarios

    /// The fill and search text actually assigned to the open card.
    func debugLogTones(_ label: String) {
        func tone(_ color: NSColor?) -> String {
            guard let rgb = color?.usingColorSpace(.sRGB) else { return "none" }
            return rgb.brightnessComponent > 0.5 ? "light" : "dark"
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = shade.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
            CraLog.note("folder preview tones \(label): fill=\(tone(fill)) text=\(tone(field.textColor))")
            func ink(_ color: CGColor?) -> String {
                guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return "none" }
                return "\(Int((rgb.redComponent * 255).rounded()))/\(Int((rgb.alphaComponent * 100).rounded()))"
            }
            CraLog.note("folder preview trim \(label): edge=\(ink(outline.strokeColor)) highlight=\(ink(highlight.strokeColor)) separator=\(ink(line.layer?.backgroundColor))")
        }
    }

    /// cra://debug?folderPreviewPointer=<n>: the pointer comes to rest on the middle of the nth row.
    func debugPointer(onRow n: Int) {
        guard rows.indices.contains(n) else { debugPointerAt = nil; return }
        debugPointerAt = rows[n].convert(NSPoint(x: rows[n].bounds.midX, y: rows[n].bounds.midY), to: nil)
        refreshHover()
    }

    /// cra://debug?folderPreviewScroll=<n>: the list scrolled n rows down, the pointer left where it is.
    func debugScroll(rows n: Int) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(n) * FolderPreviewMetrics.rowPitch))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// cra://debug?folderPreviewLit=<label>: the rows the pointer's highlight is on, and how far the
    /// list is scrolled.
    var debugLit: [Int] { rows.indices.filter { rows[$0].isHovered } }
    /// cra://debug?folderPreviewSelected=: the keyboard's row.
    var debugSelected: Int { selected }
    var debugTop: CGFloat { scroll.contentView.bounds.minY }

    /// cra://debug?folderPreviewRows=: each row's title as drawn, the + row's after its plus.
    var debugRows: [String] { rows.map(\.debugTitle) }

    /// cra://debug?folderPreviewTips=: each row's tooltip, "-" for a row without one.
    var debugTips: [String] { rows.map(\.debugTip) }

    /// cra://debug?folderPreviewMenu=<n>: the nth row's menu, "-" for a separator; `press` picks the item of that title.
    func debugMenu(row n: Int, press: String?) -> String {
        guard rows.indices.contains(n), let menu = menu(for: rows[n]) else { return "none" }
        let read = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: ", ")
        if let i = menu.items.firstIndex(where: { $0.title == press }) { menu.performActionForItem(at: i) }
        return read
    }

    /// cra://debug?folderPreviewClick=<n>: the nth row clicked.
    func debugClick(row n: Int) {
        if rows.indices.contains(n) { rows[n].activate() }
    }
}

private final class FlippedRowsView: NSView {
    override var isFlipped: Bool { true }
}

/// One tab in the preview: favicon, title and "15 hours ago", or a split with a favicon for each pane (#2488). The
/// pointer's highlight (the preview sets it) shows beside the keyboard's (Arc shows both at once, in the same fill). Or
/// Dia's + row at the end of a group's: a plus where the favicon sits, in the magnifier's size and tone, and "New Tab".
final class FolderPreviewRowView: NSView {
    private weak var preview: FolderPreviewView?
    private let fill = CALayer()
    private var favicons = [SidebarFaviconView(size: 16)]
    /// The + row's plus, rasterized once for each appearance in the magnifier's tone: the preview follows the browser's
    /// appearance (FolderPreviewColors), so refresh() picks the one for the row's.
    private static let plusImages = (light: plusImage(dark: false), dark: plusImage(dark: true))
    private static func plusImage(dark: Bool) -> NSImage {
        let symbol = SidebarSymbols.image("plus", size: 12, weight: .semibold)
        let s = symbol?.size ?? .zero
        var resolved = NSColor.clear
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = NSColor(cgColor: FolderPreviewColors.secondary.cgColor) ?? .clear
        }
        let tone = resolved
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            symbol?.draw(in: NSRect(x: ((rect.width - s.width) / 2).rounded(), y: ((rect.height - s.height) / 2).rounded(),
                                    width: s.width, height: s.height))
            tone.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
    private let plus = CALayer()
    /// The + row: a click opens a new tab in the group, not a tab.
    private var opensNewTab = false
    private var titles = [FolderPreviewRowView.titleLabel()]
    /// Between a split's two titles, as in the open folder's row.
    private let titleLine = NSView()
    private let age = NSTextField.sidebarLabel(size: 11)
    private let badge = CALayer()
    private var item: FolderPreviewItem?
    var isSelected = false { didSet { if isSelected != oldValue { refresh() } } }
    var isHovered = false { didSet { if isHovered != oldValue { refresh() } } }

    init(preview: FolderPreviewView) {
        self.preview = preview
        super.init(frame: .zero)
        wantsLayer = true
        fill.cornerRadius = FolderPreviewMetrics.rowCorner
        fill.actions = ["backgroundColor": NSNull()]
        layer?.addSublayer(fill)
        addSubview(favicons[0])
        addSubview(titles[0])
        titleLine.wantsLayer = true
        titleLine.isHidden = true
        addSubview(titleLine)
        age.textColor = FolderPreviewColors.secondary
        addSubview(age)
        badge.cornerRadius = 3
        layer?.addSublayer(badge)
        plus.contentsGravity = .center
        plus.actions = ["hidden": NSNull(), "position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        plus.isHidden = true
        layer?.addSublayer(plus)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func titleLabel() -> NSTextField {
        let label = NSTextField.sidebarLabel(size: 13)
        label.lineBreakMode = .byTruncatingTail
        label.textColor = FolderPreviewColors.title
        return label
    }

    /// Rows are reused as the search changes the list: as many favicons and titles as this one has.
    private func fit<V: NSView>(_ views: inout [V], to count: Int, make: () -> V) {
        while views.count > count { views.removeLast().removeFromSuperview() }
        while views.count < count {
            let v = make()
            views.append(v)
            addSubview(v)
        }
    }

    override var isFlipped: Bool { true }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // The plus is drawn again for the new scale.
        needsLayout = true
    }

    func show(_ item: FolderPreviewItem, now: Date, selected: Bool) {
        opensNewTab = false
        plus.isHidden = true
        age.isHidden = false
        self.item = item
        fit(&favicons, to: item.icons.count) { SidebarFaviconView(size: 16) }
        updateFavicons()
        show(titles: item.entry.titles)
        // Arc's rows carry the macOS tooltip with the tab's whole name, cut short in the row or not (Arc 1.177): live
        // folder pull requests that start alike ("feat: [ABC-123] …") read the same up to the row's end.
        toolTip = item.entry.tip
        age.stringValue = FolderPreviewMetrics.age(of: item.entry.lastVisit, now: now)
        badge.isHidden = !item.entry.unread
        isSelected = selected
        refresh()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFavicons()
        refresh()
    }

    private func show(titles texts: [String]) {
        fit(&titles, to: texts.count, make: Self.titleLabel)
        for (label, text) in zip(titles, texts) { label.stringValue = text }
        titleLine.isHidden = texts.count < 2
    }

    private func updateFavicons() {
        guard let item else { return }
        var colors = SidebarColors()
        colors.isDark = FolderPreviewColors.isDark(effectiveAppearance)
        for (view, icon) in zip(favicons, item.icons) { view.show(icon.image, flip: icon.glyphDark == colors.isDark, colors: colors) }
    }

    /// Dia's + row: "New Tab" after a plus, one line. ↑↓ select it as the last row, and with no tab found it is the
    /// selection.
    func showNewTab(selected: Bool) {
        opensNewTab = true
        item = nil
        fit(&favicons, to: 0) { SidebarFaviconView(size: 16) }
        plus.isHidden = false
        show(titles: [L10n.tr("New Tab")])
        toolTip = nil
        age.stringValue = ""
        age.isHidden = true
        badge.isHidden = true
        isSelected = selected
        refresh()
        needsLayout = true
    }

    /// cra://debug?folderPreviewTips=: the row's macOS tooltip, "-" without one.
    var debugTip: String { toolTip ?? "-" }

    /// cra://debug?folderPreviewRows=: the title as drawn, after "+ " on the + row with its plus showing. A split's as
    /// "<favicons> icons: <title> | <title>".
    var debugTitle: String {
        let text = titles.map(\.stringValue).joined(separator: titleLine.isHidden ? " " : " | ")
        return (opensNewTab && !plus.isHidden ? "+ " : favicons.count > 1 ? "\(favicons.count) icons: " : "") + text
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fill.backgroundColor = isSelected || isHovered ? FolderPreviewColors.rowFill.cgColor : nil
            badge.backgroundColor = FolderPreviewColors.title.cgColor
            titleLine.layer?.backgroundColor = FolderPreviewColors.hairline.cgColor
        }
        plus.contents = FolderPreviewColors.isDark(effectiveAppearance) ? Self.plusImages.dark : Self.plusImages.light
    }

    override func layout() {
        super.layout()
        let m = FolderPreviewMetrics.self
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = CGRect(x: m.sideInset, y: 0, width: bounds.width - 2 * m.sideInset, height: m.rowFill)
        badge.frame = CGRect(x: bounds.width - m.sideInset - 12 - 6, y: (m.rowFill - 6) / 2, width: 6, height: 6)
        plus.frame = CGRect(x: m.iconCenter - 8, y: (m.rowFill - 16) / 2, width: 16, height: 16)
        plus.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        for (i, favicon) in favicons.enumerated() {
            favicon.frame = NSRect(x: m.iconCenter - 8 + CGFloat(i) * m.iconPitch, y: (m.rowFill - 16) / 2, width: 16, height: 16)
        }
        let textX = m.textX + CGFloat(max(0, favicons.count - 1)) * m.iconPitch
        let right = bounds.width - m.sideInset - (badge.isHidden ? 10 : 24)
        let th = titles[0].intrinsicContentSize.height, ah = age.intrinsicContentSize.height
        // Arc: the title's caps start 8 pt into the row, the age line ends 35.5 pt in. The + row's one line is centred,
        // on a whole point.
        let top = opensNewTab ? ((m.rowFill - th) / 2).rounded() : (m.rowFill - th - ah) / 2
        if titles.count == 1 {
            titles[0].frame = NSRect(x: textX - SidebarText.inset, y: top, width: right - textX + 2 * SidebarText.inset, height: th)
        } else {
            let widths = FolderPreviewEntry.widths(of: titles.map { $0.intrinsicContentSize.width.rounded(.up) - 2 * SidebarText.inset },
                                                   room: right - textX, gap: m.titleGap)
            var x = textX
            for (i, (label, width)) in zip(titles, widths).enumerated() {
                if i > 0 { titleLine.frame = NSRect(x: (x - m.titleGap / 2).rounded(.down), y: top + (th - 12) / 2, width: 1, height: 12) }
                label.frame = NSRect(x: x - SidebarText.inset, y: top, width: width + 2 * SidebarText.inset, height: th)
                x += width + m.titleGap
            }
        }
        age.frame = NSRect(x: textX - SidebarText.inset, y: top + th, width: right - textX + 2 * SidebarText.inset, height: ah)
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        activate()
    }

    /// A click: the tab comes to the front, or the + row opens a new tab in the group.
    func activate() {
        if opensNewTab { FolderPreviewController.shared.newTab() } else if let id = item?.entry.opens { FolderPreviewController.shared.pick(id) }
    }

    override func mouseDown(with event: NSEvent) {}

    override func menu(for event: NSEvent) -> NSMenu? { preview?.menu(for: self) }
}
