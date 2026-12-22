import Foundation
import CoreGraphics
import CraCore
import Testing

/// The swipe into the Library moves like a space swipe: the Library is the page before the first space.
struct LibrarySwipeTests {

    @Test(arguments: [
        [0.5, 1.0, 208.5], [0.25, 0.5, 268.25], [0.0, 0.0, 328.0],
        [0.75, 0.5, 312.75], [1.0, 0.0, 417.0], [1.1, 0.0, 458.7],
    ])
    func pinKeepsWidthAndLetsReleaseSettleOrReverse(_ test: [Double]) {
        let start = LibrarySwipe.PinStart(reveal: 0.5, drawnWidth: 208.5, base: 328, library: 417)
        let remaining = start.remaining(at: test[0])
        let width = LibrarySwipe.sidebarWidth(reveal: test[0], base: 328, library: 417) + start.widthCorrection * remaining
        #expect(abs(remaining - test[1]) < 0.001)
        #expect(abs(width - test[2]) < 0.001)
    }
    @Test func theTwoTitleRowsFollowTheirOwnPagesReversibly() {
        let base: CGFloat = 328, library: CGFloat = 417
        for r: CGFloat in [0, 0.12, 0.35, 0.49, 0.35, 0.12, 0] {
            #expect(LibrarySwipe.spaceTitleOpacity(reveal: r, base: base) == LibrarySwipe.contentAlpha(reveal: r))

        }
        for r: CGFloat in [0.5, 0.8, 0.95, 1, 1.05, 0.95, 0.8] {
            #expect(LibrarySwipe.spaceTitleOpacity(reveal: r, base: base) == nil)
            let dots = LibrarySwipe.dockedWindowControls(reveal: r, base: base, library: library,
                                                         side: .left, windowWidth: 1280)
            #expect(dots.offset == LibrarySwipe.libraryX(reveal: r, base: base, library: library))
        }
    }

    @Test func windowControlsLeaveWithTheLibraryWhenTheSidebarIsHidden() {
        func lights(_ reveal: CGFloat, _ side: SidebarSide = .left) -> (offset: CGFloat, opacity: CGFloat) {
            LibrarySwipe.dockedWindowControls(reveal: reveal, base: 0, library: 400, side: side, windowWidth: 1280)
        }

        #expect(lights(1).offset == 0)
        #expect(lights(0.5).offset == -200)
        #expect(lights(0.25).offset == -300)
        #expect(lights(0).opacity == 0)
        #expect(lights(1, .right).offset == 880)
        #expect(lights(1, .right).opacity == 1)
        #expect(lights(0.5, .right).opacity == 0)
    }

    @Test func theLibraryButtonFadesTheSpaceOutByHalfway() {
        let fade = LibrarySwipe.ContentFade.button
        #expect(LibrarySwipe.contentAlpha(reveal: 0, fade: fade) == 1)
        #expect(LibrarySwipe.contentAlpha(reveal: 0.25, fade: fade) == 0.5)
        #expect(LibrarySwipe.contentAlpha(reveal: 0.5, fade: fade) == 0)
        let controls = LibrarySwipe.dockedWindowControls(reveal: 0.25, base: 328, library: 417,
                                                         side: .left, windowWidth: 1280, fade: fade)
        #expect(controls.opacity == 0.5)
        #expect(LibrarySwipe.spaceTitleOpacity(reveal: 0.5, base: 328, fade: fade) == nil)
    }

    @Test func aDockedSwipeFadesOutByHalfway() {
        #expect(LibrarySwipe.contentAlpha(reveal: 0.45) > 0)
        #expect(LibrarySwipe.contentAlpha(reveal: 0.45) < LibrarySwipe.contentAlpha(reveal: 0.35))
        #expect(LibrarySwipe.contentAlpha(reveal: 0.5) == 0)
        #expect(LibrarySwipe.contentAlpha(reveal: 0.55) == 0)
    }

