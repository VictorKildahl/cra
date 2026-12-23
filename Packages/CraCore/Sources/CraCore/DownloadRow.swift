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

    /// The line under the file name: how far it has got and how long it has left while it runs
    /// ("4.7/24.0 MB · 12s", Arc 1.174.3), Arc's failure text, or how long ago it finished ("54
    /// seconds ago"). Cra showed the speed instead of the time left (#898).
    /// `host`: where the download came from. A cancelled one names its site after the word, as Arc's
    /// downloads list does ("Cancelled · from httpcan.org", #1747); an address or localhost names none.
    public static func subtitle(_ state: State, now: Date, host: String? = nil) -> String {
        switch state {
        case let .downloading(received, total, speed):
            guard total > 0 else { return bytes(received) }
            var s = progress(received, of: total)
            if let speed, speed > 0, received < total {
                // A stalled download's speed shrinks toward 0 at each report without reaching it: its time left grows
                // without end, and past a year it is no estimate.
                let left = Double(total - received) / speed
                if left < longestTimeLeft { s += " · " + remaining(left) }
            }
            return s
        // Arc 1.172's "Subtitle copy for a paused download".
        case .paused: return L10n.tr("Paused")
        case .failed: return L10n.tr("Failed to Download")
        case .cancelled: return host.flatMap(site(ofHost:)).map { L10n.tr("Cancelled · from \($0)") } ?? L10n.tr("Cancelled")
        // At least a second: a row read just as it finished said "in 0 seconds".
        case let .finished(at): return age(max(1, now.timeIntervalSince(at)))
        }
    }

    /// Arc's progress while a download runs: both sizes in the total's unit, one decimal ("4.7/24.0 MB",
    /// measured on Arc 1.174.3 with a 24 MB file at 2 MB/s; Cra keeps English decimals).
    public static func progress(_ received: Int64, of total: Int64) -> String {
        guard total >= 1000 else { return L10n.tr("\(received)/\(total) bytes") }
        let units = ["KB", "MB", "GB", "TB"]
        var scale = 1000.0, i = 0
        while Double(total) / scale >= 999.95, i < units.count - 1 { scale *= 1000; i += 1 }
        func one(_ n: Int64) -> String { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(n) / scale) }
        return one(min(received, total)) + "/" + one(total) + " " + units[i]
    }

    /// The time left, as Arc writes it after the sizes ("12s", and past a minute "1m 5s"), rounded up so
    /// a running download never says it has no time left. Arc's own past a minute wasn't measured.
    public static func remaining(_ seconds: Double) -> String {
        // Int(_:) traps on an infinite, NaN or too-large time; a stalled download's estimate was all three (0.1.60).
        let s = seconds < longestTimeLeft ? max(1, Int(max(0, seconds).rounded(.up))) : Int(longestTimeLeft)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60)m" : "\(s / 60)m \(s % 60)s" }
        let m = (s % 3600) / 60
        return m == 0 ? "\(s / 3600)h" : "\(s / 3600)h \(m)m"
    }

    /// The longest time left a running download's line shows: a year.
    public static let longestTimeLeft: Double = 365 * 24 * 3600

    /// A download's speed from its last estimate and a new sample, weighted so the time left counts down
    /// steadily instead of jumping with every report (Arc's went 12, 11, 9, 6, 5, 4, 2, 1 s at a steady 2 MB/s;
    /// Cra's line changed with each sample, #898).
    public static func smoothed(_ previous: Double?, _ sample: Double) -> Double {
        guard let previous, previous > 0 else { return sample }
        return previous * 0.7 + sample * 0.3
    }

    /// Library ▸ Downloads: a finished file's line, as Arc's Library writes it: its kind and the site it came
    /// from ("Movie from pixabay.com", "Disk Image from superlogical.com"), "Download" for a file of no kind
    /// Arc names, and the kind alone when the addresses name no site (Arc 1.174.3, files from *.localhost).
    /// Cra wrote how long ago it finished there, which read "in 0 seconds" as one finished (#898).
    /// `whereFroms`: the file's kMDItemWhereFroms, which Chromium writes and Arc reads: the download's
    /// address, then the page it was on.
    public static func libraryDetail(kind: DownloadMenu.Kind?, whereFroms: [String]) -> String {
        let name = kind?.name ?? L10n.tr("Download")
        guard let site = whereFroms.lazy.compactMap({ URL(string: $0)?.host }).compactMap(site(ofHost:)).first else { return name }
        return L10n.tr("\(name) from \(site)")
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

    /// A running download's speed as Arc's Library shows it on hover ("9.7 MB/s", Arc's "Format string for download
    /// speed in seconds (e.g. 3 MB/s)"), nil until it has one. Cra showed nothing there (#1172).
    public static func speedText(_ bytesPerSecond: Double?) -> String? {
        guard let s = bytesPerSecond, s.isFinite, s >= 1 else { return nil }
        return bytes(Int64(min(s, 1e15))) + "/s"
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
        if n < 1000 { return L10n.tr("\(n) bytes") }
        let units = ["KB", "MB", "GB", "TB"]
        var v = Double(n) / 1000, i = 0
        while v >= 999.95, i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return L10n.tr("\(Int(v.rounded())) KB") }
        let r = (v * 10).rounded() / 10
        return (r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), r)) + " " + units[i]
    }

    /// "3 minutes ago", in Cra's language.
    private static func age(_ seconds: TimeInterval) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: L10n.language)
        f.unitsStyle = .full
        return f.localizedString(fromTimeInterval: -seconds)
    }
}
