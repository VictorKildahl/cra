import CoreGraphics
import CraCore
import Testing

/// Arc's swipe to dismiss a Peek and ⇧⌘T's Peek from the pointer, as measured from giladgd's recording of Arc
/// (GitHub #944): a 1290 × 1102 pt card at 1 px per pt, ~53 fps.
struct PeekSwipeTests {
    static let card = CGRect(x: 436, y: 26, width: 1290, height: 1102)
    static let column = PeekLayout.column(beside: card)

    /// Fingers to the right, `points` of travel in `steps`, as a trackpad with natural scrolling sends them, at
    /// `speed` points a second; `time` is when the last step came.
    static func swipe(_ points: [CGFloat], natural: Bool = true, speed: CGFloat = 600) -> (swipe: PeekSwipe, time: Double) {
        var s = PeekSwipe()
        var t = 100.0
        s.begin()
        for p in points {
            t += Double(abs(p) / speed)
            _ = s.move(dx: natural ? p : -p, dy: 0, inverted: natural, at: t)
        }
        return (s, t)
    }

    static func travel(_ points: CGFloat) -> [CGFloat] { Array(repeating: 10, count: Int(points / 10)) }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"), .bug("https://github.com/VictorKildahl/cra/issues/1826"))
    func fingersRightShrinkTheCardAndSlideItRight() {
        // Arc: tugged 0.06 pt a point of travel, the card moved by the tug and scaled by 1 − 0.001 × the tug (#1826),
        // so × 0.964 (Victor's recording's deepest) is 600 pt of travel, its centre 36 pt right, its vertical centre
        // where it was.
        let s = Self.swipe(Self.travel(600)).swipe
        #expect(abs(s.tug - 36) < 1e-9)
        let shrunk = PeekSwipe.card(Self.card, tug: s.tug)
        #expect(abs(shrunk.width / Self.card.width - 0.964) < 1e-9)
        #expect(abs((shrunk.midX - Self.card.midX) - 36) < 1e-9)
        #expect(abs(shrunk.midY - Self.card.midY) < 0.01)
        #expect(abs(shrunk.height / Self.card.height - shrunk.width / Self.card.width) < 0.0001)
        // Victor's recording (a 1118 pt card): the centre moved 0.91 of the width lost; Arc's tug gives 0.89.
        let recorded = CGRect(x: 0, y: 0, width: 1118, height: 1059)
        let moved = PeekSwipe.card(recorded, tug: 36)
        #expect(abs((moved.midX - recorded.midX) / (recorded.width - moved.width) - 0.91) <= 0.03)
        // Linear: halfway, half the way.
        let half = PeekSwipe.card(Self.card, tug: 18)
        #expect(abs(half.width - (Self.card.width + shrunk.width) / 2) <= 0.01)
        #expect(PeekSwipe.card(Self.card, tug: 0) == Self.card)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"), .bug("https://github.com/VictorKildahl/cra/issues/1826"))
    func swingingBackPastTheStartGrowsTheCard() {
        // Swung 600 pt left of the start: × 1.036 (the reporter's recording, 1336 pt), its centre 36 pt left, 0.90 of
        // the width gained on Victor's 1118 pt card as measured.
        let s = Self.swipe([10] + Array(repeating: -10, count: 61)).swipe
        let grown = PeekSwipe.card(Self.card, tug: s.tug)
        #expect(abs(grown.width - 1336) <= 1.5)
        #expect(abs((grown.midX - Self.card.midX) + 36) < 1e-9)
        #expect(abs(grown.midY - Self.card.midY) < 0.01)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func theButtonsMoveAgainstTheCardWithoutScaling() {
        // Arc's Close glyph in the reporter's recording: 18 pt left with the card shrunk to × 0.972 (under it), 35 pt
        // right and 19 up with it grown to × 1.036.
        let shrunk = PeekSwipe.column(Self.column, card: Self.card, tug: 28)
        let grown = PeekSwipe.column(Self.column, card: Self.card, tug: -36)
        #expect(shrunk.size == Self.column.size && grown.size == Self.column.size)
        #expect(abs((shrunk.minX - Self.column.minX) + 23) <= 5)
        #expect(abs((grown.minX - Self.column.minX) - 35) <= 2)
        #expect(abs((grown.maxY - Self.column.maxY) - 19.5) <= 1.5)
        #expect(abs((shrunk.maxY - Self.column.maxY) + 15.5) <= 1.5)
        #expect(PeekSwipe.column(Self.column, card: Self.card, tug: 0) == Self.column)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func onlyFingersToTheRightTakeHold() {
        // "Starting to swipe from right to left initially does nothing", nor does it later in the same swipe.
        var left = Self.swipe([-4, -4, -4, 20, 40, 60])
        #expect(left.swipe.state == .ignored)
        #expect(left.swipe.end(at: left.time) == nil)
        // Up and down is the page's scroll, not a swipe.
        var s = PeekSwipe()
        s.begin()
        let vertical = s.move(dx: 0, dy: -10, inverted: true, at: 1)
        #expect(!vertical)
        #expect(s.state == .ignored)
        // To the right: the card follows.
        var right = PeekSwipe()
        right.begin()
        let first = right.move(dx: 4, dy: 0, inverted: true, at: 1)
        let second = right.move(dx: 4, dy: 0, inverted: true, at: 1.01)
        #expect(!first)
        #expect(second)
        #expect(right.state == .tracking)
        #expect(abs(right.tug - 0.48) < 1e-9)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func theFingersDirectionNotTheScrolls() {
        // Natural scrolling or not, fingers to the right are the same swipe.
        #expect(Self.swipe([10, 10, 10], natural: true).swipe.tug == Self.swipe([10, 10, 10], natural: false).swipe.tug)
        #expect(Self.swipe([10, 10, 10], natural: false).swipe.state == .tracking)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func onceHeldItGoesBothWays() {
        // "it's also possible to swipe towards the other direction and actually get the Peek window to grow".
        var s = Self.swipe([10, 10, -10, -10, -10, -10, -10])
        #expect(s.swipe.state == .tracking)
        #expect(abs(s.swipe.tug + 1.8) < 1e-9)
        #expect(PeekSwipe.scale(tug: s.swipe.tug) > 1)
        // Let go grown: it settles back.
        #expect(s.swipe.end(at: s.time) == .settle)
        #expect(s.swipe.state == .idle)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"), .bug("https://github.com/VictorKildahl/cra/issues/1826"))
    func letGoFarEnoughRightItCloses() {
        // Arc (#1826): let go moving right, faster than 50 pt/s, it closes from 75 pt; let go still, from 152 pt.
        var flickShort = Self.swipe(Self.travel(70))
        #expect(flickShort.swipe.end(at: flickShort.time) == .settle)
        var flick = Self.swipe(Self.travel(80))
        #expect(flick.swipe.end(at: flick.time) == .close)
        var heldShort = Self.swipe(Self.travel(140))
        #expect(heldShort.swipe.end(at: heldShort.time + 0.3) == .settle)
        var held = Self.swipe(Self.travel(160))
        #expect(held.swipe.end(at: held.time + 0.3) == .close)
        // Slowly (under 50 pt/s) counts as still.
        var crawl = Self.swipe(Self.travel(100), speed: 40)
        #expect(crawl.swipe.end(at: crawl.time) == .settle)
        // Moving back left when they let go: it goes back, however far it was.
        var back = Self.swipe(Self.travel(300) + [-10, -10, -10, -10])
        #expect(back.swipe.end(at: back.time) == .settle)
        // The system took the gesture: back to its place.
        var taken = Self.swipe(Self.travel(300))
        #expect(taken.swipe.end(at: taken.time, cancelled: true) == .settle)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1826")) func crossingTheCloseLineMovingRightTapsTheTrackpad() {
        // Arc: once as the travel goes past 152 pt to the right, not on the way back, and again on the next way out.
        var s = PeekSwipe()
        s.begin()
        var t = 0.0
        var taps: [CGFloat] = []
        func go(_ dx: CGFloat, _ n: Int, every: Double = 1.0 / 60) {
            for _ in 0..<n {
                t += every
                _ = s.move(dx: dx, dy: 0, inverted: true, at: t)
                if s.crossedClose { taps.append(s.travelX) }
            }
        }
        go(10, 20)
        #expect(taps == [160])
        go(-10, 10)
        #expect(taps == [160])
        go(10, 10)
        #expect(taps == [160, 160])
        // Crawling across it with the fingers last seen moving left: no tap.
        var slow = PeekSwipe()
        slow.begin()
        t = 0
        var crawlTaps = 0
        for dx: CGFloat in Array(repeating: 10, count: 20) + Array(repeating: -10, count: 5) {
            t += 1.0 / 60
            _ = slow.move(dx: dx, dy: 0, inverted: true, at: t)
        }
        for _ in 0..<10 {
            t += 1
            _ = slow.move(dx: 2, dy: 0, inverted: true, at: t)
            if slow.crossedClose { crawlTaps += 1 }
        }
        #expect(slow.travelX >= PeekSwipe.closeTravel)
        #expect(crawlTaps == 0)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1728"), .bug("https://github.com/VictorKildahl/cra/issues/1826"))
    func aLongSwipeKeepsFollowingWithGrowingResistance() {
        // giladgd's second recording of Arc (#944, 15 Dec 2026, 1 px per pt): a 1231 pt card got down to 1172 pt
        // (× 0.953) with the fingers still on the trackpad, and up to 1293 (× 1.050) swung back. It never stops
        // following them. Arc's own numbers (#1826): it resists from the first point, 0.06 pt a point, the same all
        // the way, and stays where the fingers let it until they lift.
        var tugs: [CGFloat] = []
        for steps in 1...80 { tugs.append(Self.swipe(Array(repeating: 10, count: steps)).swipe.tug) }
        for i in 1..<tugs.count { #expect(abs((tugs[i] - tugs[i - 1]) - 0.6) < 1e-9, "\((i + 1) * 10) pt") }
        // A long swipe reaches Arc's depth both ways.
        let far = Self.swipe(Self.travel(790)).swipe
        #expect(PeekSwipe.scale(tug: far.tug) <= 0.953)
        let back = Self.swipe([10] + Array(repeating: -10, count: 85)).swipe
        #expect(PeekSwipe.scale(tug: back.tug) >= 1.050)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944")) func itSettlesBackOnArcsCurve() {
        // Arc, from a grown card, a frame (1/53 s) apart: 0.20, 0.41, 0.54, 0.64, 0.78, 0.81, 0.92, 0.95, 0.98 of the
        // way, the first a frame after the fingers let go.
        let measured: [Double] = [0.20, 0.41, 0.54, 0.64, 0.78, 0.81, 0.92, 0.95, 0.98]
        for (i, m) in measured.enumerated() {
            let t = Double(i + 1) * 0.0188
            let way = Double(1 - PeekSwipe.settling(from: -36, at: t) / -36)
            #expect(abs(way - m) <= 0.07, "frame \(i + 1): \(way) against \(m)")
        }
        #expect(PeekSwipe.settling(from: 25, at: PeekSwipe.settleDuration) == 0)
        #expect(PeekSwipe.settling(from: 25, at: 0) == 25)
    }

    @Test func aCloseReachesTheOpeningRectBeforeDissolving() {
        let held = PeekSwipe.moment(card: Self.card, column: Self.column, tug: 32)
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
