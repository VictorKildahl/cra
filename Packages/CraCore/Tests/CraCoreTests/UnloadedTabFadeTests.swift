import Foundation
import Testing
@testable import CraCore

/// Settings ▸ General ▸ "Fade pinned tabs that aren’t loaded" (Cra's own, not in Arc; asked on X, Victor 2 Dec 2026).
struct UnloadedTabFadeTests {
    /// On: only a pinned tab with no live page that isn't open fades. Off, as in Arc, nothing does.
    @Test func onlyAPinnedTabWithNoLivePageFades() {
        let faded = UnloadedTabFade.opacity
        #expect(faded < 1 && faded > 0)
        #expect(UnloadedTabFade.opacity(enabled: true, pinned: true, awake: false, selected: false) == faded,
                "a pinned tab never loaded, or put to sleep, fades")
        #expect(UnloadedTabFade.opacity(enabled: true, pinned: true, awake: true, selected: false) == 1, "a loaded pinned tab doesn't")
        #expect(UnloadedTabFade.opacity(enabled: true, pinned: true, awake: false, selected: true) == 1,
                "the open tab doesn't, though its page is still on its way")
        #expect(UnloadedTabFade.opacity(enabled: true, pinned: false, awake: false, selected: false) == 1, "Today's tabs don't")
        for pinned in [false, true] {
            for awake in [false, true] {
                for selected in [false, true] {
                    #expect(UnloadedTabFade.opacity(enabled: false, pinned: pinned, awake: awake, selected: selected) == 1,
                            "off, as in Arc, every row is drawn whole")
                }
            }
        }
    }

    /// "Fade Today tabs that aren’t loaded" (asked on X by @NandiyaLive, Victor 5 Dec 2026): on, a Today tab with no live
    /// page that isn't open fades, the same way. Each switch fades only its own section's rows.
    @Test func todaysSwitchFadesOnlyTodaysTabs() {
        let faded = UnloadedTabFade.opacity
        #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: true, pinned: false, awake: false, selected: false) == faded,
                "a Today tab never loaded, or put to sleep, fades")
        #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: true, pinned: false, awake: true, selected: false) == 1,
                "a loaded one doesn't")
        #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: true, pinned: false, awake: false, selected: true) == 1,
                "the open one doesn't")
        #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: true, pinned: true, awake: false, selected: false) == 1,
                "Today's switch leaves pinned tabs alone")
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: false, pinned: false, awake: false, selected: false) == 1,
                "the pinned switch leaves Today's tabs alone, as it did")
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: true, pinned: true, awake: false, selected: false) == faded)
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: true, pinned: false, awake: false, selected: false) == faded)
        for pinned in [false, true] {
            for awake in [false, true] {
                for selected in [false, true] {
                    #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: false, pinned: pinned, awake: awake, selected: selected)
                            == UnloadedTabFade.opacity(enabled: true, pinned: pinned, awake: awake, selected: selected),
                            "the pinned switch alone draws every row as before")
                    #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: false, pinned: pinned, awake: awake, selected: selected) == 1,
                            "both off, as in Arc, every row is drawn whole")
                }
            }
        }
    }

    /// Off by default (Arc), kept, reported like every switch, and found by Settings search.
    @Test func fadeUnloadedTodayTabsIsOffByDefaultAndSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{\"fadeUnloadedPinnedTabs\": true}".utf8))
        #expect(older.fadeUnloadedPinnedTabs && !older.fadeUnloadedTodayTabs, "turning on the pinned fade never fades Today")
        #expect(!AppSettings().fadeUnloadedTodayTabs)
        var on = AppSettings()
        on.fadeUnloadedTodayTabs = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).fadeUnloadedTodayTabs)
        #expect(UsageStats.reportedSettings.contains("fadeUnloadedTodayTabs"))
        #expect(SettingsIndex.entries.contains { $0.title == "Fade tabs that aren’t loaded" && $0.page == .behavior })
    }

    /// Off by default (Arc), kept, reported like every switch, and found by Settings search.
    @Test func fadeUnloadedPinnedTabsIsOffByDefaultAndSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.fadeUnloadedPinnedTabs)
        #expect(!AppSettings().fadeUnloadedPinnedTabs)
        var on = AppSettings()
        on.fadeUnloadedPinnedTabs = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).fadeUnloadedPinnedTabs)
        #expect(UsageStats.reportedSettings.contains("fadeUnloadedPinnedTabs"))
        #expect(SettingsIndex.entries.contains { $0.title == "Fade tabs that aren’t loaded" && $0.page == .behavior })
    }

    /// "Fade tabs that aren’t loaded" ▸ Favorites (asked in #1715, Victor 15 Dec 2026): a favorite with no live page that
    /// isn't open draws its icon faded, on its own switch, as the tab rows do on theirs.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1715"))
    func aFavoriteWithNoLivePageFadesOnItsOwnSwitch() throws {
        let faded = UnloadedTabFade.opacity
        #expect(UnloadedTabFade.favoriteOpacity(fadeFavorites: true, awake: false, selected: false) == faded,
                "a favorite never loaded, or put to sleep, fades")
        #expect(UnloadedTabFade.favoriteOpacity(fadeFavorites: true, awake: true, selected: false) == 1, "a loaded one doesn't")
        #expect(UnloadedTabFade.favoriteOpacity(fadeFavorites: true, awake: false, selected: true) == 1,
                "the open one doesn't, though its page is still on its way")
        for awake in [false, true] {
            for selected in [false, true] {
                #expect(UnloadedTabFade.favoriteOpacity(fadeFavorites: false, awake: awake, selected: selected) == 1,
                        "off, as in Arc, every favorite is drawn whole")
            }
        }
        let older = try JSONDecoder().decode(AppSettings.self,
                                             from: Data("{\"fadeUnloadedPinnedTabs\": true, \"fadeUnloadedTodayTabs\": true}".utf8))
        #expect(!older.fadeUnloadedFavorites, "the tab switches someone turned on never fade their favorites")
        #expect(!AppSettings().fadeUnloadedFavorites)
        var on = AppSettings()
        on.fadeUnloadedFavorites = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).fadeUnloadedFavorites)
        #expect(UsageStats.reportedSettings.contains("fadeUnloadedFavorites"))
    }

    /// #2233 asked for unloaded tabs to show see-through, as a Zen mod draws them: Cra has it on its switches, pinned,
    /// Today and Favorites, a row without a live page at half opacity and the open one whole.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2233"))
    func unloadedTabsShowSeeThroughOnTheirSwitches() {
        #expect(UnloadedTabFade.opacity == 0.5)
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: false, pinned: true, awake: false, selected: false) == 0.5)
        #expect(UnloadedTabFade.opacity(fadePinned: false, fadeToday: true, pinned: false, awake: false, selected: false) == 0.5)
        #expect(UnloadedTabFade.favoriteOpacity(fadeFavorites: true, awake: false, selected: false) == 0.5)
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: true, pinned: true, awake: true, selected: false) == 1)
        #expect(UnloadedTabFade.opacity(fadePinned: true, fadeToday: true, pinned: false, awake: false, selected: true) == 1)
    }

    /// #2233 (Victor, 21 Dec 2026): a folder whose tabs are all unloaded fades too, under the same switch as its tabs
    /// (Pinned or Today, where the folder is). A tab in it with a live page, or the open one, keeps it whole, and so does
    /// a folder with no tabs.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2233"))
    func aFolderWhoseTabsAreAllUnloadedFadesOnItsSectionsSwitch() {
        let faded = UnloadedTabFade.opacity
        let asleep = [(awake: false, selected: false), (awake: false, selected: false)]
        #expect(UnloadedTabFade.folderOpacity(fadePinned: true, fadeToday: false, pinned: true, tabs: asleep) == faded)
        #expect(UnloadedTabFade.folderOpacity(fadePinned: false, fadeToday: true, pinned: false, tabs: asleep) == faded)
        #expect(UnloadedTabFade.folderOpacity(fadePinned: true, fadeToday: false, pinned: true,
                                              tabs: [(awake: true, selected: false), (awake: false, selected: false)]) == 1,
                "one live page keeps the folder whole")
        #expect(UnloadedTabFade.folderOpacity(fadePinned: true, fadeToday: false, pinned: true,
                                              tabs: [(awake: false, selected: true), (awake: false, selected: false)]) == 1,
                "the open tab keeps it whole while its page loads")
        #expect(UnloadedTabFade.folderOpacity(fadePinned: true, fadeToday: true, pinned: true, tabs: []) == 1, "an empty folder stays whole")
        #expect(UnloadedTabFade.folderOpacity(fadePinned: false, fadeToday: true, pinned: true, tabs: asleep) == 1,
                "Today's switch leaves pinned folders alone")
        #expect(UnloadedTabFade.folderOpacity(fadePinned: true, fadeToday: false, pinned: false, tabs: asleep) == 1,
                "the pinned switch leaves Today's folders alone")
        #expect(UnloadedTabFade.folderOpacity(fadePinned: false, fadeToday: false, pinned: true, tabs: asleep) == 1,
                "both off, as in Arc, every folder is drawn whole")
    }

    /// #2549 (c0nfsd): a pinned split none of whose pages was loaded stayed whole next to faded tabs.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2549"))
    func eachPaneOfASplitFadesLikeATabAndItsNameLikeAFolder() {
        let faded = UnloadedTabFade.opacity
        func split(_ fadePinned: Bool, _ fadeToday: Bool, pinned: Bool, selected: Bool = false, _ awake: [Bool]) -> [Double] {
            let o = UnloadedTabFade.splitOpacity(fadePinned: fadePinned, fadeToday: fadeToday, pinned: pinned, selected: selected, awake: awake)
            return o.panes + [o.name]
        }
        #expect(split(true, false, pinned: true, [false, false]) == [faded, faded, faded])
        #expect(split(false, true, pinned: false, [false, false]) == [faded, faded, faded])
        #expect(split(true, false, pinned: true, [true, false]) == [1, faded, 1], "a loaded pane is whole, and so is the split's name")
        #expect(split(true, false, pinned: true, [true, true]) == [1, 1, 1])
        #expect(split(true, false, pinned: true, selected: true, [false, false]) == [1, 1, 1], "the open split is whole while its pages load")
        #expect(split(false, true, pinned: true, [false, false]) == [1, 1, 1], "Today's switch leaves pinned splits alone")
        #expect(split(true, false, pinned: false, [false, false]) == [1, 1, 1], "the pinned switch leaves Today's splits alone")
        #expect(split(false, false, pinned: true, [false, false]) == [1, 1, 1], "both off, as in Arc, every split is drawn whole")
    }
}
