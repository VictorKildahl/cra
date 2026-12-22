import AppKit
import CraEngine

/// An extension's side panel (Chrome's chrome.sidePanel) as a card on the right of the window's
/// panes: a header with the extension's icon, name and a close button, and the panel page under
/// it. Arc has no side panel, so extensions that open in one (MetaMask by default) did nothing
/// there; Chrome shows it beside the page, and so does Cra. Settings ▸ Extensions ▸ Side panels puts
/// the header on the window's colour above a card of the page alone, as Dia does (`look`).
final class ExtensionSidePanelCard: NSView {
    /// Where the panel page's views go (EmbeddedPages), or where its window is laid over.
    let pageArea = NSView()
    private let header = NSView()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    let closeButton = ToolbarGlyphButton()
    private let hairline = NSView()
    private let shadowView = CardShadowView()
    var cornerRadius: CGFloat = CraMetrics.contentCornerRadius {
        didSet { if cornerRadius != oldValue { applyLook() } }
    }
    /// The card's corners one by one where the window's differ (macOS 27, #2275), as PaneCardView's.
    var cornerRadii: WindowCorners? {
        didSet { if cornerRadii != oldValue { applyCornerRadii(); syncShadow() } }
    }
    var castsShadow = true { didSet { syncShadow() } }
    /// Where the header sits: in the card (Cra's), or above it on the window's colour (Dia's).
    var look = ExtensionSidePanelLook.headerInCard {
        didSet {
            guard look != oldValue else { return }
            applyLook()
            refreshColors()
            needsLayout = true
        }
    }
    private var appearanceObservation: NSKeyValueObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        pageArea.wantsLayer = true
        pageArea.layer?.cornerCurve = .continuous
        pageArea.autoresizesSubviews = false
        hairline.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingTail
        title.cell?.usesSingleLineMode = true
        header.addSubview(icon)
        header.addSubview(title)
        header.addSubview(closeButton)
        addSubview(pageArea)
        addSubview(header)
        addSubview(hairline)
        applyLook()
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

    /// The round goes on the card: the whole panel with the header in it, or the page under a header above it.
    private func applyLook() {
        let above = look == .headerAbove
        layer?.cornerRadius = above ? 0 : cornerRadius
        layer?.masksToBounds = !above
        pageArea.layer?.cornerRadius = above ? cornerRadius : 0
        pageArea.layer?.masksToBounds = above
        hairline.isHidden = above
        title.font = .systemFont(ofSize: look.titleSize, weight: look.titleIsMedium ? .medium : .regular)
        applyCornerRadii()
        syncShadow()
    }

    private func applyCornerRadii() {
        let (card, other): (NSView, NSView) = look == .headerAbove ? (pageArea, self) : (self, pageArea)
        if let layer = other.layer, LayerCorners.hasMask(layer) { layer.mask = nil }
        guard let layer = card.layer, cornerRadii != nil || LayerCorners.hasMask(layer) else { return }
        LayerCorners.apply(layer, radii: cornerRadii ?? WindowCorners(uniform: Double(cornerRadius)), flipped: card.isFlipped)
    }

    /// The panel page follows the app's appearance, as pages do. A header in the card matches it; a header
    /// above the card is on the window's colour, so it takes the space theme's ink as the sidebar does.
    private func refreshColors() {
        let above = look == .headerAbove
        let canvas = CraBrowser.pageCanvasColor.cgColor
        let pageDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let dark = above ? effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua : pageDark
        layer?.backgroundColor = above ? nil : canvas
        pageArea.layer?.backgroundColor = above ? canvas : nil
        header.wantsLayer = true
        header.layer?.backgroundColor = above ? nil : canvas
        let ink = dark ? NSColor(white: 1, alpha: 0.85) : NSColor(white: 0, alpha: 0.8)
        title.textColor = ink
        hairline.layer?.backgroundColor = NSColor(white: pageDark ? 1 : 0, alpha: 0.08).cgColor
        closeButton.configure(symbol: "xmark", image: nil, help: L10n.tr("Close Side Panel"), enabled: true, width: ExtensionSidePanelLook.closeSide,
                              iconSize: look.closeGlyphSize, tint: ink.withAlphaComponent(look.closeAlpha),
                              hover: NSColor(white: dark ? 1 : 0, alpha: 0.08))
    }

