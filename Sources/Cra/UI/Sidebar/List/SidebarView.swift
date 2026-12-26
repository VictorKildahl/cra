import AppKit

/// The sidebar header and dock controls share a 6 pt continuous hover corner.
private func roundSidebarButton(_ layer: CALayer?) {
    layer?.cornerRadius = 6
    layer?.cornerCurve = .continuous
}

/// The whole left column in AppKit, laid out like Arc: traffic lights + sidebar toggle with the
/// nav buttons at the right of the top row, the space pager (favorites, header, tab list), the
/// update banner and the dock. The Library takes the column over while it is open.
@MainActor
final class SidebarView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let favicons: FaviconCache
    private let tabs = FlippedView()
    private let topBar: SidebarTopBarView

    /// The URL field's sliders button (screen rect), nil while the toolbar has it.
    var siteControlsButtonFrameOnScreen: NSRect? { topBar.siteControlsButtonFrameOnScreen }
    /// The URL field Arc's address panel hangs from (#663).
    var addressFrameOnScreen: NSRect? { topBar.addressFrameOnScreen }
    /// The URL field's compass (SafariEngineNotice, screen rect), nil while the field or the compass isn't shown.
    var engineCompassFrameOnScreen: NSRect? { topBar.engineCompassFrameOnScreen }
    func lightEngineCompass(_ lit: Bool, landed: Bool) { topBar.lightEngineCompass(lit, landed: landed) }
    var debugEngineCompass: String? { topBar.debugEngineCompass }
    func debugPressEngineCompass() -> Bool { topBar.debugPressEngineCompass() }
    /// The URL field's "Translation Available" (screen rect), nil while it isn't shown (#310).
    var translateFrameOnScreen: NSRect? { topBar.translateFrameOnScreen }
    /// Where Arc's translate popover hangs from the sidebar (#942): under the whole URL field, its body
    /// as wide as the field (#942's screenshot: 236 pt from 1 pt in), not under the line.
    var translatePopoverAnchorOnScreen: NSRect? {
        guard topBar.translateFrameOnScreen != nil else { return nil }
        return TranslateURLLine.popoverHangsFromField ? topBar.urlFieldFrameOnScreen : topBar.translateFrameOnScreen
    }
    var urlFieldFrameOnScreen: NSRect? { topBar.urlFieldFrameOnScreen }
    /// The URL field's "Pop-ups Blocked" (#357), on the translate line's place.
    var blockedPopupsFrameOnScreen: NSRect? { topBar.translateFrameOnScreen }
    /// Scenario hook (#310): what the URL field's translate line says, nil while it isn't shown.
    var debugTranslateLine: String? { topBar.debugTranslateLine }
    var debugTranslateLayout: String? { topBar.debugTranslateLayout }
    func debugTranslateHover(_ on: Bool) -> Bool { topBar.debugTranslateHover(on) }
    /// Scenario hooks (#226): the URL field as if the pointer were over the header, and a press on
    /// one of its buttons. nil while the toolbar has the address.
    func debugURLFieldHover(_ on: Bool) -> [ToolbarComposition.Item]? { topBar.debugURLFieldHover(on) }
    /// Keeps the URL field's buttons out while a permission prompt hangs from its sliders (#943).
    func holdURLFieldAccessories(_ on: Bool) { topBar.accessoriesHeld = on }
    /// Keeps them out while the Site Control Center hangs from its sliders, as Arc does (#1769).
    func holdURLFieldAccessoriesForSiteControls(_ on: Bool) { topBar.accessoriesHeldBySiteControls = on }
    /// For scenarios: the header's ↻ glyph, "double-headed" for a site that refreshes ignoring the cache (#942).
    var debugReloadGlyph: String { topBar.debugReloadGlyph }
    /// Whether Developer Mode's ⌄ stands after ↻ (#942, #1544).
    var debugDevChevron: Bool { topBar.debugDevChevron }
    var debugDevHeader: String { topBar.debugDevHeader }
    /// For scenarios (#1733): the header's ↻ turns so far.
    var debugRefreshSpins: [String] { topBar.debugRefreshSpins }
    func debugTopBarCost(passes: Int) -> String { topBar.debugCost(passes: passes) }
    var debugReloadHeight: CGFloat { topBar.debugReloadHeight }
    func debugChevronMenuPoint(click: NSPoint?) -> NSPoint? { topBar.debugChevronMenuPoint(click: click) }
    var debugTopMenus: (bar: [String], field: [String]) { topBar.debugMenus }
    var debugMoreRows: [String] { topBar.debugMoreRows }
    /// Opens the narrow header's ••• as a click does; false when the header isn't narrow (no •••).
    func debugOpenMore() -> Bool { topBar.debugOpenMore() }
    /// Scenarios (#1938): whether the narrow header's ••• is open.
    var debugMoreShown: Bool { topBar.debugMoreShown }
    /// Scenarios (#1671): where the header's button for <key> (back, forward, reload, toggle…) is, a screen rect.
    func debugHeaderButtonFrameOnScreen(_ key: String) -> NSRect? { topBar.debugButtonFrameOnScreen(key) }

    /// Scenarios (cra://debug?buttonPress=, #1750): the button by name (a header key such as back, forward, reload or
    /// toggle; plus, library, or space for the dock's first Space), and its press readout "fill=<scale> nudge=<pt>".
    func debugPressTarget(_ name: String) -> (view: NSView, readout: () -> String)? {
        if let t = dock.debugPressTarget(name) { return t }
        return topBar.debugPressTarget(name)
    }

    // The pointer over any part of the sidebar brings the URL field's buttons out, as in Arc (#942).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self && t.userInfo?["sidebarHover"] != nil { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
                                       userInfo: ["sidebarHover": true]))
    }
    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea?.userInfo?["sidebarHover"] != nil { setPointerInSidebar(true) } else { super.mouseEntered(with: event) }
    }
    override func mouseExited(with event: NSEvent) {
        if event.trackingArea?.userInfo?["sidebarHover"] != nil { setPointerInSidebar(false) } else { super.mouseExited(with: event) }
    }
    /// The line above Today shows ↓ Clear on the same hover, in every list of this window but a Spaces card's (Arc).
    private func setPointerInSidebar(_ on: Bool) {
        pointerOver = on
        refreshHoverControls()
    }
    private var pointerOver = false
    /// The hover-only controls follow SidebarHover: the pointer over a docked sidebar, the whole time a floating one is
    /// out, which the pointer brought out from the window's edge (#1331).
    private func refreshHoverControls() {
        let shown = SidebarHover.controlsShown(pointerInSidebar: pointerOver, floating: floatingSidebarPanel != nil)
        topBar.sidebarHovered = shown
        ui.pointerInSidebar = shown
        SpaceListView.sidebarHoverChanged(for: ui)
    }
    // Into the floating panel or back into the window (⌘S, or the panel going in): no exit comes for the window the
    // sidebar left, so where the pointer is now decides, and a floating sidebar shows its controls at once (#1331).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePlayerVisibility()
        if let w = window {
            pointerOver = bounds.contains(convert(PointerHover.pointer(w), from: nil))
        } else {
            pointerOver = false
        }
        refreshHoverControls()
    }
    /// For scenarios: the pointer over the sidebar, away from the URL field (#942), or off it; nil leaves the pointer
    /// where it is (#1331). What the field shows then.
    func debugSidebarHover(_ on: Bool?) -> [ToolbarComposition.Item]? {
        if let on { setPointerInSidebar(on) }
        layoutSubtreeIfNeeded()
        return topBar.debugShownItems
    }
    func debugURLFieldPress(_ item: ToolbarComposition.Item) -> Bool { topBar.debugURLFieldPress(item) }
    func debugURLFieldClick() -> String { topBar.debugURLFieldClick() }
    var debugURLFieldState: String { topBar.debugURLFieldState }
    var debugURLFieldShows: String { topBar.debugURLFieldShows }
    var debugURLFieldLook: String { topBar.debugURLFieldLook }
    /// Scenarios (#1492): the URL field's slides since the last readout.
    func debugTakeURLFieldSlides() -> String { topBar.debugTakeURLFieldSlides() }
    func debugTakeURLFieldGlassFades() -> String { topBar.debugTakeURLFieldGlassFades() }
    /// Scenarios (#1748): the URL field's buttons as they come and go, after the header's update when `refresh` asks.
    func debugURLFieldReveal(refresh: Bool) -> String { topBar.debugURLFieldReveal(refresh: refresh) }
    /// Scenarios (#1489): the fade over a long address.
    var debugURLFieldFade: String { topBar.debugURLFieldFade }
    var debugURLFieldLock: String { topBar.debugURLFieldLock }
    var debugURLFieldSiteControls: String { topBar.debugURLFieldSiteControls }
    var debugURLFieldSiteControlsTip: String { topBar.debugURLFieldSiteControlsTip }
    /// The URL field edited in place puts the address back (#344).
    func endAddressEditing() { topBar.endAddressEditing() }
    /// The URL field is being edited in place (#344).
    var isEditingAddress: Bool { topBar.isEditingAddress }
    func debugURLFieldType(_ text: String, commit: Bool) -> Bool { topBar.debugURLFieldType(text, commit: commit) }
    /// Scenario hooks (#648): the header's address row, and a press on its ← → ↻.
    var debugAddressRow: String { topBar.debugAddressRow }
    func debugPressAddressRow(_ key: String) -> Bool { topBar.debugPressAddressRow(key) }
    private let pager: SpacePagerView
    func spaceViewAtPress(_ event: NSEvent) -> NSView? { pager.viewAtPress(event) }
    private let trayHost: DownloadsTrayView
    private let player: NowPlayingTrayView
    private let trayMask = CAGradientLayer()
    /// Whether the space pages' mask is still catching up with the column's size, which shows the next space's
    /// column past the column's edge (PagerMask, #679), for cra.log.
    var pagesMaskTrails: Bool { PagerMask.trails(trayMask) }
    private let bannerHost: UpdateBannerView
    /// The update banner's ✕ (cra://debug?updateNotice=hover|close, #2002).
    func debugUpdateBannerClose(press: Bool) -> String { bannerHost.debugClose(press: press) }
    var debugUpdateBannerMotion: String { bannerHost.debugMotion }
    private let dock: SpaceDockView
    /// Arc's "+" past the last space, over the column (NewSpaceSwipe).
    private let newSpacePlus = NewSpacePlusView()
    /// How far left of its page the shown space's column stands, for a scenario's reading.
    var debugSpaceColumnShift: CGFloat { pager.debugShift }
    var debugSpaceColumns: String { pager.debugColumnReadout }
    var debugNewSpacePlus: String { newSpacePlus.debugLine }
    func finishNewSpacePull() { newSpacePlus.finishForCreation() }
    private var libraryHost: LibraryView?
    /// Scenarios (#649): the Library's first download row hovered, its ••• and menu.
    var debugLibraryDownloadMore: String { libraryHost?.debugDownloadMore() ?? "no library" }
    /// cra://debug?libraryTipStays=<label>: see LibraryListView.debugTipStays.
    func debugLibraryTipStays(_ done: @escaping (String) -> Void) {
        guard let libraryHost else { return done("no library") }
        libraryHost.debugTipStays(done)
    }
    /// cra://debug?mediaFiles=, libraryCopy=, mediaPreview=: the open Library.
    var debugLibrary: LibraryView? { libraryHost }
    /// cra://debug?libraryRestore=<text>: see LibraryListView.debugRestore.
    func debugLibraryRestore(_ text: String) -> String { libraryHost?.debugRestore(text) ?? "no library" }
    /// cra://debug?libraryFilter=<chip>: see LibraryListView.debugFilterChip.
    func debugLibraryFilter(_ chip: String) -> String { libraryHost?.debugFilterChip(chip) ?? "no library" }
    /// cra://debug?libraryRail=<page>: see LibraryRailView.debug.
    func debugLibraryRail(page: LibraryPage, hover: Bool?, press: Bool?, done: @escaping (String) -> Void) {
        guard let libraryHost else { return done("no library") }
        libraryHost.debugRail(page: page, hover: hover, press: press, done: done)
    }
    /// The Library rail's back arrow (#726); false with no Library up.
    func debugLibraryBack() -> Bool {
        guard let libraryHost else { return false }
        libraryHost.debugBack()
        return true
    }
    /// The Library rail's gift button, pressed (see LibraryView.debugGift); nil with no Library up.
    func debugLibraryGift() -> String? { libraryHost?.debugGift() }
    /// Arc's Create a Space page, over the space's column while one is being made.
    private var creationHost: SpaceCreationView?
    var debugSpaceCreation: String { creationHost?.debugLine ?? "none" }
    var debugDockLine: String { dock.debugLine }
    func debugTypeSpaceName(_ text: String) { creationHost?.debugType(text) }
    func debugSpaceCreationTip(_ row: String) -> String { creationHost?.debugTip(row) ?? "none" }
    /// For scenarios (#822): the colours the dock's + menu opens with.
    func debugCreationMenuColors() -> String { dock.debugCreationMenuColors() }
    /// Scenarios (#1981): the + menu opened as a click on the + opens it, and whether it is open.
    func debugOpenCreationMenu() { dock.debugOpenCreationMenu() }
    var debugCreationMenuOpen: Bool { dock.debugCreationMenuOpen }
    var debugCreationMenuGeometry: String { dock.debugCreationMenuGeometry }
    /// The colours the header's ••• menu opens with (#822).
    func moreMenuColors() -> SidebarCreationMenuColors { topBar.moreMenuColors() }
    func closeSpaceCreationPopovers() { creationHost?.closeIconPicker() }
    func focusSpaceCreationName() { creationHost?.focusName() }
    /// The creation animation, then `done`; at once when the page isn't up.
    func playSpaceCreation(icon: SpaceIcon, done: @escaping () -> Void) {
        guard let host = creationHost else { return done() }
        host.playCreation(icon: icon) { [weak self, weak host] in
            // A cancelled animation must never commit a later draft.
            guard let self, let host, self.creationHost === host else { return }
            done()
            self.showCreation(false, created: true)
        }
    }
    /// The palette drawn now; the theme-shown scenario hook reads it (#155).
    private(set) var palette: SpacePalette
    private var lastSpaceID: UUID?

    var debugSharedFavoriteTint: String { pager.debugSharedFavoriteTint }

    func followSharedFavoriteTint(from: Space, to: Space, palette: SpacePalette, target: SpacePalette,
                                  progress: Double, settleVelocity: Double?) {
        pager.followSharedFavoriteTint(from: from, to: to, palette: palette, target: target,
                                        progress: progress, settleVelocity: settleVelocity)
    }
    private var shownTheme: SpaceTheme?
    /// The player's colour setting and the glass it was drawn for (Ideas #366), to recolour it on a change.
    private var shownPlayerLook: (tint: NowPlayingTint, glass: Bool, reduceTransparency: Bool, active: Bool)?
    private var shownLibrary: LibraryPage?

    init(store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        palette = ui.shownPalette(of: store.focusedSpace(window: ui.windowID))
        topBar = SidebarTopBarView(store: store, ui: ui, actions: actions)
        pager = SpacePagerView(store: store, ui: ui, actions: actions, favicons: favicons)
        trayHost = DownloadsTrayView(ui: ui)
        player = NowPlayingTrayView(store: store, ui: ui, favicons: favicons)
        dock = SpaceDockView(store: store, ui: ui, actions: actions)
        bannerHost = UpdateBannerView(sidebar: .init(store: store, ui: ui, favicons: favicons))
        super.init(frame: .zero)
        // The banner's card can follow this window's Space (the card for old tabs): the sidebar makes room as it changes.
        bannerHost.onChange = { [weak self] in self?.needsLayout = true }
        wantsLayer = true
        // Both views must participate in the Space layer's recession, instead of AppKit
        // flattening the header into the parent while transforming only the pager.
        tabs.wantsLayer = true
        topBar.wantsLayer = true
        pager.wantsLayer = true
        trayMask.startPoint = CGPoint(x: 0.5, y: 0)
        trayMask.endPoint = CGPoint(x: 0.5, y: 1)
        // The downloads list stands over the player and the banner, which it covers while open (#1747).
        for v in [topBar, pager, player, bannerHost, trayHost, dock, newSpacePlus] as [NSView] { tabs.addSubview(v) }
        addSubview(tabs)
        newSpacePlus.ink = SidebarColors(palette).textPrimary
        ui.observeNewSpacePull { [weak self] in
            guard let self else { return }
            // Arc's disc takes the app's appearance, not the space's (NewSpaceSwipe.look).
            self.newSpacePlus.isDark = SystemAppearance.shared.isDark
            let pull = self.ui.newSpacePull
            if pull == 0, !self.ui.spaceSwipeTracking {
                self.newSpacePlus.settle { [weak pager = self.pager] in pager?.newSpaceReleaseOffset ?? 0 }
            } else {
                self.newSpacePlus.show(overscroll: pull)
            }
        }
        // Hiding the docked sidebar slides it outside the window without hiding or resizing its tray.
        NotificationCenter.default.addObserver(player, selector: #selector(NowPlayingTrayView.visibilityChanged),
                                               name: NSView.frameDidChangeNotification, object: self)
        player.onCountChange = { [weak self] in self?.needsLayout = true }
        ui.observeLibraryReveal { [weak self] in self?.applyLibraryReveal() }
        observe()
        observeCreation()
        observeRenameCard()
    }

    // MARK: Tidy Downloads' card

    private var renameCard: DownloadRenameCard?

    /// The card for a download this window renamed: in over the bin, out after 8 s or a click.
    private func observeRenameCard() {
        let window = ui.windowID
        observeChanges(for: self, of: { _ in TidyDownloadsService.shared.card.flatMap { $0.window == window ? $0 : nil } }) { sidebar, card in
            sidebar.showRenameCard(card)
        }
    }

    private func showRenameCard(_ mine: TidyDownloadsService.Rename?) {
        guard mine?.id != renameCard?.rename.id else { return }
        if let old = renameCard {
            renameCard = nil
            old.disappear { old.removeFromSuperview() }
        }
        guard let r = mine else { return }
        let v = DownloadRenameCard(rename: r, colors: SidebarColors(palette))
        let service = TidyDownloadsService.shared
        let toast = actions.showToast
        let ui = self.ui
        v.onClose = { service.dismiss() }
        v.onHover = { service.hold($0) }
        v.onOpen = { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.newPath)]) }
        v.onRevert = {
            Task { @MainActor in
                let ok = await service.revert(r) { old, back in
                    if var recent = ui.recentDownload, recent.id == r.download, recent.path == old {
                        recent.path = back
                        ui.recentDownload = recent
                    }
                }
                if ok { toast(L10n.tr("Download name reverted!")) }
            }
        }
        tabs.addSubview(v)
        renameCard = v
        layoutRenameCard()
        v.appear()
    }

    private func layoutRenameCard() {
        guard let v = renameCard, let anchor = ui.libraryAnchor as? LibraryButtonView else { return }
        let bin = anchor.convert(anchor.binFrame, to: tabs)
        // Arc: the tail's tip ends 1 pt above the bin's 38 pt box, ~4 pt above its 32 pt thumbnail.
        let w = tabs.bounds.width - 16
        v.frame = NSRect(x: 8, y: bin.minY - 4 - DownloadRenameCard.height, width: w, height: DownloadRenameCard.height)
        v.tailX = bin.midX - 8
    }

    /// cra://debug's readout of the now-playing cards' fill (Ideas #366).
    var debugPlayerFill: String { player.debugFillHex }
    var debugPlayerLastHiddenFill: String { player.debugLastHiddenFill ?? "none" }
    /// cra://debug's readout of the player's cards, front first (Discussion #761).
    var debugPlayerCards: [String] { player.debugCards }
    var debugPlayerLayouts: Int { player.debugLayouts }
    var debugPlayerTitles: [String] { player.debugTitles }
    var debugPlayerTitleTexts: [(rect: CGRect, alpha: Double)] { player.debugTitleTexts }
    /// cra://debug?agentCards=<label>: the agent cards in the player's stack, front first (Discussion #1123).
    var debugAgentCards: [String] { player.debugAgentCards }
    func debugClickAgentCard() { player.debugClickAgentCard() }
    func debugTakeOverAgentCard() { player.debugTakeOverAgentCard() }
    var debugAgentCardHits: String { player.debugAgentCardHits }
    /// cra://debug?nowPlayingHits and nowPlayingClick: the front island's spots (#1657).
    var debugIslandHits: String { player.debugIslandHits }
    func debugIslandSpot(_ name: String) -> NSPoint? { player.debugIslandSpot(name) }
    func debugSetPlayerOpen(_ open: Bool) { player.debugSetOpen(open) }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // ⌘S slides the sidebar out of the window without hiding or resizing the player.
    override var frame: NSRect {
        didSet { updatePlayerVisibility() }
    }

    private func updatePlayerVisibility() {
        player.sidebarVisible = window != nil && superview?.bounds.intersects(frame) == true
    }

    private func observe() {
        let (space, library, trayOpen, recentCount, controlOpacity) = withObservationTracking {
            let space = store.focusedSpace(window: ui.windowID)
            // Settings ▸ Tabs ▸ Sidebar follows the page: the front page's colour (PageTint).
            _ = ui.pageTints
            _ = SystemAppearance.shared.isDark
            _ = store.settings.nowPlayingTint
            _ = store.settings.nowPlayingStyle
            _ = SidebarGlassSetting.shared.isOn
            _ = ReduceTransparency.shared.isOn
            _ = ui.windowActive
            return (space, ui.libraryPage, ui.downloadsListOpen, DownloadHistory.shared.recent(incognito: ui.isIncognito).count,
                    SidebarControlGlass.isClear(in: store.settings) ? CGFloat(ClearGlass.controlStrength)
                        : SidebarControlGlass.opacity(in: store.settings))
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        // Reduce transparency recolours the glass player at once, as it does the sidebar (Ady on Discord, 30 Nov 2026).
        // An inactive window's glass is flat, and the glass player with it (#2132).
        let playerLook = (tint: store.settings.nowPlayingTint, glass: SidebarGlassSetting.shared.isOn,
                          reduceTransparency: ReduceTransparency.shared.isOn,
                          active: !SidebarGlassSetting.shared.isOn || ui.windowActive)
        player.setStyle(store.settings.nowPlayingStyle)
        player.controlOpacity = controlOpacity
        let changingSpace = lastSpaceID != nil && space.id != lastSpaceID
        let theme = ui.shownTheme(of: space)
        let paletteChanged = lastSpaceID == nil || theme.shown != shownTheme || changingSpace
            || shownPlayerLook.map { $0 != playerLook } ?? true
        shownTheme = theme.shown
        shownPlayerLook = playerLook
        if space.id != lastSpaceID {
            // A drag that hovered another space's icon carries the picks there; its end clears them.
            if lastSpaceID != nil, ui.draggingID == nil { ui.clearPicks() }
            lastSpaceID = space.id
        }
        let shownPalette = ui.shownPalette(of: space)
        if paletteChanged || palette.isDark != shownPalette.isDark {
            palette = shownPalette
            let colors = SidebarColors(palette)
            trayHost.colors = colors
            bannerHost.colors = colors
            let shown = theme.shown
            bannerHost.themeColor = shown.accent ?? shown.colors.first
            // Under the translucent sidebar the player is glass too, whatever its tint: the sidebar's own layers at
            // its bottom over a capture of what is behind the window (NowPlayingTint.glassOverlay). In the auto-hiding
            // sidebar's panel, the panel's own layers over its material instead (#1114).
            let bottom = SpaceBackground.stops(palette).last.map(\.color)
            func glass(floatingLift: Double?) -> (r: Double, g: Double, b: Double, a: Double)? {
                bottom.flatMap { c in
                    NowPlayingTint.glassOverlay(sidebarGlass: palette.glass, active: floatingLift != nil || playerLook.active,
                                                colour: (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)),
                                                // A page's colour fading into the glass is the glass's at the bottom (PageTint).
                                                colourAlpha: palette.glassFade ?? Double(c.alphaComponent), dark: palette.isDark,
                                                reduceTransparency: playerLook.reduceTransparency, floatingLift: floatingLift)
                }
            }
            // The theme observer can run before BrowserManager shows the committed Space's panes.
            // A card for one of those panes is about to fade: don't repaint it in the new palette.
            let returningPanes = changingSpace && player.shownCount > 0
                ? Set(store.visiblePaneTabIDs(in: space.id, window: ui.windowID)) : []
            player.setTheme(shown.accent ?? shown.colors.first, dark: palette.isDark, tint: playerLook.tint,
                            ground: NSColor(palette.playerGround), glass: glass(floatingLift: nil),
                            floatingGlass: glass(floatingLift: FloatingSidebarController.glassLift(dark: palette.isDark)),
                            glassActive: playerLook.active, retainingColorsFor: returningPanes)
            libraryHost?.palette = palette
            creationHost?.palette = palette
            newSpacePlus.ink = colors.textPrimary
        }
        updateTrayMask(open: trayOpen, rows: recentCount)
        showLibrary(library)
        needsLayout = true
    }

    // MARK: Create a Space

    private func observeCreation() {
        observeChanges(for: self, of: { $0.ui.spaceCreation != nil }) { sidebar, on in sidebar.showCreation(on) }
    }

    /// Where the page goes: the room between the top row and the dock (Arc's ends 50 pt above the
    /// sidebar's bottom).
    private var creationFrame: NSRect {
        let b = tabs.bounds, top = CraMetrics.titleAreaHeight
        return NSRect(x: 0, y: top, width: b.width, height: max(0, b.height - 50 - top))
    }

    /// How far a swipe back has the page out, 0 to 1 (SpaceCreationSwipe): the page goes out to the
    /// right under the fingers and the space's column comes back in beside it.
    private(set) var creationPull: CGFloat = 0
    /// The page moves inside this: on its way in and out it stays in the sidebar, never over the page.
    private var creationClip: NSView?
    private static let creationEntrance = "creationEntrance"

    /// The fingers moved, or lifted without leaving (`animated`: the page goes back in).
    func setCreationPull(_ pull: CGFloat, animated: Bool = false) {
        guard let v = creationHost, pull != creationPull else { return }
        v.layer?.removeAnimation(forKey: Self.creationEntrance)
        pager.layer?.removeAnimation(forKey: Self.creationEntrance)
        creationPull = pull
        let f = NSRect(origin: .zero, size: creationFrame.size).offsetBy(dx: pull * tabs.bounds.width, dy: 0)
        var column = pager.frame
        column.origin.x = -tabs.bounds.width * (1 - pull)
        guard animated else {
            v.frame = f
            pager.frame = column
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            v.animator().frame = f
            pager.animator().frame = column
        }
    }

    /// Arc pushes the page in from the right as the space's column leaves to the left (about 0.2 s),
    /// and the column back in from the left on the way out (about 0.1 s).
    private func showCreation(_ on: Bool, created: Bool = false) {
        if on, creationHost == nil {
            let v = SpaceCreationView(store: store, ui: ui, actions: actions, palette: palette)
            let clip = FlippedView(frame: creationFrame)
            clip.clipsToBounds = true
            tabs.addSubview(clip)
            clip.addSubview(v)
            creationClip = clip
            creationHost = v
            let f = clip.bounds, was = pager.frame
            v.frame = f
            v.layoutSubtreeIfNeeded()
            // Both pages share the sidebar's settle spring. Their frames are already at rest,
            // so layout can update the draft without interrupting the horizontal motion.
            pager.frame = was.offsetBy(dx: -was.width, dy: 0)
            let entrance = SpacePagerView.settleSpring(from: f.width, velocity: 0)
            for view in [v, pager] as [NSView] { view.layer?.add(entrance, forKey: Self.creationEntrance) }
            for other in [player, trayHost, bannerHost] as [NSView] { other.alphaValue = 0 }
            v.focusName()
        } else if !on, let v = creationHost {
            for view in [v, pager] as [NSView] {
                guard let layer = view.layer, layer.animation(forKey: Self.creationEntrance) != nil else { continue }
                if let shown = layer.presentation() {
                    view.frame.origin.x += shown.position.x - layer.position.x
                }
                layer.removeAnimation(forKey: Self.creationEntrance)
            }
            creationHost = nil
            let clip = creationClip
            creationClip = nil
            creationPull = 0
            if created {
                // The form already faded away. Reveal the new column without replaying Cancel.
                clip?.removeFromSuperview()
                pager.revealCreatedSpace()
                for other in [player, trayHost, bannerHost] as [NSView] { other.alphaValue = 1 }
                needsLayout = true
                return
            }
            // Cancel from wherever a swipe left it.
            let f = NSRect(origin: .zero, size: creationFrame.size), home = NSRect(x: 0, y: pager.frame.minY, width: pager.frame.width, height: pager.frame.height)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                v.animator().frame = f.offsetBy(dx: f.width, dy: 0)
                v.animator().alphaValue = 0
                pager.animator().frame = home
                for other in [player, trayHost, bannerHost] as [NSView] { other.animator().alphaValue = 1 }
            } completionHandler: {
                clip?.removeFromSuperview()
            }
            needsLayout = true
        }
    }

    /// The banner's room, as the last layout measured it for the column's width.
    private var bannerHeight: CGFloat = 0

    /// DownloadsTrayMask: the tab list is hidden from 3 pt above the downloads list's first row
    /// and fades back in over the 170 pt above that. This mask also clips the pager, leaving
    /// `MusicNotes.overhang` above the top favorites for notes to rise under the URL field.
    private func updateTrayMask(open: Bool, rows: Int) {
        let h = max(pager.bounds.height, 1)
        // The list ends below the pager by the player's and the banner's room, which it covers (#1747): the
        // mask reaches down as far, so the fade stays measured from the list's first row.
        let below = max(0, CGFloat(DownloadsTrayPlacement.listBottom(dockTop: Double(dock.frame.minY), playerHeight: Double(player.restHeight),
                                                                     bannerHeight: Double(bannerHeight))) - pager.frame.maxY)
        let clearTop = max(0, h + below - DownloadsTrayMetrics.listHeight(rows: rows) - 1)
        let fadeTop = max(0, clearTop - DownloadsTrayMetrics.fade)
        let over = MusicNotes.overhang
        let total = h + below + over
        let opaque = NSColor.black.cgColor, clear = NSColor.clear.cgColor
        // Its size follows the column at once; only the fade eases (PagerMask, #679).
        PagerMask.place(trayMask, frame: NSRect(x: 0, y: -over, width: pager.bounds.width, height: total),
                        locations: [0, NSNumber(value: Double((fadeTop + over) / total)), NSNumber(value: Double((clearTop + over) / total)), 1],
                        colors: open ? [opaque, opaque, clear, clear] : [opaque, opaque, opaque, opaque], opening: open)
        if pager.layer?.mask !== trayMask { pager.layer?.mask = trayMask }
        trayHost.isHidden = rows == 0
        coverBelowList(open && rows > 0)
    }

    /// Whether the open downloads list covers the player and the banner.
    private var listCovers = false

    /// Arc's list shade covers everything above the Library button (#1747): the player and the banner
    /// fade out with the tab list as it opens, then hide so they take no clicks, and come back as it closes.
    private func coverBelowList(_ covers: Bool) {
        guard covers != listCovers else { return }
        listCovers = covers
        let below = [player, bannerHost] as [NSView]
        if !covers { for v in below { v.isHidden = false } }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.listCovers else { return }
                for v in below { v.isHidden = true }
            }
        }
        for v in below {
            let from = v.layer?.presentation()?.opacity ?? v.layer?.opacity
            v.alphaValue = DownloadsTrayPlacement.showsBelowList(listOpen: covers) ? 1 : 0
            guard let layer = v.layer else { continue }
            layer.add(PagerMask.fade("opacity", from: from, to: Float(v.alphaValue), on: layer, opening: covers), forKey: "listCover")
        }
        CATransaction.commit()
    }

    /// For `cra://debug?oldTabsCard`: the card for old tabs this sidebar shows (UpdateBannerView.debugOldTabsCard).
    var debugOldTabsCard: String { bannerHost.debugOldTabsCard }

    /// For `cra://debug?oldTabsCardIcons`: that card's icons against what the tab rows draw (UpdateBannerView).
    var debugOldTabsCardIcons: String { bannerHost.debugOldTabsCardIcons }

    /// For `cra://debug?oldTabsCardPress`: a button of that card, pressed as a click does.
    func debugPressOldTabsCard(_ button: String) -> Bool { bannerHost.debugPressOldTabsCard(button) }

    /// For `cra://debug?downloadsTray` (#1747): where the list ends against the dock, and whether the
    /// player and the banner show.
    var debugTrayCover: String {
        let rowsBottom = trayHost.frame.maxY - trayHost.reach
        let shows: (NSView) -> String = { $0.isHidden || $0.alphaValue < 0.01 ? "hidden" : String(format: "%.2f", Double($0.alphaValue)) }
        return String(format: "list ends %.0f above the dock; player %@ banner %@ (banner %.0f pt)", Double(dock.frame.minY - rowsBottom),
                      shows(player), shows(bannerHost), Double(bannerHeight))
    }

    /// The Library takes over the column: in from a little to the left, out to the left past its
    /// rail while the tab list fades back in.
    private func showLibrary(_ page: LibraryPage?) {
        guard page != shownLibrary, ui.libraryReveal == nil else { return }
        let opening = shownLibrary == nil && page != nil
        shownLibrary = page
        if opening {
            ScreenshotWatcher.shared.libraryOpened()
            DownloadsFolderWatcher.shared.wanted()
        }
        if let page {
            let host = libraryHost ?? makeLibraryHost(page)
            host.page = page
            host.frame = bounds
            if opening {
                host.alphaValue = 0
                host.frame = bounds.offsetBy(dx: -24, dy: 0)
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.05
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                host.animator().alphaValue = 1
                host.animator().frame = bounds
                tabs.animator().alphaValue = 0
            }
            // Faded out isn't gone: the favorites' tracking areas would still show their tooltips and
            // preview cards through the Library. Hidden once the 0.05 s fade is over (a timer, as an
            // animation's completion can wait while the window is off screen).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self, self.shownLibrary != nil, self.ui.libraryReveal == nil else { return }
                self.tabs.isHidden = true
                CraLog.note("library covers the tab list")
            }
        } else if let host = libraryHost {
            libraryHost = nil
            tabs.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                host.animator().alphaValue = 0
                host.animator().frame = bounds.offsetBy(dx: -LibraryMetrics.rail, dy: 0)
                tabs.animator().alphaValue = 1
            } completionHandler: {
                host.removeFromSuperview()
            }
        }
    }

    /// The Library for a swipe that brings it in from a hidden sidebar: the window shows it under
    /// the floating sidebar until it lands, then `adoptLibrary` takes it in here.
    func makeDetachedLibrary(_ page: LibraryPage) -> LibraryView {
        LibraryView(page: page, palette: palette, store: store, ui: ui, actions: actions, favicons: favicons)
    }

    /// The Library that came in from a hidden sidebar is this column's now, shown as it landed.
    func adoptLibrary(_ host: LibraryView, page: LibraryPage) {
        libraryHost?.removeFromSuperview()
        host.removeFromSuperview()
        host.page = page
        host.alphaValue = 1
        host.frame = bounds
        addSubview(host)
        libraryHost = host
        shownLibrary = page
        tabs.alphaValue = 0
        tabs.isHidden = true
        host.focusSearch()
    }

    private func makeLibraryHost(_ page: LibraryPage) -> LibraryView {
        let h = LibraryView(page: page, palette: palette, store: store, ui: ui, actions: actions, favicons: favicons)
        addSubview(h)
        libraryHost = h
        return h
    }

    /// A swipe's reveal `r` (SidebarUIState.libraryReveal): the Library is the page before the
    /// first space and slides in over the space's content while the sidebar widens under them
    /// (LibrarySwipe). The content stays where it is and recedes, shrinking toward the Library's
    /// width and fading underneath the Library, as Arc's does (#942). Each keeps
    /// its own width, so neither lays out again as it moves. Once the swipe has landed the window
    /// controller has set the page, and the column takes that state.
    private func applyLibraryReveal() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let r = ui.libraryReveal else {
            layer?.masksToBounds = false
            tabs.setFrameOrigin(.zero)
            recede(reveal: nil)
            libraryHost?.railStretch = 0
            if let page = ui.libraryPage {
                let host = libraryHost ?? makeLibraryHost(page)
                host.page = page
                host.alphaValue = 1
                host.frame = bounds
                tabs.alphaValue = 0
                tabs.isHidden = true
                if shownLibrary != page { host.focusSearch() }
                shownLibrary = page
            } else {
                libraryHost?.removeFromSuperview()
                libraryHost = nil
                tabs.alphaValue = 1
                tabs.isHidden = false
                shownLibrary = nil
            }
            return
        }
        let page = ui.libraryPage ?? ui.libraryRevealPage
        let host = libraryHost ?? makeLibraryHost(page)
        host.page = page
        host.alphaValue = 1
        // Neither page shows outside the column, under the card's inset.
        layer?.masksToBounds = true
        let base = ui.libraryRevealBase, library = ui.libraryRevealWidth
        let x = LibrarySwipe.libraryX(reveal: r, base: base, library: library)
        host.frame = NSRect(x: x, y: 0, width: library, height: bounds.height)
        host.railStretch = LibrarySwipe.railStretch(reveal: r, base: base, library: library)
        // Out to a hidden sidebar (base 0) there is no tab list under the Library.
        if base > 0 {
            tabs.frame = NSRect(x: 0, y: 0, width: base, height: bounds.height)
            recede(reveal: r, library: library)
        } else {
            tabs.isHidden = true
        }
    }

    private var spaceTitleDots: [NSImageView] = []
    var hasSpaceTitlePreview: Bool { spaceTitleDots.count == 3 }

    /// The lights, Sidebar toggle, favorites and tabs live under the same Space
    /// layer during this gesture. The Library draws above them, not through a hard cut.
    func showSpaceTitlePreview(_ lights: [NSImage]?) {
        guard let lights else {
            for dot in spaceTitleDots { dot.removeFromSuperview() }
            spaceTitleDots.removeAll()
            return
        }
        guard spaceTitleDots.isEmpty else { return }
        let pitch = CGFloat(TrafficLightLayout.systemPitch(
            macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion))
        for (i, image) in lights.enumerated() {
            let frame = NSRect(x: CGFloat(TrafficLightLayout.leading) + CGFloat(i) * pitch,
                               y: CraMetrics.titleRowCenter - image.size.height / 2,
                               width: image.size.width, height: image.size.height)
            let dot = NSImageView(frame: frame)
            dot.image = image
            dot.imageScaling = .scaleNone
            dot.setAccessibilityElement(false)
            topBar.addSubview(dot)
            spaceTitleDots.append(dot)
        }
    }

    var debugSpaceTitlePreview: String {
        guard !spaceTitleDots.isEmpty, spaceTitleDots.allSatisfy({ $0.superview === topBar }),
              topBar.superview === tabs else { return "none" }
        return "shared/" + String(format: "%.2f", tabs.alphaValue)
    }

    var debugLibraryToggle: String {
        guard let toggle = topBar.sidebarToggleButton else { return "none" }
        if toggle.isHiddenOrHasHiddenAncestor || tabs.alphaValue == 0 { return "hidden" }
        return String(format: "%.1f", tabs.alphaValue * toggle.alphaValue)
    }

    /// The shrink the space's content shows under a Library swipe (recede), identity at rest.
    private var recedeTransform = CATransform3DIdentity
    private static let recedeKey = "libraryRecede"

    /// The Library slides over one fading, receding Space layer, like the recording
    /// of Arc: even the part behind the Library's translucent UI is still fading.
    /// The shrink is held by an animation, never set as the layer's own sublayerTransform: AppKit re-renders every
    /// view under a backing layer whose scale changes (its suggested contents scale), so each step of a swipe redrew
    /// every row's title and favicon, ~6 ms of a frame with a few dozen tabs. Core Animation scales what is drawn.
    private func recede(reveal r: CGFloat?, library: CGFloat = 0) {
        guard let layer = tabs.layer else { return }
        guard let r else {
            recedeTransform = CATransform3DIdentity
            layer.removeAnimation(forKey: Self.recedeKey)
            return
        }
        let s = LibrarySwipe.contentScale(reveal: r)
        let anchor = LibrarySwipe.contentAnchor(library: library, height: tabs.bounds.height)
        let origin = sublayerTransformOrigin(of: layer)
        let shift = CGPoint(x: (1 - s) * (anchor.x - origin.x), y: (1 - s) * (anchor.y - origin.y))
        let t = CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(shift.x, shift.y, 0))
        if !CATransform3DEqualToTransform(t, recedeTransform) || layer.animation(forKey: Self.recedeKey) == nil {
            recedeTransform = t
            let hold = CABasicAnimation(keyPath: "sublayerTransform")
            hold.fromValue = NSValue(caTransform3D: t)
            hold.toValue = hold.fromValue
            hold.duration = 86_400
            hold.isRemovedOnCompletion = false
            hold.fillMode = .both
            layer.add(hold, forKey: Self.recedeKey)
        }
        let opacity = LibrarySwipe.contentAlpha(reveal: r, fade: ui.libraryContentFade)
        tabs.alphaValue = opacity
        tabs.isHidden = opacity == 0
    }

    /// AppKit's backing layer can anchor its sublayers at a corner rather than the centre.
    private func sublayerTransformOrigin(of layer: CALayer) -> CGPoint {
        CGPoint(x: layer.bounds.minX + layer.anchorPoint.x * layer.bounds.width,
                y: layer.bounds.minY + layer.anchorPoint.y * layer.bounds.height)
    }

    /// Scenarios: the shrink the space's content shows on screen under a Library swipe, and how many of its drawn
    /// layers AppKit has moved off the window's contents scale. A shrink set as the layer's own sublayerTransform
    /// gave every row's title and icon a smaller one (2 × 0.97, …), and redrew them all, at every step of the swipe.
    func debugRecedePixels() -> String {
        guard let layer = tabs.layer else { return "no tab list" }
        let shown = layer.presentation()?.sublayerTransform.m11 ?? layer.sublayerTransform.m11
        let scale = window?.backingScaleFactor ?? 2
        var drawn = 0, off = 0
        func walk(_ v: NSView) {
            if let l = v.layer, l.contents != nil {
                drawn += 1
                if abs(l.contentsScale - scale) > 0.001 { off += 1 }
            }
            v.subviews.forEach(walk)
        }
        walk(tabs)
        return String(format: "shown=%.3f drawn=%d off-scale=%d", Double(shown), drawn, off)
    }

    /// Scenarios (#942): where a swipe has the Library and the space's content, as a debug hook holds it.
    func debugLibraryReveal() -> String {
        guard let r = ui.libraryReveal else { return "none" }
        let t = CATransform3DGetAffineTransform(recedeTransform)
        let origin = tabs.layer.map(sublayerTransformOrigin(of:)) ?? .zero
        let host = libraryHost
        // Where the content shows its point (26, 100), a row's corner: through the layer's own transform.
        let p = CGPoint(x: 26 - origin.x, y: 100 - origin.y).applying(t)
        return String(format: "reveal %.2f: library x=%d tabs x=%d scale=%.3f alpha=%.2f row=(%.1f,%.1f) %@",
                      Double(r), Int((host?.frame.minX ?? 0).rounded()), Int(tabs.frame.minX.rounded()), Double(t.a),
                      Double(tabs.alphaValue),
                      Double(p.x + origin.x), Double(p.y + origin.y), host?.railReadout ?? "no library")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let host = libraryHost {
            // `point` is in the superview's space; the host sits in this (flipped) view's.
            let p = convert(point, from: superview)
            return host.hitTest(p) ?? (bounds.contains(p) ? self : nil)
        }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        if ui.libraryReveal == nil {
            tabs.frame = bounds
            libraryHost?.frame = bounds
        } else {
            applyLibraryReveal()
        }
        // The column's own size: during a Library swipe it keeps the sidebar's width as that widens.
        let b = tabs.bounds
        let th = topBar.preferredHeight
        topBar.frame = NSRect(x: 0, y: 0, width: b.width, height: th)
        // Arc's list viewport ends 50 pt above the window bottom; the dock sits centred in that band.
        let dockH: CGFloat = 36
        dock.frame = NSRect(x: 8, y: b.height - 6 - dockH, width: b.width - 16, height: dockH)
        bannerHeight = bannerHost.preferredHeight(width: b.width)
        let bannerTop = b.height - 6 - dockH - 8 - bannerHeight
        bannerHost.frame = NSRect(x: 0, y: bannerTop, width: b.width, height: bannerHeight)
        // The player rests where the list ends and takes that room from it; opened, it grows over the list.
        player.frame = NSRect(x: 0, y: th, width: b.width, height: max(0, bannerTop - th))
        let listBottom = bannerTop - player.restHeight
        // While a space is being made its page stands where the column was, and the column is off to the left.
        pager.frame = NSRect(x: creationHost != nil ? -b.width * (1 - creationPull) : 0, y: th, width: b.width, height: max(0, listBottom - th))
        creationClip?.frame = creationFrame
        creationHost?.frame = NSRect(origin: .zero, size: creationFrame.size).offsetBy(dx: creationPull * b.width, dy: 0)
        let rows = DownloadHistory.shared.recent(incognito: ui.isIncognito).count
        let trayH = DownloadsTrayMetrics.listHeight(rows: rows) + 4
        // Where the list area ends with no player and no banner: the list covers them (#1747).
        let trayBottom = CGFloat(DownloadsTrayPlacement.listBottom(dockTop: Double(dock.frame.minY), playerHeight: Double(player.restHeight),
                                                                   bannerHeight: Double(bannerHeight)))
        // Down to the Library button: the way up to the list from there keeps it open (#575).
        let libraryTop = dock.frame.minY + (dockH - SpaceDockView.librarySide) / 2
        trayHost.reach = max(0, libraryTop - trayBottom)
        trayHost.frame = NSRect(x: 0, y: trayBottom - trayH, width: b.width, height: trayH + trayHost.reach)
        // A strip at the column's right edge, as tall as the column.
        newSpacePlus.frame = NSRect(x: b.width - NewSpaceSwipe.stripWidth, y: 0, width: NewSpaceSwipe.stripWidth, height: b.height)
        updateTrayMask(open: ui.downloadsListOpen, rows: rows)
        if renameCard?.layer?.animationKeys()?.isEmpty ?? true { layoutRenameCard() }
    }
}

