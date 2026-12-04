/// Whether a browser window casts the system shadow. Arc's windows do, and so do Cra's, unless Settings ▸ Advanced ▸
/// Power saving mode is on: then a see-through (vibrant) window drops it. With the shadow, macOS kept redrawing an idle
/// see-through window every frame on two reporters' Macs (WindowServer at 5-10 W against about 1 W without it, while
/// every Cra process was idle; #1068). An opaque window keeps its shadow either way.
public enum WindowShadow {
    public static func casts(seeThrough: Bool, powerSaving: Bool) -> Bool { !(seeThrough && powerSaving) }
}

/// Settings ▸ Advanced ▸ Power saving mode (#1068, not in Arc): Off, On battery or Always. Kept in settings.json as
/// 0.1.62's switch (`powerSavingMode`) plus `powerSavingOnBatteryOnly`, so a Cra that knows only the switch reads
/// On battery as Always, never as Off.
public enum PowerSaving: String, CaseIterable, Sendable {
    case off, onBattery, always

    public var title: String {
        switch self {
        case .off: "Off"
        case .onBattery: "On battery"
        case .always: "Always"
        }
    }

    /// Whether it saves power now: On battery only while the Mac runs on its battery.
    public func isActive(onBattery: Bool) -> Bool {
        switch self {
        case .off: false
        case .onBattery: onBattery
        case .always: true
        }
    }
}

public extension AppSettings {
    var powerSaving: PowerSaving {
        get { !powerSavingMode ? .off : powerSavingOnBatteryOnly ? .onBattery : .always }
        set {
            powerSavingMode = newValue != .off
            powerSavingOnBatteryOnly = newValue == .onBattery
        }
    }
}
