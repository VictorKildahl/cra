import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The window's NSWindowDelegate side: resizing, full screen, being covered, closing, putting away and bringing back.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // Arc's Spaces page keeps the page its 56 pt while the window resizes; in a window
        // narrower than Arc allows, the other pages give way to the page too (LibraryWidth).
        if let page = sidebarUI.libraryPage, sidebarUI.libraryReveal == nil, libraryWidth(page) != shell.sidebarWidth {
            shell.sidebarWidth = libraryWidth(page)
            if page != .spaces { CraLog.note("library is \(Int(shell.sidebarWidth)) pt wide in a \(Int(window?.frame.width ?? 0)) pt window") }
        }
        shell.needsLayout = true
        browsers.layoutVisible()
        drawnShadow?.fit()
        if commandBar.isOpen { positionCommandPanel() }
        floatingSidebar?.reposition()
        for p in peeks { p.repositionPeek() }
        DispatchQueue.main.async { [weak self] in self?.followResize() }
        saveFrame()
    }

    /// After a resize: the page behind a Peek shrinks around its new centre, and a toast that stays (the protected media
    /// one, the slow-response notice) follows the page's corner. cra://debug?toastFrame=…&resizeFirst= runs it in the
    /// resize's own turn.
    func followResize() {
        guard let window else { return }
        // The hop from windowDidResize does not wait for AppKit's layout, and the page's frame is set only when its card
        // is laid out (PaneCardView.layout): a toast placed on the frame from before the resize stayed there.
        shell.layoutSubtreeIfNeeded()
        if peekVeil.isOn { applyPeekVeil(animated: false) }
        toast.follow(page: shell.webContainer.convert(shell.webContainer.bounds, to: nil), in: window)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // The area under the pages shows while they catch up; make sure it has their current colour.
        for id in browsers.visibleTabIDs { browsers.runtime(for: id)?.browser.probeBackgroundColor() }
        // The system's shadow follows every frame of the drag; the drawn one would trail it by one.
        refreshShadow()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        refreshShadow()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // A screen of another scale: the drawn shadow's image at the new one.
        refreshShadow()
    }

    func windowDidMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if commandBar.isOpen { positionCommandPanel() }
        floatingSidebar?.reposition()
        // A Peek's own windows move with this one; drawn in it, only their frames need to know.
        if PeekInWindowHost.isOn {
            if let by = findPanel?.followWindow() { lastFindPage = lastFindPage?.offsetBy(dx: by.x, dy: by.y) }
            for p in peeks { p.repositionPeek(); p.finder.refit() }
        }
        // The drawn shadow isn't attached to the window (#1693): it follows. During a drag it is, and AppKit moves it.
        drawnShadow?.fit()
        saveFrame()
        // Moved while not key: AeroSpace parks the window of a workspace it leaves, or puts it back, with no change of key
        // when Cra wasn't the window in use there.
        if let window, !window.isKeyWindow {
            if browsers.windowCovered { comeHomeIfBackInSight() } else { startCoverageRecheck() }
        }
    }

    /// The user starts dragging the window (also a drag Cra starts with performDrag): its drawn shadow is attached for the
    /// drag, so it moves in the same frame (#1693).
    func windowWillMove(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        drawnShadow?.dragBegan()
    }

    /// The drawn shadow isn't attached to the window, so it doesn't go to the Dock with it by itself (#1693). The system's
    /// takes over until the window is back (#2673).
    func windowWillMiniaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        dockTrip.willMinimize()
        refreshShadow()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        let back = CACurrentMediaTime()
        dockTrip.didDeminimize(at: back)
        refreshShadow()
        DispatchQueue.main.asyncAfter(deadline: .now() + WindowDockTrip.settle + 0.02) { [weak self] in
            guard let self, !isTornDown, !dockTrip.inDock(at: CACurrentMediaTime()) else { return }
            refreshShadow()
            CraLog.note(String(format: "window shadow: %.2f s after the Dock, drawn=%@", CACurrentMediaTime() - back,
                               drawnShadow?.isShown == true ? "yes" : "no"))
        }
        agentGlow?.look()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        coverageRecheckWork?.cancel()
        coverageRecheckWork = nil
        // A transition AppKit never finished or never announced leaves the layout wrong until here.
        updateFullscreenLayout(.becameKey)
        if let host = browsers.visibleRuntime?.hostWindow { ChromiumPageFocus.focus(host) }
        refreshMaterialActive()
        drawnShadow?.place()
        raiseOverlayPanelsIfBack()
        // Cra came forward for a press on Picture in Picture's window only (#741): this window is still behind the app in
        // use, and an automatic Picture in Picture's video stays out.
        if !PictureInPictureChrome.shared.isInFrontForWindow {
            leaving = nil
            browsers.windowVisibilityChanged(covered: false)
        }
        lookAtWindowsUsedThrough()
        reclaimPages()
        // Cra's first window: its home page's search opens once the window is in use.
        startHomeSearch()
        // Back on its desktop, a bar that waited there takes the keys (#1930), once AppKit is done handing them out.
        if commandBarWaitsOnItsDesktop { DispatchQueue.main.async { [weak self] in self?.commandBarCraCameBack() } }
    }

    func windowDidBecomeMain(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        reclaimPages()
    }

    /// Back in this window: pages that moved to another window come back (Arc's untargeted
    /// reparenting). After AppDelegate has made this the active window.
    /// This window shows the tab's blurred stand-in while another window holds its page.
    func isShowingElsewhere(_ tabID: UUID) -> Bool {
        !isTornDown && shell.paneCards.contains { $0.tabID == tabID && $0.showsElsewhere }
    }

    /// A page handed over by a window that is closing.
    func takePage(_ rt: TabRuntime) {
        browsers.adopt(rt)
        refresh()
    }

    private func reclaimPages() {
        guard shell.paneCards.contains(where: \.showsElsewhere) else { return }
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func windowDidResignKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            browsers.clearLinkStatus()
            if let host = browsers.visibleRuntime?.hostWindow { ChromiumPageFocus.blur(host) }
            drawnShadow?.place()
            leaveIfCovered()
            startCoverageRecheck()
        }
        guard let panel = commandPanelIfLoaded, (notification.object as? NSWindow) === panel, commandBar.isOpen else { return }
        // A page made behind the bar takes the keys while it opens: it takes them back. A click took them
        // (#807): that closes it, however soon after ⌘T.
        let click = NSApp.currentEvent.map { [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains($0.type) && !commandPanel.owns($0) } ?? false
        let open = Date().timeIntervalSince(commandBarOpenedAt)
        CraLog.note(String(format: "command bar lost the keys %.2f s after opening%@%@ (key window: %@)", open, click ? " to a click" : "",
                           NSApp.isActive ? "" : ", Cra not active", NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none"))
        if CommandBarClosing.takesKeysBack(secondsOpen: open, byClick: click) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandBar.isOpen else { return }
                // ⌘T, then ⌘Tab away: by now Cra isn't the active app, and the other app keeps the keys. The
                // non-activating panel would take them from it, and what's typed there went into the bar (#1427).
                guard CommandBarClosing.takesKeysBack(secondsOpen: open, byClick: click, craActive: NSApp.isActive,
                                                      otherAppsPanel: NSApp.otherAppsPanelHasKeys) else {
                    CraLog.note("command bar: another app took the keys as it opened; it waits for Cra")
                    self.commandBarLostTheKeys()
                    return
                }
                self.commandPanel.makeKeyAndOrderFront(nil)
            }
            return
        }
        commandBarLostTheKeys()
    }

    private static let macOSNeedsCustomEntry = FullScreenEntry.needsCustomTransition(
        macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    /// Scenarios on macOS 26: ⌘N's window goes into full screen as on macOS 27 (cra://debug?customFullScreenEntry=1).
    static var customEntryForTests = false
    private static var usesCustomEntry: Bool { macOSNeedsCustomEntry || customEntryForTests }

    // A retry, a restored window and a page going full screen keep AppKit's transition.
    private var opensBarDuringEntry: Bool { Self.usesCustomEntry && afterFullScreen != nil }

    // Once the bar opens, its callback is gone but the Space can still be sliding in.
    var acceptsEarlyTyping: Bool { Self.usesCustomEntry && fullScreenEntry.entering && fullScreenTransitioning }

    func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? {
        guard opensBarDuringEntry, window === self.window, !window.isVisible else { return nil }
        return [window]
    }

    func window(_ window: NSWindow, startCustomAnimationToEnterFullScreenOn screen: NSScreen, withDuration duration: TimeInterval) {
        if !FullScreenEntry.fills(window: window.frame, screen: screen.frame, topInset: screen.safeAreaInsets.top) {
            window.setFrame(newWindowFrame(on: screen), display: true)
        }
    }

    // AppKit leaves the strip around a camera housing out of full screen. Match the window we came from
    // so the new one doesn't shrink by the height of that strip when the slide ends.
    private func newWindowFrame(on screen: NSScreen) -> NSRect {
        for controller in app.mainWindows where controller !== self {
            guard let source = controller.window, source.screen == screen, source.styleMask.contains(.fullScreen),
                  FullScreenEntry.fills(window: source.frame, screen: screen.frame, topInset: screen.safeAreaInsets.top) else { continue }
            return source.frame
        }
        return screen.frame
    }

    // The sidebar header's toggle moves into the traffic lights' place while they are gone (Arc).
    func windowWillEnterFullScreen(_ notification: Notification) {
        CraLog.note("full screen: entering")
        fullScreenTransitioning = true
        enteringFullScreen = true
        updateFullscreenLayout(.willEnter)
        (window as? CraWindow)?.fullScreenChanged()
        refreshShadow()
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        toast.windowWillLeaveFullScreen()
        // The Safari engine notice goes the same way, untold: it comes again on the next visit.
        if engineNotice.isShown { dropEngineNotice() }
        // Whether a toast is still over the window as macOS starts drawing its way out (#1398).
        CraLog.note("full screen: leaving, toast \(toast.isShown ? "shown" : "none")")
        fullScreenTransitioning = true
        updateFullscreenLayout(.willExit)
        updateTitleBarFill()
        (window as? CraWindow)?.fullScreenWillExit()
        refreshShadow()
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        // Whether the window took its screen: on macOS 27 a new window from a full-screen one can land window-sized
        // in a black full-screen Space (#1289, #1318), which this line shows in a diagnostics export.
        if let w = window {
            let screen = w.screen?.frame ?? .zero
            let fills = FullScreenEntry.fills(window: w.frame, screen: screen, topInset: w.screen?.safeAreaInsets.top ?? 0)
            CraLog.note(String(format: "full screen: in, window %.0fx%.0f on a %.0fx%.0f screen (%@)", w.frame.width, w.frame.height,
                               screen.width, screen.height, fills ? "fills it" : "doesn't fill it"))
            // Whether macOS still shows the title bar a moment later (#1394: on macOS 15 a launch into full screen left
            // the lights over the sidebar's toggle until the pointer went to the top). Only the pointer up there shows it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, let w = self.window, w.styleMask.contains(.fullScreen) else { return }
                CraLog.note("full screen: title bar \(Self.fullScreenTitleBarReadout(w)) 2 s in")
            }
        }
        updateFullscreenLayout(.didEnter)
        (window as? CraWindow)?.fullScreenChanged()
        shell.needsLayout = true
        defer { refreshShadow() }
        floatingSidebar?.windowFullScreenChanged()
        // Remembered for the next launch (#426), unless a page's video took the window there.
        if !pageFullscreenWindow.enteredForPage { store.updateWindow(windowID) { $0.fullScreen = true } }
        fullScreenTransitioning = false
        enteringFullScreen = false
        updateTitleBarFill()
        windowFullscreenEscape.reset()
        let restored = restoringFullScreen
        restoringFullScreen = false
        if let toast = pendingNoticeToast {
            pendingNoticeToast = nil
            showNoticeToast(toast)
        } else if WindowFullscreenEscape.entryToast(enteredForPage: pageFullscreenWindow.enteredForPage, restored: restored) != nil,
                  let keys = app.bindings.exitKeys {
            // The user's own full screen (#1398): Arc says how to leave it, as for a page's, with Exit's keys (#1512).
            let text = ExitShortcut.entryText(keys: keys)
            CraLog.note("window notice: \(text)")
            showToast(text)
        }
        runAfterFullScreen()
        holdSidebarOpenIfEmpty()
        if leavesFullScreenOnceIn {
            leavesFullScreenOnceIn = false
            // After AppKit has finished with the way in.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown, let window = self.window, window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        }
    }

    /// A full-screen toggle asked for while the window is still on its way in (CraWindow.toggleFullScreen): true when it
    /// waits (FullScreenEntry.holdsToggle). It then leaves as soon as it is in; a second one meanwhile takes that back,
    /// unless the window is on its way to close or into the menu bar.
    func holdsFullScreenToggle(_ window: NSWindow) -> Bool {
        guard FullScreenEntry.holdsToggle(entering: enteringFullScreen, styleSaysFullScreen: window.styleMask.contains(.fullScreen)) else { return false }
        leavesFullScreenOnceIn = !leavesFullScreenOnceIn || leavingFullScreenToClose || isPutAway
        CraLog.note("full screen: asked to \(leavesFullScreenOnceIn ? "leave" : "stay") while entering, waits until it is in")
        return true
    }
    // AppKit can announce an entry and then fail it, as when the window goes back into full screen at launch (#426)
    // behind a locked screen: the toggle and the lights go back to the window's places, and a video that took the
    // window there leaves its full screen too, as in Chrome, rather than fill a window that stayed one.
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        CraLog.note("full screen: failed to enter")
        fullScreenTransitioning = false
        enteringFullScreen = false
        leavesFullScreenOnceIn = false
        restoringFullScreen = false
        refreshShadow()
        updateFullscreenLayout(.didFailToEnter)
        (self.window as? CraWindow)?.fullScreenChanged()
        floatingSidebar?.windowFullScreenChanged()
        if pageFullscreenWindow.windowFailedToEnterFullScreen(), let id = contentFullscreenTab {
            browsers.runtime(for: id)?.browser.exitFullscreen()
        }
        // Asked to close or to go into the menu bar on its way in: there is no full screen to leave first.
        if leavingFullScreenToClose { DispatchQueue.main.async { [weak self] in self?.closeAfterLeavingFullScreen() } }
        if isPutAway { orderOutPutAway() }
        entryFailed()
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        CraLog.note("full screen: failed to leave")
        fullScreenTransitioning = false
        updateTitleBarFill()
        refreshShadow()
        updateFullscreenLayout(.didFailToExit)
        (self.window as? CraWindow)?.fullScreenChanged()
        // Asked to close (#1238): it closes all the same.
        if leavingFullScreenToClose { DispatchQueue.main.async { [weak self] in self?.closeAfterLeavingFullScreen() } }
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        CraLog.note("full screen: left")
        fullScreenTransitioning = false
        refreshShadow()
        (window as? CraWindow)?.showLightsAsAppKitDoes()
        updateFullscreenLayout(.didExit)
        (window as? CraWindow)?.fullScreenChanged()
        // Put away into the menu bar, it leaves full screen only to order out: it comes back in it. So does a last
        // window that left it only to close (#1238).
        if !isPutAway, !leavingFullScreenToClose { store.updateWindow(windowID) { $0.fullScreen = false } }
        // Left with the green button or ⌃⌘F while a video was fullscreen: the page leaves too.
        if let id = contentFullscreenTab { browsers.runtime(for: id)?.browser.exitFullscreen() }
        contentFullscreenTab = nil
        if shell.contentFullscreen { shell.contentFullscreen = false }
        updateTitleBarFill()
        floatingSidebar?.sidebarVisibilityChanged()
        floatingSidebar?.windowFullScreenChanged()
        pageFullscreenWindow.windowLeftFullScreen()
        windowFullscreenEscape.reset()
        shell.needsLayout = true
        // Out of full screen to close (#1238): now it closes, after AppKit has finished with the way out.
        if leavingFullScreenToClose { DispatchQueue.main.async { [weak self] in self?.closeAfterLeavingFullScreen() } }
    }

    /// The sidebar header's toggle, the card and the glass follow WindowFullscreenLayout, which reads the style mask
    /// at every call but the two that start a transition.
    /// In full screen the lights live in a title bar window of their own that macOS slides down while the pointer is at the
    /// top: "hidden", "shown, pointer at the top" (as it should) or "shown, pointer below" (#1394).
    static func fullScreenTitleBarReadout(_ window: NSWindow) -> String {
        guard let bar = window.standardWindowButton(.closeButton)?.window, bar !== window else { return "none" }
        guard bar.isVisible, bar.alphaValue > 0.01 else { return "hidden" }
        let top = (window.screen ?? NSScreen.main)?.frame.maxY ?? .greatestFiniteMagnitude
        let pointerAtTop = NSEvent.mouseLocation.y >= top - bar.frame.height - 40
        return pointerAtTop ? "shown, pointer at the top" : "shown, pointer below"
    }

    /// What the title bar that slides down in full screen draws behind the lights: "solid" (macOS's own fill), "clear"
    /// (what is under it shows through, #1651), or "-" out of full screen; whether Cra's own opaque backing is behind
    /// the lights, over macOS's fill (FullScreenTitleBarBacking.readout); then the middle pixel of the bar's own window,
    /// "RRGGBBAA" (AA 00 where it draws nothing).
    static func fullScreenTitleBarFill(_ window: NSWindow) -> String {
        guard window.styleMask.contains(.fullScreen) else { return "-" }
        guard let bar = window.standardWindowButton(.closeButton)?.window, bar !== window else { return "none" }
        return (window.titlebarAppearsTransparent ? "clear" : "solid") + " backing=" + FullScreenTitleBarBacking.readout(window)
            + " pixel=" + (WindowColourProbe.ownPixel(bar) ?? "-")
            + " shown=" + (bar.isVisible ? WindowColourProbe.shownPixel(middleOf: bar) ?? "-" : "-")
    }

    /// The bar that slides down in full screen: solid over a page in its own full screen, clear over Cra's own top (#1651).
    func updateTitleBarFill() {
        guard let window else { return }
        let windowFullScreen = window.styleMask.contains(.fullScreen) && !fullScreenTransitioning
        let transparent = FullScreenTitleBar.transparent(windowFullScreen: windowFullScreen, pageFullscreen: shell.contentFullscreen)
        if window.titlebarAppearsTransparent != transparent { window.titlebarAppearsTransparent = transparent }
        FullScreenTitleBarBacking.update(window, backed: FullScreenTitleBar.backed(
            windowFullScreen: windowFullScreen, pageFullscreen: shell.contentFullscreen))
    }

    private func updateFullscreenLayout(_ event: WindowFullscreenLayout.Event) {
        fullscreenLayout.window(event, styleMaskFullscreen: window?.styleMask.contains(.fullScreen) ?? false)
        let fullscreen = fullscreenLayout.fullscreen
        if sidebarUI.windowFullscreen != fullscreen { sidebarUI.windowFullscreen = fullscreen }
        if shell.windowFullscreen != fullscreen { shell.windowFullscreen = fullscreen }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if let window { browsers.windowOcclusionChanged(occluded: !window.occlusionState.contains(.visible)) }
        // Seen again, or gone from the Space in front (moved in Mission Control): the drawn shadow follows (#1693).
        drawnShadow?.place()
        agentGlow?.look()
        leaveIfCovered()
        startCoverageRecheck()
        comeHomeIfBackInSight()
        raiseOverlayPanelsIfBack()
    }

    /// ChildWindowRaise (#1774): the panels that waited while the window was on another Space go back on top once it is
    /// in sight again (seen, or made key), each in its place.
    func raiseOverlayPanelsIfBack() {
        guard overlayRaiseWaits, let window, window.isOnActiveSpace else { return }
        CraLog.note("window back on the Space in front: its panels go back on top")
        raiseOverlayPanels()
    }

    /// AeroSpace put a window it had parked off the displays back in its tile (WindowCoverage.Leaving): the video comes
    /// home though the window focused on that workspace may be another app's. So does the video of a window back from
    /// another Space while the video's own window keeps the keyboard (#2394). Looked at again a moment later, in case the
    /// window server lists the move after AppKit says it.
    func comeHomeIfBackInSight(again: Bool = true) {
        guard !isTornDown, let window, browsers.windowCovered, let leaving, leaving != .covered, !window.isKeyWindow else { return }
        let coverage = Self.coverageSnapshot(of: window, clear: clearWindowsOver).reading
        guard leaving.comesHomeWithoutKey(now: coverage, videoWindowHasKeys: PictureInPictureChrome.shared.hasKeys) else {
            if again { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.comeHomeIfBackInSight(again: false) } }
            return
        }
        CraLog.note("window back in sight: \(coverage.summary)")
        self.leaving = nil
        browsers.windowVisibilityChanged(covered: false)
    }

    /// Notes the windows that lie over all of this one while it is in use (WindowCoverage.inUse): clear overlays, which cover
    /// nothing once something else has the keys. Looked at half a second after this window took the keys or a page began to
    /// make sound, once the app that was in front has gone behind; not at all while nothing here makes sound.
    func lookAtWindowsUsedThrough() {
        usedThroughWork?.cancel()
        usedThroughWork = nil
        guard !isTornDown, window?.isKeyWindow == true, browsers.hasSoundInSight else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isTornDown, let window = self.window,
                  WindowCoverage.inUse(key: window.isKeyWindow, appActive: NSApp.isActive, visible: window.occlusionState.contains(.visible),
                                       behindAppInUse: PictureInPictureChrome.shared.isInFrontForWindow) else { return }
            let clear = Self.coverageSnapshot(of: window).usedThrough
            let numbers = Set(clear.map(\.number))
            if numbers != self.clearWindowsOver, !clear.isEmpty {
                CraLog.note("window used through: \(clear.map { "\($0.owner)@\($0.layer)" }.joined(separator: " ")), covers nothing")
            }
            self.clearWindowsOver = numbers
        }
        usedThroughWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Looks at the windows in front again a few times after the window lost key or macOS reported its occlusion
    /// (WindowCoverage.Recheck, #1043): the app that took over may order its window in front a moment later, and
    /// macOS 26 can keep calling this window visible under it. Ends when the window is key again or out of sight.
    private func startCoverageRecheck() {
        coverageRecheckWork?.cancel()
        coverageRecheck = WindowCoverage.Recheck()
        guard !Self.screenIsLocked, !browsers.windowCovered, browsers.hasAutoPiPCandidate else { coverageRecheckWork = nil; return }
        if NSApp.isHidden {
            coverageRecheckWork = nil
            CraLog.note("window coverage look 1: Cra hidden, not on screen")
            return
        }
        scheduleCoverageRecheck()
    }

    private func scheduleCoverageRecheck() {
        guard let wait = coverageRecheck.next() else { coverageRecheckWork = nil; return }
        let work = DispatchWorkItem { [weak self] in self?.coverageRecheckTick() }
        coverageRecheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func coverageRecheckTick() {
        guard !isTornDown, let window, !window.isKeyWindow, !Self.screenIsLocked, !browsers.windowCovered, browsers.hasAutoPiPCandidate else {
            coverageRecheckWork = nil
            return
        }
        if NSApp.isHidden {
            coverageRecheckWork = nil
            CraLog.note("window coverage look \(coverageRecheck.attempt): Cra hidden, not on screen")
            return
        }
        let snapshot = Self.coverageSnapshot(of: window, clear: clearWindowsOver)
        let coverage = snapshot.reading
        let leaves = WindowCoverage.Recheck.leaves(key: window.isKeyWindow, screenLocked: Self.screenIsLocked, appHidden: NSApp.isHidden,
                                                   covered: coverage.covered)
        CraLog.note("window coverage look \(coverageRecheck.attempt): \(leaves ? "out of sight" : NSApp.isHidden ? "Cra hidden" : "in sight"), \(coverage.summary)")
        // Which part is still in sight, and where the windows over it lie (#1043 came back with "over it: Orca@0" yet in sight).
        if !leaves, coverage.onScreen, !coverage.covered { CraLog.note("window coverage look \(coverageRecheck.attempt) detail: \(snapshot.detail())") }
        guard leaves else { return scheduleCoverageRecheck() }
        coverageRecheckWork = nil
        // Off screen (another desktop, Mission Control): the off-screen wait decides, as for any other change (#698).
        if !coverage.onScreen { return waitOffScreen() }
        CraLog.note("window out of sight: \(coverage.summary)")
        leaving = WindowCoverage.Leaving(coverage)
        browsers.windowVisibilityChanged(covered: true)
    }

    /// Arc's autoPictureInPictureOnWindowOccluded: a window that isn't key and is completely out
    /// of sight (another app or desktop in front, minimised) sends its video to Picture in
    /// Picture, checked when it resigns key and when what covers it changes; the video comes home
    /// when the window is key again (windowDidBecomeKey). Arc 1.171, 2 Nov 2026: hiding an Arc that
    /// had not been active opened nothing; losing focus with its window on another desktop did.
    /// A locked screen covers every window and leaves nothing, and so does hiding Cra (#1126). macOS 27.2.1 called a
    /// window on a second display not visible when another app became active on the first, with nothing in front of it
    /// (#533): the windows in front decide (WindowCoverage).
    private func leaveIfCovered(settled: Bool = false) {
        guard let window, !window.isKeyWindow, !window.occlusionState.contains(.visible), !Self.screenIsLocked, !NSApp.isHidden,
              !browsers.windowCovered, browsers.hasAutoPiPCandidate else { return }
        let coverage = Self.coverageSnapshot(of: window, clear: clearWindowsOver).reading
        guard coverage.covered else {
            // Said in the log: the case the reporter's macOS made (#533), and what the scenarios watch for.
            CraLog.note("window not visible to macOS, nothing in front covers it: \(coverage.summary)")
            return
        }
        // Off screen: another desktop, the Dock, or the Mission Control or App Exposé grid, where the window is
        // still in sight (#698: a full-screen video went to Picture in Picture and came back to full screen each
        // time Mission Control opened). Decided after a moment, and once Mission Control has closed.
        if !coverage.onScreen, !settled {
            waitOffScreen()
            return
        }
        // What covered it, so a Picture in Picture nobody expected can be told apart (a test runner's window over Cra).
        CraLog.note("window out of sight: \(coverage.summary)")
        leaving = WindowCoverage.Leaving(coverage)
        browsers.windowVisibilityChanged(covered: true)
    }

    /// Mission Control or App Exposé is up, by the Dock's windows over the displays (WindowCoverage).
    static func missionControlShowing() -> Bool {
        WindowCoverage.missionControlShowing(CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [])
    }

    /// Asks the window server a few times a second while this window is off screen and not key
    /// (WindowCoverage.OffScreenWait), then decides as for any other change (leaveIfCovered). Back on screen
    /// or key, the wait ends: windowDidBecomeKey brings a video home as before.
    private func waitOffScreen() {
        guard offScreenTimer == nil else { return }
        offScreenWait = WindowCoverage.OffScreenWait()
        offScreenTimer = Timer.scheduledTimer(withTimeInterval: WindowCoverage.OffScreenWait.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.offScreenTick() }
        }
    }

    private func offScreenTick() {
        guard !isTornDown, let window, !window.isKeyWindow, !window.occlusionState.contains(.visible),
              !browsers.windowCovered, browsers.hasAutoPiPCandidate else {
            if offScreenWait.sawMissionControl, let window { CraLog.note("Mission Control closed: window \(window.isKeyWindow ? "key" : "visible")") }
            return endOffScreenWait()
        }
        switch offScreenWait.tick(missionControl: Self.missionControlShowing()) {
        case .wait: break
        case .missionControl: CraLog.note("window in Mission Control: \(Self.coverage(of: window).summary), waits until it closes")
        case .outOfSight:
            let sawMissionControl = offScreenWait.sawMissionControl
            endOffScreenWait()
            if sawMissionControl { CraLog.note("Mission Control closed: window not visible") }
            leaveIfCovered(settled: true)
        }
    }

    private func endOffScreenWait() {
        offScreenTimer?.invalidate()
        offScreenTimer = nil
    }

    /// Whether `cra://debug?missionControl=open` opened Mission Control, for `close` (WindowCoverage.missionControlClose).
    private static var missionControlOpenedHere = false

    /// `cra://debug?missionControl=open|close|state`: opens or closes Mission Control (Mission Control.app
    /// toggles it), and says once the Dock's windows show it or are gone, for the #698 scenario.
    func debugMissionControl(_ mode: String) {
        let want: Bool
        switch mode {
        case "open": want = true
        case "close": want = false
        default:
            CraLog.note("mission control: \(Self.missionControlShowing() ? "showing" : "not showing")")
            return
        }
        let showing = Self.missionControlShowing()
        if want, !showing {
            Self.toggleMissionControl()
            Self.missionControlOpenedHere = true
        } else if !want {
            switch WindowCoverage.missionControlClose(showing: showing, openedHere: Self.missionControlOpenedHere) {
            case .toggle: Self.toggleMissionControl()
            case .escape:
                let source = CGEventSource(stateID: .hidSystemState)
                for down in [true, false] { CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: down)?.post(tap: .cghidEventTap) }
            case .nothing: break
            }
            Self.missionControlOpenedHere = false
        }
        Self.sayMissionControl(when: want, after: mode, triesLeft: 50)
    }

    private static func toggleMissionControl() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    private static func sayMissionControl(when want: Bool, after mode: String, triesLeft: Int) {
        let showing = missionControlShowing()
        guard showing == want || triesLeft <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { sayMissionControl(when: want, after: mode, triesLeft: triesLeft - 1) }
            return
        }
        let windowManager = WindowCoverage.windows(of: "WindowManager", CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [])
        CraLog.note("mission control: \(showing ? "showing" : "not showing") after \(mode) (WindowManager: \(windowManager))")
    }

    /// One snapshot of the window server list and active displays for `window`, its own parts (its child
    /// windows, Chrome's page host windows) told apart. Shared by `coverage(of:)`, `coverageDetail(of:)`,
    /// `coverageRecheckTick()`, and `cra://debug?windowCoverage=1` so one check queries WindowServer once.
    /// `clear`: the windows it was used through (clearWindowsOver).
    static func coverageSnapshot(of window: NSWindow, clear: Set<Int> = []) -> WindowCoverage.Snapshot {
        let number = CGWindowID(window.windowNumber)
        let own = number > 0 ? (CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]])?.first : nil
        let inFront = number > 0 ? CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, number) as? [[String: Any]] ?? [] : []
        return WindowCoverage.Snapshot(window: own, inFront: inFront, pid: ProcessInfo.processInfo.processIdentifier,
                                       displays: activeDisplayBounds(), clear: clear) { n in
            guard let w = NSApp.window(withWindowNumber: n) else { return false }
            return EmbeddedPages.isHost(w) || sequence(first: w, next: \.parent).contains { $0 === window }
        }
    }

    /// What the window server has in front of `window`, its own parts (its child windows, Chrome's page
    /// host windows) told apart. Asked only after macOS said the window isn't visible, and by
    /// `cra://debug?windowCoverage=1`.
    static func coverage(of window: NSWindow) -> WindowCoverage.Reading {
        coverageSnapshot(of: window).reading
    }

    /// The window's frame, what of it is left in sight and the frames over it (WindowCoverage.detail, #1043).
    static func coverageDetail(of window: NSWindow) -> String {
        coverageSnapshot(of: window).detail()
    }

    /// The active displays' bounds, in CGWindowList's coordinates: only the part of a window on them can be seen
    /// (AeroSpace parks the windows of a workspace left in a corner, 1 pt of them showing).
    static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    /// `cra://debug?windowCoverage=1`: what automatic Picture in Picture would read for this window if
    /// macOS called it not visible (#533).
    func windowCoverageReadout() -> String {
        guard let window else { return "window coverage: no window" }
        return "window coverage: \(Self.coverageSnapshot(of: window, clear: clearWindowsOver).reading.summary)"
    }

    /// Where `park` puts a window: the display's bottom-right corner with 1 pt of it showing, or its bottom-left when
    /// another display lies to the right, as AeroSpace picks the corner that reaches into no other display. Parked into a
    /// neighbouring display, the window showed there (on a Mac with three displays side by side), and no longer counted
    /// as parked.
    static func debugParkOrigin(for size: NSSize, on screen: NSRect) -> NSPoint {
        let y = screen.minY - size.height + 1
        let right = NSRect(x: screen.maxX - 1, y: y, width: size.width, height: size.height)
        let reachesAnother = NSScreen.screens.contains { $0.frame != screen && $0.frame.intersects(right.insetBy(dx: 1, dy: 0)) }
        return reachesAnother ? NSPoint(x: screen.minX - size.width + 1, y: y) : right.origin
    }

    /// `cra://debug?coverWindow=<mode>`: what takes this window out of sight, or doesn't, for the
    /// window-covered scenarios (#117, #533), with no other app to drive. A window that can be key takes
    /// key from this one: `other` lies opaque over all of it, `child` does too as its child window (a
    /// part of it: macOS calls the window not visible, the window server shows only its own part),
    /// `aside` is small and beside it, `late` starts aside and moves over all of it a second later (#1043). `park` takes
    /// key aside and moves this window to the display's bottom-right corner with 1 pt of it showing, as AeroSpace does
    /// with the windows of a workspace it leaves. `unpark` puts a parked window back with the small window still key, as
    /// AeroSpace does when switching back to a workspace focuses another app's window. `minimise` puts it in the Dock.
    /// `hide` hides Cra, as ⌘H does (#1126). `clear` lays a clear window over all of it on the floating layer without taking
    /// the keys, as an overlay app does, and leaves it there through the other modes. `off` takes the cover away, puts a parked window back and brings this window
    /// back as key.
    func debugCoverWindow(_ mode: String) {
        guard let window else { return }
        // park with a cover up keeps it, so this window doesn't take the keys back between the two (a window that wasn't key
        // when its workspace was left); unpark keeps the cover window, and the keys, where they are.
        if mode == "park", debugCover != nil, let screen = window.screen?.frame {
            debugParkedFrame = window.frame
            window.setFrameOrigin(Self.debugParkOrigin(for: window.frame.size, on: screen))
            return CraLog.note("cover window: parked at \(NSStringFromRect(window.frame)) on \(NSStringFromRect(screen)), this window \(window.isKeyWindow ? "key" : "not key")")
        }
        if mode == "unpark" {
            if let parked = debugParkedFrame { window.setFrame(parked, display: true) }
            debugParkedFrame = nil
            return CraLog.note("cover window: unpark, this window \(window.isKeyWindow ? "key" : "not key")")
        }
        if mode == "clear" {
            let overlay = NSPanel(contentRect: window.frame.insetBy(dx: -10, dy: -10), styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
            overlay.isReleasedWhenClosed = false
            overlay.isOpaque = false
            overlay.backgroundColor = .clear
            overlay.hasShadow = false
            overlay.ignoresMouseEvents = true
            overlay.hidesOnDeactivate = false
            overlay.level = .floating
            debugClearCover?.orderOut(nil)
            debugClearCover = overlay
            overlay.orderFrontRegardless()
            return CraLog.note("cover window: clear, this window \(window.isKeyWindow ? "key" : "not key")")
        }
        debugCover?.parent?.removeChildWindow(debugCover!)
        debugCover?.orderOut(nil)
        debugCover = nil
        switch mode {
        case "other", "child", "aside", "late", "park":
            var frame = window.frame
            if mode == "aside" || mode == "late" || mode == "park", let screen = window.screen?.visibleFrame {
                let size = CGSize(width: 80, height: 80)
                let corners = [CGPoint(x: screen.minX, y: screen.minY), CGPoint(x: screen.maxX - size.width, y: screen.minY),
                               CGPoint(x: screen.minX, y: screen.maxY - size.height), CGPoint(x: screen.maxX - size.width, y: screen.maxY - size.height)]
                frame = corners.map { CGRect(origin: $0, size: size) }.first { !$0.intersects(window.frame) }
                    ?? CGRect(origin: corners[0], size: size)
            }
            let cover = DebugCoverWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false
            cover.isOpaque = true
            cover.backgroundColor = .systemTeal
            cover.setFrame(frame, display: true)
            if mode == "child" { window.addChildWindow(cover, ordered: .above) }
            cover.makeKeyAndOrderFront(nil)
            debugCover = cover
            // park: AeroSpace focuses a window of the workspace switched to and moves this one to a corner, 1 pt showing.
            if mode == "park", let screen = window.screen?.frame {
                debugParkedFrame = window.frame
                window.setFrameOrigin(Self.debugParkOrigin(for: window.frame.size, on: screen))
                CraLog.note("cover window: parked at \(NSStringFromRect(window.frame)) on \(NSStringFromRect(screen))")
            }
            // late (#1043): beside the window as it takes key, over all of it a second later, as an app that orders its
            // window in front after Cra lost key.
            if mode == "late" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak cover, weak window] in
                    guard let cover, let window else { return }
                    cover.setFrame(window.frame, display: true)
                    cover.orderFront(nil)
                    CraLog.note("cover window: late, now over all of it")
                }
            }
        case "minimise":
            window.miniaturize(nil)
        case "hide":
            CraLog.note("cover window: hiding Cra, \(NSApp.isActive ? "active" : "not active"), this window \(window.isKeyWindow ? "key" : "not key")")
            NSApp.hide(nil)
            // AppKit hides the app after this returns: said once it has, for the scenario.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { CraLog.note("cover window: Cra \(NSApp.isHidden ? "hidden" : "not hidden")") }
        default:
            debugClearCover?.orderOut(nil)
            debugClearCover = nil
            if NSApp.isHidden { NSApp.unhide(nil) }
            if window.isMiniaturized { window.deminiaturize(nil) }
            if let parked = debugParkedFrame { window.setFrame(parked, display: true) }
            debugParkedFrame = nil
            window.makeKeyAndOrderFront(nil)
        }
        CraLog.note("cover window: \(mode), this window \(window.isKeyWindow ? "key" : "not key")")
    }

    private final class DebugCoverWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    /// Asked once, then kept by the system's lock and unlock notifications: the session query is a
    /// WindowServer round trip, and every occlusion change of a fullscreen window asked it (#136).
    private static let screenLock = ScreenLockState()
    private static var screenIsLocked: Bool { screenLock.isLocked }
    /// Scenarios lock and unlock the screen as Cra hears of it (#2587, cra://debug?screenLocked=<0|1>).
    static func setScreenLockedForTests(_ locked: Bool) { screenLock.set(locked) }

    /// Run whenever the Mac's screen locks (Discussion #929). Asking also starts the state's listening.
    static func whenScreenLocks(_ run: @escaping @MainActor () -> Void) { screenLock.atLock.append(run) }

    @MainActor private final class ScreenLockState {
        private(set) var isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        private var observers: [NSObjectProtocol] = []
        /// Run at the next unlock, once.
        var atUnlock: [@MainActor () -> Void] = []
        /// Run at every lock.
        var atLock: [@MainActor () -> Void] = []

        func set(_ locked: Bool) {
            isLocked = locked
            if locked { for run in atLock { run() } }
            guard !locked else { return }
            let waiting = atUnlock
            atUnlock = []
            for run in waiting { run() }
        }

        init() {
            let center = DistributedNotificationCenter.default()
            observers = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)].map { name, locked in
                center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.set(locked) }
                }
            }
        }
    }

    /// The frame lives in the store's observed prefs, which every sidebar row reads (selection):
    /// it is stored once a resize or move settles, not on every step of it.
    private func saveFrame() {
        frameSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveFrameNow() }
        frameSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Quit can arrive before the move/resize debounce fires.
    func saveFrameNow() {
        frameSaveWork?.cancel()
        frameSaveWork = nil
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        store.updateWindow(windowID) { $0.frame = NSStringFromRect(window.frame) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window else { return true }
        commandBar.close()
        // Closed in full screen on macOS 27, the window left its Space behind, black in Mission Control (#1238): there
        // it leaves full screen first and closes once out (closeAfterLeavingFullScreen).
        switch FullScreenWindowClose(fullScreen: sender.styleMask.contains(.fullScreen), leavingToClose: leavingFullScreenToClose,
                                     macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                                     alwaysLeaveFirst: Self.closeLeavesFullScreenFirstForTests) {
        case .close:
            return true
        case .waitForExit:
            return false
        case .leaveFullScreenFirst:
            CraLog.note("full screen close: leaving full screen before closing")
            leavingFullScreenToClose = true
            sender.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + FullScreenWindowClose.longestWait) { [weak self] in
                self?.closeAfterLeavingFullScreen()
            }
            return false
        }
    }

    /// Scenarios on macOS 26 (#1238): a window closed in full screen leaves it first, as on macOS 27
    /// (cra://debug?closeLeavesFullScreenFirst=1).
    static var closeLeavesFullScreenFirstForTests = false

    /// Out of full screen, or past the wait: the close it was asked for.
    private func closeAfterLeavingFullScreen() {
        guard leavingFullScreenToClose else { return }
        leavingFullScreenToClose = false
        CraLog.note("full screen close: \(window?.styleMask.contains(.fullScreen) == true ? "still in full screen" : "out"), closing")
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        // A page being made goes with its window: the space it was opened on gets its theme back, and a space
        // whose Create Space was pressed is made.
        leaveSpaceCreation()
        // The Boost editor beside it closes too, or its site's pages in other windows keep showing a Boost that is off.
        if let window { BoostEditorController.shared.windowClosing(window) }
        if let window { PictureInPictureChrome.shared.handKeysOn(from: window) }
        // The drawn shadow goes with the window, not after it.
        drawnShadow?.hide()
        askOnPage.reset()
        LinkSummaryPreviewController.shared.stop(windowID: windowID)
        tabSwitcher.cancel()
        // Teardown first hands any surviving page/download to its new window.
        app.mainWindowWillClose(self)
        TidyDownloadsService.shared.cancel(window: windowID)
    }

    override func showWindow(_ sender: Any?) {
        guard !app.isHeadless else { return }
        app.browserWindowWillShow(self)
        super.showWindow(sender)
        // A window that opens with no tab and its sidebar hidden (a relaunch) holds it open now that
        // it is on screen; the first refresh ran before it was.
        holdSidebarOpenIfEmpty()
    }

    /// Shows the window according to `presentation` so `CRA_TEST_BACKGROUND=1` test copies order
    /// straight behind other apps without flashing in front, while keeping the same visibility and
    /// empty-sidebar hooks as `showWindow(_:)`.
    func showWindow(_ presentation: TestScreen.WindowPresentation) {
        guard !app.isHeadless else { return }
        switch presentation {
        case .front:
            showWindow(nil)
        case .back:
            app.browserWindowWillShow(self)
            window?.orderBack(nil)
            holdSidebarOpenIfEmpty()
        case .above(let windowNumber):
            app.browserWindowWillShow(self)
            window?.order(.above, relativeTo: windowNumber)
            holdSidebarOpenIfEmpty()
        }
    }

    /// GitHub #483: a window with no tab holds its hidden sidebar open (SidebarPresentation.heldOpen),
    /// whatever made it so: the sidebar button, the last tab closing, a space with nothing selected or a
    /// relaunch. It waits for the window to be on screen and for a space swipe to land; a tab ends it,
    /// and the pointer then sends the sidebar in as before.
    func holdSidebarOpenIfEmpty() {
        // On its way into full screen the panel waits: it was one more window for macOS 27 to place (#1318).
        guard let floatingSidebar, window?.isVisible == true, sidebarUI.spaceSwipe == 0, fullScreenEntry.letsSidebarOut,
              sidebarPresentation.mode == .heldOpen, !floatingSidebar.isShown else { return }
        floatingSidebar.showInPlace()
    }

    func putAway() {
        guard !isPutAway else { return }
        isPutAway = true
        TidyDownloadsService.shared.cancel(window: windowID)
        dismissTransientUI()
        sidePanel.closeAll()
        for p in peeks { p.closeWindow() }
        closeVideoSpaces()
        for rt in browsers.runtimes.values { rt.browser.endCaptureFreeze() }
        browsers.closeAll()
        guard let window else { return }
        // Out of full screen first: a full-screen window ordered out leaves its Space behind.
        if window.styleMask.contains(.fullScreen) {
            fullScreenExit = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.orderOutPutAway() }
            }
            window.toggleFullScreen(nil)
        } else {
            window.orderOut(nil)
        }
    }

    private func orderOutPutAway() {
        if let fullScreenExit { NotificationCenter.default.removeObserver(fullScreenExit) }
        fullScreenExit = nil
        if isPutAway { window?.orderOut(nil) }
    }

    /// Back from the menu bar: the open tab's page loads again, as after a launch.
    func bringBack() {
        guard isPutAway else { return }
        isPutAway = false
        // Called as the window is about to show (browserWindowWillShow). One that was in full screen goes there first, before
        // the refresh's page window takes it on screen windowed, in a Space macOS 27 then leaves behind (#1467).
        if enterFullScreenBeforeShowing() { return refresh() }
        refresh()
        DispatchQueue.main.async { [weak self] in self?.enterSavedFullScreen() }
    }

    /// Toggles full screen on a window not on screen yet that is meant to be there, so AppKit puts it straight in its
    /// full-screen Space when anything orders it in (#1318, #1467). False: nothing to do, or an entry is under way.
    func enterFullScreenBeforeShowing() -> Bool {
        guard !isTornDown, let window, !window.isVisible, asksBeforeShowing(window) else { return false }
        CraLog.note("full screen ask: entering before the window shows")
        restoringFullScreen = true
        window.toggleFullScreen(nil)
        return true
    }

    /// A window that was in full screen when Cra quit (or went to the menu bar) goes back into it
    /// once shown (#426), on its own Space as before.
    /// `then` runs once the window is on its full-screen Space (a new window's command bar, #528),
    /// or right away when it doesn't go there.
    func enterSavedFullScreen(then: (() -> Void)? = nil) {
        guard !isTornDown else { return }
        guard let window else { then?(); return }
        let inFullScreen = window.styleMask.contains(.fullScreen)
        switch fullScreenEntry.ask(visible: window.isVisible, wantsFullScreen: store.window(windowID).fullScreen,
                                   inFullScreen: inFullScreen, onActiveSpace: window.isOnActiveSpace) {
        case .skip:
            then?()
        case .notYet:
            // Asked in the turn that showed it, before it is on the Space it shows on: on macOS 27 AppKit then made the
            // full-screen Space and failed the entry, leaving the window windowed in it (#1289).
            DispatchQueue.main.asyncAfter(deadline: .now() + FullScreenEntry.askAgainAfter) { [weak self] in
                self?.enterSavedFullScreen(then: then)
            }
        case .wait:
            // ⌘N asks with its command bar and the window asks again as it shows; toggling again mid-move left the
            // window window-sized in a black Space on macOS 27 (#1289). What this ask wanted joins the first one's.
            CraLog.note("full screen ask: waits, an entry is under way (style says \(inFullScreen ? "full screen" : "windowed"))")
            if let then {
                let earlier = afterFullScreen
                afterFullScreen = { earlier?(); then() }
            }
        case .toggle:
            CraLog.note("full screen ask: entering (\(window.isOnActiveSpace ? "on" : "not on") the active Space)")
            afterFullScreen = then
            // On a later turn, as Chromium posts its own toggle: the turn that showed the window has ended by then.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown, let window = self.window else { return }
                if Self.failFullScreenEntryForTests > 0 {
                    // Scenarios: AppKit fails the entry, as it did on macOS 27 (#1289).
                    Self.failFullScreenEntryForTests -= 1
                    self.windowDidFailToEnterFullScreen(window)
                    return
                }
                self.restoringFullScreen = true
                window.toggleFullScreen(nil)
            }
        }
    }

    /// A new window from one in full screen (#528), or one quit in full screen (#426, #1467), goes there before it is shown, so it comes up in its full-screen Space
    /// at once, as in Safari and Chrome. Shown windowed first, on macOS 27.2.1 it got a Space of its own that the entry
    /// half a second later left behind ("Fullscreen" in Mission Control), with a two-step animation (GitHub #1318). `then`
    /// opens ⌘N's command bar as soon as the window shows. An entry AppKit fails is tried again with the window shown (#1289).
    func showInFullScreen(then: (() -> Void)? = nil) {
        guard !isTornDown, let window, !window.isVisible, asksBeforeShowing(window) else {
            if store.window(windowID).fullScreen, let window, !window.styleMask.contains(.fullScreen), !fullScreenEntry.entering {
                // cra.log says why a window meant for full screen shows first (#1467).
                CraLog.note("full screen ask: shows first (\(window.isVisible ? "already on screen" : "torn down"))")
            }
            showWindow(nil)
            enterSavedFullScreen(then: then)
            return
        }
        CraLog.note("full screen ask: entering before the window shows")
        afterFullScreen = then
        if Self.failFullScreenEntryForTests > 0 {
            // Scenarios: AppKit fails the entry, as it did on macOS 27 (#1289).
            Self.failFullScreenEntryForTests -= 1
            showWindow(nil)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown, let window = self.window else { return }
                self.windowDidFailToEnterFullScreen(window)
            }
            return
        }
        restoringFullScreen = true
        window.toggleFullScreen(nil)
        // With a custom transition AppKit leaves the window's style and frame to us. Set them after the toggle
        // has saved the windowed frame for exit, before showing the window or positioning its command panel.
        if opensBarDuringEntry, fullScreenTransitioning, let screen = window.screen {
            window.styleMask.insert(.fullScreen)
            window.setFrame(newWindowFrame(on: screen), display: true)
        }
        showWindow(nil)
        // The panel is the field editor's window. Waiting for didEnter lost the keys typed during the slide.
        // Keep the entry in progress so the floating sidebar still waits and a failed entry can retry (#1289).
        if opensBarDuringEntry, window.styleMask.contains(.fullScreen) {
            let openBar = afterFullScreen
            afterFullScreen = nil
            openBar?()
        }
        CraLog.note("full screen: window shown \(window.styleMask.contains(.fullScreen) ? "in full screen" : "windowed")")
    }

    /// Whether the window, not on screen yet, goes into full screen before it shows: it is meant to be there (a new window
    /// from one in full screen, one quit or put away in full screen) and no entry is under way.
    private func asksBeforeShowing(_ window: NSWindow) -> Bool {
        fullScreenEntry.askBeforeShowing(wantsFullScreen: store.window(windowID).fullScreen,
                                         inFullScreen: window.styleMask.contains(.fullScreen))
    }

    /// Scenarios (#1289): how many of Cra's own full-screen entries AppKit fails, as macOS 27 failed ⌘N's
    /// (cra://debug?failFullScreenEntry=<n>).
    static var failFullScreenEntryForTests = 0

    /// The window got to full screen: what was to happen there happens.
    private func runAfterFullScreen() {
        fullScreenEntry.ended()
        let then = afterFullScreen
        afterFullScreen = nil
        then?()
    }

    /// AppKit failed the entry. Cra's own (enterSavedFullScreen's) is tried once more when the move has settled; after
    /// that, what was to happen there happens in the window as it is. The person's own (the green button) is left failed.
    private func entryFailed() {
        let ours = fullScreenEntry.entering
        let locked = Self.screenIsLocked
        guard ours, fullScreenEntry.failed(screenLocked: locked) == .retry else {
            if !ours {
                fullScreenEntry.ended()
            } else if locked {
                CraLog.note("full screen: failed behind the lock screen, asks again once unlocked")
                Self.screenLock.atUnlock.append { [weak self] in self?.screenUnlocked() }
            }
            let then = afterFullScreen
            afterFullScreen = nil
            then?()
            holdSidebarOpenIfEmpty()
            return
        }
        CraLog.note("full screen: failed to enter, trying once more")
        let then = afterFullScreen
        afterFullScreen = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + FullScreenEntry.retryAfter) { [weak self] in
            self?.enterSavedFullScreen(then: then)
        }
    }

    /// An entry failed behind the lock screen, as when macOS starts Cra before the unlock after a restart (#2587).
    private func screenUnlocked() {
        guard fullScreenEntry.unlocked() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + FullScreenEntry.retryAfter) { [weak self] in self?.enterSavedFullScreen() }
    }

    /// The window closed while others stay open: its pages close (the tabs stay in
    /// the sidebar) and it lets go of everything that would keep it alive.
    func tearDown() {
        isTornDown = true
        shell.autoHideToolbar = false
        // The glow's looks and resize observer end with the window.
        agentGlow?.hide(why: "the window closes", tookOver: true)
        for pill in Array(agentPills.values) { pill.dismiss() }
        windowAgentPill.dismiss()
        downloadWatchdog.tearDown()
        DownloadHistory.shared.cancelBin(window: windowID)
        downloadLanding?.close()
        coverageRecheckWork?.cancel()
        coverageRecheckWork = nil
        usedThroughWork?.cancel()
        usedThroughWork = nil
        endOffScreenWait()
        dismissTransientUI()
        sidePanel.closeAll()
        for p in peeks { p.closeWindow() }
        closeVideoSpaces()
        for rt in browsers.runtimes.values { rt.browser.endCaptureFreeze() }
        // A page another window shows behind its blurred stand-in moves there with its history
        // and state; closed with this window, that window loaded it again from scratch.
        for id in Array(browsers.runtimes.keys) {
            guard let other = app.mainWindows.first(where: { $0 !== self && $0.isShowingElsewhere(id) }),
                  let rt = browsers.release(id) else { continue }
            other.takePage(rt)
        }
        browsers.closeAll()
        for card in shell.paneCards { card.pageTopGrabber.removeFromSuperview() }
        for monitor in [scrollMonitor, childClickMonitor, middleClickMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        scrollMonitor = nil
        childClickMonitor = nil
        middleClickMonitor = nil
        floatingSidebar?.hide(animated: false)
        floatingSidebar = nil
        for child in window?.childWindows ?? [] {
            window?.removeChildWindow(child)
            child.orderOut(nil)
        }
    }
}
