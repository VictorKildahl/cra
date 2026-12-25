import AppKit
import SwiftUI

/// Arc's command bar: a wide translucent panel, input row with the top match's favicon,
/// single-line rows "Title — url", the selected row tinted with the space color, "Switch to
/// Tab" + arrow for open tabs. AppKit: the rows are reused views that change only what changed,
/// so a keystroke costs the search and a few labels, not a SwiftUI pass over the bar.
@MainActor
final class CommandBarView: NSView {
    static let rowHeight: CGFloat = 46
    static let fieldHeight: CGFloat = 64
    static func height(forRows n: Int) -> CGFloat { fieldHeight + (n == 0 ? 0 : CGFloat(n) * rowHeight + CGFloat(n - 1) * 4 + 18) }

    private let controller: CommandBarController
    private let favicons: FaviconCache
    private let material = NSVisualEffectView()
    /// Liquid Glass in the material's place (Discussion #2011), only while that setting is on.
    private let glass = SidebarControlGlass()
    private let tint = NSView()
    private let border = CAShapeLayer()
    private let shape = CAShapeLayer()
    private let leadingIcon = NSImageView()
    private let text: CommandTextField
    /// Arc's (i) at the field's end: it opens the search-suggestions notice (#314).
    private let info = CommandBarBadge()
    /// Arc's SearchSuggestionsPrivacyView, in the bottom row's place.
    private let notice = SearchSuggestionsBannerView()
    /// Scoped search: the scope's pill before the field, and "Search YouTube  Tab" (or "Tab or Space"
    /// when Space also triggers the keyword, #2048) at the end of the row while the typed text would enter it.
    private let pill = NSView()
    private let pillLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let hint = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let keycap = NSView()
    private let keycapLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let orLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let spaceKeycap = NSView()
    private let spaceKeycapLabel = NSTextField.sidebarLabel(size: 13, weight: .semibold)
    private let divider = NSView()
    /// The rows' views by their place in the list, each made when it first comes into view: Actions lists every
    /// command, over a hundred rows, and five show (#2588).
    private var rows: [Int: CommandBarRowView] = [:]
    private func shownRow(_ i: Int) -> CommandBarRowView? { rows[i].flatMap { $0.isHidden ? nil : $0 } }
    /// The rows' clip: five in view (four over the banner), the rest scroll behind them (#805).
    private let list = CommandBarList()
    /// Where the list is scrolled to, in points (CraCore CommandBarRowWindow.Offset, #1333).
    private var offset: CGFloat = 0
    /// The first row in view, cut or whole.
    private var firstRow: Int { Int((offset / Self.pitch).rounded(.down)) }
    /// The selection and list the offset was last lined up for: a later pass (a favicon arriving) leaves a
    /// row cut by the trackpad alone, and so does a hover on it.
    private var alignedFor: (selected: Int, listed: Int, query: String)?
    /// A wheel's notches not yet a whole row (#1333).
    private var wheel = CommandBarRowWindow.Wheel()
    static let pitch = rowHeight + 4
    private var shownRows = 0
    /// cra://debug?commandBarIcon (#755): the n-th row's favicon as it is drawn.
    func debugRowIcon(_ i: Int) -> String { shownRow(i)?.debugIcon ?? "none" }
    /// The selected row's colour as last drawn (#1759), and what the field fills selected text with: the space's
    /// subtitle colour, or the site's colour while the bar searches a site (#2115).
    private var shownHighlight: NSColor?
    private var shownFieldFill: NSColor?
    /// cra://debug?commandBarType (#1759): the field's type and selection, and the n-th row's type and arrow, as drawn.
    func debugType(_ i: Int) -> String {
        let field = text.field.font.map(Self.describe) ?? "none"
        let selection = shownHighlight.map { text.debugSelection(row: $0, subtitle: shownFieldFill) } ?? "none"
        let row = shownRow(i)?.debugType ?? "none"
        return "field=\(field) selection=\(selection) \(row)"
    }

