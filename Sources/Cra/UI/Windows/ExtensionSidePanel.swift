import AppKit
import CraCEF

/// An extension's side panel (Chrome's chrome.sidePanel) as a card on the right of the window's
/// panes: a header with the extension's icon, name and a close button, and the panel page under
/// it. Arc has no side panel, so extensions that open in one (MetaMask by default) did nothing
/// there; Chrome shows it beside the page, and so does Cra.
final class ExtensionSidePanelCard: NSView {
    static let headerHeight: CGFloat = 36

    /// Where the panel page's views go (EmbeddedPages), or where its window is laid over.
    let pageArea = NSView()
    private let header = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    let closeButton = ToolbarGlyphButton()
    private let hairline = NSView()
    private let shadowView = CardShadowView()
    var cornerRadius: CGFloat = CraMetrics.contentCornerRadius {
        didSet { layer?.cornerRadius = cornerRadius; syncShadow() }
    }
    var castsShadow = true { didSet { syncShadow() } }
    private var appearanceObservation: NSKeyValueObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        pageArea.wantsLayer = true
        pageArea.autoresizesSubviews = false
        hairline.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.cell?.usesSingleLineMode = true
        header.addSubview(icon)
        header.addSubview(title)
        header.addSubview(closeButton)
        addSubview(pageArea)
        addSubview(header)
        addSubview(hairline)
        refreshColors()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshColors() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(name: String, icon image: NSImage?) {
        title.stringValue = name
        icon.image = image ?? SidebarSymbols.image("puzzlepiece.extension", size: 14)
        refreshColors()
    }

    /// The panel page follows the app's appearance, as pages do; the header matches it.
    private func refreshColors() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = CraBrowser.pageCanvasColor.cgColor
        header.wantsLayer = true
        header.layer?.backgroundColor = CraBrowser.pageCanvasColor.cgColor
        let ink = dark ? NSColor(white: 1, alpha: 0.85) : NSColor(white: 0, alpha: 0.8)
        title.textColor = ink
        hairline.layer?.backgroundColor = NSColor(white: dark ? 1 : 0, alpha: 0.08).cgColor
        closeButton.configure(symbol: "xmark", image: nil, help: "Close Side Panel", enabled: true, width: 26, iconSize: 11,
                              tint: ink.withAlphaComponent(0.7), hover: NSColor(white: dark ? 1 : 0, alpha: 0.08))
    }

    override func layout() {
        super.layout()
        let b = bounds, h = Self.headerHeight
        header.frame = NSRect(x: 0, y: b.height - h, width: b.width, height: h)
        icon.frame = NSRect(x: 12, y: (h - 16) / 2, width: 16, height: 16)
        closeButton.frame = NSRect(x: b.width - 8 - 26, y: (h - 26) / 2, width: 26, height: 26)
        let titleH = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: icon.frame.maxX + 8, y: (h - titleH) / 2, width: max(0, closeButton.frame.minX - icon.frame.maxX - 16), height: titleH)
        hairline.frame = NSRect(x: 0, y: b.height - h - 1, width: b.width, height: 1)
        pageArea.frame = NSRect(x: 0, y: 0, width: b.width, height: max(0, b.height - h - 1))
        EmbeddedPages.place(pageArea.subviews, in: pageArea.bounds)
    }

    // The same shadow as a page card (PaneCardView): a sibling behind it.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let superview {
            if shadowView.superview !== superview { superview.addSubview(shadowView, positioned: .below, relativeTo: self) }
        } else {
            shadowView.removeFromSuperview()
        }
        syncShadow()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) { super.setFrameOrigin(newOrigin); syncShadow() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); syncShadow() }
    override var isHidden: Bool { didSet { syncShadow() } }

    private func syncShadow() {
        let on = castsShadow && cornerRadius > 0 && !isHidden && superview != nil
        shadowView.isHidden = !on
        guard on else { return }
        shadowView.cornerRadius = cornerRadius
        let f = frame.insetBy(dx: -CardShadowView.pad, dy: -CardShadowView.pad)
        if shadowView.frame != f { shadowView.frame = f }
    }
}

