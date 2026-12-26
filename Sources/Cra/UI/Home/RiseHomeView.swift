import AppKit
import QuartzCore

/// The home page (Rise): a tall search surface a little above the middle, its field on top and a row of buttons under
/// it, the suggestions growing it downward, and the sites visited most as small cards in a row under it. The Cra mark's
/// four segments rise from behind the bar one after another, the cards follow one by one, and a light runs round the
/// bar once while a faint column of the space's colour climbs the page, the first time the page shows in a tab.
final class RiseHomeView: HomeDesignView {
    private let powerUp = HomePowerUp()
    private let markClip = HomeMarkClip()
    private let mark = HomeSegmentsMark()
    private let shadowA = NSView()
    private let shadowB = NSView()
    private let bar = HomeFlippedView()
    private let border = HomeBorderView()
    /// The line under the field row, inset from the bar's sides, as Arc's command bar draws it.
    private let divider = NSView()
    private let glyph = NSImageView()
    private let placeholderLabel = NSTextField(labelWithString: "")
    private let target = HomeSearchTarget()
    /// The bar's buttons are Cra's own (DialogButton, HomeDialogButton) in the bar's colours.
    private let chip = HomeDialogButton(.chip)
    /// The ⌘T bar's scoped search, in the page's look: the scope's pill before the field after Tab, and "Search YouTube"
    /// with a tab key cap at the field's end while Tab offers it; the (i) of the search-suggestions notice (#314).
    private let scopePill = NSView()
    private let scopePillLabel = NSTextField(labelWithString: "")
    private let scopeHint = NSTextField(labelWithString: "")
    private let scopeKey = HomeKeycap()
    private let scopeOr = NSTextField(labelWithString: CommandBarScopeHint.connector)
    private let scopeSpaceKey = HomeKeycap()
    private let infoBadge = CommandBarBadge()
    private let mic = RiseCapsule()
    private let go = HomeDialogButton(.go)
    private var listView: HomeSuggestionList?
    private var rows = 0
    private var tiles: [RiseSiteTile] = []
    /// The cards have stepped back behind the search's rows.
    private var sitesBack = false
    /// A card being dragged along the row: where it was grabbed, the row's slots and cards as the drag began, and the
    /// slot it would land in now.
    private struct DragState {
        let tile: RiseSiteTile
        let grab: CGSize
        let slots: [NSRect]
        let row: [RiseSiteTile]
        var landing: Int
    }
    private var drag: DragState?

    // The extras (CraCore HomeExtra), each shown when switched on and it has something to show.
    private var extras = HomeExtrasData()
    private let greetingLabel = NSTextField(labelWithString: "")
    private let spaceLabel = NSTextField(labelWithString: "")
    /// What's New after an update: one line under the search (CraCore HomeWhatsNew).
    private let whatsNewLine = HomeNoteLine()
    /// At the page's foot while another browser opens the Mac's links (CraCore HomeDefaultBrowser).
    private let defaultBar = HomeDefaultBar()
    /// At the page's bottom right: the space's theme editor (Edit Theme…), opening over it.
    private let themeButton = RiseCapsule()
    private let tipLabel = HomeTipView()
    /// False while the search's rows cover the extras under the sites: clicks go past them.
    private var extrasReachable = true
    /// The widgets under the sites, in the order they fill the grid: what's happening now first.
    private var underSites: [NSView] { [whatsNewLine] }
    /// Every extra the intro brings in and the search's rows push back.
    private var extraViews: [NSView] {
        underSites + [greetingLabel, spaceLabel, tipLabel, defaultBar, themeButton]
    }