    /// cra://debug?commandBarRowFill (#2433): the selected row's fill as last drawn, "#RRGGBB at 0.86".
    var debugRowFill: String {
        guard let c = shownHighlight?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02X%02X%02X at %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()), c.alphaComponent)
    }

    /// "13 medium": a font's size and weight, as the type rules name them.
    static func describe(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        let names: [(NSFont.Weight, String)] = [(.regular, "regular"), (.medium, "medium"), (.semibold, "semibold"), (.bold, "bold")]
        let name = names.min { abs($0.0.rawValue - w) < abs($1.0.rawValue - w) }?.1 ?? "?"
        return "\(Int(font.pointSize)) \(name)"
    }
    /// cra://debug?commandBarPill: the n-th row's space pill as it is drawn (CommandBarSpaceRow).
    func debugRowPill(_ i: Int) -> String { shownRow(i)?.debugPill ?? "none" }
    /// cra://debug?commandBarShown (#805): the rows in view, as drawn: listed, first in view, and each row
    /// showing inside the clip, top down. `sliding` counts the rows still on their way (#1236): showing but not
    /// wholly inside the clip, or with a move running on their layer.
    var debugShown: String {
        let inView = rows.filter { !$0.value.isHidden && $0.value.frame.intersects(list.bounds) }
            .sorted { $0.value.frame.minY < $1.value.frame.minY }.map(\.key)
        // A row the trackpad left cut at either end is in its place, not on its way.
        let placed = rowsInView
        let sliding = rows.filter { i, r in
            !r.isHidden && ((!list.bounds.contains(r.frame) && !placed.contains(i)) || r.layer?.animationKeys()?.isEmpty == false)
        }.count
        return "listed=\(controller.result.items.count) first=\(firstRow) inView=\(inView.map(String.init).joined(separator: ",")) selected=\(controller.selectedIndex) height=\(Int(list.frame.height)) sliding=\(sliding) offset=\(Int(offset.rounded()))"
    }
    /// cra://debug?commandBarMove=<n>&commandBarShown (#1236): the rows as the step leaves them, on the turn it
    /// was taken: the controller's change applied and laid out now, not on the next pass of the run loop.
    var debugShownNow: String {
        sync()
        layoutSubtreeIfNeeded()
        return debugShown
    }
    /// cra://debug?commandBarOpen (#1442): the bar's outline as the panel's first frame draws it, laid out as the
    /// display at the end of the opening turn lays it out: the layout it is drawn in and the one the bar is opened in
    /// ("compact" from the sidebar's address, "centred" otherwise), and how many animations move its mask and border.
    var outlineReadout: String {
        layoutSubtreeIfNeeded()
        let moving = [shape, border].reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
        let fits = shape.frame == bounds && border.frame == bounds
        return "drawn=\(compact ? "compact" : "centred") opened=\(controller.compact && card == nil ? "compact" : "centred") "
            + "moving=\(moving) fits=\(fits ? "yes" : "no")"
    }
    /// ⌥⌘⌫ in the bar's panel (#779): the selected row, when it is a visited page's.
    func deleteSelectedSuggestion() { controller.delete() }
    /// cra://debug?commandBarDelete (#779): the n-th row's ✕ in screen points.
    func debugDeletePoint(_ i: Int) -> NSPoint? { rows[i]?.deletePoint }
    /// cra://debug?commandBarDeleteLook (#2048): row `i`'s ✕ as drawn, hovered or not, or nil when it shows none.
    func debugDeleteLook(_ i: Int, hover: Bool) -> String? { rows[i]?.debugDeleteLook(hover: hover) }
    private let observation = ObservationGate()
    private var attached = false
    /// Arc's address panel from the sidebar (#663): a 45 pt input row, 13 pt type, titles only.
    private var compact = false
    /// Arc's panel over the developer bar (#663 follow-up).
    private var developer: CommandBarDeveloperInput?
    /// The card ⌥⌘N opens (#337): the bar is the whole Little Window, with a ✕ at the field's end.
    var card: CommandBarCard? { didSet { scheduleSync(); needsLayout = true } }
    /// The field row ends in the ✕ tile outside a card too: a Little Window's bar (LittleCard.barHasClose).
    var closable = false { didSet { scheduleSync(); needsLayout = true } }
    /// cra://debug?commandBarClose: the ✕ tile shown, and pressed through its own action.
    var debugCloseShown: Bool { !closeTile.isHidden }
    func debugPressClose() -> Bool { closeTile.isHidden ? false : closeTile.accessibilityPerformPress() }
    /// The card's ✕: closes the bar, and with it the card.
    private let closeTile = CommandBarBadge()
    /// The scope shown last, to bounce when Tab enters one or Backspace leaves it.
    private var shownScope: CommandBarScope?
    private var splash: NSPanel?
    private var innerSplash: NSView?
    /// Arc's shadow round the bar (#1049), in a panel of its own below the bar's: it spreads ~130 pt past the bar.
    private var shadowPanel: NSPanel?
    private let shadowLayer = CALayer()
    private let shadowCut = CAShapeLayer()
    nonisolated(unsafe) private var keyObserver: NSObjectProtocol?
    /// The site's colour the bar holds while its search is on (#457), nil while it keeps its own.
    private var shownFill: RGB?

    init(controller: CommandBarController, favicons: FaviconCache) {
        self.controller = controller
        self.favicons = favicons
        text = CommandTextField(controller: controller)
        super.init(frame: .zero)
        wantsLayer = true
        material.blendingMode = .behindWindow
        material.state = .active
        tint.wantsLayer = true
        layer?.mask = shape
        border.fillColor = nil
        border.lineWidth = 1
        leadingIcon.imageScaling = .scaleProportionallyUpOrDown
        leadingIcon.wantsLayer = true
        leadingIcon.layer?.cornerCurve = .continuous
        info.image = SidebarSymbols.image("info.circle", size: 15, weight: .medium)
        info.wantsLayer = true
        info.layer?.cornerRadius = 12
        info.imageScaling = .scaleNone
        info.contentTintColor = .secondaryLabelColor
        info.onPress = { [weak controller] in controller?.showNotice() }
        closeTile.image = SidebarSymbols.image("xmark", size: 11, weight: .semibold)
        closeTile.label = L10n.tr("Close")
        closeTile.wantsLayer = true
        closeTile.layer?.cornerRadius = LittleCard.closeRadius
        closeTile.layer?.cornerCurve = .continuous
        closeTile.imageScaling = .scaleNone
        closeTile.isHidden = true
        closeTile.onPress = { [weak controller] in controller?.close() }
        notice.onSettings = { [weak controller] in controller?.openNoticeSettings() }
        notice.onDismiss = { [weak controller] in controller?.dismissNotice() }
        notice.onLearnMore = { [weak controller] in controller?.openNoticeLearnMore() }
        divider.wantsLayer = true
        pill.wantsLayer = true
        pill.layer?.cornerCurve = .continuous
        pill.layer?.shadowOpacity = 0.3
        pill.layer?.shadowRadius = 8
        pill.layer?.shadowOffset = .zero
        pill.addSubview(pillLabel)
        keycap.wantsLayer = true
        keycap.layer?.cornerRadius = CommandBarScopeHint.keycapCornerRadius
        keycap.layer?.cornerCurve = .continuous
        keycapLabel.stringValue = CommandBarScopeHint.tabKey
        keycap.addSubview(keycapLabel)
        orLabel.stringValue = CommandBarScopeHint.connector
        spaceKeycap.wantsLayer = true
        spaceKeycap.layer?.cornerRadius = CommandBarScopeHint.keycapCornerRadius
        spaceKeycap.layer?.cornerCurve = .continuous
        spaceKeycapLabel.stringValue = CommandBarScopeHint.spaceKey
        spaceKeycap.addSubview(spaceKeycapLabel)
        list.wantsLayer = true
        list.layer?.masksToBounds = true
        for v in [material, tint, leadingIcon, text.field, info, closeTile, pill, hint, keycap, orLabel, spaceKeycap, divider, list, notice] as [NSView] { addSubview(v) }
        layer?.addSublayer(border)
        border.zPosition = 10
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = Float(CommandBarShadow.layerOpacity)
        shadowLayer.shadowRadius = CGFloat(CommandBarShadow.layerRadius)
        shadowLayer.shadowOffset = CGSize(width: 0, height: -CGFloat(CommandBarShadow.drop))
        shadowCut.fillRule = .evenOdd
        sync()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var shownTones: (theme: SpaceTheme?, dark: Bool, bar: CommandBarTones, light: LittleCard.LightTones?)?

    /// The space's palette in the bar's own appearance (CraCore CommandBarTones), worked out once per
    /// theme and appearance rather than on every keystroke.
    private func tones(dark: Bool) -> (CommandBarTones, LittleCard.LightTones?) {
        let lightCard = card != nil && !dark
        if let t = shownTones, t.theme == controller.theme, t.dark == dark, (t.light != nil) == lightCard {
            return (t.bar, t.light)
        }
        let theme = controller.theme ?? SpaceTheme(colors: ["#010220"], intensity: 1, noise: 0, appearance: "dark")
        let bar = CommandBarTones(theme: theme, dark: dark)
        let light = lightCard ? LittleCard.LightTones(theme: theme) : nil
        shownTones = (controller.theme, dark, bar, light)
        return (bar, light)
    }

    static func ink(_ c: RGB, _ alpha: Double = 1) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha) }

    var debugBadgeShown: Bool { !info.isHidden }
    var debugNoticeShown: Bool { !notice.isHidden }
    func debugPressBadge() -> Bool { info.accessibilityPerformPress() }
    func debugPressNotice(_ button: String) -> Bool { notice.debugPress(button) }
    /// "#RRGGBB" for the site's fill (#457), "default" for the bar's own.
    var debugFill: String {
        guard let f = shownFill else { return "default" }
        return String(format: "#%02X%02X%02X", Int((f.r * 255).rounded()), Int((f.g * 255).rounded()), Int((f.b * 255).rounded()))
    }
    /// The tint as drawn over the material, "#RRGGBB at <alpha>" in sRGB (#502).
    var debugPanel: String {
        guard let c = tint.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "#%02X%02X%02X at %.2f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()), c.alphaComponent)
    }
    /// Liquid Glass command bar (#2011): "glass=1 material=hidden" while the glass is in the material's place.
    var debugGlass: String {
        "glass=\(glass.background?.superview === self ? 1 : 0) style=\(glass.styleReadout) material=\(material.isHidden ? "hidden" : "shown")"
    }
    /// cra://debug?overlayGround (#2286), its command= part: "within" while the material blurs the page under the bar, "behind" while it
    /// blurs what is behind the bar's window.
    var debugGround: String { material.groundReadout }
    /// The drawn shortcut hint from the visible label and keycaps (#2048), or "-" when hidden.
    var debugScopeHint: String {
        guard !hint.isHidden, !keycap.isHidden else { return "-" }
        if !orLabel.isHidden, !spaceKeycap.isHidden {
            return "\(hint.stringValue) \(keycapLabel.stringValue) \(orLabel.stringValue) \(spaceKeycapLabel.stringValue)"
        }
        return "\(hint.stringValue) \(keycapLabel.stringValue)"
    }

    override var isFlipped: Bool { true }

    /// The adaptive card has no background left to grab. Move its window with the bar,
    /// leaving the field, buttons and suggestion rows to handle their own presses.
    override func mouseDown(with event: NSEvent) {
        if card != nil, FeatureFlags.current.fitLittleCard, let parent = window?.parent {
            let point = convert(event.locationInWindow, from: nil)
            if point.y < Self.fieldHeight, let hit = hitTest(convert(point, to: superview)),
               hit === leadingIcon || hit === tint {
                parent.performDrag(with: event)
                return
            }
        }
        super.mouseDown(with: event)
    }

    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        sync()
    }

    private var rowsInView: Range<Int> {
        CommandBarRowWindow.Offset.rowsInView(Double(offset), count: controller.result.items.count, shown: shownRows,
                                              pitch: Double(Self.pitch), rowHeight: Double(Self.rowHeight))
    }

    /// Two-finger scrolling moves the list point by point, following the fingers as Arc's list does, and a mouse
    /// wheel's notch a row (#1333). Only the list moves: the selected row stays selected and scrolls out of view
    /// with the rest, as in Arc (shoeipikaia's 120 fps recording), and Return still opens it.
    override func scrollWheel(with event: NSEvent) {
        scrollList(event)
    }

    func scrollList(_ event: NSEvent) {
        let count = controller.result.items.count
        guard shownRows > 0, count > shownRows else { return }
        let pitch = Double(Self.pitch)
        let before = offset
        if event.hasPreciseScrollingDeltas {
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), deltaY: Double(event.scrollingDeltaY),
                                                                 count: count, shown: shownRows, pitch: pitch))
        } else {
            let n = wheel.rows(deltaY: Double(event.scrollingDeltaY), precise: false, pitch: pitch)
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), rows: n, count: count, shown: shownRows, pitch: pitch))
        }
        guard offset != before else { return }
        controller.listScrolled()
        // The offset is the scroll's: the next pass doesn't bring the selected row back into view.
        alignedFor = (controller.selectedIndex, count, controller.query)
        // The rows move on this event, not on the next pass of the run loop: they follow the fingers, and a row
        // coming into view is filled in on the same event.
        sync()
        layoutRows()
    }

    /// Each row at its place in the whole list, less the offset (#1333); the clip shows the ones in view.
    private func layoutRows() {
        let w = list.bounds.width
        for (i, r) in rows {
            r.frame = NSRect(x: 10, y: CGFloat(i) * Self.pitch - offset, width: w - 20, height: Self.rowHeight)
        }
    }

    /// cra://debug?commandBarScroll (#1333): a scroll event over the list as the trackpad (`precise`, in points)
    /// or a wheel (in lines) sends it, laid out on its own turn.
    func debugScroll(deltaY: Int32, precise: Bool) -> String {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1,
                               wheel1: deltaY, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return "no event" }
        scrollList(event)
        return debugShownNow
    }

    /// The bar as the controller holds it now, before its panel orders in (#1442): left to the next turn, the panel's
    /// first frame drew the layout it last had, the sidebar's address panel in the centred bar's place or the reverse.
    func applyBeforeShowing() {
        sync()
    }

    /// The panel is on screen: its field takes the keys now (CommandTextField.takeKeys).
    func takeKeys() { text.takeKeys() }

    private func scheduleSync() {
        observation.schedule { [weak self] in self?.sync() }
    }

    private func sync() {
        observation.track({ apply() }) { [weak self] in self?.sync() }
    }

    /// Colours turned into CGColors resolve against the current drawing appearance, which is the
    /// app's (macOS') unless set: a light bar on a dark Mac got white fills and hints.
    private func apply() {
        effectiveAppearance.performAsCurrentDrawingAppearance { applyResolved() }
    }

    private func applyResolved() {
        let c = controller
        let items = c.result.items
        let dark = self.dark
        let (tones, light) = self.tones(dark: dark)
        var lightCard = light
        let secondary = lightCard.map { NSColor($0.secondary) }
        text.update(placeholderInk: secondary)
        attached = c.attached
        compact = c.compact && card == nil
        developer = card == nil && !compact ? c.developer : nil
        defer { syncShadow() }
        text.setCompact(compact, barFont: developer?.font)
        // Arc's dark bar shows the page through it: 26 over black, ≈ 47 over white (CraCore CommandBarTones.panel, #502).
        material.material = dark ? .hudWindow : .popover
        // Liquid Glass command bar (#2011): the glass in the material's place and a thinner tint over it; a Little
        // Window's card bar stays Little Arc's opaque one.
        let glassy = c.liquidGlass && card == nil
        let panel = glassy ? CommandBarTones.glassPanel(dark: dark) : CommandBarTones.panel(dark: dark)
        tint.layer?.backgroundColor = Self.ink(panel.rgb, panel.alpha).cgColor
        if glassy {
            glass.show(in: self, opacity: 1, dark: dark, cornerRadius: compact ? CGFloat(SidebarAddressPanel.cornerRadius) : 12,
                       regular: CommandBarTones.glass == .regular)
            glass.fit(to: bounds)
        } else {
            glass.remove()
        }
        // Arc 1.172.1 live: the badge is the space's backgroundExtra, its glyph (148,146,140) on a gold space.
        info.layer?.backgroundColor = Self.ink(tones.badge).cgColor
        info.contentTintColor = dark ? NSColor.white.withAlphaComponent(0.55) : NSColor.labelColor.withAlphaComponent(0.55)
        border.strokeColor = NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08).cgColor
        divider.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        // The card's bar is Little Arc's own: opaque, a light hairline round it, a ✕ tile (Arc 1.172.1, #337).
        material.isHidden = card != nil || glassy
        closeTile.isHidden = card == nil && !closable
        if card == nil {
            // A Little Window's bar: the tile in the ⓘ badge's tones, as Arc's on its dark bar.
            closeTile.layer?.backgroundColor = info.layer?.backgroundColor
            closeTile.contentTintColor = info.contentTintColor
        } else if let lightCard {
            tint.layer?.backgroundColor = NSColor(lightCard.bar).cgColor
            border.strokeColor = NSColor(lightCard.border).cgColor
            divider.layer?.backgroundColor = border.strokeColor
            closeTile.layer?.backgroundColor = NSColor(lightCard.close).cgColor
            closeTile.contentTintColor = secondary
        } else {
            tint.layer?.backgroundColor = LittlePalette.cardBar.cgColor
            border.strokeColor = LittlePalette.cardBarBorder.cgColor
            divider.layer?.backgroundColor = LittlePalette.cardDivider.cgColor
            closeTile.layer?.backgroundColor = LittlePalette.cardClose.cgColor
            closeTile.contentTintColor = LittlePalette.cardCloseGlyph
        }
        let scope = c.scope
        if c.isOpen, (scope == nil) != (shownScope == nil) {
            let site: SiteSearch? = if case .site(let site) = scope { site } else { nil }
            scopeChanged(color: site?.color.map { NSColor(hex: $0) })
        }
        shownScope = c.isOpen ? scope : nil
        // A site's brand colour; the tabs scope and Chromium's other keywords take the space's, the
        // colour of its rows (Arc's rows take theirs from the theme's palette, CommandBar.SuggestionsView).
        let highlight: NSColor
        let fieldFill: NSColor
        var fieldInk: NSColor?
        if case .site(let site) = scope, let hex = site.color {
            highlight = NSColor(hex: hex)
            fieldFill = highlight
            if lightCard != nil {
                let ink = LittleCard.LightTones.siteText(on: (highlight.redComponent, highlight.greenComponent, highlight.blueComponent))
                lightCard?.selectedText = ink
                fieldInk = NSColor(ink)
            }
        } else {
            let row = tones.selection(dark: dark, glass: glassy)
            highlight = Self.ink(row.rgb, row.alpha)
            // Arc 1.178 fills the field's selection with the space's subtitle colour, opaque, not the row's: on a grey
            // or black space the row's is a faint grey a shade above the dark bar (#2115).
            fieldFill = Self.ink(tones.fieldSelection)
        }
        shownHighlight = highlight
        shownFieldFill = fieldFill
        text.setSelectionFill(fieldFill, ink: fieldInk)
        // Not in Arc (#457, off by default): the site's colour fills the bar until its search ends. The wash
        // still plays on Tab and fades into it.
        shownFill = if c.isOpen, case .site(let site) = scope {
            ScopedSearchFill.fill(enabled: c.fillsSiteScope, siteColor: site.color, space: tones.selection.rgb, dark: dark)
        } else { nil }
        if let fill = shownFill { tint.layer?.backgroundColor = Self.ink(fill, 0.97).cgColor }
        // Arc's address panel has no line under its field (#663).
        divider.isHidden = compact || (items.isEmpty && !c.showsNoticeBanner)
        pill.isHidden = scope == nil
        if let scope {
            let color = highlight.withAlphaComponent(1)
            pill.layer?.backgroundColor = color.cgColor
            pill.layer?.shadowColor = color.cgColor
            pillLabel.textColor = lightCard.map { NSColor($0.selectedText) } ?? .white
            pillLabel.stringValue = scope.name
        }
        // Arc shows no hint for the actions Tab offers on the empty field.
        let offered = c.offeredScopeHint
        hint.isHidden = offered == nil
        // Arc keeps the badge while typing ("alpha", "golf"); a site's "Search …  Tab" takes its place,
        // and so does the banner it opens (CraCore SearchSuggestionsNotice).
        info.isHidden = !c.showsNoticeBadge
        // Arc's developer panel has no ⓘ at the field's end.
        if developer != nil { info.isHidden = true }
        notice.isHidden = !c.showsNoticeBanner
        if !notice.isHidden { notice.apply(tones: tones) }
        keycap.isHidden = offered == nil
        let showsSpace = offered?.showsSpace == true
        orLabel.isHidden = !showsSpace
        spaceKeycap.isHidden = !showsSpace
        if let offered {
            let hintColor = secondary ?? NSColor.labelColor.withAlphaComponent(0.33)
            let capTextColor = NSColor.labelColor.withAlphaComponent(0.67)
            let capFill = NSColor.labelColor.withAlphaComponent(0.04).cgColor
            hint.stringValue = offered.text
            hint.textColor = hintColor
            keycapLabel.textColor = capTextColor
            keycap.layer?.backgroundColor = capFill
            if showsSpace {
                orLabel.textColor = hintColor
                spaceKeycapLabel.textColor = capTextColor
                spaceKeycap.layer?.backgroundColor = capFill
            }
        }

        // Follows the row the arrows moved to; otherwise the top one.
        let previewing = c.previewText != nil && items.indices.contains(c.selectedIndex)
        let row = previewing ? items[c.selectedIndex] : items.first
        let typed = c.query.trimmingCharacters(in: .whitespaces)
        let glyph = CommandBarGlyph.resolve(
            editingURL: c.mode == .editURL && scope == nil, untouched: !previewing && (typed.isEmpty || typed == c.openedPrefill),
            // Actions run the row, not a search: Arc shows the row's glyph once something is typed.
            scoped: scope != nil && scope != .actions, pageFaviconKey: c.openedPrefill.flatMap(FaviconKey.sectionKey(for:)),
            row: row.map { ($0.faviconKey, $0.symbol) }, hasFavicon: { [favicons] in favicons.image(forKey: $0) != nil })
        if let developer {
            // The developer bar's own glyph, where the bar draws it: the address is edited in place (#663 follow-up).
            leadingIcon.imageScaling = .scaleNone
            leadingIcon.image = developer.glyph
            leadingIcon.contentTintColor = developer.glyphTint
            leadingIcon.layer?.masksToBounds = false
            leadingIcon.frame.size = NSSize(width: 22, height: 22)
        } else if case .favicon(let key) = glyph, let img = favicons.image(forKey: key) {
            FaviconMarks.show(img, in: leadingIcon, tint: lightCard.map { NSColor($0.tileGlyph) })
            leadingIcon.layer?.cornerRadius = 5
            leadingIcon.layer?.masksToBounds = true
            leadingIcon.frame.size = NSSize(width: 20, height: 20)
        } else {
            leadingIcon.imageScaling = .scaleNone
            if case .symbol(let name) = glyph { leadingIcon.image = SidebarSymbols.addressImage(name, size: 12) }
            leadingIcon.contentTintColor = NSColor.labelColor.withAlphaComponent(0.85)
            leadingIcon.layer?.masksToBounds = false
            leadingIcon.frame.size = NSSize(width: 22, height: 22)
        }

        // The rows in view: the selected one always is, the list moving a row at a time (#805).
        shownRows = CommandBarRowWindow.shown(count: items.count, banner: c.showsNoticeBanner)
        // A new selection or list lines the list up on the selected row; otherwise it stays where it was, a row the
        // trackpad cut included (#1333). It never stays past the end of a shorter list.
        let pitch = Double(Self.pitch)
        let key = (selected: c.selectedIndex, listed: items.count, query: c.query)
        let target: Double
        if let a = alignedFor, a == key {
            target = min(Double(offset), CommandBarRowWindow.Offset.maximum(count: items.count, shown: shownRows, pitch: pitch))
        } else {
            target = CommandBarRowWindow.Offset.keeping(selected: c.selectedIndex, count: items.count, shown: shownRows,
                                                        previous: Double(offset), pitch: pitch, rowHeight: Double(Self.rowHeight))
        }
        alignedFor = key
        if CGFloat(target) != offset { c.listScrolled() }
        offset = CGFloat(target)
        let inView = rowsInView
        for i in inView where rows[i] == nil {
            let r = CommandBarRowView()
            r.onHover = { [weak self] in
                guard let self else { return }
                self.controller.hover(row: i)
                // A hover selects the row where it is, a cut one included: the list doesn't move under the pointer.
                self.alignedFor = (self.controller.selectedIndex, self.controller.result.items.count, self.controller.query)
            }
            r.onClick = { [weak self] in
                guard let self, self.controller.result.items.indices.contains(i) else { return }
                self.controller.commit(self.controller.result.items[i])
            }
            r.onDelete = { [weak self] in
                guard let self else { return }
                self.controller.delete(row: i)
            }
            rows[i] = r
            list.addSubview(r)
        }
        // Out of view: hidden, so its hover area can't sit over the field.
        for (i, r) in rows where !inView.contains(i) { r.isHidden = true }
        for i in inView {
            guard let r = rows[i] else { continue }
            r.isHidden = false
            let s = items[i]
            let icon = s.faviconKey.flatMap { favicons.image(forKey: $0) }
            // No icon, or only its host's, which another app on the host may have left (#909): ask for its section's.
            if !favicons.hasOwnImage(forKey: s.faviconKey), let url = s.url {
                let incognito = c.store.window().isIncognito || s.tabID.map(c.store.isIncognito(item:)) == true
                SiteIconLoader.shared.want(.init(url: url, iconKey: s.faviconKey, preset: s.isPresetSite, incognito: incognito), into: favicons)
            }
            let space: Space?
            switch s.kind {
            case .switchSpace(let id), .moveToSpace(let id): space = c.store.space(id)
            case .switchToTab where s.spaceID != c.focusedSpaceID, .moveToFolder, .archived where !compact:
                space = s.spaceID.flatMap(c.store.space)
            default: space = nil
            }
            r.onGlass = glassy
            r.lightCard = lightCard
            r.show(s, icon: icon, selected: i == c.selectedIndex, highlight: highlight,
                   space: space,
                   dark: dark, compact: compact, deletable: c.canDelete(row: i))
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The outline's mask and border are layers of their own, which Core Animation moves to a new size over a quarter
        // second unless told not to: the first bar, and the first after a switch between the sidebar's panel and the
        // centred bar, played that move as it appeared (#1442). The bar is laid out where it is, at once.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let b = bounds
        // Tab into a scope empties the list and the panel shrinks to the field after the glow
        // started: the glow follows, or it stays centred on the old list below the bar.
        if let splash, let window = barWindow { splash.setFrame(window.frame.insetBy(dx: -Self.splashMargin, dy: -Self.splashMargin), display: false) }
        material.frame = b
        tint.frame = b
        glass.fit(to: b)
        defer { syncShadow() }
        let radius = CGFloat(SidebarAddressPanel.cornerRadius)
        let top: CGFloat = card?.top ?? developer?.topRadius ?? (compact ? radius : attached ? 10 : 12)
        let path = Self.path(b, top: top, bottom: card?.bottom ?? (developer != nil ? CGFloat(DeveloperBarPanel.bottomRadius) : compact ? radius : 12))
        shape.frame = b
        shape.path = path
        border.frame = b
        border.path = path
        // The magnifier and row favicons share a centre; input and result titles align.
        let fh = developer?.inputHeight ?? (compact ? CGFloat(SidebarAddressPanel.inputHeight) : Self.fieldHeight)
        // Arc's panel centres its glyph, address and ⓘ 24 pt down its 45 pt row (#663).
        let mid = compact ? 24 : fh / 2
        let icon = leadingIcon.frame.size
        let iconX = developer.map { $0.glyphCenterX - icon.width / 2 } ?? 21 + (22 - icon.width) / 2
        leadingIcon.frame = NSRect(x: iconX, y: mid - icon.height / 2, width: icon.width, height: icon.height)
        var right = b.width - 22
        var end = b.width
        if card != nil || closable {
            let s = LittleCard.closeSize
            closeTile.frame = NSRect(x: b.width - (card?.closeTrailing ?? LittleCard.barCloseTrailing) - s, y: (fh - s) / 2, width: s, height: s)
            right = closeTile.frame.minX - 14
            end = closeTile.frame.minX - 8 + 21
        }
        if !info.isHidden {
            // Arc: a 24 pt circle 21 pt from the edge (in a card, 8 pt before the ✕).
            info.frame = NSRect(x: end - 21 - 24, y: mid - 12, width: 24, height: 24)
            right = info.frame.minX - 14
        }
        if !keycap.isHidden {
            let capH = CommandBarScopeHint.keycapHeight
            let padX = CommandBarScopeHint.keycapPaddingX
            let kw = ceil(keycapLabel.attributedStringValue.size().width), kh = keycapLabel.intrinsicContentSize.height
            let hw = ceil(hint.attributedStringValue.size().width), hh = hint.intrinsicContentSize.height
            let sw = spaceKeycap.isHidden ? 0 : ceil(spaceKeycapLabel.attributedStringValue.size().width)
            let sh = spaceKeycap.isHidden ? 0 : spaceKeycapLabel.intrinsicContentSize.height
            let frames = CommandBarScopeHint.layout(
                rightEdge: right, midY: fh / 2,
                hintSize: CGSize(width: hw, height: hh),
                tabKeycapSize: CGSize(width: kw + 2 * padX, height: capH),
                connectorSize: spaceKeycap.isHidden ? nil : CGSize(width: ceil(orLabel.attributedStringValue.size().width),
                                                                   height: orLabel.intrinsicContentSize.height),
                spaceKeycapSize: spaceKeycap.isHidden ? nil : CGSize(width: sw + 2 * padX, height: capH))
            keycap.frame = frames.tabKeycap
            keycapLabel.frame = NSRect(x: padX - SidebarText.inset, y: (capH - kh) / 2, width: kw + 2 * SidebarText.inset, height: kh)
            if let connFrame = frames.connector, let spaceFrame = frames.spaceKeycap {
                orLabel.frame = connFrame.insetBy(dx: -SidebarText.inset, dy: 0)
                spaceKeycap.frame = spaceFrame
                spaceKeycapLabel.frame = NSRect(x: padX - SidebarText.inset, y: (capH - sh) / 2, width: sw + 2 * SidebarText.inset, height: sh)
            }
            hint.frame = frames.hint.insetBy(dx: -SidebarText.inset, dy: 0)
            right = frames.fieldMaxX
        }
        var x: CGFloat = 10 + 10 + 24 + 8
        if !pill.isHidden {
            // 23 tall, fully round, 10.5 pt around the name; the field starts 11 pt after it.
            let lw = ceil(pillLabel.attributedStringValue.size().width), lh = pillLabel.intrinsicContentSize.height
            pill.frame = NSRect(x: x, y: (fh - 23) / 2, width: lw + 21, height: 23)
            pill.layer?.cornerRadius = 11.5
            pillLabel.frame = NSRect(x: 10.5 - SidebarText.inset, y: (23 - lh) / 2, width: lw + 2 * SidebarText.inset, height: lh)
            x = pill.frame.maxX + 11
        }
        if let developer {
            // The bar's address, where the bar draws it.
            let th = ceil(text.field.intrinsicContentSize.height)
            text.field.frame = NSRect(x: developer.textX - 2, y: mid - th / 2, width: max(0, right - developer.textX), height: th)
        } else if compact {
            let th = ceil(text.field.intrinsicContentSize.height)
            text.field.frame = NSRect(x: x - 1.5, y: mid - th / 2, width: max(0, right - x), height: th)
        } else {
            // Centre the capitals of both the placeholder and typed text on the glyph and scope badge.
            let field = text.field
            let y = CommandBarType.fieldTop(mid: mid, baseline: field.firstBaselineOffsetFromTop,
                                            capHeight: field.font?.capHeight ?? 0, scale: window?.backingScaleFactor ?? 2)
            field.frame = NSRect(x: x - 1.5, y: y, width: max(0, right - x), height: 30)
        }
        if let card {
            // A hairline: one pixel.
            let px = 1 / (window?.backingScaleFactor ?? 2)
            divider.frame = NSRect(x: card.dividerInset, y: fh - px, width: max(0, b.width - 2 * card.dividerInset), height: px)
        } else if developer != nil {
            // Arc: a hairline the panel's whole width under the bar's row.
            divider.frame = NSRect(x: 0, y: fh - 0.5, width: b.width, height: 0.5)
        } else {
            divider.frame = NSRect(x: 16, y: fh, width: max(0, b.width - 32), height: 1)
        }
        // The rows' clip spans the rows in view; each row sits at its place in the whole list, offset by the
        // first one in view. A step that scrolls moves them a whole row at once, as Arc's list does (#1236): a
        // slide left the selected row below the clip while it ran, and ↓ held kept it there.
        list.frame = NSRect(x: 0, y: fh + 6, width: b.width, height: CGFloat(shownRows) * Self.pitch)
        layoutRows()
        // Arc: 60 pt at the bottom, edge to edge under the outline, in the last row's place.
        let nh = CGFloat(SearchSuggestionsNotice.bannerHeight)
        notice.frame = NSRect(x: 0, y: b.height - nh, width: b.width, height: nh)
    }

    // MARK: Shadow (Arc 1.175, #1049)

    /// The bar's panel: its window, or drawn in the browser window (#1927), the panel it stands for there.
    private var barWindow: NSWindow? { inWindowPanel ?? window }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Drawn in the browser window (#1927) the material blurs the page under the bar, not the desktop (#2286).
        material.groundForOverlay(self)
        if let o = keyObserver { NotificationCenter.default.removeObserver(o) }
        keyObserver = barWindow.map { w in
            // The panel is ordered in by makeKeyAndOrderFront, after its layout: the shadow comes with the keys.
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncShadow() }
            }
        }
    }

    deinit {
        if let o = keyObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The ⌘T bar in the middle of the window casts Arc's shadow (CraCore CommandBarShadow): black at 41 %, σ 44 pt,
    /// 24 pt down, cut out under the bar so its glass stays clear. The address panel from the sidebar, the bar
    /// hanging from the toolbar, the developer bar and the Little Window's card keep the system's shadow alone.
    private func syncShadow() {
        guard let window = barWindow, window.isVisible, controller.isOpen, card == nil, developer == nil, !compact, !attached else {
            if let p = shadowPanel {
                p.parent?.removeChildWindow(p)
                p.orderOut(nil)
                shadowPanel = nil
            }
            return
        }
        let m = CGFloat(CommandBarShadow.margin)
        let frame = window.frame.insetBy(dx: -m, dy: -m)
        let panel = shadowPanel ?? {
            let p = SplashPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = window.collectionBehavior
            let host = NSView()
            host.wantsLayer = true
            host.layer?.addSublayer(shadowLayer)
            host.layer?.mask = shadowCut
            p.contentView = host
            window.addChildWindow(p, ordered: .below)
            shadowPanel = p
            return p
        }()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let bounds = CGRect(origin: .zero, size: frame.size)
        let bar = CGRect(x: m, y: m, width: window.frame.width, height: window.frame.height)
        // The bar's own shape: its 12 pt corners (the plain bar's, top and bottom).
        let shape = CGPath(roundedRect: bar, cornerWidth: 12, cornerHeight: 12, transform: nil)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = shape
        let cut = CGMutablePath()
        cut.addRect(bounds)
        cut.addPath(shape)
        shadowCut.frame = bounds
        shadowCut.path = cut
        CATransaction.commit()
    }

    /// cra://debug?commandBarShadow= (#1049): the shadow panel round the open bar, nil without one.
    var shadowReadout: String? {
        guard let p = shadowPanel, p.isVisible, let w = barWindow else { return nil }
        return String(format: "margin=%.0f,%.0f,%.0f,%.0f opacity=%.2f radius=%.0f drop=%.0f below=%d",
                      w.frame.minX - p.frame.minX, p.frame.maxX - w.frame.maxX, w.frame.minY - p.frame.minY, p.frame.maxY - w.frame.maxY,
                      shadowLayer.shadowOpacity, shadowLayer.shadowRadius, -shadowLayer.shadowOffset.height,
                      ((p as? InWindowPanel).flatMap { $0.hosted ? $0.isDrawnBelow(w) : nil } ?? Self.isBehind(p.windowNumber, w.windowNumber)) ? 1 : 0)
    }

    /// The window server's front-to-back order: `a` on screen, somewhere behind `b`.
    private static func isBehind(_ a: Int, _ b: Int) -> Bool {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .compactMap { $0[kCGWindowNumber as String] as? Int }
        guard let ia = list.firstIndex(of: a), let ib = list.firstIndex(of: b) else { return false }
        return ia > ib
    }

    // MARK: Entering a scope (Arc's CommandBarContainer, 1.171)

    /// Tab into a scope and Backspace out of it: the bar bounces, and a site's colour washes
    /// through it (Arc's arc_commandBarBounce and SplashView, read from its binary).
    private func scopeChanged(color: NSColor?) {
        bounce()
        splash?.parent?.removeChildWindow(splash!)
        splash?.orderOut(nil)
        splash = nil
        innerSplash?.removeFromSuperview()
        innerSplash = nil
        if let color { showSplash(color) }
    }

    /// A spring toward 0.95 (damping ratio 0.9, response 0.7) cut off after 0.1 s and played
    /// back: the bar dips about 1% and returns within 0.2 s.
    private func bounce() {
        guard let layer else { return }
        layer.add(Self.bounceAnimation(layer), forKey: "arc_commandBarBounce")
        var moved = ["bar"]
        // Arc's shadow round the ⌘T bar is cut out under the bar at the bar's size: it dips with the bar, about the bar's
        // centre (its panel has the same room all round), or the cut-out's edge stays at the full size round the smaller
        // bar, a second frame of the bar (#1302).
        if shadowPanel != nil {
            for l in [shadowLayer, shadowCut] { l.add(Self.bounceAnimation(l), forKey: "arc_commandBarBounce") }
            moved.append("shadow")
        }
        // The window's own shadow is the shape the panel shows when it is asked for: asked each frame of the bounce,
        // it dips with the bar too instead of keeping the bar's full outline.
        // A shadowless card panel leaves the shadow to its parent.
        if let window, card == nil || window.hasShadow {
            let until = Date().addingTimeInterval(2 * Self.bounceDuration + 0.05)
            shadowFollower?.invalidate()
            shadowFollower = Timer.scheduledTimer(withTimeInterval: 1.0 / 120, repeats: true) { [weak self, weak window] t in
                MainActor.assumeIsolated {
                    window?.invalidateShadow()
                    if Date().isAtOrAfter(until) { t.invalidate(); self?.shadowFollower = nil }
                }
            }
            RunLoop.main.add(shadowFollower!, forMode: .common)
            moved.append("windowShadow")
        }
        bounceReadout = moved.joined(separator: ",")
    }

    private static let bounceDuration = 0.1
    private var shadowFollower: Timer?
    /// cra://debug?commandBarBounce (#1302): what the last Tab into a scope (or Backspace out) dipped with the bar.
    private(set) var bounceReadout = "none"

    /// Arc's arc_commandBarBounce on `layer`, about the layer's centre whatever anchor it has.
    private static func bounceAnimation(_ layer: CALayer) -> CASpringAnimation {
        let w = layer.bounds.width, h = layer.bounds.height
        let dx = (0.5 - layer.anchorPoint.x) * w, dy = (0.5 - layer.anchorPoint.y) * h
        let scaled = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), 0.95, 0.95, 1), -dx, -dy, 0)
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = 1
        a.stiffness = pow(2 * .pi / 0.7, 2)
        a.damping = 4 * .pi * 0.9 / 0.7
        a.fromValue = layer.presentation()?.transform ?? CATransform3DIdentity
        a.toValue = scaled
        a.autoreverses = true
        a.repeatCount = 1
        a.fillMode = .forwards
        a.duration = bounceDuration
        return a
    }

    /// The site's colour as a 12 pt rounded rectangle under the bar, blurring to 150 and fading
    /// out over 1.2 s (ease-out). It spreads past the bar, so it gets a panel of its own below the
    /// bar's. Arc's sits under the bar's background in the same window and shows through it: the
    /// inside turns dark red at once ((47, 20, 19) over (26, 26, 26) for YouTube), holds for 0.17 s
    /// and is gone after a second (measured at 100 fps, 3 Nov). The bar's material can't see the
    /// panel below, so the inside is the colour under the bar's tint, following that curve.
    private func showSplash(_ color: NSColor) {
        guard let window = barWindow else { return }
        let inner = NSView(frame: bounds)
        inner.autoresizingMask = [.width, .height]
        inner.wantsLayer = true
        inner.layer?.backgroundColor = color.cgColor
        inner.layer?.opacity = 0
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.keyTimes = Self.innerSplashCurve.map { NSNumber(value: $0.time) }
        fade.values = Self.innerSplashCurve.map { 0.42 * $0.level }
        fade.duration = 1
        inner.layer?.add(fade, forKey: "splash")
        addSubview(inner, positioned: .above, relativeTo: material)
        innerSplash = inner
        let margin = Self.splashMargin
        let panel = SplashPanel(contentRect: window.frame.insetBy(dx: -margin, dy: -margin), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = window.collectionBehavior
        panel.contentView = NSHostingView(rootView: CommandBarSplash(color: Color(nsColor: color), margin: margin))
        window.addChildWindow(panel, ordered: .below)
        splash = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self, weak panel] in
            guard let self, let panel, self.splash === panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.splash = nil
            self.innerSplash?.removeFromSuperview()
            self.innerSplash = nil
        }
    }

    /// Room around the bar for the glow's blur.
    private static let splashMargin: CGFloat = 420

    /// How much of the site's colour shows inside Arc's bar after Tab, relative to the start (red
    /// over green, sampled off a 100 fps recording of Arc 1.171).
    private static let innerSplashCurve: [(time: Double, level: Double)] = [
        (0, 1), (0.17, 1), (0.21, 0.89), (0.27, 0.67), (0.33, 0.52), (0.39, 0.36), (0.45, 0.30), (0.51, 0.23),
        (0.57, 0.185), (0.69, 0.107), (0.75, 0.078), (0.87, 0.06), (0.93, 0.026), (1, 0),
    ]

    /// UnevenRoundedRectangle: smaller top corners while the bar hangs from the toolbar.
    private static func path(_ r: CGRect, top: CGFloat, bottom: CGFloat) -> CGPath {
        let p = CGMutablePath()
        // Flipped view: minY is the top edge.
        p.move(to: CGPoint(x: r.minX + top, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - top, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + top), radius: top)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - bottom, y: r.maxY), radius: bottom)
        p.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bottom), radius: bottom)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + top))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + top, y: r.minY), radius: top)
        p.closeSubpath()
        return p
    }
}

