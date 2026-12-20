import CoreGraphics
import Foundation

/// How Arc's Little Arc grows out of the pointer as it opens. Arc lays the window out at its final frame and has the
/// window server draw it scaled around the pointer (`WindowExpansionAnimator`, NSWindow
/// `_setTransformForAnimation:anchorPoint:` driven by a spring). Measured from Arc 1.171 at 60 frames a second,
/// link opened from another app and pointer at the link: widths
/// 24 %, 46 %, 65 %, 89 %, 94 %, 98 %, 99 %, 100 % of the final frame. A critically damped spring of 0.138 s from 17 %
/// fits the first three within 1.5 points and lags the fourth (80 %, not 89 %); the recording repeats frames there, so
/// the fit keeps to the first three and to when it is full size: Arc 1.173.1 (12 link opens, 21 Nov 2026) is at its
/// full size 100–167 ms after its first frame, the spring within 1 % of it by 167 ms.
public enum LittleWindowGrowth {
    public static let startScale: CGFloat = 0.17
    /// The spring's angular frequency (rad/s): 2π / 0.138 s, critically damped.
    public static let omega: Double = 45.5
    /// Arc's first frame drawn (24 %) is this far into the spring.
    public static let firstFrame: Double = 0.0095

    /// Leave the ordered window at its start scale until it is on screen. If the server never
    /// reports it, start the same spring after a quarter second, from the same first frame.
    public static func springStart(onScreen: Bool, ordered: Double, now: Double) -> Double? {
        guard onScreen || now - ordered >= 0.25 else { return nil }
        return now - firstFrame
    }

    /// Only an external link waits for growth. The command card and links from a page keep their own opening order.
    public static func showsBeforePage(url: String, fromOtherApp: Bool, hasOpener: Bool) -> Bool {
        fromOtherApp && !hasOpener && !url.isEmpty && url != "about:blank"
    }

    /// The scale `t` seconds into the spring; 1 once it is within 0.1 % of the full size.
    public static func scale(at t: Double) -> CGFloat {
        guard t > 0 else { return startScale }
        let x = omega * t
        let s = 1 - (1 - startScale) * CGFloat((1 + x) * exp(-x))
        return s > 0.999 ? 1 : s
    }

    /// The window-server transform that draws a window whose frame is `frame` (AppKit coordinates, origin at the
    /// bottom left of the main screen, `screenHeight` tall) at `scale` around `anchor` (a screen point in the same
    /// coordinates). The window server's transform maps the screen (origin top left) into the window: a window at its
    /// own size has a plain translation by its top-left corner, and the anchor stays where it is at every scale.
    public static func transform(frame: CGRect, screenHeight: CGFloat, anchor: CGPoint, scale: CGFloat) -> CGAffineTransform {
        let s = max(scale, 0.01)
        let origin = CGPoint(x: frame.minX, y: screenHeight - frame.maxY)
        let a = CGPoint(x: anchor.x, y: screenHeight - anchor.y)
        return CGAffineTransform(a: 1 / s, b: 0, c: 0, d: 1 / s,
                                 tx: a.x * (1 - 1 / s) - origin.x, ty: a.y * (1 - 1 / s) - origin.y)
    }
}
