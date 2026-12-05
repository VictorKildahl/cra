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
        #expect(SettingsIndex.entries.contains { $0.title == "Fade Today tabs that aren’t loaded" && $0.tab == .general })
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
        #expect(SettingsIndex.entries.contains { $0.title == "Fade pinned tabs that aren’t loaded" && $0.tab == .general })
    }
}
