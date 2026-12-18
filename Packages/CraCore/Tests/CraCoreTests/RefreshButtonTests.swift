import CraCore
import Foundation
import Testing

/// Arc's refresh button while a page loads (giladgd's recordings on #942, #1733): ↻ turns into ✕ only once a load has run
/// for half a second; with Refresh (Ignore Cache) or in Developer Mode it never does, and the double-headed ↻ spins once
/// clockwise as a load starts and once anticlockwise as it ends.
struct RefreshButtonTests {
    @Test("↻ stays for the first half second of a load, then turns into ✕",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func stopShowsOnlyAfterTheDelay() {
        #expect(RefreshButton.glyph(loadingFor: nil, ignoresCache: false, developerMode: false) == .reload)
        #expect(RefreshButton.glyph(loadingFor: 0, ignoresCache: false, developerMode: false) == .reload)
        #expect(RefreshButton.glyph(loadingFor: 0.49, ignoresCache: false, developerMode: false) == .reload)
        #expect(RefreshButton.glyph(loadingFor: 0.5, ignoresCache: false, developerMode: false) == .stop)
        #expect(RefreshButton.glyph(loadingFor: 12, ignoresCache: false, developerMode: false) == .stop)
        #expect(RefreshButton.nextChange(loadingFor: 0.2, ignoresCache: false, developerMode: false) == 0.3)
        #expect(RefreshButton.nextChange(loadingFor: 0.5, ignoresCache: false, developerMode: false) == nil)
        #expect(RefreshButton.nextChange(loadingFor: nil, ignoresCache: false, developerMode: false) == nil)
    }

    @Test("With Refresh (Ignore Cache) or in Developer Mode the button never turns into ✕",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func neverStopWhenIgnoringCacheOrInDeveloperMode() {
        #expect(RefreshButton.glyph(loadingFor: 5, ignoresCache: true, developerMode: false) == .ignoreCacheReload)
        #expect(RefreshButton.glyph(loadingFor: 5, ignoresCache: true, developerMode: true) == .ignoreCacheReload)
        #expect(RefreshButton.glyph(loadingFor: 5, ignoresCache: false, developerMode: true) == .reload)
        #expect(RefreshButton.glyph(loadingFor: nil, ignoresCache: true, developerMode: true) == .ignoreCacheReload)
        #expect(RefreshButton.nextChange(loadingFor: 0, ignoresCache: true, developerMode: false) == nil)
        #expect(RefreshButton.nextChange(loadingFor: 0, ignoresCache: false, developerMode: true) == nil)
    }

    @Test("The double-headed ↻ spins clockwise as a load starts and anticlockwise as it ends; ↻ doesn't spin",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func ignoreCacheSpins() {
        #expect(RefreshButton.spin(wasLoading: false, isLoading: true, ignoresCache: true) == .clockwise)
        #expect(RefreshButton.spin(wasLoading: true, isLoading: false, ignoresCache: true) == .anticlockwise)
        #expect(RefreshButton.spin(wasLoading: true, isLoading: true, ignoresCache: true) == nil)
        #expect(RefreshButton.spin(wasLoading: false, isLoading: false, ignoresCache: true) == nil)
        #expect(RefreshButton.spin(wasLoading: false, isLoading: true, ignoresCache: false) == nil)
        #expect(RefreshButton.spin(wasLoading: true, isLoading: false, ignoresCache: false) == nil)
    }

    @Test("A spin is a full turn on a spring: round by about 0.17 s, a small swing past, settled by its end",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func spinCurveMatchesTheCapture() {
        #expect(RefreshButton.spinTurns(at: 0) == 0)
        #expect(RefreshButton.spinTurns(at: 0.05) < 0.5)
        // The first time the turn is complete.
        var t = 0.0
        while RefreshButton.spinTurns(at: t) < 1, t < 1 { t += 0.001 }
        #expect(t > 0.15 && t < 0.19)
        let peak = stride(from: 0.0, through: RefreshButton.spinDuration, by: 0.001).map(RefreshButton.spinTurns).max() ?? 0
        #expect(peak > 1.02 && peak < 1.08)
        let end = RefreshButton.spinTurns(at: RefreshButton.spinDuration - 0.001)
        #expect(abs(end - 1) < 0.005)
        #expect(RefreshButton.spinTurns(at: RefreshButton.spinDuration) == 1)
    }

    @Test("A button follows its page's load: ↻, ✕ half a second in, ↻ again; a page already loading shows ✕ at once",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func trackerFollowsTheLoad() {
        var t = RefreshButton.Tracker()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(t.update(key: "a", isLoading: false, ignoresCache: false, developerMode: false, now: t0)
                == .init(glyph: .reload, spin: nil, recheck: nil))
        let started = t.update(key: "a", isLoading: true, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(1))
        #expect(started.glyph == .reload)
        #expect(started.recheck == RefreshButton.stopDelay)
        #expect(t.update(key: "a", isLoading: true, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(1.5)).glyph == .stop)
        #expect(t.update(key: "a", isLoading: false, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(2)).glyph == .reload)
        // A quick load never shows ✕.
        _ = t.update(key: "a", isLoading: true, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(3))
        #expect(t.update(key: "a", isLoading: false, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(3.2)).glyph == .reload)
        // Switching to a tab that is already loading.
        let other = t.update(key: "b", isLoading: true, ignoresCache: false, developerMode: false, now: t0.addingTimeInterval(4))
        #expect(other == .init(glyph: .stop, spin: nil, recheck: nil))
    }

    @Test("With Refresh (Ignore Cache) the button spins at each end of a load, not when it comes to a loading page",
          .bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func trackerSpinsForIgnoreCache() {
        var t = RefreshButton.Tracker()
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(t.update(key: "a", isLoading: false, ignoresCache: true, developerMode: true, now: t0).spin == nil)
        let start = t.update(key: "a", isLoading: true, ignoresCache: true, developerMode: true, now: t0.addingTimeInterval(1))
        #expect(start == .init(glyph: .ignoreCacheReload, spin: .clockwise, recheck: nil))
        #expect(t.update(key: "a", isLoading: true, ignoresCache: true, developerMode: true, now: t0.addingTimeInterval(3)).spin == nil)
        let end = t.update(key: "a", isLoading: false, ignoresCache: true, developerMode: true, now: t0.addingTimeInterval(4))
        #expect(end == .init(glyph: .ignoreCacheReload, spin: .anticlockwise, recheck: nil))
        #expect(t.update(key: "b", isLoading: true, ignoresCache: true, developerMode: true, now: t0.addingTimeInterval(5)).spin == nil)
    }

    /// giladgd's Arc 1.177 recording (16 Dec, 43 fps): ↻ to ✕ is 58 % done 34 ms in, 84 % at 57 ms, 91 % at 81 ms and
    /// settles by about 150 ms, an ease-out; Cra's 90 ms ease-in-out was over before Arc's had properly begun (#1733).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1733"))
    func theGlyphSwapEasesOutOver150ms() {
        #expect(RefreshButton.swapDuration == 0.15)
        #expect(RefreshButton.swapScale == 0.7)
        // Ease-out: no slow start, so most of the change is in the first half.
        #expect(RefreshButton.swapCurve == [0, 0, 0.58, 1])
    }
}
