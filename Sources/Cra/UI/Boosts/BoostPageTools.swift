import AppKit
import CraEngine

/// What the Boost editor does to the page beside it, for whichever window that page is in: a tab in the
/// browser window, or a Peek's page when a Boost is opened from Library ▸ Boosts (as Arc does).
/// Zap (BoostZap) and the code panel's eyedropper (BoostPicker) put their script in the page and poll it for
/// answers; both end when the page they started on is no longer the window's.
@MainActor
final class BoostPageTools {
    /// The window's page now.
    private let page: () -> CraBrowser?
    /// Puts Zap's shelf under the page for this model, or takes it away (nil). False: there is nowhere to put it,
    /// and Zap doesn't start.
    private let shelf: (BoostEditorModel?) -> Bool
    private let toggleDevTools: () -> Void
    private let devToolsOpen: () -> Bool
    /// For scenarios: the shelf's height and the page's under the bar.
    let shelfMetrics: () -> (bar: CGFloat, page: CGFloat)

    private var zapTimer: Timer?
    private(set) weak var zapBrowser: CraBrowser?
    private var pickTimer: Timer?
    private weak var pickBrowser: CraBrowser?
    /// A scenario's answer to the picker's menu (cra://debug?boostPick=<action>).
    private var pickAnswer: BoostPicker.Action?

    init(page: @escaping () -> CraBrowser?, shelf: @escaping (BoostEditorModel?) -> Bool,
         toggleDevTools: @escaping () -> Void, devToolsOpen: @escaping () -> Bool,
         shelfMetrics: @escaping () -> (bar: CGFloat, page: CGFloat)) {
        self.page = page
        self.shelf = shelf
        self.toggleDevTools = toggleDevTools
        self.devToolsOpen = devToolsOpen
        self.shelfMetrics = shelfMetrics
    }

    var actions: BoostEditorController.PageActions {
        .init(zap: { [weak self] on in self?.setZapping(on) },
              dim: { [weak self] on in self?.zapBrowser?.executeJavaScript(BoostZap.dimExpression(on)) },
              pick: { [weak self] on in self?.setPicking(on) },
              toggleDevTools: toggleDevTools,
              devToolsOpen: devToolsOpen,
              reload: { [weak self] in self?.page()?.reload() })
    }

    // MARK: Picker

    /// The code panel's eyedropper (BoostPicker): the page outlines the element under the pointer
    /// and the ones like it, and holds a click; Cra polls for it and offers Arc's menu there. The
    /// poll puts the picker back after a navigation.
    /// Testing without the pointer (cra://debug?boostPick=1|0|copyThis|copyRelated|zapRelated):
    /// on (answering the menu with that action) or off.
    func debugPick(_ value: String) {
        pickAnswer = BoostPicker.Action(rawValue: value)
        setPicking(value != "0")
    }

    private func setPicking(_ on: Bool) {
        pickTimer?.invalidate()
        pickTimer = nil
        pickBrowser?.executeJavaScript(BoostPicker.stopExpression)
        pickBrowser = nil
        guard on, let b = page() else { return }
        pickBrowser = b
        b.executeJavaScript(BoostPicker.script)
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pollPick() } }
        RunLoop.main.add(t, forMode: .common)
        pickTimer = t
    }

    private func pollPick() {
        guard let b = pickBrowser else { return }
        guard b === page() else { setPicking(false); BoostEditorController.shared.stopPicking(); return }
        let expression = BoostPicker.script + ";" + BoostPicker.takeExpression
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { return }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self, weak b] result, _ in
            MainActor.assumeIsolated {
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                guard let self, let b, b === self.pickBrowser,
                      let pick = BoostPicker.parse((o?["result"] as? [String: Any])?["value"] as? String ?? "") else { return }
                self.offerPick(pick, on: b)
            }
        }
    }

    /// Arc's menu after a click with the picker: copy this element's selector, or the related
    /// ones', or zap them all.
    private func offerPick(_ pick: BoostPicker.Pick, on b: CraBrowser) {
        CraLog.note("boost pick this=\(pick.this) related=\(pick.related) (\(pick.relatedCount))")
        defer { b.executeJavaScript(BoostPicker.resumeExpression) }
        if let answer = pickAnswer { runPick(answer, pick); return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in BoostPicker.Action.allCases {
            let item = BlockMenuItem(title: action.title) { [weak self] in self?.runPick(action, pick) }
            item.isEnabled = action.isEnabled(for: pick)
            menu.addItem(item)
        }
        let view = b.containerView
        let p = pick.point(inViewWidth: view.bounds.width)
        menu.popUp(positioning: nil, at: NSPoint(x: p.x, y: view.isFlipped ? p.y : view.bounds.height - p.y), in: view)
    }

    private func runPick(_ action: BoostPicker.Action, _ pick: BoostPicker.Pick) {
        guard action.isEnabled(for: pick) else { return }
        let selector = action.selector(for: pick)
        switch action {
        case .copyThis, .copyRelated:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(selector, forType: .string)
            CraLog.note("boost pick copied \(selector)")
        case .zapRelated:
            BoostEditorController.shared.addZapped([selector])
        }
    }

    // MARK: Zap

    /// Arc's Zap (BoostZap): the page highlights what's under the pointer and asks before it zaps;
    /// the shelf under the page lists what's zapped. Cra polls the page for its answers, which go
    /// straight into the boost (the page hides them through the boost's stylesheet).
    private func setZapping(_ on: Bool) {
        zapTimer?.invalidate()
        zapTimer = nil
        zapBrowser?.executeJavaScript(BoostZap.stopExpression)
        zapBrowser = nil
        _ = shelf(nil)
        guard on, let b = page(), let model = BoostEditorController.shared.editing, shelf(model) else { return }
        zapBrowser = b
        b.executeJavaScript(BoostZap.script)
        CraLog.note("zap on: shelf under the page")
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.pollZap() } }
        RunLoop.main.add(t, forMode: .common)
        zapTimer = t
    }

    private func pollZap() {
        guard let b = zapBrowser else { return }
        // Arc's Zap belongs to the page it started on.
        guard b === page() else { BoostEditorController.shared.stopZapping(); return }
        // The script goes in again after a navigation; then it answers what it zapped.
        let expression = BoostZap.script + ";" + BoostZap.takeExpression
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { return }
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { result, _ in
            MainActor.assumeIsolated {
                let o = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let selectors = BoostZap.parseTaken((o?["result"] as? [String: Any])?["value"] as? String ?? "")
                if !selectors.isEmpty { BoostEditorController.shared.addZapped(selectors) }
            }
        }
    }

    /// Testing the shelf without the pointer (cra://debug?zapHover=<cell>|-1, zapUnzap=<cell>,
    /// zapPress=this|related|cancel): the pointer on a cell, a cell's click, a popover button.
    func debugZapShelf(hover: Int?, unzap: Int?, press: String?) {
        guard let model = BoostEditorController.shared.editing else { return CraLog.note("zap shelf: no editor") }
        if let hover { model.hoveredZap = hover < 0 ? nil : hover }
        if let unzap, model.boost.zapped.indices.contains(unzap) { model.unzap(model.boost.zapped[unzap]) }
        if let press { zapBrowser?.executeJavaScript("window.__craZap&&window.__craZap.press('\(press)')") }
        let hint = BoostZap.hint(zapped: model.boost.zapped, hovered: model.hoveredZap)
        let m = shelfMetrics()
        CraLog.note("zap shelf: cells=\(model.boost.zapped.count) hint=\(hint) bar=\(m.bar) page=\(Int(m.page))")
    }
}