/// A container that lays its subviews out from the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Top bar

/// Row 1: traffic lights, the sidebar toggle right after them, nav buttons right-aligned. When
/// the toolbar is hidden the URL pill moves into the sidebar on a second row.
///
/// Toolbar hidden, measured on Arc 1.170 (window capture and AX tree, 26 Oct): toggle and
/// ← → ↻ are 32 pt buttons centred 1 pt above the traffic lights, the nav buttons 2 pt apart
/// and 6 pt from the sidebar edge, no ⌄ menu. The URL pill spans the sidebar 8 pt in from each
/// side, 36 pt tall, 2 pt under the title area, radius 10, the bare host in 13 pt at 12 pt in.
/// Its accessories (pinned extensions, copy link, site controls) show while the header is hovered.
/// Pins that would crowd the address out move to a grid over the favorites instead, as in Arc
/// 1.171 (PinnedExtensionGrid.fitsInURLField, FavoritesGridView; 4 Nov).
final class SidebarTopBarView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private var colors = SidebarColors()
    private var compact = false
    /// ← → ↻ in the title row: the toolbar hidden and no split, whose panes have them in their bars (#1796).
    private var navRow = false
    /// Toolbar hidden and the sidebar under 214 pt: ← → ••• with no toggle (#287).
    private var narrow = false
    /// The sidebar is under 212 pt, whatever the header carries.
    private var narrowWidth = false
    private var toggleShown = true
    private var morePanel: SidebarMorePanel?
    private var devNav = false
    private var fullscreen = false
    private var buttons: [String: SidebarGlyphButton] = [:]
    private var rowButtons: [SidebarGlyphButton] = []
    private var chevron: NSView?
    private let pill = SidebarURLPill()

    /// The URL field (screen rect), which Arc's address panel hangs from (#663); nil while it isn't shown.
    var addressFrameOnScreen: NSRect? {
        guard !pill.isHiddenOrHasHiddenAncestor, let window else { return nil }
        return window.convertToScreen(pill.convert(pill.bounds, to: nil))
    }

    var engineCompassFrameOnScreen: NSRect? { pill.isHiddenOrHasHiddenAncestor ? nil : pill.compassFrameOnScreen }
    func lightEngineCompass(_ lit: Bool, landed: Bool) { pill.lightCompass(lit, landed: landed) }
    var debugEngineCompass: String? { engineCompassFrameOnScreen == nil ? nil : pill.debugCompass }
    func debugPressEngineCompass() -> Bool {
        guard engineCompassFrameOnScreen != nil else { return false }
        pill.pressCompass()
        return true
    }

    /// Where the URL field's sliders button is or appears on hover (screen rect): its last
    /// accessory, 28 pt ending 5 pt in. nil while the field isn't shown (the toolbar has it).
    var siteControlsButtonFrameOnScreen: NSRect? {
        guard !pill.isHiddenOrHasHiddenAncestor, let window else { return nil }
        let f = window.convertToScreen(pill.convert(pill.bounds, to: nil))
        return NSRect(x: f.maxX - 5 - 28, y: f.minY + (f.height - 28) / 2, width: 28, height: 28)
    }
    private var hoverHeader = false { didSet { if hoverHeader != oldValue { refreshAccessoriesShown() } } }
    /// The field's buttons stay out while a permission prompt hangs from its sliders (#943), as Arc's do.
    var accessoriesHeld = false { didSet { if accessoriesHeld != oldValue { refreshAccessoriesShown() } } }
    var accessoriesHeldBySiteControls = false { didSet { if accessoriesHeldBySiteControls != oldValue { refreshAccessoriesShown() } } }
    /// The pointer anywhere over the sidebar: Arc shows the field's buttons then, not only over the field (#942).
    var sidebarHovered = false { didSet { if sidebarHovered != oldValue { refreshAccessoriesShown() } } }
    private func refreshAccessoriesShown() { pill.showAccessories = hoverHeader || accessoriesHeld || accessoriesHeldBySiteControls || sidebarHovered }

    var debugShownItems: [ToolbarComposition.Item]? { pill.isHidden ? nil : pill.shownItems }
    var debugReloadGlyph: String { lastReloadSymbol == SidebarSymbols.ignoreCacheReload ? "double-headed" : lastReloadSymbol }
    var debugDevChevron: Bool { chevron != nil }
    /// cra://debug?devHeader: ← → ↻ ⌄ as "x,width,height" (x from the bar's left edge), and the ⌄'s hover (#1730).
    var debugDevHeader: String {
        guard devNav, !narrow else { return "not a developer row" }
        let views: [NSView?] = [buttons["dback"], buttons["dforward"], buttons["dreload"], chevron]
        let boxes = views.map { v in v.map { "\(Int($0.frame.minX)),\(Int($0.frame.width)),\(Int($0.frame.height))" } ?? "-" }
        let hover = (chevron as? DevMenuChevron)?.debugFilled == true ? 1 : 0
        return "width=\(Int(bounds.width)) boxes=\(boxes.joined(separator: " ")) chevronHover=\(hover)"
    }
    private(set) var debugRefreshSpins: [String] = []
    /// cra://debug?topBarCost= (#2260): what `passes` more passes over the bar cost with nothing changed, in symbol
    /// images and badge fonts built, and the extensions pinned in its address field.
    func debugCost(passes: Int) -> String {
        let symbols = SidebarGlyphButton.debugSymbolBuilds, fonts = ExtensionStore.debugBadgeFontBuilds
        for _ in 0..<passes { apply() }
        return "pins=\(pill.debugPinnedCount) symbols=\(SidebarGlyphButton.debugSymbolBuilds - symbols) "
            + "fonts=\(ExtensionStore.debugBadgeFontBuilds - fonts)"
    }
    /// The header's ↻ glyph height in points, 0 without one (#1733).
    var debugReloadHeight: CGFloat { (buttons["dreload"] ?? buttons["reload"]).map { $0.isHidden ? 0 : $0.debugGlyphHeight } ?? 0 }
    /// Where the ⌄'s menu opens for a press at `click` (in the ⌄'s coordinates), nil without a ⌄ (#1733).
    func debugChevronMenuPoint(click: NSPoint?) -> NSPoint? { (chevron as? DevMenuChevron)?.menuPoint(click: click) }
    private var lastReloadSymbol = ""
    private var reloadTracker = RefreshButton.Tracker()
    private var reloadRecheck: DispatchWorkItem?

    /// Updates the header again when ↻ is due to turn into ✕ (RefreshButton.stopDelay).
    private func recheckReload(after delay: TimeInterval?) {
        reloadRecheck?.cancel()
        reloadRecheck = nil
        guard let delay else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.reloadRecheck = nil
            self.sync()
        }
        reloadRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func debugURLFieldHover(_ on: Bool) -> [ToolbarComposition.Item]? {
        hoverHeader = on
        layoutSubtreeIfNeeded()
        return pill.isHidden ? nil : pill.shownItems
    }

    /// A press on one of the field's buttons, as a click: the pointer is on the field then, so its buttons are out. Since
    /// the shade follows where the real pointer rests (#1546), a hover set earlier may have gone by now.
    func debugURLFieldPress(_ item: ToolbarComposition.Item) -> Bool {
        guard !pill.isHidden else { return false }
        if !hoverHeader { hoverHeader = true; layoutSubtreeIfNeeded() }
        return pill.debugPress(item)
    }

    /// Scenario hooks (#344): a click on the URL field, then what it shows ("editing <text>" or
    /// "not editing"); typing into the field being edited, then Return or Escape.
    func debugURLFieldClick() -> String {
        guard !pill.isHidden else { return "hidden" }
        pill.click()
        return pill.editingText.map { "editing \($0)" } ?? "not editing"
    }
    func debugURLFieldType(_ text: String, commit: Bool) -> Bool { !pill.isHidden && pill.debugType(text, commit: commit) }
    func endAddressEditing() { pill.endEditing(commit: false) }
    var isEditingAddress: Bool { !pill.isHidden && pill.isEditing }
    var debugURLFieldState: String { pill.isHidden ? "hidden" : pill.editingText.map { "editing \($0)" } ?? "not editing" }
    /// Scenarios (#1148): what the field reads.
    var debugURLFieldShows: String { pill.isHidden ? "hidden" : pill.shownText }

    func debugTakeURLFieldSlides() -> String { pill.isHidden ? "hidden" : pill.debugTakeSlides() }
    func debugTakeURLFieldGlassFades() -> String { pill.isHidden ? "hidden" : pill.debugTakeGlassFades() }
    /// The field's buttons as they come and go (#1748); `refresh` runs the header's update first, as any change it watches
    /// does: one while the buttons faded out cut them and the address's mask away at once.
    func debugURLFieldReveal(refresh: Bool) -> String {
        if refresh { apply() }
        return pill.isHidden ? "hidden" : pill.debugReveal
    }
    var debugURLFieldFade: String { pill.isHidden ? "hidden" : pill.debugFade }
    /// Scenarios (#1737): the red lock before an http address off this Mac.
    var debugURLFieldLock: String { pill.isHidden ? "hidden" : pill.debugLock() }
    var debugURLFieldSiteControls: String { pill.isHidden ? "hidden" : pill.debugSiteControlsGlyph }
    /// Scenarios (#1769): the site controls button's tooltip.
    var debugURLFieldSiteControlsTip: String { pill.isHidden ? "hidden" : pill.debugSiteControlsTip }

    /// Scenarios (#1400): the field as drawn, "text=Search... glass=17.5 textX=34 fits=1 weight=medium ink=white 0.30".
    var debugURLFieldLook: String {
        layoutSubtreeIfNeeded()
        return pill.isHidden ? "hidden" : pill.debugLook
    }

    /// Scenarios (#648): the address row as it stands, "url=<the field's address> back=1 forward=0".
    var debugAddressRow: String {
        let back = buttons["back"] ?? buttons["nback"], forward = buttons["forward"] ?? buttons["nforward"]
        return "url=\(pill.isHidden ? "hidden" : pill.shownURL) back=\(back?.enabled == true ? 1 : 0) forward=\(forward?.enabled == true ? 1 : 0)"
    }

    /// Scenarios (#648): a press on the row's "back", "forward" or "reload", as a click on it does.
    func debugPressAddressRow(_ key: String) -> Bool {
        guard let b = buttons[key] ?? buttons["n" + key], b.enabled else { return false }
        b.action()
        return true
    }
    private let observation = ObservationGate()

    var preferredHeight: CGFloat { CraMetrics.titleAreaHeight + (compact ? 2 + pill.height + 8 : 0) }

    var urlFieldFrameOnScreen: NSRect? {
        guard !pill.isHiddenOrHasHiddenAncestor, let window else { return nil }
        return window.convertToScreen(pill.convert(pill.bounds, to: nil))
    }
    var translateFrameOnScreen: NSRect? {
        guard !pill.isHiddenOrHasHiddenAncestor, let window, let f = pill.translateFrame else { return nil }
        return window.convertToScreen(pill.convert(f, to: nil))
    }
    var debugTranslateLine: String? { pill.isHidden ? nil : pill.translateTitle }
    /// Scenario readouts (#942): the field's layout with its translate line, and whether the line underlines
    /// when hovered.
    var debugTranslateLayout: String? { pill.isHidden ? nil : pill.debugTranslateLayout }
    func debugTranslateHover(_ on: Bool) -> Bool { pill.debugTranslateHover(on) }

    init(store: SidebarStore, ui: SidebarUIState, actions: SidebarActions) {
        self.store = store
        self.ui = ui
        self.actions = actions
        super.init(frame: .zero)
        pill.actions = actions
        pill.onCommit = { [weak actions] in actions?.commitAddress($0) }
        addSubview(pill)
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // Moving between the window and the floating panel lays the header out again.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    private func sync() {
        observation.track({ apply() }) { [weak self] in self?.sync() }
    }

    private func button(_ key: String, symbol: String, help: String, size: CGFloat, height: CGFloat, iconSize: CGFloat,
                        weight: NSFont.Weight = .regular, active: Bool?, enabled: Bool = true, animated: Bool = false,
                        history: BackForwardMenu.Direction? = nil, action: @escaping () -> Void) -> SidebarGlyphButton {
        let b = buttons[key] ?? {
            let b = SidebarGlyphButton(symbol: symbol, size: size, height: height, iconSize: iconSize, weight: weight, help: help, colors: colors, action: action)
            b.hoverFade = .button
            roundSidebarButton(b.layer)
            buttons[key] = b
            addSubview(b)
            return b
        }()
        b.setSymbol(symbol, iconSize: iconSize, weight: weight, help: help, animated: animated)
        b.colors = colors
        b.active = active
        b.enabled = enabled
        b.action = action
        b.secondaryAction = history.map { direction in { [weak self] view in self?.actions.showBackForwardMenu(nil, direction, view) } }
        // Held, Back's arrow moves left and Forward's right, as Arc's (#1750).
        b.pressKind = history.map { $0 == .back ? .back : .forward } ?? .other
        return b
    }


    /// Arc's ← → and ↻ are the same size and weight in the header as in the toolbar (#1400), and smaller in the narrow
    /// header's 28 pt boxes, as Arc's are.
    private func navIconSize(narrow: Bool) -> CGFloat {
        CGFloat(narrow ? ToolbarComposition.narrowNavigationGlyphPointSize : ToolbarComposition.navigationGlyphPointSize)
    }
    /// ↻ a little smaller than ← → to match Arc's ring; ✕ as big as the arrows (#1733).
    private func reloadIconSize(_ glyph: RefreshButton.Glyph) -> CGFloat {
        glyph == .stop ? navIconSize(narrow: false) : CGFloat(ToolbarComposition.reloadGlyphPointSize)
    }
    private var navWeight: NSFont.Weight { ToolbarComposition.navigationGlyphWeight.nsWeight }
    private var toggleWeight: NSFont.Weight { ToolbarComposition.toggleGlyphWeight.nsWeight }
    /// The narrow header's arrows are semibold and its ••• bold.
    private var narrowNavWeight: NSFont.Weight { ToolbarComposition.narrowNavigationGlyphWeight.nsWeight }
    private var narrowMoreWeight: NSFont.Weight { ToolbarComposition.narrowMoreGlyphWeight.nsWeight }

    private func apply() {
        let wasCompact = compact
        let wasHeight = preferredHeight
        compact = !store.settings.showToolbar
        colors = SidebarColors(ui.shownPalette(of: store.focusedSpace(window: ui.windowID)))
        let tab = store.selectedTab(window: ui.windowID)
        // Arc's developer title row, ← → ↻⌄, whether or not the toolbar is shown (#1544): the ⌄ is how a Developer
        // Mode site's refresh menu opens.
        devNav = tab?.tab.map { store.settings.isDeveloperMode(url: $0.url) } ?? false
        let splitShown = tab.map { store.paneTabIDs(for: $0.id).count > 1 } ?? false
        navRow = SidebarHeaderLayout.titleRowButtons(toolbarShown: !compact, splitShown: splitShown, developerMode: devNav) == .navigation
        let active = ui.appActive
        // A Peek in front takes the address row while the address is in the sidebar, as in Arc (#648).
        let peek = PeekAddress.sidebarShows(peek: ui.peekPage, showToolbar: store.settings.showToolbar)
        let canGoBack = peek?.canGoBack ?? ui.canGoBack, canGoForward = peek?.canGoForward ?? ui.canGoForward
        let ignoresCache = tab?.tab.map { store.settings.refreshesIgnoringCache(url: $0.url) } ?? false
        // Arc keeps ↻ for the first half second of a load, and never shows ✕ in Developer Mode or with Refresh (Ignore
        // Cache), whose double-headed ↻ spins at each end of the load instead (#1733).
        let refresh = reloadTracker.update(key: (tab?.id.uuidString ?? "") + (peek == nil ? "" : " peek"),
                                           isLoading: peek?.isLoading ?? ui.isLoading, ignoresCache: ignoresCache,
                                           developerMode: devNav, now: Date())
        let reloadSymbol = SidebarSymbols.refresh(refresh.glyph)
        lastReloadSymbol = reloadSymbol
        recheckReload(after: refresh.recheck)
        fullscreen = ui.windowFullscreen
        // Arc 1.171: the header always carries the sidebar toggle; the toolbar has one only while the
        // sidebar is hidden (PaneToolbarView), so a floating sidebar shows both.
        let help = store.window(ui.windowID).sidebarVisible ? L10n.tr("Hide Sidebar (⌘S)") : L10n.tr("Show Sidebar (⌘S)")
        // Below 212 pt Arc's header goes narrow (#287): where it carries ← → ↻ (toolbar hidden, or
        // a Developer Mode page) the toggle goes and ← → ••• take its place, Reload and Toggle
        // Sidebar under the •••; with only the toggle, the toggle shrinks to 28 pt.
        narrowWidth = SidebarHeaderLayout.isNarrow(width: Double(bounds.width))
        narrow = (navRow || devNav) && narrowWidth
        if !narrow, let p = morePanel {
            morePanel = nil
            p.onClose = nil
            p.dismiss()
        }
        let toggle = narrowWidth
            ? button("toggleS", symbol: store.settings.sidebarSide.toggleSymbol, help: help, size: 28, height: 28, iconSize: 15.5, weight: toggleWeight, active: active) { [weak self] in self?.actions.toggleSidebar() }
            : button("toggle", symbol: store.settings.sidebarSide.toggleSymbol, help: help, size: 32, height: 32, iconSize: 15.5, weight: toggleWeight, active: active) { [weak self] in self?.actions.toggleSidebar() }
        toggle.scalesOnPress = true
        var shown = narrow ? [] : [toggle]
        if narrow {
            shown.append(button("nback", symbol: "arrow.left", help: L10n.tr("Go Back (⌘[)"), size: 28, height: 28, iconSize: navIconSize(narrow: true), weight: narrowNavWeight, active: active, enabled: canGoBack, history: .back) { [weak self] in self?.actions.goBack() })
            shown.append(button("nforward", symbol: "arrow.right", help: L10n.tr("Go Forward (⌘])"), size: 28, height: 28, iconSize: navIconSize(narrow: true), weight: narrowNavWeight, active: active, enabled: canGoForward, history: .forward) { [weak self] in self?.actions.goForward() })
            // The ••• shrink with the arrows they sit beside, and stay heavier than them (#1400).
            shown.append(button("more", symbol: morePanel == nil ? "ellipsis" : "xmark", help: L10n.tr("More options"), size: 28, height: 28,
                                iconSize: navIconSize(narrow: true), weight: narrowMoreWeight, active: active) { [weak self] in self?.toggleMorePanel() })
        } else if devNav {
            // Arc's boxes (#1730): ← → the toggle's 32 pt squares, ↻ the 19 pt half of a split button whose ⌄ is the other.
            let dev = SidebarHeaderLayout.developerButtons(width: Double(bounds.width)).map { CGFloat($0.width) }
            let h = CGFloat(SidebarHeaderLayout.developerButtonHeight)
            shown.append(button("dback", symbol: "arrow.left", help: L10n.tr("Go Back (⌘[)"), size: dev[0], height: h, iconSize: navIconSize(narrow: false), weight: navWeight, active: nil, enabled: canGoBack, history: .back) { [weak self] in self?.actions.goBack() })
            shown.append(button("dforward", symbol: "arrow.right", help: L10n.tr("Go Forward (⌘])"), size: dev[1], height: h, iconSize: navIconSize(narrow: false), weight: navWeight, active: nil, enabled: canGoForward, history: .forward) { [weak self] in self?.actions.goForward() })
            shown.append(button("dreload", symbol: reloadSymbol, help: L10n.tr("Refresh (⌘R)"), size: dev[2], height: h, iconSize: reloadIconSize(refresh.glyph), weight: navWeight, active: nil, animated: true) { [weak self] in self?.actions.reload() })
            buttons["dreload"]?.takesMiddleClick = true
            if let spin = refresh.spin { buttons["dreload"]?.spin(spin); debugRefreshSpins.append("\(spin)") }
        } else if navRow {
            shown.append(button("back", symbol: "arrow.left", help: L10n.tr("Go Back (⌘[)"), size: 32, height: 32, iconSize: navIconSize(narrow: false), weight: navWeight, active: active, enabled: canGoBack, history: .back) { [weak self] in self?.actions.goBack() })
            shown.append(button("forward", symbol: "arrow.right", help: L10n.tr("Go Forward (⌘])"), size: 32, height: 32, iconSize: navIconSize(narrow: false), weight: navWeight, active: active, enabled: canGoForward, history: .forward) { [weak self] in self?.actions.goForward() })
            shown.append(button("reload", symbol: reloadSymbol, help: L10n.tr("Refresh (⌘R)"), size: 32, height: 32, iconSize: reloadIconSize(refresh.glyph), weight: navWeight, active: active, animated: true) { [weak self] in self?.actions.reload() })
            buttons["reload"]?.takesMiddleClick = true
            if let spin = refresh.spin { buttons["reload"]?.spin(spin); debugRefreshSpins.append("\(spin)") }
        }
        for (k, b) in buttons where !shown.contains(where: { $0 === b }) {
            b.removeFromSuperview()
            buttons[k] = nil
        }
        rowButtons = shown
        // The regular header's 32 pt buttons stand 2 pt apart, as in Arc; clicks reach across half of each gap (#818).
        // The narrow row's touch already, and so do a Developer Mode row's ↻ and ⌄ (#1730).
        for b in shown {
            let touching = narrow || (devNav && b === buttons["dreload"])
            b.hitOutset = touching ? 0 : CGFloat(SidebarHeaderLayout.hitOutset)
        }
        toggleShown = !narrow
        if devNav, !narrow, chevron == nil {
            let c = DevMenuChevron(actions: actions)
            addSubview(c)
            chevron = c
        } else if !devNav || narrow, let c = chevron {
            c.removeFromSuperview()
            chevron = nil
        }
        (chevron as? DevMenuChevron)?.tint = colors.textTertiary
        (chevron as? DevMenuChevron)?.hoverFill = colors.hoverFill
        let clearGlass = SidebarControlGlass.isClear(in: store.settings)
        pill.clearGlass = clearGlass
        pill.glassOnlyWhenEditing = store.settings.sidebarGlassActiveOnly && !clearGlass
        pill.glassOpacity = compact ? (clearGlass ? CGFloat(ClearGlass.controlStrength) : SidebarControlGlass.opacity(in: store.settings)) : nil
        // The form starts beneath the title row. Keep the tab column at its normal height as it slides away.
        let showsAddress = compact && ui.spaceCreation == nil
        pill.isHidden = !showsAddress
        if !showsAddress { pill.endEditing(commit: false) }
        if showsAddress, let peek {
            // The Peek's page, with the tab's accessories acting on it, as in Arc (PeekAddress, #1891): its pins (the tab's
            // profile's, which the Peek's page is in), Copy Link and the Site Control Center.
            let host = IDNDisplay.host(URL(string: peek.url)?.host ?? "")
            let text = host.isEmpty ? SuggestionEngine.humanURL(peek.url) : host.replacingOccurrences(of: "www.", with: "")
            let ext = ExtensionStore.shared
            let profile = tab.map { store.profileDirectoryName(item: $0.id) }
                ?? store.profileDirectoryName(space: store.focusedSpaceID(window: ui.windowID))
            let incognito = tab.map { store.isIncognito(item: $0.id) } ?? store.isIncognito(space: store.focusedSpaceID(window: ui.windowID))
            let entries = ext.entries(inProfile: profile, incognito: incognito)
            let pinned = ext.pinnedIDs(inProfile: profile).compactMap { id in
                entries.first { $0.extensionID == id }.map {
                    (id, $0.name, ext.badged(ext.toolbarIcon(for: $0, profile: profile, tab: nil), ext.badge(for: $0, profile: profile, tab: nil),
                                             tint: colors.textSecondary))
                }
            }
            pill.pinsProfile = profile
            pill.show(text: text, url: peek.url, hasTab: !peek.url.isEmpty, colors: colors, active: active, pinned: pinned, tabID: peek.id,
                      editInPlace: store.settings.editAddressInPlace, peek: true)
            pill.onTranslate = {}
        } else if showsAddress {
            let url = tab?.tab?.url ?? ""
            // The host as people read it: Cyrillic, not Punycode (IDNDisplay, #1148).
            let host = IDNDisplay.host(URL(string: url)?.host ?? "")
            // With no tab the field reads its placeholder instead (SidebarAddressField).
            let text = host.isEmpty ? SuggestionEngine.humanURL(url) : host.replacingOccurrences(of: "www.", with: "")
            let ext = ExtensionStore.shared
            let profile = tab.map { store.profileDirectoryName(item: $0.id) }
                ?? store.profileDirectoryName(space: store.focusedSpaceID(window: ui.windowID))
            let incognito = tab.map { store.isIncognito(item: $0.id) } ?? store.isIncognito(space: store.focusedSpaceID(window: ui.windowID))
            let entries = ext.entries(inProfile: profile, incognito: incognito)
            let pinned = ext.pinnedIDs(inProfile: profile).compactMap { id in
                entries.first { $0.extensionID == id }.map {
                    (id, $0.name, ext.badged(ext.toolbarIcon(for: $0, profile: profile, tab: tab?.id),
                                             ext.badge(for: $0, profile: profile, tab: tab?.id), tint: colors.textSecondary))
                }
            }
            let translation = tab.flatMap { ui.navState(for: $0.id).translation }
            // Blocked pop-ups (#357) take the translate line while they wait: they go with the
            // page's next navigation.
            let popups = tab.map { ui.navState(for: $0.id).blockedPopups } ?? 0
            let line = popups > 0 ? BlockedPopups.buttonTitle(count: popups)
                : translation?.urlLine(narrow: narrowWidth)
            pill.pinsProfile = profile
            pill.show(text: text, url: url, hasTab: tab != nil, colors: colors, active: active,
                      pinned: pinned, protectedMedia: tab.flatMap { ui.navState(for: $0.id).protectedMedia },
                      translate: line,
                      reader: (tab.map { ui.navState(for: $0.id).reader } ?? .none).shown(store.settings.showReaderButton),
                      tabID: tab?.id,
                      // An empty split pane has no address: the bar's "Search or Enter URL…" fills it.
                      editInPlace: store.settings.editAddressInPlace && tab?.isEmptyTab != true,
                      // ⌃Space gave the field the keys: it reads its search placeholder (SidebarKeyRing, #1387).
                      searching: ui.keyRing != nil)
            let tabID = tab?.id
            pill.onTranslate = { [weak self] in
                guard let self, let tabID else { return }
                if popups > 0 { self.actions.showBlockedPopups(tabID, self.translateFrameOnScreen) }
                else {
                    self.actions.showTranslate(tabID, TranslateURLLine.popoverHangsFromField ? self.urlFieldFrameOnScreen : self.translateFrameOnScreen)
                }
            }
        }
        needsLayout = true
        if wasCompact != compact || wasHeight != preferredHeight { superview?.superview?.needsLayout = true }
    }

    var sidebarToggleButton: SidebarGlyphButton? { toggleShown ? rowButtons.first : nil }

    func sidebarToggleFrame(_ toggle: SidebarGlyphButton) -> NSRect {
        // With no traffic lights in fullscreen, the toggle occupies their spot.
        let afterLights: CGFloat = fullscreen ? 13 : CGFloat(SidebarHeaderLayout.toggleAfterLights)
        // Leave 2 pt before the navigation buttons when they are also in the header.
        let x = (navRow || devNav) && !narrow
            ? SidebarHeaderLayout.toggleX(width: Double(bounds.width), afterLights: afterLights, developer: devNav)
            : afterLights
        let size = toggle.size.width
        // Arc's box stands 1 pt above the lights, its glyph on them (#1730, from giladgd's captures in #942); the
        // toggle's glyph drops half a point less, its ink then centred on them (#2206).
        let box = SidebarHeaderLayout.titleRowBox(centre: Double(CraMetrics.titleRowCenter), height: Double(size))
        toggle.glyphDrop = CGFloat(SidebarHeaderLayout.toggleGlyphDrop)
        return NSRect(x: x, y: CGFloat(box.y), width: size, height: size)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        // A drag across 212 pt swaps the header's layout (#287).
        if SidebarHeaderLayout.isNarrow(width: Double(w)) != narrowWidth { apply() }
        // Row 1: 71 pt for the traffic lights, then the toggle. In fullscreen the lights are gone and
        // Arc draws it from 20 pt in (glyph 20–38.5 pt), in the floating panel too (#315); a windowed
        // floating panel draws stand-in lights.
        // It moves left to stay 2 pt clear of ← when the sidebar is just wide enough for both.
        // Every glyph in the row is centred on the lights, as in Arc (#876: Cra drew them 1 pt higher).
        let nav = toggleShown ? Array(rowButtons.dropFirst()) : rowButtons
        if let t = sidebarToggleButton, t.superview === self { t.frame = sidebarToggleFrame(t) }
        // A narrow sidebar, docked or floating, sets ← → ••• 4 pt from the edge (#1400, #1472).
        if narrow {
            for (b, box) in zip(nav, SidebarHeaderLayout.navButtons(width: Double(w))) {
                b.frame = NSRect(x: box.x, y: CraMetrics.titleRowCenter - box.size / 2, width: box.size, height: box.size)
                b.glyphDrop = 0
            }
        }
        if compact {
            // ← → ↻ 2 pt apart (32 pt), 6 pt from the edge, centred on the same line.
            if navRow, !narrow {
                for (b, box) in zip(nav, SidebarHeaderLayout.navButtons(width: Double(w))) {
                    b.frame = NSRect(x: box.x, y: CraMetrics.titleRowCenter - box.size / 2, width: box.size, height: box.size)
                    b.glyphDrop = 0
                }
            }
            pill.frame = NSRect(x: 8, y: CraMetrics.titleAreaHeight + 2, width: w - 16, height: pill.height)
        }
        if devNav, !narrow {
            // ← → ↻ ⌄ in Arc's boxes, all 32 pt tall, standing 1 pt above the lights with their glyphs on them (#1730).
            let boxes = SidebarHeaderLayout.developerButtons(width: Double(w))
            let h = CGFloat(SidebarHeaderLayout.developerButtonHeight)
            let row = SidebarHeaderLayout.titleRowBox(centre: Double(CraMetrics.titleRowCenter), height: Double(h))
            let y = CGFloat(row.y), drop = CGFloat(row.glyphDrop)
            for (b, box) in zip(nav, boxes) {
                b.frame = NSRect(x: CGFloat(box.x), y: y, width: CGFloat(box.width), height: h)
                b.glyphDrop = drop
            }
            if let c = chevron as? DevMenuChevron, let box = boxes.last {
                c.frame = NSRect(x: CGFloat(box.x), y: y, width: CGFloat(box.width), height: h)
                c.glyphDrop = drop
            }
        }
    }

    /// The ••• menu's colours: Arc's ArcMenu, dark in Dark mode and the space's light palette in Light (#287, #822).
    func moreMenuColors() -> SidebarCreationMenuColors {
        let dark = SystemAppearance.shared.isDark
        let theme = store.focusedSpace(window: ui.windowID).theme
        return SidebarCreationMenuColors(SidebarMoreMenu.tones(theme: dark ? theme : theme.shown, dark: dark))
    }

    /// The narrow header's ••• rows (CraCore's SidebarMoreMenu.rows): Reload and Toggle Sidebar with their shortcuts, and on
    /// a Developer Mode page Force Reload and Clear Cookies between them, as Arc's (#287, Discussion #1336).
    private func moreItems() -> [SidebarMorePanel.Item] {
        let keys = { (id: String) in KeyBindingRegistry.shared.action(id)?.primary?.caps ?? [] }
        let tab = store.selectedTab(window: ui.windowID)?.tab
        let developer = tab.map { store.settings.isDeveloperMode(url: $0.url) } ?? false
        return SidebarMoreMenu.rows(developerMode: developer).map { row in
            let symbol = switch row.action {
            case "hardReload": SidebarSymbols.ignoreCacheReload
            case "clearCookies": "arrow.triangle.2.circlepath"
            case "toggleSidebar": store.settings.sidebarSide.toggleSymbol
            default: "arrow.clockwise"
            }
            return .init(symbol: symbol, title: row.title, keys: keys(row.action), enabled: !row.needsTab || tab != nil) { [weak self] in
                switch row.action {
                case "reload": self?.actions.reload()
                case "toggleSidebar": self?.actions.toggleSidebar()
                default: self?.actions.performAction(row.action)
                }
            }
        }
    }

    /// What the narrow header's ••• lists, "Title keys" per row, for scenarios (Discussion #1336).
    var debugMoreRows: [String] {
        moreItems().map { ([$0.title] + $0.keys).joined(separator: " ") + ($0.enabled ? "" : " (dimmed)") }
    }

    func debugPressTarget(_ key: String) -> (view: NSView, readout: () -> String)? {
        if key == "address-site-controls" { return pill.debugSiteControlsPressTarget() }
        guard let b = buttons[key], !b.isHiddenOrHasHiddenAncestor else { return nil }
        return (b, { b.debugPressReadout })
    }

    func debugButtonFrameOnScreen(_ key: String) -> NSRect? {
        guard let b = buttons[key], !b.isHiddenOrHasHiddenAncestor, let window else { return nil }
        return window.convertToScreen(b.convert(b.bounds, to: nil))
    }

    var debugMoreShown: Bool { morePanel != nil }

    func debugOpenMore() -> Bool {
        guard buttons["more"] != nil else { return false }
        if morePanel == nil { toggleMorePanel() }
        return morePanel != nil
    }

    /// The narrow header's ••• (Arc 1.17x, #287): its rows in a popover under the button, which shows ✕ while it's open.
    private func toggleMorePanel() {
        if let p = morePanel { p.dismiss(); return }
        guard let window, let b = buttons["more"] else { return }
        let panel = SidebarMorePanel(items: moreItems(), colors: moreMenuColors())
        panel.onClose = { [weak self] in
            self?.morePanel = nil
            self?.apply()
        }
        morePanel = panel
        panel.show(under: window.convertToScreen(b.convert(b.bounds, to: nil)), in: window)
        apply()
    }

    // A double click on the empty strip does the title bar's double-click action; a drag moves
    // the window (from the floating sidebar too, without tearing its panel off), an inactive
    // window's too, as a title bar's press does.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var press = WindowDragGesture(source: "sidebar top")
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, convert(event.locationInWindow, from: nil).y < CraMetrics.titleAreaHeight {
            _ = press.finish()
            actions.titleBarDoubleClick()
            return
        }
        press.begin(event)
    }
    override func mouseDragged(with event: NSEvent) { press.drag(event) }
    override func mouseUp(with event: NSEvent) { _ = press.finish() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }
    override func mouseEntered(with event: NSEvent) { hoverHeader = true }
    override func mouseExited(with event: NSEvent) { hoverHeader = false }

    /// A right-click on the bar's empty part opens the open space's menu, as Arc's sidebar does (#942); its buttons
    /// and the URL field have their own.
    override func menu(for event: NSEvent) -> NSMenu? { spaceMenu() }

    func spaceMenu() -> NSMenu? {
        SpaceMenu.make(spaceID: store.focusedSpaceID(window: ui.windowID), store: store, ui: ui, actions: actions, anchor: self)
    }

    /// For scenarios: the rows of the bar's menu and of the URL field's (#942).
    var debugMenus: (bar: [String], field: [String]) {
        func rows(_ m: NSMenu?) -> [String] { m?.items.map { $0.isSeparatorItem ? "|" : $0.title } ?? [] }
        return (rows(spaceMenu()), rows(pill.contextMenu()))
    }
}

