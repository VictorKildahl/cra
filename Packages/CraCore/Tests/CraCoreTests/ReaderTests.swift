import CraCore
import Foundation
import Testing
#if canImport(WebKit)
import WebKit
#endif

/// Reader on the Mac (#1202), with the iPhone's article extraction moved here so both apps read pages
/// the same way: what the page's script answers, when the URL field offers Reader, the reader's own
/// page and its settings (font, size, width and light, sepia or dark), kept in settings.json.
struct ReaderTests {

    // MARK: The article

    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func anAnswerWithTextIsAnArticle() throws {
        let article = try #require(ReaderArticle(fields: ["title": "Lighthouses", "byline": "Ada", "site": "gazette.example",
                                                          "html": "<p>Keepers</p>", "text": "Keepers"]))
        #expect(article == ReaderArticle(title: "Lighthouses", byline: "Ada", site: "gazette.example", html: "<p>Keepers</p>", text: "Keepers"))
        // Chromium hands the answer over as JSON text.
        let json = #"{"title":"Lighthouses","byline":"Ada","site":"gazette.example","html":"<p>Keepers</p>","text":"Keepers"}"#
        #expect(ReaderArticle(json: json) == article)
    }

    /// No text, no markup, or not an answer at all: nothing to read, and Reader doesn't open blank.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func anAnswerWithoutTextIsNoArticle() {
        #expect(ReaderArticle(fields: ["title": "Empty", "html": "<p></p>", "text": " \n "]) == nil)
        #expect(ReaderArticle(fields: ["title": "No markup", "text": "Words"]) == nil)
        #expect(ReaderArticle(json: "null") == nil)
        #expect(ReaderArticle(json: "not json") == nil)
        #expect(ReaderArticle(json: "") == nil)
    }

    /// The URL field's Reader button shows from 600 characters of paragraph text: an article, not a home
    /// page's blurbs; a page the probe couldn't read offers nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"), arguments: [(0.0, false), (120, false), (599, false), (600, true), (4800, true)])
    func theURLFieldOffersReaderOnArticles(score: Double, offers: Bool) {
        #expect(ReaderArticle.offersReader(score: score) == offers)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func noScoreOffersNothing() {
        #expect(!ReaderArticle.offersReader(score: nil))
        #expect(!ReaderArticle.offersReader(score: .nan))
    }

    /// The probe after each load finds the article as the reader does, but copies nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theProbeFindsTheArticleTheSameWay() {
        let finder = "const paragraphs = el =>"
        #expect(ReaderArticle.probeScript.contains(finder) && ReaderArticle.script.contains(finder))
        #expect(!ReaderArticle.probeScript.contains("cloneNode"))
        #expect(ReaderArticle.jsonScript.hasPrefix("JSON.stringify("))
    }

    // MARK: The reader's page

    /// The page Reader shows: the title escaped, the byline and site under it, the article, and a policy
    /// that lets nothing but pictures load and no script run.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theReaderPageRunsNothing() {
        let article = ReaderArticle(title: "Fish & <chips>", byline: "Ada", site: "gazette.example", html: "<p>Keepers</p>", text: "Keepers")
        let page = article.page()
        #expect(page.contains("<h1 class=\"title\">Fish &amp; &lt;chips&gt;</h1>"))
        #expect(page.contains("<p class=\"meta\">Ada · gazette.example</p>"))
        #expect(page.contains("<p>Keepers</p>"))
        #expect(page.contains("default-src 'none'; img-src https: http: data:; style-src 'unsafe-inline'"))
        #expect(!page.contains("script-src"))
        #expect(page.contains("<style id=\"reader-settings\">"))
    }

    /// With no byline and no site the meta line is left out, not shown empty.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func noMetaLineWithoutByline() {
        #expect(!ReaderArticle(title: "T", html: "<p>x</p>", text: "x").page().contains("class=\"meta\""))
    }

    /// The defaults are the iPhone's Reader as it was: the system serif at 19 px in a 680 px column, light
    /// and dark with the device.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theDefaultsAreTheIPhonesReader() {
        let s = ReaderSettings()
        #expect(s.font == .serif && s.shownSize == 19 && s.width.points == 680 && s.theme == .automatic)
        #expect(s.css.contains("--font: ui-serif, \"New York\", Georgia, serif;"))
        #expect(s.css.contains("--size: 19px;") && s.css.contains("--width: 680px;"))
        #expect(s.css.contains("--ground: #fbfaf8;"))
        #expect(s.css.contains("@media (prefers-color-scheme: dark) { :root { --ground: #1c1c1e;"))
    }

    /// Sepia and Dark hold whatever the app's appearance; Automatic follows it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func themesPickTheirColours() {
        #expect(ReaderSettings(theme: .sepia).colors(dark: true) == ReaderSettings.sepiaColors)
        #expect(ReaderSettings(theme: .light).colors(dark: true) == ReaderSettings.lightColors)
        #expect(ReaderSettings(theme: .dark).colors(dark: false) == ReaderSettings.darkColors)
        #expect(ReaderSettings(theme: .automatic).colors(dark: true) == ReaderSettings.darkColors)
        #expect(ReaderSettings(theme: .automatic).colors(dark: false) == ReaderSettings.lightColors)
        let sepia = ReaderSettings(theme: .sepia).css
        #expect(sepia.contains("--ground: #f5ecd9;") && sepia.contains("color-scheme: light;") && !sepia.contains("@media"))
        #expect(ReaderSettings(theme: .dark).css.contains("color-scheme: dark;"))
        #expect(ReaderSettings(font: .sans).css.contains("--font: -apple-system,"))
        #expect(ReaderSettings(width: .wide).css.contains("--width: 840px;"))
        #expect(ReaderSettings(width: .narrow).css.contains("--width: 560px;"))
    }

    /// Smaller and larger step through the sizes and stop at the ends; a size from a hand-edited or
    /// synced file shows as the nearest step.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func sizesStepAndStop() {
        var s = ReaderSettings()
        #expect(s.larger().shownSize == 21 && s.smaller().shownSize == 17)
        for _ in 0..<20 { s = s.larger() }
        #expect(s.shownSize == 32 && !s.canGrow && s.canShrink)
        for _ in 0..<20 { s = s.smaller() }
        #expect(s.shownSize == 14 && !s.canShrink && s.canGrow)
        #expect(ReaderSettings(size: 20.2).shownSize == 21)
        #expect(ReaderSettings(size: 200).shownSize == 32)
        #expect(ReaderSettings(size: -4).shownSize == 14)
        #expect(ReaderSettings(size: .nan).shownSize == 19)
        #expect(ReaderSettings(size: 18).larger().shownSize == 19, "between two steps it shows the smaller one, and grows from there")
    }

    /// A change in the Aa menu restyles the page in place (it keeps its scroll), with the stylesheet as
    /// a JSON string, so its quotes can't end the script early.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func aChangeRestylesInPlace() throws {
        let script = ReaderArticle.restyleScript(ReaderSettings(font: .serif, theme: .sepia))
        #expect(script.contains("document.getElementById('reader-settings')"))
        #expect(script.contains(#"ui-serif, \"New York\""#))
        #expect(script.contains("#f5ecd9"))
    }

    // MARK: Saved in settings.json

    /// One set for the whole app, saved as four values; a file from before Reader reads the defaults.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theSettingsAreSavedAndReadBack() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).reader == ReaderSettings())
        var s = AppSettings()
        s.reader = ReaderSettings(font: .sans, size: 23, width: .wide, theme: .sepia)
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.reader == ReaderSettings(font: .sans, size: 23, width: .wide, theme: .sepia))
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        #expect(json["readerFont"] as? String == "sans" && json["readerTheme"] as? String == "sepia")
        #expect(json["readerWidth"] as? String == "wide" && json["readerTextSize"] as? Double == 23)
    }

    /// A value a later Cra might write (a new font or theme) keeps the rest of the file, and reads as the
    /// default for that one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func unknownValuesReadAsTheDefault() throws {
        let file = #"{"readerFont":"mono","readerTheme":"midnight","readerWidth":"huge","readerTextSize":"big","pageMargin":4}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(file.utf8))
        #expect(s.reader == ReaderSettings())
        #expect(s.pageMargin == 4)
    }

    /// Not in Arc, so its use is reported like any other choice (Victor, 1 Dec 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theSettingsAreReported() {
        var s = AppSettings()
        s.reader = ReaderSettings(theme: .dark)
        #expect(UsageStats.changedSettings(s)["readerTheme"] == "dark")
        #expect(UsageStats.changedSettings(AppSettings())["readerTheme"] == nil)
    }

    // MARK: Fixture pages, in a real web view

    #if canImport(WebKit)
    /// A newspaper's article page: the article's own text, its heading, picture and link, without the
    /// site's navigation, sidebar, advert, share and subscribe boxes, comments, footer or scripts.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func aNewsArticleIsReadAlone() async throws {
        let page = try await FixturePage.load("news-article.html")
        let article = try #require(try await page.article())
        #expect(article.title == "Lighthouses of the North Sea")
        #expect(article.byline == "Ada Lindqvist")
        #expect(article.text.contains("For two hundred years the lighthouses"))
        #expect(article.text.contains("the logbooks went to the town museum"))
        // The reader puts the title above the byline itself: the article's own heading with it isn't shown twice.
        #expect(!article.html.contains("<h1>"), "the title shows once")
        #expect(article.html.contains("<h2>The keepers</h2>"))
        #expect(article.html.contains(#"<a href="https://example.com/history">history of the service</a>"#))
        #expect(article.html.contains(#"<img src="https://example.com/lighthouse.jpg" alt="The lighthouse at dusk">"#))
        #expect(article.html.contains("<blockquote>"))
        for gone in ["Advertisement", "Most read", "Home", "Share on social media", "Subscribe", "First comment", "Copyright", "document.write"] {
            #expect(!article.html.contains(gone) && !article.text.contains(gone), "\(gone) is left out")
        }
        #expect(!article.html.contains("<script") && !article.html.contains("<form") && !article.html.contains("class="))
        let score = try await page.probe()
        #expect(ReaderArticle.offersReader(score: score), "the URL field offers Reader (\(score))")
    }

    /// A blog with its post in a plain div, no article or main element: the div with the most paragraphs.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func aPostWithoutAnArticleTagIsFound() async throws {
        let page = try await FixturePage.load("blog-without-article-tag.html")
        let article = try #require(try await page.article())
        #expect(article.title == "Sourdough notes")
        #expect(article.text.contains("A starter needs feeding twice a day"))
        #expect(article.text.contains("Bake in a heavy pot"))
        #expect(!article.text.contains("My kitchen") && !article.text.contains("Thanks for reading") && !article.text.contains("Recipes"))
        #expect(ReaderArticle.offersReader(score: try await page.probe()))
    }

    /// A home page's list of links is no article: the URL field offers no Reader there.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func aHomePageOffersNoReader() async throws {
        let page = try await FixturePage.load("home-page.html")
        #expect(!ReaderArticle.offersReader(score: try await page.probe()))
    }

    /// A long hidden block (`display:none` or `visibility:hidden`) next to a shorter visible article
    /// never beats the visible one, and inline script/style inside a `<p>` does not pad the score.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func aHiddenBlockNeverBeatsTheVisibleArticle() async throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/Pages/reader-hidden-block.html")
        let page = try await FixturePage.load(html: String(contentsOf: url, encoding: .utf8), base: URL(string: "https://gazette.example/2026/ferry"))
        let score = try #require(try await page.probe())
        #expect(ReaderArticle.offersReader(score: score), "visible article offers Reader (\(score))")
        #expect(score < 1000, "hidden blocks and inline script/style are excluded (\(score))")
        let article = try #require(try await page.article())
        #expect(article.text.contains("The harbour ferry runs every hour"))
        #expect(!article.text.contains("Hidden boilerplate"))
        #expect(!article.text.contains("Invisible boilerplate"))
        #expect(!article.text.contains("ignored"))
    }

    @MainActor
    @Test
    func resizingKeepsTheVisiblePassage() async throws {
        let html = String(repeating: "<p>Keepers watched the shore through the night.</p>", count: 100)
        let article = ReaderArticle(title: "Lighthouses", html: html, text: "Keepers")
        let page = try await FixturePage.load(html: article.page(), base: nil)
        let position = "document.querySelectorAll('p')[40].getBoundingClientRect().top"
        _ = try await page.evaluate("scrollBy(0, " + position + " - 20)")
        _ = try await page.evaluate(ReaderArticle.restyleScript(ReaderSettings(size: 26, width: .narrow)))
        let offset = try #require(try await page.evaluate(position) as? Double)
        #expect(abs(offset - 20) < 10)
    }

    /// A long address breaks to stay in the column, but a wide table keeps its words whole and scrolls sideways.
    @MainActor
    @Test
    func longWordsWrapAndWideTablesScroll() async throws {
        let row = (1...12).map { "<td>Measurement\($0)</td>" }.joined()
        let address = "https://gazette.example/" + String(repeating: "lighthouse", count: 40)
        let article = ReaderArticle(title: "Lighthouses", html: "<p>\(address)</p><table><tr>\(row)</tr></table>", text: "Keepers")
        let page = try await FixturePage.load(html: article.page(settings: ReaderSettings(width: .narrow)), base: nil)
        #expect(try await page.evaluate("document.documentElement.scrollWidth <= innerWidth") as? Bool == true)
        #expect(try await page.evaluate("(t => t.scrollWidth > t.clientWidth)(document.querySelector('table'))") as? Bool == true)
    }

    /// The reader's page runs no script even in a web view that allows them: a script the article kept
    /// (it can't, but if it did) is refused by the page's own policy.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1202"))
    func theReaderPageRefusesScripts() async throws {
        let article = ReaderArticle(title: "Safe", html: "<p>Text</p><script>document.title = 'ran'</script>", text: "Text")
        let page = try await FixturePage.load(html: article.page(), base: URL(string: "https://reader.invalid/"))
        #expect(try await page.evaluate("document.title") as? String == "Safe")
        // The app's own restyle still runs, and finds the settings stylesheet.
        #expect(try await page.evaluate(ReaderArticle.restyleScript(ReaderSettings(theme: .sepia))) as? Bool == true)
        #expect(try await page.evaluate("getComputedStyle(document.body).backgroundColor") as? String == "rgb(245, 236, 217)")
    }
    #endif
}

