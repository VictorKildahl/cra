import AppKit

/// Cra's own sheet for Chromium's extension install prompt (#998): Arc 1.176.0's dialog with Dia's "It can:" box. Only a
/// plain install is Cra's to ask (`ExtensionInstallDialogText.takes`); every other prompt stays Chromium's. The engine
/// hands Swift its prompt through `AppDelegate.askExtensionInstall`, and `cra://debug?extensionInstallAsk=` offers a
/// made-up one the same way.
@MainActor
final class ExtensionInstallPrompts {
    private let clock: Scheduler
    /// The sheet up now and what it says, for `readout()`.
    private var shown: (dialog: AppDialog, text: ExtensionInstallDialogText)?

    init(clock: Scheduler) {
        self.clock = clock
    }

    /// Asks `ask` over `window` in Cra's sheet and calls `answer` once: true for Add Extension, false for Cancel, Escape
    /// or the window closing under it. Add Extension stays off for `acceptDelay`, the engine's own delay when it sends
    /// one. Nil, and `answer` is never called, when the prompt stays Chromium's or `window` already has a sheet up: the
    /// caller then lets Chromium show its own.
    @discardableResult
    func offer(_ ask: ExtensionInstallAsk, icon: NSImage?, over window: NSWindow,
               acceptDelay: TimeInterval = ExtensionInstallDialogText.acceptDelay, answer: @escaping (Bool) -> Void) -> AppDialog? {
        guard ExtensionInstallDialogText.takes(ask), DialogPanel.host(for: window).attachedSheet == nil else { return nil }
        let dialog = Self.sheet(for: ask, icon: icon)
        dialog.holdsDefault = true
        shown = (dialog, ExtensionInstallDialogText(ask))
        dialog.present(over: window) { [weak self] response in
            if self?.shown?.dialog === dialog { self?.shown = nil }
            answer(response == .alertFirstButtonReturn)
        }
        clock.after(acceptDelay) { [weak dialog] in dialog?.holdsDefault = false }
        return dialog
    }

    /// The sheet for `ask`, not shown yet.
    static func sheet(for ask: ExtensionInstallAsk, icon: NSImage?) -> AppDialog {
        let text = ExtensionInstallDialogText(ask)
        // Arc 1.176.0's 2x capture: its line's caps 149 pt down and the buttons from 178.5 pt, in a sheet 243 pt tall. Dia's:
        // the box's top 12 pt under the title's baseline and the buttons 24.5 pt under the box. Both 30 Nov 2026.
        return AppDialog(title: text.title, message: text.message ?? "", actions: [DialogAction(ExtensionInstallDialogText.accept), .cancel],
                         icon: .extensionInstall(icon), list: text.heading.map { AppDialog.ListBox(heading: $0, lines: text.lines) },
                         messageSpacing: text.heading == nil ? 8 : 8.5, buttonSpacing: text.heading == nil ? 15 : 23.5)
    }

    /// For `cra://debug?extensionInstall=`: the title, Arc's line or "It can:" and how many lines, whether Add Extension
    /// takes a click yet, and where the sheet is; "none" without one.
    func readout() -> String {
        guard let (dialog, text) = shown, let window = dialog.window else { return "none" }
        var parts = ["title=\(text.title)"]
        if let message = text.message { parts.append("message=\(message)") }
        if let heading = text.heading { parts.append("heading=\(heading) lines=\(text.lines.count)") }
        let add = dialog.actions.defaultIndex.map(dialog.isEnabled(at:)) ?? false
        parts.append("add=\(add ? "on" : "off")")
        parts.append("frame=\(NSStringFromRect(window.frame))")
        parts.append("onScreen=\(NSScreen.screens.contains { $0.frame.contains(window.frame) } ? 1 : 0)")
        return parts.joined(separator: " ")
    }
}