    /// The detached Library enters from the right edge, so its physical origin,
    /// not the docked column's, anchors the buttons throughout the gesture.
    @Test(arguments: [-0.1, 0, 0.02, 0.5, 0.9, 1, 1.07])
    func rightHiddenWindowControlsTrackTheDetachedRail(reveal: CGFloat) {
        let width: CGFloat = 417
        let window: CGFloat = 1280
        let x = LibrarySwipe.libraryX(reveal: reveal, base: 0, library: width)
        let bounds = CGRect(x: 0, y: 0, width: window, height: 800)
        let library = SidebarSide.right.place(CGRect(x: x, y: 0, width: width, height: 800), in: bounds)
        let lights = LibrarySwipe.dockedWindowControls(reveal: reveal, base: 0, library: width,
                                                       side: .right, windowWidth: window, detached: true)
        #expect(lights.offset == library.minX)
        #expect(lights.opacity == (reveal > 0 ? 1 : 0))
    }

    /// Arc 1.177 (Victor's own, 14 Dec 2026): 836 points of the fingers bring any page all the way in, so a 417 pt
    /// page moves half a point a point and the 744 pt Spaces page nearly a whole one. Cra's had followed the fingers
    /// point for point, twice as fast as Arc's on the narrow pages.
    @Test func followsTheFingersAtArcsPaceOnEveryPage() {
        #expect(LibrarySwipe.reveal(from: 0, travel: 418, width: 417) == 0.5)
        #expect(LibrarySwipe.reveal(from: 1, travel: -418, width: 417) == 0.5)
        #expect(LibrarySwipe.reveal(from: 0, travel: 418, width: 744) == 0.5)
        #expect(LibrarySwipe.libraryX(reveal: 0.5, base: 347, library: 417) == -208.5)
        #expect(LibrarySwipe.libraryX(reveal: 0.5, base: 347, library: 744) == -372)
        // Measured: 604 points in left the Library 0.719 of the way in (the Downloads page, 117 pt short).
        #expect(abs(LibrarySwipe.reveal(from: 0, travel: 604, width: 417)! - 0.719) < 0.005)
    }

    /// Like Arc, the sidebar widens with the reveal and lands at the Library's width.
    @Test func sidebarWidensWithTheReveal() {
        #expect(LibrarySwipe.sidebarWidth(reveal: 0, base: 260, library: 330) == 260)
        #expect(LibrarySwipe.sidebarWidth(reveal: 0.5, base: 260, library: 330) == 295)
        #expect(LibrarySwipe.sidebarWidth(reveal: 1, base: 260, library: 1044) == 1044)
        #expect(LibrarySwipe.sidebarWidth(reveal: -0.2, base: 260, library: 330) == 260)
        // Rubber-banding past, it keeps widening and the Library rides its edge.
        let w = LibrarySwipe.sidebarWidth(reveal: 1.1, base: 347, library: 417)
        #expect(abs(w - 458.7) < 0.01)
        #expect(LibrarySwipe.libraryX(reveal: 1.1, base: 347, library: 417) == w - 417)
    }

    @Test func goingTheOtherWayFromTheSpaceIsASpaceSwipe() {
        #expect(LibrarySwipe.reveal(from: 0, travel: -10, width: 347) == nil)
    }

    /// Swiping out of the Library and on again before it has slid away goes on to the next
    /// space, as two quick space swipes go two pages (Loom report, 9 Nov 2026: the second swipe
    /// rubber-banded on the first space). It counts from the page the slide was headed for.
    @Test func aSwipeThatCatchesTheLibraryLeavingGoesOnToTheNextSpace() {
        #expect(abs(LibrarySwipe.reveal(from: 0.2, travel: -83.6, width: 400, toward: 0)! - 0.1) < 0.0001)
        #expect(LibrarySwipe.reveal(from: 0.2, travel: -200, width: 400, toward: 0) == nil)
        // What's left of the fingers' travel once the Library is out pages the spaces.
        #expect(abs(LibrarySwipe.travelPastSpace(from: 0.2, travel: -200, width: 400) + 32.8) < 0.0001)
        // Caught on its way in, or swiped out from rest, it still gives way past the space.
        #expect(LibrarySwipe.reveal(from: 0.8, travel: -800, width: 400, toward: 1)! < 0)
        #expect(LibrarySwipe.reveal(from: 1, travel: -1000, width: 400)! < 0)
    }

