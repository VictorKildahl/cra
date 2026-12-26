import AppKit

/// Arc 1.171's "now playing" player over the bottom of the tab list (issue #33): Arc's
/// MediaControlsFeature (MiniPlayerView in a MediaControlsHostingView), measured from window
/// captures at 2x and 120 fps recordings of a running Arc (31 Oct 2026) and read from its
/// binary (Swift metadata, the PlaybackControlForeground colour asset, tooltip strings).
///
/// Cards sit 8 pt in from the sidebar's edges with 6.5 pt corners, bottom where the tab list ends
/// (50 pt above the window's), filled with the window palette's `backgroundExtra`: 15 % of the
/// theme's deep shade on dark spaces, near-white on light ones. At rest only the newest card
/// shows, 32.5 pt tall: favicon ("Back to Tab"), previous, play/pause, next and volume, laid out
/// like an HStack (glyphs 16 / 13 / 8.5 / 13 / 19 pt wide, equal gaps, 14 pt in on the left and
/// 12.5 on the right). Up to two more peek out behind it, each 7 pt higher, 5 pt narrower a side
/// and 20 % fainter; the second shows the tops of its controls at 15 %, 7.25 pt higher than the
/// front card's. Hovering opens every card to 65.5 pt with the tab's title (13 pt, 14.5 pt in,
/// centred 16.25 pt from the top), Picture in Picture for a video and ✕, stacked upward 5 pt apart,
/// oldest on top, in 0.2 s (ease-out); leaving folds them back the same way. The volume button
/// opens a drawer, one more 32.75 pt row with a slider, and stays lit while it is open. Glyphs are
/// PlaybackControlForeground (white 66 % / black 50 %), a third of that when unavailable, with a
/// 24 × 23 pt square (white 7 % / black 8 %) on hover. The tab on screen has no card.
enum NowPlayingMetrics {
    static let inset: CGFloat = 8
    static let collapsedHeight: CGFloat = 32.5
    static let expandedHeight: CGFloat = 65.5
    static let drawerHeight: CGFloat = 33
    static let gap: CGFloat = 5
    static let peek: CGFloat = 7
    static let peekInset: CGFloat = 5
    static let peekFade: CGFloat = 0.2
    static let restingCards = 3
    static let ghostLift: CGFloat = 7.25
    static let ghostAlpha: CGFloat = 0.15
    static let corner: CGFloat = 6.5
    static let closeCentreFromRight: CGFloat = 21.75
    static let pipCentreFromRight: CGFloat = 45.5
    static let titleCentreFromTop: CGFloat = 16.25
    static let rowCentreFromBottom = collapsedHeight / 2
    static let playbackIconSize: CGFloat = 14.5
    static let controlWidths: [CGFloat] = [16, 13, 8.5, 13, 19]
    static let controlsLeading: CGFloat = 14
    static let controlsTrailing: CGFloat = 12.5
    /// A call card's buttons (#1054), Arc 1.176.1: glyph centres from the card's right edge, and their symbols' size.
    static let microphoneCentreFromRight: CGFloat = 50
    static let cameraCentreFromRight: CGFloat = 21.75
    static let callIconSize: CGFloat = 13.5

    /// Height the tab list gives up while the player rests (with its gap to the list).
    static func restHeight(cards: Int) -> CGFloat { tray.restHeight(cards: cards) }

    static let tray = NowPlayingTrayLayout(collapsedHeight: collapsedHeight, expandedHeight: expandedHeight, drawerHeight: drawerHeight,
                                           gap: gap, peek: peek, peekInset: peekInset, inset: inset, ghostRow: true,
                                           // #1818: Arc opens and folds in 0.2 s on one curve (PlayerCardMotion, fitted to giladgd's
                                           // recording); (0.15, 0.85, 0.3, 1) was there in two frames.
                                           openDuration: PlayerCardMotion.duration, openCurve: arcCurve,
                                           closeDuration: PlayerCardMotion.duration, closeCurve: arcCurve, hoverDelay: 0)
    private static var arcCurve: (Float, Float, Float, Float) {
        let c = PlayerCardMotion.curve
        return (Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
    }
}

/// How the tray stacks and moves one style's cards (Arc's, or the island's, Discussion #761): Arc's stack either
/// way, the newest in front with up to two peeking out behind, opening every card on hover.
struct NowPlayingTrayLayout {
    let collapsedHeight: CGFloat
    let expandedHeight: CGFloat
    let drawerHeight: CGFloat
    let gap: CGFloat
    let peek: CGFloat
    let peekInset: CGFloat
    let inset: CGFloat
    /// The second card shows the tops of its controls (Arc's ghost row).
    let ghostRow: Bool
    let openDuration: TimeInterval
    let openCurve: (Float, Float, Float, Float)
    let closeDuration: TimeInterval
    let closeCurve: (Float, Float, Float, Float)
    /// How long the pointer rests on the cards before they open (the island's 0.12 s; Arc's at once).
    let hoverDelay: TimeInterval
    let restingCards = 3
    let peekFade: CGFloat = 0.2
    /// An open card's height for its width, where it depends on it (the island stacks when narrow).
    var openHeight: ((CGFloat) -> CGFloat)? = nil
    /// The cards' corners, which an agent card in the stack takes too: Arc's 6.5 pt, the island's a tab row's (it follows
    /// Settings ▸ Tabs ▸ Tab height, so it's read each time).
    var corner: () -> CGFloat = { NowPlayingMetrics.corner }

    func expandedHeight(width: CGFloat) -> CGFloat { openHeight?(width) ?? expandedHeight }

    func restHeight(cards: Int) -> CGFloat {
        cards == 0 ? 0 : collapsedHeight + CGFloat(min(cards, restingCards) - 1) * peek + 8
    }
}

/// What the tray needs from a card of either style.
@MainActor
protocol NowPlayingCard: NSView {
    var colors: NowPlayingColors { get set }
    var drawerOpen: Bool { get set }
    var contentHidden: Bool { get set }
    var ghostVisible: Bool { get set }
    func apply(_ m: NowPlayingCardModel)
    /// The stack opened or folded (the island swaps its rest row for the open card).
    func setOpened(_ open: Bool, animated: Bool)
    /// Only playback cards that fit in the open tray need a glass surface.
    func setControlGlass(visible: Bool, opacity: CGFloat?)
    /// Moves the progress row on while the card is open.
    func tick(now: TimeInterval)
    /// What the progress row's times run on; nil without them.
    var shownClock: NowPlayingClock? { get }
    var debugReadout: String { get }
    /// The card's height in the open stack at a width, when it isn't the style's open card (an agent card's).
    func openHeight(width: CGFloat) -> CGFloat?
}

extension NowPlayingCard {
    func openHeight(width: CGFloat) -> CGFloat? { nil }
}

extension NowPlayingCard {
    func setOpened(_ open: Bool, animated: Bool) {}
    func setControlGlass(visible: Bool, opacity: CGFloat?) {}
    func tick(now: TimeInterval) {}
    var shownClock: NowPlayingClock? { nil }
    var debugReadout: String { "arc h=\(Int(frame.height.rounded()))" }
}

/// The card's colours for a theme colour and scheme. Arc derives them from the window palette
/// (`backgroundExtra`, `PlaybackControlForeground`, `tintedLight`, `shadedDark`); Cra has no Arc
/// palette, so its shades are rebuilt from the theme colour (SpaceTheme.shadedDark).
/// Settings ▸ Tabs ▸ "Player in the space's colour" (`tint` .theme, Ideas #366, not in Arc): the fill
/// is the sidebar's own colour under a selected tab's white (NowPlayingTint.themeFill); the rest stays.
/// Under the translucent sidebar too, `glass` is the colour laid over the card's own capture of what is
/// behind the window (NowPlayingTint.glassOverlay, NowPlayingFillView), and `fill` stands in where there's none.
/// `floatingGlass` is the one laid over the auto-hiding sidebar's material when the card is in that panel (#1114).
struct NowPlayingColors {
    let isDark: Bool
    private(set) var fill: NSColor
    private(set) var artworkFill: NSColor?
    private(set) var glass: NSColor?
    private(set) var floatingGlass: NSColor?
    /// The docked sidebar's glass is live: false while the window is inactive, when it is flat (#2132).
    let glassActive: Bool
    let foreground: NSColor
    let title: NSColor
    let hover: NSColor
    let placeholder: NSColor
    let trackFilled: NSColor
    let trackEmpty: NSColor
    let knob: NSColor

