import CraCore
import Foundation
import Testing

/// The iPhone app's way into the Mac's Spaces (u/VonkOne on Reddit, 14 Dec 2026): the app can open on the Spaces,
/// a Space has a New Tab, a tab opened from a Space goes back to it, and tabs left on the phone go to the Mac's Today.
struct MobileSpaceTabsTests {
    /// Open To Search is the app as it was: the search sheet unless Auto-Open Keyboard is off and a tab is open.
    @Test func openToSearchIsTheAppAsItWas() {
        let open = MobileOpenTo.search
        #expect(open.screen(opensKeyboard: true, skipsSearch: false, hasTab: true, hasSpaces: true) == .search)
        #expect(open.screen(opensKeyboard: false, skipsSearch: false, hasTab: true, hasSpaces: true) == .page)
        #expect(open.screen(opensKeyboard: false, skipsSearch: false, hasTab: false, hasSpaces: true) == .search)
        #expect(open.screen(opensKeyboard: true, skipsSearch: true, hasTab: true, hasSpaces: true) == .page)
    }

    /// Open To Spaces opens the Mac's Spaces whatever the keyboard setting and the tabs; with no Spaces on the phone
    /// (never synced, or signed out of iCloud) it falls back to search, not to a sheet that only explains sync.
    @Test func openToSpacesNeedsTheMacsSpaces() {
        let open = MobileOpenTo.spaces
        #expect(open.screen(opensKeyboard: true, skipsSearch: false, hasTab: true, hasSpaces: true) == .spaces)
        #expect(open.screen(opensKeyboard: false, skipsSearch: false, hasTab: false, hasSpaces: true) == .spaces)
        #expect(open.screen(opensKeyboard: true, skipsSearch: false, hasTab: true, hasSpaces: false) == .search)
        #expect(open.screen(opensKeyboard: false, skipsSearch: false, hasTab: true, hasSpaces: false) == .page)
    }

