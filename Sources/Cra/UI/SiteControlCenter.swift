import AppKit

/// Arc 1.170's Site Control Center: the sliders button at the end of the toolbar and of the
/// sidebar's URL pill (SiteControlCenterView in ARC_SiteControlCenter). Geometry and colours
/// were read from Arc's accessibility tree and captures of the open popover (26 Oct 2026):
/// a 236 pt column, a row of four 48×32 action buttons, "Extensions" with a 4-column grid of
/// 48×32 tiles (pinned first, then by name, then "+"), "Settings" rows of 208×33 and a footer
/// with the connection state and a More menu. Arc 1.172.2 (17 Nov 2026, #478): the actions are
/// Share, New Boost, Capture and Capture Full Page; a site with boosts gets a "Boosts" section
/// before Settings, one row each (a click turns it on or off, the chevron edits it); the More
/// menu has Manage Boosts… and New Boost…. A tile's 14 pt badge pins it to the toolbar:
/// filled for pinned extensions, grey on hover for the others.
struct SiteControlCenterActions {
    /// Gets the Share button, to hang the share list from.
    var share: (NSView) -> Void = { _ in }
    var copyURL: () -> Void = {}
    var capture: () -> Void = {}
    var captureFullPage: () -> Void = {}
    var runExtension: (String) -> Void = { _ in }
    /// A page of an extension's right-click menu (Options, Manage Extension…) in a new tab (#1769).
    var openURL: (String) -> Void = { _ in }
    var addExtension: () -> Void = {}
    var manageExtensions: () -> Void = {}
    var clearCache: () -> Void = {}
    var clearCookies: () -> Void = {}
    /// Cra's "Clear Site Data" (#853): everything the page's origin keeps, then a reload past the cache.
    var clearSiteData: () -> Void = {}
    var siteSettings: () -> Void = {}
    /// The lock: the page's certificate. nil without one (http, Chromium's pages).
    var showCertificate: (() -> Void)?
    /// A WebKit page's "Learn more" (docs/protected-media.md).
    var learnAboutProtectedMedia: () -> Void = {}
    /// The Safari's Engine row's click, with the row as it stood (SafariEngineRow says what each does).
    var pressSafariEngine: (SafariEngineRow) -> Void = { _ in }
    /// Arc's New Boost, in the second action slot and the More menu; nil where a page can't be
    /// boosted (not a website, or Boosts off in Settings), and Copy URL takes the slot.
    var newBoost: (() -> Void)?
    /// The Boosts section: the site's boosts, each a switch (SiteControlBoosts.parts: in a Peek too, #2309).
    var listsBoosts = false
    /// A row's chevron: that boost in the editor. nil in a Peek, whose page the editor doesn't work on: no chevrons.
    var editBoost: ((UUID) -> Void)?
    /// A row's click: the boost on or off.
    var toggleBoost: (UUID) -> Void = { _ in }
    /// The Boosts header's Manage and the More menu's Manage Boosts…: Library ▸ Boosts.
    var manageBoosts: () -> Void = {}
}

enum SiteControlCenterMetrics {
    static let width: CGFloat = 236
    static let inset: CGFloat = 10
    static let tile = CGSize(width: 48, height: 32)
    static let gap: CGFloat = 8
}

/// The popover's content: built in one pass from the store and the extension list, and built
/// again when either changes (pinning, a setting switch).
@MainActor
final class SiteControlCenterView: NSView {
    private typealias M = SiteControlCenterMetrics
    private let url: String
    /// The connection badge (ConnectionSecurity).
    private let secure: Bool
    private let colors: SiteControlCenterColors
    private let actions: SiteControlCenterActions
    private let store: SidebarStore
    /// The page's Chromium profile folder: only its extensions are offered.
    private let profile: String
    /// An incognito page: only the extensions its profile allows in incognito are offered (#620).
    private let incognito: Bool
    /// The page's tab, whose extension icons the tiles show.
    private let tab: UUID?
    /// A WebKit page's service ("Spotify"): the card that says why takes the extensions' place.
    private let protectedMedia: String?
    /// The Safari's Engine row, nil without it (a page that uses no DRM).
    private let safariEngine: SafariEngineRow?
    /// The page's engine, which decides who blocks its ads (AdBlocker).
    private let engine: PageEngine
    /// Only the Safari part, for the compass in the address field (SafariEngineNotice): the Protected Media card and
    /// the Safari's Engine switch.
    private let safariPart: Bool
    private var extensions: ExtensionStore { .shared }
    /// The tiles by extension ID, whose icons follow the extensions' own changes in place.
    private var extensionTiles: [String: SiteExtensionTile] = [:]
    var debugColours: String { colors.debugDescription }
    /// The page the popover is for (a Peek's in the field, #1891), for cra.log.
    var debugURL: String { url }