    init(themeColor hex: String?, dark: Bool, tint: NowPlayingTint = .arc, ground: NSColor? = nil,
         glass: (r: Double, g: Double, b: Double, a: Double)? = nil,
         floatingGlass: (r: Double, g: Double, b: Double, a: Double)? = nil, glassActive: Bool = true) {
        self.glassActive = glassActive
        let c = HexColor.components(hex ?? "") ?? (0.5, 0.5, 0.5)
        let (h, s, _) = SpaceTheme.hsb(c.r, c.g, c.b)
        let grey = s < 0.05
        func color(_ s: Double, _ v: Double) -> NSColor {
            let o = SpaceTheme.rgb(h: h, s: s, v: v)
            return NSColor(srgbRed: o.0, green: o.1, blue: o.2, alpha: 1)
        }
        let shaded = SpaceTheme.shadedDark(hex)
        isDark = dark
        if dark {
            fill = NSColor(RGB.black.mixed(with: shaded, 0.15))
            foreground = NSColor.white.withAlphaComponent(0.66)
            title = NSColor.white.withAlphaComponent(0.81)
            hover = NSColor.white.withAlphaComponent(0.07)
            placeholder = NSColor.white.withAlphaComponent(0.14)
            trackFilled = color(grey ? 0 : 0.25, 0.99)
            trackEmpty = NSColor.white.withAlphaComponent(0.1)
            knob = NSColor(srgbRed: 0.86, green: 0.86, blue: 0.85, alpha: 1)
        } else {
            fill = color(grey ? 0 : 0.012, 0.996)
            foreground = NSColor.black.withAlphaComponent(0.5)
            title = NSColor.black.withAlphaComponent(0.85)
            hover = NSColor.black.withAlphaComponent(0.08)
            placeholder = NSColor.black.withAlphaComponent(0.15)
            trackFilled = NSColor(shaded)
            trackEmpty = NSColor.black.withAlphaComponent(0.18)
            knob = .white
        }
        if tint == .theme, let g = ground?.usingColorSpace(.sRGB) {
            let f = NowPlayingTint.themeFill(ground: (Double(g.redComponent), Double(g.greenComponent), Double(g.blueComponent)), dark: dark)
            fill = NSColor(srgbRed: f.r, green: f.g, blue: f.b, alpha: 1)
        }
        // Let the sidebar colour carry through the artwork instead of stacking the
        // full selected-tab white and the glass highlight. Classic stays more neutral.
        if let ground {
            artworkFill = fill.blended(withFraction: tint == .theme ? 0.62 : 0.25, of: ground)
        }
        self.glass = glass.map { NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: $0.a) }
        self.floatingGlass = floatingGlass.map { NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: $0.a) }
    }

    /// The fill as "#RRGGBB", for cra://debug's player readout.
    var fillHex: String {
        let c = fill.usingColorSpace(.sRGB) ?? fill
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }

    var disabled: NSColor { foreground.withAlphaComponent(foreground.alphaComponent / 3) }

    /// Row-button colours for the card (only the hover fill is used; glyphs take `tint`).
    var buttonColors: SidebarColors {
        var c = SidebarColors(SpaceTheme.presets[isDark ? 0 : SpaceTheme.presets.count - 1].palette)
        c.hoverFill = hover
        return c
    }
}

