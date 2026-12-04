import CraCore
import Foundation
import Testing

/// Max ▸ Tidy Group Names (Victor, 3 Dec 2026): a ⌘-click link group named from its tabs by Apple Intelligence.
struct LinkGroupNamesTests {
    let page = LinkGroupNames.Tab(title: "Best toasters of 2026 | Wirecutter", url: "https://www.nytimes.com/wirecutter/toasters")
    let link = LinkGroupNames.Tab(title: "Breville Die-Cast 4-Slice Toaster", url: "https://www.breville.com/toaster")
    let loading = LinkGroupNames.Tab(title: "https://www.amazon.com/dp/B00", url: "https://www.amazon.com/dp/B00")

    @Test func onlyTheNameCraGaveIsTheDefault() {
        for name in ["Group 1", "Group 2", "Group 17"] { #expect(LinkGroupNames.isDefaultName(name), "\(name)") }
        for name: String? in [nil, "", "Group", "Group ", "Group 0", "Group 01", "Group 1a", "group 1", "Group  1", "Recipes", "Group 1 "] {
            #expect(!LinkGroupNames.isDefaultName(name), "\(name ?? "nil")")
        }
    }

    @Test func aTabStillLoadingHasNoTitleYet() {
        #expect(LinkGroupNames.hasTitle(page))
        #expect(!LinkGroupNames.hasTitle(loading), "a page loading shows its address")
        #expect(!LinkGroupNames.hasTitle(.init(title: "  ", url: "https://a.com/x")))
        #expect(!LinkGroupNames.hasTitle(.init(title: "a.com", url: "https://a.com")), "or its site")
    }

    /// Asked once the switch is on, the model can run, and the group still has Cra's name and two titled tabs.
    @Test func asksOnlyForALinkGroupStillCalledWhatCraCalledIt() {
        func asks(enabled: Bool = true, available: Bool = true, linkGroup: Bool = true, title: String? = "Group 1",
                  tabs: [LinkGroupNames.Tab]? = nil) -> Bool {
            LinkGroupNames.asks(enabled: enabled, modelAvailable: available, isLinkGroup: linkGroup, title: title, tabs: tabs ?? [page, link])
        }
        #expect(asks())
        #expect(!asks(enabled: false), "the Max switch off")
        #expect(!asks(available: false), "Apple Intelligence off or unavailable")
        #expect(!asks(linkGroup: false), "a plain folder: someone renamed it, or made it themselves")
        #expect(!asks(title: "Toaster Shopping"), "a name Max gave stays")
        #expect(!asks(title: "Toasters"), "and so does any other name")
        #expect(!asks(tabs: [page, loading]), "the link's title isn't in yet: asked again when it comes")
        #expect(!asks(tabs: [page]), "one tab is no group to name")
        #expect(asks(tabs: [page, loading, link]), "two titled tabs are enough")
    }

    /// The answer goes on only if nothing changed the folder meanwhile.
    @Test func aRenameWhileTheModelThinksWins() {
        #expect(LinkGroupNames.canApply(enabled: true, isLinkGroup: true, title: "Group 1", askedTitle: "Group 1"))
        #expect(!LinkGroupNames.canApply(enabled: true, isLinkGroup: false, title: "Mine", askedTitle: "Group 1"),
                "renamed meanwhile: a plain folder now, with the user's name")
        #expect(!LinkGroupNames.canApply(enabled: true, isLinkGroup: false, title: nil, askedTitle: "Group 1"), "gone or dissolved")
        #expect(!LinkGroupNames.canApply(enabled: false, isLinkGroup: true, title: "Group 1", askedTitle: "Group 1"), "switched off")
        #expect(!LinkGroupNames.canApply(enabled: true, isLinkGroup: true, title: "Group 2", askedTitle: "Group 1"))
    }

    @Test func theAnswerBecomesAFolderName() {
        #expect(LinkGroupNames.name("Toaster Shopping") == "Toaster Shopping")
        #expect(LinkGroupNames.name("  \"Toaster Shopping.\"  ") == "Toaster Shopping")
        #expect(LinkGroupNames.name("**Lisbon Trip**\nThese tabs are about…") == "Lisbon Trip")
        #expect(LinkGroupNames.name("") == nil)
        #expect(LinkGroupNames.name("  ...  ") == nil)
        #expect(LinkGroupNames.name("Group 3") == nil, "another default name tells nothing")
        let long = LinkGroupNames.name(String(repeating: "Toaster ", count: 10))
        #expect(long.map { $0.count <= 32 } == true, "Tidy Tabs' length")
    }

