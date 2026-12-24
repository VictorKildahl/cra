import AppKit
import CraEngine

/// Find in page for a Little Window or a Peek (#577): the browser window's bar (FindBarView in a
/// FindBarPanel), top trailing over this window's page, finding on that page. The browser window's
/// bar goes through its BrowserManager's tabs; this one has one page, whose search session
/// LittlePageAsk keeps (results of an older search are dropped). In a Peek, with Settings' Ask on Page
/// on and the on-device model ready, the panel shows the browser window's Ask on Page card instead
/// (#1097, AskOnPagePolicy.offered); a Little Window keeps the plain bar.
@MainActor
final class LittleFindBar {
    let overlay = OverlayState()
    /// The page's search, and what Ask on Page reads of it.
    let page: LittlePageAsk
    private(set) var panel: FindBarPanel?
    private var findView: NSView?
    /// The Little Window (or Peek) the bar hangs on.
    private let window: () -> NSWindow?
    /// Its page now.
    private let browser: () -> CraBrowser?
    /// The page's area and how much of its top the window's floating bar covers, on screen.
    private let pageArea: () -> (rect: NSRect, cover: CGFloat)?
    private let kind: AskOnPagePolicy.Window
    /// The card's colour: the space's, as in its browser window.
    private let tone: () -> String
    private let store: SidebarStore?
    private let clock: Scheduler?

    init(window: @escaping () -> NSWindow?, browser: @escaping () -> CraBrowser?, page: @escaping () -> (rect: NSRect, cover: CGFloat)?,
         kind: AskOnPagePolicy.Window = .littleWindow, store: SidebarStore? = nil, clock: Scheduler? = nil,
         spaceID: @escaping () -> UUID? = { nil }, tone: @escaping () -> String = { "#DDDDDD" }) {
        self.window = window
        self.browser = browser
        self.pageArea = page
        self.kind = kind
        self.store = store
        self.clock = clock
        self.tone = tone
        self.page = LittlePageAsk(browser: browser, spaceID: spaceID)
        // Typing searches as it goes, as in the browser window; in a conversation the field only asks.
        overlay.onFindQueryChange = { [weak self] query in
            guard let self, self.overlay.findVisible else { return }
            if self.findsWhileTyping { self.find(query, forward: true) }
            else { self.page.prepareFind(query, matchCase: false, purpose: .ordinary) }
        }
        self.page.onDocument = { [weak self] in self?.pageUpdated() }
    }

    /// Ask on Page's card, in a window that can ask (a Peek), from its first ⌘F.
    private(set) var ask: AskOnPageController?

    private func makeAsk() {
        guard ask == nil, kind != .littleWindow else { return }
        let service = AskOnPageService(browsers: page, settingsStore: store, enabled: { [weak self] in self?.store?.settings.askOnPage == true },
                                       clock: clock)
        let c = AskOnPageController(overlay: overlay, service: service)
        c.onFind = { [weak self] q, forward in self?.find(q, forward: forward) }
        c.onClose = { [weak self] in self?.hide() }
        c.canAskFromFind = { [weak self] query, forward in self?.page.canAskFind(query: query, forward: forward) ?? false }
        c.onResize = { [weak self] in self?.refit() }
        ask = c
    }

    var isShown: Bool { overlay.findVisible }
    private var findsWhileTyping: Bool { ask?.findsWhileTyping ?? true }

    /// Edit ▸ Find's commands on this window's page.
    func perform(_ command: FindCommand) {
        switch command.effect(barShown: overlay.findVisible) {
        case .showBar where command.showsBarWithSelection(barHasKeys: panel?.isKeyWindow == true): showSearchingSelection()
        case .showBar: show()
        case .search(let forward): find(overlay.findQuery, forward: forward)
        case .searchSelection: useSelection()
        }
    }

    func show(focus: Bool = true) {
        guard let window = window() else { return }
        let opening = !overlay.findVisible
        // Opening finds the last search again, from its first match.
        if opening { stop(clearSelection: false) }
        makeAsk()
        syncAsk()
        overlay.findVisible = true
        if opening, !overlay.findQuery.isEmpty { find(overlay.findQuery, forward: true) }
        if focus { overlay.findFocusToken += 1 }
        let panel = self.panel ?? makePanel()
        panel.attach(to: window)
        refit()
        if focus { panel.makeKeyAndOrderFront(nil) } else { panel.orderFront(nil) }
    }

