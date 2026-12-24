import CraCore
import Foundation
import Testing

/// Chinese, Japanese and Thai put no spaces between words (Discussion #240, shiroemons): what looks for the start of a
/// word, cuts at a space or counts words has to work in them too.
struct UnspacedScriptTests {
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aFolderIsFoundByAWordInTheMiddleOfItsName() {
        func score(_ query: String, _ name: String) -> Double {
            FolderMoveTarget(folderID: UUID(), spaceID: UUID(), path: ["Work", name]).score(query: query)
        }
        #expect(score("資料", "仕事の資料") == 68)
        #expect(score("仕事", "仕事の資料") == 80)
        #expect(score("项目", "我的项目") == 68)
        #expect(score("หน้าต่าง", "เปิดหน้าต่าง") == 68)
        // A word of another script next to it is a word of its own.
        #expect(score("cra", "仕事cra資料") == 68)
        #expect(score("資料", "仕事の書類") == 0)
        // Words with spaces still match only from their start.
        #expect(score("files", "Work files") == 68)
        #expect(score("iles", "Work files") == 0)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func theIPhoneFindsAPageByAWordInTheMiddleOfItsTitle() {
        let sites = [MobileSuggestions.Site(title: "東京の天気予報", url: "https://weather.example/tokyo"),
                     MobileSuggestions.Site(title: "Weather in Oslo", url: "https://weather.example/oslo")]
        func titles(_ typed: String) -> [String] { MobileSuggestions.siteMatches(typed: typed, in: sites).byTitle.map(\.title) }
        #expect(titles("天気") == ["東京の天気予報"])
        #expect(titles("天気 東京") == ["東京の天気予報"])
        #expect(titles("大阪").isEmpty)
        #expect(titles("oslo") == ["Weather in Oslo"])
        #expect(titles("slo").isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aPastSearchIsFoundByAWordInTheMiddle() throws {
        let site = try #require(SiteSearch.all.first { $0.host == "github.com" })
        let history = try #require(SiteSearchHistory(site))
        let pages = ["東京の天気", "async swift"].map { words in
            (url: "https://github.com/search?q=" + words.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, lastVisit: Date(timeIntervalSince1970: 1))
        }
        #expect(history.past("天気", pages: pages, limit: 5) == ["東京の天気"])
        #expect(history.past("大阪", pages: pages, limit: 5).isEmpty)
        #expect(history.past("wift", pages: pages, limit: 5).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aTranslatePreviewIsCutBetweenCharactersNotAtADistantSpace() {
        func title(_ text: String, _ length: Int) -> String? { SelectionTranslation.menuTitle(for: text, maxPreviewLength: length) }
        #expect(title("AI の進歩によって私たちの生活は大きく変わりました", 14) == "Translate “AI の進歩によって私たち…”")
        #expect(title("请把这个很长的句子翻译成英文", 8) == "Translate “请把这个很长的…”")
        // A word with spaces after such text is still not cut in two.
        #expect(title("進歩によって international standards", 14) == "Translate “進歩によって…”")
        #expect(title("進歩international standards", 9) == "Translate “進歩…”")
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aShortTitleWithoutSpacesCanHoldMoreThanOneWord() {
        func accept(_ answer: String, for title: String) -> String? {
            ResponsiveTitle.accept(answer, for: .init(title: title, widthClass: 20)) { Double($0.count) * 8 }
        }
        #expect(accept("東京の天気予報", for: "東京の天気予報と週間予報 - 天気サイト") == "東京の天気予報")
        #expect(accept("北京天气预报", for: "北京天气预报和一周天气 - 天气网") == "北京天气预报")
        // One word still drops what tells the page apart.
        #expect(accept("東京", for: "東京の天気予報と週間予報") == nil)
        #expect(accept("BBC", for: "BBC News: the headlines") == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"), arguments: [
        "このページを要約して", "要点を箇条書きで", "この記事をまとめて", "总结一下这个页面", "概括这篇文章", "列出要点", "總結一下這個頁面",
        "請摘要這篇文章", "Bu sayfayı özetle", "Sayfanın özetini çıkar", "Ana noktaları listele", "Сделай краткое содержание",
        "Резюмируй эту страницу", "Перескажи статью", "Перечисли основные мысли",
    ])
    func aSummaryAskedForInAnotherLanguageIsOne(question: String) {
        #expect(AskOnPage.Form(question: question) == .summary)
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"), arguments: [
        "この本の著者は誰ですか", "引用付きで要約して", "这本书的作者是谁？", "总结并引用原文", "總結並附上出處", "Yazar kim?", "Bu özel bir sayfa mı?",
        "Alıntılarla özetle", "Кто автор этой книги?", "Сделай краткое содержание с цитатами",
    ])
    func aQuestionInAnotherLanguageKeepsItsQuotes(question: String) {
        #expect(AskOnPage.Form(question: question) == .quoted)
    }
}