/// The cards, pinned to the bottom of the tab list's area. The view spans the list so the
/// stack can grow over it; points outside the cards fall through to the list.
@MainActor
final class NowPlayingTrayView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let favicons: FaviconCache
    private var cards: [UUID: any NowPlayingCard] = [:]
    private var order: [UUID] = []
    /// The key of each agent tab's card in `cards` (Settings ▸ AI ▸ Agents ▸ Agent card in the sidebar): its own, as the same
    /// tab can have a playing card too.
    private var agentKeys: [UUID: UUID] = [:]
    private var expanded = false
    var sidebarVisible = false {
        didSet {
            guard expanded, sidebarVisible != oldValue else { return }
            refreshControlGlass()
            tickCards()
        }
    }
    /// The opacity slider changes only the material, leaving the cards' palette alone.
    var controlOpacity: CGFloat? {
        didSet { if controlOpacity != oldValue { refreshControlGlass() } }
    }
    /// Arc's cards or the island (Settings ▸ Tabs ▸ "Player with artwork", Discussion #761).
    private(set) var style: NowPlayingStyle = .arc
    private var layoutStyle: NowPlayingTrayLayout { style == .island ? NowPlayingIslandMetrics.tray : NowPlayingMetrics.tray }
    /// The island's progress rows move on while the stack is open and in sight (NowPlayingIsland.tickInterval).
    private var ticker: Timer?
    private var hoverWork: DispatchWorkItem?
    private let observation = ObservationGate()
    private enum ArtworkStyle { case off, plain, underGlass }
    private var artworkStyle: ArtworkStyle = .off
    private var drawerID: UUID?
    private var colors = NowPlayingColors(themeColor: nil, dark: true)
    /// The actual last fill of a media card fading out because its page is shown.
    private(set) var debugLastHiddenFill: String?
    /// What `expanded` was when place last ran: a fold right after an open still replaces the open's animation.
    private var placedExpanded = false
    /// The tray's layout passes since cra://debug's last count (debugLayouts).
    private var layouts = 0
    /// The number of cards changed: the sidebar gives the list more or less room.
    var onCountChange: (() -> Void)?
    var shownCount: Int { order.count }
    /// The room the resting player takes from the tab list.
    var restHeight: CGFloat { layoutStyle.restHeight(cards: order.count) }

    /// Switches the player's look: the cards are made again in the new style, and the island reads what they play.
    func setStyle(_ new: NowPlayingStyle) {
        guard new != style else { return }
        style = new
        for card in cards.values { card.removeFromSuperview() }
        cards = [:]
        agentKeys = [:]
        order = []
        expanded = false
        drawerID = nil
        observe(rearm: true)
        onCountChange?()
    }

    /// cra://debug?nowPlaying=open|fold: the stack as a hover opens and folds it, without the pointer.
    func debugSetOpen(_ open: Bool) { setExpanded(open && !order.isEmpty) }

    /// cra://debug's readout of each card, front first.
    var debugCards: [String] { order.reversed().compactMap { cards[$0]?.debugReadout } }
    /// cra://debug's layouts=<n>: the layout passes that reached the tray, an island card or its times since the last
    /// count, which then counts from 0 again. A poll's read that changes nothing on screen adds none.
    var debugLayouts: Int {
        let islands = cards.values.compactMap { $0 as? NowPlayingIslandCardView }
        defer {
            layouts = 0
            for c in islands { c.layouts = 0 }
        }
        return islands.reduce(layouts) { $0 + $1.layouts }
    }
    /// The Arc cards' title rows, front first: "alpha=<0…1, as drawn now>" (#1818).
    var debugTitles: [String] {
        order.reversed().compactMap { (cards[$0] as? NowPlayingCardView)?.debugTitle }
    }
    /// Where the Arc cards' title texts are drawn now and how lit their rows are, front first (#1818).
    var debugTitleTexts: [(rect: CGRect, alpha: Double)] {
        order.reversed().compactMap { (cards[$0] as? NowPlayingCardView)?.debugTitleText }
    }

    init(store: SidebarStore, ui: SidebarUIState, favicons: FaviconCache) {
        self.store = store
        self.ui = ui
        self.favicons = favicons
        super.init(frame: .zero)
        wantsLayer = true
        // A slider step doesn't change the artwork unless glass turns on or off.
        // Observe that choice separately from the sidebar palette and the card models.
        observeChanges(of: { [weak self] () -> ArtworkStyle in
            guard let settings = self?.store.settings, settings.nowPlayingArtworkGradient else { return .off }
            let glass = SidebarControlGlass.isClear(in: settings) || SidebarControlGlass.opacity(in: settings) != nil
            return glass ? .underGlass : .plain
        }) { [weak self] style in
            self?.artworkStyle = style
            self?.observe(rearm: true)
        }
        observeDownloadsList()
    }

    /// The downloads list opening over the cards' room keeps them resting; closed, a pointer still
    /// over them opens them (#575).
    private func observeDownloadsList() {
        observeChanges(for: self, of: { $0.ui.downloadsListOpen }) { tray, _ in
            guard let window = tray.window else { return }
            tray.setHovered(tray.overStack(tray.convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { ticker?.invalidate() }

    /// The space's theme colour and scheme, for the cards' palette; `tint` and `ground` (the sidebar's
    /// colour where the cards sit) for the theme-coloured cards (Ideas #366), and `glass` for those under the
    /// translucent sidebar (`floatingGlass` in the auto-hiding sidebar's panel, #1114).
    func setTheme(_ hex: String?, dark: Bool, tint: NowPlayingTint = .arc, ground: NSColor? = nil,
                  glass: (r: Double, g: Double, b: Double, a: Double)? = nil,
                  floatingGlass: (r: Double, g: Double, b: Double, a: Double)? = nil, glassActive: Bool = true,
                  retainingColorsFor incoming: Set<UUID> = []) {
        colors = NowPlayingColors(themeColor: hex, dark: dark, tint: tint, ground: ground, glass: glass,
                                  floatingGlass: floatingGlass, glassActive: glassActive)
        // The visibility observer may not have removed the returning tab's card yet.
        // Keep its old colours through the fade; surviving and newly made cards use the new palette.
        let onScreen = ui.nowPlaying.onScreen
        for (id, card) in cards where !incoming.contains(id) && !onScreen.contains(id) {
            var card = card
            card.colors = colors
        }
    }

    /// cra://debug's readout: the cards' fill now ("#RRGGBB"), and " glass=#RRGGBB@alpha" over a capture of
    /// what is behind the window.
    var debugFillHex: String {
        guard let g = colors.glass?.usingColorSpace(.sRGB) else { return colors.fillHex }
        return colors.fillHex + String(format: " glass=#%02X%02X%02X@%.2f", Int((g.redComponent * 255).rounded()),
                                       Int((g.greenComponent * 255).rounded()), Int((g.blueComponent * 255).rounded()), g.alphaComponent)
    }

    private var visibleForArtwork: Bool {
        guard let window, window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor else { return false }
        let tray = convert(bounds, to: nil)
        return tray.minX >= 0 && tray.maxX <= window.frame.width
    }

    /// Compact cards ask for covers only while they're seen, also when the tray keeps its size (library, floating sidebar,
    /// minimized window). Layout handles resizing and opening the volume drawer.
    @objc func visibilityChanged() {
        guard expanded, style == .arc, artworkStyle != .off else { return }
        if !visibleForArtwork { _ = ui.nowPlaying.compactArtwork.show([]) }
        else if ui.nowPlaying.compactArtwork.visible.isEmpty { needsLayout = true }
    }

    private func observe(rearm: Bool = false) {
        var agents: [MCPAgentPresence.AgentCard] = []
        let shown = observation.track({ () -> [(NowPlaying.Entry, NowPlayingCardModel)] in
            // Agent cards join the stack (Discussion #1123): a tab an agent works in, while its page isn't on screen.
            let onScreen = ui.nowPlaying.onScreen
            let stack = MCPAgentPresence.cardStack(media: [], agents: ui.agentCards, onScreen: onScreen,
                                                 enabled: MCPServer.shared.agentCard,
                                                 alwaysShow: MCPServer.shared.waitingHandoffTabs)
            agents = stack.compactMap { item in
                guard case .agent(let tab) = item else { return nil }
                return ui.agentCards.first { $0.tab == tab }
            }
            let gradient = artworkStyle != .off
            return ui.nowPlaying.shown.map { e in
                let item = store.item(e.id)
                let icon = favicons.image(forKey: item?.tab?.iconKey)
                // What's playing: the page's own title (a video's name), not a favorite's or a
                // renamed tab's fixed name, which is all the sidebar shows for those.
                let live = item?.tab?.savedTitle ?? ""
                var model = NowPlayingCardModel(title: live.isEmpty ? item?.displayTitle ?? "" : live, icon: icon, playing: e.playing,
                                                muted: item?.tab?.muted ?? false, hasPrevious: e.hasPrevious, hasNext: e.hasNext,
                                                hasVideo: e.hasVideo, volume: e.volume, call: e.call)
                // The island's artwork (Discussion #761): the page's picture, else the site's icon.
                if style == .island {
                    model.media = e.media
                    model.clock = e.clock
                    let picture = NowPlayingArtwork.shared.picture(e.media?.artworkURL(forPixels: NowPlayingArtwork.pixels))
                    model.artwork = picture?.image
                    if gradient, e.call == nil { model.palette = picture?.palette }
                } else if gradient, e.call == nil {
                    let url = ui.nowPlaying.compactArtwork.urls[e.id]
                    model.palette = NowPlayingArtwork.shared.picture(url)?.palette
                }
                model.artworkUnderGlass = model.palette != nil && artworkStyle == .underGlass
                return (e, model)
            }
        }, rearm: rearm) { [weak self] in self?.observe() }
        apply(shown, agents: agents)
    }

    private func apply(_ shown: [(NowPlaying.Entry, NowPlayingCardModel)], agents: [MCPAgentPresence.AgentCard] = []) {
        // Oldest first, the newest in front: the playing tabs, then the agents' by their last step (cardStack).
        for gone in agentKeys.keys where !agents.contains(where: { $0.tab == gone }) { agentKeys.removeValue(forKey: gone) }
        let agentIDs = agents.map { card in
            let key = agentKeys[card.tab] ?? UUID()
            agentKeys[card.tab] = key
            return key
        }
        let ids = shown.map(\.0.id) + agentIDs
        for (e, m) in shown {
            let fresh = cards[e.id] == nil
            let card = cards[e.id] ?? makeCard(e.id)
            card.apply(m)
            if fresh, style == .island { ui.nowPlaying.perform(e.id, .refreshMedia) }
        }
        for (key, a) in zip(agentIDs, agents) {
            let card = cards[key] as? AgentCardView ?? makeAgentCard(key, tab: a.tab)
            card.apply(card: a)
        }
        for (id, card) in cards where !ids.contains(id) {
            if ui.nowPlaying.onScreen.contains(id) { debugLastHiddenFill = card.colors.fillHex }
            cards[id] = nil
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                card.animator().alphaValue = 0
            } completionHandler: { card.removeFromSuperview() }
        }
        let countChanged = ids.count != order.count
        order = ids
        if order.isEmpty { expanded = false }
        if let d = drawerID, !ids.contains(d) { drawerID = nil }
        place(animated: true)
        tickCards()
        if countChanged { onCountChange?() }
    }

    /// An agent tab's card: a click opens its page in this window. A windowless page's has none to open: a click offers
    /// Take Over in a menu under the agent's words (MCPAgentPresence.cardClick, Discussion #1123).
    private func makeAgentCard(_ key: UUID, tab: UUID) -> AgentCardView {
        let card = AgentCardView(tab: tab, colors: colors, windowless: MCPServer.shared.isWindowless(tab)) { [weak self] card in
            guard let self else { return }
            switch MCPAgentPresence.cardClick(windowless: MCPServer.shared.isWindowless(tab),
                                              waitingHandoff: MCPServer.shared.isWaitingHandoff(tab)) {
            case .openPage:
                CraLog.note("agent card: opens its page")
                self.store.selectTab(tab, window: self.ui.windowID)
            case .openHandoffWindow:
                let menu = self.handoffCardMenu(card)
                CraLog.note("agent card menu: " + menu.items.filter { !$0.isSeparatorItem }.map {
                    $0.isEnabled && $0.action != nil ? $0.title : "'\($0.title)'"
                }.joined(separator: " | "))
                if self.debugClicking { return }
                let top = card.isFlipped ? -4 - menu.size.height : card.bounds.maxY + 4 + menu.size.height
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: top), in: card)
            case .offerTakeOver:
                let menu = self.takeOverMenu(card)
                CraLog.note("agent card menu: " + menu.items.filter { !$0.isSeparatorItem }.map {
                    $0.isEnabled && $0.action != nil ? $0.title : "'\($0.title)'"
                }.joined(separator: " | "))
                if self.debugClicking { return }
                // Above the card, so its words stay in sight: the point is the menu's top left.
                let top = card.isFlipped ? -4 - menu.size.height : card.bounds.maxY + 4 + menu.size.height
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: top), in: card)
            }
        }
        card.restHeight = layoutStyle.collapsedHeight
        card.corner = layoutStyle.corner
        card.frame = restFrame(level: 0)
        card.alphaValue = 0
        addSubview(card, positioned: .below, relativeTo: nil)
        cards[key] = card
        return card
    }

    /// cra://debug?agentCards=<label>: the agent cards in the stack, front first, with their words.
    var debugAgentCards: [String] { order.reversed().compactMap { (cards[$0] as? AgentCardView).map { "'\($0.text)'" } } }
    /// cra://debug?agentCardClick=1: the front agent card's click; a windowless page's card logs its menu instead of
    /// opening it, which would hold the scenario.
    func debugClickAgentCard() {
        guard let card = order.reversed().lazy.compactMap({ self.cards[$0] as? AgentCardView }).first else { return CraLog.note("agent card: none to click") }
        debugClicking = true
        defer { debugClicking = false }
        _ = card.accessibilityPerformPress()
    }
    private var debugClicking = false

    /// cra://debug?agentCardHits=<label>: what a click on the front agent card's face, words, ring and middle lands on
    /// ("card", or the class of the view that would take it instead), and whether a press there can drag the window.
    var debugAgentCardHits: String {
        guard let card = order.reversed().lazy.compactMap({ self.cards[$0] as? AgentCardView }).first,
              let frameView = window?.contentView?.superview else { return "none" }
        let spots = card.debugSpots.map { name, p -> String in
            let hit = frameView.hitTest(frameView.convert(card.convert(p, to: nil), from: nil))
            return "\(name)=" + (hit === card ? "card" : hit.map { String(describing: type(of: $0)) } ?? "nothing")
        }
        return spots.joined(separator: " ") + " moves=\(card.mouseDownCanMoveWindow ? 1 : 0)"
    }

    private var frontIsland: NowPlayingIslandCardView? { order.reversed().lazy.compactMap { self.cards[$0] as? NowPlayingIslandCardView }.first }

    /// cra://debug?nowPlayingHits=<label>: what a click on the front island's artwork, title, artist, times and bottom edge
    /// lands on ("card", or the class of the view that would take it instead), and whether a press on the card can drag
    /// the window (#1657).
    var debugIslandHits: String {
        guard let card = frontIsland, let frameView = window?.contentView?.superview else { return "none" }
        let spots = card.debugSpots.map { name, p -> String in
            let hit = frameView.hitTest(frameView.convert(card.convert(p, to: nil), from: nil))
            return "\(name)=" + (hit === card ? "card" : hit.map { String(describing: type(of: $0)) } ?? "nothing")
        }
        return spots.joined(separator: " ") + " moves=\(card.mouseDownCanMoveWindow ? 1 : 0)"
    }

    /// cra://debug?nowPlayingClick=<spot>: that spot of the front island, in its window's coordinates.
    func debugIslandSpot(_ name: String) -> NSPoint? {
        guard let card = frontIsland, let p = card.debugSpots.first(where: { $0.0 == name })?.1 else { return nil }
        return card.convert(p, to: nil)
    }

    /// cra://debug?agentCardTakeOver=1: Take Over in the front windowless card's menu.
    func debugTakeOverAgentCard() {
        guard let card = order.reversed().lazy.compactMap({ self.cards[$0] as? AgentCardView }).first(where: \.windowless) else {
            return CraLog.note("agent card: no windowless card")
        }
        MCPServer.shared.takeOver(windowless: card.tab)
    }

    /// The menu a windowless page's card offers: the agent's words (the card may cut them), then Take Over, as on its pill.
    private func handoffCardMenu(_ card: AgentCardView) -> NSMenu {
        let menu = NSMenu()
        let words = NSMenuItem(title: MCPProtocol.label(card.text), action: nil, keyEquivalent: "")
        words.isEnabled = false
        menu.addItem(words)
        menu.addItem(.separator())
        let openItem = NSMenuItem(title: L10n.tr("Open Handoff Window"), action: #selector(AgentCardHandoffOpen.openHandoff(_:)), keyEquivalent: "")
        let openTarget = AgentCardHandoffOpen(tab: card.tab)
        openItem.target = openTarget
        openItem.representedObject = openTarget
        menu.addItem(openItem)
        let take = NSMenuItem(title: AgentPill.takeOverTitle, action: #selector(AgentCardTakeOver.takeOver(_:)), keyEquivalent: ".")
        take.keyEquivalentModifierMask = .command
        let target = AgentCardTakeOver(tab: card.tab)
        take.target = target
        take.representedObject = target
        menu.addItem(take)
        return menu
    }

    private func takeOverMenu(_ card: AgentCardView) -> NSMenu {
        let menu = NSMenu()
        let words = NSMenuItem(title: card.text, action: nil, keyEquivalent: "")
        words.isEnabled = false
        menu.addItem(words)
        menu.addItem(.separator())
        let take = NSMenuItem(title: AgentPill.takeOverTitle, action: #selector(AgentCardTakeOver.takeOver(_:)), keyEquivalent: ".")
        take.keyEquivalentModifierMask = .command
        let target = AgentCardTakeOver(tab: card.tab)
        take.target = target
        take.representedObject = target
        menu.addItem(take)
        return menu
    }

    private func makeCard(_ id: UUID) -> any NowPlayingCard {
        let perform: (NowPlaying.Action) -> Void = { [weak self] action in
            guard let self else { return }
            if case .toggleMute = action {
                // Arc's volume button opens the volume drawer; the tab's mute stays on its row.
                self.drawerID = self.drawerID == id ? nil : id
                // An accessibility press can come without the hover that opens the stack.
                if self.expanded { self.place(animated: true) } else { self.setExpanded(true) }
                return
            }
            self.ui.nowPlaying.perform(id, action)
        }
        let card: any NowPlayingCard = style == .island ? NowPlayingIslandCardView(colors: colors, perform: perform)
                                                        : NowPlayingCardView(colors: colors, perform: perform)
        card.frame = restFrame(level: 0)
        card.alphaValue = 0
        addSubview(card, positioned: .below, relativeTo: nil)
        cards[id] = card
        return card
    }

    // MARK: Layout

    /// `level` counts back from the front card.
    private func restFrame(level k: Int) -> NSRect {
        let m = layoutStyle
        let k = CGFloat(min(k, m.restingCards - 1))
        return NSRect(x: m.inset + k * m.peekInset, y: k * m.peek, width: bounds.width - 2 * (m.inset + k * m.peekInset),
                      height: m.collapsedHeight)
    }

    private func place(animated: Bool) {
        let m = layoutStyle
        var frames: [(any NowPlayingCard, NSRect, CGFloat)] = []
        let wantsArtwork = expanded && style == .arc && artworkStyle != .off && visibleForArtwork
        let room = wantsArtwork ? visibleRect : .zero
        var compact: Set<UUID> = []
        var y: CGFloat = 0
        for (k, id) in order.reversed().enumerated() {
            guard var card = cards[id] else { continue }
            card.drawerOpen = expanded && drawerID == id
            card.setOpened(expanded, animated: animated && window != nil)
            if expanded {
                let w = bounds.width - 2 * m.inset
                let h = (card.openHeight(width: w) ?? m.expandedHeight(width: w)) + (card.drawerOpen ? m.drawerHeight : 0)
                let f = NSRect(x: m.inset, y: y, width: bounds.width - 2 * m.inset, height: h)
                y += h + m.gap
                let fits = f.maxY <= bounds.height
                frames.append((card, f, fits ? 1 : 0))
                if wantsArtwork, fits, !f.isEmpty, room.contains(f), (card as? NowPlayingCardView)?.isPlayback == true {
                    compact.insert(id)
                }
            } else {
                frames.append((card, restFrame(level: k), k < m.restingCards ? 1 - CGFloat(k) * m.peekFade : 0))
            }
        }
        for id in ui.nowPlaying.compactArtwork.show(compact) { ui.nowPlaying.perform(id, .refreshMedia) }
        // The front card on top. Cards behind it show only their edge, and their buttons must not
        // take the hover meant for the front card's (tracking areas don't know what covers them).
        for (card, _, alpha) in frames.reversed() {
            card.setControlGlass(visible: expanded && sidebarVisible && alpha > 0, opacity: controlOpacity)
            addSubview(card, positioned: .above, relativeTo: nil)
        }
        let front = frames.first?.0
        let second = frames.count > 1 ? frames[1].0 : nil
        let hideBehind = { [expanded] in
            for (c, _, _) in frames {
                var card = c
                card.ghostVisible = m.ghostRow && !expanded && card === second   // pictured before its controls hide
                card.contentHidden = !expanded && card !== front
            }
        }
        let turned = expanded != placedExpanded
        placedExpanded = expanded
        if expanded { hideBehind() }
        guard animated, window != nil else {
            for (card, f, a) in frames { card.frame = f; card.alphaValue = a }
            hideBehind()
            return
        }
        // An animator lays the tray out as it ends, and with it the main window, also for a value the card already
        // has: the poll's read every 2 s moves no card. The opacity reads back as a Float's. An open or a fold
        // animates every card, as before: a card whose frame still reads the old one may be on its way already.
        let moves = frames.map { card, f, a in
            (frame: turned || card.frame != f, alpha: turned || abs(card.alphaValue - a) > 0.001)
        }
        guard moves.contains(where: { $0.frame || $0.alpha }) else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            let curve = expanded ? m.openCurve : m.closeCurve
            ctx.duration = expanded ? m.openDuration : m.closeDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: curve.0, curve.1, curve.2, curve.3)
            ctx.allowsImplicitAnimation = true
            for ((card, f, a), move) in zip(frames, moves) {
                if move.frame { card.animator().frame = f }
                if move.alpha { card.animator().alphaValue = a }
            }
        } completionHandler: { [weak self] in
            if self?.expanded == false { hideBehind() }
        }
    }

    override func layout() {
        super.layout()
        layouts += 1
        place(animated: false)
    }

    private func refreshControlGlass() {
        for card in cards.values {
            card.setControlGlass(visible: expanded && sidebarVisible && card.alphaValue > 0, opacity: controlOpacity)
        }
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { setHovered(overStack(convert(event.locationInWindow, from: nil))) }
    override func mouseEntered(with event: NSEvent) { setHovered(overStack(convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    /// The whole stack, gaps between cards included, so moving from card to card keeps it open.
    private func overStack(_ p: NSPoint) -> Bool {
        cards.values.filter { $0.alphaValue > 0 }.map(\.frame).reduce(NSRect.null) { $0.union($1) }.contains(p)
    }

    private func setHovered(_ hovered: Bool) {
        let want = NowPlayingHover.opens(overCards: hovered, cards: order.count, downloadsListOpen: ui.downloadsListOpen)
        guard want != expanded else {
            if !want { hoverWork?.cancel(); hoverWork = nil }
            return
        }
        // The island waits for the pointer to settle (0.12 s) so crossing it on the way to a tab leaves it be.
        let delay = layoutStyle.hoverDelay
        if want, delay > 0 {
            guard hoverWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hoverWork = nil
                self.setExpanded(true)
            }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return
        }
        hoverWork?.cancel()
        hoverWork = nil
        setExpanded(want)
    }

    private func setExpanded(_ want: Bool) {
        guard want != expanded else { return }
        expanded = want
        if !want { drawerID = nil }
        place(animated: true)
        // Fresh times for the open cards, then they move on by themselves.
        if want, style == .island { for id in order { ui.nowPlaying.perform(id, .refreshMedia) } }
        tickCards()
    }

    /// The times as they are now, and the timer that moves them on started or stopped to match.
    private func tickCards() {
        let now = Date().timeIntervalSinceReferenceDate
        for card in cards.values { card.tick(now: now) }
        let visible = sidebarVisible && !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true
        let interval = NowPlayingIsland.tickInterval(open: expanded, visible: visible, clocks: cards.values.map { $0.shownClock }, at: now)
        guard interval != ticker?.timeInterval else { return }
        ticker?.invalidate()
        ticker = nil
        guard let interval else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickCards() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default, name = NSWindow.didChangeOcclusionStateNotification
        center.removeObserver(self, name: name, object: nil)
        if let window { center.addObserver(self, selector: #selector(windowOcclusionChanged), name: name, object: window) }
        tickCards()
        visibilityChanged()
    }

    @objc private func windowOcclusionChanged() {
        tickCards()
        visibilityChanged()
    }

    override func viewDidHide() {
        super.viewDidHide()
        tickCards()
        visibilityChanged()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        tickCards()
        visibilityChanged()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard cards.values.contains(where: { $0.alphaValue > 0 && $0.frame.contains(p) }) else { return nil }
        return super.hitTest(point)
    }
}

struct NowPlayingCardModel: NowPlayingIslandModel {
    var title: String
    var icon: NSImage?
    var playing: Bool
    var muted: Bool
    var hasPrevious: Bool
    var hasNext: Bool
    var hasVideo: Bool
    var volume: Double
    /// The tab is in a call (#1054): the card shows the call's microphone and camera instead of the player's controls.
    var call: PlayerCall? = nil
    /// The island's (Discussion #761): what the page says plays, where it is, and its artwork.
    var media: NowPlayingMedia?
    var clock: NowPlayingClock?
    var artwork: NSImage?
    var palette: CGImage?
    var artworkUnderGlass = false
}

/// The player card's title (#1818). As the card folds its frame is already the resting one, which leaves the title
/// outside what the card shows, and AppKit drew the label again there: its text was gone the moment the fold began,
/// while Picture in Picture and ✕ rode down with the row. This view hosts its own layer, so AppKit never draws it:
/// it shows a picture of a sidebar label it keeps off screen, taken when the text, colour, size or scale changes.
@MainActor
private final class PlayerTitleView: NSView {
    private let label = NSTextField.sidebarLabel(size: 13)
    private let picture = CALayer()

    init() {
        super.init(frame: .zero)
        layer = picture   // before wantsLayer: hosted, not backed
        wantsLayer = true
        picture.contentsGravity = .resize
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    var stringValue: String {
        get { label.stringValue }
        set {
            guard newValue != label.stringValue else { return }
            label.stringValue = newValue
            setAccessibilityValue(newValue)
            redraw()
        }
    }
    var textColor: NSColor? {
        get { label.textColor }
        set { label.textColor = newValue; redraw() }
    }
    override var intrinsicContentSize: NSSize { label.intrinsicContentSize }
    override var isFlipped: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { redraw() }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); redraw() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); redraw() }

    private func redraw() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = bounds.size
        guard size.width >= 1, size.height >= 1, !label.stringValue.isEmpty,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded(.up)),
                                         pixelsHigh: Int((size.height * scale).rounded(.up)), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0)
        else { picture.contents = nil; return }
        rep.size = size
        label.appearance = effectiveAppearance
        label.frame = NSRect(origin: .zero, size: size)
        guard let cg = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return }
        // A text field draws for a flipped view.
        cg.translateBy(x: 0, y: size.height)
        cg.scaleBy(x: 1, y: -1)
        // Smoothed, as AppKit draws the label in the window: without, light text on the dark card came out thinner.
        cg.setAllowsFontSmoothing(true)
        cg.setShouldSmoothFonts(true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        label.effectiveAppearance.performAsCurrentDrawingAppearance { label.cell?.draw(withFrame: label.bounds, in: label) }
        NSGraphicsContext.restoreGraphicsState()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contentsScale = scale
        picture.contents = rep.cgImage
        CATransaction.commit()
    }
}

