import AppKit
import SwiftUI

/// Arc's toolbar above the page, in AppKit: nav buttons, the friendly URL (or the full URL in
/// developer mode), extensions and Split View. With no tab it carries the nav buttons and a
/// centred "Search or Enter URL…" placeholder; an empty split pane shows only that.
///
/// One bar per pane card. A tab switch points the same bar at another tab; the bar reads the
/// store inside an observation scope and changes only the views whose state changed, so a
/// button under the pointer keeps its hover.
@MainActor
final class PaneToolbarView: NSView {
    /// Between Arc's 32 pt right-hand boxes: a 36 pt pitch.
    static let rightGap: CGFloat = 4
    /// Split view: the pane's tab (nil = the window's selected tab).
    var paneTabID: UUID? { didSet { if paneTabID != oldValue { sync(rearm: true) } } }
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let actions: SidebarActions

    private struct Model: Equatable {
        typealias Kind = ToolbarComposition.Kind
        struct Ext: Equatable { let id: String; let name: String; let icon: NSImage?; let badge: ExtensionBadge? }
        var kind = Kind.noTab
        var inSplit = false
        var focusedPane = true
        /// The pointer is over the bar: an unfocused pane shows its controls (Arc's onHover blueprint).
        var hovered = false
        var canGoBack = false
        var canGoForward = false
        var isLoading = false
        var url = ""
        var lead = ""
        var host = ""
        var path = ""
        var sidebarVisible = true
        var sidebarSide = SidebarSide.left
        var pinned: [Ext] = []
        /// A WebKit page's service: its extension buttons dim (none run there).
        var protectedMedia: String?
        /// That service while the compass marks it in the address (SafariEngineNotice.showsCompass).
        var compass: String?
        /// Chromium's translate state for the page (#310): the translate button.
        var translation: PageTranslation?
        /// Pop-ups Chromium blocked on the page, not opened yet (#357): the blocked pop-ups button.
        var blockedPopups = 0
        /// Reader's button (#1202).
        var reader = ToolbarComposition.ReaderButton.none
        var fill = NSColor.clear
        /// The page's site refreshes ignoring the cache: ↻ has its second head (#942).
        var reloadIgnoresCache = false
        /// What ↻ shows while the page loads (RefreshButton, #1733): ✕ only half a second into a load.
        var refreshGlyph = RefreshButton.Glyph.reload
        var fg = NSColor.labelColor
        var fgDim = NSColor.secondaryLabelColor
        var placeholder = NSColor.tertiaryLabelColor
        var closeTint = NSColor.secondaryLabelColor
        var hairline: NSColor?
        var dividerColor = NSColor.clear
        /// Icon hover fill: white 10 % on a dark bar, black 5 % on a light one, Arc's 242 on white (ToolbarColor.hover, #694);
        /// the developer bar's own white 8 % (GitHub #42).
        var hover = NSColor.white.withAlphaComponent(0.1)
        /// The address's hover: white 8 % on a dark bar, the icons' black 5 % on a light one (#694).
        var urlHover = NSColor.white.withAlphaComponent(0.08)
        /// Arc's diagonal stripes behind the developer bar.
        var stripes = false
        /// The developer address field's selected text.
        var selection = NSColor.selectedTextBackgroundColor
        var tabID: UUID?
        /// The Chromium profile folder the bar's pinned extensions are listed for ("Default", "Profile <id>").
        var extensionProfile = "Default"
    }

    private var model = Model()

    /// The developer bar as the panel Arc's ⌘L opens covers it (#663 follow-up): the card's top 40 pt and the bar's glyph
    /// centre and address start, on screen; nil unless this pane shows the developer bar.
    /// Also any toolbar's with "Show suggestions under the toolbar’s address" on (ToolbarAddressPanel): its glyph and address,
    /// the bar as tall as it is drawn, and its font. nil for a bar that doesn't take the panel, or isn't on screen.
    var addressBarOnScreen: (bar: NSRect, glyphCenterX: CGFloat, textX: CGFloat, glyph: NSImage?, tint: NSColor?, cardRadius: CGFloat,
                             font: NSFont, developer: Bool)? {
        let developer = model.kind == .developer
        guard developer || model.kind == .normal && store.settings.suggestionsUnderToolbarAddress,
              !isHiddenOrHasHiddenAncestor, let window, let card = superview as? PaneCardView,
              let parts = urlButton.addressParts else { return nil }
        let cardFrame = window.convertToScreen(card.convert(card.bounds, to: nil))
        let h = developer ? CGFloat(DeveloperBarPanel.inputHeight) : bounds.height
        let bar = NSRect(x: cardFrame.minX, y: cardFrame.maxY - h, width: cardFrame.width, height: h)
        let icon = window.convertToScreen(parts.icon), text = window.convertToScreen(parts.text)
        let font = developer ? ToolbarURLButton.developerFont : parts.font
        // The normal bar centres its host: the panel's address starts where the in-place field would, after the buttons.
        let dx = developer ? 0 : wideAddressStart - urlButton.frame.minX
        return (bar, icon.midX + dx, text.minX + SidebarText.inset + dx, parts.image, parts.tint, card.layer?.cornerRadius ?? 8,
                font, developer)
    }
    /// Where the address starts when it takes the room between the button groups (edited in place): the panel over a
    /// normal bar types from there, not from the centred host (ToolbarAddressPanel).
    private var wideAddressStart: CGFloat = 0
    private let observation = ObservationGate()
    private var buttons: [String: ToolbarGlyphButton] = [:]
    /// Left group, then trailing items, as laid out.
    private var left: [ToolbarGlyphButton] = []
    private var right: [NSView] = []
    private let urlButton = ToolbarURLButton()
    private let placeholderLabel = NSTextField.sidebarLabel(size: 13, weight: ToolbarComposition.placeholderIsMedium ? .medium : .regular)
    private let hairline = NSView()
    private let devDivider = NSView()
    /// Arc's rule between Capture and Console (#1295).
    private let devSecondDivider = NSView()
    /// Arc's rule between the developer buttons and the extensions.
    private let devTrailingDivider = NSView()
    private let stripes = DeveloperStripesView()
    /// Arc lifts the whole developer bar ~9% toward white while its address field is edited.
    private let editVeil = NSView()
    private var press = WindowDragGesture(source: "toolbar")
    /// A pane's bar dragged in a split moves the pane (Arc reorders panes by their toolbar), not the window (#1417).
    fileprivate var paneMove = PaneMoveGesture()
    /// Not store state: the tracking area sets it and syncs.
    private var hovered = false {
        didSet { if hovered != oldValue { sync() } }
    }
    private var hoverArea: NSTrackingArea?

    init(paneTabID: UUID?, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions) {
        self.paneTabID = paneTabID
        self.store = store
        self.ui = ui
        self.actions = actions
        super.init(frame: .zero)
        wantsLayer = true
        hairline.wantsLayer = true
        devDivider.wantsLayer = true
        devSecondDivider.wantsLayer = true
        devTrailingDivider.wantsLayer = true
        stripes.isHidden = true
        addSubview(stripes)
        placeholderLabel.stringValue = ToolbarComposition.placeholder
        urlButton.action = { [weak self] in self?.editURL() }
        urlButton.onCopy = { [weak self] in self?.copyURL() }
        urlButton.onSiteControls = { [weak self] in
            guard let self else { return }
            if let pane = self.paneTabID { self.actions.paneExtensionsMenu(pane) } else { self.actions.showExtensionsMenu() }
        }
        urlButton.onSafariEngine = { [weak self] in
            guard let self else { return }
            self.actions.showSafariEngine(self.paneTabID, self.engineCompassFrameOnScreen)
        }
        urlButton.menuProvider = { [weak self] in self?.addressMenu() }
        urlButton.onCommit = { [weak self] typed in
            guard let self else { return }
            // The normal bar edits in place only with Settings ▸ Tabs' switch (SidebarAddressEdit),
            // and Return goes where the sidebar's would; the developer bar loads in the tab (#42).
            if self.model.kind == .normal, let id = self.model.tabID { self.actions.commitTabAddress(id, typed) } else { self.actions.loadTyped(typed) }
        }
        // Arc's developer bar: the first edit drops the suggestions across the card, in the panel ⌘L opens over it (#1736).
        urlButton.onSuggest = { [weak self] text, caret in
            guard let self else { return }
            if let id = self.paneTabID { self.actions.focusPane(id) }
            self.actions.editDeveloperAddress(text, caret)
        }
        urlButton.onEditingChange = { [weak self] in
            self?.editVeil.isHidden = !$0
            self?.needsLayout = true
        }
        editVeil.wantsLayer = true
        editVeil.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        for v in [hairline, editVeil, devDivider, devSecondDivider, devTrailingDivider, urlButton, placeholderLabel] as [NSView] {
            v.isHidden = true
            addSubview(v)
        }
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        (superview as? PaneCardView)?.developerBar = model.kind == .developer ? model.fill : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if PaneBar.excludesTitlebarWindowDrag(inSplit: model.inSplit) { resetTitlebarDragMargins() }
    }

    // Arc reveals an unfocused pane's controls while the pointer is over its bar (its
    // ContentToolbarInteractionTracker hover session). Active always: the key window is often
    // a page's.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
        if let window {
            let inside = !isHiddenOrHasHiddenAncestor && (superview as? PaneCardView)?.toolbarInSight != false
                && bounds.contains(convert(PointerHover.pointer(window), from: nil))
            if inside != hovered { hovered = inside }
        }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    // MARK: Model

    private func sync(rearm: Bool = false) {
        var m = observation.track({ build() }, rearm: rearm) { [weak self] in self?.sync() }
        let refresh = refreshTracker.update(key: m.tabID?.uuidString ?? "", isLoading: m.isLoading,
                                            ignoresCache: m.reloadIgnoresCache, developerMode: m.kind == .developer, now: Date())
        m.refreshGlyph = refresh.glyph
        recheckRefresh(after: refresh.recheck)
        guard m != model else { return }
        let old = model
        model = m
        apply(old: old)
        if let spin = refresh.spin { buttons["reload"]?.spin(spin) }
    }

    private var refreshTracker = RefreshButton.Tracker()
    private var refreshRecheck: DispatchWorkItem?

