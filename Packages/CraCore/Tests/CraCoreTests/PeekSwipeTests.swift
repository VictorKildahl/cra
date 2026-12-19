import CoreGraphics
import CraCore
import Testing

/// Arc's swipe to dismiss a Peek and ⇧⌘T's Peek from the pointer, as measured from giladgd's recording of Arc
/// (GitHub #944): a 1290 × 1102 pt card at 1 px per pt, ~53 fps.
struct PeekSwipeTests {
    static let card = CGRect(x: 436, y: 26, width: 1290, height: 1102)
    static let column = PeekLayout.column(beside: card)

    /// Fingers to the right, `points` of travel in `steps`, as a trackpad with natural scrolling sends them.
    static func swipe(_ points: [CGFloat], natural: Bool = true) -> PeekSwipe {
        var s = PeekSwipe()
        s.begin()
        for p in points { _ = s.move(dx: natural ? p : -p, dy: 0, inverted: natural) }
        return s
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func fingersRightShrinkTheCardAndSlideItRight() {
        // Arc in Victor's recording (100 fps): down to × 0.964, its centre 0.91 of the width it lost to the right (this
        // card: 1243.6 pt wide, 42.3 pt right), its vertical centre where it was.
        let shrunk = PeekSwipe.card(Self.card, at: 1)
        #expect(abs(shrunk.width - 1243.6) <= 1.5)
        #expect(abs((shrunk.midX - Self.card.midX) - 42.3) <= 1.5)
        #expect(abs(shrunk.midY - Self.card.midY) < 0.01)
        #expect(abs(shrunk.height / Self.card.height - shrunk.width / Self.card.width) < 0.0001)
        // Halfway, half the way.
        let half = PeekSwipe.card(Self.card, at: 0.5)
        #expect(abs(half.width - (Self.card.width + shrunk.width) / 2) <= 0.5)
        #expect(PeekSwipe.card(Self.card, at: 0) == Self.card)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func swingingBackPastTheStartGrowsTheCard() {
        // Arc: up to 1336 pt wide (the reporter's recording), its centre 0.90 of the width it gained to the left
        // (Victor's): 41.8 pt.
        let grown = PeekSwipe.card(Self.card, at: -1)
        #expect(abs(grown.width - 1336) <= 1.5)
        #expect(abs((grown.midX - Self.card.midX) + 41.8) <= 1.5)
        #expect(abs(grown.midY - Self.card.midY) < 0.01)
        // Further than that only as a long swipe takes it, with growing resistance (#1728).
        #expect(PeekSwipe.card(Self.card, at: -1.4).width > grown.width)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func theButtonsMoveAgainstTheCardWithoutScaling() {
        // Arc's Close glyph in the reporter's recording: 18 pt left with the card shrunk to × 0.972 (under it), 35 pt
        // right and 19 up with it grown.
        let shrunk = PeekSwipe.column(Self.column, card: Self.card, at: (1 - 0.972) / (1 - PeekSwipe.shrunkScale))
        let grown = PeekSwipe.column(Self.column, card: Self.card, at: -1)
        #expect(shrunk.size == Self.column.size && grown.size == Self.column.size)
        #expect(abs((shrunk.minX - Self.column.minX) + 23) <= 5)
        #expect(abs((grown.minX - Self.column.minX) - 35) <= 2)
        #expect(abs((grown.maxY - Self.column.maxY) - 19.5) <= 1.5)
        #expect(abs((shrunk.maxY - Self.column.maxY) + 15.5) <= 1.5)
        #expect(PeekSwipe.column(Self.column, card: Self.card, at: 0) == Self.column)
    }

    /// Buttons left of the card (Settings ▸ Links, not in Arc) keep their gap to the card's left edge as it shrinks
    /// away from them or grows toward them, unscaled, their top with the card's top.
    @Test func buttonsLeftOfTheCardKeepBesideIt() {
        let column = PeekLayout.column(beside: Self.card, side: .left)
        for progress in [0.5, 1, -1] {
            let card = PeekSwipe.card(Self.card, at: progress)
            let c = PeekSwipe.column(column, card: Self.card, at: progress)
            #expect(c.size == column.size)
            #expect(abs(card.minX - c.maxX - PeekLayout.buttonGap) < 0.001)
            #expect(abs(card.maxY - c.maxY - (Self.card.maxY - column.maxY)) < 0.001)
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func onlyFingersToTheRightTakeHold() {
        // "Starting to swipe from right to left initially does nothing", nor does it later in the same swipe.
        var left = Self.swipe([-4, -4, -4, 20, 40, 60])
        #expect(left.state == .ignored)
        #expect(left.end() == nil)
        // Up and down is the page's scroll, not a swipe.
        var s = PeekSwipe()
        s.begin()
        let vertical = s.move(dx: 0, dy: -10, inverted: true)
        #expect(!vertical)
        #expect(s.state == .ignored)
        // To the right: the card follows.
        var right = PeekSwipe()
        right.begin()
        let first = right.move(dx: 4, dy: 0, inverted: true)
        let second = right.move(dx: 4, dy: 0, inverted: true)
        #expect(!first)
        #expect(second)
        #expect(right.state == .tracking)
        #expect(right.progress == 0.08)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func theFingersDirectionNotTheScrolls() {
        // Natural scrolling or not, fingers to the right are the same swipe.
        #expect(Self.swipe([10, 10, 10], natural: true).progress == Self.swipe([10, 10, 10], natural: false).progress)
        #expect(Self.swipe([10, 10, 10], natural: false).state == .tracking)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func onceHeldItGoesBothWays() {
        // "it's also possible to swipe towards the other direction and actually get the Peek window to grow".
        var s = Self.swipe([10, 10, -10, -10, -10, -10, -10])
        #expect(s.state == .tracking)
        #expect(abs(s.progress + 0.3) < 1e-9)
        #expect(PeekSwipe.scale(at: s.progress) > 1)
        // Let go grown: it settles back.
        #expect(s.end() == .settle)
        #expect(s.state == .idle)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func letGoFarEnoughRightItCloses() {
        var short = Self.swipe(Array(repeating: 10, count: 5))
        #expect(short.end() == .settle)
        var far = Self.swipe(Array(repeating: 10, count: Int(PeekSwipe.closeTravel / 10)))
        #expect(far.end() == .close)
        // Long, slow swipes keep shrinking under the fingers, with diminishing motion.
        let atLimit = Self.swipe(Array(repeating: 10, count: 10)).progress
        let pastLimit = Self.swipe(Array(repeating: 10, count: 11)).progress
        var further = Self.swipe(Array(repeating: 10, count: 30))
        #expect(atLimit < pastLimit && pastLimit < further.progress && further.progress < PeekSwipe.resistanceStart + PeekSwipe.resistanceRoom)
        #expect(pastLimit - atLimit < 0.1)
        #expect(further.end() == .close)
        // The system took the gesture: back to its place.
        var taken = Self.swipe(Array(repeating: 10, count: 10))
        #expect(taken.end(cancelled: true) == .settle)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1728")) func aLongSwipeKeepsFollowingWithGrowingResistance() {
        // giladgd's second recording of Arc (#944, 15 Dec 2026, 1 px per pt): a 1231 pt card got down to 1172 pt
        // (× 0.953) with the fingers still on the trackpad, and up to 1293 (× 1.050) swung back. It never stops
        // following them; each step moves it less than the one before.
        var progress: [Double] = []
        for steps in 1...60 { progress.append(Self.swipe(Array(repeating: 10, count: steps)).progress) }
        for i in 1..<progress.count { #expect(progress[i] > progress[i - 1], "\((i + 1) * 10) pt") }
        for i in 9..<(progress.count - 1) {
            #expect(progress[i + 1] - progress[i] <= progress[i] - progress[i - 1] + 1e-12, "\((i + 1) * 10) pt")
        }
        // Still visibly moving between 150 and 300 pt of travel: more than half a percent of the card.
        let at150 = PeekSwipe.scale(at: Self.swipe(Array(repeating: 10, count: 15)).progress)
        let at300 = PeekSwipe.scale(at: Self.swipe(Array(repeating: 10, count: 30)).progress)
        #expect(at150 - at300 >= 0.006)
        // A long swipe reaches Arc's depth both ways.
        let far = Self.swipe(Array(repeating: 10, count: 40))
        #expect(PeekSwipe.scale(at: far.progress) <= 0.953)
        let back = Self.swipe([10] + Array(repeating: -10, count: 41))
        #expect(PeekSwipe.scale(at: back.progress) >= 1.050)
        // However far, it never collapses or balloons.
        let huge = Self.swipe(Array(repeating: 100, count: 100))
        #expect(PeekSwipe.scale(at: huge.progress) > 0.9)
        let hugeBack = Self.swipe([10] + Array(repeating: -100, count: 100))
        #expect(PeekSwipe.scale(at: hugeBack.progress) < 1.1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func itSettlesBackOnArcsCurve() {
        // Arc, from a grown card, a frame (1/53 s) apart: 0.20, 0.41, 0.54, 0.64, 0.78, 0.81, 0.92, 0.95, 0.98 of the
        // way, the first a frame after the fingers let go.
        let measured: [Double] = [0.20, 0.41, 0.54, 0.64, 0.78, 0.81, 0.92, 0.95, 0.98]
        for (i, m) in measured.enumerated() {
            let t = Double(i + 1) * 0.0188
            let way = 1 - PeekSwipe.settling(from: -1, at: t) / -1
            #expect(abs(way - m) <= 0.07, "frame \(i + 1): \(way) against \(m)")
        }
        #expect(PeekSwipe.settling(from: 0.7, at: PeekSwipe.settleDuration) == 0)
        #expect(PeekSwipe.settling(from: 0.7, at: 0) == 0.7)
    }

    @Test func aCloseReachesTheOpeningRectBeforeDissolving() {
        let held = PeekSwipe.moment(card: Self.card, column: Self.column, at: 0.9)
        let target = CGRect(x: 150, y: 120, width: 60, height: 18)
        let travel = PeekLayout.originTravelDuration
        let first = PeekLayout.closingToOrigin(from: held, to: target, at: 0)
        let mid = PeekLayout.closingToOrigin(from: held, to: target, at: travel / 2)
        let landed = PeekLayout.closingToOrigin(from: held, to: target, at: travel)
        let end = PeekLayout.closingToOrigin(from: held, to: target, at: PeekLayout.originCloseDuration)
        #expect(first.frame == held.frame)
        #expect(first.column == held.column)
        #expect(abs(mid.frame.width - (held.frame.width + target.width) / 2) < 0.01)
        #expect(mid.sourceOpacity == 0)
        #expect(landed.frame == target && landed.sourceOpacity == 0)
        #expect(end.frame == target && end.sourceOpacity == 1)
        var previous = first.frame.width
        for frameIndex in 1...13 {
            let frame = PeekLayout.closingToOrigin(from: held, to: target, at: Double(frameIndex) / 60).frame
            #expect(frame.width < previous)
            previous = frame.width
        }
    }

    // MARK: ⇧⌘T

    static let window = CGRect(x: 0, y: 0, width: 1728, height: 1084)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func aReopenedPeekGrowsFromThePointer() {
        // Wherever the pointer rests in the window, the sidebar too: never the link under it.
        #expect(PeekLayout.reopenOrigin(pointer: CGPoint(x: 900, y: 500), in: Self.window) == .click(CGRect(x: 890, y: 490, width: 20, height: 20)))
        #expect(PeekLayout.reopenOrigin(pointer: CGPoint(x: 100, y: 500), in: Self.window) == .click(CGRect(x: 90, y: 490, width: 20, height: 20)))
        // Kept in the window at its edge.
        let edge = PeekLayout.reopenOrigin(pointer: CGPoint(x: 1727, y: 1), in: Self.window)
        #expect(edge.map { Self.window.contains($0.rect) } == true)
        #expect(edge?.rect.size == PeekLayout.clickSourceSize)
        // The pointer outside the window: the whole area, as before.
        #expect(PeekLayout.reopenOrigin(pointer: CGPoint(x: 1800, y: 500), in: Self.window) == nil)
        #expect(PeekLayout.reopenOrigin(pointer: nil, in: Self.window) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func aReopenedPeekClosesShrinkingBackToIt() {
        // It closes into the square it grew from: smaller all the way, not out to the area.
        let from = PeekLayout.reopenOrigin(pointer: CGPoint(x: 900, y: 500), in: Self.window)!.rect
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window.size, contentMinX: 347))
        var last = card.width
        for t in stride(from: 0.0, through: PeekLayout.closeDuration(), by: 1.0 / 60) {
            let f = PeekLayout.closing(from: card, to: from, at: t).frame
            #expect(f.width <= last + 0.001 && f.width <= card.width)
            last = f.width
        }
        #expect(PeekLayout.closing(from: card, to: from, at: PeekLayout.closeDuration()).frame == from)
    }
}
