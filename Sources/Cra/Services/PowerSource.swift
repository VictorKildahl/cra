import AppKit
import CraCore
import IOKit.ps
import Observation

/// Whether the Mac runs on its battery, and how full it is, for Power saving mode's "On battery" (#1068) and "At 20%
/// battery" (#1483). macOS tells when the power source or its charge changes; a window reading `onBattery` and
/// `lowBattery` in its observation follows the plug and the charge at once.
@Observable
final class PowerSource: @unchecked Sendable {
    static let shared = PowerSource()
    /// Written on the main thread only.
    private(set) var onBattery = false
    /// The internal battery's charge in percent; nil on a Mac without one.
    @ObservationIgnored private(set) var batteryLevel: Int?
    /// Whether the battery is at Arc's Battery Saver level or below (PowerSaving.lowBatteryLevel). Observed instead of
    /// `batteryLevel`, so a window refreshes when the charge crosses it, not at every percent.
    private(set) var lowBattery = false
    /// cra://debug?onBattery=0|1 and batteryLevel=<percent> stand in for the plug and the charge in scenarios; nil
    /// follows the Mac.
    @ObservationIgnored private var forced: Bool?
    @ObservationIgnored private var forcedLevel: Int??
    @ObservationIgnored private var source: CFRunLoopSource?

    @MainActor func start() {
        guard source == nil else { return }
        update()
        let callback: IOPowerSourceCallbackType = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { PowerSource.shared.update() } }
        }
        guard let s = IOPSNotificationCreateRunLoopSource(callback, nil)?.takeRetainedValue() else { return }
        source = s
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode)
    }

    @MainActor func force(_ battery: Bool?) {
        forced = battery
        update()
    }

    /// cra://debug?batteryLevel=<percent>|mac: `level` stands in for the charge; nil follows the Mac again.
    @MainActor func force(level: Int?) {
        forcedLevel = level.map { .some($0) }
        update()
    }

    @MainActor private func update() {
        let now = forced ?? Self.readsBattery()
        if now != onBattery { onBattery = now }
        let level = forcedLevel ?? Self.readsLevel()
        batteryLevel = level
        let low = level.map { $0 <= PowerSaving.lowBatteryLevel } ?? false
        if low != lowBattery { lowBattery = low }
    }

    private static func readsBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }

    /// The internal battery's charge as macOS shows it, in percent.
    private static func readsLevel() -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return Int((Double(current) * 100 / Double(max)).rounded())
        }
        return nil
    }
}
