import Foundation

/// The title history keeps for a page, as Chromium's (HistoryTabHelper::TitleWasSet): a title the
/// page sets while it loads, or in the five seconds after, replaces the one the visit was saved
/// with, at most ten times a load. A web app such as Linear loads with its name for a title
/// ("Linear") and puts the issue's in once its script has run, after the load ended: history kept
/// "Linear" for every issue, and the pinned tab's recent pages card listed rows that all read
/// "Linear" (30 Nov 2026). A title set later than that is the page telling the user something
/// ("(3) Inbox") and stays out.
public struct HistoryTitle: Equatable, Sendable {
    /// Chromium's GetTitleSettingWindow() and kMaxTitleChanges (components/history/core/browser/history_constants.cc).
    public static let window: TimeInterval = 5
    public static let maxChanges = 10

    private var loading = false
    private var loadEnded: Date?
    private var changes = 0
    /// The address the load's visit was saved under: the title goes there, wherever the page's own
    /// script has moved its address since (Linear adds the issue's words to an address opened without
    /// them, with replaceState, as it sets the title). nil until the load ends.
    public private(set) var visit: String?

    public init() {}

    /// The tab's page starts loading. A move of the page's own address (pushState, replaceState) starts
    /// a load too, as in Chromium, and keeps its visit.
    public mutating func started() {
        loading = true
        changes = 0
    }

    /// The tab navigates to another page: what it sets before its load ends has no visit yet.
    public mutating func leaves() {
        visit = nil
    }

    /// Its load ended at `now`, its visit saved under `visit`.
    public mutating func finished(at now: Date, visit: String) {
        loading = false
        loadEnded = now
        self.visit = visit
    }

    /// The page set a title at `now`: whether history takes it. A title taken counts towards the ten.
    public mutating func takes(at now: Date) -> Bool {
        guard changes < Self.maxChanges else { return false }
        guard loading || loadEnded.map({ now.timeIntervalSince($0) < Self.window }) == true else { return false }
        changes += 1
        return true
    }

    /// The page's history entry with the title it set; nil when there is nothing to change: no entry
    /// for the page (an address its own script moved to is not a visit), no title, or the same one.
    public static func retitled(_ entry: HistoryEntry?, title: String) -> HistoryEntry? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var e = entry, !title.isEmpty, title != e.url, title != e.title else { return nil }
        e.title = title
        return e
    }
}
