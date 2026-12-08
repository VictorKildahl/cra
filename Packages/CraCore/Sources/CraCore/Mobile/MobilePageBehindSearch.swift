import CoreGraphics
import Foundation

/// How the page sits behind the search sheet: pushed back as a card whose top edge is under the
/// status bar. The status band shrinks to nothing above it, so the card's rounded top hugs the
/// page's content.
public enum MobilePageBehindSearch {
    /// The card's distance from each side of the screen.
    public static let sideInset: CGFloat = 10
    /// The card's rounded top, half the device's own corner.
    public static let cornerRadius: CGFloat = 22
    /// How dark the page gets: black at 0.2 over it, which turns a white page #cccccc as in the
    /// TidBITS screenshot.
    public static let dim: CGFloat = 0.2

    /// The page's scale and its shift down, for a screen of `size` whose status bar ends at `safeTop`:
    /// the card's top edge sits right under the status bar.
    public static func transform(in size: CGSize, safeTop: CGFloat) -> (scale: CGFloat, shiftDown: CGFloat) {
        guard size.width > 0 else { return (1, 0) }
        let scale = (size.width - 2 * sideInset) / size.width
        return (scale, safeTop - size.height * (1 - scale) / 2)
    }

    /// The same, `progress` of the way from the page as it is (0) to the card (1): the page
    /// follows the search drawer, its top from the screen's edge to under the status bar.
    public static func transform(in size: CGSize, safeTop: CGFloat, progress: CGFloat)
        -> (scale: CGFloat, shiftDown: CGFloat) {
        guard size.width > 0 else { return (1, 0) }
        let final = transform(in: size, safeTop: safeTop)
        let p = min(1, max(0, progress))
        return (1 + (final.scale - 1) * p, final.shiftDown * p)
    }

    /// Where the page's top goes inside the pushed-back page, `progress` of the way, under a status band ending at
    /// `band`: the scale and the shift then keep it on the band's edge on screen as the card shrinks and moves down.
    /// `edgeMargin` below it, never above: on paper the two cancel out exactly, but in floating point the top came out
    /// at 61.999 999 999 999 986 under a status bar ending at 62, which UIKit takes as under the status bar (a scroll
    /// edge effect put in, then taken out mid-fade; XCTest waited 60 s for that animation to end, 8 Dec 2026).
    public static func pageTop(band: CGFloat, in size: CGSize, safeTop: CGFloat, progress: CGFloat) -> CGFloat {
        let p = min(1, max(0, progress))
        guard p > 0.001 else { return band }
        let scale = transform(in: size, safeTop: safeTop, progress: p).scale
        return band * (1 - p) / max(scale, 0.001) + edgeMargin
    }

    /// A thousandth of a point, a three-thousandth of a pixel: far past a rounding error, far short of anything seen.
    public static let edgeMargin: CGFloat = 0.001
}
