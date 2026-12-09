import CoreGraphics
import CraCore
import Testing

struct FindBarButtonsTests {
    /// Victor 9 Dec: the find bar's ✕ was hard to hit, its click only on the 11 pt glyph. Arc's takes clicks and hover
    /// in a 26 pt square, 3 pt in from the bar's edge (a click 10 pt from the glyph's centre closed Arc's bar, 13 pt didn't).
    @Test func theCloseButtonIsArcsTwentySixPointSquare() {
        let bar = CGSize(width: 300, height: 38)
        let close = FindBarButtons.frames(in: bar, count: 3)[0]
        #expect(close == CGRect(x: 271, y: 6, width: 26, height: 26))
        // Arc's ✕ is centred 16 pt from its bar's trailing edge.
        #expect(bar.width - close.midX == 16)
        for d: CGFloat in [0, 5, 10, 12] {
            #expect(close.contains(CGPoint(x: close.midX + d, y: close.midY)), "a click \(d) pt right of the centre")
            #expect(close.contains(CGPoint(x: close.midX, y: close.midY - d)), "a click \(d) pt below the centre")
        }
        #expect(!close.contains(CGPoint(x: close.midX + 13.5, y: close.midY)))
    }

    /// ▼ and ▲ get squares of their own beside the ✕'s, so no click meant for one lands on another.
    @Test func theSquaresSitSideBySideWithoutOverlap() {
        let frames = FindBarButtons.frames(in: CGSize(width: 300, height: 38), count: 3)
        #expect(frames.map(\.minX) == [271, 245, 219])
        for (a, b) in zip(frames, frames.dropFirst()) {
            #expect(a.minX == b.maxX && !a.intersects(b.insetBy(dx: 0.01, dy: 0.01)))
        }
        #expect(frames.allSatisfy { $0.midY == 19 })
        #expect(FindBarButtons.leadingEdge(in: CGSize(width: 300, height: 38), count: 3) == 219)
        #expect(FindBarButtons.frames(in: CGSize(width: 300, height: 38), count: 0).isEmpty)
    }

    /// Arc's dark bar: white at 10 % (24,38,65 → 48,60,83 measured); a light bar gets black, lighter.
    @Test func theHoverSquareIsAFaintFill() {
        #expect(FindBarButtons.hoverFill(dark: true) == (1, 0.10))
        let light = FindBarButtons.hoverFill(dark: false)
        #expect(light.white == 0 && light.alpha > 0 && light.alpha < 0.1)
        // 24 + 0.1 × (255 − 24) ≈ 47: Arc's measured 48.
        #expect(abs(24 + FindBarButtons.hoverFill(dark: true).alpha * (255 - 24) - 48) < 1.5)
        #expect(FindBarButtons.cornerRadius == 6)
    }
}
