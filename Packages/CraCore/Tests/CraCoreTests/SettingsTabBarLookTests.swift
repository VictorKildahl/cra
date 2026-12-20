import CraCore
import Foundation
import Testing

struct SettingsTabBarLookTests {
    /// GitHub #2158: on macOS 27 Arc's Settings tabs are the system toolbar's, a lighter bar over the page and the chosen
    /// tab on Liquid Glass (ikoshura on 27.3); on 26 they are the outlined pill on the page's colour (Arc 1.178.2 on 26.7).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2158"))
    func macOS27DrawsTheToolbarLookAndOlderReleasesKeepTheOutlinedPill() {
        for major in [14, 15, 26] {
            #expect(SettingsTabBarLook.forMacOS(major: major) == .outlined)
        }
        for major in [27, 28] {
            let look = SettingsTabBarLook.forMacOS(major: major)
            #expect(look.glassPill)
            // Arc's Dark bar, 41 over a 33 page: white at 3.6 % lands on 41.
            let page = 33.0, bar = page + look.barLiftDark * (255 - page)
            #expect(abs(bar - 41) < 0.5)
            // Its pill, 68 over that bar, and the rim's 82 at the top edge.
            let pill = 41 + look.pillFillDark * (255 - 41)
            #expect(abs(pill - 68) < 0.5)
            #expect(abs(pill + look.pillRimDark * (255 - pill) - 82) < 0.5)
        }
        #expect(!SettingsTabBarLook.outlined.glassPill)
        #expect(SettingsTabBarLook.outlined.barLiftDark == 0 && SettingsTabBarLook.outlined.barShadeLight == 0)
    }
}
