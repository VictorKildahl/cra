import CoreGraphics
import CraCore
import Testing

/// The trackpad tick of a sidebar swipe between spaces or into the Library (issue #260): Arc's
/// detent while the fingers move, and one tick on release for a page the drag never reached.
struct PageDetentHapticsTests {
    /// Moves the strip through `positions` (pages from the start) and lifts onto `target`;
    /// returns how many ticks the swipe asked for.
    private func ticks(_ positions: [CGFloat], landing target: Int, pages: ClosedRange<Int> = -1...1, from start: Int = 0) -> Int {
        var haptics = PageDetentHaptics(page: start)
        var count = positions.filter { haptics.track(position: $0, pages: pages) }.count
        if haptics.land(on: target) { count += 1 }
        return count
    }

    /// A flick changes the space from a fraction of a page (more than 0.8 pages a second); it
    /// never crossed a detent, so before #260 it changed the space without a tick.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func aFlickTicksOnce() {
        #expect(ticks([0.05, 0.1, 0.15], landing: 1) == 1)
        #expect(ticks([-0.05, -0.12], landing: -1) == 1)
    }

    /// A slow drag past half ticks there, as Arc does, and the landing on that page adds none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func aDragPastHalfTicksOnce() {
        #expect(ticks([0.2, 0.4, 0.5, 0.7], landing: 1) == 1)
        // Arc rounds half away from zero: exactly half is the next page.
        var haptics = PageDetentHaptics()
        #expect(haptics.track(position: 0.49, pages: -1...1) == false)
        #expect(haptics.track(position: 0.5, pages: -1...1) == true)
    }

    /// A drag that goes nowhere is silent.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func aShortDragBackIsSilent() {
        #expect(ticks([0.1, 0.3, 0.1], landing: 0) == 0)
    }

    /// Out past half and back: a tick at each crossing (Arc's detent), none on landing home.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func outAndBackTicksAtEachCrossing() {
        #expect(ticks([0.3, 0.6, 0.3, 0.1], landing: 0) == 2)
    }

    /// Past half, then a flick back home: the last tick was for the next page, so the landing
    /// home ticks again and the last tick always names the page shown.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func aFlickBackFromPastHalfTicksForHome() {
        #expect(ticks([0.3, 0.6], landing: 0) == 2)
    }

    /// The rubber band past the last space is not a page: no tick, and none on settling back.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func theRubberBandIsSilent() {
        #expect(ticks([0.2, 0.4, 0.6], landing: 0, pages: -1...0) == 0)
    }

    /// The Library is the page before the first space: pulling it in ticks once, by drag or by
    /// flick, and pushing it out from the Library ticks once.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/260"))
    func theLibraryIsAPage() {
        #expect(ticks([-0.3, -0.6, -0.9], landing: -1, pages: -1...0) == 1)
        #expect(ticks([-0.2], landing: -1, pages: -1...0) == 1)
        #expect(ticks([-0.8, -0.3], landing: 0, pages: -1...0, from: -1) == 1)
    }

    /// Moves the strip through `positions` as the fingers swipe between spaces and lifts at `velocity` pages a second;
    /// returns the ticks asked for while they move, and whether the lift onto Cra's release target asks for one more.
    private func spaceTicks(_ positions: [CGFloat], velocity: CGFloat = 0, pages: ClosedRange<Int> = -1...1) -> (moving: Int, lift: Bool) {
        var haptics = PageDetentHaptics()
        let moving = positions.filter { haptics.trackSpaceSwipe(position: $0, pages: pages) }.count
        return (moving, haptics.land(on: SpaceSwipeLanding.step(position: positions.last ?? 0, velocity: velocity, pages: pages)))
    }

    /// A Force Touch trackpad only taps while a finger is on it, and a quick flick is two to four trackpad events
    /// with the lift on the last, so #260's tick at the lift (or one on a later event) was lost. A swipe ticks as it
    /// sets off toward the next space instead, and the lift adds none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func aFlickTicksAsItSetsOff() {
        var haptics = PageDetentHaptics()
        let first = haptics.trackSpaceSwipe(position: 0.043, pages: -1...1)
        #expect(first, "the first event ticks")
        #expect(spaceTicks([0.043, 0.088], velocity: 7) == (1, false))
        #expect(spaceTicks([-0.03, -0.064, -0.104], velocity: -4) == (1, false))
    }

    /// A slow drag ticks once too, as it sets off, and no more at half or on the lift.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func aSlowDragTicksOnceAsItSetsOff() {
        #expect(spaceTicks([0.005, 0.02, 0.2, 0.4, 0.5, 0.7], velocity: 0.3) == (1, false))
        #expect(spaceTicks([-0.2, -0.55, -0.9], velocity: -0.2) == (1, false))
    }

    /// A strip less than `setOffDistance` out hasn't set off: no tick yet.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func aTwitchDoesntTick() {
        #expect(spaceTicks([0.004, -0.006, 0.009]) == (0, false))
    }

    /// Past half and back: a tick for home at half, as Arc's detent, while the fingers are down.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func backPastHalfTicksForHome() {
        #expect(spaceTicks([0.05, 0.6, 0.3, 0.1]) == (2, false))
    }

    /// Turned around before half, past where it began: a tick for the space on the other side.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func turnedAroundBeforeHalfTicksForTheOtherSide() {
        #expect(spaceTicks([0.05, 0.2, -0.05], velocity: -2) == (2, false))
        #expect(spaceTicks([0.05, 0.2, 0.05], velocity: 0) == (1, true), "an abandoned swipe ticked as it set off; the lift goes home")
    }

    /// Toward a space that isn't there (the last one's rubber band, where the new-space ring has its own tick) the
    /// swipe doesn't tick; turned around to the space before, it ticks at half.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func towardNoSpaceNoTick() {
        #expect(spaceTicks([0.05, 0.2, 0.4], pages: -1...0) == (0, false))
        #expect(spaceTicks([0.05, -0.3, -0.6], pages: -1...0) == (1, false))
    }

    /// Cra's release rule, the one the early tick predicts: a flick goes one page its way, a slower lift past half
    /// goes on, and a page that isn't there keeps the space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1392"))
    func theReleaseRule() {
        #expect(SpaceSwipeLanding.step(position: 0.1, velocity: 0.81, pages: -1...1) == 1)
        #expect(SpaceSwipeLanding.step(position: 0.6, velocity: -0.9, pages: -1...1) == -1)
        #expect(SpaceSwipeLanding.step(position: 0.51, velocity: 0.2, pages: -1...1) == 1)
        #expect(SpaceSwipeLanding.step(position: 0.5, velocity: 0, pages: -1...1) == 0)
        #expect(SpaceSwipeLanding.step(position: -0.7, velocity: 0, pages: 0...2) == 0)
    }

    /// A quick flick is two to four trackpad events of large, accelerated deltas: 300 points in 40 ms over a 347 pt
    /// sidebar. Followed 1:1 the strip stood on the next page before the lift and nothing was left to slide; at Arc's
    /// half a point a point it is under half way, the flick still lands on the next space and the settle carries it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1700"))
    func aQuickFlickLeavesTheSlideToTheSettle() {
        #expect(SpaceSwipeLanding.tracking == 0.5)
        let position = SpaceSwipeLanding.pages(travel: -300, width: 347)
        #expect(abs(position - 0.432) < 0.001)
        let velocity = SpaceSwipeLanding.velocity(moved: -300, span: 0.04, width: 347)
        #expect(abs(velocity - 10.81) < 0.01)
        #expect(SpaceSwipeLanding.step(position: position, velocity: velocity, pages: -1...1) == 1)
        // Fingers right go back a space.
        #expect(SpaceSwipeLanding.pages(travel: 300, width: 347) < 0)
    }

    /// A slow drag needs Arc's travel to pass half a page: twice the sidebar's width for a whole one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1700"))
    func aSlowDragGoesHalfAPointAPoint() {
        #expect(SpaceSwipeLanding.pages(travel: -347, width: 347) == 0.5)
        #expect(SpaceSwipeLanding.step(position: SpaceSwipeLanding.pages(travel: -360, width: 347), velocity: 0, pages: -1...1) == 1)
        #expect(SpaceSwipeLanding.step(position: SpaceSwipeLanding.pages(travel: -330, width: 347), velocity: 0, pages: -1...1) == 0)
        // A lone sample has no timing: a slow lift.
        #expect(SpaceSwipeLanding.velocity(moved: -300, span: 0, width: 347) == 0)
    }

    @Test func aBrokenPositionIsSilent() {
        var haptics = PageDetentHaptics()
        #expect(haptics.track(position: .nan, pages: -1...1) == false)
        #expect(haptics.track(position: .infinity, pages: -1...1) == false)
        #expect(haptics.page == 0)
        let broken = haptics.trackSpaceSwipe(position: .nan, pages: -1...1)
        #expect(broken == false)
        #expect(haptics.page == 0)
    }

    /// Turning off Settings' "Haptic feedback when switching spaces" silences space-switch ticks, while keeping the
    /// confirmation tap when the new-space `+` ring past the last space fills or empties (#2052), as Arc distinguishes
    /// switching between existing spaces from creating a new one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2052"))
    func newSpaceRingStillTicksWhenSpaceSwitchHapticsAreOff() {
        #expect(SidebarSwipeHaptic.spaceSwitch.shouldPerform(spaceSwitchHaptics: true))
        #expect(!SidebarSwipeHaptic.spaceSwitch.shouldPerform(spaceSwitchHaptics: false),
                "space-switch haptics stay silent when the setting is off")
        #expect(SidebarSwipeHaptic.newSpaceRing.shouldPerform(spaceSwitchHaptics: true))
        #expect(SidebarSwipeHaptic.newSpaceRing.shouldPerform(spaceSwitchHaptics: false),
                "the new-space confirmation ring must still tap when space-switch haptics are off")
    }
}