    /// Builds the bar again when ↻ is due to turn into ✕ (RefreshButton.stopDelay).
    private func recheckRefresh(after delay: TimeInterval?) {
        refreshRecheck?.cancel()
        refreshRecheck = nil
        guard let delay else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.refreshRecheck = nil
            self?.sync()
        }
        refreshRecheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func build() -> Model {
        var m = Model()
        let palette = ui.shownPalette(of: store.focusedSpace(window: ui.windowID))
        let item = paneTabID.flatMap { store.item($0) } ?? (paneTabID == nil ? store.selectedTab(window: ui.windowID) : nil)
        m.inSplit = paneTabID != nil && ui.splitPaneIDs.count > 1
        m.focusedPane = paneTabID == nil || store.selectedTabID(window: ui.windowID) == paneTabID
        m.hovered = m.inSplit && hovered
        let nav = paneTabID.map { ui.navState(for: $0) }
            ?? TabNavState(canGoBack: ui.canGoBack, canGoForward: ui.canGoForward, isLoading: ui.isLoading, themeColor: ui.pageThemeColor)
        m.canGoBack = nav.canGoBack
        m.canGoForward = nav.canGoForward
        m.isLoading = nav.isLoading
        m.sidebarVisible = store.window(ui.windowID).sidebarVisible && !ui.libraryOpenedFromHidden
        m.sidebarSide = store.settings.sidebarSide
        if let item, item.isEmptyTab {
            m.kind = .emptyPane
        } else if let item, let t = item.tab {
            m.tabID = item.id
            m.kind = store.settings.isDeveloperMode(url: t.url) ? .developer : .normal
            m.reloadIgnoresCache = store.settings.refreshesIgnoringCache(url: t.url)
            m.url = t.url
            let human = SuggestionEngine.humanURL(t.url)
            // The host as people read it: Cyrillic, not Punycode (IDNDisplay, #1148).
            m.host = AppSettings.siteKey(for: t.url).map(IDNDisplay.host) ?? human
            // Arc shows the host only unless "Show Full URL" is on (#88); then the whole address, scheme included (#2000).
            let address = ToolbarAddressText.make(url: t.url, host: m.host, showsFullURL: store.settings.toolbarShowsFullURL)
            (m.lead, m.host, m.path) = (address.lead, address.host, address.path)
            // An easel's bar shows its name (Arc 1.172.1).
            if Easel.id(fromURL: t.url) != nil { m.lead = ""; m.host = item.displayTitle; m.path = "" }
        }
        m.protectedMedia = m.tabID.flatMap { ui.navState(for: $0).protectedMedia }
        m.compass = SafariEngineNotice.showsCompass(service: m.protectedMedia, webEngine: PageEngines.defaultEngine) ? m.protectedMedia : nil
        m.translation = m.tabID.flatMap { ui.navState(for: $0).translation }
        m.blockedPopups = m.tabID.map { ui.navState(for: $0).blockedPopups } ?? 0
        // Only with Settings ▸ General ▸ "Show the Reader button" on (#1253).
        m.reader = (m.tabID.map { ui.navState(for: $0).reader } ?? .none).shown(store.settings.showReaderButton)
        let extensions = ExtensionStore.shared
        let profile = item.map { store.profileDirectoryName(item: $0.id) }
            ?? store.profileDirectoryName(space: store.focusedSpaceID(window: ui.windowID))
        let incognito = item.map { store.isIncognito(item: $0.id) } ?? store.isIncognito(space: store.focusedSpaceID(window: ui.windowID))
        let entries = extensions.entries(inProfile: profile, incognito: incognito)
        m.extensionProfile = profile
        m.pinned = extensions.pinnedIDs(inProfile: profile).compactMap { id in
            entries.first { $0.extensionID == id }.map {
                Model.Ext(id: id, name: $0.name, icon: extensions.toolbarIcon(for: $0, profile: profile, tab: m.tabID),
                          badge: extensions.badge(for: $0, profile: profile, tab: m.tabID))
            }
        }
        // Arc's toolbar colour (ToolbarColor): the page's report, else the tab's last colour, else
        // the page canvas while websites are dark (#1024, a deviation), else white
        // (MainWindowController.toolbarColors uses the same rule for the card behind the bar).
        // The tab's own colour counts until its page is live: retarget builds this before it is.
        let onCard = m.kind == .normal || m.kind == .developer
        let cardHex = ToolbarColor.hex(reported: nav.themeColor, remembered: item?.tab?.themeColor, canvas: ToolbarSampler.canvasHex)
        let light = ToolbarColor.isLight(hex: cardHex)
        // The hover shows on the bar it's on: dark on a light bar, where white didn't show (#694).
        let hover = ToolbarColor.hover(light: onCard ? light : !palette.isDark)
        m.hover = NSColor(white: hover.white, alpha: hover.alpha)
        let urlHover = ToolbarColor.addressHover(light: onCard ? light : !palette.isDark)
        m.urlHover = NSColor(white: urlHover.white, alpha: urlHover.alpha)
        if onCard {
            m.fill = cardHex.map { NSColor(hex: $0) } ?? .white
            m.fg = light ? NSColor.black.withAlphaComponent(0.6) : NSColor(hex: "#E4E0D4")
            m.fgDim = light ? NSColor.black.withAlphaComponent(0.55) : NSColor(hex: "#F0E6CC").withAlphaComponent(0.9)
            // Arc's rule under a light page's bar (#2250); the developer bar sets its own below.
            if let rule = ToolbarColor.cardRule(light: light) { m.hairline = NSColor(white: rule.white, alpha: rule.alpha) }
        } else {
            m.fill = m.kind == .emptyPane ? .clear : (palette.isDark ? NSColor.white.withAlphaComponent(0.025) : NSColor.black.withAlphaComponent(0.03))
            m.fg = NSColor(palette.textSecondary)
            m.fgDim = NSColor(palette.textTertiary)
            if m.kind != .emptyPane { m.hairline = palette.isDark ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.07) }
        }
        m.placeholder = NSColor(palette.textTertiary)
        m.dividerColor = light ? NSColor.black.withAlphaComponent(0.15) : NSColor.white.withAlphaComponent(0.22)
        if m.kind == .developer {
            // Arc's developer bar (GitHub #42): the space's colour under faint stripes, whatever the
            // page's theme-color, with near-white ink (Arc's foregroundPrimary, JYSK 236/237/254),
            // a white 10% rule along the bottom and a white 8% hover.
            let theme = store.focusedSpace(window: ui.windowID).theme
            m.fill = theme.developerBarColor
            // Arc 1.178.1: the URL is white at 80% over the stripes, lighter ink for the icons.
            m.fg = .white
            m.fgDim = NSColor.white.blended(withFraction: 0.07, of: m.fill) ?? .white
            m.hairline = NSColor.white.withAlphaComponent(0.1)
            m.dividerColor = theme.developerDividerColor
            m.selection = theme.developerSecondaryColor.withAlphaComponent(0.6)
            m.hover = NSColor.white.withAlphaComponent(0.08)
            m.stripes = true
        }
        m.closeTint = m.kind == .emptyPane ? NSColor(palette.textSecondary) : m.fgDim
        return m
    }

    /// The suggestions panel over the developer bar closed: Escape or a pick leaves the address, a click into the page
    /// keeps what was typed on the bar (#1736).
    func developerPanelClosed(_ ending: DeveloperAddressEdit.Ending, text: String) {
        guard model.kind == .developer else { return }
        urlButton.panelClosed(ending, text: text)
    }

    /// Scenarios: a press on the address, as a click does, then the field's state.
    func debugAddressClick() -> String {
        guard !urlButton.isHidden else { return "hidden" }
        urlButton.action()
        return debugAddressState
    }
    /// "editing <text>, wide" while the address is edited in place (wide: the field is wider than the host, to show the
    /// whole URL), "not editing", or "hidden" with no address on the bar.
    var debugAddressState: String {
        guard !urlButton.isHidden else { return "hidden" }
        layoutSubtreeIfNeeded()
        guard let text = urlButton.editingText else { return "not editing" }
        return "editing \(text), " + (urlButton.frame.width > urlButton.idealWidth ? "wide" : "narrow")
    }
    /// Scenarios (#1357): the address's centre against the bar's, "centre <offset> of <bar width>",
    /// offset in points (0 when the address sits on the bar's middle).
    var debugAddressCentre: String {
        guard !urlButton.isHidden else { return "hidden" }
        layoutSubtreeIfNeeded()
        return "centre \(Int((urlButton.frame.minX + urlButton.addressMidX - bounds.midX).rounded())) of \(Int(bounds.width.rounded()))"
    }
    /// Scenarios (#1148): what the address reads.
    var debugAddressShows: String { urlButton.isHidden ? "hidden" : urlButton.shownText }
    /// Scenarios: replace the edited text, then Return (commit) or Escape.
    func debugAddressType(_ text: String, commit: Bool) -> Bool { urlButton.debugType(text, commit: commit) }
    /// Scenarios (#1736): a click on the address's `n`th character, as the pointer's, then "editing <text>, caret <i>"
    /// or "…, selected all".
    func debugAddressClick(atCharacter n: Int) -> String {
        guard !urlButton.isHidden else { return "hidden" }
        layoutSubtreeIfNeeded()
        return urlButton.debugClick(atCharacter: n)
    }
    /// Scenarios (#1736): `text` typed at the caret, as keys do.
    func debugAddressInput(_ text: String) -> String { urlButton.debugInput(text) }
    /// Scenarios (#1736): the keys go elsewhere, as a click into the page takes them.
    func debugAddressBlur() -> String { urlButton.debugBlur() }
    /// Scenarios (#1736): the address's ink rows drawn as read, then as the field edits it.
    func debugAddressInk() -> String {
        guard !urlButton.isHidden else { return "hidden" }
        layoutSubtreeIfNeeded()
        return urlButton.debugInk()
    }

    /// The right-hand buttons as last laid out, in order.
    private var rightItems: [ToolbarComposition.Item] = []

    /// Scenarios (#1253): the right-hand buttons in order, "pin:ublock siteControls reader addSplit".
    var debugRightItems: String {
        rightItems.map { item -> String in
            switch item {
            case .pinnedExtension(let id): return "pin:" + id
            case .extensions: return "siteControls"
            case .reader(let open): return open ? "reader:open" : "reader"
            default: return String(describing: item)
            }
        }.joined(separator: " ")
    }

    /// Scenarios (#1742): the site controls button's glyph and size, "cra.siteControls 18x18", "-" while it isn't shown.
    var debugSiteControlsGlyph: String {
        guard rightItems.contains(where: { if case .extensions = $0 { return true } else { return false } }),
              let b = buttons["extensions"], !b.isHidden else { return "-" }
        return b.debugGlyph
    }

    /// Sample the split button immediately after a pointer transition.
    func debugSplitHover(_ inside: Bool) -> String {
        guard let button = buttons[model.inSplit ? "splitOptions" : "split"] else { return "missing" }
        button.pointerHoverChecked(inside)
        let fading = button.layer?.animation(forKey: SidebarHoverFade.key) != nil
        return "\(model.inSplit ? "pane" : "page") \(button.debugGlyph) inside=\(inside) fading=\(fading)"
    }

    /// Scenarios (#694): "hover=black 5% url=black 5%", the fills under the pointer on this bar.
    var debugHover: String {
        "hover=\(Self.fillName(model.hover)) url=\(Self.fillName(model.urlHover))"
    }
    static func fillName(_ c: NSColor) -> String {
        guard let g = c.usingColorSpace(.genericGray) else { return "?" }
        return "\(g.whiteComponent > 0.5 ? "white" : "black") \(Int((g.alphaComponent * 100).rounded()))%"
    }

    /// Scenarios (#695): a pinned extension's right-click menu as its rows ("-" a separator, "▸" a
    /// submenu, "(off)" a row that does nothing), then the row titled `press` chosen, if any.
    /// `submenu`: the rows of the menu's row with that title instead (✓ on the chosen one), `press` among them.
    func debugExtensionMenu(_ id: String, press: String?, submenu: String? = nil) -> String {
        guard let top = buttons["ext:" + id]?.menuProvider?() else { return "no menu" }
        let menu: NSMenu
        if let submenu {
            guard let sub = top.items.first(where: { $0.title == submenu })?.submenu else { return "no submenu" }
            menu = sub
        } else {
            menu = top
        }
        let rows = menu.items.map { item -> String in
            if item.isSeparatorItem { return "-" }
            return item.title + (item.submenu != nil ? " ▸" : item.action == nil ? " (off)" : "") + (item.state == .on ? " ✓" : "")
        }
        if let press, let i = menu.items.firstIndex(where: { $0.title == press }) { menu.performActionForItem(at: i) }
        return rows.joined(separator: " | ")
    }

    /// A pinned extension's button (screen rect), for popups opened from the menu bar or a shortcut.
    func extensionButtonFrameOnScreen(_ id: String) -> NSRect? { buttonFrameOnScreen("ext:" + id) }

    /// The sliders button (screen rect), for the Site Control Center opened from elsewhere (a toast's Why?).
    /// cra://debug?developerGlyph: the developer bar's glyph pressed, and its name (#942).
    func debugPressDeveloperGlyph() -> String { urlButton.debugPressDeveloperGlyph() }
    /// cra://debug?developerBar: the developer bar's glyph, its hover, the URL's font and tooltip (#1731).
    func debugDeveloperBar() -> String { urlButton.debugDeveloperBar() }

    /// Scenarios (#944): the symbol on the bar's extensions button, and that button pressed.
    /// For scenarios (#1733): the ↻ glyph, "double-headed" for Refresh (Ignore Cache).
    var debugReloadSymbol: String {
        buttons["reload"].map { $0.debugSymbol == SidebarSymbols.ignoreCacheReload ? "double-headed" : $0.debugSymbol } ?? "none"
    }
    var debugExtensionsSymbol: String { buttons["extensions"]?.debugSymbol ?? "none" }
    /// The pinned extensions' buttons on this bar, "<id>=on" or "=off" (dimmed), in order; on a WebKit page only those
    /// with a popup are on (ExtensionLaunch.runsOnWebKitPage).
    var debugPinnedExtensionStates: String {
        debugPinnedExtensionIDs.map { "\($0)=\(buttons["ext:" + $0]?.debugEnabled == true ? "on" : "off")" }.joined(separator: ",")
    }
    /// The extensions pinned on this bar, by id, in order.
    var debugPinnedExtensionIDs: [String] {
        right.compactMap { v in buttons.first { $0.key.hasPrefix("ext:") && $0.value === v && !v.isHidden }?.key.dropFirst(4).description }
    }
    func debugPressExtensions() -> Bool {
        guard let b = buttons["extensions"] else { return false }
        b.action()
        return true
    }

    func debugPressSidebarToggle() -> Bool {
        guard let button = buttons["toggle"], !button.isHidden else { return false }
        button.action()
        return true
    }

    func siteControlsButtonFrameOnScreen() -> NSRect? { buttonFrameOnScreen("extensions") }

    /// The compass in the address (SafariEngineNotice) on the screen, nil while the bar or the compass isn't shown.
    var engineCompassFrameOnScreen: NSRect? {
        guard !isHiddenOrHasHiddenAncestor, !urlButton.isHidden, let window, let box = urlButton.compassFrame else { return nil }
        return window.convertToScreen(urlButton.convert(box, to: nil))
    }
    func lightEngineCompass(_ lit: Bool, landed: Bool) { urlButton.lightCompass(lit, landed: landed) }
    var debugEngineCompass: String? { engineCompassFrameOnScreen == nil ? nil : urlButton.debugCompass }
    /// A click on the compass, as the pointer's: false without one.
    func debugPressEngineCompass() -> Bool {
        guard engineCompassFrameOnScreen != nil else { return false }
        urlButton.onSafariEngine()
        return true
    }
    /// Scenarios: where `cra://debug?toolbarDoubleClick=<label>&on=<control>` presses, the address or a button by its key.
    func debugControlFrameOnScreen(_ key: String) -> NSRect? {
        guard key == "address" else { return buttonFrameOnScreen(key) }
        return urlButton.isHidden ? nil : window?.convertToScreen(urlButton.convert(urlButton.bounds, to: nil))
    }

    /// The leftmost button the keyboard can focus, for `cra://debug?toolbar=focus`.
    var firstFocusableButton: NSView? {
        ([urlButton] + left + right).filter { $0.superview === self && !$0.isHidden && $0.acceptsFirstResponder }
            .min { $0.frame.minX < $1.frame.minX }
    }

    /// Scenarios (cra://debug?paneReloadMenu): a right-click on ↻ with the pointer over this bar,
    /// which reveals an unfocused pane's ↻; the menu it opens, nil when ↻ has none.
    func debugRightClickReload() -> NSMenu? {
        hovered = true
        defer { hovered = false }
        return buttons["reload"]?.menuProvider?()
    }

    func buttonFrameOnScreen(_ key: String) -> NSRect? {
        // A floating bar put away above its card has no button to hang anything from.
        guard let b = buttons[key], !b.isHiddenOrHasHiddenAncestor, b.frame.width > 0, let window,
              (superview as? PaneCardView)?.toolbarInSight != false else { return nil }
        return window.convertToScreen(b.convert(b.bounds, to: nil))
    }

    // MARK: Views

    /// Where the bar's button for `key` is on screen (its centre, top-left points), for scenario.sh's `click toolbar-button`;
    /// nil when the bar doesn't show it.
    func debugButtonPoint(_ key: String) -> NSPoint? {
        guard let b = buttons[key], !b.isHidden, b.superview === self, let w = window,
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let p = w.convertPoint(toScreen: b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil))
        return NSPoint(x: p.x, y: top - p.y)
    }

    private func button(_ key: String, _ make: () -> ToolbarGlyphButton) -> ToolbarGlyphButton {
        if let b = buttons[key] { return b }
        let b = make()
        b.fadesOnHover = true
        buttons[key] = b
        addSubview(b)
        return b
    }

    private func glyph(_ key: String, _ symbol: String, help: String, enabled: Bool = true, width: CGFloat = 26, iconSize: CGFloat = 13,
                       weight: NSFont.Weight = .regular, tint: NSColor? = nil, animated: Bool = false,
                       history: BackForwardMenu.Direction? = nil,
                       action: @escaping (PaneToolbarView) -> Void) -> ToolbarGlyphButton {
        let b = button(key) { ToolbarGlyphButton() }
        b.configure(symbol: symbol, image: nil, help: help, enabled: enabled, width: width, iconSize: iconSize, weight: weight,
                    tint: tint ?? model.fgDim, hover: model.hover, animated: animated, disabledOpacity: model.kind == .normal ? 0.45 : 0.4)
        b.action = { [weak self] in
            guard let self else { return }
            if self.model.kind == .developer, !self.model.focusedPane, let id = self.paneTabID {
                self.actions.focusPane(id)
            }
            action(self)
        }
        b.secondaryAction = history.map { direction in
            { [weak self] view in if let self { self.actions.showBackForwardMenu(self.paneTabID, direction, view) } }
        }
        return b
    }

    private func apply(old: Model) {
        let m = model
        // A tab's bar fades to the colour its page reports, like Arc's (white to the page's colour over
        // 14-16 frames at 100 fps, ease in and out, measured for GitHub #84). A tab switch is instant.
        if m.kind == .normal, old.kind == .normal, m.tabID != nil, m.tabID == old.tabID, m.fill != old.fill, let layer {
            let fade = CABasicAnimation(keyPath: "backgroundColor")
            fade.fromValue = layer.presentation()?.backgroundColor ?? old.fill.cgColor
            fade.duration = 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "barFade")
        } else {
            layer?.removeAnimation(forKey: "barFade")
        }
        layer?.backgroundColor = m.fill.cgColor
        stripes.isHidden = !m.stripes
        // The card under the bar takes its colour and height (Arc's developer bar is 40 pt, 32 otherwise).
        (superview as? PaneCardView)?.developerBar = m.kind == .developer ? m.fill : nil
        if PaneBar.excludesTitlebarWindowDrag(inSplit: m.inSplit) != PaneBar.excludesTitlebarWindowDrag(inSplit: old.inSplit) {
            resetTitlebarDragMargins()
        }
        hairline.isHidden = m.hairline == nil
        hairline.layer?.backgroundColor = m.hairline?.cgColor
        let bar = ToolbarComposition(kind: m.kind, inSplit: m.inSplit, sidebarVisible: m.sidebarVisible, sidebarSide: m.sidebarSide,
                                     focusedPane: m.focusedPane,
                                     hovered: m.hovered, canGoBack: m.canGoBack, canGoForward: m.canGoForward, isLoading: m.isLoading,
                                     pinnedExtensions: m.pinned.map(\.id), translatable: m.translation?.offersTranslation == true,
                                     blockedPopups: m.blockedPopups > 0, reader: m.reader)
        // The no-tab bar and an empty pane show navigation that does nothing (Arc greys it out).
        let wide = m.kind == .noTab || m.kind == .emptyPane
        // Arc's 32 pt page toolbar draws all three navigation glyphs at 14 pt. Keep #1400 on the empty bar.
        let navSize: CGFloat = m.kind == .normal ? 14 : CGFloat(ToolbarComposition.navigationGlyphPointSize)
        let reloadSize = m.kind == .normal ? navSize : CGFloat(ToolbarComposition.reloadGlyphPointSize)
        let navWeight = ToolbarComposition.navigationGlyphWeight.nsWeight
        // Arc's right-hand boxes: 32 pt, 4 pt apart (layout); 28 pt edge to edge on the developer bar.
        let rightBox: CGFloat = m.kind == .developer ? 28 : 32
        let developerIcon: CGFloat = 14
        func view(_ item: ToolbarComposition.Item) -> NSView {
            switch item {
            case .toggleSidebar:
                // At the bar's right end with the sidebar on the right, a right-hand box like its neighbours (#464).
                return glyph("toggle", m.sidebarSide.toggleSymbol, help: m.sidebarVisible ? L10n.tr("Hide Sidebar (⌘S)") : L10n.tr("Show Sidebar (⌘S)"),
                             width: m.sidebarSide == .right ? rightBox : 37, iconSize: 15.5,
                             weight: ToolbarComposition.toggleGlyphWeight.nsWeight) { $0.actions.toggleSidebar() }
            case .back(let enabled):
                return glyph("back", "arrow.left", help: wide ? "" : L10n.tr("Go Back (⌘[)"), enabled: enabled, width: 37, iconSize: navSize,
                             weight: navWeight, history: wide ? nil : .back) { if !wide { $0.navigate("goBack") } }
            case .forward(let enabled):
                return glyph("forward", "arrow.right", help: wide ? "" : L10n.tr("Go Forward (⌘])"), enabled: enabled, width: 37, iconSize: navSize,
                             weight: navWeight, history: wide ? nil : .forward) { if !wide { $0.navigate("goForward") } }
            case .reload(let loading, let enabled):
                // ✕ only half a second into a load, and never in Developer Mode or with Refresh (Ignore Cache) (#1733).
                let shows: RefreshButton.Glyph = loading ? m.refreshGlyph : m.reloadIgnoresCache ? .ignoreCacheReload : .reload
                let b = glyph("reload", SidebarSymbols.refresh(shows),
                              help: enabled ? (m.reloadIgnoresCache ? L10n.tr("Refresh (Ignore Cache) (⌘R)") : L10n.tr("Refresh (⌘R)")) : "", enabled: enabled, width: 37,
                              iconSize: shows == .stop ? navSize : reloadSize, weight: navWeight,
                              animated: enabled) { if !wide { $0.navigate("reload") } }
                b.takesMiddleClick = true
                // Reload commands act on the focused page, so focus this pane before opening the menu.
                b.menuProvider = bar.reloadMenu ? { [weak self] in
                    guard let self else { return nil }
                    if let id = self.paneTabID { self.actions.focusPane(id) }
                    return ReloadMenu.make(self.actions, developerMode: self.store.settings.isDeveloperMode(url: self.model.url))
                } : nil
                return b
            case .copyURL:
                return glyph("copy", "link", help: L10n.tr("Copy URL (⇧⌘C)"), width: rightBox, iconSize: developerIcon) { $0.actions.performAction("copyURL") }
            case .divider:
                return devDivider
            case .secondDivider:
                return devSecondDivider
            case .captureWindow:
                // Arc's Capture Window: Capture in Portrait Mode's popover, hung under the button (#1295).
                let button = glyph("captureWindow", SidebarSymbols.portraitCapture, help: L10n.tr("Capture in Portrait Mode"), width: rightBox, iconSize: developerIcon) { bar in
                    if let b = bar.buttons["captureWindow"] { PageCommands.nextPortraitAnchor = (b, b.bounds, .minY) }
                    bar.actions.performAction("capturePortrait")
                }
                button.onPress = { PortraitCapturePopover.shared.cancelHover() }
                button.onHover = { [weak button] inside in
                    guard let button else { return }
                    PortraitCapturePopover.shared.hover(button, inside: inside)
                }
                return button
            case .capture:
                return glyph("capture", "camera", help: L10n.tr("Capture a portion of this page") + (KeyBindingRegistry.shared.action("capturePage")?.primary.map { " (\($0.display))" } ?? ""), width: rightBox, iconSize: developerIcon) { $0.actions.performAction("capturePage") }
            case .console:
                return glyph("console", "terminal", help: L10n.tr("Toggle Console (⌥⌘J)"), width: rightBox, iconSize: developerIcon) { $0.actions.performAction("jsConsole") }
            case .network:
                return glyph("network", "network", help: L10n.tr("Toggle Network Panel"), width: rightBox, iconSize: developerIcon) { $0.actions.performAction("networkPanel") }
            case .inspect:
                return glyph("inspect", "scope", help: L10n.tr("Inspect Element (⌥⌘C)"), width: rightBox, iconSize: developerIcon) { $0.actions.performAction("inspectElement") }
            case .pinnedExtension(let id):
                let e = m.pinned.first { $0.id == id }
                let b = button("ext:" + id) { ToolbarGlyphButton() }
                // Arc: the 16 pt action icon with its badge, and no tooltip (Arc 1.171, #106). On a WebKit
                // page one without a popup dims and says why (docs/protected-media.md).
                let state = ExtensionStore.shared.pinButton(id, protectedMedia: m.protectedMedia, help: "")
                b.configure(symbol: nil, image: ExtensionStore.shared.badged(e?.icon, e?.badge, tint: m.fgDim),
                            help: state.help, enabled: state.enabled,
                            width: rightBox, iconSize: 16, tint: m.fgDim, hover: m.hover)
                let pane = paneTabID
                b.action = { [weak self] in
                    if let pane { self?.actions.paneRunExtension(pane, id) } else { self?.actions.runExtension(id) }
                }
                b.pinIdentity = { [weak self] in
                    self.map { .init(id: id, profile: $0.model.extensionProfile) }
                }
                // Arc's menu for the pinned extension (#695), Cra's icon choices in it.
                let profile = m.extensionProfile
                b.menuProvider = { [weak self] in
                    ExtensionStore.shared.entries.first { $0.extensionID == id }.map {
                        ExtensionsMenu.actionMenu(for: $0, profile: profile, open: { self?.actions.openURL($0) })
                    }
                }
                return b
            case .reader(let open):
                // Reader (#1202, not in Arc): a page of text, filled while Reader shows; this bar's own tab, a split
                // pane's too.
                let tab = m.tabID
                return glyph("reader", open ? "doc.plaintext.fill" : "doc.plaintext", help: open ? L10n.tr("Hide Reader (⌥⌘R)") : L10n.tr("Show Reader (⌥⌘R)"),
                             width: rightBox, iconSize: 15) { bar in bar.actions.toggleReader(tab) }
            case .blockedPopups:
                // Chrome's blocked pop-ups icon in the address bar: a window crossed out (#357).
                let tab = m.tabID
                return glyph("blockedPopups", "rectangle.on.rectangle.slash", help: BlockedPopups.buttonTitle(count: m.blockedPopups),
                             width: rightBox, iconSize: 15) { bar in
                    guard let tab else { return }
                    bar.actions.showBlockedPopups(tab, bar.buttonFrameOnScreen("blockedPopups"))
                }
            case .translate:
                // Arc: `character.bubble`, filled on a translated page, "Translation Options" (#310).
                let tab = m.tabID
                return glyph("translate", m.translation?.translated == true ? "character.bubble.fill" : "character.bubble",
                             help: L10n.tr("Translation Options"), width: rightBox, iconSize: 16) { bar in
                    guard let tab else { return }
                    bar.actions.showTranslate(tab, bar.buttonFrameOnScreen("translate"))
                }
            case .extensions where m.kind == .developer:
                // Arc's developer bar has its puzzle piece here, for the Extensions popover; the Site Control Center
                // hangs from the address glyph instead (#944).
                return glyph("extensions", DeveloperExtensionsList.symbol, help: L10n.tr("Extensions"), width: rightBox, iconSize: developerIcon) { bar in
                    bar.actions.showDeveloperExtensions(bar.paneTabID, DeveloperExtensionsAnchor(button: bar.buttons["extensions"]) { [weak bar] in
                        bar?.buttonFrameOnScreen("extensions")
                    })
                }
            case .extensions:
                // Arc's squircle site controls glyph, the one the sidebar's address field draws (CraCore SiteControlsGlyph, #1742).
                return glyph("extensions", SidebarSymbols.siteControls, help: L10n.tr("Extensions"), width: rightBox,
                             iconSize: CGFloat(SiteControlsGlyph.box)) {
                    if let pane = $0.paneTabID { $0.actions.paneExtensionsMenu(pane) } else { $0.actions.showExtensionsMenu() }
                }
            case .addSplit, .splitOptions:
                let options = item == .splitOptions
                let help = options ? L10n.tr("Split View Options") : L10n.tr("Add Split View (⌃⇧=)")
                return glyph(options ? "splitOptions" : "split", "square.split.2x1", help: help, width: rightBox,
                             iconSize: m.kind == .developer ? developerIcon : (m.kind == .normal ? 15.5 : 16),
                             weight: m.kind == .normal ? .medium : .regular) { bar in
                    if options { bar.showSplitMenu(from: bar.buttons["splitOptions"]) }
                    else { bar.actions.performAction("addSplitView") }
                }
            case .closePane:
                let id = paneTabID
                return glyph("close", "xmark", help: L10n.tr("Close this Split Pane (⌃⇧-)"), width: rightBox, iconSize: 14, weight: .medium, tint: m.closeTint) {
                    if let id { $0.actions.closePane(id) }
                }
            }
        }
        let l = bar.left.compactMap { view($0) as? ToolbarGlyphButton }
        rightItems = bar.right
        let r = bar.right.map(view)
        devDivider.layer?.backgroundColor = m.dividerColor.cgColor
        devSecondDivider.layer?.backgroundColor = m.dividerColor.cgColor
        devTrailingDivider.layer?.backgroundColor = m.dividerColor.cgColor
        let used = Set((l as [NSView] + r).map(ObjectIdentifier.init))
        for (k, b) in buttons where !used.contains(ObjectIdentifier(b)) {
            b.removeFromSuperview()
            buttons[k] = nil
        }
        devDivider.isHidden = !r.contains { $0 === devDivider }
        devSecondDivider.isHidden = !r.contains { $0 === devSecondDivider }
        devTrailingDivider.isHidden = devDivider.isHidden || r.last === buttons["inspect"]
        left = l
        right = r

        if m.kind != old.kind || m.tabID != old.tabID || m.kind == .normal && !store.settings.editAddressInPlace {
            urlButton.endEditing(commit: false)
        }
        switch m.kind {
        case .normal, .developer:
            urlButton.isHidden = false
            placeholderLabel.isHidden = true
            // Arc's developer URL has no hover fill (it edits in place on a click).
            let urlHover = m.kind == .developer ? NSColor.clear : m.urlHover
            urlButton.show(lead: m.lead, host: m.host, path: m.path, url: m.url, developer: m.kind == .developer,
                           fg: m.fg, fgDim: m.fgDim, hover: urlHover, copyHover: m.hover, tabID: m.tabID, engine: m.compass)
            urlButton.selection = m.selection
        case .noTab, .emptyPane:
            urlButton.isHidden = true
            placeholderLabel.isHidden = false
            placeholderLabel.textColor = m.placeholder
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        let m = model
        hairline.frame = NSRect(x: 0, y: h - 1, width: w, height: 1)
        stripes.frame = bounds
        editVeil.frame = bounds
        // Buttons are 26 pt boxes on the 32 pt bar, 28 pt on the 40 pt developer bar (Arc).
        let bh: CGFloat = m.kind == .developer ? 28 : 26
        // At 2× the SF arrows sit one pixel above Arc's, with the opposite horizontal bearing to reload.
        let nudge: CGFloat = m.kind == .normal && window?.backingScaleFactor == 2 ? 0.5 : 0
        for (key, b) in buttons {
            switch key {
            case "back", "forward": b.iconOffset = NSPoint(x: -nudge, y: -nudge)
            case "close": b.iconOffset = NSPoint(x: 0, y: -nudge)
            case "reload": b.iconOffset = NSPoint(x: nudge, y: -nudge)
            default: break
            }
            b.cornerRadius = m.kind == .developer ? 6 : 7
            b.iconRowHeight = bh
            b.centresSymbol = m.kind == .developer || key == "close"
        }
        // Right group, from the trailing edge, 5 pt in (Arc 1.171, captures and AX reads 8 Nov 2026):
        // pinned extensions … Split View as 32 pt boxes 4 pt apart (a 36 pt pitch), the last centred
        // 21 pt from the card edge like the left group's first icon. A split pane ends in options and
        // close, edge to edge, 4 pt after the sliders. The developer bar: Extensions, pins, Split View
        // as 28 pt boxes edge to edge, after copy | Capture Window, Capture | Console, Network, Inspect |
        // spaced as in #88.
        let trailingInset: CGFloat = m.kind == .developer ? 5.5 : 5
        var rx = right.isEmpty ? w : w - trailingInset
        var trailing = right
        var devGroup: [NSView] = []
        if m.kind == .developer, let i = trailing.firstIndex(where: { $0 === devDivider }),
           let end = trailing.firstIndex(where: { $0 === buttons["inspect"] }) {
            devGroup = Array(trailing[(i - 1)...end])
            trailing.removeSubrange((i - 1)...end)
        }
        // A narrow bar keeps the address (ToolbarRoom, Arc's …HasRoom): the pins go from the front,
        // then ↻, then the sliders. The Extensions menu still has the pins; ⌘R still reloads.
        let widthOf = { (v: NSView) in (v as? ToolbarGlyphButton)?.width ?? 26 }
        let pins = trailing.filter { v in m.pinned.contains { buttons["ext:" + $0.id] === v } }
        let reload = left.first { $0 === buttons["reload"] }
        let settings = trailing.first { $0 === buttons["extensions"] }
        // The gap after a box (to its right) when the next one along is a box too.
        let isBox = { (v: NSView) in
            m.kind != .developer && (pins.contains { $0 === v } || v === settings || v === self.buttons["split"] || v === self.buttons["splitOptions"])
        }
        let gapAfter = { (items: [NSView], i: Int) -> CGFloat in
            i + 1 < items.count && isBox(items[i]) && isBox(items[i + 1]) ? PaneToolbarView.rightGap : 0
        }
        // The copy glyph goes in every pane at the width where a focused pane loses its sliders
        // (Arc, 3-pane split): judged on that pane's full set, so all panes of a width agree.
        var showsCopy = true
        if m.kind == .normal {
            let fullLeft: CGFloat = 2.5 + 3 * 37 + 6
            let fullRight: CGFloat = (m.inSplit ? 5 + 32 + 32 + 4 : 5 + 32 + 4) + 32 + 6
            let fullRoom = w - fullLeft - fullRight - 2 * (8 + 6)
            showsCopy = !ToolbarRoom.plan(pins: [], reload: 37, settings: 32 + PaneToolbarView.rightGap, needed: urlButton.idealWidth(withCopy: true),
                                          room: fullRoom).hidesSettings
        }
        urlButton.showsCopy = showsCopy
        var plan = ToolbarRoom.Plan()
        if m.kind == .normal {
            let start: CGFloat = 2.5
            let leftEnd = left.isEmpty ? 0 : start + left.reduce(0) { $0 + widthOf($1) }
            // Broken into sub-expressions: newer Swift type-checkers time out on the one-liner.
            let trailingWidth: CGFloat = trailing.indices.reduce(0) { $0 + widthOf(trailing[$1]) + gapAfter(trailing, $1) }
            let leftWidth: CGFloat = leftEnd + (left.isEmpty ? 0 : 6)
            let room = rx - trailingWidth - 6 - leftWidth - 2 * (8 + 6)
            // Each hidden box frees its width and the gap after it.
            let slot = { (v: NSView) -> CGFloat in
                let i = trailing.firstIndex { $0 === v }!
                return widthOf(v) + gapAfter(trailing, i)
            }
            plan = ToolbarRoom.plan(pins: pins.map(slot), reload: reload.map(widthOf), settings: settings.map(slot),
                                    needed: urlButton.idealWidth, room: room)
        }
        for (i, v) in pins.enumerated() { v.isHidden = i < plan.hiddenPins }
        reload?.isHidden = plan.hidesReload
        settings?.isHidden = plan.hidesSettings
        let dropped: [NSView] = Array(pins.prefix(plan.hiddenPins)) + (plan.hidesSettings ? settings.map { [$0] } ?? [] : [])
        trailing.removeAll { v in dropped.contains { $0 === v } }
        // Left group: icons edge to edge, the first (toggle or ←) centred 21 pt from the card edge (Arc 1.171).
        var x: CGFloat = m.kind == .emptyPane ? 1 : 2.5
        let shownLeft = left.filter { !(plan.hidesReload && $0 === reload) }
        for b in shownLeft {
            b.frame = NSRect(x: x, y: (h - bh) / 2, width: b.width, height: bh)
            x += b.width
        }
        let leftEnd = shownLeft.isEmpty ? 0 : x
        func placeButton(_ view: NSView) {
            let width = widthOf(view)
            rx -= width
            view.frame = NSRect(x: rx, y: (h - bh) / 2, width: width, height: bh)
        }
        for (i, v) in trailing.enumerated().reversed() {
            rx -= gapAfter(trailing, i)
            placeButton(v)
        }
        if !devGroup.isEmpty {
            // Reserve room for the site control and address in narrow split panes.
            let toolsWidth = devGroup.reduce(CGFloat.zero) { total, view in
                total + (view === devDivider ? 28 : view === devSecondDivider ? 17 : widthOf(view))
            }
            let compact = m.inSplit && rx < toolsWidth + 16 + 80
            for view in devGroup { view.isHidden = compact && view !== buttons["copy"] }
            if compact { devGroup.removeAll { $0.isHidden } }

            // Centre each rule between its neighbours, preserving the group spacing (#88, #1295).
            func placeRule(_ rule: NSView, span: CGFloat) {
                rx -= span
                let frame = NSRect(x: rx + (span - 1) / 2, y: (h - 20) / 2, width: 1, height: 20)
                rule.frame = backingAlignedRect(frame, options: .alignAllEdgesNearest)
            }
            if !trailing.isEmpty { placeRule(devTrailingDivider, span: 16) }
            for v in devGroup.reversed() {
                if v === devDivider { placeRule(v, span: 28) }
                else if v === devSecondDivider { placeRule(v, span: 17) }
                else { placeButton(v) }
            }
        }
        let rightStart = rx
        // The middle, between the groups with the HStack's 6 pt spacing around it.
        let a = leftEnd + (left.isEmpty ? 0 : 6), b = rightStart - (right.isEmpty ? 0 : 6)
        wideAddressStart = a + 8
        switch m.kind {
        case .normal:
            // Arc centres the address on the bar, not between the button groups, and moves it only as far as it must to
            // keep clear of either group (#1357). Edited in place it widens about the middle to show the whole URL, so
            // the text you clicked stays where it was instead of jumping to the bar's left end.
            let f = ToolbarAddressPlacement.frame(shown: urlButton.idealWidth, full: urlButton.editingWidth, editing: urlButton.isEditing,
                                                  barWidth: bounds.width, leftEnd: a, rightStart: b, copyWidth: urlButton.engineLead + urlButton.lead)
            urlButton.frame = NSRect(x: f.x, y: (h - 28) / 2, width: f.width, height: 28)
        case .developer:
            // Arc's address field (contentPanelTextField) runs from its 8 pt lead to 7 pt before
            // Copy Link (Arc 1.170, #88); it has no hover, so only clicks and long URLs see its width.
            let start = a + 8
            urlButton.frame = NSRect(x: start, y: (h - 28) / 2, width: max(0, rightStart - 7 - start), height: 28)
        case .noTab, .emptyPane:
            let s = placeholderLabel.intrinsicContentSize
            let pw = min(ceil(placeholderLabel.attributedStringValue.size().width), max(0, b - a))
            placeholderLabel.frame = NSRect(x: a + (b - a - pw) / 2 - SidebarText.inset, y: (h - s.height) / 2,
                                            width: pw + 2 * SidebarText.inset, height: s.height)
        }
    }

    // MARK: Actions

    private func navigate(_ what: String) {
        if let id = paneTabID { actions.paneNavigate(id, what); return }
        switch what {
        case "goBack": actions.goBack()
        case "goForward": actions.goForward()
        default: actions.reload()
        }
    }

    /// Arc: the developer bar edits its full URL in place (ContentPanelTextField, GitHub #42); every
    /// other bar opens the command bar, unless Settings ▸ Tabs' "Edit the address in place" is on.
    private func editURL() {
        let hasTab = (model.kind == .normal || model.kind == .developer) && !urlButton.isHidden
        if SidebarAddressEdit.toolbarClick(developer: model.kind == .developer, editInPlace: store.settings.editAddressInPlace,
                                           suggestionsUnder: store.settings.suggestionsUnderToolbarAddress, hasTab: hasTab) == .editInPlace {
            // A split pane's bar edits its own tab: the pane takes the focus first, as Copy does.
            if let id = paneTabID { actions.focusPane(id) }
            urlButton.beginEditing()
            return
        }
        if let id = paneTabID { actions.editPaneURL(id) } else { actions.openCommandBar(model.kind == .noTab ? .newTab : .editURL) }
    }

    private func copyURL() {
        if let id = paneTabID { actions.focusPane(id) }
        actions.performAction("copyURL")
    }

    /// Arc's menu on the toolbar address (Arc 1.172.1): Copy URL, Capture…, Capture Full Page,
    /// Manage Extensions…, then Show Full URL / Hide Full URL for the normal bar (the developer
    /// bar always shows it) and Hide Toolbar. Arc's Share ▸ is in the Site Control Center here, and
    /// Shared Quotes go through arc.net, so neither is listed.
    private func addressMenu() -> NSMenu? {
        guard model.kind == .normal || model.kind == .developer else { return nil }
        let menu = NSMenu()
        let focus = { [weak self] in if let id = self?.paneTabID { self?.actions.focusPane(id) } }
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Copy URL"), shortcut: "copyURL", { [weak self] in self?.copyURL() }))
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Capture…"), shortcut: "capturePage", { [weak self] in focus(); self?.actions.performAction("capturePage") }))
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Capture Full Page"), shortcut: "captureFullPage", { [weak self] in focus(); self?.actions.performAction("captureFullPage") }))
        menu.addItem(.separator())
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Manage Extensions…"), { [weak self] in self?.actions.performAction("manageExtensions") }))
        menu.addItem(.separator())
        if model.kind == .normal {
            let full = store.settings.toolbarShowsFullURL
            menu.addItem(ToolbarMenuAction.item(full ? L10n.tr("Hide Full URL") : L10n.tr("Show Full URL"), { [weak self] in
                self?.store.settings.toolbarShowsFullURL.toggle()
            }))
        }
        // The page's own toolbar, not a split pane's or the developer bar: those never hide.
        if ui.splitPaneIDs.count <= 1, model.kind == .normal {
            let hides = ToolbarMenuAction.item(L10n.tr("Automatically Hide Toolbar"), { [weak self] in self?.store.settings.autoHideToolbar.toggle() })
            hides.state = store.settings.autoHideToolbar ? .on : .off
            menu.addItem(hides)
        }
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Hide Toolbar"), shortcut: "toggleToolbar", { [weak self] in self?.store.settings.showToolbar = false }))
        return menu
    }

    private func showSplitMenu(from view: NSView?) {
        guard let id = paneTabID, let view else { return }
        // A hovered pane's options act on that pane: Copy Link and Flip read the focused one.
        actions.focusPane(id)
        splitMenu(for: id).popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    /// A drag on the bar in a split of two or more lifts the pane out, to land where it is let go (PaneMoveDrag). True when it took the drag (the window must not move).
    fileprivate func dragPane(_ event: NSEvent) -> Bool {
        guard let id = paneTabID, (store.splitContaining(id)?.children.count ?? 0) >= 2 else { return false }
        return paneMove.drag(event, began: { [weak self] in
            self?.actions.focusPane(id)
            NSCursor.closedHand.push()
            CraLog.note("pane drag from toolbar")
            self?.actions.beginPaneMove()
        }, move: { [weak self] point in self?.actions.movePane(id, point) })
    }

    /// The press that ends was a pane drag: true, and the hand cursor goes.
    fileprivate func endPaneMove() -> Bool {
        guard paneMove.finish() else { return false }
        NSCursor.pop()
        actions.endPaneMove()
        return true
    }

    /// The pane's Split View Options menu (scenarios read it through `debug?paneSplitMenu`).
    func splitMenu(for id: UUID) -> NSMenu {
        let menu = NSMenu()
        // Links ▸ "Stack panes in a split" (not in Arc): the layouts first, this pane the big one in a main layout.
        if let layouts = SplitLayoutMenu.section(store: store, pane: id, choose: { [weak self] in self?.actions.applySplitLayout($0, id) }) {
            layouts.items.forEach(menu.addItem)
            menu.addItem(.separator())
        }
        menu.addItem(ToolbarMenuAction.item(L10n.tr("Separate Tab from Split"), shortcut: "separateFromSplit", { [weak self] in self?.actions.separatePane(id) }))
        // Two panes trade places (#1417): the old layout picker did it for a split of two, by making this pane the big one.
        switch SplitPaneSwap.menuEntry(pane: id, children: store.splitContaining(id)?.children ?? []) {
        case .swap(let other)?:
            menu.addItem(ToolbarMenuAction.item(SplitPaneSwap.swapTitle, { [weak self] in self?.actions.swapPanes(id, other) }))
        case .swapWith(let others)?:
            let item = NSMenuItem(title: SplitPaneSwap.swapWithTitle, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: SplitPaneSwap.swapWithTitle)
            for other in others {
                let title = store.item(other)?.displayTitle ?? L10n.tr("Untitled")
                sub.addItem(ToolbarMenuAction.item(title.isEmpty ? L10n.tr("Untitled") : title, { [weak self] in self?.actions.swapPanes(id, other) }))
            }
            item.submenu = sub
            menu.addItem(item)
        case nil:
            break
        }
        let items: [(String, String, () -> Void)?] = [
            (L10n.tr("Flip Split View Orientation"), "flipSplitOrientation", { [weak self] in self?.actions.performAction("flipSplitOrientation") }),
            nil,
            (L10n.tr("Copy Link"), "copyURL", { [weak self] in self?.actions.performAction("copyURL") }),
            nil,
            (L10n.tr("Close this Split Pane"), "closeSplitPane", { [weak self] in self?.actions.closePane(id) }),
        ]
        for entry in items {
            guard let (title, shortcut, run) = entry else { menu.addItem(.separator()); continue }
            menu.addItem(ToolbarMenuAction.item(title, shortcut: shortcut, run))
        }
        return menu
    }

    // Arc 1.170 opens the command bar from the address only (ToolbarURLButton) or the no-tab
    // placeholder; a click on the bar's empty space just focuses its pane (GitHub #88), and a
    // drag moves the window.
    override var mouseDownCanMoveWindow: Bool { false }
    /// In a split of two or more panes, dragging the bar's empty space moves the pane (`PaneMoveDrag`),
    /// not the window (#2711). Exclude the bar from macOS's title-bar window-move region so WindowServer
    /// does not drag the window along with it.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect {
        PaneBar.excludesTitlebarWindowDrag(inSplit: model.inSplit) ? bounds : .zero
    }
    private func resetTitlebarDragMargins() {
        guard let window else { return }
        let sel = NSSelectorFromString("_resetDragMargins")
        if window.responds(to: sel) { window.perform(sel) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesClickFromChildWindow }
    override func mouseDown(with event: NSEvent) { press.begin(event); paneMove.begin(event) }
    override func mouseDragged(with event: NSEvent) { if !dragPane(event) { press.drag(event) } }
    override func mouseUp(with event: NSEvent) {
        if endPaneMove() { _ = press.finish(); return }
        guard press.finish() else { return }
        if !placeholderLabel.isHidden, placeholderLabel.frame.contains(convert(event.locationInWindow, from: nil)) {
            editURL()
        } else if TitleBarDoubleClick.runs(clickCount: event.clickCount, dragged: false) {
            // The bar stands in for the hidden title bar: a double click on its empty part zooms (or minimizes) the
            // window as macOS is set to, as the sidebar's top and the strip above the card do (#685).
            (window as? CraWindow)?.performTitleDoubleClickAction()
        } else if let id = paneTabID {
            actions.focusPane(id)
        }
    }
}