    init(url: String, secure: Bool, dark: Bool, themeColor: String? = nil, profile: String, incognito: Bool = false, tab: UUID?, protectedMedia: String? = nil,
         safariEngine: SafariEngineRow? = nil, engine: PageEngine = .chromium, safariPart: Bool = false, actions: SiteControlCenterActions, store: SidebarStore) {
        self.engine = engine
        self.protectedMedia = protectedMedia
        self.safariEngine = safariEngine
        self.safariPart = safariPart
        self.url = url
        self.secure = secure
        self.profile = profile
        self.incognito = incognito
        self.tab = tab
        colors = SiteControlCenterColors(dark: dark, themeColor: themeColor)
        self.actions = actions
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: M.width, height: 100))
        wantsLayer = true
        // The popover's own material shows through, blurred over what is behind it, as Arc's panel is (#942); the
        // arrow is drawn in that material too, so arrow and panel stay one shape (#723).
        layer?.backgroundColor = NSColor.clear.cgColor
        observe()
        // An extension changing its icon redraws only its tile, so the one under the pointer
        // keeps its hover. Ends with the view: then nothing observable is read.
        observeChanges(of: { [weak self] in self?.liveIcons() ?? [:] }) { [weak self] icons in
            for (id, icon) in icons { self?.extensionTiles[id]?.show(icon: icon) }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The popover's frame draws its arrow in the popover's own material. With the panel painted over it, the
    /// arrow read as a separate shape (GitHub #723), so a fill behind the frame matched them; now the panel is
    /// the material too (#942), and nothing sits behind the frame.
    private(set) var arrowFill: NSView?


    var onResize: (NSSize) -> Void = { _ in }

    /// The extension ringed by ⌘E's picker (ExtensionPicker, #709), by its place in the grid; nil: none.
    var picked: Int? { didSet { if picked != oldValue { showPicked() } } }

    /// The extensions ⌘E's picker goes through, in the grid's order: on a WebKit page only those that open
    /// there (a popup), not the dimmed ones.
    var extensionCount: Int { pickableExtensions.count }

    private var pickableExtensions: [ExtensionStore.Entry] {
        protectedMedia == nil ? orderedExtensions : orderedExtensions.filter(ExtensionStore.runsOnWebKitPage)
    }

    /// The ringed extension's name, for `cra://debug?siteControlsRead`.
    var pickedName: String? { pickedEntry?.name }

    private var pickedEntry: ExtensionStore.Entry? {
        guard let i = picked else { return nil }
        let all = pickableExtensions
        return all.indices.contains(i) ? all[i] : nil
    }

    /// ⌘ let go: the ringed extension runs, as a click on its tile does. False when nothing is ringed.
    func runPicked() -> Bool {
        guard let e = pickedEntry else { return false }
        actions.runExtension(e.extensionID)
        return true
    }

    private func showPicked() {
        let id = pickedEntry?.extensionID
        for (tileID, tile) in extensionTiles { tile.ringed = tileID == id }
    }

    /// Arc: pinned extensions in toolbar order, then the rest by name.
    private var orderedExtensions: [ExtensionStore.Entry] {
        extensions.pinned.menuOrder(extensions.entries(inProfile: profile, incognito: incognito), inProfile: profile, id: \.extensionID, name: \.name)
    }

    private func observe() {
        withObservationTracking {
            _ = extensions.entries
            _ = extensions.pinned
            _ = store.settings
            _ = BoostStore.shared.boosts
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        build()
    }

    private func stayHovered(at under: [(type: ObjectIdentifier, frame: NSRect)]) {
        SiteHoverView.atOnce = true
        for view in hoverViews(in: self) {
            let frame = view.convert(view.bounds, to: self)
            if under.contains(where: { $0.type == ObjectIdentifier(type(of: view)) && $0.frame == frame }) { view.hovered = true }
        }
        SiteHoverView.atOnce = false
    }

    private func hoverViews(in view: NSView) -> [SiteHoverView] {
        view.subviews.flatMap { [$0 as? SiteHoverView].compactMap { $0 } + hoverViews(in: $0) }
    }

    /// The tiles' icons as the extensions set them now, badge included (chrome.action.setIcon,
    /// setBadgeText; Arc's tiles show both).
    private func liveIcons() -> [String: NSImage?] {
        Dictionary(uniqueKeysWithValues: orderedExtensions.map { ($0.extensionID, liveIcon($0)) })
    }

    private func liveIcon(_ e: ExtensionStore.Entry) -> NSImage? {
        extensions.badged(extensions.liveIcon(for: e, profile: profile, tab: tab), extensions.badge(for: e, profile: profile, tab: tab),
                          tint: colors.secondary)
    }

    private func build() {
        // Any setting saved builds the controls anew under a pointer that hasn't moved: the one it is on stays as it was (#1815).
        let under = hoverViews(in: self).filter(\.hovered).map { (type: ObjectIdentifier(type(of: $0)), frame: $0.convert($0.bounds, to: self)) }
        defer { if !under.isEmpty { stayHovered(at: under) } }
        subviews.forEach { $0.removeFromSuperview() }
        let x = M.inset, w = M.width - 2 * M.inset
        if safariPart { return buildSafariPart(x: x, width: w) }
        var y: CGFloat = 9
        // The four raised action buttons.
        let share = actions.share
        let second: (String, String, () -> Void) = actions.newBoost.map { (BoostGlyph.symbol, L10n.tr("New Boost"), $0) } ?? ("link", L10n.tr("Copy URL"), actions.copyURL)
        // Arc's name for it, with the shortcut in its tip (#2154); the tip follows a shortcut changed in Settings.
        let captureKeys = KeyBindingRegistry.shared.action("capturePage")?.primary.map { " (\($0.display))" } ?? ""
        for (i, (symbol, help, run)) in [("square.and.arrow.up", L10n.tr("Share"), {}), second,
                                         ("camera", L10n.tr("Capture a portion of this page") + captureKeys, actions.capture),
                                         ("text.viewfinder", L10n.tr("Capture the full page"), actions.captureFullPage)].enumerated() {
            let b = SiteActionButton(symbol: symbol, help: help, colors: colors, action: run)
            if i == 0 { b.onClick = { [weak b] in if let b { share(b) } } }
            b.frame = NSRect(x: x + CGFloat(i) * (M.tile.width + M.gap), y: y, width: M.tile.width, height: M.tile.height)
            addSubview(b)
        }
        y += M.tile.height + 11
        if let service = protectedMedia {
            // A WebKit page: no extension reaches the page, so the card says why (Arc has none). The grid follows:
            // an extension with a popup still opens it (1Password's, to copy a login), the others dim.
            let card = SiteProtectedMediaCard(service: service, width: w, colors: colors, learnMore: actions.learnAboutProtectedMedia)
            card.frame.origin = NSPoint(x: x, y: y)
            addSubview(card)
            y += card.frame.height + 15
        }
        do {
            // Extensions: a 4-column grid of tiles, then "+".
            let ext = SiteSectionView(title: L10n.tr("Extensions"), hoverText: L10n.tr("Manage"), colors: colors, onHeaderClick: actions.manageExtensions)
            extensionTiles = [:]
            var tiles: [NSView] = orderedExtensions.map { e in
                let off = protectedMedia.flatMap { ExtensionStore.runsOnWebKitPage(e) ? nil : ExtensionStore.offOnProtectedMedia($0) }
                let tile = SiteExtensionTile(entry: e, pinned: extensions.isPinned(e.extensionID, inProfile: profile), colors: colors,
                                             offHelp: off,
                                             run: { [actions] in if off == nil { actions.runExtension(e.extensionID) } },
                                             togglePin: { [profile] in
                                                 ExtensionStore.shared.setPinned(e.extensionID, !ExtensionStore.shared.isPinned(e.extensionID, inProfile: profile), inProfile: profile)
                                             })
                tile.show(icon: liveIcon(e))
                // Arc: a right-click on the tile is the extension's menu, Pin or Unpin by where it is (#1769).
                tile.contextMenu = { [profile, actions] in
                    ExtensionsMenu.actionMenu(for: e, profile: profile, pinned: ExtensionStore.shared.isPinned(e.extensionID, inProfile: profile),
                                              open: actions.openURL)
                }
                extensionTiles[e.extensionID] = tile
                return tile
            }
            let add = SiteTile(colors: colors, help: L10n.tr("Add Extension"), action: actions.addExtension)
            add.setGlyph(SidebarSymbols.image("plus", size: 14, weight: .medium), tint: colors.text)
            tiles.append(add)
            for (i, t) in tiles.enumerated() {
                t.frame = NSRect(x: CGFloat(i % 4) * (M.tile.width + M.gap), y: 27 + CGFloat(i / 4) * (M.tile.height + M.gap),
                                 width: M.tile.width, height: M.tile.height)
                ext.addSubview(t)
            }
            for case let t as SiteExtensionTile in tiles { ext.addSubview(t.badge) }
            showPicked()
            let rows = (tiles.count + 3) / 4
            let extH = 27 + CGFloat(rows) * M.tile.height + CGFloat(rows - 1) * M.gap
            ext.frame = NSRect(x: x, y: y, width: w, height: extH)
            addSubview(ext)
            y += extH + 15
        }
        // Boosts: the site's own, on or off.
        let boosts = Boost.onSite(of: url, from: BoostStore.shared.boosts)
        if !boosts.isEmpty, actions.listsBoosts {
            let section = SiteSectionView(title: L10n.tr("Boosts"), hoverText: L10n.tr("Manage"), colors: colors, onHeaderClick: actions.manageBoosts)
            for (i, b) in boosts.enumerated() {
                let row = SiteSettingRow(symbol: BoostGlyph.symbol, title: b.name, subtitle: b.enabled ? L10n.tr("Enabled") : L10n.tr("Disabled"), active: b.enabled,
                                         colors: colors, action: { [actions] in actions.toggleBoost(b.id) },
                                         // A built-in has no editor: only its switch is kept (BuiltInBoosts).
                                         accessory: BuiltInBoosts.isBuiltIn(b.id) ? nil : actions.editBoost.map { edit in { edit(b.id) } })
                row.frame = NSRect(x: 0, y: 27 + CGFloat(i) * 43, width: w, height: 33)
                section.addSubview(row)
            }
            let h = 27 + boosts.count * 33 + (boosts.count - 1) * 10
            section.frame = NSRect(x: x, y: y, width: w, height: CGFloat(h))
            addSubview(section)
            y += CGFloat(h) + 15
        }
        // Settings: three switch rows.
        // Arc: "More" opens Chromium's settings for the site, in a Peek (#1815).
        let settings = SiteSectionView(title: L10n.tr("Settings"), hoverText: L10n.tr("More"), colors: colors, onHeaderClick: actions.siteSettings)
        let developer = store.settings.isDeveloperMode(url: url)
        // Per site like Arc (#326); Settings ▸ Tabs keeps the default for the others.
        let autoPiP = store.settings.allowsAutoPictureInPicture(url: url)
        let store = store, url = url
        var rowsSpec: [(String, String, String, Bool, () -> Void)] = [
            ("hammer.fill", L10n.tr("Developer Mode"), developer ? L10n.tr("On") : L10n.tr("Off"), developer, { store.settings.toggleDeveloperMode(url: url) }),
        ]
        if store.settings.showsAutoPictureInPicture(url: url) {
            rowsSpec.append(("gearshape.fill", L10n.tr("Automatic Picture-In-Picture"), autoPiP ? L10n.tr("Allowed") : L10n.tr("Blocked"),
                             autoPiP, { store.settings.toggleAutoPictureInPicture(url: url) }))
        }
        // WebKit pages block with the same lists (WebKitContentBlocking), so the switch is on both engines. It pauses Cra's
        // lists, so it isn't there on a page uBlock Origin blocks: that has its own switch, behind its icon.
        if store.settings.adBlocker.blocker(on: engine) == .cra, let host = AppSettings.filterHost(url) {
            let active = store.settings.pausedFilterHosts?.contains(host) != true
            rowsSpec.insert(("shield.fill", L10n.tr("Ad Blocking"), active ? L10n.tr("On") : L10n.tr("Off · Reload page"),
                             active, { store.settings.toggleFilters(on: host) }), at: 1)
        }
        // Adaptive Dark Mode / Dark websites (#1452): whether this site is drawn dark or kept light.
        // Shown in dark mode on non-WebKit http(s) pages (even when global Dark websites is off if the
        // engine supports per-WebContents adaptive dark mode, so sites can opt in with one click).
        let pagesDark = store.settings.websiteAppearance.pagesDark(macDark: SystemAppearance.shared.macOSDark)
        let showsDarkWebsiteRow = protectedMedia == nil && AppSettings.filterHost(url) != nil
            && (store.settings.darkenWebsites || (pagesDark && DarkWebsitesSetting.engineSupportsAdaptiveDark))
        if showsDarkWebsiteRow {
            let dark = store.settings.darkensSite(url: url)
            rowsSpec.append(("moon.fill", L10n.tr("Dark Website"), dark ? L10n.tr("On") : L10n.tr("Off"), dark, { store.settings.toggleAdaptiveDarkWebsite(url: url) }))
        }
        // A page that plays DRM, or one in WebKit: which engine plays this site, or for a mixed
        // site (YouTube) its protected videos or just this one (docs/protected-media.md).
        if let row = safariEngine {
            let press = actions.pressSafariEngine
            rowsSpec.append(("safari", L10n.tr("Safari’s Engine"), row.state, row.isOn, { press(row) }))
        }
        for (i, r) in rowsSpec.enumerated() {
            let row = SiteSettingRow(symbol: r.0, title: r.1, subtitle: r.2, active: r.3, colors: colors, action: r.4)
            if r.0 == "safari", let engineRow = safariEngine { explain(row, engineRow) }
            row.frame = NSRect(x: 0, y: 27 + CGFloat(i) * 43, width: 208, height: 33)
            settings.addSubview(row)
        }
        let setH = 27 + rowsSpec.count * 33 + (rowsSpec.count - 1) * 10
        settings.frame = NSRect(x: x, y: y, width: w, height: CGFloat(setH))
        addSubview(settings)
        y += CGFloat(setH) + 13
        let divider = NSView(frame: NSRect(x: x, y: y, width: w, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = colors.footerDivider.cgColor
        addSubview(divider)
        y += 1 + 12
        // Footer: the connection state, the More menu.
        let secure = SiteSecurityPill(secure: secure, colors: colors, action: actions.showCertificate)
        secure.frame.origin = NSPoint(x: x, y: y)
        addSubview(secure)
        let more = SiteMoreButton(colors: colors, actions: actions)
        more.frame = NSRect(x: x + w - 32, y: y, width: 32, height: 32)
        addSubview(more)
        y += 32 + M.inset
        fit(height: y)
    }

    private func fit(height: CGFloat) {
        let size = NSSize(width: M.width, height: height)
        if frame.size != size {
            setFrameSize(size)
            onResize(size)
        }
    }

    /// The Safari's Engine switch's help says what doesn't carry over to Safari's engine (#1203), as its tooltip.
    private func explain(_ row: SiteSettingRow, _ engineRow: SafariEngineRow) {
        let siteName = URL(string: url)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? L10n.tr("This site")
        row.toolTip = engineRow.help(site: siteName)
        row.setAccessibilityHelp(row.toolTip)
    }

    /// The compass's panel: the Protected Media card, then under a rule the Safari's Engine switch for the site, the
    /// same row as in Settings. The Why? of the old notice lives here.
    private func buildSafariPart(x: CGFloat, width w: CGFloat) {
        var y: CGFloat = 13
        if let service = protectedMedia {
            let card = SiteProtectedMediaCard(service: service, width: w, colors: colors, learnMore: actions.learnAboutProtectedMedia)
            card.frame.origin = NSPoint(x: x, y: y)
            addSubview(card)
            y += card.frame.height + 12
        }
        if let engineRow = safariEngine {
            let divider = NSView(frame: NSRect(x: x, y: y, width: w, height: 1))
            divider.wantsLayer = true
            divider.layer?.backgroundColor = colors.divider.cgColor
            addSubview(divider)
            y += 1 + 10
            let press = actions.pressSafariEngine
            let row = SiteSettingRow(symbol: "safari", title: L10n.tr("Safari’s Engine"), subtitle: engineRow.state, active: engineRow.isOn,
                                     colors: colors, action: { press(engineRow) })
            explain(row, engineRow)
            row.frame = NSRect(x: x, y: y, width: 208, height: 33)
            addSubview(row)
            y += 33
        }
        fit(height: y + M.inset)
    }
}

/// Arc's site control center palette (dark values sampled from Arc 1.170; light ones mirror them).
/// `dark` is macOS's appearance, not the space's: like Arc's menus, the popover follows the Mac (#171).
struct SiteControlCenterColors {
    let dark: Bool
    /// The space's colour (its accent, else its first), which a light popover's circles and pinned badge take (#1215).
    var themeColor: String? = nil
    /// That colour's tone on a light popover (SiteControlCenterTones), in extended sRGB: Arc's runs outside sRGB.
    private var lightAccent: NSColor? {
        guard !dark, let c = SiteControlCenterTones.lightAccent(themeColor: themeColor) else { return nil }
        var components: [CGFloat] = [c.r, c.g, c.b, 1]
        return NSColor(colorSpace: .extendedSRGB, components: &components, count: 4)
    }
    var background: NSColor { dark ? NSColor(hex: "#272728") : NSColor(hex: "#F4F4F5") }
    var tile: NSColor { dark ? .white.withAlphaComponent(0.07) : .black.withAlphaComponent(0.05) }
    var tileHover: NSColor { dark ? .white.withAlphaComponent(0.09) : .black.withAlphaComponent(0.08) }
    var text: NSColor { dark ? NSColor(hex: "#DCDCDC") : NSColor(hex: "#232325") }
    var header: NSColor { dark ? NSColor(hex: "#D4D4D5") : NSColor(hex: "#2A2A2C") }
    var secondary: NSColor { dark ? NSColor(hex: "#979798") : NSColor(hex: "#6E6E73") }
    var footerDivider: NSColor { dark ? .white.withAlphaComponent(0.18) : divider }
    var divider: NSColor { dark ? .white.withAlphaComponent(0.1) : .black.withAlphaComponent(0.1) }
    /// The Secure pill and the "…" under the settings. On a dark popover Arc lays 4 % white over its translucent
    /// background, both alike (86 to 93 and 45 to 52 in giladgd's 1x capture, #1769); Cra filled them with opaque
    /// greys, the pill darker than the popover round it.
    var footerFill: NSColor { dark ? .white.withAlphaComponent(SiteControlCenterTones.darkFooterWhite) : .black.withAlphaComponent(0.05) }
    var moreFill: NSColor { dark ? .white.withAlphaComponent(SiteControlCenterTones.darkFooterWhite) : .black.withAlphaComponent(0.08) }
    /// Pressed, a little more opaque (#1815).
    func footerPressed(_ c: NSColor) -> NSColor { c.withAlphaComponent(c.alphaComponent + SiteControlCenterMotion.footerPressedOpacity) }
    /// Their hover: SwiftUI's .brightness(0.04), which lifts a translucent white by its own 4 %.
    func footerHover(_ c: NSColor) -> NSColor {
        if dark { return .white.withAlphaComponent(SiteControlCenterTones.darkFooterHoverWhite) }
        let s = c.usingColorSpace(.sRGB) ?? c
        return NSColor(srgbRed: min(1, s.redComponent + 0.04), green: min(1, s.greenComponent + 0.04), blue: min(1, s.blueComponent + 0.04),
                       alpha: s.alphaComponent)
    }
    /// Pinned badge and active setting circles.
    /// Light themes invert Arc's dark-theme pair: a near-white badge vanishes on light tiles.
    var accent: NSColor { dark ? NSColor(hex: "#F0F1FE") : lightAccent ?? NSColor(hex: "#232325") }
    var inactive: NSColor {
        dark ? NSColor(hex: "#6A6A6F") : lightAccent?.withAlphaComponent(SiteControlCenterTones.lightOffOpacity) ?? NSColor(hex: "#C7C7CC")
    }
    /// An unpinned extension's badge under the pointer, which lets through what is behind it (#1815).
    var pinHover: NSColor { (dark ? NSColor.white : .black).withAlphaComponent(SiteControlCenterMotion.badgeOpacity) }
    func actionFill(hovered: Bool) -> [NSColor] {
        dark ? [NSColor(hex: hovered ? "#3C3C3C" : "#363636"), NSColor(hex: hovered ? "#272727" : "#212121")]
             : [NSColor(hex: hovered ? "#FFFFFF" : "#FDFDFD"), NSColor(hex: hovered ? "#F2F2F2" : "#EDEDED")]
    }
    var actionHighlight: NSColor { dark ? NSColor(hex: "#69696A") : .white }
    /// "theme=#RRGGBB follows=yes on=#RRGGBB off=#RRGGBB@0.30 outline=0.31", for a scenario (#1215).
    var debugDescription: String {
        func hex(_ c: NSColor) -> String {
            let s = c.usingColorSpace(.sRGB) ?? c
            func ch(_ v: CGFloat) -> Int { max(0, min(255, Int((v * 255).rounded()))) }
            return String(format: "#%02X%02X%02X", ch(s.redComponent), ch(s.greenComponent), ch(s.blueComponent))
        }
        return "theme=\(themeColor ?? "none") follows=\(lightAccent != nil ? "yes" : "no") on=\(hex(accent)) "
            + String(format: "off=%@@%.2f outline=%.2f", hex(inactive), inactive.alphaComponent, actionOutline.alphaComponent)
    }
    /// Arc's light hairline (#1215): #ADB0B8 round a #FBFBFB button.
    var actionOutline: NSColor { dark ? NSColor(hex: "#141115") : .black.withAlphaComponent(SiteControlCenterTones.lightOutlineOpacity) }
}

/// A view that tracks the pointer and acts on release, the base of the popover's controls.
class SiteHoverView: NSView {
    var hovered = false { didSet { if hovered != oldValue { refresh(); onHover() } } }
    /// The mouse went down on it and is still on it.
    fileprivate(set) var pressed = false { didSet { if pressed != oldValue { refresh() } } }
    var onClick: () -> Void = {}
    var onHover: () -> Void = {}

    override var isFlipped: Bool { true }

    /// A control built anew under the pointer is as it was at once, not growing or fading in again.
    static var atOnce = false

    /// The fade of the header's text (giladgd's recording of Arc 1.177, 16 Dec 2026: four to five frames at 42 fps).
    static let fadeDuration: TimeInterval = 0.1
    func fadeOnHover(_ view: NSView) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.atOnce ? 0 : Self.fadeDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.animator().alphaValue = hovered ? 1 : 0
        }
    }

    func refresh() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        // Built under the pointer, it was never entered: without assumeInside it wouldn't hear the pointer leave.
        let inside: NSTrackingArea.Options = hovered ? .assumeInside : []
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, inside], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }

    /// cra://debug: the pointer on the control or off it, as its tracking area reports it, and the mouse down on it.
    func debugPointer(over: Bool, down: Bool = false) {
        hovered = over
        pressed = down
    }

    /// VoiceOver's press is a click.
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}

