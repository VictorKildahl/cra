import CraCore
import Foundation
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
import Testing

/// The Boosts that come with Cra (BuiltInBoosts): on from the start, turned off but never deleted, and
/// always this Cra's version of them.
struct BuiltInBoostsTests {
    private let webStore = BuiltInBoosts.webStore

    @Test func aDataFolderWithoutBoostsHasTheBuiltInsOn() {
        let boosts = BuiltInBoosts.merged([], off: [])
        #expect(boosts.map(\.id) == BuiltInBoosts.all.map(\.id))
        #expect(boosts.allSatisfy { $0.enabled })
    }

    @Test func theUsersOwnBoostsComeFirstAsSaved() {
        var mine = Boost(host: "example.com")
        mine.css = "body { color: red; }"
        let boosts = BuiltInBoosts.merged([mine], off: [])
        #expect(boosts.first == mine)
        #expect(boosts.dropFirst().map(\.id) == BuiltInBoosts.all.map(\.id))
    }

    @Test func aBuiltInTurnedOffStaysOff() {
        let boosts = BuiltInBoosts.merged([], off: [webStore.id])
        #expect(boosts.first { $0.id == webStore.id }?.enabled == false)
        #expect(BuiltInBoosts.off(in: boosts) == [webStore.id])
        var on = boosts
        if let i = on.firstIndex(where: { $0.id == webStore.id }) { on[i].enabled = true }
        #expect(BuiltInBoosts.off(in: on).isEmpty)
    }

    /// A built-in is never saved whole, so an update that changes its selectors reaches everyone.
    @Test func anUpdateBringsTheBuiltInsNewVersion() {
        var stale = webStore
        stale.css = ".old { display: none !important; }"
        stale.js = ""
        stale.enabled = false
        let boosts = BuiltInBoosts.merged([stale], off: [])
        #expect(boosts.filter { $0.id == webStore.id } == [webStore])
    }

    @Test func boostsJSONKeepsOnlyTheUsersOwn() {
        let mine = Boost(host: "example.com")
        let boosts = BuiltInBoosts.merged([mine], off: [webStore.id])
        #expect(BuiltInBoosts.saved(boosts) == [mine])
    }

    /// Library ▸ Boosts turns a built-in off instead.
    @Test func aBuiltInIsNeverDeleted() {
        let mine = Boost(host: "example.com")
        let boosts = BuiltInBoosts.merged([mine], off: [])
        #expect(BuiltInBoosts.deleting(webStore.id, from: boosts) == boosts)
        #expect(BuiltInBoosts.deleting(mine.id, from: boosts) == BuiltInBoosts.all)
        #expect(BuiltInBoosts.isBuiltIn(webStore.id) && !BuiltInBoosts.isBuiltIn(mine.id))
    }

    /// Arc 1.176.0 renames the Web Store's install button and takes its "Switch to Chrome" banner and
    /// dialogs away with a hidden extension of its own (its background.js); Cra lets no extension run on the
    /// store, so the same stylesheet and script come as a Boost.
    @Test func theWebStoreBoostIsArcsOnTheStoreOnly() {
        #expect(webStore.host == "chromewebstore.google.com" && webStore.enabled)
        let all = BuiltInBoosts.merged([], off: [])
        let detail = "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh"
        #expect(Boost.applying(to: detail, from: all).map(\.id) == [webStore.id])
        #expect(Boost.applying(to: "https://www.google.com/", from: all).isEmpty)
        #expect(Boost.applying(to: detail, from: BuiltInBoosts.merged([], off: [webStore.id])).isEmpty)
        // Arc's stylesheet, selector for selector.
        for selector in [#"div[role="dialog"]:has(a[href*="google.com/chrome"])"#,
                         #"div[role="dialog"]:has(path[d="M11 7h2v2h-2zm0 4h2v6h-2z"])"#,
                         #"div[aria-label="Info"]:has(button[aria-label*="Chrome"])"#] {
            #expect(webStore.stylesheet.contains(selector), "\(selector) is hidden")
        }
        #expect(webStore.stylesheet.hasSuffix("{ display: none !important; }"))
    }

    /// Google's newer "Switch to Chrome?" popup ("Google recommends using Chrome when using extensions and themes.",
    /// No thanks / Yes) came after Arc's development stopped, and Arc 1.176.0 still shows it. Google's account bar
    /// shows it in its callout: `<iframe name="callout">` from ogs.google.com, in a 370 × 186 box under the bar
    /// (measured on the store in a test copy, 30 Nov 2026), where no selector of Arc's reaches. Hiding it is a
    /// deviation from Arc. The box goes with its frame, so nothing invisible lies over the install button.
    @Test func theWebStoreBoostHidesGooglesSwitchToChromePopup() {
        #expect(webStore.stylesheet.contains(#"div:has(> iframe[name="callout"])"#))
    }

    #if canImport(JavaScriptCore)
    /// The store's markup as far as Arc's script reads it, in plain objects: the install button's label,
    /// the "Switch to Chrome" dialog (found by its link to google.com/chrome) and the Info banner.
    private func store(_ labels: [String]) throws -> JSContext {
        let page = try #require(JSContext())
        page.evaluateScript("""
        var window = this, removed = [], observers = 0, timers = 0;
        var Node = { TEXT_NODE: 3, ELEMENT_NODE: 1 };
        function MutationObserver() { this.observe = target => { if (target === document.body) observers++; }; }
        function setInterval() { timers++; return 1; }
        function clearInterval() {}
        const el = o => Object.assign({ remove() { removed.push(this.name); }, closest() { return this.dialog || null; },
          querySelector() { return null; }, querySelectorAll() { return []; }, matches() { return false; },
          childNodes: [], parentElement: null }, o);
        var spans = \(labels).map(t => el({ name: t, textContent: t }));
        var link = el({ name: 'link', dialog: el({ name: 'switch dialog' }) });
        var banner = el({ name: 'info banner', querySelector: s => s === 'button[aria-label*="Chrome"]' ? {} : null });
        var document = { readyState: 'complete', body: {}, addEventListener() {},
          querySelector: s => s === 'div[role="dialog"] a[href*="google.com/chrome"]' ? link : null,
          querySelectorAll: s => s === 'div > button > span' ? spans : s === 'div[aria-label="Info"]' ? [banner] : [] };
        """)
        return page
    }

    /// Only the button's word changes: "Add to Chrome" is "Add to Cra", as Arc puts its own name there.
    @Test func theWebStoreScriptRenamesTheButtonAndRemovesTheSwitchPrompts() throws {
        let page = try store(["Add to Chrome", "Remove from Chrome"])
        page.evaluateScript(webStore.js)
        #expect(page.exception == nil, "\(page.exception?.toString() ?? "")")
        #expect(page.evaluateScript("spans.map(s => s.textContent).join('|')").toString() == "Add to Cra|Remove from Cra")
        #expect(page.evaluateScript("removed.join('|')").toString().contains("switch dialog"))
        #expect(page.evaluateScript("removed.join('|')").toString().contains("info banner"))
        // Run again on the same document (a redirect restyles it): one watcher on the page, as in Arc.
        page.evaluateScript(webStore.js)
        #expect(page.evaluateScript("observers").toInt32() == 1 && page.evaluateScript("timers").toInt32() == 1)
    }
    #endif
}
