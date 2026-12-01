import CoreGraphics
import Foundation

/// The thin glowing line along the bottom bar's top edge while the page on screen loads (asked for
/// on 1 Dec 2026). It grows from nothing as a load starts, with the page's progress, never back.
/// When the load is over it runs to the full width, holds it a moment, and fades out from left to
/// right as the whole line fades.
public struct MobileLoadingBar: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Nothing loading: not on screen.
        case hidden
        /// A load under way, `progress` of the way.
        case loading
        /// The load is over: the line runs to the full width, then fades.
        case finishing
    }

    public private(set) var phase: Phase = .hidden
    /// How far the load has come, 0 to 1; it only moves forward within one load.
    public private(set) var progress: Double = 0

    /// The line's thickness (asked for on 1 Dec 2026: 2 pt, then 1, then 2 again, then 4/3): 4 px on a 3× screen,
    /// 2 either side of the edge it is centred on, so both its edges land on whole pixels.
    public static let thickness: CGFloat = 4.0 / 3.0
    /// The glow round the line, in the line's own colours (asked for on 1 Dec 2026): how far its
    /// blur spreads (32 pt, then 28), and how tall a band along the line casts it.
    public static let glowRadius: CGFloat = 28
    public static let glowCore: CGFloat = 6
    /// A second, tight glow stacked on the wide one (asked for on 1 Dec 2026): the same colours, cast by a band the
    /// line's own size, blurred only this far (8 pt, then 4).
    public static let tightGlowRadius: CGFloat = 4
    /// How opaque the wide glow is (asked for on 1 Dec 2026: 0.6, then half as much again, then a tenth more, then
    /// 0.4 once the tight glow was stacked on it), and the tight one (`tightGlowRadius`).
    public static let glowOpacity: Double = 0.4
    public static let tightGlowOpacity: Double = 0.99
    /// How long the line takes to fade in as a load starts, and to follow the page's progress.
    public static let appear: Double = 0.15
    public static let grow: Double = 0.25
    /// How the line runs to the full width once the load is over (asked for on 1 Dec 2026): in one
    /// curve whose speed builds up over `finishEaseIn` rather than starting flat out, then falls away
    /// exponentially (`finishSlowdown` its time constant), so most of the way goes by in a tenth of
    /// a second and the rest settles calmly by `finishDuration`. Before, a straight 50 ms dash to
    /// 70% set off at full speed and then settled.
    public static let finishDuration: Double = 0.45
    public static let finishEaseIn: Double = 0.02
    public static let finishSlowdown: Double = 0.08

    /// How much of the run to the full width is done `time` seconds in, 0 to 1: the run's speed is
    /// `(1 - e^(-t/finishEaseIn)) · e^(-t/finishSlowdown)`, its distance that speed's integral,
    /// scaled to end exactly at 1 at `finishDuration`.
    public static func finishShare(after time: Double) -> Double {
        let b = finishSlowdown, c = 1 / (1 / finishEaseIn + 1 / finishSlowdown)
        func covered(_ t: Double) -> Double { b * (1 - exp(-t / b)) - c * (1 - exp(-t / c)) }
        let t = min(max(time, 0), finishDuration)
        return covered(t) / covered(finishDuration)
    }

    /// How long the line then fades out, from its left end to its right (asked for on 1 Dec 2026;
    /// before, all of it at once in 0.3 s).
    public static let fade: Double = 0.45
    /// How long the line holds the full width before its fade starts (asked for on 1 Dec 2026).
    public static let fadeDelay: Double = 0.1
    /// How much of the line's width the fade's soft edge spans as it sweeps across.
    public static let fadeEdge: Double = 0.3

    public init() {}

    /// The line for a page that is `isLoading` at `progress`, picked up without a transition, as
    /// when another tab comes on screen: a page that has loaded shows none.
    public init(isLoading: Bool, progress: Double) {
        if isLoading {
            phase = .loading
            self.progress = Self.clamp(progress)
        }
    }

    /// The page reports `isLoading` at `progress`. Returns whether the line changed.
    @discardableResult
    public mutating func update(isLoading: Bool, progress: Double) -> Bool {
        let before = self
        switch (phase, isLoading) {
        case (.loading, true):
            self.progress = max(self.progress, Self.clamp(progress))
        case (.loading, false):
            phase = .finishing
            self.progress = 1
        case (_, true):
            // A new load, also one that starts while the last one's line is still fading.
            phase = .loading
            self.progress = Self.clamp(progress) < 1 ? Self.clamp(progress) : 0
        case (_, false):
            break
        }
        return self != before
    }

    /// The finishing line has faded out.
    public mutating func faded() {
        guard phase == .finishing else { return }
        phase = .hidden
        progress = 0
    }

    /// The line's width along a bar `width` wide.
    public func width(in width: CGFloat) -> CGFloat {
        switch phase {
        case .hidden: 0
        case .finishing: width
        case .loading: width * CGFloat(progress)
        }
    }

    /// Where along an edge `width` wide whose top corners are rounded to `cornerRadius` the line
    /// runs: only the flat part between them (asked for on 1 Dec 2026), as the drawer grown out of
    /// the bar rounds its corners. The corners are continuous, so their curve reaches
    /// `continuousCorner` times the radius in from each side.
    public static func span(width: CGFloat, cornerRadius: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let inset = min(width / 2, max(0, cornerRadius) * continuousCorner)
        return (inset, width - 2 * inset)
    }

    /// How far in a continuous corner's curve reaches, as a share of its radius.
    public static let continuousCorner: CGFloat = 1.528

    private static func clamp(_ progress: Double) -> Double { min(1, max(0, progress)) }
}