extension NSView {
    /// What is in the view at `scale` about its middle, easing over `duration` from where it is, or at once (0, or Reduce
    /// Motion). Not the view's own layer: AppKit puts that one's transform back to none whenever it lays the view out.
    fileprivate func scale(to scale: CGFloat, over duration: TimeInterval) {
        guard let layer else { return }
        let to = layer.scaledAboutCentre(scale)
        if duration > 0, window != nil, !SiteHoverView.atOnce, !ReduceMotion.isOn {
            let grow = CABasicAnimation(keyPath: "sublayerTransform")
            grow.fromValue = NSValue(caTransform3D: layer.presentation()?.sublayerTransform ?? layer.sublayerTransform)
            grow.toValue = NSValue(caTransform3D: to)
            grow.duration = duration
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "scale")
        } else {
            layer.removeAnimation(forKey: "scale")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = to
        CATransaction.commit()
    }

    fileprivate func fill(_ color: NSColor, over duration: TimeInterval) {
        guard let layer, layer.backgroundColor != color.cgColor else { return }
        let from = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = color.cgColor
        CATransaction.commit()
        layer.ease("backgroundColor", from: from, to: color.cgColor, over: window != nil && !SiteHoverView.atOnce ? duration : 0)
    }
}

extension CALayer {
    /// Its fill, already set to `to`, easing there from `from`, or there at once (0).
    fileprivate func ease(_ keyPath: String, from: Any?, to: Any, over duration: TimeInterval) {
        removeAnimation(forKey: "fill")
        guard duration > 0 else { return }
        let ease = CABasicAnimation(keyPath: keyPath)
        (ease.fromValue, ease.toValue, ease.duration) = (from, to, duration)
        ease.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(ease, forKey: "fill")
    }
}

/// The Secure pill and the "…", alike (#1815): a step larger under the pointer, and pressed smaller and more opaque.
class SiteFooterButton: SiteHoverView {
    /// The fill, in a view of its own so it scales with what is on it.
    fileprivate let face = NSView()
    private var wasPressed = false

    fileprivate func addFace(radius: CGFloat, curve: CALayerCornerCurve) {
        wantsLayer = true
        face.wantsLayer = true
        face.layer?.cornerRadius = radius
        face.layer?.cornerCurve = curve
        face.frame = bounds
        face.autoresizingMask = [.width, .height]
        addSubview(face)
    }

    fileprivate func follow(fill color: NSColor, colors: SiteControlCenterColors) {
        let duration = SiteControlCenterMotion.footerEases(wasPressed: wasPressed, pressed: pressed) ? SiteControlCenterMotion.duration : 0
        scale(to: SiteControlCenterMotion.footerScale(hovered: hovered, pressed: pressed), over: duration)
        face.fill(pressed ? colors.footerPressed(color) : hovered ? colors.footerHover(color) : color, over: SiteControlCenterMotion.duration)
        wasPressed = pressed
    }

    /// cra://debug: the scale it is drawn at, and its fill.
    var debugScale: CGFloat { layer?.sublayerTransform.m11 ?? 0 }
    var debugFill: CGColor? { face.layer?.backgroundColor }
}

extension NSImage {
    /// A filled circle with `glyphs` cut out of it, each about its own middle, so what is behind the circle shows
    /// through them, as Arc's do (#1815). Points from the circle's bottom left; `turn` in degrees, anticlockwise.
    @MainActor static func circle(_ diameter: CGFloat, fill: NSColor, cutting glyphs: [(image: NSImage?, middle: NSPoint, turn: CGFloat)]) -> NSImage {
        NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { r in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // A layer of its own: what is cut is the circle, never what it is drawn on.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            fill.setFill()
            NSBezierPath(ovalIn: r).fill()
            for glyph in glyphs {
                guard let image = glyph.image else { continue }
                context.saveGState()
                context.translateBy(x: glyph.middle.x, y: glyph.middle.y)
                context.rotate(by: glyph.turn * .pi / 180)
                image.draw(in: NSRect(x: -image.size.width / 2, y: -image.size.height / 2, width: image.size.width, height: image.size.height),
                           from: .zero, operation: .destinationOut, fraction: 1)
                context.restoreGState()
            }
            context.endTransparencyLayer()
            return true
        }
    }
}

