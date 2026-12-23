import AppKit
import CraEngine

/// What Cra puts on a committed page from its own world, wherever the page is shown: a tab's (BrowserManager), a
/// Little Window's or a Peek's (LittleWindowController), as Arc gives every page it shows the site's boosts and
/// blocking. The filter lists' element hiding, the cookie banner rules, Dark websites' kept-light sheet, the space's
/// theme data and the site's Boost. It holds what the current document was given, so a refresh takes back only what
/// it put there; a page moved from a Little Window into a tab brings its PageStyle along.
@MainActor
final class PageStyle {
    /// What the page's settings say, read by the caller from its store.
    struct Settings {
        var blockCookieBanners: Bool
        var removesAdblockWarnings: Bool
        /// Dark websites' kept-light stylesheet for an address, "" for none or when the engine keeps sites light.
        var keptLightCSS: (String) -> String
        /// The cookie banner rules, nil with Block Cookie Banners off.
        var cookieBannerCSS: () -> String?
        /// The space's theme data, nil when the page gets none.
        var themeCSS: () -> String?
    }

    /// Whether the engine keeps Dark websites' sites light itself, at paint time (the per-WebContents Adaptive Dark
    /// Mode hook): then nothing is injected into the page. Older prebuilt engines fall back to `KeptLightPage.css`.
    static let engineHandlesAdaptiveDark = CraEngineRuntime.responds(to: NSSelectorFromString("setAdaptiveDarkMode:everywhere:sites:lightSubdomainHosts:"))

    private var hasElementHidingStyle = false
    private var recoveryOptions = 0
    /// The page's document runs the filter lists' procedural hiding (#845).
    private var hasProceduralHiding = false
    /// The site (host) the committed page was styled for (list filters, boost), nil until it commits.
    /// Chromium reports a link's or redirect's page committing before its address (#869).
    private var styledSite: String?
    /// The page's document has the kept-light stylesheet: its site is on Dark websites' list (#1452).
    private(set) var keptLight = false
    /// Whether this document needs Cra's fallback Canvas background, nil until probed (#846).
    private var canvasNeedsFallback: Bool?
    /// Whether the fallback stylesheet is currently on this page.
    private var canvasFallbackOn = false
    /// Whether the page's boost has a filter now: a probe answered after the boost went off or lost its filter adds
    /// nothing (#1741).
    private var canvasWanted = false
    /// Counts the page's documents, so a probe answered after the next page committed is dropped.
    private var document = 0
    /// The stylesheet last adopted for this page's Boost, so live edits with unchanged CSS don't repaint.
    private var boostCSS = ""
    /// Queued stylesheet adoptions during `committed(_:settings:)`, flushed in one isolated-world IPC call.
    private var pendingAdopts: [(name: String, css: String)]?

    /// Another document committed: it has nothing adopted, and gets everything its site and settings call for.
    func committed(_ browser: CraBrowser, settings: Settings) {
        hasElementHidingStyle = false
        recoveryOptions = 0
        styledSite = Self.site(of: browser.currentURL)
        canvasNeedsFallback = nil
        document += 1
        canvasFallbackOn = false
        canvasWanted = false
        boostCSS = ""
        hasProceduralHiding = false
        keptLight = false
        pendingAdopts = []
        applyElementHiding(to: browser, settings: settings)
        applyKeptLight(to: browser, settings: settings)
        if let css = settings.themeCSS() { adoptQueued(css, as: "__craArcTheme", in: browser) }
        applyBoost(to: browser, clearing: false)
        if !BlockLists.shared.isPaused(url: browser.currentURL), let css = settings.cookieBannerCSS() { adoptQueued(css, as: "__craCookieBanners", in: browser) }
        if let batch = pendingAdopts, !batch.isEmpty {
            pendingAdopts = nil
            Self.adoptBatch(batch, in: browser)
        } else {
            pendingAdopts = nil
        }
    }

