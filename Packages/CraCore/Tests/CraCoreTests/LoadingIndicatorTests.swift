import Foundation
import CraCore
import Testing

/// Arc's loading bar (Arc 1.171 screen recording, 2 Nov 2026).
struct LoadingIndicatorTests {
    func ends(at time: Double) -> [Double] {
        let s = LoadingIndicator.sweep(at: time)
        return [s.start, s.end].map { ($0 * 100).rounded() / 100 }
    }

    @Test func phaseFollowsLoadingAndCommit() {
        #expect(LoadingIndicator.Phase(isLoading: false, committed: false) == .hidden)
        #expect(LoadingIndicator.Phase(isLoading: false, committed: true) == .hidden)
        #expect(LoadingIndicator.Phase(isLoading: true, committed: false) == .waiting)
        #expect(LoadingIndicator.Phase(isLoading: true, committed: true) == .loading)
    }

    @Test func headSweepsThenTailThenGap() {
        #expect(ends(at: 0) == [0, 0])
        #expect(ends(at: 0.185) == [0, 0.5])
        #expect(ends(at: 0.37) == [0, 1])
        #expect(ends(at: 0.555) == [0.5, 1])
        #expect(ends(at: 0.9) == [1, 1])
        // The cycle repeats.
        #expect(ends(at: LoadingIndicator.sweepPeriod + 0.185) == [0, 0.5])
    }

    @Test func keyframesRunInOrderOverOneCycle() {
        for times in [LoadingIndicator.sweepKeyframes.map(\.time), LoadingIndicator.pulseKeyframes.map(\.time)] {
            #expect(times.first == 0)
            #expect(times.last == 1)
            #expect(times == times.sorted())
        }
        // A widening pill joins the sweep lit end to end.
        #expect(ends(at: LoadingIndicator.sweepTailStart * LoadingIndicator.sweepPeriod) == [0, 1])
    }

    /// The pulse and sweep repeat forever; with Power saving mode active a window in the background shows
    /// the bar still instead, and without it every window moves it, as Arc does (#1068).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func powerSavingStillsTheBarInABackgroundWindow() {
        #expect(LoadingIndicator.animates(isKey: true, isMain: true, powerSaving: true))
        #expect(LoadingIndicator.animates(isKey: false, isMain: true, powerSaving: true))
        #expect(LoadingIndicator.animates(isKey: true, isMain: false, powerSaving: true))
        #expect(!LoadingIndicator.animates(isKey: false, isMain: false, powerSaving: true))
        #expect(LoadingIndicator.animates(isKey: false, isMain: false, powerSaving: false))
    }

    /// giladgd's recordings of Arc on #942: GitHub reloads that answer at once only ever pulse the pill, and a page
    /// that takes 15 s widens it into the sweeping track about 3 s into the load. Cra widened it as soon as the page
    /// answered, so a quick load flashed the track Arc never shows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func thePillWidensIntoTheTrackThreeSecondsIntoALoadWhetherOrNotThePageAnswered() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var clock = LoadingIndicator.Clock()
        var u = clock.update(isLoading: true, now: start)
        #expect(u.phase == .waiting)
        #expect(u.recheck == LoadingIndicator.trackDelay)
        u = clock.update(isLoading: true, now: start.addingTimeInterval(2.9))
        #expect(u.phase == .waiting)
        #expect(abs((u.recheck ?? 0) - 0.1) < 1e-9)
        u = clock.update(isLoading: true, now: start.addingTimeInterval(3))
        #expect(u.phase == .loading)
        #expect(u.recheck == nil)
        u = clock.update(isLoading: false, now: start.addingTimeInterval(4))
        #expect(u.phase == .hidden)
        #expect(u.recheck == nil)
        // A new load starts the clock again.
        u = clock.update(isLoading: true, now: start.addingTimeInterval(5))
        #expect(u.phase == .waiting)
        u = clock.update(isLoading: false, now: start.addingTimeInterval(5.8))
        #expect(u.phase == .hidden)
    }

    /// A tab the window comes to mid-load shows the bar as far along as that tab's own load.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/942"))
    func eachTabKeepsItsOwnClock() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        var a = LoadingIndicator.Clock(), b = LoadingIndicator.Clock()
        _ = a.update(isLoading: true, now: now)
        _ = b.update(isLoading: true, now: now.addingTimeInterval(4))
        #expect(a.update(isLoading: true, now: now.addingTimeInterval(4.5)).phase == .loading)
        #expect(b.update(isLoading: true, now: now.addingTimeInterval(4.5)).phase == .waiting)
    }
}