/// A titled section; hovering it shows `hoverText` at the header's right end (Arc: "Manage", "More"), fading in and
/// out over Arc's 0.1 s (#1815: it popped in and out).
private final class SiteSectionView: SiteHoverView {
    let title: String
    private let manage: NSTextField?
    private let onHeaderClick: () -> Void

    init(title: String, hoverText: String?, colors: SiteControlCenterColors, onHeaderClick: @escaping () -> Void) {
        self.title = title
        self.onHeaderClick = onHeaderClick
        manage = hoverText.map { t in
            let l = NSTextField.sidebarLabel(size: 12, weight: .semibold)
            l.stringValue = t
            l.textColor = colors.dark ? .white.withAlphaComponent(0.45) : .black.withAlphaComponent(0.55)
            l.wantsLayer = true
            l.alignment = .right
            return l
        }
        super.init(frame: .zero)
        let label = NSTextField.sidebarLabel(size: 14, weight: .bold)
        label.stringValue = title
        label.textColor = colors.header
        label.frame = NSRect(x: -SidebarText.inset, y: 0, width: 200, height: 17)
        addSubview(label)
        if let manage {
            manage.alphaValue = 0
            addSubview(manage)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func refresh() {
        guard let manage else { return }
        fadeOnHover(manage)
    }

    override func layout() {
        super.layout()
        manage?.frame = NSRect(x: bounds.width - 80 + SidebarText.inset, y: 1, width: 80, height: 15)
    }

    override func mouseUp(with event: NSEvent) {
        guard let manage, hovered, manage.frame.contains(convert(event.locationInWindow, from: nil)) else { return }
        onHeaderClick()
    }

    /// `cra://debug?siteControlsPress=Section:<title>`: the pointer onto the header, the text's opacity halfway
    /// through its fade and once in, then its click (#1815).
    func debugHoverAndClick(report: @escaping (String) -> Void) {
        guard let manage else { return report("section \(title): no hover text") }
        hovered = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDuration / 2) { [weak self] in
            let mid = manage.layer?.presentation()?.opacity ?? Float(manage.alphaValue)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.fadeDuration * 2) {
                guard let self else { return }
                report(String(format: "section \(self.title): \(manage.stringValue) halfway=%.2f shown=%.2f", mid, manage.alphaValue))
                self.onHeaderClick()
            }
        }
    }
}

private class SiteTile: SiteHoverView {
    let colors: SiteControlCenterColors
    private let glyph = NSImageView()

    init(colors: SiteControlCenterColors, help: String, action: @escaping () -> Void) {
        self.colors = colors
        super.init(frame: .zero)
        onClick = action
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        glyph.imageScaling = .scaleProportionallyDown
        addSubview(glyph)
        if !help.isEmpty { ArcTooltipAnchorView.attach(to: self, help: help).placement = .siteTile }
        // A button to VoiceOver, like the popover's other controls.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(help)
        glyph.setAccessibilityElement(false)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setGlyph(_ image: NSImage?, tint: NSColor?, size: CGFloat? = nil) {
        glyph.image = image
        glyph.contentTintColor = tint
        glyph.imageScaling = size == nil ? .scaleNone : .scaleProportionallyUpOrDown
        glyphSize = size
        needsLayout = true
    }

    private var glyphSize: CGFloat?
    private var dimmed = false

    /// A tile that does nothing here: its glyph faded as a dimmed toolbar button's, and no hover fill.
    func dimGlyph() {
        dimmed = true
        glyph.alphaValue = 0.35
        refresh()
    }

    override func refresh() { fill(hovered && !dimmed ? colors.tileHover : colors.tile, over: SiteControlCenterMotion.duration) }

    override func layout() {
        super.layout()
        if let s = glyphSize {
            glyph.frame = NSRect(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2, width: s, height: s)
        } else {
            glyph.frame = bounds
        }
    }
}

/// An extension tile: click runs it, the badge pins or unpins it (Arc's
/// SiteControlCenterExtensionPinButton, "Pin" / "Unpin").
private final class SiteExtensionTile: SiteTile {
    private let pinned: Bool
    private var shownIcon: NSImage??
    /// The 14 pt pin badge hangs off the tile's bottom-right corner, 37 × 21 pt in. It sits
    /// next to the tile in the grid, above it, so nothing clips it (SwiftUI's .offset).
    let badge = SiteHoverView()
    private let pinGlyph = NSImageView()

    /// The extension's right-click menu, as its toolbar button's (#1769).
    var contextMenu: (() -> NSMenu)?

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }

    /// Set when the extension does nothing on this page (a WebKit page and no popup): the tile dims, says why
    /// in its tooltip, and a click does nothing. Its pin still works.
    let offHelp: String?

    init(entry: ExtensionStore.Entry, pinned: Bool, colors: SiteControlCenterColors, offHelp: String? = nil,
         run: @escaping () -> Void, togglePin: @escaping () -> Void) {
        self.pinned = pinned
        self.offHelp = offHelp
        super.init(colors: colors, help: offHelp ?? entry.name, action: run)
        show(icon: entry.icon)
        setAccessibilityLabel(entry.name)
        if offHelp != nil {
            dimGlyph()
            setAccessibilityEnabled(false)
            setAccessibilityHelp(offHelp)
        }
        badge.onClick = togglePin
        badge.onHover = { [weak self] in self?.refresh() }
        pinGlyph.image = Self.badgeImage(fill: pinned ? colors.accent : colors.pinHover)
        pinGlyph.imageScaling = .scaleNone
        pinGlyph.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
        badge.addSubview(pinGlyph)
        ArcTooltipAnchorView.attach(to: badge, help: pinned ? L10n.tr("Unpin") : L10n.tr("Pin")).placement = .siteBadge
        badge.setAccessibilityElement(true)
        badge.setAccessibilityRole(.button)
        badge.setAccessibilityLabel(pinned ? L10n.tr("Unpin") : L10n.tr("Pin"))
        pinGlyph.setAccessibilityElement(false)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The extension's icon as it is now, else the puzzle piece.
    func show(icon: NSImage?) {
        guard shownIcon.map({ $0 !== icon }) ?? true else { return }
        shownIcon = .some(icon)
        if let icon {
            setGlyph(icon, tint: nil, size: 16)
        } else {
            setGlyph(SidebarSymbols.image("puzzlepiece.extension.fill", size: 13), tint: colors.secondary)
        }
    }

    /// The badge: a circle with the pin, turned 45° clockwise, cut out of it. Cra's had a ring in the panel's colour and
    /// the pin painted in it, which showed over a tile and wherever the popover isn't that colour.
    private static func badgeImage(fill: NSColor) -> NSImage {
        let pin = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
        return .circle(14, fill: fill, cutting: [(pin, NSPoint(x: 7, y: 7), -45)])
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        badge.frame = NSRect(x: newOrigin.x + 37, y: newOrigin.y + 21, width: 14, height: 14)
    }

    /// Ringed by ⌘E's picker (#709). Arc 1.172: a 2 pt line in the accent colour (the pinned badge's) centred
    /// on the tile's edge, 1 pt outside it and 1 pt in; the tile's fill stays as it is.
    var ringed = false {
        didSet {
            guard ringed != oldValue else { return }
            if ringed {
                let r = CALayer()
                r.borderWidth = 2
                r.borderColor = colors.accent.cgColor
                r.cornerRadius = 8
                r.cornerCurve = .continuous
                r.frame = bounds.insetBy(dx: -1, dy: -1)
                layer?.addSublayer(r)
                ring = r
            } else {
                ring?.removeFromSuperlayer()
                ring = nil
            }
            setAccessibilityValue(ringed ? L10n.tr("Selected") : nil)
        }
    }

    private var ring: CALayer?

    override func layout() {
        super.layout()
        ring?.frame = bounds.insetBy(dx: -1, dy: -1)
    }

    private var badgeShown: Bool?

    /// An unpinned extension's badge fades in with the pointer and out after it (#1815).
    override func refresh() {
        super.refresh()
        let show = pinned || hovered || badge.hovered
        guard show != badgeShown else { return }
        let first = badgeShown == nil
        badgeShown = show
        if first || window == nil || SiteHoverView.atOnce {
            badge.isHidden = !show
            badge.alphaValue = show ? 1 : 0
            return
        }
        badge.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SiteControlCenterMotion.duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            badge.animator().alphaValue = show ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if let self, self.badgeShown == false { self.badge.isHidden = true } }
        }
    }

    /// cra://debug: "shown", "fading" or "hidden", the badge as it is drawn now.
    var debugBadge: String {
        let drawn = badge.layer?.presentation()?.opacity ?? Float(badge.alphaValue)
        return badge.isHidden ? "hidden" : drawn < 0.99 ? "fading" : "shown"
    }
}

/// Arc draws these raised: a top-lit gradient, a light top edge and a dark outline.
final class SiteActionButton: SiteHoverView {
    private let colors: SiteControlCenterColors
    private let fill = CAGradientLayer()
    private let highlight = CAGradientLayer()
    private let highlightMask = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let content: NSView
    private var tip: ArcTooltipAnchorView?
    /// The keys its tip shows (cra://debug?siteControls=, #2154).
    var tipKeys: String { tip?.keys.joined() ?? "" }

    convenience init(symbol: String, help: String, colors: SiteControlCenterColors, action: @escaping () -> Void) {
        let glyph = NSImageView()
        glyph.image = symbol == BoostGlyph.symbol ? BoostGlyph.creationImage() : SidebarSymbols.image(symbol, size: 15)
        glyph.contentTintColor = colors.text
        glyph.imageScaling = .scaleNone
        self.init(content: glyph, colors: colors, action: action)
        tip = ArcTooltipAnchorView.attach(to: self, help: help)
        setAccessibilityLabel(tip?.text)
    }