extension NSEvent {
    /// A mouse button going down or up: focus offered while this is the current event comes from a click.
    var isPointerPress: Bool {
        [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].contains(type)
    }

    /// The middle button going down, dragged or up. `buttonNumber` raises for an event that isn't the mouse's.
    var isMiddleClick: Bool {
        [.otherMouseDown, .otherMouseDragged, .otherMouseUp].contains(type) && buttonNumber == 2
    }
}

extension ToolbarKeyboard {
    /// Whether this key, pressed on a focused toolbar button, presses it.
    static func presses(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        return presses(characters: event.characters ?? "", command: flags.contains(.command), option: flags.contains(.option),
                       control: flags.contains(.control))
    }
}

private final class ToolbarMenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }

    /// `shortcut` names the KeyBindings command whose keys the row shows (#89).
    @MainActor static func item(_ title: String, shortcut: String? = nil, _ run: @escaping () -> Void) -> NSMenuItem {
        let a = ToolbarMenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = a
        item.representedObject = a
        if let shortcut { item.showShortcut(of: shortcut) }
        return item
    }
}

/// ToolbarIcon / ToolbarImageButton: a glyph (or an extension's icon) with a rounded hover fill.
final class ToolbarGlyphButton: NSView {
    var action: () -> Void = {}
    /// Only a pinned extension can initiate or accept a reorder, on its own surface and profile.
    struct PinIdentity: Equatable {
        let id: String
        let profile: String
    }
    var pinIdentity: (() -> PinIdentity?)?
    private var pinPress: (identity: PinIdentity, point: NSPoint, posted: Bool)?
    private var pinDragged = false
    private final class PinGhost: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private var pinGhost: PinGhost?
    private weak var pinDropTarget: ToolbarGlyphButton?
    private var pinPreviewButtons: [ToolbarGlyphButton] = []
    private static let pinPreviewKey = "pin-reorder-preview"
    /// Right-click menu (a pinned extension's icon options).
    var menuProvider: (() -> NSMenu?)?
    /// Right-click, ⌃-click or a held press (ButtonHold): Back and Forward's history (#416).
    var secondaryAction: ((NSView) -> Void)?
    /// A middle click presses it as a click does (Reload, whose action tells the two apart: ReloadClick).
    var takesMiddleClick = false
    private let hold = ButtonHold()
    private(set) var width: CGFloat = 26
    private let imageView = NSImageView()
    private var tip: ArcTooltipAnchorView?
    private var enabled = true
    private var contextClick = false
    private var receivedMouseDown = false
    /// Arc turns the refresh arrow while it is pressed (NSImageView.pressTurn).
    private var turnsOnPress = false
    fileprivate var fadesOnHover = false
    private var hovering = false { didSet { if hovering != oldValue { refreshFill(animated: true) } } }
    private var shown: (String?, NSImage?, CGFloat, NSColor, Bool, NSFont.Weight)?
    /// The symbol it shows, for scenarios.
    var debugSymbol: String { shown?.0 ?? "-" }
    /// Scenarios (#1742): "<symbol> <w>x<h>", the glyph and the size of the image it draws.
    var debugGlyph: String {
        let size = imageView.image?.size ?? .zero
        return "\(debugSymbol) \(Int(size.width))x\(Int(size.height))"
    }
    /// Scenarios: whether a click does something (a dimmed button's doesn't).
    var debugEnabled: Bool { enabled }
    private var hover = NSColor.white.withAlphaComponent(0.1)
    private var iconBox: NSSize?
    fileprivate var iconOffset = NSPoint.zero
    var cornerRadius: CGFloat = 7 { didSet { layer?.cornerRadius = cornerRadius } }
    /// Pinned extensions use the address field's press when they appear in the sidebar.
    var scalesOnPress = false
    /// The fill while not hovered (the sidebar's pinned extension grid draws its cells like tiles).
    var restFill: NSColor = .clear { didSet { refreshFill() } }
    /// Use the symbol’s alignment rect rather than its padded image bounds on the developer bar.
    var centresSymbol = false { didSet { if oldValue != centresSymbol { needsLayout = true } } }
    /// The height an extension icon is centred in, from the bottom (the toolbar sets its button height;
    /// the sidebar pill keeps the 26 pt it was laid out with).
    var iconRowHeight: CGFloat = 26 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        imageView.imageScaling = .scaleNone
        imageView.setAccessibilityElement(false)
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Keyboard and VoiceOver (ToolbarKeyboard)

