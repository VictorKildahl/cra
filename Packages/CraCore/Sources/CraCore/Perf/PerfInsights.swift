import Foundation

/// A plain-language reading of a report for the Performance pane's Overview.
public struct PerfInsight: Codable, Equatable, Sendable, Identifiable {
    public enum Severity: String, Codable, Sendable { case info, warning }

    public var id: String
    public var severity: Severity
    public var title: String
    public var detail: String

    public init(id: String, severity: Severity, title: String, detail: String) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
    }
}

/// The rules behind the insights. Each one reads the report alone, so the pane, perf.json and
/// a test all agree. perf.json and Copy Summary hold them in English (`evaluate`), for whoever gets
/// the export; the pane shows them in Cra's language (`shown`, #2486).
public enum PerfInsights {
    public static let lowDiskBytes: Int64 = 5 << 30
    /// A 16 GB Mac is short of memory well before 8 GB (#136): nine live pages, four of them
    /// YouTube, came to 4.2 GB there.
    public static let largeFootprintBytes: Int64 = 4 << 30
    /// Short stalls per hour of the session that are worth a line.
    public static let frequentStallsPerHour = 30.0
    /// What recording may cost, in percent of one core (docs/performance.md).
    public static let selfCostBudgetPct = 0.1
    /// Cra's average CPU, percent of one core, while nobody used the Mac, over at least
    /// `idleMinSamples` 5-second samples, that is worth a line.
    public static let idleCpuPct = 10.0
    public static let idleMinSamples = 12

    /// The insights as the report keeps them, in English whatever language Cra is in.
    public static func evaluate(_ r: PerfReport) -> [PerfInsight] {
        L10n.using(.english) { shown(r) }
    }

