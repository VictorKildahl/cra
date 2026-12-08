import Foundation
import Testing
import CraCore

@Suite struct SidebarPlayerCardsTests {
    /// On, as Arc's: tabs in the window's panes and in Picture in Picture have no card, the rest keep their order.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1317"))
    func onShowsTabsOutOfSight() {
        #expect(SidebarPlayerCards.shown([1, 2, 3, 4], onScreen: [2], pictureInPicture: [4], playerOn: true) == [1, 3])
    }

    /// Off: no card at all, a paused video left behind or a tab in Picture in Picture alike.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1317"))
    func offShowsNone() {
        #expect(SidebarPlayerCards.shown([1, 2, 3], onScreen: [], pictureInPicture: [3], playerOn: false).isEmpty)
    }

    /// The setting is on for settings saved before it, and an off switch comes back off.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1317"))
    func settingDefaultsOnAndRoundTrips() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"nowPlayingStyle": "island"}"#.utf8))
        #expect(old.sidebarPlayer)
        var s = AppSettings()
        #expect(s.sidebarPlayer)
        s.sidebarPlayer = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(!back.sidebarPlayer)
    }
}
