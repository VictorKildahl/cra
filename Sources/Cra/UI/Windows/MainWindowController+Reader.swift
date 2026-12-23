import AppKit

/// Reader on the Mac (#1202): View ▸ Show Reader (⌥⌘R), the command bar's and the URL field's button show the tab's
/// article over its page (ReaderOverlayView); the same again, the reader's ✕ or Escape go back to the page.
extension MainWindowController {
    /// Whether the selected tab shows Reader: View ▸ Show Reader or Hide Reader.
    var readerShown: Bool { selectedTabID.flatMap { browsers.runtime(for: $0)?.reader } != nil }

    /// Reader over `id`'s page (the selected tab's for nil), or the page again if Reader shows.
    func toggleReader(_ id: UUID? = nil) {
        guard let id = id ?? selectedTabID, let rt = browsers.runtime(for: id) else { return NSSound.beep() }
        if rt.reader != nil { return closeReader(id) }
        browsers.readArticle(id) { [weak self] article in
            guard let self, let rt = self.browsers.runtime(for: id), rt.reader == nil else { return }
            guard let article else {
                CraLog.note("reader: no article on the page")
                if id == self.selectedTabID { self.showToast(L10n.tr("No article to read on this page")) }
                return
            }
            self.openReader(article, in: id)
        }
    }

    private func openReader(_ article: ReaderArticle, in id: UUID) {
        guard let rt = browsers.runtime(for: id) else { return }
        let reader = ReaderOverlayView(tabID: id, article: article, settings: store.settings.reader)
        reader.onClose = { [weak self] in self?.closeReader(id) }
        reader.onLink = { [weak self] url, newTab in self?.followReaderLink(url, newTab: newTab, from: id) }
        reader.onSettings = { [weak self] settings in self?.changeReaderSettings(settings) }
        rt.reader = reader
        CraLog.note("reader open: \(article.text.count) characters, \(article.html.components(separatedBy: "<p").count - 1) paragraphs")
        browserManagerDidUpdate(id)
        if id == selectedTabID { reader.focus() }
    }

    func closeReader(_ id: UUID) {
        guard let rt = browsers.runtime(for: id), let reader = rt.reader as? ReaderOverlayView else { return }
        let hadKeys = reader.hasKeys
        rt.reader = nil
        CraLog.note("reader closed")
        browserManagerDidUpdate(id)
        // The keys go back to the page it covered.
        if hadKeys, id == selectedTabID {
            if let window, let view = rt.pageViews.last, view.window === window, let render = EmbeddedPages.renderView(in: view) {
                window.makeFirstResponder(render)
            }
            rt.browser.setFocused(true)
        }
    }

    /// A link in the article: it opens in the tab, which leaves Reader (the page changes), or with ⌘ in a new tab behind.
    private func followReaderLink(_ url: URL, newTab: Bool, from id: UUID) {
        if newTab {
            _ = store.createTab(url: url.absoluteString, select: false, window: windowID)
            CraLog.note("reader link: new tab behind")
            return
        }
        closeReader(id)
        browsers.runtime(for: id)?.browser.loadURL(url.absoluteString)
    }

    /// The Aa menu: saved for the whole app, and every reader open takes it.
    func changeReaderSettings(_ settings: ReaderSettings) {
        if store.settings.reader != settings { store.settings.reader = settings }
        ReaderOverlayView.applyEverywhere(settings)
        CraLog.note("reader settings: \(settings.font.rawValue) \(Int(settings.shownSize)) \(settings.width.rawValue) \(settings.theme.rawValue)")
    }

    /// Each tab's Reader goes to the card showing that tab, for the pages this window holds: a page on screen in
    /// another window keeps its Reader there.
    func syncReaders() {
        var readers: [UUID: NSView] = [:]
        for (id, rt) in browsers.runtimes {
            guard let reader = rt.reader, rt.pageWindow == nil || rt.pageWindow === window else { continue }
            readers[id] = reader
        }
        if readers.count != shell.readers.count || readers.contains(where: { shell.readers[$0.key] !== $0.value }) {
            shell.readers = readers
        }
    }

    // MARK: cra://debug

    /// cra://debug?reader=<label>: the selected tab's Reader, "offered=<0|1> open=<0|1>" and with it open the article's
    /// title, its characters and the settings it shows ("reader <label>: …").
    func readerReadout() -> String {
        guard let id = selectedTabID, let rt = browsers.runtime(for: id) else { return "no tab" }
        let offered = ReaderArticle.offersReader(score: rt.readerScore) ? 1 : 0
        guard let reader = rt.reader as? ReaderOverlayView else { return "offered=\(offered) open=0" }
        let s = reader.settings
        let shown = reader.superview is PaneCardView && reader.window === window ? 1 : 0
        return "offered=\(offered) open=1 shown=\(shown) keys=\(reader.hasKeys ? 1 : 0) title=\(reader.article.title) "
            + "chars=\(reader.article.text.count) settings=\(s.font.rawValue)/\(Int(s.shownSize))/\(s.width.rawValue)/\(s.theme.rawValue)"
    }

    /// cra://debug?readerEval=<label>&js=<expression>: the expression's value in the selected tab's Reader page.
    func readerEvaluate(_ js: String, completion: @escaping (String) -> Void) {
        guard let reader = selectedTabID.flatMap({ browsers.runtime(for: $0)?.reader as? ReaderOverlayView }) else { return completion("no reader") }
        reader.evaluate(js, completion: completion)
    }
}