/// The card ⌥⌘N opens (#337), as the Little Window lays it out: the bar's corners (the window's at
/// the top, and at the bottom while the bar fills the card), and where the ✕ and the divider go, from
/// the bar's own edges.
struct CommandBarCard: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var closeTrailing: CGFloat
    var dividerInset: CGFloat
}

/// The glow's panel reaches 420 pt past the bar, so near the top of the screen it crosses the
/// menu bar, and AppKit moves a window that does down below it: the glow sat under the bar, not
/// around it (a Little Window's bar is a third of the way down a small window). Its frame is
/// left as asked.
private final class SplashPanel: InWindowPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Arc's SplashView: `Color(nsColor:)` clipped to a 12 pt continuous rounded rectangle, blurred and
/// faded by one ease-out animation of 1.2 s that starts as it appears.
private struct CommandBarSplash: View {
    let color: Color
    /// The bar is the panel less this on every side.
    let margin: CGFloat
    @State private var blurRadius: CGFloat = 0
    @State private var opacity: Double = 1

    var body: some View {
        color
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(margin)
            .blur(radius: blurRadius, opaque: false)
            .opacity(opacity)
            .animation(.easeOut(duration: 1.2), value: blurRadius)
            .onAppear {
                blurRadius = 150
                opacity = 0
            }
    }
}

