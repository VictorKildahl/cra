import AppKit

// The Peek's card, click catcher and buttons in the browser window, in the host views of PeekInWindowHost.swift, and the
// readouts scenarios ask for.

extension LittleWindowController {
    private func host(of w: NSWindow) -> PeekInWindowHost? {
        if let card = w as? LittleWindow { return card.host }
        return (w as? PeekDimPanel)?.inWindowHost as? PeekInWindowHost ?? (w as? PeekControlsPanel)?.inWindowHost
    }

    /// The card, catcher or buttons get a host view instead of a window of their own (with the setting on).
    func hostPeekPanel(_ w: NSWindow, in pw: NSWindow) {
        guard PeekInWindowHost.isOn, host(of: w) == nil else { return }
        if let card = w as? LittleWindow { card.draw(in: pw); return }
        guard let content = w.contentView else { return }
        w.contentView = NSView()
        if let dim = w as? PeekDimPanel {
            let h = PeekInWindowHost(content, level: .dim, panel: w)
            dim.inWindowHost = h
            dim.onFrame = { [weak h] in h?.follow() }
        } else if let controls = w as? PeekControlsPanel {
            let h = PeekInWindowHost(content, level: .controls, panel: w)
            h.alphaValue = w.alphaValue
            controls.inWindowHost = h
        }
    }

    /// On the browser window, on top of what is there: a child window, or in its content.
    func attachPeekPanel(_ w: NSWindow, to pw: NSWindow) {
        if let h = host(of: w) { h.attach(to: pw); return }
        pw.addChildWindow(w, ordered: .above)
    }

    func detachPeekPanel(_ w: NSWindow) {
        if let h = host(of: w) { h.removeFromSuperview(); return }
        w.parent?.removeChildWindow(w)
    }

    /// The Peek is in front and has its window's keyboard: its card, its find bar there too, holds the first responder, or
    /// nothing does.
    var hasKeysInWindow: Bool {
        guard let card = window as? LittleWindow, let host = card.host, let bw = card.browserWindow,
              !isParked, !closingPeek, card.isVisible else { return false }
        guard let view = bw.firstResponder as? NSView else { return true }
        return view.isDescendant(of: host)
    }

    /// This Peek is over its window's page: not waiting behind another tab, and not taken down yet.
    var coversPage: Bool { isPeek && !isParked && dim != nil }

    /// Whether `event` is over this Peek's card or buttons, drawn in the browser window.
    func inWindowTakes(_ event: NSEvent) -> Bool {
        guard let card = window as? LittleWindow, card.host != nil, !isParked, let bw = card.browserWindow, event.window === bw,
              let root = bw.contentView, let frameView = root.superview,
              let host = PeekInWindowHost.around(root.hitTest(frameView.convert(event.locationInWindow, from: nil))) else { return false }
        return host === card.host || host === controls?.inWindowHost
    }
}

extension MainWindowController {
    /// For `cra://debug?findBarPlace=<label>`: whether the find bar is over a Peek in front or under it, whether its own
    /// window is on screen, and who has this window's keyboard.
    func debugFindBarPlace(_ label: String) -> String {
        let page = browsers.visibleRuntime?.pageViews.last
        let keys = findPanel?.holdsFirstResponder == true ? "bar"
            : page.flatMap { p in (window?.firstResponder as? NSView).map { $0.isDescendant(of: p) } } == true ? "page" : "other"
        guard overlay.findVisible, let find = findPanel else { return "findBarPlace \(label): no bar keys=\(keys)" }
        let peek = peeks.contains(where: \.coversPage)
        let under: Bool
        if let host = find.inWindowHost {
            under = host.superview === window?.contentView
        } else {
            // Two child windows: the later one is on top. A Peek drawn in the window is under every child window.
            let children = window?.childWindows ?? []
            let card = peeks.first(where: \.coversPage)?.window
            let at = children.firstIndex { $0 === find }, over = children.firstIndex { $0 === card }
            under = at.flatMap { a in over.map { a < $0 } } ?? false
        }
        return "findBarPlace \(label): \(!peek ? "no peek" : under ? "under the peek" : "over the peek") panel=\(find.ownWindowShows ? 1 : 0) keys=\(keys)"
    }
}

extension LittleFindBar {
    /// For `cra://debug?littleFindPlace=<label>`: whether the bar's own window is on screen, and who has the keyboard.
    func placeReadout(_ label: String, page: NSView?) -> String {
        let view = page?.window?.firstResponder as? NSView
        let keys = barHasKeys ? "bar" : page.flatMap { p in view.map { $0.isDescendant(of: p) } } == true ? "page" : "other"
        guard overlay.findVisible, let panel else { return "little find place \(label): no bar keys=\(keys)" }
        return "little find place \(label): panel=\(panel.ownWindowShows ? 1 : 0) keys=\(keys)"
    }
}