/// One card: the title row on top (shown while the stack is open), the controls, and the volume
/// drawer below them. The content stays pinned to the card's bottom, so a resting card shows only
/// the controls and opening it reveals the title from above.
@MainActor
final class NowPlayingCardView: NSView, NowPlayingCard {
    private let content = NSView()
    private let title = PlayerTitleView()
    private let titleRow = NSView()
    private let icon = NowPlayingIconView()
    private let pip: SidebarGlyphButton
    private let close: SidebarGlyphButton
    private let previous: SidebarGlyphButton
    private let playPause: SidebarGlyphButton
    private let next: SidebarGlyphButton
    private let volume: SidebarGlyphButton
    /// A call's buttons (#1054), in place of previous, play/pause, next and volume.
    private let microphone: SidebarGlyphButton
    private let camera: SidebarGlyphButton
    private let slider = NowPlayingVolumeSlider()
    /// A resting card behind the front one shows a faint, inert copy of its controls (no buttons,
    /// so it can't take the front card's hover or tooltips).
    private let ghost = NowPlayingGhostRow()
    private let fill: NowPlayingFillView
    private var model: NowPlayingCardModel?
    var isPlayback: Bool { model?.call == nil }
    private let perform: (NowPlaying.Action) -> Void
    var colors: NowPlayingColors { didSet { applyColors() } }
    var drawerOpen = false {
        didSet {
            guard drawerOpen != oldValue else { return }
            volume.highlighted = drawerOpen
            slider.isHidden = !drawerOpen
            needsLayout = true
        }
    }
    /// Whether the title row shows (#1818): nil until the tray first places the card.
    private var titleShown: Bool?

