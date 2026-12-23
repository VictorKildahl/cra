import CraCore
import Foundation
import Testing

/// Discussion #240: Cra's own text in the Mac's language, English as the key and the fallback.
@Suite(.serialized)
struct L10nTests {
    // MARK: Keys

    @Test func aLiteralIsItsOwnKey() {
        let s: L10nString = "Close Tab"
        #expect(s.key == "Close Tab")
        #expect(s.args.isEmpty)
        #expect(s.english == "Close Tab")
    }

    @Test func interpolationsBecomePlaceholdersWhateverTheirType() {
        let name = "Work"
        let count = 3
        let s: L10nString = "Switch to \(name) (\(count) tabs)"
        #expect(s.key == "Switch to %@ (%@ tabs)")
        #expect(s.args == ["Work", "3"])
        #expect(s.english == "Switch to Work (3 tabs)")
    }

    @Test func aPercentSignIsDoubledInTheKey() {
        let zoom = 125
        let s: L10nString = "Zoom \(zoom)%"
        #expect(s.key == "Zoom %@%%")
        #expect(s.english == "Zoom 125%")
        let plain: L10nString = "100% sure"
        #expect(plain.key == "100%% sure")
        #expect(plain.english == "100% sure")
    }

    /// An icon or an italic word in a sentence keeps its place in English and in a translation that moves it.
    @Test func aSentenceIsCutAtItsSlots() {
        let s: L10nString = "Tap \(L10nSlots.at(0)) Edit and select \(L10nSlots.at(1))"
        #expect(s.key == "Tap %@ Edit and select %@")
        #expect(L10nSlots.parts(s.english) == [.text("Tap "), .slot(0), .text(" Edit and select "), .slot(1)])
        let moved = L10nFormat.fill("%2$@: %1$@.", s.args) ?? ""
        #expect(L10nSlots.parts(moved) == [.slot(1), .text(": "), .slot(0), .text(".")])
        #expect(L10nSlots.parts("No slot") == [.text("No slot")])
        #expect(L10nSlots.parts("") == [])
    }

    /// #2389: a name or a styled word sits where a translation's grammar puts it, not after an English prefix.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2389"))
    func aSentenceTakesTextInItsSlotsWhereverATranslationPutsThem() {
        let s: L10nString = "Open in \(L10nSlots.at(0))"
        #expect(s.key == "Open in %@")
        #expect(L10nSlots.fill(s.english, ["Work"]) == "Open in Work")
        let turkish = L10nFormat.fill("%@ alanında aç", s.args) ?? ""
        #expect(L10nSlots.fill(turkish, ["Work"]) == "Work alanında aç")
        #expect(L10nSlots.fill("No slot", ["Work"]) == "No slot")
        #expect(L10nSlots.fill(L10nSlots.at(1), ["Work"]) == "", "a slot without a value reads as nothing")
        #expect(L10nSlots.around(s.english) == ("Open in ", ""))
        #expect(L10nSlots.around(turkish) == ("", " alanında aç"))
        #expect(L10nSlots.around("No slot") == ("No slot", ""))
    }

    // MARK: Placeholders

    @Test func placeholdersRead() {
        #expect(L10nFormat.placeholders("a %@ b %@") == [.next, .next])
        #expect(L10nFormat.placeholders("%2$@ then %1$@") == [.numbered(2), .numbered(1)])
        #expect(L10nFormat.placeholders("100%% done") == [])
        #expect(L10nFormat.placeholders("broken %d") == nil, "only %@ is a Cra placeholder")
        #expect(L10nFormat.placeholders("trailing %") == nil)
        #expect(L10nFormat.placeholders("%1$d") == nil)
    }

    @Test func aTranslationFitsWhenItFillsEveryValueOnce() {
        #expect(L10nFormat.fits("Перейти в %@", key: "Switch to %@"))
        #expect(L10nFormat.fits("%2$@ — %1$@", key: "%@ in %@"), "numbered, any order")
        #expect(!L10nFormat.fits("Перейти", key: "Switch to %@"), "a value would go missing")
        #expect(!L10nFormat.fits("%@ %@", key: "Switch to %@"), "it would read a value that isn't there")
        #expect(!L10nFormat.fits("%1$@ %1$@", key: "%@ in %@"))
        #expect(!L10nFormat.fits("%1$@ %@", key: "%@ in %@"), "numbered and not, mixed")
        #expect(!L10nFormat.fits("%d", key: "%@"))
        #expect(L10nFormat.fits("Fermer", key: "Close"))
        #expect(!L10nFormat.fits("%1$@", key: "Close"))
    }

