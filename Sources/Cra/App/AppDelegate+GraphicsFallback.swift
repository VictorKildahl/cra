import AppKit
import CraEngine

/// After three crashes of the GPU process close together, Chromium draws on the CPU until Cra restarts, and video drops
/// about half its frames (#2637). The engine says so at most once per run, so the question comes at most once too.
extension AppDelegate {
    func watchGraphicsFallback() {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setGraphicsFallbackHandler(_:))) else { return }
        CraEngineRuntime.setGraphicsFallbackHandler { [weak self] in
            MainActor.assumeIsolated {
                CraLog.note("graphics: Chromium draws on the CPU until Cra restarts")
                self?.offerGraphicsRelaunch()
            }
        }
    }

    private func offerGraphicsRelaunch() {
        // No window on screen, or another question up: it waits for its turn.
        guard NSApp.modalWindow == nil, let window = AppDialog.parentWindow, DialogPanel.host(for: window).attachedSheet == nil else {
            composition.clock.after(5) { [weak self] in self?.offerGraphicsRelaunch() }
            return
        }
        // It comes up by itself, so a Return meant for the page must not restart Cra.
        let dialog = AppDialog(title: L10n.tr("Graphics are running slowly."), message: L10n.tr("Relaunch Cra to fix it."),
                               actions: [DialogAction(L10n.tr("Relaunch")), DialogAction(L10n.tr("Not Now"), role: .cancel)],
                               icon: .application, needsClick: true)
        CraLog.note("graphics: asks to relaunch")
        dialog.present(over: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            // Asked once the sheet is gone, as before an update's restart: relaunching cancels a running download.
            DispatchQueue.main.async {
                guard !DownloadHistory.shared.hasRunningDownloads || self.confirmQuitCancellingDownloads() else { return }
                self.relaunch()
            }
        }
    }
}