    /// What VoiceOver calls the button: its tooltip without the shortcut.
    private var axLabel = ""

    /// The keyboard can focus the button (Tab with Full Keyboard Access); a click never does, so
    /// clicking Back leaves the keys with the page.
    override var acceptsFirstResponder: Bool {
        ToolbarKeyboard.takesFocus(enabled: enabled, byClick: NSApp.currentEvent?.isPointerPress == true)
    }
    override var canBecomeKeyView: Bool {
        ToolbarKeyboard.tabStops(fullKeyboardAccess: NSApp.isFullKeyboardAccessEnabled, enabled: enabled) && super.canBecomeKeyView
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if enabled, pinIdentity?() != nil, modifiers == .option, event.keyCode == 123 || event.keyCode == 124 {
            _ = movePinByKeyboard(event.keyCode == 123 ? -1 : 1)
            return
        }
        guard enabled, ToolbarKeyboard.presses(event) else { return super.keyDown(with: event) }
        action()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        // Pins intentionally have no hover tooltip; VoiceOver still needs their names.
        if axLabel.isEmpty, let pin = pinIdentity?() {
            return ExtensionStore.shared.entries.first { $0.extensionID == pin.id }?.name ?? L10n.tr("Extensions")
        }
        return axLabel
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard enabled, pinIdentity?() != nil else { return nil }
        var actions: [NSAccessibilityCustomAction] = []
        if pinNeighbor(-1) != nil {
            actions.append(NSAccessibilityCustomAction(name: L10n.tr("Move Left")) { [weak self] in
                self?.movePinByKeyboard(-1) ?? false
            })
        }
        if pinNeighbor(1) != nil {
            actions.append(NSAccessibilityCustomAction(name: L10n.tr("Move Right")) { [weak self] in
                self?.movePinByKeyboard(1) ?? false
            })
        }
        return actions.isEmpty ? nil : actions
    }
    override func isAccessibilityEnabled() -> Bool { enabled }
    override func accessibilityPerformPress() -> Bool {
        guard enabled else { return false }
        action()
        return true
    }

