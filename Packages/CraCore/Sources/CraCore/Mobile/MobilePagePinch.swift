import CoreGraphics

/// Pinching in on a page that isn't zoomed. With the site's Pinch to Summarize on it summarizes the page, as in Arc
/// Search. Switched off, the pinch opens the tab row, as Safari's opens its tab overview (#2652, not in Arc Search).
public enum MobilePagePinch {
    public enum Action: Equatable, Sendable { case summarize, tabRow }

    /// What a pinch does on this page. Nothing where Pinch to Summarize is on but the phone can't summarize: such a phone
    /// doesn't show the switch, so nobody chose the tab row there.
    public static func action(pinchToSummarize: Bool, canSummarize: Bool) -> Action? {
        guard pinchToSummarize else { return .tabRow }
        return canSummarize ? .summarize : nil
    }

    /// Whether a pinch on this page may be ours: there is nothing to zoom out of. Which way the fingers go isn't known
    /// yet as iOS asks: closing ones can read 1.0001, and a check for less than 1 there refused most quick pinches.
    public static func starts(zoom: CGFloat, minimumZoom: CGFloat) -> Bool { zoom <= minimumZoom + 0.01 }

    public enum Turn: Equatable, Sendable { case together, apart }

    /// Which way the fingers go, once they have moved enough to tell. Apart is the page's own zoom, and ours is over.
    public static func turn(scale: CGFloat) -> Turn? {
        if scale < 0.98 { return .together }
        return scale > 1.02 ? .apart : nil
    }

    /// How far the page has shrunk towards its card in the row: 0 is the whole page, 1 the card, at half the fingers' distance.
    public static func rowProgress(scale: CGFloat) -> CGFloat {
        min(1, max(0, (1 - scale) / 0.5))
    }

    /// Whether letting go does it; a smaller pinch falls back to the page.
    public static func commits(scale: CGFloat) -> Bool { scale < 0.78 }
}