    /// The page's theme data again, for the space it is in now (a page moved into a tab of another space); none
    /// takes back what it had.
    func applyTheme(to browser: CraBrowser, settings: Settings) {
        Self.adopt(settings.themeCSS() ?? "", as: "__craArcTheme", in: browser)
    }

    /// A new load started: nothing is styled until it commits.
    func loadStarted() { styledSite = nil }

    /// A committed page whose address names another site than the one it was styled for: a link's popup (no
    /// address yet) or a page reached through a redirect (google.com/url?q=…), whose address Chromium reports
    /// just after the commit. It gets that site's list filters and boost, replacing what the first guess put on
    /// it (#869). A page's own address change (pushState) stays on its site and styles nothing again.
    func addressChanged(to url: String, in browser: CraBrowser, settings: Settings) {
        guard let styled = styledSite else { return }
        let site = Self.site(of: url)
        guard site != styled, !site.isEmpty else { return }
        styledSite = site
        applyElementHiding(to: browser, settings: settings)
        applyKeptLight(to: browser, settings: settings)
        applyBoost(to: browser)
    }

    private static func site(of url: String) -> String { URL(string: url)?.host?.lowercased() ?? "" }

    /// Dark websites' sites kept light (#1452): on older prebuilt engines without the per-WebContents hook,
    /// a page on a listed site opts out of Chromium's force dark with a stylesheet from Cra's world
    /// (`KeptLightPage`), and loses it when its site leaves the list or the switch goes off. On engines with
    /// the adaptive dark hook, nothing is injected into the page DOM.
    func applyKeptLight(to browser: CraBrowser, settings: Settings) {
        let css = settings.keptLightCSS(browser.currentURL)
        guard keptLight || !css.isEmpty else { return }
        Self.runPageScript(KeptLightPage.script(css), in: browser)
        keptLight = !css.isEmpty
    }

    func applyElementHiding(to browser: CraBrowser, settings: Settings) {
        guard let url = URL(string: browser.currentURL), let scheme = url.scheme,
              ["http", "https"].contains(scheme.lowercased()), let host = url.host else { return }
        let active = !BlockLists.shared.isPaused(url: browser.currentURL)
        let cookies = active && settings.blockCookieBanners
        let listsBlock = BlockLists.shared.blocks(on: PageEngines.engine(of: browser))
        let warnings = active && listsBlock && settings.removesAdblockWarnings
        let options = (cookies ? 1 : 0) + (warnings ? 2 : 0)
        if options != recoveryOptions, let recovery = Self.pageRecovery {
            recoveryOptions = options
            let selectors = CookieBanners.selectors.joined(separator: ",")
            Self.runPageScript("(\(recovery))(\(cookies),\(warnings),\(BrowserManager.jsonString(selectors)))", in: browser)
        }
        applyProceduralHiding(to: browser, selectors: listsBlock ? BlockLists.shared.procedural(for: host) : [])
        let css = listsBlock ? BlockLists.shared.style(for: host) : ""
        guard hasElementHidingStyle || !css.isEmpty else { return }
        // Important declarations in a layer outrank unlayered site author styles.
        let layered = css.isEmpty ? "" : "@layer cra-list-filters {\n" + css + "\n}"
        adoptQueued(layered, as: "__craListFilters", in: browser)
        hasElementHidingStyle = !css.isEmpty
    }

    /// The lists' procedural hiding for the page's site, in Cra's world (FilterPageScripts, #845): a promoted post
    /// found by the text in it, again as the page adds posts. An empty list takes back what an earlier one hid.
    private func applyProceduralHiding(to browser: CraBrowser, selectors: [String]) {
        guard hasProceduralHiding || !selectors.isEmpty,
              let expression = FilterPageScripts.proceduralExpression(selectors),
              let params = try? JSONSerialization.data(withJSONObject: ["expression": expression]),
              let json = String(data: params, encoding: .utf8) else { return }
        browser.evaluate(inIsolatedWorld: PageScript.world, params: json) { _, _ in }
        hasProceduralHiding = !selectors.isEmpty
    }

