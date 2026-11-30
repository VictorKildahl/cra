import Foundation

/// A tab in the iPhone app.
public struct MobileTab: Codable, Equatable, Identifiable {
    public var id: UUID
    public var url: String
    public var title: String
    /// When the tab was last on screen. Auto-archive counts from here.
    public var lastActive: Date
    /// When the tab was last picked (in the tab row, by a flick up on the tab button, or as it
    /// opened) or left for a tab that was. The tab button's stack and the flick up follow it; a
    /// swipe along the bar changes it for no tab (`MobileTabsDocument.walk`).
    public var lastPicked: Date
    public var isIncognito: Bool

    public init(id: UUID = UUID(), url: String, title: String = "", lastActive: Date, isIncognito: Bool = false) {
        self.id = id
        self.url = url
        self.title = title
        self.lastActive = lastActive
        self.lastPicked = lastActive
        self.isIncognito = isIncognito
    }

    private enum CodingKeys: String, CodingKey { case id, url, title, lastActive, lastPicked, isIncognito }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        lastActive = try c.decode(Date.self, forKey: .lastActive)
        lastPicked = try c.decodeIfPresent(Date.self, forKey: .lastPicked) ?? lastActive
        isIncognito = try c.decodeIfPresent(Bool.self, forKey: .isIncognito) ?? false
    }

    /// What a card or a row shows: the page's title, or its host until there is one.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        return URL(string: url)?.host ?? url
    }
}

/// How long a tab stays open without being looked at: Arc Search's "Archive Inactive Tabs"
/// choices, one day unless changed.
public enum MobileArchiveAfter: String, Codable, CaseIterable, Identifiable {
    case twelveHours, oneDay, threeDays, sevenDays, thirtyDays

    public var id: String { rawValue }

    public var interval: TimeInterval {
        switch self {
        case .twelveHours: return 12 * 3600
        case .oneDay: return 24 * 3600
        case .threeDays: return 3 * 24 * 3600
        case .sevenDays: return 7 * 24 * 3600
        case .thirtyDays: return 30 * 24 * 3600
        }
    }

    /// The choice as the menu words it.
    public var label: String {
        switch self {
        case .twelveHours: return "12 hours"
        case .oneDay: return "1 day"
        case .threeDays: return "3 days"
        case .sevenDays: return "7 days"
        case .thirtyDays: return "30 days"
        }
    }

    /// The row's value in Settings: "After 1 day".
    public var settingValue: String { "After \(label)" }
}

/// `tabs.json` in the iPhone app's data folder: the open tabs, oldest first, the one on screen,
/// and the tabs that were archived.
public struct MobileTabsDocument: Codable, Equatable {
    public var tabs: [MobileTab]
    public var selected: UUID?
    /// Newest first.
    public var archived: [MobileTab]
    /// Incognito tabs opened in the background and not looked at yet (#572). Never written down,
    /// like the incognito tabs themselves.
    public private(set) var unseenIncognito: Set<UUID> = []

    public init(tabs: [MobileTab] = [], selected: UUID? = nil, archived: [MobileTab] = []) {
        self.tabs = tabs
        self.selected = selected
        self.archived = archived
    }

