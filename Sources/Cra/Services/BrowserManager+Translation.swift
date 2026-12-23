import AppKit
import CraEngine

/// Page translation (#310): Chromium detects the language and Cra keeps its state per page for Arc's
/// translate button and popover, and runs their actions through Cra.* methods
/// (engine/chromium/patches/translate-ui.patch, freezing-vote.patch). On macOS 15 and later the words are
/// translated on the Mac by Apple's Translation framework (#1201, OnDeviceTranslation); Chromium (Google)
/// translates on macOS 14 and for a pair of languages Apple can't.
extension BrowserManager {
    func browser(_ browser: CraBrowser, didChangeTranslateState state: String) {
        guard let id = tabID(of: browser), let rt = runtimes[id], let t = PageTranslation(json: state) else { return }
        // Cra.getTranslateState's languages stay: the pushed state doesn't carry them.
        var next = t
        if next.languages.isEmpty { next.languages = rt.chromiumTranslation?.languages ?? [] }
        let old = rt.translation
        rt.chromiumTranslation = next
        let shown = rt.translation ?? next
        if old?.offersTranslation != shown.offersTranslation || next.step != nil {
            CraLog.note("page \(browser.isIncognito ? "(incognito)" : CraLog.host(next.url)) translate: \(next.step?.rawValue ?? "state") "
                        + "\(next.source)→\(next.translated ? next.current : next.translateTarget)\(shown.offersTranslation ? "" : ", none")")
        }
        if let toast = next.toast { delegate?.browserManagerTranslationToast(id, text: toast) }
        delegate?.browserManagerDidUpdate(id)
    }

    /// The page's state with the languages Chromium translates to, for the popover's menu.
    func refreshTranslation(_ id: UUID, then done: (() -> Void)? = nil) {
        runTranslation(id, "Cra.getTranslateState", params: "{}", then: done)
    }

    /// Translates the page to `target`, or to the language Chromium picks (the popover's Translate): on the
    /// Mac when Apple can (#1201), else by Chromium.
    func translatePage(_ id: UUID, to target: String? = nil) {
        guard let rt = runtimes[id], let state = rt.chromiumTranslation else { return translateWithChromium(id, to: target) }
        let to = target ?? state.translateTarget
        OnDeviceTranslator.availability(from: state.source, to: to) { [weak self, weak rt] availability in
            guard let self, let rt, self.runtimes[id] === rt else { return }
            let engine = OnDeviceTranslation.engine(macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                                    source: state.source, target: to, availability: availability,
                                                    chromiumTranslated: state.translated, google: self.store.settings.translateWithGoogle)
            CraLog.note("page \(rt.browser.isIncognito ? "(incognito)" : CraLog.host(state.url)) translate: "
                        + "\(engine == .onDevice ? "on the Mac" : "by Chromium") \(state.source)→\(to)")
            if engine == .onDevice { return self.translateOnDevice(rt, from: state.source, to: to, availability: availability) }
            // A page Cra translated gets its own words back before Chromium reads it.
            guard rt.onDeviceTranslation != nil else { return self.translateWithChromium(id, to: target) }
            rt.onDeviceTranslation = nil
            self.evaluateForTranslation(rt, MobileTranslate.restoreScript) { [weak self] _ in self?.translateWithChromium(id, to: target) }
        }
    }

