import CraCore
import Testing

struct SidebarHoverTimingTests {
    /// Milliseconds into the Space dock's fade at which it reaches `progress`.
    func ms(_ progress: Double) -> Double {
        SidebarHoverTiming.time(reaching: progress, curve: SidebarHoverTiming.spaceDockCurve) * SidebarHoverTiming.spaceDock * 1000
    }

    @Test func theSpaceDockFadesAtArcsPace() {
        // Arc 1.177, measured by Risengan on PR #1694: 10 to 90 % in about 140 ms, settled 200 to 235 ms after the
        // pointer moved (a frame or two of that is the pointer event reaching the app).
        let middle = ms(0.9) - ms(0.1)
        #expect(abs(middle - 140) <= 15, "10 to 90 % takes \(middle) ms")
        let settled = ms(0.99)
        #expect(settled >= 190 && settled <= 235, "99 % after \(settled) ms")
    }

    @Test func theCurveIsCoreAnimationsDefault() {
        // The fade starts at 0 and ends at 1.
        #expect(SidebarHoverTiming.time(reaching: 0, curve: SidebarHoverTiming.spaceDockCurve) == 0)
        #expect(abs(SidebarHoverTiming.time(reaching: 1, curve: SidebarHoverTiming.spaceDockCurve) - 1) < 1e-3)
    }
}
