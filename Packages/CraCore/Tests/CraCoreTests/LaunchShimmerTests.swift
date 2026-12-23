import CraCore
import Foundation
import Testing

/// The shimmer that rises up the browser windows as Cra starts, as Arc's does (#2207).
struct LaunchShimmerTests {
    /// Samples read off giladgd's recording of Arc starting: the window's grey at a row, against the same row once the
    /// band has gone, as white over it (seconds from the window's first frame, row from the window's top). The band
    /// rises from the bottom, crosses the middle about a ninth of a second in and has left the top by 0.4 s.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2207"))
    func theBandMatchesArcsRecording() {
        let measured: [(time: Double, y: Double, white: Double)] = [
            (-0.008, 0.95, 0.0),    // the first frame, before it starts
            (0.055, 0.95, 0.389),   // brightest at the bottom
            (0.112, 0.55, 0.391),   // brightest at the middle
            (0.112, 0.05, 0.041),   // the top not reached yet
            (0.187, 0.05, 0.390),   // brightest at the top
            (0.187, 0.95, 0.0),     // the bottom back as it was
            (0.267, 0.05, 0.113),   // leaving over the top
            (0.40, 0.05, 0.0),      // gone
        ]
        for sample in measured {
            let white = LaunchShimmer.white(atY: sample.y, time: sample.time)
            #expect(abs(white - sample.white) < 0.045, "at \(sample.time) s, row \(sample.y): \(white), Arc \(sample.white)")
        }
    }

    /// Nothing of it shows at either end: it starts with the band wholly under the window and ends with it wholly over.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2207"))
    func itStartsAndEndsOutOfSight() {
        for y in stride(from: 0.0, through: 1.0, by: 0.05) {
            #expect(LaunchShimmer.white(atY: y, time: 0) == 0)
            #expect(LaunchShimmer.white(atY: y, time: LaunchShimmer.duration) == 0)
        }
        #expect(LaunchShimmer.duration == 0.4)
        #expect(LaunchShimmer.peakWhite == 0.42)
    }

    /// It eases out: quick from the bottom, slowing as it leaves the top, and only ever rising.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2207"))
    func itRisesEasingOut() {
        #expect(LaunchShimmer.progress(0.5) == 0.75)
        let middles = LaunchShimmer.middles(count: 21)
        #expect(middles.first == LaunchShimmer.startMiddle)
        #expect(middles.last == LaunchShimmer.endMiddle)
        let steps = zip(middles, middles.dropFirst()).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 > 0 })
        #expect(steps.first! > steps.last!)
    }

    /// Only the windows a launch shows: not onboarding's, not one going back into full screen, not with Reduce Motion,
    /// and not a window opened after the launch.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2207"))
    func onlyTheWindowsALaunchShows() {
        #expect(LaunchShimmer.plays(launching: true, onboarding: false, enteringFullScreen: false, reduceMotion: false, showLaunchAnimation: true))
        #expect(!LaunchShimmer.plays(launching: false, onboarding: false, enteringFullScreen: false, reduceMotion: false, showLaunchAnimation: true))
        #expect(!LaunchShimmer.plays(launching: true, onboarding: true, enteringFullScreen: false, reduceMotion: false, showLaunchAnimation: true))
        #expect(!LaunchShimmer.plays(launching: true, onboarding: false, enteringFullScreen: true, reduceMotion: false, showLaunchAnimation: true))
        #expect(!LaunchShimmer.plays(launching: true, onboarding: false, enteringFullScreen: false, reduceMotion: true, showLaunchAnimation: true))
    }

    /// Every start plays it, not only the first after an update (#2283): Arc 1.178.2 played it on two plain quits and
    /// starts in a row on 21 Dec 2026, with nothing updated, as giladgd's recording for #2207 showed. Its flags are named
    /// for the update relaunch (software-update-relaunch-animation-*), but the start after a quit plays it too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2283"))
    func everyStartPlaysItNotOnlyAfterAnUpdate() {
        let start = { LaunchShimmer.plays(launching: true, onboarding: false, enteringFullScreen: false, reduceMotion: false, showLaunchAnimation: true) }
        #expect(start() && start(), "the second start after a quit plays it as the first did: nothing remembers it played")
    }

    /// Settings ▸ System ▸ Environment ▸ "Show launch animation" (#2347): on by default, and with it off the shimmer
    /// never plays, including after an update. Reduce Motion keeps stopping it on its own.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2347"))
    func settingTurnsItOffForEveryStart() throws {
        let start = { (show: Bool) in
            LaunchShimmer.plays(launching: true, onboarding: false, enteringFullScreen: false, reduceMotion: false,
                                showLaunchAnimation: show)
        }
        #expect(start(true))
        #expect(!start(false))
        #expect(!start(false), "still off on the start after an update: nothing remembers an update")

        #expect(AppSettings().showLaunchAnimation, "on by default")
        #expect(UsageStats.reportedSettings.contains("showLaunchAnimation"), "reported like every switch")
        var off = AppSettings()
        off.showLaunchAnimation = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off))
        #expect(!decoded.showLaunchAnimation)
    }
}