    /// #1818, Arc: the title row (the tab's title, Picture in Picture and ✕) rides the card's top edge as it grows, coming
    /// out from behind the controls row as it fades in, and goes back behind it as the card folds, faded out well before
    /// (PlayerCardMotion). It was all there, lit and in place, the moment the card began to grow.
    func setOpened(_ open: Bool, animated: Bool) {
        fill.expandedPlayer = open && model?.call == nil
        guard titleShown != open else { return }
        titleShown = open
        let rows: [NSView] = [titleRow, pip, close]
        let alpha: CGFloat = open ? 1 : 0
        for r in rows { r.layer?.removeAnimation(forKey: Self.rideKey) }
        guard animated else { rows.forEach { $0.alphaValue = alpha }; return }
        let m = NowPlayingMetrics.tray
        let c = open ? m.openCurve : m.closeCurve
        let timing = CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
        let duration = open ? m.openDuration : m.closeDuration
        // The fade is the title's own (PlayerCardMotion): it lags the card as it opens and is out in 70 ms as it folds.
        let fade = open ? PlayerCardMotion.titleFadeIn : PlayerCardMotion.titleFadeOut
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = fade.duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: Float(fade.curve.x1), Float(fade.curve.y1),
                                                       Float(fade.curve.x2), Float(fade.curve.y2))
            rows.forEach { $0.animator().alphaValue = alpha }
        }
        // Down is -y unless the content is flipped. The ride is additive, so a layout during it keeps the row's place.
        let drop = CGFloat(PlayerCardMotion.titleDrop(openHeight: Double(NowPlayingMetrics.expandedHeight),
                                                      restingHeight: Double(NowPlayingMetrics.collapsedHeight), progress: 0))
        let down = content.isFlipped ? drop : -drop
        for r in rows {
            guard let layer = r.layer else { continue }
            let ride = CABasicAnimation(keyPath: "position.y")
            ride.isAdditive = true
            ride.fromValue = open ? down : 0
            ride.toValue = open ? 0 : down
            ride.duration = duration
            ride.timingFunction = timing
            // Folded, the row stays down until it is shown again (out of sight by then).
            ride.fillMode = .forwards
            ride.isRemovedOnCompletion = open
            layer.add(ride, forKey: Self.rideKey)
        }
    }
    private static let rideKey = "playerTitleRide"

    var contentHidden: Bool {
        get { content.isHidden }
        set { if content.isHidden != newValue { content.isHidden = newValue } }
    }
    var ghostVisible = false {
        didSet {
            guard ghostVisible != oldValue else { return }
            if ghostVisible { ghost.show(from: rowControls) }
            ghost.isHidden = !ghostVisible
            needsLayout = true
        }
    }

    init(colors: NowPlayingColors, perform: @escaping (NowPlaying.Action) -> Void) {
        self.colors = colors
        self.perform = perform
        func button(_ symbol: String, _ iconSize: CGFloat, _ help: String, _ action: NowPlaying.Action) -> SidebarGlyphButton {
            SidebarGlyphButton(symbol: symbol, size: 24, height: 23, iconSize: iconSize, help: help, colors: colors.buttonColors) { perform(action) }
        }
        // Arc's own glyph, `pip` at 12 pt (Arc 1.173 binary); Cra's two overlapping squares didn't
        // read as Picture in Picture (#434).
        pip = button("pip", 12, L10n.tr("Open Picture in Picture"), .pictureInPicture)
        close = button("xmark", 14, L10n.tr("Close Mini Player"), .dismiss)
        previous = button("backward.end.fill", NowPlayingMetrics.playbackIconSize, L10n.tr("Previous Track"), .previous)
        playPause = button("pause.fill", NowPlayingMetrics.playbackIconSize, L10n.tr("Pause"), .togglePlayback)
        next = button("forward.end.fill", NowPlayingMetrics.playbackIconSize, L10n.tr("Next Track"), .next)
        volume = button("speaker.wave.3.fill", 14, L10n.tr("Adjust Tab Volume"), .toggleMute)
        // Arc's call card (1.176.1): `mic` and `video.fill`, 10.5 × 15 and 17 × 11.5 pt of ink = 13.5 pt symbols.
        // The two skip symbols sit a pixel lower than pause.fill at 2×.
        previous.glyphDrop = -0.5
        next.glyphDrop = -0.5
        microphone = button("mic", NowPlayingMetrics.callIconSize, L10n.tr("Toggle Microphone"), .call(.microphone))
        camera = button("video.fill", NowPlayingMetrics.callIconSize, L10n.tr("Toggle Camera"), .call(.camera))
        fill = NowPlayingFillView(colors: colors)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = NowPlayingMetrics.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        addSubview(fill)
        icon.onClick = { perform(.show) }
        _ = ArcTooltipAnchorView.attach(to: icon, help: L10n.tr("Back to Tab"))
        // Arc: clicking the title row (titleRowClicked) goes back to the tab.
        titleRow.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(titleClicked)))
        volume.exposeAsButton(L10n.tr("Adjust Tab Volume"))
        slider.isHidden = true
        slider.onChange = { v in perform(.setVolume(v)) }
        pip.isHidden = true
        microphone.isHidden = true
        camera.isHidden = true
        titleRow.addSubview(title)
        for v in [titleRow, pip, close, icon, previous, playPause, next, volume, microphone, camera, slider] as [NSView] { content.addSubview(v) }
        addSubview(content)
        ghost.isHidden = true
        ghost.alphaValue = NowPlayingMetrics.ghostAlpha
        addSubview(ghost)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func titleClicked() { perform(.show) }

    /// The row's controls as shown: the player's, or a call's icon, microphone and camera.
    private var rowControls: [NSView] { model?.call == nil ? [icon, previous, playPause, next, volume] : [icon, microphone, camera] }

    private func applyColors() {
        fill.colors = colors
        title.textColor = colors.title
        icon.placeholder = colors.placeholder
        slider.colors = colors
        for b in [pip, close, playPause, volume] { b.colors = colors.buttonColors; b.tint = colors.foreground }
        refreshTrackButtons()
        refreshCallButtons()
    }

    /// A call's microphone and camera (#1054): Arc's glyph for each state, dimmed with no hover and no tooltip
    /// where the page has no handler for it.
    private func refreshCallButtons() {
        guard let call = model?.call else { return }
        for (b, which) in [(microphone, PlayerCall.Button.microphone), (camera, .camera)] {
            b.setSymbol(call.symbol(which), iconSize: NowPlayingMetrics.callIconSize, help: call.help(which))
            b.colors = colors.buttonColors
            b.enabled = call.enabled(which)
            b.tint = call.enabled(which) ? colors.foreground : colors.disabled
        }
    }

    /// Previous/next without a media session handler are dimmed, with no hover and no tooltip.
    private func refreshTrackButtons() {
        for (b, on, help) in [(previous, model?.hasPrevious ?? false, L10n.tr("Previous Track")), (next, model?.hasNext ?? false, L10n.tr("Next Track"))] {
            b.colors = colors.buttonColors
            b.enabled = on
            b.tint = on ? colors.foreground : colors.disabled
            b.setHelp(on ? help : "")
        }
    }

    func setControlGlass(visible: Bool, opacity: CGFloat?) {
        fill.setControlGlass(visible: visible && model?.call == nil, opacity: opacity)
    }

    func apply(_ m: NowPlayingCardModel) {
        guard m != model else { return }
        let old = model
        model = m
        fill.setArtwork(m.palette, underGlass: m.artworkUnderGlass)
        title.stringValue = m.title
        icon.image = m.icon
        if old?.playing != m.playing {
            playPause.setSymbol(m.playing ? "pause.fill" : "play.fill", iconSize: NowPlayingMetrics.playbackIconSize, help: m.playing ? L10n.tr("Pause") : L10n.tr("Play"))
        }
        // Arc: three waves, one wave below half volume, none at zero; a muted tab shows the slash.
        if old.map({ $0.muted != m.muted || $0.volume != m.volume }) ?? true {
            let symbol = m.muted ? "speaker.slash.fill" : m.volume <= 0 ? "speaker.fill" : m.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill"
            volume.setSymbol(symbol, iconSize: 14, help: L10n.tr("Adjust Tab Volume"))
        }
        if !slider.isTracking { slider.value = m.volume }
        let inCall = m.call != nil
        // Arc's call card has no player controls: no track buttons, play/pause, volume or Picture in Picture.
        for v in [previous, playPause, next, volume] as [NSView] { v.isHidden = inCall }
        microphone.isHidden = !inCall
        camera.isHidden = !inCall
        if inCall { drawerOpen = false }
        pip.isHidden = !m.hasVideo || inCall
        refreshTrackButtons()
        refreshCallButtons()
        if old.map({ ($0.call == nil) != (m.call == nil) }) ?? false, ghostVisible { ghost.show(from: rowControls) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if fill.frame != bounds { fill.frame = bounds }
        let m = NowPlayingMetrics.self
        let w = bounds.width
        let drawer = drawerOpen ? m.drawerHeight : 0
        let h = m.expandedHeight + drawer
        content.frame = NSRect(x: 0, y: 0, width: w, height: h)
        if drawerOpen {
            slider.frame = NSRect(x: 8, y: m.rowCentreFromBottom + 0.25 - 10, width: w - 16, height: 20)
        }
        let row = m.rowCentreFromBottom + drawer
        let gap = (w - m.controlsLeading - m.controlsTrailing - m.controlWidths.reduce(0, +)) / 4
        var x = m.controlsLeading
        for (v, glyphWidth) in zip([icon, previous, playPause, next, volume] as [NSView], m.controlWidths) {
            let s = v.frame.size == .zero ? NSSize(width: 24, height: 23) : v.frame.size
            let cx = x + glyphWidth / 2
            v.frame = NSRect(x: cx - s.width / 2, y: row - s.height / 2, width: s.width, height: s.height)
            x += glyphWidth + gap
        }
        // A call's microphone and camera sit at the right end, centred 50 and 21.75 pt from the edge (Arc 1.176.1).
        for (v, fromRight) in [(microphone, m.microphoneCentreFromRight), (camera, m.cameraCentreFromRight)] {
            let s = v.frame.size == .zero ? NSSize(width: 24, height: 23) : v.frame.size
            v.frame = NSRect(x: w - fromRight - s.width / 2, y: row - s.height / 2, width: s.width, height: s.height)
        }
        let top = h - m.titleCentreFromTop
        close.frame = NSRect(x: w - m.closeCentreFromRight - 12, y: (top - 11.5).rounded(), width: 24, height: 23)
        pip.frame = NSRect(x: w - m.pipCentreFromRight - 12, y: (top - 11.5).rounded(), width: 24, height: 23)
        ghost.frame = NSRect(x: 0, y: (m.rowCentreFromBottom + m.ghostLift - 11.5).rounded(), width: w, height: 23)
        let titleRight = (pip.isHidden ? close.frame.minX : pip.frame.minX) - 4
        titleRow.frame = NSRect(x: 0, y: h - 32.75, width: titleRight, height: 32.75)
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: 14.5 - SidebarText.inset, y: (titleRow.bounds.height - m.titleCentreFromTop - th / 2).rounded(),
                             width: max(0, titleRight - 4 - 14.5 + SidebarText.inset), height: th)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The title row is above the visible part of a resting card.
        guard frame.contains(point) else { return nil }
        return super.hitTest(point)
    }

    var debugTitle: String {
        let shown = titleRow.layer?.presentation()?.opacity ?? Float(titleRow.alphaValue)
        // How far below its own place the row is drawn now: on the card's top edge while the card grows (#1818).
        let drop = titleRow.layer.map { l in ((l.presentation() ?? l).position.y - l.position.y) * (content.isFlipped ? 1 : -1) } ?? 0
        return String(format: "alpha=%.2f drop=%.1f", shown, drop == 0 ? 0 : drop)  // never "-0.0"
    }
    /// Where the title's text is drawn right now, in the window's points from its top left, as the open or fold has it
    /// (the presentation layers'), and how lit its row is, for cra://debug to measure the text in the window server's
    /// picture (#1818). The row's opacity alone said the title faded while the text itself was gone from the first frame
    /// of a fold. Only what the card shows, above its controls row: the card clips the row, the sidebar's rows above it
    /// have text of their own, and the riding title goes behind the controls.
    var debugTitleText: (rect: CGRect, alpha: Double)? {
        guard let window, let root = window.contentView?.layer, let l = title.layer, let own = layer,
              let inner = content.layer else { return nil }
        let to = root.presentation() ?? root
        let p = l.presentation() ?? l, card = own.presentation() ?? own, c = inner.presentation() ?? inner
        let controls = rowControls.filter { !$0.isHidden }.map(\.frame)
        let above = content.isFlipped
            ? CGRect(x: 0, y: 0, width: content.bounds.width, height: controls.map(\.minY).min() ?? content.bounds.height)
            : CGRect(x: 0, y: controls.map(\.maxY).max() ?? 0, width: content.bounds.width, height: content.bounds.height)
        let r = p.convert(p.bounds, to: to).intersection(card.convert(card.bounds, to: to)).intersection(c.convert(above, to: to))
        let alpha = Double(titleRow.layer?.presentation()?.opacity ?? Float(titleRow.alphaValue))
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return (.zero, alpha) }
        let flipped = window.contentView?.isFlipped ?? false
        return (flipped ? r : CGRect(x: r.minX, y: (window.contentView?.bounds.height ?? 0) - r.maxY, width: r.width, height: r.height), alpha)
    }

    var debugReadout: String {
        let glass = fill.isGlass ? " glass" + (fill.ground == .behindWindow ? "" : "/\(fill.ground.rawValue)") : ""
        let clipped = fill.frame == bounds && fill.layer?.masksToBounds == true
            && fill.layer?.cornerRadius == NowPlayingMetrics.corner && fill.layer?.cornerCurve == .continuous
        let overlay = fill.overlaySizeReadout.map { " overlay=\($0) clip=\(clipped ? "card" : "mismatch")" } ?? ""
        return "arc h=\(Int(frame.height.rounded()))\(glass)\(fill.blursReadout) cover=\(fill.coverReadout)\(overlay)\(fill.controlReadout)"
    }
}

