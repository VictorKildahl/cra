import AppKit
import SwiftUI

/// Dia's paging container in AppKit: every space's column (favorites, header, tab list) sits
/// side by side on a strip, the strip follows a swipe 1:1, then a spring settles it on a page.
/// The strip only ever moves by frame. AppKit draws just the views it knows are inside the pager,
/// so a column brought in or kept on screen by a layer translation alone showed blank: the next
/// space while the fingers moved, the last one while a space change sprang (issue #12). Neither
/// the swipe nor the settle lays out or diffs a row.
@MainActor
final class SpacePagerView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let favicons: FaviconCache
    private let strip = NSView()
    private var columns: [UUID: SpaceColumnView] = [:]
    private var tintedFavorites: Set<UUID> = []
    /// The page the strip was placed at, and the width it was placed with.
    private var placedIndex = 0
    private var placedWidth: CGFloat = 0
    private var placedSwipe: CGFloat = 0
    /// Release speed for the next settle, relative to the distance left (Dia's spring).
    private var pendingVelocity: Double = 0
    private var ownSettle: Int?
    /// The settle running on the render server: its page, how far right of it the strip started, its number,
    /// and whether the favorites are held still because both pages show the same ones (#154).
    private var settling: (index: Int, x0: CGFloat, generation: Int, heldFavorites: Bool)?
    private var settleGeneration = 0
    private var settleStarted: CFTimeInterval = 0
    /// Only for the settle's readout: the first frame Cra draws after it began (#613, #1069).
    private var link: CADisplayLink?
    private var awaitingFirstSettleFrame = false
    private static let settleKey = "settle"

    /// Arc's page settle (LibrarySwipe.response, #613; Dia's 0.4 s spring until then), critically damped, picking
    /// up the release speed. The strip's frame is at its page at once and the spring runs on the render server as
    /// an additive offset, so it keeps moving while the main thread is busy: a release switches the space, and
    /// showing the new space's tab can hold the main thread for several frames, where a spring stepped on the
    /// main thread stood still and a flick stopped mid-way (#1069).
    static func settleSpring(from x: CGFloat, velocity: Double) -> CASpringAnimation {
        let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
        spring.keyPath = "position.x"
        spring.isAdditive = true
        spring.fromValue = x
        spring.toValue = 0
        // CASpringAnimation's initialVelocity: the distance to travel per second, as the release's is.
        spring.initialVelocity = velocity
        spring.duration = spring.settlingDuration
        return spring
    }

    init(store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        super.init(frame: .zero)
        wantsLayer = true
        // SidebarView's mask clips the pages with room above the top favorites for notes.
        strip.wantsLayer = true
        addSubview(strip)
        ui.observeSpaceSwipe { [weak self] in self?.swipeChanged() }
        observeSpaces()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // The strip takes no clicks or hovers under the fingers, nor while the Library covers it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        ui.spaceSwipe != 0 || ui.libraryPage != nil ? nil : super.hitTest(point)
    }

    /// The view under a press, even while the strip is ignoring clicks during a swipe; nil when something drawn over
    /// the strip takes the press (the open downloads list, an opened player, a Peek drawn in this window).
    func viewAtPress(_ event: NSEvent) -> NSView? {
        guard let window, event.window === window, let superview, ui.libraryPage == nil,
              visibleRect.contains(convert(event.locationInWindow, from: nil)), !isCovered(at: event.locationInWindow) else { return nil }
        return super.hitTest(superview.convert(event.locationInWindow, from: nil))
    }

    /// Whether the window's own hit test ends in a view in front of the strip: one after it, or after a view that holds
    /// it, among their siblings. While the strip ignores clicks, a press on it lands on a view behind it.
    private func isCovered(at windowPoint: NSPoint) -> Bool {
        guard let content = window?.contentView else { return false }
        let root = content.superview ?? content
        guard let hit = root.hitTest(root.convert(windowPoint, from: nil)) else { return false }
        for case let (view, parent?) in sequence(first: self as NSView, next: \.superview).lazy.map({ ($0, $0.superview) }) {
            guard hit.isDescendant(of: parent) else { continue }
            guard let own = parent.subviews.firstIndex(of: view),
                  let other = parent.subviews.firstIndex(where: { hit.isDescendant(of: $0) }) else { return false }
            return other > own
        }
        return false
    }

    private func observeSpaces() {
        withObservationTracking {
            _ = store.pagedSpaces(window: ui.windowID).map(\.id)
            _ = store.focusedSpaceID(window: ui.windowID)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSpaces() }
        }
        needsLayout = true
    }

    private func swipeChanged() {
        let swipe = ui.spaceSwipe
        if swipe == 0 {
            pendingVelocity = ui.spaceSettleVelocity
            // The settle starts now rather than at the next layout, which comes after the space change's
            // work, so the release can hand it to the render server before that work holds the main thread (#1069).
            let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
            if placedWidth > 0, placedWidth == bounds.width, !ids.isEmpty {
                let index = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)) ?? 0
                let shown = presentedPage
                let origin = shown ?? CGFloat(index)
                let moving = shown.map { abs($0 - CGFloat(index)) > 0.002 } ?? false
                let glassPages = SpacePagerWindow.glassPages(index: index, origin: origin)
                let visiblePages = SpacePagerWindow.visiblePages(count: ids.count, index: index, origin: origin, moving: moving)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let stripSize = NSSize(width: CGFloat(max(1, ids.count)) * bounds.width, height: bounds.height)
                if strip.frame.size != stripSize { strip.setFrameSize(stripSize) }
                materializeColumns(ids: ids, index: index, origin: origin, width: bounds.width, height: bounds.height,
                                   glassPages: glassPages, visiblePages: visiblePages)
                CATransaction.commit()
                placeStrip(at: index, from: shown)
            }
            needsLayout = true
            return
        }
        if placedSwipe == 0 { SpaceListView.endHover(for: ui) }
        // Under the fingers the strip follows at once, without a layout pass. The swipe counts
        // from the space shown, which a release can change before this view lays out.
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        let focused = store.focusedSpaceID(window: ui.windowID)
        let index = ids.firstIndex { $0 == focused } ?? placedIndex
        if placedWidth > 0, !ids.isEmpty {
            let target = CGFloat(index) + swipe
            let glassPages = SpacePagerWindow.glassPages(index: index, origin: target)
            let visiblePages = SpacePagerWindow.visiblePages(count: ids.count, index: index, origin: target, moving: true)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let stripSize = NSSize(width: CGFloat(max(1, ids.count)) * placedWidth, height: bounds.height)
            if strip.frame.size != stripSize { strip.setFrameSize(stripSize) }
            materializeColumns(ids: ids, index: index, origin: target, width: placedWidth, height: bounds.height,
                               glassPages: glassPages, visiblePages: visiblePages)
            CATransaction.commit()
        }
        stopSettle()
        place(index: index, offset: -swipe * placedWidth)
        placedSwipe = swipe
    }

    /// How far the strip shows right of where its frame is, mid-settle.
    private var settleOffset: CGFloat {
        guard settling != nil, let layer = strip.layer, let shown = layer.presentation() else { return 0 }
        return shown.position.x - layer.position.x
    }

    /// The remaining pull past the last space while the column springs back.
    var newSpaceReleaseOffset: CGFloat { max(0, -settleOffset) }

    /// The page currently on screen, including a partially completed spring.
    private var presentedPage: CGFloat? {
        placedWidth > 0 ? -(strip.frame.minX + settleOffset) / placedWidth : nil
    }

    /// Columns with at least a point on screen, for the material readout during a space switch.
    var debugOnscreenColumns: [SpaceColumnView] {
        guard let page = presentedPage else { return [] }
        let viewport = CGRect(x: page * placedWidth, y: 0, width: placedWidth, height: bounds.height)
        return columns.values.filter { $0.frame.intersection(viewport).width >= 1 }
    }

    /// How far left of its page the strip stands now, for a scenario's reading.
    var debugShift: CGFloat { max(0, -(strip.frame.minX + settleOffset + CGFloat(placedIndex) * placedWidth)) }

    /// Mounted count and readiness of columns on screen now (or crossed by the current transition).
    var debugColumnReadout: String {
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        guard !ids.isEmpty else { return "mounted=0/0 ready=0/0 blank=0" }
        let mounted = ids.filter { columns[$0] != nil }.count
        let index = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)) ?? 0
        let origin = presentedPage ?? CGFloat(index)
        let checked = SpacePagerWindow.crossedRange(count: ids.count, fromPage: origin, toIndex: index) ?? index...index
        let ready = checked.filter { i in
            guard let c = columns[ids[i]] else { return false }
            return c.superview === strip && c.isPagerReady
        }.count
        let blank = checked.count - ready
        return "mounted=\(mounted)/\(ids.count) ready=\(ready)/\(checked.count) blank=\(blank)"
    }

    /// The strip at `index`'s page, `offset` points to the right of it.
    private func place(index: Int, offset: CGFloat) {
        let x = -CGFloat(index) * placedWidth + offset
        guard strip.frame.minX != x else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.setFrameOrigin(NSPoint(x: x, y: 0))
        CATransaction.commit()
        holdSharedFavorites()
    }

    /// Between two pages that show one favorites list (#154) the tiles stay where they are,
    /// as Arc's do: each page's copy is held back by the page's offset, the nearer one shown.
    private func holdSharedFavorites() {
        guard placedWidth > 0, settling?.heldFavorites != true else { return }
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        let shown = -strip.frame.minX / placedWidth
        let left = Int(shown.rounded(.down))
        let moving = abs(shown - shown.rounded()) > 0.001
        func list(_ i: Int) -> UUID? { ids.indices.contains(i) ? store.space(ids[i])?.favoritesContainerID : nil }
        let shared = moving && list(left) != nil && list(left) == list(left + 1)
        for (i, id) in ids.enumerated() {
            guard let column = columns[id] else { continue }
            guard shared, i == left || i == left + 1 else { column.holdFavorites(shift: 0, shown: true); continue }
            let dx = column.frame.minX + strip.frame.minX
            column.holdFavorites(shift: -dx, shown: i == Int(shown.rounded()))
        }
    }

    var debugSharedFavoriteTint: String {
        let fills = tintedFavorites.compactMap { columns[$0]?.debugFavoriteSwipeFill }.sorted()
        return fills.isEmpty ? "rest" : fills.joined(separator: ",")
    }

    /// Both copies of a shared list use the same tint, so the handoff between them doesn't change the fill.
    func followSharedFavoriteTint(from: Space, to: Space, palette: SpacePalette, target: SpacePalette,
                                  progress: Double, settleVelocity: Double?) {
        let moving = progress > 0 && from.id != to.id && from.favoritesContainerID == to.favoritesContainerID
        let next: Set<UUID> = moving ? [from.id, to.id] : []
        for id in tintedFavorites.subtracting(next) {
            let landing = id == from.id
            columns[id]?.setFavoriteSwipeTint(nil, settlingTo: landing ? palette : nil,
                                              velocity: landing ? settleVelocity : nil)
        }
        tintedFavorites = next
        if moving {
            let tint = FavoriteSwipeTint(from: palette, to: target, progress: progress)
            for id in next { columns[id]?.setFavoriteSwipeTint(tint) }
        }
    }

    /// A settle onto `index` across pages that all show its favorites (the one beside it, or every page a jump past the
    /// next space crosses, #1488): only the landing page's copy shows, and it runs the strip's spring backwards, so on
    /// screen the tiles stay still (#154).
    private func holdFavoritesStill(index: Int, from x: CGFloat, spring: CASpringAnimation) -> Bool {
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        guard placedWidth > 0, ids.indices.contains(index),
              let crossed = SpaceSettleFavorites.held(from: Double(CGFloat(index) - x / placedWidth), to: index,
                                                      lists: ids.map { store.space($0)?.favoritesContainerID }),
              let landing = columns[ids[index]] else { return false }
        for i in crossed where i != index { columns[ids[i]]?.holdFavorites(shift: 0, shown: false) }
        landing.holdFavorites(shift: 0, shown: true)
        landing.holdFavoritesStill(against: spring, from: x)
        return true
    }

    private func column(for id: UUID, frame: NSRect, pagerVisible: Bool) -> SpaceColumnView {
        if let c = columns[id] { return c }
        let host = SpaceColumnView(spaceID: id, store: store, ui: ui, actions: actions, favicons: favicons,
                                   frame: frame, pagerVisible: pagerVisible)
        columns[id] = host
        strip.addSubview(host)
        return host
    }

    private func materializeColumns(ids: [UUID], index: Int, origin: CGFloat, width: CGFloat, height: CGFloat,
                                    glassPages: ClosedRange<Int>, visiblePages: ClosedRange<Int>) {
        guard !ids.isEmpty else { return }
        let needed = SpacePagerWindow.materializedRange(count: ids.count, index: index, origin: origin)
        for (i, id) in ids.enumerated() {
            let f = NSRect(x: CGFloat(i) * width, y: 0, width: width, height: height)
            let visible = visiblePages.contains(i)
            let fresh: Bool
            let c: SpaceColumnView
            if let existing = columns[id] {
                c = existing
                fresh = false
            } else if needed.contains(i) {
                c = column(for: id, frame: f, pagerVisible: visible)
                fresh = true
            } else {
                continue
            }
            c.prepareControlGlass(glassPages.contains(i))
            let willLayout = SpacePagerWindow.laysOut(fresh: fresh, visible: visible, from: c.frame, to: f)
            if c.frame != f { c.frame = f }
            let caughtUp = c.setPagerVisible(visible, catchUpNow: !willLayout)
            // Lay out newly mounted, caught-up, or resized visible columns before a swipe or
            // render-server settle draws them so no intermediate page flashes blank.
            if (willLayout || caughtUp), width > 0, height > 0 {
                c.layoutSubtreeIfNeeded()
            }
        }
    }

    /// There is no old column on screen after the creation card fades. Start the next
    /// layout on the new Space, just as on the first layout of a window.
    func revealCreatedSpace() {
        if settling != nil { finishSettle() }
        placedWidth = 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width, height = bounds.height
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        for (id, c) in columns where !ids.contains(id) {
            c.removeFromSuperview()
            columns[id] = nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.setFrameSize(NSSize(width: CGFloat(max(1, ids.count)) * width, height: height))
        // Prepare the destination, its swipe neighbors, and both edges of the page currently
        // on screen. A second jump can reverse the spring before the first one lands.
        let index = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)) ?? 0
        let shown = presentedPage
        let origin = shown ?? CGFloat(index)
        let glassPages = SpacePagerWindow.glassPages(index: index, origin: origin)
        let moving = ui.spaceSwipe != 0 || settling != nil || (shown.map { abs($0 - CGFloat(index)) > 0.002 } ?? false)
        let visiblePages = SpacePagerWindow.visiblePages(count: ids.count, index: index, origin: origin, moving: moving)
        materializeColumns(ids: ids, index: index, origin: origin, width: width, height: height,
                           glassPages: glassPages, visiblePages: visiblePages)
        CATransaction.commit()
        placeStrip(at: index, from: shown)
    }

    /// The strip where the space shown and the swipe put it: under the fingers, settling onto a page the space
    /// changed to, or at rest.
    private func placeStrip(at index: Int, from shown: CGFloat?) {
        let width = bounds.width
        let swipe = ui.spaceSwipe
        let moved = index != placedIndex || placedSwipe != 0
        placedIndex = index
        placedWidth = width
        placedSwipe = swipe
        if swipe != 0 {
            // Fingers on the trackpad: follow them exactly.
            stopSettle()
            place(index: index, offset: -swipe * width)
        } else if moved, let shown, abs(shown - CGFloat(index)) > 0.002, width > 0 {
            settle(index: index, from: -(shown - CGFloat(index)) * width)
        } else if let settling, settling.index == index {
            // The frame is at the page; the render server carries the rest.
            place(index: index, offset: 0)
        } else {
            stopSettle()
            place(index: index, offset: 0)
        }
    }

    /// Dia settles pages with a zero-bounce spring that picks up the release speed.
    private func settle(index: Int, from x: CGFloat) {
        stopSettle()
        let spring = Self.settleSpring(from: x, velocity: pendingVelocity)
        pendingVelocity = 0
        place(index: index, offset: 0)
        ownSettle = ui.beginSpaceSettle()
        guard window != nil, let layer = strip.layer else { finishSettle(); return }
        settleGeneration &+= 1
        let generation = settleGeneration
        let held = holdFavoritesStill(index: index, from: x, spring: spring)
        settling = (index, x, generation, held)
        settleStarted = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.settling?.generation == generation { self?.finishSettle() } }
        }
        layer.add(spring, forKey: Self.settleKey)
        CATransaction.commit()
        awaitingFirstSettleFrame = abs(x) > 0.5
        if awaitingFirstSettleFrame {
            let l = displayLink(target: self, selector: #selector(firstSettleFrame))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    /// The first frame Cra draws after the settle began: how far it had gone, for the readout.
    @objc private func firstSettleFrame(_ link: CADisplayLink) {
        link.invalidate()
        self.link = nil
        guard awaitingFirstSettleFrame, let settling, abs(settling.x0) > 0.5 else { return }
        awaitingFirstSettleFrame = false
        let moved = Int(((1 - abs(settleOffset) / abs(settling.x0)) * 100).rounded())
        let late = Int(((link.targetTimestamp - settleStarted) * 1000).rounded())
        CraLog.note("space settle: the first frame went \(moved) % of the way, \(late) ms after the release")
        // Tiles both pages share stand where they were, however far the strip has gone (#154).
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        if placedWidth > 0,
           let crossed = SpacePagerWindow.crossedRange(count: ids.count, fromPage: CGFloat(settling.index) - settling.x0 / placedWidth,
                                                       toIndex: settling.index) {
            let ready = crossed.filter { i in
                guard let c = columns[ids[i]] else { return false }
                return c.superview === strip && c.isPagerReady
            }.count
            CraLog.note("space settle: crossed \(crossed.count) ready \(ready) blank \(crossed.count - ready)")
        }
        if settling.heldFavorites, ids.indices.contains(settling.index),
           let landing = columns[ids[settling.index]] {
            let drift = abs(settleOffset + landing.favoritesHoldOffset)
            CraLog.note("space settle: the shared favorites stood \(Int(drift.rounded())) pt from their place, the strip \(Int(abs(settleOffset).rounded())) pt from its page")
            // One copy on screen: a jump past the next space left the starting page's sliding out under it (#1488).
            let x = strip.frame.minX + settleOffset
            let copies = columns.values
                .filter { $0.showsFavorites && $0.frame.minX + x + $0.favoritesHoldOffset < bounds.width
                    && $0.frame.maxX + x + $0.favoritesHoldOffset > 0 }.count
            CraLog.note("space settle: \(copies) of the shared favorites' copies showed")
        }
    }

    private func finishSettle() {
        let index = settling?.index ?? placedIndex
        if let settling, abs(settling.x0) > placedWidth { needsLayout = true }
        stopSettle()
        place(index: index, offset: 0)
        holdSharedFavorites()
        let ids = store.pagedSpaces(window: ui.windowID).map(\.id)
        let visiblePages = SpacePagerWindow.visiblePages(count: ids.count, index: index, origin: CGFloat(index), moving: false)
        for (i, id) in ids.enumerated() { columns[id]?.setPagerVisible(visiblePages.contains(i)) }
        if let generation = ownSettle {
            ownSettle = nil
            ui.endSpaceSettle(generation)
        }
        SpaceListView.refreshHover(for: ui)
        // The Library's slide and a swipe move every row and button under a resting pointer (#1546).
        PointerHover.sweep(window: window)
    }

    private func stopSettle() {
        if settling?.heldFavorites == true {
            for column in columns.values { column.endFavoritesHold() }
        }
        settling = nil
        strip.layer?.removeAnimation(forKey: Self.settleKey)
        link?.invalidate()
        link = nil
        awaitingFirstSettleFrame = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, settling != nil { finishSettle() }
    }
}
