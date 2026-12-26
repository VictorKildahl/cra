import CoreGraphics
@testable import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs & Links ▸ Behavior ▸ "Tuck Picture in Picture away at the screen’s edge" (#2680): dragged past the left
/// or right edge the window leaves a strip in sight, and comes back where it was. Arc's always sprang into a corner (#332).
struct PictureInPictureTuckTests {
    private typealias Display = PictureInPictureLayout.Display
    private let mac = Display(id: "mac", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visible: CGRect(x: 0, y: 0, width: 1728, height: 1084))
    private let home = CGRect(x: 1078, y: 714, width: 640, height: 360)

    private func dropped(x: CGFloat, y: CGFloat = 400, pointer: CGPoint? = nil, on displays: [Display]? = nil) -> PictureInPictureTuck? {
        PictureInPictureTuck(dropping: CGRect(x: x, y: y, width: 640, height: 360), start: home, pointer: pointer, displays: displays ?? [mac])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func aThirdPastTheLeftOrRightEdgeTucksItAwayButForAStrip() throws {
        let right = try #require(dropped(x: 1728 - 400))
        #expect(right.side == .right)
        #expect(right.frame == CGRect(x: 1704, y: 400, width: 640, height: 360), "24 pt in sight, at the height it was let go")
        #expect(right.home == home, "it comes back where the drag began, at its size")
        let left = try #require(dropped(x: -240))
        #expect(left.side == .left)
        #expect(left.frame == CGRect(x: 24 - 640, y: 400, width: 640, height: 360))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func lessThanThatStaysWithTheCorners() {
        #expect(dropped(x: 1728 - 640 + 200) == nil)
        #expect(dropped(x: -200) == nil)
        #expect(dropped(x: 500) == nil, "wholly on screen")
        #expect(dropped(x: 500, y: -200) == nil, "past the bottom")
        #expect(dropped(x: 500, y: 950) == nil, "past the top")
    }

    /// Held by its right end, the window can't get a third past the right edge: the pointer stops there first.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func pushedAgainstTheEdgeItTucksAwayWhereverItIsHeld() {
        #expect(dropped(x: 1728 - 600, pointer: CGPoint(x: 1727, y: 500))?.side == .right)
        #expect(dropped(x: -40, pointer: CGPoint(x: 0, y: 500))?.side == .left)
        #expect(dropped(x: 1728 - 600, pointer: CGPoint(x: 1700, y: 500)) == nil, "short of the edge")
        #expect(dropped(x: 1728 - 640, pointer: CGPoint(x: 1727, y: 500)) == nil, "nothing past it")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func theStripStaysClearOfTheMenuBarAndTheDock() throws {
        #expect(try #require(dropped(x: 1500, y: 900)).frame.maxY == 1074)
        #expect(try #require(dropped(x: 1500, y: -100)).frame.minY == 10)
        // A Dock on the left: the strip is beside it, not under it.
        let docked = Display(id: "mac", frame: mac.frame, visible: CGRect(x: 80, y: 0, width: 1648, height: 1084))
        #expect(try #require(dropped(x: -300, on: [docked])).frame.maxX == 104)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func anEdgeWithADisplayBeyondItIsNone() throws {
        let desk = Display(id: "desk", frame: CGRect(x: 1728, y: 0, width: 2560, height: 1440), visible: CGRect(x: 1728, y: 0, width: 2560, height: 1415))
        #expect(dropped(x: 1728 - 400, on: [mac, desk]) == nil)
        #expect(dropped(x: 1728 + 2560 - 400, on: [mac, desk])?.side == .right, "the desk's own right edge is")
        #expect(dropped(x: -300, on: [mac, desk])?.side == .left)
        // Above the smaller display's top there is nothing beyond a taller one's left edge.
        let tall = Display(id: "tall", frame: CGRect(x: 1728, y: 0, width: 2560, height: 2000), visible: CGRect(x: 1728, y: 0, width: 2560, height: 1975))
        #expect(try #require(dropped(x: 1728 - 250, y: 1200, on: [mac, tall])).frame.minX == 1728 + 24 - 640)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func fromAnotherDisplayItComesBackBesideItsStrip() throws {
        let desk = Display(id: "desk", frame: CGRect(x: 1728, y: 0, width: 3456, height: 2168), visible: CGRect(x: 1728, y: 0, width: 3456, height: 2168))
        let t = try #require(PictureInPictureTuck(dropping: CGRect(x: 5184 - 300, y: 900, width: 640, height: 360), start: home, from: mac, pointer: nil, displays: [mac, desk]))
        #expect(t.frame.size == CGSize(width: 1280, height: 720), "the same share of the wider display, as any drag there")
        #expect(t.home == CGRect(x: 5184 - 10 - 1280, y: 720, width: 1280, height: 720))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func pulledInItComesBackAndAlongTheEdgeItStays() throws {
        let t = try #require(dropped(x: 1500))
        #expect(t.dropped(at: t.frame.offsetBy(dx: -60, dy: 0), pointer: nil, displays: [mac]) == .back(home))
        guard case .tucked(let lower) = t.dropped(at: t.frame.offsetBy(dx: -5, dy: -150), pointer: nil, displays: [mac]) else {
            Issue.record("moved along the edge it stays tucked away")
            return
        }
        #expect(lower.frame == t.frame.offsetBy(dx: 0, dy: -150))
        #expect(lower.home == home)
        #expect(t.dropped(at: CGRect(x: 600, y: 300, width: 640, height: 360), pointer: nil, displays: [mac]) == .free, "wholly on screen, it rests there")
        guard case .tucked(let across) = t.dropped(at: CGRect(x: -400, y: 300, width: 640, height: 360), pointer: nil, displays: [mac]) else {
            Issue.record("dragged across, it tucks away on the other side")
            return
        }
        #expect(across.side == .left)
        #expect(across.home == home)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func aNewDisplayOrAnotherVideoSizeKeepsItWithinReach() throws {
        let t = try #require(dropped(x: 1500))
        #expect(t.settled(size: t.frame.size, displays: [mac]) == .tucked(t))
        let desk = Display(id: "desk", frame: CGRect(x: 1728, y: 0, width: 2560, height: 1440), visible: CGRect(x: 1728, y: 0, width: 2560, height: 1415))
        #expect(t.settled(size: t.frame.size, displays: [mac, desk]) == .back(home), "a display where the window was hidden")
        // The stream turned square: the strip is still 24 pt, and the way back is on screen.
        guard case .tucked(let square) = t.settled(size: CGSize(width: 360, height: 360), displays: [mac]) else {
            Issue.record("another video size keeps it tucked away")
            return
        }
        #expect(square.frame == CGRect(x: 1704, y: 400, width: 360, height: 360))
        #expect(square.home == CGRect(x: home.minX, y: home.minY, width: 360, height: 360))
        // Its display is gone: tucked away on the one that's left, coming back onto it.
        let small = Display(id: "small", frame: CGRect(x: 0, y: 0, width: 1280, height: 800), visible: CGRect(x: 0, y: 0, width: 1280, height: 775))
        guard case .tucked(let moved) = t.settled(size: t.frame.size, displays: [small]) else {
            Issue.record("on a smaller display it stays tucked away")
            return
        }
        #expect(moved.frame.minX == 1256)
        #expect(small.visible.contains(moved.home))
    }

    /// Two fingers move the window by `dx, dy` in five steps, with the pointer at `grip` from its left edge, and lift.
    private func swiped(from start: CGRect? = nil, dx: CGFloat, dy: CGFloat = 0, grip: CGFloat = 320, flicked: Bool = false,
                        on displays: [Display]? = nil) -> PictureInPictureTuck? {
        let displays = displays ?? [mac]
        var swipe = PictureInPictureThrow(frame: start ?? home, at: 0, pointer: CGVector(dx: grip, dy: 180), displays: displays.map(\.visible))
        for step in 1...5 { _ = swipe.move(dx: dx / 5, dy: dy / 5, at: Double(step) * 0.01) }
        let velocity = swipe.releaseVelocity(at: flicked ? 0.055 : 0.3)
        #expect((velocity != nil) == flicked)
        return PictureInPictureTuck(lifting: swipe, velocity: velocity, displays: displays)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func twoFingersPastTheEdgeTuckItAwayAsAMouseDragDoes() throws {
        let right = try #require(swiped(dx: 240))
        #expect(right.side == .right)
        #expect(right.frame == CGRect(x: 1704, y: 714, width: 640, height: 360))
        #expect(right.home == home, "it comes back where the fingers took it from")
        #expect(swiped(from: CGRect(x: 10, y: 10, width: 640, height: 360), dx: -240)?.side == .left)
        #expect(swiped(dx: 200) == nil, "less than a third past the edge")
        #expect(swiped(dx: -300) == nil, "wholly on screen")
        #expect(swiped(dx: 200, grip: 600)?.side == .right, "held by its right end, the pointer is against the edge")
    }

    /// The fingers often still move when they lift. That's a flick, which goes to a corner, unless it went past the edge.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func aFlickTucksItAwayOnlyPastTheEdgeItGoesTo() {
        #expect(swiped(dx: 240, flicked: true)?.side == .right)
        #expect(swiped(dx: 120, flicked: true) == nil, "short of a third it goes to a corner")
        #expect(swiped(dx: -400, flicked: true) == nil, "away from the edge")
        #expect(swiped(from: CGRect(x: 1400, y: 500, width: 640, height: 360), dx: 60, dy: -240, flicked: true) == nil, "down along the edge")
        #expect(swiped(from: CGRect(x: 1500, y: 500, width: 640, height: 360), dx: -120, flicked: true) == nil, "back in from past the edge")
    }

    /// The pointer rides along with the fingers and stops at the Dock (#516), so the window can't follow them over it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func twoFingersAgainstADockAtThatSideTuckItAwayToo() throws {
        let docked = Display(id: "mac", frame: mac.frame, visible: CGRect(x: 0, y: 0, width: 1648, height: 1084))
        let start = CGRect(x: 998, y: 400, width: 640, height: 360)
        #expect(try #require(swiped(from: start, dx: 300, grip: 600, on: [docked])).frame.minX == 1624, "beside the Dock")
        #expect(swiped(from: start, dx: 5, grip: 600, on: [docked]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func twoFingersTowardsAnotherDisplayDontTuckItAway() {
        let desk = Display(id: "desk", frame: CGRect(x: 1728, y: 0, width: 2560, height: 1440), visible: CGRect(x: 1728, y: 0, width: 2560, height: 1415))
        #expect(swiped(dx: 240, on: [mac, desk]) == nil)
    }

    /// The strip is only three grips wide: a press on its edge drags the window too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func aPressOnTheStripNeverResizes() {
        let frame = CGRect(x: 1704, y: 400, width: 640, height: 360)
        #expect(PictureInPictureGesture(mouse: CGPoint(x: 1706, y: 500), frame: frame).edge == .left)
        #expect(PictureInPictureGesture(mouse: CGPoint(x: 1706, y: 500), frame: frame, resizes: false).edge == .none)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2680"))
    func itIsOffByDefaultAndReportedLikeEverySwitch() throws {
        #expect(!AppSettings().pictureInPictureTucksAway)
        #expect(try !JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).pictureInPictureTucksAway, "an older settings file keeps Arc's way")
        var on = AppSettings()
        on.pictureInPictureTucksAway = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).pictureInPictureTucksAway)
        #expect(UsageStats.reportedSettings.contains("pictureInPictureTucksAway"))
    }
}