/// The tab's favicon on the card ("Back to Tab"); a click goes back to the tab.
final class NowPlayingIconView: NSView {
    private let imageView = NSImageView()
    var onClick: () -> Void = {}
    var placeholder = NSColor.white.withAlphaComponent(0.14) { didSet { refresh() } }
    var image: NSImage? { didSet { imageView.image = image; refresh() } }

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        wantsLayer = true
        layer?.cornerRadius = 3
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
        refresh()
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() { layer?.backgroundColor = image == nil ? placeholder.cgColor : nil }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

/// Arc's tab volume slider: a 6 pt rounded track 8 pt in from the card's sides, filled up to a
/// 20 × 16 pt pill knob (the theme's light tint on dark cards, its deep shade on light ones).
final class NowPlayingVolumeSlider: NSView {
    var colors = NowPlayingColors(themeColor: nil, dark: true) { didSet { needsDisplay = true } }
    var value = 1.0 {
        didSet {
            guard value != oldValue else { return }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }
    var onChange: (Double) -> Void = { _ in }
    private(set) var isTracking = false
    private static let knob = NSSize(width: 20, height: 16)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L10n.tr("Volume"))
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityValue() -> Any? { NSNumber(value: value) }
    override func accessibilityValueDescription() -> String? { "\(Int((value * 100).rounded()))%" }
    override func setAccessibilityValue(_ newValue: Any?) {
        if let number = newValue as? NSNumber { change(to: number.doubleValue) }
    }
    override func accessibilityPerformIncrement() -> Bool { change(to: value + 0.05) }
    override func accessibilityPerformDecrement() -> Bool { change(to: value - 0.05) }

