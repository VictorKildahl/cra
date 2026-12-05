import CoreGraphics
import CraCore
import Testing

/// Settings' member card turning toward the pointer and lighting its art there, as Arc 1.176.0's membership card does.
struct MemberCardTiltTests {
    static let card = CGSize(width: 240, height: 360)

    static func at(_ x: CGFloat, _ y: CGFloat, reduceMotion: Bool = false) -> MemberCardTilt {
        MemberCardTilt.hovered(at: CGPoint(x: x, y: y), in: card, reduceMotion: reduceMotion)
    }

    @Test func theMiddleOfTheCardGrowsItWithoutTurningIt() {
        let t = Self.at(120, 180)
        #expect(t.yaw == 0 && t.pitch == 0)
        #expect(t.scale == 1.05)
        #expect(t.light == CGPoint(x: 0.5, y: 0.5))
        #expect(t.lightStrength == 1)
    }

    @Test func theCornerUnderThePointerComesTowardTheViewer() {
        let topRight = Self.at(240, 0)
        #expect(topRight.yaw == 2, "the right edge comes forward")
        #expect(topRight.pitch == 2, "the top edge comes forward")
        let bottomLeft = Self.at(0, 360)
        #expect(bottomLeft.yaw == -2, "the left edge comes forward")
        #expect(bottomLeft.pitch == -2, "the bottom edge comes forward")
    }

    @Test func theTurnGrowsInStepWithTheDistanceFromTheMiddle() {
        let t = Self.at(180, 90)
        #expect(t.yaw == 1 && t.pitch == 1, "halfway to the right and to the top edge, half the edge's turn")
        #expect(t.light == CGPoint(x: 0.75, y: 0.25), "the light is where the pointer is")
    }

    @Test func aPointPastAnEdgeTurnsTheCardNoFurtherThanTheEdge() {
        let t = Self.at(270, -30)
        #expect(t.yaw == 2 && t.pitch == 2)
        #expect(t.light == CGPoint(x: 1, y: 0))
    }

    @Test func withReduceMotionTheCardStaysFlatAndTheLightStill() {
        let a = Self.at(10, 10, reduceMotion: true)
        let b = Self.at(230, 350, reduceMotion: true)
        #expect(a == b, "the pointer moves nothing")
        #expect(a.yaw == 0 && a.pitch == 0 && a.scale == 1)
        #expect(a.light == CGPoint(x: 0.5, y: 0.5) && a.lightStrength == 1)
    }

