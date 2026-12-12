import Foundation
import Testing
@testable import CraCore

/// Settings ▸ General ▸ Address bar ▸ "Show suggestions under the toolbar’s address" (Cra's own, not in Arc: Zen's and
/// Chrome's address bar, asked on X by @NandiyaLive, Victor 5 Dec 2026).
struct ToolbarAddressSuggestionsTests {
    /// On, ⌘L and a click on the toolbar's address edit it where it is, with the suggestions dropping under it, on every
    /// bar. Off, only the developer bar's ⌘L does, as in Arc, and ordinary sites keep the centred bar. A new tab, or a
    /// window whose toolbar isn't on screen, opens the centred bar either way.
    @Test func theToolbarsAddressDropsItsSuggestionsWhenTurnedOn() {
        #expect(ToolbarAddressPanel.opens(editingURL: true, barShown: true, developer: false, enabled: true))
        #expect(!ToolbarAddressPanel.opens(editingURL: true, barShown: true, developer: false, enabled: false), "off: Arc's centred bar")
        #expect(ToolbarAddressPanel.opens(editingURL: true, barShown: true, developer: true, enabled: false),
                "the developer bar's ⌘L, as in Arc (DeveloperBarPanel)")
        #expect(!ToolbarAddressPanel.opens(editingURL: false, barShown: true, developer: false, enabled: true), "⌘T: a new tab")
        #expect(!ToolbarAddressPanel.opens(editingURL: true, barShown: false, developer: false, enabled: true), "no toolbar on screen")
    }

    /// The panel's field row is the bar's own height, so the address doesn't move as it becomes editable: 32 pt for the
    /// toolbar, 40 for the developer bar, then the rows as the developer panel hangs them.
    @Test func theFieldRowIsTheBarsHeight() {
        #expect(ToolbarAddressPanel.height(rows: 0, barHeight: 32) == 32)
        #expect(ToolbarAddressPanel.height(rows: 5, barHeight: 40) == DeveloperBarPanel.height(rows: 5), "the developer panel's, 303.5 pt")
        #expect(ToolbarAddressPanel.height(rows: 5, barHeight: 32) == DeveloperBarPanel.height(rows: 5) - 8)
    }

    /// On, a click on the toolbar's address goes to the panel, also where "Edit the address in place" is on (the panel edits
    /// in place too, and lists suggestions) and on the developer bar. Off, nothing changes.
    @Test func aClickOnTheToolbarAddressOpensThePanel() {
        for developer in [false, true] {
            for editInPlace in [false, true] {
                #expect(SidebarAddressEdit.toolbarClick(developer: developer, editInPlace: editInPlace, suggestionsUnder: true,
                                                        hasTab: true) == .commandBarEditURL)
                #expect(SidebarAddressEdit.toolbarClick(developer: developer, editInPlace: editInPlace, suggestionsUnder: false, hasTab: true)
                        == SidebarAddressEdit.toolbarClick(developer: developer, editInPlace: editInPlace, hasTab: true))
            }
        }
        #expect(SidebarAddressEdit.toolbarClick(developer: false, editInPlace: false, suggestionsUnder: true, hasTab: false) == .commandBarNewTab)
    }

    /// Off by default (Arc), saved, reported, and found by Settings search.
    @Test func suggestionsUnderToolbarAddressIsOffByDefaultAndSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.suggestionsUnderToolbarAddress)
        #expect(!AppSettings().suggestionsUnderToolbarAddress)
        var on = AppSettings()
        on.suggestionsUnderToolbarAddress = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).suggestionsUnderToolbarAddress)
        #expect(UsageStats.reportedSettings.contains("suggestionsUnderToolbarAddress"))
        #expect(SettingsIndex.entries.contains { $0.title == "Show suggestions under the toolbar’s address" && $0.page == .addressBar })
    }
}
