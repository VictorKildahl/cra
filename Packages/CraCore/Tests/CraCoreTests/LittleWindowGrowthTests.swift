import CoreGraphics
import CraCore
import Testing

/// A Little Window grows out of the pointer as Arc's Little Arc does: drawn scaled, from 17 %, on a spring.
struct LittleWindowGrowthTests {
    /// Arc 1.171 at 60 frames a second: 24 %, 46 %, 65 % of the final width in its first three frames, the first
    /// `firstFrame` into the spring.
    @Test
    func itGrowsAsArcsFirstFramesDo() {
        #expect(LittleWindowGrowth.scale(at: 0) == LittleWindowGrowth.startScale)
        #expect(abs(LittleWindowGrowth.firstScale - 0.24) <= 0.02)
        for (i, width) in ([0.24, 0.46, 0.65] as [CGFloat]).enumerated() {
            let t = LittleWindowGrowth.firstFrame + Double(i) / 60
            #expect(abs(LittleWindowGrowth.scale(at: t) - width) <= 0.02, "frame \(i)")
        }
    }

    /// Arc 1.173.1 is at its full size 100–167 ms after its first frame; it never shrinks on the way.
    @Test
    func itIsFullSizeByTheTimeArcsIs() {
        #expect(LittleWindowGrowth.scale(at: LittleWindowGrowth.firstFrame + 0.1) < 1)
        #expect(LittleWindowGrowth.scale(at: LittleWindowGrowth.firstFrame + 0.167) == 1)
        var last: CGFloat = 0
        for i in 0...40 {
            let s = LittleWindowGrowth.scale(at: Double(i) / 120)
            #expect(s >= last)
            last = s
        }
    }

    /// The pointer the window grows out of stays where it is at every scale, and the page is drawn shrunk around it.
    @Test(arguments: [0.17, 0.5, 0.9] as [CGFloat])
    func thePointerStaysPut(scale: CGFloat) {
        let frame = CGRect(x: 56, y: 51, width: 1400, height: 880), h: CGFloat = 982
        let pointer = CGPoint(x: 700, y: 400)
        let onScreen = CGPoint(x: pointer.x, y: h - pointer.y)
        let inWindow = CGPoint(x: pointer.x - frame.minX, y: frame.maxY - pointer.y)
        let t = LittleWindowGrowth.transform(frame: frame, screenHeight: h, anchor: pointer, scale: scale)
        let p = onScreen.applying(t)
        #expect(abs(p.x - inWindow.x) < 0.001 && abs(p.y - inWindow.y) < 0.001)
        // A screen point 100 pt right of the pointer is 100/scale pt into the window.
        #expect(abs(CGPoint(x: onScreen.x + 100, y: onScreen.y).applying(t).x - p.x - 100 / scale) < 0.001)
    }

    /// A pointer outside the window's frame (on another display) grows it out of the frame's nearest point, so no
    /// part of the scaled window is drawn outside the frame.
    @Test
    func aPointerOutsideTheFrameGrowsItFromTheNearestPoint() {
        let frame = CGRect(x: 20, y: 60, width: 1400, height: 840), h: CGFloat = 982
        #expect(LittleWindowGrowth.anchor(pointer: CGPoint(x: 700, y: 400), in: frame) == CGPoint(x: 700, y: 400))
        let anchor = LittleWindowGrowth.anchor(pointer: CGPoint(x: 2400, y: 1200), in: frame)
        #expect(anchor == CGPoint(x: 1420, y: 900))
        // The window's corners as the window server draws them at the first scale: all inside the frame.
        let t = LittleWindowGrowth.transform(frame: frame, screenHeight: h, anchor: anchor, scale: LittleWindowGrowth.firstScale)
        let onScreen = CGRect(x: 0, y: 0, width: frame.width, height: frame.height).applying(t.inverted())
        let frameOnScreen = CGRect(x: frame.minX, y: h - frame.maxY, width: frame.width, height: frame.height)
        #expect(frameOnScreen.insetBy(dx: -0.001, dy: -0.001).contains(onScreen))
    }

    /// At full size the window server gets the window's own place: a window at 300,200 600×400 on a 982 pt screen
    /// reads back as a translation by -300, -382.
    @Test
    func atFullSizeTheWindowIsAtItsOwnPlace() {
        let t = LittleWindowGrowth.transform(frame: CGRect(x: 300, y: 200, width: 600, height: 400), screenHeight: 982,
                                             anchor: CGPoint(x: 10, y: 972), scale: 1)
        #expect(t == CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: -300, ty: -382))
    }
}