    /// The space's colour the light and the selected row take.
    private var power: NSColor {
        // The space's colour, kept bright enough to read as a colour on the bar (a navy space would be a grey).
        Self.vivid(palette.first ?? NSColor(srgbRed: 0.71, green: 0.33, blue: 0.42, alpha: 1))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        HomePowerUp.prepare()
        markClip.wantsLayer = true
        markClip.layer?.masksToBounds = true
        markClip.addSubview(mark)
        addSubview(markClip)
        mark.onMenu = { [weak self] in self?.pageMenu() }
        installExtras()
        mark.onClick = { [weak self] in self?.appear(first: true) }
        for s in [shadowA, shadowB] {
            s.wantsLayer = true
            s.layer?.cornerRadius = RiseLayout.barRadius
            s.layer?.cornerCurve = .continuous
            s.layer?.shadowColor = NSColor.black.cgColor
            addSubview(s)
        }
        // One soft shadow under the bar (ikoshura's look: 0 6 20 at 16 %).
        shadowA.layer?.shadowOpacity = 0.16
        shadowA.layer?.shadowRadius = 10
        shadowA.layer?.shadowOffset = CGSize(width: 0, height: -6)
        shadowB.layer?.shadowOpacity = 0
        bar.wantsLayer = true
        bar.layer?.cornerRadius = RiseLayout.barRadius
        bar.layer?.cornerCurve = .continuous
        bar.layer?.masksToBounds = true
        addSubview(bar)
        divider.wantsLayer = true
        bar.addSubview(divider)
        target.onClick = { [weak self] in self?.host?.designSearch() }
        target.setAccessibilityRole(.button)
        target.setAccessibilityLabel(L10n.tr("Search or enter address"))
        bar.addSubview(target)
        // Arc's short-handled glass, as the ⌘T bar's (#1400, #1441), at the size setGlyph draws it.
        glyph.image = SidebarSymbols.addressImage("magnifyingglass", size: 15)
        glyph.imageScaling = .scaleNone
        bar.addSubview(glyph)
        placeholderLabel.font = .systemFont(ofSize: 17, weight: .medium)
        placeholderLabel.stringValue = L10n.tr("Search or enter address")
        placeholderLabel.lineBreakMode = .byTruncatingTail
        bar.addSubview(placeholderLabel)
        scopePill.wantsLayer = true
        scopePill.layer?.cornerCurve = .continuous
        scopePill.layer?.cornerRadius = 11.5
        scopePillLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        scopePillLabel.textColor = .white
        scopePill.addSubview(scopePillLabel)
        scopeHint.font = .systemFont(ofSize: 13, weight: .semibold)
        scopeKey.text = CommandBarScopeHint.tabKey
        scopeOr.font = .systemFont(ofSize: 13, weight: .semibold)
        scopeSpaceKey.text = CommandBarScopeHint.spaceKey
        infoBadge.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        infoBadge.imageScaling = .scaleNone
        infoBadge.onPress = { [weak self] in self?.search?.controller.showNotice() }
        for v in [scopePill, scopeHint, scopeKey, scopeOr, scopeSpaceKey, infoBadge] as [NSView] {
            v.isHidden = true
            bar.addSubview(v)
        }
        chip.title = L10n.tr("Open a tab or file")
        chip.onPress = { [weak self] in self?.chipMenu() }
        bar.addSubview(chip)
        mic.kind = .mic
        mic.symbol = "mic"
        mic.toolTip = L10n.tr("Dictate")
        mic.onPress = { [weak self] in self?.dictate() }
        bar.addSubview(mic)
        go.title = L10n.tr("Go")
        go.onPress = { [weak self] in self?.goPressed() }
        mic.squared = true
        bar.addSubview(go)
        border.wantsLayer = true
        border.layer?.cornerRadius = RiseLayout.barRadius
        border.layer?.cornerCurve = .continuous
        addSubview(border)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var searchFrame: NSRect { bar.frame }
    override var siteControls: [HomeSiteControl] { tiles }

    private var barHeight: CGFloat {
        let list = listView?.fullHeight ?? 0
        return RiseLayout.barHeight + (list == 0 ? 0 : list + RiseLayout.dividerGap)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        var f = RiseLayout.barFrame(cardWidth: w, cardHeight: h)
        f.size.height = barHeight
        // A short card: the bar keeps its whole height on screen.
        if f.maxY > h - 8 { f.origin.y = max(8, h - 8 - f.height) }
        bar.frame = f
        border.frame = f
        for s in [shadowA, shadowB] {
            s.frame = f
            s.layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: f.size), cornerWidth: RiseLayout.barRadius,
                                         cornerHeight: RiseLayout.barRadius, transform: nil)
        }
        // The mark: centred over the bar, cut by the bar's top, with room above and to the sides to come in from.
        let room = HomeMarkClip.room
        markClip.frame = NSRect(x: f.midX - room.width / 2, y: f.minY - room.height, width: room.width, height: room.height)
        markClip.isHidden = f.minY < RiseLayout.markAboveBar - 10
        mark.frame = markClip.bounds
        // Inside: 0.5 in, a 60 pt field row, the rows, a 43 pt row of buttons and 8 under it.
        let bw = f.width
        target.frame = NSRect(x: 0, y: 0, width: bw, height: 60.5)
        glyph.frame = NSRect(x: 0.5 + 18, y: 0.5 + (60 - 18) / 2, width: 18, height: 18)
        let th = ceil(placeholderLabel.intrinsicContentSize.height)
        var textX: CGFloat = 0.5 + 44 - 2
        var right = bw - 18
        let mid: CGFloat = 0.5 + 30
        placeholderLabel.frame = NSRect(x: textX, y: 0.5 + (60 - th) / 2, width: max(0, bw - textX - 18), height: th)
        // The ⌘T bar's row, in the page's look: the (i), then the offered scope's hint and key cap(s) at the end; the
        // scope's pill before the text.
        if !infoBadge.isHidden {
            infoBadge.frame = NSRect(x: right - 24, y: mid - 12, width: 24, height: 24)
            right = infoBadge.frame.minX - 10
        }
        if !scopeKey.isHidden {
            let hw = ceil(scopeHint.attributedStringValue.size().width) + 4, hh = ceil(scopeHint.intrinsicContentSize.height)
            let frames = CommandBarScopeHint.layout(
                rightEdge: right, midY: mid,
                hintSize: CGSize(width: hw, height: hh),
                tabKeycapSize: CGSize(width: scopeKey.fittingWidth, height: HomeKeycap.height),
                connectorSize: scopeSpaceKey.isHidden ? nil : CGSize(width: ceil(scopeOr.attributedStringValue.size().width) + 4,
                                                                     height: ceil(scopeOr.intrinsicContentSize.height)),
                spaceKeycapSize: scopeSpaceKey.isHidden ? nil : CGSize(width: scopeSpaceKey.fittingWidth, height: HomeKeycap.height),
                hintToKeycapGap: CommandBarScopeHint.homeHintToKeycapGap,
                leadingGap: CommandBarScopeHint.homeLeadingGap)
            scopeKey.frame = frames.tabKeycap
            if let connFrame = frames.connector, let spaceFrame = frames.spaceKeycap {
                scopeOr.frame = connFrame
                scopeSpaceKey.frame = spaceFrame
            }
            scopeHint.frame = frames.hint
            right = frames.fieldMaxX
        }
        if !scopePill.isHidden {
            let lw = ceil(scopePillLabel.attributedStringValue.size().width) + 4, lh = ceil(scopePillLabel.intrinsicContentSize.height)
            scopePill.frame = NSRect(x: textX + 2, y: mid - 11.5, width: lw + 17, height: 23)
            scopePillLabel.frame = NSRect(x: 8.5, y: (23 - lh) / 2, width: lw, height: lh)
            textX = scopePill.frame.maxX + 8
        }
        if let field = search?.field, field.superview === bar {
            let fh = ceil(field.intrinsicContentSize.height)
            field.frame = NSRect(x: textX, y: 0.5 + (60 - fh) / 2, width: max(0, right - textX), height: fh)
        }
        let px = 1 / (window?.backingScaleFactor ?? 2)
        divider.frame = NSRect(x: 16, y: 0.5 + 60 - px, width: max(0, bw - 32), height: px)
        listView?.frame = NSRect(x: 0.5, y: 0.5 + 60 + RiseLayout.dividerGap, width: bw - 1, height: listView?.fullHeight ?? 0)
        // The buttons' row: RiseLayout.dividerGap above it (at rest, under the divider; else under the rows), as much under it.
        let bh = HomeDialogButton.height
        let cy = f.height - 0.5 - RiseLayout.dividerGap - bh
        // What fits this bar (CraCore RiseLayout.buttonRow): on a narrow one the chip keeps its arrow and the mic goes, in
        // that order; a button that doesn't fit has no frame. Go keeps its own width, as a DialogButton does.
        chip.compact = false
        let full = chip.fittingWidth
        let fit = RiseLayout.buttonRow(barWidth: bw, chip: full, scopes: [], mic: 30, go: go.fittingWidth,
                                       goMinimum: 0, compactChip: HomeDialogButton.compactWidth)
        chip.compact = fit.chipCompact
        // On whole pixels, so their 1 pt edges are sharp on a 1x screen too (the insets are half points).
        func onPixels(_ r: NSRect) -> NSRect { bar.backingAlignedRect(r, options: .alignAllEdgesNearest) }
        chip.frame = onPixels(NSRect(x: RiseLayout.buttonInsets.left, y: cy, width: fit.chipCompact ? HomeDialogButton.compactWidth : full, height: bh))
        go.frame = onPixels(NSRect(x: bw - RiseLayout.buttonInsets.right - fit.goWidth, y: cy, width: fit.goWidth, height: bh))
        mic.frame = fit.mic ? onPixels(NSRect(x: go.frame.minX - 8 - 30, y: cy + (bh - 30) / 2, width: 30, height: 30)) : .zero
        // The sites: one row under the bar's resting bottom (CraCore RiseLayout), as many as fit.
        let sitesAt = RiseLayout.siteFrames(cardWidth: w, cardHeight: h, count: tiles.count)
        for (i, t) in tiles.enumerated() where drag == nil {
            t.isHidden = i >= sitesAt.count
            if i < sitesAt.count { t.frame = sitesAt[i] }
        }
        layoutExtras(bar: f, sitesAt: sitesAt)
        if powerUp.playing { powerUp.place(page: bounds, bar: restingBar) }
    }

    override func restyle() {
        appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        // Arc's command bar: a dark card a step under the page with a hairline rim, white on Light (ikoshura's look).
        bar.layer?.backgroundColor = (light ? NSColor.white : NSColor(white: 25 / 255, alpha: 1)).cgColor
        let px = 1 / (window?.backingScaleFactor ?? 2)
        let line = light ? NSColor(white: 0, alpha: 0.17) : NSColor(white: 1, alpha: 0.135)
        border.layer?.borderWidth = max(px, 1)
        border.layer?.borderColor = line.cgColor
        divider.layer?.backgroundColor = line.cgColor
        glyph.contentTintColor = light ? NSColor(white: 0, alpha: 0.5) : NSColor(white: 1, alpha: 0.5)
        placeholderLabel.textColor = light ? NSColor(white: 0, alpha: 0.4) : NSColor(white: 1, alpha: 0.53)
        if let text = search?.text.placeholderOverride?.string { setPlaceholder(text, force: true) }
        chip.light = light
        mic.light = light
        go.light = light
        listView?.selection = rowSelection
        mark.tint = power
        for t in tiles { t.light = light }
        restyleExtras()
        syncGo()
    }

    /// The selected row: a neutral grey, as the command bar's (ikoshura's look), not the space's colour.
    private var rowSelection: NSColor { light ? NSColor(white: 0, alpha: 0.09) : NSColor(white: 1, alpha: 0.14) }

    override func sitesChanged() {
        // Dropped into a new order, the cards are already where the sites now say: nothing to build again. A card edited
        // in place (its name or page, same host) is built again: its closures hold the site it was made with.
        if drag == nil, tiles.map(\.site) == Array(sites.prefix(FrequentSites.limit)), !tiles.isEmpty { return }
        // Changed under a drag (from another window): the drag ends with the cards it moved.
        drag = nil
        for t in tiles { t.removeFromSuperview() }
        tiles = sites.prefix(FrequentSites.limit).map { site in
            let t = makeControl({ RiseSiteTile(site: $0, icon: $1) }, site: site)
            t.light = light
            t.onDrag = { [weak self, weak t] phase, p in
                guard let self, let t else { return }
                self.dragTile(t, phase, p)
            }
            editable(t)
            // Under the bar, so its rows grow over the cards.
            addSubview(t, positioned: .below, relativeTo: shadowA)
            if sitesBack {
                t.alphaValue = 0
                t.clickable = false
            }
            return t
        }
        needsLayout = true
    }

    /// The cards sink a little and fade while the search shows rows (the bar grows down over them), and come back when
    /// it shows none; out of reach meanwhile.
    private func stepSitesBack(_ back: Bool) {
        guard back != sitesBack else { return }
        sitesBack = back
        for t in tiles {
            t.clickable = !back
            HomeAnim.fade(t, to: back ? 0 : 1, HomeMotion.smooth)
            HomeAnim.move(t, dy: back ? 12 : 0, HomeMotion.smooth)
        }
        // The extras under the sites go the same way; the greeting and the foot stay.
        for v in underSites where !v.isHidden {
            HomeAnim.fade(v, to: back ? 0 : 1, HomeMotion.smooth)
            HomeAnim.move(v, dy: back ? 12 : 0, HomeMotion.smooth)
        }
        extrasReachable = !back
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        restyle()
    }

    // MARK: Search

    override func searchBegan(_ search: HomeSearch) {
        super.searchBegan(search)
        search.setFont(size: 17, weight: .medium)
        // Ending in "…" on a narrow bar rather than cut through a letter.
        setPlaceholder(L10n.tr("Search or enter address"))
        bar.addSubview(search.field)
        let list = search.list
        list.style = .light(height: 36, pitch: 40, radius: 8, titleSize: 15)
        list.inset = 8
        list.animatesRows = false
        list.selection = rowSelection
        list.layer?.masksToBounds = false
        bar.addSubview(list)
        listView = list
        placeholderLabel.isHidden = true
        search.onRows = { [weak self] n in
            guard let self else { return }
            // The bar grows at once to fit, its top where it was, as the row of buttons moves down with it.
            self.rows = n
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
            self.stepSitesBack((self.listView?.fullHeight ?? 0) > 0)
            self.syncGo()
        }
        observeSelection(search)
        needsLayout = true
    }

    override func searchEnded() {
        search?.field.removeFromSuperview()
        listView?.removeFromSuperview()
        listView = nil
        rows = 0
        stepSitesBack(false)
        placeholderLabel.isHidden = false
        super.searchEnded()
        syncGo()
        needsLayout = true
    }

    /// The glyph and the Go button follow the selected row.
    private struct Picked: Equatable {
        var selected: Int, query: String, items: Int, scope: CommandBarScope?, offeredHint: CommandBarScopeHint?, preview: Bool, badge: Bool
    }

    private func observeSelection(_ s: HomeSearch) {
        // nil once this search is over, which ends the watch.
        observeChanges(of: { [weak self, weak s] () -> Picked? in
            guard let self, let s, self.search === s else { return nil }
            let c = s.controller
            return Picked(selected: c.selectedIndex, query: c.query, items: c.result.items.count, scope: c.scope, offeredHint: c.offeredScopeHint,
                          preview: c.previewText != nil, badge: c.showsNoticeBadge)
        }) { [weak self] picked in
            if picked != nil { self?.syncGo() }
        }
    }

    /// The field's grey text in the page's type; a scope's own ("Search YouTube…") while the search is scoped, as ⌘T's.
    private func setPlaceholder(_ text: String, force: Bool = false) {
        guard let search, force || search.text.placeholderOverride?.string != text else { return }
        // Ending in "…" on a narrow bar rather than cut through a letter.
        let tail = NSMutableParagraphStyle()
        tail.lineBreakMode = .byTruncatingTail
        search.text.placeholderOverride = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: light ? NSColor(white: 0, alpha: 0.4) : NSColor(white: 1, alpha: 0.53),
            .paragraphStyle: tail,
        ])
    }

    private func syncGo() {
        setPlaceholder(search?.controller.scope == nil ? L10n.tr("Search or enter address") : search?.controller.placeholder ?? "")
        guard let c = search?.controller, c.isOpen else {
            go.title = L10n.tr("Go")
            go.enabled = false
            setGlyph(.symbol("magnifyingglass"))
            for v in [scopePill, scopeHint, scopeKey, scopeOr, scopeSpaceKey, infoBadge] as [NSView] { v.isHidden = true }
            needsLayout = true
            return
        }
        let items = c.result.items
        let row = items.indices.contains(c.selectedIndex) ? items[c.selectedIndex] : nil
        if let row, case .search = row.kind, let host = row.url.flatMap({ URL(string: $0)?.host }) {
            go.title = FrequentSites.title(host: FrequentSites.hostKey("https://\(host)/") ?? host, frontPageTitle: nil)
        } else {
            go.title = L10n.tr("Go")
        }
        go.enabled = !c.query.trimmingCharacters(in: .whitespaces).isEmpty || c.selectedIndex > 0
        // The glyph before the text, by the ⌘T bar's rule (CommandBarGlyph): the row Return runs says what it does.
        let previewing = c.previewText != nil && items.indices.contains(c.selectedIndex)
        let shown = previewing ? row : items.first
        let typed = c.query.trimmingCharacters(in: .whitespaces)
        setGlyph(CommandBarGlyph.resolve(editingURL: false, untouched: !previewing && typed.isEmpty, scoped: c.scope != nil && c.scope != .actions,
                                         pageFaviconKey: nil, row: shown.map { ($0.faviconKey, $0.symbol) },
                                         hasFavicon: { [weak self] in self?.host?.favicons.image(forKey: $0) != nil }))
        // Scoped search as the ⌘T bar shows it: the pill in the scope's colour (a site's, else the space's), the hint and
        // its key cap while Tab offers a scope (none for the actions Tab offers on the empty field), and the (i).
        let scope = c.scope
        scopePill.isHidden = scope == nil
        if let scope {
            let color: NSColor = if case .site(let site) = scope, let hex = site.color { NSColor(hex: hex) } else { power }
            scopePill.layer?.backgroundColor = color.cgColor
            scopePillLabel.stringValue = scope.name
        }
        let offered = c.offeredScopeHint
        scopeHint.isHidden = offered == nil
        scopeKey.isHidden = offered == nil
        let showsSpace = offered?.showsSpace == true
        scopeOr.isHidden = !showsSpace
        scopeSpaceKey.isHidden = !showsSpace
        if let offered {
            let hintColor = light ? NSColor(white: 0, alpha: 0.35) : NSColor(white: 1, alpha: 0.4)
            scopeHint.stringValue = offered.text
            scopeHint.textColor = hintColor
            scopeOr.textColor = hintColor
        }
        scopeKey.light = light
        scopeSpaceKey.light = light
        infoBadge.isHidden = !c.showsNoticeBadge
        infoBadge.contentTintColor = light ? NSColor(white: 0, alpha: 0.45) : NSColor(white: 1, alpha: 0.5)
        needsLayout = true
    }

    private func setGlyph(_ g: CommandBarGlyph) {
        if case .favicon(let key) = g, let favicon = host?.favicons.image(forKey: key) {
            let mark = light && FaviconMarks.isLightMark(favicon)
            glyph.image = mark ? FaviconMarks.template(of: favicon) : favicon
            glyph.imageScaling = .scaleProportionallyUpOrDown
            glyph.contentTintColor = mark ? NSColor(white: 0, alpha: 0.8) : nil
        } else {
            let name: String = if case .symbol(let n) = g { n } else { "globe" }
            glyph.image = SidebarSymbols.addressImage(name, size: 15)
            glyph.imageScaling = .scaleNone
            glyph.contentTintColor = light ? NSColor(white: 0, alpha: 0.5) : NSColor(white: 1, alpha: 0.5)
        }
    }

    /// cra://debug?homePageScope (scenario home-page): the pill, the offered hint and the (i) as the page shows them.
    var debugScope: String {
        "pill=\(scopePill.isHidden ? "-" : scopePillLabel.stringValue) hint=\(scopeHint.isHidden ? "-" : scopeHint.stringValue) "
            + "key=\(scopeKey.isHidden ? 0 : 1) badge=\(infoBadge.isHidden ? 0 : 1) placeholder=\(search?.text.placeholderOverride?.string ?? "-")"
    }

    /// cra://debug?homePageScroll=<points>: the list scrolled as the trackpad does; the first row in view after.
    func debugScroll(_ points: Int32) -> String {
        guard let list = listView else { return "no list" }
        return "first=\(list.debugScroll(deltaY: points))"
    }

    /// cra://debug?homePageRemove=<text>: that row's ✕.
    func debugRemove(_ text: String) -> NSView? { listView?.debugRemove(text) }

    private func goPressed() {
        guard let c = search?.controller, c.isOpen else { host?.designSearch(); return }
        guard go.enabled else { return }
        c.commit()
    }

    private func dictate() {
        if search == nil { host?.designSearch() }
        DispatchQueue.main.async { [weak self] in
            guard let field = self?.search?.field else { return }
            field.window?.makeFirstResponder(field)
            NSApp.sendAction(Selector(("startDictation:")), to: nil, from: field)
        }
    }

    private func chipMenu() {
        guard let host = host as? HomePageView else { return }
        let menu = NSMenu()
        let tabs = host.otherTabs().prefix(12)
        for t in tabs {
            let item = NSMenuItem(title: t.title, action: #selector(pickTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.id
            item.image = t.icon.map { i in
                let img = i.copy() as! NSImage
                img.size = NSSize(width: 16, height: 16)
                return img
            }
            menu.addItem(item)
        }
        if !tabs.isEmpty { menu.addItem(.separator()) }
        let file = NSMenuItem(title: L10n.tr("Open File…"), action: #selector(openFile), keyEquivalent: "")
        file.target = self
        file.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        menu.addItem(file)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: chip.bounds.height + 4), in: chip)
    }

    @objc private func pickTab(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        (host as? HomePageView)?.onSwitchTab?(id)
    }

    @objc private func openFile() { (host as? HomePageView)?.onOpenFile?() }

    // MARK: Intro

    override func appear(first: Bool) {
        gatherExtras()
        guard first, !HomeAnim.reduceMotion else {
            mark.rest()
            return
        }
        layoutSubtreeIfNeeded()
        // The mark waits behind the bar and rises from the light's first frame on screen, so neither has run ahead
        // while the window got the frame out (a new tab's first frame, a window opening at launch).
        powerUp.stop()
        mark.hide()
        // The cards wait out of sight too, and follow the mark one by one.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for t in tiles where !sitesBack { t.layer?.opacity = 0 }
        for v in extraViews where !(sitesBack && underSites.contains(v)) { v.wantsLayer = true; v.layer?.opacity = 0 }
        CATransaction.commit()
        let playIn: (CFTimeInterval?) -> Void = { [weak self] start in
            self?.mark.rise(at: start)
            self?.sitesIn(at: start)
            self?.extrasIn(at: start)
        }
        // The light takes the space's colours made vivid: a dark or muted space colour drawn at a tenth over the page would
        // dim it rather than light it.
        let played = powerUp.play(in: self, page: bounds, bar: restingBar, palette: palette.isEmpty ? [power] : palette.map(Self.vivid),
                                  dark: !light) { start in playIn(start) }
        if !played { playIn(nil) }
    }

    // MARK: The page's menu (right-click the page, or the corner button)

    /// What the page shows, a switch each, and Add Website… for the row of sites: off once it holds eight, and neither in an
    /// incognito or Blank Window, whose page shows no sites.
    private func pageMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for e in HomeExtra.allCases where !(e == .sites && extras.isPrivate) {
            let item = NSMenuItem(title: e.title, action: #selector(toggleExtra(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = e.rawValue
            item.state = extras.choices.shows(e) ? .on : .off
            menu.addItem(item)
            if e == .sites {
                let add = NSMenuItem(title: L10n.tr("Add Website…"), action: #selector(addWebsite), keyEquivalent: "")
                add.target = self
                add.indentationLevel = 1
                add.isEnabled = !rowIsFull
                menu.addItem(add)
                if extras.removedSites > 0 {
                    let back = NSMenuItem(title: L10n.tr("Show Removed Sites (\(extras.removedSites))"), action: #selector(showRemovedSites), keyEquivalent: "")
                    back.target = self
                    back.indentationLevel = 1
                    menu.addItem(back)
                }
                // #1920, not in Arc: this space's row apart from the others'.
                let own = NSMenuItem(title: L10n.tr("Sites for This Space Only"), action: #selector(toggleOwnSites), keyEquivalent: "")
                own.target = self
                own.indentationLevel = 1
                own.state = extras.ownSites ? .on : .off
                menu.addItem(own)
            }
        }
        return menu
    }

    @objc private func showRemovedSites() { host?.designExtra(.showRemovedSites) }

    @objc private func toggleOwnSites() { host?.designExtra(.ownSites) }

    /// Eight added: Add Website… is off (HomePageChoices.canAdd).
    private var rowIsFull: Bool { extras.choices.pinnedSites.count >= FrequentSites.limit }


    /// The corner button's menu: Edit Theme… and Background for the space, then the page's own (as a right-click shows it).
    private func cornerMenu() -> NSMenu {
        let menu = pageMenu()
        // An incognito or Blank Window's space has a theme of its own that isn't edited, and no background.
        if !extras.isPrivate {
            let theme = NSMenuItem(title: L10n.tr("Edit Theme…"), action: #selector(editThemeFromMenu), keyEquivalent: "")
            theme.target = self
            theme.image = NSImage(systemSymbolName: "paintbrush.pointed", accessibilityDescription: nil)
            menu.insertItem(theme, at: 0)
            let background = NSMenuItem(title: L10n.tr("Background"), action: nil, keyEquivalent: "")
            background.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
            background.submenu = backgroundMenu()
            menu.insertItem(background, at: 1)
            menu.insertItem(.separator(), at: 2)
        }
        return menu
    }

    /// Background ▸ (#1684): None, Cra's pictures and the wallpaper, the space's own picture when it has one, then Choose a
    /// Picture…; the one shown ticked.
    private func backgroundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = host?.designBackground()
        let ticked = current?.ticked ?? .none
        var kinds = HomeBackground.menuKinds
        if current?.hasPicture == true { kinds.append(.picture) }
        for kind in kinds {
            if kind == .sand || kind == .wallpaper { menu.addItem(.separator()) }
            let item = NSMenuItem(title: kind.title, action: #selector(pickBackground(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind.rawValue
            item.state = kind == ticked ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let choose = NSMenuItem(title: L10n.tr("Choose a Picture…"), action: #selector(chooseBackgroundPicture), keyEquivalent: "")
        choose.target = self
        menu.addItem(choose)
        return menu
    }

    @objc private func pickBackground(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let kind = HomeBackground.Kind(rawValue: raw) else { return }
        host?.designExtra(.background(kind))
    }

    @objc private func chooseBackgroundPicture() { host?.designExtra(.chooseBackgroundPicture) }

    /// The corner button's menu, opening over the button.
    private func customizeMenu() {
        let menu = cornerMenu()
        // Its bottom right on the button's top right: the button is flipped, so up is negative.
        menu.popUp(positioning: nil, at: NSPoint(x: themeButton.bounds.maxX - menu.size.width, y: -6 - menu.size.height), in: themeButton)
    }

    override func debugPressMenu(_ path: [String]) -> String {
        var menu = cornerMenu()
        for (i, title) in path.enumerated() {
            guard let index = menu.items.firstIndex(where: { $0.title.hasPrefix(title) }) else { return "missing \(path.joined(separator: "/"))" }
            if i == path.count - 1 {
                menu.performActionForItem(at: index)
                return "pressed"
            }
            guard let sub = menu.items[index].submenu else { return "no submenu \(title)" }
            menu = sub
        }
        return "missing"
    }

    @objc private func editThemeFromMenu() { host?.designExtra(.editTheme(themeButton)) }

    @objc private func toggleExtra(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let e = HomeExtra(rawValue: raw) else { return }
        host?.designExtra(.toggle(e))
    }

    /// Add Website…: a sheet on the window asking for the address; the site goes first in the row.
    @objc private func addWebsite() {
        siteSheet(title: L10n.tr("Add a Website"), detail: L10n.tr("It shows in the row of sites under the search."), button: L10n.tr("Add"), name: "", url: "") { [weak self] url, name in
            self?.host?.designExtra(.addWebsite(url: url, name: name))
        }
    }

    /// Add Website… and a card's Edit…: a sheet with the card's name and address; `done` gets them as typed.
    private func siteSheet(title: String, detail: String, button: String, name: String, url: String,
                           done: @escaping (_ url: String, _ name: String) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 60))
        let nameField = NSTextField(frame: NSRect(x: 64, y: 32, width: 236, height: 22))
        let urlField = NSTextField(frame: NSRect(x: 64, y: 2, width: 236, height: 22))
        nameField.placeholderString = L10n.tr("Optional")
        nameField.stringValue = name
        urlField.placeholderString = "example.com"
        urlField.stringValue = url
        for (label, field) in [(L10n.tr("Name"), nameField), (L10n.tr("URL"), urlField)] {
            let l = NSTextField(labelWithString: label)
            l.alignment = .right
            l.frame = NSRect(x: 0, y: field.frame.minY + 3, width: 56, height: 17)
            form.addSubview(l)
            form.addSubview(field)
        }
        nameField.nextKeyView = urlField
        urlField.nextKeyView = nameField
        alert.accessoryView = form
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.window.initialFirstResponder = url.isEmpty ? urlField : nameField
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            done(urlField.stringValue, nameField.stringValue)
        }
    }

    @objc private func playAgain() { appear(first: true) }

    /// Each card fades in and springs up into place from a little smaller and lower, RiseLayout.sitesDelay after `start`
    /// and HomeMotion.stagger after the one before.
    private func sitesIn(at start: CFTimeInterval?) {
        guard !sitesBack else { return }
        for (i, t) in tiles.enumerated() where !t.isHidden {
            let d = RiseLayout.sitesDelay + Double(i) * HomeMotion.stagger
            HomeAnim.fade(t, to: 1, HomeMotion.smooth, delay: d, from: 0, at: start)
            HomeAnim.move(t, HomeMotion.bouncy, delay: d, from: HomeAnim.offset(t, scale: 0.86, dy: 12), at: start)
        }
        // Those that didn't fit wait whole, so a wider window shows them (the page came in on a narrow one).
        for t in tiles where t.isHidden { t.layer?.opacity = 1 }
    }

    /// A card dragged along the row: it follows the pointer, lifted; the others slide apart to open the slot it would
    /// land in (CraCore HomeSites.dropIndex), and on release it settles there and the row's new order is kept.
    private func dragTile(_ t: RiseSiteTile, _ phase: HomeSiteControl.DragPhase, _ p: NSPoint) {
        switch phase {
        case .began:
            let shown = tiles.filter { !$0.isHidden }
            drag = DragState(tile: t, grab: CGSize(width: p.x - t.frame.minX, height: p.y - t.frame.minY),
                             slots: shown.map(\.frame), row: shown, landing: shown.firstIndex { $0 === t } ?? 0)
            t.layer?.zPosition = 10
            t.lift(true)
        case .moved:
            guard var d = drag else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            t.setFrameOrigin(NSPoint(x: p.x - d.grab.width, y: p.y - d.grab.height))
            CATransaction.commit()
            let to = HomeSites.dropIndex(x: t.frame.midX, slots: d.slots)
            guard to != d.landing else { return }
            d.landing = to
            drag = d
            slideRow(around: d)
        case .ended:
            guard let d = drag else { return }
            let from = d.row.firstIndex { $0 === t } ?? 0
            let row = HomeSites.moving(d.row, from: from, to: d.landing)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.32
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                ctx.allowsImplicitAnimation = true
                t.animator().setFrameOrigin(d.slots[d.landing].origin)
            }, completionHandler: { [weak t] in
                MainActor.assumeIsolated { t?.layer?.zPosition = 0 }
            })
            t.lift(false)
            tiles = row + tiles.filter { $0.isHidden }
            drag = nil
            if from != d.landing { host?.designExtra(.reorder(tiles.map(\.site.host))) }
        }
    }

    /// The other cards to their slots with the dragged one's slot left open where it would land.
    private func slideRow(around d: DragState) {
        let from = d.row.firstIndex { $0 === d.tile } ?? 0
        let row = HomeSites.moving(d.row, from: from, to: d.landing)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            ctx.allowsImplicitAnimation = true
            for (i, other) in row.enumerated() where other !== d.tile {
                other.animator().setFrameOrigin(d.slots[i].origin)
            }
        }
    }

    /// The extras after the cards, top to bottom (the greeting first); those under the sites stay back while the
    /// search shows rows.
    private func extrasIn(at start: CFTimeInterval?) {
        let shown = extraViews.filter { !$0.isHidden && !(sitesBack && underSites.contains($0)) }.sorted { $0.frame.minY < $1.frame.minY }
        let after = RiseLayout.sitesDelay + Double(tiles.count) * HomeMotion.stagger + 0.05
        for (i, v) in shown.enumerated() {
            let d = after + Double(i) * 0.05
            HomeAnim.fade(v, to: 1, HomeMotion.smooth, delay: d, from: 0, at: start)
            HomeAnim.move(v, HomeMotion.smooth, delay: d, from: HomeAnim.offset(v, dy: 8), at: start)
        }
        for v in extraViews where v.isHidden { v.layer?.opacity = 1 }
    }

    override func paletteChanged() { restyle() }

    override func extrasChanged() {
        for t in tiles { editable(t) }
        gatherExtras()
    }

    /// The × on hover and the card's menu: Edit…, Move Left and Right, Remove, Add Website….
    private func editable(_ t: RiseSiteTile) {
        let site = t.site
        // Every card is one that was added (HomeSites.row), so none has Pin or its badge.
        t.editable = true
        t.pinned = false
        t.onPin = nil
        t.onHide = { [weak self] in self?.host?.designExtra(.removeSite(site)) }
        t.onEdit = { [weak self] in
            self?.siteSheet(title: L10n.tr("Edit “\(site.title)”"), detail: L10n.tr("The card opens this address."), button: L10n.tr("Save"), name: site.title,
                            url: site.url) { url, name in self?.host?.designExtra(.editSite(site, url: url, name: name)) }
        }
        t.onMove = { [weak self] step in self?.host?.designExtra(.moveSite(site.host, step)) }
        t.canMove = { [weak self] in
            let row = self?.tiles.filter { !$0.isHidden }.map(\.site.host) ?? []
            guard let at = row.firstIndex(of: site.host) else { return (false, false) }
            return (at > 0, at < row.count - 1)
        }
        t.onAddWebsite = rowIsFull ? nil : { [weak self] in self?.addWebsite() }
    }

    /// cra://debug?homePageSiteMenu=<host>/<item>: that card's menu item pressed.
    func debugPressSiteMenu(host: String, item: String) -> String {
        guard let t = tiles.first(where: { $0.site.host == host && !$0.isHidden }) else { return "no card \(host)" }
        editable(t)
        return t.debugPress(item)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { powerUp.stop() }
    }

    /// The bar at its resting height, which the light runs round however many rows it shows.
    private var restingBar: CGRect {
        var f = bar.frame
        f.size.height = RiseLayout.barHeight
        return f
    }

    /// Where What's New shows (scenario home-page): under (the search and the sites), elsewhere, or 0 for nowhere.
    private var whatsNewArea: String {
        guard !whatsNewLine.isHidden, whatsNewLine.frame.width > 0 else { return "0" }
        return whatsNewLine.frame.minY >= bar.frame.maxY ? "under" : "elsewhere"
    }

    override var debugExtra: [String: Any] {
        // The cards laid out, how many of them can't be seen (opacity 0 at rest), and how far the row's middle is from
        // the bar's.
        let shown = tiles.filter { !$0.isHidden }
        let faded = shown.filter { ($0.layer?.opacity ?? 1) < 0.5 && $0.layer?.animationKeys()?.isEmpty != false }.count
        let row = shown.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        let offset = row.isNull ? 0 : Int((row.midX - bar.frame.midX).rounded())
        return ["rows": rows, "go": go.title, "goEnabled": go.enabled, "cardsShown": shown.count, "cardsFaded": faded,
                "cardsOffset": offset, "defaultBar": defaultBar.isHidden ? "none" : { if case .trialEnded = extras.defaultBar { return "trialEnded" }; return "ask" }(),
                "greeting": greetingLabel.isHidden ? 0 : 1, "tip": tipLabel.isHidden ? 0 : 1, "tipText": extras.tip?.text ?? "-",
                "whatsNew": whatsNewArea, "markWidth": Int(mark.width),
                "extrasOn": HomeExtra.allCases.filter(extras.choices.shows).map(\.rawValue).joined(separator: ",")]
    }
}