    convenience init(title: String, colors: SiteControlCenterColors, action: @escaping () -> Void) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        label.textColor = colors.text
        label.sizeToFit()
        self.init(content: label, colors: colors, action: action)
        setAccessibilityLabel(title)
    }

    private init(content: NSView, colors: SiteControlCenterColors, action: @escaping () -> Void) {
        self.content = content
        self.colors = colors
        super.init(frame: .zero)
        onClick = action
        wantsLayer = true
        fill.cornerRadius = 7
        fill.cornerCurve = .continuous
        fill.masksToBounds = true
        layer?.addSublayer(fill)
        highlight.colors = [colors.actionHighlight.cgColor, colors.actionHighlight.withAlphaComponent(0).cgColor]
        highlight.locations = [0, 1]
        highlightMask.fillColor = nil
        highlightMask.strokeColor = NSColor.black.cgColor
        highlightMask.lineWidth = 1
        highlight.mask = highlightMask
        layer?.addSublayer(highlight)
        outline.fillColor = nil
        outline.strokeColor = colors.actionOutline.cgColor
        outline.lineWidth = 0.5
        layer?.addSublayer(outline)
        addSubview(content)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Arc's action buttons grow a little under the pointer (#1215, measured from a 60 fps recording of Arc by its
    /// reporter: the outline moves out about 0.9 px on a 97 px button, most of it in the first frame and settled in about
    /// 80 ms, and back the same way): 2 % about the button's middle over 0.1 s, ease-out.
    static let hoverScale: CGFloat = 1.02
    static let hoverDuration: CFTimeInterval = 0.1
    /// The scale the button is at or going to (cra://debug's site controls read).
    private(set) var scale: CGFloat = 1

    override func refresh() {
        let tones = colors.actionFill(hovered: hovered).map(\.cgColor), from = fill.presentation()?.colors ?? fill.colors
        if fill.colors as? [CGColor] != tones {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.colors = tones
            CATransaction.commit()
            fill.ease("colors", from: from, to: tones, over: window != nil && !Self.atOnce ? Self.hoverDuration : 0)
        }
        let target = hovered ? Self.hoverScale : 1
        guard target != scale else { return }
        scale = target
        applyScale(animated: window != nil && !Self.atOnce && !ReduceMotion.isOn)
    }

    /// The fill, outline and glyph scaled about the button's middle (its layer's sublayers, from the layer's anchor at its corner).
    private func scaleTransform(_ s: CGFloat) -> CATransform3D {
        let mid = CGPoint(x: bounds.midX, y: bounds.midY)
        // Keep the same edge travel on the wide Portrait button as on a Site Control Center tile.
        let tileWidth = SiteControlCenterMetrics.tile.width
        let scaleX = 1 + (s - 1) * tileWidth / max(bounds.width, tileWidth)
        let centered = CATransform3DMakeTranslation(mid.x, mid.y, 0)
        return CATransform3DTranslate(CATransform3DScale(centered, scaleX, s, 1), -mid.x, -mid.y, 0)
    }

    private func applyScale(animated: Bool) {
        guard let layer else { return }
        let to = scaleTransform(scale)
        if animated {
            let grow = CABasicAnimation(keyPath: "sublayerTransform")
            grow.fromValue = NSValue(caTransform3D: layer.presentation()?.sublayerTransform ?? layer.sublayerTransform)
            grow.toValue = NSValue(caTransform3D: to)
            grow.duration = Self.hoverDuration
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "hoverScale")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = to
        CATransaction.commit()
    }

    /// cra://debug: the scale and where the fill lands in the button's own frame after it ("1.02 -0.6,-0.6 61.2x33.7").
    var debugScale: String {
        let r = fill.convert(fill.bounds, to: layer)
        return String(format: "%.2f %.1f,%.1f %.1fx%.1f", scale, r.minX, r.minY, r.width, r.height)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        layer?.sublayerTransform = scaleTransform(scale)
        // Flipped: the fill and highlight run from the top (y 0) down.
        fill.startPoint = CGPoint(x: 0.5, y: 0)
        fill.endPoint = CGPoint(x: 0.5, y: 1)
        highlight.frame = bounds
        highlight.startPoint = CGPoint(x: 0.5, y: 0)
        highlight.endPoint = CGPoint(x: 0.5, y: 0.5)
        highlightMask.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil)
        outline.path = CGPath(roundedRect: bounds, cornerWidth: 7, cornerHeight: 7, transform: nil)
        CATransaction.commit()
        if let label = content as? NSTextField {
            label.frame.origin = NSPoint(x: bounds.midX - label.frame.width / 2, y: bounds.midY - label.frame.height / 2)
        } else {
            content.frame = bounds
        }
    }
}

/// A boost's name (CraCore SiteRowTitle): under the pointer its last letters go and its "…" slides in beside the chevron,
/// and back again with the letters after it (#1815).
private final class SiteBoostName: NSView {
    private let title: SiteRowTitle
    private let text = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private let dots = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private var narrowed = false
    /// Counts the turns, so one the pointer cut short doesn't end the next.
    private var turn = 0

    private static func width(_ s: String, in label: NSTextField) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: label.font as Any]).width
    }
    private func width(_ s: String) -> CGFloat { Self.width(s, in: text) }

    init(_ name: String, color: NSColor) {
        title = SiteRowTitle(name) { [text] in Self.width($0, in: text) }
        super.init(frame: NSRect(x: 0, y: 0, width: SiteRowTitle.restWidth + 2 * SidebarText.inset, height: 17))
        wantsLayer = true
        dots.stringValue = "…"
        dots.isHidden = true
        for label in [text, dots] {
            label.textColor = color
            label.wantsLayer = true
            addSubview(label)
        }
        // Cut here, never by the label: two points to spare, so rounding doesn't make it cut again.
        text.frame = NSRect(x: 0, y: 0, width: bounds.width + 2, height: 17)
        dots.frame = NSRect(x: 0, y: 0, width: ceil(width("…")) + 2 * SidebarText.inset + 1, height: 17)
        settle()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func cut(_ narrow: Bool) -> SiteRowTitle.Cut { narrow ? title.hovered : title.rest }

    func narrow(_ on: Bool) {
        guard on != narrowed else { return }
        let from = dots.isHidden ? width(cut(narrowed).text) : dots.frame.minX + (dots.layer?.presentation()?.transform.m41 ?? 0)
        narrowed = on
        turn += 1
        guard title.slides, window != nil, !SiteHoverView.atOnce, !ReduceMotion.isOn else { return settle() }
        let to = width(cut(on).text), now = turn
        text.stringValue = title.hovered.text
        dots.setFrameOrigin(NSPoint(x: to, y: 0))
        dots.isHidden = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.turn == now else { return }
                self.settle()
                guard !on else { return }
                let fade = CATransition()
                fade.duration = SiteRowTitle.lettersFade
                self.text.layer?.add(fade, forKey: "letters")
            }
        }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        (slide.fromValue, slide.toValue, slide.duration) = (from - to, 0, SiteControlCenterMotion.duration)
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dots.layer?.add(slide, forKey: "slide")
        CATransaction.commit()
    }

    private func settle() {
        dots.layer?.removeAnimation(forKey: "slide")
        dots.isHidden = true
        text.stringValue = cut(narrowed).shown
    }

    /// cra://debug: "147 Increase width of c…", and " sliding" after it while its "…" moves.
    var debugShown: String {
        "\(Int(narrowed ? SiteRowTitle.hoverWidth : SiteRowTitle.restWidth)) \(text.stringValue)\(dots.isHidden ? "" : " sliding")"
    }
}

private final class SiteSettingRow: SiteHoverView {
    /// Arc's boost rows: a chevron at the right end on hover, which edits instead of switching.
    let chevron: SiteHoverView?
    /// A boost's row (the readout's `boosts=`), with its chevron or without (a Peek's, #2309).
    let isBoost: Bool
    /// The Safari's Engine row (the readout's engine help), whatever its title is called in Cra's language.
    let isEngine: Bool
    private let accessory: (() -> Void)?
    private let circle = NSView(frame: NSRect(x: 0, y: 0.5, width: 32, height: 32))
    /// A row with a chevron: the title, which makes room for it.
    private let name: SiteBoostName?

    init(symbol: String, title: String, subtitle: String, active: Bool, colors: SiteControlCenterColors, action: @escaping () -> Void,
         accessory: (() -> Void)? = nil) {
        self.accessory = accessory
        isBoost = symbol == BoostGlyph.symbol
        isEngine = symbol == "safari"
        chevron = accessory.map { edit in
            let button = SiteHoverView(frame: NSRect(x: 0, y: 4.5, width: 27, height: 24))
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.cornerCurve = .continuous
            let icon = NSImageView(frame: button.bounds)
            icon.image = SidebarSymbols.image("chevron.right", size: 13, weight: .regular)
            icon.contentTintColor = colors.text
            icon.imageScaling = .scaleNone
            button.addSubview(icon)
            button.onClick = edit
            button.onHover = { [weak button] in
                guard let button else { return }
                button.fill(button.hovered ? colors.tileHover : .clear, over: SiteControlCenterMotion.duration)
            }
            button.alphaValue = 0
            return button
        }
        name = accessory == nil ? nil : SiteBoostName(title, color: colors.text)
        super.init(frame: .zero)
        onClick = action
        wantsLayer = true
        circle.wantsLayer = true
        var sparks = false
        // The glyph is cut out of the circle (#1815). It is unflipped: y grows upwards.
        var glyphs: [(image: NSImage?, middle: NSPoint, turn: CGFloat)]
        if symbol == BoostGlyph.symbol {
            // Arc's brush sits slightly down and right in both states.
            glyphs = [(SidebarSymbols.image("paintbrush.fill", size: 14), NSPoint(x: 16.5, y: 15.5), 0)]
            if active {
                // Keep the address button's twinkle clear of the circle's curved edge.
                sparks = true
            } else {
                glyphs.append((SidebarSymbols.image("sparkle", size: 6.5, weight: .semibold), NSPoint(x: 9.5, y: 22), 0))
            }
        } else {
            glyphs = [(SidebarSymbols.image(symbol, size: 13, weight: .semibold), NSPoint(x: 16, y: 16), 0)]
        }
        let face = NSImageView(frame: circle.bounds)
        face.wantsLayer = true
        if sparks { face.cutBoostSparks(spread: 0.8) }
        face.image = .circle(32, fill: active ? colors.accent : colors.inactive, cutting: glyphs)
        face.imageScaling = .scaleNone
        circle.addSubview(face)
        addSubview(circle)
        // VStack(spacing: 0) of 17 + 16, 8 pt after the circle and 8 pt before the Spacer.
        let textWidth: CGFloat = chevron == nil ? 160 : SiteRowTitle.hoverWidth
        if let name {
            name.setFrameOrigin(NSPoint(x: 40 - SidebarText.inset, y: 0))
            addSubview(name)
        } else {
            let t = NSTextField.sidebarLabel(size: 14, weight: .semibold)
            t.stringValue = title
            t.textColor = colors.text
            t.frame = NSRect(x: 40 - SidebarText.inset, y: 0, width: textWidth + 2 * SidebarText.inset, height: 17)
            addSubview(t)
        }
        let s = NSTextField.sidebarLabel(size: 13)
        s.stringValue = subtitle
        s.textColor = colors.secondary
        s.frame = NSRect(x: 40 - SidebarText.inset, y: 17, width: textWidth + 2 * SidebarText.inset, height: 16)
        addSubview(s)
        // One button for VoiceOver, which an NSView isn't unless it says so.
        setAccessibilityElement(true)
        setAccessibilityLabel("\(title), \(subtitle)")
        setAccessibilityRole(.button)
        if let chevron { addSubview(chevron) }
        if let accessory {
            setAccessibilityCustomActions([NSAccessibilityCustomAction(name: L10n.tr("Edit")) { accessory(); return true }])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if let chevron { chevron.frame.origin.x = bounds.width - chevron.frame.width }
    }

    /// The scale the circle is at or going to (cra://debug).
    private(set) var circleScale: CGFloat = 1

    /// cra://debug: the room its name has and what shows of it: "147 Increase width of c…".
    var debugName: String { name?.debugShown ?? "none" }
    /// cra://debug: the scale the circle is drawn at.
    var debugCircle: CGFloat { circle.layer?.sublayerTransform.m11 ?? 0 }

    /// The circle grows a little with the pointer on the row (#1815); Cra's row dimmed instead, which Arc's doesn't.
    override func refresh() {
        let scale = SiteControlCenterMotion.circleScale(hovered: hovered)
        if scale != circleScale {
            circleScale = scale
            circle.scale(to: scale, over: SiteControlCenterMotion.duration)
        }
        if !hovered { chevron?.hovered = false }
        if let chevron { fadeOnHover(chevron) }
        name?.narrow(hovered)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let accessory, bounds.contains(p), p.x >= bounds.width - 36 {
            pressed = false
            accessory()
            return
        }
        super.mouseUp(with: event)
    }

    /// The chevron's press, for scenarios.
    func pressAccessory() { accessory?() }
}

/// Arc's Boost glyph (boost.sparkle.fill): a flat brush with a sparkle at its top left.
enum BoostGlyph {
    /// What callers pass for it where a symbol name goes.
    static let symbol = "cra.boost"

