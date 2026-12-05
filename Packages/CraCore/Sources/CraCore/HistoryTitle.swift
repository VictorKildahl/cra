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

    /// The tab is loading. Chromium's history counts only the main frame's load (HistoryTabHelper's own is_loading_,
    /// ended by the main frame's DidFinishLoad); the tab hears a frame's load start as the page's, so it ends when
    /// the main frame's load ends or the tab stops loading, whichever comes first.
    private var loading = false
    private var loadEnded: Date?
    /// Titles taken since this page's document started: a frame's load or the page's own address moving is no new
    /// document and keeps the count.
    private var changes = 0
    /// The address the load's visit was saved under: the title goes there, wherever the page's own
    /// script has moved its address since (Linear adds the issue's words to an address opened without
    /// them, with replaceState, as it sets the title). nil until the load ends.
    public private(set) var visit: String?
    /// Where the page is now: the visit's address, or where replaceState moved it since. A link to a part of
    /// the page (#section) is measured against it, not the visit (Greptile on #1247).
    private var address: String?

    public init() {}

    /// The tab starts loading: its page, a frame of it, or the page's own address moving (pushState, replaceState).
    /// The load's visit and its count stay.
    public mutating func started() {
        loading = true
    }

    /// The tab stopped loading, every frame. A frame that loaded after the page ended its load left the tab
    /// loading for good, and a title the page set minutes later ("(3) Inbox") went in its visit (Greptile on #1029).
    public mutating func stopped() {
        loading = false
    }

    /// The tab navigates to another page: what it sets before its load ends has no visit yet, and its ten titles
    /// start again.
    public mutating func leaves() {
        visit = nil
        address = nil
        changes = 0
    }

    /// The page moved to `url` at `now` without a new document. A page of its own (pushState: a Reddit post opened
    /// from the home page) takes the titles set in the five seconds after, as Chromium's history gives them to the
    /// entry they were set on: the home page's row in the command bar had the post's title. A page changing its own
    /// address (replaceState, Linear) keeps its visit, and so does a link to a part of the page (#section). Returns
    /// whether `url` is a visit of its own.
    public mutating func movedWithinPage(to url: String, replaced: Bool, at now: Date) -> Bool {
        let from = address ?? visit
        address = url
        guard !replaced, from.map({ Self.withoutFragment($0) != Self.withoutFragment(url) }) ?? true else { return false }
        visit = url
        changes = 0
        loadEnded = now
        return true
    }

    private static func withoutFragment(_ url: String) -> Substring {
        url.prefix { $0 != "#" }
    }

    /// Its main frame's load ended at `now`, its visit saved under `visit`.
    public mutating func finished(at now: Date, visit: String) {
        loading = false
        loadEnded = now
        self.visit = visit
        address = visit
    }

    /// The page set a title at `now`: whether history takes it. A title taken counts towards the ten.
    public mutating func takes(at now: Date) -> Bool {
        guard changes < Self.maxChanges else { return false }
        guard loading || loadEnded.map({ now.timeIntervalSince($0) < Self.window }) == true else { return false }
        changes += 1
        return true
    }
}