    @Test func reduceMotionTurnedOnUnderARestingPointerFlattensTheCardAtOnce() {
        let turned = Self.at(240, 0)
        #expect(turned.drawn(reduceMotion: true) == Self.at(240, 0, reduceMotion: true),
                "drawn as if the pointer had come with Reduce Motion on, with no pointer move")
        #expect(turned.drawn(reduceMotion: false) == turned, "turned off again, the card turns as the pointer has it")
        let gone = turned.left.drawn(reduceMotion: true)
        #expect(gone.scale == 1 && gone.lightStrength == 0, "off the card its light stays out")
    }

    @Test func offTheCardItGoesFlatAndTheLightFadesWhereItWas() {
        let left = Self.at(180, 90).left
        #expect(left.yaw == 0 && left.pitch == 0 && left.scale == 1)
        #expect(left.lightStrength == 0)
        #expect(left.light == CGPoint(x: 0.75, y: 0.25), "the light doesn't slide away while it fades")
        #expect(MemberCardTilt.flat.left == MemberCardTilt.flat)
    }

    @Test func aCardWithNoSizeYetDoesNotTurn() {
        let t = MemberCardTilt.hovered(at: CGPoint(x: 5, y: 5), in: .zero, reduceMotion: false)
        #expect(t.yaw == 0 && t.pitch == 0 && t.scale == 1, "no division by a zero size")
        #expect(!MemberCardTilt.isOnCard(CGPoint(x: 5, y: 5), in: .zero, hovered: true, reduceMotion: false))
    }

    // MARK: The pointer near an edge (Arc drops its card there while the pointer is still on it)

    static func onCard(_ x: CGFloat, _ y: CGFloat, hovered: Bool, reduceMotion: Bool = false) -> Bool {
        MemberCardTilt.isOnCard(CGPoint(x: x, y: y), in: card, hovered: hovered, reduceMotion: reduceMotion)
    }

    @Test func whileTheCardIsUpThePointerStaysOnItInTheBandItGrewInto() {
        // Grown 5 %, the card reaches 6 pt past its flat sides and 9 pt past its top and bottom.
        #expect(Self.onCard(244, 180, hovered: true), "4 pt past the flat right edge is on the grown card")
        #expect(Self.onCard(-4, 180, hovered: true), "and 4 pt past the left edge")
        #expect(Self.onCard(120, -8, hovered: true), "and 8 pt over the top")
        #expect(Self.onCard(120, 368, hovered: true), "and 8 pt under the bottom")
    }

    @Test func theEdgeUnderThePointerComesForwardSoTheBandReachesFurtherThere() {
        // Grown alone the top edge is 9 pt up; turned toward the eye it draws about 12 pt up, and the corner more.
        #expect(Self.onCard(120, -11, hovered: true))
        #expect(Self.onCard(248, -13, hovered: true), "the top right corner, turned toward the eye")
    }

    @Test func comingOntoTheCardStartsOnTheFlatCard() {
        #expect(!Self.onCard(244, 180, hovered: false))
        #expect(!Self.onCard(120, -8, hovered: false))
        #expect(Self.onCard(240, 0, hovered: false), "its edge is on it")
        #expect(Self.onCard(120, 180, hovered: false))
    }

    @Test func pastTheGrownCardThePointerIsOff() {
        #expect(!Self.onCard(252, 180, hovered: true))
        #expect(!Self.onCard(-10, 180, hovered: true))
        #expect(!Self.onCard(120, -16, hovered: true))
        #expect(!Self.onCard(120, 376, hovered: true))
        #expect(!Self.onCard(252, -16, hovered: true), "past the turned corner")
    }

    @Test func inTheBandTheCardTurnsAsAtItsEdge() {
        #expect(Self.at(244, 180) == Self.at(240, 180))
        #expect(Self.at(120, -8) == Self.at(120, 0))
        #expect(Self.at(248, -13) == Self.at(240, 0))
    }

    @Test func withReduceMotionTheCardDoesNotGrowSoItsBandIsOff() {
        #expect(!Self.onCard(244, 180, hovered: true, reduceMotion: true))
        #expect(Self.onCard(240, 180, hovered: true, reduceMotion: true))
    }

    @Test func theCardDrawsGrownAndTurnedTowardThePointer() {
        let close = { (a: CGFloat, b: CGFloat) in abs(a - b) < 0.01 }
        let flat = MemberCardTilt.flat.frame(in: Self.card)
        #expect(flat == CGRect(origin: .zero, size: Self.card))
        let middle = Self.at(120, 180).frame(in: Self.card)
        #expect(close(middle.minX, -6) && close(middle.maxX, 246) && close(middle.minY, -9) && close(middle.maxY, 369),
                "grown 5 % about its middle: \(middle)")
        let right = Self.at(240, 180).frame(in: Self.card)
        #expect(close(right.maxX, 247.48), "the right edge comes forward and draws further out: \(right)")
        #expect(close(right.minX, -4.40), "the left edge goes back and draws further in: \(right)")
        let corner = Self.at(240, 0).frame(in: Self.card)
        #expect(close(corner.maxX, 249.89) && close(corner.minY, -14.83), "the top right corner comes forward: \(corner)")
    }

    @Test func theViewReadsThePointerAsFarAsTheCardReaches() {
        let reach = MemberCardTilt.reach(in: Self.card)
        let around = CGRect(origin: .zero, size: Self.card).insetBy(dx: -reach, dy: -reach)
        for (x, y) in [(0.0, 0.0), (240, 0), (0, 360), (240, 360), (240, 180), (120, 0)] {
            let drawn = Self.at(x, y).frame(in: Self.card)
            #expect(around.contains(drawn), "turned toward \(x),\(y) the card draws at \(drawn), past \(reach) pt")
        }
        #expect(reach < 18, "short of the buttons 18 pt under the card")
    }
}
