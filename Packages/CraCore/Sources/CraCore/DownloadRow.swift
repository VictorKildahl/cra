import Foundation

/// A row in the downloads list. Arc 1.171 shows downloads that are still running, failed or were
/// cancelled there, with the finished ones, and has no download toast (its strings: "Failed to
/// Download", a download speed "e.g. 3 MB/s", subtitles for paused and cancelled downloads).
/// Cra's bottom-right download cards were the only other toast design and are gone (#85 follow-up).
public enum DownloadRow {
    public enum State: Equatable {
        case downloading(received: Int64, total: Int64, bytesPerSecond: Double?)
        case paused
        case failed
        case cancelled
        case finished(at: Date)
    }

    /// The line under the file name: progress and speed while it runs, Arc's failure text, or
    /// how long ago it finished ("54 seconds ago").
    public static func subtitle(_ state: State, now: Date) -> String {
        switch state {
        case let .downloading(received, total, speed):
            var s = bytes(received)
            if total > 0 { s += " of " + bytes(total) }
            if let speed, speed > 0 { s += " — " + bytes(Int64(speed)) + "/s" }
            return s
        // Arc 1.172's "Subtitle copy for a paused download".
        case .paused: return "Paused"
        case .failed: return "Failed to Download"
        case .cancelled: return "Cancelled"
        // At least a second: a row read just as it finished said "in 0 seconds".
        case let .finished(at): return age.localizedString(fromTimeInterval: -max(1, now.timeIntervalSince(at)))
        }
    }

    /// Library ▸ Downloads: a finished file's line, as Arc's Library writes it: its kind and the site it came
    /// from ("Movie from pixabay.com", "Disk Image from superlogical.com"), "Download" for a file of no kind
    /// Arc names, and the kind alone when the addresses name no site (Arc 1.174.3, files from *.localhost).
    /// Cra wrote how long ago it finished there, which read "in 0 seconds" as one finished (#898).
    /// `whereFroms`: the file's kMDItemWhereFroms, which Chromium writes and Arc reads: the download's
    /// address, then the page it was on.
    public static func libraryDetail(kind: DownloadMenu.Kind?, whereFroms: [String]) -> String {
        let name = kind?.name ?? "Download"
        guard let site = whereFroms.lazy.compactMap({ URL(string: $0)?.host }).compactMap(site(ofHost:)).first else { return name }
        return name + " from " + site
    }

    /// The site a host belongs to: its last two labels, or three under a country's "co.", "com." and the
    /// like (cdn.pixabay.com → pixabay.com). Nil for an address, localhost and a name with no dot.
    public static func site(ofHost host: String) -> String? {
        let host = host.lowercased()
        let labels = host.split(separator: ".")
        guard labels.count >= 2, let top = labels.last, top != "localhost", !top.allSatisfy(\.isNumber),
              !host.contains(":") else { return nil }
        let second = labels[labels.count - 2]
        let generic: Set<Substring> = ["co", "com", "net", "org", "gov", "edu", "ac", "ne", "or", "go"]
        let keep = top.count == 2 && generic.contains(second) && labels.count >= 3 ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// Bytes per second from two progress reports; nil until there is a span to measure.
    public static func speed(fromBytes a: Int64, at t0: Date, toBytes b: Int64, at t1: Date) -> Double? {
        let dt = t1.timeIntervalSince(t0)
        guard dt >= 0.25, b >= a else { return nil }
        return Double(b - a) / dt
    }

    /// Finder's sizes (1000-based: "980 bytes", "12 KB", "3 MB", "1.5 GB"), always in English like the
    /// rest of Cra; ByteCountFormatter follows the system's locale.
    public static func bytes(_ n: Int64) -> String {
        if n < 1000 { return "\(n) bytes" }
        let units = ["KB", "MB", "GB", "TB"]
        var v = Double(n) / 1000, i = 0
        while v >= 999.95, i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return "\(Int(v.rounded())) KB" }
        let r = (v * 10).rounded() / 10
        return (r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), r)) + " " + units[i]
    }

    private static let age: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.unitsStyle = .full
        return f
    }()
}
