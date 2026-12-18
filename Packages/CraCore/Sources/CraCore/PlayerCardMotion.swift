import Foundation

/// How the sidebar player's card opens under the pointer and folds back (GitHub #1818), fitted to Arc 1.177 in giladgd's
/// recording (44 fps, two opens and a fold, 17 Dec 2026): the card grows 0.2 s on one curve both ways, 36 % of the way
/// 28 ms in and 94 % at 0.14 s, and its title row rides the card's top edge, coming out from behind the controls row as
/// it fades in and going back behind it as it fades out. Cra's card was there in two frames, its title row already in
/// place and lit, uncovered by the growing card.
public enum PlayerCardMotion {
    /// The open and the fold.
    public static let duration: Double = 0.2

    /// Arc's curve for both, as cubic Bézier control points (fitted within 0.03 of every frame of both opens and the fold).
    public static let curve: (x1: Double, y1: Double, x2: Double, y2: Double) = (0.15, 0.45, 0.4, 1)

    /// How far the card is on its way `t` seconds into an open or a fold, 0 to 1.
    public static func progress(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        guard t < duration else { return 1 }
        let x = t / duration
        func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s }
        var lo = 0.0, hi = 1.0
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if bezier(mid, curve.x1, curve.x2) < x { lo = mid } else { hi = mid }
        }
        return bezier(lo, curve.y1, curve.y2)
    }

    /// How far below its open place the title row sits with the card `progress` of the way open: on the card's top edge,
    /// so closed it is level with the resting card's top, behind the controls row, and open it is in its own place.
    public static func titleDrop(openHeight: Double, restingHeight: Double, progress: Double) -> Double {
        max(0, openHeight - restingHeight) * (1 - min(max(progress, 0), 1))
    }
}
