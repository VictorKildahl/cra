import CraCore
import Foundation
import Testing

struct LinkSummaryTests {
    private func u(_ s: String) -> URL { URL(string: s)! }

    // MARK: - Which hovers show a card

    @Test func autoSitesAreArcsThree() {
        #expect(LinkSummaryPolicy.autoSite(page: u("https://news.ycombinator.com/")) == .hackerNews)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://news.ycombinator.com/item?id=1")) == .hackerNews)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://x.com/home")) == .x)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://twitter.com/someone/status/1")) == .x)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://www.google.com/search?q=swift")) == .google)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://www.google.co.uk/search?q=london")) == .google)
        #expect(LinkSummaryPolicy.autoSite(page: u("https://google.fr/search?q=paris")) == .google)
        for s in ["https://mail.google.com/mail/u/0/", "https://google.evil.com/search?q=x", "https://duckduckgo.com/?q=x",
                  "https://www.bing.com/search?q=x", "https://www.threads.net/", "https://github.com/VictorKildahl/cra",
                  "file:///tmp/page.html"] {
            #expect(LinkSummaryPolicy.autoSite(page: u(s)) == nil, "\(s)")
        }
        #expect(LinkSummaryPolicy.autoSite(page: nil) == nil)
    }

    @Test func arcsSelectorsPickTheLinksPerSite() {
        #expect(LinkSummaryPolicy.selectors(for: .hackerNews) == [".title .titleline > a"])
        #expect(LinkSummaryPolicy.selectors(for: .x).count == 3)
        #expect(LinkSummaryPolicy.selectors(for: .google).first == "#search a")
        #expect(!LinkSummaryPolicy.selectors(for: .google).contains { $0.contains("rhs") })
        let script = LinkSummaryPolicy.hoverScript(pointer: CGPoint(x: 0.25, y: 0.5), site: .hackerNews)
        #expect(script.contains(#"[".title .titleline > a"]"#))
        #expect(script.contains("elementFromPoint(0.25 * vv.width"))
        #expect(LinkSummaryPolicy.hoverScript(pointer: .zero, site: nil).contains("const arc = [].some"))
    }