    /// The double-headed ↻'s turn at either end of a load (#1733).
    func spin(_ direction: RefreshButton.Spin) { imageView.spin(direction) }

    /// `animated` swaps another symbol in the way Arc swaps refresh and stop.
    func configure(symbol: String?, image: NSImage?, help: String, enabled: Bool, width: CGFloat, iconSize: CGFloat,
                   weight: NSFont.Weight = .regular, tint: NSColor,
                   hover: NSColor = .white.withAlphaComponent(0.1), animated: Bool = false, disabledOpacity: CGFloat = 0.4) {
        let tint = enabled || symbol == nil ? tint : tint.withAlphaComponent(tint.alphaComponent * disabledOpacity)
        self.width = width
        self.enabled = enabled
        self.hover = hover
        if shown == nil || shown!.0 != symbol || shown!.1 !== image || shown!.2 != iconSize || shown!.3 != tint || shown!.4 != enabled
            || shown!.5 != weight {
            let was = shown?.0
            shown = (symbol, image, iconSize, tint, enabled, weight)
            if let symbol {
                imageView.imageScaling = .scaleNone
                let glyph = SidebarSymbols.image(symbol, size: iconSize, weight: weight)
                if animated, was != nil, was != symbol { imageView.swapSymbol(glyph) } else { imageView.image = glyph }
                turnsOnPress = animated && symbol == "arrow.clockwise"
                imageView.contentTintColor = tint
            } else {
                imageView.imageScaling = .scaleProportionallyUpOrDown
                imageView.image = image ?? SidebarSymbols.image("puzzlepiece.extension", size: iconSize)
                // A monochrome extension icon (ExtensionStore.toolbarIcon) is a template: the bar's ink.
                imageView.contentTintColor = image == nil || image?.isTemplate == true ? tint : nil
            }
            // An icon in its own colours can't be tinted grey: a disabled one fades instead.
            imageView.alphaValue = symbol == nil && !enabled ? 0.35 : 1
        }
        iconBox = symbol == nil ? NSSize(width: iconSize, height: iconSize) : nil
        needsLayout = true
        axLabel = TooltipShortcut.split(help).0
        if help.isEmpty {
            tip?.removeFromSuperview()
            tip = nil
        } else if let tip {
            (tip.text, tip.keys) = TooltipShortcut.split(help)
        } else {
            tip = ArcTooltipAnchorView.attach(to: self, help: help)
        }
        refreshFill()
    }

    override func layout() {
        super.layout()
        noteFocusRingMaskChanged()
        if centresSymbol, iconBox == nil, let image = imageView.image {
            let alignment = image.alignmentRect
            let origin = NSPoint(x: bounds.midX - alignment.midX, y: bounds.midY - alignment.midY + iconOffset.y)
            imageView.frame = backingAlignedRect(NSRect(origin: origin, size: image.size), options: .alignAllEdgesNearest)
            return
        }
        let h = bounds.height
        imageView.frame = iconBox.map { NSRect(x: (bounds.width - $0.width) / 2, y: (iconRowHeight - $0.height) / 2, width: $0.width, height: $0.height) }
            ?? NSRect(origin: iconOffset, size: NSSize(width: width, height: h))
    }

    private func refreshFill(animated: Bool = false) {
        let fill = pinGhost != nil ? NSColor.clear : ((enabled && hovering) ? hover : restFill)
        SidebarHoverFade.fill(fill.cgColor, on: layer, fade: animated && fadesOnHover ? .field : nil)
    }