/// The ⌄ after the developer-mode nav buttons: page actions in a menu. The other half of ↻'s split button, with the
/// same hover fill as the buttons beside it, kept while its menu is open (#1730).
private final class DevMenuChevron: NSView, PointerHovering {
    private let actions: SidebarActions
    private let image = NSImageView()
    var tint: NSColor = .tertiaryLabelColor { didSet { image.contentTintColor = tint } }
    var hoverFill: NSColor = .clear { didSet { if hoverFill != oldValue { refreshFill() } } }
    private var hovering = false { didSet { if hovering != oldValue { refreshFill(fading: true) } } }
    private var menuOpen = false { didSet { if menuOpen != oldValue { refreshFill() } } }

    init(actions: SidebarActions) {
        self.actions = actions
        super.init(frame: .zero)
        wantsLayer = true
        roundSidebarButton(layer)
        image.image = SidebarSymbols.image("chevron.down", size: 8, weight: .bold)
        image.imageScaling = .scaleNone
        image.autoresizingMask = [.width, .height]
        addSubview(image)
    }

    /// How far the glyph sits below the box's centre: Arc's title-row boxes stand 1 pt above the lights, their glyphs on
    /// them (#1730).
    var glyphDrop: CGFloat = 0 {
        didSet { if glyphDrop != oldValue { image.frame = bounds.offsetBy(dx: 0, dy: isFlipped ? glyphDrop : -glyphDrop) } }
    }