/// One main window's extension side panels: shows, swaps and hides the panel pages as extensions
/// ask, each in its own Cra browser on the asking page's profile. ExtensionSidePanels decides which
/// panel is for which tabs and which one the card shows for the tab in front.
@MainActor
final class ExtensionSidePanelController: NSObject, @preconcurrency CraBrowserDelegate {
    private unowned let app: AppDelegate
    private unowned let shell: ShellView
    private weak var owner: MainWindowController?
    private var mainWindow: NSWindow? { owner?.window }
    private var panels = ExtensionSidePanels()
    /// Each panel's page. A tab's panel keeps its page while another tab is in front, as Chrome
    /// keeps it, so it comes back as it was: Claude in Chrome goes on with its task in it.
    private var pages: [ExtensionSidePanelSlot: Page] = [:]
    /// The panel in the card, nil while it shows none.
    private var shownSlot: ExtensionSidePanelSlot?
    /// The page in the card.
    private var browser: CraBrowser? { shownSlot.flatMap { pages[$0]?.browser } }
    /// The page's area in window coordinates, nil while the shell shows no panel.
    private var bodyRect: NSRect?
    /// Page windows already made borderless and adopted (weakly keyed by identity; one per browser).
    private var attachedOnce: Set<ObjectIdentifier> = []

    private final class Page {
        let browser: CraBrowser
        let extensionID: String
        let profile: String
        /// The panel page's own page target, so a request from the panel itself
        /// (chrome.sidePanel.close() in it) finds this window and this panel.
        var target: String?
        /// Opened for a tab and not yet asked whether it is the window's (settle).
        var unsettled: Bool

        init(browser: CraBrowser, state: ExtensionSidePanelState, unsettled: Bool) {
            self.browser = browser
            extensionID = state.extensionID
            profile = state.profile
            self.unsettled = unsettled
        }
    }

    private static let widthKey = "extensionSidePanelWidth"
    static var savedWidth: CGFloat {
        get { CGFloat(UserDefaults.standard.object(forKey: widthKey) as? Double ?? ExtensionSidePanelWidth.initial) }
        set { UserDefaults.standard.set(Double(newValue), forKey: widthKey) }
    }

    init(app: AppDelegate, shell: ShellView, owner: MainWindowController) {
        self.app = app
        self.shell = shell
        self.owner = owner
        super.init()
        shell.sidePanel.closeButton.action = { [weak self] in self?.hide() }
        shell.onSidePanelFrame = { [weak self] rect in self?.place(rect) }
        shell.sidePanelHandle.onDrag = { [weak self] dx in self?.resize(by: dx) }
    }

    var isShowing: Bool { shownSlot != nil }

    /// Owns the browser `b` (a panel page).
    func owns(_ b: CraBrowser) -> Bool { slot(of: b) != nil }

    /// Has the panel page whose page target is `target`.
    func hasPage(target: String) -> Bool { pages.values.contains { $0.target == target } }

    private func slot(of b: CraBrowser) -> ExtensionSidePanelSlot? { pages.first { $0.value.browser === b }?.key }

    /// `tab`: the tab the request is for (nil: none of this window's, such as the panel page
    /// itself). `profilePath`: the asking page's profile folder (nil = Default), where the panel loads.
    func handle(_ request: ExtensionSidePanelRequest, tab: UUID?, profilePath: String?) {
        let page = pages.first { $0.value.target == request.targetID }?.key
        switch panels.apply(request, tab: tab, split: tab.map(app.store.paneTabIDs(for:)) ?? [], from: page) {
        case .none: return
        case .hide(let slot):
            CraLog.note("side panel hides \(request.extensionID)")
            closePage(slot)
        case .show(let slot, let wanted):
            load(wanted, in: slot, profilePath: profilePath)
        }
        sync()
    }

    /// The tab in front changed (MainWindowController.refresh): a tab's own panel shows only with
    /// its tab, the window's on every other tab. A tab's panel closes with its tab, and with its
    /// tab's page: a pinned tab or a Favorite closed with ⌘W keeps its row and unloads its page
    /// (MainWindowController.closeTab), and its panel came back with the page loaded afresh.
    func followSelectedTab() {
        for tab in panels.tabs where app.store.item(tab)?.isTab != true || app.runtime(for: tab) == nil {
            if let page = pages[.tab(tab)] { CraLog.note("side panel closes \(page.extensionID) with its tab's page") }
            panels.remove(.tab(tab))
            closePage(.tab(tab))
        }
        let before = shownSlot.flatMap { pages[$0] }
        sync()
        let after = shownSlot.flatMap { pages[$0] }
        guard before !== after else { return }
        if let before { CraLog.note("side panel hides \(before.extensionID) while another tab is in front") }
        if let after, let slot = shownSlot {
            CraLog.note("side panel shows \(after.extensionID) again for \(slot == .window ? "the window" : "its tab")")
        }
    }