    /// Pushed on past the open Library, the Library and the sidebar's edge go on together, a little less for every
    /// point (Arc 1.177: 0.08 pt a point at first, 20.5 pt at 300, 44.5 pt at 720, 81 frames within 0.5 pt rms).
    @Test func rubberBandsPastTheLibraryAsArcDoes() {
        for (travel, arc) in [(24, 2.0), (120, 8.5), (300, 20.5), (480, 31.5), (720, 44.5)] as [(CGFloat, CGFloat)] {
            #expect(abs(LibrarySwipe.overshoot(travel: travel) - arc) < 1.5)
        }
        let past = LibrarySwipe.reveal(from: 1, travel: 300, width: 417)!
        #expect(abs(LibrarySwipe.libraryX(reveal: past, base: 329, library: 417) - LibrarySwipe.overshoot(travel: 300)) < 0.001)
        #expect(abs(LibrarySwipe.sidebarWidth(reveal: past, base: 329, library: 417) - 417 - LibrarySwipe.overshoot(travel: 300)) < 0.001)
    }

    /// Past either end it gives way: never more than half a page.
    @Test func rubberBandsPastEitherEnd() {
        let past = LibrarySwipe.reveal(from: 0, travel: 347 * 3, width: 347)!
        #expect(past > 1 && past < 1.5)
        let out = LibrarySwipe.reveal(from: 1, travel: -417 * 3, width: 417)!
        #expect(out < 0 && out > -0.5)
        #expect(LibrarySwipe.reveal(from: 0, travel: 347 * 1.2, width: 347)! < 1.2)
    }

    @Test(arguments: [
        (0.4, 0.0, 0.0), (0.6, 0.0, 1.0),
        (0.2, 1.0, 1.0), (0.8, -1.0, 0.0), (0.4, 0.1, 0.0),
        // Arc: any release still moving goes on, 80 points in at about 200 a second (0.24 reveals a second) too.
        (0.1, 0.24, 1.0), (0.9, -0.24, 0.0),
    ])
    func whereItSettles(reveal: Double, velocity: Double, target: Double) {
        #expect(LibrarySwipe.target(reveal: CGFloat(reveal), velocity: CGFloat(velocity)) == CGFloat(target))
    }

    @Test func velocityFromRecentSamples() {
        let samples: [(time: Double, dx: CGFloat)] = [(1.00, 10), (1.02, 10), (1.04, 10)]
        #expect(abs(LibrarySwipe.velocity(samples: samples, width: 375) - 750 / 836) < 0.001)
        #expect(LibrarySwipe.velocity(samples: [(1, 5)], width: 375) == 0)
    }

    /// Fingers that rest before lifting have stopped: Arc lets a release after a 60 ms rest go on, and one after
    /// 150 ms go by the position. Cra kept the movement from before the rest and flicked either way.
    @Test func aRestBeforeTheLiftEndsTheFlick() {
        let drag: [(time: Double, dx: CGFloat)] = (0..<10).map { (1 + Double($0) * 0.008, 4) }
        let last = drag.last!.time
        let rested = LibrarySwipe.releaseSamples(drag, liftedAt: last + 0.15)
        #expect(LibrarySwipe.target(reveal: 0.3, velocity: LibrarySwipe.velocity(samples: rested, width: 417)) == 0)
        let brief = LibrarySwipe.releaseSamples(drag, liftedAt: last + 0.06)
        #expect(LibrarySwipe.target(reveal: 0.3, velocity: LibrarySwipe.velocity(samples: brief, width: 417)) == 1)
        let moving = LibrarySwipe.releaseSamples(drag, liftedAt: last + 0.008)
        #expect(LibrarySwipe.velocity(samples: moving, width: 417) > 0.2)
    }

