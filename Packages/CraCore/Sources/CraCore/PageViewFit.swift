import CoreGraphics

/// On the Chromium engine a page's own view (WebContentsViewCocoa) sits in Cra's container for it, which Cra sizes
/// to the card's page area. The view follows the container by autoresizing, which keeps whatever offset it has:
/// a view Chromium moves or resizes itself (`WebContentsViewMac::Resize` keeps its top edge, a views host sets its
/// bounds) stays that far off through every window resize and tab switch, until the page is made again. With the
/// view higher than its container, the card's toolbar covered the top of the page, YouTube's search bar under it
/// (GitHub #1037). Cra puts it back each time it lays the page out.
public enum PageViewFit {
    /// How the view sits wrong in its container, as the log says it ("at 0,12 2560x1048 in 2560x1048": x and y up
    /// from the container's bottom left, as AppKit has them), or nil while it fills it within half a point.
    public static func misfit(frame: CGRect, container: CGRect) -> String? {
        let edges = [frame.minX - container.minX, frame.minY - container.minY,
                     frame.maxX - container.maxX, frame.maxY - container.maxY]
        guard edges.contains(where: { abs($0) >= 0.5 }) else { return nil }
        func n(_ v: CGFloat) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", Double(v)) }
        return "at \(n(frame.minX - container.minX)),\(n(frame.minY - container.minY)) \(n(frame.width))x\(n(frame.height))"
            + " in \(n(container.width))x\(n(container.height))"
    }
}