    override var mouseDownCanMoveWindow: Bool { false }
    /// Edge to edge the bar lies in the hidden title bar's band, where AppKit zooms the window for a double click on a
    /// plain view. A control keeps its own presses by answering this, as NSControl does: two quick clicks on Back go
    /// back twice.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // A scenario posts a pin press to the background test window, as it does a favorite's.
        (pinIdentity?() != nil && event.map(TestGesture.posted) == true) || takesClickFromChildWindow
    }
    /// The button takes its clicks itself: AppKit asks the hit view about the first click, and
    /// that was the glyph's image view.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }

    var onHover: ((Bool) -> Void)?
    var onPress: (() -> Void)?

    override func mouseEntered(with event: NSEvent) { pointerHoverChecked(true) }
    override func mouseExited(with event: NSEvent) { pointerHoverChecked(false) }
    private func scaleForPress(_ on: Bool) {
        guard scalesOnPress, let layer else { return }
        SidebarPressFill.scaleButton(layer, pressed: on, animated: window != nil)
    }

    /// Siblings in persisted pin order, excluding hidden or unrelated buttons. The visual preview
    /// leaves their real frames untouched, so the drop slots never move under the pointer.
    private func pinButtons(for identity: PinIdentity) -> [ToolbarGlyphButton] {
        guard let parent = superview else { return [] }
        let siblings = parent.subviews.compactMap { $0 as? ToolbarGlyphButton }.filter {
            !$0.isHiddenOrHasHiddenAncestor && !$0.shownRect.isEmpty
        }
        return ExtensionStore.shared.pinnedIDs(inProfile: identity.profile).compactMap { id in
            siblings.first { $0.pinIdentity?() == PinIdentity(id: id, profile: identity.profile) }
        }
    }

    private func pinNeighbor(_ offset: Int) -> ToolbarGlyphButton? {
        guard let identity = pinIdentity?() else { return nil }
        let buttons = pinButtons(for: identity)
        guard let index = buttons.firstIndex(where: { $0 === self }), buttons.indices.contains(index + offset) else { return nil }
        return buttons[index + offset]
    }

    @discardableResult
    private func movePinByKeyboard(_ offset: Int) -> Bool {
        guard let pin = pinIdentity?(), let target = pinNeighbor(offset)?.pinIdentity?(), pinPress == nil else { return false }
        ExtensionStore.shared.movePinned(pin.id, onto: target.id, inProfile: pin.profile)
        return true
    }

    /// The drag remains local to the row or grid. Never move a pin in another surface/profile,
    /// even if the space or pane changes before mouse-up.
    private func pinTarget(at point: NSPoint) -> ToolbarGlyphButton? {
        guard let pinPress, pinIdentity?() == pinPress.identity, let parent = superview,
              !isHiddenOrHasHiddenAncestor else { return nil }
        let location = parent.convert(point, from: nil)
        return pinButtons(for: pinPress.identity).first { $0 !== self && $0.frame.contains(location) }
    }

    /// A presentation-only position animation: a sibling slides into a vacant original slot,
    /// not into a moving hit rectangle. Retarget from its presentation position on quick reversals.
    /// No persistence or model notifications happen until mouse-up.
    private func previewPin(_ button: ToolbarGlyphButton, in slot: ToolbarGlyphButton?, animated: Bool) {
        guard let layer = button.layer else { return }
        let destination = slot?.layer?.position ?? layer.position
        let current = layer.presentation()?.position ?? layer.position
        layer.removeAnimation(forKey: Self.pinPreviewKey)
        if destination == layer.position && (!animated || current == destination) { return }
        let slide = CABasicAnimation(keyPath: "position")
        slide.fromValue = animated ? current : destination
        slide.toValue = destination
        // Core Animation treats zero duration as an implicit default. A static, one-frame
        // preview gives Reduce Motion users the same gap without a positional transition.
        slide.duration = animated ? 0.16 : 0.001
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        slide.isRemovedOnCompletion = destination == layer.position
        slide.fillMode = .forwards
        layer.add(slide, forKey: Self.pinPreviewKey)
    }

    private func updatePinPreview(_ target: ToolbarGlyphButton?, identity: PinIdentity) {
        let original = pinButtons(for: identity)
        var preview = original
        if let target, let from = original.firstIndex(where: { $0 === self }),
           let to = original.firstIndex(where: { $0 === target }) {
            preview.remove(at: from)
            preview.insert(self, at: to)
        }
        let animated = !ReduceMotion.isOn
        for button in pinPreviewButtons where !original.contains(where: { $0 === button }) {
            previewPin(button, in: nil, animated: false)
        }
        pinPreviewButtons = original.filter { $0 !== self }
        var shifted = 0
        for (index, button) in preview.enumerated() where button !== self {
            let slot = original[index]
            previewPin(button, in: slot, animated: animated)
            if slot !== button,
               let animation = button.layer?.animation(forKey: Self.pinPreviewKey) as? CABasicAnimation,
               let point = animation.toValue as? NSPoint, point == slot.layer?.position,
               (animated ? animation.duration == 0.16 : (animation.fromValue as? NSPoint) == point) { shifted += 1 }
        }
        if let target, let id = target.pinIdentity?()?.id {
            // The test scenario observes the transient order, including before the model is saved.
            if pinPress?.posted == true {
                let shown = preview.compactMap { $0.pinIdentity?()?.id }.joined(separator: ",")
                let saved = ExtensionStore.shared.pinnedIDs(inProfile: identity.profile).joined(separator: ",")
                CraLog.note("pin preview \(id): shown=\(shown) saved=\(saved) shifted=\(shifted)")
            }
        }
    }

    private func updatePinDrag(at point: NSPoint) {
        guard let pinPress, pinIdentity?() == pinPress.identity, let parent = superview,
              !isHiddenOrHasHiddenAncestor else {
            clearPinDrag()
            return
        }
        if pinGhost == nil, let image = imageView.image {
            let ghost = PinGhost()
            ghost.image = image
            ghost.imageScaling = imageView.imageScaling
            ghost.contentTintColor = imageView.contentTintColor
            ghost.setAccessibilityElement(false)
            parent.addSubview(ghost, positioned: .above, relativeTo: nil)
            pinGhost = ghost
            imageView.isHidden = true
            refreshFill()
        }
        let start = parent.convert(pinPress.point, from: nil), now = parent.convert(point, from: nil)
        pinGhost?.frame = imageView.convert(imageView.bounds, to: parent).offsetBy(dx: now.x - start.x, dy: now.y - start.y)
        let target = pinTarget(at: point)
        if target !== pinDropTarget {
            pinDropTarget = target
            updatePinPreview(target, identity: pinPress.identity)
        }
    }

    private func clearPinDrag(animated: Bool = false) {
        for button in pinPreviewButtons {
            previewPin(button, in: nil, animated: animated && !ReduceMotion.isOn)
        }
        pinPreviewButtons = []
        pinDropTarget = nil
        pinGhost?.removeFromSuperview()
        pinGhost = nil
        imageView.isHidden = false
        pinPress = nil
        refreshFill()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { clearPinDrag() }
    }

    override func mouseDown(with event: NSEvent) {
        clearPinDrag()
        pinDragged = false
        onPress?()
        receivedMouseDown = true
        if hold.down(event, enabled: enabled, secondary: secondaryAction.map { f in { [weak self] in if let self { f(self) } } }) {
            contextClick = true
            return
        }
        contextClick = event.modifierFlags.contains(.control) && menuProvider != nil
        if contextClick, let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        if !contextClick, event.type == .leftMouseDown, let pin = pinIdentity?() {
            pinPress = (pin, event.locationInWindow, TestGesture.posted(event))
        }
        if !contextClick, enabled {
            scaleForPress(true)
            if turnsOnPress { imageView.pressTurn(true) }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if pinDragged, pinPress == nil { return }
        if let pinPress, !contextClick {
            let point = event.locationInWindow
            if !pinDragged, hypot(point.x - pinPress.point.x, point.y - pinPress.point.y) > 3 {
                pinDragged = true
                scaleForPress(false)
            }
            if pinDragged {
                updatePinDrag(at: point)
                return
            }
        }
        guard !contextClick, enabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        scaleForPress(inside)
        if turnsOnPress { imageView.pressTurn(inside) }
    }
    override func mouseUp(with event: NSEvent) {
        scaleForPress(false)
        if turnsOnPress { imageView.pressTurn(false) }
        let pressedHere = receivedMouseDown
        receivedMouseDown = false
        let dragged = pinDragged
        let pin = pinPress?.identity
        let target = dragged ? pinTarget(at: event.locationInWindow)?.pinIdentity?() : nil
        clearPinDrag(animated: dragged && target == nil)
        pinDragged = false
        if hold.up() { return }
        if dragged {
            if let pin, let target {
                ExtensionStore.shared.movePinned(pin.id, onto: target.id, inProfile: pin.profile)
            }
            return  // A finished or cancelled drag never runs the extension.
        }
        // A popup can consume the down that dismisses it; its up still reaches this view.
        guard pressedHere else { return }
        if !contextClick, enabled, bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func otherMouseDown(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseDown(with: event) : super.otherMouseDown(with: event)
    }
    override func otherMouseDragged(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseDragged(with: event) : super.otherMouseDragged(with: event)
    }
    override func otherMouseUp(with event: NSEvent) {
        takesMiddleClick && event.isMiddleClick ? mouseUp(with: event) : super.otherMouseUp(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        guard enabled, let secondaryAction else { return super.rightMouseDown(with: event) }
        secondaryAction(self)
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// The URL in the middle of the bar: Arc's Copy Current URL glyph and the host (the dimmer path
/// after it with Show Full URL; the full URL in monospace after a lock in developer mode).
final class ToolbarURLButton: NSView, NSTextFieldDelegate {
    var action: () -> Void = {}
    /// The link glyph's own click (Copy Current URL) and the address's right-click menu.
    var onCopy: () -> Void = {}
    /// A click on the developer bar's glyph (the lock, or "i" over http): the Site Control Center, as Arc's (#942, #944).
    var onSiteControls: () -> Void = {}
    /// A click on the compass before the link glyph (SafariEngineNotice): the Safari part of the Site Control Center.
    var onSafariEngine: () -> Void = {}
    /// The developer bar's glyph, by its SF Symbol name.
    private(set) var developerGlyph = ""

    /// cra://debug?developerBar: the developer bar's glyph (symbol, point size, red or not), the pointer over it as a move
    /// there sets it and the hover fill it then shows, the URL's font size and the tooltip's text (#1731).
    func debugDeveloperBar() -> String {
        guard developer else { return "not a developer bar" }
        let was = region
        region = region(at: NSPoint(x: icon.frame.midX, y: icon.frame.midY))
        let fill = siteFill.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? 0
        let hovered = "\(region == .site ? "site" : "\(region)") fill=\(String(format: "%.2f", Double(fill)))"
        region = was
        let red = icon.contentTintColor == NSColor(DeveloperBarAddress.insecureRed)
        let font = label.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        return "glyph=\(developerGlyph) pt=\(Int(icon.image?.size.height ?? 0)) red=\(red ? 1 : 0) hover=\(hovered) box=\(Int(siteFill.frame.width))x\(Int(siteFill.frame.height)) font=\(Int(font?.pointSize ?? 0)) tip=\"\(tip.text)\""
    }

    /// cra://debug?developerGlyph: the glyph's name, after a click on it.
    func debugPressDeveloperGlyph() -> String {
        guard developer else { return "not a developer bar" }
        onSiteControls()
        return developerGlyph
    }
    var menuProvider: (() -> NSMenu?)?
    /// Developer mode's in-place address field: the text Return submits, and editing starting/ending.
    var onCommit: (String) -> Void = { _ in }
    var onEditingChange: (Bool) -> Void = { _ in }
    /// Developer mode: the first edit hands the text and its caret to the suggestions panel over the bar (#1736).
    var onSuggest: (String, Int) -> Void = { _, _ in }
    var selection = NSColor.selectedTextBackgroundColor
    private var field: NSTextField?
    /// The tab the bar shows, and what an edit left on the bar when the keys went elsewhere (Arc, #1736).
    private var tabID: UUID?
    private(set) var draft: DeveloperAddressEdit.Draft?
    /// The text the field started with: an edit that changes it opens the suggestions (#1736).
    private var editStart = ""
    /// Where the click that starts an edit landed: the caret goes there, as Arc's (#1736).
    private var clickInWindow: NSPoint?
    /// The window's field editor is shared: its colours go back when the edit ends (FieldEditorTint).
    private let editorTint = FieldEditorTint()
    private var resignObserver: NSObjectProtocol?
    private var url = ""
    private var ink = NSColor.white
    private var press = WindowDragGesture(source: "toolbar address")
    /// The pane's bar: a drag on the address moves the pane in a split as the bar's does (#1417).
    private var bar: PaneToolbarView? {
        var v = superview
        while let view = v, !(view is PaneToolbarView) { v = view.superview }
        return v as? PaneToolbarView
    }
    private var contextClick = false
    private let content = NSView()
    private let icon = NSImageView()
    private let label = NSTextField.sidebarLabel(size: 13)
    private let tip: ArcTooltipAnchorView
    private let copyTip: ArcTooltipAnchorView
    private var developer = false
    /// The service Safari's engine plays the page for, nil for a Chromium page: Cra's compass before the link glyph, in
    /// a 24 pt box of its own as Arc's glyph is, 22 pt before it. Arc had no Safari engine and no such mark.
    private var engine: String?
    private let compass = NSImageView()
    private let compassFill = NSView()
    private let compassTip: ArcTooltipAnchorView
    /// The notice hangs from the compass: it is lit as under the pointer.
    private var compassLit = false { didSet { if compassLit != oldValue { refreshFill() } } }
    private static let compassStep: CGFloat = 22
    /// Where the copy glyph's box starts: after the compass, on a page Safari's engine plays.
    fileprivate var engineLead: CGFloat { split && engine != nil ? Self.compassStep : 0 }

    /// The bar's glyph and address in window coordinates, for the panel ⌘L opens over them (#663 follow-up; any bar's with
    /// ToolbarAddressPanel), and the address's font.
    var addressParts: (icon: NSRect, text: NSRect, image: NSImage?, tint: NSColor?, font: NSFont)? {
        guard window != nil, field == nil else { return nil }
        return (icon.convert(icon.bounds, to: nil), label.convert(label.bounds, to: nil), icon.image, icon.contentTintColor,
                label.font ?? Self.addressFont)
    }
    private var hover = NSColor.white.withAlphaComponent(0.08)
    private var copyHover = NSColor.white.withAlphaComponent(0.1)
    /// Arc's normal bar (1.171, #88): the glyph is a 24 pt button of its own and the host has its
    /// own pill, 24 pt tall, starting 20 pt in with the text 7 pt inside it. Each has its own hover;
    /// the pointer picks one where they meet. The developer bar is one piece.
    private var split = false
    /// Arc drops the copy glyph in a narrow pane, at the width where the sliders go (GitHub #178).
    var showsCopy = true {
        didSet {
            guard showsCopy != oldValue else { return }
            for v in [icon, copyFill, copyTip] as [NSView] { v.isHidden = !showsCopy || (v === copyTip && !split) }
            needsLayout = true
        }
    }
    fileprivate var addressMidX: CGFloat { addressFill.frame.midX }
    fileprivate var lead: CGFloat { showsCopy ? Self.pillStart : 0 }
    private enum Region { case none, engine, copy, address, site }
    private var region = Region.none { didSet { if region != oldValue { refreshFill(animated: true) } } }
    private let copyFill = NSView()
    private let addressFill = NSView()
    /// The developer glyph's hover fill (#942).
    private let siteFill = NSView()
    private static let copyBox: CGFloat = 24, pillStart: CGFloat = 20, textStart: CGFloat = 27, pillPad: CGFloat = 7
    /// The URL and its editor share Inconsolata's natural 6.5 pt character advance.
    static let developerFont: NSFont = {
        let size = CGFloat(DeveloperBarAddress.urlFontSize)
        guard let url = Bundle.main.url(forResource: "Inconsolata-Medium", withExtension: "ttf", subdirectory: "fonts"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else {
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
        return CTFontCreateWithGraphicsFont(font, size, nil, nil) as NSFont
    }()

    override init(frame: NSRect) {
        tip = ArcTooltipAnchorView(frame: .zero)
        copyTip = ArcTooltipAnchorView(frame: .zero)
        compassTip = ArcTooltipAnchorView(frame: .zero)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        for f in [compassFill, copyFill, addressFill, siteFill] {
            f.wantsLayer = true
            f.layer?.cornerRadius = f === siteFill ? 5 : 7
            f.layer?.cornerCurve = .continuous
            addSubview(f)
        }
        icon.imageScaling = .scaleNone
        compass.imageScaling = .scaleNone
        compass.wantsLayer = true
        content.wantsLayer = true
        content.addSubview(compass)
        content.addSubview(icon)
        content.addSubview(label)
        addSubview(content)
        tip.followsCursor = true
        addSubview(tip)
        (copyTip.text, copyTip.keys) = TooltipShortcut.split(L10n.tr("Copy URL (⇧⌘C)"))
        addSubview(copyTip)
        addSubview(compassTip)
        for v in [compass, compassFill, compassTip] as [NSView] { v.isHidden = true }
        for v in [icon, label, compass] as [NSView] { v.setAccessibilityElement(false) }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Keyboard and VoiceOver (ToolbarKeyboard)

    /// As the glyph buttons: Tab with Full Keyboard Access focuses the address, a click never does
    /// (it opens the command bar or the address field, which take the keys themselves).
    override var acceptsFirstResponder: Bool {
        ToolbarKeyboard.takesFocus(enabled: field == nil, byClick: NSApp.currentEvent?.isPointerPress == true)
    }
    override var canBecomeKeyView: Bool {
        ToolbarKeyboard.tabStops(fullKeyboardAccess: NSApp.isFullKeyboardAccessEnabled, enabled: field == nil) && super.canBecomeKeyView
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        let r = layer?.cornerRadius ?? 7
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
    }
    override func keyDown(with event: NSEvent) {
        guard field == nil, ToolbarKeyboard.presses(event) else { return super.keyDown(with: event) }
        action()
    }

    override func isAccessibilityElement() -> Bool { field == nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { url.isEmpty ? L10n.tr("Address") : L10n.tr("Address, \(url)") }
    override func accessibilityPerformPress() -> Bool {
        guard field == nil else { return false }
        action()
        return true
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard field == nil else { return nil }
        var actions: [NSAccessibilityCustomAction] = []
        if let engine, split {
            actions.append(NSAccessibilityCustomAction(name: SafariEngineNotice.text(service: engine)) { [weak self] in
                self?.onSafariEngine()
                return true
            })
        }
        if showsCopy {
            actions.append(NSAccessibilityCustomAction(name: L10n.tr("Copy URL")) { [weak self] in
                self?.copyFromGlyph()
                return true
            })
        }
        return actions.isEmpty ? nil : actions
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// As ToolbarGlyphButton's: a double click on the address is the address's, not the hidden title bar's.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesClickFromChildWindow }
    /// Clicks land on the button, not its label (AppKit asks the hit view about the first click);
    /// the address field takes its own while editing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        return field == nil ? self : super.hitTest(point)
    }

    private static let linkSize: CGFloat = 12
    private static let addressFont = NSFont.systemFont(ofSize: 13, weight: .medium)

    /// The text's natural width plus padding; the bar centres and clips the button to it.
    var idealWidth: CGFloat { idealWidth(withCopy: showsCopy) }

    func idealWidth(withCopy: Bool) -> CGFloat {
        let text = label.attributedStringValue.size().width
        let start = Self.textStart - (withCopy ? 0 : Self.pillStart)
        return ceil(split ? engineLead + start + text + Self.pillPad : 10 + iconWidth + 7 + text + 10)
    }

    /// As wide as the field an edit in place opens: the whole URL, as `beginEditing` puts it in, and room for the caret.
    var editingWidth: CGFloat {
        let full = NSAttributedString(string: IDNDisplay.url(url), attributes: [.font: Self.addressFont]).size().width
        return idealWidth + ceil(max(0, full - label.attributedStringValue.size().width)) + 4
    }

    /// The glyph's own width, as SwiftUI lays an Image out; developer mode boxes it at 14 pt.
    private var iconWidth: CGFloat { developer ? 14 : ceil(icon.image?.size.width ?? 12) }

    /// What the address reads, for scenarios (#1148).
    var shownText: String { label.stringValue }

    /// `engine`: the service Safari's engine plays the page for, for the compass (nil: none).
    func show(lead: String = "", host: String, path: String, url: String, developer: Bool, fg: NSColor, fgDim: NSColor, hover: NSColor,
              copyHover: NSColor, tabID: UUID? = nil, engine: String? = nil) {
        self.developer = developer
        self.engine = developer ? nil : engine
        for v in [compass, compassFill, compassTip] as [NSView] { v.isHidden = self.engine == nil }
        if let engine = self.engine {
            compass.image = SidebarSymbols.image("safari", size: 13, weight: .medium)
            compass.contentTintColor = fgDim
            compassTip.text = SafariEngineNotice.text(service: engine)
        } else {
            compassLit = false
        }
        self.tabID = tabID
        // Another tab, or this one somewhere else: an edit left on the bar goes (#1736).
        draft = developer ? DeveloperAddressEdit.kept(draft, tabID: tabID, url: url) : nil
        self.hover = hover
        self.copyHover = copyHover
        split = !developer
        copyTip.isHidden = !split || !showsCopy
        self.url = url
        ink = fg
        label.alphaValue = developer ? 0.8 : 1
        field?.textColor = fg
        refreshFill()
        // Arc's developer bar shows no tooltip with the URL it already shows (#1731).
        tip.text = developer && !DeveloperBarAddress.showsURLTooltip ? "" : url
        if developer {
            // Arc: a lock over https, its red crossed-out lock over http off this Mac, an "i" for this Mac's own
            // addresses and anything else (#944, #1731), 14 pt.
            let glyph = DeveloperBarAddress.glyph(url: url)
            developerGlyph = glyph.symbol
            icon.image = SidebarSymbols.image(developerGlyph, size: CGFloat(DeveloperBarAddress.glyphPointSize), weight: .semibold)
            icon.contentTintColor = glyph == .insecure ? NSColor(DeveloperBarAddress.insecureRed) : fgDim
            // A Punycode host as people read it (#1148); what an edit left on the bar instead (#1736).
            label.attributedStringValue = NSAttributedString(string: draft?.text ?? DeveloperBarAddress.displayURL(url),
                                                             attributes: [.font: Self.developerFont, .foregroundColor: fg])
        } else {
            icon.image = SidebarSymbols.image("link", size: Self.linkSize, weight: .semibold)
            icon.contentTintColor = fgDim
            let s = NSMutableAttributedString(string: lead, attributes: [.font: Self.addressFont, .foregroundColor: fgDim])
            s.append(NSAttributedString(string: host, attributes: [.font: Self.addressFont, .foregroundColor: fg]))
            s.append(NSAttributedString(string: path, attributes: [.font: Self.addressFont, .foregroundColor: fgDim]))
            label.attributedStringValue = s
        }
        // Single-line cells clip attributed URLs. The label already limits layout to one line.
        label.usesSingleLineMode = !developer
        label.lineBreakMode = .byTruncatingTail
        layer?.cornerRadius = developer ? 6 : 7
        needsLayout = true
    }

    override func layout() {
        super.layout()
        noteFocusRingMaskChanged()
        content.frame = bounds
        let h = bounds.height
        if split {
            // The compass, on a page Safari's engine plays, then the copy glyph and the address after it.
            let box = Self.copyBox, y = (h - box) / 2, e = engineLead
            compassFill.frame = NSRect(x: 0, y: y, width: box, height: box)
            compass.frame = NSRect(x: 0, y: 0, width: box, height: h)
            compassTip.frame = NSRect(x: 0, y: 0, width: e, height: h)
            copyFill.frame = NSRect(x: e, y: y, width: box, height: box)
            addressFill.frame = NSRect(x: e + lead, y: y, width: max(0, bounds.width - e - lead), height: box)
            let nudge: CGFloat = window?.backingScaleFactor == 2 ? 0.5 : 0
            icon.frame = NSRect(x: e + nudge, y: -nudge, width: box, height: h)
            let lh = label.intrinsicContentSize.height
            let textStart = e + lead + Self.textStart - Self.pillStart
            label.frame = NSRect(x: textStart - SidebarText.inset, y: (h - lh) / 2,
                                 width: max(0, bounds.width - textStart - Self.pillPad) + 2 * SidebarText.inset, height: lh)
            field?.frame = fieldFrame
            copyTip.frame = NSRect(x: e, y: 0, width: lead, height: h)
            tip.frame = NSRect(x: e + lead, y: 0, width: max(0, bounds.width - e - lead), height: h)
            return
        }
        tip.frame = bounds
        let pad: CGFloat = developer ? 7 : 10
        let iconW = iconWidth
        let gap: CGFloat = developer ? 12 : 7
        icon.frame = NSRect(x: pad, y: 0, width: iconW, height: h)
        // The glyph's own button in developer mode: Arc's 28 pt box round it (#1731).
        siteFill.isHidden = !developer
        let box = CGFloat(DeveloperBarAddress.glyphHoverBox)
        siteFill.frame = NSRect(x: pad + iconW / 2 - box / 2, y: (h - box) / 2, width: box, height: box)
        let lh = label.intrinsicContentSize.height
        let lx = pad + iconW + gap
        label.frame = NSRect(x: lx - SidebarText.inset, y: (h - lh) / 2 + (developer ? 2 : 0), width: max(0, bounds.width - lx - pad) + 2 * SidebarText.inset, height: lh)
        field?.frame = fieldFrame
    }

    var isEditing: Bool { field != nil }
    /// The text in the address field while it is edited in place.
    var editingText: String? { field?.stringValue }

    /// Scenarios (#1736): a click on the `n`th character of what the bar shows, then the field's text and caret.
    func debugClick(atCharacter n: Int) -> String {
        guard window != nil, field == nil else { return "not clickable" }
        let text = label.attributedStringValue
        let prefix = text.attributedSubstring(from: NSRange(location: 0, length: min(max(0, n), text.length)))
        let x = label.frame.minX + SidebarText.inset + prefix.size().width + 0.5
        clickInWindow = convert(NSPoint(x: x, y: label.frame.midY), to: nil)
        action()
        clickInWindow = nil
        return debugCaret
    }

    /// "editing <text>, caret <i>" (no selection), "editing <text>, selected all", or "not editing".
    var debugCaret: String {
        guard let f = field else { return "not editing" }
        let r = f.currentEditor()?.selectedRange ?? NSRange(location: NSNotFound, length: 0)
        let all = r.location == 0 && r.length == (f.stringValue as NSString).length
        return "editing \(f.stringValue), " + (all ? "selected all" : r.length == 0 ? "caret \(r.location)" : "selected \(r.location)+\(r.length)")
    }

    /// Scenarios (#1736): typing `text` where the caret is.
    func debugInput(_ text: String) -> String {
        guard let editor = field?.currentEditor() as? NSTextView else { return "not editing" }
        editor.insertText(text, replacementRange: editor.selectedRange())
        return field.map { _ in debugCaret } ?? "handed to the panel"
    }

    /// Scenarios (#1736): the window gives up the keys, as when the page takes them.
    func debugBlur() -> String {
        guard let f = field else { return "not editing" }
        f.window?.makeFirstResponder(nil)
        if field != nil { endEditing(.blur) }
        return "shows \(label.stringValue)"
    }

    /// Scenarios (#1736): the top and bottom rows of the address's ink, drawn as read and then as edited, caret after the
    /// text: "rest <top>-<bottom> edit <top>-<bottom> jump=<edit top - rest top>", in points from the button's top, over
    /// the text's first 40 pt.
    func debugInk() -> String {
        guard window != nil, field == nil else { return "not at rest" }
        let rest = inkRows()
        let start = clickInWindow
        clickInWindow = nil
        beginEditing()
        clickInWindow = start
        let editor = field?.currentEditor() as? NSTextView
        let caret = editor?.insertionPointColor
        editor?.insertionPointColor = .clear
        editor?.setSelectedRange(NSRange(location: (editor?.string as NSString?)?.length ?? 0, length: 0))
        displayIfNeeded()
        let edit = inkRows()
        if let caret { editor?.insertionPointColor = caret }
        endEditing(.cancel)
        func show(_ r: ClosedRange<CGFloat>?) -> String { r.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) } ?? "none" }
        let jump = rest.flatMap { r in edit.map { $0.lowerBound - r.lowerBound } }
        return "rest \(show(rest)) edit \(show(edit)) jump=" + (jump.map { String(format: "%.1f", $0) } ?? "none")
    }

    /// The address's ink as drawn into a cached display (it matches a window capture: rest 55-75 px, edited 51-71 px at
    /// 2x before the fix).
    private func inkRows() -> ClosedRange<CGFloat>? {
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        let scale = CGFloat(rep.pixelsHigh) / max(1, bounds.height)
        let x0 = Int((label.frame.minX + SidebarText.inset + 2) * scale), x1 = min(rep.pixelsWide, x0 + Int(40 * scale))
        var top: Int?, bottom: Int?
        for y in 0..<rep.pixelsHigh {
            var ink = false
            for x in x0..<x1 where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { ink = true; break }
            if ink { top = top ?? y; bottom = y }
        }
        guard let top, let bottom else { return nil }
        return CGFloat(top) / scale...CGFloat(bottom + 1) / scale
    }

    /// Scenarios: the field's text replaced, then Return (commit) or Escape.
    func debugType(_ text: String, commit: Bool) -> Bool {
        guard let f = field else { return false }
        f.stringValue = text
        endEditing(commit: commit)
        return true
    }

    /// The full URL becomes editable where it is drawn, in Arc's selection tint: all of it selected, or in developer mode
    /// from a click the caret where it landed (#1736).
    func beginEditing() {
        guard field == nil, let window else { return }
        let click = clickInWindow
        clickInWindow = nil
        let restInk = inkRows()
        // Edited as read: a Cyrillic host in Cyrillic (#1148); in developer mode what an edit left on the bar (#1736).
        let start = developer ? draft?.text ?? IDNDisplay.url(url) : IDNDisplay.url(url)
        editStart = start
        let f = NSTextField(string: start)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = developer ? Self.developerFont : Self.addressFont
        f.textColor = ink
        f.alphaValue = label.alphaValue
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.usesSingleLineMode = true
        f.delegate = self
        f.frame = fieldFrame
        content.addSubview(f)
        field = f
        label.isHidden = true
        tip.isHidden = true
        window.makeKey()
        window.makeFirstResponder(f)
        editorTint.apply(to: f, selection: [.backgroundColor: selection, .foregroundColor: ink], caret: ink)
        alignInk(f, rest: restInk)
        if developer, let click, let editor = f.currentEditor() as? NSTextView {
            editor.setSelectedRange(NSRange(location: caretIndex(editor, at: click), length: 0))
        } else {
            f.currentEditor()?.selectAll(nil)
        }
        // A click into the page (its own window) ends the edit, like a click elsewhere on the bar; Arc's developer bar
        // keeps what was typed (#1736).
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endEditing(.blur) }
        }
        onEditingChange(true)
    }

    /// The character a click at `point` (window coordinates) puts the caret before.
    private func caretIndex(_ editor: NSTextView, at point: NSPoint) -> Int {
        let length = (editor.string as NSString).length
        return min(max(0, editor.characterIndexForInsertion(at: editor.convert(point, from: nil))), length)
    }

    /// Where the field goes: on the label, moved so its text's baseline is the label's. The field editor draws a line
    /// higher in the field than the label draws it, so the text jumped up as editing began (#1736).
    private var fieldFrame: NSRect { label.frame.offsetBy(dx: 0, dy: fieldDrop) }
    private var fieldDrop: CGFloat = 0

    /// Puts the edited text where it was read. The field editor draws it 2 pt higher in the same frame than the label
    /// does (a window capture at 2x: rows 55-75 read, 51-71 edited) while its layout reports the label's baseline, so
    /// the two are drawn and compared: `rest`, the label's ink taken before the field went in. The field sits in
    /// `content`, which isn't flipped: a lower frame is a smaller y.
    private func alignInk(_ f: NSTextField, rest: ClosedRange<CGFloat>?) {
        fieldDrop = 0
        f.frame = fieldFrame
        guard let rest, let editor = f.currentEditor() as? NSTextView else { return }
        let selected = editor.selectedRange(), caret = editor.insertionPointColor
        editor.insertionPointColor = .clear
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        if let edited = inkRows() {
            fieldDrop = edited.lowerBound - rest.lowerBound
            f.frame = fieldFrame
        }
        editor.insertionPointColor = caret
        editor.setSelectedRange(selected)
    }

    /// Return loads what was typed; anything else puts the URL back.
    func endEditing(commit: Bool) { endEditing(commit ? .commit : .cancel) }

    /// Return loads what was typed; Escape puts the URL back; in developer mode a blur keeps the edit on the bar (#1736).
    func endEditing(_ ending: DeveloperAddressEdit.Ending) {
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
        if developer { keep(DeveloperAddressEdit.draft(after: ending, text: text, tabID: tabID, url: url, shownURL: IDNDisplay.url(url))) }
        onEditingChange(false)
        if ending == .commit { onCommit(text) }
    }

    /// What the bar shows after an edit: `draft`'s text, or the address.
    private func keep(_ kept: DeveloperAddressEdit.Draft?) {
        draft = kept
        guard developer else { return }
        let attributes = label.attributedStringValue.length > 0 ? label.attributedStringValue.attributes(at: 0, effectiveRange: nil) : [:]
        label.attributedStringValue = NSAttributedString(string: kept?.text ?? DeveloperBarAddress.displayURL(url), attributes: attributes)
        needsLayout = true
    }

    /// The suggestions panel over the bar closed (#1736): a pick or Escape leaves the address, anything else (a click into
    /// the page) keeps what was typed on the bar, as Arc's.
    func panelClosed(_ ending: DeveloperAddressEdit.Ending, text: String) {
        guard developer else { return }
        keep(DeveloperAddressEdit.draft(after: ending, text: text, tabID: tabID, url: url, shownURL: IDNDisplay.url(url)))
    }

    /// Developer mode: the first change to the text opens the suggestions across the card, the field's text and caret
    /// going on in the panel over the bar (Arc, #1736). The bar shows the edit meanwhile, under the panel fading in.
    func controlTextDidChange(_ obj: Notification) {
        guard developer, let f = field, DeveloperAddressEdit.opensSuggestions(text: f.stringValue, startedWith: editStart) else { return }
        let text = f.stringValue
        let caret = f.currentEditor()?.selectedRange.location ?? (text as NSString).length
        endEditing(.cancel)
        keep(tabID.map { DeveloperAddressEdit.Draft(tabID: $0, url: url, text: text) })
        onSuggest(text, caret)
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

    func controlTextDidEndEditing(_ obj: Notification) { endEditing(.blur) }

    private func refreshFill(animated: Bool = false) {
        let fade: SidebarHoverFade? = animated ? .field : nil
        SidebarHoverFade.fill((!split && (region == .address || (!developer && region != .none)) ? hover : .clear).cgColor, on: layer, fade: fade)
        // The bar's URL has no hover in developer mode (its hover is clear); the glyph, a button, has the bar's (#1731).
        SidebarHoverFade.fill((developer && region == .site ? copyHover : .clear).cgColor, on: siteFill.layer, fade: fade)
        SidebarHoverFade.fill((split && region == .copy ? copyHover : .clear).cgColor, on: copyFill.layer, fade: fade)
        SidebarHoverFade.fill((split && (region == .engine || compassLit) ? copyHover : .clear).cgColor, on: compassFill.layer, fade: fade)
        SidebarHoverFade.fill((split && region == .address ? hover : .clear).cgColor, on: addressFill.layer, fade: fade)
    }

    private func region(at event: NSEvent) -> Region { region(at: convert(event.locationInWindow, from: nil)) }

    private func region(at p: NSPoint) -> Region {
        guard bounds.contains(p) else { return .none }
        if developer && !siteFill.isHidden && siteFill.frame.contains(p) { return .site }
        if split && p.x < engineLead { return .engine }
        return split && p.x < engineLead + lead ? .copy : .address
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { region = region(at: event) }
    override func mouseMoved(with event: NSEvent) { region = region(at: event) }
    override func mouseExited(with event: NSEvent) { region = .none }
    // Part of the bar: a click edits the URL (or copies it from the glyph), a drag moves the window
    // like the rest of it.
    override func mouseDown(with event: NSEvent) {
        contextClick = event.modifierFlags.contains(.control)
        if contextClick { if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }; return }
        press.begin(event)
        bar?.paneMove.begin(event)
    }
    override func mouseDragged(with event: NSEvent) { if !contextClick, bar?.dragPane(event) != true { press.drag(event) } }
    override func mouseUp(with event: NSEvent) {
        if bar?.endPaneMove() == true { _ = press.finish(); return }
        guard !contextClick, press.finish() else { return }
        switch region(at: event) {
        case .engine: onSafariEngine()
        case .copy: copyFromGlyph()
        case .address:
            clickInWindow = event.locationInWindow
            action()
            clickInWindow = nil
        case .site: onSiteControls()
        case .none: break
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? { field == nil ? menuProvider?() : nil }

    /// A click on the link glyph: Copy Current URL, and Arc's link → checkmark → link in its place.
    /// ⇧⌘C and the address menu's Copy URL only show the toast, as in Arc (#361).
    func copyFromGlyph() {
        onCopy()
        icon.playCopyCheck(glyphSize: Self.linkSize)
    }

    /// The compass's box in this button, nil without one: what the Safari engine notice hangs from.
    var compassFrame: NSRect? { engineLead > 0 ? compassFill.frame : nil }

    /// Lit while the Safari engine notice hangs from the compass; `landed`: the notice folded into it.
    func lightCompass(_ lit: Bool, landed: Bool) {
        compassLit = lit && engineLead > 0
        if landed, engineLead > 0 { compass.bumpAsTheNoticeLands() }
    }

    /// cra://debug?engineCompass: "<service>, tip '<words>'", nil without a compass.
    var debugCompass: String? { engineLead > 0 ? engine.map { "\($0), tip '\(compassTip.text)'" } : nil }
}

extension NSView {
    /// The compass's bump as the Safari engine notice folds into it: to 130 % and back in 0.4 s, about its centre.
    func bumpAsTheNoticeLands() {
        guard let layer, window != nil, !ReduceMotion.isOn else { return }
        let c = CGPoint(x: layer.bounds.width * (0.5 - layer.anchorPoint.x), y: layer.bounds.height * (0.5 - layer.anchorPoint.y))
        func scaled(_ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(c.x, c.y, 0)
            t = CATransform3DScale(t, s, s, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -c.x, -c.y, 0))
        }
        let bump = CAKeyframeAnimation(keyPath: "transform")
        bump.isAdditive = true
        bump.values = [scaled(1), scaled(1.3), scaled(1)]
        bump.keyTimes = [0, 0.3, 1]
        bump.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        bump.duration = 0.4
        layer.add(bump, forKey: "noticeLanded")
    }
}

/// Arc's developer-bar stripes (GitHub #42), measured on Arc 1.170 at 2x: white 2% bands at 45°
/// running down to the right, 21 pt wide along the bar every 45 pt, the first band starting
/// 14.5 pt from the bar's left edge at its top.
final class DeveloperStripesView: NSView {
    private static let pitch: CGFloat = 45, band: CGFloat = 21, phase: CGFloat = 14.5

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let h = bounds.height, w = bounds.width
        let path = NSBezierPath()
        var x = Self.phase - (floor((Self.phase + h) / Self.pitch) + 1) * Self.pitch
        while x < w {
            path.move(to: NSPoint(x: x, y: 0))
            path.line(to: NSPoint(x: x + Self.band, y: 0))
            path.line(to: NSPoint(x: x + Self.band + h, y: h))
            path.line(to: NSPoint(x: x + h, y: h))
            path.close()
            x += Self.pitch
        }
        NSColor.white.withAlphaComponent(0.02).setFill()
        path.fill()
    }
}

/// A press on a split pane's bar that may become a pane drag: past `SplitPaneSwap.dragThreshold`, each drag step
/// reports the pointer in screen coordinates (#1417).
@MainActor
struct PaneMoveGesture {
    private var start: NSPoint?
    private(set) var moving = false

    static func screenPoint(_ event: NSEvent) -> NSPoint? { event.window?.convertPoint(toScreen: event.locationInWindow) }

    mutating func begin(_ event: NSEvent) {
        start = Self.screenPoint(event)
        moving = false
    }

    mutating func drag(_ event: NSEvent, began: () -> Void, move: (NSPoint) -> Void) -> Bool {
        guard let start, let p = Self.screenPoint(event) else { return false }
        if !moving {
            guard hypot(p.x - start.x, p.y - start.y) > SplitPaneSwap.dragThreshold else { return true }
            moving = true
            began()
            // Where the bar was pressed comes first: a quick drag's first step can already be over another pane.
            move(start)
        }
        move(p)
        return true
    }

    /// True when the press was a pane drag.
    mutating func finish() -> Bool {
        defer { start = nil; moving = false }
        return moving
    }
}

extension ToolbarComposition.GlyphWeight {
    /// The AppKit weight the toolbar's and the sidebar header's ← → ↻ are drawn in (#1400).
    var nsWeight: NSFont.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
}

extension ToolbarGlyphButton: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        onHover?(inside && enabled)
    }
}

/// Only the leaving half (#1546): which part of the address is hovered is mouseMoved's to say.
extension ToolbarURLButton: PointerHovering {
    var pointerHovered: Bool { region != .none }
    func pointerHoverChecked(_ inside: Bool) {
        if !inside { region = .none }
    }
}