    /// The space's theme reaches the panel through the shell's appearance.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if look == .headerAbove { refreshColors() }
    }

    override func layout() {
        super.layout()
        let l = look.layout(size: bounds.size, titleHeight: ceil(title.intrinsicContentSize.height), scale: window?.backingScaleFactor ?? 2)
        header.frame = l.header
        icon.frame = l.icon
        closeButton.frame = l.closeButton
        title.frame = l.title
        if let line = l.hairline { hairline.frame = line }
        pageArea.frame = l.page
        EmbeddedPages.place(pageArea.subviews, in: pageArea.bounds)
        applyCornerRadii()  // the mask has the card's size
        syncShadow()
    }

    /// The corners of the panel page's own window that meet the card's round: the bottom two under a header in
    /// the card, all four on a card of the page alone.
    func pageCorners(flipped: Bool) -> CACornerMask {
        if look == .headerAbove { return [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner] }
        return flipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    /// The rounded card in the panel's coordinates: the whole panel, or the page under a header above it.
    var cardFrame: NSRect { look == .headerAbove ? pageArea.frame : bounds }

    /// For `cra://debug?sidePanelLook=`: the header, the card and the page, in `view`'s coordinates.
    func debugFrames(in view: NSView) -> (header: NSRect, card: NSRect, page: NSRect) {
        (convert(header.frame, to: view), convert(cardFrame, to: view), convert(pageArea.frame, to: view))
    }

    /// For the same readout, where the corners differ: ` corners=<tl>,<tr>,<bl>,<br> masked=<0|1> shadow=<0|1>`, whether the
    /// card is clipped to them and its shadow follows them. Empty for one radius.
    var cornersReadout: String {
        guard let r = cornerRadii else { return "" }
        let view: NSView = look == .headerAbove ? pageArea : self
        let card = view.layer
        return String(format: " corners=%.0f,%.0f,%.0f,%.0f masked=%d shadow=%d", r.topLeft, r.topRight, r.bottomLeft, r.bottomRight,
                      card.map(LayerCorners.hasMask) == true && card?.mask?.frame == card?.bounds ? 1 : 0, shadowView.cornerRadii == r ? 1 : 0)
    }

    // The same shadow as a page card (PaneCardView): a sibling behind the card.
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
        shadowView.cornerRadii = cornerRadii
        let card = look == .headerAbove ? superview.map { convert(cardFrame, to: $0) } ?? frame : frame
        let f = card.insetBy(dx: -CardShadowView.pad, dy: -CardShadowView.pad)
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
    /// The newly opened panel page waiting to take keyboard focus once its view is attached to the window (#2350).
    private weak var pendingFocusBrowser: CraBrowser?

    private final class Page {
        let browser: CraBrowser
        let extensionID: String
        let profile: String
        /// The panel page's own page target, so a request from the panel itself
        /// (chrome.sidePanel.close() in it) finds this window and this panel.
        var target: String?

        init(browser: CraBrowser, state: ExtensionSidePanelState) {
            self.browser = browser
            extensionID = state.extensionID
            profile = state.profile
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

    /// Whether the currently shown side panel's page holds keyboard focus in this window (#2350).
    var hasKeyboardFocus: Bool { browser.map(hasFocus(for:)) ?? false }

    private var focusContext: ExtensionSidePanelFocus.Context {
        owner?.sidePanelFocusContext ?? .init(otherWindowIsKey: true)
    }

    private func hasFocus(for b: CraBrowser) -> Bool {
        guard let responder = mainWindow?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: b.containerView)
    }

    private func requestFocus(for b: CraBrowser) {
        pendingFocusBrowser = b
        focusIfReady(b)
    }

    private func focusIfReady(_ b: CraBrowser) {
        guard pendingFocusBrowser === b else { return }
        guard browser === b, let mainWindow, !focusContext.isBlocked else {
            pendingFocusBrowser = nil
            return
        }
        guard b.containerView.window === mainWindow else { return }
        pendingFocusBrowser = nil
        if !mainWindow.isKeyWindow, mainWindow.canBecomeKey { mainWindow.makeKey() }
        if let render = EmbeddedPages.renderView(in: b.containerView) { mainWindow.makeFirstResponder(render) }
        b.setFocused(true)
    }

    /// Owns the browser `b` (a panel page).
    func owns(_ b: CraBrowser) -> Bool { slot(of: b) != nil }

    /// Has the panel page whose page target is `target`.
    func hasPage(target: String) -> Bool { pages.values.contains { $0.target == target } }

    private func slot(of b: CraBrowser) -> ExtensionSidePanelSlot? { pages.first { $0.value.browser === b }?.key }

    /// `tab`: the tab the request is for (nil: none of this window's, such as the panel page
    /// itself). `profilePath`: the asking page's profile folder (nil = Default), where the panel loads.
    func handle(_ request: ExtensionSidePanelRequest, tab: UUID?, profilePath: String?) {
        let page = pages.first { $0.value.target == request.targetID }?.key
        var focusSlot: ExtensionSidePanelSlot?
        var createdNewPage = false
        var returnFocus = false
        switch panels.apply(request, tab: tab, split: tab.map(app.store.paneTabIDs(for:)) ?? [], from: page) {
        case .none: return
        case .hide(let slot):
            CraLog.note("side panel hides \(request.extensionID)")
            returnFocus = closePage(slot)
        case .show(let slot, let wanted):
            createdNewPage = load(wanted, in: slot, profilePath: profilePath)
            focusSlot = slot
        }
        sync()
        if let focusSlot, let shown = pages[focusSlot]?.browser,
           ExtensionSidePanelFocus.focusesOnShow(slot: focusSlot, shownSlot: shownSlot,
                                                 newPage: createdNewPage, context: focusContext) {
            requestFocus(for: shown)
        } else if returnFocus {
            owner?.returnFocusFromSidePanel()
        }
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

    @discardableResult
    private func load(_ wanted: ExtensionSidePanelState, in slot: ExtensionSidePanelSlot, profilePath: String?) -> Bool {
        CraLog.note("side panel shows \(wanted.extensionID) in \(wanted.profile)")
        if let page = pages[slot], page.extensionID == wanted.extensionID, page.profile == wanted.profile {
            // Another page of the same panel (chrome.sidePanel.setOptions with a new path). In a
            // tab's slot it is asked about once it has loaded, as a new panel is.
            page.browser.loadURL(wanted.url)
            return false
        }
        closePage(slot)
        // Not a tab to the extension, as in Chrome (#265).
        let b = CraBrowser(frame: NSRect(x: 0, y: 0, width: ExtensionSidePanelWidth.initial, height: 600),
                           extensionSidePanelURL: wanted.url, delegate: self, profilePath: profilePath)
        let page = Page(browser: b, state: wanted)
        pages[slot] = page
        // Out of sight until sync puts it in the card: it may be for a tab not in front.
        if let host = b.hostWindow { attach(host); conceal(page) }
        Task { [weak self] in await self?.resolvePageTarget(of: b) }
        return true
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
        let returnFocus = closePage(slot)
        sync()
        if returnFocus { owner?.returnFocusFromSidePanel() }
    }

    /// Every panel closes: the window is put away or closed, and its pages with it.
    func closeAll() {
        if let page = shownSlot.flatMap({ pages[$0] }) { CraLog.note("side panel hides \(page.extensionID)") }
        for slot in Array(pages.keys) {
            panels.remove(slot)
            closePage(slot)
        }
    }

    @discardableResult
    private func closePage(_ slot: ExtensionSidePanelSlot) -> Bool {
        guard let page = pages.removeValue(forKey: slot) else { return false }
        let b = page.browser
        let hadFocus = hasFocus(for: b)
        if pendingFocusBrowser === b { pendingFocusBrowser = nil }
        if shownSlot == slot {
            shownSlot = nil
            shell.sidePanelWidth = 0
        }
        if b.hostWindow == nil { b.containerView.removeFromSuperview() }
        if let host = b.hostWindow {
            attachedOnce.remove(ObjectIdentifier(host))
            if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
            host.parent?.removeChildWindow(host)
            host.orderOut(nil)
        }
        b.close()
        return ExtensionSidePanelFocus.returnsToPage(hadFocus: hadFocus,
                                                     peekOpen: owner?.hasOpenInWindowPeek ?? false,
                                                     context: focusContext)
    }

    /// Out of sight and alive, as a hidden tab's page is.
    private func conceal(_ page: Page) {
        let b = page.browser
        if pendingFocusBrowser === b { pendingFocusBrowser = nil }
        guard let host = b.hostWindow else { b.containerView.removeFromSuperview(); return }
        host.contentView?.isHidden = true
        if let views = EmbeddedPages.pageViews(of: host) { for v in views { v.removeFromSuperview() } }
        if host.isVisible { host.orderOut(nil) }
    }

    /// A panel opened for a tab is the window's when the extension's options for no tab
    /// (chrome.sidePanel.getOptions({}), asked in the panel page once each page of it has loaded,
    /// ExtensionSidePanels.ask) name this page: MetaMask's manifest page. Otherwise the extension
    /// set it for that tab (setOptions with a tabId, as Claude in Chrome does) and it stays with the
    /// tab. Chromium's sidePanelRequested names no such difference. A question that fails is the
    /// window's (isWindowWide); one that never comes back leaves the panel with its tab. The
    /// question carries the page's load, and an answer that comes back after the page has loaded
    /// another URL changes nothing (settle).
    private func settle(_ page: Page, in slot: ExtensionSidePanelSlot, load: Int) {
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

    /// Focuses the panel's page as a click in it does (scripts/scenario.sh, sidePanel=focus).
    func debugFocus() {
        guard let browser else { CraLog.note("side panel focus: no panel"); return }
        browser.setFocused(true)
        CraLog.note("side panel focus: focused")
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
        let w = ExtensionSidePanelWidth.clamp(Double(shell.sidePanelWidth - dx), container: container, gap: Double(shell.splitGap),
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
            cv.layer?.maskedCorners = shell.sidePanel.pageCorners(flipped: cv.isFlipped)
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
            guard rect != nil else {
                if pendingFocusBrowser === b { pendingFocusBrowser = nil }
                let hadFocus = hasFocus(for: b)
                view.removeFromSuperview()
                if ExtensionSidePanelFocus.returnsToPage(hadFocus: hadFocus,
                                                         peekOpen: owner?.hasOpenInWindowPeek ?? false,
                                                         context: focusContext) {
                    owner?.returnFocusFromSidePanel()
                }
                return
            }
            let attaching = view.superview !== area
            if attaching { area.addSubview(view) }
            view.frame = area.bounds
            view.autoresizingMask = [.width, .height]
            if attaching { owner?.sidePanelPageAttached() }
            focusIfReady(b)
            return
        }
        guard let mainWindow, let b = browser, let host = b.hostWindow, attachedOnce.contains(ObjectIdentifier(host)) else { return }
        guard let rect else {
            // The panel does not fit (a narrow window, a page in full screen): out of sight, as
            // a hidden tab's window is. Left on screen it stayed where the panel was, outside
            // a window that had just shrunk.
            if pendingFocusBrowser === b { pendingFocusBrowser = nil }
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
        // The panel's round, which a narrow margin makes larger (#366), on the corners the card's look rounds.
        if let cv = host.contentView, let layer = cv.layer {
            let card = shell.sidePanel
            LayerCorners.apply(layer, radii: card.cornerRadii ?? WindowCorners(uniform: Double(card.cornerRadius)),
                               corners: card.pageCorners(flipped: cv.isFlipped), flipped: cv.isFlipped)
        }
        host.contentView?.isHidden = false
        if !host.isVisible {
            host.orderFront(nil)
            owner?.sidePanelPageAttached()
        }
        if EmbeddedPages.isEnabled, let views = EmbeddedPages.pageViews(of: host) {
            EmbeddedPages.markHost(host)
            let area = shell.sidePanel.pageArea
            if views.contains(where: { $0.superview !== area }) { for v in views { area.addSubview(v) } }
            EmbeddedPages.place(views, in: area.bounds)
        }
        focusIfReady(b)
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
        guard let slot = slot(of: browser), let page = pages[slot], let load = panels.ask(slot) else { return }
        settle(page, in: slot, load: load)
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
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        if app.runExtensionCommandBeforePage(event) { return true }
        return app.handleReservedKey(event)
    }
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
        let hadFocus = hasFocus(for: browser)
        if pendingFocusBrowser === browser { pendingFocusBrowser = nil }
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
        if ExtensionSidePanelFocus.returnsToPage(hadFocus: hadFocus,
                                                 peekOpen: owner?.hasOpenInWindowPeek ?? false,
                                                 context: focusContext) {
            owner?.returnFocusFromSidePanel()
        }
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
