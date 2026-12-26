import AppKit
import CraEngine
import SwiftUI

/// The window's NSWindowDelegate and its page's CraBrowserDelegate sides.
/// Split from LittleWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension LittleWindowController {
    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        // Before the page and its windows go: one of them may have the keyboard.
        handBackFocus()
        tooltipTimer?.invalidate(); hideTooltip()
        closeCapture()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        archivePage()
        if !promoted, let pendingHandoff = handoff {
            handoff = nil
            pendingHandoff.onCancel()
        }
        if let b = browser {
            b.endCaptureFreeze()
            b.containerView.isHidden = true
            // Its DevTools close with the page, an undocked window of theirs too.
            for w in pageWindows { sender.removeChildWindow(w); w.orderOut(nil) }
            b.close()  // -browserDidClose: drops the controller
        }
        return true
    }

    /// The green button (and Window ▸ Zoom) zooms the Little Window, as Little Arc's does, unless the browser window
    /// "Open in <space>" (⌘O) uses is in full screen: then it moves the page there, as Little Arc's does into a full-screen
    /// Arc window (LittleWindowGreenButton, #1849).
    func windowShouldZoom(_ sender: NSWindow, toFrame newFrame: NSRect) -> Bool {
        guard sender === window else { return true }
        let fullScreen = promoteTargetWindow()?.window?.styleMask.contains(.fullScreen) == true
        guard LittleWindowGreenButton.movesPage(hasPage: hasPage, isPeek: isPeek, browserWindowInFullScreen: fullScreen) else { return true }
        CraLog.note("little window: green button moves it into the full-screen browser window")
        DispatchQueue.main.async { [weak self] in self?.promote(to: nil) }
        return false
    }

    /// The browser window promote(to: nil) moves the page into, if there is one, found without making one or changing
    /// the window in use.
    private func promoteTargetWindow() -> MainWindowController? {
        if let alternate = refreshTarget() { return alternate }
        let space = state.targetSpaceID
        var seen = Set<UUID>()
        let normal = NSApp.orderedWindows.compactMap { w in app.mainWindows.first { $0.window === w } }
            .filter { !$0.isStandalone && seen.insert($0.windowID).inserted }
        let id = SpaceWindow.window(for: space, windows: normal.map { (id: $0.windowID, space: store.focusedSpaceID(window: $0.windowID)) },
                                    lastUsed: store.lastNormalWindowID)
        return normal.first { $0.windowID == id }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if sizeSettles != nil { rememberSize() }  // closed right after it was tiled
        fullScreenHost = nil  // closed in its video's full screen, macOS can still report it leaving: it stays closed
        handBackFocus()  // closes that skip windowShouldClose: the page's own window.close()
        browser?.endCaptureFreeze()
        closeCapture()
        downloadCard.close()
        stopBarLook()
        NotificationCenter.default.removeObserver(self, name: BrowserHeadersService.didChangeNotification, object: nil)
        madeLinkPreview?.close()
        dropPermissionRequests(.tabGone)
        commandBarGoesWithWindow()
        endPeek()
        // Every window still hanging on it goes, as a browser window's do (tearDown). The engine's page window is one
        // pageWindows misses (the page has no hostWindow there): a closed window kept it as a child, and when Chromium
        // later showed or let go of that page window, AppKit put its parent back on screen, a blank Little Window behind
        // the browser window that stayed for as long as Cra ran. One more for each Little Window or Peek closed that way.
        if let window {
            BoostEditorController.shared.windowClosing(window)
            for child in window.childWindows ?? [] {
                window.removeChildWindow(child)
                child.orderOut(nil)
            }
        }
        if browser == nil { app.removeLittleWindow(self) }
    }

    /// Arc's Little Arc closes back to the app it was opened over (#430). Left to AppKit, the
    /// keyboard goes to Cra's next window, which brings the browser window (and its Space) forward.
    /// The app comes forward before the window goes, so Cra is no longer in front by then.
    private func handBackFocus() {
        guard !handedBack, let window else { return }
        handedBack = true
        var key = NSApp.keyWindow
        while let parent = key?.parent { key = parent }
        // key != nil: with no key window and no popup, `key === popup` was nil === nil.
        let keyIsThis = key != nil && (key === window || key === commandPanel || key === popup)
        // A click on its close button while another app is in front closes it before AppKit makes Cra active (#659).
        let event = NSApp.currentEvent
        let clicked = event.map { ($0.type == .leftMouseUp || $0.type == .leftMouseDown) && $0.window === window } ?? false
        let close = LittleWindowClose(keyIsThisWindow: keyIsThis, craActive: NSApp.isActive,
                                      craFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                                      clickedInWindow: clicked)
        // Other Little Windows still open (#646): the front one takes the keyboard, as in Arc, and the app
        // the window was opened over comes back only after the last.
        let next = isPeek ? nil : frontLittleWindow()
        if LittleWindowReturn.nextTakesKeyboard(closingKeyWindow: close.closingKeyWindow, craActive: close.craActive, movedToTab: movedToTab,
                                                littleWindowsLeft: next != nil), let next {
            CraLog.note("Little Window closed: the next one takes the keyboard (#646)")
            next.takeKeyboard()
            return
        }
        guard let id = focusReturn.target(closingKeyWindow: close.closingKeyWindow, craActive: close.craActive, movedToTab: movedToTab,
                                          littleWindowsLeft: next != nil),
              let other = app.appToReturnTo(id) else { return }
        CraLog.note("Little Window closed: the app it was opened over comes forward (#430)")
        // Cra is still the active app for a moment, or about to become it (the close button clicked while that app
        // was in front): with this window gone, AppKit gave the keyboard to the browser window then, which came
        // forward on its display over the app in use there (#659). The hold has it until Cra lets go of the front.
        KeyboardHoldPanel.take(at: window.frame)
        NSApp.yieldActivation(to: other)
        other.activate(from: .current, options: [])
    }

    /// The front one of the other Little Windows open on this Space (not a Peek, not minimized), in the
    /// window server's order, front to back. One on another desktop isn't: it would switch macOS there (#738).
    private func frontLittleWindow() -> LittleWindowController? {
        let others = app.littleWindows.filter { other in
            guard other !== self, let w = other.window else { return false }
            return LittleWindowReturn.canTakeKeyboard(isPeek: other.isPeek, visible: w.isVisible, miniaturized: w.isMiniaturized,
                                                      onActiveSpace: w.isOnActiveSpace && !other.debugOnOtherDesktop)
        }
        guard !others.isEmpty else { return nil }
        let order = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
        return others.min { a, b in
            (a.window.flatMap { order.firstIndex(of: $0.windowNumber) } ?? .max) < (b.window.flatMap { order.firstIndex(of: $0.windowNumber) } ?? .max)
        }
    }

    /// Another Little Window closed while this one was next in front (#646): it comes forward with the keys.
    func takeKeyboard() {
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        if hasPage { focusPage() }
    }

    /// macOS puts a window leaving its own full screen on the desktop Space when it came from another window's
    /// full-screen Space, and ordering it in again doesn't move it. Ordered out and added again as a child of a
    /// browser window on screen, it goes to that window's Space and stays there once detached (#277). It brings that
    /// Space forward with the keyboard when Cra is in front or it had the keys (it or one of its child panels; a
    /// non-activating panel, the Little Window included, can be key without Cra in front); a page leaving full screen
    /// while another app is in front doesn't take that app's keyboard. While its full screen ends, Cra often has no
    /// key window at all, so the keys alone don't tell.
    private func rejoin(_ browserWindow: NSWindow) {
        guard let window else { return }
        guard browserWindow.isVisible, browserWindow.styleMask.contains(.fullScreen) else {
            CraLog.note("little rejoin: skipped, the browser window is \(browserWindow.isVisible ? "no longer full screen" : "hidden")")
            return
        }
        var key = NSApp.keyWindow
        while let parent = key?.parent { key = parent }
        let forward = NSApp.isActive || key === window
        let level = window.level  // a child takes its parent's level and keeps it once detached: Stay On Top stays
        window.orderOut(nil)
        if forward { browserWindow.orderFront(nil) }
        browserWindow.addChildWindow(window, ordered: .above)
        browserWindow.removeChildWindow(window)
        window.level = level
        if forward { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) }
        rejoinPage()
        CraLog.note("little rejoin: back over the browser window forward=\(forward ? 1 : 0) level=\(level.rawValue)")
    }

    /// Its page's full screen, taken while it sat over a full-screen browser window, ended: back over that window if
    /// it is still on screen in full screen (#277). Left with the green button or ⌃⌘F while a video was fullscreen:
    /// the page leaves too.
    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window else { return }
        if !isPeek { window.collectionBehavior.remove(.fullScreenPrimary) }
        if let browserWindow = fullScreenHost {
            fullScreenHost = nil
            rejoin(browserWindow)
        }
        guard pageFullscreen else { return }
        pageFullscreen = false
        syncFloatingBar()
        browser?.exitFullscreen()
    }

    func windowDidResize(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window, !window.styleMask.contains(.fullScreen) else { return }
        if commandBar.isOpen { positionCommandPanel() }
        if popup != nil { closePopup() }
        // A toast that stays (the slow-response notice) keeps to the top right.
        if let content = window.contentView { toast.follow(page: content.convert(content.bounds, to: nil), in: window) }
        guard !window.inLiveResize else { return }
        // A window manager, macOS' tiling or the green button: once the size has stopped changing (#2430).
        sizeSettles?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.rememberSize() } }
        sizeSettles = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        rememberSize()
    }

    /// The size the window has now is Cra's own: not one to remember.
    func notePlacedSize() {
        placedSize = window?.frame.size
        placedDisplays = NSScreen.screens.map(\.frame)
    }

    /// The next Little Window opens at the size the person gave this one, however they gave it.
    func rememberSize() {
        sizeSettles?.cancel()
        sizeSettles = nil
        guard !isPeek, !isCard, !pageFullscreen, let window, let placedSize, !window.styleMask.contains(.fullScreen) else { return }
        let size = window.frame.size
        let displaysChanged = NSScreen.screens.map(\.frame) != placedDisplays
        if LittleWindowPlacement.remembers(size, placed: placedSize, displaysChanged: displaysChanged) {
            store.prefs.littleWindowSize = NSStringFromSize(size)
        }
        notePlacedSize()
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        browser?.probeBackgroundColor()
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if commandBar.isOpen { positionCommandPanel() }
        if popup != nil { closePopup() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // Back from another app or window: the page is looked at again, at most every 10 s (#848).
        if Date().timeIntervalSince(pageCheckedOnKey) > 10 {
            pageCheckedOnKey = Date()
            checkPageDraws("became key")
        }
        if commandBarWaitsOnItsDesktop { DispatchQueue.main.async { [weak self] in self?.commandBarCraCameBack() } }
        guard let host = browser?.hostWindow else { return }
        ChromiumPageFocus.focus(host)
    }

    /// Cra came forward: on a desktop the window stops being a non-activating panel (LittleWindowActivation, #581).
    /// Picked in Mission Control or App Exposé, Cra comes forward as the pick lands, a moment before Mission Control
    /// hands the screen back: the WindowServer then sees an ordinary window of Cra's on that desktop and leaves Cra in
    /// front, also with the browser window on another desktop. Over another app's full screen it stays one (#186).
    func settleActivation() {
        guard let window, !isPeek, window.isVisible, window.styleMask.contains(.nonactivatingPanel),
              !window.styleMask.contains(.fullScreen) else { return }
        let space = WindowSpaces.space(of: window)
        guard !LittleWindowActivation.staysNonActivating(on: space) else { return }
        (window as? LittleWindow)?.becomeActivating()
        CraLog.note("little window: an ordinary panel on its \(space)")
    }

    func windowDidResignKey(_ notification: Notification) {
        let w = notification.object as? NSWindow
        if w === window, let host = browser?.hostWindow { ChromiumPageFocus.blur(host) }
        if let panel = extensionsPanel, w === panel {
            // A click elsewhere closes it; a right-click's menu over it keeps it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.extensionsPanel === panel, !panel.isKeyWindow, !self.extensionMenuOpen else { return }
                self.closeExtensions(refocus: false)
                self.extensionsLostKeysAt = ProcessInfo.processInfo.systemUptime
            }
            return
        }
        if w === popup {
            DispatchQueue.main.async { [weak self] in
                guard let self, let p = self.popup, !p.isKeyWindow else { return }
                let ours = NSApp.keyWindow.map { $0 === self.window?.drawnIn || $0 === p || $0.hangs(on: self.window) } ?? false
                self.closePopup()
                self.popupClosedByFocusLoss = !ours
            }
            return
        }
        guard w === commandPanel, commandBar.isOpen else { return }
        if isCard {
            // A click on the card below a shrunk bar keeps it; another window or app closes it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                // Another app's panel over Cra (a clipboard history, #2793) keeps the keys, and the card is there to paste into.
                if NSApp.otherAppsPanelHasKeys { return }
                if NSApp.isActive, NSApp.keyWindow === self.window { self.commandPanel.makeKeyAndOrderFront(nil); return }
                if NSApp.keyWindow === self.commandPanel { return }
                // A test copy runs behind other apps (CRA_TEST_BACKGROUND): it never has the focus to lose.
                // Not from another app, though (⌘Tab away right after ⌘T, #1427): it keeps the keys, and the bar closes.
                if HitchMonitor.background || CommandBarClosing.takesKeysBack(secondsOpen: Date().timeIntervalSince(self.commandBarOpenedAt),
                                                                               byClick: false, craActive: NSApp.isActive) {
                    self.commandPanel.makeKeyAndOrderFront(nil)
                    return
                }
                self.commandBar.close()
            }
            return
        }
        // While opening it takes the keys back, not from a click (#807): a click closes it.
        let click = NSApp.currentEvent.map { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains($0.type) && $0.window !== commandPanel } ?? false
        let open = Date().timeIntervalSince(commandBarOpenedAt)
        if CommandBarClosing.takesKeysBack(secondsOpen: open, byClick: click) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                // Another app took them (⌘Tab away right after ⌘T): they stay there (#1427).
                guard CommandBarClosing.takesKeysBack(secondsOpen: open, byClick: click, craActive: NSApp.isActive,
                                                      otherAppsPanel: NSApp.otherAppsPanelHasKeys) else {
                    self.commandBarLostTheKeys()
                    return
                }
                self.commandPanel.makeKeyAndOrderFront(nil)
            }
            return
        }
        commandBarLostTheKeys()
    }

    // MARK: CraBrowserDelegate

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {
        state.title = title
        window?.title = title.isEmpty ? L10n.tr("Little Window") : title
    }

    func browser(_ browser: CraBrowser, didChangeSoundPlaying playing: Bool) {
        if browser === self.browser { soundPlaying = playing }
    }

    func browser(_ browser: CraBrowser, didChangeURL url: String) {
        if browser === self.browser {
            SelectionTranslator.shared.dismiss(ifOwnedBy: browser.containerView)
            finder.addressChanged()
            if handoff != nil {
                updateHandoffURL(url)
            }
        }
        if url.hasPrefix("data:text/html;base64,") { return }
        // Another page closes the find bar, as in a tab and in Arc; a reload doesn't (#2149).
        if browser === self.browser, FindAfterLoad.closesBar(leaving: state.url, for: url) { finder.hide() }
        pageStyle.addressChanged(to: url, in: browser, settings: pageStyleSettings)
        state.url = url == "about:blank" ? "" : url
        peekParent?.syncPeekAddress()
        // The badge on the tab it came from shows the page it's on now, as Arc's (#1767).
        if browser === self.browser, let parent = peekParent, let tab = peekSourceTab, let badge = parent.sidebarUI.peekBadges[tab] {
            let key = PeekBadgeIcon.key(afterGoingTo: url, current: badge.iconKey)
            if key != badge.iconKey { parent.sidebarUI.peekBadges[tab] = .init(iconKey: key) }
        }
        // The card's blank page went somewhere by itself: show it.
        if isCard, hasPage { expandCard() }
    }

    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        if !loading { browser.mainDocumentFinished() }
        let showsLoading = browser.showsPageLoading
        if showsLoading, !state.isLoading, browser === self.browser { finder.pageChanged() }
        state.isLoading = showsLoading
        state.canGoBack = canGoBack
        state.canGoForward = canGoForward
        if !loading { state.progress = 0 }
        // A loaded page can be asked about (Ask on Page in a Peek, #1097).
        if !loading, browser === self.browser { finder.pageUpdated() }
        peekParent?.syncPeekAddress()
        // Peek's bar takes the page's colour as the main window's does (#629): its top-right corner, once per page.
        if !loading, browser === self.browser, browser.hasCommittedLoad, !stripColor.isRead {
            let page = stripColor.page
            ToolbarSampler.sample(browser, background: { [weak self] in self?.pageBackground }) { [weak self, weak browser] hex in
                guard let self, let hex, let browser, browser === self.browser, !browser.isLoading else { return }
                self.stripColor.sampled(hex, page: page)
                self.state.themeColor = self.stripColor.hex
            }
        }
        syncAwaitsFirstResponse(browser)
    }

    func browser(_ browser: CraBrowser, didChangeCommittedLoad committed: Bool) {
        if !committed {
            browser.endCaptureFreeze()
            browser.mainDocumentStarted()
            pageStyle.loadStarted()
            state.isLoading = browser.showsPageLoading
            peekParent?.syncPeekAddress()
        }
        if committed {
            browser.mainDocumentCommitted()
            if browser === self.browser { stripColor.committed() }
            pageStyle.committed(browser, settings: pageStyleSettings)
            let otherKey = NSApp.keyWindow.map { $0 !== window && !EmbeddedPages.isHost($0) } ?? false
            if browser === self.browser, heldFocus.waits,
               heldFocus.committed(stillFocused: true, keysElsewhere: otherKey || commandBar.isOpen || finder.barHasKeys) {
                browser.setFocused(true)
            }
        }
        if committed { AppLinkPrompt.pageLoaded(browser) }
        syncAwaitsFirstResponse(browser)
    }

    /// Whether the page still waits for its first response (the address bar holds back its insecure mark until then).
    /// `reporting`: the page whose event this is; its first one comes while it is still being made, before `browser`
    /// is set.
    private func syncAwaitsFirstResponse(_ reporting: CraBrowser? = nil) {
        let browser = reporting ?? self.browser
        let waiting = browser.map { $0.isLoading && !$0.hasCommittedLoad } ?? false
        if state.awaitsFirstResponse != waiting { state.awaitsFirstResponse = waiting }
    }

    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) { state.progress = progress }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        browser.mainDocumentFinished()
        if openingPeek, browser === self.browser { refreshOpeningPeek() }
        app.watchVerificationFields(in: browser)
        state.isLoading = browser.showsPageLoading
        peekParent?.syncPeekAddress()
        guard !isIncognito else { return }
        BrowserManager.watchDeletedPages(browser, store: store)
        store.recordVisit(url: url, title: title, profile: state.profileID)
    }

    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {
        favicon = image
        // Its section's and its host's, as a tab's (#909): the badge on the tab it came from reads the section's.
        if let key = FaviconKey.sectionKey(for: browser.currentURL) {
            app.favicons.store(image, forKeys: Array(FaviconKey.chain(of: key).reversed()), persist: !isIncognito)
        }
    }

    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {
        stripColor.sampled(hex)
        state.themeColor = stripColor.hex
    }
    /// The page window trails the shell during a fast resize; the gap shows the page's colour
    /// (Arc's canvas while a new page has none yet).
    func browser(_ browser: CraBrowser, didReportBackgroundColor hex: String) {
        browser.pageReportedBackground(hex)
        if browser === self.browser {
            pageBackground = hex
            stripColor.background(hex)
            if state.themeColor != stripColor.hex { state.themeColor = stripColor.hex }
        }
        shell.page.layer?.backgroundColor = (hex.isEmpty ? CraBrowser.pageCanvasColor : NSColor(Color(hex: hex))).cgColor
    }
    /// The link under the pointer: the link preview, as a browser window's tab shows it (#1771). Not while a Peek waits out
    /// of sight or closes.
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {
        guard browser === self.browser else { return }
        let link = isParked || closingPeek ? "" : message
        if link.isEmpty { madeLinkPreview?.show("") } else { linkPreview.show(link) }
    }
}
