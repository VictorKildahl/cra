import Foundation

/// Settings ▸ Memory ▸ "Free memory when the Mac runs short": how short.
public enum TabSleepMemoryLevel: String, CaseIterable, Identifiable, Sendable {
    case critical, warning
    public var id: String { rawValue }
    public var label: String { self == .critical ? L10n.tr("Critically low") : L10n.tr("Running low") }
}

/// That row's switch and picker over the two saved switches: an older Cra reads only `tabSleepOnMemoryPressure`, which
/// keeps its meaning.
extension AppSettings {
    /// Whether tabs sleep for memory at all. Turned on it starts at critical.
    public var tabSleepForMemory: Bool {
        get { tabSleepAtCriticalMemory || tabSleepOnMemoryPressure }
        set {
            guard newValue != tabSleepForMemory else { return }
            tabSleepAtCriticalMemory = newValue
            tabSleepOnMemoryPressure = false
        }
    }

    public var tabSleepMemoryLevel: TabSleepMemoryLevel {
        get { tabSleepOnMemoryPressure ? .warning : .critical }
        set {
            tabSleepOnMemoryPressure = newValue == .warning
            tabSleepAtCriticalMemory = true
        }
    }

    /// Whether tabs sleep while macOS reports `pressure`.
    public func tabsSleep(under pressure: PerfSystemSample.Pressure) -> Bool {
        tabSleepOnMemoryPressure || (tabSleepAtCriticalMemory && pressure == .critical)
    }
}
