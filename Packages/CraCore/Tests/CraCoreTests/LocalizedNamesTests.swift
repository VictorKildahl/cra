import CoreText
import CraCore
import Foundation
import Testing

/// The second part of shiroemons' list (Discussion #240): names Cra gives, labels and VoiceOver's words that stayed in
/// English whatever Cra's language.
struct LocalizedNamesTests {
    private func catalog(_ language: String) throws -> L10nCatalog {
        let folder = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../resources/l10n").standardized
        let catalog = L10nCatalog.load(language: language, from: folder)
        try #require(catalog.language == language)
        return catalog
    }

    /// The fade menu's button joined "Pinned" and "Today", texts that also stand for one tab and for a date, so French
    /// read "Épinglé et Aujourd’hui". A language without the whole text keeps the joined one.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func twoKindsOfFadedTabsAreOneText() throws {
        func titles() -> [String] {
            [[.favorites, .pinned], [.favorites, .today], [.pinned, .today]].map { UnloadedTabFadeChoice($0).title }
        }
        #expect(titles() == ["Favorites and Pinned", "Favorites and Today", "Pinned and Today"])
        L10n.using(try catalog("fr")) {
            #expect(titles() == ["Favoris et onglets épinglés", "Favoris et onglets non épinglés", "Onglets épinglés et non épinglés"])
        }
        L10n.using(L10nCatalog(language: "ru", strings: ["Pinned": "Закреплённые", "Today": "Сегодня", "%@ and %@": "%@ и %@"])) {
            #expect(UnloadedTabFadeChoice([.pinned, .today]).title == "Закреплённые и Сегодня")
        }
    }

    /// The list of pages down the left of Settings has room for 126 pt of text (`SettingsPageButton`), drawn at 13 pt and
    /// down to 80 % of it. French showed "Barre de comman…" and "Icône de l’applica…".
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func everyLanguagesSettingsPagesFitTheirList() throws {
        let folder = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../resources/l10n").standardized
        let font = try #require(CTFontCreateUIFontForLanguage(.system, 13 * 0.8, nil))
        let languages = L10nLaunch.shipped(in: folder, platform: "mac")
        #expect(languages.contains("fr"))
        for language in languages {
            L10n.using(try catalog(language)) {
                for page in SettingsPage.allCases {
                    let text = CFAttributedStringCreate(nil, page.title as CFString, [kCTFontAttributeName: font] as CFDictionary)!
                    let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
                    #expect(width <= 126, "\(language): \(page.title) is \(width) pt wide")
                }
            }
        }
    }

    /// The iPhone's share guide draws the share sheet's Apps list, which holds the iPhone's own apps. It shared its key
    /// with the Mac's list of installed sites, « Applications web » in French.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func theShareGuidesAppsAreTheIPhonesApps() throws {
        #expect(MobileSyncIntro.appsListTitle == "Apps")
        L10n.using(try catalog("fr")) {
            #expect(L10n.tr("Apps") == "Applications web")
            #expect(MobileSyncIntro.appsListTitle == "Apps")
        }
        L10n.using(L10nCatalog(language: "ru", strings: ["Apps": "Приложения"])) {
            #expect(MobileSyncIntro.appsListTitle == "Приложения")
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func namesCraGivesAreInItsLanguage() {
        L10n.using(L10nCatalog(language: "tr", strings: ["My Boost": "Boost’um", "Default": "Varsayılan"])) {
            var first = Boost(host: "a.com", name: Boost.newName(forHost: "a.com", in: []))
            #expect(first.name == "Boost’um")
            #expect(Boost.newName(forHost: "a.com", in: [first]) == "Boost’um 2")
            // One made while Cra was in English doesn't take the translated name.
            first.name = "My Boost"
            #expect(Boost.newName(forHost: "a.com", in: [first]) == "Boost’um")
            #expect(ProfileNames.name(of: nil, profiles: [], defaultProfileName: nil) == "Varsayılan")
            // Its own shown name is no rename, so the file keeps none and the name follows Cra's language.
            #expect(ProfileNames.stored(defaultProfileName: "Varsayılan") == nil)
            #expect(ProfileNames.stored(defaultProfileName: "Default") == "Default")
        }
        #expect(ProfileNames.name(of: nil, profiles: [], defaultProfileName: nil) == "Default")
        #expect(ProfileNames.stored(defaultProfileName: "Default") == nil)
        #expect(Boost.newName(forHost: "a.com", in: [Boost(host: "a.com")]) == "My Boost 2")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aDraggedStackAndAHandedOffPageAreInCrasLanguage() {
        let titles = "BCDEFGHIJKLM".map(String.init)
        L10n.using(L10nCatalog(language: "tr", strings: [
            "%@ and %@ more": "%@ ve %@ tane daha", "this page": "bu sayfa", "Agent": "Aracı",
            "%@ earlier (not isolated for sensitive passwords)": "Az önce %@ (önemli parolalar için yalıtılmış değil)",
            "%@ needs a hand": "%@ yardım istiyor",
        ])) {
            #expect(SidebarDragGap.stackTitle(titles) == "B ve 11 tane daha")
            let shown = MCPHandoffBanner.presentation(agentName: "", url: nil, reason: nil, waiterState: .disconnected)
            #expect(shown.fullText == "bu sayfa — Az önce Aracı (önemli parolalar için yalıtılmış değil)")
            #expect(MCPHandoffBanner.sidebarCardText(agentName: "Claude", url: nil, reason: nil) == "bu sayfa — Claude yardım istiyor")
        }
        let english = MCPHandoffBanner.presentation(agentName: "", url: nil, reason: nil, waiterState: .disconnected)
        #expect(english.fullText == "this page — Agent earlier (not isolated for sensitive passwords)")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func buttonsAndVoiceOversNamesAreInCrasLanguage() {
        typealias Choice = ProtectedVideoPrompt.Choice
        typealias Action = SidebarRowAccessibility.FolderAction
        #expect([Choice.once, .always].map(\.title) == ["Once", "Always"])
        #expect([Action.expand, .collapse].map(\.title) == ["Expand", "Collapse"])
        #expect(GroupColor.purple.title == "Purple" && GroupColor.custom(0x336699).title == "Custom color #336699")
        L10n.using(L10nCatalog(language: "tr", strings: ["Once": "Bir Kez", "Always": "Her Zaman", "Expand": "Genişlet",
                                                         "Collapse": "Daralt", "Purple": "Mor"])) {
            #expect([Choice.once, .always].map(\.title) == ["Bir Kez", "Her Zaman"])
            #expect([Action.expand, .collapse].map(\.title) == ["Genişlet", "Daralt"])
            #expect(GroupColor.purple.title == "Mor")
        }
    }
}