    private func load(_ wanted: ExtensionSidePanelState, in slot: ExtensionSidePanelSlot, profilePath: String?) {
        CraLog.note("side panel shows \(wanted.extensionID) in \(wanted.profile)")
        if let page = pages[slot], page.extensionID == wanted.extensionID, page.profile == wanted.profile {
            // Another page of the same panel (chrome.sidePanel.setOptions with a new path).
            page.browser.loadURL(wanted.url)
            return
        }
        closePage(slot)
        // Not a tab to the extension, as in Chrome (#265).
        let b = CraBrowser(frame: NSRect(x: 0, y: 0, width: ExtensionSidePanelWidth.initial, height: 600),
                           extensionSidePanelURL: wanted.url, delegate: self, profilePath: profilePath)
        let unsettled = if case .tab = slot { true } else { false }
        let page = Page(browser: b, state: wanted, unsettled: unsettled)
        pages[slot] = page
        // Out of sight until sync puts it in the card: it may be for a tab not in front.
        if let host = b.hostWindow { attach(host); conceal(page) }
        Task { [weak self] in await self?.resolvePageTarget(of: b) }
    }

    /// Puts the panel for the tab in front (or another pane of its split) in the card; the others'
    /// pages stay alive out of sight.
    private func sync() {
        let tab = owner?.selectedTabID
        let slot = panels.shownSlot(for: tab, split: tab.map(app.store.paneTabIDs(for:)) ?? [])
        guard slot != shownSlot else { return }
        if let old = shownSlot, let page = pages[old] { conceal(page) }
        shownSlot = slot
        guard let page = slot.flatMap({ pages[$0] }) else {
            shell.sidePanelWidth = 0
            return
        }
        let entry = ExtensionStore.shared.entries.first { $0.extensionID == page.extensionID }
        shell.sidePanel.show(name: entry?.name ?? "Extension", icon: entry?.icon)
        if let host = page.browser.hostWindow { attach(host) }
        place(bodyRect)
        shell.sidePanelWidth = Self.savedWidth
    }

    /// The panel on screen closes (its close button, cra://debug?sidePanel=close). The tab in
    /// front then shows the window's panel, if it has one.
    func hide() {
        guard let slot = shownSlot, let page = pages[slot] else { return }
        CraLog.note("side panel hides \(page.extensionID)")
        panels.remove(slot)
        closePage(slot)
        sync()
    }

    /// Every panel closes: the window is put away or closed, and its pages with it.
    func closeAll() {
        if let page = shownSlot.flatMap({ pages[$0] }) { CraLog.note("side panel hides \(page.extensionID)") }
        for slot in Array(pages.keys) {
            panels.remove(slot)
            closePage(slot)
        }
    }

    private func closePage(_ slot: ExtensionSidePanelSlot) {
        guard let page = pages.removeValue(forKey: slot) else { return }
        if shownSlot == slot {
            shownSlot = nil
            shell.sidePanelWidth = 0
        }
        let b = page.browser
        if b.hostWindow == nil { b.containerView.removeFromSuperview() }
        if let host = b.hostWindow {
            attachedOnce.remove(ObjectIdentifier(host))
            if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
            host.parent?.removeChildWindow(host)
            host.orderOut(nil)
        }
        b.close()
    }

    /// Out of sight and alive, as a hidden tab's page is.
    private func conceal(_ page: Page) {
        let b = page.browser
        guard let host = b.hostWindow else { b.containerView.removeFromSuperview(); return }
        host.contentView?.isHidden = true
        if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
        if host.isVisible { host.orderOut(nil) }
    }