    /// cra://debug?devChevron=: whether it shows its hover fill now.
    var debugFilled: Bool { hovering || menuOpen }

    private func refreshFill(fading: Bool = false) {
        let fill = (hovering || menuOpen ? hoverFill : .clear).cgColor
        SidebarHoverFade.fill(fill, on: layer, fade: fading && window != nil && !isHiddenOrHasHiddenAncestor ? .button : nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackPointer()
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) { if hovering != inside { hovering = inside } }

    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    /// In the title bar's band beside ← → ↻, as SidebarGlyphButton: a double click opens the menu, it doesn't zoom (#1671).
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect { bounds }
    override func layout() {
        super.layout()
        image.frame = bounds
    }

    override func mouseDown(with event: NSEvent) {
        // The ⌄ is there only while the page's site is in Developer Mode. Reload or Refresh (Ignore Cache) picked here
        // sticks to the site, as in Arc (#942). The menu opens where the pointer pressed, as Arc's does (#1733).
        menuOpen = true
        defer { menuOpen = false; recheckPointer() }
        ReloadMenu.make(actions, developerMode: true, ignoresCache: actions.refreshIgnoresCache(), choose: actions.setRefreshIgnoresCache)
            .popUp(positioning: nil, at: menuPoint(click: convert(event.locationInWindow, from: nil)), in: self)
    }

    /// The menu's top left in this view's coordinates for a press at `click` (nil: one from Accessibility, with no pointer).
    func menuPoint(click: NSPoint?) -> NSPoint {
        let h = Double(bounds.height)
        let at = RefreshMenuChevron.menuOrigin(click: click.map { (Double($0.x), isFlipped ? Double($0.y) : h - Double($0.y)) }, height: h)
        return NSPoint(x: at.x, y: isFlipped ? at.y : h - at.y)
    }
}

/// Arc's menu (Reload ✓ ⌘R, Refresh (Ignore Cache) ⇧⌘R | Clear Cookies and Refresh) with Cra's developer
/// items under it (#89). Developer Mode's ⌄ after ↻ opens it, and so does a right-click on the toolbar's ↻.
/// Its rows are CraCore's ReloadMenuRows (#1733: Arc's rows only, no Clear Cache or Clear Site Data).
@MainActor
enum ReloadMenu {
    /// `choose`: Developer Mode's ⌄ (#942), where Reload and Refresh (Ignore Cache) also set how the site refreshes;
    /// the check marks the one it uses (`ignoresCache`).
    static func make(_ actions: SidebarActions, developerMode: Bool, ignoresCache: Bool = false, choose: ((Bool) -> Void)? = nil) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        for group in ReloadMenuRows.shown(developerMode: developerMode) {
            if m.numberOfItems > 0 { m.addItem(.separator()) }
            for id in group {
                let on: Bool? = id == "reload" ? !ignoresCache : id == "hardReload" && ignoresCache ? true : nil
                MenuItems.add(m, action: id, title: ReloadMenuRows.title(id), on: on) {
                    if let choose, id == "reload" || id == "hardReload" { choose(id == "hardReload") }
                    actions.performAction(id)
                }
            }
        }
        return m
    }
}

/// The URL pill on the sidebar's second row while the toolbar is hidden.
final class SidebarURLPill: NSView, NSTextFieldDelegate {
    var actions: SidebarActions?
    /// The Chromium profile folder its pinned extensions are listed for, for their menus' Unpin (#695).
    var pinsProfile = "Default"
    /// The pill's copy, Reader and Extensions glyphs take the navigation's weight (#1475).
    private var accessoryWeight: NSFont.Weight { ToolbarComposition.urlPillGlyphWeight.nsWeight }
    var showAccessories = false { didSet { if showAccessories != oldValue { refreshAccessories(animated: true) } } }
    private let label = NSTextField.sidebarLabel(size: 13)
    private let glassBackground = SidebarControlGlass()
    var glassOnlyWhenEditing = false
    var glassOpacity: CGFloat? { didSet { if glassOpacity != oldValue { refreshFill() } } }
    /// Glass style ▸ Clear (ClearGlass): the field is the glass alone, lit while hovered or edited, with no fill under it.
    var clearGlass = false { didSet { if clearGlass != oldValue { refreshFill() } } }
    /// The magnifier before "Search..." while there's no page (#1400).
    private let glass = SidebarFieldGlass()
    /// Arc's red crossed-out lock in the magnifier's place: an http page off this Mac (#1737).
    private let lock = NSImageView()
    /// Cra's compass in the magnifier's place, on a page Safari's engine plays (SafariEngineNotice): its tooltip says
    /// so and a click opens the Safari part of the Site Control Center. The service it marks, nil without one.
    private let compass = SidebarGlyphButton(symbol: "safari", size: 24, height: 24, iconSize: 13, weight: .semibold, help: "",
                                             colors: SidebarColors(), hoverFade: .button) {}
    private var engine: String?
    private var textLeading = CGFloat(SidebarAddressField.addressLeading)
    private let tip: ArcTooltipAnchorView
    private var accessories: [(item: ToolbarComposition.Item, view: NSView)] = []
    private let accessoryStrip = SidebarAddressAccessoryStrip()
    var shownItems: [ToolbarComposition.Item] { accessoryStrip.takesPointer ? accessories.map(\.item) : [] }
    private var hovering = false { didSet { if hovering != oldValue { refreshFill(hoverChanged: true) } } }
    private var colors = SidebarColors()
    private var hasTab = false
    private var url = ""
    private var watchingBoosts = false
    /// The address the field stands for (its tip), for scenarios.
    var shownURL: String { url }
    /// What the field reads, for scenarios (#1148).
    var shownText: String { label.stringValue }
    /// Scenarios (#1400): the text, the magnifier's middle ("-" without one), where the text starts, whether it
    /// is drawn whole, and its ink.
    var debugLook: String {
        layoutSubtreeIfNeeded()
        let fmt = { (v: CGFloat) in String(format: "%g", Double(v)) }
        let drawn = (label.stringValue as NSString).size(withAttributes: [.font: label.font ?? .systemFont(ofSize: 13)]).width
        let ink = label.textColor?.usingColorSpace(.sRGB)
        let weights: [(String, NSFont.Weight)] = [("regular", .regular), ("medium", .medium), ("semibold", .semibold), ("bold", .bold)]
        let font = label.font ?? NSFont.systemFont(ofSize: 13)
        let weight = weights.first { NSFont.systemFont(ofSize: font.pointSize, weight: $0.1) == font }?.0 ?? "other"
        return "text=\(label.stringValue) glass=\(glass.isHidden ? "-" : fmt(glass.frame.midX)) textX=\(fmt(label.frame.minX + SidebarText.inset)) "
            + "fits=\(drawn <= label.frame.width - 2 * SidebarText.inset ? 1 : 0) weight=\(weight) "
            + "ink=\((ink?.redComponent ?? 0) > 0.5 ? "white" : "black") \(String(format: "%.2f", Double(ink?.alphaComponent ?? 0)))"
    }
    private var tabID: UUID?
    /// Settings ▸ Tabs "Edit the address in place" (#344): a click edits in place.
    private var editInPlace = false
    /// The address field while it is edited in place (#344), and the tab it edits.
    private var field: NSTextField?
    private(set) var editingTab: UUID?
    /// The window's field editor is shared: its colours go back when the edit ends (FieldEditorTint).
    private let editorTint = FieldEditorTint()
    private var resignObserver: NSObjectProtocol?
    /// Return in the field, with what was typed.
    var onCommit: (String) -> Void = { _ in }
    /// Scenarios (cra://debug?hover=SidebarURLPill): the pill as the pointer leaves it hovered (#293).
    func debugHover(_ on: Bool = true) { hovering = on }

    /// The compass on the screen, nil without one: what the Safari engine notice hangs from and the Safari part opens under.
    var compassFrameOnScreen: NSRect? {
        guard engine != nil, !compass.isHidden, let window else { return nil }
        return window.convertToScreen(compass.convert(compass.bounds, to: nil))
    }
    func pressCompass() { actions?.showSafariEngine(nil, compassFrameOnScreen) }
    /// Lit while the Safari engine notice hangs from the compass; `landed`: the notice folded into it.
    func lightCompass(_ lit: Bool, landed: Bool) {
        compass.highlighted = lit && engine != nil
        if landed, engine != nil { compass.bumpAsTheNoticeLands() }
    }
    /// cra://debug?engineCompass: "<service>, tip '<words>'", nil without a compass.
    var debugCompass: String? { engine.map { "\($0), tip '\(compass.debugTip)'" } }

    /// Arc's menu on the sidebar's URL field (#942): Copy URL, Share, Capture…, Capture Full Page, then Show as Toolbar.
    /// (Arc's last row, Enable Shared Quotes, is a feature Cra doesn't have.)
    override func menu(for event: NSEvent) -> NSMenu? { field == nil ? contextMenu() : nil }

    func contextMenu() -> NSMenu? {
        guard hasTab, let actions else { return nil }
        let m = NSMenu()
        m.autoenablesItems = false
        MenuItems.add(m, action: "copyURL", title: L10n.tr("Copy URL")) { actions.performAction("copyURL") }
        if let link = SerializedURL.parse(url) {
            let share = NSSharingServicePicker(items: [link]).standardShareMenuItem
            share.title = L10n.tr("Share")
            m.addItem(share)
        }
        MenuItems.add(m, action: "capturePage", title: L10n.tr("Capture…")) { actions.performAction("capturePage") }
        MenuItems.add(m, action: "captureFullPage", title: L10n.tr("Capture Full Page")) { actions.performAction("captureFullPage") }
        m.addItem(.separator())
        MenuItems.add(m, action: "toggleToolbar", title: L10n.tr("Show as Toolbar")) { actions.performAction("toggleToolbar") }
        return m
    }
    private var model: (pinned: [(String, String, NSImage?)], active: Bool)?
    var debugPinnedCount: Int { model?.pinned.count ?? 0 }
    /// The field shows a Peek's page (#648): its accessories act on that page (#1891).
    private var showsPeek = false

    /// Arc's 12 pt continuous corner on the field; Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners scales it (CornerRoundness).
    static let arcCorner: CGFloat = 12
    private static let accessoryCorner: CGFloat = 9
    private static let all = NSHashTable<SidebarURLPill>.weakObjects()

    /// Corners changed in Settings: every field takes the new corner at its next layout.
    static func densityChanged() {
        for p in all.allObjects { p.needsLayout = true }
    }