    @Test func whichCardARestedHoverOpens() {
        let hn = u("https://news.ycombinator.com/news")
        let story = u("https://www.blender.org/")
        let comments = u("https://news.ycombinator.com/item?id=1")
        // A hover alone: only Arc's links on its sites.
        #expect(LinkSummaryPolicy.kind(link: story, page: hn, shiftHeld: false, arcLink: true) == .summary)
        #expect(LinkSummaryPolicy.kind(link: comments, page: hn, shiftHeld: false, arcLink: false) == nil)
        #expect(LinkSummaryPolicy.kind(link: story, page: u("https://example.com/"), shiftHeld: false, arcLink: true) == nil)
        // Shift held as the pointer arrived: the summary, or the small card within the site.
        #expect(LinkSummaryPolicy.kind(link: comments, page: hn, shiftHeld: true, arcLink: false) == .link)
        #expect(LinkSummaryPolicy.kind(link: u("https://www.iana.org/help/example-domains"), page: u("https://example.com/"),
                                       shiftHeld: true, arcLink: false) == .summary)
        #expect(LinkSummaryPolicy.kind(link: story, page: nil, shiftHeld: true, arcLink: false) == .summary)
        #expect(LinkSummaryPolicy.mayOpen(page: hn, shiftHeld: false))
        #expect(!LinkSummaryPolicy.mayOpen(page: u("https://example.com/"), shiftHeld: false))
        #expect(LinkSummaryPolicy.mayOpen(page: u("https://example.com/"), shiftHeld: true))
        #expect(LinkSummaryPolicy.rest == .seconds(1))
    }

    @Test func smallCardShowsTheAddressWithoutScheme() {
        #expect(LinkSummaryPolicy.displayAddress(u("https://news.ycombinator.com/item?id=50422069")) == "news.ycombinator.com/item?id=50422069")
        #expect(LinkSummaryPolicy.displayAddress(u("http://www.example.com/")) == "example.com")
        #expect(LinkSummaryPolicy.displayAddress(u("https://example.com/a/")) == "example.com/a/")
    }

    // MARK: - Which links may be fetched

    @Test func onlyPublicWebPagesArePreviewed() {
        let page = u("https://example.com/blog/article?x=1")
        #expect(LinkSummaryPolicy.canPreview(link: u("https://example.org/about"), page: page))
        #expect(LinkSummaryPolicy.canPreview(link: u("http://example.com/other"), page: page))
        #expect(LinkSummaryPolicy.canPreview(link: u("https://8.8.8.8/"), page: page))
        #expect(!LinkSummaryPolicy.canPreview(link: u("https://example.com/blog/article?x=1#comments"), page: page))
        #expect(!LinkSummaryPolicy.canPreview(link: nil))
        for s in ["javascript:void(0)", "mailto:hello@example.com", "cra://settings", "about:blank", "file:///etc/hosts",
                  "http://localhost:3000/", "http://app.localhost/", "http://127.0.0.1:8080/", "http://127.1:8765/",
                  "http://[::1]:8765/", "http://[fe80::1]/", "http://10.0.0.1/", "http://172.16.4.2/", "http://172.31.0.1/",
                  "http://192.168.1.1/", "http://169.254.169.254/latest/meta-data", "http://100.64.0.1/", "http://0.0.0.0/",
                  "http://router/", "http://printer.local/", "http://nas.lan/", "http://wiki.corp/", "http://x.home.arpa/",
                  "http://localhost./"] {
            #expect(!LinkSummaryPolicy.canPreview(link: u(s), page: page), "\(s)")
        }
        #expect(LinkSummaryPolicy.isPublicHost("172.32.0.1"))
        #expect(LinkSummaryPolicy.isPublicHost("crabrowser.app."))
    }

    @Test func everyFetchTargetIsCanonicalPublicAndCredentialFree() {
        let base = u("https://EXAMPLE.com/directory/page")
        #expect(LinkSummaryFetchPolicy.target("../final#quote", relativeTo: base, httpsOnly: true) == u("https://example.com/final"))
        #expect(LinkSummaryFetchPolicy.target("http://example.com:80", httpsOnly: true) == u("https://example.com/"))
        #expect(LinkSummaryFetchPolicy.target("https://example.com:443/", httpsOnly: false) == u("https://example.com/"))
        for raw in ["http://127.0.0.1/", "http://0177.0.0.1/", "http://0x7f.0.0.1/", "http://2130706433/",
                    "http://10.0.0.1/", "http://printer.local/", "http://[::1]/", "file:///tmp/page.html",
                    "https://user@example.com/", "https://:password@example.com/", "javascript:alert(1)"] {
            #expect(LinkSummaryFetchPolicy.target(raw, httpsOnly: false) == nil, "no request may start for \(raw)")
        }
    }

    @Test func httpsOnlyUpgradesTheFetch() {
        #expect(LinkSummaryPolicy.fetchURL(for: u("http://example.com/a?b=1"), httpsOnly: true) == u("https://example.com/a?b=1"))
        #expect(LinkSummaryPolicy.fetchURL(for: u("http://example.com:80/a"), httpsOnly: true) == u("https://example.com/a"))
        #expect(LinkSummaryPolicy.fetchURL(for: u("http://example.com/a"), httpsOnly: false) == u("http://example.com/a"))
        #expect(LinkSummaryPolicy.fetchURL(for: u("https://example.com/a"), httpsOnly: true) == u("https://example.com/a"))
    }

    @Test func googleSearchQueryFocusesTheCard() {
        #expect(LinkSummaryPolicy.searchQuery(page: u("https://www.google.com/search?q=best+pizza+oslo&hl=en")) == "best pizza oslo")
        #expect(LinkSummaryPolicy.searchQuery(page: u("https://www.google.com/search?q=c%2B%2B+%26+rust")) == "c++ & rust")
        #expect(LinkSummaryPolicy.searchQuery(page: u("https://www.google.com/search?hl=en")) == nil)
        #expect(LinkSummaryPolicy.searchQuery(page: u("https://news.ycombinator.com/?q=x")) == nil)
    }

    // MARK: - Page text

    @Test func extractsTitleDescriptionAndArticleText() {
        let html = """
        <!DOCTYPE html><html><head>
            <title>Swift 6.0 Released &amp; Details &mdash; Swift.org</title>
            <meta content='Swift 6 brings "complete" concurrency checks.' name='description'>
            <style>body { font-size: 14px; }</style>
            <script>console.log("analytics");</script>
        </head><body>
            <nav><a href="/">Home</a> Blog Docs</nav>
            <article>
                <h1>Swift 6</h1>
                <p>Swift 6 is now available. It brings data-race safety by default.</p>
                <script>track()</script><!-- hidden -->
            </article>
            <footer>&copy; 2026 Apple Inc. &#8212; &#x2014;</footer>
        </body></html>
        """
        let e = LinkSummaryContent.extractText(from: html)
        #expect(e.title == "Swift 6.0 Released & Details — Swift.org")
        #expect(e.description == "Swift 6 brings \"complete\" concurrency checks.")
        #expect(e.bodyText == "Swift 6 Swift 6 is now available. It brings data-race safety by default.")
    }

    @Test func fallsBackToOpenGraphAndWholeBody() {
        let html = """
        <html><head><meta property="og:title" content="Cra"><meta property="og:description" content="A native browser for macOS."></head>
        <body><p>Welcome to&nbsp;Cra &#8212; fast.</p></body></html>
        """
        let e = LinkSummaryContent.extractText(from: html)
        #expect(e.title == "Cra")
        #expect(e.description == "A native browser for macOS.")
        #expect(e.bodyText == "Welcome to Cra — fast.")
    }

    @Test func bannerPictureIsThePagesShareImage() {
        let page = u("https://foldableflight.com/planes/")
        let html = #"<html><head><meta property="og:image" content="/img/hero.png?w=1&amp;h=2"><meta name="twitter:image" content="https://x.example/t.png"></head><body></body></html>"#
        let e = LinkSummaryContent.extractText(from: html)
        #expect(e.image == "/img/hero.png?w=1&h=2")
        #expect(e.imageURL(page: page) == u("https://foldableflight.com/img/hero.png?w=1&h=2"))
        #expect(LinkSummaryContent.extractText(from: #"<head><meta name="twitter:image" content="https://x.example/t.png"></head>"#).image == "https://x.example/t.png")
        #expect(LinkSummaryContent.Extracted(image: "http://192.168.1.1/cam.jpg").imageURL(page: page) == nil)
        #expect(LinkSummaryContent.Extracted(image: "data:image/png;base64,AAAA").imageURL(page: page) == nil)
        #expect(LinkSummaryContent.Extracted().imageURL(page: page) == nil)
    }

    @Test func decodesEntitiesOnce() {
        #expect(LinkSummaryContent.cleanHTMLText("  Hello &amp; welcome &quot;friends&quot; &ndash; &#39;Cra&#39;   ") == "Hello & welcome \"friends\" – 'Cra'")
        // &amp;lt; is the text "&lt;", not "<".
        #expect(LinkSummaryContent.cleanHTMLText("a &amp;lt; b &#xZZ; &#128512;") == "a &lt; b &#xZZ; 😀")
    }

    @Test func caps() {
        let big = "<html><head><title>Big</title></head><body>" + String(repeating: "<p>Some long paragraph text here.</p>", count: 20_000)
            + "<p>FAR AWAY</p></body></html>"
        let e = LinkSummaryContent.extractText(from: big)
        #expect(e.title == "Big")
        #expect(e.bodyText.count == LinkSummaryContent.maxContentLength)
        #expect(!e.bodyText.contains("FAR AWAY"))
        #expect(LinkSummaryContent.extractText(from: "").bodyText.isEmpty)
    }

    @Test func metaAttributesDoNotCrossMatchOrMisScanQuotes() {
        let embeddedSingle = #"<head><meta property="og:description" content="Use name='keywords' in HTML"></head>"#
        #expect(LinkSummaryContent.extractText(from: embeddedSingle).description == "Use name='keywords' in HTML")

        let embeddedDouble = #"<head><meta content='Say content="fake"' name='description'></head>"#
        #expect(LinkSummaryContent.extractText(from: embeddedDouble).description == #"Say content="fake""#)

        let duplicateFirstWins = #"<head><meta name='description' content='first' name="keywords" content="second"></head>"#
        #expect(LinkSummaryContent.extractText(from: duplicateFirstWins).description == "first")

        let unquotedAndCase = #"<head><meta itemscope NAME = DESCRIPTION CONTENT = Hello /></head>"#
        #expect(LinkSummaryContent.extractText(from: unquotedAndCase).description == "Hello")

        let slashAfterName = #"<head><meta/name="twitter:description" content="Slash attr"></head>"#
        #expect(LinkSummaryContent.extractText(from: slashAfterName).description == "Slash attr")

        let quotedAngleBracket = #"<head><meta content="a > b" name="description"></head>"#
        #expect(LinkSummaryContent.extractText(from: quotedAngleBracket).description == "a > b")

        let boundaries = #"<head><meta-info name="description" content="wrong-tag"><meta data-name="description" content="wrong-attr"></head>"#
        #expect(LinkSummaryContent.extractText(from: boundaries).description == nil)

        let emptyFallsThrough = #"<head><meta name="description" content=""><meta property="og:description" content="Fallback"></head>"#
        #expect(LinkSummaryContent.extractText(from: emptyFallsThrough).description == "Fallback")

        let unclosedQuote = #"<head><meta name="description" content="unclosed"#
        #expect(LinkSummaryContent.extractText(from: unclosedQuote).description == nil)
    }

    @Test func headIgnoresCommentsScriptsAndFakeHeadEnd() {
        let html = """
        <html><head>
            <!-- <meta name="description" content="commented"> </head> -->
            <script>const s = "</head><meta name='description' content='scripted'><title>Fake</title>";</script>
            <style>/* <meta name="description" content="styled"> */</style>
            <template><meta name="description" content="templated"></template>
            <noscript><meta name="description" content="noscript"></noscript>
            <meta content="</head>" name="og:title">
            <title>Real Title</title>
            <meta name="description" content="Real Description">
        </head><body><p>Real body.</p></body></html>
        """
        let e = LinkSummaryContent.extractText(from: html)
        #expect(e.title == "Real Title")
        #expect(e.description == "Real Description")
        #expect(e.bodyText == "Real body.")
    }

    @Test func stripsNonContentBeforeExtractingArticleOrMain() {
        let articleHTML = """
        <html><head><title>T</title></head><body>
            <!-- <article>Comment article</article> -->
            <script>const fake = "<article>Script article</article>";</script>
            <style>/* <article>Style article</article> */</style>
            <template><article>Template article</article></template>
            <noscript><article>Noscript article</article></noscript>
            <svg><article>SVG article</article></svg>
            <nav>Nav noise</nav>
            <article><p>Real story.</p></article>
            <footer>Footer noise</footer>
            <script>const tail = "</article>";</script>
        </body></html>
        """
        #expect(LinkSummaryContent.extractText(from: articleHTML).bodyText == "Real story.")

        let mainHTML = """
        <html><body>
            <!-- <main>Fake</main> -->
            <script>const m = "<main>Script main</main>";</script>
            <main><p>Real main.</p></main>
            <footer>Footer noise</footer>
            <script>const end = "</main>";</script>
        </body></html>
        """
        #expect(LinkSummaryContent.extractText(from: mainHTML).bodyText == "Real main.")

        let commentWins = #"<body><!-- <script> -->Visible one<script>hidden()</script></body>"#
        #expect(LinkSummaryContent.extractText(from: commentWins).bodyText == "Visible one")

        let scriptWinsOverComment = #"<body><script>var s = "<!--";</script>Visible two<!-- --></body>"#
        #expect(LinkSummaryContent.extractText(from: scriptWinsOverComment).bodyText == "Visible two")

        let scriptWinsOverStyle = #"<body><script>var s = "<style>fake";</script>Visible three<style>p{}</style></body>"#
        #expect(LinkSummaryContent.extractText(from: scriptWinsOverStyle).bodyText == "Visible three")

        let commentInsideScript = "<body><script><!--\nhidden();\n--></script>Visible four</body>"
        #expect(LinkSummaryContent.extractText(from: commentInsideScript).bodyText == "Visible four")

        let customTags = "<body><styled-card>Card</styled-card> <scripted-demo>Demo</scripted-demo> <svg-icon>Icon</svg-icon> <template-box>Box</template-box> <noscript-fallback>Note</noscript-fallback> <article-card>Custom</article-card> <main-nav>Nav</main-nav></body>"
        #expect(LinkSummaryContent.extractText(from: customTags).bodyText == "Card Demo Icon Box Note Custom Nav")

        let quotedAngleAndCase = #"<body><script data-x="a>b">secret()</SCRIPT ><img alt="a > b" src="x.png"><p>Clean.</p></body>"#
        #expect(LinkSummaryContent.extractText(from: quotedAngleAndCase).bodyText == "Clean.")

        let nestedNonContent = "<body><svg><svg></svg><text>nested svg</text></svg><template><template></template><p>nested template</p></template><noscript><noscript></noscript><p>nested noscript</p></noscript><p>After.</p></body>"
        #expect(LinkSummaryContent.extractText(from: nestedNonContent).bodyText == "After.")

        let selfClosingSVG = #"<body><svg viewBox="0 0 1 1" /><p>Keep me.</p><svg><text>Drop</text></svg></body>"#
        #expect(LinkSummaryContent.extractText(from: selfClosingSVG).bodyText == "Keep me.")

        let nestedArticle = "<body><article>Outer <article>Inner</article> Tail.</article><footer>Footer</footer></body>"
        #expect(LinkSummaryContent.extractText(from: nestedArticle).bodyText == "Outer Inner Tail.")


        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><script>unclosed secret").bodyText == "Before.")
        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><!-- unclosed comment").bodyText == "Before.")
        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><style>body{}").bodyText == "Before.")
        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><svg><text>x</text>").bodyText == "Before.")
        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><template><p>x</p>").bodyText == "Before.")
        #expect(LinkSummaryContent.extractText(from: "<body><p>Before.</p><noscript><p>x</p>").bodyText == "Before.")

        let scriptInsideTemplate = #"<body><template><script>const x = "</template>";</script><p>Hidden</p></template><p>Real</p></body>"#
        #expect(LinkSummaryContent.extractText(from: scriptInsideTemplate).bodyText == "Real")

        let unclosedQuoteInTemplateScript = #"<body><template><script>const x = "<div data-a=\"unclosed";</script></template><p>Real</p></body>"#
        #expect(LinkSummaryContent.extractText(from: unclosedQuoteInTemplateScript).bodyText == "Real")

        let styleInsideTemplate = #"<body><template><style>/* </template> */</style><p>Hidden</p></template><p>Real</p></body>"#
        #expect(LinkSummaryContent.extractText(from: styleInsideTemplate).bodyText == "Real")

        let unclosedTitle = "<head><title>Forgot close</head><body><script>secret()</script><p>Real body.</p></body>"
        let ut = LinkSummaryContent.extractText(from: unclosedTitle)
        #expect(ut.title == nil)
        #expect(ut.bodyText == "Real body.")

        let doctypeAndLessThan = "<!DOCTYPE html><body><p>2 < 3</p></body>"
        #expect(LinkSummaryContent.extractText(from: doctypeAndLessThan).bodyText == "2 < 3")
    }

    /// A front page or a feed marks every card as an article: the text runs from the first to the last, not only the first card.
    @Test func aPageOfSeveralArticlesKeepsThemAll() {
        let feed = "<body><nav>Nav</nav><article>First.</article><h2>More</h2><article>Second.</article><footer>Footer</footer><script>\"</article>\"</script></body>"
        #expect(LinkSummaryContent.extractText(from: feed).bodyText == "First. More Second.")

        let lastUnclosed = "<body><article>First.</article><article>Second.</article><footer>Footer</footer><article>Cut off"
        #expect(LinkSummaryContent.extractText(from: lastUnclosed).bodyText == "First. Second.")

        let innerUnclosed = "<body><article>Outer <article>Inner</article><footer>Footer</footer></body>"
        #expect(LinkSummaryContent.extractText(from: innerUnclosed).bodyText == "Outer Inner")
    }

    /// Looking for each title's end again made a page of unclosed titles take seconds.
    /// A title is text: a tag written in it is neither the page's description nor the start of its body.
    @Test func tagsInATitleAreText() {
        let fake = LinkSummaryContent.extractText(from: #"<head><title>Using <meta name="description" content="fake"> in HTML</title><meta name="description" content="Real description"></head><body><p>Body.</p></body>"#)
        #expect(fake.title == #"Using <meta name="description" content="fake"> in HTML"#)
        #expect(fake.description == "Real description")

        let openQuote = LinkSummaryContent.extractText(from: #"<head><title>Why <a href="broken> fails</title><meta name="description" content="Real description"></head><body><p>Body.</p></body>"#)
        #expect(openQuote.title == #"Why <a href="broken> fails"#)
        #expect(openQuote.description == "Real description")

        // Without a </head> the title is read with the body.
        let noHead = LinkSummaryContent.extractText(from: #"<title>Why <a href="broken> fails</title><p>Real body text.</p>"#)
        #expect(noHead.bodyText.contains("Real body text."))
        let article = LinkSummaryContent.extractText(from: "<title>Using <article> tags</title><nav>Nav</nav><article><p>Real story.</p></article><footer>Footer</footer>")
        #expect(article.title == "Using <article> tags")
        #expect(article.bodyText == "Real story.")

        // Entities in a title are still decoded once.
        #expect(LinkSummaryContent.extractText(from: "<head><title>A &amp;lt; B &lt; C < D</title></head>").title == "A &lt; B < C < D")
    }

    /// `<script … />` ends there in an SVG; the text after the drawing is the page's.
    @Test func selfClosingScriptAndStyleInAnSVGKeepTheText() {
        for tag in [#"<script href="a.js" />"#, "<style />"] {
            let page = LinkSummaryContent.extractText(from: "<body><svg>\(tag)</svg><p>Real body text.</p></body>")
            #expect(page.bodyText == "Real body text.", "\(tag)")
        }
        // In HTML the slash means nothing: the script runs to its end tag.
        #expect(LinkSummaryContent.extractText(from: "<body><script/>var a = 1</script><p>Text.</p></body>").bodyText == "Text.")
    }

    @Test(.timeLimit(.minutes(1))) func unclosedTitlesTakeOnePass() {
        let titles = String(repeating: "<title>", count: 57_000)
        #expect(LinkSummaryContent.extractText(from: titles).title == nil)
        #expect(LinkSummaryContent.extractText(from: "<head>" + titles + "</head><body>Body.</body>").bodyText == "Body.")
    }

    @Test func extractTextHandlesAdversarialLargeHTMLQuickly() {
        let metaSpam = "<head>" + String(repeating: #"<meta content="a='b' c='d' > "#, count: 10_000) + "</head>"
        #expect(LinkSummaryContent.extractText(from: metaSpam).description == nil)

        let scriptSpam = "<body>" + String(repeating: "<article>x</article>", count: 20_000)
        #expect(LinkSummaryContent.extractText(from: scriptSpam).bodyText.hasPrefix("x"))

        let unclosedTags = "<body>" + String(repeating: "<div data-a=\"", count: 30_000)
        #expect(LinkSummaryContent.extractText(from: unclosedTags).bodyText.isEmpty)
    }

    // MARK: - The model's answer

    @Test func promptIsArcsWithTheSearchAndLanguage() {
        let content = LinkSummaryContent.Extracted(title: "Pizza", description: "Best slices", bodyText: "Text.")
        let p = LinkSummaryPrompt.prompt(url: "https://example.com/p", content: content, searchQuery: "pizza oslo", language: "English")
        #expect(p.contains("<webpage>\nURL: https://example.com/p\nTitle: Pizza\nDescription: Best slices\nText.\n</webpage>"))
        #expect(p.contains("'pizza oslo'"))
        #expect(p.hasSuffix("Write responses (but not JSON keys) in English."), "Arc's wording without its markdown request: the card is plain text")
        let bare = LinkSummaryPrompt.prompt(url: "https://e.com", content: .init(), searchQuery: nil, language: "Danish")
        #expect(!bare.contains("search query"))
        #expect(LinkSummaryPrompt.instructions.contains("glanceable \"answer card\""))
    }

    @Test func recoveredPromptKeepsResponseKeysEnglish() {
        let prompt = LinkSummaryPrompt.prompt(url: "https://example.com/p", content: .init(bodyText: "Useful text"),
                                             searchQuery: "pizza oslo", language: "Spanish")
        #expect(prompt.contains("Write responses (but not JSON keys) in Spanish"))
        #expect(prompt.contains("User search query: 'pizza oslo'"), "the query is data for the optional generated focus, not a second model input")
        #expect(!prompt.contains("Focus the answer card on the user's search query:"))
    }

    @Test func optionalSummaryAndFocusHaveDifferentRoles() {
        let details: [LinkSummaryResult.Detail] = [
            .init(label: "Price", icon: "tag", info: "Costs twenty euros"),
            .init(label: "Choice", icon: "star", info: "A recommended local option")
        ]
        let answer = LinkSummaryPrompt.Answer(blocked: false, userQuestion: "Price", quickSummary: nil, details: details)
        let result = LinkSummaryPrompt.result(url: u("https://example.com"), title: "Page", answer: answer, final: true)
        #expect(result?.quickSummary == nil)
        #expect(result?.details == details, "missing optional summary still permits useful details")
        let both = LinkSummaryPrompt.Answer(blocked: false, userQuestion: "Price", quickSummary: "Costs twenty euros", details: details)
        #expect(LinkSummaryPrompt.result(url: u("https://example.com"), title: nil, answer: both, final: true)?.quickSummary == "Costs twenty euros")
        #expect(LinkSummaryPrompt.result(url: u("https://example.com"), title: nil,
                                        answer: .init(blocked: false, userQuestion: "Price", quickSummary: nil, details: [])) == nil,
                "a generated focus alone is never displayed as the quick summary")
    }

    @Test func finalDetailsAreCompleteButStreamingStaysPermissive() {
        let incomplete = LinkSummaryResult.Detail(label: "", icon: "", info: "Progressive text")
        let partial = LinkSummaryPrompt.Answer(blocked: false, quickSummary: nil, details: [incomplete])
        #expect(LinkSummaryPrompt.result(url: u("https://example.com"), title: nil, answer: partial)?.details.count == 1)
        #expect(LinkSummaryPrompt.result(url: u("https://example.com"), title: nil, answer: partial, final: true) == nil)
        #expect(LinkSummaryPrompt.result(url: u("https://example.com"), title: nil,
                                        answer: .init(blocked: false, quickSummary: "Only summary", details: []), final: true) == nil)
    }

    @Test func responseLanguageUsesPreferredLanguageWithEnglishFallback() {
        #expect(LinkSummaryPrompt.responseLanguage(preferredLanguages: ["es-ES", "en-US"]) == "Spanish")
        #expect(LinkSummaryPrompt.responseLanguage(preferredLanguages: ["ja-JP"]) == "Japanese")
        #expect(LinkSummaryPrompt.responseLanguage(preferredLanguages: []) == "English")
        #expect(LinkSummaryPrompt.responseLanguage(preferredLanguages: ["zz"]) == "English")
        #expect(LinkSummaryPrompt.instructions == "As a concise and helpful summarizer, create a glanceable \"answer card\" containing the most important information from the webpage. Capture the tone, perspective and POV of the writer.")
    }

    @Test func combinedPromptBoundsMetadataQueryAndUnicode() {
        let huge = String(repeating: "界👩🏽‍💻e\u{301}", count: 2_000)
        let prompt = LinkSummaryPrompt.prompt(url: "https://example.com/" + huge,
                                             content: .init(title: huge, description: huge, bodyText: huge),
                                             searchQuery: huge, language: huge)
        #expect(prompt.utf8.count <= 3_328, "all actual transmitted fields and wrappers share one UTF-8 budget")
        #expect(prompt.count <= 3_328)
        #expect(prompt.contains("</webpage>"))
        #expect(prompt.hasSuffix("."))
    }

    @Test func fittedPayloadPreservesCharactersAndUsefulFieldShares() {
        let text = String(repeating: "界👩🏽‍💻e\u{301}", count: 1_000)
        let content = LinkSummaryContent.Extracted(title: text, description: text, bodyText: text)
        let normal = LinkSummaryPrompt.fitted(url: "https://example.com/" + text, content: content,
                                             searchQuery: "rare needle query", language: "Japanese")
        let compact = LinkSummaryPrompt.fitted(url: "https://example.com/" + text, content: content,
                                              searchQuery: "rare needle query", language: "Japanese", compact: true)
        for (input, limit) in [(normal, 3_328), (compact, 1_664)] {
            #expect(input.prompt.utf8.count <= limit && input.prompt.count <= limit)
            #expect(!input.content.bodyText.isEmpty && !input.content.title!.isEmpty && !input.content.description!.isEmpty)
            #expect(Array(text).starts(with: Array(input.content.bodyText)), "body clipping preserves whole graphemes")
            #expect(Array(text).starts(with: Array(input.content.title!)))
            #expect(input.prompt.components(separatedBy: "rare needle query").count == 2, "the current query is transmitted once")
            #expect(input.language == "Japanese")
        }
        #expect(compact.prompt.utf8.count < normal.prompt.utf8.count)
        let giantCharacter = "e" + String(repeating: "\u{301}", count: 2_000)
        let giant = LinkSummaryPrompt.fitted(url: giantCharacter, content: .init(title: giantCharacter, bodyText: giantCharacter),
                                            searchQuery: giantCharacter, language: giantCharacter)
        #expect(giant.url.isEmpty && giant.content.title == "" && giant.content.bodyText.isEmpty && giant.searchQuery == nil)
        #expect(giant.language == "English", "an unrepresentable bounded language uses the existing fallback")
    }

    @Test func theFirstAttemptKeepsAWholePageOfText() {
        // The budget once cut the page to about 900 bytes; the model should see what the card did before.
        let body = String(repeating: "Blender adds splats. ", count: 200).prefix(LinkSummaryContent.maxContentLength)
        let input = LinkSummaryPrompt.fitted(url: "https://www.blender.org/download/releases/5-3/",
                                            content: .init(title: String(repeating: "t", count: 500), description: String(repeating: "d", count: 500),
                                                           bodyText: String(body)),
                                            searchQuery: String(repeating: "q", count: 500), language: "English")
        #expect(input.content.bodyText == String(body), "2,400 characters of English page text fit beside the longest fields")
        let compact = LinkSummaryPrompt.fitted(url: "https://www.blender.org/", content: .init(bodyText: String(body)),
                                              searchQuery: nil, language: "English", compact: true)
        #expect(compact.prompt.utf8.count <= LinkSummaryPrompt.maximumPromptBytes / 2 && compact.content.bodyText.count < body.count, "the retry after an overflow sends at most half the budget")
    }

    @Test func combinedContextBudgetReservesOutputAndSafety() {
        #expect(LinkSummaryPrompt.fitsContext(inputTokens: 2_816, contextSize: 4_096))
        #expect(!LinkSummaryPrompt.fitsContext(inputTokens: 2_817, contextSize: 4_096))
        #expect(!LinkSummaryPrompt.fitsContext(inputTokens: 1, contextSize: 1_279))
        #expect(!LinkSummaryPrompt.fitsContext(inputTokens: -1, contextSize: 4_096))
        let payload = LinkSummaryPrompt.fitted(url: String(repeating: "u", count: 10_000),
                                              content: .init(title: String(repeating: "t", count: 10_000),
                                                             description: String(repeating: "d", count: 10_000),
                                                             bodyText: String(repeating: "b", count: 10_000)),
                                              searchQuery: String(repeating: "q", count: 10_000), language: "English")
        #expect(payload.prompt.utf8.count <= LinkSummaryPrompt.maximumPromptBytes)
        #expect(LinkSummaryPrompt.responseTokenLimit == 1_024 && LinkSummaryPrompt.contextSafetyMargin == 256)
    }

    @Test func answerBecomesACard() {
        let url = u("https://www.blender.org/download/releases/5-3/")
        let answer = LinkSummaryPrompt.Answer(blocked: false, quickSummary: " **Gaussian splats** arrive ", details: [
            .init(label: "Highlights:", icon: "sparkles", info: "Splat rendering in Cycles and EEVEE"),
            .init(label: "Empty", icon: "x", info: "  "),
            .init(label: "Price", icon: "tag", info: "\"Free and open source\""),
            .init(label: "3", icon: "3.circle", info: "Three"),
            .init(label: "4", icon: "4.circle", info: "Four"),
            .init(label: "5", icon: "5.circle", info: "Five"),
        ])
        let r = LinkSummaryPrompt.result(url: url, title: " Blender 5.3 ", answer: answer)
        #expect(r?.title == "Blender 5.3")
        #expect(r?.host == "blender.org")
        #expect(r?.quickSummary == "Gaussian splats arrive")
        #expect(r?.details.map(\.label) == ["Highlights", "Price", "3", "4"])
        #expect(r?.details[1].info == "Free and open source")
        #expect(LinkSummaryPrompt.result(url: url, title: nil, answer: answer)?.title == "blender.org")
    }

    @Test func blockedOrEmptyAnswerHasNoPreview() {
        let url = u("https://example.com/")
        let detail = LinkSummaryResult.Detail(label: "A", icon: "a.circle", info: "Something")
        #expect(LinkSummaryPrompt.result(url: url, title: "T", answer: .init(blocked: true, quickSummary: "Hi", details: [detail])) == nil)
        #expect(LinkSummaryPrompt.result(url: url, title: "T", answer: .init(blocked: false, quickSummary: " ", details: [])) == nil)
        #expect(LinkSummaryPrompt.result(url: url, title: "T", answer: .init(blocked: false, quickSummary: "Only this", details: []))?.details == [])
    }

    @Test func fakeModelAnswersFromThePage() {
        let a = LinkSummaryPrompt.fakeAnswer(content: .init(title: "T", description: "D", bodyText: "First sentence here. Second one is here too."))
        #expect(a.quickSummary == "D")
        #expect(a.details.map(\.info) == ["First sentence here", "Second one is here too"])
        #expect(LinkSummaryPrompt.fakeAnswer(content: .init()).blocked)
    }

    // MARK: - Placement

    @Test func cardHangsUnderTheLinkLikeArcs() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let size = CGSize(width: 300, height: 335)
        // Arc's measured card: the link's text starts at 416 pt, the card at 409; 6 pt under the link.
        let link = CGRect(x: 416, y: 900, width: 280, height: 16)
        #expect(LinkSummaryCardLayout.origin(size: size, link: link, pointer: .zero, screen: screen) == CGPoint(x: 409, y: 559))
        // No room under it: above the link.
        let low = CGRect(x: 416, y: 100, width: 280, height: 16)
        #expect(LinkSummaryCardLayout.origin(size: size, link: low, pointer: .zero, screen: screen) == CGPoint(x: 409, y: 122))
        // Near the right edge and with no link frame: under the pointer, kept on the screen.
        let right = LinkSummaryCardLayout.origin(size: size, link: nil, pointer: CGPoint(x: 1700, y: 700), screen: screen)
        #expect(right == CGPoint(x: 1420, y: 349))
        // A second screen to the left (negative x).
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        #expect(LinkSummaryCardLayout.origin(size: size, link: CGRect(x: -1925, y: 500, width: 50, height: 16), pointer: .zero, screen: left).x == -1912)
    }

    // MARK: - Share menu

    @Test func copyAsTextIsArcsFormat() {
        // Arc 1.171's Copy as Text for a Google result (10 Nov 2026), with Cra's attribution.
        let r = LinkSummaryResult(url: "https://www.youtube.com/watch?v=0tR7dlqDu3E", title: "T", host: "youtube.com",
                                  quickSummary: "Best paper airplane for distance.", details: [
            .init(label: "Record Holder", icon: "trophy", info: "2026 world record for distance."),
            .init(label: "Video Link", icon: "video", info: "Watch on YouTube for instructions."),
            .init(label: "Technique", icon: "pencil", info: "Learn folding techniques for optimal flight."),
            .init(label: "Materials", icon: "paperplane", info: "Use lightweight paper for best results."),
        ])
        #expect(LinkSummaryShare.text(r, attribution: "AI Summary by Cra") == """
            Best paper airplane for distance.
            🏆 Record Holder: 2026 world record for distance.
            📹 Video Link: Watch on YouTube for instructions.
            ✏️ Technique: Learn folding techniques for optimal flight.
            ✈️ Materials: Use lightweight paper for best results.
            AI Summary by Cra
            https://www.youtube.com/watch?v=0tR7dlqDu3E
            """)
    }

    @Test func symbolsBecomeEmoji() {
        #expect(LinkSummaryShare.emoji(forSymbol: "trophy.fill") == "🏆")
        #expect(LinkSummaryShare.emoji(forSymbol: "video.circle") == "📹")
        #expect(LinkSummaryShare.emoji(forSymbol: "fork.knife") == "🍴")
        #expect(LinkSummaryShare.emoji(forSymbol: "Fork.Knife.Circle") == "🍴")
        #expect(LinkSummaryShare.emoji(forSymbol: "person.2.fill") == "👥")
        #expect(LinkSummaryShare.emoji(forSymbol: "building.2") == "🏢")
        #expect(LinkSummaryShare.emoji(forSymbol: "no.such.symbol") == "•")
        #expect(LinkSummaryShare.emoji(forSymbol: "") == "•")
    }

    // MARK: - Cache

    private func request(_ link: String = "https://example.com/private", profile: String? = nil,
                         httpsOnly: Bool = false, query: String? = nil, language: String = "English") -> LinkSummaryRequest {
        LinkSummaryRequest(link: u(link), profilePath: profile, httpsOnly: httpsOnly, searchQuery: query, language: language)
    }

    @Test func failedPreviewCanBeRetried() {
        var cache = LinkSummaryCache()
        cache.store(nil, for: request())
        #expect(cache.lookup(request()) == nil,
                "A temporary preview failure must not become a cached no-preview result")
        #expect(cache.count == 0)
        let recovered = LinkSummaryResult(url: "https://example.com/private", title: "Recovered", host: "example.com",
                                          quickSummary: "Available again", details: [])
        cache.store(recovered, for: request())
        #expect(cache.lookup(request()) == recovered)
    }

    @Test func cachedPreviewNeverCrossesFetchOrModelContexts() {
        let original = request(profile: "/profiles/a", query: "price")
        let variants = [
            request(profile: "/profiles/b", query: "price"),
            request(query: "price"),
            request(profile: "/profiles/a", query: "reviews"),
            request(profile: "/profiles/a"),
            request(profile: "/profiles/a", query: "price", language: "Danish"),
            request(profile: "/profiles/a", httpsOnly: true, query: "price"),
            request("https://example.com/other", profile: "/profiles/a", query: "price"),
        ]
        var cache = LinkSummaryCache()
        let privateCard = LinkSummaryResult(url: original.link.absoluteString, title: "Profile A's page", host: "example.com",
                                            quickSummary: "Account-specific information", details: [])
        cache.store(privateCard, for: original)
        #expect(cache.lookup(request(profile: "/profiles/a", query: "price")) == privateCard)
        for context in variants {
            #expect(cache.lookup(context) == nil, "A cached preview must not cross profile, query, language or HTTPS context")
        }
    }

    @Test func relativePreviewLinksKeepEscapesWhenResolved() {
        let base = u("http://example.org/posts/page")
        let target = LinkSummaryFetchPolicy.target("../items?filter[]=red%20blue&sku=A%26B#section", relativeTo: base, httpsOnly: true)
        #expect(target?.absoluteString == "https://example.org/items?filter%5B%5D=red%20blue&sku=A%26B")
        let content = LinkSummaryContent.Extracted(image: "../images/A%20B/[1].png")
        #expect(content.imageURL(page: base)?.absoluteString == "http://example.org/images/A%20B/%5B1%5D.png")
    }

    @Test func requestCapturesDefaultProfileAndEffectiveFetchURL() {
        let defaultRequest = request("http://example.com/private", httpsOnly: true, query: "price", language: "Danish")
        #expect(defaultRequest.profile == .default)
        #expect(defaultRequest.profilePath == nil)
        #expect(defaultRequest == request("http://example.com/private", profile: "", httpsOnly: true, query: "price", language: "Danish"))
        #expect(defaultRequest.link == u("http://example.com/private"))
        #expect(defaultRequest.fetchURL == u("https://example.com/private"))
        #expect(defaultRequest.searchQuery == "price")
        #expect(defaultRequest.language == "Danish")
        let named = request(profile: "/profiles/a")
        #expect(named.profile == .path("/profiles/a"))
        #expect(named.profilePath == "/profiles/a")
    }

    @Test func sameLinkDoesNotIdentifyTheOriginatingDocument() {
        let runtime = NSObject(), replacement = NSObject()
        let window = UUID(), tab = UUID()
        let page = u("https://www.google.com/search?q=price")
        func context(_ window: UUID, _ tab: UUID, _ runtime: NSObject, _ revision: UInt, _ page: URL?) -> LinkSummaryContext {
            .init(request: request(), page: page, windowID: window, tabID: tab,
                  runtimeID: ObjectIdentifier(runtime), navigationRevision: revision)
        }
        let original = context(window, tab, runtime, 1, page)
        #expect(original == context(window, tab, runtime, 1, page))
        let changes = [context(UUID(), tab, runtime, 1, page), context(window, UUID(), runtime, 1, page),
                       context(window, tab, replacement, 1, page), context(window, tab, runtime, 2, page),
                       context(window, tab, runtime, 1, u("https://www.google.com/search?q=reviews"))]
        for changed in changes {
            #expect(original != changed, "same-URL preview work must be scoped to its window, tab, runtime, revision and source page")
        }
    }

    @Test func cacheKeepsTheNewest() {
        var c = LinkSummaryCache(limit: 2)
        let a = request("https://a.example"), b = request("https://b.example"), third = request("https://c.example")
        let r = LinkSummaryResult(url: "https://a.example", title: "A", host: "a.example", quickSummary: nil, details: [])
        c.store(r, for: a)
        c.store(r, for: b)
        c.store(r, for: a)  // stored again: "b" is now the oldest
        c.store(r, for: third)
        #expect(c.count == 2)
        #expect(c.lookup(b) == nil)
        #expect(c.lookup(a) == r)
        #expect(c.lookup(third) == r)
    }

    // MARK: - Settings

    @Test func fiveSecondPreviewsIsOffByDefaultAndRoundTrips() throws {
        #expect(AppSettings().fiveSecondPreviews == false)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).fiveSecondPreviews == false)
        var on = AppSettings()
        on.fiveSecondPreviews = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).fiveSecondPreviews)
    }
}
