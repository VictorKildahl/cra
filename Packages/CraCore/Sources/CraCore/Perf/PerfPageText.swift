import Foundation

/// What the Performance page says about a report's stalls, events, processes and the Mac, in Cra's language (#2486).
/// The report itself keeps English names ("tracking", "out of memory", "serious"): it is read by whoever gets the
/// exported files.
public enum PerfPageText {
    /// A stall's line in Events.
    public static func title(_ s: PerfStall) -> String {
        let length = PerfInsights.duration(s.ms)
        if s.freeze { return s.kind == .stall ? L10n.tr("Stall \(length)") : L10n.tr("Freeze \(length)") }
        switch s.mode {
        case "tracking": return L10n.tr("Busy tracking loop \(length)")
        case "modal": return L10n.tr("Busy modal loop \(length)")
        case "launch": return L10n.tr("Busy launch loop \(length)")
        default: return L10n.tr("Busy \(s.mode) loop \(length)")
        }
    }

    /// The line under it: the site, and what Cra did just before.
    public static func detail(_ s: PerfStall) -> String {
        let marks = s.marks.joined(separator: " → ")
        return [s.site, marks.isEmpty ? nil : L10n.tr("after \(marks)")].compactMap { $0 }.joined(separator: " · ")
    }

    /// An event's line in Events: a page process that ended or hung, a tab put to sleep for its memory, a failed load.
    public static func title(_ e: PerfEvent) -> String {
        switch e.kind {
        case "renderer":
            switch e.detail {
            case "crashed": return L10n.tr("Page process crashed")
            case "killed": return L10n.tr("Page process killed")
            case "out of memory": return L10n.tr("Page process out of memory")
            case "abnormal termination": return L10n.tr("Page process abnormal termination")
            case "launch failed": return L10n.tr("Page process launch failed")
            case "integrity failure": return L10n.tr("Page process integrity failure")
            case "unresponsive": return L10n.tr("Page process unresponsive")
            case "responsive again": return L10n.tr("Page process responsive again")
            default: return L10n.tr("Page process \(e.detail)")
            }
        case "runaway": return L10n.tr("Tab put to sleep, it used too much memory (\(e.detail))")
        default:
            guard e.detail.hasPrefix("error ") else { return L10n.tr("Load failed (\(e.detail))") }
            return L10n.tr("Load failed (error \(e.detail.dropFirst("error ".count)))")
        }
    }

    /// The longest pass, with the loop it was in: "3.1 s (modal)".
    public static func pass(_ ms: Double, mode: String?) -> String {
        guard let mode else { return PerfInsights.duration(ms) }
        return "\(PerfInsights.duration(ms)) (\(loop(mode)))"
    }

    /// The main thread's loop, by `PerfStallPolicy.shortMode`'s name.
    static func loop(_ mode: String) -> String {
        switch mode {
        case "tracking": return L10n.lookup(L10n.key("Main thread loop: tracking"), english: mode)
        case "modal": return L10n.lookup(L10n.key("Main thread loop: modal"), english: mode)
        case "launch": return L10n.lookup(L10n.key("Main thread loop: launch"), english: mode)
        case "default": return L10n.lookup(L10n.key("Main thread loop: default"), english: mode)
        case "common": return L10n.lookup(L10n.key("Main thread loop: common"), english: mode)
        default: return mode
        }
    }

    public static func name(_ kind: PerfProcessKind) -> String {
        switch kind {
        case .browser: return "Cra"
        case .renderer: return L10n.tr("Pages")
        case .gpu: return L10n.tr("GPU")
        case .utility: return L10n.tr("Network, storage, audio")
        case .other: return L10n.tr("Other")
        }
    }

    public static func name(_ pressure: PerfSystemSample.Pressure) -> String {
        switch pressure {
        case .normal: return L10n.tr("Normal")
        case .warning: return L10n.tr("Warning")
        case .critical: return L10n.tr("Critical")
        case .unknown: return L10n.tr("Unknown")
        }
    }

    /// `PerfSystemSample.thermalState`, ProcessInfo.ThermalState's names.
    public static func temperature(_ state: String) -> String {
        switch state {
        case "nominal": return L10n.tr("Nominal")
        case "fair": return L10n.tr("Fair")
        case "serious": return L10n.tr("Serious")
        case "critical": return L10n.tr("Critical")
        default: return L10n.tr("Unknown")
        }
    }
}