    override init(frame: NSRect) {
        tip = ArcTooltipAnchorView(frame: .zero)
        super.init(frame: frame)
        Self.all.add(self)
        wantsLayer = true
        layer?.cornerRadius = Self.arcCorner
        layer?.cornerCurve = .continuous
        // Arc shows an address's start and fades it out before the buttons, no "…" (#1489, SidebarAddressField.fade).
        label.lineBreakMode = .byClipping
        addSubview(label)
        glass.isHidden = true
        layer?.addSublayer(glass)
        lock.isHidden = true
        lock.image = SidebarSymbols.image(SidebarAddressField.lockSymbol, size: CGFloat(SidebarAddressField.lockPointSize), weight: .semibold)
        lock.contentTintColor = NSColor(DeveloperBarAddress.insecureRed)
        lock.setAccessibilityLabel(L10n.tr("Not Secure"))
        addSubview(lock)
        compass.isHidden = true
        compass.action = { [weak self] in self?.pressCompass() }
        translateLine.isHidden = true
        tip.followsCursor = true
        tip.autoresizingMask = [.width, .height]
        addSubview(tip)
        // Over the address's tooltip, so the compass's own tooltip and click are its.
        addSubview(compass)
        addSubview(translateLine)
        accessoryStrip.wantsLayer = true
        accessoryStrip.layer?.opacity = 0
        addSubview(accessoryStrip)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Arc's "Translation Available" under the address (#310), "Translated" once translated (#942): a
    /// second line in the field at the address's left edge, opening the translate popover. The field stays
    /// 36 pt tall; the address moves up and dims (CraCore's TranslateURLLine, from #942's screenshots).
    private let translateLine = TranslateLineButton()
    var onTranslate: () -> Void = {}
    var translateTitle: String? { translateLine.isHidden ? nil : translateLine.title }
    var translateFrame: NSRect? { translateLine.isHidden ? nil : translateLine.frame }
    /// Scenario readout (#942): the field's height, the address's and the line's baselines from its top,
    /// and their inks' alpha.
    var debugTranslateLayout: String {
        layoutSubtreeIfNeeded()
        let fmt = { (v: CGFloat) in String(format: "%g", Double(v)) }
        let address = label.frame.minY + label.firstBaselineOffsetFromTop
        let line = translateLine.isHidden ? "-" : fmt(translateLine.frame.minY + translateLine.baselineFromTop)
        return "height=\(fmt(bounds.height)) address=\(fmt(address)) line=\(line) "
            + "addressInk=\(fmt(label.textColor?.alphaComponent ?? 0)) lineInk=\(translateLine.isHidden ? "-" : fmt(translateLine.ink.alphaComponent))"
    }
    var height: CGFloat { CGFloat(TranslateURLLine.fieldHeight) }
    func debugTranslateHover(_ on: Bool) -> Bool { translateLine.debugHover(on) }

    func show(text: String, url: String, hasTab: Bool, colors: SidebarColors, active: Bool,
              pinned: [(String, String, NSImage?)], protectedMedia: String? = nil, translate: String? = nil,
              reader: ToolbarComposition.ReaderButton = .none,
              tabID: UUID? = nil, editInPlace: Bool = false, peek: Bool = false, searching: Bool = false) {
        // Another tab, or the option turned off, ends the edit; the same tab loading keeps it. A Peek
        // passes its own id, so the field going over to it, or back to the tab, ends an edit too (#648).
        if field != nil, tabID != editingTab || !editInPlace { endEditing(commit: false) }
        self.editInPlace = editInPlace
        showsPeek = peek
        self.url = url
        self.tabID = tabID
        field?.textColor = colors.textPrimary
        self.protectedMedia = protectedMedia
        self.reader = reader
        translateLine.isHidden = translate == nil
        translateLine.title = translate ?? ""
        translateLine.ink = colors.textPrimary.withAlphaComponent(CGFloat(TranslateURLLine.lineInk))
        translateLine.action = { [weak self] in self?.onTranslate() }
        self.colors = colors
        self.hasTab = hasTab
        tip.text = url
        let engine = SafariEngineNotice.showsCompass(service: protectedMedia, webEngine: PageEngines.defaultEngine) ? protectedMedia : nil
        let reads = SidebarAddressField.reads(address: text, hasPage: hasTab, searching: searching, url: url, safariEngine: engine != nil)
        // Arc slides the text across when the magnifier comes or goes (#1492); only a field on screen does.
        let wasGlass = !glass.isHidden
        let slide = window == nil || isHiddenOrHasHiddenAncestor || field != nil ? nil
            : SidebarAddressField.slide(from: shownReads, to: reads,
                                        reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        shownReads = reads
        label.stringValue = reads.text
        label.font = .systemFont(ofSize: 13, weight: reads.textIsMedium ? .medium : .regular)
        textLeading = CGFloat(reads.textLeading)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.isHidden = !reads.showsGlass
        lock.isHidden = !reads.showsInsecureLock
        self.engine = reads.showsSafariEngine ? engine : nil
        compass.isHidden = self.engine == nil
        if let engine = self.engine {
            compass.colors = colors
            compass.setSymbol("safari", iconSize: 13, weight: .semibold, help: SafariEngineNotice.text(service: engine))
            compass.exposeAsButton(SafariEngineNotice.text(service: engine))
        } else {
            compass.highlighted = false
        }
        effectiveAppearance.performAsCurrentDrawingAppearance { glass.strokeColor = colors.textTertiary.cgColor }
        CATransaction.commit()
        let tone = SidebarTones.addressPlaceholder(dark: colors.isDark)
        let placeholder = (tone.white ? NSColor.white : NSColor.black).withAlphaComponent(tone.alpha)
        // A page's address is dim on a dark space, as Arc's (#1397); with the translate line it takes the field's
        // secondary ink (Arc, #942).
        let address = SidebarTones.address(dark: colors.isDark).map { (($0.white ? NSColor.white : NSColor.black)).withAlphaComponent($0.alpha) }
        label.textColor = !hasTab || searching ? placeholder : translate != nil && TranslateURLLine.addressIsSecondary ? colors.textSecondary : address ?? colors.textPrimary
        model = (pinned, active)
        refreshAccessories(animated: false)
        refreshFill()
        needsLayout = true
        if let slide { slideText(from: CGFloat(slide), glassLeaves: wasGlass && glass.isHidden) }
    }

    /// What the field read last, for the slide to the next (#1492).
    private var shownReads: SidebarAddressField?
    /// Slides still running: the field clips to its rounded edge while one does, as Arc's.
    private var slidesRunning = 0
    /// Scenarios (#1492): the slides since the last readout, each "<start offset>/<seconds>".
    private(set) var debugSlides: [String] = []
    func debugTakeSlides() -> String {
        defer { debugSlides = [] }
        return debugSlides.isEmpty ? "none" : debugSlides.joined(separator: " ")
    }
    /// And the magnifier's fades since the last readout, each "in|out <from>-<to>/<seconds>".
    private var debugGlassFades: [String] = []
    func debugTakeGlassFades() -> String {
        defer { debugGlassFades = [] }
        return debugGlassFades.isEmpty ? "none" : debugGlassFades.joined(separator: " ")
    }

    /// The text (and an arriving magnifier) start `dx` from home and slide back, ease-out (#1492). A leaving
    /// magnifier slides out the same way on a stand-in of its own, so a refresh mid-slide can't cut it short.
    private func slideText(from dx: CGFloat, glassLeaves: Bool) {
        layoutSubtreeIfNeeded()
        guard let pillLayer = layer, let labelLayer = label.layer else { return }
        let duration = SidebarAddressField.slideDuration
        debugSlides.append("\(String(format: "%g", Double(dx)))/\(String(format: "%g", duration))")
        func slide(_ l: CALayer, from: CGFloat, to: CGFloat) {
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = from
            a.toValue = to
            a.isAdditive = true
            a.duration = duration
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            a.fillMode = .both
            l.add(a, forKey: "slide1492")
        }
        // The magnifier alone fades; the address and placeholder keep the full slide (#1492).
        func fadeGlass(_ layer: CALayer, entering: Bool) {
            let look = entering ? SidebarAddressField.glassArrives : SidebarAddressField.glassLeaves
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = look.from
            fade.toValue = look.to
            fade.duration = look.seconds
            fade.timingFunction = CAMediaTimingFunction(name: entering ? .linear : .easeIn)
            fade.fillMode = .both
            fade.isRemovedOnCompletion = entering
            layer.add(fade, forKey: "magnifierFade")
            debugGlassFades.append("\(entering ? "in" : "out") \(String(format: "%g-%g/%g", look.from, look.to, look.seconds))")
        }
        slidesRunning += 1
        // The field clips to its own rounded edge with a mask, not masksToBounds: once masksToBounds has been on and off,
        // AppKit draws the field's rounded fill without antialiasing (jagged corners in the url-pill snapshot, 12 Dec).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clip = CALayer()
        clip.frame = pillLayer.bounds
        clip.cornerRadius = pillLayer.cornerRadius
        clip.cornerCurve = pillLayer.cornerCurve
        clip.backgroundColor = NSColor.black.cgColor
        pillLayer.mask = clip
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self else { return }
            self.slidesRunning -= 1
            if self.slidesRunning == 0 { self.layer?.mask = nil }
        }
        slide(labelLayer, from: dx, to: 0)
        if !glass.isHidden {
            slide(glass, from: dx, to: 0)
            fadeGlass(glass, entering: true)
        }
        if glassLeaves {
            let ghost = SidebarFieldGlass()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ghost.frame = glass.frame
            ghost.contentsScale = glass.contentsScale
            ghost.strokeColor = glass.strokeColor
            pillLayer.addSublayer(ghost)
            CATransaction.commit()
            CATransaction.begin()
            CATransaction.setCompletionBlock { ghost.removeFromSuperlayer() }
            let a = CABasicAnimation(keyPath: "transform.translation.x")
            a.fromValue = 0
            a.toValue = -dx
            a.duration = SidebarAddressField.glassLeaves.seconds
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            ghost.add(a, forKey: "slide1492")
            fadeGlass(ghost, entering: false)
            CATransaction.commit()
        }
        CATransaction.commit()
    }

    private func refreshFill(hoverChanged: Bool = false) {
        let highlighted = hovering || field != nil
        let fade: SidebarHoverFade? = hoverChanged && window != nil ? .field : nil
        if clearGlass, let glassOpacity {
            SidebarHoverFade.fill(NSColor.clear.cgColor, on: layer)
            let tint = ClearGlass.controlTint(highlighted ? .lit : .rest, dark: colors.isDark)
            glassBackground.show(in: self, opacity: glassOpacity, dark: colors.isDark, tint: NSColor(tint))
            return
        }
        SidebarHoverFade.fill((highlighted ? colors.pillHoverFill : colors.pillFill).cgColor, on: layer, fade: fade)
        if let glassOpacity, !glassOnlyWhenEditing || field != nil {
            glassBackground.show(in: self, opacity: glassOpacity, dark: colors.isDark)
        } else {
            glassBackground.remove()
        }
    }

    /// Whether the pins go in this field (else in the grid over the favorites), for its width.
    private var pinsInField = true
    /// A WebKit page's service: the pins dim and say why (docs/protected-media.md).
    private var protectedMedia: String?
    /// Reader's button (#1202): the page has an article, or Reader shows.
    private var reader = ToolbarComposition.ReaderButton.none

    /// Arc's URL-bar accessories (ToolbarComposition.urlFieldAccessories): pinned extensions
    /// (while they leave the address room), Copy Link, then the Site Control Center's sliders,
    /// which show with no extension installed too (#226).
    private func refreshAccessories(animated: Bool) {
        // A Boost turned on or off changes the site controls button (#1769).
        if !watchingBoosts {
            // Once per field: a Boost turned on or off redraws the button (its first call is this one).
            watchingBoosts = true
            var first = true
            observeChanges(for: self, of: { _ in BoostStore.shared.boosts }) { field, _ in
                if first { first = false; return }
                field.refreshAccessories(animated: false)
            }
        }
        guard showAccessories, hasTab, field == nil, let m = model, let actions else {
            showAccessoryStrip(false, animated: animated)
            return
        }
        pinsInField = PinnedExtensionGrid.fitsInURLField(count: m.pinned.count, fieldWidth: bounds.width)
        let icons = Dictionary(m.pinned.map { ($0.0, $0.2) }, uniquingKeysWith: { a, _ in a })
        let items = ToolbarComposition.urlFieldAccessories(pinnedExtensions: m.pinned.map(\.0), fieldWidth: bounds.width, reader: reader)
        let previous = accessories
        // Reader and Site Control Center refresh the header from their actions. Keep the buttons attached
        // so their hover fill and release animation survive the refresh.
        accessories = (showsPeek ? PeekAddress.fieldAccessories(items) : items).compactMap { item in
            let existing = previous.first { old in
                if case .reader = item, case .reader = old.item { return true }
                return old.item == item
            }?.view
            let view: NSView
            switch item {
            case .pinnedExtension(let id):
                let b = existing as? ToolbarGlyphButton ?? ToolbarGlyphButton()
                // Arc's pinned extension buttons have no tooltip (#106), unless they can't run here.
                let state = ExtensionStore.shared.pinButton(id, protectedMedia: protectedMedia, help: "")
                b.configure(symbol: nil, image: icons[id] ?? nil, help: state.help,
                            enabled: state.enabled, width: 28, iconSize: 16, tint: colors.textSecondary)
                b.action = { actions.runExtension(id) }
                b.pinIdentity = { [weak self] in
                    guard let self, self.accessoryStrip.takesPointer else { return nil }
                    return .init(id: id, profile: self.pinsProfile)
                }
                b.menuProvider = { [weak self] in
                    ExtensionStore.shared.entries.first { $0.extensionID == id }.map {
                        ExtensionsMenu.actionMenu(for: $0, profile: self?.pinsProfile ?? "Default", open: { actions.openURL($0) })
                    }
                }
                view = b
            case .copyURL:
                let copy = glyphAccessory(existing, symbol: "link", size: 14, help: L10n.tr("Copy URL (⇧⌘C)"))
                // Arc confirms a click here in place as well as with the toast; ⇧⌘C only toasts (#361).
                copy.action = { [weak copy] in
                    actions.performAction("copyURL")
                    copy?.playCopyCheck(glyphSize: 14)
                }
                copy.active = m.active
                view = copy
            case .reader(let open):
                let tab = tabID
                let r = glyphAccessory(existing, symbol: open ? "doc.plaintext.fill" : "doc.plaintext", size: 14,
                                       help: open ? L10n.tr("Hide Reader (⌥⌘R)") : L10n.tr("Show Reader (⌥⌘R)"))
                r.action = { actions.toggleReader(tab) }
                r.active = m.active
                view = r
            case .extensions:
                // A Boost of the user's own on for the site: Arc's filled squircle and its sparks (#1769).
                let boosted = BoostSparks.lit(url: url, boosts: BoostStore.shared.boosts, isBuiltIn: BuiltInBoosts.isBuiltIn)
                let e = glyphAccessory(existing, symbol: boosted ? SidebarSymbols.siteControlsBoosted : SidebarSymbols.siteControls,
                                       size: CGFloat(SiteControlsGlyph.box), help: L10n.tr("Site Control Center"))
                e.action = { actions.showExtensionsMenu() }
                e.active = m.active
                let tint = boosted ? colors.monoGlyph : nil
                if e.tint != tint {
                    e.tint = tint
                    e.showSparks(boosted, color: colors.monoGlyph)
                }
                view = e
            default:
                return nil
            }
            return (item, view)
        }
        for (_, view) in previous where !accessories.contains(where: { $0.view === view }) { view.removeFromSuperview() }
        for (_, view) in accessories where view.superview == nil { accessoryStrip.addSubview(view) }
        needsLayout = true
        showAccessoryStrip(true, animated: animated)
    }

    private func glyphAccessory(_ existing: NSView?, symbol: String, size: CGFloat, help: String) -> SidebarGlyphButton {
        if let button = existing as? SidebarGlyphButton {
            button.colors = colors
            // A refresh should also leave the copy confirmation's in-flight symbol alone.
            if !button.showsSymbol(symbol) { button.setSymbol(symbol, iconSize: size, weight: accessoryWeight, help: help) }
            return button
        }
        let button = SidebarGlyphButton(symbol: symbol, size: 28, height: 28, iconSize: size, weight: accessoryWeight,
                                        help: help, colors: colors, hoverFade: .button) {}
        return button
    }

    private func removeAccessories() {
        accessories.forEach { $0.view.removeFromSuperview() }
        accessories.removeAll()
        needsLayout = true
    }

    /// Scenarios (#1748): the buttons "shown" (or fading in), "leaving" (fading out, the address still cut short for
    /// them) or "hidden", and whether the address is cut short.
    var debugReveal: String {
        let layer = accessoryStrip.layer
        let fading = layer?.animation(forKey: SidebarHoverFade.key) != nil
        let phase = (layer?.opacity ?? 1) > 0 ? "shown" : fading && !accessories.isEmpty ? "leaving" : "hidden"
        return "field=\(phase) masked=\(accessories.isEmpty ? 0 : 1)"
    }

    private func showAccessoryStrip(_ on: Bool, animated: Bool) {
        accessoryStrip.takesPointer = on
        guard let layer = accessoryStrip.layer else {
            if !on { removeAccessories() }
            return
        }
        let target: Float = on ? 1 : 0
        // A model refresh while it appears leaves the fade on the strip in place, and one while it leaves too: Arc's buttons
        // fade out over the address and only then does its mask come off (#1748). The header's update runs on any change
        // it watches, and one as the pointer left cut the buttons and the mask away in the same frame.
        if layer.opacity == target && (on || animated || layer.animation(forKey: SidebarHoverFade.key) != nil) { return }
        let shown = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: SidebarHoverFade.key)
        layer.opacity = target
        if animated, window != nil, !ReduceMotion.isOn, shown != target {
            if !on {
                CATransaction.setCompletionBlock { [weak self, weak layer] in
                    MainActor.assumeIsolated {
                        // A return to the sidebar may have reversed the fade.
                        if let layer, layer.opacity == 0, layer.animation(forKey: SidebarHoverFade.key) == nil {
                            self?.removeAccessories()
                        }
                    }
                }
            }
            layer.add(SidebarHoverFade.field.animation("opacity", from: shown, to: target), forKey: SidebarHoverFade.key)
        } else if !on {
            removeAccessories()
        }
        CATransaction.commit()
    }

    /// The accessories' hover fill is the sidebar's, not the toolbar's.
    override func layout() {
        super.layout()
        let corner = CraMetrics.roundness.radius(arc: Self.arcCorner, side: bounds.height)
        if layer?.cornerRadius != corner {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.cornerRadius = corner
            CATransaction.commit()
        }
        if let m = model, showAccessories, PinnedExtensionGrid.fitsInURLField(count: m.pinned.count, fieldWidth: bounds.width) != pinsInField {
            refreshAccessories(animated: false)
        }
        let h = bounds.height
        accessoryStrip.frame = bounds
        // Arc 1.171 (4 Nov): one every 28 pt, the last centred 19 pt in from the end.
        var right = bounds.width - 5
        for (_, v) in accessories.reversed() {
            right -= 28
            v.frame = NSRect(x: right, y: (h - 28) / 2, width: 28, height: 28)
            if let button = v as? ToolbarGlyphButton {
                button.cornerRadius = Self.accessoryCorner
            } else {
                v.layer?.cornerRadius = Self.accessoryCorner
            }
        }
        let x = textLeading
        let box = CGFloat(SidebarAddressField.glassBox), centre = CGFloat(SidebarAddressField.glassCentre)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.frame = backingAlignedRect(NSRect(x: centre - box / 2, y: (h - box) / 2, width: box, height: box), options: .alignAllEdgesNearest)
        glass.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        let lh = label.intrinsicContentSize.height
        let labelY = translateLine.isHidden ? (h - lh) / 2 : CGFloat(TranslateURLLine.addressBaseline) - label.firstBaselineOffsetFromTop
        label.frame = NSRect(x: x - SidebarText.inset, y: labelY, width: max(0, right - x) + 2 * SidebarText.inset, height: lh)
        // The lock's middle where the magnifier's is, on the address's line (#1737).
        let ls = lock.image?.size ?? .zero
        lock.frame = backingAlignedRect(NSRect(x: centre - ls.width / 2, y: label.frame.midY - ls.height / 2, width: ls.width, height: ls.height),
                                        options: .alignAllEdgesNearest)
        // The compass's middle there too, in a 24 pt box as the field's other buttons have.
        compass.frame = backingAlignedRect(NSRect(x: centre - 12, y: label.frame.midY - 12, width: 24, height: 24), options: .alignAllEdgesNearest)
        refreshFade(room: max(0, right - x))
        tip.frame = NSRect(x: 0, y: 0, width: right, height: h)
        field?.frame = label.frame
        if !translateLine.isHidden {
            let tw = min(translateLine.fittingWidth, max(0, right - x))
            translateLine.frame = NSRect(x: x, y: CGFloat(TranslateURLLine.lineBaseline) - translateLine.baselineFromTop, width: tw, height: 17)
        }
    }

    /// The fade over the end of an address too long for the field, from the text's left edge (#1489).
    private(set) var shownFade: ClosedRange<Double>?
    private let fadeMask = CAGradientLayer()
    /// Scenarios (#1489): "fade=<start>-<end> room=<room>", "fade=none room=<room>" when the address fits.
    var debugFade: String {
        layoutSubtreeIfNeeded()
        let room = max(0, label.frame.width - 2 * SidebarText.inset)
        let fmt = { (v: Double) in String(format: "%g", v) }
        return "fade=\(shownFade.map { "\(fmt($0.lowerBound))-\(fmt($0.upperBound))" } ?? "none") room=\(fmt(Double(room)))"
    }