    /// `refocus`: the page takes the keys back if the bar had them (not while the window closes).
    func hide(refocus: Bool = true) {
        guard overlay.findVisible else { return }
        overlay.findVisible = false
        overlay.findMatchCount = nil
        ask?.reset()
        stop(clearSelection: true)
        guard let panel else { return }
        let wasKey = panel.isKeyWindow, hadKeys = panel.holdsFirstResponder
        panel.detach()
        // Typing goes back to the page, unless the keys had already gone elsewhere.
        if refocus, hadKeys, let window = window() {
            if wasKey { window.makeKey() }
            if let b = browser() {
                if let host = b.hostWindow, host.hangs(on: window) { host.makeKey() }
                else if let render = EmbeddedPages.renderView(in: b.containerView) { window.makeFirstResponder(render) }
                b.setFocused(true)
            }
        }
    }

    /// The page moved or changed size, or the window's floating bar came out or went. The card takes
    /// its own size, its top trailing corner where the bar's is.
    func refit() {
        guard overlay.findVisible, let panel, let page = pageArea() else { return }
        let inset = CraMetrics.findBarInset
        let frame: NSRect
        if let ask, ask.state.enabled {
            let available = AskOnPageLayout.frame(preferred: CGSize(width: AskOnPageLayout.maximumWidth, height: .greatestFiniteMagnitude),
                                                  page: page.rect, inset: inset, toolbarOverPage: page.cover).size
            ask.constrain(to: available)
            frame = AskOnPageLayout.frame(preferred: ask.size, page: page.rect, inset: inset, toolbarOverPage: page.cover)
        } else {
            frame = FindBarPlacement.frame(page: page.rect, size: CraMetrics.findBarSize, inset: inset, toolbarOverPage: page.cover)
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// A new document started loading, or the window has a new page: matches of the old one are gone.
    func pageChanged() {
        page.pageChanged()
        overlay.findMatchCount = nil
        overlay.findActiveMatch = 0
        pageUpdated()
    }

    /// The page's address changed without a load (pushState).
    func addressChanged() {
        page.addressChanged()
        pageUpdated()
    }

    /// The page finished loading or its type was read: whether the card can ask follows it, and a
    /// conversation about a page that's gone ends.
    func pageUpdated() {
        guard let ask else { return }
        if overlay.findVisible { syncAsk() } else { ask.service.refresh() }
    }

    /// The window closes, or a Peek goes to wait on its tab.
    func close() {
        hide(refocus: false)
        ask?.reset()
        panel = nil
        findView = nil
    }

    func find(_ query: String, forward: Bool) {
        guard !query.replacingOccurrences(of: "\r", with: "").isEmpty else { stop(clearSelection: true); return }
        page.find(query, forward: forward)
    }

    /// The page's answer: only the current search's counts reach the bar.
    func accept(count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool) {
        guard page.accept(count: count, activeMatch: activeMatch, generation: generation, quote: quote, identifier: identifier,
                          finalUpdate: finalUpdate), overlay.findVisible else { return }
        overlay.findMatchCount = page.findState.count
        overlay.findActiveMatch = page.findState.activeMatch
    }

    /// Ask on Page's card or the plain bar, by the window, the setting and the model, as a browser
    /// window's syncAskOnPage.
    private func syncAsk() {
        guard let ask else { return }
        let enabled = AskOnPagePolicy.offered(in: kind, setting: store?.settings.askOnPage == true,
                                              modelAvailable: AskOnPageLocalModel.isAvailable && TidyTabsService.shared.currentModelAvailable)
        if ask.state.enabled != enabled {
            ask.state.enabled = enabled
            if !enabled { ask.reset() }
        }
        if panel != nil {
            findView?.isHidden = enabled
            ask.view.isHidden = !enabled
        }
        ask.setTone(themeHex: tone())
        if enabled { page.refreshDocument() }
        ask.pageChanged(canAsk: page.askOnPageContext() != nil)
        refit()
    }

    /// Use Selection for Find (⌘E): the selection goes on the find pasteboard, as macOS apps share
    /// it, and the bar searches it.
    private func useSelection() {
        readSelection { [weak self] selection in
            let text = (selection ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, !text.isEmpty else { return }
            let pb = NSPasteboard(name: .find)
            pb.clearContents()
            pb.setString(text, forType: .string)
            self.show(searching: text)
        }
    }

    /// ⌘F waiting for the page's selection; a newer ⌘F replaces it.
    private var selectionWait: ScheduledWork?

    /// Find… (⌘F) as in the browser window: the page's selected text becomes the search; with none,
    /// or the page silent for FindCommand.selectionWait, the bar opens with the last search.
    private func showSearchingSelection() {
        selectionWait?.cancel()
        let wait = (clock ?? LiveScheduler.shared).after(FindCommand.selectionWait) { [weak self] in
            self?.selectionWait = nil
            self?.show()
        }
        selectionWait = wait
        // The page's selection, collapsed to its start as it is read: its find then starts at the selected word.
        let asked = readSelection(params: FindCommand.selectionParams) { [weak self] selection in
            guard let self, self.selectionWait === wait else { return }
            wait.cancel()
            self.selectionWait = nil
            if let query = selection.flatMap(FindCommand.query(fromSelection:)) { self.show(searching: query) } else { self.show() }
        }
        if !asked {
            wait.cancel()
            selectionWait = nil
            show()
        }
    }

    private func show(searching text: String) {
        // Typing doesn't search in a conversation; this explicit Find command still does.
        let needsSearch = overlay.findVisible && (overlay.findQuery == text || !findsWhileTyping)
        overlay.findQuery = text
        show()
        if needsSearch { find(text, forward: true) }
    }

    /// The page's selected text, or nil when the window shows another page by the time it answers.
    /// False when there is no page to ask.
    @discardableResult
    private func readSelection(params: String = #"{"expression":"getSelection().toString()","returnByValue":true}"#,
                               _ done: @escaping (String?) -> Void) -> Bool {
        guard let b = browser() else { return false }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self, weak b] result, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let b, self.browser() === b else { done(nil); return }
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                done((o?["result"] as? [String: Any])?["value"] as? String ?? "")
            }
        }
        return true
    }