    private func translateWithChromium(_ id: UUID, to target: String?) {
        let params = target.map { #"{"target":"\#($0)"}"# } ?? "{}"
        runTranslation(id, "Cra.translatePage", params: params)
    }

    /// The page menu's "Translate to <language>" (#1201): the engine hands it over, so it translates as the
    /// popover's Translate does, on the Mac when Apple can.
    func browserRequestsPageTranslation(_ browser: CraBrowser) {
        guard let id = tabID(of: browser) else { return }
        translatePage(id)
    }

    /// The page menu's "Translate “…”" on selected text: translated on the Mac by Apple's framework and shown in Cra's
    /// own popover at the selection (SelectionTranslator, #2131). Nothing leaves the Mac.
    func browser(_ browser: CraBrowser, requestsTranslationOfText text: String, at rect: NSRect) {
        guard tabID(of: browser) != nil else { return }
        SelectionTranslator.shared.present(text: text, atPageRect: rect, in: browser.containerView)
    }

    /// Arc's Show Original.
    func revertTranslation(_ id: UUID) {
        guard let rt = runtimes[id], let source = rt.translation, source.translated || source.pending else { return }
        if rt.onDeviceTranslation != nil {
            rt.onDeviceTranslation = nil
            delegate?.browserManagerDidUpdate(id)
            return evaluateForTranslation(rt, MobileTranslate.restoreScript) { [weak self] _ in
                CraLog.note("page \(rt.browser.isIncognito ? "(incognito)" : CraLog.host(source.url)) translate: original on the Mac")
                self?.delegate?.browserManagerTranslationToast(id, text: source.revertedToast)
            }
        }
        runTranslation(id, "Cra.revertTranslation", params: "{}") { [weak self] in
            self?.delegate?.browserManagerTranslationToast(id, text: source.revertedToast)
        }
    }

    /// Arc's Never Translate This Site: the host goes on the profile's never-translate list.
    func neverTranslateSite(_ id: UUID, _ never: Bool = true) {
        runTranslation(id, "Cra.neverTranslateSite", params: #"{"never":\#(never)}"#)
    }

    /// The page's text, translated on the Mac and written back in place (MobileTranslate's scripts, which keep
    /// the originals on the page for Show Original). The page's words never leave the Mac.
    private func translateOnDevice(_ rt: TabRuntime, from source: String, to target: String,
                                   availability: OnDeviceTranslation.Availability?) {
        guard let url = rt.chromiumTranslation?.url else { return }
        let page = OnDeviceTranslation.Page(url: url, target: target, pending: true)
        rt.onDeviceTranslation = page
        delegate?.browserManagerDidUpdate(rt.tabID)
        let current = { [weak self, weak rt] () -> Bool in
            guard let self, let rt else { return false }
            return self.runtimes[rt.tabID] === rt && rt.onDeviceTranslation == page
        }
        evaluateForTranslation(rt, "JSON.stringify(\(MobileTranslate.collectScript))") { [weak self, weak rt] json in
            guard let self, let rt, current() else { return }
            let texts = json.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            guard !texts.isEmpty else { return self.finishOnDevice(rt, page, succeeded: false) }
            // Each part is written as it comes, so the top of the page reads translated while the rest is still
            // being translated (#1311); the end writes them all once more, in case a part's write was lost.
            var parts = 0
            OnDeviceTranslator.translate(texts, from: source, to: target, availability: availability, in: rt.browser.containerView.window?.contentView,
                                         progress: { [weak self, weak rt] part in
                guard let self, let rt, current() else { return }
                parts += 1
                if parts == 1 { CraLog.note("page \(rt.browser.isIncognito ? "(incognito)" : CraLog.host(page.url)) translate: first part \(part.count) of \(texts.count) on the Mac") }
                self.evaluateForTranslation(rt, MobileTranslate.applyScript(updates: part)) { _ in }
            }) { [weak self, weak rt] out in
                guard let self, let rt, current() else { return }
                guard let out, out.count == texts.count else {
                    // Parts already written go back to the page's own words: a failed translation leaves no half page.
                    guard parts > 0 else { return self.finishOnDevice(rt, page, succeeded: false) }
                    return self.evaluateForTranslation(rt, MobileTranslate.restoreScript) { [weak self, weak rt] _ in
                        guard let self, let rt, current() else { return }
                        self.finishOnDevice(rt, page, succeeded: false)
                    }
                }
                self.evaluateForTranslation(rt, MobileTranslate.applyScript(out)) { [weak self, weak rt] _ in
                    guard let self, let rt, current() else { return }
                    self.finishOnDevice(rt, page, succeeded: true)
                }
            }
        }
    }

    private func finishOnDevice(_ rt: TabRuntime, _ page: OnDeviceTranslation.Page, succeeded: Bool) {
        guard let chromium = rt.chromiumTranslation else { return }
        let state = OnDeviceTranslation.finished(chromium, page: page, succeeded: succeeded)
        rt.onDeviceTranslation = succeeded ? OnDeviceTranslation.Page(url: page.url, target: page.target, pending: false) : nil
        CraLog.note("page \(rt.browser.isIncognito ? "(incognito)" : CraLog.host(page.url)) translate: "
                    + "\(succeeded ? "translated" : "error") \(chromium.source)→\(page.target) on the Mac")
        if let toast = state.toast { delegate?.browserManagerTranslationToast(rt.tabID, text: toast) }
        delegate?.browserManagerDidUpdate(rt.tabID)
    }

    /// Runs `js` in Cra's isolated world of the page (where the originals stay between scripts); the
    /// completion gets its string result, on the main queue.
    private func evaluateForTranslation(_ rt: TabRuntime, _ js: String, then done: @escaping (String?) -> Void) {
        let request: [String: Any] = ["expression": js, "returnByValue": true, "userGesture": false]
        guard let data = try? JSONSerialization.data(withJSONObject: request), let params = String(data: data, encoding: .utf8) else { return done(nil) }
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            let value = result.flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { ($0["result"] as? [String: Any])?["value"] }
            DispatchQueue.main.async { done((value as? String) ?? (value as? NSNumber)?.stringValue) }
        }
    }

    private func runTranslation(_ id: UUID, _ method: String, params: String, then done: (() -> Void)? = nil) {
        guard let rt = runtimes[id] else { return }
        rt.browser.sendDevToolsMethod(method, params: params) { [weak self, weak rt] result, error in
            DispatchQueue.main.async {
                guard let self, let rt, self.runtimes[id] === rt else { return }
                if let error { CraLog.note("\(method) failed: \(error)") }
                if let result, var t = PageTranslation(json: result) {
                    if t.languages.isEmpty { t.languages = rt.chromiumTranslation?.languages ?? [] }
                    rt.chromiumTranslation = t
                    self.delegate?.browserManagerDidUpdate(id)
                }
                done?()
            }
        }
    }
}