/// What a live folder's plugin says goes through Cra's translations where it is shown; what is saved stays as the plugin
/// wrote it, so it follows a change of language (Discussion #240).
struct LiveFolderTextTests {
    private static let turkish = L10nCatalog(language: "tr", strings: [
        "Review Requests": "İnceleme İstekleri", "Pull Requests": "Çekme İstekleri", "Last 24 hours": "Son 24 saat",
        "Time Range": "Zaman Aralığı", "Repositories": "Depolar", "Not signed in to GitHub": "GitHub’da oturum açılmadı",
        "Sign In to %@ with SSO…": "%@ için SSO ile Oturum Aç…", "Sign back in to GitHub.": "GitHub’da yeniden oturum açın.",
        "Login with SSO to unlock this folder": "Bu klasör için SSO ile oturum açın", "Nothing yet": "Henüz yok",
        "That isn’t a feed": "Bu bir akış değil", "Sign In to GitHub…": "GitHub’da Oturum Aç…",
    ])

    private func presentation() throws -> LiveFolderPluginPresentation {
        try JSONDecoder().decode(LiveFolderPluginPresentation.self, from: Data("""
        {"folderTitle":"Pull Requests","menuTitle":"Pull Requests","icon":"icon.svg",
         "filters":[{"id":"review","title":"Review Requests","enabledByDefault":true},{"id":"x","title":"Somebody else’s","enabledByDefault":true}],
         "optionGroups":[{"id":"range","title":"Time Range","choices":[{"id":"24h","title":"Last 24 hours"}]}],
         "groups":{"title":"Repositories","description":"Nothing yet"},
         "setup":{"key":"server","title":"Pull Requests","message":"Nothing yet","placeholder":"https://a.com","defaultValue":"https://a.com",
                  "invalidTitle":"That isn’t a feed","invalidMessage":"Nothing yet"},
         "statusMessages":{"notSignedIn":"Not signed in to GitHub"}}
        """.utf8))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aPluginsMenuIsInCrasLanguage() throws {
        let plain = try presentation()
        #expect(plain.localized == plain)
        L10n.using(Self.turkish) {
            let shown = plain.localized
            #expect(shown.menuTitle == "Çekme İstekleri" && shown.folderTitle == "Çekme İstekleri")
            #expect(shown.filters.map(\.title) == ["İnceleme İstekleri", "Somebody else’s"])
            #expect(shown.filters.map(\.id) == plain.filters.map(\.id))
            #expect(shown.optionGroups?.first?.title == "Zaman Aralığı")
            #expect(shown.optionGroups?.first?.choices.first?.title == "Son 24 saat")
            #expect(shown.groups?.title == "Depolar" && shown.groups?.description == "Henüz yok")
            #expect(shown.setup?.invalidTitle == "Bu bir akış değil" && shown.setup?.placeholder == "https://a.com")
            #expect(shown.statusMessages["notSignedIn"] == "GitHub’da oturum açılmadı")
            // An RSS folder takes its feed's name only while it still has the one it was made with, in either language.
            #expect(plain.namedByDefault("Pull Requests") && plain.namedByDefault("Çekme İstekleri"))
            #expect(!plain.namedByDefault("Mine") && !plain.namedByDefault(nil))
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aFoldersRowsAndWarningsAreInCrasLanguageAndSavedAsWritten() throws {
        var plugin = LiveFolderPluginConfiguration(id: "cra.github", settings: [:], filters: [], sessionOrigins: [])
        plugin.signIn = .init(title: "Sign In to GitHub…", url: "https://github.com/login")
        plugin.signInWarning = "Sign back in to GitHub."
        plugin.emptyText = "Nothing yet"
        plugin.failureText = "Nothing yet"
        var snapshot = LiveFolderPluginSnapshot(items: [], actions: [
            .init(title: "Sign In to acme with SSO…", url: "https://github.com/orgs/acme/sso"),
            .init(title: "Open the 100% feed", url: "https://github.com/orgs/acme"),
        ])
        snapshot.warning = "Login with SSO to unlock this folder"
        snapshot.actionMessage = "Nothing yet"
        plugin.snapshot = snapshot
        var live = LiveFolderData()
        live.plugin = plugin
        #expect(plugin.localized == plugin)
        L10n.using(Self.turkish) {
            let shown = plugin.localized
            #expect(shown.signIn?.title == "GitHub’da Oturum Aç…" && shown.signIn?.url == plugin.signIn?.url)
            #expect(shown.emptyText == "Henüz yok" && shown.failureText == "Henüz yok")
            #expect(shown.snapshot?.actionMessage == "Henüz yok")
            // The organization is a name; a title no language has stays as written.
            #expect(shown.heldBackActions.map(\.title) == ["acme için SSO ile Oturum Aç…", "Open the 100% feed"])
            #expect(live.alert?.help == "Bu klasör için SSO ile oturum açın")
            live.lastError = .notSignedIn
            #expect(live.alert?.help == "GitHub’da yeniden oturum açın.")
        }
        let saved = String(decoding: try JSONEncoder().encode(plugin), as: UTF8.self)
        #expect(saved.contains("Sign back in to GitHub."))
        #expect(try JSONDecoder().decode(LiveFolderPluginConfiguration.self, from: Data(saved.utf8)) == plugin)
    }
}