    /// Arc comes back into Media after the Library was left on Boosts, and into any other page where it was left.
    @Test func theLibraryComesBackOnMediaAfterBoosts() {
        #expect(LibraryPage.boosts.remembered == .media)
        for page in LibraryPage.allCases where page != .boosts { #expect(page.remembered == page) }
    }

    /// The space swipe's spring: critically damped, so it never overshoots, and it picks up
    /// the release speed.
    @Test func settlesLikeASpaceSwipe() {
        var previous: CGFloat = 0.6
        for i in 1...60 {
            let x = LibrarySwipe.settle(from: 0.6, velocity: 0, to: 1, at: CGFloat(i) / 120)
            #expect(x <= 1 && x >= previous)
            previous = x
        }
        #expect(LibrarySwipe.settle(from: 0.6, velocity: 3, to: 1, at: 0.02) > LibrarySwipe.settle(from: 0.6, velocity: 0, to: 1, at: 0.02))
        #expect(!LibrarySwipe.isSettled(from: 0.6, velocity: 0, to: 1, at: 0.05, width: 347))
        #expect(LibrarySwipe.isSettled(from: 0.6, velocity: 0, to: 1, at: 1, width: 347))
    }

    /// A swipe settles as fast as Arc's: within 1 % of the way in 0.22 s and not before 0.15 s (Arc's spring,
    /// measured at ω ≈ 30.6). Cra used Dia's 0.4 s spring, still 14 % short at 0.22 s: on #613's side-by-side
    /// recording every Cra swipe took ~330 ms to land and every Arc swipe ~215 ms.
    @Test(.bug("https://github.com/crabrowser/cra/issues/613"))
    func settlesAsFastAsArcs() {
        let left = { (t: CGFloat) in 1 - LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t) }
        #expect(left(0.22) < 0.01)
        #expect(left(0.15) > 0.02)
        #expect(abs(LibrarySwipe.omega - 30.6) < 0.2)
        // At rest within a quarter point of a 347 pt sidebar page by a third of a second (Arc: ~0.27 s to rest).
        #expect(LibrarySwipe.isSettled(from: 0, velocity: 0, to: 1, at: 0.34, width: 347))
    }

    /// The Library button turns a settle around at the speed it is moving.
    @Test func settleVelocityIsTheSlope() {
        #expect(LibrarySwipe.settleVelocity(from: 0, velocity: 2, to: 1, at: 0) == 2)
        for t: CGFloat in [0.02, 0.1, 0.3] {
            let slope = (LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t + 0.0005)
                - LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: t - 0.0005)) / 0.001
            #expect(abs(LibrarySwipe.settleVelocity(from: 0, velocity: 0, to: 1, at: t) - slope) < 0.001)
        }
    }

    // MARK: From a hidden sidebar (Arc 1.173.1, 18 Nov 2026)

    @Test func aFloatingSidebarOnTheFirstSpaceSwipesIntoTheLibrary() {
        #expect(LibrarySwipe.startsFromHiddenSidebar(floatingShown: true, onFirstSpace: true))
        #expect(!LibrarySwipe.startsFromHiddenSidebar(floatingShown: true, onFirstSpace: false))
        #expect(!LibrarySwipe.startsFromHiddenSidebar(floatingShown: false, onFirstSpace: true))
    }

    /// Arc's page had moved 322 px when its floating sidebar had gone back 211 px, and 144 px for 97.
    @Test func theFloatingSidebarGoesBackTwoPointsForThePagesThree() {
        let library: CGFloat = 405
        func retreat(_ reveal: CGFloat) -> CGFloat {
            LibrarySwipe.floatingRetreat(reveal: reveal, library: library, hideTravel: 256)
        }
        for r: CGFloat in [0.178, 0.4] {
            let page = LibrarySwipe.pageEdgeFromHidden(reveal: r, library: library, inset: 0)
            #expect(abs(page / retreat(r) - 1.5) < 0.001)
        }
        #expect(abs(retreat(0.4) - 108) < 0.001)
        #expect(retreat(0) == 0)
        #expect(retreat(-0.1) == 0)
        // With the Library in, a 250 pt sidebar 6 pt inside the window is out of sight.
        #expect(retreat(1) >= 256)
    }

    @Test func aWideFloatingSidebarClearsTheWindowBeforeItIsDetached() {
        let library: CGFloat = 417, bodyTravel: CGFloat = 333, hideTravel: CGFloat = 349
        func retreat(_ reveal: CGFloat) -> CGFloat {
            LibrarySwipe.floatingRetreat(reveal: reveal, library: library, hideTravel: hideTravel)
        }
        #expect(retreat(0.5) == hideTravel / 2)
        #expect(retreat(0.98) > bodyTravel)
        #expect(retreat(1) == hideTravel)
        #expect(retreat(0) == 0)
    }

    /// From a hidden sidebar the Library comes in docked at its full width and pushes the page before it, as Arc
    /// 1.173.1's does (a 120 Hz recording, 18 Nov 2026): #679 asked for less of a push, and Arc's is this one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/679"))
    func thePageStaysAgainstTheLibraryFromItsHiddenPlace() {
        let library: CGFloat = 417
        let rest: CGFloat = 10
        #expect(LibrarySwipe.pageEdgeFromHidden(reveal: 0, library: library, inset: rest) == rest)
        #expect(LibrarySwipe.pageEdgeFromHidden(reveal: 0.01, library: library, inset: rest) == rest)
        let half: CGFloat = 208.5
        #expect(LibrarySwipe.pageEdgeFromHidden(reveal: 0.5, library: library, inset: rest) == half)
        #expect(LibrarySwipe.pageEdgeFromHidden(reveal: 1, library: library, inset: rest) == library)
        // The Library under it: its right edge is the page's left one.
        #expect(LibrarySwipe.libraryX(reveal: 0.5, base: 0, library: library) + library == half)
    }
}