    private enum CodingKeys: String, CodingKey { case tabs, selected, archived }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try c.decodeIfPresent([MobileTab].self, forKey: .tabs) ?? []
        selected = try c.decodeIfPresent(UUID.self, forKey: .selected)
        archived = try c.decodeIfPresent([MobileTab].self, forKey: .archived) ?? []
        if let selected, !tabs.contains(where: { $0.id == selected }) { self.selected = nil }
    }

    public var selectedTab: MobileTab? { tabs.first { $0.id == selected } }

    /// Opens `tab` at the end and shows it, picked: the tab it is opened from comes next in the
    /// tab button's stack.
    public mutating func open(_ tab: MobileTab) {
        leaveSelected(at: tab.lastPicked)
        tabs.append(tab)
        selected = tab.id
    }

    /// Puts `tab` at the end of the row without showing it (a link saved from another app).
    public mutating func add(_ tab: MobileTab) {
        tabs.append(tab)
    }

    /// "Open in Background Tab" (#572): `tab` at the end of the row, not shown. An incognito one
    /// waits unseen for as long as the private session goes on (`closeIncognitoTabsLeftBehind`).
    public mutating func addInBackground(_ tab: MobileTab) {
        tabs.append(tab)
        if tab.isIncognito { unseenIncognito.insert(tab.id) }
    }

    /// Shows a tab, picked, and restarts its archive clock: it leads the tab button's stack, and
    /// the tab it was picked from comes next, so the flick up goes back there.
    public mutating func select(_ id: UUID, now: Date) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        leaveSelected(at: now)
        tabs[index].lastPicked = now
        walk(to: id, now: now)
    }

    /// Shows the neighbouring tab a swipe along the bar brings in and restarts its archive clock,
    /// but picks nothing: the row, the tab button's stack and the flick up stay as they were.
    public mutating func walk(to id: UUID, now: Date) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].lastActive = now
        selected = id
        unseenIncognito.remove(id)
    }

    /// The tab on screen, left for one being picked, comes right after it in the tab button's
    /// stack, even when it was only walked to.
    private mutating func leaveSelected(at date: Date) {
        guard let index = tabs.firstIndex(where: { $0.id == selected }) else { return }
        tabs[index].lastPicked = max(tabs[index].lastPicked, date)
    }

    /// Shows a tab picked from the tab row and moves it to the row's newest end, as Arc Search's
    /// row keeps tabs from the least to the most recently picked, like the iPhone's app switcher
    /// (#647). A swipe along the bar only `walk`s, so it walks the row without shuffling it.
    public mutating func bringToFront(_ id: UUID, now: Date) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.append(tabs.remove(at: index))
        select(id, now: now)
    }

    /// A flick up on the tab button to `id` (`previousTab`): it goes to the row's end as a tab
    /// picked does (#647), and the page flicked from goes just before it, so the button shows
    /// that page in front and the next flick comes back to it, wherever the page was in the row
    /// (asked for on 29 Nov 2026).
    public mutating func flick(to id: UUID, now: Date) {
        let left = selected
        bringToFront(id, now: now)
        guard let left, left != id, rowTabs.contains(where: { $0.id == left }),
              let from = tabs.firstIndex(where: { $0.id == left }) else { return }
        let page = tabs.remove(at: from)
        tabs.insert(page, at: tabs.count - 1)
    }

    /// Closes a tab. When it was the one on screen, `opener` takes its place if it is still open
    /// (a popup hands the screen back to the tab that opened it, #647); otherwise the tab after
    /// it, or the one before when it was last.
    /// `showingLeft`, the tab on screen closing hands the screen to the tab to its left in the row, the one in front
    /// in the tab button, as closing it by a swipe back does (asked for on Nov 29); a popup still goes back to its
    /// opener, and with nothing to its left it is the tab beside as ever.
    public mutating func close(_ id: UUID, returningTo opener: UUID? = nil, showingLeft: Bool = false) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let left = showingLeft && selected == id ? rowTab(beside: -1)?.id : nil
        tabs.remove(at: index)
        unseenIncognito.remove(id)
        guard selected == id else { return }
        if let opener, tabs.contains(where: { $0.id == opener }) {
            selected = opener
        } else if let left {
            selected = left
        } else {
            selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
    }

    /// Moves the tabs nobody looked at for `after` into the archive, newest first, and returns
    /// how many went. The tab on screen stays, and incognito tabs are never kept in the archive:
    /// they close.
    @discardableResult
    public mutating func archiveStale(after: MobileArchiveAfter, now: Date, archiveLimit: Int = 500) -> Int {
        let interval = after.interval
        let stale = tabs.filter { $0.id != selected && now.timeIntervalSince($0.lastActive) >= interval }
        guard !stale.isEmpty else { return 0 }
        let ids = Set(stale.map(\.id))
        tabs.removeAll { ids.contains($0.id) }
        let kept = stale.filter { !$0.isIncognito }.sorted { $0.lastActive > $1.lastActive }
        archived = Array((kept + archived).sorted { $0.lastActive > $1.lastActive }.prefix(archiveLimit))
        return stale.count
    }

    /// Brings an archived tab back as the tab on screen.
    public mutating func restore(_ id: UUID, now: Date) {
        guard let index = archived.firstIndex(where: { $0.id == id }) else { return }
        var tab = archived.remove(at: index)
        tab.lastActive = now
        tab.lastPicked = now
        open(tab)
    }
}