    private func stop(clearSelection: Bool) {
        page.stop(clearSelection: clearSelection)
    }

    private func makePanel() -> FindBarPanel {
        let panel = FindBarPanel()
        let view = FindBarView(overlay: overlay, onFind: { [weak self] q, forward in
                                   guard let self, self.findsWhileTyping else { return }
                                   self.find(q, forward: forward)
                               },
                               onClose: { [weak self] in self?.hide() })
        view.frame = panel.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        panel.contentView!.addSubview(view)
        findView = view
        if let ask {
            let card = ask.view
            card.frame = panel.contentView!.bounds
            card.autoresizingMask = [.width, .height]
            panel.contentView!.addSubview(card)
            view.isHidden = ask.state.enabled
            card.isHidden = !ask.state.enabled
        }
        // Little's Find bar stays dark even on a light page. A Peek inherits its owner's appearance.
        panel.appearance = kind == .littleWindow ? NSAppearance(named: .darkAqua) : window()?.appearance
        // In a Peek's card drawn in its browser window; a Little Window keeps the panel.
        if let w = window() as? LittleWindow { panel.draw(in: w) }
        self.panel = panel
        return panel
    }

    /// For `cra://debug?littleFind=<label>`: whether the bar shows, where it sits on the page, what
    /// it searches and how many matches the page reported.
    func readout(_ label: String) -> String {
        guard overlay.findVisible, let panel, let page = pageArea() else { return "little find \(label): visible=0" }
        let editor = panel.firstResponder as? NSTextView
        let focused = editor?.delegate is NSTextField
        let f = panel.frame
        return "little find \(label): visible=1 top=\(Int(page.rect.maxY - f.maxY)) trailing=\(Int(page.rect.maxX - f.maxX)) "
            + "child=\(panel.hangs(on: window()) ? 1 : 0) focused=\(focused ? 1 : 0) "
            + "count=\(overlay.findMatchCount.map(String.init) ?? "none") active=\(overlay.findActiveMatch) query=\(overlay.findQuery)"
    }

    /// For `cra://debug?littleAskOnPage=<label>`: which of the two the panel shows, and the card's state
    /// in the browser window's `askOnPage=` words.
    func askReadout(_ label: String) -> String {
        let shows = !overlay.findVisible || panel == nil ? "none" : ask?.state.enabled == true ? "card" : "bar"
        guard let ask else { return "ask \(label): panel=\(shows) enabled=false canAsk=false messages=0" }
        return ask.readout(label).replacingOccurrences(of: "ask \(label): ", with: "ask \(label): panel=\(shows) ")
    }

    /// For `cra://debug?littleFindState=<label>`: the page's search session, as the browser window's `find` line.
    func findStateReadout(_ label: String) -> String {
        let state = page.findState
        return "little find state \(label): count=\(state.count.map(String.init) ?? "pending") ordinal=\(state.activeMatch) "
            + "final=\(state.finalUpdate) purpose=\(state.request?.purpose == .quote ? "quote" : state.request == nil ? "none" : "ordinary")"
    }

    /// For `cra://debug?key=…&target=littleFind`: the bar's panel, which has the keys while it is up.
    var debugPanel: NSWindow? { overlay.findVisible ? panel?.drawnIn : nil }

    var barHasKeys: Bool { panel?.holdsFirstResponder ?? false }
}