/// Rise's buttons: the "Open a tab or file" chip, the dictation mic and the Go button. Colours change at once, as the
/// reference's do; the press dips the button on the press spring.
final class RiseCapsule: NSView {
    enum Kind { case chip, mic, go }
    var kind: Kind = .chip { didSet { restyle() } }
    var title = "" { didSet { label.stringValue = title; needsLayout = true; superview?.needsLayout = true } }
    var symbol = "" { didSet { glyph.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(symbolConfig) } }
    var enabled = true { didSet { if enabled != oldValue { restyle() } } }
    var light = true { didSet { restyle() } }
    /// Filled, with a rim, rather than outlined (HomeContrast.raised); the mic a disc.
    var raised = false { didSet { if raised != oldValue { restyle() } } }
    /// One of the search bar's buttons: 8 pt corners, as rows and buttons inside Cra's 12 pt panels have them (menus, the
    /// sidebar's header). The Default Browser bar's buttons and the corner button keep their round ends.
    var squared = false { didSet { if squared != oldValue { needsLayout = true } } }
    /// A chip on a narrow bar: its symbol alone in a round button, its title as its tooltip (RiseLayout.buttonRow).
    var compact = false {
        didSet {
            guard compact != oldValue else { return }
            label.isHidden = compact
            toolTip = compact ? title : nil
            needsLayout = true
        }
    }
    var onPress: (() -> Void)?
    /// The title's size, for a button smaller than the bar's (the Default Browser bar's, 13 pt); nil for the bar's own.
    var textSize: CGFloat? { didSet { restyle() } }
    /// A chip or Go without a symbol: the title alone, centred.
    private var textOnly: Bool { symbol.isEmpty }
    private let label = NSTextField(labelWithString: "")
    private let glyph = NSImageView()
    private var hovered = false { didSet { if hovered != oldValue { restyle() } } }
    private var pressed = false { didSet { if pressed != oldValue { restyle() } } }

