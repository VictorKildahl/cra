import CraCore
import Foundation
import Testing

struct SlideFramePacingTests {
    @Test func evenFramesAreNotLate() {
        var p = SlideFramePacing()
        for k in 0..<10 { p.record(frame: 1 + Double(k) / 120, interval: 1.0 / 120, step: 0.002) }
        #expect(p.frames == 10)
        #expect(p.late == 0)
        #expect(abs(p.worstGap - 1.0 / 120) < 1e-9)
        #expect(p.worstStep == 0.002)
    }

    /// A frame whose work overran the interval: the next one came two intervals later, and counts as late.
    @Test func aSkippedFrameIsLate() {
        var p = SlideFramePacing()
        let i = 1.0 / 60
        p.record(frame: 1, interval: i, step: 0.003)
        p.record(frame: 1 + i, interval: i, step: 0.025)
        p.record(frame: 1 + 3 * i, interval: i, step: 0.003)
        p.record(frame: 1 + 4 * i, interval: i, step: 0.003)
        #expect(p.late == 1)
        #expect(abs(p.worstGap - 2 * i) < 1e-9)
        #expect(p.worstStep == 0.025)
    }
}
