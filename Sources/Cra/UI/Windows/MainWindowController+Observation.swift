import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Observation: what the window follows in the store, refresh(), which brings the window up to date, and the test hooks
/// scenarios drive the sidebar with (testTabMenu, testDropLink, ...).
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Observation

    func observeStore() {
        guard !isTornDown else { return }
        withObservationTracking {
            _ = store.revision
            _ = store.prefs
            _ = store.settings
            _ = TidyTabsService.shared.modelAvailable
            _ = store.spaces
            _ = store.openLocks
            _ = SystemAppearance.shared.isDark
            _ = TidyTabsService.shared.modelAvailable
            _ = PowerSource.shared.onBattery
            _ = PowerSource.shared.lowBattery
            _ = BrowserHeadersService.shared.store
            _ = BrowserHeadersService.shared.conflicts
            _ = BrowserHeadersService.shared.pausedOwners
            _ = BrowserHeadersService.shared.dismissedOwners
            _ = BrowserHeadersService.shared.attachmentRevision
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.observeStore()
                self?.closeCommandBarOverAnotherTab()
            }
        }
    }

    /// Advanced ▸ Power saving mode: a see-through window without the system shadow, always, on battery (#1068) or on a
    /// battery at 20% or lower (#1483).
    /// See-through is the window's own opacity, which also follows the window going inactive (ShellView.onOpacityChange).
    /// A see-through window's shadow is drawn once under it (DrawnWindowShadow) instead of by macOS, which redraws it on
    /// every change on screen; during a live resize, in full screen and on the way to and from the Dock (#2673) it is the
    /// system's, which follows every frame.
    func refreshShadow() {
        guard let w = window else { return }
        let saving = store.settings.powerSaving.isActive(onBattery: PowerSource.shared.onBattery,
                                                         batteryLevel: PowerSource.shared.batteryLevel)
        let kind = WindowShadow.kind(seeThrough: !w.isOpaque, powerSaving: saving,
                                     fullScreen: w.styleMask.contains(.fullScreen) || fullScreenTransitioning, liveResize: w.inLiveResize,
                                     inDock: dockTrip.inDock(at: CACurrentMediaTime()),
                                     macOSMajor: DrawnWindowShadow.macOS.major, macOSMinor: DrawnWindowShadow.macOS.minor)
        // A closed window's children are gone (teardown); a late call doesn't hang a shadow on it again.
        if isTornDown { drawnShadow?.hide(); return }
        // The new shadow goes on before the old one comes off, so no frame shows the window without one.
        if kind == .system, !w.hasShadow { w.hasShadow = true }
        if kind == .drawn {
            let drawn = drawnShadow ?? DrawnWindowShadow(owner: w)
            drawnShadow = drawn
            drawn.show(active: shell.windowActive)
        } else {
            drawnShadow?.hide()
        }
        if kind != .system, w.hasShadow { w.hasShadow = false }
        // The light line inside the edge comes with the system's shadow; without it the window draws its own (#1881).
        let rim = windowRim ?? WindowRimLayer(window: w)
        windowRim = rim
        rim.show(WindowRim.drawn(kind: kind, fullScreen: w.styleMask.contains(.fullScreen) || fullScreenTransitioning),
                 active: shell.windowActive)
        // The loading bar holds still in a window behind while power saving is active (LoadingIndicator.animates).
        shell.loadingIndicator.powerSaving = saving
    }

    /// Updates each visible pane card's scoped header override banner strictly for the rules affecting that tab.
    func syncHeaderOverrideBanners() {
        let svc = BrowserHeadersService.shared
        for card in shell.paneCards {
            let summary = isIncognito ? nil : svc.bannerSummary(forTab: card.tabID)
            let dismissed = summary.map { svc.isBannerDismissed(for: $0.ownerIDs) } ?? false
            if let owners = summary?.ownerIDs {
                card.headerBannerView.onDismiss = { BrowserHeadersService.shared.dismissBanner(owners: owners) }
                card.headerBannerView.onTogglePause = { BrowserHeadersService.shared.togglePause(owners: owners) }
                card.headerBannerView.onAbort = { BrowserHeadersService.shared.abortFromBanner(owners: owners) }
                card.headerStripView.onExpand = { BrowserHeadersService.shared.expandBanner(owners: owners) }
            } else {
                card.headerBannerViewIfLoaded?.onDismiss = nil
                card.headerBannerViewIfLoaded?.onTogglePause = nil
                card.headerBannerViewIfLoaded?.onAbort = nil
                card.headerStripViewIfLoaded?.onExpand = nil
            }
            card.updateHeaderOverrideBanner(summary: summary, dismissed: dismissed)
        }
    }

    func refresh() { refresh(focusPageOnSelectionChange: true) }

    func refresh(focusPageOnSelectionChange: Bool) {
        LinkSummaryPreviewController.shared.validate(windowID: windowID)
        guard !isTornDown, !isPutAway else { return }
        let space = focusedSpace
        if let editor = window?.childWindows?.lazy.compactMap({ $0 as? StyleEditorPanel }).first(where: { !$0.isClosing }),
           let origin = editor.openedFromSpaceID, origin != space.id {
            // A horizontal gesture can still return to its starting Space. Only
            // a real selection commits and closes that Space's editor, as in Arc.
            editor.close()
        }
        shell.syncEmptyCardAfterSwipe(to: space.theme)
        // Every palette reads the setting; the store's change reaches the windows here (SidebarGlassSetting).
        if SidebarGlassSetting.shared.isOn != store.settings.translucentSidebar { SidebarGlassSetting.shared.isOn = store.settings.translucentSidebar }
        // The panel's edge follows its switch where it is out (#1277).
        if shownFloatingSidebarOutline != store.settings.floatingSidebarOutline {
            shownFloatingSidebarOutline = store.settings.floatingSidebarOutline
            floatingSidebar?.refreshBackdrop()
        }
        // Settings ▸ Tabs ▸ "Sidebar player" (#1317): the window's player shows its cards, or none.
        if sidebarUI.nowPlaying.playerOn != store.settings.sidebarPlayer { sidebarUI.nowPlaying.playerOn = store.settings.sidebarPlayer }
        if SidebarDensitySetting.current != store.settings.tabSize {
            SidebarDensitySetting.current = store.settings.tabSize
            SpaceListView.densityChanged()
            FavoritesGridView.densityChanged()
            SpaceHeaderView.densityChanged()
            SpaceDockView.densityChanged()
            NowPlayingIslandCardView.densityChanged()
            SidebarURLPill.densityChanged()
        }
        // It is its tab's: ⌃Tab left it open over the new tab (#2565). Its extensions belong to the space's profile.
        if siteControlCenter.isShown, siteControlCenterOrigin?.stays(space: space.id, tab: selectedTabID) != true { siteControlCenter.close() }
        // A space change under an open ⌘T bar lists that space's tabs, as Arc's bar does (#721).
        commandBar.follow(space: space.id)
        // Before the theme: a switch to another tab shows its colour in the same frame, not the last tab's (#84).
        syncPageTint()
        refreshSpaceAppearance(for: space)

        refreshShadow()

        let ring = NSColor(space.theme.shadedDark)
        if shell.focusRingColor != ring { shell.focusRingColor = ring }
        browsers.pruneMissingTabs()
        let selected = selectedTabID
        // Before anything lists its media: a locked space's tabs have no player card (#929).
        let locked = Set(browsers.runtimes.keys.filter { store.isLocked(item: $0) })
        if sidebarUI.nowPlaying.locked != locked { sidebarUI.nowPlaying.locked = locked }
        // A tab or another space ends ⌘S's hide in an empty window: becoming empty again holds the sidebar open (#2297).
        if sidebarHiddenInEmptySpace != nil, selected != nil || sidebarHiddenInEmptySpace != focusedSpaceID { sidebarHiddenInEmptySpace = nil }
        // The switcher's ring goes once another tab is selected (#1526).
        if let ringed = sidebarUI.keyboardFocusID,
           !TabSwitcherRing.stays(on: ringed, isTab: store.item(ringed)?.isTab == true, selected: selected) {
            sidebarUI.keyboardFocusID = nil
        }
        // ⌘T's new tab, a link or ⌃Tab opened another tab: the ⌘/⇧-click picks end, as in Arc, and its row is drawn selected.
        sidebarUI.endPicks(ifAnotherTabOpened: selected)
        // Split view: the selected tab's split decides which panes are on screen.
        // While one of its panes is dragged by its bar, it shows as it would be with the pane let go (PaneMoveDrag).
        let stored = selected.flatMap { store.splitContaining($0) }
        let split = paneMoveDrag.preview(of: stored)
        let panes = split.flatMap { $0.children == stored?.children ? nil : $0.children } ?? store.visiblePaneTabIDs(in: focusedSpaceID, window: windowID)
        let factors = SplitPaneLayout.normalizedFactors(ids: panes, stored: split?.split?.widthFactors ?? [:])
        let empty = Set(panes.filter { store.item($0)?.isEmptyTab == true })
        // A lone page's bar: the toolbar, or the developer bar on a Developer Mode site (#185).
        let loneBar = store.settings.showsBar(above: panes.count == 1 ? store.item(panes[0])?.tab?.url : nil)
        if shell.showToolbar != loneBar { shell.showToolbar = loneBar }
        // That bar floats over the page when the setting says so (ToolbarAutoHide); a split's bars never do.
        let hidesBar = store.settings.hidesToolbar(above: panes.count == 1 ? store.item(panes[0])?.tab?.url : nil)
        if shell.autoHideToolbar != hidesBar { shell.autoHideToolbar = hidesBar }
        shell.revealToolbarAtOnce = store.settings.revealToolbarAtOnce
        if shell.edgeToEdge != store.settings.edgeToEdgeContent { shell.edgeToEdge = store.settings.edgeToEdgeContent }
        shell.edgeToEdgeRoundedCorners = store.settings.edgeToEdgeRoundedCorners
        shell.pageMargin = store.settings.pageMargin
        shell.cornerRoundness = store.settings.tabSize.roundness
        shell.sidePanelLook = ExtensionSidePanelLook(headerAbove: store.settings.sidePanelHeaderAbove)
        if shell.sidebarSide != store.settings.sidebarSide { moveSidebar(to: store.settings.sidebarSide) }
        // Before setPanes: a pane whose page is not live yet gets its bar colour now, not white.
        let bars = toolbarColors(panes: panes)
        if bars != shell.toolbarColors { shell.toolbarColors = bars }
        // The same for the bar itself: retarget builds it at once, before browsers.show makes the
        // pane's page visible, so a live page's colour and buttons must already be there. Without
        // them a switch between loaded tabs drew one frame with Back greyed out, on a white bar when
        // the tab had no saved colour (incognito, or any tab before 0.1.26) (#84).
        syncNavStates(panes)
        syncReaders()
        shell.splitGrid = store.settings.splitGrid
        shell.setPanes(panes, factors: factors, orientation: split?.split?.orientation ?? .horizontal, grid: split?.split?.grid,
                       stacks: store.settings.splitStacks ? split?.split?.stacks : nil, focused: selected, empty: empty, animated: true, moving: paneMoveDrag.rearranges)
        syncHomePage(panes: panes, inSplit: split != nil)
        // A page is on screen in one window at a time. Arc keeps the tab selected in every window
        // that has it open: the window in use holds the page, the others show its snapshot dimmed
        // until they are used again (windowDidBecomeKey takes the page back).
        let elsewhere = Set(panes.filter(showsElsewhere))
        let live = panes.filter { !elsewhere.contains($0) }
        let liveFocus = selected.flatMap { elsewhere.contains($0) ? nil : $0 }
        for c in shell.paneCards {
            c.showsElsewhere = elsewhere.contains(c.tabID)
            c.elsewhereSnapshot = c.showsElsewhere || c.videoAway != nil ? app.runtime(for: c.tabID)?.snapshot : nil
            requestElsewhereViewport(for: c)
        }
        syncVideoSpaceStandIns()
        askAboutContainerTabsSoon()
        sidebarUI.splitPaneIDs = panes.count > 1 ? panes : []
        // Arc keeps the find bar with the tab it was opened on: it goes when you switch away (before
        // browsers.show, so the old page stops finding) and comes back when you return.
        let findReturns = findParked && !overlay.findVisible && selected != nil && selected == findTabID
        if overlay.findVisible, selected != findTabID { hideFindBar(); findParked = true }
        if live != browsers.visibleTabIDs || liveFocus != browsers.visibleTabID
            || live.contains(where: { browsers.runtime(for: $0) == nil && store.item($0)?.isEmptyTab == false })
            || live.contains(where: browsers.waitsForItsPane) {
            // Arc: a tab switch puts a playing video in Picture in Picture, a space switch doesn't (#703).
            let autoPiP = AutoPictureInPictureMoment.opensOnLeaving(from: pagesShownForSpace, to: focusedSpaceID,
                                                                    alsoOnSpaceSwitch: store.settings.autoPictureInPictureOnSpaceSwitch)
                && !store.isLocked(space: focusedSpaceID)
            // A window not in use that gets its page back leaves the keys where they are (#1499).
            browsers.show(live, focused: liveFocus,
                          focus: PageElsewhere.focusesPage(requested: focusPageOnSelectionChange && !commandBar.isOpen, windowInUse: isActiveWindow),
                          autoPictureInPicture: autoPiP)
        } else if pagesShownForSpace != focusedSpaceID {
            browsers.spaceChanged(to: focusedSpaceID)
        }
        pagesShownForSpace = focusedSpaceID
        if overlay.findVisible { syncAskOnPage() } else { askOnPage.service.refresh() }
        // Chrome keeps an extension's side panel opened for one tab to that tab: it hides when
        // another tab comes to the front and comes back with its tab.
        sidePanel.followSelectedTab()
        // The Safari engine notice is its tab's too: it goes when another tab comes to the front or its tab closes.
        followEngineNotice()
        // One pill per window (#579): the whole pill only over the agent's tab, from the moment it is in front.
        followAgentPill()
        syncHeaderOverrideBanners()
        shell.layoutContentChildren()
        floatingSidebar?.finishMaterialHandoff(to: space.id)
        // A pill per page (#1123), after the layout: each agent tab's pill over its pane as the panes now lie, or away.
        followAgentPills()
        // The glow on the page an agent controls: only while a tab an agent works in is in front, in or out at once.
        if agentPillShown != nil || !agentPills.isEmpty || agentGlow != nil { updateAgentGlow(step: false) }
        // After browsers.show: the bar finds on the page now in front (showFindBar does). Typing stays with the page.
        if findReturns { showFindBar(focus: false) }
        syncPeeks(onScreen: panes)
        syncRingPanel()
        syncSidebarUI()
        window?.title = selectedTab?.displayTitle ?? space.title

        // Another space came to the front (a shortcut, the menu) while one was being made: the page goes.
        if let origin = creationOrigin, sidebarUI.spaceCreation != nil, focusedSpaceID != origin { leaveSpaceCreation() }
        if sidebarVisible != lastSidebarVisible {
            lastSidebarVisible = sidebarVisible
            if lastSidebarVisible, !shell.contentFullscreen, let floating = floatingSidebar, floating.beginDock() {
                // Docking the sidebar while it is out over the window: it grows into place on the
                // window's own slide, and the window's buttons come back once it is docked, as the floating
                // sidebar's stand-ins go. A page in full screen docks it out of sight, the old way.
                shell.animateSidebar(visible: true, floating: false, fullscreen: shell.contentFullscreen, width: shell.sidebarWidth,
                                     alongside: { floating.dockProgress($0) },
                                     completion: { [weak self] in
                                         if floating.finishDock() {
                                             let drift = self?.shell.lastSidebarSlidePageDrift.map { ": page moved \($0) pt" } ?? ""
                                             CraLog.note("sidebar docked in place\(drift)")
                                         }
                                         guard let self else { return }
                                         (self.window as? CraWindow)?.trafficLightsHidden = !self.lastSidebarVisible
                                     })
            } else {
                // Hidden in a window with no tab, the sidebar is held open over it (#483): the shell lays
                // out for a floating sidebar, so its flags match the panel the sidebar is about to be in.
                let heldOpen = sidebarPresentation.mode == .heldOpen
                // ⌘S between docked and hidden: the window's buttons ride the slide in the sidebar's top row, as the
                // icons under them do, instead of fading where they rest (#2022). Into the floating panel, or with a
                // page in full screen, they fade as before.
                let rides = TrafficLightLayout.windowButtonsRideSlide(sidebarFloats: heldOpen, pageFullScreen: shell.contentFullscreen)
                let craWindow = window as? CraWindow
                if !rides { craWindow?.trafficLightsHidden = !lastSidebarVisible }
                // Anchoring while the sidebar floats: bring it home first so it slides from there.
                if lastSidebarVisible { floatingSidebar?.prepareForAnchoring() }
                // Sliding out they go once it has taken them out of the window; a slide back in before then keeps them.
                let hideAfterSlide: (() -> Void)? = rides && !lastSidebarVisible ? { [weak self] in
                    guard let self, !self.lastSidebarVisible else { return }
                    (self.window as? CraWindow)?.setTrafficLightsHidden(true, fading: false)
                } : nil
                shell.animateSidebar(visible: lastSidebarVisible, floating: heldOpen, fullscreen: shell.contentFullscreen, width: shell.sidebarWidth,
                                     completion: hideAfterSlide)
                // Sliding in they show at once, now that the slide has them at the window's edge with the sidebar.
                if rides, lastSidebarVisible {
                    craWindow?.setTrafficLightsHidden(false, fading: false)
                    craWindow?.positionTrafficLights()
                }
            }
            floatingSidebar?.sidebarVisibilityChanged()
        }
        holdSidebarOpenIfEmpty()
        if CGFloat(store.prefs.sidebarWidth) != lastSidebarWidth {
            lastSidebarWidth = CGFloat(store.prefs.sidebarWidth)
            shell.sidebarWidth = sidebarUI.libraryPage.map { libraryWidth($0) } ?? lastSidebarWidth
        }
    }

    /// Apply the current Space material without rebuilding panes or waiting for the website repaint.
    func refreshSpaceAppearance(for space: Space) {
        // The sidebar's theme: the space's, or its front page's colour (Settings ▸ Tabs ▸ Sidebar follows the page).
        let theme = sidebarUI.shownTheme(of: space)
        let palette = sidebarUI.shownPalette(of: space)
        // refresh runs on every store change (each page title, each window move). A new root
        // view rebuilds its whole SwiftUI tree, and a new window appearance or background redraws
        // every view, so all of these follow the theme only when it changes. What the root
        // views show beyond the palette they observe themselves.
        // The material too: View ▸ Appearance picks it for every space without changing the theme (#700).
        if shownTheme != theme.shown || shownGlass != palette.glass || shownLightMaterial != palette.lightMaterial
            || shownMacOSDark != palette.macOSDark {
            shownTheme = theme.shown
            shownGlass = palette.glass
            shownLightMaterial = palette.lightMaterial
            shownMacOSDark = palette.macOSDark
            // A swipe in the floating sidebar changes space under it (issue #12).
            floatingSidebar?.refreshBackdrop()
            shell.isDarkTheme = palette.isDark
            shell.glowSpaceDark = SplitPaneLook.glowSpaceIsDark(shown: theme.shown)
            shell.cardGround = theme.emptyCardGround
            // The space's light or dark goes to the window's content (sidebar, toolbar, pages'
            // frame), not to the window: AppKit hands a window's appearance to every menu, sheet,
            // alert and popover it presents, and those follow macOS as Arc's do, whatever the
            // space colour (#171).
            shell.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
            // The command bar follows macOS (#187); only its selected row and info badge take the
            // space's palette, also when the space changes under an open bar.
            commandBar.theme = space.theme.shown
            shell.setSpaceTheme(palette)
        }
    }

    /// Settings ▸ Tabs ▸ "Sidebar follows the page" (PageTint): the selected tab's toolbar colour (the focused pane in a
    /// split), as ToolbarColor reads it but with no canvas stand-in. While switching to a page whose colour isn't known
    /// yet (e.g., an unvisited Favorite), the Space keeps its previous page colour until the new page reports one (#1850);
    /// an empty Space or blank tab returns to the Space's own theme. Returns whether it changed.
    @discardableResult
    func syncPageTint() -> Bool {
        var fronts: [UUID: (reported: String?, remembered: String?)] = [:]
        if store.settings.sidebarFollowsPage {
            // The spaces a swipe pages through each show their own front page's colour, not only this one (#1850).
            for space in store.pagedSpaces(window: windowID) {
                let tab = space.id == focusedSpaceID ? selectedTabID : store.selectedTabID(in: space.id, window: windowID)
                // An empty space or blank tab has no page colour to wait for, so it returns to the space's theme.
                guard let tab, let item = store.item(tab), item.isTab, !item.isEmptyTab else { continue }
                fronts[space.id] = (browsers.runtime(for: tab)?.themeColor, item.tab?.themeColor)
            }
        }
        let tints = PageTint.colors(enabled: store.settings.sidebarFollowsPage, fronts: fronts, keeping: sidebarUI.pageTints)
        guard sidebarUI.pageTints != tints else { return false }
        sidebarUI.pageTints = tints
        return true
    }

    /// The browser window the user is in (AppDelegate follows the key window).
    private var isActiveWindow: Bool { store.activeWindowID == windowID }

    /// `cra://debug?tabIcon=` (#640): "picker" opens Change Icon…'s picker over the selected tab's row, as the
    /// menu row does; "emoji:<e>", "symbol:<name>" or "none" picks that, as the picker does. Then logs the tab's
    /// custom icon ("tab icon <step>: key=custom-emoji- dark=-" or "key=none"). `tab`, a tab's id or text in its
    /// address, does it on that tab and leaves the selection, as that row's menu does, so its page is not opened.
    func testTabIcon(_ step: String, tab: String? = nil) {
        let named = tab.flatMap { v in
            UUID(uuidString: v) ?? store.allTabs().first { $0.tab?.url.contains(v) == true }?.id
        }
        guard let id = tab == nil ? selectedTabID : named else { return CraLog.note("tab icon \(step): no tab") }
        if step == "picker" {
            func list(in v: NSView) -> SpaceListView? {
                if let l = v as? SpaceListView, l.spaceID == focusedSpaceID { return l }
                return v.subviews.lazy.compactMap { list(in: $0) }.first
            }
            guard let l = window?.contentView.flatMap(list(in:)) else { return CraLog.note("tab icon picker: no list") }
            l.showTabIconPicker(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                CraLog.note("tab icon picker: \(TabIconPicker.shown?.isShown == true ? "shown" : "not shown")")
            }
            return
        }
        let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
        let icon: SpaceIcon = parts.first == "emoji" && parts.count == 2 ? .emoji(parts[1])
            : parts.first == "symbol" && parts.count == 2 ? .symbol(parts[1]) : .none
        TabIconPicker.apply(icon, to: id, store: store, favicons: app.favicons)
        let key = store.item(id)?.tab?.customIconKey
        let prefix = key.map { k in ["custom-emoji-", "custom-symbol-", "custom-"].first { k.hasPrefix($0) } ?? k } ?? "none"
        let dark = app.favicons.glyphIsDark(forKey: key).map { $0 ? "1" : "0" } ?? "-"
        let image = key.flatMap { app.favicons.image(forKey: $0) } != nil ? 1 : 0
        CraLog.note("tab icon \(step): key=\(prefix) dark=\(dark) image=\(image)")
    }

    /// `cra://debug?groupIcon=<title>&pick=` (Open folders on cards, GroupIcon): Change Icon… on the group of that name
    /// in the window's space. "picker" logs whether a tab's Emoji | Icon picker is on screen, as the group menu's
    /// Change Icon… opens it; "emoji:<e>", "symbol:<name>" or "none" picks that, as the picker does, and logs the icon
    /// saved on the group ("group icon <title> emoji:🍝: key=custom-emoji- image=1", or "key=none").
    func testGroupIcon(_ title: String, pick: String) {
        if pick == "picker" {
            return CraLog.note("group icon \(title) picker: \(TabIconPicker.shown?.isShown == true ? "shown" : "not shown")")
        }
        let space = focusedSpace
        func find(in parent: UUID, depth: Int) -> SidebarItem? {
            guard depth < 64 else { return nil }
            for c in store.children(of: parent) where c.isFolder {
                if c.title == title { return c }
                if let f = find(in: c.id, depth: depth + 1) { return f }
            }
            return nil
        }
        guard let group = find(in: space.pinnedContainerID, depth: 0) ?? find(in: space.todayContainerID, depth: 0) else {
            return CraLog.note("group icon \(title) \(pick): no group")
        }
        let parts = pick.split(separator: ":", maxSplits: 1).map(String.init)
        let icon: SpaceIcon = parts.first == "emoji" && parts.count == 2 ? .emoji(parts[1])
            : parts.first == "symbol" && parts.count == 2 ? .symbol(parts[1]) : .none
        // folder and logo: Tab's Logo | Folder under the picker (#1426).
        if pick == "folder" || pick == "logo" {
            TabIconPicker.choose(pick == "folder" ? .folder : .logo, for: group.id, store: store, favicons: app.favicons)
            TabIconPicker.shown?.performClose(nil)
        } else {
            TabIconPicker.apply(icon, to: group.id, store: store, favicons: app.favicons)
        }
        let key = store.item(group.id)?.groupIconKey
        let prefix = key.map { k in ["custom-emoji-", "custom-symbol-", "custom-"].first { k.hasPrefix($0) } ?? k } ?? "none"
        let image = key.flatMap { app.favicons.image(forKey: $0) } != nil ? 1 : 0
        let folder = store.item(group.id)?.groupShowsFolder == true ? " folder=1" : ""
        CraLog.note("group icon \(title) \(pick): key=\(prefix) image=\(image)\(folder)")
    }

    /// `cra://debug?dragEnd`: a drag of a row of this window's list let go at a screen point
    /// with nothing taking it, as a drag out of the sidebar ends (#219).
    func testDragEnded(_ id: UUID, at screenPoint: NSPoint) {
        // A favorite's drag ends on its tile (#1005).
        func tile(in v: NSView) -> FavoriteTileView? {
            if let t = v as? FavoriteTileView, t.itemID == id, !t.isHiddenOrHasHiddenAncestor { return t }
            return v.subviews.lazy.compactMap { tile(in: $0) }.first
        }
        if store.isFavorite(id) {
            guard let t = window?.contentView.flatMap(tile(in:)) else { CraLog.note("dragEnd: no favorite tile"); return }
            return t.dragEnded(at: screenPoint, operation: [])
        }
        func list(in v: NSView) -> SpaceListView? {
            if let l = v as? SpaceListView, l.spaceID == focusedSpaceID { return l }
            return v.subviews.lazy.compactMap { list(in: $0) }.first
        }
        guard let l = window?.contentView.flatMap(list(in:)) else { CraLog.note("dragEnd: no list"); return }
        l.dragEnded(id, at: screenPoint, operation: [])
    }

    /// `cra://debug?sidebarEdge=doubleClick`: a double click's two presses sent to the sidebar's edge as AppKit sends
    /// them (#819), then the sidebar's width.
    func testSidebarEdgeDoubleClick() {
        let handle = shell.resizeHandle
        guard let window, handle.window === window else { CraLog.note("sidebar edge: no handle"); return }
        let at = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
        CraLog.note("sidebar edge before: \(Int(shell.sidebarWidth)) pt")
        for (type, clicks) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { continue }
            if type == .leftMouseDown { handle.mouseDown(with: e) } else { handle.mouseUp(with: e) }
        }
        CraLog.note("sidebar edge after: \(Int(shell.sidebarWidth)) pt, saved \(Int(store.prefs.sidebarWidth)) pt")
    }

    /// `cra://debug?sidebarEdge=drag&to=<pt>[&seconds=<s>]`: a press on the sidebar's edge, dragged in steps of 1/60 s
    /// until the sidebar is `to` points wide, and let go, as AppKit sends them to the edge (no pointer); "sidebar edge
    /// drag: <from> → <width> pt" after the release.
    func testSidebarEdgeDrag(to width: CGFloat, seconds: TimeInterval) {
        let handle = shell.resizeHandle
        guard let window, handle.window === window else { CraLog.note("sidebar edge drag: no handle"); return }
        let from = shell.sidebarWidth
        let start = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
        let dx = handle.side.place(dx: width - from)
        func send(_ type: NSEvent.EventType, _ x: CGFloat) {
            guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: start.x + x, y: start.y), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            switch type {
            case .leftMouseDown: handle.mouseDown(with: e)
            case .leftMouseUp: handle.mouseUp(with: e)
            default: handle.mouseDragged(with: e)
            }
        }
        send(.leftMouseDown, 0)
        let steps = max(1, Int(seconds * 60))
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds * Double(i) / Double(steps)) {
                send(.leftMouseDragged, dx * CGFloat(i) / CGFloat(steps))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05) { [weak self] in
            send(.leftMouseUp, dx)
            CraLog.note("sidebar edge drag: \(Int(from)) → \(Int(self?.shell.sidebarWidth ?? 0)) pt")
        }
    }

    /// `cra://debug?sidebarEdge=point`: "sidebar edge point: <x> <y>", the middle of the sidebar's edge on the screen
    /// from its top left, where a real drag of the edge starts.
    func testSidebarEdgePoint() {
        let handle = shell.resizeHandle
        guard let window, handle.window === window, !handle.isHidden, let top = NSScreen.screens.first?.frame.maxY else {
            CraLog.note("sidebar edge point: none"); return
        }
        let p = window.convertPoint(toScreen: handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil))
        CraLog.note("sidebar edge point: \(Int(p.x.rounded())) \(Int((top - p.y).rounded()))")
    }

    /// `cra://debug?edgeDrag`: the focused space's list held at the sidebar's edge for `hold`
    /// seconds as a row's drag would be; logs the space before and after (#499).
    func testEdgeDrag(_ direction: SidebarEdgeDrag.Direction, hold: TimeInterval) {
        func list(in v: NSView) -> SpaceListView? {
            if let l = v as? SpaceListView, l.spaceID == focusedSpaceID { return l }
            return v.subviews.lazy.compactMap { list(in: $0) }.first
        }
        guard let l = window?.contentView.flatMap(list(in:)) else { CraLog.note("edgeDrag: no list"); return }
        let from = focusedSpace.title
        l.testEdgeDrag(direction, hold: hold) { [weak self] in
            guard let self else { return }
            CraLog.note("edgeDrag: \(direction) \(String(format: "%.1f", hold))s from=\(from) to=\(self.focusedSpace.title)")
        }
    }

    /// `cra://debug?dropLink`: a link from a page or another app let go on the focused space's list
    /// (#419), from a pasteboard holding what Mail or a page's link drag holds: its address and,
    /// with `name`, its text; a file:// address as the downloads tray writes a file. It goes through the drop's own pasteboard read, placement and tab.
    func testDropLink(_ url: String, name: String?, row text: String?, onto: Bool, asText: Bool = false) {
        func list(in v: NSView) -> SpaceListView? {
            if let l = v as? SpaceListView, l.spaceID == focusedSpaceID { return l }
            return v.subviews.lazy.compactMap { list(in: $0) }.first
        }
        guard let l = window?.contentView.flatMap(list(in:)) else { CraLog.note("dropLink: no list"); return }
        let pb = NSPasteboard(name: .init("dk.kildahl.cra.test-drop-link"))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        let item = NSPasteboardItem()
        // A file:// address goes as the downloads tray's drag writes it: `public.file-url`; text dragged out of a
        // page's selection as plain text only (#926).
        item.setString(url, forType: asText ? .string : url.hasPrefix("file:") ? .fileURL : .URL)
        if let name { item.setString(name, forType: .urlName) }
        pb.writeObjects([item])
        guard let link = SpaceListView.link(on: pb) else { CraLog.note("dropLink: refused \(url)"); return }
        guard let point = l.testDropPoint(row: text, onto: onto) else { CraLog.note("dropLink: no row with \(text ?? "")"); return }
        let drop = l.resolve(dragged: SidebarListDrop.link, at: point)
        CraLog.note("dropLink: line \(l.testLineInsets(drop))")
        // Where the tab landed, read back from the store: its folder's name, or its section, and its place there.
        guard let tab = l.dropLink(link, drop: drop), let parent = tab.parentID.flatMap(store.item) else {
            CraLog.note("dropLink: refused \(link.url)"); return
        }
        let place = parent.isFolder ? (parent.title ?? "folder") : (store.isPinned(tab.id) ? "Pinned" : "Today")
        CraLog.note("dropLink: opened \(link.url) in \(place) at \(parent.children.firstIndex(of: tab.id) ?? -1)")
        // The row's title before the page loads (#1800): "" leaves it to the page.
        CraLog.note("dropLink: titled \"\(tab.tab?.savedTitle ?? "")\"")
    }

    /// `cra://debug?pickedMenu=<n>`: picks the focused space's first n listed tabs, as ⌘-click does,
    /// and logs the menu a right-click on the first one opens (#356): "|" between rows, "──" for a
    /// separator, "▸" after a submenu, " (off)" after a dimmed row. `run` picks the row (or a submenu's
    /// row) with that title (its "…" may be left off) and logs what it copied; the clipboard gets its
    /// old contents back.
    func testPickedMenu(count: Int, label: String, run: String?) {
        func rows(in v: NSView) -> [TabRowView] {
            (v as? TabRowView).map { [$0] } ?? v.subviews.flatMap { rows(in: $0) }
        }
        let listed = store.listedTabIDs(in: focusedSpaceID, window: windowID)
        guard listed.count >= count, let first = listed.first,
              let row = window?.contentView.flatMap(rows(in:))?.first(where: { $0.model?.id == first })
        else { CraLog.note("picked menu \(label): no row"); return }
        sidebarUI.multiSelection = Set(listed.prefix(count))
        sidebarUI.openWhenPicked = selectedTabID
        guard let menu = row.contextMenu(at: .zero) else { CraLog.note("picked menu \(label): no menu"); return }
        CraLog.note("picked menu \(label): \(Self.menuReadout(menu))")
        let rows = menu.items + menu.items.flatMap { $0.submenu?.items ?? [] }
        guard let run, let item = rows.first(where: { $0.title == run || $0.title == run + "…" }), let owner = item.menu else { return }
        let copied = Self.probeClipboard { owner.performActionForItem(at: owner.index(of: item)) }
        CraLog.note("picked menu \(label) ran \(run): \(copied) picks=\(sidebarUI.multiSelection.count)")
    }

    /// For test hooks: a menu's rows, "|" between rows, "──" for a separator, "▸" after a submenu,
    /// " (off)" after a dimmed row, " ⌥" after a row ⌥ shows in place of the one before it, a row's subtitle in “ ” after it.
    static func menuReadout(_ menu: NSMenu, icons: Bool = false) -> String {
        menu.items.map { item -> String in
            if item.isSeparatorItem { return "──" }
            if let swatches = item.view as? GroupColorSwatches { return swatches.debugReadout }
            let icon = icons && item.requestsVisibleImage ? "[icon]" : ""
            let title = icon + item.title + (item.submenu != nil ? " ▸" : "")
            var subtitle = ""
            if #available(macOS 14.4, *), let s = item.subtitle, !s.isEmpty { subtitle = " “\(s)”" }
            return title + (item.isEnabled ? "" : " (off)") + (item.isAlternate ? " ⌥" : "") + subtitle
        }.joined(separator: "|")
    }

    /// `cra://debug?tabMenu=<n>`: logs the menu a right-click on the focused space's n-th listed tab
    /// opens, nothing picked (rows as menuReadout writes them, then its Edit Pinned Page, Move to, Move to Folder and
    /// Move to Group submenus, and a live folder's Single Sign-On with ✓). `run` picks a row by title, in a submenu too
    /// (top-level rows first), and logs the space's pinned and Today rows (page queries) and the open tab (#600), then the
    /// name in edit if the row opened one. `group`: the n-th Tidy Tabs header's menu. `run=Color <name>` picks a color
    /// from a group's swatches (Open folders on cards), as a click on it does; `run=Color custom` presses the ring after
    /// them, which opens its picker beside the group.
    func testTabMenu(_ n: Int, label: String, run: String?, icons: Bool = false, split: Bool = false, folder: Bool = false, group: Bool = false,
                     show: TimeInterval? = nil, keepPicks: Bool = false) {
        let kind = group ? "group menu" : folder ? "folder menu" : split ? "split menu" : "tab menu"
        func rows(in v: NSView) -> [SidebarRowView] {
            if let r = v as? TabRowView, !split, !folder, !group { return [r] }
            if let r = v as? FolderRowView, folder, !r.isHiddenOrHasHiddenAncestor { return [r] }
            if let r = v as? GroupHeaderRowView, group, !r.isHiddenOrHasHiddenAncestor { return [r] }
            if let r = v as? SplitRowView, split, !r.isHiddenOrHasHiddenAncestor { return [r] }
            return v.subviews.flatMap { rows(in: $0) }
        }
        let found = window?.contentView.flatMap(rows(in:)) ?? []
        let row: SidebarRowView?
        if folder {
            let folders = found.compactMap { $0 as? FolderRowView }.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            row = folders.indices.contains(n - 1) ? folders[n - 1] : nil
        } else if group {
            // The n-th Tidy Tabs header from the top of the list.
            let headers = found.compactMap { $0 as? GroupHeaderRowView }.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            row = headers.indices.contains(n - 1) ? headers[n - 1] : nil
        } else if split {
            // The n-th split row from the top of the list.
            let splits = found.compactMap { $0 as? SplitRowView }.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
            row = splits.indices.contains(n - 1) ? splits[n - 1] : nil
        } else {
            let listed = store.listedTabIDs(in: focusedSpaceID, window: windowID)
            row = listed.indices.contains(n - 1) ? found.first { ($0 as? TabRowView)?.model?.id == listed[n - 1] } : nil
        }
        guard let row else { CraLog.note("\(kind) \(label): no row \(n)"); return }
        // keep=1: the menu of picked rows, as a right-click on one of them opens it (#1972).
        if !keepPicks { sidebarUI.clearPicks() }
        // A folder's or a group's menu opens as a right-click at the row's middle opens it, so the row keeps where its
        // menu opened (SidebarRowView.menuPoint), which the ring's picker's Back opens it at again.
        let menu: NSMenu?
        if folder || group,
           let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil),
                                               modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            menu = row.menu(for: rightClick)
        } else {
            menu = row.contextMenu(at: .zero)
        }
        guard let menu else { CraLog.note("\(kind) \(label): no menu"); return }
        CraLog.note("\(kind) \(label): \(Self.menuReadout(menu))")
        // show=<seconds>: the menu on screen at the row for that long, as a right-click opens it, for a picture of it.
        if let show {
            let close = Timer(timeInterval: show, repeats: false) { _ in menu.cancelTracking() }
            RunLoop.main.add(close, forMode: .eventTracking)
            DispatchQueue.main.async {
                CraLog.note("\(kind) \(label) shown")
                menu.popUp(positioning: nil, at: NSPoint(x: row.bounds.midX, y: row.bounds.midY), in: row)
            }
            return
        }
        // Every row, submenus' rows too at any depth (a live folder's Pull Requests ▸ Single Sign-On ▸ Required, #1279).
        func flat(_ m: NSMenu) -> [NSMenuItem] { m.items.flatMap { [$0] + ($0.submenu.map(flat) ?? []) } }
        for item in flat(menu) where item.title == L10n.lookup("Single Sign-On") {
            if let requests = item.menu { CraLog.note("\(kind) \(label) requests: \(Self.menuReadout(requests))") }
            CraLog.note("\(kind) \(label) \(item.title): " + item.submenu!.items.map { $0.isSeparatorItem ? "──" : $0.title + ($0.state == .on ? " ✓" : "") }
                .joined(separator: "|"))
        }
        for item in menu.items where item.submenu != nil
            && (["Edit Pinned Page", "Move to", "Move to Folder", "Move to Group"].contains(item.title) || split) {
            // Move to Folder's rows with their depth ("› " each) and the folder the tab is in (✓), discussion #987.
            let rows = item.title == "Move to Folder"
                ? item.submenu!.items.map { $0.isSeparatorItem ? "──" : String(repeating: "› ", count: $0.indentationLevel) + $0.title + ($0.state == .on ? " ✓" : "") }
                    .joined(separator: "|")
                : Self.menuReadout(item.submenu!, icons: icons)
            CraLog.note("\(kind) \(label) \(item.title): \(rows)")
        }
        let all = menu.items + menu.items.flatMap { $0.submenu.map(flat) ?? [] }
        guard let run else { return }
        if run.hasPrefix("Color "), let swatches = all.lazy.compactMap({ $0.view as? GroupColorSwatches }).first {
            if !swatches.debugPick(String(run.dropFirst("Color ".count))) { CraLog.note("\(kind) \(label): no swatch \(run)") }
        } else {
            guard let item = all.first(where: { $0.title == run }), let owner = item.menu else { return }
            // A folder's or a group's row that copies (Copy All Links) logs what it copied; the clipboard is put back.
            let copied = Self.probeClipboard { owner.performActionForItem(at: owner.index(of: item)) }
            if copied != "-" { CraLog.note("\(kind) \(label) copied: \(copied)") }
        }
        guard let space = store.space(focusedSpaceID) else { return }
        let query = { (id: UUID) in self.store.item(id)?.tab.flatMap { URL(string: $0.url)?.query } ?? "-" }
        let list = { (container: UUID) in
            self.store.children(of: container).map { $0.isSplit ? $0.children.map(query).joined(separator: "+") : query($0.id) }.joined(separator: " ")
        }
        let open = store.selectedTabID(window: windowID).map(query) ?? "-"
        CraLog.note("\(kind) \(label) ran \(run): pinned: \(list(space.pinnedContainerID)) today: \(list(space.todayContainerID)) open: \(open)")
        // New Group with Tab opens its group's name for typing (Open folders on cards).
        if let editing = sidebarUI.renamingID, let item = store.item(editing), item.isFolder {
            CraLog.note("\(kind) \(label) renaming: \(item.title ?? "Folder")")
        }
    }

    /// `cra://debug?spaceMenu=<label>`: logs the menu a right-click on the open space's header
    /// opens, rows as menuReadout writes them (#413: no Set Profile in an incognito window).
    func testSpaceMenu(label: String) {
        var headers: [SpaceHeaderView] = []
        func collect(_ v: NSView) {
            if let h = v as? SpaceHeaderView, !h.isHiddenOrHasHiddenAncestor { headers.append(h) }
            v.subviews.forEach(collect)
        }
        window?.contentView.map(collect)
        guard let menu = headers.first?.makeSpaceMenu() else { CraLog.note("space menu \(label): no header"); return }
        CraLog.note("space menu \(label): \(Self.menuReadout(menu))")
    }

    /// Reproduce the AppKit tracking / row-delivery handoff without moving the real pointer.
    func testFloatingSpaceMenu(step: String) {
        guard let side = floatingSidebar else { return }
        if step == "away" {
            side.requestAutomaticHide()
            CraLog.note("floating space menu dismissed: sidebar=\(side.isShown ? 1 : 0)")
            return
        }
        let anchor = shell.sidebarHost
        guard let panel = side.panelWindow, anchor.floatingSidebarPanel === panel,
              let menu = SpaceMenu.make(spaceID: focusedSpaceID, store: store, ui: sidebarUI,
                                        actions: sidebarActions, anchor: anchor),
              let row = menu.items.firstIndex(where: { $0.title == "Edit Theme Color…" }) else {
            CraLog.note("floating space menu: missing anchor or menu")
            return
        }
        menu.delegate?.menuWillOpen?(menu)
        side.heldOut = false
        side.requestAutomaticHide()
        let tracking = side.isShown
        menu.delegate?.menuDidClose?(menu)
        side.requestAutomaticHide()
        let handoff = side.isShown
        if step == "select" { menu.performActionForItem(at: row) }
        let editor = window?.childWindows?.contains { $0 is StyleEditorPanel && $0.isVisible } == true
        side.requestAutomaticHide()
        CraLog.note("floating space menu \(step): tracking=\(tracking ? 1 : 0) handoff=\(handoff ? 1 : 0) editor=\(editor ? 1 : 0) sidebar=\(side.isShown ? 1 : 0)")
    }

    /// `cra://debug?listMenu=<label>`: logs the menu a right-click on the open space's list opens under its rows,
    /// rows as menuReadout writes them. `run` picks the row with that title (Rename Space… opens its dialog).
    func testListMenu(label: String, run: String?) {
        var lists: [SpaceListView] = []
        func collect(_ v: NSView) {
            if let l = v as? SpaceListView, l.spaceID == focusedSpaceID, !l.isHiddenOrHasHiddenAncestor { lists.append(l) }
            v.subviews.forEach(collect)
        }
        window?.contentView.map(collect)
        // The floating sidebar's list is in its own panel (#1487).
        floatingSidebar?.contentRoot.map(collect)
        guard let menu = lists.first?.listMenu() else { CraLog.note("list menu \(label): no list"); return }
        CraLog.note("list menu \(label): \(Self.menuReadout(menu))")
        guard let run, let index = menu.items.firstIndex(where: { $0.title == run }) else { return }
        menu.performActionForItem(at: index)
    }

    /// `cra://debug?favoriteMenu=<n>`: logs the menu a right-click on the n-th favorite tile opens
    /// (grid order, rows as menuReadout writes them). `run` picks the row with that title and logs
    /// the tile's tab after it: muted as saved and as Chromium has the page (#387).
    func testFavoriteMenu(tile n: Int, label: String, run: String?) {
        var tiles: [FavoriteTileView] = []
        func collect(_ v: NSView) {
            if let t = v as? FavoriteTileView, !t.isHiddenOrHasHiddenAncestor { tiles.append(t) }
            v.subviews.forEach(collect)
        }
        window?.contentView.map(collect)
        tiles.sort { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        guard tiles.indices.contains(n - 1), let menu = tiles[n - 1].contextMenu() else {
            CraLog.note("favorite menu \(label): no tile \(n)"); return
        }
        CraLog.note("favorite menu \(label): \(Self.menuReadout(menu))")
        guard let run else { return }
        // A row the menu doesn't have (run=-) runs nothing: the lists below are read as they are (#806).
        guard let index = menu.items.firstIndex(where: { $0.title == run }) else { logFavoriteLists(label); return }
        menu.performActionForItem(at: index)
        let id = tiles[n - 1].itemID
        // Close Tab asks the page first ("Leave site?", #944) and closes when it answers: read the tab after that.
        func report(_ tries: Int) {
            if tries > 0, app.mainWindows.contains(where: { $0.browsers.isAskingBeforeClosing(id) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { report(tries - 1) }
                return
            }
            let page = app.runtime(for: id).map { $0.browser.isAudioMuted() ? "muted" : "unmuted" } ?? "not loaded"
            CraLog.note("favorite menu \(label) ran \(run): saved=\(store.item(id)?.tab?.muted == true ? "muted" : "unmuted") page=\(page)")
            logFavoriteLists(label)
        }
        report(100)
    }

    /// The space's favorites and Today after a favorite menu's row ran, a split as its panes' pages joined by +, and
    /// the open tab (#600).
    private func logFavoriteLists(_ label: String) {
        guard let space = store.space(focusedSpaceID) else { return }
        let query = { (id: UUID) in self.store.item(id)?.tab.flatMap { URL(string: $0.url)?.query } ?? "-" }
        let list = { (container: UUID) in
            self.store.children(of: container).map { $0.isSplit ? $0.children.map(query).joined(separator: "+") : query($0.id) }.joined(separator: " ")
        }
        let open = store.selectedTabID(window: windowID).map(query) ?? "-"
        CraLog.note("favorite menu \(label) favorites: \(list(space.favoritesContainerID)) today: \(list(space.todayContainerID)) open: \(open)")
    }

    /// For test hooks: runs `action` and returns what it put on the clipboard ("-" for nothing, line
    /// breaks as ⏎), then puts the clipboard's old contents back.
    static func probeClipboard(_ action: () -> Void) -> String {
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
        } ?? []
        let before = pb.changeCount
        action()
        guard pb.changeCount != before else { return "-" }
        let copied = (pb.string(forType: .string) ?? "").replacingOccurrences(of: "\n", with: "⏎")
        pb.clearContents()
        pb.writeObjects(saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        })
        return copied
    }

    /// `cra://debug?pickedCopy=<clicks>`: clicks rows of the focused space's list as the pointer
    /// would, "c2" ⌘-clicking the second listed tab and "s3" ⇧-clicking the third (an empty list
    /// picks nothing), then presses ⇧⌘C as a key event, so the menu's key equivalent runs as
    /// typed, and logs what reached the clipboard (#322). The clipboard gets its old contents back.
    func testPickedCopy(clicks: String, label: String) {
        let listed = store.listedTabIDs(in: focusedSpaceID, window: windowID)
        sidebarUI.clearPicks()
        for click in clicks.split(separator: ",") {
            guard let n = Int(click.dropFirst()), listed.indices.contains(n - 1) else { CraLog.note("picked copy \(label): no row \(click)"); return }
            sidebarUI.pick(listed[n - 1], range: click.first == "s", in: store)
        }
        guard let window else { return }
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
        } ?? []
        let before = pb.changeCount
        TestGesture.key("C", keyCode: 8, modifiers: [.command, .shift], in: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            let copied = pb.changeCount != before ? pb.string(forType: .string) ?? "" : "-"
            CraLog.note("picked copy \(label): \(copied.replacingOccurrences(of: "\n", with: "⏎")) picks=\(self?.sidebarUI.multiSelection.count ?? 0)")
            guard pb.changeCount != before else { return }
            pb.clearContents()
            pb.writeObjects(saved.map { types in
                let item = NSPasteboardItem()
                for (type, data) in types { item.setData(data, forType: type) }
                return item
            })
        }
    }

    /// The tab's page belongs to another window that has it open: the window in use takes it,
    /// others keep it where it is. Windows restored at launch (none has the page yet, and
    /// `app.mainWindows` is still empty) leave it to the window in use, else the first one.
    /// Scenarios (#1499): "live=<pages> blurred=<pages>", each page by its address's query, "-" for none.
    var debugPagesElsewhere: String {
        let name = { (id: UUID) in URL(string: self.store.item(id)?.tab?.url ?? "")?.query ?? id.uuidString.prefix(8).description }
        let live = browsers.visibleTabIDs.map(name).joined(separator: ",")
        let blurred = shell.paneCards.filter(\.showsElsewhere).map { name($0.tabID) }.joined(separator: ",")
        return "live=\(live.isEmpty ? "-" : live) blurred=\(blurred.isEmpty ? "-" : blurred)"
    }

    /// Scenarios: this becomes the window in use, as a click on it does, so its dimmed pages come back to it.
    func showPageHere() {
        store.activeWindowID = windowID
        showWindow(nil)
        NSApp.activate()
        refresh()
    }

    /// `cra://debug?elsewhereCard=` (#2290): the pages another window has with a card over them, "-" for none, as in Arc.
    var debugElsewhereCards: String {
        let name = { (id: UUID) in URL(string: self.store.item(id)?.tab?.url ?? "")?.query ?? id.uuidString.prefix(8).description }
        let cards = shell.paneCards.filter(\.debugCardOverElsewhere).map { name($0.tabID) }.joined(separator: ",")
        return "cards=\(cards.isEmpty ? "-" : cards)"
    }

    /// Arc draws the page another window has sharp (#2290): its whole viewport at full size, taken once from the window
    /// that shows it, for as long as this card shows it elsewhere.
    private func requestElsewhereViewport(for card: PaneCardView) {
        guard card.showsElsewhere, card.videoAway == nil, !card.elsewhereViewportRequested,
              let rt = app.runtime(for: card.tabID) else { return }
        card.elsewhereViewportRequested = true
        let tabID = card.tabID
        BrowserManager.captureViewport(of: rt) { [weak card] image in
            guard let card, card.tabID == tabID, card.showsElsewhere, card.elsewhereViewportRequested else { return }
            if let image { card.elsewhereViewport = image } else { card.elsewhereViewportRequested = false }
        }
    }

    /// `cra://debug?elsewhereLook=` (#2290): how each card draws a page another window has, "<page>:<look>", "-" for none.
    var debugElsewhereLook: String {
        let name = { (id: UUID) in URL(string: self.store.item(id)?.tab?.url ?? "")?.query ?? id.uuidString.prefix(8).description }
        let looks = shell.paneCards.map { ($0.tabID, $0.debugElsewhereLook) }.filter { $0.1 != "-" }
        return looks.isEmpty ? "-" : looks.map { "\(name($0.0)):\($0.1)" }.joined(separator: ",")
    }

    /// PageElsewhere (#1499): a window that holds the page but has switched away gives it back, so the blur goes.
    private func showsElsewhere(_ id: UUID) -> Bool {
        if isActiveWindow || browsers.runtime(for: id) != nil { return false }
        let windows = store.prefs.windows.map { w in
            PageElsewhere.Window(id: w.id,
                                 shows: store.visiblePaneTabIDs(in: store.focusedSpaceID(window: w.id), window: w.id).contains(id),
                                 holdsPage: app.mainWindows.contains { $0.windowID == w.id && $0.browsers.runtime(for: id) != nil })
        }
        return PageElsewhere.blurs(in: windowID, windows: windows, activeWindow: store.activeWindowID)
    }

    /// Runs on every page event (progress, title, favicon). An @Observable property notifies
    /// on every assignment, equal or not, and every sidebar row reads some of these, so each
    /// one is assigned only when it changed.
    func syncSidebarUI() {
        let loaded = Set(app.mainWindows.flatMap { $0.browsers.runtimes.keys })
        let awake = Set(app.mainWindows.flatMap { $0.browsers.runtimes.filter { !$0.value.discarded }.keys })
        let capturing = Set(app.mainWindows.flatMap { $0.browsers.runtimes.filter { $0.value.browser.isCapturingMedia }.keys })
        let audible = Set(app.mainWindows.flatMap { $0.browsers.runtimes.filter { $0.value.isAudible }.keys })
        let soundPlaying = Set(app.mainWindows.flatMap { $0.browsers.runtimes.filter { $0.value.soundPlaying }.keys })
        // Every window lists the same live pages: a page that sleeps, closes or loads here changes the rows of a closed
        // folder in the others too, which ⌘1…⌘9 and Next Tab already follow (store.hasPage, #1031), and a call or a sound
        // that starts or stops here changes the recording dot, the speaker and the notes on its row there. This window
        // first: in init it is not in app.mainWindows yet.
        for ui in [sidebarUI] + app.mainWindows.filter({ $0 !== self }).map(\.sidebarUI) {
            if loaded != ui.loadedTabIDs { ui.loadedTabIDs = loaded }
            if awake != ui.awakeTabIDs { ui.awakeTabIDs = awake }
            if capturing != ui.capturingTabIDs { ui.capturingTabIDs = capturing }
            if audible != ui.audibleTabIDs { ui.audibleTabIDs = audible }
            if soundPlaying != ui.soundPlayingTabIDs { ui.soundPlayingTabIDs = soundPlaying }
        }
        syncTabSharing()
        MCPServer.shared.syncWindowMarks(self)
        let b = browsers.visibleRuntime?.browser
        let canGoBack = canNavigateBack(browsers.visibleTabID, b)
        if sidebarUI.canGoBack != canGoBack { sidebarUI.canGoBack = canGoBack }
        if sidebarUI.canGoForward != (b?.canGoForward ?? false) { sidebarUI.canGoForward = b?.canGoForward ?? false }
        let loading = b?.showsPageLoading ?? false
        if sidebarUI.isLoading != loading { sidebarUI.isLoading = loading }
        syncLoadingBar()
        let themeColor = browsers.visibleRuntime?.themeColor ?? ""
        if sidebarUI.pageThemeColor != themeColor { sidebarUI.pageThemeColor = themeColor }
        // A colour read while the page is up (its load ended, a reload) reaches the sidebar too.
        if syncPageTint() { refreshSpaceAppearance(for: focusedSpace) }
        for (id, rt) in browsers.runtimes where sidebarUI.progress[id] != rt.progress { sidebarUI.progress[id] = rt.progress }
        // A closed page's progress goes with it.
        if sidebarUI.progress.count > browsers.runtimes.count {
            sidebarUI.progress = sidebarUI.progress.filter { browsers.runtimes[$0.key] != nil }
        }
        syncNavStates(browsers.visibleTabIDs)
    }

    /// The bar pulses its pill until a load has run LoadingIndicator.trackDelay, then widens into the sweeping track,
    /// whether or not the page answered, as Arc's does (#942). Each tab keeps its own clock, so the window shows a tab it
    /// comes to as far along as that tab's load; a check is due when the shown pill is to widen.
    func syncLoadingBar() {
        let now = app.composition.clock.now
        var next: [UUID: LoadingIndicator.Clock] = [:]
        var shown: LoadingIndicator.Clock.Update?
        for (id, rt) in browsers.runtimes {
            var c = loadingClocks[id] ?? LoadingIndicator.Clock()
            let u = c.update(isLoading: rt.browser.showsPageLoading, now: now)
            next[id] = c
            if id == browsers.visibleTabID { shown = u }
        }
        loadingClocks = next
        loadingBarCheck?.cancel()
        loadingBarCheck = nil
        if let due = shown?.recheck {
            loadingBarCheck = app.composition.clock.after(due) { [weak self] in self?.syncLoadingBar() }
        }
        shell.setLoading(shown?.phase ?? .hidden, tab: browsers.visibleTabID)
    }

    /// Each pane's toolbar state, for the panes whose page is live in this window.
    private func syncNavStates(_ ids: [UUID]) {
        var nav: [UUID: TabNavState] = [:]
        for id in ids {
            guard let rt = browsers.runtime(for: id) else { continue }
            nav[id] = TabNavState(canGoBack: canNavigateBack(id, rt.browser), canGoForward: rt.browser.canGoForward, isLoading: rt.browser.showsPageLoading,
                                  themeColor: rt.themeColor, protectedMedia: PageEngines.protectedMediaService(of: rt.browser),
                                  translation: rt.translation, blockedPopups: rt.blockedPopups.waiting.count,
                                  reader: rt.reader != nil ? .open : ReaderArticle.offersReader(score: rt.readerScore) ? .offered : .none)
        }
        if nav != sidebarUI.navStates { sidebarUI.navStates = nav }
        // The Safari engine notice follows the page in front: it leaves with its tab, and a first visit offers it.
        followEngineNotice()
        syncProtectedVideoPrompt()
    }
}
