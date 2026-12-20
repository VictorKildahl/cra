import CraCore
import Foundation
import Testing

/// The sidebar's ⌘S motion: a slide, not a jump.
struct SidebarMotionTests {
    /// The largest share of the travel any one display frame moves, the first drawn one interval in (SettleClock).
    static func biggestStep(_ curve: (Double, Double, Double, Double), duration: TimeInterval, hz: Double) -> Double {
        var last = 0.0, biggest = 0.0
        for k in 1...Int((duration * hz).rounded(.up)) {
            let p = SidebarMotion.progress(at: Double(k) / hz, curve: curve, duration: duration)
            biggest = max(biggest, p - last)
            last = p
        }
        return biggest
    }

    /// Arc's 85 ms put 42 % of the travel in the first 60 Hz frame and 22 % in each 120 Hz one, so a late frame
    /// read as a dropped one.
    @Test func noFrameJumps() {
        #expect(Self.biggestStep(SidebarMotion.curve, duration: SidebarMotion.duration, hz: 60) < 0.27)
        #expect(Self.biggestStep(SidebarMotion.curve, duration: SidebarMotion.duration, hz: 120) < 0.14)
        #expect(Self.biggestStep((0.3, 0.7, 0.5, 1), duration: 0.085, hz: 60) > 0.4)
        #expect(Self.biggestStep((0.3, 0.7, 0.5, 1), duration: 0.085, hz: 120) > 0.2)
    }

    @Test func endsAtItsDuration() {
        #expect(SidebarMotion.progress(at: 0) < 1e-9)
        #expect(SidebarMotion.progress(at: SidebarMotion.duration / 2) > 0.85)
        #expect(SidebarMotion.progress(at: SidebarMotion.duration) > 1 - 1e-9)
    }

    /// A 45–100 ms stall before the display link's first tick used to skip most or all of the
    /// ⌘S slide, jumping Frame 1 straight to 89–100 %. Anchoring to the first drawn frame keeps
    /// Frame 1 at one display interval (~8 % at 120 Hz, ~16 % at 60 Hz) and plays the full curve.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1957"))
    func aDelayedFirstFrameDoesNotSnapTheSlide() {
        // 120 Hz display: 45 ms delay before Frame 1 (measured in #1957).
        let interval120 = 1.0 / 120.0
        var slide120 = SidebarMotion.Slide(started: 10.0)
        let first120 = slide120.progress(atFrame: 10.045, interval: interval120)
        #expect(first120 != nil)
        #expect(first120! > 0.06 && first120! < 0.1)

        var frames120 = [first120!]
        var frame = 10.045
        while let p = slide120.progress(atFrame: frame + interval120, interval: interval120) {
            frame += interval120
            frames120.append(p)
        }
        #expect(frames120.count == 31)
        #expect(frames120.last! > 0.99)

        // Even a stall longer than the slide still plays the whole slide once drawing begins.
        var stalled = SidebarMotion.Slide(started: 10.0)
        let firstAfterLongStall = stalled.progress(atFrame: 10.300, interval: interval120)
        #expect(firstAfterLongStall != nil && firstAfterLongStall! < 0.1)

        // 60 Hz display: Frame 1 lands one interval in, about 16 %.
        let interval60 = 1.0 / 60.0
        var slide60 = SidebarMotion.Slide(started: 20.0)
        let first60 = slide60.progress(atFrame: 20.050, interval: interval60)
        #expect(first60 != nil && first60! > 0.14 && first60! < 0.18)

        // Zero duration ends immediately.
        var instant = SidebarMotion.Slide(started: 30.0, duration: 0)
        #expect(instant.progress(atFrame: 30.008, interval: interval120) == nil)
    }
}
