import Foundation
import Testing
@testable import CraCore

@Suite struct RenamedTabTitleTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1560"))
    func aRenamedPinnedTabShowsThePageOnlyWhenAskedAndAway() {
        #expect(RenamedTabTitle.showsPage(enabled: true, renamed: true, pinned: true, navigatedAway: true))
        #expect(!RenamedTabTitle.showsPage(enabled: false, renamed: true, pinned: true, navigatedAway: true), "off, as in Arc: it keeps its name")
        #expect(!RenamedTabTitle.showsPage(enabled: true, renamed: true, pinned: true, navigatedAway: false), "on its pinned page: its name")
        #expect(!RenamedTabTitle.showsPage(enabled: true, renamed: true, pinned: false, navigatedAway: true), "a Today tab keeps its name")
        #expect(!RenamedTabTitle.showsPage(enabled: true, renamed: false, pinned: true, navigatedAway: true), "no name: the page's title anyway")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1560"))
    func thePageTitleLeavesTheNameOut() {
        var item = SidebarItem.tab("https://github.com/orgs/acme/projects/1", title: "Board view", parent: nil)
        item.title = "Main repo"
        #expect(item.displayTitle == "Main repo")
        #expect(item.pageTitle == "Board view")
        #expect(item.title == "Main repo", "reading the page's title doesn't rename the tab")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1560"))
    func theSettingIsOffUnlessChosenAndKept() throws {
        #expect(AppSettings().renamedPinnedTabsShowPage == false, "Arc keeps a renamed pinned tab's name")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.renamedPinnedTabsShowPage == false, "a settings.json from before the setting keeps Arc's way")
        var on = AppSettings()
        on.renamedPinnedTabsShowPage = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).renamedPinnedTabsShowPage)
    }
}