/// The settle after a swipe counts its time from the first frame it draws, not from the release (#613).
@Suite struct SettleClockTests {
    /// On #613's side-by-side recording Cra's sidebar stood still for a frame when the fingers lifted, then jumped
    /// 25 to 46 points in one frame, where Arc's picked up speed over three frames. The release switches the space,
    /// which keeps the main thread from drawing for a frame or two, and a spring timed from the release had already
    /// run that long when it first drew. Timed from its first frame it starts with one frame's step, however long
    /// the release took.
    @Test(.bug("https://github.com/crabrowser/cra/issues/613"))
    func aSlowReleaseDoesNotJumpTheSettle() {
        let frame = 1.0 / 60
        let release = 100.0
        // The release frame takes 50 ms: the first frame drawn is three frames on.
        let firstFrame = release + 3 * frame
        var clock = SettleClock(started: release)
        let t1 = clock.elapsed(atFrame: firstFrame, interval: frame)
        let step = { (t: TimeInterval) in LibrarySwipe.settle(from: 0, velocity: 0.5, to: 1, at: CGFloat(t)) }
        // One frame's way, as if the settle had begun the frame before it drew.
        #expect(abs(t1 - frame) < 1e-9)
        #expect(step(t1) < step(frame) + 1e-9)
        // The next frames follow on from it, a frame apart.
        #expect(abs(clock.elapsed(atFrame: firstFrame + frame, interval: frame) - 2 * frame) < 1e-9)
        #expect(abs(clock.elapsed(atFrame: firstFrame + 2 * frame, interval: frame) - 3 * frame) < 1e-9)
        // Timed from the release, the first frame would have shown three frames' way at once: the jump.
        #expect(step(firstFrame - release) - step(t1) > 0.1)
    }

    /// Before its first frame the settle is where the release left it: a turn-around (the Library button pressed
    /// mid-settle) starts from there, at the release speed.
    @Test func beforeItsFirstFrameTheSettleHasNotMoved() {
        let clock = SettleClock(started: 10)
        #expect(clock.elapsed(now: 10.2) == 0)
        var drawn = clock
        _ = drawn.elapsed(atFrame: 10.05, interval: 1.0 / 120)
        #expect(abs(drawn.elapsed(now: 10.1) - (0.05 + 1.0 / 120)) < 1e-9)
    }

    /// The tint settles with the strip: one response for both, Arc's (ω = 2π / response).
    @Test(.bug("https://github.com/crabrowser/cra/issues/613"))
    func theTintSettlesOnTheSameSpring() {
        #expect(abs(LibrarySwipe.response - 0.205) < 1e-9)
        #expect(abs(LibrarySwipe.omega - 2 * .pi / LibrarySwipe.response) < 1e-9)
    }

