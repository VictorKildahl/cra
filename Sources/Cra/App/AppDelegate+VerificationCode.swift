import AppKit
import CraEngine

extension AppDelegate {
    var verificationBrowser: CraBrowser? {
        guard NSApp.isActive, let key = NSApp.keyWindow, key.attachedSheet == nil else { return nil }
        let browser = keyLittleWindow?.browser ?? mainWindows.first { $0.window === key || $0.window === key.parent }?.currentBrowser
        guard let browser, browser.currentURL.hasPrefix("https://"), browser.hasCommittedLoad else { return nil }
        return browser
    }

    /// Only offer the sheet. A page focusing an input must never open a dialog or obtain a code.
    func watchVerificationFields(in browser: CraBrowser, initial: Bool = true) {
        guard browser.currentURL.hasPrefix("https://"), !(browser is WebKitBrowser) else { return }
        evaluateCodeField(VerificationField.observe(initial: initial), in: browser, wait: true) { [weak self, weak browser] url in
            guard let self, let browser, let url, !url.isEmpty else { return }
            self.watchVerificationFields(in: browser, initial: false)
            guard self.verificationBrowser === browser, browser.currentURL == url else { return }
            let action = ShinyToast.Action(title: L10n.tr("AutoFill…")) { [weak self, weak browser] in
                guard let self, let browser, self.verificationBrowser === browser, browser.currentURL == url else { return }
                self.autoFillVerificationCode()
            }
            if let little = self.keyLittleWindow {
                if !little.toast.isShown { little.showToast(L10n.tr("Verification code"), action: action) }
            } else if let main = self.main, !main.toast.isShown {
                main.showToast(L10n.tr("Verification code"), action: action)
            }
        }
    }

    @objc func autoFillVerificationCode() {
        guard let browser = verificationBrowser else { return }
        let navigation = browser.navigationStarts
        let token = UUID()
        evaluateCodeField(VerificationField.prepare(token), in: browser) { [weak self, weak browser] url in
            guard let self, let browser, self.verificationBrowser === browser, let url, !url.isEmpty,
                  browser.navigationStarts == navigation, url == browser.currentURL, let host = URL(string: url)?.host,
                  let window = self.keyLittleWindow?.window ?? self.mainWindows.first(where: { $0.currentBrowser === browser })?.window,
                  window.attachedSheet == nil else {
                NSSound.beep()
                return
            }
            let alert = NSAlert()
            alert.messageText = L10n.tr("Fill verification code for \(host)?")
            alert.informativeText = L10n.tr("Choose a suggested code or enter it here. Only use a code sent for this site.")
            let field = AutoFillHeuristics.codeField()
            alert.accessoryView = field
            alert.addButton(withTitle: L10n.tr("Fill"))
            alert.addButton(withTitle: L10n.tr("Cancel"))
            alert.window.initialFirstResponder = field
            alert.beginSheetModal(for: window) { [weak self, weak browser] response in
                defer { field.stringValue = "" }
                guard response == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
                let code = field.stringValue
                // AppKit restores the parent as key after ending the sheet.
                DispatchQueue.main.async {
                    guard let self, let browser, browser.navigationStarts == navigation,
                          browser.currentURL == url, self.verificationBrowser === browser else { return }
                    self.evaluateCodeField(VerificationField.fill(token, code: code), in: browser) {
                        if $0 != "filled" { NSSound.beep() }
                    }
                }
            }
        }
    }

    /// The open AutoFill Verification Code sheet gets `code` in its field and its Fill pressed (cra://debug?verificationSheet=).
    func debugFillVerificationSheet(_ code: String) -> Bool {
        let sheets = (mainWindows.map(\.window) + littleWindows.map(\.window)).compactMap { $0?.attachedSheet }
        func field(in view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.contentType == .oneTimeCode { return f }
            return view.subviews.lazy.compactMap(field).first
        }
        func fill(in view: NSView) -> NSButton? {
            if let b = view as? NSButton, b.title == L10n.tr("Fill") { return b }
            return view.subviews.lazy.compactMap(fill).first
        }
        guard let view = sheets.lazy.compactMap(\.contentView).first(where: { field(in: $0) != nil }),
              let f = field(in: view), let button = fill(in: view) else { return false }
        f.stringValue = code
        button.performClick(nil)
        return true
    }

    private func evaluateCodeField(_ script: String, in browser: CraBrowser, wait: Bool = false,
                                   reply: @escaping @MainActor (String?) -> Void) {
        let params = BrowserManager.jsonObjectString(["expression": script, "returnByValue": true, "awaitPromise": wait])
        let navigation = browser.navigationStarts
        let current = { [weak self, weak browser] in
            guard let self, let browser, browser.navigationStarts == navigation else { return false }
            // Background tabs can install a listener. Only the foreground page can request or receive a code.
            return wait || self.verificationBrowser === browser
        }
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params, ifCurrent: current) { result, _ in
            DispatchQueue.main.async { reply(BrowserManager.stringResult(result)) }
        }
    }
}