    private var symbolConfig: NSImage.SymbolConfiguration {
        switch kind {
        case .chip: return .init(pointSize: 10, weight: .medium)
        case .mic: return .init(pointSize: 14, weight: .regular)
        case .go: return .init(pointSize: 11, weight: .medium)
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    var fittingWidth: CGFloat {
        let lw = ceil(label.attributedStringValue.size().width)
        if textOnly && kind != .mic { return 14 + lw + 14 }
        switch kind {
        case .chip: return 9 + 14 + 5 + lw + 12
        case .mic: return 30
        case .go: return 16 + lw + 6 + 14 + 16
        }
    }

    private func restyle() {
        let ink = light ? NSColor.black : NSColor.white
        layer?.borderWidth = 0
        switch kind {
        case .chip:
            label.font = .systemFont(ofSize: textSize ?? 13)
            label.textColor = ink.withAlphaComponent(raised ? 0.78 : 0.6)
            glyph.contentTintColor = ink.withAlphaComponent(raised ? 0.7 : 0.6)
            layer?.borderWidth = 1
            if raised {
                layer?.borderColor = ink.withAlphaComponent(light ? 0.08 : 0.1).cgColor
                layer?.backgroundColor = Self.raisedFill(ink, light: light, hovered: hovered, pressed: pressed).cgColor
            } else {
                layer?.borderColor = ink.withAlphaComponent(light ? 0.12 : 0.15).cgColor
                layer?.backgroundColor = (pressed ? ink.withAlphaComponent(light ? 0.10 : 0.18) : hovered ? ink.withAlphaComponent(0.07) : .clear).cgColor
            }
        case .mic where raised:
            glyph.contentTintColor = ink.withAlphaComponent(light ? 0.6 : 0.7)
            layer?.borderWidth = 1
            layer?.borderColor = ink.withAlphaComponent(light ? 0.08 : 0.1).cgColor
            layer?.backgroundColor = Self.raisedFill(ink, light: light, hovered: hovered, pressed: pressed).cgColor
        case .mic:
            glyph.contentTintColor = light ? NSColor(white: 0, alpha: 0.48) : NSColor(white: 1, alpha: 0.35)
            let fill: NSColor = pressed ? ink.withAlphaComponent(light ? 0.10 : 0.18) : hovered ? ink.withAlphaComponent(light ? 0.06 : 0.10) : .clear
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = hovered || pressed ? 0.05 : 0.2
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.45, 0.94)
                ctx.allowsImplicitAnimation = true
                layer?.backgroundColor = fill.cgColor
            }
        case .go:
            label.font = .systemFont(ofSize: textSize ?? 15, weight: .semibold)
            if enabled {
                // Dia's grey on both appearances: #4C4C4C on light, #D5D5D5 on dark.
                let fill = light ? NSColor(srgbRed: 76 / 255, green: 76 / 255, blue: 76 / 255, alpha: 1) : NSColor(srgbRed: 213 / 255, green: 213 / 255, blue: 213 / 255, alpha: 1)
                let on = light ? NSColor.white : NSColor.black
                layer?.backgroundColor = fill.cgColor
                label.textColor = on
                glyph.contentTintColor = on.withAlphaComponent(0.6)
                alphaValue = pressed ? 0.78 : hovered ? 0.9 : 1
            } else {
                layer?.backgroundColor = ink.withAlphaComponent(raised ? (light ? 0.05 : 0.15) : (light ? 0.06 : 0.08)).cgColor
                layer?.borderWidth = raised ? 1 : 0
                layer?.borderColor = ink.withAlphaComponent(light ? 0.08 : 0.1).cgColor
                let quiet = raised ? ink.withAlphaComponent(light ? 0.4 : 0.45)
                    : light ? NSColor(white: 0, alpha: 0.48) : NSColor(white: 1, alpha: 0.35)
                label.textColor = quiet
                glyph.contentTintColor = quiet
                alphaValue = 1
            }
        }
        needsLayout = true
    }

