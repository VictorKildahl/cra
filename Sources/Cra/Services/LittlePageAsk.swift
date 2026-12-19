import AppKit
import CraEngine

/// A Peek's one page, as Ask on Page reads it (#1097): what BrowserManager+AskOnPage does for a browser
/// window's tabs, on the page of a Little Window or a Peek. It holds that window's find session too, so
/// a quote's Find on Page and the bar's own search are one session, as in a browser window.
@MainActor
final class LittlePageAsk: AskOnPagePageSource {
    /// Stands for a tab in AskOnPageContext: one per window, so a conversation never moves to another's page.
    let id = UUID()
    private let browser: () -> CraBrowser?
    /// The space the Peek covers, whose profile change ends the conversation as a tab's would.
    private let spaceID: () -> UUID?
    /// The page's document type was read: whether it can be asked about may have changed.
    var onDocument: () -> Void = {}
    private(set) var findState = AskOnPage.FindState()
    private var findOwner: AskOnPageContext?
    /// A new document, or a new address on this one: what was read and found on the old one is stale.
    private var navigationRevision: UInt = 0
    private var document: AskOnPageDocumentSnapshot?
    private var documentRead: (id: UUID, context: AskOnPageContext)?
    private var quoteOperation: AskOnPageQuoteOperation?

    init(browser: @escaping () -> CraBrowser?, spaceID: @escaping () -> UUID?) {
        self.browser = browser
        self.spaceID = spaceID
    }

    // MARK: The page

    func findPageContext() -> AskOnPageContext? {
        guard let b = browser(), b.isCreated, !b.isClosed else { return nil }
        return AskOnPageContext(tabID: id, spaceID: spaceID() ?? id, runtime: ObjectIdentifier(b), navigationRevision: navigationRevision,
                                focusRevision: 0, url: b.currentURL, profilePath: b.profilePath, incognito: b.isIncognito)
    }

    /// A new document started loading, or the window has a new page: its search and reads are over.
    func pageChanged() {
        navigationRevision &+= 1
        retireQuote()
        findOwner = nil
        findState.clear()
        document = nil
        documentRead = nil
    }

    /// The page's own address changed without a load (pushState): reads of the old address are stale, while
    /// the bar's search goes on as it did.
    func addressChanged() {
        navigationRevision &+= 1
        retireQuote()
        document = nil
        documentRead = nil
    }

    func askOnPageContext() -> AskOnPageContext? {
        guard let b = browser(), !b.isLoading, let context = findPageContext(), let document, document.context == context,
              let url = URL(string: context.url),
              AskOnPagePolicy.canAsk(page: url, incognito: context.incognito,
                                    documentKind: AskOnPageDocument.kind(url: url, mimeType: document.mimeType)) else { return nil }
        return context
    }

    func isCurrentAskOnPage(_ context: AskOnPageContext) -> Bool { askOnPageContext() == context }

