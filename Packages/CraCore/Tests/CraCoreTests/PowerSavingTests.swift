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

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1483"))
    func atTwentyPercentActsOnlyOnALowBattery() {
        // Arc's Battery Saver (Chromium's Energy Saver): "Turn on only when your battery is at 20% or lower". Plugged in,
        // or with no battery level to read, it doesn't.
        let low = PowerSaving.lowBattery
        #expect(low.isActive(onBattery: true, batteryLevel: 20))
        #expect(low.isActive(onBattery: true, batteryLevel: 5))
        #expect(!low.isActive(onBattery: true, batteryLevel: 21))
        #expect(!low.isActive(onBattery: false, batteryLevel: 10))
        #expect(!low.isActive(onBattery: true, batteryLevel: nil))
        // The other choices don't look at the level.
        #expect(PowerSaving.onBattery.isActive(onBattery: true, batteryLevel: 90))
        #expect(PowerSaving.always.isActive(onBattery: false, batteryLevel: nil))
        #expect(!PowerSaving.off.isActive(onBattery: true, batteryLevel: 3))
        #expect(PowerSaving.allCases.map(\.title) == ["Off", "At 20% battery", "On battery", "Always"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1483"))
    func atTwentyPercentIsKeptSoAnOlderCraReadsOnBattery() throws {
        // A third switch on top of the two: an older Cra, or another Mac syncing the file, reads At 20% battery as On
        // battery, the nearest choice it knows, never as Always.
        var s = AppSettings()
        s.powerSaving = .lowBattery
        #expect(s.powerSavingMode && s.powerSavingOnBatteryOnly && s.powerSavingLowBatteryOnly)
        s.powerSaving = .onBattery
        #expect(!s.powerSavingLowBatteryOnly)
        s.powerSaving = .lowBattery
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.powerSaving == .lowBattery)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"powerSavingMode": true, "powerSavingOnBatteryOnly": true}"#.utf8))
        #expect(older.powerSaving == .onBattery)
        #expect(UsageStats.reportedSettings.contains("powerSavingLowBatteryOnly"))
    }
}
