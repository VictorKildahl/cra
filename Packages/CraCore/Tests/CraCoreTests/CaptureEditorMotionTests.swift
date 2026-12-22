import CoreGraphics
import Testing
@testable import CraCore

/// The capture editor's motion and its text, from giladgd's recording of Arc (#2154).
struct CaptureEditorMotionTests {
    private func same(_ a: CGRect, _ b: CGRect) -> Bool {
        max(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.minY - b.minY), abs(a.maxY - b.maxY)) < 0.001
    }

    /// The card's left edge in the recording's frames, as a share of its way, and the curve at those times.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154")) func theCardMovesAsArcs() {
        let opening: [(Double, Double)] = [(0.010, 0.03), (0.040, 0.24), (0.069, 0.41), (0.099, 0.84), (0.128, 0.88), (0.158, 0.94), (0.187, 0.97), (0.217, 0.99)]
        let closing: [(Double, Double)] = [(0.013, 0.04), (0.042, 0.36), (0.072, 0.61), (0.102, 0.72), (0.131, 0.90), (0.161, 0.97), (0.190, 0.99)]
        for (time, share) in opening + closing {
            #expect(abs(CaptureEditorMotion.progress(at: time) - share) < 0.15, "at \(time) s: \(CaptureEditorMotion.progress(at: time)), Arc \(share)")
        }
        #expect(CaptureEditorMotion.progress(at: 0) == 0)
        #expect(abs(CaptureEditorMotion.progress(at: CaptureEditorMotion.duration) - 1) < 0.0025)
    }

    /// It starts exactly over the capture, whatever the card's anchor and on a 2x display, where the card is twice as big.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154")) func theCardStartsOverTheCapture() {
        let card = CGRect(x: 200, y: 100, width: 600, height: 400), capture = CGRect(x: 40, y: 300, width: 300, height: 200)
        for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 1)] {
            let o = CaptureEditorMotion.offset(of: card, over: capture, anchor: anchor)
            let at = CGPoint(x: card.minX + anchor.x * card.width + o.dx, y: card.minY + anchor.y * card.height + o.dy)
            let size = CGSize(width: card.width * o.scaleX, height: card.height * o.scaleY)
            #expect(CGRect(x: at.x - anchor.x * size.width, y: at.y - anchor.y * size.height, width: size.width, height: size.height) == capture)
        }
        let nothing = CaptureEditorMotion.offset(of: .zero, over: capture, anchor: .zero)
        #expect(nothing.scaleX == 1 && nothing.dx == 0)
    }

    /// The recording's three centred lines: 7 pt round each, hugging the shorter ones, with the corners rounded.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154")) func theBandHugsEachLine() {
        let lines = [CGRect(x: 50, y: 0, width: 300, height: 28), CGRect(x: 64, y: 28, width: 272, height: 28), CGRect(x: 117, y: 56, width: 166, height: 28)]
        let band = Easel.CaptureText.band(lines)
        #expect(same(band.boundingBoxOfPath, CGRect(x: 43, y: 0, width: 314, height: 84)))
        for y in [14.0, 42, 70] {
            let line = lines[Int(y / 28)]
            #expect(band.contains(CGPoint(x: line.minX - 6.5, y: y)) && band.contains(CGPoint(x: line.maxX + 6.5, y: y)), "7 pt beside the line at \(y)")
            #expect(!band.contains(CGPoint(x: line.minX - 7.5, y: y)) && !band.contains(CGPoint(x: line.maxX + 7.5, y: y)), "and no more at \(y)")
        }
        #expect(!band.contains(CGPoint(x: 44, y: 1)), "the outer corners are round")
        #expect(band.contains(CGPoint(x: 108.5, y: 57)), "and so are the inner ones, filled")
        #expect(band.contains(CGPoint(x: 200, y: 28)) && band.contains(CGPoint(x: 200, y: 56)), "no seam between the lines")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154")) func anEmptyLineHasNoBand() {
        let band = Easel.CaptureText.band([CGRect(x: 10, y: 0, width: 100, height: 28), CGRect(x: 60, y: 28, width: 0, height: 28),
                                           CGRect(x: 10, y: 56, width: 100, height: 28)])
        #expect(band.contains(CGPoint(x: 50, y: 14)) && !band.contains(CGPoint(x: 50, y: 42)) && band.contains(CGPoint(x: 50, y: 70)))
        #expect(Easel.CaptureText.band([]).isEmpty)
        // Two lines as good as equal make one plain rectangle.
        let even = Easel.CaptureText.band([CGRect(x: 10, y: 0, width: 100, height: 28), CGRect(x: 10.4, y: 28, width: 99.4, height: 28)])
        #expect(same(even.boundingBoxOfPath, CGRect(x: 3, y: 0, width: 114, height: 56)), "\(even.boundingBoxOfPath)")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154")) func aNewBoxIsAsWideAsItsPlaceholder() {
        let item = Easel.CaptureText.newText(at: .init(100, 200), placeholder: 268.4, lineHeight: 29)
        #expect(item.frame == Easel.Rect(x: 100, y: 185.5, width: 283, height: 29))
        #expect(item.fixedWidth == true && item.kind == .text("", size: 24))
        #expect(Easel.textBoxWidth(item, longestLine: 900) == 283, "it wraps there instead of growing")
    }
}