    @Test func thePromptListsTitledTabsWithTheirSites() {
        let prompt = LinkGroupNames.prompt(tabs: [page, loading, link])
        #expect(prompt == "Tabs:\n0: Best toasters of 2026 | Wirecutter (nytimes.com)\n1: Breville Die-Cast 4-Slice Toaster (breville.com)")
        let many = (0..<30).map { LinkGroupNames.Tab(title: "Page \($0)", url: "https://a.com/\($0)") }
        #expect(LinkGroupNames.prompt(tabs: many).split(separator: "\n").count == LinkGroupNames.maximumTabs + 1)
        #expect(LinkGroupNames.instructions(language: "Danish").hasSuffix("in Danish."))
    }

    /// settings.json from before the switch loads with it off; the Max button counts it.
    @Test func theSwitchIsOffUntilTurnedOn() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"tidyTabTitles": true}"#.utf8))
        #expect(!old.tidyGroupNames)
        #expect(!AppSettings().tidyGroupNames)
        var on = AppSettings()
        on.tidyGroupNames = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.tidyGroupNames)
    }

    // MARK: The site's name, without Apple Intelligence (#999, brady-sewall; Victor 4 Dec 2026)

    /// A group ⌘-clicked links make is named after the site they came from: Arc's name for it when it has one, otherwise
    /// the address as people read it, without www.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/999"))
    func aNewGroupIsNamedAfterItsSite() {
        #expect(LinkGroupNames.siteName(url: "https://www.youtube.com/watch?v=abc") == "YouTube")
        #expect(LinkGroupNames.siteName(url: "https://m.youtube.com/") == "YouTube")
        #expect(LinkGroupNames.siteName(url: "https://www.amazon.com/s?k=PIAA+94045") == "Amazon")
        #expect(LinkGroupNames.siteName(url: "https://mail.google.com/mail/u/0/#inbox") == "Gmail", "the most specific of Arc's names")
        #expect(LinkGroupNames.siteName(url: "https://github.com/VictorKildahl/cra") == "GitHub")
        #expect(LinkGroupNames.siteName(url: "https://www.nytimes.com/wirecutter/toasters") == "nytimes.com")
        #expect(LinkGroupNames.siteName(url: "https://news.bbc.co.uk/sport") == "bbc.co.uk", "a country's second level kept")
        #expect(LinkGroupNames.siteName(url: "https://WWW.Example-Shop.DE./x") == "example-shop.de")
        #expect(LinkGroupNames.siteName(url: "http://xn--90afbaegsvtbbvj3lm.xn--p1ai/") == "мысдобройодежды.рф")
        #expect(LinkGroupNames.newGroupName(sourceURL: "https://www.youtube.com/", otherwise: "Group 3") == "YouTube")
    }

    /// A page that isn't a site keeps Dia's "Group N".
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/999"))
    func aPageWithoutASiteKeepsGroupN() {
        for url in [nil, "", "about:blank", "file:///Users/me/a.html", "cra://settings", "chrome://extensions",
                    "http://127.0.0.1:8080/page", "http://[::1]:3000/", "http://localhost:3000/", "http://printer/",
                    "https://source.example/", "https://www.example.com/", "https://app.test/", "https://x.invalid/",
                    "http://dev.localhost:8080/", "data:text/html,hi"] {
            #expect(LinkGroupNames.siteName(url: url) == nil, "\(url ?? "nil")")
            #expect(LinkGroupNames.newGroupName(sourceURL: url, otherwise: "Group 1") == "Group 1")
        }
    }

    /// Max may still replace the site's name, as it replaces "Group N"; not a name someone else gave.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/999"))
    func maxStillNamesAGroupCalledAfterItsSite() {
        let sites = LinkGroupNames.siteNames(urls: [page.url, link.url, nil, "http://127.0.0.1/"])
        #expect(sites == ["nytimes.com", "breville.com"])
        #expect(LinkGroupNames.isCraName("nytimes.com", siteNames: sites))
        #expect(LinkGroupNames.isCraName("Group 2", siteNames: sites))
        #expect(!LinkGroupNames.isCraName("Toaster Shopping", siteNames: sites), "Max's own name stays")
        #expect(!LinkGroupNames.isCraName("YouTube", siteNames: sites), "another site's name isn't this group's")
        #expect(LinkGroupNames.asks(enabled: true, modelAvailable: true, isLinkGroup: true, title: "nytimes.com",
                                    tabs: [page, link], siteNames: sites))
        #expect(!LinkGroupNames.asks(enabled: true, modelAvailable: true, isLinkGroup: true, title: "Toaster Shopping",
                                     tabs: [page, link], siteNames: sites))
        #expect(LinkGroupNames.canApply(enabled: true, isLinkGroup: true, title: "nytimes.com", askedTitle: "nytimes.com",
                                        siteNames: sites))
        #expect(!LinkGroupNames.canApply(enabled: true, isLinkGroup: true, title: "Toasters", askedTitle: "nytimes.com",
                                         siteNames: sites), "renamed while the model thought")
    }
}
