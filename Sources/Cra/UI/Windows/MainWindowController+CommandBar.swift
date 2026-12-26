import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The command bar: opening it, what it suggests, and what a commit does.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Command bar

    /// `fromSidebarAddress`: a click on the sidebar's address, which opens Arc's panel hanging from it
    /// (#663); ⌘L and the rest keep the centred bar.
    /// Arc's ⌥⌘G (gptMessage, #828): the ⌘T bar scoped to ChatGPT, or the plain bar with the switch off.
    func newChatGPTMessage() {
        openCommandBar(.newTab)
        guard commandBar.isOpen,
              ChatGPTCommandBar.newMessage(enabled: store.settings.chatGPTInCommandBar) == .scopedToChatGPT else { return }
        commandBar.openScoped(to: ChatGPTCommandBar.site)
    }

    /// `group`: the group whose + row opened the bar (Open folders on cards); its new tab goes at the group's end.
    func openCommandBar(_ mode: CommandBarMode, fromSidebarAddress: Bool = false, group: UUID? = nil) {
        guard let window else { return }
        // The bar takes the popup's focus, which closes it: its row then closes it rather than opening it again (#1654).
        if !commandBar.isOpen { popupUnderCommandBar = ExtensionPopupWindow.shownExtensionID }
        // The bar takes over from the sidebar's address field edited in place (#344).
        (shell.sidebarHost as? SidebarView)?.endAddressEditing()
        // A click on the address that closed the bar leaves it closed (Arc, GitHub #88).
        if mode == .editURL, NSApp.currentEvent?.type == .leftMouseUp,
           commandBarClosingClick.isClosingClick(lastMouseDown: ProcessInfo.processInfo.systemUptime
                - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)) {
            return
        }
        // One bar at a time: ⌘T with a Peek's address bar open is this window's bar in its place. Both are drawn in this
        // window, whose keys don't change hands, so the Peek's stayed over every tab and nothing took it away (#2435).
        for peek in peeks { peek.commandBarGoesWithWindow() }
        // Settings ▸ Tabs ▸ "New tab opens": Home Page makes a New Tab that shows the home page, and the bar opens on its
        // box once it is on screen.
        let newTab = HomePage.newTab(opens: store.settings.newTabOpens, homeShown: homeShown,
                                     forGroup: group != nil, standalone: isStandalone)
        // Web Page (#2008): a tab loading the page, an extension's new tab page in Chrome's place, and no bar.
        if mode == .newTab, !fromSidebarAddress, newTab == .pageTab {
            if commandBar.isOpen { commandBar.close() }
            openWebPageTab()
            return
        }
        if mode == .newTab, !fromSidebarAddress, newTab == .homeTab {
            // A bar open elsewhere goes first: what's asked of the new one (a ChatGPT scope, a query) waits for it.
            if commandBar.isOpen { commandBar.close() }
            openHomeTab()
            return
        }
        // An empty split pane gets Arc's "Search or Enter URL…" bar; the result fills the pane.
        let fillingEmptyPane = selectedTab?.isEmptyTab == true
        commandBarEmptyPane = fillingEmptyPane ? selectedTabID : nil
        // A Chromium page's address is shown as cra:// (#944); Return opens it again as chrome://.
        let prefill = mode == .editURL && !fillingEmptyPane ? selectedTab?.tab.map { ChromePageAddress.display($0.url) } : nil
        let effectiveMode: CommandBarMode = (mode == .editURL && (selectedTab == nil || fillingEmptyPane)) ? .newTab : mode
        commandBarAnchor = fromSidebarAddress ? (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen : nil
        commandBar.compact = commandBarAnchor != nil
        // Arc's ⌘L on a page that shows the developer bar edits it in place, the suggestions across the card; with "Show
        // suggestions under the toolbar’s address" on, any toolbar's does, and a click on its address (ToolbarAddressPanel).
        let devBar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.addressBarOnScreen
        commandBarOverDeveloperBar = ToolbarAddressPanel.opens(editingURL: effectiveMode == .editURL && !fromSidebarAddress && prefill != nil,
                                                               barShown: devBar != nil, developer: devBar?.developer == true,
                                                               enabled: store.settings.suggestionsUnderToolbarAddress)
        // On the home page the bar opens on its box (CraCore HomePage), except from the sidebar's address, and except ⌘T from
        // a folder's + row: Arc's bar over it (the page's own box and keys still open its search).
        let arcBarOverPage = mode == .newTab && !homeSearchFromPage && newTab == .bar
        // A window just shown (an incognito or Blank Window with Home Page) asks for the bar before its page is laid out:
        // the box has no frame yet, and Arc's bar floated over the page (Victor, 15 Dec 2026). Lay it out first.
        if homeShown, homePage.boxOnScreen == nil { window.contentView?.layoutSubtreeIfNeeded() }
        commandBarOnHome = homeShown && !fromSidebarAddress && !commandBarOverDeveloperBar && homePage.boxOnScreen != nil && !arcBarOverPage
        // One presentation at a time. The panel takes over from the page's own search when that is open: left open, the
        // panel's close went to it and the panel stayed on screen over the page that loaded (Victor, 11 Dec 2026; scenario
        // home-page-switch-to-command-bar). The page's search takes over from a panel on screen (the sidebar address's,
        // then ⌘T or ⌘L): the panel goes.
        if !commandBarOnHome, hasHomePage, homePage.searching { homePage.endSearch() }
        if commandBarOnHome, commandPanelIfLoaded?.isVisible == true { orderOutCommandPanel() }
        if commandBarOnHome { homeSearchWaits = false }
        commandBar.developer = commandBarOverDeveloperBar ? devBar.map {
            CommandBarDeveloperInput(glyphCenterX: $0.glyphCenterX - $0.bar.minX, textX: $0.textX - $0.bar.minX, glyph: $0.glyph,
                                     glyphTint: $0.tint, topRadius: $0.cardRadius, inputHeight: $0.bar.height, font: $0.font)
        } : nil
        commandBar.theme = focusedSpace.theme.shown
        commandBar.focusedSpaceID = focusedSpaceID
        commandBar.quietUntilTyped = commandBarOnHome
        shownUnderCommandBar = shownNow
        commandBar.open(mode: effectiveMode, prefill: prefill, group: group)
        // Arc draws the New Tab row as the active one while the bar makes a new tab; the
        // sidebar scrolls to it (SpaceListView.revealActiveRow). A group's new tab goes elsewhere.
        sidebarUI.newTabPlaceholderActive = effectiveMode == .newTab && !fillingEmptyPane && group == nil
        // On the home page the bar is the page's own search: its field and rows drawn in the page, no panel.
        if commandBarOnHome {
            commandBar.attached = false
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            // ⌘T on the home page is a new tab's page: it plays in again, as one opened fresh does.
            if mode == .newTab, !homeSearchFromPage, group == nil { homePage.appear(first: true) }
            takeKeysFromFloatingSidebar()
            homePage.beginSearch(commandBar)
            return
        }
        // Centred in the window, also when opened from the toolbar; from the sidebar's address, Arc's
        // panel over the top of the sidebar, as wide as the address (#663).
        commandBar.attached = false
        if commandBarOverDeveloperBar, let devBar {
            commandBar.panelWidth = devBar.bar.width
        } else if let anchor = commandBarAnchor {
            let address = (prefill ?? "") as NSString
            let textWidth = address.size(withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(SidebarAddressPanel.fontSize), weight: .medium)]).width
            commandBar.panelWidth = CGFloat(SidebarAddressPanel.width(textWidth: Double(textWidth), available: Double(window.frame.maxX - anchor.minX)))
        } else {
            commandBar.panelWidth = Self.centredBarWidth(in: window)
        }
        // The panel keeps no appearance of its own, so it follows macOS like the menus, sheets and
        // popovers (#171): Arc's bar is dark over a light space while the Mac runs dark (#187).
        commandHost.applyBeforeShowing()
        positionCommandPanel()
        if commandPanel.parent == nil { window.addChildWindow(commandPanel, ordered: .above) }
        commandBarOpenedAt = Date()
        if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
        // Key immediately (typing never waits); CommandBarView fades itself in.
        commandPanel.makeKeyAndOrderFront(nil)
        commandHost.takeKeys()
        observeCommandBar()
    }

    private func observeCommandBar() {
        guard !commandObserving else { return }
        commandObserving = true
        withObservationTracking {
            _ = commandBar.rowPlaces
            _ = commandBar.isOpen
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.commandObserving = false
                guard let self, self.commandBar.isOpen else { return }
                self.positionCommandPanel()
                self.observeCommandBar()
            }
        }
    }

    private static func centredBarWidth(in window: NSWindow) -> CGFloat {
        min(CraMetrics.commandBarWidth, window.frame.width - 80)
    }

    func positionCommandPanel() {
        guard let window else { return }
        if commandBarOverDeveloperBar, let bar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.addressBarOnScreen?.bar {
            // Its top on the bar's, the card's width; the rows drop across the page (#663 follow-up, ToolbarAddressPanel).
            let h = CGFloat(ToolbarAddressPanel.height(rows: commandBar.rowPlaces, barHeight: Double(bar.height)))
            commandPanel.setFrame(NSRect(x: bar.minX, y: bar.maxY - h, width: bar.width, height: h), display: true)
            return
        }
        if let opened = commandBarAnchor {
            // Its top left on the address field's, where the field is now; the rows hang below (#663).
            let anchor = (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen ?? opened
            let h = CGFloat(SidebarAddressPanel.height(rows: commandBar.rowPlaces))
            commandPanel.setFrame(NSRect(x: anchor.minX, y: anchor.maxY - h, width: commandBar.panelWidth, height: h), display: true)
            return
        }
        if commandBarOnHome, let box = homePage.boxOnScreen {
            // Its field on the home page's box; the rows hang below it, over the row of sites.
            let h = CommandBarView.height(forRows: commandBar.rowPlaces)
            commandPanel.setFrame(NSRect(x: box.minX, y: box.maxY - h, width: box.width, height: h), display: true)
            return
        }
        let h = CommandBarView.height(forRows: commandBar.rowPlaces)
        // The window may have changed size since the bar opened: in a narrower one the bar was cut off at both ends (#2747).
        let w = Self.centredBarWidth(in: window)
        if commandBar.panelWidth != w { commandBar.panelWidth = w }
        let wf = window.frame
        // The field stays put and rows hang below it, its top where Arc's is (CraCore CommandBarPlacement, #2006),
        // so a shorter list while typing doesn't move what you type into.
        var place = CGPoint(x: wf.midX - w / 2, y: CGFloat(CommandBarPlacement.top(windowMinY: Double(wf.minY), windowHeight: Double(wf.height))))
        if let pane = commandBarPaneOnScreen {
            place = CommandBarPlacement.topLeft(pane: pane, window: wf, width: Double(w), height: Double(CommandBarView.height(forRows: 5)))
        }
        commandPanel.setFrame(NSRect(x: place.x, y: place.y - h, width: w, height: h), display: true)
    }

    /// The split pane whose address the bar edits, or the empty one it fills (#2320); nil for a new tab's bar and
    /// without a split.
    private var commandBarPaneOnScreen: CGRect? {
        guard commandBar.mode == .editURL || commandBarEmptyPane != nil,
              selectedTabID.flatMap({ store.splitContaining($0) }) != nil else { return nil }
        return focusedPaneFrameOnScreen
    }

    var focusedPaneFrameOnScreen: CGRect? {
        guard let window, let card = shell.focusedCard else { return nil }
        return window.convertToScreen(shell.contentContainer.convert(card.frame, to: nil))
    }

    /// The bar's panel off screen, back at its own level.
    func orderOutCommandPanel() {
        guard let panel = commandPanelIfLoaded else { return }
        if panel.parent != nil { window?.removeChildWindow(panel) }
        panel.orderOut(nil)
        panel.level = .floating
    }

    func hideCommandPanel() {
        defer { homeBarClosed(escaped: commandBar.closingByEscape, typed: commandBar.query) }
        // Over the developer bar: a click into the page leaves what was typed on the bar, as Arc's does (#1736).
        if commandBarOverDeveloperBar, let bar = shell.focusedCard?.toolbarHost as? PaneToolbarView {
            let ending: DeveloperAddressEdit.Ending = commandBar.closing == .pick ? .commit : commandBar.closingByEscape ? .cancel : .blur
            bar.developerPanelClosed(ending, text: commandBar.query)
        }
        sidebarUI.newTabPlaceholderActive = false
        if hasHomePage, homePage.searching {
            homePage.endSearch()
            // The page's search has no panel; one on screen anyway goes as well, never left over the page.
            guard commandPanelIfLoaded?.isVisible == true else {
                commandBarLostKeysTo = nil
                commandBarEmptyPane = nil
                return
            }
        }
        orderOutCommandPanel()
        // Add Split View's empty pane goes with a bar dismissed without a pick, as in Arc (#1226); a pick fills it.
        let emptyPane = commandBarEmptyPane
        commandBarEmptyPane = nil
        let stillEmpty = emptyPane.map { store.item($0)?.isEmptyTab == true && store.splitContaining($0) != nil } ?? false
        if let pane = EmptyPaneBar.paneToClose(openedFor: emptyPane, closing: commandBar.closing, stillEmpty: stillEmpty) {
            closeSplitPane(pane)
            refresh()
        }
        // Lost to another window (a click in window 2 while ⌘L was open in window 1), the keys stay
        // there: taking them back went on sending typing to this window's page (#429).
        let lostTo = commandBarLostKeysTo
        commandBarLostKeysTo = nil
        let closing: CommandBarClosing = lostTo.map { .lostKeys(to: $0) } ?? .byBar
        if closing.barsWindowTakesKeys { focusAfterCommandBar() }
    }

    /// Another app came to the front with the bar open: it stays with what was typed (#551, as in Arc),
    /// below the other app's windows rather than floating over them.
    private func commandBarWaitsForCra() {
        if NSApp.isActive { commandPanel.makeKeyAndOrderFront(nil); return }
        commandPanel.waitsBehindOtherApps(over: window)
    }

    /// Cra stopped being the active app with the bar open: it waits under the app now in front (#551), whatever became
    /// of its keys. Waiting hung on the panel losing them, and at times it didn't, or took them back as Cra left (the
    /// 0.6 s grace after ⌘T): the bar stayed floating over the other app (Discord, nyx).
    func commandBarCraLeft() {
        guard commandBar.isOpen, let panel = commandPanelIfLoaded, panel.isVisible, panel.level != .normal else { return }
        CraLog.note("command bar: Cra left with the bar open; it waits for Cra")
        panel.waitsBehindOtherApps(over: window)
    }

    /// Cra is in front again: the bar that waited takes the keys back. A click that brought Cra back
    /// closes it, as any click outside the bar does; the clicked window takes the keys before the
    /// panel could lose them, so it never hears of that click otherwise. On another desktop than the one in front it
    /// waits while a Cra window is here (#1930), until its own window takes the keys (windowDidBecomeKey).
    func commandBarCraCameBack() {
        commandBarWaitsOnItsDesktop = false
        guard commandBar.isOpen, let panel = commandPanelIfLoaded else { return }
        switch CommandBarClosing.keysOnCraBack(barInPage: commandBarOnHome && homePage.searching,
                                               barsWindowShowsOrHasKeys: isOnShowingDesktop || window?.isKeyWindow == true,
                                               otherWindowShows: NSApp.windowOnShowingDesktop(besides: window) != nil) {
        case .pageField:
            if let field = homePage.search?.field, field.currentEditor() == nil { window?.makeFirstResponder(field) }
            return
        case .waits:
            CraLog.note("command bar: waits on its own desktop")
            commandBarWaitsOnItsDesktop = true
            return
        case .panel: break
        }
        panel.level = .floating
        if let e = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type), !panel.owns(e) {
            commandBarLostTheKeys()
            return
        }
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
    }

    /// The window's space and the tab open in it. Not `selectedTabID`, which is nil while Create a Space is up: the page
    /// leaving for another space would look like that space changing tabs.
    private var shownNow: CommandBarClosing.Shown {
        .init(space: focusedSpaceID, tab: store.selectedTabID(in: focusedSpaceID, window: windowID))
    }

    /// The window shows another tab of the same space under the open bar: the bar closes (CommandBarClosing). Asked once
    /// the change is done, not in refresh(), which a command also calls halfway: Add Split View shows its new pane, then
    /// opens the bar for it.
    func closeCommandBarOverAnotherTab() {
        guard commandBar.isOpen, let before = shownUnderCommandBar else { return }
        let now = shownNow
        shownUnderCommandBar = now
        guard CommandBarClosing.closesBar(shownBefore: before, now: now) else { return }
        CraLog.note("command bar: the window shows another tab, the bar closes")
        let keyWindow = NSApp.keyWindow
        // This window, or one on it: the bar's panel, the floating sidebar's.
        let hasKeys = keyWindow.map { sequence(first: $0, next: \.parent).contains { $0 === window } } ?? false
        // The tab changed while the user is in another window or app (an agent, a script): this one doesn't come forward.
        if !hasKeys { commandBarLostKeysTo = .otherWindow }
        commandBar.close()
        // For when Cra comes back: refresh() left the page without the keys, as the bar was open.
        if keyWindow == nil { currentBrowser?.setFocused(true) }
    }

    /// The bar's panel lost the keys, or a click went past it: a click in Cra closes the bar, another
    /// app coming to the front doesn't (CommandBarClosing).
    func commandBarLostTheKeys() {
        let event = NSApp.currentEvent
        let clickAt = event?.type == .leftMouseDown ? event?.timestamp : nil
        commandPanel.keysWent(owns: { [weak self] w in
            guard let self else { return false }
            return w === self.window || self.peeks.contains { $0.peekWindows.contains { $0 === w } }
        }, finish: { [weak self] holder in
            guard let self, self.commandBar.isOpen, !self.commandPanel.isKeyWindow else { return }
            guard CommandBarClosing.closesBar(lostKeysTo: holder) else {
                // Another app's panel hands the keys back itself as it goes (#2793); until then the bar is as it was.
                if holder != .otherAppsPanel { self.commandBarWaitsForCra() }
                return
            }
            self.commandBarClosingClick.panelClosed(byMouseDownAt: clickAt)
            self.commandBarLostKeysTo = holder
            self.commandBar.close()
        })
    }

    private func focusAfterCommandBar() {
        // ⌘T from a Peek and Escape: the keys go back to the Peek still over its tab (#379).
        if let peek = peeks.first(where: { !$0.isParked && $0.window?.isVisible == true }) {
            peek.window?.makeKeyAndOrderFront(nil)
            peek.focusPage()
            return
        }
        window?.makeKeyAndOrderFront(nil)
        currentBrowser?.setFocused(true)
    }

    func handleCommit(_ s: Suggestion?, typed: String, mode: CommandBarMode) {
        let query = commandBar.query
        let before = shownNow
        // The open tab this pick chose, or the empty one its page filled.
        var picked: UUID?
        // A command that opens the bar again (Add Split View) leaves the Library to the pick made there.
        defer { if !commandBar.isOpen { closeLibrary(shownBefore: before, picked: picked) } }
        // address: what opens is an address entered, not a search; counted for the completion (#667).
        // unlocked: the space was locked and opened for this page, which gets a tab of its own there (#929).
        func open(_ url: String, address: Bool = false, unlocked: Bool = false) {
            // cra://design is Cra's own page, the design system's gallery, in a window of its own (no tab).
            if DesignGallery.isGallery(url) {
                DesignGalleryWindow.shared.show()
                return
            }
            var url = url, entered = address
            // Another app's address opens that app, with no tab (#604).
            switch AppLinkPrompt.openTyped(url) {
            case .load: break
            case .openApp, .refuse: return
            case .search: url = commandBar.engine.searchURL(typed); entered = false
            }
            let fillsEmptyPane = !unlocked && selectedTab?.isEmptyTab == true
            // A pinned tab keeps to its host: another host's address opens a Today tab (Arc).
            let leavesPinned = !fillsEmptyPane && selectedTabID.map(store.isPinned) == true
                && PinnedNavigation.typedURLOpensNewTab(url, from: selectedTab?.tab?.url ?? "")
            // Air Traffic Control routes a typed URL too (#421): the tab opens in the route's space and the window
            // goes there, as in Arc.
            let route = isStandalone ? nil : store.settings.space(forTypedURL: url).flatMap { id in
                store.orderedSpaces.contains(where: { $0.id == id }) ? id : nil
            }
            // A group's + row asked for a tab at the group's end, while the group is still there.
            let group = commandBar.group.flatMap { store.item($0)?.isFolder == true ? $0 : nil }
            let destination = TypedDestination.of(loadsInSelectedTab: ((mode == .editURL && !unlocked) || fillsEmptyPane) && selectedTabID != nil && !leavesPinned,
                                                  route: route, focused: focusedSpaceID, group: group)
            // Its route may be a Little Window, which leaves this window's tab as it is, as in Arc (#2320).
            if mode == .newTab, destination != .selectedTab, !isStandalone,
               case .littleWindow(let space)? = store.settings.littleWindow(forTypedURL: url) {
                store.recordQuerySelection(query: query, url: url)
                let space = app.openableSpace(space)
                if entered { store.recordTyped(url: url, profile: store.profileID(space: space ?? focusedSpaceID)) }
                app.openLittleWindow(url: url, space: space)
                return
            }
            // Behind the lock the page would open unseen: macOS asks first, and it opens once the space has.
            let space = destination.space(focused: focusedSpaceID)
            if store.isLocked(space: space) {
                app.unlockSpace(space) { [weak self] in
                    guard let self, !store.isLocked(space: space) else { return }
                    open(url, address: address, unlocked: true)
                }
                return
            }
            store.recordQuerySelection(query: query, url: url)
            // Counted in the profile it opens in, not the one it was typed in (#864).
            if entered { store.recordTyped(url: url, profile: store.profileID(space: destination.space(focused: focusedSpaceID))) }

            // Editing a pinned address can create a Today tab, but remains an address edit, not a reuse request.
            if mode == .newTab, destination != .selectedTab,
               let existing = store.reusableTab(for: url, in: destination.space(focused: focusedSpaceID),
                                                fresh: true, window: windowID) {
                picked = existing
                store.selectTab(existing, in: destination.space(focused: focusedSpaceID), window: windowID)
                return
            }

            switch destination {
            case .selectedTab:
                if fillsEmptyPane { picked = selectedTabID }
                loadInSelectedTab(url)
            case .routed(let space): store.createTab(url: url, in: space, window: windowID, fresh: true)
            case .newTab:
                let tab = store.createTab(url: url, window: windowID, fresh: true)
                if !isStandalone { browsers.beginRedirectRouting(for: tab.id, space: focusedSpaceID) }
            case .group(let id):
                let tab = store.createTab(url: url, in: store.spaceID(ofItem: id), parent: id, index: store.item(id)?.children.count,
                                          window: windowID, fresh: true)
                if !isStandalone { browsers.beginRedirectRouting(for: tab.id, space: focusedSpaceID) }
            }
        }
        guard let s else {
            if typed.isEmpty { return }
            let address = isAddress(typed)
            open(address ? SuggestionEngine.urlFromInput(typed) : commandBar.engine.searchURL(typed), address: address)
            return
        }
        switch s.kind {
        case .switchToTab(let id):
            store.recordQuerySelection(query: query, url: s.url ?? "")
            picked = id
            showPickedTab(id)
        case .archived(let id):
            // Filling a split's empty pane, the closed tab comes back into the split: restored behind, then picked as an
            // open tab is. Selected by the restore, it left the split and its empty pane behind.
            if selectedTab?.isEmptyTab == true, selectedTabID.flatMap({ store.splitContaining($0) }) != nil {
                if store.restoreArchived(id, select: false) != nil { showPickedTab(id) }
            } else {
                // Air Traffic Control names the place, as for the Library's Restore and a typed address (#2320).
                let route = isStandalone ? (space: nil, opened: false) : app.routeArchived(id)
                if !route.opened { store.restoreArchived(id, into: route.space) }
            }
        case .navigate:
            let address = TypedURL.navigation(typed: typed, rowURL: s.url, rowIsForTyped: typed == commandBar.query,
                                              typedHosts: store.typedHosts(profile: typingProfile))
            open(address ?? commandBar.engine.searchURL(typed), address: address != nil)
        case .search:
            open(s.url ?? commandBar.engine.searchURL(typed))
        case .history, .topDomain:
            open(s.url ?? "", address: true)
        case .command(let id):
            // Arc's "Extension: <name>" (#1580): its action on the page in front, as its toolbar button runs it.
            if let ext = ExtensionCommand.extensionID(commandID: id) {
                store.recordCommandUse(id)
                CraLog.note("command bar: extension \(ext) runs its action")
                runExtensionAction(ext, shownBefore: popupUnderCommandBar, withoutButton: true)
            } else {
                app.perform(id)
            }
        case .switchSpace(let id):
            store.focusSpace(id, window: windowID)
        case .moveToSpace(let id):
            moveOpenTab(toSpace: id) { [weak self] in self?.closeLibrary(shownBefore: before) }
        case .revealFolder(let id):
            guard store.spaceID(ofItem: id) == focusedSpaceID else { return }
            store.revealInSidebar(id, window: windowID)
            store.setExpanded(id, true, window: windowID)
            if sidebarUI.libraryPage != nil { closeLibrary() }
            if !sidebarVisible { toggleSidebar() }
            sidebarUI.keyboardFocusID = id
            let ui = sidebarUI, space = focusedSpaceID
            DispatchQueue.main.async { SpaceListView.jumpToFolder(id, for: ui, space: space) }
        case .moveToFolder(let id):
            // Arc's toast says which folder took it, as ⌘D's says which space (#1503).
            guard let t = selectedTabID, let space = store.spaceID(ofItem: id) else { return }
            ProfileMoveDialog.ask([store.splitContaining(t)?.id ?? t], toSpace: space, in: store, over: window) { [weak self] in
                guard let self, store.moveTabToFolder(t, folder: id, window: windowID) else { return }
                closeLibrary(shownBefore: before)
                showToast(PinTabToast.text(folderTitle: store.item(id)?.title ?? ""))
            }
        }
    }

    /// A pick in the bar with another tab or space on screen after it closes the Library over the sidebar
    /// (LibraryCommandBarPick, scenario command-bar-pick-closes-library). The bar still open keeps the keys.
    private func closeLibrary(shownBefore before: CommandBarClosing.Shown, picked: UUID? = nil) {
        guard LibraryCommandBarPick.closesLibrary(shownBefore: before, now: shownNow, picked: picked) else { return }
        closeLibrary(focusingPage: !commandBar.isOpen)
    }

    /// The open tab, with its split, moves to that space and the window goes along: the command bar's "Move to Today in
    /// <space>" and the Move Tab to Space shortcuts. `moved`: runs once it moved, not when the question before it is cancelled.
    func moveOpenTab(toSpace sid: UUID, moved: @escaping @MainActor () -> Void = {}) {
        guard let t = selectedTabID else { return }
        ProfileMoveDialog.ask([store.splitContaining(t)?.id ?? t], toSpace: sid, in: store, over: window) { [weak self] in
            guard let self else { return }
            store.moveTabAndFollow(t, toSpace: sid, window: windowID)
            moved()
        }
    }

    /// An open tab picked in the bar: filling Add Split View's new pane it comes into the split, as in Arc (#645);
    /// otherwise the window switches to it.
    private func showPickedTab(_ id: UUID) {
        let empty = selectedTab?.isEmptyTab == true ? selectedTabID : nil
        let sameProfile = empty.map { store.profileDirectoryName(item: $0) == store.profileDirectoryName(item: id) } ?? false
        switch SplitPanePick.of(picked: id, emptyPane: empty, panes: empty.map { store.paneTabIDs(for: $0) } ?? [], sameProfile: sameProfile) {
        case .switchTo:
            store.selectTab(id, window: windowID)
        case .selectPane(let empty):
            store.selectTab(id, window: windowID)
            closeSplitPane(empty)
        case .join(let empty):
            fillEmptyPane(empty, with: id)
        }
    }

    /// Shift-Return on a search in the bar (Instant Links, #407): the row, the plan and the results go to
    /// the space this window shows.
    func runInstantLinks(_ phrase: String, engine: ChromiumSearchEngine) {
        InstantLinksService.shared.run(phrase: phrase, space: focusedSpaceID, engine: engine, store: store,
                                       host: .init(windowID: windowID, load: { [weak self] id in self?.browsers.ensureRuntime(for: id) }),
                                       asNewTab: sidebarUI.newTabPlaceholderActive)
        // Its row is at the top of Today at once, under the Library. The bar, still open, gives the page the keys as it closes.
        closeLibrary(focusingPage: false)
    }

    /// ⌘Return in the bar (Arc): the row's page in a new background tab, the current tab staying
    /// in front; an open tab's row opens its address again rather than switching (GitHub #85).
    func openInBackground(_ s: Suggestion?, typed: String) -> Bool {
        // In a locked space it opens as Return does, which asks to unlock it first (#929).
        guard !store.isLocked(space: focusedSpaceID), let url = pageURL(s, typed: typed) else { return false }
        store.recordQuerySelection(query: commandBar.query, url: url)
        if let existing = store.reusableTab(for: url, in: focusedSpaceID, fresh: true, window: windowID) {
            let before = shownNow
            store.selectTab(existing, in: focusedSpaceID, window: windowID)
            closeLibrary(shownBefore: before, picked: existing)
            // The bar's own pick: ⌘Return keeps it open.
            shownUnderCommandBar = shownNow
            return true
        }
        let tab = store.createTab(url: url, select: false, window: windowID, fresh: true)
        store.markUnread(tab.id, false)  // Arc saves these read, unlike a link opened in the background
        // Creating the page takes key from the bar; it takes key back and stays open, as while
        // opening (windowDidResignKey).
        commandBarOpenedAt = Date()
        browsers.ensureRuntime(for: tab.id)  // load it so the title and favicon fill in
        toastBackgroundTab(tab.id)
        return true
    }

    /// A tab opened behind the page, from the bar or from a page (#543): with the sidebar out the
    /// list scrolls to the new row, as Arc's and Dia's do (SidebarReveal); hidden, Arc says so in its toast.
    func toastBackgroundTab(_ id: UUID) {
        let space = store.spaceID(ofItem: id)
        if SidebarReveal.showsOpenedTab(sidebarVisible: sidebarVisible, tabSpace: space, shownSpace: focusedSpaceID) {
            SpaceListView.showOpenedTab(id, ui: sidebarUI)
        }
        guard let text = BackgroundTabToast.text(sidebarVisible: sidebarVisible, tabSpace: space, shownSpace: focusedSpaceID,
                                                 tabSpaceTitle: space.flatMap { store.space($0)?.title }) else { return }
        backgroundTabToasts += 1
        CraLog.note("background tab toast \(backgroundTabToasts): \(text)")
        // Still up from the last one: it bumps and now holds this tab too; up with something else, or gone, it starts over.
        announcedBackgroundTabs = toast.isTappable ? announcedBackgroundTabs + [id] : [id]
        showToast(text) { [weak self] in
            // Arc's toast is a button (#543): it opens the tab it announced, in its space.
            guard let self, let tab = BackgroundTabToast.clickOpens(announced: self.announcedBackgroundTabs,
                                                                   isOpen: { self.store.item($0)?.isTab == true }) else {
                CraLog.note("background tab toast clicked: nothing to open")
                return
            }
            CraLog.note("background tab toast clicked: \(self.store.item(tab)?.tab?.url ?? "")")
            self.store.selectTab(tab, window: self.windowID)
        }
    }

    /// Arc's "Tab restored to <space>. Click to view." (TabRestoredToast): a click leaves the Library and shows the
    /// tab in its space, while it is still open (scenario library-restore-stays). Arc's toast is gone once the tab
    /// shows (Arc 1.176, 1 Dec 2026: no toast in the picture of the shown tab; on its own it stays 4.85 s).
    func toastRestoredTab(_ id: UUID) {
        let title = store.spaceID(ofItem: id).flatMap { store.space($0)?.title } ?? ""
        showToast(TabRestoredToast.text(spaceTitle: title)) { [weak self] in
            guard let self, let tab = self.store.item(id), tab.isTab else {
                CraLog.note("restored tab toast clicked: nothing to open")
                return
            }
            CraLog.note("restored tab toast clicked: \(tab.tab?.url ?? "")")
            self.toast.dismiss()
            self.closeLibrary()
            // A Blank Window shows only its own tabs (SidebarStore.selectTab refuses a space's there): the tab shows in a
            // normal window, as Restore showed it before.
            guard self.isStandalone, let space = self.store.spaceID(ofItem: id) else {
                self.store.selectTab(id, window: self.windowID)
                return
            }
            let normal = self.app.useNormalWindow(forSpace: space)
            self.store.selectTab(id, window: normal.windowID)
            normal.showWindow(nil)
        }
    }

    /// cra://debug?clickToast=1: a click on the toast up now, as the pointer's.
    func clickToastForTest() {
        if !toast.testClick() { CraLog.note("toast click: no toast to click") }
    }

    /// cra://debug?stickyToast=<text>&toastAction=<title>: a toast that stays until its ✕, with one button that does
    /// nothing, as Cra's toasts that wait for an answer are (toast-width-cap).
    func showStickyToastForTest(_ text: String, action: String) {
        guard let window else { return }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        protectedVideoPromptUp = false
        toast.show(text, action: ShinyToast.Action(title: action) {}, page: page, in: window, theme: focusedSpace.theme,
                   onClose: {})
        CraLog.note("sticky toast shown: \(text)")
    }

    /// A toast that stays until its button or its ✕ is pressed. False without a window to show it in.
    func showAnsweredToast(_ text: String, action: String, run: @escaping () -> Void) -> Bool {
        guard let window, window.isVisible else { return false }
        protectedVideoPromptUp = false
        toast.show(text, action: ShinyToast.Action(title: action, run: run, answers: true),
                   page: shell.webContainer.convert(shell.webContainer.bounds, to: nil), in: window, theme: focusedSpace.theme, onClose: {})
        return true
    }

    /// cra://debug?toastShown=<label>: whether a toast is up in this window.
    var toastIsShown: Bool { toast.isShown }
    /// The toast's words, a key cap's as "[⌘S] again to Hide Sidebar" (#2135).
    var toastText: String {
        guard let cap = toast.keyCap else { return toast.text }
        return [toast.text, "[\(cap.keys)] \(cap.after)"].filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// cra://debug?toastFrame=<label>: the toast's pill on the screen.
    var toastFrame: NSRect { toast.frame }

    /// ⌥Return in the bar: the row opens as a split pane beside the current tab instead of in its
    /// place, an open tab of this space joining the split as it is. False takes it as Return: no
    /// tab to split, an empty one (the row fills it), a tab in another space, a row with no page.
    func openInSplit(_ s: Suggestion?, typed: String) -> Bool {
        guard let current = selectedTabID, store.item(current)?.isEmptyTab == false else { return false }
        let before = shownNow
        defer { closeLibrary(shownBefore: before) }
        if case .switchToTab(let id)? = s?.kind {
            guard id != current, store.spaceID(ofItem: id) == store.spaceID(ofItem: current) else { return false }
            if store.paneTabIDs(for: current).contains(id) {
                store.selectTab(id, window: windowID)
                return true
            }
        }
        guard store.paneTabIDs(for: current).count < store.splitPaneLimit else {
            showToast(L10n.tr("Cannot Add New Pane"))
            return true
        }
        if case .switchToTab(let id)? = s?.kind {
            store.recordQuerySelection(query: commandBar.query, url: s?.url ?? "")
            let split = store.splitContaining(current).map { sp in store.addToSplit(sp.id, tabID: id, at: nil); return store.item(sp.id) }
                ?? store.createSplit(with: [current, id], at: current)
            store.selectTab(split.flatMap { store.paneID(for: id, in: $0) } ?? id, window: windowID)
            return true
        }
        guard let url = pageURL(s, typed: typed) else { return false }
        store.recordQuerySelection(query: commandBar.query, url: url)
        guard store.addEmptyPane(nextTo: current, placement: .end, url: url) != nil else { return false }
        refresh()
        return true
    }

    /// The profile text typed in this window belongs to: its space's.
    var typingProfile: UUID? { store.profileID(space: focusedSpaceID) }

    /// Whether text typed in this window opens as an address; the rest is searched.
    func isAddress(_ typed: String) -> Bool { store.isAddress(typed, profile: typingProfile) }

    /// The page a row opens anew (⌘Return, ⌥Return), nil for rows that open none.
    private func pageURL(_ s: Suggestion?, typed: String) -> String? {
        let url: String?
        switch s?.kind {
        case nil:
            url = typed.isEmpty ? nil : isAddress(typed) ? SuggestionEngine.urlFromInput(typed) : commandBar.engine.searchURL(typed)
        case .navigate?:
            url = TypedURL.navigation(typed: typed, rowURL: s?.url, rowIsForTyped: typed == commandBar.query,
                                      typedHosts: store.typedHosts(profile: typingProfile)) ?? commandBar.engine.searchURL(typed)
        case .search?:
            url = s?.url ?? commandBar.engine.searchURL(typed)
        case .switchToTab?, .archived?, .history?, .topDomain?:
            url = s?.url
        default:
            url = nil
        }
        return url?.isEmpty == false ? url : nil
    }

    /// The Safari engine notice (SafariEngineNotice, docs/protected-media.md) follows the page in front: the notice up
    /// goes when its tab no longer shows its service's page (another tab in front, its tab closed, a page Chromium
    /// plays), and the first visit to a service offers it. Not for a page switched for one video, which was just
    /// answered for, and not with Safari's engine as the web engine: every page is its then, by the user's own choice.
    func followEngineNotice() {
        let tab = browsers.visibleTabID
        let service = tab.flatMap { sidebarUI.navState(for: $0).protectedMedia }
        let had = engineNoticeState.notice != nil
        if engineNoticeState.follow(tab: tab, service: service) {
            CraLog.note("engine notice: leaves with its tab")
            engineNotice.dismiss()
            lightEngineCompass(false)
        }
        if had, engineNoticeState.notice == nil {
            engineNoticeWork?.cancel()
            engineNoticeWork = nil
        }
        guard window?.isVisible == true,
              engineNoticeState.offer(tab: tab, service: service, told: service.map(PageEngines.wasTold) ?? false,
                                      webEngine: PageEngines.defaultEngine,
                                      switchedForOneVideo: tab.flatMap { PageEngines.videoPages.switched[$0] } != nil) else { return }
        // A moment after the page shows, so it isn't lost in the tab switch.
        engineNoticeWork = app.composition.clock.after(SafariEngineNotice.delay) { [weak self] in self?.showEngineNotice() }
    }

    /// The words alone, hanging under the compass in the address field rather than over the page's top right, where
    /// most sites put Sign In. Clicks go through them to the page. Only from a compass on screen: with the toolbar
    /// and the sidebar both hidden there is none, and the notice waits for a later visit.
    private func showEngineNotice() {
        engineNoticeWork = nil
        let tab = browsers.visibleTabID
        let service = tab.flatMap { sidebarUI.navState(for: $0).protectedMedia }
        guard engineNoticeState.show(tab: tab, service: service, now: app.composition.clock.now), let service else { return }
        guard let window, let compass = engineCompassOnScreen.map(window.convertFromScreen) else {
            engineNoticeState.drop()
            return CraLog.note("engine notice: no compass on screen for \(service)")
        }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        engineNotice.show(SafariEngineNotice.text(service: service), page: page, in: window, theme: focusedSpace.theme, hanging: compass)
        lightEngineCompass(true)
        CraLog.note("engine notice: shows for \(service)")
        foldEngineNoticeWhenDue()
    }

    /// The notice folds into the compass when its time is up, and only then is its service told for good: a later
    /// visit shows the compass alone. A clock that fires early waits out what is left.
    private func foldEngineNoticeWhenDue() {
        engineNoticeWork = nil
        let clock = app.composition.clock
        guard let service = engineNoticeState.fold(now: clock.now) else {
            guard let at = engineNoticeState.foldsAt else { return }
            engineNoticeWork = clock.after(max(0, at.timeIntervalSince(clock.now))) { [weak self] in self?.foldEngineNoticeWhenDue() }
            return
        }
        PageEngines.told(service)
        engineNotice.fold()
        lightEngineCompass(false, landed: true)
        CraLog.note("engine notice: folds into the compass for \(service)")
    }

    /// The notice went off the window another way (the window leaving full screen): untold, so it comes again.
    func dropEngineNotice() {
        engineNoticeState.drop()
        engineNoticeWork?.cancel()
        engineNoticeWork = nil
        engineNotice.windowWillLeaveFullScreen()
        lightEngineCompass(false)
    }

    /// The compass of the page in front, on the screen: in its pane's toolbar, else in the sidebar's address field while
    /// the toolbar is hidden. nil where neither shows (the sidebar hidden too, or a developer bar).
    var engineCompassOnScreen: NSRect? {
        if let bar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.engineCompassFrameOnScreen { return bar }
        guard sidebarVisible else { return nil }
        return (shell.sidebarHost as? SidebarView)?.engineCompassFrameOnScreen
    }

    /// The compass is lit while the notice hangs from it, and gives a small bump as the notice folds in.
    private func lightEngineCompass(_ lit: Bool, landed: Bool = false) {
        (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.lightEngineCompass(lit, landed: landed)
        (shell.sidebarHost as? SidebarView)?.lightEngineCompass(lit, landed: landed)
    }

    /// cra://debug?engineNotice=<label>: "up '<words>', under the compass, no buttons" while the notice hangs from the
    /// compass, else "none"; then the services told for good ("told localhost").
    func debugEngineNotice(_ label: String) {
        let told = PageEngines.choices.told.isEmpty ? "none" : PageEngines.choices.told.joined(separator: ",")
        guard let tip = engineNotice.caretTip else { return CraLog.note("engine notice \(label): none, told \(told)") }
        let under = engineCompassOnScreen.map { tip.x >= $0.minX && tip.x <= $0.maxX && tip.y <= $0.minY && engineNotice.frame.maxY < tip.y } ?? false
        let buttons = engineNotice.debugButtons.isEmpty ? "no buttons" : "buttons \(engineNotice.debugButtons)"
        CraLog.note("engine notice \(label): up '\(engineNotice.text)', \(under ? "under the compass" : "away from the compass"), \(buttons), told \(told)")
    }

    /// cra://debug?engineCompass=<label>: the compass of the page in front, "<service>, tip '<words>'", or "none".
    func debugEngineCompass(_ label: String) {
        let bar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.debugEngineCompass
        let field = sidebarVisible ? (shell.sidebarHost as? SidebarView)?.debugEngineCompass : nil
        CraLog.note("engine compass \(label): \(bar ?? field ?? "none")")
    }

    /// cra://debug?engineCompassPress=1: a click on that compass, as the pointer's.
    func debugPressEngineCompass() {
        let bar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.debugPressEngineCompass() ?? false
        let field = !bar && sidebarVisible && (shell.sidebarHost as? SidebarView)?.debugPressEngineCompass() == true
        CraLog.note("engine compass pressed: \(bar ? "toolbar" : field ? "sidebar" : "none")")
    }

    /// Arc's toast at the top right of the page (ShinyToast): Cra's confirmations.
    /// `accessory`: Arc's link under the toast ("Edit the shortcut ↗" under the full-screen hint, #1512).
    func showToast(_ text: String, keyCap: (keys: String, after: String)? = nil, action: ShinyToast.Action? = nil,
                   accessory: ShinyToast.Action? = nil, onTap: (() -> Void)? = nil) {
        guard let window else { return }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        protectedVideoPromptUp = false
        toast.show(text, keyCap: keyCap, action: action, accessory: accessory, page: page, in: window, theme: focusedSpace.theme, onTap: onTap)
    }

    /// Settings ▸ AI ▸ Agents ▸ "Show the pill only on pages the agent works in" (MCPServer.pillPerPage, Discussion #1123),
    /// off by default: one pill per window (#579), its face over the other tabs.
    var agentPillPerPage: Bool { MCPServer.shared.pillPerPage }
}
