import CoreGraphics

/// An embedded page's frames in the window during a ⌘S slide; it should not move while its card does.
public struct SidebarSlidePage: Equatable, Sendable {
    private var minX: ClosedRange<CGFloat>?
    private var maxX: ClosedRange<CGFloat>?
    public private(set) var samples = 0
    /// How many widths the page was drawn at: 1 while it keeps its size, one more each time it takes a new one.
    public private(set) var sizes = 0
    private var lastWidth: CGFloat?

    public init() {}

    /// `drawn` is false while the page's own layer still shows its frame from before the slide
    /// (the slide's first layout not yet committed). Until the first drawn sample, that is the
    /// picture from before ⌘S, not the page moving, so it is skipped; after it every sample counts.
    public mutating func record(_ frameInWindow: CGRect, drawn: Bool = true) {
        guard drawn || minX != nil else { return }
        samples += 1
        if lastWidth.map({ abs($0 - frameInWindow.width) > 0.5 }) ?? true { sizes += 1 }
        lastWidth = frameInWindow.width
        minX = Self.widen(minX, frameInWindow.minX)
        maxX = Self.widen(maxX, frameInWindow.maxX)
    }

    public var drift: CGFloat { max(leftEdgeDrift, rightEdgeDrift) }
    /// How far the page's left edge travelled during the slide.
    public var leftEdgeDrift: CGFloat { minX.map { $0.upperBound - $0.lowerBound } ?? 0 }
    /// How far the page's right edge travelled during the slide.
    public var rightEdgeDrift: CGFloat { maxX.map { $0.upperBound - $0.lowerBound } ?? 0 }
    /// The edge away from the sidebar, which stays put in both ways of sliding (#317, #613).
    public func farEdgeDrift(sidebarOnLeft: Bool) -> CGFloat { sidebarOnLeft ? rightEdgeDrift : leftEdgeDrift }
    /// The edge beside the sidebar, which follows the card in a live slide.
    public func nearEdgeDrift(sidebarOnLeft: Bool) -> CGFloat { sidebarOnLeft ? leftEdgeDrift : rightEdgeDrift }

    public static func frame(from: CGRect, to: CGRect, progress p: Double) -> CGRect {
        let p = CGFloat(p)
        return CGRect(x: from.minX + (to.minX - from.minX) * p, y: from.minY + (to.minY - from.minY) * p,
                      width: from.width + (to.width - from.width) * p, height: from.height + (to.height - from.height) * p)
    }

    public var isEmpty: Bool { minX == nil }

    private static func widen(_ r: ClosedRange<CGFloat>?, _ x: CGFloat) -> ClosedRange<CGFloat> {
        guard let r else { return x...x }
        return min(r.lowerBound, x)...max(r.upperBound, x)
    }
}

/// What a page does while ⌘S slides the sidebar in or out.
public enum SidebarSlidePages: String, Sendable, CaseIterable {
    /// Arc's (#613, measured in the reporter's 120 fps side-by-side): the page is sized to its card every frame and
    /// reflows as the card's edge moves, so nothing pops when the slide ends; the edge away from the sidebar stays put.
    case live
    /// Cra's since #317: the page is sized once for where it ends up and the card slides over it.
    case frozen
    /// Cra's default: the page keeps the size it had while its card slides, and takes its new one when the slide ends.
    /// Chromium takes about 100 ms to draw a heavy page at a new width (Wikipedia, recorded at 60 fps, 20 Dec 2026), so a
    /// page resized on each of the slide's 31 frames showed an old picture of itself and then 3–6 different layouts as it
    /// caught up at the end; held, it reflows once.
    case held

    /// Arc's.
    public static let arcs: SidebarSlidePages = .live
    /// What ⌘S does to pages unless CRA_FLAGS picks another.
    public static let standard: SidebarSlidePages = .held
    /// Whether the page is held at its destination size during the slide.
    public var freezesPages: Bool { self == .frozen }
    /// Whether the page keeps the size it had until the slide ends.
    public var holdsPages: Bool { self == .held }
}