    /// The page's boost: its stylesheet adopted like the theme data, its script run in the page.
    /// An emptied boost clears what an earlier one adopted. On Cra's Chromium engine its colours go to the engine,
    /// which draws every colour but the page's images through them, as in Arc (#602); WebKit pages keep the
    /// stylesheet's filter. `scripts`: false when only the look changed, so a script that is on doesn't run once more.
    func applyBoost(to browser: CraBrowser, clearing: Bool = true, scripts: Bool = true) {
        let engineTints = Boost.engineDrawsTint(webKitPage: browser is WebKitBrowser)
        let boost = BrowserManager.boostFor?(browser.currentURL, engineTints)
        zoomSite(in: browser)
        // A new document has nothing adopted: no call unless there is a boost to put on it.
        guard boost != nil || clearing else { return }
        let css = boost?.css ?? ""
        // A colour drag with the engine drawing the tint leaves this CSS unchanged; replacing an
        // identical sheet would invalidate paint and flash the page's dark background (#846).
        if !(clearing && boostCSS == css) {
            adoptQueued(css, as: "__craBoost", in: browser)
            boostCSS = css
        }
        applyCanvasFallback(css.contains("filter:"), in: browser)
        if engineTints { browser.setBoostTint(boost?.tint) }
        // Only on the site it is for, by the page's own address: at a redirect's commit Cra can still hold the linking
        // site's (#1740).
        if scripts, let js = boost?.js, !js.isEmpty { browser.executeJavaScript(Boost.script(js, forPageAt: browser.currentURL)) }
    }

