import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The Library, the floating sidebar's way into it, and Create a Space in the sidebar.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Library

    static let hiddenSidebarByDragKey = "hasHiddenSidebarWithGesture"

    /// Arc's Library button and ⇧⌘L: open the Library on the page last shown, or leave it. It slides in and out
    /// like the swipe into it, from a hidden sidebar too, and one that brought the sidebar out slides back out to
    /// it (LibrarySwipe.buttonMotion, #726).
    func toggleLibrary() {
        // One on its way in from a hidden sidebar lands first.
        guard hiddenLibrary == nil else { return }
        let opening = librarySettleSpring.map { $0.target < 1 } ?? (sidebarUI.libraryPage == nil)
        let sidebar: LibrarySwipe.ButtonSidebar = shell.contentFullscreen ? .none
            : shell.floatingSidebar || !shell.sidebarVisible ? .hidden : .docked
        let motion = LibrarySwipe.buttonMotion(opening: opening, sidebar: sidebar, swiping: librarySwipeFrom != nil)
        CraLog.note("library button: \(opening ? "opens" : "leaves") it \(motion)\(sidebarUI.libraryOpenedFromHidden ? " to the hidden sidebar" : "")"
                    + (sidebar == .hidden ? ", the floating sidebar \(floatingSidebar?.isShown == true ? "out" : "away")" : ""))
        switch motion {
        case .slide(let target): slideLibrary(to: target)
        case .slideFromHidden: slideLibraryFromHidden()
        case .show: showLibrary(sidebarUI.lastLibraryPage)
        case .close: closeLibrary()
        }
    }

    /// The Library's back arrow and Esc: out the way its button takes it (#726). They went at once, and from a
    /// hidden sidebar the tab list showed over the Library for a few frames as the page widened in steps.
    func leaveLibrary() {
        guard libraryInOrComing else { return }
        toggleLibrary()
    }

    /// The Library is in, or on its way in: what its back arrow and Esc leave.
    private var libraryInOrComing: Bool { librarySettleSpring.map { $0.target >= 1 } ?? (sidebarUI.libraryPage != nil) }

    /// Arc's Esc leaves the Library on every page, as its back arrow does (LibraryEscape): an Esc that reached this
    /// window with nothing in it using it (CraWindow.cancelOperation). The Library's own views hear it first
    /// (LibraryView.cancelOperation, its search field); with the page holding the keys, the page keeps Esc and the
    /// Library stays, as in Arc. `from` says which way, for cra.log.
    func escapeLeavesLibrary(_ event: NSEvent?, from: String) -> Bool {
        guard let event, event.type == .keyDown,
              LibraryEscape.leaves(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue, isRepeat: event.isARepeat,
                                   libraryShown: libraryInOrComing, editingText: ownFieldHasKeys) else { return false }
        CraLog.note("library escape on \(sidebarUI.libraryPage?.rawValue ?? "its way in"): leaves it, \(from)")
        leaveLibrary()
        return true
    }

    /// Esc in the window the user made full screen, as in Arc (WindowFullscreenEscape, #1398): a press the page left
    /// alone, or that reached the window, shows "[⎋] again to exit fullscreen", and one more while that shows leaves
    /// full screen; the Library over a page closes first, and with no page open its Esc leaves at once. A press on its
    /// way to the page (`.reachingPage`) only notes that the page has it. `inLibrary`: the Library's own view or its
    /// search field had the press, which Arc's Library leaves full screen with when no page is open, field or not.
    /// `true`: the press is used up.
    @discardableResult
    func escapeLeavesWindowFullscreen(_ event: NSEvent?, origin: WindowFullscreenEscape.Origin, from: String,
                                      inLibrary: Bool = false) -> Bool {
        // Arc's Exit, ⎋ unless the user gave it other keys (#1512).
        guard let window, let event, event.type == .keyDown, app.bindings.isExit(event) else { return false }
        let shown = WindowFullscreenEscape.Window(fullscreen: window.styleMask.contains(.fullScreen),
                                                  pageFullscreen: contentFullscreenTab != nil || pageFullscreenWindow.enteredForPage,
                                                  libraryShown: libraryInOrComing, pageShown: browsers.visibleTabID != nil,
                                                  transitioning: fullScreenTransitioning, editingText: !inLibrary && ownFieldHasKeys,
                                                  hintShown: toast.isShown && toast.keyCap?.after == WindowFullscreenEscape.againText)
        switch windowFullscreenEscape.press(at: event.timestamp, offerTime: ShinyToast.visibleFor, isRepeat: event.isARepeat,
                                            origin: origin, window: shown) {
        case .notMine:
            return false
        case .ignore:
            CraLog.note("window escape: ignored on the way in or out of full screen, \(from)")
            return true
        case .offerAgain:
            let keys = app.bindings.exitKeys ?? WindowFullscreenEscape.againKeys
            CraLog.note("window notice: \(keys) \(WindowFullscreenEscape.againText), \(from)")
            // Arc's accessory under the hint opens Settings ▸ Shortcuts on Exit (#1512).
            let edit = ShinyToast.Action(title: ExitShortcut.editTitle) { [weak self] in self?.app.showShortcutSettings(ExitShortcut.id) }
            showToast("", keyCap: (keys, WindowFullscreenEscape.againText), accessory: edit)
            return true
        case .exitFullscreen:
            CraLog.note("window escape: leaves full screen, \(from)")
            // The hint goes with full screen, at once as the window starts out (windowWillExitFullScreen): it would
            // stay a few seconds where the full-screen window's corner was.
            window.toggleFullScreen(nil)
            return true
        }
    }

    /// A page's shortcut (⇧⌘J, View Media…): that page, or the Library closed when it shows that page
    /// already, as Arc's toggles do (LibraryShortcut, #649).
    func toggleLibrary(_ page: LibraryPage) {
        switch LibraryShortcut.step(requested: page, shown: sidebarUI.libraryPage) {
        case .show: showLibrary(page)
        case .close: toggleLibrary()
        }
    }

    /// The Library takes over the sidebar, which widens for its page rail (LibraryView).
    func showLibrary(_ page: LibraryPage) {
        guard hiddenLibrary == nil else { return }
        let page = offeredLibraryPage(page)
        sidebarUI.lastLibraryPage = page.remembered
        let opening = sidebarUI.libraryPage == nil
        if opening { FolderPreviewController.shared.sidebarWillMove(sidebarUI) }
        let resize = !opening && sidebarUI.libraryPage.map(libraryWidth) != libraryWidth(page)
        if sidebarUI.libraryPage != page { dismissSpaceStyleEditor() }
        withAnimation(.easeOut(duration: 0.05)) { sidebarUI.libraryPage = page }
        if resize {
            shell.sidebarWidth = libraryWidth(page)
            shell.animateSidebar(visible: true, floating: false, fullscreen: shell.contentFullscreen, width: shell.sidebarWidth, duration: 0.1)
        }
        guard opening else { return }
        sidebarUI.downloadsListOpen = false
        commandBar.close()
        shell.sidebarResizable = false
        let width = libraryWidth(page)
        CraLog.note("library opens \(Int(width)) pt wide beside a \(Int(store.prefs.sidebarWidth)) pt tab sidebar")
        if sidebarVisible {
            shell.sidebarWidth = width
            shell.animateSidebar(visible: true, floating: false, fullscreen: shell.contentFullscreen, width: width)
        } else {
            floatingSidebar?.hide(animated: true)
            sidebarUI.libraryOpenedFromHidden = true
            shell.sidebarWidth = width
            sidebarVisible = true
        }
        window?.makeKey()
    }

    /// The sidebar's width with the Library in it: Arc's 417 pt whatever the tab sidebar's width
    /// (narrower only in a window narrower than Arc allows), or on the Spaces page wide enough
    /// for every space's card (LibraryWidth, #302).
    func libraryWidth(_ page: LibraryPage) -> CGFloat {
        let windowWidth = Double(window?.frame.width ?? 1280)
        guard page == .spaces else { return CGFloat(LibraryWidth.sidebar(window: windowWidth)) }
        let n = store.orderedSpaces.filter { !store.isIncognito(space: $0.id) }.count
        return CGFloat(LibraryWidth.sidebar(spacesCards: Double(SpacesManagerMetrics.width(spaces: n)), window: windowWidth))
    }

    func closeLibrary(focusingPage: Bool = true) {
        guard sidebarUI.libraryPage != nil else { return }
        dismissSpaceStyleEditor()
        withAnimation(.easeOut(duration: 0.1)) { sidebarUI.libraryPage = nil }
        shell.sidebarResizable = true
        let width = CGFloat(store.prefs.sidebarWidth)
        shell.sidebarWidth = width
        if sidebarUI.libraryOpenedFromHidden {
            sidebarUI.libraryOpenedFromHidden = false
            sidebarVisible = false
            // ⇧⌘L and Esc move no pointer either (#635).
            floatingSidebar?.waitForPointerToMove()
        } else {
            shell.animateSidebar(visible: shell.sidebarVisible, floating: false, fullscreen: shell.contentFullscreen, width: width, duration: 0.1)
        }
        if focusingPage { currentBrowser?.setFocused(true) }
    }

    /// The Library's gift button (Arc's opens "Share Arc with a friend"): Settings' Share Cra with a Friend sheet, on
    /// this window, with the Library left open under it.
    func showShareCra() {
        guard let window else { return }
        let shown = DialogPanel.present(over: window) { close in ShareCraSheet(close: close) }
        CraLog.note("share cra sheet: \(shown ? "opens on the window" : "not shown, a sheet is already up")")
    }

    // MARK: Click beside the Library

    /// What `leaveLibrary` acts on: the Library open or on its way in. One still coming out of a hidden sidebar lands
    /// first, as for its button (`toggleLibrary`).
    private var libraryLeavable: Bool {
        hiddenLibrary == nil && (librarySettleSpring.map { $0.target >= 1 } ?? (sidebarUI.libraryPage != nil))
    }

    /// CraWindow.sendEvent asks before AppKit hands a mouse event on; true keeps it from the page. With Settings ▸ Tabs ▸
    /// "Click beside the Library closes it" on, a left press on the page beside the open Library leaves it the way its
    /// back arrow does, and that press, its drags and its release go no further (LibraryClickBeside): Chromium acts on
    /// the press itself, so a link under the pointer would open. The page gets the keys as the Library leaves.
    /// `commandBarWasOpen`: the bar was open when the press came in. It may have closed on it already.
    func keepsClickBesideLibrary(_ event: NSEvent, commandBarWasOpen: Bool) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button: LibraryClickBeside.Button = event.type == .leftMouseDown ? .left : event.type == .rightMouseDown ? .right : .other
            // Off (the default) or with no Library open, a press never hit-tests or looks through the app's windows.
            let leaves = store.settings.libraryClickBesideCloses && libraryLeavable
                && LibraryClickBeside.leaves(setting: true, libraryOpen: true,
                                                   button: button, control: event.modifierFlags.contains(.control),
                                                   place: libraryClickPlace(event), sheetOrMenuOpen: sheetOrMenuTakes(event),
                                                   // A bar in a window of its own closes as this press makes the window key
                                                   // (commandBarLostTheKeys), after the window asks: still open here.
                                                   commandBarOpen: commandBarWasOpen || commandBar.isOpen,
                                                   broughtCraForward: PageFirstClickPatch.broughtCraForward(event))
            if leaves {
                CraLog.note("library click beside: leaves it, the page gets no press")
                leaveLibrary()
            }
            guard button == .left else { return false }
            return libraryClickKept.keepsPress(leaves: leaves, repeatsClick: event.clickCount > 1)
        case .leftMouseDragged: return libraryClickKept.keepsFollowUp(release: false)
        case .leftMouseUp: return libraryClickKept.keepsFollowUp(release: true)
        default: return false
        }
    }

    /// The views of the pages on screen in this window (TabRuntime.pageViews).
    private var shownPageViews: [NSView] { browsers.visibleTabIDs.compactMap { browsers.runtime(for: $0) }.flatMap(\.pageViews) }

    /// Where a press landed: on a shown page's own views, in the sidebar while the Library holds it, or elsewhere.
    private func libraryClickPlace(_ event: NSEvent) -> LibraryClickBeside.Place {
        guard let content = window?.contentView,
              let hit = content.hitTest(content.convert(event.locationInWindow, from: nil)) else { return .elsewhere }
        if hit.isDescendant(of: shell.sidebarHost) { return .library }
        return shownPageViews.contains(where: hit.isDescendant(of:)) ? .page : .elsewhere
    }

    /// A sheet on the window, an app-modal dialog, a popover (a space's icon picker), or a panel that this press closed:
    /// the press is theirs. AppKit's menus keep the press that closes them, so it never reaches the window.
    private func sheetOrMenuTakes(_ event: NSEvent) -> Bool {
        pressClosedOverlayAt == event.timestamp || window?.attachedSheet != nil || NSApp.modalWindow != nil
            || NSApp.windows.contains { $0.isVisible && NSStringFromClass(type(of: $0)) == "_NSPopoverWindow" }
    }

    func observePressesThatClose() {
        for name in [NSWindow.willCloseNotification, NSPopover.willCloseNotification] {
            observers.observe(name, queue: nil) { [weak self] note in
                let closing = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, closing != self.window.map(ObjectIdentifier.init), let press = NSApp.currentEvent,
                          [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(press.type) else { return }
                    self.pressClosedOverlayAt = press.timestamp
                }
            }
        }
    }

    /// For `cra://debug?libraryClickBeside=<label>`: the switch, the Library's page or `closed`, and where the window's
    /// keys go (`page` for a shown page's views), e.g. `on library=closed keys=page`.
    func libraryClickBesideReadout() -> String {
        let keys: String
        switch window?.firstResponder {
        case let view as NSView: keys = shownPageViews.contains(where: view.isDescendant(of:)) ? "page" : NSStringFromClass(type(of: view))
        case .some: keys = "window"
        case .none: keys = "nothing"
        }
        return "\(store.settings.libraryClickBesideCloses ? "on" : "off") library=\(sidebarUI.libraryPage?.rawValue ?? "closed") keys=\(keys)"
    }

    func holdFloatingSidebarForPopup() {
        guard floatingSidebar?.isShown == true else { return }
        floatingSidebarPopupHold = Date().addingTimeInterval(FloatingSidebarKeepOut.popupWait)
    }

    /// Settings ▸ Sidebar on the right (#464): the window is laid out again at once, the traffic
    /// lights with the sidebar. A hidden sidebar that is out goes home first, from the old edge.
    func moveSidebar(to side: SidebarSide) {
        floatingSidebar?.hide(animated: false)
        shell.sidebarSide = side
        shell.needsLayout = true
        shell.layoutSubtreeIfNeeded()
        (window as? CraWindow)?.positionTrafficLights()
        CraLog.note("sidebar on the \(side.rawValue)")
    }

    func installFloatingSidebar() {
        guard let window, floatingSidebar == nil else { return }
        let f = FloatingSidebarController(shell: shell, window: window, palette: { [weak self] in
            self.map { $0.sidebarUI.shownPalette(of: $0.focusedSpace) } ?? SpaceTheme.presets[0].palette
        }, makeBackground: { [store, sidebarUI] in
            SpaceBackgroundView(store: store, ui: sidebarUI, floating: true)
        })
        f.tintTransmission = SpaceBackground.transmission
        // GitHub #1277: the line around a dark floating panel can be turned off.
        f.outline = { [weak self] in self?.store.settings.floatingSidebarOutline ?? true }
        // Settings ▸ General ▸ "Show the hidden sidebar without waiting" (#1229): no wait at the edge.
        f.revealWait = { [weak self] in
            FloatingSidebarGeometry.revealWait(atOnce: self?.app.store.settings.revealHiddenSidebarAtOnce == true)
        }
        // Also over a page in full screen, where the sidebar is out of sight (#315).
        // Not while Capture is up over this window's page, whose selection runs to the edge (#1583).
        f.capturing = { [weak self] in
            guard let self, let overlay = self.captureOverlay, overlay.isOpen else { return false }
            return overlay.parentWindow === self.window
        }
        f.sidebarHidden = { [weak self] in
            self.map { FloatingSidebarGeometry.mayReveal(sidebarShown: $0.sidebarVisible, pageFullscreen: $0.shell.contentFullscreen) } ?? false
        }
        // Also while what it opened is up: its Site Control Center, and an extension's popup that hangs
        // from it (or is on its way), which lie beside it, past where the pointer sends it away (#531);
        // and while the window has no tab, which holds a hidden sidebar open (SidebarPresentation, #483).
        f.staysShown = { [weak self, weak f] in
            // While a space is being made in it (Arc's Create a Space page), it stays.
            if self?.sidebarUI.spaceCreation != nil { return true }
            // And while Edit Theme Color… is open beside it, whose changes it shows (#1144).
            if self?.window?.childWindows?.contains(where: { ($0 as? StyleEditorPanel).map { !$0.isClosing && $0.isVisible } == true }) == true { return true }
            // Its address being edited keeps it too: Arc's panel hanging from it (#691), or in place (#692).
            let addressOpen = (self?.commandBar.isOpen == true && self?.commandBar.compact == true)
                || (self?.shell.sidebarHost as? SidebarView)?.isEditingAddress == true
            // A tab's card on hover (TabHoverCard) lies beside it as a folder's preview does, and so does a favorite's
            // card (Gmail's inbox), which Arc keeps the sidebar out for until the pointer leaves the card too (#2157).
            let favoriteCard = FavoritePreviewCard.shared.hangs(from: f?.contentRoot?.window ?? f?.panelWindow)
            let keep = FloatingSidebarKeepOut(folderPreviewOpen: FolderPreviewController.shared.isOpen || TabHoverCardController.shared.isShown
                                                  || favoriteCard,
                                              siteControlsOpen: self?.siteControlCenter.isShown == true, addressOpen: addressOpen,
                                              popupAnchor: ExtensionPopupWindow.shownAnchor, panelFrame: f?.panelWindow?.frame,
                                              popupAwaitedUntil: self?.floatingSidebarPopupHold,
                                              revealedByKey: FloatingSidebarKeepOut.revealHolds(since: self?.floatingRevealedAt, now: Date(),
                                                                                                pointer: f?.pointer ?? NSEvent.mouseLocation,
                                                                                                panelFrame: f?.panelWindow?.frame),
                                              // A popover from it (Change Space Icon…'s picker) lies partly beside it (#1487), and so
                                              // does the narrow header's ••• (#1939, Arc keeps the sidebar out until it closes).
                                              // With the sidebar in the window (FloatingSidebarController.inWindow) the popover
                                              // hangs from the window instead, over the sidebar's frame.
                                              popoverOpen: FloatingSidebarKeepOut.popoverHangs(
                                                  fromPanel: Self.popoverFrames(f?.panelWindow),
                                                  fromWindow: FloatingSidebarController.inWindow ? Self.popoverFrames(self?.window) : [],
                                                  panelFrame: f?.panelWindow?.frame),
                                              // A sheet on the window (Delete Live Folder's confirmation) keeps it under the dim (#1519).
                                              sheetOpen: f?.sheetUp == true)
            if keep.revealedByKey == false { self?.floatingRevealedAt = nil }
            if keep.popupArrived { self?.floatingSidebarPopupHold = nil }
            // And while a swipe is bringing the Library in under it.
            // And while ⌘E's Site Control Center is on its way, until it opens from the sidebar (#995).
            return keep.staysOut(now: Date()) || self?.sidebarPresentation.mayRetract == false || self?.hiddenLibrary != nil
                || self?.siteControlsComing == true
        }
        // A blank window holds the sidebar open, and a sheet on it leaves the sidebar out as Arc's (#1977).
        f.heldOpen = { [weak self] in self?.sidebarPresentation.mode == .heldOpen }
        f.didAttachPanel = { [weak self] in
            // Keep the find bar above the floating sidebar.
            self?.raiseOverlayPanels()
        }
        f.didHide = { [weak self, weak f] in
            // A folder's preview hanging from it goes with it, not back with the next reveal (#1527).
            // It hangs from the window the sidebar is drawn in: its panel, or the browser window with the sidebar in it.
            FolderPreviewController.shared.hostGoesAway(f?.contentRoot?.window ?? f?.panelWindow)
            // So does a favorite's card (#2157).
            FavoritePreviewCard.shared.hostGoesAway(f?.contentRoot?.window ?? f?.panelWindow)
            self?.floatingOpenedByKey = false
            self?.floatingRevealedAt = nil
        }
        f.install()
        floatingSidebar = f
    }

    /// A press outside the sidebar's address while it is open, which never moves the keys (#691, #692):
    /// on the floating sidebar's empty space (its panel takes the keys only when a click needs them) it
    /// closes the bar, Arc's address panel or the centred one, and the sidebar stays as the pointer
    /// says; anywhere in the sidebar's window but the field it puts the address edited in place back.
    private func sidebarAddressOutsideClick(_ event: NSEvent) {
        guard let clicked = event.window else { return }
        // Its panel, or the sidebar drawn in the browser window (#1927): what the press hits there is in the sidebar.
        let floating = clicked === floatingSidebar?.panelWindow || floatingSidebar?.contentRoot.map { root in
            root.window === clicked && clicked.contentView?.superview?.hitTest(event.locationInWindow)?.isDescendant(of: root) == true
        } == true
        if SidebarAddressOutsideClick.closesBar(barOpen: commandBar.isOpen, inFloatingSidebar: floating) {
            if event.type == .leftMouseDown { commandBarClosingClick.panelClosed(byMouseDownAt: event.timestamp) }
            commandBarLostKeysTo = .barsWindow
            commandBar.close()
        }
        guard let sidebar = shell.sidebarHost as? SidebarView else { return }
        let onField = sidebar.addressFrameOnScreen?.contains(clicked.convertPoint(toScreen: event.locationInWindow)) ?? false
        if SidebarAddressOutsideClick.endsEdit(editing: sidebar.isEditingAddress, inSidebarsWindow: clicked === sidebar.window, onField: onField) {
            sidebar.endAddressEditing()
        }
    }

    /// Pages and DevTools are separate Chromium child windows, and Chromium drops a
    /// click on a window that isn't key. In Chrome they share one window, so moving
    /// between the page and DevTools never costs a click: make the target key first.
    /// Only while focus is already inside this window; a click into an inactive Cra
    /// still just activates it, like Chrome.
    func installChildClickMonitor() {
        childClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            if let self, self.pressEndsSpaceSwipe(event) { return nil }
            self?.sidebarAddressOutsideClick(event)
            // A press on a Peek's card drawn in this window gives its page the keys, as making its own window key did.
            if let self, event.window === self.window, let peek = self.peeks.first(where: { $0.inWindowTakes(event) }), !peek.hasKeysInWindow { peek.focusPage() }
            guard let self, let window = self.window, let target = event.window, target.parent === window,
                  target !== self.overlayPanel, !target.isKeyWindow, target.canBecomeKey, NSApp.isActive,
                  let key = NSApp.keyWindow, key === window || key.parent === window else { return event }
            target.makeKey()
            return event
        }
        // A mouse's back and forward buttons over the sidebar switch spaces, like Arc's
        // SidebarView (issue #233); over a page they stay Chromium's history back and forward.
        // Middle-click on a sidebar tab closes it, like Arc and Chrome. Anywhere else, a page
        // included, the click goes on to whatever is under it. The row is found under the click
        // itself: a remembered hover outlived its row when the tab joined a split, and a middle
        // click inside a split pane closed that tab (GitHub #208).
        middleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] event in
            guard let self else { return event }
            if self.mouseButtonSwitchesSpace(event.buttonNumber, event) { return nil }
            // The press only brought the strip home, so its release closes nothing.
            if event.buttonNumber == 2, self.middlePressDropped {
                self.middlePressDropped = false
                return nil
            }
            guard event.buttonNumber == 2, let window = self.window, let target = event.window,
                  target === window || target.parent === window,
                  let id = SpaceListView.tabID(under: event) else { return event }
            self.middleClickClose(id)
            return nil
        }
    }

    /// A swipe can lose its last event. A left, right or middle press on the strip gives it its clicks back before AppKit
    /// finds the pressed tile or row. True when the press does only that: a long pull can put a different tab under the
    /// pointer when the strip goes home.
    private func pressEndsSpaceSwipe(_ event: NSEvent) -> Bool {
        if event.type == .otherMouseDown {
            // The back and forward buttons switch spaces on their release, wherever over the sidebar they are.
            guard event.buttonNumber == 2 else { return false }
            middlePressDropped = false
        }
        guard sidebarUI.spaceSwipe != 0, let sidebar = shell.sidebarHost as? SidebarView,
              let pressed = sidebar.spaceViewAtPress(event) else { return false }
        endSpaceSwipe(interrupted: true)
        guard sidebar.spaceViewAtPress(event) !== pressed else { return false }
        middlePressDropped = event.type == .otherMouseDown
        return true
    }

    /// What the row's hover button does: close every picked tab when this is one of them;
    /// the open pinned tab unloads and stays pinned, another pinned tab is archived.
    /// A Favorite's tile does what its menu's Close Tab does: a loaded one unloads and stays, and the tab
    /// shown before it comes back; one not loaded has nothing to close.
    private func middleClickClose(_ id: UUID) {
        if store.isFavorite(id) {
            if store.isSelected(id, window: windowID) || sidebarUI.loadedTabIDs.contains(id) {
                closeTab(id, fromItsMenu: true, asking: true)
            }
            return
        }
        let group = sidebarUI.group(for: id, in: store)
        withAnimation(.snappy(duration: 0.22, extraBounce: 0)) {
            if group.count == 1, store.isPinned(id), selectedTabID != id {
                store.archiveTab(id, reason: .manual)
            } else {
                let open = selectedTabID
                for t in group.filter({ $0 != open }) + group.filter({ $0 == open }) { closeTab(t, asking: true) }
                sidebarUI.multiSelection.subtract(group)
            }
        }
    }

    /// Two-finger swipes over the sidebar page between spaces the way Dia does
    /// (ARCUI.PageSwipeController): the sidebar strip and the window tint follow the
    /// fingers 1:1, rubber-band past the first and last space, tick a haptic detent at
    /// each page, and on release a zero-bounce spring carries the release speed onto a
    /// page. A gesture locks to one axis early, so vertical list scrolling is untouched.
    func installSwipeMonitor() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            // Any new gesture ends the last space swipe. Pages are child windows (and every
            // main window has this monitor), so a scroll that starts there never reaches the
            // phase switch below; a stale .horizontal would eat the page's momentum and
            // scrolling would stop dead the moment the fingers lift.
            if event.phase == .began || event.phase == .mayBegin {
                // A swipe whose end never came (a view took the gesture's last events) is let go
                // now, so the sidebar isn't left between two pages.
                if self.swipeTracking { self.endSpaceSwipe() }
                if self.creationSwiping { self.endCreationSwipe() }
                self.swipeAxis = .vertical
            }
            // A mouse wheel only ever scrolls.
            if !event.hasPreciseScrollingDeltas { self.listScrolled(event) }
            // The momentum tail of a space swipe belongs to the swipe, not the tab list.
            if !event.momentumPhase.isEmpty {
                if self.swipeAxis == .horizontal { return nil }
                if self.isOverSidebar(event) { self.listScrolled(event) }
                return event
            }
            // Sideways wheels and Shift + wheel page over the sidebar (#93, #925), including
            // the phase-less pixel events sent by smoothing software (#746), unless Swipe between spaces is off (#1003).
            if let dx = self.sidebarWheelLines(event) {
                return self.wheelSwitchesSpace(event, dx: dx) ? nil : event
            }
            // The floating sidebar is in its own panel (FloatingSidebarController): its swipes
            // come from that window.
            let host = self.shell.sidebarHost
            guard event.window === self.window || (event.window != nil && event.window === host.window),
                  event.hasPreciseScrollingDeltas else { return event }
            switch event.phase {
            case .mayBegin, .began:
                let inSidebar = (self.shell.sidebarVisible || self.shell.floatingSidebar) && event.window === host.window
                    && host.bounds.contains(host.convert(event.locationInWindow, from: nil))
                // In the Library a swipe can only take it back out; on the Spaces page the cards
                // scroll first, and only a swipe that starts with them at their end leaves (Arc).
                var overSidebar = inSidebar
                if inSidebar, let page = self.sidebarUI.libraryPage {
                    overSidebar = page != .spaces || self.spacesStripAtEnd(event)
                }
                // A row of spaces too long for the dock scrolls (Arc, #2429).
                if overSidebar, SpaceDockView.scrollsRow(at: event.locationInWindow, in: event.window) { overSidebar = false }
                self.swipeAxis = overSidebar ? .undecided : .vertical
                if overSidebar { self.hideListKnobs(at: event.timestamp) }
                self.swipeX = 0
                self.swipeY = 0
                return event
            case .changed:
                switch self.swipeAxis {
                case .vertical:
                    if self.isOverSidebar(event) { self.listScrolled(event) }
                    return event
                case .undecided:
                    self.swipeX += event.scrollingDeltaX
                    self.swipeY += event.scrollingDeltaY
                    guard max(abs(self.swipeX), abs(self.swipeY)) > 6 else { return event }
                    // One space still swipes, in a floating sidebar too.
                    guard abs(self.swipeX) > abs(self.swipeY) * 1.2, self.swipePages != .none,
                          // At the Spaces page's end a swipe back along the cards scrolls them.
                          !(self.sidebarUI.libraryPage == .spaces && self.swipeX > 0) else {
                        self.swipeAxis = .vertical
                        self.listScrolled(event)
                        return event
                    }
                    // On Arc's Create a Space page a swipe back takes the page out under the fingers,
                    // and no swipe pages the spaces under it.
                    if self.sidebarUI.spaceCreation != nil {
                        self.swipeAxis = .horizontal
                        self.beginCreationSwipe()
                        self.trackCreationSwipe(by: self.swipeX, at: event.timestamp)
                        return nil
                    }
                    self.swipeAxis = .horizontal
                    HitchMonitor.mark("swipe-begin")
                    self.beginSpaceSwipe()
                    self.trackSpaceSwipe(by: self.swipeX, at: event.timestamp)
                    return nil
                case .horizontal:
                    if self.creationSwiping {
                        self.trackCreationSwipe(by: event.scrollingDeltaX, at: event.timestamp)
                    } else {
                        self.trackSpaceSwipe(by: event.scrollingDeltaX, at: event.timestamp)
                    }
                    return nil
                }
            case .ended, .cancelled:
                if self.swipeAxis != .vertical { self.showListKnobs(after: ListKnobGate.shownAfterScroll) }
                guard self.swipeAxis == .horizontal else { return event }
                self.swipeLiftTime = event.timestamp
                if self.creationSwiping { self.endCreationSwipe() } else { self.endSpaceSwipe() }
                return nil
            default:
                return event
            }
        }
    }

    /// Two fingers touched over the sidebar: the knob hides, unless it already shows (#544).
    private func hideListKnobs(at time: TimeInterval) {
        listKnob.touched(at: time)
        guard listKnob.hidden else { return }
        swipeKnobReveal?.cancel()
        swipeKnobReveal = nil
        showKnobsAsTheGateSays()
    }

    /// Each knob as ListKnobGate says: the overlay one hidden from a touch, the legacy one for a swipe (#1319).
    private func showKnobsAsTheGateSays() {
        SidebarScroller.hiddenForSwipe = !listKnob.shows(legacy: false)
        SidebarScroller.legacyHiddenForSwipe = !listKnob.shows(legacy: true)
    }

    /// A list scrolled, under the fingers, by its momentum or by a wheel: its knob shows.
    private func listScrolled(_ event: NSEvent) {
        swipeKnobReveal?.cancel()
        swipeKnobReveal = nil
        listKnob.listScrolled(at: event.timestamp)
        showKnobsAsTheGateSays()
    }

    /// After `delay` seconds: by then the knob AppKit flashed at the touch has faded out.
    private func showListKnobs(after delay: TimeInterval) {
        swipeKnobReveal?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.listKnob.reveal()
            self?.showKnobsAsTheGateSays()
        }
        swipeKnobReveal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func beginSpaceSwipe() {
        FolderPreviewController.shared.sidebarWillMove(sidebarUI)
        swipeKnobReveal?.cancel()
        swipeKnobReveal = nil
        listKnob.beganSpaceSwipe()
        showKnobsAsTheGateSays()
        swipeTracking = true
        swipeTravel = 0
        swipeSamples = []
        swipeLiftTime = nil
        swipeHaptics = PageDetentHaptics()
        sidebarUI.spaceSettleVelocity = 0
        // A swipe during a Library settle picks it up where it shows.
        librarySwipeToward = librarySettleSpring?.target
        stopLibrarySettle()
        let shown = liveLibraryReveal
        librarySwipeFrom = nil
        swipeSpent = false
        swipeEnds = SidebarSwipeEnds()
        if shell.floatingSidebar || hiddenLibrary != nil {
            // Hidden and out over the page: from the first space the Library comes in docked (Arc).
            if hiddenLibrary != nil || LibrarySwipe.startsFromHiddenSidebar(floatingShown: floatingSidebar?.isShown == true,
                                                                            onFirstSpace: swipeSpaces.index == 0) {
                // Its view is made once the fingers head that way (trackLibrarySwipe), not for every swipe.
                if hiddenLibrary == nil {
                    sidebarUI.libraryRevealPage = offeredLibraryPage(sidebarUI.lastLibraryPage)
                    sidebarUI.libraryRevealWidth = libraryWidth(sidebarUI.libraryRevealPage)
                    sidebarUI.libraryRevealBase = 0
                }
                librarySwipeFrom = shown ?? 0
            }
            swipeHaptics = PageDetentHaptics(page: LibrarySwipe.detentPage(reveal: librarySwipeFrom ?? 0))
            return
        }
        guard shell.sidebarVisible || sidebarUI.libraryPage != nil else { return }
        if let page = sidebarUI.libraryPage {
            prepareLibraryReveal(page)
            librarySwipeFrom = shown ?? 1
        } else if shown != nil || swipeSpaces.index == 0 {
            // The Library button slides it in from any space.
            prepareLibraryReveal(sidebarUI.lastLibraryPage)
            librarySwipeFrom = shown ?? 0
        }
        // The Library is the page before the first space, but no detent of its own: Arc's swipe into it and
        // out gives no tick (#942).
        swipeHaptics = PageDetentHaptics(page: LibrarySwipe.detentPage(reveal: librarySwipeFrom ?? 0))
    }

    /// The spaces a sideways swipe pages between: the window's place among them and how many there are. An
    /// incognito window has its one space, after its Library (LibrarySwipe.pages, #942).
    private var swipeSpaces: (index: Int, count: Int) {
        if swipePages == .libraryOnly { return (0, 1) }
        return (store.spaceOrder.firstIndex(of: focusedSpaceID) ?? 0, store.spaceOrder.count)
    }
    /// cra://debug?swipePages (#1003): what a sideways swipe over this window's sidebar may page through.
    var debugSwipePages: String { "\(swipePages)" }

    /// The lines a wheel event pages by over this window's sidebar, nil with Swipe between spaces off (#1003).
    private func sidebarWheelLines(_ event: NSEvent) -> CGFloat? {
        event.sidebarPagingLines(swipeOff: !store.settings.swipeBetweenSpaces)
    }

    /// cra://debug?wheelPages (#1003): the lines a mouse's sideways wheel flick of three lines pages by over this
    /// window's sidebar, "none" when the window leaves it to the list.
    var debugWheelPages: String {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: -3, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return "no event" }
        return sidebarWheelLines(event).map { "\(Int($0))" } ?? "none"
    }

    private var swipePages: LibrarySwipe.Pages {
        LibrarySwipe.pages(incognito: isIncognito, blank: isBlank, swipeOff: !store.settings.swipeBetweenSpaces)
    }

    /// The page an asked-for Library page is in this window: an incognito window's Library has three (#942).
    private func offeredLibraryPage(_ page: LibraryPage) -> LibraryPage { LibraryPage.shown(page, incognito: isIncognito) }

    /// A sidebar swipe's tick: a page detent (`.alignment`) or the new-space ring filling or emptying (`.generic`).
    /// Settings' "Haptic feedback when switching spaces" off, none (#1392).
    /// `lifted`: asked for once the fingers are off the trackpad, which then can't tap (#1392).
    private func performSwipeHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment, lifted: Bool = false) {
        guard store.settings.hapticFeedbackOnSpaceSwipe else { return }
        SidebarSwipeTick.count += 1
        if lifted { SidebarSwipeTick.lifted += 1 }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    // MARK: Swiping into the Library (LibrarySwipe)


    private func libraryPageCardOrigin() -> CGFloat? {
        shell.layoutSubtreeIfNeeded()
        return shell.paneCards.first.map { $0.convert(NSPoint.zero, to: shell).x }
    }

    func pinSidebarFromLibrary(_ page: LibraryPage) {
        // Pinning the sidebar from the Library brings back the tab list in place.
        let reveal = sidebarUI.libraryReveal ?? 1
        let drawnWidth = shell.sidebarWidth
        let before = libraryPageCardOrigin()
        sidebarUI.libraryOpenedFromHidden = false
        store.chooseSidebar(visible: true, window: windowID)
        prepareLibraryReveal(page)
        let base = sidebarUI.libraryRevealBase
        let width = sidebarUI.libraryRevealWidth
        libraryPinStart = .init(reveal: reveal, drawnWidth: drawnWidth, base: base, library: width)
        stopLibrarySettle()
        librarySwipeFrom = nil
        swipeTracking = false
        setLibraryReveal(reveal)
        CraLog.note("library pin width: \(Int(drawnWidth.rounded())) to \(Int(shell.sidebarWidth.rounded()))")
        if let before, let after = libraryPageCardOrigin() {
            let shift = abs(after - before)
            CraLog.note("library pin page shift: \(String(format: "%.1f", shift)) pt")
        }
        settleLibrary(from: reveal, velocity: 0, to: 0)
    }

    /// Start a real close settle from the reveal a scenario is holding.
    func debugSettleLibraryClosed() {
        guard sidebarUI.libraryOpenedFromHidden, let reveal = sidebarUI.libraryReveal else { return }
        librarySwipeFrom = nil
        swipeTracking = false
        settleLibrary(from: reveal, velocity: 0, to: 0)
        CraLog.note("library close settle started")
    }

    private func prepareLibraryReveal(_ page: LibraryPage, fade: LibrarySwipe.ContentFade = .swipe) {
        let page = offeredLibraryPage(page)
        sidebarUI.libraryRevealPage = page
        sidebarUI.libraryRevealWidth = libraryWidth(page)
        // A Library that brought out a hidden sidebar has no tab list beside it to slide back to.
        sidebarUI.libraryRevealBase = sidebarUI.libraryOpenedFromHidden ? 0 : CGFloat(store.prefs.sidebarWidth)
        // A gesture that catches an existing slide keeps the fade it was already drawing.
        if sidebarUI.libraryReveal == nil { sidebarUI.libraryContentFade = fade }
    }

    // MARK: Into the Library from a hidden sidebar (LibrarySwipe, "From a hidden sidebar")

    /// The reveal a swipe or a settle shows, whichever sidebar it started from.
    private var liveLibraryReveal: CGFloat? { hiddenLibrary?.reveal ?? sidebarUI.libraryReveal }

    private func prepareHiddenLibraryReveal(_ page: LibraryPage) {
        guard hiddenLibrary == nil, let sidebar = shell.sidebarHost as? SidebarView else { return }
        let page = offeredLibraryPage(page)
        let width = libraryWidth(page)
        let view = sidebar.makeDetachedLibrary(page)
        shell.addSubview(view, positioned: .below, relativeTo: shell.resizeHandle)
        hiddenLibrary = (view, page, width, 0)
        sidebarUI.libraryRevealPage = page
        sidebarUI.libraryRevealWidth = width
        sidebarUI.libraryRevealBase = 0
        if EmbeddedPages.isEnabled { shell.freezePages() }
        setLibraryReveal(0)
    }

    /// Landed from a hidden sidebar: the floating sidebar is out of sight by now, so the sidebar goes
    /// home and docks with the Library in it, where the swipe left it. Leaving it hides the sidebar again.
    private func landLibraryFromHidden(_ view: LibraryView, page: LibraryPage, width: CGFloat) {
        dismissSpaceStyleEditor()
        var instant = Transaction()
        instant.disablesAnimations = true
        floatingSidebar?.hide(animated: false)
        sidebarUI.libraryOpenedFromHidden = true
        sidebarUI.lastLibraryPage = page.remembered
        sidebarUI.downloadsListOpen = false
        commandBar.close()
        shell.sidebarResizable = false
        (shell.sidebarHost as? SidebarView)?.adoptLibrary(view, page: page)
        withTransaction(instant) { sidebarUI.libraryPage = page }
        shell.sidebarWidth = width
        setSidebarVisibleInPlace(true)
        window?.makeKey()
        CraLog.note("library swipe from the hidden sidebar: lands docked \(Int(width)) pt wide")
    }

    /// The sidebar docked or hidden with no slide of its own: a Library swipe has already moved the
    /// Library and the page to where that leaves them.
    private func setSidebarVisibleInPlace(_ visible: Bool) {
        lastSidebarVisible = visible
        sidebarVisible = visible
        shell.sidebarVisible = visible
        shell.floatingSidebar = false
        (window as? CraWindow)?.trafficLightsHidden = !visible
        floatingSidebar?.sidebarVisibilityChanged()
        shell.needsLayout = true
        shell.layoutSubtreeIfNeeded()
    }

    /// A mouse's back button over the floating sidebar: the same way in, from rest.
    private func slideLibraryFromHidden() {
        guard hiddenLibrary == nil else { return }
        prepareHiddenLibraryReveal(sidebarUI.lastLibraryPage)
        guard hiddenLibrary != nil else { return showLibrary(sidebarUI.lastLibraryPage) }
        settleLibrary(from: 0, velocity: 0, to: 1)
    }

    /// Scenario hook: the Library held at reveal `r` on its way in from a hidden sidebar, and where
    /// that puts it, the page and the floating sidebar; `lift` lets go.
    func debugHiddenLibraryReveal(_ r: CGFloat, lift: Bool) {
        if lift {
            guard hiddenLibrary != nil else { return CraLog.note("hidden library reveal: none to let go") }
            swipeSamples = []
            endSpaceSwipe()
            return
        }
        if hiddenLibrary == nil {
            beginSpaceSwipe()
            if librarySwipeFrom != nil, shell.floatingSidebar { prepareHiddenLibraryReveal(sidebarUI.lastLibraryPage) }
        }
        guard let h = hiddenLibrary else { swipeTracking = false; return CraLog.note("hidden library reveal: not offered") }
        setLibraryReveal(r)
        shell.layoutSubtreeIfNeeded()
        let page = shell.frames(sidebarVisible: shell.sidebarVisible, floating: shell.floatingSidebar, fullscreen: shell.contentFullscreen,
                                width: shell.sidebarWidth).content.minX
        CraLog.note("hidden library reveal \(String(format: "%.2f", Double(r))): library x=\(Int(h.view.frame.minX.rounded())) w=\(Int(h.width))"
            + " page x=\(Int(page.rounded())) floating back=\(floatingSidebar?.retreatReadout ?? 0)")
    }

    /// Scenario hook (#942): the Library held at reveal `r` in a docked sidebar, as a swipe holds it, and where that
    /// puts it, the space's content and the rail (SidebarView.debugLibraryReveal); `lift` lets go there.
    func debugLibraryReveal(_ r: CGFloat, lift: Bool) {
        if lift {
            guard librarySwipeFrom != nil else { return CraLog.note("library reveal: none to let go") }
            swipeSamples = []
            endSpaceSwipe()
            return
        }
        if librarySwipeFrom == nil { beginSpaceSwipe() }
        guard librarySwipeFrom != nil, hiddenLibrary == nil, !shell.floatingSidebar else {
            swipeTracking = false
            return CraLog.note("library reveal: not offered")
        }
        setLibraryReveal(r)
        shell.layoutSubtreeIfNeeded()
        let edge = shell.frames(sidebarVisible: shell.sidebarVisible, floating: shell.floatingSidebar, fullscreen: shell.contentFullscreen,
                                width: shell.sidebarWidth).content.minX
        CraLog.note("library " + ((shell.sidebarHost as? SidebarView)?.debugLibraryReveal() ?? "no sidebar")
            + String(format: " page edge=%.2f", Double(edge)))
    }

    /// Shows reveal `r`, and like Arc the sidebar widens with it, from its own width to the
    /// Library's, so the Library lands at its width with nothing left to resize.
    private func setLibraryReveal(_ r: CGFloat) {
        if var h = hiddenLibrary {
            h.reveal = r
            hiddenLibrary = h
            let x = LibrarySwipe.libraryX(reveal: r, base: 0, library: h.width)
            h.view.frame = shell.sidebarSide.place(NSRect(x: x, y: 0, width: h.width, height: shell.bounds.height), in: shell.bounds)
            shell.libraryRevealFromHidden = (r, h.width)
            floatingSidebar?.retreatForLibrary(reveal: r, libraryWidth: h.width)
            positionLibraryWindowControls(reveal: r, base: 0, width: h.width, detached: true)
            return
        }
        // Embedded pages keep their size under their cards until the swipe lands.
        if sidebarUI.libraryReveal == nil, EmbeddedPages.isEnabled { shell.freezePages() }
        sidebarUI.libraryReveal = r
        let base = sidebarUI.libraryRevealBase, library = sidebarUI.libraryRevealWidth
        let correction = libraryPinStart.map { $0.widthCorrection * $0.remaining(at: r) } ?? 0
        shell.sidebarWidth = LibrarySwipe.sidebarWidth(reveal: r, base: base, library: library) + correction
        if libraryPinStart == nil, !shell.floatingSidebar {
            positionLibraryWindowControls(reveal: r, base: base, width: library)
        } else {
            (window as? CraWindow)?.dockedLibraryControls = nil
        }
    }

    private func positionLibraryWindowControls(reveal: CGFloat, base: CGFloat, width: CGFloat, detached: Bool = false) {
        guard let chrome = window as? CraWindow else { return }
        if !shell.contentFullscreen {
            let fade = sidebarUI.libraryContentFade
            let controls = LibrarySwipe.dockedWindowControls(reveal: reveal, base: base, library: width,
                                                           side: shell.sidebarSide, windowWidth: shell.bounds.width,
                                                           detached: detached, fade: fade)
            let spaceRow = !detached && LibrarySwipe.spaceTitleOpacity(reveal: reveal, base: base, fade: fade) != nil
            chrome.dockedLibraryControls = .init(offset: controls.offset, opacity: controls.opacity,
                                                showsSpaceRow: spaceRow)
        } else {
            chrome.dockedLibraryControls = nil
        }
    }

    /// A tab, a folder or a link is held in a drag, from this window or from elsewhere.
    private var dragsOverSidebar: Bool {
        SidebarSwipeEnds.dragging(row: sidebarUI.draggingID != nil, overList: sidebarUI.listDrop != nil,
                                  pressedMouseButtons: NSEvent.pressedMouseButtons)
    }

    /// Asked at each event of a swipe and at its lift: a drag closes the Library and New Space to it
    /// (SidebarSwipeEnds). A Library that is part of the way in slides back out, and the rest of the swipe does nothing.
    private func closeSwipeEndsInDrag() {
        guard !swipeSpent else { return }
        switch swipeEnds.library(dragging: dragsOverSidebar, reveal: liveLibraryReveal, inLibrary: sidebarUI.libraryPage != nil) {
        case .open: break
        case .closed: librarySwipeFrom = nil
        case .goesBack(let reveal):
            librarySwipeFrom = nil
            swipeSpent = true
            settleLibrary(from: reveal, velocity: 0, to: 0)
        }
        if swipeEnds.closed { setNewSpacePull(0) }
    }

    /// Past the first space the fingers pull the Library in like the page before it; in the
    /// Library they push it back out. Returns false when the swipe is one between spaces.
    private func trackLibrarySwipe() -> Bool {
        guard let from = librarySwipeFrom else { return false }
        let width = sidebarUI.libraryRevealWidth
        guard let r = LibrarySwipe.reveal(from: from, travel: swipeTravel, width: width, toward: librarySwipeToward) else {
            // Back on the space and beyond: the swipe heads for the next space instead. One that
            // caught the Library sliding out lets it land first and pages with what's left.
            if from != 0 {
                swipeTravel = LibrarySwipe.travelPastSpace(from: from, travel: swipeTravel, width: width)
                librarySwipeFrom = 0
                librarySwipeToward = nil
                // Out to a hidden sidebar there is no next space on show to go on to.
                let toHidden = sidebarUI.libraryOpenedFromHidden
                finishLibrarySwipe(at: 0)
                if toHidden {
                    librarySwipeFrom = nil
                    swipeSpent = true
                    return true
                }
            } else if hiddenLibrary != nil {
                finishLibrarySwipe(at: 0)
            } else if sidebarUI.libraryReveal != nil {
                setLibraryReveal(0)
                sidebarUI.libraryReveal = nil
                (window as? CraWindow)?.dockedLibraryControls = nil
                shell.thawPages()
            }
            return false
        }
        if sidebarUI.spaceSwipe != 0 { sidebarUI.spaceSwipe = 0 }
        // Back toward the Library after heading for the next space, in a floating sidebar.
        if shell.floatingSidebar, hiddenLibrary == nil {
            prepareHiddenLibraryReveal(sidebarUI.lastLibraryPage)
            guard hiddenLibrary != nil else { return false }
        }
        setLibraryReveal(r)
        if swipeHaptics.track(position: CGFloat(LibrarySwipe.detentPage(reveal: r)), pages: -1...0) { performSwipeHaptic() }
        return true
    }

    /// The release settles on the space swipe's spring, frame by frame on the display link.
    private func endLibrarySwipe(_ r: CGFloat) {
        librarySwipeFrom = nil
        let width = sidebarUI.libraryRevealWidth
        // A rest before the lift ends the flick, as in Arc; a lift with no time of its own (a debug hook) keeps them.
        let samples = swipeLiftTime.map { LibrarySwipe.releaseSamples(swipeSamples, liftedAt: $0) } ?? swipeSamples
        swipeLiftTime = nil
        let velocity = LibrarySwipe.velocity(samples: samples, width: width)
        let target = LibrarySwipe.target(reveal: r, velocity: velocity)
        if swipeHaptics.land(on: LibrarySwipe.detentPage(reveal: target)) { performSwipeHaptic(lifted: true) }
        settleLibrary(from: r, velocity: velocity, to: target)
    }

    /// The Library button: the same spring from rest, or turned around from where a settle is.
    private func slideLibrary(to target: CGFloat) {
        if let s = librarySettleSpring {
            let t = CGFloat(s.clock.elapsed(now: CACurrentMediaTime()))
            let r = LibrarySwipe.settle(from: s.from, velocity: s.velocity, to: s.target, at: t)
            settleLibrary(from: r, velocity: LibrarySwipe.settleVelocity(from: s.from, velocity: s.velocity, to: s.target, at: t), to: target)
            return
        }
        let from: CGFloat = sidebarUI.libraryPage == nil ? 0 : 1
        guard from != target else { return }
        prepareLibraryReveal(sidebarUI.libraryPage ?? sidebarUI.lastLibraryPage, fade: .button)
        setLibraryReveal(from)
        settleLibrary(from: from, velocity: 0, to: target)
    }

    private func settleLibrary(from r: CGFloat, velocity: CGFloat, to target: CGFloat) {
        // Arc begins pulling in the editor on a committed release, while the Library is still
        // moving. Waiting for finishLibrarySwipe left it full-size over an almost-open Library.
        // A release back to the same surface (a cancelled swipe) keeps the editor.
        if (target >= 1) != (sidebarUI.libraryPage != nil) { dismissSpaceStyleEditor() }
        libraryMaskTrailFrames = 0
        librarySettleFrames = 0
        let clock = SettleClock(started: CACurrentMediaTime())
        librarySettleSpring = (clock: clock, from: r, velocity: velocity, target: target)
        if librarySettleLink == nil {
            let link = shell.displayLink(target: self, selector: #selector(stepLibrarySettle))
            link.add(to: .main, forMode: .common)
            librarySettleLink = link
        }
        // A display link gives no frames while the display sleeps: a settle that never drew lands at once, or the
        // Library would stay on its way in and its button do nothing (#726).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let s = self.librarySettleSpring, s.clock == clock, s.clock.origin == nil else { return }
            CraLog.note("library slide drew no frame in 0.5 s: lands \(s.target >= 1 ? "in" : "out") at once")
            self.stopLibrarySettle()
            self.finishLibrarySwipe(at: s.target)
        }
    }

    @objc private func stepLibrarySettle(_ link: CADisplayLink) {
        guard var s = librarySettleSpring else { return stopLibrarySettle() }
        // Timed from its first frame, as the space pager's (SettleClock, #613).
        let t = CGFloat(s.clock.elapsed(atFrame: link.targetTimestamp, interval: link.targetTimestamp - link.timestamp))
        librarySettleSpring = s
        if LibrarySwipe.isSettled(from: s.from, velocity: s.velocity, to: s.target, at: t, width: sidebarUI.libraryRevealWidth) {
            stopLibrarySettle()
            // A scenario's proof that it moved, not appeared (#726).
            let hidden = hiddenLibrary != nil || sidebarUI.libraryOpenedFromHidden
            CraLog.note("library slid \(s.target >= 1 ? "in" : "out")\(hidden ? (s.target >= 1 ? " from" : " to") + " the hidden sidebar" : "")"
                        + " on \(librarySettleFrames) frames over \(Int((t * 1000).rounded())) ms"
                        + (s.target >= 1 ? ", page \((sidebarUI.libraryPage ?? sidebarUI.libraryRevealPage).rawValue)" : ""))
            finishLibrarySwipe(at: s.target)
        } else {
            // The last frame's narrowing: the space pages' mask must already be the column's, or the next space's
            // column shows past its edge (#679, #717).
            if (shell.sidebarHost as? SidebarView)?.pagesMaskTrails == true { libraryMaskTrailFrames += 1 }
            setLibraryReveal(LibrarySwipe.settle(from: s.from, velocity: s.velocity, to: s.target, at: t))
            librarySettleFrames += 1
        }
    }

    private func stopLibrarySettle() {
        librarySettleSpring = nil
        librarySettleLink?.invalidate()
        librarySettleLink = nil
    }

    /// Landed: the window is in the Library or on the space, at the width the swipe ends on.
    private func finishLibrarySwipe(at target: CGFloat) {
        if let h = hiddenLibrary {
            hiddenLibrary = nil
            shell.libraryRevealFromHidden = nil
            if target >= 1 {
                positionLibraryWindowControls(reveal: 1, base: 0, width: h.width)
                landLibraryFromHidden(h.view, page: h.page, width: h.width)
            } else {
                h.view.removeFromSuperview()
                floatingSidebar?.retreatForLibrary(reveal: 0, libraryWidth: h.width)
                CraLog.note("library swipe from the hidden sidebar: back to the space")
            }
            (window as? CraWindow)?.dockedLibraryControls = nil
            shell.thawPages()
            return
        }
        var instant = Transaction()
        instant.disablesAnimations = true
        let width: CGFloat
        if target >= 1 {
            let page = sidebarUI.libraryPage ?? sidebarUI.libraryRevealPage
            if sidebarUI.libraryPage == nil {
                dismissSpaceStyleEditor()
                sidebarUI.lastLibraryPage = page.remembered
                sidebarUI.downloadsListOpen = false
                commandBar.close()
                shell.sidebarResizable = false
                withTransaction(instant) { sidebarUI.libraryPage = page }
                window?.makeKey()
            }
            width = libraryWidth(page)
        } else {
            if sidebarUI.libraryPage != nil {
                dismissSpaceStyleEditor()
                withTransaction(instant) { sidebarUI.libraryPage = nil }
                shell.sidebarResizable = true
                currentBrowser?.setFocused(true)
            }
            width = CGFloat(store.prefs.sidebarWidth)
        }
        libraryPinStart = nil
        sidebarUI.libraryReveal = nil
        shell.sidebarWidth = width
        if target < 1, sidebarUI.libraryOpenedFromHidden {
            // It came out of a hidden sidebar, and that is where leaving it goes back to (Arc).
            sidebarUI.libraryOpenedFromHidden = false
            let chrome = window as? CraWindow
            // Keep the native buttons parked across the handoff to the hidden sidebar.
            if chrome?.dockedLibraryControls != nil {
                chrome?.dockedLibraryControls = .init(offset: 0, opacity: 0)
            }
            setSidebarVisibleInPlace(false)
            // Two fingers move no pointer: one resting in the edge strip brought the sidebar straight
            // back out over the page (#635).
            floatingSidebar?.waitForPointerToMove()
            if sidebarPresentation.mode == .heldOpen {
                floatingSidebar?.show(why: "returning from the Library to an empty space")
            }
            // The column has just narrowed from the Library's width; the next space's column lies past its edge (#679).
            let trails = (shell.sidebarHost as? SidebarView)?.pagesMaskTrails == true
            CraLog.note("library left by a swipe: the sidebar hides again, the space pages' mask \(trails ? "trails" : "follows") the column")
        } else if target < 1 {
            // Left in place (its button, ⇧⌘L, a swipe): the column narrows to the tab list's width with the next
            // space's column right past its edge, over the page (#717).
            shell.layoutSubtreeIfNeeded()
            let trails = (shell.sidebarHost as? SidebarView)?.pagesMaskTrails == true || libraryMaskTrailFrames > 0
            CraLog.note("library left in place: the space pages' mask \(trails ? "trails" : "follows") the column"
                        + (libraryMaskTrailFrames > 0 ? " on \(libraryMaskTrailFrames) frames" : ""))
        }
        (window as? CraWindow)?.dockedLibraryControls = nil
        shell.thawPages()
    }

    /// The Spaces page's cards under the pointer are scrolled to their end (or there are none).
    private func spacesStripAtEnd(_ event: NSEvent) -> Bool {
        // Arc ignores a swipe over the Library's rail.
        guard let strip = spacesStrip(at: event) else { return false }
        let clip = strip.contentView
        return clip.bounds.minX >= (strip.documentView?.frame.width ?? 0) - clip.bounds.width - 1
    }

    /// Whether the Spaces page's cards under the pointer can still scroll the way a wheel of `dx`
    /// moves them (a negative `dx` toward the last card, as the scroll view applies it).
    private func spacesStripCanScroll(_ event: NSEvent, dx: CGFloat) -> Bool {
        guard let strip = spacesStrip(at: event) else { return false }
        return dx < 0 ? !spacesStripAtEnd(event) : strip.contentView.bounds.minX > 1
    }

    /// The Spaces page's row of cards under the pointer.
    private func spacesStrip(at event: NSEvent) -> NSScrollView? {
        guard let root = shell.sidebarHost.window?.contentView?.superview else { return nil }
        var v = root.hitTest(event.locationInWindow)
        while let view = v, !(view is NSScrollView && (view as? NSScrollView)?.hasHorizontalScroller == true) { v = view.superview }
        return v as? NSScrollView
    }

    /// A mouse's back or forward button released over the sidebar (Arc's SidebarView, issue #233).
    /// Returns false for any other button, or one released anywhere else.
    func mouseButtonSwitchesSpace(_ button: Int, _ event: NSEvent) -> Bool {
        guard let offset = MouseButtonSpaceSwitch.offset(buttonNumber: button), isOverSidebar(event) else { return false }
        stepSidebarPage(offset)
        return true
    }

    /// The sidebar's previous or next page, as the wheel turns it: the Library is the page before
    /// the first space, and the ends don't wrap (Arc). `menu`: Spaces ▸ Previous/Next Space, which reach the
    /// Library the same way but wrap where the wheel stops (WheelSpaceSwitch.menuTarget, #707).
    func stepSidebarPage(_ step: Int, menu: Bool = false) {
        let order = store.spaceOrder
        // Where the Library is headed, if it is sliding.
        let inLibrary = librarySettleSpring.map { $0.target >= 1 } ?? (sidebarUI.libraryPage != nil)
        let index = order.firstIndex(of: focusedSpaceID) ?? 0
        let libraryAllowed = !dragsOverSidebar && (shell.floatingSidebar ? floatingSidebar?.isShown == true : shell.sidebarVisible)
        let page = menu
            ? WheelSpaceSwitch.menuTarget(step: step, index: index, count: order.count, inLibrary: inLibrary, libraryAllowed: libraryAllowed)
            : WheelSpaceSwitch.target(step: step, index: index, count: order.count, inLibrary: inLibrary, libraryAllowed: libraryAllowed)
        if page != nil { FolderPreviewController.shared.sidebarWillMove(sidebarUI) }
        switch page {
        case .space(let i): store.focusSpace(order[i], window: windowID)
        case .openLibrary where shell.floatingSidebar: slideLibraryFromHidden()
        case .openLibrary, .closeLibrary: toggleLibrary()
        case nil: break
        }
    }

    /// Whether `event` is over this window's sidebar, docked or floating, in a window that has
    /// spaces to switch (not a Little Window).
    private func isOverSidebar(_ event: NSEvent) -> Bool {
        let host = shell.sidebarHost
        return (shell.sidebarVisible || shell.floatingSidebar) && event.window != nil && event.window === host.window
            && host.bounds.contains(host.convert(event.locationInWindow, from: nil)) && !isStandalone
    }

    /// Whether the pointer, not the key event's window, is over this window's sidebar. A key
    /// goes to the focused page, so ⌥← from a mouse button has to be hit-tested here (issue #233).
    func pointerOverSidebar() -> Bool {
        let host = shell.sidebarHost
        guard (shell.sidebarVisible || shell.floatingSidebar), !isStandalone, let window = host.window else { return false }
        let resting = floatingSidebar?.debugRestingPointer
        let location = resting ?? NSEvent.mouseLocation
        let point = window.convertPoint(fromScreen: location)
        guard host.bounds.contains(host.convert(point, from: nil)) else { return false }
        // A scenario rests its own pointer over Cra even when this copy is behind other apps.
        return resting != nil || NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    /// Shift + wheel, or a sideways wheel, over the sidebar: past a flick the next or previous
    /// space comes in on the space change's spring, and before the first space the Library
    /// slides in, as a swipe would bring it (Arc 1.171, WheelSpaceSwitch). Returns false for a
    /// wheel the sidebar doesn't take.
    private func wheelSwitchesSpace(_ event: NSEvent, dx: CGFloat) -> Bool {
        guard isOverSidebar(event) else { return false }
        // On the Spaces page the cards scroll first; once they can't scroll that way the wheel pages,
        // which leaves the Library when it heads for the next space, and over the rail it leaves at
        // once (Arc).
        if sidebarUI.libraryPage == .spaces, spacesStripCanScroll(event, dx: dx) { return false }
        if SpaceDockView.scrollsRow(at: event.locationInWindow, in: event.window) { return false }
        let step = wheelSpaceSwitch.step(dx: dx, inverted: event.isDirectionInvertedFromDevice, at: event.timestamp)
        guard step != 0 else { return true }
        stepSidebarPage(step)
        return true
    }

    /// A space swipe of `steps` trackpad samples `dx` apart, 8 ms apart (cra://debug?swipe=).
    /// `stall` holds the main thread that many milliseconds right after the release, as a busy space switch does (#613).
    func debugSpaceSwipe(dx: CGFloat, steps: Int, stall: Int = 0, dockRelease: String? = nil, interruptVeil: Int? = nil, hold: Int = 0) {
        beginSpaceSwipe()
        for i in 1...max(1, steps) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.008 * Double(i)) { [weak self] in
                self?.trackSpaceSwipe(by: dx, at: ProcessInfo.processInfo.systemUptime)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008 * Double(steps + 1) + Double(hold) / 1000) { [weak self] in
            // The lift comes when the fingers leave, after any hold, as a trackpad's ended event does.
            self?.swipeLiftTime = ProcessInfo.processInfo.systemUptime
            // How far out the strip stood as the fingers left, in pages: what the settle has left to slide (#1700).
            if let pages = self?.sidebarUI.spaceSwipe { CraLog.note("space swipe lifted \(String(format: "%.2f", Double(abs(pages)))) pages out") }
            self?.endSpaceSwipe()
            if let dockRelease, let self {
                // Before the store observer's queued dock sync: the frame the render server can see during a stall.
                CraLog.note("space dock ink release \(dockRelease): \(SpaceDockView.debugInk(ui: self.sidebarUI) ?? "none")")
                let source = self.shell.drawnBackdrop?.source.rawValue ?? "hidden"
                CraLog.note("space backdrop release \(dockRelease): source=\(source) opaque=\(self.window?.isOpaque == true ? 1 : 0)")
                if let veil = self.shell.debugEmptyCardVeilSettle {
                    CraLog.note("empty card veil settle \(dockRelease): \(veil)")
                }
            }
            if let self, let interruptVeil {
                // Pick another Space before a frame of the release spring has a chance to finish.
                self.store.focusSpace(offset: interruptVeil, window: self.windowID)
                self.refresh()
                CraLog.note("empty card veil interrupted: \(self.shell.debugEmptyCardVeilSettle ?? "none")")
            }
            if let settle = self?.shell.debugMaterialSettle { CraLog.note("space material settle: \(settle)") }
            if stall > 0 {
                self?.shell.layoutSubtreeIfNeeded()
                Thread.sleep(forTimeInterval: Double(min(stall, 2000)) / 1000)
                if let dockRelease, let panel = self?.floatingSidebar, panel.isShown {
                    CraLog.note("floating tint during release-stall \(dockRelease): \(panel.tintCoverageReadout)")
                }
            }
        }
    }

    func updateSpaceSwipeBackdrop() {
        let spaces = store.pagedSpaces(window: windowID)
        guard let index = spaces.firstIndex(where: { $0.id == focusedSpaceID }) else { return }
        let swipe = sidebarUI.spaceSwipe
        let other = min(spaces.count - 1, max(0, index + (swipe < 0 ? -1 : 1)))
        let progress = other == index ? 0 : min(1, abs(Double(swipe)))
        // The space the swipe leaves may show its page's colour (PageTint); the one it heads to shows its own.
        let theme = sidebarUI.shownTheme(of: spaces[index])
        let target = progress == 0 ? theme : sidebarUI.shownTheme(of: spaces[other])
        let palette = sidebarUI.shownPalette(of: spaces[index])
        let targetPalette = progress == 0 ? palette : sidebarUI.shownPalette(of: spaces[other])
        let tracking = sidebarUI.spaceSwipeTracking
        let settling = swipe == 0 && !tracking
        let velocity = sidebarUI.spaceSettleVelocity
        shell.followSpaceBackdrop(from: palette, to: targetPalette,
                                  progress: progress, settling: settling, velocity: velocity)
        floatingSidebar?.followSpaceGround(from: palette, to: targetPalette,
                                           progress: progress, tracking: tracking, settling: settling, velocity: velocity)
        (shell.sidebarHost as? SidebarView)?.followSharedFavoriteTint(
            from: spaces[index], to: spaces[other], palette: palette, target: targetPalette,
            progress: progress, settleVelocity: settling ? velocity : nil)
        shell.followEmptyCard(from: theme, to: target, progress: progress,
                              tracking: tracking, settling: settling, velocity: velocity)
    }

    private func trackSpaceSwipe(by dx: CGFloat, at time: TimeInterval) {
        let width = max(1, shell.sidebarWidth)
        swipeTravel += dx
        swipeSamples.append((time, dx))
        swipeSamples.removeAll { time - $0.time > 0.08 }
        closeSwipeEndsInDrag()
        if swipeSpent || trackLibrarySwipe() {
            setNewSpacePull(0)
            return
        }
        let index = CGFloat(swipeSpaces.index)
        let first = -index, last = CGFloat(swipeSpaces.count - 1) - index
        // Content follows the fingers at Arc's pace, half a point a point (SpaceSwipeLanding.tracking, #1700).
        var pages = max(-1, min(1, SpaceSwipeLanding.pages(travel: swipeTravel, width: width)))
        // Rubber band past either end, with the resistance curve AppKit scroll views use.
        func band(_ x: CGFloat) -> CGFloat { 1 - 1 / (x * 0.55 + 1) }
        if pages < first { pages = first - band(first - pages) * 0.5 }
        if pages > last { pages = last + band(pages - last) * 0.5 }
        // Past the last space the list gives as Arc's does, and that overscroll brings Arc's "+" out
        // (NewSpaceSwipe). Only for a swipe that began there: one that came from the space before
        // stops on the last space, as any swipe goes one page. The fingers' travel isn't held to a page.
        var overscroll: CGFloat = 0
        if last == 0, swipeTravel < 0, NewSpaceSwipe.isOffered(standalone: isStandalone) {
            overscroll = NewSpaceSwipe.overscroll(travel: -swipeTravel, page: width)
            pages = overscroll / width
        } else if first == 0, swipeTravel > 0, swipeEnds.closed {
            // The first space gives as much, with the Library closed.
            pages = -NewSpaceSwipe.overscroll(travel: swipeTravel, page: width) / width
        }
        setNewSpacePull(swipeEnds.closed ? 0 : overscroll)
        sidebarUI.spaceSwipe = pages
        // One tick as the swipe sets off toward a space, while the fingers are surely on the trackpad (#1392), then
        // Arc's performsPageDetentHaptics past half.
        if swipeHaptics.trackSpaceSwipe(position: pages, pages: Int(first)...Int(last)) { performSwipeHaptic() }
    }

    /// The list is `overscroll` points past the last space: Arc's tick as the ring fills, and as it
    /// empties again.
    private func setNewSpacePull(_ overscroll: CGFloat) {
        let was = NewSpaceSwipe.isActivated(overscroll: sidebarUI.newSpacePull)
        let full = NewSpaceSwipe.isActivated(overscroll: overscroll)
        sidebarUI.newSpacePull = overscroll
        if full != was { performSwipeHaptic(.generic) }
        if !full { newSpaceFullSince = nil } else if newSpaceFullSince == nil { newSpaceFullSince = CACurrentMediaTime() }
    }

    /// The fingers lift: the "+" goes back out, and if its ring had been full long enough Arc's
    /// Create a Space page comes in.
    private func liftNewSpacePull() {
        let overscroll = sidebarUI.newSpacePull
        guard overscroll > 0 else { return }
        let fullFor = newSpaceFullSince.map { CACurrentMediaTime() - $0 }
        newSpaceFullSince = nil
        sidebarUI.newSpacePull = 0
        let creates = NewSpaceSwipe.createsOnLift(fullFor: fullFor)
        let outcome = creates ? "New Space opens" : fullFor != nil ? "the ring was full too briefly" : "nothing"
        CraLog.note("new space pull: lifted \(String(format: "%.1f", Double(overscroll))) pt out, \(outcome)")
        if creates {
            (shell.sidebarHost as? SidebarView)?.finishNewSpacePull()
            CATransaction.flush()
            beginSpaceCreation()
        }
    }

    // MARK: Create a Space, in the sidebar (SpaceCreationDraft)

    /// New Space…: Arc's Create a Space page takes the space's place in the sidebar. A window with
    /// no spaces of its own keeps the sheet.
    func beginSpaceCreation(created: ((UUID) -> Void)? = nil) {
        if sidebarUI.spaceCreation != nil {
            (shell.sidebarHost as? SidebarView)?.focusSpaceCreationName()
            return
        }
        guard !isStandalone, window != nil else { return showSpaceEditor(created: created) }
        if sidebarUI.libraryPage != nil { closeLibrary() }
        commandBar.close()
        let origin = focusedSpaceID
        // Arc starts the page on the profile of the space it was opened from.
        let draft = SpaceCreationDraft(theme: SpaceColorPresets.newSpaceTheme(),
                                       profile: SpaceProfiles.forNewSpace(from: store.focusedSpace, profiles: store.profiles))
        creationOrigin = origin
        creationDone = created
        store.previewTheme(draft.theme, forSpace: origin)
        // The page area shows the new space's empty page, as Arc's does.
        store.windowsMakingSpace.insert(windowID)
        sidebarUI.spaceCreation = draft
        // With the sidebar hidden it comes out over the page and stays while the page is up.
        if !sidebarVisible, !shell.contentFullscreen { floatingSidebar?.show(why: "a new space's page") }
        CraLog.note("space creation opens")
    }

    private func beginCreationSwipe() {
        creationSwiping = true
        swipeTravel = 0
        swipeSamples = []
        closeCreationPanels()
        ArcTooltipController.shared.dismiss()
    }

    /// The page goes out under the fingers, `dx` points more to the right.
    private func trackCreationSwipe(by dx: CGFloat, at time: TimeInterval) {
        guard sidebarUI.spaceCreation != nil else { return }
        swipeTravel += dx
        swipeSamples.append((time, dx))
        swipeSamples.removeAll { time - $0.time > 0.08 }
        let pull = SpaceCreationSwipe.pull(travel: swipeTravel, width: max(1, shell.sidebarWidth))
        (shell.sidebarHost as? SidebarView)?.setCreationPull(pull)
    }

    /// The fingers lift: past half way or flicked out the page leaves, as Cancel; else it goes back in.
    private func endCreationSwipe() {
        guard creationSwiping else { return }
        creationSwiping = false
        guard sidebarUI.spaceCreation != nil, let sidebar = shell.sidebarHost as? SidebarView else { return }
        let span = (swipeSamples.last?.time ?? 0) - (swipeSamples.first?.time ?? 0)
        let moved = swipeSamples.reduce(0) { $0 + $1.dx }
        let velocity = span > 0.004 ? moved / CGFloat(span) / max(1, shell.sidebarWidth) : 0
        let pull = sidebar.creationPull
        let leaves = SpaceCreationSwipe.leaves(pull: pull, velocity: velocity)
        CraLog.note("space creation swipe: lifted \(String(format: "%.2f", Double(pull))) out, \(leaves ? "leaves" : "goes back")")
        if leaves { leaveSpaceCreation() } else { sidebar.setCreationPull(0, animated: true) }
    }

    /// Scenario hook: a swipe back of `travel` points held (`swipe:<pt>`), then let go (`lift`).
    private func debugCreationSwipe(_ travel: CGFloat?) {
        if let travel {
            if !creationSwiping { beginCreationSwipe() }
            // Slowly: no flick.
            trackCreationSwipe(by: travel - swipeTravel, at: ProcessInfo.processInfo.systemUptime)
            swipeSamples = []
        } else {
            endCreationSwipe()
        }
    }

    /// Choose a Theme: Arc's editor beside the sidebar, level with the row, on the draft. Every
    /// change shows at once; closing it keeps the theme.
    func showCreationThemeEditor(beside row: NSRect) {
        guard let window, let draft = sidebarUI.spaceCreation, let origin = creationOrigin else { return }
        closeCreationPanels()
        let store = self.store
        let editor = SpaceStyleEditor(theme: draft.theme) { [weak self] theme in
            guard let self, self.sidebarUI.spaceCreation != nil else { return }
            self.sidebarUI.spaceCreation?.theme = theme
            self.sidebarUI.spaceCreation?.themeChosen = true
            store.previewTheme(theme, forSpace: origin)
        }
        let size = NSSize(width: 382, height: 534)
        // Arc's panel stands against the sidebar's edge with the row about half way down it.
        let y = min(max(row.midY - size.height / 2, window.frame.minY), window.frame.maxY - size.height)
        let panel = StyleEditorPanel(contentRect: NSRect(x: row.maxX.rounded() + 2, y: y.rounded(), width: size.width, height: size.height)) {}
        let host = NSHostingView(rootView: editor.shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(.top, 12).padding(.horizontal, 13.5).padding(.bottom, 19))
        host.sizingOptions = []
        panel.contentView = host
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    /// The theme editor and the icon picker the page opened.
    func closeCreationPanels() {
        window?.childWindows?.compactMap { $0 as? StyleEditorPanel }.first(where: { !$0.isClosing })?.close()
        (shell.sidebarHost as? SidebarView)?.closeSpaceCreationPopovers()
    }

    /// Cancel or Escape, also during Create Space's animation: the space it was opened on comes back as it was.
    func cancelSpaceCreation() {
        guard sidebarUI.spaceCreation != nil else { return }
        closeCreationPanels()
        if let origin = creationOrigin { store.endThemePreview(forSpace: origin, keep: false) }
        creationOrigin = nil
        creationDone = nil
        creationCommit = nil
        store.windowsMakingSpace.remove(windowID)
        sidebarUI.spaceCreation = nil
        currentBrowser?.setFocused(true)
        CraLog.note("space creation cancelled")
    }

    /// Another space picked, a swipe back, or the window going: before Create Space, as Cancel. Once Create
    /// Space was pressed, the space is made, and the window stays where it is, as Arc's does.
    func leaveSpaceCreation() {
        guard let commit = creationCommit, sidebarUI.spaceCreation != nil else { return cancelSpaceCreation() }
        CraLog.note("space creation left during Create Space: the space is made, and the window does not switch to it")
        finishSpaceCreation(commit, focus: false)
    }

    /// Create Space: Arc's animation plays, then the space is made in this window, on the draft's
    /// theme and profile, and shown.
    func commitSpaceCreation() {
        guard let draft = sidebarUI.spaceCreation, draft.canCreate, creationOrigin != nil, creationCommit == nil else { return }
        closeCreationPanels()
        let commit = UUID()
        creationCommit = commit
        guard let sidebar = shell.sidebarHost as? SidebarView else { return finishSpaceCreation(commit) }
        sidebar.playSpaceCreation(icon: draft.icon) { [weak self] in self?.finishSpaceCreation(commit) }
    }

    /// `commit`'s space is made: at the end of its animation, shown in this window, or when the page is
    /// left before that end (`focus` false). The late end of an earlier Create Space's animation, whose
    /// space was made as its page was left, makes nothing: not a page opened since.
    private func finishSpaceCreation(_ commit: UUID, focus: Bool = true) {
        guard commit == creationCommit, let draft = sidebarUI.spaceCreation, let origin = creationOrigin else { return }
        let done = creationDone
        creationCommit = nil
        store.endThemePreview(forSpace: origin, keep: false)
        creationOrigin = nil
        creationDone = nil
        let id = store.createSpace(title: draft.createdTitle, emoji: draft.icon.emoji, symbol: draft.icon.symbol,
                                   iconImage: draft.icon.image, tintsIconImage: draft.icon.image.map(SpaceIconImage.tintsByDefault) ?? false,
                                   theme: draft.theme, focus: false).id
        if let profile = draft.profile { store.setProfile(profile, forSpace: id) }
        store.setSearchEngine(draft.searchEngine, forSpace: id)
        // In this window, whichever one is active; left for another space, the page in front takes the keys back.
        if focus { store.focusSpace(id, window: windowID) }
        store.windowsMakingSpace.remove(windowID)
        sidebarUI.spaceCreation = nil
        if !focus { currentBrowser?.setFocused(true) }
        CraLog.note("space creation made \"\(draft.createdTitle)\" on \(draft.profile == nil ? "Default" : "a profile"), theme \(draft.themeChosen ? "chosen" : "as opened"), search \(store.space(id)?.searchEngine ?? "default")")
        done?(id)
    }

    /// Scenario hook: the page's state, or one step on it (`type:<name>`, `icon:<emoji>`, `symbol:<name>`, `image:<file>`,
    /// `theme:<n>`, `profile:<n>`, `engine:<keyword>`, `create`, `cancel`, `tip:<profile|search>`, `swipe:<points>`, `lift`).
    func debugSpaceCreation(_ step: String) {
        let sidebar = shell.sidebarHost as? SidebarView
        let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "type": sidebar?.debugTypeSpaceName(parts.count > 1 ? parts[1] : "")
        case "icon": sidebarUI.spaceCreation?.icon = parts.count > 1 ? .emoji(parts[1]) : .none
        case "symbol": sidebarUI.spaceCreation?.icon = parts.count > 1 ? .symbol(parts[1]) : .none
        case "image": sidebarUI.spaceCreation?.icon = parts.count > 1
            ? SpaceIconImage.normalized(from: URL(fileURLWithPath: parts[1])).map(SpaceIcon.image) ?? .none : .none
        case "theme":
            if let origin = creationOrigin, sidebarUI.spaceCreation != nil {
                let theme = SpaceColorPresets.newSpaceTheme(index: Int(parts.count > 1 ? parts[1] : "") ?? 0)
                sidebarUI.spaceCreation?.theme = theme
                sidebarUI.spaceCreation?.themeChosen = true
                store.previewTheme(theme, forSpace: origin)
            }
        case "profile":
            let n = Int(parts.count > 1 ? parts[1] : "") ?? -1
            sidebarUI.spaceCreation?.profile = store.profiles.indices.contains(n) ? store.profiles[n].id : nil
        case "engine": sidebarUI.spaceCreation?.searchEngine = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
        case "create": commitSpaceCreation()
        case "cancel": cancelSpaceCreation()
        case "tip": CraLog.note("space creation tip \(parts.count > 1 ? parts[1] : "profile"): \(sidebar?.debugSpaceCreationTip(parts.count > 1 ? parts[1] : "profile") ?? "none")")
        case "swipe": debugCreationSwipe(CGFloat(Double(parts.count > 1 ? parts[1] : "") ?? 0))
        case "lift": debugCreationSwipe(nil)
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            let dock = (self.shell.sidebarHost as? SidebarView)?.debugDockLine ?? "?"
            let page = self.sidebarUI.spaceCreation == nil ? "none" : (sidebar?.debugSpaceCreation ?? "none")
            let pages = self.store.visiblePaneTabIDs(in: self.focusedSpaceID, window: self.windowID).count
            CraLog.note("space creation \(step): \(page) dock=\(dock) space=\(self.focusedSpace.title) spaces=\(self.store.spaceOrder.count) pages=\(pages) pull=\(String(format: "%.2f", Double(sidebar?.creationPull ?? 0)))")
        }
    }

    /// Scenario hook: the "+" as the list `overscroll` points past the last space leaves it, and
    /// what it shows; `lift` lets go, at once when `overscroll` came with it.
    func debugNewSpacePull(_ overscroll: CGFloat?, lift: Bool) {
        if let overscroll {
            let onLast = store.spaceOrder.last == focusedSpaceID
            setNewSpacePull(onLast && NewSpaceSwipe.isOffered(standalone: isStandalone) ? overscroll : 0)
            // The space's column is that far out with it, as under the fingers.
            sidebarUI.spaceSwipe = sidebarUI.newSpacePull / max(1, shell.sidebarWidth)
            let line = (shell.sidebarHost as? SidebarView)?.debugNewSpacePlus ?? "none"
            let column = (shell.sidebarHost as? SidebarView)?.debugSpaceColumnShift ?? 0
            CraLog.note("new space plus: \(String(format: "%.1f", Double(sidebarUI.newSpacePull))) pt out, column=\(String(format: "%.1f", abs(Double(column)))) \(line)")
        }
        if lift {
            sidebarUI.spaceSwipe = 0
            liftNewSpacePull()
            let line = (shell.sidebarHost as? SidebarView)?.debugNewSpacePlus ?? "none"
            CraLog.note("new space plus on lift: \(line)")
        }
    }

    private func endSpaceSwipe(interrupted: Bool = false) {
        // The feedback follows the pager's visible offset once its settle starts.
        defer { liftNewSpacePull() }
        HitchMonitor.mark("swipe-lift")
        swipeTracking = false
        // The legacy knob the swipe hid comes back once the pages settle, whoever ended the swipe (#1319).
        showListKnobs(after: ListKnobGate.shownAfterScroll)
        if interrupted {
            // A press cancels the pull. Neither a stale flick nor a full ring should open another space.
            swipeAxis = .vertical
            librarySwipeFrom = nil
            newSpaceFullSince = nil
            sidebarUI.spaceSwipe = 0
            return
        }
        closeSwipeEndsInDrag()
        if let r = liveLibraryReveal, librarySwipeFrom != nil { return endLibrarySwipe(r) }
        if swipeSpent {
            swipeSpent = false
            librarySwipeFrom = nil
            return
        }
        librarySwipeFrom = nil
        let width = max(1, shell.sidebarWidth)
        let pages = sidebarUI.spaceSwipe
        let span = (swipeSamples.last?.time ?? 0) - (swipeSamples.first?.time ?? 0)
        let moved = swipeSamples.reduce(0) { $0 + $1.dx }
        // Pages per second; a lone sample carries no timing, so treat it as a slow lift.
        let velocity = SpaceSwipeLanding.velocity(moved: moved, span: span, width: width)
        let index = swipeSpaces.index
        let step = SpaceSwipeLanding.step(position: pages, velocity: velocity, pages: -index...max(-index, swipeSpaces.count - 1 - index))
        // The swipe ticked as it set off (#1392), so this one comes only when the lift lands elsewhere (a swipe given
        // up goes home), and a lifted finger may not feel it.
        if swipeHaptics.land(on: step) { performSwipeHaptic(lifted: true) }
        let remaining = CGFloat(step) - pages
        sidebarUI.spaceSettleVelocity = abs(remaining) > 0.001 ? Double(max(-4, min(12, velocity / remaining))) : 0
        // The new space becomes the strip's page at once and the swipe returns to rest; the space
        // pager and the window tint spring from where they show to the page in Core Animation
        // (SpacePagerView, PagedGradientView), so a busy main thread doesn't stop the settle.
        if step != 0 {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                // The space first: the strip and the tint read what's left of the swipe
                // against the space shown.
                store.focusSpace(store.spaceOrder[index + step], window: windowID)
                sidebarUI.spaceSwipe = pages - CGFloat(step)
            }
        }
        // The rebase may already have written zero.
        if step == 0 || sidebarUI.spaceSwipe != 0 { sidebarUI.spaceSwipe = 0 }
        // The strip's and the tint's springs reach the render server now, before the new space's tab is shown:
        // that can hold the main thread for several frames, and a settle that waited for it stood still (#1069).
        CATransaction.flush()
        // Clicks and shortcuts that switch spaces later start from rest.
        DispatchQueue.main.async { [weak self] in self?.sidebarUI.spaceSettleVelocity = 0 }
    }
}

extension MainWindowController {
    /// The frames of the popovers shown from `window` (its `_NSPopoverWindow` children, the narrow header's •••, #1939, and
    /// the + menu, #1981), for FloatingSidebarKeepOut.
    static func popoverFrames(_ window: NSWindow?) -> [CGRect] {
        (window?.childWindows ?? []).filter {
            $0.isVisible && ($0 is SidebarMorePanel || $0 is SidebarCreationMenuWindow || NSStringFromClass(type(of: $0)) == "_NSPopoverWindow")
        }.map(\.frame)
    }
}

/// With the floating sidebar drawn in the browser window (FloatingSidebarController.inWindow), a sheet asked from its panel
/// hangs on that window and still counts as asked from the sidebar, which stays out under the dim (#1519).
extension FloatingSidebarPanelBase: DialogHostingPanel {
    var dialogHost: NSWindow? { inWindowHost?.window }
}
