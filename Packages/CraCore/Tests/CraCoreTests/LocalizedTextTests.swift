import CraCore
import Foundation
import Testing

/// Text that stayed in English whatever Cra's language (Discussion #240, shiroemons).
struct LocalizedTextTests {
    /// A catalog that translates every key given as "«key»".
    private static func marked(_ keys: [String], language: String = "tr") -> L10nCatalog {
        L10nCatalog(language: language, strings: Dictionary(uniqueKeysWithValues: Set(keys).map { ($0, "«\($0)»") }))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"), .bug("https://github.com/crabrowser/cra/issues/2695"))
    func theSiteMenusRowsAreTranslated() {
        let english = ["Clear Cache", "Clear Cookies", "Clear Site Data", "Manage Boosts…", "New Boost…", "Manage Extensions…",
                       "Add Extension…", "All Site Settings"]
        #expect(SiteMoreMenu.groups.flatMap { $0 }.map(\.title) == english)
        L10n.using(Self.marked(english)) {
            #expect(SiteMoreMenu.groups.flatMap { $0 }.map(\.title) == english.map { "«\($0)»" })
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func containerColorsAndReadersChoicesAreTranslated() {
        let colors = ["Blue", "Turquoise", "Green", "Yellow", "Orange", "Red", "Pink", "Purple"]
        let widths = ["Narrow", "Medium", "Wide"], themes = ["Automatic", "Light", "Sepia", "Dark"]
        #expect(TabContainer.Color.allCases.map(\.title) == colors)
        #expect(ReaderSettings.Width.allCases.map(\.title) == widths)
        #expect(ReaderSettings.Theme.allCases.map(\.title) == themes)
        L10n.using(Self.marked(colors + widths + themes)) {
            #expect(TabContainer.Color.allCases.map(\.title) == colors.map { "«\($0)»" })
            #expect(ReaderSettings.Width.allCases.map(\.title) == widths.map { "«\($0)»" })
            #expect(ReaderSettings.Theme.allCases.map(\.title) == themes.map { "«\($0)»" })
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func pinToReadsInCrasLanguageAndIsFoundInBoth() {
        let target = FolderMoveTarget(folderID: UUID(), spaceID: UUID(), path: ["Work", "Release"])
        // Turkish puts the folder first, Chinese after the words.
        L10n.using(L10nCatalog(language: "tr", strings: ["Pin to %@": "%@ Klasörüne Sabitle"])) {
            #expect(target.title == "Work / Release Klasörüne Sabitle")
            #expect(target.score(query: "pin to rel") == 70)
            #expect(target.score(query: "klasörüne") == 0)
        }
        L10n.using(L10nCatalog(language: "zh-Hans", strings: ["Pin to %@": "固定到 %@"])) {
            #expect(target.title == "固定到 Work / Release")
            #expect(target.score(query: "固定到 rel") == 70)
            #expect(target.score(query: "固定到") == 70)
            #expect(target.score(query: "固定") == 0)
            #expect(target.score(query: "pin to rel") == 70)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aPullRequestsAgeIsInCrasLanguage() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func age(_ seconds: Double, _ language: String) -> String? {
            let item = LiveFolderPluginItem(id: "pr", url: "https://github.com/a/b/pull/3", title: "PR", updatedAt: now.addingTimeInterval(-seconds))
            return L10n.using(L10nCatalog(language: language, strings: ["just now": "«just now»"])) {
                PullRequestPreview.card(item: item, checks: nil, now: now).age
            }
        }
        #expect(age(30, "tr") == "«just now»")
        #expect(age(7200, "tr") == "2 saat önce")
        #expect(age(86400, "tr") == "dün")
        #expect(age(7200, "ja") == "2 時間前" || age(7200, "ja") == "2時間前")
        #expect(age(7200, "zh-Hans")?.contains("小时前") == true)
    }

    /// On a Japanese Mac whose Cra is in English, Settings said "Last checked 3 分前."
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func howLongAgoIsInCrasLanguageWhateverTheMacs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), then = now.addingTimeInterval(-180)
        #expect(L10n.ago(then, now: now) == "3 minutes ago")
        L10n.using(L10nCatalog(language: "tr", strings: [:])) { #expect(L10n.ago(then, now: now) == "3 dakika önce") }
        L10n.using(L10nCatalog(language: L10nCatalog.pseudoLanguage, strings: [:])) { #expect(L10n.ago(then, now: now) == "3 minutes ago") }
    }

    /// A date reads in Cra's language, in the order and on the clock of the Mac's region.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aDateIsInCrasLanguageInTheMacsRegion() {
        func date(_ language: String, mac: String) -> String {
            L10n.using(L10nCatalog(language: language, strings: [:])) {
                var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.dateLocale(mac: Locale(identifier: mac)))
                style.timeZone = TimeZone(identifier: "UTC")!
                return Date(timeIntervalSince1970: 1_798_131_600).formatted(style)
            }
        }
        // 24 Dec 2026, 17:00.
        #expect(date("en", mac: "ja_JP").contains("Dec") && date("en", mac: "ja_JP").contains("17:00"))
        #expect(date("en", mac: "da_DK").hasPrefix("24 Dec 2026"))
        #expect(date("en", mac: "en_US").hasPrefix("Dec 24, 2026"))
        #expect(date("zh-Hans", mac: "en_US").contains("12月24日"))
        // The Mac's own language keeps the Mac's own locale.
        L10n.using(L10nCatalog(language: "tr", strings: [:])) {
            #expect(L10n.dateLocale(mac: Locale(identifier: "tr_DE")) == Locale(identifier: "tr_DE"))
        }
        L10n.using(L10nCatalog(language: "zh-Hant", strings: [:])) {
            #expect(L10n.dateLocale(mac: Locale(identifier: "zh_TW")) == Locale(identifier: "zh_TW"))
            #expect(L10n.dateLocale(mac: Locale(identifier: "zh_CN")).language.script == .hanTraditional)
        }
    }
}
