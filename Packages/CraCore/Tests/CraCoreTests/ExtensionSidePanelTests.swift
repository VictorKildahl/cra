import CraCore
import Foundation
import Testing

struct ExtensionSidePanelTests {
    static let metaMask = "nkbihfbeogaeaoehlefnkodbefgpgknn"
    static let panelURL = "chrome-extension://\(metaMask)/sidepanel.html"

    static func params(_ p: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: p) }

    static func request(_ kind: ExtensionSidePanelRequest.Kind, id: String = metaMask, profile: String = "Default",
                        url: String? = nil) -> ExtensionSidePanelRequest {
        ExtensionSidePanelRequest(extensionID: id, profile: profile, kind: kind,
                                  url: url ?? (kind == .close ? "" : "chrome-extension://\(id)/sidepanel.html"), targetID: "T")
    }

    static func shown(_ id: String = metaMask, profile: String = "Default", url: String? = nil) -> ExtensionSidePanelState {
        ExtensionSidePanelState(extensionID: id, profile: profile, url: url ?? "chrome-extension://\(id)/sidepanel.html")
    }

    @Test func decodesTheEvent() throws {
        let r = try #require(ExtensionSidePanelRequest(params: Self.params([
            "id": Self.metaMask, "profile": "Profile 1", "request": "toggle", "url": Self.panelURL, "targetId": "T1",
        ])))
        #expect(r == ExtensionSidePanelRequest(extensionID: Self.metaMask, profile: "Profile 1", kind: .toggle,
                                               url: Self.panelURL, targetID: "T1"))
    }

    @Test func closeNeedsNoPage() throws {
        let r = try #require(ExtensionSidePanelRequest(params: Self.params([
            "id": Self.metaMask, "profile": "Default", "request": "close", "url": "", "targetId": "T1",
        ])))
        #expect(r.kind == .close)
    }

    /// A panel only ever shows the asking extension's own pages.
    @Test(arguments: [
        "https://evil.example/sidepanel.html",
        "chrome-extension://otherextensionid/sidepanel.html",
        "chrome://settings",
        "",
    ])
    func refusesPagesThatAreNotTheExtensions(_ url: String) {
        #expect(ExtensionSidePanelRequest(params: Self.params([
            "id": Self.metaMask, "profile": "Default", "request": "open", "url": url, "targetId": "T1",
        ])) == nil)
    }

    @Test func refusesUnknownRequestsAndMissingFields() {
        #expect(ExtensionSidePanelRequest(params: Self.params([
            "id": Self.metaMask, "profile": "Default", "request": "pin", "url": Self.panelURL, "targetId": "T1",
        ])) == nil)
        #expect(ExtensionSidePanelRequest(params: Self.params([
            "id": Self.metaMask, "profile": "Default", "request": "open", "url": Self.panelURL,
        ])) == nil)
        #expect(ExtensionSidePanelRequest(params: Data("nope".utf8)) == nil)
    }

    // MetaMask's toolbar button (openPanelOnActionClick): a click opens the panel, the next closes it.
    @Test func toggleOpensThenCloses() {
        let toggle = Self.request(.toggle)
        #expect(toggle.change(from: nil) == .show(Self.shown()))
        #expect(toggle.change(from: Self.shown()) == .hide)
    }

    @Test func toggleReplacesAnotherExtensionsPanel() {
        #expect(Self.request(.toggle).change(from: Self.shown("other")) == .show(Self.shown()))
    }

    /// Same extension, another profile's copy: a different panel (its own storage and accounts).
    @Test func anotherProfileIsAnotherPanel() {
        #expect(Self.request(.toggle).change(from: Self.shown(profile: "Profile 1")) == .show(Self.shown()))
        #expect(Self.request(.close).change(from: Self.shown(profile: "Profile 1")) == .none)
    }

    @Test func openShowsOrKeepsOrNavigates() {
        let open = Self.request(.open)
        #expect(open.change(from: nil) == .show(Self.shown()))
        #expect(open.change(from: Self.shown()) == .none)
        let other = "chrome-extension://\(Self.metaMask)/other.html"
        #expect(Self.request(.open, url: other).change(from: Self.shown()) == .show(Self.shown(url: other)))
    }

    @Test func closeOnlyHidesItsOwnPanel() {
        let close = Self.request(.close)
        #expect(close.change(from: Self.shown()) == .hide)
        #expect(close.change(from: Self.shown("other")) == .none)
        #expect(close.change(from: nil) == .none)
    }

    // MARK: Which tab a panel is for

    static let claude = "fcoeoabgfenejglbffodgkkbkcdhcgfn"
    static let first = UUID()
    static let second = UUID()

    /// Claude in Chrome's toolbar button: setOptions({tabId, path: "sidepanel.html?tabId=<id>"}), then open({tabId}).
    static func claudeOpen(_ chromeTab: Int) -> ExtensionSidePanelRequest {
        request(.open, id: claude, url: "chrome-extension://\(claude)/sidepanel.html?tabId=\(chromeTab)")
    }

    /// A panel set up for one tab hides while another tab is in front and comes back with its tab,
    /// as Chrome's does.
    @Test func aTabsPanelShowsOnlyWhileItsTabIsInFront() {
        var panels = ExtensionSidePanels()
        let open = Self.claudeOpen(7)
        let edit = panels.apply(open, tab: Self.first)
        #expect(edit == .show(.tab(Self.first), Self.shown(Self.claude, url: open.url)))
        #expect(panels.shownSlot(for: Self.first) == .tab(Self.first))
        #expect(panels.shownSlot(for: Self.second) == nil)
        #expect(panels.shownSlot(for: nil) == nil)
        #expect(panels.tabs == [Self.first])
    }

    /// MetaMask's panel (the manifest's side_panel.default_path) is the window's: once settled, it
    /// stays on every tab, as before.
    @Test func theWindowsPanelStaysOnEveryTab() {
        var panels = ExtensionSidePanels()
        #expect(panels.apply(Self.request(.toggle), tab: Self.first) == .show(.tab(Self.first), Self.shown()))
        #expect(panels.moveToWindow(from: .tab(Self.first)) == nil)
        #expect(panels.shownSlot(for: Self.first) == .window)
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels.shownSlot(for: nil) == .window)
        #expect(panels.tabs.isEmpty)
        // Its toolbar button on another tab closes it there and everywhere.
        #expect(panels.apply(Self.request(.toggle), tab: Self.second) == .hide(.window))
        #expect(panels.shownSlot(for: Self.first) == nil)
    }

    /// A request with no tab (a Little Window's page) goes straight to the window.
    @Test func aRequestWithNoTabIsTheWindows() {
        var panels = ExtensionSidePanels()
        #expect(panels.apply(Self.request(.open), tab: nil) == .show(.window, Self.shown()))
        #expect(panels.shownSlot(for: Self.second) == .window)
    }

    /// A tab's own panel shows on its tab over the window's, which the other tabs keep.
    @Test func aTabsPanelShowsOverTheWindowsOnItsTab() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.request(.open), tab: nil)
        let open = Self.claudeOpen(7)
        #expect(panels.apply(open, tab: Self.first) == .show(.tab(Self.first), Self.shown(Self.claude, url: open.url)))
        #expect(panels.shownSlot(for: Self.first) == .tab(Self.first))
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels[.window] == Self.shown())
    }

    /// Each tab the extension opens its panel in gets a panel of its own.
    @Test func everyTabKeepsItsOwnPanel() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let second = Self.claudeOpen(8)
        #expect(panels.apply(second, tab: Self.second) == .show(.tab(Self.second), Self.shown(Self.claude, url: second.url)))
        #expect(panels[.tab(Self.first)]?.url.hasSuffix("tabId=7") == true)
        #expect(Set(panels.tabs) == [Self.first, Self.second])
        // Opened again in its tab, a panel already there stays as it is.
        #expect(panels.apply(Self.claudeOpen(7), tab: Self.first) == .none)
    }

    /// Another page of the panel a tab shows (setOptions with a new path, then open) loads in that
    /// tab's slot, and one asked with no tab (a Little Window's page) in the window's. One asked for
    /// a tab while the window's panel shows goes to that tab's slot, as not yet checked.
    @Test func anotherPageStaysInItsSlot() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let tabPage = Self.request(.open, id: Self.claude, url: "chrome-extension://\(Self.claude)/other.html")
        #expect(panels.apply(tabPage, tab: Self.first) == .show(.tab(Self.first), Self.shown(Self.claude, url: tabPage.url)))
        _ = panels.apply(Self.request(.open), tab: nil)
        let other = Self.request(.open, url: "chrome-extension://\(Self.metaMask)/other.html")
        #expect(panels.apply(other, tab: nil) == .show(.window, Self.shown(url: other.url)))
        #expect(panels.apply(Self.request(.open), tab: Self.second) == .show(.tab(Self.second), Self.shown()))
        #expect(panels[.window] == Self.shown(url: other.url))
    }

    /// The window shows MetaMask's panel for every tab, and MetaMask then opens another page for the
    /// tab in front (setOptions with that tabId, then open). The page waits in the tab's slot while
    /// the other tabs keep the window's page, and it moves to the window only when
    /// chrome.sidePanel.getOptions({}) names it. It went into the window's slot and showed on every tab.
    @Test func anotherPageForTheTabInFrontWaitsForItsCheck() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.request(.open), tab: nil)
        let other = Self.request(.open, url: "chrome-extension://\(Self.metaMask)/other.html")
        #expect(panels.apply(other, tab: Self.first) == .show(.tab(Self.first), Self.shown(url: other.url)))
        #expect(panels.shownSlot(for: Self.first) == .tab(Self.first))
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels[.window] == Self.shown())
        // getOptions({}) still names the manifest's page: the new page is the tab's own.
        #expect(panels[.tab(Self.first)]?.isWindowWide(ExtensionSidePanelOptions(path: "sidepanel.html", enabled: true)) == false)
        // setOptions without a tabId named it: it is the window's, in place of the old page.
        #expect(panels[.tab(Self.first)]?.isWindowWide(ExtensionSidePanelOptions(path: "other.html", enabled: true)) == true)
        #expect(panels.moveToWindow(from: .tab(Self.first)) == Self.shown())
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels[.window] == Self.shown(url: other.url))
    }

    /// In a split, a panel of either pane stays on screen while that split is in front: a click
    /// from one pane to the other neither closes it nor opens it again (the panes gave it 360 pt
    /// and took them back each time). A pane with a panel of its own shows its own.
    @Test func aPanelStaysWhileItsTabsSplitIsInFront() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let third = UUID()
        let split = [Self.first, Self.second]
        #expect(panels.shownSlot(for: Self.second, split: split) == .tab(Self.first))
        #expect(panels.shownSlot(for: Self.first, split: split) == .tab(Self.first))
        // A tab out of that split shows none.
        #expect(panels.shownSlot(for: third, split: [third]) == nil)
        #expect(panels.shownSlot(for: Self.second) == nil)
        // Over the window's panel too, and a pane's own panel over the other pane's.
        _ = panels.apply(Self.request(.open), tab: nil)
        #expect(panels.shownSlot(for: Self.second, split: split) == .tab(Self.first))
        #expect(panels.shownSlot(for: third, split: [third]) == .window)
        _ = panels.apply(Self.claudeOpen(8), tab: Self.second)
        #expect(panels.shownSlot(for: Self.second, split: split) == .tab(Self.second))
        #expect(panels.shownSlot(for: Self.first, split: split) == .tab(Self.first))
        #expect(panels.shownSlot(for: third, split: [Self.second, third, Self.first]) == .tab(Self.second))
    }

    /// In a split, the toolbar button of an extension whose button toggles its panel
    /// (openPanelOnActionClick) acts on the panel on screen, which may be the other pane's: a click
    /// in the pane in front closes it. The button saw no panel there and opened a second one.
    @Test func theButtonInASplitTogglesThePanelOnScreen() {
        var panels = ExtensionSidePanels()
        let split = [Self.first, Self.second]
        // Toggled open in the first pane, on a page the extension set for that tab alone.
        let tabPage = Self.request(.toggle, url: "chrome-extension://\(Self.metaMask)/tab.html")
        _ = panels.apply(tabPage, tab: Self.first, split: split)
        #expect(panels.shownSlot(for: Self.second, split: split) == .tab(Self.first))
        // The second pane in front, the same button: the panel on screen closes.
        #expect(panels.apply(Self.request(.toggle), tab: Self.second, split: split) == .hide(.tab(Self.first)))
        #expect(panels.shownSlot(for: Self.second, split: split) == nil)
        #expect(panels.tabs.isEmpty)
        // Another extension's button there opens that extension's panel for the pane in front.
        _ = panels.apply(tabPage, tab: Self.first, split: split)
        let other = Self.request(.toggle, id: Self.claude)
        #expect(panels.apply(other, tab: Self.second, split: split) == .show(.tab(Self.second), Self.shown(Self.claude)))
        #expect(panels[.tab(Self.first)] == Self.shown(url: tabPage.url))
    }

    /// sidePanel.open() and close() with a tabId act on that tab's own panel, in a split too: Chrome
    /// opens and closes a tab's panel on its tab alone (SidePanelService::OpenSidePanelForTab,
    /// CloseSidePanelForTab). So Claude in Chrome's button in the other pane opens that pane's
    /// panel and leaves the first pane's page as it is.
    @Test func openAndCloseForAPaneActOnItsOwnPanel() {
        var panels = ExtensionSidePanels()
        let split = [Self.first, Self.second]
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first, split: split)
        #expect(panels.apply(Self.request(.close, id: Self.claude), tab: Self.second, split: split) == .none)
        #expect(panels.shownSlot(for: Self.second, split: split) == .tab(Self.first))
        let second = Self.claudeOpen(8)
        #expect(panels.apply(second, tab: Self.second, split: split) == .show(.tab(Self.second), Self.shown(Self.claude, url: second.url)))
        #expect(panels[.tab(Self.first)]?.url.hasSuffix("tabId=7") == true)
    }

    /// chrome.sidePanel.close() in the panel page closes that page's panel, whichever tab is in front.
    @Test func thePanelPageClosesItsOwnPanel() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        #expect(panels.apply(Self.request(.close, id: Self.claude), tab: nil, from: .tab(Self.first)) == .hide(.tab(Self.first)))
        #expect(panels.shownSlot(for: Self.first) == nil)
        // With nothing seen, a close does nothing.
        #expect(panels.apply(Self.request(.close, id: Self.claude), tab: Self.second) == .none)
    }

    /// Settling a panel as the window's puts it in place of the window's panel, which goes.
    @Test func movingToTheWindowReplacesItsPanel() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.request(.open, id: "other"), tab: nil)
        _ = panels.apply(Self.request(.toggle), tab: Self.first)
        #expect(panels.moveToWindow(from: .tab(Self.first)) == Self.shown("other"))
        #expect(panels[.window] == Self.shown())
        #expect(panels.moveToWindow(from: .window) == nil)
        #expect(panels.moveToWindow(from: .tab(Self.second)) == nil)
        #expect(panels[.window] == Self.shown())
    }

    /// The page of a tab's panel loads another URL (setOptions with a new path, then open) while
    /// Cra's question about its first page, chrome.sidePanel.getOptions({}), still waits. The late
    /// answer is about a page that has gone, and it changes nothing, also a failed one (nil), as the
    /// old page going away under the question gives. It was applied to the new page, and a failed
    /// answer moved the tab's panel to the window.
    @Test func anAnswerFromAnEarlierLoadChangesNothing() throws {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let asked = try #require(panels.load(in: .tab(Self.first)))
        let next = Self.request(.open, id: Self.claude, url: "chrome-extension://\(Self.claude)/sidepanel.html?tabId=7&step=2")
        #expect(panels.apply(next, tab: Self.first) == .show(.tab(Self.first), Self.shown(Self.claude, url: next.url)))
        #expect(panels.settle(.tab(Self.first), load: asked, options: nil) == .stale)
        let namesNext = ExtensionSidePanelOptions(path: "sidepanel.html?tabId=7&step=2", enabled: true)
        #expect(panels.settle(.tab(Self.first), load: asked, options: namesNext) == .stale)
        #expect(panels.shownSlot(for: Self.second) == nil)
        #expect(panels[.tab(Self.first)] == Self.shown(Self.claude, url: next.url))
        // The answer from the page there now counts: one for no tab elsewhere keeps it with its
        // tab, and a failed one is the window's, as before.
        let now = try #require(panels.load(in: .tab(Self.first)))
        #expect(panels.settle(.tab(Self.first), load: now, options: ExtensionSidePanelOptions(path: nil, enabled: true)) == .tab)
        #expect(panels.settle(.tab(Self.first), load: now, options: nil) == .window)
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels[.window] == Self.shown(Self.claude, url: next.url))
    }

    /// A tab's panel closed and opened again is a new load: the closed page's answer changes
    /// nothing. The window's panel is never settled.
    @Test func aReopenedPanelIsANewLoad() throws {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let closed = try #require(panels.load(in: .tab(Self.first)))
        _ = panels.apply(Self.request(.close, id: Self.claude), tab: Self.first)
        #expect(panels.load(in: .tab(Self.first)) == nil)
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        #expect(panels.load(in: .tab(Self.first)) != closed)
        #expect(panels.settle(.tab(Self.first), load: closed, options: nil) == .stale)
        #expect(panels[.tab(Self.first)] != nil)
        _ = panels.apply(Self.request(.open), tab: nil)
        let window = try #require(panels.load(in: .window))
        #expect(panels.settle(.window, load: window, options: nil) == .stale)
        #expect(panels[.window] == Self.shown())
    }

    /// A tab's panel answered its question for its tab, and its extension then sets its options for
    /// no tab and the tab's own to a new page and opens it. That page is asked again once it has
    /// loaded, and an answer naming it moves the panel to the window. Cra asked only about a panel's
    /// first page, so the panel stayed with its tab and hid on the others. Each page is asked once,
    /// and the window's panel never: a new page of it stays where it is.
    @Test func anotherPageInATabsSlotIsAskedAgain() throws {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let firstLoad = panels.ask(.tab(Self.first))
        let first = try #require(firstLoad)
        #expect(panels.ask(.tab(Self.first)) == nil)
        #expect(panels.settle(.tab(Self.first), load: first, options: ExtensionSidePanelOptions(path: nil, enabled: true)) == .tab)
        let shared = Self.request(.open, id: Self.claude, url: "chrome-extension://\(Self.claude)/sidepanel.html")
        #expect(panels.apply(shared, tab: Self.first) == .show(.tab(Self.first), Self.shown(Self.claude, url: shared.url)))
        let nextLoad = panels.ask(.tab(Self.first))
        let next = try #require(nextLoad)
        #expect(next != first)
        #expect(panels.ask(.tab(Self.first)) == nil)
        let namesShared = ExtensionSidePanelOptions(path: "sidepanel.html", enabled: true)
        #expect(panels.settle(.tab(Self.first), load: next, options: namesShared) == .window)
        #expect(panels.shownSlot(for: Self.second) == .window)
        #expect(panels[.window] == Self.shown(Self.claude, url: shared.url))
        #expect(panels.ask(.window) == nil)
        let other = Self.request(.open, id: Self.claude, url: "chrome-extension://\(Self.claude)/other.html")
        #expect(panels.apply(other, tab: nil) == .show(.window, Self.shown(Self.claude, url: other.url)))
        #expect(panels.ask(.window) == nil)
        #expect(panels.ask(.tab(Self.second)) == nil)
    }

    /// The answer about a tab panel's first page comes back after another page has loaded there
    /// and changes nothing (.stale). The page there gets its own question, with the same rule as a
    /// first page: a failed answer is the window's. Cra asked once per panel, so it was never asked.
    @Test func aPageLoadedWhileTheQuestionWaitsIsAskedInItsTurn() throws {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        let askedLoad = panels.ask(.tab(Self.first))
        let asked = try #require(askedLoad)
        let next = Self.request(.open, id: Self.claude, url: "chrome-extension://\(Self.claude)/sidepanel.html?tabId=7&step=2")
        _ = panels.apply(next, tab: Self.first)
        #expect(panels.settle(.tab(Self.first), load: asked, options: nil) == .stale)
        let nowLoad = panels.ask(.tab(Self.first))
        let now = try #require(nowLoad)
        #expect(panels.settle(.tab(Self.first), load: now, options: nil) == .window)
        #expect(panels[.window] == Self.shown(Self.claude, url: next.url))
    }

    @Test func aClosedTabsPanelIsRemoved() {
        var panels = ExtensionSidePanels()
        _ = panels.apply(Self.claudeOpen(7), tab: Self.first)
        #expect(panels.remove(.tab(Self.first)) != nil)
        #expect(panels.remove(.tab(Self.first)) == nil)
        #expect(panels.shownSlot(for: Self.first) == nil)
    }

    /// The extension's options for no tab say whether a page is its window-wide panel.
    @Test func windowWideIsTheExtensionsPageForNoTab() {
        typealias O = ExtensionSidePanelOptions
        let metaMask = Self.shown()
        #expect(metaMask.isWindowWide(O(path: "sidepanel.html", enabled: true)))
        #expect(metaMask.isWindowWide(O(path: "/sidepanel.html", enabled: nil)))
        #expect(!metaMask.isWindowWide(O(path: "sidepanel.html", enabled: false)))
        #expect(!metaMask.isWindowWide(O(path: "other.html", enabled: true)))
        #expect(!metaMask.isWindowWide(O(path: nil, enabled: true)))
        #expect(!metaMask.isWindowWide(O(path: "", enabled: true)))
        // Claude in Chrome: its page names the tab, the default (if any) does not.
        let claude = Self.shown(Self.claude, url: Self.claudeOpen(7).url)
        #expect(!claude.isWindowWide(O(path: "sidepanel.html", enabled: true)))
        #expect(!claude.isWindowWide(O(path: nil, enabled: true)))
        #expect(claude.isWindowWide(O(path: "sidepanel.html?tabId=7", enabled: true)))
        // A page whose question failed (no chrome.sidePanel, an error) is the window's, as every
        // panel was before tabs had their own.
        #expect(metaMask.isWindowWide(nil))
        #expect(claude.isWindowWide(nil))
    }

    /// The panel page's answer, the JSON string its question returns.
    @Test func optionsReadThePagesAnswer() {
        typealias O = ExtensionSidePanelOptions
        #expect(O(answer: #"{"path":"sidepanel.html","enabled":true}"#) == O(path: "sidepanel.html", enabled: true))
        #expect(O(answer: #"{"path":null,"enabled":null}"#) == O(path: nil, enabled: nil))
        #expect(O(answer: #"{"path":"p.html","enabled":false}"#) == O(path: "p.html", enabled: false))
        #expect(O(answer: nil) == nil)
        #expect(O(answer: "nope") == nil)
        #expect(O(answer: "[1]") == nil)
    }

    @Test func widthStaysWithinLimitsAndLeavesThePageRoom() {
        typealias W = ExtensionSidePanelWidth
        #expect(W.clamp(360, container: 1400, gap: 10) == 360)
        #expect(W.clamp(100, container: 1400, gap: 10) == W.minimum)
        #expect(W.clamp(2000, container: 1400, gap: 10) == W.maximum)
        // 900 pt of content: the page keeps 400 beside a 10 pt gap.
        #expect(W.clamp(600, container: 900, gap: 10) == 490)
        #expect(W.fits(container: 730, gap: 10))
        #expect(!W.fits(container: 729, gap: 10))
    }

    /// A split keeps every pane at its minimum: three side-by-side panes of 200 pt and two 10 pt
    /// gaps need 620 pt, so the panel only shows from 950 pt of content.
    @Test func splitPanesKeepTheirMinimum() {
        typealias W = ExtensionSidePanelWidth
        #expect(W.pageMinimum(panes: 1, paneMinimum: 200, gap: 10) == 400)
        #expect(W.pageMinimum(panes: 2, paneMinimum: 200, gap: 10) == 410)
        let three = W.pageMinimum(panes: 3, paneMinimum: 200, gap: 10)
        #expect(three == 620)
        #expect(!W.fits(container: 762, gap: 10, pages: three))
        #expect(W.fits(container: 950, gap: 10, pages: three))
        #expect(W.clamp(360, container: 1000, gap: 10, pages: three) == 360)
        #expect(W.clamp(500, container: 1000, gap: 10, pages: three) == 370)
        // Stacked panes share the width, so they need only a page's minimum.
        #expect(W.pageMinimum(panes: 3, paneMinimum: 200, gap: 10, sideBySide: false) == 400)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2350"))
    func sidePanelFocusesOnOpenAndReturnsToPageOnClose() {
        typealias F = ExtensionSidePanelFocus
        let tabA = UUID(), tabB = UUID()
        let clear = F.Context()

        // Opening a new panel on screen takes focus; background tabs and re-navigating an open panel do not.
        #expect(F.focusesOnShow(slot: .tab(tabA), shownSlot: .tab(tabA), newPage: true, context: clear))
        #expect(F.focusesOnShow(slot: .window, shownSlot: .window, newPage: true, context: clear))
        #expect(!F.focusesOnShow(slot: .tab(tabA), shownSlot: .tab(tabA), newPage: false, context: clear))
        #expect(!F.focusesOnShow(slot: .tab(tabA), shownSlot: .tab(tabB), newPage: true, context: clear))
        #expect(!F.focusesOnShow(slot: .tab(tabA), shownSlot: nil, newPage: true, context: clear))

        // Another key window (Settings, Little Window, command bar) or in-window surface blocks taking focus.
        let blocked: [F.Context] = [
            .init(otherWindowIsKey: true),
            .init(ownFieldHasKeys: true),
            .init(findBarHasKeys: true),
            .init(peekHasKeys: true),
        ]
        for context in blocked {
            #expect(context.isBlocked)
            #expect(!F.focusesOnShow(slot: .tab(tabA), shownSlot: .tab(tabA), newPage: true, context: context))
            #expect(!F.returnsToPage(hadFocus: true, peekOpen: false, context: context))
        }

        // Closing returns focus to the page only when the panel held it and no Peek covers the page.
        #expect(F.returnsToPage(hadFocus: true, peekOpen: false, context: clear))
        #expect(!F.returnsToPage(hadFocus: false, peekOpen: false, context: clear))
        #expect(!F.returnsToPage(hadFocus: true, peekOpen: true, context: clear))
    }
}