    /// A raised button's fill: a step lighter than the bar in the dark, a touch darker in the light.
    private static func raisedFill(_ ink: NSColor, light: Bool, hovered: Bool, pressed: Bool) -> NSColor {
        ink.withAlphaComponent((light ? 0.05 : 0.15) + (hovered ? 0.04 : 0) + (pressed ? 0.05 : 0))
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = squared ? RiseLayout.buttonRadius : kind == .mic && !raised ? 7 : bounds.height / 2
        let h = bounds.height
        let lh = ceil(label.intrinsicContentSize.height)
        let lw = ceil(label.attributedStringValue.size().width) + 4
        if textOnly && kind != .mic {
            label.frame = NSRect(x: (bounds.width - lw) / 2, y: (h - lh) / 2, width: lw, height: lh)
            return
        }
        switch kind {
        case .chip where compact:
            glyph.frame = NSRect(x: (bounds.width - 14) / 2, y: (h - 14) / 2, width: 14, height: 14)
        case .chip:
            glyph.frame = NSRect(x: 9, y: (h - 14) / 2, width: 14, height: 14)
            label.frame = NSRect(x: 9 + 14 + 5 - 2, y: (h - lh) / 2, width: lw, height: lh)
        case .mic:
            glyph.frame = bounds
            label.isHidden = true
        case .go:
            let total = lw - 4 + 6 + 14
            let x = (bounds.width - total) / 2
            label.frame = NSRect(x: x - 2, y: (h - lh) / 2, width: lw, height: lh)
            glyph.frame = NSRect(x: x + lw - 4 + 6, y: (h - 14) / 2, width: 14, height: 14)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false; pressed = false }
    override func mouseDown(with event: NSEvent) {
        guard kind != .go || enabled else { return }
        pressed = true
        // The chip's menu opens on the press, as a pop-up button's does.
        if kind == .chip { onPress?(); pressed = false; hovered = false }
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
    override func accessibilityLabel() -> String? { kind == .mic ? L10n.tr("Dictate") : title }
}

/// The bar's edge, drawn over all of it: every click goes through to what is under it. As a plain view it was the one hit
/// all over the bar, and the ✕ on a suggestion never got its click (#2812).
final class HomeBorderView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The mark's clip: its bottom is the bar's top, and it lets every click but the mark's through to the page.
final class HomeMarkClip: NSView {
    override var isFlipped: Bool { true }
    /// Room for the mark to come in from above and the sides.
    static let room = CGSize(width: 360, height: RiseLayout.markAboveBar + 140)

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// The Cra mark (brand/cra-segments.svg) as four layers, one per segment, in tones of the space's colour. It rests on
/// the bar, its foot clipped by the bar's top, and spins in: its segments swing round the circle's centre into place,
/// one after another (Victor's pick, 10 Dec 2026). A click plays it again.
final class HomeSegmentsMark: NSView {
    /// The space's colour, which the segments are drawn in tones of (HomeMark.tones).
    var tint: NSColor = .systemBlue { didSet { paint() } }
    /// How wide the mark is drawn.
    var width: CGFloat = HomeMark.width { didSet { if width != oldValue { needsLayout = true } } }
    var onMenu: (() -> NSMenu?)?
    var onClick: (() -> Void)?

    /// Moves, fades and scales the whole mark, about its foot.
    private let body = CALayer()
    private var layersBySegment: [CAShapeLayer] = []
    /// Where the mark shows at rest, for clicks.
    private var restRect = CGRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(body)
        for _ in HomeMark.segments {
            let s = CAShapeLayer()
            s.fillColor = nil
            s.lineWidth = 12
            s.lineCap = .round
            // The higher a segment, the further back, as the brand file stacks them.
            body.insertSublayer(s, at: 0)
            layersBySegment.append(s)
        }
        for l in [body] as [CALayer] + layersBySegment { l.actions = ["position": NSNull(), "bounds": NSNull()] }
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func paint() {
        let c = tint.usingColorSpace(.sRGB) ?? .systemBlue
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        for (s, t) in zip(layersBySegment, HomeMark.tones(hue: h, saturation: sat, brightness: b)) {
            s.strokeColor = NSColor(hue: t.hue, saturation: t.saturation, brightness: t.brightness, alpha: 1).cgColor
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The mark at 64 pt drawn `width` wide, the foot of its stroke (the circle's bottom, 32 + 18 + 6 on the canvas)
        // 8 pt above the clip's bottom, the bar's top.
        let scale = width / 64
        let side = 64 * scale
        let ox = (bounds.width - side) / 2 + 4 * scale
        let oy: CGFloat = bounds.height - HomeMark.gapToBar - 56 * scale
        let foot = CGPoint(x: bounds.midX, y: bounds.height)
        // The segments are sublayers of this flipped view's layer, which AppKit keeps counting y down like the view.
        let down = isFlipped
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / max(1, bounds.width), y: (down ? p.y : bounds.height - p.y) / max(1, bounds.height)) }
        body.anchorPoint = unit(foot)
        body.frame = bounds
        func pt(_ p: CGPoint) -> CGPoint {
            let y = oy + p.y * scale
            return CGPoint(x: ox + p.x * scale, y: down ? y : bounds.height - y)
        }
        let centre = CGPoint(x: ox + 32 * scale, y: oy + 32 * scale)
        for (i, (s, seg)) in zip(layersBySegment, HomeMark.segments).enumerated() {
            // Each turns about the circle's centre as it spins in.
            s.anchorPoint = unit(centre)
            s.frame = bounds
            let p = CGMutablePath()
            let c = pt(HomeMark.center(from: seg.from, to: seg.to))
            let a0 = atan2(pt(seg.from).y - c.y, pt(seg.from).x - c.x)
            let a1 = atan2(pt(seg.to).y - c.y, pt(seg.to).x - c.x)
            // The SVG's sweep 0 turns anticlockwise on screen: in a y-down layer that is the angle growing less.
            p.addArc(center: c, radius: HomeMark.radius * scale, startAngle: a0, endAngle: a1, clockwise: down)
            s.path = p
            s.lineWidth = HomeMark.stroke * scale
        }
        restRect = CGRect(x: ox + 8 * scale, y: oy + 8 * scale, width: 48 * scale, height: 48 * scale)
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        restRect.contains(convert(point, from: superview)) ? self : nil
    }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick?() }

    // MARK: Coming in

    private enum Curve {
        case spring(HomeMotion.Spring)
        /// A set time on a timing curve.
        case ease(Double, CAMediaTimingFunctionName)
    }

    /// One property of one layer going from where it waits to where it rests.
    private struct Step {
        let layer: CALayer
        let key: String
        let from: Any
        let to: Any
        let curve: Curve
        let delay: Double
    }

    private static let identity = NSValue(caTransform3D: CATransform3DIdentity)
    private func moved(_ dx: CGFloat, _ dy: CGFloat) -> NSValue {
        NSValue(caTransform3D: CATransform3DMakeTranslation(dx, isFlipped ? dy : -dy, 0))
    }

    /// The spin as steps, +y down the screen. Everything at rest has no transform and full opacity. The top segment
    /// starts furthest round, so they fan in and close the C one after another, anticlockwise on screen.
    private func plan() -> [Step] {
        let swing = HomeMotion.Spring(response: 0.6, dampingFraction: 0.78)
        let turn: Double = isFlipped ? 1 : -1
        return layersBySegment.enumerated().flatMap { i, l in
            [Step(layer: l, key: "transform.rotation.z", from: turn * (1.4 + Double(i) * 0.45), to: 0, curve: .spring(swing),
                  delay: 0.05 + Double(i) * 0.03),
             Step(layer: l, key: "opacity", from: Float(0), to: Float(1), curve: .ease(0.22, .easeOut), delay: 0.05 + Double(i) * 0.03)]
        }
    }

    /// Every layer back at rest, with nothing running.
    private func resetAll() {
        for l in [body] + layersBySegment {
            l.removeAllAnimations()
            l.transform = CATransform3DIdentity
            l.opacity = 1
        }
    }

    /// At rest: where the intro ends.
    func rest() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resetAll()
        CATransaction.commit()
    }

    /// The mark where the intro starts, until `rise(at:)`.
    func hide() {
        layoutSubtreeIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resetAll()
        for s in plan() { s.layer.setValue(s.from, forKeyPath: s.key) }
        CATransaction.commit()
    }

    /// The intro, its delays counted from `start` (CACurrentMediaTime's clock: the light's first frame) or from now.
    func rise(at start: CFTimeInterval? = nil) {
        layoutSubtreeIfNeeded()
        guard !HomeAnim.reduceMotion else { return rest() }
        for s in plan() {
            switch s.curve {
            case .spring(let spring):
                HomeAnim.spring(s.layer, s.key, to: s.to, from: s.from, spring, delay: s.delay, at: start)
            case .ease(let duration, let timing):
                let a = CABasicAnimation(keyPath: s.key)
                a.fromValue = s.from
                a.toValue = s.to
                a.duration = duration
                a.timingFunction = CAMediaTimingFunction(name: timing)
                run(a, on: s, at: start)
            }
        }
    }

    private func run(_ a: CAAnimation, on s: Step, at start: CFTimeInterval?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.layer.setValue(s.to, forKeyPath: s.key)
        CATransaction.commit()
        a.beginTime = s.layer.convertTime(start ?? CACurrentMediaTime(), from: nil) + s.delay
        a.fillMode = .backwards
        s.layer.add(a, forKey: s.key)
    }
}

/// A site on the home page: its icon on a rounded square that lifts and deepens under the pointer, its name under it.
final class RiseSiteTile: HomeSiteControl, HomeIconRefreshing {
    var light = true { didSet { stateChanged() } }
    /// Editable Site Cards: a × on hover hides it, and a pinned one wears a pin.
    var editable = false { didSet { stateChanged() } }
    override var pinned: Bool { didSet { stateChanged() } }
    private let remove = NSButton()
    private let pin = NSImageView()
    private let square = NSView()
    private let icon: HomeSiteIcon
    private let title = NSTextField(labelWithString: "")