    /// The same insights in Cra's language, for the page.
    public static func shown(_ r: PerfReport) -> [PerfInsight] {
        var out: [PerfInsight] = []
        if let p = r.session.previous, p.abnormal {
            out.append(PerfInsight(id: "previous-abnormal", severity: .warning, title: L10n.tr("The last session ended without quitting"),
                                   detail: L10n.tr("Cra \(p.craVersion) crashed, was forced to quit or the Mac lost power. Its last minute is in the export.")))
        }
        let m = r.mainThread
        if m.longFreezes > 0 {
            let longest = duration(m.longestFreezeMs)
            out.append(PerfInsight(id: "freezes", severity: .warning,
                                   title: L10n.plural("Cra froze %lld times for a second or more",
                                                      one: "Cra froze %lld time for a second or more", m.longFreezes),
                                   detail: m.hangs > 0 ? L10n.tr("The longest lasted \(longest); \(m.hangs) went past 2 s.")
                                       : L10n.tr("The longest lasted \(longest).")))
        }
        let hours = max(r.session.awakeSeconds / 3600, 1.0 / 12)
        if m.freezes >= 5, Double(m.freezes) / hours >= frequentStallsPerHour {
            out.append(PerfInsight(id: "stalls", severity: .info, title: L10n.tr("Frequent short stalls"),
                                   detail: L10n.plural("%lld pauses of a quarter second or more since launch.",
                                                       one: "%lld pause of a quarter second or more since launch.", m.freezes)))
        }
        if m.outsideFreezes > 0 {
            let longest = PerfPageText.pass(m.longestPassMs, mode: m.longestPassMode)
            out.append(PerfInsight(id: "outside-freezes", severity: .info,
                                   title: L10n.plural("%lld long passes in menus, drags, alerts or start-up",
                                                      one: "%lld long pass in menus, drags, alerts or start-up", m.outsideFreezes),
                                   detail: m.longestPassMs > m.longestFreezeMs
                                       ? L10n.tr("Not counted as freezes: Cra was in a loop of its own on purpose. The longest lasted \(longest).")
                                       : L10n.tr("Not counted as freezes: Cra was in a loop of its own on purpose.")))
        }
        if r.selfCost.cpuPct > selfCostBudgetPct {
            out.append(PerfInsight(id: "profiler-overhead", severity: .info,
                                   title: L10n.tr("Recording costs \(String(format: "%.3f", r.selfCost.cpuPct)) % of a core"),
                                   detail: L10n.tr("Over its \(selfCostBudgetPct) % budget. The numbers still hold; selfCost in perf.json says which part costs it.")))
        }
        if r.idle.samples >= idleMinSamples, r.idle.cpuPct >= idleCpuPct {
            out.append(PerfInsight(id: "idle-cpu", severity: .info,
                                   title: L10n.tr("Cra kept working while the Mac was idle"),
                                   detail: L10n.tr("\(Int(r.idle.cpuPct.rounded())) % of a core on average over \(r.idle.samples * 5 / 60) min without keyboard or mouse input. A playing video counts too.")))
        }
        let crashes = r.counters[PerfCounter.rendererTerminated.rawValue]?.values.reduce(0, +) ?? 0
        if crashes > 0 {
            out.append(PerfInsight(id: "renderer-crashes", severity: .warning,
                                   title: L10n.plural("%lld pages stopped (“Aw, Snap!”)", one: "%lld page stopped (“Aw, Snap!”)", crashes),
                                   detail: L10n.tr("A page's process crashed, ran out of memory or was ended.")))
        }
        let runaway = r.events.filter { $0.kind == "runaway" }
        if !runaway.isEmpty {
            var sites: [String] = []
            for e in runaway { if let s = e.site, !sites.contains(s) { sites.append(s) } }
            let names = sites.joined(separator: ", "), limit = PerfRunawaySleep.bytes >> 30
            let sizes = runaway.map { displayMemorySize($0.detail) }.joined(separator: ", ")
            out.append(PerfInsight(id: "runaway-slept", severity: .warning,
                                   title: L10n.plural("Cra put %lld tabs to sleep that used too much memory",
                                                      one: "Cra put %lld tab to sleep that used too much memory", runaway.count),
                                   detail: sites.isEmpty
                                       ? L10n.tr("A page grew past \(limit) GB while out of sight (\(sizes)). It loads again when you open it. Exporting diagnostics and sending them helps find out why.")
                                       : L10n.tr("\(names) grew past \(limit) GB while out of sight (\(sizes)). It loads again when you open it. Exporting diagnostics and sending them helps find out why.")))
        }
        let unresponsive = r.counters[PerfCounter.rendererUnresponsive.rawValue]?.values.reduce(0, +) ?? 0
        if unresponsive > 0 {
            out.append(PerfInsight(id: "unresponsive", severity: .warning,
                                   title: L10n.plural("%lld pages stopped responding", one: "%lld page stopped responding", unresponsive),
                                   detail: L10n.tr("Chromium asked whether to wait or close the page.")))
        }
        if let s = r.system {
            if s.memoryPressure == .warning || s.memoryPressure == .critical {
                out.append(PerfInsight(id: "memory-pressure", severity: .warning, title: L10n.tr("The Mac is short of memory"),
                                       detail: s.memoryPressure == .critical
                                           ? L10n.tr("macOS reports critical memory pressure; pages may reload and everything slows down.")
                                           : L10n.tr("macOS reports warning memory pressure; pages may reload and everything slows down.")))
            }
            if s.thermalState == "serious" || s.thermalState == "critical" {
                out.append(PerfInsight(id: "thermal", severity: .info, title: L10n.tr("The Mac is running hot"),
                                       detail: L10n.tr("macOS slows the processor down until it cools.")))
            }
            if s.lowPowerMode {
                out.append(PerfInsight(id: "low-power", severity: .info, title: L10n.tr("Low Power Mode is on"),
                                       detail: L10n.tr("Video and scrolling may be less smooth.")))
            }
        }
        if let free = r.storage.freeDiskBytes ?? r.system?.freeDiskBytes, free < lowDiskBytes {
            out.append(PerfInsight(id: "low-disk", severity: .warning, title: L10n.tr("The disk is almost full"),
                                   detail: L10n.tr("\(displayBytes(free)) free. Chromium's caches and swap need room.")))
        }
        let footprint = r.processes.reduce(Int64(0)) { $0 + $1.footprintBytes }
        if footprint >= largeFootprintBytes {
            let slept = r.tabs.latest?.slept ?? 0
            out.append(PerfInsight(id: "footprint", severity: .info, title: L10n.tr("Cra uses \(displayBytes(footprint)) of memory"),
                                   detail: slept > 0 ? L10n.plural("Tab sleeping has %lld tabs asleep.", one: "Tab sleeping has %lld tab asleep.", slept)
                                       : L10n.tr("Pages you haven't looked at in a while (4 hours unless you change it) close, and reload when you open them. Settings ▸ System ▸ Environment can free them sooner, or when the Mac is short of memory.")))
        }
        return out
    }

    public static func duration(_ ms: Double) -> String {
        ms >= 1000 ? String(format: "%.1f s", ms / 1000) : "\(Int(ms.rounded())) ms"
    }

    public static func displayBytes(_ n: Int64) -> String {
        displayMemorySize(bytes(n))
    }

    /// Recorded performance events store an English size, including in older sessions.
    static func displayMemorySize(_ recorded: String) -> String {
        let parts = recorded.split(separator: " ")
        guard parts.count == 2, Double(parts[0]) != nil else { return recorded }
        let separator = L10n.locale.decimalSeparator ?? "."
        let amount = parts[0].replacingOccurrences(of: ".", with: separator)
        switch parts[1] {
        case "MB": return L10n.tr("\(amount) MB")
        case "GB": return L10n.tr("\(amount) GB")
        default: return recorded
        }
    }

    public static func bytes(_ n: Int64) -> String {
        let gb = Double(n) / Double(1 << 30)
        return gb >= 1 ? String(format: "%.1f GB", gb) : "\(n >> 20) MB"
    }
}
