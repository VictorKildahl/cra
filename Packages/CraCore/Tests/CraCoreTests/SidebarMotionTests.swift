import CraCore
import Foundation
import Testing

/// The sidebar's ⌘S motion against Arc 1.172.1's frames (8 Nov 2026).
struct SidebarMotionTests {
    /// Arc's hide and show, the share of the travel after each 60 fps frame.
    static let arc: [[Double]] = [[0.43, 0.72, 0.89, 0.975, 1], [0.42, 0.71, 0.89, 0.97, 1], [0.35, 0.67, 0.86, 0.96, 1], [0.34, 0.66, 0.92, 0.99, 1]]

    /// Each run, at the best of ten sub-frame phases (when the animation began within its first frame).
    static func error(_ curve: (Double, Double, Double, Double)) -> Double {
        arc.map { run in
            (1...10).map { Double($0) / 600 }.map { phase in
                run.enumerated().map { k, v in
                    let p = SidebarMotion.progress(at: phase + Double(k) / 60, curve: curve)
                    return (p - v) * (p - v)
                }.reduce(0, +)
            }.min()!
        }.reduce(0, +)
    }

    @Test func followsArcsFrames() {
        #expect(Self.error(SidebarMotion.curve) < 0.006)
        // The Arc 1.170 fit runs well ahead of Arc 1.172.1 in the first frames.
        #expect(Self.error((0.15, 0.7, 0.3, 1)) > 0.02)
    }

    @Test func endsInFiveFrames() {
        #expect(SidebarMotion.progress(at: 0) < 1e-9)
        #expect(SidebarMotion.progress(at: 5.0 / 60) > 0.97)
        #expect(SidebarMotion.progress(at: 1) > 1 - 1e-9)
    }

    /// A 45–100 ms stall before the display link's first tick used to skip most or all of the 85 ms
    /// ⌘S slide, jumping Frame 1 straight to 89–100 %. Anchoring to the first drawn frame keeps
    /// Frame 1 at one display interval (~22 % at 120 Hz, ~42 % at 60 Hz) and plays the full curve.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1957"))
    func aDelayedFirstFrameDoesNotSnapTheSlide() {
        // 120 Hz display: 45 ms delay before Frame 1 (measured in #1957).
        let interval120 = 1.0 / 120.0
        var slide120 = SidebarMotion.Slide(started: 10.0)
        let first120 = slide120.progress(atFrame: 10.045, interval: interval120)
        #expect(first120 != nil)
        #expect(first120! > 0.18 && first120! < 0.25)

        var frames120 = [first120!]
        var frame = 10.045
        while let p = slide120.progress(atFrame: frame + interval120, interval: interval120) {
            frame += interval120
            frames120.append(p)
        }
        #expect(frames120.count == 10)
        #expect(frames120.last! > 0.99)

        // Even a stall longer than the 85 ms slide duration still plays the whole slide once drawing begins.
        var stalled = SidebarMotion.Slide(started: 10.0)
        let firstAfterLongStall = stalled.progress(atFrame: 10.120, interval: interval120)
        #expect(firstAfterLongStall != nil && firstAfterLongStall! < 0.25)

        // 60 Hz display: Frame 1 lands on Arc's ~42 % and finishes after 5 frames.
        let interval60 = 1.0 / 60.0
        var slide60 = SidebarMotion.Slide(started: 20.0)
        let first60 = slide60.progress(atFrame: 20.050, interval: interval60)
        #expect(first60 != nil && first60! > 0.40 && first60! < 0.45)

        // Zero duration ends immediately.
        var instant = SidebarMotion.Slide(started: 30.0, duration: 0)
        #expect(instant.progress(atFrame: 30.008, interval: interval120) == nil)
    }
}
