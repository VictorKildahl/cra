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

/// App Settings ▸ Archive Inactive Tabs: the Mac's times and Never (asked for on Discord, 23 Dec 2026), where Arc Search
/// had 12 hours, 1 day, 3 days, 7 days and 30 days. One day unless changed, as in Arc Search.
extension AutoArchiveChoice {
    public static let mobileDefault = AutoArchiveChoice.after(.twentyFourHours)

    /// `archiveAfter` in the iPhone's settings.json. Builds up to 0.1.8 had names of their own for a day and for three
    /// days, which the Mac doesn't have: those tabs now wait 7 days, never sooner than asked.
    init(mobileStored: String) {
        switch mobileStored {
        case "oneDay": self = .after(.twentyFourHours)
        case "threeDays": self = .after(.sevenDays)
        default: self.init(stored: mobileStored)
        }
    }

    /// The row's value in Settings and its menu: "After 1 day". Whole sentences, so a translation can inflect them.
    public var settingValue: String {
        switch self {
        case .after(.twelveHours): return L10n.tr("After 12 hours")
        case .after(.twentyFourHours): return L10n.tr("After 1 day")
        case .after(.sevenDays): return L10n.tr("After 7 days")
        case .after(.thirtyDays): return L10n.tr("After 30 days")
        case .after(.ninetyDays): return L10n.tr("After 90 days")
        case .after(.oneHundredEightyDays): return L10n.tr("After 180 days")
        case .never: return L10n.tr("Never")
        }
    }
}

/// `tabs.json` in the iPhone app's data folder: the open tabs, oldest first, the one on screen,
/// and the tabs that were archived.
public struct MobileTabsDocument: Codable, Equatable {
    public var tabs: [MobileTab]
    public var selected: UUID?
    /// Newest first.
    public var archived: [MobileTab]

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

    /// "Open in Background Tab" (#572): `tab` at the end of the row, not shown, private or not.
    public mutating func addInBackground(_ tab: MobileTab) {
        tabs.append(tab)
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
    /// they close. Never leaves every tab open.
    @discardableResult
    public mutating func archiveStale(after: AutoArchiveChoice, now: Date, archiveLimit: Int = 500) -> Int {
        let ids = Set(AutoArchive.due(tabs.map { .init(id: $0.id, lastActive: $0.lastActive) },
                                      selected: selected.map { [$0] } ?? [], choice: after, now: now))
        guard !ids.isEmpty else { return 0 }
        let stale = tabs.filter { ids.contains($0.id) }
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

    /// The tab row's tabs, which the tab switcher shows: every open tab, incognito ones too, as in
    /// Arc Search (#572). An incognito tab stays open until it is closed, and only while the app
    /// runs: it is never written down (`forDisk`), so quitting the app or restarting the phone
    /// closes it.
    public var rowTabs: [MobileTab] { tabs }

    /// The phone's tabs normal search suggests, open and closed, the most recently used first:
    /// never an incognito one, which the row shows but nothing outside private browsing may.
    public var suggestedTabs: [MobileTab] {
        (tabs + archived).filter { !$0.isIncognito }.sorted { $0.lastActive > $1.lastActive }
    }

    /// What `tabs.json` keeps: incognito tabs are never written down, so they close when the app is
    /// quit or the phone restarts. With the tab on screen one of them, the newest tab left is.
    public var forDisk: MobileTabsDocument {
        var saved = self
        saved.tabs.removeAll(where: \.isIncognito)
        if let selected = saved.selected, !saved.tabs.contains(where: { $0.id == selected }) { saved.selected = saved.tabs.last?.id }
        return saved
    }

    /// Where a flick up on the tab button goes (#537): the tab in front in the button, to the
    /// page's left in the row (`buttonPreview`), so the flick always brings the tab the button
    /// shows (since 29 Nov 2026; before, the tab picked last before this one). It goes to the
    /// row's end with the page it came from just before it (`flick(to:now:)`), in front in the
    /// button: a second flick comes back, as Arc Search 1.0 toggled.
    public var previousTab: MobileTab? { buttonPreview.first }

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
        let cards = rowTabs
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
