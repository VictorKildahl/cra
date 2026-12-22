import CraCore
import Testing

struct PerfPauseTests {
    @Test func theRecorderRestsWhereNobodySeesCra() {
        #expect(!PerfPause.pauses(active: true, onScreen: true, displaysAsleep: false))
        #expect(!PerfPause.pauses(active: true, onScreen: false, displaysAsleep: false), "in front with its windows minimized")
        #expect(!PerfPause.pauses(active: false, onScreen: true, displaysAsleep: false), "beside another app")
        #expect(PerfPause.pauses(active: false, onScreen: false, displaysAsleep: false))
        #expect(PerfPause.pauses(active: true, onScreen: true, displaysAsleep: true), "in front, the display off")
        #expect(PerfPause.pauses(active: true, onScreen: false, displaysAsleep: true))
    }
}
