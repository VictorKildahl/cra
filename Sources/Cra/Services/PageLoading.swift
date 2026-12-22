import CraEngine
import Foundation

/// A finished main document can keep loading child frames. Track the navigation
/// by browser so moving a page between a Peek and a tab keeps its loading state.
@MainActor
private let finishedMainDocuments = NSHashTable<CraBrowser>.weakObjects()

@MainActor
extension CraBrowser {
    var showsPageLoading: Bool {
        isLoading && !finishedMainDocuments.contains(self)
    }

    func mainDocumentStarted() {
        finishedMainDocuments.remove(self)
    }

    func mainDocumentFinished() {
        // A previous document can finish while its replacement is waiting to commit.
        // WebKit supplies its own loading state.
        guard hasCommittedLoad, !(self is WebKitBrowser) else { return }
        finishedMainDocuments.add(self)
    }
}

extension CraBrowser {
    /// The page reported its background colour: the colour a link from it leaves between it and the next page
    /// (PageHandover, #2070). An engine without the setter keeps Arc's canvas there.
    func pageReportedBackground(_ hex: String) {
        guard holdsPagesAcross else { return }
        handoverColor = PageHandover.colour(after: hex, leaving: handoverColor)
    }
}

extension CraBrowser {
    /// Whether the engine keeps the page left on screen until the next one draws (159.0.8154.113-3 on, #2070).
    var holdsPagesAcross: Bool { responds(to: NSSelectorFromString("setHandoverColor:")) }

    /// Runs `then` once the page has drawn its content (its first contentful paint), or when it can't say, or once the
    /// engine would show it anyway (PageHandover.capturesNow). For Cra's own captures of a page: a capture makes
    /// Chromium draw the page's next frame at once, and one at a new page's load end, before a web app had drawn,
    /// put its empty document on screen, white, in place of the page left (#2070). Asking doesn't draw a frame.
    /// An engine that doesn't hold pages across drops the old one by then anyway, so it captures at once.
    @MainActor
    func whenContentPainted(waited: TimeInterval = 0, then: @escaping @MainActor () -> Void) {
        guard !(self is WebKitBrowser), holdsPagesAcross, isCreated, !isClosed else { then(); return }
        let params = #"{"expression":"performance.getEntriesByName('first-contentful-paint').length > 0","returnByValue":true}"#
        sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self] result, _ in
            let painted = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .flatMap { ($0["result"] as? [String: Any])?["value"] as? Bool }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if PageHandover.capturesNow(painted: painted, waited: waited) { then(); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + PageHandover.paintCheckInterval) {
                        MainActor.assumeIsolated {
                            self.whenContentPainted(waited: waited + PageHandover.paintCheckInterval, then: then)
                        }
                    }
                }
            }
        }
    }
}