#if canImport(WebKit)
/// A fixture page in an offscreen web view, loaded and laid out, for the scripts to read.
@MainActor
final class FixturePage: NSObject, WKNavigationDelegate {
    let view: WKWebView
    private var loaded: CheckedContinuation<Void, Error>?

    private init(view: WKWebView) {
        self.view = view
    }

    static func load(_ name: String) async throws -> FixturePage {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/Reader"))
        // The fixture's own address for its relative links; https so the article keeps them.
        return try await load(html: String(contentsOf: url, encoding: .utf8), base: URL(string: "https://gazette.example/2026/lighthouses"))
    }

    static func load(html: String, base: URL?) async throws -> FixturePage {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: WKWebViewConfiguration())
        let page = FixturePage(view: view)
        view.navigationDelegate = page
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            page.loaded = done
            view.loadHTMLString(html, baseURL: base)
        }
        return page
    }

    func evaluate(_ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { done in
            view.evaluateJavaScript(script) { value, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: value) }
            }
        }
    }

    /// What the reader reads, through the Mac's JSON path.
    func article() async throws -> ReaderArticle? {
        (try await evaluate(ReaderArticle.jsonScript) as? String).flatMap(ReaderArticle.init(json:))
    }

    func probe() async throws -> Double? {
        (try await evaluate(ReaderArticle.probeScript) as? NSNumber)?.doubleValue
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            loaded?.resume()
            loaded = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated {
            loaded?.resume(throwing: error)
            loaded = nil
        }
    }
}
#endif