    /// The document's type, read without its text, before the card offers to ask (BrowserManager's refreshAskOnPageDocument).
    func refreshDocument() {
        guard let b = browser(), !b.isLoading, let context = findPageContext(),
              AskOnPagePolicy.canAsk(page: URL(string: context.url), incognito: context.incognito, documentKind: .unknown) else {
            document = nil; documentRead = nil
            return
        }
        if document?.context == context || documentRead?.context == context { return }
        document = nil
        let id = UUID()
        documentRead = (id, context)
        b.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluation(AskOnPageDocument.probe)) { [weak self, weak b] result, error in
            DispatchQueue.main.async {
                guard let self, self.documentRead?.id == id else { return }
                self.documentRead = nil
                guard let b, self.browser() === b, self.findPageContext() == context, !b.isLoading, error == nil,
                      let mime = AskOnPageDocument.mimeType(result, url: context.url) else { return }
                self.document = AskOnPageDocumentSnapshot(context: context, mimeType: mime)
                self.onDocument()
            }
        }
    }

    func askOnPageSnapshot(_ context: AskOnPageContext, completion: @escaping (AskOnPagePrompt.Page?) -> Void) {
        guard isCurrentAskOnPage(context), let b = browser() else { completion(nil); return }
        b.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluation(AskOnPageContent.script)) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, error == nil, self.isCurrentAskOnPage(context) else { completion(nil); return }
                completion(AskOnPageContent.page(evaluation: result, expectedURL: context.url))
            }
        }
    }

    // MARK: Find

    @discardableResult
    func prepareFind(_ query: String, matchCase: Bool, purpose: AskOnPage.FindPurpose) -> AskOnPage.FindRequest? {
        guard let owner = findPageContext() else { stop(clearSelection: false); return nil }
        if findOwner != owner { retireQuote(); findState.clear(); findOwner = owner }
        let previous = findState.request
        let request = findState.begin(query, matchCase: matchCase, purpose: purpose)
        if previous != request { retireQuote() }
        return request
    }

    func find(_ query: String, forward: Bool, matchCase: Bool = false, purpose: AskOnPage.FindPurpose = .ordinary) {
        guard let request = prepareFind(query, matchCase: matchCase, purpose: purpose), let b = browser() else { return }
        b.findText(query, forward: forward, matchCase: matchCase, findNext: true, generation: request.id, quote: purpose == .quote)
    }

    /// The search ends, and with it any quote being found.
    func stop(clearSelection: Bool) {
        retireQuote()
        findOwner = nil
        findState.clear()
        browser()?.stopFinding(clearSelection)
    }

    /// The page's answer: only the current search's counts count.
    func accept(count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int, finalUpdate: Bool) -> Bool {
        findState.accept(generation, quote: quote, identifier: identifier, count: count, activeMatch: activeMatch, finalUpdate: finalUpdate)
    }

    /// Return asks only after this page's own search for the same words came back with none.
    func canAskFind(query: String, forward: Bool) -> Bool {
        guard let owner = findOwner else { return false }
        guard owner == findPageContext() else { stop(clearSelection: false); return false }
        return findState.canAsk(query: query, enabled: true, forward: forward)
    }

    func clearAskOnPageQuote() {
        if findState.request?.purpose == .quote { stop(clearSelection: false) }
    }

    /// The quote looked up on the page, then marked and found natively, as BrowserManager.findAskOnPageQuote.
    func findAskOnPageQuote(_ text: String, in context: AskOnPageContext, request: AskOnPage.FindRequest,
                            isCurrent: @escaping () -> Bool, completion: @escaping (Bool?) -> Void) {
        guard request.purpose == .quote, request.query == text, findState.request == request,
              isCurrentAskOnPage(context), isCurrent(), let b = browser() else { completion(nil); return }
        retireQuote()
        quoteOperation = AskOnPageQuoteOperation(context: context, request: request, isCurrent: isCurrent, completion: completion)
        let current = { [weak self] in MainActor.assumeIsolated { self?.ownsQuote(context, request: request) == true } }
        b.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluation(AskOnPageQuoteDOM.lookup(text, url: context.url, lease: request.id)),
                   ifCurrent: current) { [weak self, weak b] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.ownsQuote(context, request: request), let b else { self.rejectQuote(request); return }
                guard error == nil, let lookup = AskOnPageQuoteDOM.result(result) else { self.finishQuote(nil); return }
                guard case .match(let match) = lookup else { self.finishQuote(false); return }
                b.evaluate(inIsolatedWorld: PageScript.world,
                           params: Self.evaluation(AskOnPageQuoteDOM.effect(text, url: context.url, lease: request.id, match: match)),
                           ifCurrent: current) { [weak self] result, error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        guard self.ownsQuote(context, request: request) else { self.rejectQuote(request); return }
                        guard error == nil, let found = AskOnPageQuoteDOM.effected(result) else { self.finishQuote(nil); return }
                        if found { self.find(text, forward: true, matchCase: request.matchCase, purpose: .quote) }
                        self.finishQuote(found)
                    }
                }
            }
        }
    }

    private func ownsQuote(_ context: AskOnPageContext, request: AskOnPage.FindRequest) -> Bool {
        guard let operation = quoteOperation else { return false }
        return operation.context == context && operation.request == request && findState.request == request
            && isCurrentAskOnPage(context) && operation.isCurrent()
    }

    private func rejectQuote(_ request: AskOnPage.FindRequest) {
        if quoteOperation?.request == request { finishQuote(nil) }
    }

    private func finishQuote(_ found: Bool?) {
        let operation = quoteOperation
        quoteOperation = nil
        operation?.completion(found)
    }

    /// A newer search or document takes the quote's place: its lease on the page is let go.
    private func retireQuote() {
        guard let operation = quoteOperation else { return }
        quoteOperation = nil
        browser()?.evaluate(inIsolatedWorld: PageScript.world, params: Self.evaluation(AskOnPageQuoteDOM.retire(operation.request.id))) { _, _ in }
        operation.completion(nil)
    }

    private static func evaluation(_ script: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true]), encoding: .utf8)!
    }
}
