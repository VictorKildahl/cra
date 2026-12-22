import AppKit
import CraEngine

/// What this window's page asks for (the camera, notifications…), in Arc's card over the page's top left corner, as in a
/// Little Arc (#371). The card is up only while the page is: since a Peek is drawn in the browser window (#1927) its card
/// hangs on the browser window, and one that outlived its Peek stayed over every tab and space with nobody behind its
/// buttons. So a Peek out of sight (another tab in front, opening, closing, followed by a swipe) has its card down and
/// asks again when it is back, a page that becomes a tab asks there, and one that closes asks nothing more.
extension LittleWindowController {
    /// A request of this window's page, and its card while that is up.
    @MainActor final class PermissionRequest {
        let browser: CraBrowser
        let origin: String
        let kinds: UInt
        let completion: (Bool) -> Void
        fileprivate var card: PermissionPopover?

        init(browser: CraBrowser, origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
            self.browser = browser
            self.origin = origin
            self.kinds = kinds
            self.completion = completion
        }

        /// What cra.log calls the site.
        fileprivate var logName: String { browser.isIncognito ? "(incognito)" : origin }

        /// Takes its card down, if it is up, as if nothing was chosen.
        fileprivate func takeDown() {
            let up = card
            card = nil
            up?.close()
        }
    }

    /// Whether the page is on screen here for its card to sit on.
    private var showsPage: Bool {
        guard !closingPeek, !isParked, shell.page.window != nil, let window else { return false }
        return window.alphaValue > 0 || !isPeek
    }

    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
        // A quiet notification deny here would save a block for the site that its tabs then hit too (#137).
        guard window != nil else { completion(false); return }
        let request = PermissionRequest(browser: browser, origin: origin, kinds: kinds, completion: completion)
        let shown = showsPage
        let waits = PermissionAsk.waits(tabShown: shown, sheetUp: permissionRequests.contains { $0.card != nil })
        CraLog.note(PermissionAsk.requestLine(origin: request.logName, kinds: kinds, tab: nil, shown: shown, waits: waits,
                                              camera: CaptureAccess.camera, microphone: CaptureAccess.microphone))
        permissionRequests.append(request)
        if !waits { ask(request) }
    }

    /// Chromium dropped the page's request (it navigated, or a newer request replaced it): its card goes, unanswered.
    func browserWithdrewPermissionRequest(_ browser: CraBrowser) {
        dropPermissionRequests(.withdrawn) { $0.browser === browser }
    }

    /// The page came in sight, went out of it or moved (LittleWindow.onCardChange): its card with it.
    func syncPermissionCard() {
        if let up = permissionRequests.first(where: { $0.card != nil }) {
            guard PermissionAsk.stepsAside(tabShown: showsPage) else { up.card?.follow(); return }
            up.takeDown()
            CraLog.note(PermissionAsk.asideLine(origin: up.logName, kinds: up.kinds))
        } else if showsPage, let next = permissionRequests.first {
            CraLog.note(PermissionAsk.shownLine(origin: next.logName, kinds: next.kinds))
            ask(next)
        }
    }

    private func ask(_ request: PermissionRequest) {
        let card = PermissionPopover(title: PermissionPrompt.message(origin: request.origin, kinds: request.kinds),
                                     actions: [DialogAction(L10n.tr("Allow")), DialogAction(L10n.tr("Not Now"), role: .cancel)])
        request.card = card
        let page = shell.page
        card.present(relativeTo: page.bounds, of: page) { [weak self, weak request, weak card] resp in
            // A card taken down here answers nothing (takeDown); nor does one AppKit took down with its window.
            guard let self, let request, let card, request.card === card else { return }
            request.card = nil
            guard resp != .abort else { return }
            self.permissionRequests.removeAll { $0 === request }
            let allowed = resp == .alertFirstButtonReturn
            CraLog.note(PermissionAsk.outcomeLine(origin: request.logName, kinds: request.kinds, outcome: allowed ? .allowed : .blocked))
            request.completion(allowed)
            self.syncPermissionCard()
        }
    }

    /// The page leaves this window alive (it becomes a tab, an agent has it back): its requests, their cards down, for
    /// whoever has it next to answer.
    func takePermissionRequests() -> [PermissionRequest] {
        let requests = permissionRequests
        permissionRequests = []
        requests.forEach { $0.takeDown() }
        return requests
    }

    /// Requests nobody will answer: the page dropped them, or it is closing, which Chromium counts as unanswered too.
    func dropPermissionRequests(_ outcome: PermissionAsk.Outcome, where matches: (PermissionRequest) -> Bool = { _ in true }) {
        let dropped = permissionRequests.filter(matches)
        guard !dropped.isEmpty else { return }
        permissionRequests.removeAll(where: matches)
        for request in dropped {
            request.takeDown()
            CraLog.note(PermissionAsk.outcomeLine(origin: request.logName, kinds: request.kinds, outcome: outcome))
        }
        syncPermissionCard()
    }
}
