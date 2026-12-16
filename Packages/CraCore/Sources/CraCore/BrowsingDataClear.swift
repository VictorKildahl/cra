import Foundation

/// Arc's Clear Browsing Data (Settings ▸ Profiles) opens Chrome's settings at Privacy and security,
/// where "Delete browsing data" is Chrome's dialog. Arc's command bar reads Chromium's history, so
/// what the dialog deletes leaves it (Arc 1.171, offline copy, 2 Nov 2026: after "Last 7 days" the
/// command bar listed no history for the deleted pages). Cra's command bar reads its own history
/// (history.json) and learned picks (commandbar.json), which follow the dialog: its delete sends
/// `chrome.send("clearBrowsingData", [callback, data types, time period])` (Chromium 156,
/// settings_clear_browsing_data_handler.cc), which Cra hears on the page. Reported on X,
/// 1 Nov 2026: cleared history kept showing in the command bar.
public enum BrowsingDataClear {
    public static let pageURL = "chrome://settings/clearBrowserData"
    /// browsing_data::prefs::kDeleteBrowsingHistory.
    public static let historyDataType = "browser.clear_data.browsing_history"

    public enum Range: Equatable {
        case allTime
        /// Visited at or after the date.
        case since(Date)
        /// Visited before the date.
        case before(Date)

        public func contains(_ date: Date) -> Bool {
            switch self {
            case .allTime: return true
            case .since(let d): return date.isAtOrAfter(d)
            case .before(let d): return date < d
            }
        }
    }

    /// The history the dialog deletes, or nil when history isn't among what it deletes.
    /// `timePeriod` is browsing_data::TimePeriod.
    public static func historyRange(dataTypes: [String], timePeriod: Int, now: Date) -> Range? {
        guard dataTypes.contains(historyDataType) else { return nil }
        return range(timePeriod: timePeriod, now: now)
    }

    /// What the dialog's Delete data takes from the same folder's WebKit store too (#1753): the sites that open in
    /// Safari's engine (docs/protected-media.md) keep their cookies and storage there, one store per Chromium folder
    /// (a profile's or a container's), so "Cookies and other site data" and "Cached images and files" empty both.
    public enum WebKitKind: Hashable, Sendable {
        /// Cookies, storage, databases, service workers, media keys: Chrome's SITE_DATA (and HOSTED_APPS_DATA).
        case siteData
        /// The disk and memory caches: Chrome's CACHE.
        case cache
    }

    public struct WebKitClear: Equatable, Sendable {
        public var kinds: Set<WebKitKind>
        /// WebKit removes what changed at or after this date (`removeData(ofTypes:modifiedSince:)`).
        public var since: Date
        public init(kinds: Set<WebKitKind>, since: Date) {
            self.kinds = kinds
            self.since = since
        }
    }

    /// The WebKit side of the dialog's Delete data, or nil when it deletes nothing WebKit keeps (history, downloads,
    /// autofill, site settings) or "Older than 30 days": WebKit can only delete what changed since a date, and taking
    /// newer data than the person picked would be worse than leaving the older.
    public static func webKitClear(dataTypes: [String], timePeriod: Int, now: Date) -> WebKitClear? {
        var kinds: Set<WebKitKind> = []
        if dataTypes.contains("browser.clear_data.cookies") || dataTypes.contains("browser.clear_data.hosted_apps_data") {
            kinds.insert(.siteData)
        }
        if dataTypes.contains("browser.clear_data.cache") { kinds.insert(.cache) }
        guard !kinds.isEmpty else { return nil }
        switch range(timePeriod: timePeriod, now: now) {
        case .allTime?: return WebKitClear(kinds: kinds, since: .distantPast)
        case .since(let d)?: return WebKitClear(kinds: kinds, since: d)
        case .before?, nil: return nil
        }
    }

    public static func webKitClear(messageJSON: String, now: Date) -> WebKitClear? {
        guard let (types, period) = arguments(messageJSON) else { return nil }
        return webKitClear(dataTypes: types, timePeriod: period, now: now)
    }

    /// browsing_data::TimePeriod as a range of dates.
    static func range(timePeriod: Int, now: Date) -> Range? {
        let day: TimeInterval = 86400
        switch timePeriod {
        case 0: return .since(now.addingTimeInterval(-3600))  // LAST_HOUR
        case 1: return .since(now.addingTimeInterval(-day))  // LAST_DAY
        case 2: return .since(now.addingTimeInterval(-7 * day))  // LAST_WEEK
        case 3: return .since(now.addingTimeInterval(-28 * day))  // FOUR_WEEKS
        case 4: return .allTime  // ALL_TIME
        case 5: return .before(now.addingTimeInterval(-30 * day))  // OLDER_THAN_30_DAYS
        case 6: return .since(now.addingTimeInterval(-15 * 60))  // LAST_15_MINUTES
        default: return nil
        }
    }

    /// The message's arguments after the callback id, as the page hands them over (JSON).
    public static func historyRange(messageJSON: String, now: Date) -> Range? {
        guard let (types, period) = arguments(messageJSON) else { return nil }
        return historyRange(dataTypes: types, timePeriod: period, now: now)
    }

    /// The data types and time period the page hands over.
    static func arguments(_ messageJSON: String) -> ([String], Int)? {
        guard let data = messageJSON.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [Any], args.count == 2,
              let types = args[0] as? [String], let period = args[1] as? Int else { return nil }
        return (types, period)
    }

    /// History and learned signals without `range`. Cra keeps a page's last visit only, so a
    /// page last visited inside the range goes with all its visits. Learned picks of pages that
    /// went go too, all of them for all time, and so do tab switches inside the range.
    public static func clearing(_ range: Range, history: [String: HistoryEntry],
                                ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData) {
        let kept = history.filter { !range.contains($0.value.lastVisit) }
        var r = ranking
        if range == .allTime {
            r.queriesToSelected = [:]
        } else {
            let gone = Set(history.keys).subtracting(kept.keys)
            r.queriesToSelected = r.queriesToSelected.filter { !gone.contains($0.value) }
        }
        r.recentlySwitchedToTabs = r.recentlySwitchedToTabs
            .mapValues { $0.filter { !range.contains($0) } }
            .filter { !$0.value.isEmpty }
        return (kept, r)
    }

    /// The archive without the tabs closed inside `range`. The command bar lists archived tabs
    /// ("Archived 7 days ago"), so they go with the history, as Chrome's recently closed tabs do.
    /// Reported on X, 2 Nov 2026: results from 7 or 8 days ago stayed after the history was cleared.
    public static func keptArchive(_ archive: [ArchivedItem], clearing range: Range) -> [ArchivedItem] {
        archive.filter { !range.contains($0.archivedAt) }
    }
}
