import CraCore
import Testing

struct PerfClockTests {
    /// A clock that steps back gives no time, never a difference that wrapped around (0.1.59's watchdog trap).
    @Test(.bug(id: "crash-watchdog-cpu-clock-back"))
    func aClockThatStepsBackGivesNoTime() {
        #expect(PerfClock.elapsed(from: 5_000, to: 7_500) == 2_500)
        #expect(PerfClock.elapsed(from: 5_000, to: 5_000) == 0)
        #expect(PerfClock.elapsed(from: 5_000, to: 4_000) == 0)
        #expect(PerfClock.elapsed(from: .max, to: 0) == 0)
        _ = PerfClock.elapsed(from: 2_001, to: 2_000) + 2_000  // the addition that trapped
    }
}
