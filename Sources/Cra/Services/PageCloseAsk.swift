import AppKit
import CraEngine

/// Closes a page so that it may ask "Leave site?" first, as Chrome's ⌘W closes a tab (PageCloseQuestion,
/// GitHub #944). The DevTools protocol's `Page.close` on the page's own session runs its beforeunload
/// (Chrome's DispatchBeforeUnload for a tab close); a page that wants to keep the user gets Chrome's own
/// "Leave site?", shown as for any page, and the protocol says it opened and how it was answered. Leave and
/// a page without a question close through Chrome (the bridge's -browserDidClose:, which the owner passes
/// on with `pageClosed()`); Cancel keeps it. -[CraBrowser close] never asks (it answers Leave for the page,
/// cra-close-without-asking.patch, #705), so the owner calls it only when this says `.forced`.
@MainActor
final class PageCloseAsk {
    enum Outcome: String { case stayed, closed, forced }

    private weak var browser: CraBrowser?
    private var question = PageCloseQuestion()
    private var timer: DispatchWorkItem?
    private var handler: ((String, String) -> Void)?
    private var done: ((Outcome) -> Void)?
    /// "Leave site?" is up.
    private let asked: () -> Void

    init(browser: CraBrowser, asked: @escaping () -> Void = {}, done: @escaping (Outcome) -> Void) {
        self.browser = browser
        self.asked = asked
        self.done = done
    }

    func start() {
        guard let browser else { take(.failed); return }
        // The page's events while it answers; an MCP client's handler, when one is set, still gets them.
        let earlier = browser.devToolsEventHandler
        let mine: (String, String) -> Void = { [weak self] method, params in
            earlier?(method, params)
            guard let event = PageCloseQuestion.event(method: method, params: params) else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.take(event) }
            } else {
                DispatchQueue.main.async { self?.take(event) }
            }
        }
        handler = earlier
        browser.devToolsEventHandler = mine
        // The dialog events come only with the Page domain on (Cra's document-start scripts usually have it).
        browser.sendDevToolsMethod("Page.enable", params: "{}") { _, _ in }
        browser.sendDevToolsMethod("Page.close", params: "{}") { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                CraLog.note("page close: Page.close failed (\(error ?? "")), closed without asking")
                self?.take(.failed)
            }
        }
        arm()
    }

    /// The page is gone (the owner's -browserDidClose:).
    func pageClosed() { take(.pageClosed) }

    private func take(_ event: PageCloseQuestion.Event) {
        guard done != nil else { return }
        let was = question.state
        let effect = question.handle(event)
        if question.state != was {
            CraLog.note("page close: \(was) → \(question.state)")
            if question.state == .asking { asked() }
        }
        switch effect {
        case .none: if question.state != was { arm() }
        case .stay: end(.stayed)
        case .finish: end(.closed)
        case .force: end(.forced)
        }
    }

    /// The current state's time limit (none while "Leave site?" waits for the user).
    private func arm() {
        timer?.cancel()
        timer = nil
        guard done != nil, let limit = question.timeout else { return }
        let work = DispatchWorkItem { [weak self] in self?.take(.timedOut) }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: work)
    }

    private func end(_ outcome: Outcome) {
        let completion = done
        cancel()
        completion?(outcome)
    }

    /// An explicit unload superseded the question. Late replies belong to the retired page.
    func cancel() {
        guard done != nil else { return }
        done = nil
        timer?.cancel()
        timer = nil
        browser?.devToolsEventHandler = handler
        handler = nil
    }
}
