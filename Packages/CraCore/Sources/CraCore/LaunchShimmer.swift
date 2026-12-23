import Foundation

/// The shimmer that rises up Arc's windows as it starts (#2207). Arc calls it its relaunch animation
/// (software-update-relaunch-animation-* in SoftwareUpdateFeatureFlags), and giladgd's recordings show it on a plain quit
/// and start too. Measured frame by frame on the recording (20 Dec 2026): a soft white band as tall as the window, 42 %
/// white along its middle and clear at its edges, rises from just under the window's bottom to just over its top in
/// 0.4 s, easing out, from the moment the window first draws, over the sidebar and the page alike. Before and after,
/// the window looks as it always does. A least-squares fit of this band to 32 frames by 20 rows of the window left
/// 0.011 of white per sample.
public enum LaunchShimmer {
    /// From the window's first frame to the band gone over its top.
    public static let duration: Double = 0.4
    /// White along the band's middle; it falls off evenly to nothing at the band's edges.
    public static let peakWhite: Double = 0.42
    /// The band's height, against the window's.
    public static let bandHeight: Double = 1
    /// Where the band's middle is, from the window's top (0) to its bottom (1): half the band under the bottom at the
    /// start, half the band over the top at the end, so nothing of it shows at either end.
    public static let startMiddle: Double = 1.5
    public static let endMiddle: Double = -0.5

    /// How far along its way the band is at `fraction` of the time: a quadratic ease out, 1 − (1 − u)².
    public static func progress(_ fraction: Double) -> Double {
        let u = min(max(fraction, 0), 1)
        return 1 - (1 - u) * (1 - u)
    }

    /// The band's middle `time` seconds in, from the window's top (0) to its bottom (1).
    public static func middle(at time: Double) -> Double {
        startMiddle + (endMiddle - startMiddle) * progress(time / duration)
    }

    /// The white over the window at `y` (0 its top, 1 its bottom) `time` seconds in.
    public static func white(atY y: Double, time: Double) -> Double {
        let half = bandHeight / 2
        return peakWhite * max(0, 1 - abs(y - middle(at: time)) / half)
    }

    /// The band's middle at `count` evenly spaced moments from the start to the end, both included: the key frames
    /// Core Animation moves it through, straight between them.
    public static func middles(count: Int) -> [Double] {
        let n = max(count, 2)
        return (0..<n).map { middle(at: duration * Double($0) / Double(n - 1)) }
    }

    /// Whether a browser window that comes up plays it. Only as Cra starts: the windows the launch shows, also when a
    /// web app's launch held them back until Cra was opened (#2072), and not a window opened later. Not the window
    /// onboarding shows at the end of a first launch (Arc's first launch has its own welcome), not a window going back
    /// into full screen (its own move fills the screen), not with Reduce Motion on, and not with Settings ▸ System ▸
    /// Environment ▸ "Show launch animation" off (#2347).
    public static func plays(launching: Bool, onboarding: Bool, enteringFullScreen: Bool, reduceMotion: Bool,
                             showLaunchAnimation: Bool) -> Bool {
        launching && showLaunchAnimation && !onboarding && !enteringFullScreen && !reduceMotion
    }
}