    @Test func fillPutsValuesInAndNeverReadsPastThem() {
        #expect(L10nFormat.fill("%2$@ — %1$@", ["a", "b"]) == "b — a")
        #expect(L10nFormat.fill("%@ and %@", ["a", "b"]) == "a and b")
        #expect(L10nFormat.fill("50%%", []) == "50%")
        #expect(L10nFormat.fill("%@ %@", ["a"]) == nil)
        #expect(L10nFormat.fill("%3$@", ["a", "b"]) == nil)
        #expect(L10nFormat.fill("%x", []) == nil)
        #expect(L10nFormat.fill("a value with %@ in it", ["%@ 100%"]) == "a value with %@ 100% in it", "a value isn't read again")
    }

    // MARK: Catalogs

    static let russian = L10nCatalog(language: "ru", strings: [
        "Close Tab": "Закрыть вкладку",
        "Switch to %@": "Перейти в %@",
        "%@ in %@": "%2$@: %1$@",
        "Zoom %@%%": "Масштаб %@ %%",
        "Broken %@": "Сломано",
        "Also broken": "Тоже %@",
    ])

    @Test func aCatalogTranslatesWhatItHasAndShowsEnglishForTheRest() {
        let ru = Self.russian
        #expect(ru.text("Close Tab") == "Закрыть вкладку")
        let space = "Work"
        #expect(ru.text("Switch to \(space)") == "Перейти в Work")
        let tab = "Mail", folder = "Inbox"
        #expect(ru.text("\(tab) in \(folder)") == "Inbox: Mail")
        let zoom = 90
        #expect(ru.text("Zoom \(zoom)%") == "Масштаб 90 %")
        #expect(ru.text("New Easel") == "New Easel", "not translated yet: English, the same day")
    }

    @Test func aTranslationThatDoesNotFitIsLeftOutAndEnglishShows() {
        let ru = Self.russian
        #expect(ru.rejected == ["Also broken", "Broken %@"])
        let what = "x"
        #expect(ru.text("Broken \(what)") == "Broken x")
        #expect(ru.text("Also broken") == "Also broken")
    }

    @Test func lookupTranslatesEnglishWrittenElsewhereAndLeavesTheRest() {
        let ru = Self.russian
        #expect(ru.lookup("Close Tab") == "Закрыть вкладку")
        #expect(ru.lookup("Закрыть вкладку") == "Закрыть вкладку", "already translated")
        #expect(ru.lookup("Battery 100%") == "Battery 100%", "a percent sign in English text stays one")
    }

    /// #2389: a numbered command's name ("Go to Space 3", written `L10n.key("Go to Space \(n)")`) is found by its
    /// key, "Go to Space %@", which is what scripts/l10n.py gives its translator.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2389"))
    func lookupFindsANumberedNameByItsKey() {
        let tr = L10nCatalog(language: "tr", strings: ["Go to Space %@": "%@. Alana Git", "Go to Tab 9": "Son Sekmeye Git"])
        #expect(tr.lookup("Go to Space 3") == "3. Alana Git")
        #expect(tr.lookup("Go to Tab 9") == "Son Sekmeye Git", "a translation of the whole name comes first")
        #expect(tr.lookup("Move Tab to Space 3") == "Move Tab to Space 3", "not translated: English")
        #expect(tr.lookup("Battery 100%") == "Battery 100%")
    }

    /// #2389: "Cra will check this page every 2 hours" lowercases a translated interval; Turkish has a dotted and a
    /// dotless i, which plain `lowercased()` gets wrong ("İki" read "i̇ki", "I" read "i").
    @Test(.bug("https://github.com/crabrowser/cra/issues/2389"))
    func textIsLowercasedByTheRulesOfCrasLanguage() {
        #expect(L10n.lowercased("İki Saatte Bir", language: "tr") == "iki saatte bir")
        #expect(L10n.lowercased("IŞIK", language: "tr") == "ışık")
        #expect(L10n.lowercased("Every Hour", language: "en") == "every hour")
    }

    /// The header of the iPhone's Site Settings read "TÜM SITELERIN AYARLARI" in Turkish.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2500"))
    func theSiteSettingsHeaderIsInTheCapitalsOfCrasLanguage() {
        #expect(MobileSettings.siteHeader(host: nil) == "ALL SITES SETTINGS")
        #expect(MobileSettings.siteHeader(host: "wikipedia.org") == "WIKIPEDIA.ORG SETTINGS")
        L10n.using(L10nCatalog(language: "tr", strings: ["%@ settings": "%@ site ayarları", "all sites": "tüm sitelerin"])) {
            #expect(MobileSettings.siteHeader(host: nil) == "TÜM SİTELERİN SİTE AYARLARI")
            #expect(MobileSettings.siteHeader(host: "wikipedia.org") == "WIKIPEDIA.ORG SİTE AYARLARI", "an address isn't Turkish")
        }
    }