    private func refreshFade(room: CGFloat) {
        let drawn = (label.stringValue as NSString).size(withAttributes: [.font: label.font ?? .systemFont(ofSize: 13)]).width
        shownFade = SidebarAddressField.fade(textWidth: Double(drawn), room: Double(room))
        guard let fade = shownFade, label.bounds.width > 0 else { label.layer?.mask = nil; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = label.bounds
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        let w = label.bounds.width, inset = SidebarText.inset
        fadeMask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor]
        fadeMask.locations = [0, NSNumber(value: Double((inset + CGFloat(fade.lowerBound)) / w)),
                              NSNumber(value: Double((inset + CGFloat(fade.upperBound)) / w)), 1]
        label.layer?.mask = fadeMask
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p), !onLock(p) else { return }
        click()
    }

    func debugSiteControlsPressTarget() -> (view: NSView, readout: () -> String)? {
        guard let button = accessoryStrip.subviews.compactMap({ $0 as? SidebarGlyphButton })
            .first(where: { $0.debugTip == L10n.tr("Site Control Center") }) else { return nil }
        return (button, { String(format: "button=%.2f", Double(button.layer?.transform.m11 ?? 1)) })
    }

    /// Scenarios (#1742): the glyph the site controls button draws and its size, "-" while it isn't shown.
    var debugSiteControlsGlyph: String {
        guard let i = shownItems.firstIndex(of: .extensions), i < accessories.count,
              let b = accessories[i].view as? SidebarGlyphButton else { return "-" }
        let size = b.subviews.compactMap { ($0 as? NSImageView)?.image?.size }.first ?? .zero
        return "\(b.debugSymbol) \(Int(size.width))x\(Int(size.height))" + b.debugSparks
    }

    var debugSiteControlsTip: String {
        guard let i = shownItems.firstIndex(of: .extensions), i < accessories.count,
              let b = accessories[i].view as? SidebarGlyphButton else { return "-" }
        return b.debugTip
    }

    /// A click before the address with the lock shown does nothing, as in Arc (#1737).
    private func onLock(_ p: NSPoint) -> Bool { !lock.isHidden && field == nil && p.x < textLeading - SidebarText.inset }

    /// Scenarios (#1737): the lock's middle, its size and colour, where the text starts, and what a click on the lock
    /// does; "lock=-" without one.
    func debugLock() -> String {
        layoutSubtreeIfNeeded()
        let fmt = { (v: CGFloat) in String(format: "%g", Double(v)) }
        guard !lock.isHidden else { return "lock=- textX=\(fmt(label.frame.minX + SidebarText.inset))" }
        let red = lock.contentTintColor == NSColor(DeveloperBarAddress.insecureRed)
        let middle = NSPoint(x: lock.frame.midX, y: lock.frame.midY)
        return "lock=\(fmt(lock.frame.midX)) mid=\(fmt(lock.frame.midY - label.frame.midY)) box=\(fmt(lock.frame.width))x\(fmt(lock.frame.height)) red=\(red ? 1 : 0) "
            + "textX=\(fmt(label.frame.minX + SidebarText.inset)) click=\(onLock(middle) ? "nothing" : "opens")"
    }

    /// Arc opens the command bar; with #344's option the address is edited where it is.
    func click() {
        switch SidebarAddressEdit.click(editInPlace: editInPlace, hasTab: hasTab) {
        case .editInPlace: beginEditing()
        case .commandBarEditURL: actions?.openAddressPanel(.editURL)
        case .commandBarNewTab: actions?.openAddressPanel(.newTab)
        }
    }

    var isEditing: Bool { field != nil }
    var editingText: String? { field?.stringValue }

    /// The full URL becomes editable where the host is drawn, all of it selected, as the
    /// developer bar's address does (ToolbarURLButton.beginEditing). The buttons step aside.
    func beginEditing() {
        guard field == nil, let window else { return }
        // Edited as read: a Cyrillic host in Cyrillic (#1148). Chromium encodes it again when it goes.
        let f = NSTextField(string: IDNDisplay.url(url))
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = label.font
        f.textColor = colors.textPrimary
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = self
        f.setAccessibilityLabel(L10n.tr("Address"))
        field = f
        editingTab = tabID
        label.isHidden = true
        tip.isHidden = true
        refreshAccessories(animated: false)
        refreshFill()
        layoutSubtreeIfNeeded()
        f.frame = label.frame
        addSubview(f)
        window.makeKey()
        window.makeFirstResponderTakingKeys(f)
        editorTint.apply(to: f, selection: [.backgroundColor: colors.textPrimary.withAlphaComponent(0.2), .foregroundColor: colors.textPrimary],
                         caret: colors.textPrimary)
        f.currentEditor()?.selectAll(nil)
        // A click into the page (its own window) ends the edit, like a click elsewhere in the sidebar.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endEditing(commit: false) }
        }
    }

    /// Return loads what was typed; Escape, or anything else that ends the edit, puts the address back.
    func endEditing(commit: Bool) {
        guard let f = field else { return }
        field = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        let text = f.stringValue
        editorTint.restore()
        if f.currentEditor() != nil { f.window?.makeFirstResponder(nil) }
        f.removeFromSuperview()
        label.isHidden = false
        tip.isHidden = false
        refreshAccessories(animated: false)
        refreshFill()
        if commit { onCommit(text) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): endEditing(commit: true)
        // A field editor reads Esc as complete: (word completion), ⌘. as cancelOperation:.
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)): endEditing(commit: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) { endEditing(commit: false) }

    /// Scenario hook (#344): type into the field being edited, then Return (or Escape).
    func debugType(_ text: String, commit: Bool) -> Bool {
        guard let f = field else { return false }
        f.stringValue = text
        endEditing(commit: commit)
        return true
    }

    /// Runs the shown button's own action, as a click on it would (scenario hook, #226).
    func debugPress(_ item: ToolbarComposition.Item) -> Bool {
        guard let i = shownItems.firstIndex(of: item) else { return false }
        switch accessories[i].view {
        case let b as SidebarGlyphButton: b.action()
        case let b as ToolbarGlyphButton:
            // A pinned extension's popup hangs from the button pressed, found under the pointer: here it's this one.
            MainWindowController.scenarioPressedButton = b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) }
            b.action()
            MainWindowController.scenarioPressedButton = nil
        default: return false
        }
        return true
    }
}

/// The accessories can still be fading out after the address stops offering their actions.
private final class SidebarAddressAccessoryStrip: NSView {
    var takesPointer = false
    override var isFlipped: Bool { true }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? SidebarGlyphButton)?.scalesOnPress = true
        (subview as? ToolbarGlyphButton)?.scalesOnPress = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard takesPointer, let hit = super.hitTest(point), hit !== self else { return nil }
        return hit
    }
}

/// The URL field's magnifier (#1400): Arc's short-handled magnifier (SidebarAddressField), stroked in the field's
/// tertiary ink. A layer, not a view, so a click on it is a click on the field.
private final class SidebarFieldGlass: CAShapeLayer {
    override init() {
        super.init()
        // SidebarAddressField measures from the top left, as the pill's flipped layer does.
        let side = CGFloat(SidebarAddressField.glassBox)
        path = ArcGlassImage.path(side: side)
        fillColor = nil
        lineWidth = ArcGlassImage.stroke(side: side)
        lineCap = .round
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { fatalError() }
}

/// The URL field's "Translation Available" line (#310): plain text, Arc's 80 % ink, underlined while
/// the pointer is on it (#942's screenshots), that opens Arc's translate popover. Arc's AX frame is
/// 122 × 17 pt, the width of the title in 12 pt.
final class TranslateLineButton: NSView {
    var action: () -> Void = {}
    private let label = NSTextField.sidebarLabel(size: 12)
    var ink = NSColor.labelColor { didSet { refresh() } }
    private var hovering = false { didSet { refresh() } }
    private var text = ""
    var title: String {
        get { text }
        set {
            text = newValue
            setAccessibilityLabel(newValue)
            refresh()
            needsLayout = true
        }
    }
    /// The text's baseline from the button's top.
    var baselineFromTop: CGFloat {
        let h = label.intrinsicContentSize.height
        return (17 - h) / 2 + label.firstBaselineOffsetFromTop
    }
    /// The title's own width (Arc's button is as wide as its text).
    var fittingWidth: CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: label.font ?? .systemFont(ofSize: 12)]).width) + 1
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func refresh() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        var attributes: [NSAttributedString.Key: Any] = [.font: label.font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: ink,
                                                         .paragraphStyle: paragraph]
        if TranslateURLLine.underlined(hovering: hovering) { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        label.attributedStringValue = NSAttributedString(string: text, attributes: attributes)
    }
    /// Scenario hook (#942): the line as hovered or not.
    func debugHover(_ on: Bool) -> Bool {
        hovering = on
        let shown = label.attributedStringValue
        return shown.length > 0 && shown.attribute(.underlineStyle, at: 0, effectiveRange: nil) != nil
    }

    override func layout() {
        super.layout()
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: -SidebarText.inset, y: (bounds.height - h) / 2, width: bounds.width + 2 * SidebarText.inset, height: h)
    }

    override func accessibilityPerformPress() -> Bool { action(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}

// MARK: - Dock

/// Bottom row like Arc's: the Library at the left, tiny space icons in the middle (inactive ones
/// dimmed, icon-less ones dots), "+" at the right. Arc 1.170 (SidebarDock, an NSCollectionView):
/// 34×32 pt cells side by side with no gap, so a press anywhere between two icons still lands on a
/// space. Widths and what each cell draws come from CraCore's SpaceDock.
final class SpaceDockView: NSView {
    static let cell = CGSize(width: 34, height: 32)
    /// The Library button at the dock's left end, a square this wide.
    static let librarySide: CGFloat = 32
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let library: LibraryButtonView
    private let plus: SidebarGlyphButton
    private let creationMenu = SidebarCreationMenuController()
    private var cells: [UUID: SpaceCellView] = [:]
    /// Holds the cells, in the dock's own coordinates, and cuts a row that overflows off before the buttons (#2429).
    private let row = SpaceDockRow()
    /// How far an overflowing row is scrolled (`SpaceDock.scroll`), and what it was last centred for.
    private var scrolled: CGFloat = 0
    private struct Centred: Equatable { let space: UUID?, count: Int, room: CGFloat }
    private var centred: Centred?
    private var order: [UUID] = []
    private var focused: UUID?
    private var incognito = false
    private var colors = SidebarColors()
    private var hovered: UUID? { didSet { if hovered != oldValue { hoverChanged() } } }
    /// The held space: where it was and is headed, the press, and how far it follows the pointer (dragX), which every
    /// layout pass keeps while it is held (#1764).
    private var reorder: (id: UUID, from: Int, to: Int, start: NSPoint, moved: Bool, dragX: CGFloat)?
    /// How often the held cell was taken out and added back to bring it in front (scenarios, #1764).
    private var frontMoves = 0
    private let observation = ObservationGate()
    /// The new space's item while Arc's Create a Space page is up; not a space of the store's.
    private static let pendingID = UUID()
    private var creating = false
    private static let all = NSHashTable<SpaceDockView>.weakObjects()

    /// Scenarios (cra://debug?buttonPress=, #1750): plus, library or space (the first Space's icon), and its press readout.
    func debugPressTarget(_ name: String) -> (view: NSView, readout: () -> String)? {
        switch name {
        case "plus": return (plus, { [plus] in plus.debugPressReadout })
        case "library": return (library, { [library] in library.debugPressReadout })
        case "space":
            guard let id = order.first, let cell = cells[id] else { return nil }
            return (cell, { [cell] in cell.debugPressFill })
        default: return nil
        }
    }

    /// Scenarios (cra://debug?spaceHeader=<label>): how many space icons the window's dock shows.
    static func debugIconCount(ui: SidebarUIState) -> Int? {
        all.allObjects.first { $0.ui === ui && $0.window != nil }.map { $0.order.count }
    }

    init(store: SidebarStore, ui: SidebarUIState, actions: SidebarActions) {
        self.store = store
        self.ui = ui
        self.actions = actions
        library = LibraryButtonView(ui: ui, actions: actions)
        // Arc 1.172.1: a 32 pt button (sidebarPlusButton) with no tooltip.
        plus = SidebarGlyphButton(symbol: "plus", size: 32, height: 32, iconSize: 14, help: "", colors: SidebarColors(), action: {})
        super.init(frame: .zero)
        Self.all.add(self)
        plus.hoverFade = .button
        roundSidebarButton(plus.layer)
        plus.setMenuOpen(false)
        plus.action = { [weak self] in self?.toggleCreationMenu() }
        addSubview(row)
        addSubview(library)
        addSubview(plus)
        ui.observeSpaceSwipe { [weak self] in self?.spaceSwipeChanged() }
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { creationMenu.close(animated: false) }
        super.viewWillMove(toWindow: newWindow)
    }

    /// The + menu's colours: Arc's menu takes the space's palette for the Mac's appearance, dark in Dark mode and light
    /// in Light (#822).
    private func creationMenuColors() -> SidebarCreationMenuColors {
        SidebarCreationMenuColors(ArcMenuTones(theme: store.focusedSpace(window: ui.windowID).theme.shown, dark: SystemAppearance.shared.isDark))
    }

    /// For scenarios (#822, #1971): the colours the + menu opens with, as sRGB hex.
    func debugCreationMenuColors() -> String {
        func hex(_ c: NSColor) -> String {
            let s = c.usingColorSpace(.sRGB) ?? c
            func byte(_ v: CGFloat) -> Int { min(255, max(0, Int(v * 255 + 0.5))) }
            return String(format: "#%02X%02X%02X", byte(s.redComponent), byte(s.greenComponent), byte(s.blueComponent))
        }
        let c = creationMenuColors()
        return "fill=\(hex(c.fill)) ink=\(hex(c.ink)) disabled=\(hex(c.disabled)) dark=\(SystemAppearance.shared.isDark ? 1 : 0)"
            + " shortcut=\(hex(c.shortcut))"
    }

    func debugOpenCreationMenu() { if !creationMenu.isOpen { toggleCreationMenu() } }
    var debugCreationMenuOpen: Bool { creationMenu.isOpen }
    /// Scenarios (#2279): where the open + menu hangs, in points: its left edge from the window's, its right edge from
    /// the window's right edge, and its tail's tip from the +'s centre.
    var debugCreationMenuGeometry: String { creationMenu.debugGeometry }

    private func toggleCreationMenu() {
        guard !store.isBlank(window: ui.windowID) else { return }
        ArcTooltipController.shared.dismiss()
        let selected = store.selectedTabID(window: ui.windowID)
        let url = selected.flatMap { store.item($0)?.tab?.url }.flatMap(URL.init(string:))
        let canBoost = ["http", "https"].contains(url?.scheme?.lowercased() ?? "") && url?.host != nil
        let canSplit = selected.map { store.paneTabIDs(for: $0).count < store.splitPaneLimit } ?? false
        // On Open folders on cards New Group, an empty group at the top of Today, with no folder glyph, as no group shows one.
        let cards = store.settings.folderCards
        let entries: [(String, String, SidebarCreationSymbol, Bool)] = [
            ("newSpace", L10n.tr("New Space"), .space, true),
            ("newFolder", L10n.lookup(TabGroupEdits.commandName("newFolder", name: L10n.key("New Folder"), cards: cards)), cards ? .group : .folder, true),
            ("newEasel", L10n.tr("New Easel"), .easel, true),
            ("newBoost", L10n.tr("New Boost"), .boost, canBoost),
            ("addSplitView", L10n.tr("New Split"), .split, canSplit),
            ("newTab", L10n.tr("New Tab"), .tab, true),
        ]
        let items = entries.map { id, title, symbol, enabled in
            SidebarCreationMenuItem(title: title, symbol: symbol, shortcut: KeyBindingRegistry.shared.action(id)?.primary?.display ?? "",
                                    enabled: enabled) { [actions] in actions.performAction(id) }
        }
        creationMenu.toggle(from: plus, items: items, colors: creationMenuColors()) { [weak plus] open in
            plus?.highlighted = open
            plus?.setMenuOpen(open)
        }
    }

    private func sync() {
        var spaces: [Space] = []
        var pending: SpaceCreationDraft?
        var agentTabs: Set<UUID> = []
        var agentNames: [UUID: String] = [:]
        var spaceFaces = false
        observation.track({
            // Settings ▸ AI ▸ Agents ▸ Mark in the sidebar ▸ Face on the space (Discussion #1123): a face on each space an agent
            // works in.
            spaceFaces = MCPServer.shared.sidebarMark == .spaceFace
            if spaceFaces {
                agentTabs = ui.agentTabIDs
                agentNames = ui.agentNames
            }
            colors = SidebarColors(ui.shownPalette(of: store.focusedSpace(window: ui.windowID)))
            incognito = store.window(ui.windowID).isIncognito
            let f = store.focusedSpaceID(window: ui.windowID)
            focused = f
            // Arc's single-space mode drops the lone space icon along with the header (Settings ▸ Tabs ▸ Space
            // header keeps them: they change space); incognito and Blank Windows show no space icons (Arc 1.172
            // keeps the + in a Blank Window).
            spaces = store.isStandalone(window: ui.windowID) || store.hidesSpaceIcons(f) ? [] : store.orderedSpaces
            pending = ui.spaceCreation
        }) { [weak self] in self?.sync() }
        library.colors = colors
        plus.colors = colors
        // Arc's dock while a space is being made: no Library or "+" button, and one more item at
        // the end for the new space, lit in place of the open one.
        creating = pending != nil
        library.isHidden = creating
        plus.isHidden = incognito || creating
        var ids = spaces.map(\.id)
        if creating {
            ids.append(Self.pendingID)
            focused = Self.pendingID
            hovered = nil
        }
        for (id, c) in cells where !ids.contains(id) {
            c.removeFromSuperview()
            cells[id] = nil
        }
        if let pending {
            let c = cells[Self.pendingID] ?? {
                let c = SpaceCellView(spaceID: Self.pendingID, store: store, ui: ui)
                cells[Self.pendingID] = c
                row.addSubview(c)
                return c
            }()
            // A dot until a theme is chosen, then the picked icon (SpaceCreationDraft.dockMark).
            // A picture is tinted as it will be once the space is made (SidebarStore.createSpace).
            c.show(icon: pending.themeChosen ? pending.icon : .none, title: L10n.tr("Create Space"),
                   tinted: pending.icon.image.map(SpaceIconImage.tintsByDefault) ?? false)
        }
        for s in spaces {
            let c = cells[s.id] ?? {
                let c = SpaceCellView(spaceID: s.id, store: store, ui: ui)
                cells[s.id] = c
                row.addSubview(c)
                return c
            }()
            c.show(icon: s.icon, title: s.title, tinted: s.tintsIconImage)
        }
        // The spaces an agent works in wear its face, its tip naming the agents and how many of the space's tabs.
        let withAgents = MCPAgentPresence.spacesWithAgents(agentTabs, spaceOf: { store.spaceID(ofItem: $0) })
        for s in spaces {
            let tabs = agentTabs.filter { store.spaceID(ofItem: $0) == s.id }
            let tip = withAgents.contains(s.id)
                ? MCPAgentPresence.spaceFaceTip(agents: tabs.compactMap { agentNames[$0] }, tabs: tabs.count, space: s.title) : nil
            cells[s.id]?.showAgent(tip)
        }
        order = ids
        refreshCells()
        needsLayout = true
    }

    /// What each cell draws and how wide, and whether the Library and "+" buttons show, for a scenario.
    var debugLine: String {
        let ws = cellWidths
        let drawn = order.enumerated().map { i, id in "\(cells[id]?.markLabel ?? "?")\(cells[id]?.agentLabel ?? "")@\(String(format: "%g", ws[i]))" }
        return "\(drawn.joined(separator: " ")) buttons=\(library.isHidden ? 0 : 1)\(plus.isHidden ? 0 : 1)"
    }

    /// Scenarios (cra://debug?hover=SpaceCellView,n): that space hovered as if the pointer were on
    /// it, until the pointer moves (#252: a squeezed dot takes the wide cell and shows its icon).
    func debugHover(_ cell: SpaceCellView?) {
        hovered = cells.first { $0.value === cell }?.key
        // The readout the space-dots-hover scenario checks: what each cell draws, at what width.
        let ws = cellWidths
        let drawn = order.enumerated().map { i, id in "\(cells[id]?.markLabel ?? "?")\(cells[id]?.agentLabel ?? "")@\(String(format: "%g", ws[i]))" }
        let order = order
        let place = { (id: UUID?) in id.flatMap { order.firstIndex(of: $0) }.map { "\($0 + 1)" } ?? "-" }
        CraLog.note("space dock: hovered \(place(hovered)), wide \(place(wide)): \(drawn.joined(separator: " "))")
    }

    /// A squeezed dock hands its wide cell to the hovered space (#252): the cells slide over
    /// Arc's ~0.2 s while the icons trade places.
    private func hoverChanged() {
        guard reorder == nil, !creating else { return refreshCells() }
        guard SpaceDock.isSqueezed(count: order.count, room: room, narrow: narrow) else { return refreshCells(animated: true) }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            refreshCells(animated: true)
            placeCells(animated: true)
        }
    }

    /// The space in a squeezed dock's wide cell: the hovered one, else the open one (#252). A
    /// pressed space keeps it, so the release still lands in its cell; a dragged one gives it back.
    private var wide: UUID? {
        SpaceDock.wide(open: focused, hovered: reorder.map { $0.moved ? nil : $0.id } ?? hovered)
    }

    private func refreshCells(animated: Bool = false, settleSwipe: Bool = false) {
        let squeezed = SpaceDock.isSqueezed(count: order.count, room: room, narrow: narrow)
        let wide = wide
        for (id, c) in cells {
            c.setState(selected: id == focused, hovered: hovered == id && reorder == nil, pressed: reorder?.id == id,
                       wide: id == wide, squeezed: squeezed, colors: colors, animated: animated)
            if settleSwipe { c.setSwipeInk(nil, settleVelocity: ui.spaceSettleVelocity) }
        }
        updateSwipeInk()
    }

    private func spaceSwipeChanged() {
        // endSpaceSwipe commits the new Space before sending the final offset and flushing the
        // page's settle to Core Animation. Commit the dock's ink in the same frame and let
        // it spring from the last held sample, so the outgoing icon never flashes lit again.
        if !ui.spaceSwipeTracking, !creating, ui.libraryPage == nil {
            let committed = store.focusedSpace(window: ui.windowID)
            if committed.id != focused, order.contains(committed.id) {
                focused = committed.id
                colors = SidebarColors(ui.shownPalette(of: committed))
                refreshCells(settleSwipe: true)
                needsLayout = true
                return
            }
        }
        updateSwipeInk()
    }

    /// Only the two participating glyphs change ink; their marks, widths and hit targets stay put.
    private func updateSwipeInk() {
        let index = focused.flatMap { order.firstIndex(of: $0) }
        let swipe = !creating && reorder == nil && ui.spaceSwipeTracking && ui.libraryPage == nil
            ? index.flatMap { SpaceDock.swipeInk(from: $0, count: order.count, offset: ui.spaceSwipe) } : nil
        for (i, id) in order.enumerated() {
            let ink = swipe.flatMap { swipe -> CGFloat? in
                if i == index { return 1 - swipe.progress }
                if i == swipe.neighbor { return swipe.progress }
                return nil
            }
            cells[id]?.setSwipeInk(ink)
        }
    }

    // Library reaches 8 pt from the sidebar edge. The space strip and + keep their 10 pt inset.
    private var strip: NSRect { bounds.insetBy(dx: 2, dy: 0) }

    /// The room between the Library and + buttons: 217 pt in a 300 pt sidebar.
    private var room: CGFloat { max(0, strip.width - 63) }

    /// Settings ▸ Tabs ▸ "Fit more in a narrow sidebar" (Discussions #988): icons in narrower cells before dots.
    private var narrow: Bool { SidebarDensitySetting.current.narrow }

    /// That setting changed: every dock lays its cells out again.
    static func densityChanged() {
        for d in all.allObjects { d.needsLayout = true }
    }

    /// Scenarios (cra://debug?spaceDock=<label>): what each cell of the window's dock draws, at what width.
    static func debugLine(ui: SidebarUIState) -> String? {
        all.allObjects.first { $0.ui === ui && $0.window != nil }.map(\.debugLine)
    }

    /// Scenarios (cra://debug?spaceDockFit=<label>): what a press on the Library's and the +'s middle lands on, and
    /// whether the row of spaces ends between them (#2429: a long row covered both).
    static func debugFit(ui: SidebarUIState) -> String? {
        guard let dock = all.allObjects.first(where: { $0.ui === ui && $0.window != nil }) else { return nil }
        func pressed(_ button: NSView) -> String {
            let p = dock.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: dock.superview)
            guard let hit = dock.hitTest(p) else { return "nothing" }
            return hit === button || hit.isDescendant(of: button) ? "itself" : "a space"
        }
        // Arc's room runs half a point under the +, whose glyph sits well inside.
        let shown = dock.shownRow
        let clear = shown.minX >= dock.library.frame.maxX - 0.01 && shown.maxX <= dock.plus.frame.minX + 0.51
        let ws = dock.cellWidths, xs = dock.cellXs
        let open = dock.focused.flatMap { dock.order.firstIndex(of: $0) }.map { i in
            "\(i + 1) \(xs[i] >= shown.minX - 0.01 && xs[i] + ws[i] <= shown.maxX + 0.01 ? "in view" : "cut off")"
        } ?? "none"
        return "\(dock.order.count) spaces, library \(pressed(dock.library)), plus \(pressed(dock.plus)), row \(clear ? "between them" : "over them")"
            + ", open \(open)"
    }

    /// Scenarios (cra://debug?spaceDockWheel=<dx>): a wheel of `dx` points over the row's middle, and who takes it.
    static func debugWheel(ui: SidebarUIState, dx: Int32) -> String? {
        guard let dock = all.allObjects.first(where: { $0.ui === ui && $0.window != nil }),
              let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return nil }
        let middle = dock.convert(NSPoint(x: dock.shownRow.midX, y: dock.bounds.midY), to: nil)
        guard scrollsRow(at: middle, in: dock.window) else { return "switches space" }
        let before = dock.scrolled
        dock.scrollWheel(with: event)
        return "scrolls the row from \(Int(before)) to \(Int(dock.scrolled))"
    }

    /// Scenarios (cra://debug?spaceDockPictures): each cell's mark and whether its picture shows, in the dock's order.
    static func debugPictures(ui: SidebarUIState) -> String? {
        all.allObjects.first { $0.ui === ui && $0.window != nil }.map { dock in
            dock.order.map { dock.cells[$0]?.pictureLabel ?? "?" }.joined(separator: ", ")
        }
    }

    /// Scenarios (cra://debug?spaceDockDrag=<cell>,<dx> | release): a press on that cell and a drag by dx points, as
    /// the mouse gives them, then the window laid out while the space is held, as the 1.0 crash came (#1764). Says
    /// whether the dragged cell is in front; "release" lets go.
    static func debugDrag(ui: SidebarUIState, _ arg: String) -> String? {
        guard let dock = all.allObjects.first(where: { $0.ui === ui && $0.window != nil }), let window = dock.window else { return nil }
        func send(_ type: NSEvent.EventType, _ p: NSPoint) {
            guard let e = NSEvent.mouseEvent(with: type, location: dock.convert(p, to: nil), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            switch type {
            case .leftMouseDown: dock.mouseDown(with: e)
            case .leftMouseDragged: dock.mouseDragged(with: e)
            default: dock.mouseUp(with: e)
            }
        }
        let y = dock.bounds.midY
        if arg == "release" {
            let x = dock.reorder.map { dock.cellXs[$0.from] + dock.cellWidths[$0.from] / 2 } ?? 0
            send(.leftMouseUp, NSPoint(x: x, y: y))
            return "released"
        }
        let parts = arg.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2, dock.cellXs.indices.contains(Int(parts[0])) else { return nil }
        let i = Int(parts[0]), x = dock.cellXs[i] + dock.cellWidths[i] / 2
        send(.leftMouseDown, NSPoint(x: x, y: y))
        for step in 1...4 { send(.leftMouseDragged, NSPoint(x: x + CGFloat(parts[1]) * CGFloat(step) / 4, y: y)) }
        let moves = dock.frontMoves
        for _ in 0..<3 { dock.needsLayout = true; window.layoutIfNeeded() }
        let front = dock.reorder.flatMap { dock.cells[$0.id] }.map { dock.row.subviews.last === $0 } ?? false
        // How far the held cell is from its own place once those passes ran: the drag's offset while it follows the
        // pointer, 0 when a pass put it back (#1764, macOS 27 lays the dock out after every drag step).
        let off = dock.reorder.flatMap { r in dock.cells[r.id].map { Int(($0.frame.minX - dock.cellXs[r.from]).rounded()) } } ?? 0
        return "held cell \(i), in front \(front), re-added \(dock.frontMoves - moves) times in 3 layout passes, \(off) pt from its place"
    }

    /// The dock's ink and any settle's starting opacity, in dock order, for scenarios.
    static func debugInk(ui: SidebarUIState) -> String? {
        guard let dock = all.allObjects.first(where: { $0.ui === ui && $0.window != nil }) else { return nil }
        return dock.order.compactMap { dock.cells[$0]?.debugInk }.joined(separator: " ")
    }

    /// SpaceDock's widths, Arc's: 34 pt each until the share drops under 22, then the open space
    /// (or the hovered one, #252) keeps 22 and the others split the rest, down to 8 pt each.
    private var cellWidths: [CGFloat] {
        if creating { return SpaceDock.widthsWhileCreating(count: order.count - 1, room: rowRoom) }
        return SpaceDock.widths(count: order.count, open: wide.flatMap { order.firstIndex(of: $0) }, room: room, narrow: narrow)
    }

    /// The room the row has: up to the buttons, or the whole strip while they are hidden for a new space.
    private var rowRoom: CGFloat { creating ? max(0, strip.width - 20) : room }

    /// Where the row can show. Only an overflowing one is cut off there.
    private var shownRow: NSRect {
        guard SpaceDock.overflows(cellWidths, room: rowRoom) else {
            let w = cellWidths.reduce(0, +)
            return NSRect(x: (bounds.width - w) / 2, y: 0, width: w, height: bounds.height)
        }
        return NSRect(x: (bounds.width - rowRoom) / 2, y: 0, width: rowRoom, height: bounds.height)
    }

    /// Left edges of the cells, in order: centred, or from the room's left end when the row overflows it.
    private var cellXs: [CGFloat] {
        let ws = cellWidths
        var x = SpaceDock.overflows(ws, room: rowRoom) ? (bounds.width - rowRoom) / 2 - scrolled : (bounds.width - ws.reduce(0, +)) / 2
        return ws.map { w in defer { x += w }; return x }
    }

    /// The width a dragged space moves by per cell (the cells other than the wide one).
    private var pitch: CGFloat { cellWidths.min() ?? Self.cell.width }

    override func layout() {
        super.layout()
        let h = bounds.height
        library.frame = NSRect(x: 0, y: (h - Self.librarySide) / 2, width: Self.librarySide, height: Self.librarySide)
        plus.frame = NSRect(x: strip.maxX - plus.size.width, y: (h - plus.size.height) / 2,
                            width: plus.size.width, height: plus.size.height)
        // A narrower sidebar can squeeze the dock into dots.
        refreshCells()
        placeCells(animated: false)
    }

    /// The dragged space follows the pointer; the ones it passes slide a cell the other way, like
    /// the gap Arc's collection view opens at the proposed drop index. Without a dragX, as from layout(), the held space
    /// stays where the drag last put it: macOS 27 lays the dock out after every drag step, and each pass put it back in
    /// its own place while the others slid around it (#1764).
    private func placeCells(animated: Bool, dragX: CGFloat? = nil) {
        let ws = cellWidths
        // Arc 1.178.2: a space opens in the middle of a row that overflows; hovering doesn't move the row (#2429).
        if reorder == nil {
            let open = creating ? Self.pendingID : focused, now = Centred(space: open, count: order.count, room: rowRoom)
            if now != centred, let i = open.flatMap({ order.firstIndex(of: $0) }) {
                scrolled = SpaceDock.scroll(centring: i, ws, room: rowRoom)
                centred = now
            }
            scrolled = SpaceDock.scroll(to: scrolled, ws, room: rowRoom)
        }
        row.place(in: bounds, cutTo: SpaceDock.overflows(ws, room: rowRoom) ? shownRow : nil)
        let xs = cellXs, step = pitch
        let dragX = dragX ?? reorder?.dragX ?? 0
        let y = (bounds.height - Self.cell.height) / 2
        for (i, id) in order.enumerated() {
            guard let c = cells[id] else { continue }
            var x = xs[i]
            if let r = reorder {
                if r.id == id { x += dragX } else if r.from < i && i <= r.to { x -= step } else if r.to <= i && i < r.from { x += step }
            }
            let f = NSRect(x: x, y: y, width: ws[i], height: Self.cell.height)
            if animated && reorder?.id != id { c.animator().frame = f } else { c.frame = f }
        }
        // The held space draws over the ones it passes. Only moved once: taking a subview out and adding it back asks
        // the window for another layout pass, so doing it on every layout() looped until AppKit threw (#1764).
        if let r = reorder, let c = cells[r.id], row.subviews.last !== c { c.removeFromSuperview(); row.addSubview(c); frontMoves += 1 }
    }

    private func index(at p: NSPoint) -> Int? {
        guard p.y >= 0, p.y <= bounds.height else { return nil }
        let ws = cellWidths
        // Only what shows takes the mouse: the buttons are never under a space that is cut off (#2429).
        if SpaceDock.overflows(ws, room: rowRoom), p.x < shownRow.minX || p.x >= shownRow.maxX { return nil }
        return cellXs.indices.first { p.x >= cellXs[$0] && p.x < cellXs[$0] + ws[$0] }
    }

    // Arc's dock items take the mouse themselves (SidebarDockItemView overrides mouseDown:/mouseUp:):
    // a press never moves the window, and every click counts.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if index(at: p) != nil { return self }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    private func point(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }

    /// Whether a sideways swipe or wheel at `point` of `window` scrolls a dock's row there instead of switching spaces:
    /// over a row that overflows, as in Arc (#2429).
    static func scrollsRow(at point: NSPoint, in window: NSWindow?) -> Bool {
        window != nil && all.allObjects.contains {
            $0.window === window && !$0.isHiddenOrHasHiddenAncestor && !$0.creating
                && SpaceDock.overflows($0.cellWidths, room: $0.rowRoom) && $0.shownRow.contains($0.convert(point, from: nil))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard reorder == nil, !creating, SpaceDock.overflows(cellWidths, room: rowRoom),
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return super.scrollWheel(with: event) }
        // The row moves under the pointer, so no space is hovered until the pointer moves again, as in Arc.
        mouseExited(with: event)
        scrolled = SpaceDock.scroll(to: scrolled - event.scrollingDeltaX, cellWidths, room: rowRoom)
        placeCells(animated: false)
    }

    override func mouseMoved(with event: NSEvent) {
        guard reorder == nil else { return }
        let i = index(at: point(event))
        hovered = i.map { order[$0] }
        // The new cell first: its tip replaces the shown one in place. Leaving the old cell first
        // faded that tip out while the new one popped in, two tips for 60 ms (#152).
        if let i, let c = cells[order[i]] { ArcTooltipController.shared.mouseMoved(in: c) }
        for (j, id) in order.enumerated() where j != i { if let c = cells[id] { ArcTooltipController.shared.mouseExited(c) } }
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        if reorder == nil { hovered = nil }
        for c in cells.values { ArcTooltipController.shared.mouseExited(c) }
        ui.downloadsPointerLeftDock()
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        guard let i = index(at: p) else { return }
        // While a space is being made nothing is dragged: a click on a space leaves the page for it.
        if creating {
            guard order[i] != Self.pendingID else { return }
            actions.leaveSpaceCreation()
            store.focusSpace(order[i], window: ui.windowID)
            return
        }
        reorder = (order[i], i, i, p, false, 0)
        refreshCells()
    }

    override func mouseDragged(with event: NSEvent) {
        guard var r = reorder else { return }
        let p = point(event)
        let dx = p.x - r.start.x
        if !r.moved && abs(dx) < 3 && abs(p.y - r.start.y) < 3 { return }
        let started = !r.moved
        r.moved = true
        let w = pitch
        let clamped = min(max(dx, -CGFloat(r.from) * w), CGFloat(order.count - 1 - r.from) * w)
        let to = min(max(r.from + Int((clamped / w).rounded()), 0), order.count - 1)
        let changed = to != r.to
        r.to = to
        r.dragX = clamped
        reorder = r
        // A drag gives a squeezed dock's wide cell back to the open space (#252).
        if started { refreshCells() }
        if changed {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                placeCells(animated: true, dragX: clamped)
            }
        } else {
            placeCells(animated: false, dragX: clamped)
        }
    }

    /// A release inside the pressed cell that didn't move the space switches to it, so a shaky
    /// click still counts; a moved space slides into its cell and the order is saved.
    override func mouseUp(with event: NSEvent) {
        guard let r = reorder else { return }
        let p = point(event)
        guard r.to != r.from else {
            reorder = nil
            if index(at: p) == r.from { store.focusSpace(r.id, window: ui.windowID) }
            hovered = index(at: p).map { order[$0] }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                placeCells(animated: true)
            }
            refreshCells()
            return
        }
        // `moveSpace` indexes the full space order; land next to the space now in that cell.
        let target = store.spaceOrder.firstIndex(of: order[r.to]) ?? r.to
        // Worked out first: pitch reads reorder, which can't be read while it is being written.
        let landing = CGFloat(r.to - r.from) * pitch
        reorder?.dragX = landing
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            placeCells(animated: true, dragX: CGFloat(r.to - r.from) * pitch)
            cells[r.id]?.animator().frame.origin.x = (cellXs.first ?? 0) + CGFloat(r.to) * pitch
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reorder = nil
                self.store.moveSpace(r.id, to: target)
                self.refreshCells()
            }
        }
    }

    /// Arc 1.172.2: the header's whole space menu, for the space whose icon was clicked (#339).
    /// Change Space Icon… points its popover down at that icon.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard !creating, let i = index(at: point(event)), let cell = cells[order[i]] else { return nil }
        return SpaceMenu.make(spaceID: order[i], store: store, ui: ui, actions: actions, anchor: cell, from: .dock)
    }
}