    @discardableResult
    private func change(to proposed: Double) -> Bool {
        guard proposed.isFinite else { return false }
        let next = max(0, min(1, proposed))
        guard next != value else { return false }
        value = next
        onChange(next)
        return true
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let k = Self.knob
        let track = NSRect(x: 0, y: (bounds.height - 6) / 2, width: bounds.width, height: 6)
        colors.trackEmpty.setFill()
        NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3).fill()
        let knobX = (bounds.width - k.width) * value
        colors.trackFilled.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: track.minY, width: knobX + k.width / 2, height: 6), xRadius: 3, yRadius: 3).fill()
        let knob = NSBezierPath(roundedRect: NSRect(x: knobX, y: (bounds.height - k.height) / 2, width: k.width, height: k.height),
                                xRadius: k.height / 2, yRadius: k.height / 2)
        NSGraphicsContext.saveGraphicsState()
        if !colors.isDark {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -0.5)
            shadow.set()
        }
        colors.knob.setFill()
        knob.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func set(from event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        change(to: (p.x - Self.knob.width / 2) / max(1, bounds.width - Self.knob.width))
    }

    override func mouseDown(with event: NSEvent) { isTracking = true; set(from: event) }
    override func mouseDragged(with event: NSEvent) { set(from: event) }
    override func mouseUp(with event: NSEvent) { set(from: event); isTracking = false }
}

/// Inert pictures of a card's controls, for the faint row a resting back card shows.
final class NowPlayingGhostRow: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(from controls: [NSView]) {
        subviews.forEach { $0.removeFromSuperview() }
        for v in controls {
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            let image = NSImage(size: v.bounds.size)
            image.addRepresentation(rep)
            let iv = NSImageView(image: image)
            iv.frame = NSRect(x: v.frame.minX, y: 0, width: v.frame.width, height: v.frame.height)
            addSubview(iv)
        }
    }
}

@MainActor
final class AgentCardHandoffOpen: NSObject {
    let tab: UUID
    init(tab: UUID) { self.tab = tab }
    @objc func openHandoff(_ sender: Any?) { MCPServer.shared.openHandoffWindow(tab: tab) }
}

/// Take Over in a windowless page's card menu (Discussion #1123).
@MainActor
final class AgentCardTakeOver: NSObject {
    let tab: UUID
    init(tab: UUID) { self.tab = tab }
    @objc func takeOver(_ sender: Any?) { MCPServer.shared.takeOver(windowless: tab) }
}
