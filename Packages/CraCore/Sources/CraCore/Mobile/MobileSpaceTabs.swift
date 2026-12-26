import Foundation

/// Settings ▸ Open To (Reddit, u/VonkOne 14 Dec 2026, not in Arc Search): what the app shows when it starts. Search is
/// Arc Search's way, ready to type; Spaces opens the Mac's Spaces sheet, with its pinned tabs, the way Crest opens on
/// its workspaces. Spaces also turns on a Space's New Tab and the swipe back to a tab's Space (`MobileSpaceTabs`).
public enum MobileOpenTo: String, Codable, CaseIterable, Identifiable {
    case search, spaces

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .search: return L10n.tr("Search")
        case .spaces: return L10n.tr("Spaces")
        }
    }

    /// What the app shows once it has started.
    public enum Screen: Equatable {
        /// The search sheet, with the keyboard.
        case search
        /// The Mac's Spaces sheet.
        case spaces
        /// The tab that was on screen, as it was.
        case page
    }

    /// Spaces when that is the choice and the Mac's Spaces are on the phone. Otherwise as before: the search sheet when
    /// Auto-Open Keyboard is on (and a test didn't skip it) or no tab is open, else the page. A phone that never synced
    /// with a Mac gets search, not a sheet that only explains sync. A launch that came with a link from another app
    /// shows that link's page, as Arc Search does, whatever Open To says (#2119).
    public func screen(opensKeyboard: Bool, skipsSearch: Bool, hasTab: Bool, hasSpaces: Bool, openedLink: Bool = false) -> Screen {
        if openedLink { return .page }
        if self == .spaces, hasSpaces { return .spaces }
        return (opensKeyboard && !skipsSearch) || !hasTab ? .search : .page
    }
}

extension MobileSettings {
    /// Open To picked in App Settings. Spaces turns on Send Tabs to Your Mac with it, the way the Spaces flow is meant
    /// to work; Search leaves that switch as it is.
    public mutating func pickOpenTo(_ choice: MobileOpenTo) {
        opensTo = choice
        if choice == .spaces { sendsTabsToMac = true }
    }
}

/// The tabs started from the Mac's Spaces sheet on the phone (u/VonkOne, Reddit 14 Dec 2026, not in Arc Search): a
/// Space's New Tab makes a tab that is that Space's, and a tab opened from a Space goes back to it when swiped back
/// past its first page. A tab opened from a Space's row is the Mac's own already: it is not sent to the Mac's Today
/// while it stays on that row's site, the way an Arc pinned tab keeps its site (`MobileMacToday`). In memory only.
public struct MobileSpaceTabs: Equatable {
    /// The Space each tab came from, by tab id.
    public private(set) var origins: [UUID: UUID] = [:]
    /// The tabs opened from a Space's row, which the Mac has: the page the row opened, then the one it landed on
    /// (gmail.com opens mail.google.com), by tab id.
    public private(set) var macPages: [UUID: [String]] = [:]
    /// The Space whose New Tab opened the search sheet on screen; the next tab the sheet opens is that Space's.
    public private(set) var newTabSpace: UUID?

    public init() {}

    /// A tab opened from a Space's row on `page`: it goes back there, and the Mac has it already.
    public mutating func opened(_ tab: UUID, from space: UUID, page: String) {
        origins[tab] = space
        macPages[tab] = [page]
    }

    /// A page finished loading in a tab. The first one in a row's tab is where the row leads, on the row's own address
    /// or where that redirects; the later ones are the user's.
    public mutating func loaded(_ tab: UUID, page: String) {
        if macPages[tab]?.count == 1 { macPages[tab]?.append(page) }
    }

    /// A Space's New Tab: the search sheet comes up for it.
    public mutating func startNewTab(in space: UUID) {
        newTabSpace = space
    }

    /// The search sheet opened a tab: it belongs to the Space whose New Tab started the search, if one did. An
    /// incognito tab never belongs to a Space.
    public mutating func searchOpened(_ tab: UUID, incognito: Bool) {
        defer { newTabSpace = nil }
        guard let space = newTabSpace, !incognito else { return }
        origins[tab] = space
    }

    /// The search sheet went away: a New Tab that opened nothing is over.
    public mutating func searchClosed() {
        newTabSpace = nil
    }

    /// The Space a tab came from: a swipe back past its first page returns there, and it is sent to that Space's Today.
    public func space(of tab: UUID) -> UUID? { origins[tab] }