extension MobileTabsDocument {
    /// Closes a tab into the archive, as a swipe up on its card does. Incognito tabs just close.
    /// A popup on screen hands the screen back to `opener`, the tab that opened it, when that is
    /// still open, as closing it from the page does (#647).
    public mutating func archive(_ id: UUID, returningTo opener: UUID? = nil, showingLeft: Bool = false) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        close(id, returningTo: opener, showingLeft: showingLeft)
        guard !tab.isIncognito else { return }
        archived.insert(tab, at: 0)
    }

    public mutating func removeArchived(_ ids: Set<UUID>) {
        archived.removeAll { ids.contains($0.id) }
    }

    /// Incognito tabs live only while they are on screen: Arc Search keeps them out of the tab
    /// row, so one that is left has no way back and closes. One opened in the background and not
    /// looked at yet waits while the private session goes on (an incognito tab is on screen), and
    /// closes with it (#572). Returns the tabs that closed.
    @discardableResult
    public mutating func closeIncognitoTabsLeftBehind(keeping liveOpeners: Set<UUID> = []) -> [UUID] {
        let privateSession = selectedTab?.isIncognito == true
        let left = tabs.filter {
            $0.isIncognito && $0.id != selected && !liveOpeners.contains($0.id)
                && !(privateSession && unseenIncognito.contains($0.id))
        }.map(\.id)
        tabs.removeAll { left.contains($0.id) }
        unseenIncognito.subtract(left)
        return left
    }

    /// The tab row's tabs: every open tab that is not incognito.
    public var rowTabs: [MobileTab] { tabs.filter { !$0.isIncognito } }

    /// What the tab switcher shows: the row, and while a private page is on screen, the private
    /// tabs waiting unseen after it, the only way to reach them (#572).
    public var switcherTabs: [MobileTab] {
        tabs.filter { !$0.isIncognito || ($0.id != selected && unseenIncognito.contains($0.id) && selectedTab?.isIncognito == true) }
    }

    /// Where a flick up on the tab button goes (#537): the tab in front in the button, to the
    /// page's left in the row (`buttonPreview`), so the flick always brings the tab the button
    /// shows (since 29 Nov 2026; before, the tab picked last before this one). It goes to the
    /// row's end with the page it came from just before it (`flick(to:now:)`), in front in the
    /// button: a second flick comes back, as Arc Search 1.0 toggled.
    public var previousTab: MobileTab? { buttonPreview.first }

    /// The open tab to switch to for a pinned site picked in the new tab drawer, rather than
    /// opening it again (asked for on 30 Nov 2026): the one showing `url` as the same page,
    /// whatever its scheme, `www.`, trailing slash or fragment (`MobileSuggestions.pageKey`, as
    /// the drawer's recent tabs match), the most recently picked of several. None when the page
    /// on screen shows it, which gets a new tab of its own, nor across private and ordinary tabs:
    /// a private drawer reaches only private tabs, an ordinary one only the row.
    public func tabToSwitchTo(forPinned url: String, incognito: Bool) -> MobileTab? {
        let page = MobileSuggestions.pageKey(url)
        let showing = tabs.filter { $0.isIncognito == incognito && MobileSuggestions.pageKey($0.url) == page }
        guard !showing.contains(where: { $0.id == selected }) else { return nil }
        return showing.max { $0.lastPicked < $1.lastPicked }
    }

    /// What the tab button previews: the two tabs to the left of the page in the tab switcher,
    /// nearest first, the one in front the tab a swipe right along the bar brings (asked for on
    /// Nov 28; the flick up still goes to `previousTab`). The page itself never shows; with no
    /// page from the row on screen, the row's newest two.
    public var buttonPreview: [MobileTab] {
        let row = rowTabs
        guard let index = rowIndexOfSelected(in: row) else { return Array(row.reversed().prefix(2)) }
        return Array(row[..<index].reversed().prefix(2))
    }

    /// The tab `step` along the row from the page on screen, the switcher's order (-1 the one to
    /// its left, 1 to its right), where a swipe along the bar goes: none past either end, or with
    /// no page from the row on screen.
    public func rowTab(beside step: Int) -> MobileTab? {
        let row = rowTabs
        guard let index = rowIndexOfSelected(in: row), row.indices.contains(index + step) else { return nil }
        return row[index + step]
    }

    private func rowIndexOfSelected(in row: [MobileTab]) -> Int? {
        selected.flatMap { id in row.firstIndex { $0.id == id } }
    }

    /// The card the tab row opens focused on: the one behind the page, to its left, when the page
    /// is the row's newest card, the tab picked last; a page short of that end (walked to along
    /// the bar) focuses its own card, as does the first. With no page on screen the newest card
    /// is focused.
    public var switcherFocus: MobileTab? {
        let cards = switcherTabs
        guard let selected, let index = cards.firstIndex(where: { $0.id == selected }) else { return cards.last }
        return cards[index == cards.count - 1 ? max(0, index - 1) : index]
    }

    /// Export Data: the open tabs as text, a title and an address each. Incognito tabs stay out.
    public var exportText: String {
        tabs.filter { !$0.isIncognito }.map { "\($0.displayTitle)\n\($0.url)" }.joined(separator: "\n\n")
    }

    /// Clear History: the archive goes, the open tabs stay.
    public mutating func clearArchive() {
        archived.removeAll()
    }
}