    /// A launch that came with a link from another app ("open in default browser") shows that page, not the search
    /// sheet or the Spaces over it, whatever Open To and Auto-Open Keyboard say (#2119).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2119"))
    func aLinkFromAnotherAppOpensToItsPage() {
        for open in MobileOpenTo.allCases {
            for keyboard in [true, false] {
                for spaces in [true, false] {
                    #expect(open.screen(opensKeyboard: keyboard, skipsSearch: false, hasTab: true, hasSpaces: spaces, openedLink: true) == .page,
                            "\(open) keyboard=\(keyboard) spaces=\(spaces)")
                }
            }
        }
        #expect(MobileOpenTo.search.screen(opensKeyboard: true, skipsSearch: false, hasTab: true, hasSpaces: false, openedLink: false) == .search,
                "a launch without a link still opens ready to type")
    }

    /// settings.json: a file from before Open To loads as Search, the choice is saved, and a value from a newer build
    /// falls back to Search without losing the rest of the file.
    @Test func openToIsSavedAndOlderFilesLoad() throws {
        let old = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"opensKeyboardOnLaunch":false}"#.utf8))
        #expect(old.opensTo == .search)
        #expect(!old.opensKeyboardOnLaunch)
        var settings = MobileSettings()
        settings.opensTo = .spaces
        let again = try JSONDecoder().decode(MobileSettings.self, from: JSONEncoder().encode(settings))
        #expect(again.opensTo == .spaces)
        let newer = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"opensTo":"widgets","hasSearched":true}"#.utf8))
        #expect(newer.opensTo == .search)
        #expect(newer.hasSearched)
    }

    /// A Space's New Tab: the search it starts opens a tab that is the Space's. Only that search: a later search from
    /// + is an ordinary tab, an incognito one never belongs to a Space, and a sheet put away without opening anything
    /// ends the New Tab.
    @Test func onlyTheNewTabsOwnSearchBelongsToTheSpace() {
        let space = UUID(), tab = UUID(), first = UUID(), second = UUID(), secret = UUID()
        var tabs = MobileSpaceTabs()
        tabs.startNewTab(in: space)
        tabs.searchOpened(tab, incognito: false)
        #expect(tabs.newTabSpace == nil)
        #expect(tabs.space(of: tab) == space && tabs.macPages(of: tab).isEmpty)
        tabs.startNewTab(in: space)
        tabs.searchClosed()
        tabs.searchOpened(first, incognito: false)
        #expect(tabs.space(of: first) == nil)
        tabs.startNewTab(in: space)
        tabs.searchOpened(secret, incognito: true)
        #expect(tabs.space(of: secret) == nil)
        tabs.searchOpened(second, incognito: false)
        #expect(tabs.space(of: second) == nil, "the New Tab was used up by the tab before")
    }

    /// A tab opened from a Space's row goes back to that Space and is the Mac's own; however a tab went, it is
    /// forgotten once it is no longer open.
    @Test func aTabFromASpaceRemembersItUntilItCloses() {
        let space = UUID(), row = UUID(), fresh = UUID(), kept = UUID()
        var tabs = MobileSpaceTabs()
        tabs.opened(row, from: space, page: "https://mail.example/")
        tabs.opened(kept, from: space, page: "https://news.example/")
        #expect(tabs.space(of: row) == space && tabs.macPages(of: row) == ["https://mail.example/"])
        tabs.startNewTab(in: space)
        tabs.searchOpened(fresh, incognito: false)
        tabs.closed(row)
        #expect(tabs.space(of: row) == nil && tabs.macPages(of: row).isEmpty)
        tabs.keep(only: [kept])
        #expect(tabs.origins == [kept: space] && tabs.macPages == [kept: ["https://news.example/"]])
    }

    /// Picking Open To ▸ Spaces turns on Send Tabs to Your Mac; picking Search leaves it as it is. Both are saved, and
    /// a file from before them loads with both off.
    @Test func openToSpacesTurnsOnSendingTabs() throws {
        var settings = MobileSettings()
        #expect(!settings.sendsTabsToMac)
        settings.pickOpenTo(.spaces)
        #expect(settings.opensTo == .spaces && settings.sendsTabsToMac)
        settings.pickOpenTo(.search)
        #expect(settings.opensTo == .search && settings.sendsTabsToMac, "left on")
        settings.sendsTabsToMac = false
        settings.pickOpenTo(.search)
        #expect(!settings.sendsTabsToMac)
        settings.sendsTabsToMac = true
        let again = try JSONDecoder().decode(MobileSettings.self, from: JSONEncoder().encode(settings))
        #expect(again.sendsTabsToMac)
        let old = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"hasSearched":true}"#.utf8))
        #expect(!old.sendsTabsToMac && old.opensTo == .search)
    }

    // MARK: Tabs left on the phone, to the Mac's Today

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let work = UUID(), play = UUID()

    func leaving(_ tab: UUID, _ url: String, incognito: Bool = false) -> MobileMacToday.Leaving {
        .init(tab: tab, url: url, title: "Title", incognito: incognito)
    }

    /// With Send Tabs to Your Mac on, a tab left on a page goes to the Mac's first Space's Today, or the Space last
    /// looked at in the Spaces sheet, or its own Space when a Space's New Tab made it.
    @Test func aLeftTabGoesToTheRightSpacesToday() throws {
        let search = MobileSearch(.google)
        var sync = MobileMacToday()
        let a = UUID(), b = UUID(), c = UUID()
        let sent = sync.leaving(leaving(a, "https://a.example/"), sendsAll: true, origin: nil, macPages: [],
                                macSpaces: [work, play], search: search, now: now)
        let first = try #require(sent)
        #expect(first.action == .today && first.tabID == a && first.spaceID == work && first.url == "https://a.example/")
        sync.looked(at: play)
        let looked = sync.leaving(leaving(b, "https://b.example/"), sendsAll: true, origin: nil, macPages: [], macSpaces: [work, play],
                                  search: search, now: now)
        #expect(looked?.spaceID == play)
        let own = sync.leaving(leaving(c, "https://c.example/"), sendsAll: true, origin: work, macPages: [], macSpaces: [work, play],
                               search: search, now: now)
        #expect(own?.spaceID == work)
        sync.looked(at: UUID())
        let gone = sync.leaving(leaving(UUID(), "https://d.example/"), sendsAll: true, origin: nil, macPages: [], macSpaces: [work, play],
                                search: search, now: now)
        #expect(gone?.spaceID == work, "a Space the Mac no longer has falls back to its first")
    }

    /// Left again on the same page, nothing is sent; on another page, an update from the page sent before.
    @Test func aTabLeftAgainUpdatesOnlyWhenItsPageChanged() throws {
        let search = MobileSearch(.google)
        var sync = MobileMacToday()
        let tab = UUID()
        func leave(_ url: String) -> PhonePins.Request? {
            sync.leaving(leaving(tab, url), sendsAll: true, origin: nil, macPages: [], macSpaces: [work], search: search, now: now)
        }
        #expect(leave("https://a.example/")?.action == .today)
        #expect(leave("https://a.example/") == nil)
        let next = leave("https://a.example/next")
        let update = try #require(next)
        #expect(update.action == .update && update.tabID == tab && update.fromURL == "https://a.example/" && update.url == "https://a.example/next")
        let saved = try JSONDecoder().decode(MobileMacToday.self, from: JSONEncoder().encode(sync))
        #expect(saved == sync, "kept across launches in mac-today.json")
        sync.keep(only: [])
        #expect(leave("https://a.example/next")?.action == .today, "a tab forgotten starts again (the Mac adds it once, by its id)")
    }

    /// Never sent: with the switch off a tab no Space's New Tab made, an incognito tab, a tab opened from a Space's row
    /// (the Mac's own), the search's results, a Browse for Me answer, a page that isn't on the web, or anything while
    /// no Mac's Spaces are on the phone. A Space's New Tab sends its tab with the switch off.
    @Test func whatIsNeverSent() {
        let search = MobileSearch(.google)
        var sync = MobileMacToday()
        func send(_ url: String, sendsAll: Bool = true, origin: UUID? = nil, macPages: [String] = [], incognito: Bool = false,
                  spaces: [UUID]? = nil) -> PhonePins.Request? {
            sync.leaving(leaving(UUID(), url, incognito: incognito), sendsAll: sendsAll, origin: origin, macPages: macPages,
                         macSpaces: spaces ?? [work], search: search, now: now)
        }
        #expect(send("https://a.example/", sendsAll: false) == nil)
        #expect(send("https://a.example/", sendsAll: false, origin: work)?.spaceID == work, "a New Tab's tab goes anyway")
        #expect(send("https://a.example/", incognito: true) == nil)
        #expect(send("https://a.example/", origin: work, macPages: ["https://a.example/"]) == nil)
        #expect(send(search.searchURL("crabs")) == nil)
        #expect(send("cra-browse:crabs") == nil)
        #expect(send("data:text/html,hi") == nil)
        #expect(send("https://a.example/", spaces: []) == nil)
        #expect(sync.sent.isEmpty == false && sync.sent.count == 1, "only what was sent is remembered")
    }

    /// A tab opened from a Space's row stays the Mac's own on its row's site (www. or not, any page of it), so the
    /// Mac's Today doesn't fill with a copy of a pinned tab. Once it goes on to another site, that page goes to its
    /// Space's Today like any tab left on the phone, and follows the tab from then on, back on the row's site too.
    @Test func aRowsTabGoesToTheMacOnceItLeavesItsSite() throws {
        let search = MobileSearch(.google)
        var sync = MobileMacToday()
        let tab = UUID()
        let row = "https://www.mail.example/inbox"
        func leave(_ url: String) -> PhonePins.Request? {
            sync.leaving(leaving(tab, url), sendsAll: true, origin: play, macPages: [row], macSpaces: [work, play],
                         search: search, now: now)
        }
        #expect(leave(row) == nil)
        #expect(leave("https://mail.example/message/42") == nil, "another page of the row's site")
        let away = try #require(leave("https://news.example/story"))
        #expect(away.action == .today && away.tabID == tab && away.spaceID == play && away.url == "https://news.example/story")
        let back = try #require(leave("https://mail.example/inbox"))
        #expect(back.action == .update && back.fromURL == "https://news.example/story")
    }

    /// With Send Tabs to Your Mac off, a row's tab is never sent, wherever it went: only a Space's New Tab picks a Space
    /// for its page.
    @Test func aRowsTabStaysOnThePhoneWithSendTabsOff() {
        var sync = MobileMacToday()
        for url in ["https://mail.example/inbox", "https://news.example/story"] {
            #expect(sync.leaving(leaving(UUID(), url), sendsAll: false, origin: play, macPages: ["https://mail.example/"],
                                 macSpaces: [work, play], search: MobileSearch(.google), now: now) == nil)
        }
        #expect(sync.sent.isEmpty)
    }

    /// A row whose address redirects to another host (gmail.com to mail.google.com) is still on its site there: the
    /// first page that loads counts as the row's, the ones after it don't, and other tabs' loads change nothing.
    @Test func aRowThatRedirectsHasNotLeftItsSite() {
        let row = UUID(), other = UUID()
        var tabs = MobileSpaceTabs(), sync = MobileMacToday()
        tabs.opened(row, from: play, page: "https://gmail.example/")
        tabs.loaded(row, page: "https://mail.google.example/inbox")
        tabs.loaded(row, page: "https://news.example/story")
        tabs.loaded(other, page: "https://news.example/story")
        #expect(tabs.macPages == [row: ["https://gmail.example/", "https://mail.google.example/inbox"]])
        func leave(_ url: String) -> PhonePins.Request? {
            sync.leaving(leaving(row, url), sendsAll: true, origin: play, macPages: tabs.macPages(of: row), macSpaces: [play],
                         search: MobileSearch(.google), now: now)
        }
        #expect(leave("https://mail.google.example/message/42") == nil)
        #expect(leave("https://news.example/story")?.action == .today)
    }

    /// The Spaces sheet's New Tab row comes after a Space's pinned rows and before Today, in every Space, empty ones
    /// too; without asking for it the rows are as before.
    @Test func theNewTabRowFollowsThePinnedRows() {
        var document = SidebarDocument.fresh()
        let space = document.spaces[0]
        let pinned = SidebarItem.tab("https://mail.example/", title: "Mail", parent: space.pinnedContainerID)
        let today = SidebarItem.tab("https://news.example/", title: "News", parent: space.todayContainerID)
        document.items += [pinned, today]
        for (container, child) in [(space.pinnedContainerID, pinned.id), (space.todayContainerID, today.id)] {
            document.items[document.items.firstIndex { $0.id == container }!].children = [child]
        }
        #expect(MobileSpaces.spaces(in: document)[0].rows.map(\.kind) == [.tab(url: "https://mail.example/"), .todayHeader, .tab(url: "https://news.example/")])
        let rows = MobileSpaces.spaces(in: document, newTab: true)[0].rows
        #expect(rows.map(\.kind) == [.tab(url: "https://mail.example/"), .newTab, .todayHeader, .tab(url: "https://news.example/")])
        #expect(rows[1].title == "New Tab")
        #expect(Set(rows.map(\.id)).count == rows.count, "every row has its own id")

        #expect(MobileSpaces.spaces(in: SidebarDocument.fresh(), newTab: true)[0].rows.map(\.kind) == [.newTab])
    }
}
