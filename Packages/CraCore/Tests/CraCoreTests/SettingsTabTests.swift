import CraCore
import Testing

/// Settings' tabs and pages, after Pacct's mockups (Discord #general, 11 Dec 2026): his nine tabs with General back
/// for the big choices (Victor, 11 Dec 2026), and the four that hold many settings split into pages listed down the
/// left. Until then they were Arc 1.172.2's eight tabs (Account,
/// General, Profiles, Max, Links, Shortcuts, Icon, Advanced) with Agents, Privacy and Extensions.
struct SettingsTabTests {
    @Test func pacctsTabsInHisOrder() {
        #expect(SettingsTab.allCases == [.sync, .general, .profiles, .design, .tabs, .ai, .shortcuts, .system, .privacy, .extensions])
        #expect(SettingsTab.allCases.map(\.title) == ["Cra", "General", "Profiles", "Design", "Tabs & Links", "AI", "Shortcuts", "System", "Privacy", "Extensions"])
        #expect(SettingsTab.first == .sync, "Cra has no account: the member card and sync take the first place")
    }

    @Test func theTabsThatHoldManySettingsHavePages() {
        #expect(SettingsTab.design.pages == [.addressBar, .sidebar, .pages, .appIcon, .commandBar])
        #expect(SettingsTab.tabs.pages == [.previews, .behavior, .newTabs, .views, .containers])
        #expect(SettingsTab.ai.pages == [.max, .agents])
        #expect(SettingsTab.system.pages == [.about, .environment, .reports])
        for tab in [SettingsTab.sync, .general, .profiles, .shortcuts, .privacy, .extensions] { #expect(tab.pages.isEmpty, "\(tab)") }
        #expect(SettingsPage.allCases.allSatisfy { $0.tab.pages.contains($0) })
        #expect(Set(SettingsPage.allCases.map(\.title)).count == SettingsPage.allCases.count)
    }

    /// A tab with pages opens on its first; a page names its tab.
    @Test func aPlaceIsATabAndItsPage() {
        #expect(SettingsPlace(.design) == SettingsPlace(.addressBar))
        #expect(SettingsPlace(.profiles).page == nil)
        #expect(SettingsPlace(.agents).tab == .ai)
        #expect(SettingsPlace(.design, page: .agents) == SettingsPlace(.design), "a page of another tab isn't taken")
        #expect(SettingsPlace(.sidebar).name == "design/sidebar")
        #expect(SettingsPlace(.privacy).name == "privacy")
    }

    /// `cra://debug?settingsPane=` takes a tab, a page or both, and the names Settings had before still open what
    /// holds their rows now.
    @Test func paneNamesOpenAPlace() {
        #expect(SettingsPlace(pane: "design") == SettingsPlace(.addressBar))
        #expect(SettingsPlace(pane: "sidebar") == SettingsPlace(.sidebar))
        #expect(SettingsPlace(pane: "system/reports") == SettingsPlace(.reports))
        #expect(SettingsPlace(pane: "design/reports") == nil, "a page of another tab")
        #expect(SettingsPlace(pane: "sync") == SettingsPlace(.sync), "links and scenarios still name it sync")
        #expect(SettingsPlace(pane: "general") == SettingsPlace(.general))
        #expect(SettingsPlace(pane: "advanced") == SettingsPlace(.about))
        #expect(SettingsPlace(pane: "performance") == SettingsPlace(.reports))
        #expect(SettingsPlace(pane: "links") == SettingsPlace(.views))
        #expect(SettingsPlace(pane: "icon") == SettingsPlace(.appIcon))
        #expect(SettingsPlace(pane: "max") == SettingsPlace(.max))
        #expect(SettingsPlace(pane: "agents") == SettingsPlace(.agents))
        #expect(SettingsPlace(pane: "mcp") == SettingsPlace(.agents), "what docs and agents call it")
        #expect(SettingsPlace(pane: "plugins") == SettingsPlace(.extensions))
        #expect(SettingsPlace(pane: "tabs") == SettingsPlace(.previews))
        #expect(SettingsPlace(pane: "nonsense") == nil)
    }

    /// The eleven panes of the sidebar window Settings once was, and Arc's tab names, all still open something.
    @Test func eachOldPaneNameIsKnown() {
        for name in ["general", "tabs", "links", "max", "privacy", "profiles", "extensions", "plugins", "shortcuts",
                     "performance", "advanced", "icon", "agents", "mcp"] {
            #expect(SettingsPlace(pane: name) != nil, "\(name)")
        }
    }

    @Test func theFirstTabCarriesTheUsersFirstNameAsArcsDoes() {
        #expect(SettingsTab.sync.title(fullName: "Victor Kildahl Petersen") == "Victor")
        #expect(SettingsTab.sync.title(fullName: "  Ada  ") == "Ada")
        #expect(SettingsTab.sync.title(fullName: "") == "Cra", "macOS has no name: the app's")
        #expect(SettingsTab.sync.title == "Cra")
        #expect(SettingsTab.design.title(fullName: "Victor") == "Design", "the other tabs keep their names")
    }

    /// Discussion #1585: a name chosen for the member card is the one the first tab and the window's title use
    /// too, so a screenshot of any Settings page doesn't show the macOS name the card was renamed to hide.
    /// Japanese names are often one word ("山田太郎"), so the first word of macOS's is the whole name.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1585"))
    func theFirstTabTakesTheNameChosenForTheCard() {
        var settings = AppSettings()
        #expect(settings.memberFullName(macName: "山田太郎") == "山田太郎", "nothing chosen: macOS's name")
        #expect(SettingsTab.sync.title(fullName: settings.memberFullName(macName: "山田太郎")) == "山田太郎")
        settings.memberName = "Taro"
        #expect(SettingsTab.sync.title(fullName: settings.memberFullName(macName: "山田太郎")) == "Taro")
        settings.memberName = "Taro Yamada"
        #expect(SettingsTab.sync.title(fullName: settings.memberFullName(macName: "山田太郎")) == "Taro", "the first word, as macOS's")
        settings.memberName = "  "
        #expect(settings.memberFullName(macName: "山田太郎") == "山田太郎", "a blank choice is no choice, as on the card")
        settings.memberName = ""
        #expect(settings.memberFullName(macName: "Ada Lovelace") == "Ada Lovelace")
    }

    /// Every page is in the search index, so each is somewhere a search can go.
    @Test func everyPageHasRowsInTheIndex() {
        for page in SettingsPage.allCases {
            #expect(SettingsIndex.entries.contains { $0.page == page }, "\(page)")
        }
        for tab in SettingsTab.allCases where tab.pages.isEmpty {
            #expect(SettingsIndex.entries.contains { $0.tab == tab && $0.page == nil }, "\(tab)")
        }
    }
}