    static func creationImage() -> NSImage? {
        let image = SidebarCreationSymbol.boost.image()
        image?.size = NSSize(width: 18, height: 18)
        return image
    }
}

/// A WebKit page's place for the extensions: which engine plays it, and what that means here
/// (docs/protected-media.md). Header like the other sections, a line of text, three facts with
/// their glyphs, then "Learn more".
private final class SiteProtectedMediaCard: NSView {
    init(service: String, width: CGFloat, colors: SiteControlCenterColors, learnMore: @escaping () -> Void) {
        // "This site" and "This video" are Cra's words; a service's name has no translation and stays.
        let service = L10n.lookup(service)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        let header = NSTextField.sidebarLabel(size: 14, weight: .bold)
        header.stringValue = L10n.tr("Protected Media")
        header.textColor = colors.header
        header.frame = NSRect(x: -SidebarText.inset, y: 0, width: width + SidebarText.inset, height: 17)
        addSubview(header)
        var y: CGFloat = 25
        let body = NSTextField(wrappingLabelWithString: L10n.tr("\(service) plays with Safari’s engine, which has the DRM it needs. Here, that means:"))
        body.font = .systemFont(ofSize: 13)
        body.textColor = colors.text
        body.isSelectable = false
        body.preferredMaxLayoutWidth = width
        let bodyH = ceil(body.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 400)).height ?? 34)
        body.frame = NSRect(x: 0, y: y, width: width, height: bodyH)
        addSubview(body)
        y += bodyH + 9
        for (symbol, text) in [("person.crop.circle", L10n.tr("You sign in here once")), ("puzzlepiece.extension", L10n.tr("Extensions can’t reach the page")),
                               ("hammer", L10n.tr("Web Inspector instead of DevTools"))] {
            let glyph = NSImageView(frame: NSRect(x: 0, y: y, width: 18, height: 18))
            glyph.image = SidebarSymbols.image(symbol, size: 13, weight: .medium)
            glyph.contentTintColor = colors.secondary
            glyph.imageScaling = .scaleNone
            addSubview(glyph)
            // Wraps rather than truncates: the popover is narrow (236 pt) and the facts must read whole.
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = .systemFont(ofSize: 13)
            label.textColor = colors.text
            label.isSelectable = false
            let textW = width - 26
            let h = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: textW, height: 200)).height ?? 16)
            label.frame = NSRect(x: 26, y: y + 1, width: textW, height: h)
            addSubview(label)
            y += max(24, h + 8)
        }
        let link = SiteLinkLabel(text: L10n.tr("Learn more"), colors: colors, action: learnMore)
        link.frame = NSRect(x: 0, y: y + 2, width: 90, height: 18)
        addSubview(link)
        y += 22
        setFrameSize(NSSize(width: width, height: y))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Protected Media. \(service) plays with Safari’s engine. You sign in here once, extensions don’t run here, Web Inspector instead of DevTools."))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
}

/// "Learn more": secondary text that turns the text colour under the pointer.
private final class SiteLinkLabel: SiteHoverView {
    private let label = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let colors: SiteControlCenterColors

    init(text: String, colors: SiteControlCenterColors, action: @escaping () -> Void) {
        self.colors = colors
        super.init(frame: .zero)
        onClick = action
        label.stringValue = text
        label.textColor = colors.secondary
        addSubview(label)
        setAccessibilityLabel(text)
        setAccessibilityRole(.link)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: -SidebarText.inset, y: 0, width: bounds.width + 2 * SidebarText.inset, height: bounds.height)
    }

    override func refresh() {
        label.textColor = hovered ? colors.text : colors.secondary
        guard window != nil, !Self.atOnce else { return }
        let fade = CATransition()
        fade.duration = SiteControlCenterMotion.duration
        label.layer?.add(fade, forKey: "hover")
    }
}

/// Pressed, it shows the page's certificate (Arc closes the control center and opens it).
private final class SiteSecurityPill: SiteFooterButton {
    private let colors: SiteControlCenterColors
    private let clickable: Bool

    init(secure: Bool, colors: SiteControlCenterColors, action: (() -> Void)?) {
        self.colors = colors
        clickable = action != nil
        super.init(frame: .zero)
        if let action { onClick = action }
        addFace(radius: 8, curve: .continuous)
        let lock = NSImageView()
        lock.image = SidebarSymbols.image(secure ? "lock.fill" : "lock.open.fill", size: 12, weight: .semibold)
        lock.contentTintColor = colors.text
        lock.imageScaling = .scaleNone
        let label = NSTextField.sidebarLabel(size: 14, weight: .semibold)
        label.stringValue = secure ? L10n.tr("Secure") : L10n.tr("Not Secure")
        label.textColor = colors.text
        let lw = lock.image?.size.width ?? 10
        let tw = ceil(label.attributedStringValue.size().width)
        setFrameSize(NSSize(width: 10 + lw + 6 + tw + 10, height: 32))
        lock.frame = NSRect(x: 10, y: 0, width: lw, height: 32)
        label.frame = NSRect(x: 10 + lw + 6 - SidebarText.inset, y: (32 - 17) / 2, width: tw + 2 * SidebarText.inset, height: 17)
        addSubview(lock)
        addSubview(label)
        _ = ArcTooltipAnchorView.attach(to: self, help: secure ? L10n.tr("Your connection to this site is secure") : L10n.tr("Your connection to this site is not secure"))
        setAccessibilityElement(true)
        setAccessibilityLabel(label.stringValue)
        setAccessibilityRole(clickable ? .button : .staticText)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func refresh() {
        // With nothing to open too: Arc's "Not Secure" answers the pointer the same.
        follow(fill: colors.footerFill, colors: colors)
    }
}

/// Arc's footer "…": Clear Cache, Clear Cookies, Manage Extensions, Add Extension, All Site Settings, with Cra's
/// Clear Site Data after Arc's two clearing rows (CraCore SiteMoreMenu, #853).
private final class SiteMoreButton: SiteFooterButton {
    private let colors: SiteControlCenterColors
    private let actions: SiteControlCenterActions

    init(colors: SiteControlCenterColors, actions: SiteControlCenterActions) {
        self.colors = colors
        self.actions = actions
        super.init(frame: .zero)
        addFace(radius: 16, curve: .circular)
        let glyph = NSImageView(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        glyph.image = SidebarSymbols.image("ellipsis", size: 13, weight: .bold)
        glyph.contentTintColor = colors.text
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
        _ = ArcTooltipAnchorView.attach(to: self, help: L10n.tr("More"))
        setAccessibilityLabel(L10n.tr("More"))
        setAccessibilityRole(.button)
        onClick = { [weak self] in
            guard let self else { return }
            let menu = Self.menu(self.actions)
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The menu, its rows from SiteMoreMenu. New Boost… is off without a page that takes a boost.
    static func menu(_ actions: SiteControlCenterActions) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for group in SiteMoreMenu.groups {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            for row in group {
                let run: () -> Void
                switch row {
                case .clearCache: run = actions.clearCache
                case .clearCookies: run = actions.clearCookies
                case .clearSiteData: run = actions.clearSiteData
                case .manageBoosts: run = actions.manageBoosts
                case .newBoost: run = { actions.newBoost?() }
                case .manageExtensions: run = actions.manageExtensions
                case .addExtension: run = actions.addExtension
                case .allSiteSettings: run = actions.siteSettings
                }
                let item = BlockMenuItem(title: row.title, action: run)
                if row == .newBoost { item.isEnabled = actions.newBoost != nil }
                menu.addItem(item)
            }
        }
        return menu
    }

    /// cra://debug?siteControlsPress=More:<row>: the "…" menu's row run as a pick would, or its rows listed.
    func debugPick(_ title: String) -> String {
        let menu = Self.menu(actions)
        let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: "|")
        guard let item = menu.items.first(where: { $0.title == title }) as? BlockMenuItem else { return "more menu: \(titles)" }
        item.perform()
        return "more menu picked \(title): \(titles)"
    }

    override func refresh() {
        follow(fill: colors.moreFill, colors: colors)
    }
}

final class BlockMenuItem: NSMenuItem {
    private let block: () -> Void
    init(title: String, action: @escaping () -> Void) {
        block = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { block() }
    /// What a pick runs (SiteMoreButton.debugPick).
    func perform() { block() }
}

/// Shows the Site Control Center in an NSPopover under a toolbar or pill button.
@MainActor
final class SiteControlCenterPopover: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    /// Esc closes the popover wherever the keyboard is, as Arc's (#1938): with the floating sidebar's panel key it went
    /// to the panel, which closed the browser window.
    private var escapeMonitor: Any?
    /// When the mouse-down that closed the popover from outside happened (event time).
    private var closingClick: TimeInterval?