/// One suggestion: icon, "Title — detail", and "Switch to Tab" + arrow for open tabs.
/// Favicons measured once (CraCore FaviconInk) and their template copies, kept as long as the image is.
@MainActor
enum FaviconMarks {
    private static let marks = NSMapTable<NSImage, NSNumber>.weakToStrongObjects()
    private static let templates = NSMapTable<NSImage, NSImage>.weakToStrongObjects()

    /// White marks need ink on the white selection tile (#755) and on a light card's bare surface.
    static func show(_ image: NSImage, in view: NSImageView, tint: NSColor?) {
        let mark = tint != nil && isLightMark(image)
        view.image = mark ? template(of: image) : image
        view.contentTintColor = mark ? tint : nil
        view.imageScaling = .scaleProportionallyUpOrDown
    }

    static func isLightMark(_ image: NSImage) -> Bool {
        if let known = marks.object(forKey: image) { return known.boolValue }
        let answer = measure(image)?.isLightMark ?? false
        marks.setObject(NSNumber(value: answer), forKey: image)
        return answer
    }

    /// The image drawn by its shape only, in the view's tint.
    static func template(of image: NSImage) -> NSImage {
        if let t = templates.object(forKey: image) { return t }
        let t = (image.copy() as? NSImage) ?? image
        t.isTemplate = true
        templates.setObject(t, forKey: image)
        return t
    }

