import CraCore
import Foundation
import Testing

/// GitHub #139: Arc 1.171's close buttons, as recorded in an offline Arc.
struct SidebarCloseTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/139"))
    func tabRows() {
        let open = SidebarClose.tab(pinned: true, current: true, navigatedAway: false, peeked: false)
        #expect(open.minus && open.help == "Close and Keep Pinned (⌘W)")
        let away = SidebarClose.tab(pinned: true, current: false, navigatedAway: true, peeked: false)
        #expect(away.minus && away.help == "Close and Keep Pinned", "away from its page, in the background")
        let peeked = SidebarClose.tab(pinned: true, current: false, navigatedAway: false, peeked: true)
        #expect(peeked.minus, "shown under a closed folder")
        let resting = SidebarClose.tab(pinned: true, current: false, navigatedAway: false, peeked: false)
        #expect(!resting.minus && resting.help == "Archive this tab", "loaded or not, on its own page")
        #expect(SidebarClose.tab(pinned: false, current: true, navigatedAway: false, peeked: false).help == "Archive this tab (⌘W)")
        #expect(SidebarClose.tab(pinned: false, current: false, navigatedAway: true, peeked: true).help == "Archive this tab")
    }

    /// #1445 asked for a minus on a pinned tab that is loaded but not the open one. Arc 1.171 draws an ✕ there, which
    /// archives it, and Cra keeps Arc's (Victor, 9 Dec 2026): only the open tab, one away from its pinned page or one
    /// under a closed folder gets the minus.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1445"))
    func loadedBackgroundPinnedTabArchives() {
        let loaded = SidebarClose.tab(pinned: true, current: false, navigatedAway: false, peeked: false)
        #expect(loaded == .init(action: .archive, help: "Archive this tab"))
        #expect(!loaded.minus)
        #expect(SidebarClose.tab(pinned: true, current: true, navigatedAway: false, peeked: false).minus, "the open one")
        #expect(SidebarClose.tab(pinned: true, current: false, navigatedAway: true, peeked: false).minus, "away from its page")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/139"))
    func splitRows() {
        #expect(SidebarClose.split(pinned: true, current: true) == .row(.init(action: .keep, help: "Close this item (⌘W)")))
        #expect(SidebarClose.split(pinned: true, current: false) == .row(.init(action: .archive, help: "Archive this item")))
        #expect(SidebarClose.split(pinned: false, current: false) == .row(.init(action: .archive, help: "Archive this item")))
        #expect(SidebarClose.split(pinned: false, current: true) == .perPane(.init(action: .archive, help: "Archive this item")))
    }

    /// #1539 (casey, Discord): with ⌥ held, an open split's pane button is Arc's separate button, not its ✕.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1539"))
    func optionSeparatesPane() {
        guard case .perPane(let close) = SidebarClose.split(pinned: false, current: true) else {
            Issue.record("an open Today split has a button in every pane"); return
        }
        #expect(SidebarClose.splitPane(close, option: false) == .close(close))
        #expect(SidebarClose.splitPane(close, option: true) == .separate)
        #expect(SidebarClose.PaneButton.separate.help == "Separate from Split View")
        #expect(SidebarClose.PaneButton.close(close).help == "Archive this item")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/139"))
    func commandW() {
        #expect(SidebarClose.commandW(anyToday: true) == .archive)
        #expect(SidebarClose.commandW(anyToday: false) == .keep)
    }

    /// "Remove button on pinned tabs" off takes the ✕ off pinned rows only; the minus and a Today tab's ✕ stay.
    @Test func removeButtonOffHidesOnlyPinnedCrosses() throws {
        for current in [false, true] {
            for pinned in [false, true] {
                let button = SidebarClose.tab(pinned: pinned, current: current, navigatedAway: false, peeked: false)
                #expect(SidebarClose.hides(button, pinned: pinned, removeButton: false) == (pinned && !current))
                #expect(!SidebarClose.hides(button, pinned: pinned, removeButton: true))
            }
        }
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).removeButtonOnPinnedTabs, "on, as in Arc")
        var off = AppSettings()
        off.removeButtonOnPinnedTabs = false
        #expect(try !JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).removeButtonOnPinnedTabs)
    }
}
