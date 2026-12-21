import CoreGraphics
import Foundation

/// How Arc's Little Arc grows out of the pointer as it opens. Arc lays the window out at its final frame and has the
/// window server draw it scaled around the pointer (`WindowExpansionAnimator`, NSWindow
/// `_setTransformForAnimation:anchorPoint:` driven by a spring). Measured from Arc 1.171 at 60 frames a second,
/// link opened from another app and pointer at the link: widths
/// 24 %, 46 %, 65 %, 89 %, 94 %, 98 %, 99 %, 100 % of the final frame. A critically damped spring of 0.138 s from 17 %
/// fits the first three within 1.5 points and lags the fourth (80 %, not 89 %); the recording repeats frames there, so
/// the fit keeps to the first three and to when it is full size: Arc 1.173.1 (12 link opens, 21 Nov 2026) is at its
/// full size 100–167 ms after its first frame, the spring 132 ms after its own.
public enum LittleWindowGrowth {
    public static let startScale: CGFloat = 0.17
    /// The spring's angular frequency (rad/s): 2π / 0.138 s, critically damped.
    public static let omega: Double = 45.5
    /// Arc's first frame drawn (24 %) is this far into the spring.
    public static let firstFrame: Double = 0.0095
    /// The scale the window is first drawn at.
    public static var firstScale: CGFloat { scale(at: firstFrame) }

    /// The scale `t` seconds into the spring; 1 once it is within 1 % of the full size, Arc's last step (99 %, 100 %).
    public static func scale(at t: Double) -> CGFloat {
        guard t > 0 else { return startScale }
        let x = omega * t
        let s = 1 - (1 - startScale) * CGFloat((1 + x) * exp(-x))
        return s > 0.99 ? 1 : s
    }

    /// The point the window grows out of: the pointer, or the nearest point of the window's frame when the pointer is
    /// outside it, so the window is never drawn outside its own frame (a window shown on another display than the
    /// pointer's). The frame animation before it started from a rectangle kept inside the frame the same way.
    public static func anchor(pointer: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: min(max(pointer.x, frame.minX), frame.maxX), y: min(max(pointer.y, frame.minY), frame.maxY))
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