    init(site: FrequentSites.Site, icon image: NSImage?) {
        icon = HomeSiteIcon(site: site, icon: image)
        super.init(site: site)
        square.wantsLayer = true
        square.layer?.cornerRadius = 15
        square.layer?.cornerCurve = .continuous
        square.layer?.shadowColor = NSColor.black.cgColor
        square.layer?.shadowOffset = CGSize(width: 0, height: -3)
        square.layer?.shadowRadius = 8
        square.layer?.shadowOpacity = 0
        addSubview(square)
        icon.letterSize = 20
        square.addSubview(icon)
        title.font = .systemFont(ofSize: 11.5, weight: .medium)
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        title.stringValue = site.title
        addSubview(title)
        pressTarget = square
        hoverLift = 3
        remove.isBordered = false
        remove.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L10n.tr("Hide"))?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        remove.target = self
        remove.action = #selector(removePressed)
        remove.toolTip = L10n.tr("Hide")
        addSubview(remove)
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: L10n.tr("Pinned"))?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        pin.imageScaling = .scaleNone
        addSubview(pin)
        stateChanged()
    }

    @objc private func removePressed() { onHide?() }

    required init?(coder: NSCoder) { fatalError() }

    func refreshIcon(_ image: NSImage?) { icon.icon = image }

    override func layout() {
        super.layout()
        let s: CGFloat = 58, i: CGFloat = 28
        square.frame = NSRect(x: (bounds.width - s) / 2, y: 4, width: s, height: s)
        square.layer?.shadowPath = CGPath(roundedRect: square.bounds, cornerWidth: 15, cornerHeight: 15, transform: nil)
        icon.frame = NSRect(x: (s - i) / 2, y: (s - i) / 2, width: i, height: i)
        let th = ceil(title.intrinsicContentSize.height)
        title.frame = NSRect(x: 0, y: square.frame.maxY + 8, width: bounds.width, height: th)
        // On the square's top right corner where it rests lifted.
        remove.frame = NSRect(x: square.frame.maxX - 13, y: max(0, square.frame.minY - 7 - hoverLift), width: 20, height: 20)
        pin.frame = NSRect(x: square.frame.maxX - 14, y: square.frame.maxY - 14, width: 12, height: 12)
    }

    override func stateChanged() {
        let ink: NSColor = light ? .black : .white
        let base: CGFloat = light ? 0.045 : 0.08
        let up = hovered || lifted
        let fill = light && up ? NSColor.white : ink.withAlphaComponent(base + (up ? 0.03 : 0))
        HomeAnim.spring(square.layer, "backgroundColor", to: fill.cgColor, HomeMotion.snappy)
        HomeAnim.spring(square.layer, "shadowOpacity", to: Float(lifted ? (light ? 0.2 : 0.45) : up ? (light ? 0.12 : 0.3) : 0), HomeMotion.snappy)
        title.textColor = ink.withAlphaComponent(up ? 0.85 : 0.6)
        icon.markInk = light ? NSColor(white: 0, alpha: 0.8) : nil
        icon.letterColor = ink.withAlphaComponent(0.45)
        remove.isHidden = !(editable && hovered) || lifted
        remove.contentTintColor = light ? NSColor(white: 0.35, alpha: 1) : NSColor(white: 0.75, alpha: 1)
        pin.isHidden = !(editable && pinned)
        pin.contentTintColor = ink.withAlphaComponent(0.45)
    }
}

