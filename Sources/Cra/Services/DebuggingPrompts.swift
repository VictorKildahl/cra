import AppKit

/// Cra's question before a tool on this Mac may debug it (#2427), once per connection. Chromium only asks while "Allow
/// remote debugging" is on at chrome://inspect, and its own dialog would sit on a window Cra never shows.
@MainActor
final class DebuggingPrompts {
    /// The browser windows, the one in use first; the question hangs from the first without a sheet of its own.
    private let windows: () -> [NSWindow]
    private var requests = DebuggingRequests()
    private var answers: [Int: (Bool) -> Void] = [:]
    private(set) var dialog: AppDialog?

    init(windows: @escaping () -> [NSWindow]) {
        self.windows = windows
    }

    /// A tool wants in: `answer` is called once, with the user's decision.
    func ask(_ answer: @escaping (Bool) -> Void) {
        let request = requests.add()
        answers[request.id] = answer
        CraLog.note("remote debugging asked: waiting=\(requests.waiting.count)")
        // The engine is still handling the connection.
        if request.asks { DispatchQueue.main.async { [weak self] in self?.show() } }
    }

    private func show() {
        guard dialog == nil, !requests.waiting.isEmpty else { return }
        let dialog = AppDialog(title: DebuggingRequests.title, message: DebuggingRequests.message,
                               actions: [DialogAction(L10n.tr("Allow")), DialogAction(L10n.tr("Don\u{2019}t Allow"), role: .cancel)],
                               needsClick: true)
        self.dialog = dialog
        let parent = windows().first { DialogPanel.host(for: $0).attachedSheet == nil }
        CraLog.note("remote debugging question: over=\(parent == nil ? "none" : "window")")
        // A tool the user just started waits on this, so Cra comes forward for it, as for an agent's first call.
        parent?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.requestUserAttention(.criticalRequest)
        guard let parent else {
            answered(dialog.runModal(over: nil))
            return
        }
        dialog.present(over: parent) { [weak self] in self?.answered($0) }
    }

    private func answered(_ response: NSApplication.ModalResponse) {
        dialog = nil
        let outcome = requests.answer(allow: response == .alertFirstButtonReturn)
        CraLog.note("remote debugging answered: allowed=\(outcome.allowed == nil ? 0 : 1) refused=\(outcome.refused.count)")
        if let id = outcome.allowed { answers.removeValue(forKey: id)?(true) }
        for id in outcome.refused { answers.removeValue(forKey: id)?(false) }
        // The answered sheet is still going away.
        if outcome.asksAgain { DispatchQueue.main.async { [weak self] in self?.show() } }
    }
}