    private static func measure(_ image: NSImage) -> FaviconInk? {
        let side = 24
        var rect = NSRect(x: 0, y: 0, width: side, height: side)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? FaviconInk(rgbaPremultiplied: pixels) : nil
    }
}

final class CommandBarRowView: NSView {
    var onHover: () -> Void = {}
    var onClick: () -> Void = {}
    /// Arc's ✕ on a visited page's row (#779).
    var onDelete: () -> Void = {}
    private let iconBox = NSView()
    private let icon = NSImageView()
    private let emoji = NSTextField.sidebarLabel(size: 16)
    private let label = NSTextField.sidebarLabel(size: 14)
    private let trailing = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private let arrowBox = NSView()
    private let arrow = NSImageView()
    /// Arc's Delete Suggestion (#779): a 24 pt ✕ tile where the arrow goes, on the row the pointer is on.
    private let deleteTile = CommandBarDeleteTile()
    /// A space's row: the space in a pill after "Focus on", its icon then its name (CommandBarSpaceRow), and the words a
    /// language has after the space.
    private let pill = NSView()
    private let spaceIcon = NSImageView()
    private let pillName = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    private let pillTail = NSTextField.sidebarLabel(size: 14, weight: .semibold)
    /// The bar wears Liquid Glass: the quieter words are a step stronger (CommandBarTones.secondaryText, #2433).
    var onGlass = false
    var lightCard: LittleCard.LightTones? {
        didSet { if oldValue != lightCard { shown = nil } }
    }
    private var shown: (Suggestion, NSImage?, Bool, NSColor, Space?, Bool, Bool, Bool, Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 4
        iconBox.layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        arrowBox.wantsLayer = true
        arrowBox.layer?.cornerRadius = 4
        arrowBox.layer?.cornerCurve = .continuous
        arrow.image = ArcArrowImage.image
        arrow.imageScaling = .scaleNone
        label.lineBreakMode = .byTruncatingTail
        trailing.textColor = .secondaryLabelColor
        deleteTile.wantsLayer = true
        deleteTile.layer?.cornerRadius = 4
        deleteTile.layer?.cornerCurve = .continuous
        deleteTile.imageScaling = .scaleNone
        deleteTile.image = SidebarSymbols.image("xmark", size: 11, weight: .semibold)
        deleteTile.isHidden = true
        deleteTile.onPress = { [weak self] in self?.onDelete() }
        _ = ArcTooltipAnchorView.attach(to: deleteTile, help: SuggestionDeletion.tooltip)
        pill.wantsLayer = true
        pill.layer?.cornerRadius = CommandBarSpaceRow.pillCorner
        pill.layer?.cornerCurve = .continuous
        pillName.lineBreakMode = .byTruncatingTail
        for v in [iconBox, icon, emoji, label, trailing, arrowBox, arrow, deleteTile, pill, spaceIcon, pillName, pillTail] as [NSView] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// cra://debug?commandBarIcon (#755): "tile=<0|1> tinted=<0|1>", whether the favicon sits on the white tile
    /// and is drawn in the row's colour.
    /// cra://debug?commandBarPill: "lead=<title> tile=<0|1> pill=<emoji> <name> gap=<pt> height=<pt>", or "pill=-".
    var debugPill: String {
        let tile = iconBox.isHidden || icon.isHidden ? 0 : 1
        guard !pill.isHidden else { return "lead=\(label.stringValue) tile=\(tile) pill=-" }
        let titleEnd = label.frame.minX + SidebarText.inset + ceil(label.attributedStringValue.size().width)
        let glyph: String
        if spaceIcon.isHidden { glyph = "" }
        else if case .emoji(let emoji) = shown?.4?.icon { glyph = emoji }
        else { glyph = "[icon]" }
        let tail = pillTail.stringValue.isEmpty ? "" : " tail=\(pillTail.stringValue)"
        return "lead=\(label.stringValue) tile=\(tile) pill=\(glyph) \(pillName.stringValue) gap=\(pill.frame.minX - titleEnd) height=\(pill.frame.height)\(tail)"
    }

    /// cra://debug?commandBarType (#1759): the title's and the trailing words' type, and the tile's arrow.
    var debugType: String {
        let title = label.attributedStringValue.length > 0
            ? (label.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont).map(CommandBarView.describe) ?? "none" : "none"
        let end = trailing.stringValue.isEmpty ? "none" : trailing.font.map(CommandBarView.describe) ?? "none"
        let ink = CommandBarType.Arrow.inkSize
        let tile = arrow.isHidden ? "none" : arrow.image === ArcArrowImage.image
            ? String(format: "arc %.1fx%.1f", ink.width, ink.height) : "symbol"
        return "title=\(title) trailing=\(end) arrow=\(tile)"
    }

    var debugIcon: String { "tile=\(iconBox.isHidden || icon.isHidden ? 0 : 1) tinted=\(icon.contentTintColor != nil && icon.image?.isTemplate == true ? 1 : 0)" }

    /// `compact`: Arc's address panel from the sidebar (#663), 13 pt titles without their address.
    /// `deletable`: a visited page's or an archived tab's row, which shows Arc's ✕ while selected (#779).
    func show(_ s: Suggestion, icon image: NSImage?, selected: Bool, highlight: NSColor, space: Space?, dark: Bool, compact: Bool = false,
              deletable: Bool = false) {
        if let o = shown, o.0 == s, o.1 === image, o.2 == selected, o.3 == highlight, o.4 == space, o.5 == dark, o.6 == compact,
           o.7 == deletable, o.8 == onGlass { return }
        shown = (s, image, selected, highlight, space, dark, compact, deletable, onGlass)
        layer?.backgroundColor = (selected ? highlight : .clear).cgColor
        // Selection changes all foregrounds too, including when reusable rows keep their content.
        // Arc 1.172.1 live (dark): titles (214,214,214), "Switch to Tab" and URLs (117,117,117), white when selected.
        let markInk = lightCard.map { NSColor($0.tileGlyph) }
        let tileInk = markInk ?? highlight.withAlphaComponent(1)
        let selectedInk = lightCard.map { NSColor($0.selectedText) } ?? .white
        let ink: NSColor = selected ? selectedInk : (dark ? NSColor(white: 0.84, alpha: 1) : NSColor.black.withAlphaComponent(0.85))
        let secondary = CommandBarTones.secondaryText(dark: dark, glass: onGlass)
        let secondaryInk = selected ? ink.withAlphaComponent(0.85)
            : lightCard.map { NSColor($0.secondary) } ?? CommandBarView.ink(secondary.rgb, secondary.alpha)
        if let image {
            icon.isHidden = false
            emoji.isHidden = true
            iconBox.isHidden = !selected
            FaviconMarks.show(image, in: icon, tint: selected ? tileInk : markInk)
            iconBox.layer?.backgroundColor = NSColor.white.cgColor
        } else if case .switchSpace = s.kind, s.pillName != nil {
            // Arc's "Focus on <space>": the arrow tile where a row's icon goes, the arrow's look on the trailing tile.
            emoji.isHidden = true
            icon.isHidden = false
            iconBox.isHidden = false
            icon.image = ArcArrowImage.image
            icon.imageScaling = .scaleNone
            icon.contentTintColor = selected ? tileInk : (dark ? NSColor.white.withAlphaComponent(0.72) : NSColor.labelColor.withAlphaComponent(0.65))
            iconBox.layer?.backgroundColor = (selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        } else {
            if case .command = s.kind {
                iconBox.isHidden = false
                iconBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
            } else {
                iconBox.isHidden = true
            }
            emoji.isHidden = true
            icon.isHidden = false
            icon.image = SidebarSymbols.addressImage(s.symbol ?? "globe", size: 14)
            icon.imageScaling = .scaleNone
            icon.contentTintColor = ink
        }
        // Arc's rows: 13 pt medium, the address panel's too (#1759).
        let size: CGFloat = compact ? CGFloat(SidebarAddressPanel.fontSize) : CommandBarType.titleSize
        let weight = NSFont.Weight(CommandBarType.titleWeight)
        let spaceName = s.pillName
        spaceIcon.image = space.flatMap { SpaceMenuIcon.image(for: $0, size: spaceName == nil ? 13 : 11) }
        spaceIcon.contentTintColor = spaceIcon.image?.isTemplate == true ? ink : nil
        if let spaceName {
            // White at 13 % on the selected row (measured); unselected, the tiles' faint fill (not measured).
            pill.layer?.backgroundColor = (selected ? NSColor.white.withAlphaComponent(CommandBarSpaceRow.selectedPillWhite)
                                                    : NSColor.labelColor.withAlphaComponent(0.07)).cgColor
            pillName.font = .systemFont(ofSize: size, weight: weight)
            pillName.textColor = ink
            pillName.stringValue = spaceName
            pillTail.font = pillName.font
            pillTail.textColor = ink
            pillTail.stringValue = CommandBarSpaceRow.words.tail
        }
        let t = NSMutableAttributedString(string: spaceName == nil ? s.title : CommandBarSpaceRow.words.lead,
                                          attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: ink])
        let detail = compact ? "" : Self.detail(s)
        t.append(NSAttributedString(string: detail, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: secondaryInk]))
        // These rows embed the Space name in a path or in the archive details. Keep its icon with
        // that text when the label truncates; the trailing "Restore" command has its own meaning.
        if let image = spaceIcon.image {
            let offset: Int?
            switch s.kind {
            case .moveToFolder: offset = FolderMoveTarget.words.lead.utf16.count
            case .archived:
                offset = detail.range(of: " · ").map { s.title.utf16.count + detail[..<$0.upperBound].utf16.count }
            default: offset = nil
            }
            if let offset {
                let attachment = NSTextAttachment()
                attachment.image = image
                attachment.bounds = NSRect(origin: NSPoint(x: 0, y: -2), size: image.size)
                let attributes = t.attributes(at: offset, effectiveRange: nil)
                let glyph = NSMutableAttributedString(attachment: attachment)
                glyph.addAttributes(attributes, range: NSRange(location: 0, length: glyph.length))
                glyph.append(NSAttributedString(string: " ", attributes: attributes))
                t.insert(glyph, at: offset)
                spaceIcon.image = nil
            }
        }
        label.attributedStringValue = t
        let isTab = s.tabID != nil
        // "Switch to Tab" was 14 pt semibold, a tab's space too; Arc's is 13 pt medium as a command's shortcut (#1759).
        trailing.font = .systemFont(ofSize: CommandBarType.trailingSize, weight: NSFont.Weight(CommandBarType.trailingWeight))
        trailing.stringValue = isTab ? space?.title ?? L10n.tr("Switch to Tab") : spaceName == nil ? s.trailing ?? "" : ""
        // Arc's "Ask ChatGPT" row has the arrow tile too (#828).
        let arrowed = isTab || s.id == "askChatGPT"
        arrowBox.isHidden = !arrowed
        arrow.isHidden = !arrowed
        trailing.textColor = selected ? ink : secondaryInk
        // Arc: the arrow (189,189,189) on a white-5 % tile; selected, the row's colour on a white tile.
        arrow.contentTintColor = selected ? tileInk : (dark ? NSColor.white.withAlphaComponent(0.72) : NSColor.labelColor.withAlphaComponent(0.65))
        arrowBox.layer?.backgroundColor = (selected ? NSColor.white : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        deleteTile.isHidden = !(deletable && selected && !isTab)
        if !deleteTile.isHidden { deleteTile.ink = selectedInk }
        needsLayout = true
    }

    /// cra://debug?commandBarDeleteLook (#2048): the ✕'s look with the pointer on it or not, nil when the row shows none.
    func debugDeleteLook(hover: Bool) -> String? {
        guard !isHidden, !deleteTile.isHidden else { return nil }
        deleteTile.debugHover(hover)
        deleteTile.layer?.removeAnimation(forKey: "hoverFill")
        return deleteTile.debugLook
    }

    /// cra://debug?commandBarDelete (#779): the ✕'s centre in screen points, nil when the row shows none.
    var deletePoint: NSPoint? {
        guard !isHidden, !deleteTile.isHidden, let window else { return nil }
        let r = window.convertToScreen(deleteTile.convert(deleteTile.bounds, to: nil))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private static func detail(_ s: Suggestion) -> String {
        switch s.kind {
        case .switchToTab, .search, .command, .switchSpace, .moveToSpace, .moveToFolder: return ""
        case .archived: return s.subtitle.isEmpty ? "" : " — \(s.subtitle)"
        default:
            guard let url = s.url else { return "" }
            let human = SuggestionEngine.humanURL(url)
            return human.lowercased() == s.title.lowercased() ? "" : " — \(human)"
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // 10 pt padding, a 24 pt favicon tile, 8 pt to the title, and a 24 pt arrow tile.
        iconBox.frame = NSRect(x: 10, y: (h - 24) / 2, width: 24, height: 24)
        icon.frame = iconBox.frame.insetBy(dx: 4, dy: 4)
        let es = emoji.intrinsicContentSize
        emoji.frame = NSRect(x: 10 + (24 - es.width) / 2, y: (h - es.height) / 2, width: es.width, height: es.height)
        var right = bounds.width - 12
        if !arrowBox.isHidden {
            arrowBox.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            arrow.frame = arrowBox.frame
            right -= 24 + 10
        }
        if !deleteTile.isHidden {
            deleteTile.frame = NSRect(x: right - 24, y: (h - 24) / 2, width: 24, height: 24)
            right -= 24 + 10
        }
        if !trailing.stringValue.isEmpty {
            let tw = ceil(trailing.attributedStringValue.size().width)
            let th = trailing.intrinsicContentSize.height
            trailing.frame = NSRect(x: right - tw - SidebarText.inset, y: (h - th) / 2, width: tw + 2 * SidebarText.inset, height: th)
            right -= tw + (spaceIcon.image == nil ? 14 : 4)
        } else if !arrowBox.isHidden {
            // The empty label still takes its spacing in the HStack.
            right -= 14
        }
        if shown?.0.pillName == nil, let image = spaceIcon.image {
            let size = image.size
            spaceIcon.frame = NSRect(x: right - size.width, y: (h - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + 14
        }
        let x: CGFloat = 10 + 24 + 8
        let ls = label.intrinsicContentSize
        label.frame = NSRect(x: x - SidebarText.inset, y: (h - ls.height) / 2, width: max(0, right - 8 - x) + 2 * SidebarText.inset, height: ls.height)
        // A space's pill, when the row is wide enough for its name's first point (layout runs again on a resize).
        var frames: CommandBarSpaceRow.Frames?
        if shown?.0.pillName != nil {
            let lead = ceil(label.attributedStringValue.size().width)
            // Drawn widths, as the trailing label is measured; the labels' own height.
            let iconSize = spaceIcon.image?.size ?? .zero
            let nameSize = CGSize(width: ceil(pillName.attributedStringValue.size().width), height: pillName.intrinsicContentSize.height)
            let tailSize = CGSize(width: pillTail.stringValue.isEmpty ? 0 : ceil(pillTail.attributedStringValue.size().width),
                                  height: pillTail.intrinsicContentSize.height)
            frames = CommandBarSpaceRow.frames(titleEnd: x + lead, iconSize: iconSize, nameSize: nameSize, height: h, maxX: right - 8,
                                               leads: !label.stringValue.isEmpty, tailWidth: tailSize.width)
            if let f = frames {
                label.frame.size.width = lead + 2 * SidebarText.inset
                pill.frame = f.pill
                spaceIcon.frame = f.icon
                pillName.frame = f.name.insetBy(dx: -SidebarText.inset, dy: 0)
                pillTail.frame = NSRect(x: f.tailX, y: (h - tailSize.height) / 2, width: tailSize.width, height: tailSize.height)
                    .insetBy(dx: -SidebarText.inset, dy: 0)
            }
        }
        spaceIcon.isHidden = spaceIcon.image == nil || (shown?.0.pillName != nil && frames == nil)
        for v in [pill, pillName] as [NSView] { v.isHidden = frames == nil }
        pillTail.isHidden = frames == nil || pillTail.stringValue.isEmpty
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover() }
    override func mouseMoved(with event: NSEvent) { onHover() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

/// Arc's ✕ on a visited page's row (#779): a click (or an accessibility press) deletes the suggestion; the row
/// under it isn't clicked.
final class CommandBarDeleteTile: NSImageView {
    var onPress: () -> Void = {}

    /// As on a tab row (#2048), the bare mark at rest, a soft fill and a solid mark on hover.
    var ink = NSColor.white { didSet { refresh(animated: false) } }
    private(set) var hovering = false {
        didSet { if hovering != oldValue { refresh(animated: true) } }
    }
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override var isHidden: Bool { didSet { if isHidden { hovering = false } } }

    /// cra://debug?commandBarDelete=look: "fill=<alpha> mark=<alpha>" as drawn now.
    var debugLook: String {
        let fill = layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }?.alphaComponent ?? 0
        return String(format: "fill=%.2f mark=%.2f", fill, contentTintColor?.alphaComponent ?? 0)
    }

    /// Hovered from a readout: the pointer can't be put on a background copy's ✕.
    func debugHover(_ on: Bool) { hovering = on }

    private func refresh(animated: Bool) {
        let alpha = CGFloat(SidebarTones.rowGlyph(dark: true, close: true).alpha)
        contentTintColor = hovering ? ink : ink.withAlphaComponent(alpha)
        let fill = (hovering ? ink.withAlphaComponent(0.2) : .clear).cgColor
        guard let layer else { return }
        if animated, !ReduceMotion.isOn {
            let fade = CABasicAnimation(keyPath: "backgroundColor")
            fade.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor
            fade.toValue = fill
            fade.duration = SidebarHoverTiming.tabRowButton
            layer.add(fade, forKey: "hoverFill")
        }
        layer.backgroundColor = fill
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { L10n.tr("Delete Suggestion") }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
}

/// The info badge: a click (or an accessibility press) runs `onPress`, as the bar's rows do.
final class CommandBarBadge: NSImageView {
    var onPress: () -> Void = {}
    var label = L10n.tr("About search suggestions")

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

/// Arc's search-suggestions banner (CommandBar.SearchSuggestionsPrivacyView, Arc 1.172.1 at 2x, #314): black,
/// a 13 pt (i) centred 24 pt in, "We talk to your search engine to help us suggest results." in 13 pt bold
/// from 46.5 pt with "Learn more about your data on … here." under it in 12 pt grey, and Search Settings…
/// (130.5 pt) and Dismiss (71 pt), 37 pt tall, 10 pt apart and 10 pt from the edge.
final class SearchSuggestionsBannerView: NSView {
    var onSettings: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onLearnMore: () -> Void = {}

    private let icon = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 13, weight: .bold)
    private let subtitle = NSTextField.sidebarLabel(size: 12, weight: .regular)
    private let link = NoticeLinkLabel()
    private let settings = NoticeButton(title: L10n.tr("Search Settings…"))
    private let dismiss = NoticeButton(title: L10n.tr("Dismiss"))

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        icon.image = SidebarSymbols.image("info.circle", size: 13, weight: .regular)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = NSColor(white: 115 / 255, alpha: 1)
        title.stringValue = L10n.tr("We talk to your search engine to help us suggest results.")
        title.textColor = NSColor(white: 237 / 255, alpha: 1)
        let ink = NSColor(white: 126 / 255, alpha: 1), font = NSFont.systemFont(ofSize: 12)
        let here = NSAttributedString(string: Self.here, attributes: [.font: font, .foregroundColor: ink, .underlineStyle: NSUnderlineStyle.single.rawValue])
        subtitle.attributedStringValue = NSAttributedString(l10n: Self.sentence, attributes: [.font: font, .foregroundColor: ink], slots: [here])
        link.onClick = { [weak self] in self?.onLearnMore() }
        settings.onClick = { [weak self] in self?.onSettings() }
        dismiss.onClick = { [weak self] in self?.onDismiss() }
        for v in [icon, title, subtitle, link, settings, dismiss] as [NSView] { addSubview(v) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title.stringValue)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func apply(tones: CommandBarTones) {
        for b in [settings, dismiss] { b.set(fill: CommandBarView.ink(tones.noticeButtonFill), outline: CommandBarView.ink(tones.noticeButtonOutline)) }
    }

    /// One sentence with "here" in its slot, so a translation puts the link where its grammar wants it (#2389).
    private static let sentence = L10n.tr("Learn more about your data on Cra \(L10nSlots.at(0)).")
    private static let here = L10n.tr("here")
    /// The words before the link, which place its click target.
    private static var lead: String { L10nSlots.around(sentence).before }

    func debugPress(_ name: String) -> Bool {
        switch name {
        case "settings": return settings.accessibilityPerformPress()
        case "dismiss": return dismiss.accessibilityPerformPress()
        case "learnMore": return link.accessibilityPerformPress()
        default: return false
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: 24 - 8, y: (h - 16) / 2, width: 16, height: 16)
        let dw: CGFloat = 71, sw: CGFloat = 130.5, bh: CGFloat = 37
        dismiss.frame = NSRect(x: bounds.width - 10 - dw, y: (h - bh) / 2, width: dw, height: bh)
        settings.frame = NSRect(x: dismiss.frame.minX - 10 - sw, y: (h - bh) / 2, width: sw, height: bh)
        let x: CGFloat = 46.5 - SidebarText.inset
        let maxW = max(0, settings.frame.minX - 12 - x)
        let th = title.intrinsicContentSize.height, sh = subtitle.intrinsicContentSize.height
        let top = (h - th - sh - 1) / 2
        title.frame = NSRect(x: x, y: top, width: maxW, height: th)
        subtitle.frame = NSRect(x: x, y: top + th + 1, width: maxW, height: sh)
        // The click target over "here".
        let font = NSFont.systemFont(ofSize: 12)
        let lead = ceil((Self.lead as NSString).size(withAttributes: [.font: font]).width)
        let here = ceil((Self.here as NSString).size(withAttributes: [.font: font]).width)
        link.frame = NSRect(x: x + SidebarText.inset + lead - 1, y: subtitle.frame.minY, width: here + 2, height: sh)
    }
}

/// The click target over the subtitle's "here": it opens Cra's privacy page.
private final class NoticeLinkLabel: NSView {
    var onClick: () -> Void = {}

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { "here" }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}

/// The banner's buttons: the space's focus colour over black, a 1 pt outline, 5 pt corners, 13 pt white.
private final class NoticeButton: NSView {
    var onClick: () -> Void = {}
    private let label = NSTextField.sidebarLabel(size: 13, weight: .medium)

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        label.stringValue = title
        label.textColor = NSColor(srgbRed: 235 / 255, green: 235 / 255, blue: 239 / 255, alpha: 1)
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(fill: NSColor, outline: NSColor) {
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = outline.cgColor
    }

    override func layout() {
        super.layout()
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }

    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label.stringValue }
    override func accessibilityPerformPress() -> Bool {
        onClick()
        return true
    }
}

/// The command bar's rows, top down, clipped to the ones in view (#805).
private final class CommandBarList: NSView {
    override var isFlipped: Bool { true }
}