    /// The pages a Space's row opened the tab on, which the Mac has; none for a tab no row opened.
    public func macPages(of tab: UUID) -> [String] { macPages[tab] ?? [] }

    /// A tab closed or archived: it is forgotten.
    public mutating func closed(_ tab: UUID) {
        origins[tab] = nil
        macPages[tab] = nil
    }

    /// Forgets every tab that is no longer open, however it went (closed, archived, cleared).
    public mutating func keep(only open: Set<UUID>) {
        for tab in Set(origins.keys).union(macPages.keys) where !open.contains(tab) { closed(tab) }
    }
}

/// App Settings ▸ Send Tabs to Your Mac (u/VonkOne, Reddit 14 Dec 2026, not in Arc Search): a tab left on the phone
/// (switched away from, closed, or the app left) goes to a Space's Today on the Mac, through the phone's pins file
/// (`PhonePins.Request.today`), and when left again on another page, the Mac's tab follows (`update`). One way: what
/// happens to it on the Mac stays there. `mac-today.json` in the phone's data folder remembers what each tab sent.
public struct MobileMacToday: Codable, Equatable {
    /// The page each phone tab was last sent on, by tab id.
    public var sent: [UUID: String] = [:]
    /// The Space last shown in the Spaces sheet: where a tab that came from no Space goes.
    public var lastSpace: UUID?

    public static let fileName = "mac-today.json"

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sent = (try? c.decodeIfPresent([UUID: String].self, forKey: .sent)) ?? [:]
        lastSpace = (try? c.decodeIfPresent(UUID.self, forKey: .lastSpace)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case sent, lastSpace }

    /// One phone tab as it is left.
    public struct Leaving: Equatable {
        public var tab: UUID
        public var url: String
        public var title: String
        public var incognito: Bool

        public init(tab: UUID, url: String, title: String, incognito: Bool) {
            self.tab = tab
            self.url = url
            self.title = title
            self.incognito = incognito
        }
    }

    /// The request for a tab being left, or nil, recording what it sent. Sent when Send Tabs to Your Mac is on, or for
    /// a tab a Space's New Tab made (that Space was picked for it); never for an incognito tab, a tab opened from a
    /// Space's row (`macPages`, the Mac's own) while it is still on that row's site, or a page that isn't one to keep:
    /// not a web page, the search's own results, or a Browse for Me answer. With Send Tabs to Your Mac on, a row's tab
    /// that went on to another site is sent to its Space's Today, as an Arc pinned tab opens another site in a new
    /// tab. A tab sent before is updated, and only when its page changed. The Space: the tab's own (`origin`), else the one last looked at, else
    /// the Mac's first; nothing while no Mac's Spaces are on the phone.
    public mutating func leaving(_ leaving: Leaving, sendsAll: Bool, origin: UUID?, macPages: [String], macSpaces: [UUID],
                                 search: MobileSearch, now: Date) -> PhonePins.Request? {
        guard sendsAll || (origin != nil && macPages.isEmpty), !leaving.incognito, !macSpaces.isEmpty,
              PhonePins.isPinnable(leaving.url), search.query(fromResultsURL: leaving.url) == nil else { return nil }
        let before = sent[leaving.tab]
        if before == nil, macPages.contains(where: { Self.site(of: $0) == Self.site(of: leaving.url) }) { return nil }
        guard before != leaving.url else { return nil }
        sent[leaving.tab] = leaving.url
        if let before {
            return .update(tabID: leaving.tab, url: leaving.url, title: leaving.title, fromURL: before, at: now)
        }
        let space = [origin, lastSpace].compactMap { $0 }.first(where: macSpaces.contains) ?? macSpaces[0]
        return .today(tabID: leaving.tab, url: leaving.url, title: leaving.title, spaceID: space, at: now)
    }

    /// The site a page is on, for a row's tab: its host, lowercased, without "www.".
    static func site(of url: String) -> String? {
        URLComponents(string: url)?.host.map(Boost.siteHost)
    }

    /// The Spaces sheet showed a Space.
    public mutating func looked(at space: UUID) {
        lastSpace = space
    }

    /// Forgets tabs the phone no longer has, open or in its archive.
    public mutating func keep(only tabs: Set<UUID>) {
        sent = sent.filter { tabs.contains($0.key) }
    }
}
