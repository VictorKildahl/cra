import AppKit
import IOKit.ps
import Observation

/// Whether the Mac runs on its battery, for Power saving mode's "On battery" (#1068). macOS tells when the power source
/// changes; a window reading `onBattery` in its observation follows the plug at once.
@Observable
final class PowerSource: @unchecked Sendable {
    static let shared = PowerSource()
    /// Written on the main thread only.
    private(set) var onBattery = false
    /// cra://debug?onBattery=0|1 stands in for the plug in scenarios; nil follows the Mac.
    @ObservationIgnored private var forced: Bool?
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

    @MainActor private func update() {
        let now = forced ?? Self.readsBattery()
        if now != onBattery { onBattery = now }
    }

    private static func readsBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }
}