    /// The Boost's Size as the site's zoom (BoostZooms, #2320). The page says which site it is on first: at a
    /// redirect's commit Cra can still hold the linking site's address (#1740), and the zoom goes to the page's.
    private func zoomSite(in browser: CraBrowser) {
        let size = BrowserManager.boostSizeFor?(browser.currentURL)
        let host = Self.site(of: browser.currentURL)
        guard !(browser is NativePage), PageEngines.engine(of: browser) == .chromium, !host.isEmpty,
              BoostZoomStore.shared.needsChange(to: size, host: host, in: browser) else { return }
        let params = BrowserManager.jsonObjectString(["expression": "location.hostname", "returnByValue": true])
        let document = document
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak self, weak browser] result, _ in
            DispatchQueue.main.async {
                guard let self, let browser, self.document == document, BrowserManager.stringResult(result) == host,
                      Self.site(of: browser.currentURL) == host else { return }
                // Asked again: another click on Size may have come since.
                BoostZoomStore.shared.change(to: BrowserManager.boostSizeFor?(browser.currentURL), host: host, in: browser)
            }
        }
    }

    /// The page gets its boost again when it is on `host` (the editor's changes, live).
    func reapplyBoost(to browser: CraBrowser, host: String, scripts: Bool = true) {
        guard let site = URL(string: browser.currentURL)?.host.map(Boost.siteHost), site == host || site.hasSuffix("." + host) else { return }
        applyBoost(to: browser, scripts: scripts)
    }

    /// A CSS filter on `html` also needs the page's background inside the filtered subtree, but only
    /// when the page has no background of its own: a fallback would otherwise replace a site's
    /// colours. Both `html` and `body` must compute transparent; a tint-only boost has no CSS filter
    /// and is left alone (#846).
    private func applyCanvasFallback(_ needed: Bool, in browser: CraBrowser) {
        guard !(browser is NativePage), PageEngines.engine(of: browser) == .chromium else { return }
        canvasWanted = needed
        guard needed else {
            if canvasFallbackOn {
                Self.adopt("", as: "__craBoostCanvas", in: browser)
                canvasFallbackOn = false
            }
            return
        }
        // The probe must run once per document: once Cra's Canvas background is adopted, reading it
        // back would see it as the page's own background and toggle the fallback off on every edit.
        if let needs = canvasNeedsFallback {
            if needs != canvasFallbackOn {
                Self.adopt(needs ? "html { background-color: Canvas !important; }" : "", as: "__craBoostCanvas", in: browser)
                canvasFallbackOn = needs
            }
            return
        }
        // Read once the page has loaded: at commit a site's stylesheet (one its script adds, or a slow
        // file) isn't applied yet, and its dark background would read as none (#846). A page that never
        // finishes loading is read after five seconds.
        let js = "/*__craBoostCanvas*/new Promise(done=>{const read=()=>{"
            + "const h=getComputedStyle(document.documentElement).backgroundColor;"
            + "const b=getComputedStyle(document.body||document.documentElement).backgroundColor;"
            + "const clear=s=>!s||s==='transparent'||s==='rgba(0, 0, 0, 0)';"
            + "done(clear(h)&&clear(b)?'yes':'no');};"
            + "if(document.readyState==='complete')return read();"
            + "const t=setTimeout(read,5000);addEventListener('load',()=>{clearTimeout(t);read();},{once:true});})"
        let params = BrowserManager.jsonObjectString(["expression": js, "returnByValue": true, "awaitPromise": true])
        let document = document
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak self, weak browser] result, _ in
            DispatchQueue.main.async {
                guard let self, let browser, self.document == document,
                      let answer = BrowserManager.stringResult(result) else { return }
                let needs = answer == "yes"
                self.canvasNeedsFallback = needs
                // Kept for the document either way; put on only while the boost still has its filter (#1741).
                if needs, self.canvasWanted, !self.canvasFallbackOn {
                    Self.adopt("html { background-color: Canvas !important; }", as: "__craBoostCanvas", in: browser)
                    self.canvasFallbackOn = true
                }
            }
        }
    }

    private static let pageRecovery = Bundle.main.url(forResource: "page-recovery", withExtension: "js", subdirectory: "blocklist")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    private func adoptQueued(_ css: String, as name: String, in browser: CraBrowser) {
        if pendingAdopts != nil {
            pendingAdopts?.append((name, css))
        } else {
            Self.adopt(css, as: name, in: browser)
        }
    }

    private static func adoptBatch(_ batch: [(name: String, css: String)], in browser: CraBrowser) {
        if batch.count == 1, let first = batch.first {
            adopt(first.css, as: first.name, in: browser)
            return
        }
        let payload = batch.map { [$0.name, $0.css] }
        guard let literal = String(data: (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data(), encoding: .utf8) else { return }
        let script = "(()=>{const added=[];for(const [n,c] of \(literal)){let s=window[n];if(!s){s=window[n]=new CSSStyleSheet();added.push(s);}s.replaceSync(c);}if(added.length)document.adoptedStyleSheets=[...document.adoptedStyleSheets,...added];})()"
        runPageScript(script, in: browser)
    }

    /// A stylesheet adopted by the page's document from Cra's world, kept under `name` there so a
    /// later commit of the same document replaces it.
    private static func adopt(_ css: String, as name: String, in browser: CraBrowser) {
        guard let literal = String(data: (try? JSONSerialization.data(withJSONObject: [css], options: [])) ?? Data(), encoding: .utf8) else { return }
        let script = "(()=>{let s=window.\(name);if(!s){s=window.\(name)=new CSSStyleSheet();"
            + "document.adoptedStyleSheets=[...document.adoptedStyleSheets,s];}s.replaceSync(\(literal)[0]);})()"
        runPageScript(script, in: browser)
    }

    private static func runPageScript(_ script: String, in browser: CraBrowser) {
        guard let params = try? JSONSerialization.data(withJSONObject: ["expression": script]),
              let json = String(data: params, encoding: .utf8) else { return }
        browser.evaluate(inIsolatedWorld: PageScript.world, params: json) { _, _ in }
    }
}
