import AppKit
import CraEngine
import SwiftUI

/// The profile chip's menu and the extensions menu (#1157).
/// Split from LittleWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension LittleWindowController {
    // MARK: Extensions menu (Arc: LittleBrowser.State.MenuType.extensions, #1157)

    /// The Chromium profile folder the page loads in.
    private var pageProfileDirectory: String { store.profile(state.profileID)?.directoryName ?? "Default" }

    /// The extensions the menu lists: those turned on in the page's profile (in incognito, those allowed there), by name.
    private var pageExtensions: [ExtensionStore.Entry] {
        let profile = pageProfileDirectory, incognito = isIncognito
        return LittleExtensionsMenu.order(ExtensionStore.shared.entries.filter { $0.isEnabled(inProfile: profile, incognito: incognito) }) { $0.name }
    }

    /// Keeps the puzzle piece's count in step with the profile's extensions (installed, removed, turned off).
    func observeExtensions() {
        observeChanges(of: { [weak self] in self?.pageExtensions.count ?? 0 }) { [weak self] count in
            if self?.state.extensionCount != count { self?.state.extensionCount = count }
        }
    }

    func toggleExtensions() {
        let up = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0.timestamp : nil }
        if extensionsPanel != nil {
            if let up, up - extensionsOpenedByUpAt < 0.25 { return }
            return closeExtensions()
        }
        if up != nil, ProcessInfo.processInfo.systemUptime - extensionsLostKeysAt < 0.5 { return }
        openExtensions()
        if extensionsPanel != nil { extensionsOpenedByUpAt = up ?? -1 }
    }

    private func openExtensions() {
        guard let window, extensionsPanel == nil else { return }
        ExtensionStore.shared.reload()
        let entries = pageExtensions
        guard LittleExtensionsMenu.showsButton(extensions: entries.count) else { return }
        tooltipTimer?.invalidate(); hideTooltip()
        closePopup()
        commandBar.close()
        let profile = pageProfileDirectory
        let rows = entries.map { LittleExtensionsPopup.Row(id: $0.extensionID, name: $0.name, icon: ExtensionStore.shared.liveIcon(for: $0, profile: profile, tab: nil)) }
        let w = window.frame.width
        let mid = puzzleMidX
        let f = LittleExtensionsMenu.frame(rows: rows.count, buttonMidX: mid, stripBottom: LittleMetrics.barHeight, windowWidth: w)
        let tones = state.chromeTones(store: store)
        let panel = LittleExtensionsPanel()
        panel.appearance = NSAppearance(named: tones.light ? .aqua : .darkAqua)
        panel.popover = LittleExtensionsPopup(
            rows: rows, arrowX: LittleExtensionsMenu.arrowX(buttonMidX: mid, popoverMinX: f.minX), tones: tones,
            onRun: { [weak self] id in self?.closeExtensions(); self?.runExtension(id) },
            onMenu: { [weak self] id, event, view in self?.showExtensionMenu(id, event: event, in: view) },
            onClose: { [weak self] in self?.closeExtensions() })
        panel.delegate = self
        panel.popoverFrame = NSRect(x: window.frame.minX + f.minX, y: window.frame.maxY - f.maxY, width: f.width, height: f.height)
        window.addChildWindow(panel, ordered: .above)
        extensionsPanel = panel
        state.extensionsOpen = true
        panel.makeKeyAndOrderFront(nil)
    }

    func closeExtensions(refocus: Bool = true) {
        guard let panel = extensionsPanel else { return }
        CraLog.note("little extensions menu closed\(refocus ? "" : " (lost the keys)")")
        extensionsPanel = nil
        state.extensionsOpen = false
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        if refocus { window?.makeKeyAndOrderFront(nil) }
        barHoldEnded()
    }

    /// The puzzle piece's centre on screen (AppKit's y-up), nil while it is hidden (cra://debug?littlePuzzle).
    var puzzlePointOnScreen: NSPoint? {
        guard let window, LittleExtensionsMenu.showsButton(extensions: state.extensionCount) else { return nil }
        return NSPoint(x: window.frame.minX + puzzleMidX, y: window.frame.maxY - 8 - LittleMetrics.controlHeight / 2)
    }

    /// The puzzle piece's centre across the window (LittleToolbarView: 46 pt in from the pill's right end).
    private var puzzleMidX: CGFloat {
        (window?.frame.width ?? 0) - LittleMetrics.rightMargin - state.openButtonWidth - LittleMetrics.pillGap - 46
    }

    /// Runs extension `id` on this window's page, as its row in a normal window's menu does; its popup hangs under
    /// the puzzle piece, right edges aligned, or from `hangingFrom` (its right edge and top, screen points): a Peek's
    /// page run from the browser window's address field, under the button pressed there (#1891).
    func runExtension(_ id: String, hangingFrom: NSPoint? = nil) {
        guard let window, !ExtensionPageWindow.closeIfShowing(id: id, owner: window) else { return }
        let profile = pageProfileDirectory, incognito = isIncognito
        let available = ExtensionStore.shared.entries.filter { $0.isInstalled(inProfile: profile) }.map {
            ExtensionLaunch.Extension(id: $0.extensionID, popupPath: $0.popupPath, optionsPath: $0.optionsPath,
                                      enabled: $0.isEnabled(inProfile: profile, incognito: incognito))
        }
        let anchor = hangingFrom ?? NSPoint(x: window.frame.minX + puzzleMidX + 13, y: window.frame.maxY - LittleMetrics.barHeight)
        let onWebKitPage = browser.map { PageEngines.protectedMediaService(of: $0) != nil } ?? false
        CraLog.note("little extension \(id): run")
        func fallback(_ launch: ExtensionLaunch) {
            switch launch {
            case .nothing, .runAction: break
            case .popupWindow(let url):
                ExtensionPageWindow.open(url: url, anchor: anchor, app: app, owner: window, profilePath: ExtensionStore.profilePath(profile))
            case .openTab(let url): app.openInNormalWindow(url)
            }
        }
        switch ExtensionLaunch.decide(id, available: available, hasPage: browser != nil, onWebKitPage: onWebKitPage) {
        case .nothing: return
        case .runAction:
            guard let browser else { return }
            Task {
                if await !ExtensionActions.shared.run(id, on: browser, anchor: anchor, inDefaultProfile: profile == "Default"),
                   let e = available.first(where: { $0.id == id }) {
                    fallback(ExtensionLaunch.fallback(e))
                }
            }
        case let launch: fallback(launch)
        }
    }

    /// A right-click on a row: the extension's own menu, as on its pinned button (Arc's didRightClickExtension).
    private func showExtensionMenu(_ id: String, event: NSEvent, in view: NSView) {
        guard let e = ExtensionStore.shared.entries.first(where: { $0.extensionID == id }) else { return }
        let menu = ExtensionsMenu.actionMenu(for: e, profile: pageProfileDirectory) { [weak self] url in
            self?.closeExtensions()
            self?.app.openInNormalWindow(url)
        }
        extensionMenuOpen = true
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        extensionMenuOpen = false
    }

    /// cra://debug?littleExtensions=<label>: the puzzle piece (shown or not), the menu's readout, its frame against
    /// the window's (x from the left, y down from the top), after `press` (the puzzle's click) or `run=<id>`.
    /// cra://debug?littleGlyphs: the weights the toolbar's puzzle piece and Copy Link are drawn in (PR #1905).
    var debugGlyphs: String { (shell.toolbarHost as? LittleToolbarView)?.debugGlyphs ?? "none" }

    func debugExtensions(press: Bool, click: String?, run: String?) -> String {
        var did = ""
        if let click {
            did += "clicked=\((shell.toolbarHost as? LittleToolbarView)?.debugClick(click) == true ? 1 : 0) "
        }
        if press {
            (shell.toolbarHost as? LittleToolbarView)?.layoutSubtreeIfNeeded()
            toggleExtensions()
            did += "pressed=1 "
        }
        if let run { did += "run=\(extensionsPanel?.popover?.debugRun(run) == true ? 1 : 0) " }
        let puzzle = "puzzle=\(LittleExtensionsMenu.showsButton(extensions: state.extensionCount) ? "shown" : "hidden") "
            + ((shell.toolbarHost as? LittleToolbarView)?.debugAccessory ?? "-")
        guard let panel = extensionsPanel, let popover = panel.popover, let window else { return did + puzzle + " menu=closed" }
        let f = panel.popoverFrame
        return did + puzzle + " menu=" + popover.readout
            + String(format: " at=%.1f,%.1f puzzle=%.1f", f.minX - window.frame.minX, window.frame.maxY - f.maxY, puzzleMidX)
    }

    // MARK: Profile

    /// Arc's Little Arc shows the page's profile in its address pill once there is more than one
    /// (LittleBrowser.State.shouldShowProfileIndicators).
    var showsProfile: Bool { !isIncognito && !store.profiles.isEmpty }

    var profileName: String { store.profileName(state.profileID) }

    /// The indicator's menu (LittleBrowserToolbarAction.showChangeProfileMenu): every profile,
    /// the page's ticked (ChangeProfileMenuOption.isCurrent).
    func showProfileMenu(from view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let options: [(UUID?, String)] = [(nil, store.profileName(nil))] + store.profiles.map { ($0.id, $0.name) }
        for (id, name) in options {
            MenuItems.add(menu, name, on: id == state.profileID) { [weak self] in self?.changeProfile(to: id) }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY + 4), in: view)
    }

    static let bypassProfileDialogKey = "shouldBypassConfirmLittleWindowProfileDialog"

    /// Arc asks first (ProfileDialogUtils.MoveKind.changeProfileInLittleWindow), with a
    /// "Don't ask again" that sets shouldBypassConfirmLittleBrowserProfileDialog.
    func changeProfile(to id: UUID?) {
        guard id != state.profileID, let window else { return }
        if UserDefaults.standard.bool(forKey: Self.bypassProfileDialogKey) { reload(inProfile: id); return }
        let alert = AppDialog(title: L10n.tr("Open this page in \(store.profileName(id))?"),
                              message: L10n.tr("Each Profile has different browser data, so this webpage might look a little different."),
                              actions: [DialogAction(L10n.tr("Change Profile")), .cancel], suppressionTitle: L10n.tr("Don’t ask again"))
        alert.present(over: window) { [weak self, weak alert] resp in
            guard let self, resp == .alertFirstButtonReturn else { return }
            if alert?.isSuppressed == true { UserDefaults.standard.set(true, forKey: Self.bypassProfileDialogKey) }
            self.reload(inProfile: id)
        }
    }

    /// `cra://debug?littleProfile=<name>`: the page moved to that profile, past the confirm `changeProfile` asks.
    func debugChangeProfile(named name: String) {
        let id = store.profiles.first { $0.name == name }?.id
        guard id != nil || name == store.profileName(nil) else { return CraLog.note("little profile \(name): no such profile") }
        let address = reload(inProfile: id)
        CraLog.note("little profile \(name): \(store.profileName(state.profileID)) at \(address ?? "-")")
    }

    /// A page can't move between profiles: a new browser in the other one loads its address, which it returns. The
    /// profile is remembered for that address's site, as Arc's domainToProfilePreferences.
    @discardableResult
    private func reload(inProfile id: UUID?) -> String? {
        guard browser != nil else { return nil }
        state.profileID = id
        state.containerID = nil  // another profile is the container's way out too (#1535)
        refreshTarget()
        let address = LittleProfileChange.address(opened: openedURL, shown: currentURL, wentOn: browser?.canGoBack == true)
        store.prefs.siteProfiles.remember(id, for: address)
        replacePage(at: address)
        return address
    }

    /// A new page at `url` in place of this window's, in the engine the address gets (a profile
    /// change, or a navigation the other engine has to show).
    func replacePage(at url: String) {
        guard let old = browser else { return }
        closeCapture()
        endDevTools(of: old)
        dropPermissionRequests(.tabGone)
        old.delegate = nil
        if let w = old.hostWindow, w.hangs(on: window) { window?.removeChildWindow(w); w.orderOut(nil) }
        old.containerView.removeFromSuperview()
        let b = PageEngines.makeBrowser(frame: shell.page.bounds, url: url, delegate: self, incognito: false,
                                        profilePath: store.container(state.containerID).map(store.containerPath)
                                            ?? store.profilePath(profile: state.profileID))
        attach(b)
        old.close()
        if window?.isKeyWindow == true { focusPage() }
    }

    /// A navigation the other engine has to show (ProtectedMediaSites): this window's page opens
    /// again there, a turn later (not from inside Chromium's navigation callback).
    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool {
        guard browser === self.browser, PageEngines.handoffTarget(from: browser, to: url, method: method) != nil else { return false }
        DispatchQueue.main.async { [weak self, weak browser] in
            guard let self, let browser, browser === self.browser else { return }
            self.state.url = url
            self.replacePage(at: url)
        }
        return true
    }

    /// Archive the page to the Library (Arc keeps closed Little Arcs there too).
    func archivePage() {
        // A Peek is a look at a link, not a page to keep. Agent handoff pages stay out of the user's Library too.
        guard hasPage, !promoted, !isPeek, !isHandoff else { return }
        store.archiveLittleWindowPage(url: currentURL, title: browser?.currentTitle ?? state.title, profile: state.profileID,
                                      origin: originSpaceID)
        if let favicon, let key = FaviconKey.key(for: currentURL) { app.favicons.store(favicon, forKey: key) }
        promoted = true  // archived once; a later close must not archive again
    }

    /// Menu / key actions while this window is key. Returns false for actions
    /// that are not the little window's (the app handles those).
    func handle(action id: String) -> Bool {
        if handleCapture(action: id) { return true }
        // A shortcut for a Peek button presses it as a click would, and the action runs at once (#385).
        if isPeek, !closingPeek, let control = PeekControl.pressed(byAction: id) { controls?.pressFromKey(control) }
        // ⌃Tab in a Peek is its browser window's: Arc switches tabs and parks the Peek (#1026).
        if PeekBrowserWindowActions.goesToBrowserWindow(id, isPeek: isPeek) { return false }
        switch id {
        // ⌘W on the card fades it out, as Esc does (#337). With the bar open over the page, ⌘W closes
        // the bar as Esc does and the window stays (#497); ⇧⌘W still closes the window.
        case "closeTab", "closeWindow":
            if isCard, !cardFading, window?.isVisible == true { dismissCard() }
            else if id == "closeTab", commandBar.isOpen { commandBar.close() }
            else if isPeek { attemptPeekClose(.closeShortcut) } else { closeWindow() }
        case "newTab", "editURL":
            // ⌘T in a Peek is the browser window's New Tab bar, with its tabs; ⌘L edits the Peek (#379).
            let opening = CommandBarOpening.of(id == "newTab" ? .newTab : .editURL, in: isPeek ? .peek : .littleWindow, hasPage: hasPage)
            if opening.owner == .browserWindow, let parent = peekParent { parent.openCommandBar(opening.mode) } else { openCommandBar() }
        case "goBack": goBack()
        case "goForward": browser?.goForward()
        case "reload": browser?.reload()
        case "hardReload": browser?.reloadIgnoringCache()
        case "clearCache": browser?.clearSiteDataAndReload(.cache)
        case "clearCookies": browser?.clearSiteDataAndReload(.cookies)
        case "clearSiteData": browser?.clearSiteDataAndReload(.siteData)
        case "stop":
            if takeOverHandoff() { return true }
            browser?.stopLoading()
        case "zoomIn": if let label = browser?.zoomStep(in: true) { showToast(label) }
        case "zoomOut": if let label = browser?.zoomStep(in: false) { showToast(label) }
        case "resetZoom": if let label = browser?.resetZoomShowing() { showToast(label) }
        // ⌘Y: an empty Little Window grows into History, as in Arc (#2320). A Peek's is the browser window's.
        case HistoryPage.action:
            guard !isPeek else { return false }
            switch HistoryPage.inLittleWindow(showing: currentURL) {
            case .opens: navigate(HistoryPage.url)
            case .stays: break
            case .browserWindow: return false
            }
        case "copyURL": copyURL()
        case "copyURLMarkdown":
            copy(CleanURL.markdown(title: browser?.currentTitle ?? state.title, url: currentURL))
            showToast(L10n.tr("Copied URL as Markdown"))
        case "viewSource": browser?.viewSource()
        case "devTools": runDevTools(.toggle)
        case "jsConsole": runDevTools(.console)
        case "networkPanel": runDevTools(.network)
        case "inspectElement": runDevTools(.inspect)
        case "print": browser?.print()
        // The rest of the page's commands run on this page, not on the browser window's tab (#333).
        case "share": PageCommands.share(self)
        case "copyURLQuote": PageCommands.copyURLAsQuote(self)
        case "savePageAs": PageCommands.savePageAs(self)
        case "installApp": PageCommands.installApp(self)
        case "captureFullPage": PageCommands.captureFullPage(self)
        case "capturePortrait": PageCommands.capturePortrait(self)
        case "jumpToSelection": PageCommands.jumpToSelection(browser)
        case "pictureInPicture": browser?.requestPictureInPicture(automatic: false)
        case "cast": if browser?.runChromeCommand("IDC_ROUTE_MEDIA") != true { showToast(L10n.tr("Nothing to Cast")) }
        case "taskManager": if browser?.runChromeCommand("IDC_TASK_MANAGER") != true { showToast(L10n.tr("Open a Page First")) }
        case "toggleDeveloperMode": if hasPage { store.settings.toggleDeveloperMode(url: currentURL) }
        case "stayOnTop": toggleStayOnTop()
        case "promoteLittleWindow":
            expandsIntoTab = isPeek  // ⌘O on a Peek is its Expand
            promote(to: nil)
        // Arc's Show Little Arc "Open In" Menu (⇧⌘O): the ⌄ button's list of spaces.
        case "littleWindowOpenInMenu": if hasPage, !isPeek { togglePopup() }
        // Move Tab to Space N (⌃⌘N, #86) sends the page there, as the spaces popup does (#92).
        case let id where id.hasPrefix("moveTabToSpace"):
            if let n = Int(id.dropFirst(14)), n >= 1, n <= store.spaceOrder.count { promote(to: store.spaceOrder[n - 1]) }
        // Arc's Peek is a card in the browser window, so ⌘S and View ▸ Hide Sidebar reach that
        // window's sidebar; a Little Window has none (#402).
        case "toggleSidebar": peekParent?.toggleSidebar()
        // Find on this window's page, in its own bar (#577).
        case let id where FindCommand(action: id) != nil:
            if hasPage, let command = FindCommand(action: id) { finder.perform(command) }
        // Notify Me watches pages of the sidebar's tabs; a Little Window's page isn't one.
        case "notifyMe": break
        // No sidebar or split in little windows; keep them off the main window.
        case "pinTab", "favoriteTab", "renameTab",
             "duplicateTab", OpenTabInLittleWindow.action, "resetTab", "muteTab", "unloadTab", "closeGroup", "clearToday", "nextTab", "previousTab", "recentTab", "recentTabBackward",
             "recentTabAllSpaces", "recentTabAllSpacesBackward",
             "revealTab", "collapsePinned", "collapseAllFolders", "expandAllFolders", "resetSpaceTabs",
             "addSplitView", "addRightSplit", "addBottomSplit", "closeSplitPane", "separateFromSplit", "expandSplitPane", "flipSplitOrientation", "nextSplitPane", "previousSplitPane",
             "focusPaneLeft", "focusPaneRight", "focusPaneUp", "focusPaneDown":
            break
        case let id where id.hasPrefix("splitPane"): break
        default: return false
        }
        return true
    }

    /// Window ▸ Stay On Top floats this window over other apps' windows. A Peek rides on its
    /// browser window, so that one floats with it.
    var staysOnTop: Bool { isPeek ? peekParent?.staysOnTop ?? false : window?.level == .floating }
    func toggleStayOnTop() {
        if isPeek { peekParent?.toggleStayOnTop(); return }
        window?.level = staysOnTop ? .normal : .floating
    }

    private func copy(_ s: String) {
        CopyURL.put(s, on: AppDelegate.pasteboard)
    }

    /// ⇧⌘C and the link button: Arc's toast over the window's top-right corner, as in a browser window.
    func copyURL() {
        let clean = CleanURL.withoutTrackers(currentURL)
        copy(clean)
        showToast(L10n.tr("Copied Current URL"), action: .share(clean))
    }

    /// The toast sits 8 pt under the window's top, over the toolbar (Arc's Little Arc).
    func showToast(_ text: String, keyCap: (keys: String, after: String)? = nil, action: ShinyToast.Action? = nil,
                   accessory: ShinyToast.Action? = nil) {
        guard let window, let content = window.contentView else { return }
        toast.show(text, keyCap: keyCap, action: action, accessory: accessory, page: content.convert(content.bounds, to: nil),
                   in: window, colors: LittlePalette.toast)
    }

    /// The Peek's user closes (its Close button, ⌘W, Esc, a click outside) go through here. A Peek on
    /// a call holds the first one: Close becomes Arc's red Confirm pill and the next close goes through
    /// (PeekCloseHold, GitHub #425). Everything else closes as before.
    func attemptPeekClose(_ attempt: PeekCloseAttempt) {
        guard isPeek, !closingPeek else { closeWindow(); return }
        let next = PeekCloseHold.after(attempt, holding: closeHold, capturingMedia: browser?.isCapturingMedia == true)
        closeHoldReset?.cancel()
        closeHoldReset = nil
        closeHold = next
        controls?.showHold(next)
        guard let next else { closeWindow(); return }
        // Arc gives up waiting after a while, and Close is round again.
        let reset = DispatchWorkItem { [weak self] in
            guard let self, self.closeHold != nil else { return }
            self.closeHold = nil
            self.controls?.showHold(nil)
        }
        closeHoldReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + next.timeout, execute: reset)
    }

    /// `cra://debug?peekClose`: open or closing, capturing, and the Close button's state.
    func peekCloseReadout() -> String {
        let hold = closeHold.map { "\($0)" } ?? "none"
        let capturing = browser?.isCapturingMedia == true ? 1 : 0
        return "open=\(closingPeek ? 0 : 1) capturing=\(capturing) hold=\(hold) close=\(controls?.closeReadout() ?? "-")"
    }

    /// Back (⌘[, the menu): the page's own history only, as the strip's arrow; it never closes the window.
    func goBack() { back(by: .command) }

    /// A two-finger swipe back over the address bar: the page's own history, else the window closes, as in Arc (#495).
    func swipeBack() { back(by: .swipe) }

    private func back(by input: LittleWindowBack.Input) {
        guard let b = browser else { return }
        switch LittleWindowBack.step(pageCanGoBack: b.canGoBack, hasPage: hasPage, peek: isPeek,
                                     peekClosesOnBack: store.settings.peekClosesOnBack, by: input) {
        case .history: b.goBack()
        case .close: closeWindow()
        case .none: break
        }
    }

    /// The close a two-finger swipe back ends in when the page behind `view` is this window's and
    /// has nothing behind it (#495); nil otherwise (ChromiumHistorySwipe).
    func swipeBackClose(pageView view: NSView) -> (() -> Void)? {
        guard let b = browser, owns(pageView: view, of: b),
              LittleWindowBack.step(pageCanGoBack: false, hasPage: hasPage, peek: isPeek,
                                    peekClosesOnBack: store.settings.peekClosesOnBack) == .close else { return nil }
        return { [weak self] in self?.closeWindow() }
    }

    private func owns(pageView view: NSView, of b: CraBrowser) -> Bool {
        if view.isDescendant(of: b.containerView) { return true }
        guard let host = b.hostWindow else { return false }
        return view.window === host || (EmbeddedPages.pageViews(of: host)?.contains { view.isDescendant(of: $0) } ?? false)
    }

    /// ⌘W / Close Window: the same path as the close button. (performClose is
    /// skipped: it refuses to act while the standard buttons are dimmed.)
    func closeWindow() {
        guard let window, window.isVisible || isParked else { return }
        // Its page is being asked: the answer closes it or brings it back (#944).
        guard closeQuestion == nil else { return }
        // A Boost's editor beside it goes as it starts to close, as in Arc, not after the Peek's animation.
        BoostEditorController.shared.windowClosing(window)
        if isPeek, !closingPeek {
            if hasPage, !promoted, !closedForDownload, let parent = peekParent {
                closedPeekBefore = parent.closedPeek
                let now = store.clock.now
                parent.closedPeek = .init(url: currentURL, tabID: peekSourceTab, closedAt: now)
                // Its back and forward list, for ⇧⌘T (#2320). An Incognito page's is never kept.
                if let browser, browser.isCreated, !isIncognito {
                    PageEngines.readHistory(of: browser, at: { now }) { [weak parent] in parent?.closedPeek?.take($0, ofCloseAt: now) }
                }
            }
            // Out of sight (its window closing, ⌘Q to the menu bar): nothing to animate.
            if isParked {
                closingPeek = true
            } else {
                // As in Arc, the Peek closes first, and its page is asked once it's gone (#944).
                let asks = PeekCloseQuestion.asks(hasPage: hasPage, hasBrowser: browser != nil, parked: false)
                closePeekAnimated { [weak self] in
                    guard let self else { return }
                    if asks, self.askPageBeforeClosing() { return }
                    self.closeWindow()
                }
                return
            }
        }
        guard windowShouldClose(window) else { return }
        window.close()
    }

    /// The Peek is out of sight; its page's beforeunload runs, and "Leave site?" comes up when it wants to keep
    /// the user, as Arc's does (#944). Until it answers, nothing of the Peek takes a click or the keys.
    private func askPageBeforeClosing() -> Bool {
        guard let b = browser, let window else { return false }
        window.ignoresMouseEvents = true
        for w in pageWindows { w.ignoresMouseEvents = true }
        controls?.ignoresMouseEvents = true
        dim?.ignoresMouseEvents = true
        if let pw = peekParent?.window, NSApp.isActive, window.isKeyWindow { pw.makeKeyAndOrderFront(nil) }
        let ask = PageCloseAsk(browser: b) { [weak self] outcome in self?.pageAnswered(outcome) }
        closeQuestion = ask
        CraLog.note("peek close: asking the page")
        ask.start()
        return true
    }

    private func pageAnswered(_ outcome: PageCloseAsk.Outcome) {
        closeQuestion = nil
        if outcome != .stayed { closingPicture = nil }
        switch outcome {
        case .closed:
            // -browserDidClose: closes the window right after.
            CraLog.note("peek close: the page closed")
        case .forced:
            CraLog.note("peek close: the page never answered, closed without asking")
            closeWindow()
        case .stayed:
            CraLog.note("peek close: Cancel, the Peek comes back")
            peekComesBack()
        }
    }

    /// Cancel on "Leave site?": the Peek is back as if it never closed, its page as it was, growing out of the
    /// pointer as Arc's does (PeekCloseQuestion.returnSource), the page behind fading under it again.
    private func peekComesBack() {
        guard let window, let parent = peekParent, let pw = parent.window else { return }
        parent.closedPeek = closedPeekBefore
        closedPeekBefore = nil
        transition?.remove()
        transition = nil
        window.ignoresMouseEvents = false
        dim?.ignoresMouseEvents = false
        controls?.ignoresMouseEvents = false
        for w in pageWindows {
            w.ignoresMouseEvents = false
            w.alphaValue = 1
            // Hidden, not transparent, until the card lands (Chromium sets its page window's alpha back).
            w.contentView?.isHidden = true
        }
        window.alphaValue = 0
        controls?.alphaValue = 0
        window.setFrame(parent.peekFrame(), display: false)
        controls?.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
        shell.layoutSubtreeIfNeeded()
        closingPeek = false
        openingPeek = true
        if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
        if hasPage || isPopupHost { focusPage() }
        let pointer = pw.convertFromScreen(NSRect(origin: NSEvent.mouseLocation, size: .zero)).origin
        let source = PeekCloseQuestion.returnSource(pointer: pointer, area: pw.convertFromScreen(parent.peekArea()))
        let t = PeekTransition(over: pw, card: pw.convertFromScreen(window.frame),
                               cardImage: PeekTransition.picture(of: shell, page: closingPicture, pageRect: shell.page.frame),
                               column: controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                               columnImage: controls?.content.flatMap { PeekTransition.picture(of: $0) },
                               source: source)
        closingPicture = nil
        transition = t
        let peek = peekID
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) { [weak self, weak parent] in
            guard self?.closingPeek == false, self?.isParked != true else { return }
            parent?.showPeekVeil(for: peek)
        }
        landPeek(t)
    }
}
