import CraCEF
import Foundation

/// Every Page.captureScreenshot Cra sends goes through here, one at a time on each page (CraCore's PageCaptureQueue).
/// Two at once on one page left it drawn small in its corner: the second kept the first's emulated size as the page's
/// own and put it back last (GitHub #1180). `scripts/lint.py` (page-capture-one-at-a-time) keeps the others out.
@MainActor
enum PageCaptures {
    static let queue = PageCaptureQueue<Page>()
    /// How long a capture Chromium never answers holds the next one back.
    static let limit: TimeInterval = 60

    /// A page's place in the queue: an object of its own, which the queue holds while a capture runs. Keyed by the
    /// page's address, a page closed with a capture unanswered handed its place to the next page made where it lay,
    /// which then captured nothing (no thumbnail, no toolbar colour) until the time limit.
    final class Page: Hashable {
        static func == (a: Page, b: Page) -> Bool { a === b }
        func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }
    nonisolated(unsafe) private static var pageKey: UInt8 = 0

    static func page(of browser: CraBrowser) -> Page {
        if let page = objc_getAssociatedObject(browser, &pageKey) as? Page { return page }
        let page = Page()
        objc_setAssociatedObject(browser, &pageKey, page, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return page
    }
}

extension CraBrowser {
    /// Page.captureScreenshot with `params`, once the page's earlier captures have been answered. Callable from any
    /// thread (MCP's calls run off the main one); the queue lives on the main thread.
    func captureScreenshot(params: String, completion: @escaping (String?, String?) -> Void) {
        let enqueue = { [weak self] in
            MainActor.assumeIsolated {
                guard let page = self.map(PageCaptures.page(of:)) else { completion(nil, "The page is gone."); return }
                PageCaptures.queue.run(page) { [weak self] done in
                    guard let self else { done(); completion(nil, "The page is gone."); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + PageCaptures.limit) { done() }
                    self.sendDevToolsMethod("Page.captureScreenshot", params: params) { value, error in
                        // The answer first, then the turn: a capture its caller starts on hearing a failure runs
                        // straight away rather than a main-queue hop later.
                        completion(value, error)
                        if Thread.isMainThread { done() } else { DispatchQueue.main.async { done() } }
                    }
                }
            }
        }
        if Thread.isMainThread { enqueue() } else { DispatchQueue.main.async(execute: enqueue) }
    }
}
