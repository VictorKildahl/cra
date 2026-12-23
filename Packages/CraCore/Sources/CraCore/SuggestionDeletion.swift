import Foundation

/// Arc's Delete Suggestion in the command bar (#779): hovering a visited page's row shows a ✕ at its end, whose
/// tooltip reads "Delete Suggestion ⌥⌘⌫", and ⌥⌘⌫ deletes the selected row (Arc 1.172, the reporter's capture of
/// 25 Nov 2026; Arc's SearchClient.deleteSuggestion). The page leaves the profile's history, as a deleted history
/// row does in Chrome's omnibox (HistoryService::DeleteURLs): history.json here, Chromium's History in the engine.
public enum SuggestionDeletion {
    private static let historyPrefix = "hist:"

    /// What Arc's ✕ shows in its tooltip, its shortcut as key caps.
    public static let tooltip = L10n.tr("Delete Suggestion (⌥⌘⌫)")

    /// The page a row deletes: a visited page's row ("hist:<address>"). An archived tab's row goes by `archivedTab`;
    /// nothing else in the bar is deleted: tabs, the typed text, the search engine's suggestions, popular sites and commands.
    public static func page(rowID: String) -> String? {
        guard rowID.hasPrefix(historyPrefix) else { return nil }
        let url = String(rowID.dropFirst(historyPrefix.count))
        return url.isEmpty ? nil : url
    }

    /// The archived tab a row deletes (#779 follow-up, MotasR 17 Dec 2026): an archived tab's row ("arch:<id>"). A page
    /// deleted from history still came back as its archived tab, with no ✕ to take it away. Its ✕ and ⌥⌘⌫ do what the
    /// Library's Remove from Archive does, and take the page out of the profile's history too, so the bar stops
    /// suggesting it. Open tabs, searches, sites and commands still keep their rows.
    public static func archivedTab(rowID: String) -> UUID? {
        guard rowID.hasPrefix(archivePrefix) else { return nil }
        return UUID(uuidString: String(rowID.dropFirst(archivePrefix.count)))
    }

    private static let archivePrefix = "arch:"

    /// Whether a row has the ✕: a visited page's or an archived tab's.
    public static func deletes(rowID: String) -> Bool { page(rowID: rowID) != nil || archivedTab(rowID: rowID) != nil }

    /// The archived tabs an archived tab's row takes with it: every one of the same page among those the bar suggests on
    /// its profile (`entries`), so another copy of it doesn't take the deleted row's place. Empty when `id` isn't there.
    public static func archivedCopies(of id: UUID, in entries: [(id: UUID, url: String)]) -> [UUID] {
        guard let url = entries.first(where: { $0.id == id })?.url else { return [] }
        return entries.filter { $0.url == url }.map(\.id)
    }

    /// ⌥⌘⌫: Delete (key code 51) with ⌥ and ⌘ and neither ⇧ nor ⌃. ⌘⌫ and ⌥⌫ edit the text, ⇧⌘⌫ is Clear Browsing Data.
    public static func isShortcut(keyCode: UInt16, modifiers: UInt) -> Bool {
        keyCode == 51 && KeyChord.Modifiers(rawValue: modifiers).intersection([.shift, .control, .option, .command]) == [.option, .command]
    }

    /// History and learned picks without `url` on `profile` (the bar's). An entry visited on other profiles too
    /// keeps them, so their bars still suggest it; one saved before Cra kept profiles is suggested on every profile,
    /// and goes. The picks learned for the page (a query that opened it) go, so it isn't boosted if visited again.
    public static func deleting(_ url: String, profile: UUID?, history: [String: HistoryEntry],
                                ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData) {
        deleting([url], profile: profile, history: history, ranking: ranking)
    }

    /// Several pages at once (DeletedHistoryPages), with one copy of the history and one look through the picks.
    public static func deleting(_ urls: Set<String>, profile: UUID?, history: [String: HistoryEntry],
                                ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData) {
        var h = history
        for url in urls {
            if var e = h[url], let profiles = e.profiles {
                let left = profiles.filter { $0 != CommandBarProfileScope.key(profile) }
                if left.isEmpty {
                    h[url] = nil
                } else {
                    e.profiles = left
                    h[url] = e
                }
            } else {
                h[url] = nil
            }
        }
        var r = ranking
        r.queriesToSelected = r.queriesToSelected.filter { !urls.contains($0.value) }
        return (h, r)
    }

    /// The row selected once row `deleted` went and `count` rows are left: the same line, or the last one.
    public static func selection(afterDeleting deleted: Int, count: Int) -> Int {
        max(0, min(deleted, count - 1))
    }
}