// MARK: Extras (CraCore HomeExtra), each switched on and off from the page's menu while Victor tries them

extension RiseHomeView {
    fileprivate func installExtras() {
        greetingLabel.font = .systemFont(ofSize: 26, weight: .semibold)
        greetingLabel.alignment = .center
        spaceLabel.font = .systemFont(ofSize: 13, weight: .medium)
        spaceLabel.alignment = .center
        whatsNewLine.onOpen = { [weak self] in self?.host?.designExtra(.whatsNew) }
        whatsNewLine.onClose = { [weak self] in self?.dismissWhatsNew() }
        defaultBar.onPrimary = { [weak self] in
            guard let self else { return }
            if case .trialEnded = self.extras.defaultBar { self.host?.designExtra(.keepDefault) } else { self.host?.designExtra(.setDefault) }
        }
        defaultBar.onSecondary = { [weak self] in
            guard let self else { return }
            if case .trialEnded = self.extras.defaultBar { self.host?.designExtra(.switchBack) } else { self.host?.designExtra(.tryDefault) }
        }
        defaultBar.onClose = { [weak self] in
            guard let self else { return }
            if case .trialEnded = self.extras.defaultBar { self.host?.designExtra(.keepDefault) } else { self.host?.designExtra(.dismissDefault) }
        }
        themeButton.kind = .mic
        themeButton.raised = true
        themeButton.symbol = "slider.vertical.3"
        themeButton.toolTip = L10n.tr("Customize New Tab")
        themeButton.setAccessibilityLabel(L10n.tr("Customize New Tab"))
        themeButton.onPress = { [weak self] in self?.customizeMenu() }
        themeButton.wantsLayer = true
        addSubview(themeButton, positioned: .below, relativeTo: shadowA)
        for v in [greetingLabel, spaceLabel, tipLabel, defaultBar] as [NSView] + underSites {
            v.wantsLayer = true
            v.isHidden = true
            addSubview(v, positioned: .below, relativeTo: shadowA)
        }
    }