/// The dock's cells. Its bounds follow its frame, so a cell's place is the same as in the dock itself, and a row that
/// overflows is cut off at the frame's edges (#2429).
final class SpaceDockRow: NSView {
    override var isFlipped: Bool { true }
    /// The dock takes the mouse for its cells.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in dock: NSRect, cutTo shown: NSRect?) {
        wantsLayer = true
        layer?.masksToBounds = shown != nil
        let r = shown ?? dock
        if frame != r { frame = r }
        if bounds.origin != r.origin { setBoundsOrigin(r.origin) }
    }
}

/// One space in the dock: its emoji or symbol, dimmed and desaturated unless selected, hovered or
/// pressed, or Arc's dot: for a space with no icon, and for every space but the one in the wide
/// cell when the dock is squeezed (#252): the open space, or the hovered one while there is one.
/// A tab dragged onto it moves there; held over it, Arc switches to that
/// space so the tab can be carried into its list.
final class SpaceCellView: NSView, ArcTooltipTarget {
    private let spaceID: UUID
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let emoji = EmojiLabel.sidebar(size: 13)
    private let emojiHolder = NSView()
    /// An Icon-tab glyph (Space.symbol) in the emoji's place.
    private let symbol = NSImageView()
    private var symbolName: String?
    /// A picture the user chose (Space.iconImage) in the emoji's place. It sits in `emojiHolder`, so
    /// it gets the same dimming and desaturation as an emoji while the cell isn't lit, and shows in
    /// its own colours while it is.
    private let picture = NSImageView()
    /// What `picture` shows: a picture and whether it's drawn in the ink. nil while it shows none.
    private struct ShownPicture: Equatable { let data: Data; let tinted: Bool }
    private var shownPicture: ShownPicture?
    /// The picture is drawn as a template in the ink (Space.iconImageTinted).
    private var pictureTinted = false
    /// Arc's dot, outside `emojiHolder` so its own ink sets how faint it is.
    private let dot = CALayer()
    private var icon = SpaceIcon.none
    private var mark = SpaceDockMark.dot(diameter: SpaceDock.dotDiameter)
    /// What the cell shows for cra://debug?spaceDockPictures: its mark, then " picture" while the picture shows and
    /// " tinted" when it's drawn in the ink.
    var pictureLabel: String {
        markLabel + (picture.superview != nil && !picture.isHidden ? " picture" + (picture.image?.isTemplate == true ? " tinted" : "") : "")
    }

    /// What the cell draws, for the dock's debug readout: the emoji, the symbol's name or `dot8`.
    var markLabel: String {
        switch mark {
        case .emoji(let e): return e
        // Arc's Ionicons glyph drawn for its stand-in (#944): "globe.americas.fill=planet".
        case .symbol(let s): return ArcSpaceIcon.ionicon(forSymbol: s).map { "\(s)=\(symbol.image?.accessibilityDescription == $0 ? $0 : "missing")" } ?? s
        case .image: return "image"
        case .dot(let d): return "dot\(Int(d))"
        }
    }
    private var title = ""
    /// Mark in the sidebar ▸ Face on the space (Discussion #1123): an agent works in one of the space's tabs; the tip
    /// says who and in how many.
    private var agentTip: String?
    private var agentFace: AgentFaceView?
    /// Scenarios (cra://debug?spaceDock): " agent" on a cell that wears the face.
    var agentLabel: String { agentTip == nil ? "" : "+agent" }
    private var selected = false
    private var colors = SidebarColors()
    private var targeted = false { didSet { if targeted != oldValue { refreshFill() } } }
    private var lit = false
    private var pressFill: SidebarPressFill!
    private var swipeInk: CGFloat?
    private static let inkSettleKey = "inkSettle"
    private static let inkFilterName = "spaceInk"

    init(spaceID: UUID, store: SidebarStore, ui: SidebarUIState) {
        self.spaceID = spaceID
        self.store = store
        self.ui = ui
        super.init(frame: .zero)
        wantsLayer = true
        roundSidebarButton(layer)
        pressFill = SidebarPressFill(in: self)
        emojiHolder.wantsLayer = true
        emojiHolder.layerUsesCoreImageFilters = true
        emoji.alignment = .center
        emojiHolder.addSubview(emoji)
        addSubview(emojiHolder)
        dot.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull(), "cornerRadius": NSNull()]
        layer?.addSublayer(dot)
        registerForDraggedTypes([.craSidebarItem])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(icon: SpaceIcon, title: String, tinted: Bool) {
        pictureTinted = tinted
        self.icon = icon
        self.title = title
        setAccessibilityLabel(title)
        needsLayout = true
    }

    /// `squeezed`: the dock is too narrow for icons, so every space but the one in the `wide` cell
    /// is a dot. `animated`: the hovered space took the wide cell, so the icon and dot cross-fade
    /// as the cells slide.
    func setState(selected: Bool, hovered: Bool, pressed: Bool, wide: Bool, squeezed: Bool, colors: SidebarColors,
                  animated: Bool = false) {
        self.selected = selected
        self.colors = colors
        lit = SpaceDock.isLit(isOpen: selected, hovered: hovered, pressed: pressed, isWide: wide, squeezed: squeezed)
        let mark = SpaceDock.mark(for: icon, isOpen: wide, squeezed: squeezed)
        if mark != self.mark {
            self.mark = mark
            needsLayout = true
            if animated && squeezed {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.2
                layer?.add(fade, forKey: "mark")
            }
        }
        switch mark {
        case .emoji(let e):
            emoji.stringValue = e
            showSymbol(nil)
            showPicture(nil)
        case .symbol(let name):
            emoji.stringValue = ""
            showSymbol(name)
            showPicture(nil)
        case .image(let data):
            emoji.stringValue = ""
            showSymbol(nil)
            showPicture(data)
        case .dot:
            emoji.stringValue = ""
            showSymbol(nil)
            showPicture(nil)
        }
        emojiHolder.isHidden = { if case .dot = mark { return true } else { return false } }()
        dot.isHidden = !emojiHolder.isHidden
        symbol.contentTintColor = colors.textPrimary
        // A tinted picture takes the symbol's ink (Space.iconImageTinted).
        picture.contentTintColor = colors.textPrimary
        let fade: SidebarHoverFade? = animated && !squeezed && window != nil && swipeInk == nil && !ReduceMotion.isOn ? .space : nil
        refreshInk(fade: fade)
        // Arc fills a hovered cell only when the dock has room; a squeezed one shows the icon instead.
        refreshFill(pressed || (hovered && !squeezed), fade: fade)
        pressFill.press(pressed && !squeezed, animated: window != nil, scaling: layer)
    }

    func setSwipeInk(_ ink: CGFloat?, settleVelocity: Double? = nil) {
        guard swipeInk != ink else { return }
        let target = ink ?? (lit ? 1 : 0)
        let delta = (swipeInk ?? target) - target
        swipeInk = ink
        refreshInk(immediate: true, settle: delta == 0 ? nil : settleVelocity.map { (delta, $0) })
    }

