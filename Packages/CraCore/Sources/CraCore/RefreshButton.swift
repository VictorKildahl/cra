import Foundation

/// What the refresh button (↻ in the sidebar's address row, Developer Mode's title row and the toolbar) shows while its
/// page loads, as Arc does (#1733, from giladgd's recordings of Arc on #942, 15 Dec 2026):
/// - ↻ stays for the first moments of a load and turns into ✕ only if the page is still loading `stopDelay` after the
///   load started. A quick load never shows ✕. (Measured in his 35 fps capture: ✕ began swapping in 0.33 s after Arc's
///   waiting pill started to fade in, and that pill itself starts about 0.15 s after a load does, seen against the
///   button's own press and spin in his other capture: about half a second in all.)
/// - With Refresh (Ignore Cache) chosen for the site, the double-headed ↻ never turns into ✕: it spins once clockwise
///   as a load starts and once anticlockwise as it ends (`spin`).
/// - In Developer Mode the button never turns into ✕ either.
/// A click while the page loads stops it whatever the button shows (MainWindowController's reload action).
public enum RefreshButton {
    public enum Glyph: Equatable, Sendable {
        case reload
        case ignoreCacheReload
        case stop
    }

    /// How long a load runs before ↻ turns into ✕.
    public static let stopDelay: TimeInterval = 0.5

    /// The glyph for a page that has been loading for `loadingFor` seconds (nil when it isn't loading).
    public static func glyph(loadingFor: TimeInterval?, ignoresCache: Bool, developerMode: Bool) -> Glyph {
        let rest: Glyph = ignoresCache ? .ignoreCacheReload : .reload
        guard let loadingFor, !ignoresCache, !developerMode else { return rest }
        return loadingFor >= stopDelay ? .stop : rest
    }

    /// How long after `loadingFor` the glyph changes on its own (↻ turning into ✕), or nil when it won't.
    public static func nextChange(loadingFor: TimeInterval?, ignoresCache: Bool, developerMode: Bool) -> TimeInterval? {
        guard let loadingFor, !ignoresCache, !developerMode, loadingFor < stopDelay else { return nil }
        return stopDelay - loadingFor
    }

    public enum Spin: Equatable, Sendable {
        case clockwise
        case anticlockwise
    }

    /// The double-headed ↻'s turn when a load starts (clockwise) or ends (anticlockwise); nil for ↻ and for no change.
    public static func spin(wasLoading: Bool, isLoading: Bool, ignoresCache: Bool) -> Spin? {
        guard ignoresCache, wasLoading != isLoading else { return nil }
        return isLoading ? .clockwise : .anticlockwise
    }

    /// One button's state across updates: when its page's load started, and whether it was loading at the last update.
    /// `key` names the page shown (a tab, or a Peek over it). A page that is already loading when the button comes to it
    /// shows ✕ at once, as it would have by then, and doesn't spin.
    public struct Tracker: Equatable, Sendable {
        private var key: String?
        private var since: Date?
        private var wasLoading = false

        public init() {}

        public struct Update: Equatable, Sendable {
            public let glyph: Glyph
            public let spin: Spin?
            /// Update again after this many seconds: ↻ turns into ✕ then.
            public let recheck: TimeInterval?

            public init(glyph: Glyph, spin: Spin?, recheck: TimeInterval?) {
                self.glyph = glyph
                self.spin = spin
                self.recheck = recheck
            }
        }

        public mutating func update(key: String, isLoading: Bool, ignoresCache: Bool, developerMode: Bool, now: Date) -> Update {
            var spin: Spin?
            if key != self.key {
                self.key = key
                since = isLoading ? now.addingTimeInterval(-RefreshButton.stopDelay) : nil
            } else {
                spin = RefreshButton.spin(wasLoading: wasLoading, isLoading: isLoading, ignoresCache: ignoresCache)
                if !isLoading { since = nil } else if since == nil { since = now }
            }
            wasLoading = isLoading
            let loadingFor = since.map { now.timeIntervalSince($0) }
            return Update(glyph: RefreshButton.glyph(loadingFor: loadingFor, ignoresCache: ignoresCache, developerMode: developerMode),
                          spin: spin,
                          recheck: RefreshButton.nextChange(loadingFor: loadingFor, ignoresCache: ignoresCache, developerMode: developerMode))
        }
    }

    /// ↻ ⇄ ✕: the old glyph shrinks to `swapScale` as it fades while the new one grows from it as it fades in, both at
    /// once, over `swapDuration` on an ease-out. giladgd's Arc 1.177 recording (16 Dec 2026, 43 fps): ↻ to ✕ is 58 %
    /// done 34 ms in, 84 % at 57 ms, 91 % at 81 ms and settled by about 150 ms. Cra's 90 ms ease-in-out, fitted to
    /// Arc 1.170, was over before Arc's had properly begun (#1733).
    public static let swapDuration: TimeInterval = 0.15
    public static let swapScale: Double = 0.7
    /// The swap's timing curve, as cubic Bézier control points x1, y1, x2, y2 (CSS's ease-out).
    public static let swapCurve: [Double] = [0, 0, 0.58, 1]

    /// One spin is a full turn on a spring, as in the capture (35 fps, Arc 1.17x): the turn is complete about 0.17 s in,
    /// swings a little past it and has settled by about 0.35 s.
    public static let spinDamping: Double = 0.7
    /// The spring's natural frequency, rad/s.
    public static let spinFrequency: Double = 19.3
    public static let spinDuration: TimeInterval = 0.45

    /// How far round the spin is at `t` seconds, in turns: 0 at the start, 1 once settled, a little over 1 on the swing.
    public static func spinTurns(at t: TimeInterval) -> Double {
        guard t > 0 else { return 0 }
        guard t < spinDuration else { return 1 }
        let z = spinDamping, w = spinFrequency
        let wd = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(wd * t) + z / (1 - z * z).squareRoot() * sin(wd * t))
    }
}
