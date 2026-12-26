import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Chrome-style page windows: each tab's Chrome window over its pane, DevTools, Peek, and the BrowserManagerDelegate
/// calls about them.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Chrome-style page windows

    private func ensureOverlayPanel() {
        guard overlayPanel == nil, let window else { return }
        if FloatingSidebarController.inWindow {
            // In the window (CRA_FLAGS=sidebar=window): no overlay panel; the link preview stays in the window (ShellView.moveFindBar).
            guard findPanel == nil else { return }
            let find = FindBarPanel()
            shell.moveFindBar(to: find)
            let ask = askOnPage.view
            ask.frame = find.contentView!.bounds
            ask.autoresizingMask = [.width, .height]
            ask.isHidden = true
            find.contentView!.addSubview(ask)
            findPanel = find
            find.draw(in: window)
            if overlay.findVisible { find.attach(to: window) }
            return
        }
        func clearPanel() -> NSPanel {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isMovable = false
            panel.hidesOnDeactivate = false
            panel.contentView = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
            return panel
        }
        let panel = clearPanel()
        panel.ignoresMouseEvents = true
        let find = FindBarPanel()
        shell.moveOverlays(to: panel.contentView!, findBar: find)
        let ask = askOnPage.view
        ask.frame = find.contentView!.bounds
        ask.autoresizingMask = [.width, .height]
        ask.isHidden = true
        find.contentView!.addSubview(ask)
        window.addChildWindow(panel, ordered: .above)
        overlayPanel = panel
        findPanel = find
        if overlay.findVisible { window.addChildWindow(find, ordered: .above) }
    }

    /// Shows the focused card's ring above its page window while that page is not in the card.
    func syncRingPanel() {
        guard let window else { return }
        let card = shell.focusedCard
        let tab = browsers.visibleTabID
        let host = tab.flatMap { browsers.runtime(for: $0)?.hostWindow }
        let pageInOwnWindow = host.map { $0.isVisible && !EmbeddedPages.isHost($0) } ?? false
        let devTools = tab.flatMap { browsers.visibleDevToolsWindows[$0] }?.isVisible ?? false
        guard let card, let color = card.focusRing, card.window === window, pageInOwnWindow || devTools else {
            if let panel = ringPanel, panel.parent != nil { window.removeChildWindow(panel); panel.orderOut(nil) }
            return
        }
        let panel = ringPanel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.contentView = FocusRingView(frame: .zero)
            ringPanel = p
            return p
        }()
        let frame = window.convertToScreen(card.convert(card.bounds, to: nil))
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if let ring = panel.contentView {
            ring.layer?.borderColor = color.cgColor
            ring.layer?.cornerRadius = card.cornerRadius
        }
        if panel.parent == nil {
            window.addChildWindow(panel, ordered: .above)
            raiseOverlayPanels()
        }
    }

    /// A Peek's windows went on the window above its other children (opened, or back with its tab):
    /// the floating sidebar goes back in front of them (#295).
    func peekWindowsAttached() {
        guard let window else { return }
        for panel in floatingSidebar?.attachedPanels ?? [] {
            window.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    /// Overlay panel above the page windows (and the floating sidebar), the find bar above it; the agent's glow and cursor
    /// under the floating sidebar.
    func raiseOverlayPanels() {
        guard let window else { return }
        // Not while the window is on a Space not in front: ordering a child there takes macOS to that Space (#1774), nor
        // while a web app's launch holds it back: ordering a child orders the window in first (#2072).
        overlayRaiseWaits = !ChildWindowRaise.raisesNow(windowVisible: window.isVisible, onActiveSpace: window.isOnActiveSpace,
                                                           heldBack: app.windowsHeldBack)
        if overlayRaiseWaits { return }
        var panels: [NSPanel?] = [overlayPanel]
        if let ringPanel, ringPanel.parent != nil { panels.insert(ringPanel, at: 0) }
        if overlay.findVisible, findPanel?.inWindowHost == nil { panels.append(findPanel) }
        // A Peek (and its dimming) stays above everything else in the window but the hidden sidebar
        // slid out at the edge: that one is the sidebar, whose rows stay in reach of a Peek (#242, #295).
        // The command bar ⌘T opened from a Peek stays above the Peek (#379).
        let bar: [NSWindow]
        if commandBar.isOpen, let panel = commandPanelIfLoaded, panel.parent === window, !panel.hosted {
            bar = [panel]
        } else {
            bar = []
        }
        // During a Space or Library handoff a new page can be ordered front before the editor
        // has finished shrinking. Keep the editor over that page, including its noninteractive tail.
        let editors = window.childWindows?.compactMap { $0 as? StyleEditorPanel }.filter(\.isVisible) ?? []
        // An overlay drawn in the window (#1927) has no window to order. The agent's glow and cursor mark the page, so
        // the hidden sidebar slid out over the page stays above them, as in Arc and Dia (#1719: the glow drew over it).
        var wanted = panels.compactMap { $0 }.filter { ($0 as? InWindowPanel)?.hosted != true } + peeks.flatMap(\.peekWindows)
            + AgentGlow.panels(over: window) + AgentCursor.panels(over: window)
            + (floatingSidebar?.attachedPanels ?? []) + editors
            + AgentPill.panels(over: window) + ChromiumDialogs.dialogs(over: window) + PermissionPopover.panels(over: window) + bar
        // The launch shimmer (#2207) goes over the whole window, pages that come in under it too.
        wanted += LaunchShimmerPanel.panels(over: window) as [NSWindow]
        // Already the last children, in order, and showing: re-adding each one rebuilt the
        // window's ordering group, a window server round trip, on every tab switch.
        let children = window.childWindows ?? []
        if children.suffix(wanted.count).elementsEqual(wanted, by: ===), wanted.allSatisfy(\.isVisible) { return }
        for panel in wanted {
            window.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
            panel.orderFront(nil)
        }
    }

    /// The status bubble's screen frame: its strip at the bottom left of `page`, the page of the link (`linkPreviewPage`),
    /// the page's width once the preview shows the whole address.
    private func overlayPanelFrame(page: NSRect) -> NSRect {
        StatusBubbleStrip.frame(inPage: page, expanded: overlay.statusExpanded)
    }

    /// The page the link preview sits on, window coordinates: the pane whose page reported the link, which in a split
    /// need not be the focused one (#1771), else the focused pane's (`focusPage`).
    private func linkPreviewPage(frames: [UUID: NSRect], focusPage: NSRect) -> NSRect {
        guard let id = linkPreviewTabID, let body = frames[id] else { return focusPage }
        return pageRect(forBody: body, tab: id)
    }

    /// The link preview's panel over the page of the link, as the pointer goes from one pane's link to another's (#1771).
    func placeLinkPreviewPanel() {
        guard let window, let panel = overlayPanel, let id = linkPreviewTabID, let body = lastPaneFrames[id] else { return }
        let frame = overlayPanelFrame(page: window.convertToScreen(pageRect(forBody: body, tab: id)))
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// For `cra://debug?linkPreviewPlace=<label>`: which pane's page the link preview sits on, counted from the left, of
    /// how many (#1771: in a split it sat on the focused pane, whichever pane had the link).
    func linkPreviewPlaceReadout(_ label: String) -> String {
        guard let bubble = statusBubble, let bw = bubble.window, let window else { return "Cra link preview place \(label): none" }
        let corner = bw.convertToScreen(bubble.convert(bubble.bounds, to: nil)).origin
        let pages = shell.paneCards.filter { $0.tabID != ShellView.noTabID }
            .map { window.convertToScreen($0.webArea.convert($0.webArea.bounds, to: nil)) }.sorted { $0.minX < $1.minX }
        let pane = pages.firstIndex { $0.insetBy(dx: -1, dy: -1).contains(corner) }
        return "Cra link preview place \(label): pane=\(pane.map { String($0 + 1) } ?? "-") of \(pages.count)"
    }

    /// The find bar's screen frame: the top trailing corner of the focused page, of the part the
    /// window shows when the page goes past its edge beside the Library (#340), and under the
    /// floating toolbar while that is out (`FindBarPlacement`).
    func findPanelFrame(page: NSRect) -> NSRect {
        lastFindPage = page
        let inset = CraMetrics.findBarInset
        var page = page
        if let window, page.maxX > window.frame.maxX { page.size.width = max(0, window.frame.maxX - page.minX) }
        if askOnPage.state.enabled {
            let cover = shell.floatingToolbarCover
            let available = AskOnPageLayout.frame(preferred: CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude),
                                                 page: page, inset: inset, toolbarOverPage: cover).size
            askOnPage.constrain(to: available)
            return AskOnPageLayout.frame(preferred: askOnPage.size, page: page, inset: inset, toolbarOverPage: cover)
        }
        return FindBarPlacement.frame(page: page, size: CraMetrics.findBarSize, inset: inset,
                                      toolbarOverPage: shell.floatingToolbarCover)
    }

    /// Attaches the visible tabs' Chrome windows over their pane areas, hides the others.
    func browserManagerPageWindowsChanged(focus requested: Bool) {
        askOnPage.service.refresh()
        LinkSummaryPreviewController.shared.validate(windowID: windowID)
        guard let window else { return }
        // A page that turns up after its tab was switched to (made on the press) leaves the keys
        // with a field of Cra's own that took them meanwhile: a double-click's rename (#424).
        let focus = requested && !ownFieldHasKeys
        syncInfoBars()
        frameReleaseAfterChange?.cancel()
        frameReleaseAfterChange = app.composition.clock.after(HiddenFrameRelease.afterPageChange) { [weak self] in
            guard let self else { return }
            self.frameReleaseAfterChange = nil
            self.releaseHiddenFrames(now: self.app.composition.clock.now)
        }
        // A focus still waiting for its page to embed is stale once pages change without one.
        if !focus { embedFocusTab = nil }
        ensureOverlayPanel()
        let visibleIDs = Set(browsers.visibleTabIDs)
        let focused = browsers.visibleRuntime?.hostWindow
        for (id, rt) in browsers.runtimes {
            guard let w = rt.hostWindow else {
                if visibleIDs.contains(id) { updatePageTopGrabber(id, from: nil) }
                continue
            }
            // Chromium never learns that an ordered-out window is hidden (it checks for a hidden
            // NSView ancestor), so hidden tabs stayed "visible": background tabs autoplayed video
            // and ran at full speed. A hidden content view makes the tab hidden like Chrome's
            // background tabs: media waits until the tab is first shown.
            if !visibleIDs.contains(id) {
                w.contentView?.isHidden = true
                // An embedded page leaves the window with its card, so Chromium sees it hidden.
                if EmbeddedPages.isHost(w), let views = EmbeddedPages.pageViews(of: w) {
                    for v in views where v.superview !== w.contentView { v.removeFromSuperview() }
                }
                if w.isVisible {
                    w.orderOut(nil)
                    // On CEF a new background page started in a 10 pt window. Let it lay out at
                    // the pane size before autofocus can scroll its player off the top.
                    let pane = shell.webContainer
                    if w.parent == nil, !pane.bounds.isEmpty {
                        w.setFrame(window.convertToScreen(pane.convert(pane.bounds, to: nil)), display: false)
                    }
                }
                continue
            }
            // Shown while drawing for releaseHiddenFrames: a child below this window until now,
            // so it is attached above like any page window, opaque and clickable again.
            if releasingFrames.remove(id) != nil {
                Self.applyFrameRelease(HiddenFrameRelease.doneSteps(shown: true), to: w)
            }
            if w.parent !== window {
                // Borderless: a titled window gets macOS's rounded corners on all four sides,
                // which shows under the toolbar and where the page meets DevTools.
                w.styleMask.remove([.titled, .resizable])
                w.styleMask.insert(.fullSizeContentView)
                ChromiumWindowCorners.setSquare(true, for: w)
                ChromiumChildHover.setDocked(true, for: w)
                ChromiumChildFullscreen.attach(w)
                if let page = w.contentView.flatMap(EmbeddedPages.webContentsView(in:)) { PageDropRouter.install(on: page) }
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.isMovable = false
                w.hasShadow = false
                w.isOpaque = false
                w.backgroundColor = .clear
                if let cv = w.contentView {
                    cv.wantsLayer = true
                    cv.layer?.cornerRadius = CraMetrics.contentCornerRadius
                    cv.layer?.cornerCurve = .continuous
                    cv.layer?.maskedCorners = cv.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                    cv.layer?.masksToBounds = true
                }
                window.addChildWindow(w, ordered: .above)
            }
            // Hidden pages are not kept in step with the panes, so size this one before it shows.
            positionPageWindows(lastPaneFrames)
            w.contentView?.isHidden = false
            embedPage(id, from: w)
            updatePageTopGrabber(id, from: w)
            // Ordering a window that is already showing is a window server round trip too.
            if !w.isVisible { w.orderFront(nil) }
            if focus, w === focused, EmbeddedPages.isEnabled, browsers.visibleDevToolsWindow == nil {
                // Focus goes to the page inside this window; one not embedded yet takes it when it is.
                embedFocusTab = id
                focusEmbeddedPage(id)
            } else if focus, w === focused {
                w.makeKey()
                devToolsLog("page win \(w.windowNumber) makeKey -> isKey=\(w.isKeyWindow) canBecomeKey=\(w.canBecomeKey) style \(w.styleMask.rawValue)")
            }
        }
        releaseUnfocusedEmbeddedPage()
        syncVideoSpaceStandIns()
        syncRingPanel()
        if browsers.visibleDevToolsWindows.values.contains(where: { $0.parent === window }) {
            raisePageWindows()
        } else {
            raiseOverlayPanels()
        }
    }

    private func updatePageTopGrabber(_ id: UUID, from host: NSWindow?) {
        guard let window, let card = shell.card(for: id) else { return }
        let grabber = card.pageTopGrabber
        guard let page = EmbeddedPages.webContentsView(in: card.webArea)
            ?? host?.contentView.flatMap(EmbeddedPages.webContentsView(in:)) else {
            grabber.removeFromSuperview()
            return
        }
        grabber.isEnabled = { [weak self] in
            guard let self else { return false }
            return !self.isTornDown && self.store.settings.pageTopWindowDrag && !self.shell.contentFullscreen
        }
        // Arc's band reaches 60 pt from the card's top with its bar (#363): 28 pt under the toolbar.
        grabber.barHeight = { [weak card] in
            // A floating bar takes nothing from the page, so the band starts at the card's top.
            (card?.barInset ?? 0) + (card?.headerBannerInset ?? 0)
        }
        grabber.fillsWindow = { [weak self] in self?.shell.fillsWindow ?? false }
        grabber.titleDoubleClick = { [weak window] in (window as? CraWindow)?.performTitleDoubleClickAction() }
        grabber.attach(to: page, owner: window)
    }

    /// A hidden tab's page window is ordered out with its compositor suspended, and its last frame
    /// kept the page's surface, and the page's tiles in the GPU process (~15 MB a tab), alive after
    /// Chromium evicted it: every tab ever shown kept them. Chrome detaches a background tab from its
    /// one window instead. Ordered in for a moment, transparent and below this window, the page
    /// window draws a frame without the page and Chromium frees it (HiddenFrameRelease). It goes in
    /// as a child below this window, transparent the whole time, so nothing of it shows, over a
    /// full-screen window or in Stage Manager either (#261).
    func releaseHiddenFrames(now: Date) {
        let visible = Set(browsers.visibleTabIDs)
        let hidden = browsers.runtimes.values.compactMap { rt -> HiddenFrameRelease.Tab? in
            guard let at = rt.hiddenAt, rt.hostWindow != nil, !visible.contains(rt.tabID) else { return nil }
            return .init(id: rt.tabID, hiddenAt: at, releasedFor: rt.hiddenFrameReleasedFor)
        }
        guard let window else { return }
        let pass = HiddenFrameRelease.pass(HiddenFrameRelease.due(hidden, visible: visible.count, now: now).filter { id in
            guard let w = browsers.runtime(for: id)?.hostWindow else { return false }
            return !w.isVisible && w.parent == nil && !releasingFrames.contains(id)
        })
        if pass.more {
            frameReleaseAfterChange?.cancel()
            frameReleaseAfterChange = app.composition.clock.after(0.25 + HiddenFrameRelease.passGap) { [weak self] in
                guard let self else { return }
                self.frameReleaseAfterChange = nil
                self.releaseHiddenFrames(now: self.app.composition.clock.now)
            }
        }
        for id in pass.now {
            guard let rt = browsers.runtime(for: id), let w = rt.hostWindow, !w.isVisible, w.parent == nil,
                  !releasingFrames.contains(id) else { continue }
            rt.hiddenFrameReleasedFor = rt.hiddenAt
            releasingFrames.insert(id)
            Self.applyFrameRelease(HiddenFrameRelease.drawSteps, to: w, below: window)
            // Two or three frames: the compositor unsuspends, paints and commits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak w] in
                guard let w else { return }
                // Taken by browserManagerPageWindowsChanged when the tab was shown meanwhile. With
                // this controller gone the window still goes: left in, it stayed for good (#261).
                if let self, self.releasingFrames.remove(id) == nil { return }
                Self.applyFrameRelease(HiddenFrameRelease.doneSteps(shown: false), to: w)
            }
        }
    }

    /// Does HiddenFrameRelease's steps to a page window; `window` is the one it goes below.
    private static func applyFrameRelease(_ steps: [HiddenFrameRelease.WindowStep], to w: NSWindow, below window: NSWindow? = nil) {
        for step in steps {
            switch step {
            case .transparent: w.alphaValue = 0
            case .opaque: w.alphaValue = 1
            case .clickThrough(let on): w.ignoresMouseEvents = on
            case .attachBelow: window?.addChildWindow(w, ordered: .below)
            case .detach: w.parent?.removeChildWindow(w)
            case .orderOut: w.orderOut(nil)
            }
        }
    }

    /// Moves the page's view from its Chrome window into its card (EmbeddedPages). With its
    /// DevTools open the page goes back: Chrome's docked frontend lays it out in its window.
    private func embedPage(_ id: UUID, from w: NSWindow) {
        guard EmbeddedPages.isEnabled else { return }
        guard let views = EmbeddedPages.pageViews(of: w) else { return }
        if let page = views.last { PageDropRouter.install(on: page) }
        let target: NSView
        if browsers.devToolsViews[id]?.window != nil, let cv = w.contentView {
            EmbeddedPages.unmarkHost(w)
            target = cv
        } else if let card = shell.paneCards.first(where: { $0.tabID == id }) {
            EmbeddedPages.markHost(w)
            target = card.webArea
        } else {
            return
        }
        // Compositor first, the page's input view above it.
        if views.contains(where: { $0.superview !== target }) {
            for v in views { target.addSubview(v) }
        }
        let bounds = shell.paneCards.first { $0.webArea === target }?.pageBounds ?? target.bounds
        EmbeddedPages.place(views, in: bounds)
        if embedFocusTab == id { focusEmbeddedPage(id) }
    }

    /// `cra://debug?pageInsets=1`: where the focused page's input view sits against the compositor
    /// that draws the page, after its card lays out again, and the insets Chromium gave it. While
    /// the debugger bar shows, both say the bar's height at the top (#241).
    /// Each shown tab's card draws its page's bars (the Chromium engine's: PageInfoBar) and gives the page what is
    /// left below them.
    private func syncInfoBars() {
        for id in browsers.visibleTabIDs {
            guard let card = shell.card(for: id), let rt = browsers.runtime(for: id) else { continue }
            let before = card.infoBarStrip.height
            card.infoBarStrip.onAction = { [weak rt] bar, action in rt?.browser.infoBar(bar, action: action) }
            card.infoBarStrip.show(rt.infoBars)
            // A tab coming in gets the whole web area from BrowserManager: under bars it lays out again.
            if !rt.infoBars.isEmpty { card.needsLayout = true }
            guard card.infoBarStrip.height != before else { continue }
            card.needsLayout = true
            // The line EmbeddedPages writes when Chromium's own bar moves a Chrome-style page down (#241),
            // which the debugger-infobar scenario reads.
            CraLog.note("page view: Chromium insets top=\(Int(card.infoBarStrip.height)) left=0 bottom=0 right=0")
        }
    }

    func pageInsetsReadout() -> String {
        // The Chromium engine: the page's view in its card, under Cra's drawing of Chrome's bars.
        if let rt = browsers.visibleRuntime, rt.hostWindow == nil, let card = shell.card(for: rt.tabID) {
            pageInsetsReadouts += 1
            card.needsLayout = true
            card.layoutSubtreeIfNeeded()
            let c = card.webArea.bounds, p = rt.browser.containerView.frame
            let bars = Int(card.infoBarStrip.height)
            let inWindow = card.webArea.convert(c, to: nil)
            let origin = "\(Int(inWindow.minX)),\(Int((window?.frame.height ?? 0) - inWindow.maxY))"
            return "page view insets \(pageInsetsReadouts): top=\(Int(c.maxY - p.maxY)) left=\(Int(p.minX - c.minX)) bottom=\(Int(p.minY - c.minY)) right=\(Int(c.maxX - p.maxX)); Chromium's top=\(bars) left=0 bottom=0 right=0; page area at \(origin) \(Int(c.width))x\(Int(c.height))"
        }
        guard let host = browsers.visibleRuntime?.hostWindow, let views = EmbeddedPages.pageViews(of: host),
              let compositor = views.first, let page = views.last, let area = page.superview else { return "page view insets: no page" }
        pageInsetsReadouts += 1
        if let card = shell.paneCards.first(where: { $0.webArea === area }) {
            card.needsLayout = true
            card.layoutSubtreeIfNeeded()
        }
        let c = compositor.frame, p = page.frame
        let top = area.isFlipped ? p.minY - c.minY : c.maxY - p.maxY
        let bottom = area.isFlipped ? c.maxY - p.maxY : p.minY - c.minY
        let chromium = EmbeddedPages.chromiumInsets(of: page).map { "top=\(Int($0.top)) left=\(Int($0.left)) bottom=\(Int($0.bottom)) right=\(Int($0.right))" } ?? "none"
        // The compositor's area from the window's top left, where clickAt points go.
        let inWindow = area.convert(c, to: nil)
        let origin = "\(Int(inWindow.minX)),\(Int((window?.frame.height ?? 0) - inWindow.maxY))"
        return "page view insets \(pageInsetsReadouts): top=\(Int(top)) left=\(Int(p.minX - c.minX)) bottom=\(Int(bottom)) right=\(Int(c.maxX - p.maxX)); Chromium's \(chromium); page area at \(origin) \(Int(c.width))x\(Int(c.height))"
    }

    /// `cra://debug?embedDump=1`: where every page view is, for EmbeddedPages work.
    func embeddedPagesDump() -> String {
        func tree(_ v: NSView, _ depth: Int) -> String {
            var s = String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden) layer=\(v.layer.map { "\(type(of: $0)) \($0.bounds) hidden=\($0.isHidden) sub=\($0.sublayers?.count ?? 0)" } ?? "nil")\n"
            if depth < 4 { for sub in v.subviews { s += tree(sub, depth + 1) } }
            return s
        }
        var out = "embedded pages (enabled=\(EmbeddedPages.isEnabled)) key=\(window?.isKeyWindow ?? false) fr=\(String(describing: window?.firstResponder))\n"
        for c in shell.paneCards { out += "card \(c.tabID.uuidString.prefix(8)) \(c.frame)\n" + tree(c.webArea, 1) }
        for (id, rt) in browsers.runtimes {
            guard let w = rt.hostWindow else { continue }
            out += "host \(id.uuidString.prefix(8)) win \(w.windowNumber) alpha=\(w.alphaValue) visible=\(w.isVisible) host=\(EmbeddedPages.isHost(w)) frame \(w.frame)\n"
            if let cv = w.contentView { out += tree(cv, 1) }
        }
        return out
    }

    /// An embedded page stays this window's first responder after its pane loses focus (an empty
    /// split pane opened beside it). When the window became key again (the command bar closing)
    /// the page reported focus, which selects its pane, and the URL meant for the empty pane
    /// opened as a new tab. A page window never had that: it was a window of its own.
    private func releaseUnfocusedEmbeddedPage() {
        guard EmbeddedPages.isEnabled, let window, let responder = window.firstResponder as? NSView,
              NSStringFromClass(type(of: responder)) == "RenderWidgetHostViewCocoa" else { return }
        let focused = browsers.visibleTabID.flatMap { browsers.runtime(for: $0)?.pageViews } ?? []
        // The extension side panel's page keeps the keys it has.
        let panel = sidePanel.isShowing ? sidePanel.embeddedViews : []
        // The engine's DevTools docked in a card (EmbeddedDevTools) keep the keys too: clicked into, they have them.
        let devTools = shell.paneCards.compactMap { EmbeddedDevTools.holder(in: $0.webArea) }
        // A Peek drawn in this window keeps the keys its card has (PeekInWindow.swift).
        let peeked: [NSView] = peeks.filter { !$0.isParked }.compactMap { ($0.window as? LittleWindow)?.host }
        if !(focused + panel + devTools + peeked).contains(where: { responder.isDescendant(of: $0) }) { window.makeFirstResponder(nil) }
    }

    /// One of Cra's own text fields in this window has the keys (the field editor is an NSText; a
    /// page's view is not): a tab's rename in the sidebar, the address being edited in place.
    /// Not the find bar drawn in this window (FindBarPanel.draw): as from its panel, switching tabs gives the page the keys.
    var ownFieldHasKeys: Bool { window?.firstResponder is NSText && !findBarHasKeysHere }

    /// The find bar, drawn in this window, has its keys.
    private var findBarHasKeysHere: Bool { findPanel.map { $0.inWindowHost != nil && $0.holdsFirstResponder } ?? false }

    /// A Peek drawn in this window parks or goes: the keys its card has go to the tab's page, which kept them while the Peek
    /// was a window of its own (PeekInWindow.swift).
    func takeKeysBack(from host: NSView?) {
        guard let host, let window, let view = window.firstResponder as? NSView, view.isDescendant(of: host) else { return }
        takeKeysBack()
    }

    func takeKeysBack() {
        guard let window else { return }
        let page = browsers.visibleRuntime?.pageViews.last.flatMap { $0.window === window ? EmbeddedPages.renderView(in: $0) : nil }
        window.makeFirstResponder(page)
    }

    /// Whether a Peek drawn in this window currently holds focus.
    private var peekHasKeysHere: Bool {
        guard let window else { return false }
        return NSApp.keyWindow === window && peeks.contains(where: \.hasKeysInWindow)
            && PeekInWindowHost.around(window.firstResponder as? NSView) != nil
    }

    /// Whether an unparked Peek covers the visible tab in this window (#2350).
    var hasOpenInWindowPeek: Bool {
        peeks.contains { !$0.isParked && ($0.window as? LittleWindow)?.host != nil }
    }

    /// Focus context for `ExtensionSidePanelFocus` (#2350): treats any other non-host key window (Settings, Little Window,
    /// command bar, another browser) as blocking, while allowing `keyWindow == nil` for background scenario runs.
    var sidePanelFocusContext: ExtensionSidePanelFocus.Context {
        guard let window else { return .init(otherWindowIsKey: true) }
        let otherKey = NSApp.keyWindow.map { $0 !== window && !EmbeddedPages.isHost($0) } ?? false
        return .init(otherWindowIsKey: otherKey, ownFieldHasKeys: ownFieldHasKeys,
                     findBarHasKeys: findBarHasKeysHere, peekHasKeys: peekHasKeysHere)
    }

    /// Returns keyboard focus to the visible tab's page after a focused extension side panel closes (#2350).
    func returnFocusFromSidePanel() {
        guard let id = browsers.visibleTabID else { return }
        focusEmbeddedPage(id)
    }

    private func focusEmbeddedPage(_ id: UUID) {
        guard let window, let rt = browsers.runtime(for: id), let view = rt.pageViews.last, view.window === window else { return }
        embedFocusTab = nil
        // Nor from a Peek drawn in this window, an own text field (#424), or the find bar.
        if peekHasKeysHere || ownFieldHasKeys || findBarHasKeysHere { return }
        if let key = NSApp.keyWindow, key !== window, !EmbeddedPages.isHost(key), key.parent === window { return }
        window.makeKey()
        if let render = EmbeddedPages.renderView(in: view) { window.makeFirstResponder(render) }
        if let host = rt.hostWindow { ChromiumPageFocus.focus(host) } else { rt.browser.setFocused(true) }
    }

    /// Focuses an inactive browser window's or unfocused split pane's Chromium page before AppKit delivers a
    /// context-menu press (`PageContextMenuActivation`, #1979).
    func activatePageForContextMenu(_ event: NSEvent) {
        guard PageContextMenuFocus.isContextMenuEvent(event), let window else { return }
        // A Peek drawn in this window gets the press here, as one in a window of its own does (LittleWindow.sendEvent).
        if let peek = peeks.first(where: { $0.inWindowTakes(event) }) { peek.activatePageForContextMenu(event); return }
        // Never steal keys from a panel hanging from this window (the command bar, the find bar, a Peek).
        if let key = NSApp.keyWindow, key !== window, !EmbeddedPages.isHost(key), key.parent === window { return }
        let pages = browsers.visibleTabIDs.compactMap { id in
            browsers.runtime(for: id).map { (id: id, view: $0.browser.containerView) }
        }
        let broughtForward = !TestGesture.posted(event) && PageFirstClickPatch.bringsCraForward(event)
        guard let tabID = PageContextMenuFocus.targetPage(for: event, in: window,
                                                          broughtCraForward: broughtForward,
                                                          pages: pages),
              !(window.isKeyWindow && tabID == browsers.visibleTabID),
              let rt = browsers.runtime(for: tabID),
              rt.hostWindow == nil, rt.browser.isMember(of: CraBrowser.self),
              rt.browser.containerView.window === window else { return }
        window.makeKey()
        if let render = EmbeddedPages.renderView(in: rt.browser.containerView) { window.makeFirstResponder(render) }
        rt.browser.setFocused(true)
    }

    /// Diagnostic log shared with the bridge: `defaults write dk.kildahl.cra devToolsLog -bool YES`.
    private static let devToolsLogEnabled = UserDefaults.standard.bool(forKey: "devToolsLog")
    private func devToolsLog(_ message: @autoclosure () -> String) {
        guard Self.devToolsLogEnabled else { return }
        let path = NSTemporaryDirectory() + "cra-devtools.log"
        let line = String(format: "%.3f shell: %@\n", Date().timeIntervalSince1970, message())
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
        else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    /// Every visible page window follows its pane. Hidden tabs are left where they are and
    /// sized when they show (browserManagerPageWindowsChanged): each resize makes Chromium lay
    /// the page out synchronously, ~5 ms a window, which once ran for every loaded tab on
    /// every sidebar toggle and every step of a window resize.
    func positionPageWindows(_ frames: [UUID: NSRect]) {
        guard let window, !frames.isEmpty else { return }
        lastPaneFrames = frames
        let focusRect = (browsers.visibleTabID.flatMap { frames[$0] }) ?? frames.values.first!
        let focusPage = browsers.visibleTabID.map { pageRect(forBody: focusRect, tab: $0) } ?? focusRect
        let devTools = browsers.visibleDevToolsWindows
        let live = pageWindowsFollowLive || shell.devToolsFrontendDocked || !devTools.isEmpty
        for id in browsers.visibleTabIDs {
            guard let w = browsers.runtime(for: id)?.hostWindow else {
                updatePageTopGrabber(id, from: nil)
                continue
            }
            let body = frames[id] ?? focusRect
            let page = pageRect(forBody: body, tab: id)
            let target = window.convertToScreen(page)
            // Chrome's docked frontend spans its pane's body, under the page.
            if devTools[id] != nil, browsers.devToolsDockedState[id] ?? true { positionDevToolsWindow(body, tab: id) }
            if w.frame != target { w.setFrame(target, display: live) }
            updatePageCorners(w, page: page, body: body)
            // A switch can show the page before its card exists; the card is laid out by now.
            embedPage(id, from: w)
            updatePageTopGrabber(id, from: w)
            if shell.devToolsFrontendDocked, w.isVisible {
                devToolsLog("page win \(w.windowNumber) '\(w.title)' tab \(id.uuidString.prefix(8)) visible=\(browsers.visibleTabIDs.contains(id)) body \(body) page \(page) style \(w.styleMask.rawValue) parent \(w.parent?.windowNumber ?? -1)")
            }
        }
        let pr: NSRect? = shell.devToolsFrontendDocked ? focusPage : nil
        if shell.frontendPageRect != pr { shell.frontendPageRect = pr }
        let focusOnScreen = window.convertToScreen(focusPage)
        let statusOnScreen = window.convertToScreen(linkPreviewPage(frames: frames, focusPage: focusPage))
        if let panel = overlayPanel, panel.frame != overlayPanelFrame(page: statusOnScreen) { panel.setFrame(overlayPanelFrame(page: statusOnScreen), display: true) }
        syncRingPanel()
        if let find = findPanel, find.frame != findPanelFrame(page: focusOnScreen) { find.setFrame(findPanelFrame(page: focusOnScreen), display: true) }
    }

    /// Pages follow their cards without Chromium laying them out on every frame (an animated
    /// window frame resized the page at each step, a synchronous layout each time, and the
    /// page trailed its card). Each page takes its final frame at once; one that grows is
    /// revealed from its old edges by a mask animated in step with the card. One that shrinks
    /// needs nothing: its card, painted in the page's colour, slides under the gap.
    func animatePageWindows(to frames: [UUID: NSRect], duration: TimeInterval, timing: CAMediaTimingFunction) {
        guard let window, !frames.isEmpty else { return }
        lastPaneFrames = frames
        let focusRect = (browsers.visibleTabID.flatMap { frames[$0] }) ?? frames.values.first!
        let focusPage = browsers.visibleTabID.map { pageRect(forBody: focusRect, tab: $0) } ?? focusRect
        for id in browsers.visibleTabIDs {
            guard let w = browsers.runtime(for: id)?.hostWindow, let body = frames[id] else { continue }
            let page = pageRect(forBody: body, tab: id)
            let target = window.convertToScreen(page)
            let from = w.frame
            CATransaction.begin()
            if from != target {
                w.setFrame(target, display: true)
                fillContentView(w)
            }
            updatePageCorners(w, page: page, body: body)
            if w.isVisible, !EmbeddedPages.isHost(w), let cv = w.contentView {
                revealPage(cv, from: from, to: target, duration: duration, timing: timing)
            }
            CATransaction.commit()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = timing
            for (id, dev) in browsers.visibleDevToolsWindows where dev.parent === window {
                guard browsers.runtime(for: id)?.hostWindow != nil, let body = frames[id] else { continue }
                dev.animator().setFrame(window.convertToScreen(body), display: true)
            }
            overlayPanel?.animator().setFrame(overlayPanelFrame(page: window.convertToScreen(linkPreviewPage(frames: frames, focusPage: focusPage))),
                                              display: true)
            findPanel?.slide(to: findPanelFrame(page: window.convertToScreen(focusPage)))
        }
    }

    /// Masks a page that just grew from `from` to `to` (screen rects) down to the part it
    /// covered before, then opens the mask to the full page over the card's animation.
    private func revealPage(_ view: NSView, from: NSRect, to: NSRect, duration: TimeInterval, timing: CAMediaTimingFunction) {
        // A page cut corner by corner (#1819) keeps its mask; it shows at its full size at once.
        guard duration > 0, let layer = view.layer, !LayerCorners.hasMask(layer) else { return }
        let shown = from.intersection(to)
        guard !shown.isEmpty, shown.width < to.width - 0.5 || shown.height < to.height - 0.5 else { return }
        let start = NSRect(x: shown.minX - to.minX, y: view.isFlipped ? to.maxY - shown.maxY : shown.minY - to.minY,
                           width: shown.width, height: shown.height)
        let end = view.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        // The moving edge is the card's edge, rounded like it.
        mask.cornerRadius = layer.cornerRadius
        mask.cornerCurve = .continuous
        mask.maskedCorners = layer.maskedCorners
        mask.frame = end
        layer.mask = mask
        CATransaction.setCompletionBlock { [weak layer, weak mask] in
            if let layer, let mask, layer.mask === mask { layer.mask = nil }
        }
        let bounds = CABasicAnimation(keyPath: "bounds")
        bounds.fromValue = NSValue(rect: NSRect(origin: .zero, size: start.size))
        bounds.toValue = NSValue(rect: NSRect(origin: .zero, size: end.size))
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: NSPoint(x: start.midX, y: start.midY))
        position.toValue = NSValue(point: NSPoint(x: end.midX, y: end.midY))
        let group = CAAnimationGroup()
        group.animations = [bounds, position]
        group.duration = duration
        group.timingFunction = timing
        mask.add(group, forKey: "reveal")
        CATransaction.commit()
    }

    /// Where a page goes inside its pane body: the whole body, or, with Chrome's docked
    /// frontend, the placeholder the frontend reported. The placeholder keeps its offsets
    /// from the body's edges while the body is still resizing, so the page follows at
    /// once instead of waiting for the frontend's next layout.
    private func pageRect(forBody body: NSRect, tab: UUID) -> NSRect {
        guard browsers.devToolsViews[tab] != nil,
              browsers.runtime(for: tab)?.hostWindow != nil || EmbeddedDevTools.applies(to: browsers.runtime(for: tab)?.browser),
              browsers.devToolsDockedState[tab] ?? true,
              let p = browsers.devToolsPlaceholders[tab] else { return body }
        let room = p.pageRect(in: body)
        // Beside Arc's handle on the engine (#1762), as EmbeddedDevTools lays the page out.
        guard EmbeddedDevTools.applies(to: browsers.runtime(for: tab)?.browser) else { return room }
        return DevToolsHandle.split(room: room, frontend: body)?.page ?? room
    }

    /// For `cra://debug?windowState`: the visible page window's clip round, the window's own corner round, and
    /// whether the page's corner stays inside the window's (#366: at a narrow margin a 6 pt page corner stood out
    /// past the window's). `inside` takes the card's inset from the window's top-right corner, where the sidebar
    /// never is on the left. An embedded page (EmbeddedPages) is clipped by its pane card, so that card's round counts.
    var pageCornerReadout: String {
        guard let window, let id = browsers.visibleTabID,
              let layer = browsers.runtime(for: id)?.hostWindow?.contentView?.layer
                ?? shell.paneCards.first(where: { $0.tabID == id })?.layer
        else { return "pageRound=- windowRound=- inside=-" }
        let windowRound = window.styleMask.contains(.fullScreen) ? 0 : LittleWindow.cornerRadius(of: window)
        let card = shell.contentContainer.frame
        let inset = min(shell.bounds.maxX - card.maxX, shell.bounds.maxY - card.maxY)
        let inside = layer.cornerRadius + inset >= windowRound - 0.5
        let base = String(format: "pageRound=%.0f windowRound=%.0f inside=%d", layer.cornerRadius, windowRound, inside ? 1 : 0)
        // macOS 27 by a rounded screen corner (#1819): the corners one by one, top-left, top-right, bottom-left, bottom-right.
        guard let c = shell.windowCorners, !c.isUniform else { return base }
        let page = shell.cardRadii(for: card, uniform: layer.cornerRadius) ?? WindowCorners(uniform: Double(layer.cornerRadius))
        func four(_ r: WindowCorners) -> String { String(format: "%.0f,%.0f,%.0f,%.0f", r.topLeft, r.topRight, r.bottomLeft, r.bottomRight) }
        return base + " pageCorners=\(four(page)) windowCorners=\(four(c))"
    }

    /// Only the page corners that are card corners get rounded (a page docked beside
    /// DevTools meets it with a straight edge, like Arc).
    private func updatePageCorners(_ w: NSWindow, page: NSRect, body: NSRect) {
        guard let cv = w.contentView, let layer = cv.layer else { return }
        fillContentView(w)
        // Chromium can restore its own style mask (fullscreen, display changes), which brings
        // back macOS's rounded window corners on all four sides: square the window again.
        if w.styleMask.contains(.titled) || w.styleMask.contains(.resizable) {
            w.styleMask.remove([.titled, .resizable])
            ChromiumWindowCorners.setSquare(true, for: w)
        }
        // Chromium's content view is flipped, so its layer's MinY edge is the top.
        let bottomLeft: CACornerMask = cv.isFlipped ? .layerMinXMaxYCorner : .layerMinXMinYCorner
        let bottomRight: CACornerMask = cv.isFlipped ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner
        let topLeft: CACornerMask = cv.isFlipped ? .layerMinXMinYCorner : .layerMinXMaxYCorner
        let topRight: CACornerMask = cv.isFlipped ? .layerMaxXMinYCorner : .layerMaxXMaxYCorner
        // The whole mask, not only the corner set: a rebuilt layer would otherwise keep
        // whatever radius and clipping it came with.
        if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
        if !layer.masksToBounds { layer.masksToBounds = true }
        // Edge to edge the card is square, but a page window is not clipped by the main
        // window: where it meets the window's corners it takes their radius. With Rounded
        // corners (#582) every card corner is round, at the window's radius (ShellView.cardRadius).
        if shell.fillsWindow, !shell.roundsFilledCards {
            roundAtWindowCorners(layer, rect: page, flipped: cv.isFlipped)
            return
        }
        // The card's round as ShellView has it: Arc's 6 pt in its margin, more at a narrow one (#366), 0 in full screen.
        let radius = shell.paneCornerRadius
        if layer.cornerRadius != radius { layer.cornerRadius = radius }
        var corners: CACornerMask = []
        // A fullscreen card is square.
        if !shell.contentFullscreen, abs(page.minY - body.minY) < 0.5 {
            if abs(page.minX - body.minX) < 0.5 { corners.insert(bottomLeft) }
            if abs(page.maxX - body.maxX) < 0.5 { corners.insert(bottomRight) }
        }
        // Without the toolbar the page's top edge is the card's top edge too.
        if !shell.contentFullscreen, !shell.barsTakeRoom, abs(page.maxY - body.maxY) < 0.5 {
            if abs(page.minX - body.minX) < 0.5 { corners.insert(topLeft) }
            if abs(page.maxX - body.maxX) < 0.5 { corners.insert(topRight) }
        }
        if layer.maskedCorners != corners { layer.maskedCorners = corners }
        // On macOS 27 a card corner by a rounded screen corner rounds more, concentric with the window's (#1819).
        if let radii = shell.cardRadii(for: body, uniform: radius) {
            LayerCorners.apply(layer, radii: radii, corners: corners, flipped: cv.isFlipped)
        } else if LayerCorners.hasMask(layer) {
            layer.mask = nil
        }
    }

    /// Edge to edge: a child window (page or DevTools) is not clipped by the main window, so
    /// the corners of `rect` (window coordinates) that sit on the window's corners take its radius.
    private func roundAtWindowCorners(_ layer: CALayer, rect: NSRect, flipped: Bool) {
        guard let window else { return }
        let radius = window.styleMask.contains(.fullScreen) || shell.contentFullscreen ? 0 : LittleWindow.cornerRadius(of: window)
        let w = shell.bounds
        var corners: CACornerMask = []
        if abs(rect.minY - w.minY) < 0.5 {
            if abs(rect.minX - w.minX) < 0.5 { corners.insert(flipped ? .layerMinXMaxYCorner : .layerMinXMinYCorner) }
            if abs(rect.maxX - w.maxX) < 0.5 { corners.insert(flipped ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner) }
        }
        if abs(rect.maxY - w.maxY) < 0.5 {
            if abs(rect.minX - w.minX) < 0.5 { corners.insert(flipped ? .layerMinXMinYCorner : .layerMinXMaxYCorner) }
            if abs(rect.maxX - w.maxX) < 0.5 { corners.insert(flipped ? .layerMaxXMinYCorner : .layerMaxXMaxYCorner) }
        }
        if layer.cornerRadius != radius { layer.cornerRadius = radius }
        if layer.maskedCorners != corners { layer.maskedCorners = corners }
        // On macOS 27 each corner is the window's own there, rounder by a rounded screen corner (#1819).
        if radius > 0, let windowCorners = shell.windowCorners, !windowCorners.isUniform {
            LayerCorners.apply(layer, radii: windowCorners.meeting(rect, in: w, within: 0), corners: corners, flipped: flipped)
        } else if LayerCorners.hasMask(layer) {
            layer.mask = nil
        }
    }

    /// Chromium lays its frameless window's content view out below a 22 pt title bar
    /// that Cra hides, leaving a blank band over the page; make it fill the window.
    private func fillContentView(_ w: NSWindow) {
        guard let cv = w.contentView else { return }
        let full = NSRect(origin: .zero, size: w.frame.size)
        if cv.frame != full { cv.frame = full }
    }

    /// Shows the visible tabs' DevTools windows (each split pane keeps its own) and hides
    /// the other tabs'. Chrome-style pages get Chrome's dockable frontend: its window spans the
    /// pane's body under the page, which is laid over the placeholder it reports. The engine's
    /// pages dock it in their card (EmbeddedDevTools); other embedded pages keep the shell's own
    /// split with the DevTools window on the right, for the focused tab only.
    /// Arc's "Share this tab instead": the call shares the tab and the tab shows, as when Arc's button is clicked.
    /// The page may live in another window (it was last shown there).
    func shareTabInstead(_ id: UUID) {
        let page = app.mainWindows.lazy.compactMap { $0.browsers.runtime(for: id)?.browser }.first
        guard page?.shareInstead() == true else { return }
        store.selectTab(id, window: windowID)
    }

    /// `cra://debug?tabSharing=<label>`: the tabs shared and switchable, the rows ringed in yellow, the rows showing
    /// "Share this tab instead", the cards ringed in yellow and the selected tab, each by URL. `hover` first hovers the
    /// row of the tab whose URL contains it, as the pointer would; `press` then clicks that row's button, and the
    /// readout waits for Chrome to switch.
    /// The shown tab row whose page's address holds `part`, for debug hooks.
    func debugTabRow(_ part: String) -> TabRowView? {
        let rows = Self.views(TabRowView.self, in: shell.sidebarHost).filter { !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty }
        return rows.first { r in r.model.map { m in browsers.runtime(for: m.id)?.browser.currentURL.contains(part) ?? false } ?? false }
    }

    /// Material and selection state for the sidebar glass regression scenarios.
    func readSidebarControlMaterials(_ label: String, row: String?, countTiles: Bool, onscreen: Bool) {
        func material(_ host: NSView?) -> String {
            guard let host else { return "hidden" }
            #if compiler(>=6.2)
            if #available(macOS 26, *), let glass = host.subviews.first(where: { $0 is NSGlassEffectView }) {
                return "glass@\(Int((glass.alphaValue * 100).rounded()))"
            }
            #endif
            return "flat"
        }
        let sidebarWindow = shell.sidebarHost.window
        if countTiles {
            let roots: [NSView]
            if onscreen {
                roots = Self.views(SpacePagerView.self, in: shell.sidebarHost).flatMap(\.debugOnscreenColumns)
            } else {
                roots = [shell.sidebarHost]
            }
            let tiles = roots.flatMap { Self.views(FavoriteTileView.self, in: $0) }
            let count = tiles.filter { material($0).hasPrefix("glass@") }.count
            let rims = tiles.filter { $0.rimReadout != nil }.count
            CraLog.note("sidebar control materials \(label): glass tiles=\(count)/\(tiles.count) supported=\(SidebarControlGlass.isSupported) rims=\(rims)")
        } else if let part = row {
            let row = debugTabRow(part)
            CraLog.note("sidebar control materials \(label): tab=\(material(row)) \(row?.debugDrawnLook ?? "missing") supported=\(SidebarControlGlass.isSupported)"
                        + " developer=\(row?.debugDeveloperRing ?? "missing")")
        } else {
            let favorite = ViewSnapshot.find("FavoriteTileView", in: sidebarWindow)
            let address = ViewSnapshot.find("SidebarURLPill", in: sidebarWindow)
            let split = ViewSnapshot.find("SplitRowView", in: sidebarWindow)
            let newTab = ViewSnapshot.find("NewTabRowView", in: sidebarWindow)
            CraLog.note("sidebar control materials \(label): favorite=\(material(favorite)) address=\(material(address)) supported=\(SidebarControlGlass.isSupported) split=\(material(split)) newTab=\(material(newTab))")
        }
    }

    /// cra://debug?rowControls=<label>&row=<url part>[&hover=1]: that tab row's trailing controls, left to right (#944).
    func rowControlsReadout(_ label: String, row part: String, hover: Bool, done: @escaping (String) -> Void) {
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        guard let row = rows.first(where: { r in r.model.map { m in browsers.runtime(for: m.id)?.browser.currentURL.contains(part) ?? false } ?? false }) else {
            return done("row controls \(label): no row at \(part)")
        }
        if hover { row.list?.debugHover(row) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.window?.contentView?.layoutSubtreeIfNeeded()
            done("row controls \(label): \(row.debugTrailing)")
        }
    }

    /// `cra://debug?rowTitle=<label>&row=<text in its tab's address>`: "row title <label>: 'title' away=1", what that tab's
    /// row shows and whether it wears the slash of a pinned tab away from its page (#1560); "no row at <text>".
    func rowTitleReadout(_ label: String, row part: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        guard let m = rows.compactMap(\.model).first(where: { store.item($0.id)?.tab?.url.contains(part) == true }) else {
            return "row title \(label): no row at \(part)"
        }
        return "row title \(label): '\(m.title)' away=\(m.navigatedAway ? 1 : 0)"
    }

    /// `cra://debug?responsiveTitleRow=<label>&row=<text in its tab's address>|hovered`: "responsive title row <label>:
    /// hovered=0|1 controls=<n> width=<pt> shown='…'", one tab row's responsive title (TabRowView), or "no row at
    /// <text>". `row=hovered` is the row the pointer is on, whichever it is. The width is the resting one the model was
    /// asked for, which follows the row's bounds under the pointer as well.
    func responsiveTitleRowReadout(_ label: String, row part: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        let found = part == "hovered"
            ? rows.first { $0.isHovered }
            : rows.first { $0.model.map { store.item($0.id)?.tab?.url.contains(part) == true } ?? false }
        guard let row = found else { return "responsive title row \(label): no row at \(part)" }
        return "responsive title row \(label): \(row.responsiveTitleReadout)"
    }

    /// `cra://debug?fadedRows=<label>`: each shown tab row by its tab's address, with 1 where its icon and title are drawn
    /// faded ("Fade pinned tabs that aren’t loaded", "Fade Today tabs that aren’t loaded", UnloadedTabFade), sorted.
    func fadedRowsReadout(_ label: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        let shown = rows.compactMap { row -> String? in
            guard let id = row.model?.id, let url = store.item(id)?.tab?.url else { return nil }
            return "\(url) \(row.drawsFaded ? 1 : 0)"
        }.sorted().joined(separator: " | ")
        return "faded rows \(label): \(shown)"
    }

    /// `cra://debug?fadedFolders=<label>`: each shown folder by its name, with 1 where its glyph and name are drawn faded
    /// (every tab in it unloaded, UnloadedTabFade, #2233), sorted.
    func fadedFoldersReadout(_ label: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(FolderRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        let shown = rows.compactMap { row -> String? in
            guard let m = row.model else { return nil }
            return "\(m.title) \(row.drawsFaded ? 1 : 0)"
        }.sorted().joined(separator: " | ")
        return "faded folders \(label): \(shown)"
    }

    /// `cra://debug?fadedSplits=<label>`: each shown split's panes by title, or a renamed split's name, with 1 where it is
    /// drawn faded (UnloadedTabFade, #2549), sorted.
    func fadedSplitsReadout(_ label: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(SplitRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        return "faded splits \(label): \(rows.map(\.fadedReadout).sorted().joined(separator: " | "))"
    }

    /// `cra://debug?fadedFavorites=<label>`: each shown favorite by its page's address, with 1 where its icon is drawn faded
    /// ("Fade tabs that aren’t loaded" ▸ Favorites, UnloadedTabFade, #1715), sorted.
    func fadedFavoritesReadout(_ label: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let tiles = (window?.contentView.map { Self.views(FavoriteTileView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        let shown = tiles.compactMap { tile -> String? in
            guard let url = store.item(tile.itemID)?.tab?.url else { return nil }
            return "\(url) \(tile.drawsFaded ? 1 : 0)"
        }.sorted().joined(separator: " | ")
        return "faded favorites \(label): \(shown)"
    }

    /// `cra://debug?rowCloses=<label>`: each shown tab row by its tab's address, with the button the pointer brings up at
    /// its end (TabRowView.closeReadout), sorted by address.
    func rowClosesReadout(_ label: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        let shown = rows.compactMap { row -> String? in
            guard let id = row.model?.id, let url = store.item(id)?.tab?.url else { return nil }
            return "\(url) \(row.closeReadout)"
        }.sorted().joined(separator: " | ")
        return "row closes \(label): \(shown)"
    }

    /// Scenarios (cra://debug?rowAgentMark=<label>&row=<text in its address>): what marks that tab's row besides the agent's
    /// face (Settings ▸ AI ▸ Agents ▸ Mark in the sidebar): "ring around=1", "tint" or "none".
    func rowAgentMarkReadout(_ label: String, row part: String) -> String {
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        guard let row = rows.first(where: { r in r.model.map { m in
            (browsers.runtime(for: m.id)?.browser.currentURL ?? store.item(m.id)?.tab?.url ?? "").contains(part) } ?? false }) else {
            return "row agent mark \(label): no row at \(part)"
        }
        return "row agent mark \(label): \(row.agentMarkReadout)"
    }

    /// `cra://debug?rowContainer=<label>&row=<address part>` (#1535): "row container <label>: <container or none>
    /// bar=<colour, none, or split for a pane of a split> folder=<the Chromium folder its page loads in>". With `move=<container name or none>` the tab
    /// goes there first, as Move to Container ▸ does.
    func rowContainerReadout(_ label: String, row part: String, move: String?) -> String {
        func matches(_ id: UUID) -> Bool { (browsers.runtime(for: id)?.browser.currentURL ?? store.item(id)?.tab?.url ?? "").contains(part) }
        if let move, let id = store.allTabs().map(\.id).first(where: matches) {
            let offered = store.containersForMenu(item: id)
            store.moveTabs([id], to: offered.first { $0.name == move }, offered: offered)
            refresh()
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        // A pane of a split sits in its split's row, which draws no bar: "bar=split" (#1752).
        let row = rows.first(where: { r in r.model.map { matches($0.id) } ?? false })
        let pane = row == nil ? (window?.contentView.map { Self.views(SplitRowView.self, in: $0) } ?? [])
            .filter { !$0.isHiddenOrHasHiddenAncestor }.lazy.compactMap { $0.model?.cells.map(\.id).first(where: matches) }.first : nil
        guard let id = row?.model?.id ?? pane else {
            return "row container \(label): no row at \(part)"
        }
        let folder = browsers.runtime(for: id).map { $0.browser.profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default" } ?? "unloaded"
        let folderName = folder.hasPrefix("Container ") ? store.tabContainers.first { $0.directoryName == folder }.map { "container " + $0.name } ?? folder : folder
        let bar = row.map { $0.shownContainerColor ?? "none" } ?? "split"
        return "row container \(label): \(store.container(ofItem: id)?.name ?? "none") bar=\(bar) folder=\(folderName)"
    }

    func tabSharingReadout(_ label: String, hover: String?, press: Bool, done: @escaping (String) -> Void) {
        func url(_ id: UUID) -> String {
            app.mainWindows.lazy.compactMap { $0.browsers.runtime(for: id)?.browser.currentURL }.first ?? id.uuidString
        }
        func list(_ ids: some Sequence<UUID>) -> String { ids.map(url).sorted().joined(separator: ",") }
        func rows() -> [TabRowView] {
            (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        }
        var pressed = false
        if let part = hover {
            guard let row = rows().first(where: { $0.model.map { url($0.id).contains(part) } ?? false }) else {
                done("tab sharing \(label): no row at \(part)"); return
            }
            row.list?.debugHover(row)
            if press { pressed = row.pressShareInsteadButton() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (pressed ? 1 : 0.2)) { [weak self] in
            guard let self else { return }
            self.syncTabSharing()
            self.window?.contentView?.layoutSubtreeIfNeeded()
            let shown = rows()
            let ringedRows = shown.filter(\.showsSharedRing).compactMap { $0.model?.id }
            let buttons = shown.filter(\.showsShareInsteadButton).compactMap { $0.model?.id }
            let ringedCards = self.shell.paneCards.filter(\.showsSharedRing).map(\.tabID)
            let selected = self.store.selectedTabID(window: self.windowID).map(url) ?? "-"
            done("tab sharing \(label): shared=\(list(self.sidebarUI.sharedTabIDs)) instead=\(list(self.sidebarUI.shareInsteadTabIDs))"
                 + " rows=\(list(ringedRows)) buttons=\(list(buttons)) cards=\(list(ringedCards))"
                 + (press ? " pressed=\(pressed ? 1 : 0)" : "") + " selected=\(selected)")
        }
    }

    private static func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// `cra://debug?recordingDot`: each shown tab row's recording dot and favicon, by the tab's URL, sorted.
    func recordingDotReadout() -> String {
        let rows = (window?.contentView.map { Self.views(TabRowView.self, in: $0) } ?? []).filter { !$0.isHiddenOrHasHiddenAncestor }
        return rows.compactMap { row -> String? in
            guard let id = row.model?.id else { return nil }
            let url = browsers.runtime(for: id)?.browser.currentURL ?? id.uuidString
            return "\(url) \(row.recordingDotReadout)"
        }.sorted().joined(separator: " | ")
    }

    /// Sharing spans windows: a call in one window can switch to a tab another window's sidebar lists.
    func browserManagerSoundStarted() { lookAtWindowsUsedThrough() }

    func browserManagerTabSharingChanged() {
        for w in app.mainWindows { w.syncTabSharing() }
    }

    /// The tabs calls share and the ones they can switch to, for the sidebar rows and the page cards
    /// (TabSharing). Each set is assigned only when it changed (syncSidebarUI).
    func syncTabSharing() {
        let pages = app.mainWindows.flatMap { $0.browsers.runtimes }
        let shared = Set(pages.filter { $0.value.browser.isBeingShared }.map { $0.key })
        let instead = Set(pages.filter { $0.value.browser.canShareInstead }.map { $0.key })
        if shared != sidebarUI.sharedTabIDs { sidebarUI.sharedTabIDs = shared }
        if instead != sidebarUI.shareInsteadTabIDs { sidebarUI.shareInsteadTabIDs = instead }
        if shared != shell.sharedTabIDs { shell.sharedTabIDs = shared }
    }

    func browserManagerDevToolsChanged() {
        BoostEditorController.shared.devToolsChanged()
        guard let window else { return }
        let visible = browsers.visibleDevToolsWindow
        let shown = browsers.visibleDevToolsWindows
        for (_, view) in browsers.devToolsViews {
            if let w = view.window, !shown.values.contains(where: { $0 === w }) {
                w.orderOut(nil)
                EmbeddedDevTools.park(w)
            }
        }
        // The engine's frontend docks over its pane's body too, in the card (EmbeddedDevTools).
        let selfDock = visible != nil && (browsers.visibleRuntime?.hostWindow != nil || EmbeddedDevTools.applies(to: browsers.visibleRuntime?.browser))
        let docked = browsers.visibleTabID.flatMap { browsers.devToolsDockedState[$0] } ?? true
        devToolsLog("devToolsChanged visible=\(visible?.windowNumber ?? -1) selfDock=\(selfDock) docked=\(docked) visibleTabs=\(browsers.visibleTabIDs.map { $0.uuidString.prefix(8) }) overlay=\(overlayPanel?.windowNumber ?? -1)")
        // This runs on every tab switch; the shell is laid out again only when the dock changed.
        let devToolsVisible = visible != nil && (docked || !selfDock)
        if visible != nil || shell.devToolsFrontendDocked != selfDock || shell.devToolsVisible != devToolsVisible {
            shell.devToolsFrontendDocked = selfDock
            shell.devToolsVisible = devToolsVisible
            shell.needsLayout = true
            shell.layoutSubtreeIfNeeded()
        }
        if visible == nil, shell.frontendPageRect != nil { shell.frontendPageRect = nil }
        syncEmbeddedDevTools()
        var attached = false
        for id in browsers.visibleTabIDs {
            guard let w = shown[id] else { continue }
            if EmbeddedDevTools.applies(to: browsers.runtime(for: id)?.browser) {
                if browsers.devToolsDockedState[id] == false { undockEmbeddedDevTools(w, tab: id) }
                continue
            }
            let chrome = browsers.runtime(for: id)?.hostWindow != nil
            if chrome, browsers.devToolsDockedState[id] == false {
                detachDevToolsWindow(w, tab: id)
                continue
            }
            attachDevToolsWindow(w, selfDock: chrome, tab: id)
            // Chrome's frontend spans its pane's body (positionPageWindows keeps it there);
            // an embedded page's sits in the shell's dock.
            if !chrome { positionDevToolsWindow((shell.devToolsHost.superview ?? shell.contentContainer).convert(shell.devToolsHost.frame, to: nil), tab: id) }
            w.orderFront(nil)
            attached = true
        }
        if attached { raisePageWindows() }
        positionPageWindows(lastPaneFrames)
    }

    /// The tab's DevTools take the keys while it shows (EmbeddedDevTools.giveKeys).
    func browserManagerDevToolsTakeKeys(_ tabID: UUID) {
        guard let window, browsers.visibleTabIDs.contains(tabID), let dev = browsers.devToolsViews[tabID]?.window else { return }
        EmbeddedDevTools.giveKeys(to: dev, in: window)
    }

    /// The engine's docked frontends in their panes' cards, under the pages, which go where each left room; a card
    /// whose tab has none docked (closed, undocked, another tab now) lets go of the one it had.
    private func syncEmbeddedDevTools() {
        for card in shell.paneCards {
            let id = card.tabID
            let rt = browsers.runtime(for: id)
            let docked = browsers.visibleTabIDs.contains(id) && EmbeddedDevTools.applies(to: rt?.browser)
                && browsers.devToolsDockedState[id] ?? true
            let w = docked ? browsers.devToolsViews[id]?.window : nil
            if let held = EmbeddedDevTools.holder(in: card.webArea), held.home == nil || held.home !== w {
                held.removeFromSuperview()
            }
            if let w {
                EmbeddedDevTools.embed(w, in: card.webArea, browser: rt?.browser)
                card.devToolsPlaceholder = browsers.devToolsPlaceholders[id]
            } else {
                card.devToolsPlaceholder = nil
            }
            card.needsLayout = true
        }
    }

    /// "Undock into separate window" on the engine: the frontend leaves the card for its own window.
    private func undockEmbeddedDevTools(_ w: NSWindow, tab: UUID) {
        guard let window else { return }
        EmbeddedDevTools.restore(w)
        if !w.styleMask.contains(.titled) {
            DevToolsWindowChrome.undock(w, over: window, pageURL: browsers.runtime(for: tab)?.browser.currentURL)
            w.makeKeyAndOrderFront(nil)
        } else if !w.isVisible {
            w.orderFront(nil)
        }
    }

    /// The docked frontend moved its placeholder (also streamed while its splitter is dragged).
    func browserManagerDevToolsPageBoundsChanged() {
        syncEmbeddedDevTools()
        positionPageWindows(lastPaneFrames)
        if Self.devToolsLogEnabled, devToolsTreeDumps < 2 {
            devToolsTreeDumps += 1
            if let dev = browsers.visibleDevToolsWindow { devToolsLog("devtools win \(dev.windowNumber) style \(dev.styleMask.rawValue) close=\(buttonState(dev)) opaque=\(dev.isOpaque)\n" + viewTree(dev.contentView)) }
            if let page = browsers.visibleRuntime?.hostWindow { devToolsLog("page win \(page.windowNumber) style \(page.styleMask.rawValue) close=\(buttonState(page)) opaque=\(page.isOpaque) key=\(page.isKeyWindow)\n" + viewTree(page.contentView)) }
            if let panel = overlayPanel { devToolsLog("overlay \(panel.windowNumber) style \(panel.styleMask.rawValue) frame \(panel.frame)\n" + viewTree(panel.contentView, max: 1)) }
        }
    }
    private func buttonState(_ w: NSWindow) -> String {
        guard let b = w.standardWindowButton(.closeButton) else { return "none" }
        return "hidden=\(b.isHidden) alpha=\(b.alphaValue) frame=\(b.frame) superHidden=\(b.superview?.isHidden ?? false)"
    }
    private func viewTree(_ v: NSView?, depth: Int = 0, max: Int = 3) -> String {
        guard let v else { return "(nil)\n" }
        var s = String(repeating: "  ", count: depth) + "\(type(of: v)) \(v.frame) hidden=\(v.isHidden)\n"
        if depth < max { for sub in v.subviews { s += viewTree(sub, depth: depth + 1, max: max) } }
        return s
    }

    private func attachDevToolsWindow(_ w: NSWindow, selfDock: Bool, tab: UUID) {
        guard let window else { return }
        if w.parent !== window {
            // Strip the window's chrome so only the DevTools content shows.
            DevToolsWindowChrome.dock(w)
            window.addChildWindow(w, ordered: .above)
            fillContentView(w)
            if selfDock { setDevToolsTitleBarInset(nil, tab: tab) }
        }
        updateDevToolsCorners(w, tab: tab)
    }

    private func updateDevToolsCorners(_ w: NSWindow, tab: UUID) {
        guard let cv = w.contentView else { return }
        cv.wantsLayer = true
        guard let layer = cv.layer else { return }
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        if shell.fillsWindow, !shell.roundsFilledCards, let window {
            roundAtWindowCorners(layer, rect: window.convertFromScreen(w.frame), flipped: cv.isFlipped)
            return
        }
        layer.cornerRadius = shell.paneCornerRadius
        // Frontend-docked: the window spans the card body, so both bottom corners are
        // card corners, and the top ones too without the toolbar (else they showed past the
        // page's rounded top corners). Shell-docked (an embedded page): it sits right of the page.
        let selfDock = browsers.runtime(for: tab)?.hostWindow != nil
        let bottom: CACornerMask = cv.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        let all: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer.maskedCorners = selfDock ? (shell.barsTakeRoom ? bottom : all) : [.layerMaxXMaxYCorner, .layerMaxXMinYCorner]
    }

    /// "Undock into separate window": the frontend's window becomes a floating window of its own.
    private func detachDevToolsWindow(_ w: NSWindow, tab: UUID) {
        guard let window else { return }
        guard w.parent === window else {
            // Already floating: show it again after a tab switch without taking the keys.
            if !w.isVisible { w.orderFront(nil) }
            return
        }
        window.removeChildWindow(w)
        DevToolsWindowChrome.undock(w, over: window, pageURL: browsers.runtime(for: tab)?.browser.currentURL)
        setDevToolsTitleBarInset(w, tab: tab)
        w.makeKeyAndOrderFront(nil)
    }

    /// The undocked window's title bar covers the top of the frontend: its layout moves down by
    /// the bar's height (0 when docked, `w` nil).
    private func setDevToolsTitleBarInset(_ w: NSWindow?, tab: UUID) {
        browsers.runtime(for: tab)?.browser.executeJavaScript(DevToolsWindowChrome.titleBarInsetScript(for: w), inDevTools: true)
    }

    /// Page windows go above the DevTools windows (each spans its pane's body when the
    /// frontend docks), and the overlay panel above everything.
    private func raisePageWindows() {
        guard let window else { return }
        guard ChildWindowRaise.raisesNow(windowVisible: window.isVisible, onActiveSpace: window.isOnActiveSpace,
                                         heldBack: app.windowsHeldBack) else {
            overlayRaiseWaits = true
            return
        }
        // Child windows ignore orderWindow:relativeTo:; re-adding a child puts it above its siblings.
        for id in browsers.visibleTabIDs {
            guard let w = browsers.runtime(for: id)?.hostWindow, w.parent === window else { continue }
            window.removeChildWindow(w)
            window.addChildWindow(w, ordered: .above)
            w.orderFront(nil)
        }
        raiseOverlayPanels()
    }

    func positionDevToolsWindow(_ rectInWindow: NSRect, tab id: UUID) {
        guard let window, let v = browsers.devToolsViews[id], let w = v.window, w.parent === window else { return }
        let onScreen = window.convertToScreen(rectInWindow)
        if w.frame != onScreen { w.setFrame(onScreen, display: true) }
        fillContentView(w)
        updateDevToolsCorners(w, tab: id)
        if let cv = w.contentView, v.frame != cv.bounds {
            v.frame = cv.bounds
        }
    }

    func browserManagerHandleKey(_ event: NSEvent) -> Bool {
        // Chrome: Escape leaves a page's element fullscreen, before the page sees the key.
        // Chrome's own handling never got it here: the video stayed fullscreen.
        // Not under the page's keyboard lock: a press is the page's, and holding Esc leaves (Chrome does that).
        // A page full screen in its own Space has its keys there (MainWindowController+VideoSpaces).
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           let id = contentFullscreenTab ?? videoSpaceTab(of: event.window), let browser = browsers.runtime(for: id)?.browser {
            guard browser.holdsEscapeKey else {
                browser.exitFullscreen()
                return true
            }
            // Under the page's keyboard lock (Arc): a press is the page's and offers the next; that one leaves.
            if event.isARepeat { return false }
            switch keyboardLockEscape.press(at: event.timestamp, offerTime: ShinyToast.visibleFor) {
            case .exitFullscreen:
                CraLog.note("page notice: Esc again leaves full screen")
                browser.exitFullscreen()
                return true
            case .offerAgain:
                CraLog.note("page notice: \(KeyboardLockEscape.againKeys) \(KeyboardLockEscape.againText)")
                showToast("", keyCap: (KeyboardLockEscape.againKeys, KeyboardLockEscape.againText))
                return false
            }
        }
        // The user's full screen (#1398): the page has Esc first (its dialog, menu, game or input method); only a press it
        // hands back unused counts toward leaving.
        escapeLeavesWindowFullscreen(event, origin: .reachingPage, from: "the page")
        // An extension's shortcut comes before the page, as in Chrome and Arc: ⌘ keys reach Cra only here (#744).
        if app.runExtensionCommandBeforePage(event) { return true }
        return app.handleReservedKey(event)
    }
    func browserManagerHandleUnhandledKey(_ event: NSEvent) -> Bool {
        if escapeLeavesWindowFullscreen(event, origin: .pageLeftIt, from: "the page left it") { return true }
        return app.handleUnhandledKey(event)
    }
    func browserManagerKeysAreElsewhere(than tabID: UUID) -> Bool {
        let keys = sidePanelFocusContext
        return commandBar.isOpen || keys.otherWindowIsKey || keys.ownFieldHasKeys || keys.findBarHasKeys || keys.peekHasKeys
    }

    /// A page took the keyboard focus. Split view: clicking into another pane focuses it (Arc: focusedContentID follows
    /// the click); its toolbar gets the options button and shortcuts act on it. Not while the ⌘T bar is open (#923):
    /// see PageFocusSelection. A hidden page asking for focus: the Picture in Picture window's "back to tab" button.
    func browserManagerFocusedBrowser(_ tabID: UUID) {
        let pane = browsers.visibleTabIDs.contains(tabID)
        switch PageFocusSelection.of(focused: tabID, shown: browsers.visibleTabID, panes: browsers.visibleTabIDs, commandBarOpen: commandBar.isOpen,
                                     inPictureInPicture: browsers.runtime(for: tabID)?.browser.isInPictureInPicture == true) {
        case .none:
            if pane, commandBar.isOpen { CraLog.note("page focus \(tabID.uuidString.prefix(8)) while the command bar is open: the selection stays") }
        case .selectPane:
            CraLog.note("page focus \(tabID.uuidString.prefix(8)): selects its pane")
            store.selectTab(tabID, window: windowID)
        case .bringBack:
            store.selectTab(tabID, window: windowID)
            showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func browserManagerPageClosedTab(_ tabID: UUID) { closeTab(tabID) }

    /// Arc's translation toasts (#310), for a page this window shows.
    func browserManagerTranslationToast(_ tabID: UUID, text: String) {
        guard store.visiblePaneTabIDs(in: focusedSpaceID, window: windowID).contains(tabID) else { return }
        CraLog.note("translate toast: \(text)")
        showToast(text)
    }

    /// An extension brought one of this window's tabs to the front (SwitchyOmega's Options with
    /// its settings tab already open): selected, as in Arc (GitHub #38). A page that asked
    /// (Chromium allows that after a click on its notification, or from its opener) also
    /// brings the window and Cra to the front, like Arc: Messenger's chat opens on a click.
    /// What comes forward is TabActivationRaise's: never this window from behind another
    /// browser window in use (#239).
    func browserManagerActivationRequested(_ tabID: UUID, byPage: Bool) {
        let agentKeepsBehind = MCPServer.shared.keepsActivationBehind(
            tabID,
            onScreen: { browsers.visibleTabIDs.contains($0) },
            opener: { browsers.runtime(for: $0)?.liveOpener(in: store, runtime: browsers.runtime(for:)) }
        )
        var key = NSApp.keyWindow
        while let parent = key?.parent { key = parent }
        let windowIsKey = key != nil && key === window
        let otherKey = key.map { k in app.mainWindows.contains { $0 !== self && $0.window === k } } ?? false
        let outcome = TabActivationRaise.outcome(byPage: byPage, appActive: NSApp.isActive, windowIsKey: windowIsKey,
                                                 anotherBrowserWindowIsKey: otherKey, headless: app.isHeadless,
                                                 agentKeepsBehind: agentKeepsBehind)
        if !agentKeepsBehind {
            store.selectTab(tabID, window: windowID)
        }
        CraLog.note("tab \(tabID.uuidString.prefix(8)) brought to the front by its \(byPage ? "page" : "extension"): "
                    + "\(outcome) (window key=\(windowIsKey), another window key=\(otherKey)"
                    + "\(agentKeepsBehind ? ", kept behind for agent" : ""))")
        switch outcome {
        case .windowAndApp where !HitchMonitor.background:
            showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        case .window:
            showWindow(nil)
        default:
            break
        }
    }

    /// Arc's Peek (PeekTrigger): the link opens over the window and the tab stays put.
    func browserManagerOpensPeek(url: String, fromTab tabID: UUID, pageURL: String, shiftClick: Bool, newTab: Bool) -> Bool {
        // Incognito windows peek too, on their off-the-record profile (Arc, #907).
        guard PeekTrigger.opens(url, from: pageURL, shiftClick: shiftClick, newTab: newTab,
                                               fromPinned: store.isPinned(tabID), settings: store.settings) else { return false }
        let page = browsers.runtimes[tabID]?.browser
        let session = PeekPage.startsWithTheTabsSession(newTab: newTab, shiftClick: shiftClick, webKit: page is WebKitBrowser) ? page : nil
        app.openPeek(url: url, over: self, fromTab: tabID, session: session)
        return true
    }

    /// A pinned tab's pop-up in a Peek (PeekTrigger.popUpPeeks, #1371): the Peek hosts the page Chromium made for it.
    func browserManagerPeekPopupHost(url: String, fromTab tabID: UUID, pageURL: String, reopenedFromBlocked: Bool,
                                     opener: CraBrowser) -> CraBrowser? {
        guard PeekTrigger.popUpPeeks(url, from: pageURL, inBackground: false, reopenedFromBlocked: reopenedFromBlocked,
                                     fromPinned: store.isPinned(tabID), settings: store.settings) else { return nil }
        CraLog.note("peek: a page's pop-up")
        return app.openPeek(url: url, over: self, fromTab: tabID, opener: opener)
    }

    /// Arc's ⌥⌘-click (LittleWindowTrigger, decided by BrowserManager): the link opens in a Little Window and the
    /// tab stays put. After Chromium's call returns, as a split pane opens: the window makes a page of its own.
    /// A container's tab passes itself, so the Little Window is in that container, as its ⌘-clicked links' tabs are (#1751);
    /// any other tab's ⌥⌘-click opens one as before.
    func browserManagerOpensLittleWindow(url: String, fromTab tabID: UUID) -> Bool {
        guard !isIncognito else { return false }
        let space = focusedSpaceID
        let fromTab = store.container(ofItem: tabID) != nil ? tabID : nil
        DispatchQueue.main.async { [weak self] in _ = self?.app.openLittleWindow(url: url, space: space, fromTab: fromTab) }
        return true
    }

    func browserManagerCaptureImage(at point: NSPoint, tabID: UUID) {
        guard tabID == browsers.visibleTabID else { return }
        capturePage(liftImageAt: point)
    }

    func browserManagerOpenLink(_ url: String, in kind: CraLinkWindow, space: UUID?, fromIncognito: Bool) {
        app.openLink(url, in: kind, space: space, fromIncognito: fromIncognito)
    }

    func browserManagerOpenedInBackground(_ tabID: UUID) { toastBackgroundTab(tabID) }

    /// Open Link in Split View (#257): the link opens as a pane beside the page it was clicked in,
    /// as ⌥Return does from the command bar; a split of four says so, as Add Split View does, and opens the link in a tab
    /// behind the page, as Arc 1.178 does (SplitPaneLimit.link, #1771).
    func browserManagerOpenLinkInSplit(_ url: String, fromTab tabID: UUID) {
        // cra:// is Cra's scripting scheme; a page must not drive it.
        if url.isEmpty || url.lowercased().hasPrefix("cra:") || store.item(tabID) == nil { return }
        if SplitPaneLimit.link(into: store.paneTabIDs(for: tabID).count, morePanes: store.settings.splitMorePanes) == .tabBehind {
            CraLog.note("split full: link in a tab behind")
            browsers.openLinkTab(url, from: tabID, inBackground: true, pagesNewTab: true)
            // After the tab's own toast, so the split's is the one that shows.
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        guard store.openLinkInSplit(url, from: tabID, window: windowID) != nil else {
            showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        refresh()
    }

    /// The area Arc's Peek is centred on (window coordinates): right of the sidebar to the
    /// window's edge, top to bottom; the whole window with the sidebar out of the way.
    private func peekAreaInWindow() -> NSRect {
        guard let window else { return .zero }
        let span = peekContentSpan()
        return PeekLayout.area(window: window.frame.size, contentMinX: span.minX, contentMaxX: span.maxX)
    }

    /// Where the page area starts and ends beside the sidebar (window coordinates): from its edge
    /// to the window's other one, the whole width with it hidden (`maxX` nil: the window's edge).
    private func peekContentSpan() -> (minX: CGFloat, maxX: CGFloat?) {
        // Asked from windowDidResize, before the shell has laid out at the new size.
        shell.layoutSubtreeIfNeeded()
        let content = shell.convert(shell.contentContainer.frame, to: nil)
        // While the sidebar slides, the edge is where the slide has it, on the way out too.
        let shown = store.window(windowID).sidebarVisible || shell.slidingSidebar
        if shell.sidebarSide == .right {
            let width = shell.bounds.width
            let beside = PageMargin.besideSidebar(cardEdge: Double(width - content.maxX), margin: shell.pageMargin, fillsWindow: shell.fillsWindow)
            return (0, shown && beside ? content.maxX : nil)
        }
        let beside = PageMargin.besideSidebar(cardEdge: Double(content.minX), margin: shell.pageMargin, fillsWindow: shell.fillsWindow)
        return (shown && beside ? content.minX : 0, nil)
    }

    /// Where a click closes a Peek (screen coordinates): the page area, not the sidebar, whose rows
    /// still open their tabs (#242).
    func peekDismissArea() -> NSRect {
        guard let window else { return .zero }
        let span = peekContentSpan()
        return PeekLayout.dismissArea(covering: window.frame, contentMinX: span.minX, contentMaxX: span.maxX)
    }

    /// cra://debug?peekCatcher: whether the shown Peek's click catcher leaves the sidebar's rows to
    /// the sidebar (#242).
    func peekCatcherReadout() -> String {
        guard let window, let dim = peeks.first(where: { !$0.isParked })?.dimFrame else { return "none" }
        let sidebar = window.convertToScreen(shell.sidebarHost.convert(shell.sidebarHost.bounds, to: nil))
        guard store.window(windowID).sidebarVisible else { return "sidebar=hidden floating=\(floatingSidebarOverPeek())" }
        return "sidebar=\(dim.intersects(sidebar.insetBy(dx: 0.5, dy: 0.5)) ? "covered" : "clear")"
    }

    /// Whether the hidden sidebar, slid out over the page, is in front of the shown Peek's windows
    /// (#295): "above", "below", or "none" while it isn't out. Read from the window server's order.
    private func floatingSidebarOverPeek() -> String {
        // Both drawn in the browser window (FloatingSidebarController.inWindow, PeekInWindow.swift).
        if FloatingSidebarController.inWindow {
            guard floatingSidebar?.isShown == true, let root = window?.contentView else { return "none" }
            let hosts = root.subviews.enumerated().map { (place: $0.offset, z: $0.element.layer?.zPosition ?? 0, view: $0.element) }
            guard let sidebar = hosts.last(where: { $0.view is FloatingSidebarInWindowHost }) else { return "none" }
            // Drawn by zPosition, clicked by order: both.
            return hosts.filter { $0.view is PeekInWindowHost }.allSatisfy { $0.place < sidebar.place && $0.z < sidebar.z } ? "above" : "below"
        }
        guard let sidebar = floatingSidebar?.attachedPanels.last, sidebar.isVisible else { return "none" }
        // The card's page is a Chromium window of its own, a child of the card's.
        let peekWindows = peeks.flatMap { $0.peekWindows + ($0.peekWindows.isEmpty ? [] : [$0.browser?.hostWindow].compactMap { $0 }) }
        // Front to back as the window server has them; the window's child order (back to front)
        // when it doesn't list one of them yet.
        var frontToBack = NSWindow.windowNumbers(options: [])?.map(\.intValue) ?? []
        if !([sidebar] + peekWindows).allSatisfy({ frontToBack.contains($0.windowNumber) }) {
            frontToBack = (window?.childWindows ?? []).reversed().map(\.windowNumber)
            for p in peeks { if let card = p.window, let host = p.browser?.hostWindow, let i = frontToBack.firstIndex(of: card.windowNumber) { frontToBack.insert(host.windowNumber, at: i) } }
        }
        guard let mine = frontToBack.firstIndex(of: sidebar.windowNumber) else { return "none" }
        let behind = peekWindows.allSatisfy { w in frontToBack.firstIndex(of: w.windowNumber).map { $0 > mine } ?? true }
        return behind ? "above" : "below"
    }

    /// The whole area, where a Peek grows from and goes back to (screen coordinates).
    func peekArea() -> NSRect { window?.convertToScreen(peekAreaInWindow()) ?? .zero }

    /// Arc's Peek card (screen coordinates).
    func peekFrame() -> NSRect { window?.convertToScreen(PeekLayout.card(in: peekAreaInWindow())) ?? .zero }

    /// Close, Expand and Add To Split beside the card, top first (screen coordinates).
    func peekButtonFrames() -> [NSRect] {
        guard let window else { return [] }
        return PeekLayout.buttons(beside: PeekLayout.card(in: peekAreaInWindow())).map { window.convertToScreen($0) }
    }

    /// The link a Peek opens from (GitHub #204): Arc grows the card out of it and closes it back in.
    /// The link under the pointer in `tabID`'s page, else the page's focused link, found by
    /// PeekLayout's script in Cra's isolated world (inside open shadow roots too). Answers within
    /// `PeekSource.wait` whatever Chromium does.
    /// When the page names no link but the Peek came from a click on it (a closed shadow root,
    /// another site's frame, a page too busy to answer), the card grows from the click instead
    /// (GitHub #359); with neither, nil, and it grows from the whole area.
    /// `pointer` (screen coordinates) and `sinceMouseDown` stand in for the mouse's own for cra://debug?peekFrom.
    func peekSource(fromTab tabID: UUID?, pointer: NSPoint? = nil, sinceMouseDown: Double? = nil, reopenedAt: NSPoint? = nil,
                    completion: @escaping (PeekSource?) -> Void) {
        // ⇧⌘T brought it back: from the pointer, wherever it rests in the window, never a link (#944).
        if let reopenedAt, let window {
            let bounds = NSRect(origin: .zero, size: window.frame.size)
            let at = window.convertPoint(fromScreen: reopenedAt)
            if let origin = PeekLayout.reopenOrigin(pointer: at, in: bounds) {
                CraLog.note("peek: from the pointer (reopened) at \(Int(origin.rect.minX)),\(Int(origin.rect.minY)) \(Int(origin.rect.width))×\(Int(origin.rect.height))")
                completion(PeekSource(tabID: tabID ?? UUID(), rect: origin.rect, fromLink: false))
            } else {
                CraLog.note("peek: from the whole area (reopened, the pointer is outside the window)")
                completion(nil)
            }
            return
        }
        guard let tabID, let window, let rt = browsers.runtimes[tabID], rt.pageWindow === window,
              let pageFrame = rt.pageScreenFrame, rt.browser.isCreated, !rt.browser.isClosed else {
            CraLog.note("peek: from the whole area (no page to find the link in)")
            completion(nil)
            return
        }
        let completion: (PeekSource?) -> Void = { source in
            CraLog.note(source.map { "peek: from \($0.fromLink ? "a link" : "the click") at \(Int($0.rect.minX)),\(Int($0.rect.minY)) \(Int($0.rect.width))×\(Int($0.rect.height))" }
                ?? "peek: from the whole area (no link under the pointer or focused)")
            completion(source)
        }
        let m = pointer ?? NSEvent.mouseLocation
        let clickAge = sinceMouseDown ?? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        let fractionPointer = pageFrame.contains(m)
            ? CGPoint(x: (m.x - pageFrame.minX) / pageFrame.width, y: (pageFrame.maxY - m.y) / pageFrame.height) : nil
        var answered = false
        let finish: (CGRect?) -> Void = { [weak window] found in
            guard !answered, let window else { return }
            answered = true
            let page = window.convertFromScreen(pageFrame)
            let link = found.flatMap { PeekLayout.source(fraction: $0, in: page) }
            switch PeekLayout.origin(link: link, pointer: window.convertPoint(fromScreen: m), sinceMouseDown: clickAge, page: page) {
            case .link(let rect)?:
                completion(PeekSource(tabID: tabID, rect: rect, fromLink: true))
            case .click(let rect)?:
                completion(PeekSource(tabID: tabID, rect: rect, fromLink: false))
            case nil:
                completion(nil)
            }
        }
        let script = PeekLayout.sourceScript(pointer: fractionPointer)
        let params = (try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            let found = PeekSource.value(result).flatMap(PeekLayout.fraction(fromScript:))
            DispatchQueue.main.async { finish(found) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekSource.wait) { finish(nil) }
    }

    /// cra://debug?peekFrom: where a Peek from the selected tab would grow from with the pointer at
    /// `x`, `y` (fractions of the page, y down), `clicked` or resting there: "link W×H", "click W×H"
    /// or "area" (#359). With `place`, "link W×H at X,Y": X,Y is its top left in points from the page's top left, so
    /// a scenario checks where a link in a frame is, not only its size (#1771).
    func peekSourceReadout(x: Double, y: Double, clicked: Bool, place: Bool = false, completion: @escaping (String) -> Void) {
        guard let tab = selectedTab?.id, let f = browsers.runtimes[tab]?.pageScreenFrame else { completion("no page"); return }
        let pointer = NSPoint(x: f.minX + x * f.width, y: f.maxY - y * f.height)
        let page = place ? window?.convertFromScreen(f) : nil
        peekSource(fromTab: tab, pointer: pointer, sinceMouseDown: clicked ? 0 : .infinity) { source in
            guard let source else { completion("area"); return }
            let at = page.map { " at \(Int((source.rect.minX - $0.minX).rounded())),\(Int(($0.maxY - source.rect.maxY).rounded()))" } ?? ""
            completion("\(source.fromLink ? "link" : "click") \(Int(source.rect.width.rounded()))×\(Int(source.rect.height.rounded()))\(at)")
        }
    }

    /// Where the link a Peek came from is now (the page may have scrolled), in this window's coordinates: gone when
    /// the page has no such link or has it off the page, no answer when Chromium is late or the script fails (#682).
    func peekSourceAgain(_ source: PeekSource, completion: @escaping (PeekLayout.SourceAnswer) -> Void) {
        guard let window, let rt = browsers.runtimes[source.tabID], rt.pageWindow === window, let pageFrame = rt.pageScreenFrame,
              rt.browser.isCreated, !rt.browser.isClosed else { completion(.noAnswer); return }
        var answered = false
        // Where it grew from, as the page measures it: a link to the same address there stands in for one the page
        // re-rendered meanwhile (X's timeline).
        let near = PeekLayout.fraction(of: source.rect, in: window.convertFromScreen(pageFrame))
        let params = (try? JSONSerialization.data(withJSONObject: ["expression": PeekLayout.sourceAgainScript(near: near), "returnByValue": true]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        rt.browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { [weak window, weak rt] result, _ in
            let answer = PeekSource.answer(result)
            DispatchQueue.main.async {
                guard !answered else { return }
                answered = true
                guard let window, let frame = rt?.pageScreenFrame else { completion(.noAnswer); return }
                switch answer {
                case .some(.some(let f)):
                    completion(PeekLayout.source(fraction: f, in: window.convertFromScreen(frame)).map { .found($0) } ?? .gone)
                case .some(.none): completion(.gone)
                case .none: completion(.noAnswer)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekSource.wait) {
            guard !answered else { return }
            answered = true
            completion(.noAnswer)
        }
    }

    /// `peek` is opening over this window, or back with its tab (`animated` false, #242).
    func showPeekVeil(for peek: UUID, animated: Bool = true) {
        guard peekVeil.show(for: peek) else { return }
        applyPeekVeil(animated: animated)
    }

    /// `peek` waits on its tab while another is on screen (#242): the page snaps back, and the
    /// Peek can veil it again.
    func parkPeekVeil(for peek: UUID) {
        guard peekVeil.hide(for: peek) else { return }
        applyPeekVeil(animated: false)
    }

    /// `peek` is closing: the page comes back on Arc's spring while the card lands.
    func hidePeekVeil(for peek: UUID) {
        guard peekVeil.hide(for: peek) else { return }
        applyPeekVeil(animated: true)
    }

    /// `peek`'s window is gone (Expand and Add To Split don't animate): the page snaps back.
    func endPeekVeil(for peek: UUID) {
        guard peekVeil.end(for: peek) else { return }
        applyPeekVeil(animated: false)
    }

    /// cra://debug?peekShown: the page behind a Peek as it is set now (the peek-backdrop scenario): its fade, how far
    /// the card sits in at the sides and at the top and bottom ("inset=9.0,9.0", #1826), and the holes the window's
    /// blur has under its cards (ShellView.refreshBackdropCutout): none while the page is faded, so it fades over the
    /// window's own backdrop.
    func peekBackdropShown() -> String {
        func inset(_ v: NSView?) -> String {
            let i = v?.layer.map(PeekTransition.inset(of:)) ?? .zero
            return String(format: "%.1f,%.1f", i.width, i.height)
        }
        let content = shell.contentContainer
        // Pages in their own windows (DevTools docked, or CRA_EMBED_PAGES=0); embedded ones go with the content.
        let pages = browsers.runtimes.values.compactMap(\.hostWindow).filter { $0.parent === window && !EmbeddedPages.isHost($0) }
        return String(format: "veiled=%d alpha=%.2f inset=%@ holes=%d windows=%@", peekVeil.isOn ? 1 : 0, content.alphaValue, inset(content),
                      shell.backdropHoles.count, pages.map { String(format: "%.2f@", $0.alphaValue) + inset($0.contentView) }.joined(separator: ","))
    }

    /// Expand from a Peek (#1827): the page, now the tab's, swells a little in its card and settles, Arc's slight
    /// bounce. The readout lines give the card's scale near the peak and once it has settled.
    func popExpandedPage() {
        let content = shell.contentContainer
        let center = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        PeekTransition.pop(content, around: center)
        if let window {
            let screenCenter = window.convertPoint(toScreen: content.convert(center, to: nil))
            let pages = browsers.runtimes.values.compactMap(\.hostWindow).filter { $0.parent === window && !EmbeddedPages.isHost($0) }
            for page in pages {
                guard let view = page.contentView else { continue }
                PeekTransition.pop(view, around: view.convert(page.convertPoint(fromScreen: screenCenter), from: nil))
            }
        }
        func shown() -> CGFloat { content.layer.map { CATransform3DGetAffineTransform(($0.presentation() ?? $0).sublayerTransform).a } ?? 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekLayout.expandPopPeak) {
            CraLog.note(String(format: "Cra peek expand pop: peak=%.3f", shown()))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekLayout.expandPopDuration + 0.2) {
            CraLog.note(String(format: "Cra peek expand pop: settled=%.3f", shown()))
        }
    }

    /// The page behind and any page windows to the Peek's look: on Arc's springs (`animated`), else at once (a Peek
    /// parked or ended, the window resized: the inset holds at 9 pt whatever the size).
    ///
    /// The page fades over the window's own backdrop, the theme as the sidebar shows it, as in Arc 1.178.2: a Peek over
    /// a black and white page in a yellow space showed 8A8166 and D4D4B5, 30 % of the page over C5B892, the window's
    /// tan around the card (C8B28D). Cra laid an opaque fill of the theme's first colour under it, which is that colour
    /// at full strength (a bright yellow there, where the sidebar shows tan or, in dark mode, olive grey).
    func applyPeekVeil(animated: Bool) {
        let look = PeekLayout.backdrop(veiled: peekVeil.isOn, edgeToEdge: shell.fillsWindow)
        let spring = animated ? PeekLayout.backdropSpring(veiled: peekVeil.isOn) : nil
        let content = shell.contentContainer
        let scale = look.scale(of: content.bounds.size)
        let center = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        PeekTransition.scaleBackdrop(content, around: center, to: scale, spring: spring)
        PeekTransition.fadeBackdrop(content, to: look.alpha, spring: spring)
        // The blur skips the cards' opaque fills (#1402); faded, they show what is under them, so it covers them again.
        shell.refreshBackdropCutout()
        // Not a window drawing for releaseHiddenFrames: a child below this one, it stays transparent.
        let pages = browsers.runtimes.filter { !releasingFrames.contains($0.key) }.values.compactMap(\.hostWindow).filter { $0.parent === window }
        if let window {
            // Each page window shrinks around the same point on screen as the page's card, by the card's scale.
            let screenCenter = window.convertPoint(toScreen: content.convert(center, to: nil))
            for page in pages where !EmbeddedPages.isHost(page) {
                guard let view = page.contentView else { continue }
                let pageCenter = view.convert(page.convertPoint(fromScreen: screenCenter), from: nil)
                PeekTransition.scaleBackdrop(view, around: pageCenter, to: scale, spring: spring)
            }
        }
        // A window's own alpha takes no spring: it eases over the spring's response, about where it reaches 95 %.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = spring?.response ?? 0
            ctx.timingFunction = PeekTransition.easeOutCubic
            for w in pages { (spring == nil ? w : w.animator()).alphaValue = look.alpha }
        }
    }

    /// Add To Split from a Peek: the peeked page, a new tab, joins `source` as a pane (Arc's
    /// openInSplit), or a toast when the split is full.
    func canAddPane(to source: UUID) -> Bool { store.paneTabIDs(for: source).count < store.splitPaneLimit }

    func joinSplit(_ tabID: UUID, with source: UUID) {
        let split = store.splitContaining(source).map { sp in store.addToSplit(sp.id, tabID: tabID, at: nil); return store.item(sp.id) }
            ?? store.createSplit(with: [source, tabID], at: source)
        store.selectTab(split.flatMap { store.paneID(for: tabID, in: $0) } ?? tabID, window: windowID)
    }

    var peeks: [LittleWindowController] { app.littleWindows.filter { $0.peekParent === self } }

    /// Whether a Peek, a window of its own, is over this window now (#1927: the overlays opened meanwhile are windows too).
    /// A Peek drawn in the window (PeekInWindowHost, #2137) is under the overlays drawn there, which stay drawn.
    var peekOver: Bool {
        peeks.contains { !$0.isParked && $0.window?.isVisible == true && ($0.window as? LittleWindow)?.host == nil }
    }

    /// The Peek on screen over this window: not waiting behind another tab, not on its way out.
    var frontPeek: LittleWindowController? {
        peeks.first { !$0.isParked && !$0.closingPeek && $0.window?.isVisible == true }
    }

    /// When an extension's popup over this window closes while a Peek is still in front, keyboard focus goes back to
    /// the Peek's page rather than nowhere or the tab behind it (#2304).
    func returnFocusToPeekAfterExtensionPopup(cause: ExtensionPopupFocus.CloseCause) {
        guard let peek = frontPeek else { return }
        let key = NSApp.keyWindow
        let otherWindow = key != nil
            && key !== window
            && key !== peek.window
            && key !== peek.browser?.hostWindow
        let overlayHasKeys = commandBar.isOpen
            || ownFieldHasKeys
            || findBarHasKeysHere
            || window?.attachedSheet != nil
            || peek.window?.attachedSheet != nil
            || NSApp.modalWindow != nil
            || peek.commandBar.isOpen
            || peek.finder.barHasKeys
            || siteControlCenter.isShown
        guard ExtensionPopupFocus.returnsFocusToPeek(
            cause: cause,
            hasFrontPeek: true,
            newPopupShown: ExtensionPopupWindow.isAnyShown,
            otherWindowTookKeys: otherWindow,
            hostOverlayHasKeys: overlayHasKeys
        ) else { return }
        // When the Peek is a panel of its own (sidebar=panels), drop the browser window's first responder so the tab
        // behind the Peek blurs too. Focus the Peek's WebContents before focusPage()'s first-responder fallback so
        // Blink regains focus even if the window wasn't yet key.
        if let window, peek.window?.drawnIn !== window { window.makeFirstResponder(nil) }
        peek.window?.makeKey()
        peek.browser?.setFocused(true)
        peek.focusPage()
        CraLog.note("extension popup closed: focus returned to peek")
    }

    /// The Peek the sidebar's address field stands for (PeekAddress, #648): the one in front, while the
    /// address is in the sidebar. nil: the field and its ← → ↻ are the tab's.
    var sidebarPeek: LittleWindowController? {
        guard let page = PeekAddress.sidebarShows(peek: sidebarUI.peekPage, showToolbar: store.settings.showToolbar) else { return nil }
        return peeks.first { $0.peekID == page.id && !$0.closingPeek }
    }

    /// The Peek in front's page for the sidebar's address row, kept as its page moves on and as Peeks
    /// come, wait behind another tab and go (#648).
    func syncPeekAddress() {
        let page = frontPeek.map { p in
            PeekAddress.Page(id: p.peekID, url: p.currentURL == "about:blank" ? "" : p.currentURL, canGoBack: p.browser?.canGoBack ?? false,
                             canGoForward: p.browser?.canGoForward ?? false, isLoading: p.browser?.showsPageLoading ?? false)
        }
        if sidebarUI.peekPage != page { sidebarUI.peekPage = page }
    }

    /// Arc keeps a Peek per tab (#242): each shows while its tab is on screen here, waits out of
    /// sight while another is, and goes with its tab (PeekPresence).
    func syncPeeks(onScreen panes: [UUID]) {
        for p in peeks {
            // One with no tab of its own (the Library's) goes with the space it was opened in (#929).
            if store.isLocked(space: p.originSpaceID) { p.parkPeek(); continue }
            switch PeekPresence.of(peekFrom: p.peekSourceTab, onScreen: panes, tabExists: p.peekSourceTab.map { store.item($0) != nil } ?? false) {
            case .shown:
                p.unparkPeek()
                // The sidebar shown or hidden under it: the catcher follows the page area.
                if let f = p.dimFrame, f != peekDismissArea() { p.repositionPeek() }
            case .parked: p.parkPeek()
            case .dropped: p.dropPeek()
            }
        }
    }

    /// `tab`'s page closed (a pinned tab's ⌘W keeps its row): its Peek goes with it (#242).
    func dropPeeks(from tab: UUID) {
        for p in peeks where p.peekSourceTab == tab { p.dropPeek() }
    }

    /// cra://debug?peeks: this window's Peeks, on screen or not, and their pages (#242).
    func peeksShown() -> String {
        let list = peeks.map { p in "\(p.window.map { $0.isVisible && $0.alphaValue > 0 } == true ? "shown" : "hidden") \(p.currentURL)" }
        return list.isEmpty ? "none" : list.joined(separator: ", ")
    }

}
