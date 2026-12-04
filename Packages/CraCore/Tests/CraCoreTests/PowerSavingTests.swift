import CraCore
import Foundation
import Testing

/// Power saving mode is Off, On battery or Always: On battery drops a see-through window's shadow only while the Mac
/// runs on its battery (#1068).
struct PowerSavingTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func onBatteryActsOnlyOnBattery() {
        #expect(PowerSaving.onBattery.isActive(onBattery: true))
        #expect(!PowerSaving.onBattery.isActive(onBattery: false))
        #expect(PowerSaving.always.isActive(onBattery: true))
        #expect(PowerSaving.always.isActive(onBattery: false))
        #expect(!PowerSaving.off.isActive(onBattery: true))
        #expect(!PowerSaving.off.isActive(onBattery: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func theChoiceIsKeptInTwoSwitches() throws {
        // 0.1.62's switch (powerSavingMode) stays "on" for both choices that use it, so an older Cra reading the file,
        // or another Mac syncing it, takes On battery as Always rather than as Off.
        var s = AppSettings()
        #expect(s.powerSaving == .off)
        s.powerSaving = .onBattery
        #expect(s.powerSavingMode && s.powerSavingOnBatteryOnly)
        s.powerSaving = .always
        #expect(s.powerSavingMode && !s.powerSavingOnBatteryOnly)
        s.powerSaving = .off
        #expect(!s.powerSavingMode && !s.powerSavingOnBatteryOnly)

        // 0.1.62's settings.json: the switch alone is Always.
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"powerSavingMode": true}"#.utf8))
        #expect(old.powerSaving == .always)
        s.powerSaving = .onBattery
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.powerSaving == .onBattery)
        #expect(UsageStats.reportedSettings.contains("powerSavingOnBatteryOnly"))
    }
}