    @Test func englishIsTheKeyFilledIn() {
        let e = L10nCatalog.english
        let n = 2
        #expect(e.text("Close \(n) Tabs") == "Close 2 Tabs")
        #expect(e.lookup("50% off") == "50% off")
    }

    @Test func coverageCountsTheKeysTranslated() {
        let keys: Set<String> = ["Close Tab", "Switch to %@", "New Easel", "Open"]
        #expect(Self.russian.coverage(of: keys) == 0.5)
        #expect(L10nCatalog.english.coverage(of: []) == 1)
    }

    // MARK: Files

    static func folder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-l10n-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }

    static func plural(_ key: String, _ forms: [String: String], type: String = "lld", format: String = "%#@n@") -> String {
        let variants = forms.map { "<key>\($0.key)</key><string>\($0.value)</string>" }.sorted().joined()
        return """
        <key>\(key)</key><dict><key>NSStringLocalizedFormatKey</key><string>\(format)</string>
        <key>n</key><dict><key>NSStringFormatSpecTypeKey</key><string>NSStringPluralRuleType</string>
        <key>NSStringFormatValueTypeKey</key><string>\(type)</string>\(variants)</dict></dict>
        """
    }

    static func stringsdict(_ entries: [String]) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(entries.joined())</dict></plist>
        """
    }

    @Test func aLanguageLoadsFromItsFolderWithCountsByItsOwnRules() throws {
        let root = try Self.folder([
            "en.lproj/Localizable.stringsdict": Self.stringsdict([
                Self.plural("%lld tabs", ["one": "%lld tab", "other": "%lld tabs"]),
                Self.plural("%lld windows", ["one": "%lld window", "other": "%lld windows"]),
            ]),
            "ru.lproj/Localizable.strings": "\"Close Tab\" = \"Закрыть вкладку\";\n/* a comment */\n\"Open\" = \"Открыть\";\n",
            "ru.lproj/Localizable.stringsdict": Self.stringsdict([
                Self.plural("%lld tabs", ["one": "%lld вкладка", "few": "%lld вкладки", "many": "%lld вкладок", "other": "%lld вкладки"]),
                Self.plural("%lld windows", ["one": "%lld окно", "other": "%@ окна"]),
            ]),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let ru = L10nCatalog.load(language: "ru", from: root)
        #expect(ru.text("Close Tab") == "Закрыть вкладку")
        #expect(ru.text("Open") == "Открыть")
        #expect(ru.plural("%lld tabs", 1) == "1 вкладка")
        #expect(ru.plural("%lld tabs", 3) == "3 вкладки")
        #expect(ru.plural("%lld tabs", 5) == "5 вкладок")
        #expect(ru.plural("%lld tabs", 21) == "21 вкладка")
        #expect(ru.plural("%lld windows", 2) == "2 windows", "a form that reads a value Cra doesn't pass: English")
        #expect(ru.plural("%lld folders", 2) == "2 folders", "no entry anywhere: the key itself")

        let en = L10nCatalog.load(language: "en", from: root)
        #expect(en.plural("%lld tabs", 1) == "1 tab")
        #expect(en.plural("%lld tabs", 0) == "0 tabs")
        #expect(en.text("Close Tab") == "Close Tab")

        let missing = L10nCatalog.load(language: "de", from: root)
        #expect(missing.text("Close Tab") == "Close Tab")
        #expect(missing.plural("%lld tabs", 2) == "2 tabs")
    }

    @Test func onlyACountedFormThatReadsOneNumberIsUsed() {
        #expect(L10nPlurals.readsOneNumber("%lld tabs"))
        #expect(L10nPlurals.readsOneNumber("one tab"))
        #expect(L10nPlurals.readsOneNumber("%1$lld tabs, %1$lld!"))
        #expect(L10nPlurals.readsOneNumber("%d%% done"))
        #expect(!L10nPlurals.readsOneNumber("%lld of %lld"))
        #expect(!L10nPlurals.readsOneNumber("%@ tabs"))
        #expect(!L10nPlurals.readsOneNumber("%2$lld tabs"))
        #expect(!L10nPlurals.readsOneNumber("%s"))
        #expect(!L10nPlurals.readsOneNumber("100 % sure"))
    }

    @Test func aBrokenCountedEntryIsLeftOut() throws {
        let root = try Self.folder([
            "fr.lproj/Localizable.stringsdict": Self.stringsdict([
                Self.plural("%lld good", ["one": "%lld bon", "other": "%lld bons"]),
                Self.plural("%lld two", ["other": "%lld"], format: "%#@n@ %#@n@"),
                Self.plural("%lld extra", ["other": "%lld"], format: "%#@n@ %lld"),
                Self.plural("%lld float", ["other": "%f"], type: "f"),
                Self.plural("%lld noother", ["one": "%lld"]),
            ]),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let keys = L10nPlurals.safeKeys(in: Bundle(url: root.appendingPathComponent("fr.lproj")))
        #expect(keys == ["%lld good"])
    }

    // MARK: The pseudo-language

    @Test func pseudoTextIsAccentedLongerAndBracketed() {
        let p = L10nPseudo.transform("Close Tab")
        #expect(p.hasPrefix("[Ćĺőšé Ţàƀ "))
        #expect(p.hasSuffix("~]"))
        #expect(p.count >= Int(Double("Close Tab".count) * 1.3))
        #expect(L10nPseudo.isPseudo(p))
        #expect(!L10nPseudo.isPseudo("Close Tab"))
        #expect(L10nPseudo.transform("") == "")
    }

    @Test func pseudoTextLookedUpAgainStaysOnce() {
        let pseudo = L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])
        let once = pseudo.text("Sync with iCloud")
        #expect(pseudo.lookup(once) == once, "Settings rows look up text L10n.tr already gave them")
        #expect(pseudo.lookup("Sync with iCloud") == once)
    }

    /// The menus in Settings kept their choices in English in every language ("Always", "6 hours (default)", PR #2445).
    @Test func theChoicesInSettingsMenusAreTranslated() {
        L10n.using(L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])) {
            var titles = AutoArchiveThreshold.allCases.map(\.label) + TabSleepThreshold.allCases.map(\.label)
            titles += TabSleepMemoryLevel.allCases.map(\.label) + LittleWindowArchive.allCases.map(\.label)
            titles += MCPAgentPresence.Linger.allCases.map(\.title) + SpaceHeaderChoice.allCases.map(\.title)
            titles += UnloadedTabFadeChoice.Kind.allCases.map(\.title)
            for kinds: Set<UnloadedTabFadeChoice.Kind> in [[], [.pinned], [.favorites, .today], [.favorites, .pinned, .today]] {
                titles.append(UnloadedTabFadeChoice(kinds).title)
            }
            titles += Boost.TextCase.allCases.map(\.title) + BoostPicker.Action.allCases.map(\.title)
            var edges = AppSettings()
            edges.edgeToEdgeContent = true
            titles.append(PageEdges.label(edges))
            #expect(L10nPseudo.untranslated(titles) == [])
        }
    }

    @Test func pseudoFindsTheTitlesThatNeverWentThroughL10n() {
        let titles = [L10nPseudo.transform("New Tab"), "Close Tab", "—", "⌘1", "", L10nPseudo.transform("Archive")]
        #expect(L10nPseudo.untranslated(titles) == ["Close Tab"])
    }

    @Test func pseudoKeepsPlaceholdersSoValuesStillFill() {
        #expect(L10nPseudo.transform("Switch to %@").contains("%@"))
        #expect(L10nPseudo.transform("%2$@ in %1$@").contains("%2$@"))
        #expect(L10nPseudo.transform("%lld tabs").hasPrefix("[%lld ţàƀš"))
        let pseudo = L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])
        let name = "Work"
        let text = pseudo.text("Switch to \(name), 100%")
        #expect(text.contains("Work"), "values stay as they are")
        #expect(text.contains("100%"), "a percent sign comes out as one")
        #expect(L10nPseudo.isPseudo(text))
    }

    // MARK: Which language

    @Test func craFollowsTheMacsLanguagesInOrder() {
        #expect(L10nLanguage.pick(preferred: ["ru-RU", "en-US"], shipped: ["ru"]) == "ru")
        #expect(L10nLanguage.pick(preferred: ["en-US", "ru-RU"], shipped: ["ru"]) == "en", "English first on the Mac")
        #expect(L10nLanguage.pick(preferred: ["de-DE"], shipped: ["ru"]) == "en")
        #expect(L10nLanguage.pick(preferred: ["de-DE", "en-GB", "ru"], shipped: ["ru"]) == "en")
        #expect(L10nLanguage.pick(preferred: [], shipped: ["ru"]) == "en")
    }

    /// 1.0.4 brought Turkish, and a Mac with Turkish second, under a language Cra doesn't have, went from English to
    /// Turkish. Only the Mac's first language counts: without a translation for it Cra is in English.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2539"))
    func aLanguageFurtherDownTheMacsListIsNotPicked() {
        #expect(L10nLanguage.pick(preferred: ["de-DE", "tr-DE", "en-DE"], shipped: ["ru", "tr"]) == "en")
        #expect(L10nLanguage.pick(preferred: ["de-DE", "ru-RU"], shipped: ["ru"]) == "en")
        #expect(L10nLanguage.pick(preferred: ["tr-DE", "de-DE"], shipped: ["ru", "tr"]) == "tr", "first on the list, it is")
    }

    /// Settings ▸ General ▸ Language: the one chosen there comes before the Mac's, in either direction.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2539"))
    func theLanguageChosenInSettingsComesBeforeTheMacs() {
        func start(_ chosen: String?, preferred: [String] = ["de-DE", "tr-DE"], preview: String? = nil, pseudo: Bool = false) -> String {
            L10nLanguage.startup(preferred: preferred, shipped: ["ru", "tr"], preview: preview, pseudo: pseudo,
                                 available: ["fr", "ru", "tr"], chosen: chosen)
        }
        #expect(start(nil) == "en", "Same as Mac: German first, which Cra doesn't have")
        #expect(start("tr") == "tr")
        #expect(start("en", preferred: ["tr-TR"]) == "en", "English on a Turkish Mac")
        #expect(start("fr", preferred: ["ru-RU"]) == "ru", "a language that doesn't ship (any more): the Mac's")
        #expect(start("", preferred: ["ru-RU"]) == "ru")
        #expect(start("tr", preview: "fr") == "fr", "a translator's preview still shows")
        #expect(start("tr", pseudo: true) == "pseudo")
    }

    /// The menu in Settings: English, then the languages that ship, each by its own name for itself, so someone in a
    /// language they can't read finds theirs.
    @Test func theLanguageMenuNamesEachLanguageInItself() {
        let choices = L10nLanguage.choices(shipped: ["zh-Hans", "zh-Hant", "tr", "ru"])
        #expect(choices.map(\.code) == ["en", "tr", "ru", "zh-Hans", "zh-Hant"])
        #expect(choices.map(\.name) == ["English", "Türkçe", "Русский", "简体中文", "繁體中文"])
        #expect(L10nLanguage.choices(shipped: []).map(\.code) == ["en"])
    }

    /// Cra's text is made before settings.json is decoded, so the launch reads the one value it needs from the file.
    @Test func theLaunchReadsTheChosenLanguageFromSettings() throws {
        #expect(L10nLaunch.chosen(settings: Data(#"{"language": "tr", "showToolbar": false}"#.utf8)) == "tr")
        #expect(L10nLaunch.chosen(settings: Data(#"{"showToolbar": false}"#.utf8)) == nil)
        #expect(L10nLaunch.chosen(settings: Data(#"{"language": 7}"#.utf8)) == nil)
        #expect(L10nLaunch.chosen(settings: Data("not json".utf8)) == nil)
        #expect(L10nLaunch.chosen(settings: nil) == nil, "a first launch has no file")

        var settings = AppSettings()
        #expect(settings.language == nil, "Same as Mac")
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("\"language\""),
                "settings.json stays as it was until one is chosen")
        settings.language = "tr"
        let file = try JSONEncoder().encode(settings)
        #expect(L10nLaunch.chosen(settings: file) == "tr", "the launch finds what Settings saved")
        #expect(try JSONDecoder().decode(AppSettings.self, from: file).language == "tr")
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"language": 7}"#.utf8)).language == nil)
    }

    @Test func theChosenLanguageStaysOnItsMac() {
        var here = AppSettings(), there = AppSettings()
        here.language = "tr"
        there.language = "ru"
        #expect(here.forSync().language == nil)
        #expect(here.applyingSynced(there).language == "tr")
        #expect(AppSettings().applyingSynced(there).language == nil)
    }

    @Test func onlyAShippedLanguageIsPicked() {
        #expect(L10nLanguage.pick(preferred: ["ru"], shipped: []) == "en", "translations below 90 % stay out")
    }

    @Test func chineseTagsFindTheirScript() {
        #expect(L10nLanguage.pick(preferred: ["zh-Hans-CN"], shipped: ["zh-Hans"]) == "zh-Hans")
        #expect(L10nLanguage.pick(preferred: ["zh-CN"], shipped: ["zh-Hans"]) == "zh-Hans")
        #expect(L10nLanguage.pick(preferred: ["zh-TW"], shipped: ["zh-Hans"]) == "en")
        #expect(L10nLanguage.pick(preferred: ["zh-Hant-TW"], shipped: ["zh-Hans", "zh-Hant"]) == "zh-Hant")
        #expect(L10nLanguage.pick(preferred: ["pt_BR"], shipped: ["pt-BR", "pt"]) == "pt-BR")
        #expect(L10nLanguage.pick(preferred: ["pt-PT"], shipped: ["pt-BR", "pt"]) == "pt")
        #expect(L10nLanguage.candidates("zh-Hans-CN") == ["zh-Hans-CN", "zh-Hans", "zh-CN", "zh"])
        #expect(L10nLanguage.candidates("es-419") == ["es-419", "es"])
    }

    /// Serbian comes in two scripts: `sr` is Cyrillic, and a Mac in Latin letters doesn't get it (Discussion #240).
    @Test func aLanguageInTwoScriptsShowsTheOneAskedFor() {
        #expect(L10nLanguage.pick(preferred: ["sr-Latn-RS"], shipped: ["sr", "sr-Latn"]) == "sr-Latn")
        #expect(L10nLanguage.pick(preferred: ["sr-Latn-RS"], shipped: ["sr"]) == "en")
        #expect(L10nLanguage.pick(preferred: ["sr-Cyrl-RS"], shipped: ["sr", "sr-Latn"]) == "sr")
        #expect(L10nLanguage.pick(preferred: ["sr-RS"], shipped: ["sr", "sr-Latn"]) == "sr")
        #expect(L10nLanguage.pick(preferred: ["sr-RS"], shipped: ["sr-Latn"]) == "en")
        #expect(L10nLanguage.candidates("zh-Hant-TW") == ["zh-Hant-TW", "zh-Hant", "zh-TW"])
        #expect(L10nLanguage.pick(preferred: ["ru-Cyrl-RU"], shipped: ["ru"]) == "ru")
    }

    @Test func pseudoThenAPreviewThenTheMac() {
        #expect(L10nLanguage.startup(preferred: ["ru"], shipped: ["ru"], preview: "fr", pseudo: true, available: ["fr"]) == "pseudo")
        #expect(L10nLanguage.startup(preferred: ["en"], shipped: [], preview: "fr", pseudo: false, available: ["fr", "ru"]) == "fr",
                "a translator sees their language before it ships")
        #expect(L10nLanguage.startup(preferred: ["ru"], shipped: ["ru"], preview: "en", pseudo: false, available: ["ru"]) == "en")
        #expect(L10nLanguage.startup(preferred: ["ru"], shipped: ["ru"], preview: "xx", pseudo: false, available: ["ru"]) == "ru",
                "a preview of a language Cra has no file for: the Mac's")
        #expect(L10nLanguage.startup(preferred: ["ru"], shipped: ["ru"], preview: " ", pseudo: false, available: ["ru"]) == "ru")
    }

    @Test func theShippedListReadsOneCodeALine() {
        #expect(L10nLanguage.shipped(fromList: "# Languages that ship\nru   # Russian, @timido22\n\nzh-Hans\n", platform: "mac") == ["ru", "zh-Hans"])
        #expect(L10nLanguage.shipped(fromList: "# none yet\n", platform: "mac") == [])
        let split = "ru mac\nfr ios # the iPhone is done first\nde\n"
        #expect(L10nLanguage.shipped(fromList: split, platform: "mac") == ["ru", "de"], "a language ships where it reached 90 %")
        #expect(L10nLanguage.shipped(fromList: split, platform: "ios") == ["fr", "de"])
    }

    // MARK: Search

    @Test func anAppLoadsTheLanguageItsDeviceAsksForWhereItShips() throws {
        let root = try Self.folder([
            "shipped.txt": "# test\nru mac\n",
            "ru.lproj/Localizable.strings": "\"Open\" = \"Открыть\";\n",
            "fr.lproj/Localizable.strings": "\"Open\" = \"Ouvrir\";\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(L10nLaunch.available(in: root) == ["fr", "ru"])
        func open(_ platform: String, _ env: [String: String] = [:], preview: String? = nil) -> String {
            let catalog = L10nLaunch.catalog(folder: root, platform: platform, preferred: ["ru-RU", "en"],
                                             environment: env, previewDefault: preview)
            return "\(catalog.language) \(catalog.text("Open"))"
        }
        #expect(open("mac") == "ru Открыть")
        #expect(open("ios") == "en Open", "Russian ships on the Mac only")
        #expect(open("ios", preview: "fr") == "fr Ouvrir", "a translator previews a language that doesn't ship")
        #expect(open("mac", ["CRA_L10N_LANGUAGE": "fr"], preview: "ru") == "fr Ouvrir", "one run's language wins")
        #expect(open("mac", ["CRA_PSEUDO_L10N": "1"]).hasPrefix("pseudo ["))
        #expect(L10nLaunch.shipped(in: root, platform: "mac") == ["ru"])
        #expect(L10nLaunch.shipped(in: root.appendingPathComponent("none"), platform: "mac") == [])
        let chosen = L10nLaunch.catalog(folder: root, platform: "mac", preferred: ["ru-RU"], environment: [:],
                                        previewDefault: nil, chosen: "en")
        #expect(chosen.text("Open") == "Open", "English chosen in Settings on a Russian Mac")
    }

    @Test func searchMatchesTheEnglishAndTheTranslation() {
        #expect(L10nLanguage.searchNames(english: "Close Tab", translated: "Закрыть вкладку") == ["Close Tab", "Закрыть вкладку"])
        #expect(L10nLanguage.searchNames(english: "Close Tab", translated: "Close Tab") == ["Close Tab"])
    }

    @Test func aTranslatorsSearchWordsFindTheirCommand() {
        let ru = L10nCatalog(language: "ru", strings: ["trigger.newTab": "вкладка, Новая  окно"])
        #expect(ru.searchWords("newTab") == ["вкладка", "новая", "окно"])
        #expect(ru.searchWords("closeTab") == [])
        #expect(L10nCatalog.english.searchWords("newTab") == [], "English has Arc's triggers already")
    }

    @Test func countedTextWithoutTheTablesUsesTheSingularItIsGiven() {
        #expect(L10nCatalog.english.plural("%lld records", one: "%lld record", 1) == "1 record")
        #expect(L10nCatalog.english.plural("%lld records", one: "%lld record", 12) == "12 records")
        #expect(L10nCatalog.english.plural("%lld records", 1) == "1 records", "with no singular, the key")
        #expect(L10nCatalog.english.plural("%lld records", one: "%lld %@", 1) == "1 records",
                "a singular that reads anything but one number is not used")
    }

    // MARK: The installed catalog

    /// The language of the catalogs these tests install for every suite: one the system names languages in English
    /// for, as the suites running beside them expect. A test that needs a real language uses `L10n.using`.
    private static let probeLanguage = "en-x-probe"

    @Test func theInstalledCatalogIsWhatEveryLookupReads() {
        // Keys no other test reads: suites run side by side, and they all expect English.
        let probe = L10nCatalog(language: Self.probeLanguage, strings: ["L10nTests probe": "Проба", "L10nTests probe %@": "Проба %@"])
        defer { L10n.install(.english) }
        #expect(L10n.tr("L10nTests probe") == "L10nTests probe", "English until a catalog is installed")
        L10n.install(probe)
        #expect(L10n.language == Self.probeLanguage)
        #expect(L10n.tr("L10nTests probe") == "Проба")
        let n = 2
        #expect(L10n.tr("L10nTests probe \(n)") == "Проба 2")
        #expect(L10n.lookup("L10nTests probe") == "Проба")
        #expect(L10n.key("L10nTests probe") == "L10nTests probe", "a key stays English where it is written")
        #expect(L10n.searchNames("L10nTests probe") == ["L10nTests probe", "Проба"])
        L10n.install(.english)
        #expect(L10n.tr("L10nTests probe") == "L10nTests probe")
    }

    /// "Open" is a button and a state, "Clear" a button and a kind of glass: the second meaning has a key of its own,
    /// so it never shows the button's translation (PR #2386).
    @Test func aWordWithTwoMeaningsHasAKeyForEach() {
        let button = L10nCatalog(language: "zh-Hans", strings: ["Clear": "清除"])
        #expect(button.lookup("Clear glass", english: "Clear") == "Clear", "English until the second one is translated")
        let both = L10nCatalog(language: "zh-Hans", strings: ["Clear": "清除", "Clear glass": "透明"])
        #expect(both.lookup("Clear glass", english: "Clear") == "透明")
        let pseudo = L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])
        #expect(pseudo.lookup("Clear glass", english: "Clear") == pseudo.lookup("Clear"))

        #expect(MobileSpaces.openState(true) == "Open" && MobileSpaces.openState(false) == "Closed")
        defer { L10n.install(.english) }
        L10n.install(L10nCatalog(language: Self.probeLanguage, strings: ["Open state": "已打开"]))
        #expect(MobileSpaces.openState(true) == "已打开")
    }

    /// What Cra asks of these, not what it shows, is the same in every language (PR #2390).
    @Test func statesAndActionIDsDontFollowTheLanguage() {
        defer { L10n.install(.english) }
        let failed = LocalAgentsListener.failed(reason: "L10nTests reason")
        #expect(failed.failure == "Could not start: L10nTests reason")
        L10n.install(L10nCatalog(language: Self.probeLanguage, strings: ["Could not start: %@": "Не удалось запустить: %@"]))
        #expect(failed.failure == "Не удалось запустить: L10nTests reason")
        #expect(LocalAgentsListener.off.failure == nil && LocalAgentsListener.listening.failure == nil)
        #expect(WebsiteAppearance.allCases.map(\.actionID) == ["appearanceAutomatic", "appearanceLight", "appearanceDark"],
                "keybindings.json holds these")
    }

    @Test func settingsSearchFindsAnEntryByItsTranslation() {
        // A title no other suite searches for: they run side by side, and they all expect English.
        let entry = SettingsEntry(tab: .general, section: "", title: "L10nTests settings probe", detail: "", marked: true)
        defer { L10n.install(.english) }
        L10n.install(L10nCatalog(language: Self.probeLanguage, strings: ["L10nTests settings probe": "Проверка настроек"]))
        #expect(SettingsSearch.results(for: "проверка", in: [entry]) == [entry])
        #expect(SettingsSearch.results(for: "settings probe", in: [entry]) == [entry], "the English still finds it")
        L10n.install(.english)
        #expect(SettingsSearch.results(for: "проверка", in: [entry]).isEmpty)
    }

    @Test func shortcutSearchFindsAnActionByItsTranslation() {
        defer { L10n.install(.english) }
        L10n.install(L10nCatalog(language: Self.probeLanguage, strings: ["L10nTests shortcut probe": "Проверка клавиш"]))
        #expect(ShortcutSearch.matches("проверка", name: "L10nTests shortcut probe", shortcuts: []))
        #expect(ShortcutSearch.matches("shortcut probe", name: "L10nTests shortcut probe", shortcuts: []), "the English still finds it")
        L10n.install(.english)
        #expect(!ShortcutSearch.matches("проверка", name: "L10nTests shortcut probe", shortcuts: []))
    }

    // MARK: Text that skipped the translation (#2469)

    @Test(.bug("https://github.com/crabrowser/cra/issues/2469"))
    func languageNamesAreInCrasLanguage() {
        let turkish = L10nCatalog(language: "tr", strings: [
            "Translate this page to %@?": "Bu sayfa %@ diline çevrilsin mi?",
            "Translation error (%@)": "Çeviri hatası (%@)", "network": "ağ",
        ])
        L10n.using(turkish) {
            #expect(PageTranslation(target: "de").prompt == "Bu sayfa Almanca diline çevrilsin mi?")
            #expect(PageTranslation(step: .error, error: 1).toast == "Çeviri hatası (ağ)")
            #expect(BrowserLanguages.summary(["da", "de"]) == "Danca, Almanca")
        }
        L10n.using(L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])) {
            #expect(L10n.languageName("de") == "German")
        }
        #expect(PageTranslation(target: "de").prompt == "Translate this page to German?")
    }

    /// The command bar's keycaps never show the word for a browser tab or a Cra space.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2469"))
    func theKeycapsHaveNamesOfTheirOwn() {
        let words = ["Tab": "标签页", "Space": "空间", "or": "或"]
        L10n.using(L10nCatalog(language: "zh-Hans", strings: words)) {
            let hint = CommandBarScopeHint(text: "YouTube", acceptsSpace: true)
            #expect(hint.keys == ["Tab", "Space"], "English until the keys are translated")
            #expect(hint.summary == "YouTube Tab 或 Space")
        }
        L10n.using(L10nCatalog(language: "zh-Hans", strings: words.merging(["Space key": "空格键"]) { $1 })) {
            #expect(CommandBarScopeHint.spaceKey == "空格键")
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2469"))
    func oneBlockedPopupIsTranslatedToo() {
        L10n.using(L10nCatalog(language: "tr", strings: ["1 Pop-up Blocked on This Page": "Bu Sayfada 1 Açılır Pencere Engellendi"])) {
            #expect(BlockedPopups.heading(count: 1) == "Bu Sayfada 1 Açılır Pencere Engellendi")
        }
    }

    @Test func craCoreConstantsAndPageWatchSummariesLocalize() {
        #expect(ChatGPTCommandBar.actionName == "New ChatGPT Message")
        #expect(TabsMenu.openInName == "Open Little Window or Peek in…")
        #expect(ShareCra.menuTitle == "Share Cra")
        #expect(PageWatchAnswer.changedSummary == "The page changed.")
        #expect(PageWatchAnswer.matchedSummary == "The page changed in the way you asked about.")

        L10n.using(L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])) {
            let texts = [
                L10n.lookup(ChatGPTCommandBar.actionName),
                L10n.lookup(TabsMenu.openInName),
                ShareCra.message,
                L10n.lookup(ShareCra.menuTitle),
                PageWatchAnswer.changedSummary,
                PageWatchAnswer.matchedSummary,
                PageWatchAnswer(matches: false, summary: "").cleaned().summary,
                PageWatchAnswer(matches: true, summary: "").cleaned().summary,
                InstantLinks.settingsDetail,
            ]
            #expect(L10nPseudo.untranslated(texts) == [])
        }

        #expect(PageWatchAnswer.changedSummary == "The page changed.")
        #expect(PageWatchAnswer.matchedSummary == "The page changed in the way you asked about.")
    }
}