    /// The Library button, ⇧⌘L and the Library's back arrow move it as a swipe does, wherever the sidebar is:
    /// with the sidebar hidden it slides in under the floating sidebar and lands docked, and one that brought a
    /// hidden sidebar out slides back out to it. It appeared at once from a hidden sidebar, and went back with the
    /// tab list showing for a few frames and the page widening in steps (#726).
    @Test(.bug("https://github.com/crabrowser/cra/issues/726"))
    func theButtonSlidesTheLibraryFromAHiddenSidebarAndBack() {
        // Hidden, out over the page or not: in from the window's edge.
        #expect(LibrarySwipe.buttonMotion(opening: true, sidebar: .hidden, swiping: false) == .slideFromHidden)
        // Docked, it was brought out by the Library or not: the spring, both ways.
        #expect(LibrarySwipe.buttonMotion(opening: false, sidebar: .docked, swiping: false) == .slide(to: 0))
        #expect(LibrarySwipe.buttonMotion(opening: true, sidebar: .docked, swiping: false) == .slide(to: 1))
        // A swipe in progress keeps the fingers in charge; the button lands it at once.
        #expect(LibrarySwipe.buttonMotion(opening: true, sidebar: .docked, swiping: true) == .show)
        #expect(LibrarySwipe.buttonMotion(opening: false, sidebar: .docked, swiping: true) == .close)
        // A page full screen for its own (a video's): nothing to slide beside.
        #expect(LibrarySwipe.buttonMotion(opening: true, sidebar: .none, swiping: false) == .show)
        #expect(LibrarySwipe.buttonMotion(opening: false, sidebar: .none, swiping: false) == .close)
    }

    /// The button's slide is the swipe's settle: eased out, most of it in the first tenth of a second and done in
    /// about a third, as Arc's (#726: 320 ms in the reporter's recording, the biggest step first).
    @Test(.bug("https://github.com/crabrowser/cra/issues/726"))
    func theButtonsSlideEasesOutInAboutAThirdOfASecond() {
        let w: CGFloat = 417
        let done = stride(from: 0.0, through: 1.0, by: 1.0 / 120).first {
            LibrarySwipe.isSettled(from: 0, velocity: 0, to: 1, at: CGFloat($0), width: w)
        }
        #expect(done.map { $0 > 0.25 && $0 < 0.45 } == true)
        #expect(LibrarySwipe.settle(from: 0, velocity: 0, to: 1, at: 0.1) > 0.6)
    }
}

/// The swipe into the Library as the reporter's recording of Arc on #942 shows it: the Library slides in over the
/// space's content, which recedes under it, with no tick on the trackpad; past the Library the rail's panel flexes;
/// and an incognito window swipes into a Library of its own three pages.
struct LibrarySwipeContentTests {
    /// The content shrinks to 0.9 as the Library comes in (Arc: 0.987, 0.981, 0.974 at 13 %, 19 %, 27 %), toward the
    /// Library's width across and the column's middle down. It slid away beside the Library before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/942"))
    func theSpacesContentShrinksUnderTheLibrary() {
        #expect(LibrarySwipe.contentScale(reveal: 0) == 1)
        #expect(abs(LibrarySwipe.contentScale(reveal: 0.134) - 0.987) < 0.002)
        #expect(abs(LibrarySwipe.contentScale(reveal: 0.267) - 0.974) < 0.002)
        #expect(LibrarySwipe.contentScale(reveal: 1) == 0.9)
        // Not past the Library: the rubber band and a pull the other way leave it as it was.
        #expect(LibrarySwipe.contentScale(reveal: 1.2) == 0.9)
        #expect(LibrarySwipe.contentScale(reveal: -0.1) == 1)
        let anchor = LibrarySwipe.contentAnchor(library: 417, height: 1000)
        #expect(anchor == CGPoint(x: 417, y: 500))
        // The anchor stays put; a row near the top left moves in toward it, a little right and down.
        #expect(LibrarySwipe.contentPoint(anchor, reveal: 0.5, anchor: anchor) == anchor)
        let row = LibrarySwipe.contentPoint(CGPoint(x: 26, y: 100), reveal: 1, anchor: anchor)
        #expect(abs(row.x - 65.1) < 0.01 && abs(row.y - 140) < 0.01)
    }