    private func refreshInk(immediate: Bool = false, settle: (delta: CGFloat, velocity: Double)? = nil, fade: SidebarHoverFade? = nil) {
        let ink = swipeInk ?? (lit ? 1 : 0)
        let layer = emojiHolder.layer
        if emojiHolder.isHidden {
            layer?.removeAnimation(forKey: Self.inkSettleKey)
            layer?.removeAnimation(forKey: SidebarHoverFade.key)
            if immediate { dot.removeAnimation(forKey: SidebarHoverFade.key) }
            let dim = SpaceDock.dotAlpha(dark: colors.isDark, lit: false)
            let full = SpaceDock.dotAlpha(dark: colors.isDark, lit: true)
            let fill = (colors.isDark ? NSColor.white : NSColor.black)
                .withAlphaComponent(dim + (full - dim) * ink).cgColor
            SidebarHoverFade.fill(fill, on: dot, fade: fade)
        } else {
            let opacity = 0.45 + 0.55 * ink
            // A queued refresh with the same destination lets the hover or swipe finish.
            if !immediate, emojiHolder.alphaValue == opacity,
               layer?.animation(forKey: Self.inkSettleKey) != nil || layer?.animation(forKey: SidebarHoverFade.key) != nil { return }
            let shown = fade == nil ? opacity : (layer?.presentation().map { CGFloat($0.opacity) } ?? emojiHolder.alphaValue)
            let hoverFade = shown != opacity ? fade : nil
            let disablesActions = immediate || hoverFade != nil
            if disablesActions {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
            }
            layer?.removeAnimation(forKey: Self.inkSettleKey)
            layer?.removeAnimation(forKey: SidebarHoverFade.key)
            emojiHolder.alphaValue = opacity
            let filter = ink == 1 && settle == nil && hoverFade == nil ? nil
                : CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: 0.2 + 0.8 * ink])
            filter?.name = Self.inkFilterName
            layer?.filters = filter.map { [$0] }
            if let layer, let settle {
                settleInk(on: layer, by: settle.delta, velocity: settle.velocity)
            } else if let layer, let hoverFade {
                let shownInk = min(1, max(0, (shown - 0.45) / 0.55))
                let alpha = hoverFade.animation("opacity", from: shown, to: opacity)
                let saturation = hoverFade.animation("filters.\(Self.inkFilterName).\(kCIInputSaturationKey)",
                                                     from: 0.2 + 0.8 * shownInk, to: 0.2 + 0.8 * ink)
                animateInk(alpha, saturation: saturation, on: layer, key: SidebarHoverFade.key)
            }
            if disablesActions { CATransaction.commit() }
        }
    }

    private func settleInk(on layer: CALayer, by delta: CGFloat, velocity: Double) {
        let opacity = SpacePagerView.settleSpring(from: 0.55 * delta, velocity: velocity)
        opacity.keyPath = "opacity"
        let saturation = SpacePagerView.settleSpring(from: 0.8 * delta, velocity: velocity)
        saturation.keyPath = "filters.\(Self.inkFilterName).\(kCIInputSaturationKey)"
        animateInk(opacity, saturation: saturation, on: layer, key: Self.inkSettleKey)
    }

    private func animateInk(_ opacity: CABasicAnimation, saturation: CABasicAnimation, on layer: CALayer, key: String) {
        let group = CAAnimationGroup()
        group.animations = [opacity, saturation]
        group.duration = opacity.duration
        CATransaction.setCompletionBlock { [weak layer] in
            MainActor.assumeIsolated {
                // Drop the identity filter once neither motion needs it.
                if let layer, layer.animation(forKey: Self.inkSettleKey) == nil,
                   layer.animation(forKey: SidebarHoverFade.key) == nil, layer.opacity == 1 { layer.filters = nil }
            }
        }
        layer.add(group, forKey: key)
    }

    /// Scenarios (cra://debug?buttonPress=space, #1750): the fill's scale.
    var debugPressFill: String { "fill=\(pressFill.debugScale) nudge=+0.0" }

    var debugInk: String {
        if emojiHolder.isHidden {
            return String(format: "dot=%.3f", dot.backgroundColor?.alpha ?? 0)
        }
        let layer = emojiHolder.layer
        let saturation = layer?.filters?.first
            .flatMap { ($0 as? CIFilter)?.value(forKey: kCIInputSaturationKey) as? NSNumber }?.doubleValue ?? 1
        let ink = String(format: "icon=%.3f/%.3f", emojiHolder.alphaValue, saturation)
        if let settle = layer?.animation(forKey: Self.inkSettleKey) as? CAAnimationGroup,
           let delta = (settle.animations?.first as? CABasicAnimation)?.fromValue as? NSNumber {
            return ink + String(format: " from=%.3f", Double(emojiHolder.alphaValue) + delta.doubleValue)
        }
        return ink
    }

    private func showSymbol(_ name: String?) {
        guard symbolName != name else { return }
        symbolName = name
        // Arc's planet, pizza, skull and shapes come from Ionicons (#944); an SF Symbol takes the view's configuration.
        symbol.image = name.flatMap { IoniconSpaceGlyph.image(forSymbol: $0, pointSize: 11) ?? NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbol.isHidden = name == nil
        // Down to fit a narrow sidebar's cell (#988); Arc's cells are wider than any icon, so it draws as is there.
        if symbol.superview == nil { symbol.imageScaling = .scaleProportionallyDown; emojiHolder.addSubview(symbol) }
    }

    private func showPicture(_ data: Data?) {
        // The picture and its tint are one thing drawn: either changing draws it again.
        let shown = data.map { ShownPicture(data: $0, tinted: pictureTinted) }
        guard shownPicture != shown else { return }
        shownPicture = shown
        picture.image = shown.flatMap { SpaceIconImage.image($0.data, points: 16, template: $0.tinted) }
        picture.isHidden = data == nil
        if picture.superview == nil { picture.imageScaling = .scaleProportionallyDown; emojiHolder.addSubview(picture) }
    }

    /// Arc's hovered/pressed cell on a dark space: white at ~7.8%, 6 pt corners.
    private func refreshFill(_ on: Bool? = nil, fade: SidebarHoverFade? = nil) {
        let fill = colors.isDark ? NSColor.white.withAlphaComponent(0.078) : NSColor.black.withAlphaComponent(0.05)
        let show = targeted || (on ?? (lit && !selected))
        SidebarHoverFade.fill((show ? fill : .clear).cgColor, on: pressFill.layer, fade: fade)
    }

    override func layout() {
        super.layout()
        pressFill.place(in: bounds, corner: 6)
        emojiHolder.frame = bounds
        // Arc's icon shows only in a cell of 22 pt or more (squeezed cells are dots), so it keeps its 13 pt there. A
        // narrow sidebar's dock (#988) keeps icons in narrower cells, drawn smaller, the emoji let out past the cell's
        // edges so the label doesn't clip its ink.
        let size = SpaceDock.iconSize(cellWidth: bounds.width)
        if emoji.font?.pointSize != size { emoji.font = .systemFont(ofSize: size) }
        let h = emoji.intrinsicContentSize.height
        let out: CGFloat = bounds.width < SpaceDock.openCellWidth ? 2 : 0
        emoji.frame = emoji.frameHoldingInk(NSRect(x: -out, y: (bounds.height - h) / 2, width: bounds.width + 2 * out, height: h))
        symbol.frame = bounds
        picture.frame = bounds
        symbol.symbolConfiguration = .init(pointSize: size - 2, weight: .medium)
        if case .dot(let d) = mark {
            dot.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        // The agent's face on the space's icon, at its top right (Face on the space).
        if let face = agentFace, !face.isHidden {
            let side = face.frame.width > 0 ? face.frame.width : 12
            face.frame = NSRect(x: bounds.maxX - side + 2, y: bounds.maxY - side + 2, width: side, height: side)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        store.focusSpace(spaceID, window: ui.windowID)
        return true
    }

    private func draggedID(_ info: NSDraggingInfo) -> UUID? {
        guard let data = info.draggingPasteboard.data(forType: .craSidebarItem),
              let d = try? JSONDecoder().decode(SidebarDragItem.self, from: data) else { return nil }
        return d.id
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedID(sender) != nil else { return [] }
        targeted = true
        if !selected {
            let id = spaceID
            // Arc's wait, not half a second (SpaceDock.dragSwitchDelay, #2320 item 24).
            DispatchQueue.main.asyncAfter(deadline: .now() + SpaceDock.dragSwitchDelay) { [weak self] in
                guard let self, self.targeted else { return }
                self.store.focusSpace(id, window: self.ui.windowID)
            }
        }
        return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedID(sender) == nil ? [] : (sender.draggingSourceOperationMask.contains(.move) ? .move : .copy)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { targeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { targeted = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        targeted = false
        guard let id = draggedID(sender) else { return false }
        // A picked tab takes the other picks along, as a drop in the list does.
        let ids = ui.group(for: id, in: store)
        ProfileMoveDialog.ask(ids, toSpace: spaceID, in: store, over: window) { [store, ui, spaceID] in
            store.moveTabs(ids, toSpace: spaceID)
            if store.focusedSpaceID(window: ui.windowID) != spaceID { ui.clearPicks() }
        }
        return true
    }

    // Arc's tip: the space's name, its profile in a pill, then Go to Space N's keys for the
    // space's place in the order (⌃1–⌃9, the user's own if rebound; none past the ninth).
    var text: String { agentTip ?? title }

    func showAgent(_ tip: String?) {
        guard tip != agentTip else { return }
        agentTip = tip
        if tip != nil, agentFace == nil {
            let face = AgentFaceView(side: 8, ownsPointer: false)
            addSubview(face)
            agentFace = face
        }
        agentFace?.isHidden = tip == nil
        if tip != nil { agentFace?.show(fill: colors.textPrimary) }
        needsLayout = true
    }
    var keys: [String] {
        guard let i = store.spaceOrder.firstIndex(of: spaceID), i < 9 else { return [] }
        return KeyBindingRegistry.shared.action("space\(i + 1)")?.primary?.caps ?? []
    }
    var badge: String? { store.profileName(store.space(spaceID)?.profileID) }
    // Arc 1.171: ~0.62 s after the pointer stops (two 120 Hz recordings, 3 Nov 2026), sooner
    // than a control's tip. Cra's panel takes ~0.07 s more to reach the screen.
    var idleDelay: TimeInterval { 0.55 }
    var placement: ArcTooltipPlacement { .above }
    var followsCursor: Bool { false }
    var subtitle: String? { nil }
    var optionText: String? { nil }
    var onShow: (() -> Void)? { nil }
    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }
}

/// Arc's Library button (LibraryGlyphView: a box with a star, a dot and a triangle that move while the
/// pointer is on it, #608) and, over it, the latest download's "bin" (DownloadsUI.DownloadToLibrary):
/// the file's thumbnail, 32 pt with 8 pt corners, up and to the right of the glyph. It drops in from 6 pt above, overshoots 12 pt
/// below and settles (Arc 1.170 at 60 fps), moves into the open list, and is faint while the window is in the background. While its download runs,
/// Arc's progress badge stands there instead of the file (#1172), and a click anywhere opens Library ▸ Downloads.
final class LibraryButtonView: NSView {
    private let ui: SidebarUIState
    private let actions: SidebarActions
    private let glyph = LibraryGlyphView()
    private let tip: ArcTooltipAnchorView
    private let bin = NSView()
    private let binImage = CALayer()
    private let binTip: ArcTooltipAnchorView
    /// Arc's ring in the bin's place while downloads run (#272, #1172).
    private let badge = DownloadProgressBadgeView()
    private var shownDownload: UInt32?
    private var hovering = false { didSet { if hovering != oldValue { glyph.setHovered(hovering); refresh(hoverChanged: true) } } }
    var colors = SidebarColors() { didSet { if colors != oldValue { glyph.dark = colors.isDark; refresh() } } }
    private var pressFill: SidebarPressFill!
    static let binOffset = CGSize(width: 9, height: -12)
    /// The download bin's frame, for Tidy Downloads' card to point at.
    var binFrame: NSRect { bin.frame }

    init(ui: SidebarUIState, actions: SidebarActions) {
        self.ui = ui
        self.actions = actions
        tip = ArcTooltipAnchorView(frame: .zero)
        binTip = ArcTooltipAnchorView(frame: .zero)
        super.init(frame: .zero)
        wantsLayer = true
        // The hover fill under the glyph, on its own layer so a press shrinks it (#1750). Rounding the button itself
        // would clip the overhanging thumbnail.
        pressFill = SidebarPressFill(in: self)
        glyph.wantsLayer = true
        addSubview(glyph)
        (tip.text, tip.keys) = TooltipShortcut.split(L10n.tr("View Library (⇧⌘L)"))
        tip.placement = .trailing
        addSubview(tip)
        bin.wantsLayer = true
        binImage.cornerRadius = 8
        binImage.cornerCurve = .continuous
        binImage.masksToBounds = true
        binImage.contentsGravity = .resizeAspectFill
        bin.layer?.addSublayer(binImage)
        bin.addSubview(binTip)
        bin.addSubview(badge)
        bin.isHidden = true
        addSubview(bin)
        ui.libraryAnchor = self
        observe()
        observeProgress()
    }

    private struct Progress: Equatable {
        var running: Double?
        var bin: UInt32?
    }

    /// The badge follows every running download together; when the last one ends it goes, as Arc's
    /// does, with no check for a finished file (#1747).
    private func observeProgress() {
        observeChanges(for: self, of: {
            Progress(running: DownloadHistory.shared.progress(incognito: $0.ui.isIncognito), bin: $0.ui.recentDownload?.id)
        }) { button, p in
            let finished = p.bin.map { id in !DownloadHistory.shared.live.contains { $0.id == id } } ?? false
            button.badge.show(progress: p.bin == nil ? nil : p.running, finished: finished)
            button.showFile(DownloadBin.showsFile(running: p.bin != nil && p.running != nil))
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The downloads list was open at the last look: the download on the button is in it (#1747).
    private var listOpen = false

    private func observe() {
        let (download, active, open) = withObservationTracking { (ui.recentDownload, ui.appActive, ui.downloadsListOpen) } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        // The hover area takes the bin in once it has a file (#1718): new each time the bin comes, goes or gets one.
        defer { if window != nil { updateTrackingAreas() } }
        let closed = listOpen && !open
        listOpen = open
        guard let download else {
            if !bin.isHidden, bin.alphaValue > 0, binImage.opacity > 0, window != nil { tuck() }
            bin.isHidden = true
            shownDownload = nil
            return
        }
        let running = DownloadHistory.shared.live.contains { $0.id == download.id && $0.running }
        let listed = DownloadHistory.shared.recent(incognito: ui.isIncognito).contains { row in
            switch row {
            case .live(let l): l.id == download.id
            case .finished(let e): !download.path.isEmpty && e.path == download.path
            }
        }
        // Seen in the list, a download that ended doesn't come back to the button, as in Arc; a running one does.
        if closed, listed, !DownloadsTrayMotion.returnsToButton(running: running) {
            bin.isHidden = true
            shownDownload = nil
            DownloadHistory.shared.cancelBin(window: ui.windowID)
            ui.recentDownload = nil
            return
        }
        bin.isHidden = false
        binImage.contents = download.image
        // In the open list instead of here, it keeps its hover and clicks: the pointer may rest on it.
        bin.alphaValue = open && listed ? 0 : active ? 1 : 0.4
        if closed, listed, !ReduceMotion.isOn, let layer = bin.layer {
            // Until its row has brought it back.
            let wait = CABasicAnimation(keyPath: "opacity")
            (wait.fromValue, wait.toValue) = (0, 0)
            wait.duration = DownloadsTrayMotion.closeDuration
            layer.add(wait, forKey: "return")
        }
        binTip.text = (download.path as NSString).lastPathComponent
        if shownDownload != download.id {
            shownDownload = download.id
            if !(open && listed) { drop() }
        }
    }

    /// The download falls onto the glyph and takes it down with it (DownloadLanding, #1747).
    private func drop() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = bin.alphaValue
        fade.duration = DownloadLanding.fade
        bin.layer?.add(fade, forKey: "fade")
        motion = "faded in"
        guard !ReduceMotion.isOn else { return }
        // y grows downwards on screen where the button's layer is flipped.
        let down: CGFloat = layer?.contentsAreFlipped() == true ? 1 : -1
        for (view, offsets) in [(bin, DownloadLanding.offsets), (glyph as NSView, DownloadLanding.glyphOffsets)] {
            let y = CAKeyframeAnimation(keyPath: "transform.translation.y")
            y.values = offsets.map { NSNumber(value: Double($0 * down)) }
            y.keyTimes = DownloadLanding.times.map { NSNumber(value: $0) }
            y.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear),
                                 CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            y.duration = DownloadLanding.duration
            view.layer?.add(y, forKey: "drop")
        }
        motion = "landed glyph=\(glyph.layer?.animation(forKey: "drop") == nil ? "still" : "down with it")"
    }

    /// The file turns into the glyph, which swells and settles (DownloadTuck, #1747).
    private func tuck() {
        guard let host = layer, !ReduceMotion.isOn else { motion = "gone"; return }
        let file = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        file.contents = binImage.contents
        file.contentsGravity = binImage.contentsGravity
        file.contentsScale = binImage.contentsScale
        (file.cornerRadius, file.cornerCurve, file.masksToBounds) = (binImage.cornerRadius, .continuous, true)
        file.frame = bin.frame
        file.opacity = 0
        host.addSublayer(file)
        CATransaction.commit()
        let turn = CGFloat(DownloadTuck.turn) * .pi / 180 * (host.contentsAreFlipped() ? -1 : 1)
        func ease(_ keyPath: String, _ from: Any, _ to: Any) -> CABasicAnimation {
            let a = CABasicAnimation(keyPath: keyPath)
            (a.fromValue, a.toValue) = (from, to)
            return a
        }
        let away = CAAnimationGroup()
        away.animations = [ease("position", NSValue(point: file.position), NSValue(point: NSPoint(x: bounds.midX, y: bounds.midY))),
                           ease("transform.rotation.z", 0, turn), ease("transform.scale", 1, DownloadTuck.scale),
                           ease("opacity", Float(bin.alphaValue), 0)]
        away.duration = DownloadTuck.duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { file.removeFromSuperlayer() } }
        file.add(away, forKey: "tuck")
        CATransaction.commit()
        guard let g = glyph.layer else { return }
        let bounce = CAKeyframeAnimation(keyPath: "transform")
        bounce.values = [1, DownloadTuck.bouncePeak, 1].map { NSValue(caTransform3D: g.scaledAboutCentre($0)) }
        bounce.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        bounce.duration = DownloadTuck.bounceDuration
        bounce.beginTime = g.convertTime(CACurrentMediaTime(), from: nil) + DownloadTuck.duration
        g.add(bounce, forKey: "bounce")
        motion = "tucked glyph=\(g.animation(forKey: "bounce") == nil ? "still" : "bounces")"
    }

    /// For `cra://debug?downloadMotion` (#1747): how the download on the button last came or went, and whether it shows
    /// there now or its row in the open list has it.
    private var motion = "none"
    var motionReadout: String {
        "last=\(motion) button=\(bin.isHidden ? "none" : bin.alphaValue == 0 ? "in the list" : "shown")"
    }

    /// The file on the bin, hidden behind the badge until its download stops (#1172); it fades in as the ring completes.
    private func showFile(_ on: Bool) {
        let opacity: Float = on ? 1 : 0
        guard binImage.opacity != opacity else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(on && !ReduceMotion.isOn ? 0.2 : 0)
        CATransaction.setDisableActions(!on)
        binImage.opacity = opacity
        CATransaction.commit()
    }

    private func refresh(hoverChanged: Bool = false) {
        SidebarHoverFade.fill((hovering ? colors.hoverFill : .clear).cgColor, on: pressFill.layer,
                              fade: hoverChanged && window != nil ? .button : nil)
    }

    override func layout() {
        super.layout()
        glyph.frame = bounds
        pressFill.place(in: bounds, corner: 6)
        tip.frame = bounds
        let c = NSPoint(x: bounds.midX + Self.binOffset.width, y: bounds.midY + Self.binOffset.height)
        bin.frame = NSRect(x: c.x - 16, y: c.y - 16, width: 32, height: 32)
        binImage.frame = bin.bounds
        binTip.frame = bin.bounds
        // In the bin's place, centred where the file lands.
        let b = DownloadProgressBadgeView.size
        badge.frame = NSRect(x: bin.bounds.midX - b / 2, y: bin.bounds.midY - b / 2, width: b, height: b)
    }

    /// The bin takes clicks once its download has a file. Until then, the part hanging over the
    /// sidebar's next button leaves that button its clicks (#491).
    private var binHasFile: Bool { !bin.isHidden && ui.recentDownload?.path.isEmpty == false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        if binHasFile, bin.frame.contains(p) { return self }
        return bounds.contains(p) ? self : nil
    }

    /// cra://debug?libraryHover=1|0: the pointer on the button, or gone; once the glyph has come to rest,
    /// where it was drawn and in how many frames (#608).
    func debugHover(_ on: Bool, done: @escaping (String) -> Void) {
        hovering = on
        DispatchQueue.main.asyncAfter(deadline: .now() + LibraryGlyph.settleTime + 0.2) { [weak self] in
            guard let self else { return }
            done(self.glyph.readout)
        }
    }

    /// Scenarios (`cra://debug?downloadBadge=…`, #1747): the badge through a download that runs and then finishes with a
    /// file, and whether it shows a check as it goes.
    func debugFinishBadge() -> String {
        badge.show(progress: 0.5, finished: false)
        badge.show(progress: nil, finished: true)
        return badge.showsCheck ? "finished with a check" : "finished with no check"
    }

    /// For `cra://debug?downloadState`: whether the bin is up, and what a press on its right edge
    /// (outside the Library button) lands on, as the window's hit test finds it (#491).
    var binReadout: String {
        guard !bin.isHidden, let window, let root = window.contentView?.superview else { return "none" }
        // Its right edge, over the next button in the bar.
        let edge = convert(NSPoint(x: bin.frame.maxX - 2, y: bin.frame.midY), to: nil)
        let hit = root.hitTest(root.superview?.convert(edge, from: nil) ?? edge)
        let file = binHasFile ? "file" : "no file"
        // What it draws (#1172): the file, or Arc's badge in its place while the download runs.
        let drawn = binImage.opacity > 0 ? "thumbnail" : "badge"
        return "shown (\(file)), its edge hits \(hit === self ? "the bin" : hit.map { String(describing: type(of: $0)) } ?? "nothing")"
            + ", draws \(drawn) \(Int(badge.frame.width))pt"
    }

    /// Where hovering it opens the downloads list (#1718): the button, and the bin over its corner once the bin has a
    /// file, as a click there opens the Library. The bin hangs outside the button's bounds, which its visible rect was.
    var hoverArea: NSRect { DownloadBin.hoverArea(button: bounds, bin: bin.isHidden ? nil : bin.frame, binHasFile: binHasFile) }

    /// The tracking area for the bin's part, on the nearest view above whose visible rect holds it: AppKit clips a view's
    /// tracking areas to its own visible rect, and the bin hangs outside this button's bounds (#1718).
    private var binTracking: (area: NSTrackingArea, host: NSView)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
        if let old = binTracking { old.host.removeTrackingArea(old.area) }
        binTracking = nil
        let area = hoverArea
        guard area != bounds else { return }
        var host = superview
        while let h = host, !h.visibleRect.contains(convert(area, to: h)) { host = h.superview }
        guard let host else { return }
        let t = NSTrackingArea(rect: convert(area, to: host), options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                               owner: self, userInfo: nil)
        host.addTrackingArea(t)
        binTracking = (t, host)
    }

    /// The bin's area goes with the button: a tracking area doesn't keep its owner.
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if let old = binTracking { old.host.removeTrackingArea(old.area) }
        binTracking = nil
        super.viewWillMove(toSuperview: newSuperview)
    }

    /// cra://debug?libraryBinHover=<label> (#1718): the hover checks see the pointer on the bin's top right, outside the
    /// button, without the real pointer moving; nil without a bin.
    func debugBinCornerInWindow() -> NSPoint? {
        guard !bin.isHidden else { return nil }
        return convert(NSPoint(x: bin.frame.maxX - 3, y: bin.frame.minY + 3), to: nil)
    }
    // Two areas (the button's own and the bin's on a view above, #1718) overlap: whether it's hovered is where the pointer is.
    override func mouseEntered(with event: NSEvent) { pointerAt(event) }
    override func mouseExited(with event: NSEvent) { pointerAt(event) }
    override func mouseMoved(with event: NSEvent) { pointerAt(event) }
    private func pointerAt(_ event: NSEvent) {
        let inside = hoverArea.contains(convert(event.locationInWindow, from: nil))
        guard inside != hovering || inside != ui.libraryHovered else { return }
        hovering = inside
        ui.libraryHovered = inside
        ui.downloadsHoverChanged()
    }
    /// Held, its fill shrinks as Arc's does (#1750); dragged off it, it grows back.
    override func mouseDown(with event: NSEvent) { press(bounds.contains(convert(event.locationInWindow, from: nil))) }
    override func mouseDragged(with event: NSEvent) { press(bounds.contains(convert(event.locationInWindow, from: nil))) }
    /// The fill shrinks and the glyph's ink turns nearly opaque while held (#1750).
    private func press(_ on: Bool) {
        pressFill.press(on, animated: window != nil)
        glyph.setPressed(on, animated: window != nil)
    }
    /// Scenarios (cra://debug?buttonPress=library, #1750): the fill's scale.
    var debugPressReadout: String { "fill=\(pressFill.debugScale) nudge=+0.0" }
    /// Scenarios (cra://debug?buttonPress=library, #1750): the glyph's ink opacity.
    var debugGlyphInk: String { String(format: "%.2f", glyph.inkOpacity) }
    /// Anywhere on it, the bin too: the Library, on Downloads while the bin is up. Cra's bin opened a Finder
    /// window, which Arc's never does (#1172).
    override func mouseUp(with event: NSEvent) {
        press(false)
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) || (binHasFile && bin.frame.contains(p)) { actions.toggleLibrary() }
    }

    /// cra://debug?libraryButtonClick=bin|glyph (#1172): a mouse up on the bin's centre or the glyph's, through mouseUp.
    func debugClick(onBin: Bool) -> Bool {
        guard let window else { return false }
        let p = onBin ? NSPoint(x: bin.frame.midX, y: bin.frame.midY) : NSPoint(x: bounds.midX, y: bounds.midY)
        guard !onBin || !bin.isHidden,
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: convert(p, to: nil), modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0) else { return false }
        mouseUp(with: up)
        return true
    }
}

/// An ArcMenu's colours from CraCore's tones (the + menu, the ••• menu, Back and Forward's history; #822).
extension SidebarCreationMenuColors {
    init(_ tones: ArcMenuTones) {
        self.init(fill: SpaceBackground.extendedColor(tones.fill), hover: SpaceBackground.extendedColor(tones.hover),
                  separator: SpaceBackground.extendedColor(tones.separator), shortcut: SpaceBackground.extendedColor(tones.shortcut),
                  disabled: SpaceBackground.extendedColor(tones.disabled), ink: SpaceBackground.extendedColor(tones.ink),
                  isDark: tones.ink == RGB(1, 1, 1))
    }
}

extension SidebarURLPill: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}

extension SidebarTopBarView: PointerHovering {
    var pointerHovered: Bool { hoverHeader }
    func pointerHoverChecked(_ inside: Bool) {
        guard hoverHeader != inside else { return }
        hoverHeader = inside
    }
}

extension LibraryButtonView: PointerHovering {
    var pointerHoverRect: NSRect { hoverArea }
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        ui.libraryHovered = inside
        ui.downloadsHoverChanged()
    }
}

extension TranslateLineButton: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}

/// Only the leaving half (#1546): which space's icon is hovered is mouseMoved's to say.
extension SpaceDockView: PointerHovering {
    var pointerHovered: Bool { hovered != nil }
    func pointerHoverChecked(_ inside: Bool) {
        guard !inside, hovered != nil, reorder == nil else { return }
        hovered = nil
        for c in cells.values { ArcTooltipController.shared.mouseExited(c) }
    }
}
