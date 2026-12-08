import CoreGraphics
import CraCore
import Testing

/// The page's view keeps its frame when the chrome's new one differs only in its last bits (`MobilePageFrame`).
struct MobilePageFrameTests {
    /// The frame measured in a stalled TabOrderTests run: the view held 32.202173681612749 and the chrome asked for
    /// 32.202173681612734, so the view was set again, inside a chrome move, for nothing.
    @Test func lastBitsAreTheSameFrame() {
        let held = CGRect(x: 0, y: 32.202173681612749, width: 402, height: 736)
        let asked = CGRect(x: 0, y: 32.202173681612734, width: 402, height: 736)
        #expect(held != asked)
        #expect(!MobilePageFrame.moves(from: held, to: asked))
        #expect(!MobilePageFrame.moves(from: held, to: held))
    }

    /// A real move or resize still goes through, however small on screen: a third of a pixel at 3x.
    @Test func anyVisibleChangeMoves() {
        let frame = CGRect(x: 0, y: 62, width: 402, height: 736)
        #expect(MobilePageFrame.moves(from: frame, to: CGRect(x: 0, y: 0, width: 402, height: 736)))
        #expect(MobilePageFrame.moves(from: frame, to: frame.offsetBy(dx: 0, dy: 0.1)))
        #expect(MobilePageFrame.moves(from: frame, to: frame.offsetBy(dx: 0.1, dy: 0)))
        #expect(MobilePageFrame.moves(from: frame, to: CGRect(x: 0, y: 62, width: 402, height: 812)))
        #expect(MobilePageFrame.moves(from: frame, to: CGRect(x: 0, y: 62, width: 402.1, height: 736)))
    }
}
