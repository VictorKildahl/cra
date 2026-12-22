import AppKit
import CraEngine
import SwiftUI

/// DevTools beside or over the window's page.
/// Split from LittleWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension LittleWindowController {
    // MARK: DevTools

    /// ⌥⌘I, ⌥⌘J, ⌥⌘C and their menu items on this window's page, as BrowserManager.runDevTools
    /// has them for a tab: ⌥⌘I closes DevTools that are open.
    func runDevTools(_ command: DevToolsToggle.Command) {
        guard let b = browser else { return }
        // WebKit's inspector (a DRM service's page) reports nothing back: it is only ever asked to show.
        guard !(b is WebKitBrowser) else {
            b.showDevTools()
            return
        }
        let open = devTools.state == .open
        let (effect, frontend) = devTools.run(command)
        // A press made while DevTools close is done when they reopen (DevToolsToggle.didClose),
        // one made while they open once the frontend is up.
        let (engineAction, now) = devToolsCalls.command(frontend, shows: effect == .show || effect == .frontend, frontendUp: open)
        b.devToolsAction = engineAction
        perform(effect)
        take(now)
    }

    /// Runs a DevToolsFrontendCalls step in the page's frontend.
    private func take(_ step: DevToolsFrontendCalls.Step) {
        if let script = step.script { browser?.executeJavaScript(script, inDevTools: true) }
        if step.takesKeys, let window, let dev = devToolsView?.window { EmbeddedDevTools.giveKeys(to: dev, in: window) }
    }

    private func perform(_ effect: DevToolsToggle.Effect) {
        switch effect {
        case .show: browser?.showDevTools()
        case .close: browser?.closeDevTools()
        case .frontend: browser?.applyDevToolsAction()
        case .none: break
        }
    }

    /// Asked before Chrome makes DevTools; the engine doesn't use the answer, and the frontend docks once made (below).
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }

    /// Chromium made the DevTools window: 10 pt square in the top left corner of the primary
    /// display, where it stayed for a Little Window and a Peek (#348). It docks over the page
    /// area, as in the browser window.
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {
        guard browser === self.browser else { return }
        devToolsView = view
        devToolsDocked = true
        devToolsPlaceholder = nil
        devTools.didOpen()
        syncFloatingBar()
        syncDevToolsWindow()
        BoostEditorController.shared.devToolsChanged()
    }

    func browserDidCloseDevTools(_ browser: CraBrowser) {
        guard browser === self.browser else { return }
        clearDevTools()
        layoutPageWindows()
        perform(devTools.didClose())
        BoostEditorController.shared.devToolsChanged()
    }

    /// The docked frontend placed the page (also streamed while its splitter is dragged).
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {
        // Undocked frontends still report bounds (device mode); only setIsDocked changes the dock state.
        guard browser === self.browser, devToolsDocked, let dev = devToolsView?.window else { return }
        // The frontend's size: the card area it fills on the engine (EmbeddedDevTools), else its window's.
        let embedded = EmbeddedDevTools.holder(of: dev).flatMap { $0.superview != nil ? $0 : nil }
        let size = embedded?.bounds.size ?? dev.contentView?.bounds.size ?? NSSize(width: bounds.maxX, height: bounds.maxY)
        devToolsPlaceholder = DevToolsPlaceholder(bounds: bounds, frontendSize: size)
        layoutPageWindows()
    }

    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {
        guard browser === self.browser else { return }
        if !docked { devToolsPlaceholder = nil }
        guard devToolsDocked != docked else { return }
        devToolsDocked = docked
        syncDevToolsWindow()
    }

    func browser(_ browser: CraBrowser, devToolsShowsPanel panel: String) {
        guard browser === self.browser else { return }
        let first = devTools.panel == nil
        devTools.didShowPanel(panel)
        // A closing frontend's report is dropped (DevToolsToggle.didShowPanel).
        guard devTools.state == .open || devTools.state == .opening else { return }
        take(devToolsCalls.frontendShowsPanel(first: first))
    }

    func browserDevToolsWantsKeys(_ browser: CraBrowser) {
        if browser === self.browser { take(.init(takesKeys: true)) }
    }

    /// Hangs the DevTools window on this one over the page area, under the page's own window, or,
    /// once the frontend's "Undock into separate window" is picked, lets it go as a window of its own.
    private func syncDevToolsWindow() {
        guard let window, let dev = devToolsView?.window else { layoutPageWindows(); return }
        if EmbeddedDevTools.applies(to: browser) {
            // Docked, layoutPageWindows takes the frontend into the card; undocked it goes back to its window.
            if devToolsDocked {
                layoutPageWindows()
            } else {
                EmbeddedDevTools.restore(dev)
                layoutPageWindows()
                if !dev.styleMask.contains(.titled) {
                    DevToolsWindowChrome.undock(dev, over: window, pageURL: currentURL)
                    dev.makeKeyAndOrderFront(nil)
                } else if !dev.isVisible {
                    dev.orderFront(nil)
                }
            }
            return
        }
        if !devToolsDocked {
            guard dev.hangs(on: window) else { return }
            window.removeChildWindow(dev)
            dev.contentView?.isHidden = false
            dev.alphaValue = 1
            dev.ignoresMouseEvents = false
            DevToolsWindowChrome.undock(dev, over: window, pageURL: currentURL)
            browser?.executeJavaScript(DevToolsWindowChrome.titleBarInsetScript(for: dev), inDevTools: true)
            layoutPageWindows()
            dev.makeKeyAndOrderFront(nil)
            return
        }
        if !dev.hangs(on: window) {
            DevToolsWindowChrome.dock(dev)
            // As the page's window: out of sight while a Peek opens or waits on its tab.
            if openingPeek || isParked || isCard { dev.contentView?.isHidden = true }
            dev.ignoresMouseEvents = isParked || isCard
            window.addChildWindow(dev, ordered: .above)
            browser?.executeJavaScript(DevToolsWindowChrome.titleBarInsetScript(for: nil), inDevTools: true)
            dev.orderFront(nil)
            // Child windows ignore orderWindow:relativeTo:; re-adding a child puts it above its
            // siblings. The page's window goes over DevTools, the command bar over both.
            if let host = browser?.hostWindow, host.hangs(on: window) {
                window.removeChildWindow(host)
                window.addChildWindow(host, ordered: .above)
                host.orderFront(nil)
            }
            if commandPanel.hangs(on: window) { window.removeChildWindow(commandPanel); window.addChildWindow(commandPanel, ordered: .above) }
            installDevToolsClickMonitor()
        }
        layoutPageWindows()
        rejoinPage()
    }

    /// The page leaves for a tab, or another takes its place: its DevTools close, as a tab's do
    /// when its page moves to another window (BrowserManager.release).
    func endDevTools(of b: CraBrowser) {
        if let dev = devToolsView?.window, dev.hangs(on: window) {
            window?.removeChildWindow(dev)
            dev.orderOut(nil)
        }
        if b.hasDevTools { b.closeDevTools() }
        clearDevTools()
        devTools = DevToolsToggle()
        layoutPageWindows()
    }

    private func clearDevTools() {
        defer { syncFloatingBar() }
        if let dev = devToolsView?.window { EmbeddedDevTools.park(dev) }
        devToolsView = nil
        devToolsPlaceholder = nil
        devToolsDocked = true
        if let monitor = devToolsClickMonitor { NSEvent.removeMonitor(monitor) }
        devToolsClickMonitor = nil
    }

    /// The page and its DevTools are separate Chromium windows, and Chromium drops a click on a
    /// window that isn't key. In Chrome they share one window, so going from one to the other
    /// never costs a click: the one clicked becomes key first, while focus is already in this
    /// window (as MainWindowController.installChildClickMonitor does for a pane).
    private func installDevToolsClickMonitor() {
        guard devToolsClickMonitor == nil else { return }
        devToolsClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let window = self.window, let target = event.window,
                  self.pageWindows.contains(where: { $0 === target }),
                  !target.isKeyWindow, target.canBecomeKey, NSApp.isActive,
                  let key = NSApp.keyWindow, key === window.drawnIn || key.hangs(on: window) else { return event }
            target.makeKey()
            return event
        }
    }
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        // Escape leaves the page's element fullscreen, as in the main window (not under the page's keyboard lock).
        if pageFullscreen, event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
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
        // Esc (Arc's Exit, or the keys the user gave it, #1512) in a Peek goes to the page first; after one the page kept,
        // the next is Cra's and closes (#520).
        if isPeek, !closingPeek, app.bindings.isExit(event) {
            if escapes.beforePage(at: event.timestamp, holding: closeHold, isRepeat: event.isARepeat) {
                CraLog.note("peek: Esc closes before the page (\(closeHold == nil ? "the page kept the last one" : "Close asked"))")
                attemptPeekClose(.escape(prefersConfirmation: false))
                return true
            }
            if !event.isARepeat { watchEscape(pressedAt: event.timestamp) }
        }
        // An extension's shortcut comes before the Peek's page, as before a tab's (#744): ⌘ keys reach Cra only here, so
        // one set for "Activate the extension" went to the page and its popup never opened where a tab's opens (#2130).
        if isPeek, app.runExtensionCommandBeforePage(event) { return true }
        return app.handleReservedKey(event)
    }

    /// An Esc the page keeps (Gmail cancels every one) turns Close into Arc's Confirm pill, so the
    /// next Esc closes the Peek however the page treats it (#520).
    private func watchEscape(pressedAt: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PeekEscapePresses.answerTime) { [weak self] in
            guard let self, !self.closingPeek, self.escapes.pageKept(pressedAt: pressedAt, holding: self.closeHold) else { return }
            CraLog.note("peek: the page kept Esc, Close asks")
            self.attemptPeekClose(.escape(prefersConfirmation: true))
        }
    }
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        // Arc's "Exit the current context": Escape the page didn't use closes a Peek.
        if isPeek, event.type == .keyDown, app.bindings.isExit(event) {
            escapes.pageLeft()
            // A second Esc may have closed it before the page handed this one back.
            if !closingPeek { attemptPeekClose(.escape(prefersConfirmation: false)) }
            return true
        }
        // A Cra shortcut the page left alone runs here, as it does from the browser window: the menu bar took ⌘S
        // without running Hide Sidebar while a Peek had the page and Cra no key window, so a Use Both or Prefer
        // Websites ⌘S did nothing in a Peek (#2135). Keys that are only menu items (⌘C, ⌘V) still go to the menu.
        if event.type == .keyDown, let action = app.bindings.action(for: event) {
            app.perform(action.id)
            return true
        }
        return app.handleUnhandledKey(event)
    }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {
        (peekParent ?? app.main).browserManager(download: download)
        // Little Arc's card over the page (#1928). A Peek closes for a link that only downloads (below).
        if !isPeek { downloadCard.report(download) }
        // A link that only downloads: its Peek, blank, closes as the download starts, as Arc's does (#1756).
        guard PeekDownload.closesPeek(isPeek: isPeek, closing: closingPeek, pageCommitted: browser.hasCommittedLoad) else { return }
        CraLog.note("peek: its link only downloads, the blank Peek closes (#1756)")
        closedForDownload = true
        // The browser window's page takes the keys back first: once the Peek's page is gone, the engine reports the
        // download to the profile's page used last (bridge.mm DownloadPage), and the Peek's page held the keys, so its
        // progress, finish or cancel reached nobody and quitting asked about a download long over.
        peekParent?.currentBrowser?.setFocused(true)
        closeWindow()
    }

    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) {
        // The main window's card, in the page's top left corner as in a Little Arc (#371). A quiet
        // notification deny here would save a block for the site that its tabs then hit too (#137).
        let card = PermissionPopover(title: PermissionPrompt.message(origin: origin, kinds: kinds),
                                     actions: [DialogAction(L10n.tr("Allow")), DialogAction(L10n.tr("Not Now"), role: .cancel)])
        guard window != nil else { completion(false); return }
        let page = shell.page
        permissionCards.append(card)
        card.present(relativeTo: page.bounds, of: page) { [weak self, weak card] resp in
            self?.permissionCards.removeAll { $0 === card }
            completion(resp == .alertFirstButtonReturn)
        }
    }

    /// Chromium's extension install prompt for this window's page (#998): Cra's sheet over this window, as over a main one.
    func browser(_ browser: CraBrowser, asksExtensionInstall prompt: [String: Any], icon: NSImage?, acceptDelay: TimeInterval,
                 completion: @escaping (Bool) -> Void) -> (() -> Void)? {
        guard let window else { return nil }
        return app.askExtensionInstall(prompt, icon: icon, over: window, acceptDelay: acceptDelay, answer: completion)
    }

    /// Chromium's "Save password?" for this window's page (#1513): Arc's sheet over this window, as over a main one.
    func browser(_ browser: CraBrowser, asksPasswordSave prompt: [String: Any],
                 completion: @escaping (Int) -> Void) -> (() -> Void)? {
        guard let window else { return nil }
        return app.askPasswordSave(prompt, over: window) { completion($0.rawValue) }
    }

    func browserDidReceiveFocus(_ browser: CraBrowser) {
        guard self.browser === browser, !isParked, !isCard, window?.isVisible == true,
              let host = browser.hostWindow else { return }
        ChromiumPageFocus.focus(host)
    }

    func browserDidClose(_ browser: CraBrowser) {
        browser.containerView.removeFromSuperview()
        guard self.browser === browser else { return }
        // Leave on "Leave site?", or a page with nothing to ask (#944): the window goes with it below.
        closeQuestion?.pageClosed()
        self.browser = nil
        clearDevTools()
        if let pendingHandoff = handoff {
            handoff = nil
            pendingHandoff.onCancel()
        }
        if let window, window.isVisible {
            // The page closed itself (window.close()); the window goes with it.
            archivePage()
            window.close()
        }
        app.removeLittleWindow(self)
    }
}
