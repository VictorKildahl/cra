import AppKit

/// What releasing a sidebar drag over the space's list would do right now. The
/// rows read it to draw the live preview (insertion line, rows easing apart,
/// the row a drop would combine with) and SpaceListView applies it on drop.
struct SidebarListDrop: Equatable {
    enum Target: Equatable {
        /// Before the child at `index` of `parent` (`index == count` appends).
        case insert(parent: UUID, index: Int)
        /// A split of this tab and the dragged one (Arc's drag-to-combine, pinned or Today, #191);
        /// the dragged tab takes the left pane when `leading`, else the right.
        case split(with: UUID, leading: Bool)
        /// Into a folder or a split row.
        case into(UUID)
    }

    struct Line: Equatable {
        var y: CGFloat
        var minX: CGFloat
        var maxX: CGFloat
    }

    /// The dragged row, or `link` for a link from a page or another app (#419).
    var draggedID: UUID
    /// The stand-in for a dragged link, which has no row yet; no item has this id.
    static let link = UUID()
    var isLink: Bool { draggedID == Self.link }
    /// nil while the drop would leave the item where it is.
    var target: Target?
    /// Insertion line in the list's coordinate space.
    var line: Line?
    /// The rows on either side of the line, nudged apart.
    var rowAbove: UUID?
    var rowBelow: UUID?
}

/// Scrolls a space's list while a drag hovers near its top or bottom edge, so
/// with a long pinned list everything past the fold (Today included) stays in reach.
@MainActor
final class DragAutoscroller {
    /// Edge band, and the speed at the very edge in points per second.
    static let band: CGFloat = 48
    static let maxSpeed: CGFloat = 900

    weak var anchor: NSView?
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    /// Starts or stops scrolling for where the pointer is now.
    func update() {
        guard speed() != 0 else { stop(); return }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // A drag keeps the run loop in event-tracking mode.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func speed() -> CGFloat {
        guard NSEvent.pressedMouseButtons != 0, let sv = anchor?.enclosingScrollView, let window = sv.window else { return 0 }
        let p = sv.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let fromTop = sv.isFlipped ? p.y : sv.bounds.height - p.y
        let fromBottom = sv.bounds.height - fromTop
        guard p.x >= 0, p.x <= sv.bounds.width, fromTop >= 0, fromBottom >= 0 else { return 0 }
        if fromTop < Self.band { return -Self.maxSpeed * (1 - fromTop / Self.band) }
        if fromBottom < Self.band { return Self.maxSpeed * (1 - fromBottom / Self.band) }
        return 0
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.05)
        lastTick = now
        let v = speed()
        guard v != 0, let sv = anchor?.enclosingScrollView else { stop(); return }
        let clip = sv.contentView
        var origin = clip.bounds.origin
        origin.y += v * dt * (sv.documentView?.isFlipped ?? true ? 1 : -1)
        let r = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size))
        guard r.origin != clip.bounds.origin else { return }
        clip.scroll(to: r.origin)
        sv.reflectScrolledClipView(clip)
    }
}

/// While a row is dragged, holding it at the sidebar's left or right edge pages to the space on
/// that side, once every SidebarEdgeDrag.delay it stays there (Arc's TablistEdgeDragController,
/// #499). It goes by the pointer, wherever it is: over the list, the page beside it or past the
/// window's edge.
@MainActor
final class SidebarEdgePager {
    weak var anchor: NSView?
    /// Called with the direction to page in.
    var onPage: (SidebarEdgeDrag.Direction) -> Void = { _ in }
    /// `cra://debug?edgeDrag`: a pointer in window coordinates in place of the real one.
    var testPoint: CGPoint?
    private var timer: Timer?
    private var state = SidebarEdgeDrag()

    func start() {
        guard timer == nil else { return }
        state = SidebarEdgeDrag()
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // A drag keeps the run loop in event-tracking mode.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        testPoint = nil
    }

    /// The frame the spaces page in, in window coordinates.
    var pagerFrame: CGRect? {
        guard let anchor, let pager = sequence(first: anchor, next: \.superview).first(where: { $0 is SpacePagerView }),
              pager.window != nil, !pager.isHiddenOrHasHiddenAncestor else { return nil }
        return pager.convert(pager.bounds, to: nil)
    }

    private func tick() {
        guard testPoint != nil || NSEvent.pressedMouseButtons != 0 else { stop(); return }
        let point = testPoint ?? anchor?.window?.mouseLocationOutsideOfEventStream
        let edge = point.flatMap { p in pagerFrame.flatMap { SidebarEdgeDrag.direction(at: p, sidebar: $0) } }
        if let d = state.update(edge, at: CACurrentMediaTime()) { onPage(d) }
    }
}

/// The drag session already draws the moving tab. Show just the other tab and its landing slot.
@MainActor
final class CombineDropPreview: NSView {
    private let slot = NSView()
    private let target = NSView()
    private let icon = SidebarFaviconView.tabRow()
    private let title = NSTextField.sidebarLabel(size: 14)
    private var leading: Bool

    init(leading: Bool, target item: SidebarItem, palette: SpacePalette, favicons: FaviconCache) {
        self.leading = leading
        super.init(frame: .zero)
        let colors = SidebarColors(palette)
        icon.show(favicons.image(forKey: item.tab?.iconKey), flip: favicons.glyphIsDark(forKey: item.tab?.iconKey) == palette.isDark, colors: colors)
        title.stringValue = item.displayTitle
        title.textColor = colors.textPrimary
        target.wantsLayer = true
        target.layer?.masksToBounds = true
        target.addSubview(icon)
        target.addSubview(title)
        slot.wantsLayer = true
        slot.layer?.cornerRadius = CraMetrics.rowCorner
        slot.layer?.cornerCurve = .continuous
        slot.layer?.backgroundColor = colors.textPrimary.withAlphaComponent(0.35).cgColor
        addSubview(target)
        addSubview(slot)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func move(toLeading leading: Bool) {
        guard self.leading != leading else { return }
        self.leading = leading
        place(animated: true)
    }

    override func layout() {
        super.layout()
        place(animated: slot.frame.isEmpty)
    }

    private func place(animated: Bool) {
        guard bounds.width > SplitRowMetrics.cellGap else { return }
        let width = (bounds.width - SplitRowMetrics.cellGap) / 2
        let left = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        let right = left.offsetBy(dx: width + SplitRowMetrics.cellGap, dy: 0)
        icon.frame = NSRect(x: 10, y: (bounds.height - CraMetrics.favicon) / 2, width: CraMetrics.favicon, height: CraMetrics.favicon)
        let start = 10 + CraMetrics.favicon + 9
        title.frame = NSRect(x: start - SidebarText.inset, y: (bounds.height - 17) / 2,
                             width: max(0, width - start - 4), height: 17)
        if slot.frame.isEmpty {
            target.frame = left
            slot.frame = leading ? left : right
            slot.alphaValue = 0
        }
        let animate = animated && !ReduceMotion.isOn
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            (animate ? target.animator() : target).frame = leading ? right : left
            let landing = animate ? slot.animator() : slot
            landing.frame = leading ? left : right
            landing.alphaValue = 1
        }
    }
}
