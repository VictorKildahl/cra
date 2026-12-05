import CraCore
import Testing

/// Visits from the app's buttons showed up as "Direct / None" on the site's analytics.
struct SiteLinksTests {
    @Test func tagsSiteLinksWithTheButton() {
        #expect(SiteLinks.tagged("https://crabrowser.app/release-notes", from: .whatsNew)
            == "https://crabrowser.app/release-notes?utm_source=cra-app&utm_campaign=whats-new")
        #expect(SiteLinks.tagged("https://www.crabrowser.app/help", from: .helpMenu)
            == "https://www.crabrowser.app/help?utm_source=cra-app&utm_campaign=help-menu")
    }

    @Test func keepsOtherParametersAndTheFragment() {
        #expect(SiteLinks.tagged("https://crabrowser.app/help/protected-media?x=1#spotify", from: .protectedMedia)
            == "https://crabrowser.app/help/protected-media?x=1&utm_source=cra-app&utm_campaign=protected-media#spotify")
    }

    @Test func replacesATagAlreadyThere() {
        #expect(SiteLinks.tagged("https://crabrowser.app/?utm_campaign=old&utm_source=x", from: .helpMenu)
            == "https://crabrowser.app/?utm_source=cra-app&utm_campaign=help-menu")
    }

    @Test(arguments: ["https://github.com/VictorKildahl/cra/issues", "http://crabrowser.app/help",
                      "https://crabrowser.app.evil.example/", "https://evilcrabrowser.app/", "not a url"])
    func leavesEverythingElseAlone(url: String) {
        #expect(SiteLinks.tagged(url, from: .helpMenu) == url)
    }
}

/// Help's links, in their order: the Cra Discord joins them after Report an Issue….
struct HelpMenuLinksTests {
    @Test func listsTheLinksInOrderWithReleaseNotesAsACommand() {
        #expect(HelpMenuLinks.all.map(\.title)
            == ["Cra Help", "Release Notes", "Report an Issue…", "Join the Cra Discord…", "Star Cra on GitHub",
               "Support Cra…"])
        #expect(HelpMenuLinks.all.first { $0.title == "Release Notes" }?.url == nil)
    }

    @Test func discordOpensTheServersPermanentInvite() {
        #expect(HelpMenuLinks.discord == "https://discord.gg/nQMSBTgFRy")
        #expect(HelpMenuLinks.all.first { $0.title == "Join the Cra Discord…" }?.url == HelpMenuLinks.discord)
    }

    @Test func siteLinksCarryTheHelpMenuTagAndOthersDont() {
        let urls = HelpMenuLinks.all.compactMap(\.url)
        #expect(urls.contains("https://crabrowser.app/help?utm_source=cra-app&utm_campaign=help-menu"))
        #expect(urls.contains("https://crabrowser.app/support?utm_source=cra-app&utm_campaign=help-menu"))
        #expect(urls.contains("https://crabrowser.app/go/star?utm_source=cra-app&utm_campaign=help-menu"))
        #expect(urls.contains("https://github.com/VictorKildahl/cra/issues"))
    }
}
