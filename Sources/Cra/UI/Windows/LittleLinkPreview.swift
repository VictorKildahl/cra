import AppKit

/// The link preview for a Little Window or a Peek (#1771): the browser window's (StatusBubbleView), at the bottom left of
/// this window's page, saying what a click there does (LinkPreview.Surface). The window dropped its page's link status
/// before, so neither showed one, and Chrome's own bubble is off on every page. As in the browser window, it is in a
/// click-through panel just the preview's strip (StatusBubbleStrip, #346), which stays above the page's window.
@MainActor
final class LittleLinkPreview {
    let overlay = OverlayState()
    let view: StatusBubbleView
    private var panel: NSPanel?
    /// The Little Window (or Peek) the preview hangs on.
    private let window: () -> NSWindow?
    /// Its page's windows (Chromium's, hung on it), which the panel stays above.
    private let pageWindows: () -> [NSWindow]
    /// The page's area on screen.
    private let pageArea: () -> NSRect?

    init(window: @escaping () -> NSWindow?, pageWindows: @escaping () -> [NSWindow], page: @escaping () -> NSRect?) {
        self.window = window
        self.pageWindows = pageWindows
        self.pageArea = page
        view = StatusBubbleView(overlay: overlay)
        // The pointer stayed on a link: the strip widens to show the whole address.
        overlay.onStatusExpand = { [weak self] in self?.refit() }
    }

    /// The page reported the link under the pointer, "" for none.
    func show(_ status: String) {
        guard status != overlay.status else { return }
        overlay.status = status
        guard !status.isEmpty, let window = window() else { return }
        let panel = self.panel ?? makePanel()
        // Above the page's window, which can attach after the panel did.
        let children = window.childWindows ?? []
        let pages = pageWindows()
        let below = children.lastIndex { $0 === panel }.map { at in children[(at + 1)...].contains { c in pages.contains { $0 === c } } } ?? true
        if below {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        refit()
    }

    /// The page moved or changed size.
    func refit() {
        guard let panel, let page = pageArea() else { return }
        let frame = StatusBubbleStrip.frame(inPage: page, expanded: overlay.statusExpanded)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// The window closes: the panel goes with it.
    func close() {
        overlay.status = ""
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: StatusBubbleStrip.maxWidth, height: StatusBubbleStrip.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let content = panel.contentView!
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
        self.panel = panel
        return panel
    }

    /// For `cra://debug?linkPreviewPlace=<label>&target=little`: whether the preview's panel hangs on this window, sits at
    /// its page's bottom left and is above the page's windows.
    func placeReadout(_ label: String) -> String {
        guard let panel, let page = pageArea() else { return "Cra link preview place \(label): none" }
        let corner = abs(panel.frame.minX - page.minX) < 1 && abs(panel.frame.minY - page.minY) < 1
        let children = window()?.childWindows ?? []
        let at = children.lastIndex { $0 === panel } ?? -1
        let pages = pageWindows().compactMap { w in children.lastIndex { $0 === w } }
        return "Cra link preview place \(label): child=\(at >= 0 ? "yes" : "no") corner=\(corner ? "yes" : "no")"
            + " abovePage=\(at >= 0 && pages.allSatisfy { $0 < at } ? "yes" : "no")"
    }
}