    var isShown: Bool { popover?.isShown == true }

    /// The sliders button pressed while the popover is up, or by the click that just closed it:
    /// it closes (and stays closed) instead of opening again. Asked before anything slower than
    /// the click itself (the page's DRM question), while the click is still the current event.
    func closesInstead() -> Bool {
        // A transient popover closes on the mouse-down outside it; the button fires on that
        // click's mouse-up. The same click on the sliders button closes it, as in Arc,
        // however long the press took (GitHub #42): the latest mouse-down is the closing one.
        let closedByThisClick = closingClick.map { t in
            NSApp.currentEvent?.type == .leftMouseUp
                && abs(ProcessInfo.processInfo.systemUptime - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) - t) < 0.05
        } ?? false
        closingClick = nil
        if let popover, popover.isShown { popover.performClose(nil); return true }
        return closedByThisClick
    }

    /// `safariPart`: only the Protected Media card and the Safari's Engine switch, for the compass in the address field.
    func show(relativeTo rect: NSRect, of view: NSView, url: String, secure: Bool, dark: Bool, themeColor: String? = nil, profile: String, incognito: Bool = false, tab: UUID?,
              protectedMedia: String? = nil, safariEngine: SafariEngineRow? = nil, engine: PageEngine = .chromium, toggleChecked: Bool = false,
              store: SidebarStore, actions: SiteControlCenterActions, safariPart: Bool = false) {
        if !toggleChecked, closesInstead() { endPicking(); return }
        if let popover, popover.isShown { replacing = true; popover.performClose(nil); replacing = false }
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var acts = actions
        // Every action ends the popover, as in Arc (pinning keeps it open, and the share list
        // opens over it).
        func closing(_ f: @escaping () -> Void) -> () -> Void { { [weak p] in p?.performClose(nil); f() } }
        acts.copyURL = closing(actions.copyURL)
        acts.capture = closing(actions.capture)
        acts.captureFullPage = closing(actions.captureFullPage)
        acts.runExtension = { [weak p] id in p?.performClose(nil); actions.runExtension(id) }
        acts.addExtension = closing(actions.addExtension)
        acts.manageExtensions = closing(actions.manageExtensions)
        acts.siteSettings = closing(actions.siteSettings)
        acts.clearCache = closing(actions.clearCache)
        acts.clearCookies = closing(actions.clearCookies)
        acts.clearSiteData = closing(actions.clearSiteData)
        acts.showCertificate = actions.showCertificate.map(closing)
        acts.learnAboutProtectedMedia = closing(actions.learnAboutProtectedMedia)
        // The page opens again in the other engine: the popover's content would be the old page's.
        acts.pressSafariEngine = { [weak p] row in p?.performClose(nil); actions.pressSafariEngine(row) }
        acts.newBoost = actions.newBoost.map(closing)
        acts.editBoost = actions.editBoost.map { edit in { [weak p] id in p?.performClose(nil); edit(id) } }
        acts.manageBoosts = closing(actions.manageBoosts)
        let content = SiteControlCenterView(url: url, secure: secure, dark: dark, themeColor: themeColor, profile: profile, incognito: incognito, tab: tab, protectedMedia: protectedMedia,
                                            safariEngine: safariEngine, engine: engine, safariPart: safariPart, actions: acts, store: store)
        let host = NSViewController()
        host.view = content
        host.preferredContentSize = content.frame.size
        content.onResize = { [weak host] in host?.preferredContentSize = $0 }
        p.contentViewController = host
        popover = p
        p.show(relativeTo: rect, of: view, preferredEdge: .minY)
        if let m = escapeMonitor { NSEvent.removeMonitor(m) }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard event.keyCode == 53, let self, self.picker == nil, self.isShown else { return event }
                self.close()
                return nil
            }
        }
        onShown(true)
        showPicked()
        if letGoBeforeShown { letGo() }
    }

    /// An old popover closing for a new one: a picker started for the new one goes on.
    private var replacing = false
    /// While the popover is open the URL field keeps its buttons, so it hangs from its sliders, as in Arc (#1769).
    var onShown: (Bool) -> Void = { _ in }

    func close() { popover?.performClose(nil) }

    // MARK: ⌘E's picker (#709)

    private var picker: ExtensionPicker?
    private var pickerMonitors: [Any] = []
    /// ⌘ was let go before the popover was up (it waits up to 0.3 s on the page): it runs once it is.
    private var letGoBeforeShown = false

    var isPicking: Bool { picker != nil }

    private var content: SiteControlCenterView? { popover?.contentViewController?.view as? SiteControlCenterView }

    /// Rings the first extension and follows the keyboard: `isPickerKey` (the Open Extensions shortcut) rings the
    /// next one, letting go of ⌘ runs the ringed one, Esc closes. The popover is up or about to be.
    func startPicking(isPickerKey: @escaping (NSEvent) -> Bool) {
        endPicking()
        picker = ExtensionPicker()
        letGoBeforeShown = false
        showPicked()
        pickerMonitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.picker != nil else { return event }
                    if event.keyCode == 53 { self.endPicking(); self.close(); return nil }
                    guard isPickerKey(event) else { return event }
                    self.step()
                    return nil
                }
            },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated {
                    if !event.modifierFlags.contains(.command) { self?.letGo() }
                    return event
                }
            },
        ].compactMap { $0 }
    }

    /// The shortcut again, ⌘ still held: the next extension.
    func step() {
        picker?.press()
        showPicked()
    }

    private func showPicked() {
        guard let picker, let content else { return }
        content.picked = picker.picked(among: content.extensionCount)
    }

    private func letGo() {
        guard picker != nil else { return }
        guard let content, popover?.isShown == true else {
            // Shown within the page's 0.3 s, it runs then; a popover that never came (no window) ends the picker.
            letGoBeforeShown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.letGoBeforeShown, self.popover?.isShown != true else { return }
                self.endPicking()
            }
            return
        }
        endPicking()
        // Nothing ringed (no extensions): the Site Control Center stays up, as opened by its button.
        let name = content.pickedName
        if content.runPicked() { CraLog.note("extension picker: runs \(name ?? "?")") } else { content.picked = nil }
    }

    private func endPicking() {
        pickerMonitors.forEach(NSEvent.removeMonitor)
        pickerMonitors = []
        picker = nil
        letGoBeforeShown = false
    }

    /// cra://debug?siteControlsRead=1 (#478): "site controls: actions=Share|New Boost|… boosts=My Boost, Enabled|…".
    func debugRead(label: String = "1") {
        guard let root = popover?.contentViewController?.view, popover?.isShown == true else { return CraLog.note("site controls: closed") }
        var actions: [String] = [], rows: [String] = [], editable: [String] = []
        func walk(_ v: NSView) {
            if let b = v as? SiteActionButton { actions.append((b.accessibilityLabel() ?? "") + (b.tipKeys.isEmpty ? "" : " " + b.tipKeys)) }
            if let row = v as? SiteSettingRow, row.isBoost {
                rows.append(row.accessibilityLabel() ?? "")
                if row.accessibilityCustomActions()?.isEmpty == false { editable.append(row.accessibilityLabel() ?? "") }
            }
            v.subviews.forEach(walk)
        }
        walk(root)
        CraLog.note("site controls: actions=\(actions.joined(separator: "|")) boosts=\(rows.joined(separator: "|"))")
        // The boost rows with a chevron (the editor), which a Peek's leave out (#2309).
        CraLog.note("site controls boost editors \(label): \(editable.isEmpty ? "none" : editable.joined(separator: "|"))")
        CraLog.note("site controls page \(label): \((root as? SiteControlCenterView)?.debugURL ?? "none")")
        // Each action button's scale and its fill after it (#1215: Arc's grow a little under the pointer).
        var scales: [String] = []
        func scalesOf(_ v: NSView) {
            if let b = v as? SiteActionButton { scales.append("\(b.accessibilityLabel() ?? "?")=\(b.debugScale)") }
            v.subviews.forEach(scalesOf)
        }
        scalesOf(root)
        CraLog.note("site controls scale \(label): \(scales.joined(separator: " | "))")
        // The colours a light popover takes from the space (#1215).
        if let colours = (root as? SiteControlCenterView)?.debugColours { CraLog.note("site controls colours \(label): \(colours)") }
        // The extension ⌘E's picker rings (#709), under the read's label.
        CraLog.note("site controls picked \(label): \((root as? SiteControlCenterView)?.pickedName ?? "none")")
        // What the pointer does to the rows' circles, the footer's two buttons and the pin badges (#1815).
        var hover: [String] = [], names: [String] = []
        func hoverOf(_ v: NSView) {
            let name = v.accessibilityLabel() ?? "?"
            if let row = v as? SiteSettingRow { hover.append(name + String(format: "=%.3f", row.debugCircle)) }
            if let button = v as? SiteFooterButton { hover.append(name + String(format: "=%.3f", button.debugScale)) }
            if let tile = v as? SiteExtensionTile { hover.append(name + "=pin " + tile.debugBadge) }
            if let row = v as? SiteSettingRow, row.isBoost { names.append(row.debugName) }
            v.subviews.forEach(hoverOf)
        }
        hoverOf(root)
        CraLog.note("site controls hover \(label): \(hover.joined(separator: " | "))")
        // The boosts' names as they are cut, and the room each has (#1815).
        CraLog.note("site controls names \(label): \(names.isEmpty ? "none" : names.joined(separator: " | "))")
        // The extension grid's tiles, "<name>=on" or "=off" (dimmed on a WebKit page), and the Protected Media card.
        var tiles: [String] = [], card = false
        func tilesOf(_ v: NSView) {
            if let t = v as? SiteExtensionTile { tiles.append("\(t.accessibilityLabel() ?? "?")=\(t.offHelp == nil ? "on" : "off")") }
            if v is SiteProtectedMediaCard { card = true }
            v.subviews.forEach(tilesOf)
        }
        tilesOf(root)
        CraLog.note("site controls extensions \(label): \(tiles.isEmpty ? "none" : tiles.joined(separator: ",")) card=\(card ? 1 : 0)")
        // The Settings rows, each "title, state" ("Safari’s Engine, This Video").
        var settings: [String] = []
        func rowsOf(_ v: NSView) {
            if v is SiteSettingRow, v.accessibilityCustomActions()?.isEmpty != false { settings.append(v.accessibilityLabel() ?? "") }
            v.subviews.forEach(rowsOf)
        }
        rowsOf(root)
        CraLog.note("site controls settings: \(settings.joined(separator: "|"))")
        // The same under the read's label, so a scenario can tell its reads apart (#2320).
        CraLog.note("site controls rows \(label): \(settings.joined(separator: "|"))")
        // The Safari's Engine switch's help, its tooltip (#1203).
        var help = "none"
        func helpOf(_ v: NSView) {
            if let row = v as? SiteSettingRow, row.isEngine { help = row.toolTip ?? "none" }
            v.subviews.forEach(helpOf)
        }
        helpOf(root)
        CraLog.note("site controls engine help: \(help)")
        // The arrow's fill (#723): the colour behind the popover's frame, which draws the arrow, against the body's.
        let view = root as? SiteControlCenterView
        let hex = { (c: CGColor?) -> String in
            guard let rgb = c.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return "none" }
            let byte = { (v: CGFloat) -> Int in Int((v * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
        }
        let frame = view?.arrowFill?.superview
        let body = (root.layer?.backgroundColor).flatMap { $0.alpha == 0 ? "material" : nil } ?? hex(root.layer?.backgroundColor)
        CraLog.note("site controls arrow \(label): fill=\(view?.arrowFill == nil ? "material" : hex(view?.arrowFill?.layer?.backgroundColor)) body=\(body)"
                    + " behindFrame=\(frame != nil && frame === root.window?.contentView?.superview && frame?.subviews.first === view?.arrowFill ? 1 : 0)"
                    + " window=\(root.window?.windowNumber ?? 0)")
    }

    /// cra://debug?windowPicture=<png>&target=sitecontrols.
    var debugWindow: NSWindow? { popover?.contentViewController?.view.window }

    /// cra://debug?siteControlsPress=<label>[&accessory=1] (#478): the button or row with that
    /// accessibility label (a row's chevron with `accessory`) pressed as a click would.
    func debugPress(_ label: String, accessory: Bool) {
        guard let root = popover?.contentViewController?.view else { return CraLog.note("site controls press: closed") }
        func find(_ v: NSView, _ name: String? = nil) -> NSView? {
            // An extension's tile by its name too (#531).
            if (v is SiteActionButton || v is SiteSettingRow || v is SiteExtensionTile), v.accessibilityLabel() == (name ?? label) { return v }
            for s in v.subviews { if let f = find(s, name) { return f } }
            return nil
        }
        // "More:<row>" (or "More:" to list them): a row of the "…" menu, which a scenario can't pop up (#853).
        if label.hasPrefix("More:") {
            func more(_ v: NSView) -> SiteMoreButton? { (v as? SiteMoreButton) ?? v.subviews.lazy.compactMap(more).first }
            return CraLog.note("site controls \(more(root)?.debugPick(String(label.dropFirst(5))) ?? "more menu: no button")")
        }
        // "Footer:": the Secure pill's and the "…"'s fills, "pill=white 0.04 more=white 0.04" (#1769).
        if label == "Footer:" {
            func fill(_ v: SiteFooterButton?) -> String {
                guard let c = v?.debugFill.flatMap({ NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }) else { return "-" }
                let tone = c.redComponent > 0.5 ? "white" : c.redComponent < 0.1 ? "black" : String(format: "#%02X%02X%02X", Int(c.redComponent * 255),
                                                                                                  Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                return "\(tone) " + String(format: "%.2f", c.alphaComponent)
            }
            func first<T: NSView>(_ v: NSView, _ type: T.Type) -> T? { (v as? T) ?? v.subviews.lazy.compactMap { first($0, type) }.first }
            return CraLog.note("site controls footer: pill=\(fill(first(root, SiteSecurityPill.self))) more=\(fill(first(root, SiteMoreButton.self)))")
        }
        // "Menu:<extension>": the rows of an extension tile's right-click menu (#1769), which a scenario can't pop up.
        if label.hasPrefix("Menu:") {
            let name = String(label.dropFirst(5))
            guard let tile = find(root, name) as? SiteExtensionTile, let menu = tile.contextMenu?() else {
                return CraLog.note("site controls menu \(name): no tile")
            }
            let rows = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: "|")
            return CraLog.note("site controls menu \(name): \(rows)")
        }
        // "Section:<title>": a section header's hover text fading in, then clicked (#1815).
        if label.hasPrefix("Section:") {
            let title = String(label.dropFirst(8))
            func section(_ v: NSView) -> SiteSectionView? {
                if let s = v as? SiteSectionView, s.title == title { return s }
                return v.subviews.lazy.compactMap(section).first
            }
            guard let s = section(root) else { return CraLog.note("site controls section \(title): none") }
            return s.debugHoverAndClick { CraLog.note("site controls \($0)") }
        }
        // "Hover:<control>" / "Unhover:<control>": the pointer onto a control or off it (#1215), "Down:<control>" the
        // mouse down on it (#1815): an action button, a row, an extension's tile, "Secure" or "More".
        for (prefix, over, down) in [("Hover:", true, false), ("Unhover:", false, false), ("Down:", true, true)] where label.hasPrefix(prefix) {
            let name = String(label.dropFirst(prefix.count))
            func footer(_ v: NSView) -> SiteHoverView? {
                if let button = v as? SiteFooterButton, button.accessibilityLabel() == name { return button }
                return v.subviews.lazy.compactMap(footer).first
            }
            var control = find(root, name) as? SiteHoverView ?? footer(root)
            // With `accessory`, a row's chevron.
            if accessory { control = (control as? SiteSettingRow)?.chevron }
            guard let control else { return CraLog.note("site controls press: no \(label)") }
            control.debugPointer(over: over, down: down)
            CraLog.note("site controls pressed \(label)")
            if let row = control as? SiteSettingRow, row.isBoost { CraLog.note("site controls name \(label): \(row.debugName)") }
            // How long its fill takes from here, "0.00" when it is there already (#1815).
            func longest(_ layer: CALayer) -> TimeInterval {
                let fills = (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
                    .filter { $0.keyPath == "backgroundColor" || $0.keyPath == "colors" }.map(\.duration)
                return max(fills.max() ?? 0, (layer.sublayers ?? []).map(longest).max() ?? 0)
            }
            return CraLog.note("site controls fill \(label)\(accessory ? " chevron" : ""): " + String(format: "%.2f", control.layer.map(longest) ?? 0))
        }
        // "Tip:<extension>" / "PinTip:<extension>": its name's tip or its badge's, and where the pointed corner lies from
        // the tile's top right corner or the badge's middle: "Tip:Fixture: bottomLeading -5.5,-5.5" (#1815).
        for (prefix, pin) in [("PinTip:", true), ("Tip:", false)] where label.hasPrefix(prefix) {
            guard let tile = find(root, String(label.dropFirst(prefix.count))) as? SiteExtensionTile,
                  let anchor = (pin ? tile.badge : tile).subviews.lazy.compactMap({ $0 as? ArcTooltipAnchorView }).first else {
                return CraLog.note("site controls press: no \(label)")
            }
            _ = ArcTooltipController.shared.debugShow(for: anchor)
            let tip = ArcTooltipController.shared.debugFrame, target = anchor.screenFrame
            let from = pin ? NSPoint(x: target.midX, y: target.midY) : NSPoint(x: target.maxX, y: target.maxY)
            CraLog.note("site controls \(label): \(ArcTooltipController.shared.debugPointing) "
                        + String(format: "%.1f,%.1f", tip.minX - from.x, (pin ? tip.maxY : tip.minY) - from.y))
            return
        }
        guard let v = find(root) else { return CraLog.note("site controls press: no \(label)") }
        if accessory, let row = v as? SiteSettingRow { row.pressAccessory() } else { _ = v.accessibilityPerformPress() }
        CraLog.note("site controls pressed \(label)")
    }

    /// While the share list is up the popover only closes when Cra closes it: a transient one
    /// can go when a menu opens over it.
    func holdOpen(_ hold: Bool) { popover?.behavior = hold ? .applicationDefined : .transient }

    func popoverWillClose(_ notification: Notification) {
        if let e = NSApp.currentEvent, e.type == .leftMouseDown { closingClick = e.timestamp }
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        if let m = escapeMonitor { NSEvent.removeMonitor(m) }
        escapeMonitor = nil
        onShown(false)
        if !replacing { endPicking() }
    }
}

/// The Site Control Center's share list (GitHub #90). macOS finds the share extensions the
/// first time a process asks, about 0.3 s on the main thread, so that happens once off it
/// soon after launch. The list keeps the system's own services, as Arc's shorter one does.
@MainActor
final class SharePicker: NSObject, @preconcurrency NSSharingServicePickerDelegate {
    static let shared = SharePicker()
    private static let kept: [NSSharingService.Name] = [
        .composeMessage, .composeEmail, .sendViaAirDrop, .init("com.apple.Notes.SharingExtension"),
        .init("com.apple.reminders.sharingextension"),
    ]
    private var picker: NSSharingServicePicker?
    private var done: (_ chose: Bool) -> Void = { _ in }

    nonisolated static func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            // Deprecated, but the only call that finds them without showing a menu.
            _ = NSSharingService.sharingServices(forItems: [URL(string: "https://example.com")!])
        }
    }

    /// Arc's Share ▸ submenu on a sidebar tab: the same services, as menu items.
    static func addMenu(to menu: NSMenu, url: URL) {
        let sub = NSMenu()
        for name in kept {
            guard let service = NSSharingService(named: name), service.canPerform(withItems: [url]) else { continue }
            let item = MenuItems.add(sub, service.title, image: service.image) { service.perform(withItems: [url]) }
            item.image?.size = NSSize(width: 16, height: 16)
        }
        guard !sub.items.isEmpty else { return }
        let share = NSMenuItem(title: L10n.tr("Share"), action: nil, keyEquivalent: "")
        share.submenu = sub
        menu.addItem(share)
    }

    /// `done` runs when the list goes, `chose` when a service was picked.
    func show(_ url: URL, relativeTo anchor: NSView, done: @escaping (_ chose: Bool) -> Void) {
        let picker = NSSharingServicePicker(items: [url])
        picker.delegate = self
        self.picker = picker
        self.done = done
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                              proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        // NSSharingService has no public name: match the titles of the named services.
        let titles = Set(Self.kept.compactMap { NSSharingService(named: $0)?.title })
        let kept = proposedServices.filter { titles.contains($0.title) }
        return kept.isEmpty ? proposedServices : kept
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard sharingServicePicker === picker else { return }
        picker = nil
        done(service != nil)
    }
}