    /// Its text fades from 5 % of the way in and is gone a little past halfway (Arc: 0.91, 0.84, 0.69, 0.45 at
    /// 10, 13, 21 and 34 %), the same on the way back out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/942"))
    func theSpacesContentFadesUnderTheLibrary() {
        #expect(LibrarySwipe.contentAlpha(reveal: 0) == 1)
        #expect(LibrarySwipe.contentAlpha(reveal: 0.05) == 1)
        for (r, arc) in [(0.096, 0.914), (0.134, 0.843), (0.209, 0.693), (0.341, 0.449)] as [(CGFloat, CGFloat)] {
            #expect(abs(LibrarySwipe.contentAlpha(reveal: r) - arc) < 0.03)
        }
        #expect(LibrarySwipe.contentAlpha(reveal: 0.6) == 0)
        #expect(LibrarySwipe.contentAlpha(reveal: 1) == 0)
    }

    /// Past the Library the rail's panel stays against the column's edge and widens by the overscroll, its buttons
    /// going with the pages (Arc: 48 pt of overscroll, the panel's left edge still at 0). On the way in it is the
    /// Library's own.
    @Test(.bug("https://github.com/crabrowser/cra/issues/942"))
    func theRailFlexesPastTheLibrary() {
        #expect(LibrarySwipe.railStretch(reveal: 0.5, base: 347, library: 417) == 0)
        #expect(LibrarySwipe.railStretch(reveal: 1, base: 347, library: 417) == 0)
        let past = LibrarySwipe.reveal(from: 1, travel: 300, width: 417)!
        let x = LibrarySwipe.libraryX(reveal: past, base: 347, library: 417)
        #expect(x > 0)
        #expect(LibrarySwipe.railStretch(reveal: past, base: 347, library: 417) == x)
    }

    /// No tick into the Library or back out, by drag or by flick; a swipe out that goes on to the next space ticks
    /// there, once. It ticked at the Library before (#260's detent).
    @Test(.bug("https://github.com/crabrowser/cra/issues/942"))
    func theLibrarySwipeGivesNoTick() {
        func ticks(_ reveals: [CGFloat], landing: CGFloat, from start: CGFloat, thenSpaces spaces: [CGFloat] = [], landingOn page: Int? = nil) -> Int {
            var haptics = PageDetentHaptics(page: LibrarySwipe.detentPage(reveal: start))
            var n = reveals.filter { haptics.track(position: CGFloat(LibrarySwipe.detentPage(reveal: $0)), pages: -1...0) }.count
            if haptics.land(on: LibrarySwipe.detentPage(reveal: landing)) { n += 1 }
            n += spaces.filter { haptics.track(position: $0, pages: 0...1) }.count
            if let page, haptics.land(on: page) { n += 1 }
            return n
        }
        #expect(ticks([0.3, 0.6, 0.9], landing: 1, from: 0) == 0)
        #expect(ticks([0.2], landing: 1, from: 0) == 0)
        #expect(ticks([0.8, 0.3], landing: 0, from: 1) == 0)
        // Out of the Library and on to the next space: one tick, for that space.
        #expect(ticks([0.6, 0.2], landing: 0, from: 1, thenSpaces: [0.2, 0.6, 0.9], landingOn: 1) == 1)
    }

    /// An incognito window swipes into its Library as a normal one does, but never onto the normal windows' spaces;
    /// a Blank Window doesn't swipe. Its Library offers Media, Downloads and Easels only.
    @Test(.bug("https://github.com/crabrowser/cra/issues/942"))
    func anIncognitoWindowSwipesIntoAThreePageLibrary() {
        #expect(LibrarySwipe.pages(incognito: false, blank: false) == .spacesAndLibrary)
        #expect(LibrarySwipe.pages(incognito: true, blank: false) == .libraryOnly)
        #expect(LibrarySwipe.pages(incognito: false, blank: true) == .none)
        #expect(LibraryPage.offered(incognito: true) == [.media, .downloads, .easels])
        #expect(LibraryPage.offered(incognito: false) == LibraryPage.allCases)
        #expect(LibraryPage.shown(.easels, incognito: true) == .easels)
        #expect(LibraryPage.shown(.spaces, incognito: true) == .downloads)
        #expect(LibraryPage.shown(.archive, incognito: true) == .downloads)
        #expect(LibraryPage.shown(.archive, incognito: false) == .archive)
    }