    private func dismissWhatsNew() {
        if let v = extras.whatsNewVersion { host?.designExtra(.dismissWhatsNew(v)) }
    }

    /// The window's content for the extras now, each shown when switched on and it has something.
    fileprivate func gatherExtras() {
        extras = host?.designExtras() ?? HomeExtrasData()
        let on = extras.choices
        greetingLabel.stringValue = extras.greeting
        spaceLabel.stringValue = extras.spaceTitle
        greetingLabel.isHidden = !on.greeting
        spaceLabel.isHidden = !on.greeting || extras.spaceTitle.isEmpty
        whatsNewLine.show(text: HomeWhatsNew.text(version: extras.whatsNewVersion ?? ""), link: HomeWhatsNew.seeLabel)
        whatsNewLine.isHidden = !(on.whatsNew && extras.whatsNew != nil)
        defaultBar.show(extras.defaultBar)
        defaultBar.isHidden = extras.defaultBar == .none
        if let t = extras.tip { tipLabel.show(keys: t.keys, text: t.text) }
        // The bar takes the foot while it asks; the tip comes back after.
        tipLabel.isHidden = extras.tip == nil || !defaultBar.isHidden
        restyleExtras()
        for v in extraViews where v.layer?.opacity == 0 && v.layer?.animationKeys()?.isEmpty != false { v.layer?.opacity = 1 }
        needsLayout = true
    }

    fileprivate func restyleExtras() {
        let ink: NSColor = light ? .black : .white
        greetingLabel.textColor = ink.withAlphaComponent(0.8)
        spaceLabel.textColor = ink.withAlphaComponent(0.45)
        tipLabel.light = light
        whatsNewLine.light = light
        whatsNewLine.accent = readableAccent
        defaultBar.light = light
        themeButton.light = light
    }

    /// The greeting over the mark, the widgets under the sites (CraCore HomeWidgetGrid) and, at the page's foot, the
    /// Default Browser bar or the tip, with the corner button.
    fileprivate func layoutExtras(bar f: NSRect, sitesAt: [NSRect]) {
        let w = bounds.width, h = bounds.height
        // Over the mark: the space's name, the greeting over it.
        let markTop = f.minY - HomeMark.gapToBar - 56 * mark.width / 64
        let sh = spaceLabel.isHidden ? 0 : ceil(spaceLabel.intrinsicContentSize.height)
        let gh = ceil(greetingLabel.intrinsicContentSize.height)
        let spaceY = markTop - 16 - sh
        spaceLabel.frame = NSRect(x: 24, y: spaceY, width: max(0, w - 48), height: sh)
        greetingLabel.frame = NSRect(x: 24, y: spaceY - (sh > 0 ? 2 : 0) - gh, width: max(0, w - 48), height: gh)
        if greetingLabel.frame.minY < 8 { greetingLabel.frame.size.height = 0; spaceLabel.frame.size.height = 0 }
        // The foot, clear of the corner's button on both sides: the tip, or the bar as wide as it wants.
        let inset: CGFloat = 18 + 32 + 10
        // The tip's caps on the corner button's middle line.
        let tipH: CGFloat = tipLabel.isHidden ? 0 : 24
        let tipW = min(tipLabel.fittingWidth, max(0, w - inset * 2))
        tipLabel.frame = NSRect(x: floor((w - tipW) / 2), y: h - 18 - 16 - tipH / 2, width: tipW, height: tipH)
        let barW = min(defaultBar.fittingWidth, max(0, w - inset * 2))
        defaultBar.frame = NSRect(x: floor((w - barW) / 2), y: h - 18 - (32 - HomeDefaultBar.height) / 2 - HomeDefaultBar.height,
                                  width: barW, height: HomeDefaultBar.height)
        // Above the foot and the corner button, so no widget runs under them on a narrow page.
        let footTop = min(defaultBar.isHidden ? (tipLabel.isHidden ? h - 16 : tipLabel.frame.minY - 12) : defaultBar.frame.minY - 16,
                          h - 18 - 32 - 10)
        themeButton.frame = NSRect(x: w - 18 - 32, y: h - 18 - 32, width: 32, height: 32)
        let restBottom = f.minY + RiseLayout.barHeight
        let top = (sitesAt.map(\.maxY).max() ?? restBottom) + (sitesAt.isEmpty ? RiseLayout.barToSites : 26)
        // Line Under the Search: under the sites (or the bar), while it clears the foot.
        let lineW = min(whatsNewLine.fittingWidth, max(0, w - 48))
        whatsNewLine.frame = top + HomeNoteLine.height > footTop ? .zero
            : NSRect(x: floor((w - lineW) / 2), y: top, width: lineW, height: HomeNoteLine.height)
    }

    override func menu(for event: NSEvent) -> NSMenu? { pageMenu() }
}
