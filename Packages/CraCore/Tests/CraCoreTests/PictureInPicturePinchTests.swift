import CoreGraphics
import CraCore
import Testing

/// A two-finger pinch on the Picture in Picture window resizes it, as Arc's does (#534).
struct PictureInPicturePinchTests {
    /// A 1728 × 1117 display with a 33 pt menu bar.
    private let visible = CGRect(x: 0, y: 0, width: 1728, height: 1084)
    private var limits: (min: CGSize, max: CGSize) {
        PictureInPictureLayout.sizeLimits(aspect: 16.0 / 9, screen: CGRect(x: 0, y: 0, width: 1728, height: 1117), visible: visible)
    }

    /// The window after pinches of `steps`, from `frame`.
    private func pinch(_ frame: CGRect, _ steps: [CGFloat]) -> (PictureInPicturePinch, CGRect) {
        var p = PictureInPicturePinch(frame: frame)
        var f = frame
        for m in steps { f = p.magnify(by: m, minSize: limits.min, maxSize: limits.max, visible: visible) }
        return (p, f)
    }

    /// Fingers apart make the window larger, together smaller, around its centre and in the
    /// video's shape.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func apartGrowsTogetherShrinksAroundTheCentre() {
        let middle = CGRect(x: 600, y: 400, width: 448, height: 252)
        let (_, larger) = pinch(middle, [0.25])
        #expect(larger == CGRect(x: 544, y: 369, width: 560, height: 315))
        let (_, smaller) = pinch(middle, [-0.2])
        #expect(smaller.width == 358 && smaller.height == 201)
        #expect(abs(smaller.midX - middle.midX) <= 1 && abs(smaller.midY - middle.midY) <= 1)
    }

    @Test func offCentreZoomKeepsThePointerOverTheSameContent() {
        let start = CGRect(x: 600, y: 400, width: 448, height: 252)
        let anchor = CGPoint(x: 0.83, y: 0.59)
        let pointer = CGPoint(x: start.minX + anchor.x * start.width, y: start.minY + anchor.y * start.height)
        var p = PictureInPicturePinch(frame: start, anchor: anchor)
        for change in [0.40, -0.26] as [CGFloat] {
            let frame = p.magnify(by: change, minSize: limits.min, maxSize: limits.max, visible: visible)
            #expect(abs(frame.minX + anchor.x * frame.width - pointer.x) < 1)
            #expect(abs(frame.minY + anchor.y * frame.height - pointer.y) < 1)
        }
    }

    /// Each event's magnification is relative to the last, and the window follows every one
    /// (smooth, not one jump at the end).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func eventsCompound() {
        let middle = CGRect(x: 600, y: 400, width: 448, height: 252)
        let (p, f) = pinch(middle, [0.1, 0.1, 0.1])
        #expect(abs(p.scale - 1.331) < 0.0001)
        #expect(f.width == 596 && f.height == 335)
    }

    /// No smaller than Arc's 224 × 126, and the fingers turning back take it back at once: the
    /// scale stops where the window did.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func stopsAtTheSmallestAndComesStraightBack() {
        let middle = CGRect(x: 600, y: 400, width: 448, height: 252)
        let (_, smallest) = pinch(middle, [-0.5, -0.5, -0.5])
        #expect(smallest.size == CGSize(width: 224, height: 126))
        let (p, back) = pinch(middle, [-0.5, -0.5, -0.5, 0.1])
        #expect(p.scale == 0.55)
        #expect(back.width == 246)
    }

    /// A window resting in the top-right corner, 10 pt in, keeps that corner as it grows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func aWindowInACornerGrowsOutOfIt() {
        let corner = CGRect(x: 1728 - 10 - 448, y: 1084 - 10 - 252, width: 448, height: 252)
        let (_, f) = pinch(corner, [0.5])
        #expect(f.size == CGSize(width: 672, height: 378))
        #expect(f.maxX == 1718 && f.maxY == 1074)
        let (_, shrunk) = pinch(corner, [-0.25])
        #expect(shrunk.width == 336)
        #expect(shrunk.maxX == corner.maxX && shrunk.maxY == corner.maxY)
    }

    @Test func easesIntoAndOutOfAllFourCorners() {
        let inset = visible.insetBy(dx: 10, dy: 10)
        for right in [false, true] {
            for top in [false, true] {
                let w: CGFloat = 448, h: CGFloat = 252
                let offset: CGFloat = 8
                let start = CGRect(x: right ? inset.maxX - w - offset : inset.minX + offset,
                                   y: top ? inset.maxY - h - offset : inset.minY + offset, width: w, height: h)
                let anchor = CGPoint(x: right ? 0.8 : 0.2, y: top ? 0.8 : 0.2)
                let p = PictureInPicturePinch(frame: start, anchor: anchor)
                func at(_ width: CGFloat) -> CGRect {
                    p.frame(atWidth: width, minSize: limits.min, maxSize: limits.max, visible: visible)
                }
                func gap(_ f: CGRect) -> CGPoint {
                    CGPoint(x: right ? inset.maxX - f.maxX : f.minX - inset.minX,
                            y: top ? inset.maxY - f.maxY : f.minY - inset.minY)
                }
                #expect(at(w) == start)
                #expect(gap(at(w + 54)).x > 0)  // already easing, not glued to the edge
                #expect(gap(at(w + 360)) == .zero)
                #expect(gap(at(w - 62)).x > 14 && gap(at(w - 62)).y > 8)
                for width in stride(from: w - 80, through: w + 230, by: 2) {
                    let f = at(width), g = gap(f), n = gap(at(width + 2))
                    #expect(inset.contains(f))
                    #expect(abs(n.x - g.x) <= 2 && abs(n.y - g.y) <= 2)
                }
            }
        }
    }

    /// It grows no larger than its display has room for (less the gaps it keeps), and then
    /// comes back as soon as the fingers turn.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func stopsAtTheDisplaysEdges() {
        let corner = CGRect(x: 1728 - 10 - 448, y: 1084 - 10 - 252, width: 448, height: 252)
        let (p, f) = pinch(corner, [2, 2, 2])
        #expect(f.width == 1708 && f.height == 961)
        #expect(visible.insetBy(dx: 10, dy: 10).contains(f))
        let (_, back) = pinch(corner, [2, 2, 2, -0.5])
        #expect(back.width == 854)
        #expect(p.scale * 448 == 1708)
    }

    @Test func elasticTrackpadGrowsPastTheUpperAndSideEdgesButSettlesInTheSameCorner() {
        for right in [true, false] {
            let corner = CGRect(x: right ? visible.maxX - 10 - 448 : 10,
                                y: visible.maxY - 10 - 252, width: 448, height: 252)
            var gesture = PictureInPicturePinch(frame: corner, tracksElasticEdges: true)
            let rest = gesture.magnify(by: 0.48, minSize: limits.min, maxSize: limits.max, visible: visible)
            let live = gesture.frame(atWidth: rest.width, minSize: limits.min, maxSize: limits.max,
                                     visible: visible, cornerPull: 1)
            #expect(right ? live.maxX > visible.maxX : live.minX < visible.minX)
            #expect(live.maxY > visible.maxY)
            #expect(live.minX >= visible.minX - PictureInPicturePinch.trackpadSideSpill)
            #expect(live.maxX <= visible.maxX + PictureInPicturePinch.trackpadSideSpill)
            #expect(live.maxY <= visible.maxY + PictureInPicturePinch.trackpadVerticalSpill)
            #expect(visible.insetBy(dx: 10, dy: 10).contains(rest))
        }
    }

    @Test func bottomSpillIsTemporaryForDockedAndFreePiP() {
        for startX in [10.0, 410.0] {
            let frame = CGRect(x: startX, y: 10, width: 448, height: 252)
            var gesture = PictureInPicturePinch(frame: frame, tracksElasticEdges: true)
            let rest = gesture.magnify(by: 0.48, minSize: limits.min, maxSize: limits.max, visible: visible)
            let outside = gesture.frame(atWidth: rest.width, minSize: limits.min, maxSize: limits.max,
                                        visible: visible, cornerPull: 1)
            let closer = gesture.frame(atWidth: rest.width, minSize: limits.min, maxSize: limits.max,
                                       visible: visible, cornerPull: 0.4)
            #expect(outside.minY < visible.minY)
            #expect(outside.minY >= visible.minY - PictureInPicturePinch.trackpadVerticalSpill)
            #expect(closer.minY > outside.minY)
            #expect(visible.contains(rest))
        }
    }

    @Test func aShorterTrackpadPinchShrinksMoreWithoutAccumulatingDriftOnReversal() {
        let start = CGRect(x: 500, y: 400, width: 640, height: 360)
        var gesture = PictureInPicturePinch(frame: start, tracksElasticEdges: true)
        let reduced = gesture.magnify(by: -0.16, minSize: limits.min, maxSize: limits.max, visible: visible)
        #expect(reduced.width < (640 * 0.80))
        let returned = gesture.magnify(by: (1 / 0.84) - 1, minSize: limits.min, maxSize: limits.max, visible: visible)
        #expect(returned == start)
    }

    /// A pinch that rests (magnification 0) changes nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/534")) func restingFingersChangeNothing() {
        let middle = CGRect(x: 600, y: 400, width: 448, height: 252)
        #expect(pinch(middle, [0, 0]).1 == middle)
        let corner = CGRect(x: 1270, y: 822, width: 448, height: 252)
        #expect(pinch(corner, [0]).1 == corner)
    }
}