    @Test func hidingTheLibraryKeepsSpaceSwipes() throws {
        #expect(!AppSettings().hideLibraryInSidebar)
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!settings.hideLibraryInSidebar)
        settings.hideLibraryInSidebar = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.hideLibraryInSidebar)
        #expect(saved.swipeBetweenSpaces)
        #expect(UsageStats.changedSettings(saved)["hideLibraryInSidebar"] == "true")
        let result = try #require(SettingsSearch.results(for: "hide Library").first)
        #expect(result.title == "Hide the Library space and button")
        #expect(result.tab == .design)
        #expect(result.page == .sidebar)
        #expect(SettingsSearch.results(for: "downloads address bar").contains(result))

        #expect(LibrarySwipe.pages(incognito: false, blank: false, hideLibrary: true) == .spacesOnly)
        #expect(LibrarySwipe.pages(incognito: true, blank: false, hideLibrary: true) == .none)
        #expect(LibrarySwipe.pages(incognito: false, blank: true, hideLibrary: true) == .none)
        #expect(LibrarySwipe.pages(incognito: false, blank: false, swipeOff: true, hideLibrary: true) == .none)
        // The keyboard can still bring the Library in. A swipe can then take it back out.
        #expect(LibrarySwipe.pages(incognito: false, blank: false, hideLibrary: true, libraryVisible: true) == .spacesAndLibrary)
        #expect(LibrarySwipe.pages(incognito: true, blank: false, hideLibrary: true, libraryVisible: true) == .libraryOnly)
        #expect(!LibrarySwipe.Pages.spacesOnly.includesLibrary)
        #expect(!LibrarySwipe.Pages.none.includesLibrary)
        #expect(LibrarySwipe.Pages.spacesAndLibrary.includesLibrary)
        #expect(LibrarySwipe.Pages.libraryOnly.includesLibrary)
    }

    /// Settings' "Swipe between spaces" off (#1003, not in Arc): a sideways swipe over the sidebar pages nothing, in any
    /// window, so a Magic Mouse's sideways drift can't switch spaces or profiles. On, as before and as in Arc.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1003"))
    func swipeBetweenSpacesOffPagesNothing() {
        #expect(LibrarySwipe.pages(incognito: false, blank: false, swipeOff: true) == .none)
        #expect(LibrarySwipe.pages(incognito: true, blank: false, swipeOff: true) == .none)
        #expect(LibrarySwipe.pages(incognito: false, blank: false, swipeOff: false) == .spacesAndLibrary)
        #expect(AppSettings().swipeBetweenSpaces, "on by default, as Arc swipes")
        let old = try! JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.swipeBetweenSpaces, "a settings file from before the switch swipes as it did")
    }

    /// Settings' "Haptic feedback when switching spaces" (#1392, not in Arc): a Force Touch trackpad can't tick once
    /// the fingers are off it, so a flick's tick comes and goes; the reporter turns them off. On by default, as Cra
    /// and Arc tick; a file from before the switch ticks as it did, one with it off stays off, and its use is reported.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1392"))
    func spaceSwipeHapticsSwitch() throws {
        #expect(AppSettings().hapticFeedbackOnSpaceSwipe, "on by default")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.hapticFeedbackOnSpaceSwipe, "a settings file from before the switch ticks as it did")
        let off = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hapticFeedbackOnSpaceSwipe":false}"#.utf8))
        #expect(!off.hapticFeedbackOnSpaceSwipe)
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off))
        #expect(!again.hapticFeedbackOnSpaceSwipe, "saved and loaded, it stays off")
        #expect(again.hapticFeedbackOnReorder, "the reorder ticks keep their own switch")
        #expect(UsageStats.changedSettings(off)["hapticFeedbackOnSpaceSwipe"] == "false")
    }
}