    /// A panel opened for a tab is the window's when the extension's options for no tab
    /// (chrome.sidePanel.getOptions({}), asked in the panel page once it has loaded) name this page:
    /// MetaMask's manifest page. Otherwise the extension set it for that tab (setOptions with a
    /// tabId, as Claude in Chrome does) and it stays with the tab. Chromium's sidePanelRequested
    /// names no such difference. A question that fails is the window's (isWindowWide); one that
    /// never comes back leaves the panel with its tab. The question carries the page's load, and
    /// an answer that comes back after the page has loaded another URL changes nothing (settle).
    private func settle(_ page: Page, in slot: ExtensionSidePanelSlot) {
        guard let load = panels.load(in: slot) else { return }
        page.unsettled = false
        let script = "chrome.sidePanel.getOptions({}).then(o => JSON.stringify({path: o.path ?? null, enabled: o.enabled ?? null}))"
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true, "awaitPromise": true]),
              let params = String(data: data, encoding: .utf8) else { return }
        page.browser.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self, weak page] result, _ in
            let object = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let answer = (object?["result"] as? [String: Any])?["value"] as? String
            DispatchQueue.main.async {
                guard let self, let page, self.pages[slot] === page else { return }
                self.settled(page, in: slot, load: load, options: ExtensionSidePanelOptions(answer: answer))
            }
        }
    }

    private func settled(_ page: Page, in slot: ExtensionSidePanelSlot, load: Int, options: ExtensionSidePanelOptions?) {
        switch panels.settle(slot, load: load, options: options) {
        case .stale:
            CraLog.note("side panel of \(page.extensionID) answers for an earlier page")
            return
        case .tab:
            CraLog.note("side panel of \(page.extensionID) is for its tab")
            return
        case .window:
            CraLog.note("side panel of \(page.extensionID) is for every tab")
        }
        let shown = shownSlot == slot
        closePage(.window)
        pages[.window] = pages.removeValue(forKey: slot)
        if shown { shownSlot = .window }
        sync()
    }

    private func resolvePageTarget(of b: CraBrowser) async {
        let info: [String: Any]? = await withCheckedContinuation { cont in
            b.sendDevToolsMethod("Target.getTargetInfo", params: "{}") { result, _ in
                cont.resume(returning: result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
            }
        }
        guard let slot = slot(of: b) else { return }
        pages[slot]?.target = (info?["targetInfo"] as? [String: Any])?["targetId"] as? String
    }

    /// cra://debug?sidePanelJS=: the expression's value in the panel page on screen, to cra.log.
    func debugEvaluate(_ expression: String) {
        guard let browser,
              let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else {
            CraLog.note("side panel evaluates \(expression): no panel")
            return
        }
        browser.sendDevToolsMethod("Runtime.evaluate", params: params) { result, error in
            let object = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let value = (object?["result"] as? [String: Any])?["value"].map { "\($0)" }
            CraLog.note("side panel evaluates \(expression) to \(value ?? error ?? "nothing")")
        }
    }

    private func resize(by dx: CGFloat) {
        let container = Double(shell.contentContainer.bounds.width)
        let w = ExtensionSidePanelWidth.clamp(Double(shell.sidePanelWidth - dx), container: container, gap: Double(SplitPaneLayout.Constants.gap),
                                              pages: shell.sidePanelPageMinimum)
        Self.savedWidth = CGFloat(w)
        shell.sidePanelWidth = CGFloat(w)
    }

    // MARK: Page placement

    /// Like a tab's page (MainWindowController.browserManagerPageWindowsChanged): Chrome's window
    /// stays, borderless and empty, over the panel; its page views move into the card.
    private func attach(_ host: NSWindow) {
        guard let mainWindow, attachedOnce.insert(ObjectIdentifier(host)).inserted else { return }
        host.styleMask.remove([.titled, .resizable])
        host.styleMask.insert(.fullSizeContentView)
        ChromiumWindowCorners.setSquare(true, for: host)
        ChromiumChildHover.setDocked(true, for: host)
        host.titlebarAppearsTransparent = true
        host.titleVisibility = .hidden
        host.isMovable = false
        host.hasShadow = false
        host.isOpaque = false
        host.backgroundColor = .clear
        if let cv = host.contentView {
            cv.wantsLayer = true
            cv.layer?.cornerRadius = shell.sidePanel.cornerRadius
            cv.layer?.cornerCurve = .continuous
            cv.layer?.maskedCorners = cv.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            cv.layer?.masksToBounds = true
        }
        mainWindow.addChildWindow(host, ordered: .above)
        // Shown and raised under the overlay panels there, or ordered out while the panel has no room.
        place(bodyRect)
        if host.isVisible { owner?.sidePanelPageAttached() }
    }

    private func place(_ rect: NSRect?) {
        bodyRect = rect
        // The Chromium engine: no Chrome window per page; the page's view goes straight into the panel.
        if let b = browser, b.hostWindow == nil {
            let view = b.containerView
            let area = shell.sidePanel.pageArea
            guard rect != nil else { view.removeFromSuperview(); return }
            let attaching = view.superview !== area
            if attaching { area.addSubview(view) }
            view.frame = area.bounds
            view.autoresizingMask = [.width, .height]
            if attaching { owner?.sidePanelPageAttached() }
            return
        }
        guard let mainWindow, let host = browser?.hostWindow, attachedOnce.contains(ObjectIdentifier(host)) else { return }
        guard let rect else {
            // The panel does not fit (a narrow window, a page in full screen): out of sight, as
            // a hidden tab's window is. Left on screen it stayed where the panel was, outside
            // a window that had just shrunk.
            host.contentView?.isHidden = true
            if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
            if host.isVisible { host.orderOut(nil) }
            return
        }
        // Back from hidden: ordering out can take a child window off its parent.
        if host.parent !== mainWindow { mainWindow.addChildWindow(host, ordered: .above) }
        let target = mainWindow.convertToScreen(rect)
        if host.frame != target { host.setFrame(target, display: false) }
        if let cv = host.contentView, cv.frame.size != target.size { cv.frame = NSRect(origin: .zero, size: target.size) }
        // The panel's round, which a narrow margin makes larger (#366).
        if let layer = host.contentView?.layer, layer.cornerRadius != shell.sidePanel.cornerRadius { layer.cornerRadius = shell.sidePanel.cornerRadius }
        host.contentView?.isHidden = false
        if !host.isVisible {
            host.orderFront(nil)
            owner?.sidePanelPageAttached()
        }
        guard EmbeddedPages.isEnabled, let views = EmbeddedPages.pageViews(of: host) else { return }
        EmbeddedPages.markHost(host)
        let area = shell.sidePanel.pageArea
        if views.contains(where: { $0.superview !== area }) { for v in views { area.addSubview(v) } }
        EmbeddedPages.place(views, in: area.bounds)
    }

    /// The panel page's views (embedded in the card), so the window keeps its focus there.
    var embeddedViews: [NSView] {
        if let b = browser, b.hostWindow == nil { return b.containerView.superview == nil ? [] : [b.containerView] }
        guard let host = browser?.hostWindow else { return [] }
        return EmbeddedPages.pageViews(of: host) ?? []
    }

    // MARK: CraBrowserDelegate

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {}
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) {}
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        guard let slot = slot(of: browser), let page = pages[slot], page.unsettled else { return }
        settle(page, in: slot)
    }
    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {}
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {}
    /// Links the panel opens go to tabs in this window, as Chrome opens them in its window.
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        openTab(url, select: !background)
    }
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        openTab(url, select: !background)
        return nil
    }
    private func openTab(_ url: String, select: Bool) {
        guard let owner else { return }
        app.store.createTab(url: url, select: select, window: owner.windowID)
    }
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {}
    func browserDidCloseDevTools(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) {
        guard let page = slot(of: browser).flatMap({ pages[$0] }) else { return }
        attach(window)
        if self.browser !== browser { conceal(page) }
    }
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {}
    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {}
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool { app.handleReservedKey(event) }
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool { app.handleUnhandledKey(event) }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) { app.main.browserManager(download: download) }
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
        completion(false)
    }
    func browserDidReceiveFocus(_ browser: CraBrowser) {}
    /// window.close() in the panel page (MetaMask's "switch to popup view" does it): the panel goes.
    func browserDidClose(_ browser: CraBrowser) {
        guard let slot = slot(of: browser) else { return }
        CraLog.note("side panel page closed itself")
        pages[slot] = nil
        panels.remove(slot)
        if shownSlot == slot {
            shownSlot = nil
            shell.sidePanelWidth = 0
        }
        if browser.hostWindow == nil { browser.containerView.removeFromSuperview() }
        if let host = browser.hostWindow {
            attachedOnce.remove(ObjectIdentifier(host))
            if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
            host.parent?.removeChildWindow(host)
        }
        sync()
    }
}

extension ExtensionSidePanelController {
    /// The window a request is for: the one whose panel page asked, else the one showing the
    /// asking tab, else the window in use (a Little Window's page). The panel loads in the
    /// asking page's profile.
    static func route(_ request: ExtensionSidePanelRequest, tab: UUID?, app: AppDelegate) {
        let windows = app.mainWindows
        let owner = windows.first { $0.sidePanel.hasPage(target: request.targetID) }
            ?? tab.flatMap { id in windows.first { $0.browsers.runtime(for: id) != nil } }
            ?? app.main
        owner?.sidePanel.handle(request, tab: tab, profilePath: profilePath(request.profile))
    }

    /// Chromium's profile folder name as CraBrowser takes it: nil for Default.
    static func profilePath(_ directoryName: String) -> String? {
        directoryName == "Default" || directoryName.isEmpty ? nil
            : AppPaths.chromiumCache.appendingPathComponent(directoryName, isDirectory: true).path
    }
}
