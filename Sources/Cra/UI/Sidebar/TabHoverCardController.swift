import AppKit

/// Dia's card beside a resting sidebar tab (Settings ▸ Tabs ▸ "Tab card on hover", Cra's own, off by default; CraCore
/// TabHoverCard). It shows a moment after the pointer rests on a tab row, right of the sidebar and centred on the row,
/// with the page's icon, the tab's full name and its site over Pin, Add to Favorites, Split View and (with Ask on Page on)
/// Ask on Page.
/// It takes the pointer, and goes once the pointer has left both the row and the card; a click on a button, a press on
/// the row, its menu, a scroll, the row leaving the list, Cra going to the back or the row's window closing take it away
/// at once. The timing is Arc's Previews card's (TabHoverCardMotion) until Dia's is measured.
@MainActor
final class TabHoverCardController {
    static let shared = TabHoverCardController()

    private var panel: TabHoverCardPanel?
    /// The row whose card is up.
    private weak var anchor: TabRowView?
    /// The row whose card waits for the pointer to rest.
    private weak var next: TabRowView?
    private var showWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    /// The shown card's buttons, left to right.
    private var slots: [TabHoverCard.Slot] = []

    /// The row whose card is up or on its way: it shows no Arc name tip meanwhile.
    var row: TabRowView? { next ?? anchor }
    var isShown: Bool { panel != nil }

    private init() {
        // As a folder's preview does, the card goes when Cra goes to the back; and with the window it hangs from, the
        // row's or the browser window under a floating sidebar.
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let closing = note.object as? NSWindow else { return }
                    let hangsFrom = { (row: TabRowView?) in row?.window.map { $0 === closing || $0.parent === closing } ?? false }
                    if hangsFrom(self.anchor) || hangsFrom(self.next) { self.dismiss() }
                }
            },
        ]
    }

    // MARK: Pointer

    /// The list's hovered row changed, or the list has rested after a scroll. `row`: a tab row whose card opens
    /// (TabHoverCard.opens); nil: the pointer left the rows or rests where no card opens. A card up for another row goes
    /// through the grace, as when the pointer leaves that row: the pointer may be crossing this row on its way to the
    /// card's buttons, which sit lower than the next row's top, and reaching the card keeps it. This row's card waits the
    /// full rest.
    func hover(_ row: TabRowView?, list: SpaceListView) {
        guard let row else {
            if self.row?.list === list { leave() }
            return
        }
        if row === anchor, panel != nil {
            // Back on the card's own row: it stays, and no other card comes.
            cancelShow()
            closeWork?.cancel()
            return
        }
        if row === next, showWork != nil { return }
        cancelShow()
        if panel != nil { scheduleClose() }
        next = row
        let work = DispatchWorkItem { [weak self, weak row] in
            MainActor.assumeIsolated {
                guard let self, let row, self.next === row else { return }
                self.showWork = nil
                // Asked again as the rest ends: the row may have started a rename, or a drag may have begun, under a
                // pointer that never left it.
                guard row.isHovered, row.list?.tabHoverCardOpens(row) == true else { return self.cancelShow() }
                self.show(row)
            }
        }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TabHoverCardMotion.showDelay, execute: work)
    }

    /// The pointer left the rows, or rests where no card opens: a card on its way doesn't come, and one that is up goes
    /// after the grace.
    private func leave() {
        cancelShow()
        if panel != nil { scheduleClose() }
    }

    /// A row was pressed, its menu opened or it left the list: if its card is up or on its way, the card goes at once,
    /// with any other one up or on its way.
    func cancel(_ row: SidebarRowView) {
        guard row === anchor || row === next else { return }
        dismiss()
    }

    /// The card, and one on its way, go at once. `list`: only if one of their rows is in that list (the list scrolled).
    func dismiss(in list: SpaceListView? = nil) {
        if let list, anchor?.list !== list, next?.list !== list { return }
        cancelShow()
        close(animated: false)
    }

    fileprivate func pointerEnteredCard() { closeWork?.cancel() }
    fileprivate func pointerLeftCard() { scheduleClose() }

    private func cancelShow() {
        showWork?.cancel()
        showWork = nil
        next = nil
    }

    /// After the grace the card goes, unless the pointer is on it or back on its row. A card on its way to another row
    /// still comes.
    private func scheduleClose() {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closeWork = nil
                if let panel = self.panel, panel.cardFrame.contains(NSEvent.mouseLocation) { return }
                if self.anchor?.isHovered == true { return }
                self.close(animated: true)
            }
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TabHoverCardMotion.closeDelay, execute: work)
    }

    /// The card that is up goes; one on its way is left alone.
    private func close(animated: Bool) {
        closeWork?.cancel()
        closeWork = nil
        anchor = nil
        slots = []
        guard let p = panel else { return }
        panel = nil
        p.close(animated: animated)
    }

    // MARK: Card

    /// The rested row's card. A card still up for another row goes first. No window to show it in (the row left its
    /// window, or the window is closing): nothing is up or on its way.
    private func show(_ row: TabRowView) {
        next = nil
        close(animated: false)
        guard let list = row.list, let window = row.window, window.isVisible, let m = row.model,
              let tab = list.tabHoverCardTab(row) else { return dismiss() }
        let side = window.sidebarSide
        let id = m.id, slots = TabHoverCard.buttons(for: tab), page = list.store.item(id)?.tab
        let dark = SystemAppearance.shared.isDark
        // The row's icon, which is nil where the page has none. A one-colour glyph flips for the card's fill, as the row's
        // does for the sidebar's, which may be the other appearance.
        let flip = m.icon != nil && list.favicons.glyphIsDark(forKey: page?.iconKey) == dark
        let p = TabHoverCardPanel(title: m.title, url: page?.url ?? "", icon: m.icon, flipIcon: flip, slots: slots, dark: dark,
                                  growsFromRight: side == .right) {
            [weak self] kind in self?.press(kind, on: id)
        }
        // Right of the sidebar (left of one on the right, #464), centred on the row, kept inside the window, as a folder's
        // preview is. A floating sidebar's rows are in its own panel: the browser window under it bounds the card.
        let rowRect = window.convertToScreen(row.convert(row.bounds, to: nil))
        let sidebarRect = window.convertToScreen(list.convert(list.bounds, to: nil))
        let bounds = window.parent?.frame ?? window.frame
        let x = side.cardMinX(beside: sidebarRect, gap: FolderPreviewMetrics.gapFromSidebar, width: p.cardFrame.width)
        let top = TabHoverCard.cardTop(rowMidY: rowRect.midY, height: p.cardFrame.height, windowMinY: bounds.minY,
                                       windowMaxY: bounds.maxY, inset: FolderPreviewMetrics.windowInset)
        p.place(cardTopLeft: NSPoint(x: x, y: top))
        window.addChildWindow(p, ordered: .above)
        p.open()
        panel = p
        anchor = row
        self.slots = slots
    }

    /// A button on the card: the card goes, then the button acts, as a Previews card's link does. Pin is ⌘D's, Split the
    /// tab menu's, and Ask on Page opens ⌘F's bar on the tab, which asks while the setting is on. Split and Ask on Page act
    /// in the row's own window, as Open in Split View does, also when that window is behind the one in use: its rows
    /// still take the pointer, and the app's Add Split View and Find act on the window in use. Split reads the open tab
    /// as it is pressed, not as the card showed: a tab opened from the keyboard since, under a pointer that stayed on its
    /// row, gets Add Split View, where Open in Split View would do nothing.
    private func press(_ kind: TabHoverCard.Slot.Kind, on id: UUID) {
        guard let row = anchor, let list = row.list else { return }
        let store = list.store, actions = list.actions, open = list.tabHoverCardTab(row)?.open == true
        dismiss()
        switch kind {
        case .pin: store.togglePinned(id)
        case .favorite: store.addToFavorites(id)
        case .split: actions.performAction((open ? "addSplitView:" : "openInSplit:") + id.uuidString)
        case .ask: actions.performAction("find:\(id.uuidString)")
        }
    }

    /// The list's rows were synced, as a change of the open tab does: the card's buttons follow what its tab's menu would
    /// offer now, so Split View says Add Split View on a tab opened from the keyboard while the card was up, and Open in
    /// Split View on the tab that was open. A button that comes or goes (Ask on Page turned on) leaves the card as it is.
    func refresh(in list: SpaceListView) {
        guard let panel, let row = anchor, row.list === list, let tab = list.tabHoverCardTab(row) else { return }
        let now = TabHoverCard.buttons(for: tab)
        guard now != slots, now.map(\.kind) == slots.map(\.kind) else { return }
        slots = now
        panel.update(now)
    }

    /// cra://debug?tabHoverCardPress=<kind>: the shown card's button pressed, as a click on it acts. False when the card
    /// has no such button, or it can't act.
    func debugPress(_ kind: String) -> Bool {
        guard let panel, let kind = TabHoverCard.Slot.Kind(rawValue: kind) else { return false }
        return panel.press(kind)
    }

    /// cra://debug?tabHoverCard=<label>: "none", or the card as shown, "<w>x<h> dy=<its middle less its row's>
    /// site=<the line under the name|none> icon=<favicon|globe> buttons=<kind:enabled,…> help=<tip|…>". dy is cut to
    /// whole points toward 0: on whole pixels at 1x, the card, 91 or 107 pt tall, centres within half a point.
    var readout: String {
        guard let panel else { return "none" }
        let card = panel.cardFrame
        let dy = anchor.flatMap { r in r.window.map { card.midY - $0.convertToScreen(r.convert(r.bounds, to: nil)).midY } } ?? 0
        let buttons = slots.map { "\($0.kind.rawValue):\($0.enabled ? 1 : 0)" }.joined(separator: ",")
        let help = slots.map(\.help).joined(separator: "|")
        return "\(Int(card.width))x\(Int(card.height)) dy=\(Int(dy.rounded(.towardZero))) site=\(panel.site ?? "none") icon=\(panel.icon) buttons=\(buttons) help=\(help)"
    }
}

/// The card's window: borderless and never key, a child of the row's window so it moves and hides with it.
private final class TabHoverCardPanel: NSPanel {
    /// Room round the card for its shadow.
    static let margin: CGFloat = 24
    private let card = NSView()
    /// The page's icon left of the name, or the row's globe where the page has none.
    private let favicon = SidebarFaviconView(size: TabHoverCardMetrics.iconSize)
    private let growsFromRight: Bool
    private let tones: TabHoverCardTones
    private var buttons: [TabHoverCard.Slot.Kind: SidebarGlyphButton] = [:]
    /// Each button with its centre's distance from the card's left edge, placed on whole pixels by `place`.
    private var buttonCenters: [(SidebarGlyphButton, CGFloat)] = []
    /// The site line under the name, nil where the card shows none (TabHoverCard.site).
    private(set) var site: String?
    /// What the icon shows: "favicon", or "globe" for a page with none.
    var icon: String { favicon.drawnPicture == nil ? "globe" : "favicon" }

    init(title text: String, url: String, icon: NSImage?, flipIcon: Bool, slots: [TabHoverCard.Slot], dark: Bool,
         growsFromRight: Bool, press: @escaping (TabHoverCard.Slot.Kind) -> Void) {
        self.growsFromRight = growsFromRight
        tones = TabHoverCardTones(dark: dark)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        // The name in Dia 1.61's medium, two lines at most, cut at the end of the second. A label draws its text 2 pt in
        // from its frame.
        let font = NSFont.systemFont(ofSize: TabHoverCardMetrics.titleSize, weight: .medium)
        let title = NSTextField(wrappingLabelWithString: text)
        title.font = font
        title.textColor = Self.color(tones.title)
        title.maximumNumberOfLines = TabHoverCardMetrics.titleLines
        title.cell?.truncatesLastVisibleLine = true
        title.isSelectable = false
        let inset = TabHoverCardMetrics.titleInset - 2
        // The name and the site start after the icon's column.
        let textX = inset + TabHoverCardMetrics.iconColumn
        // The site under the name's last line, in the glyphs' grey (TabHoverCard.siteTop).
        site = TabHoverCard.site(url: url)
        let siteLabel = site.map { site in
            let label = NSTextField(labelWithString: site)
            label.font = NSFont.systemFont(ofSize: TabHoverCardMetrics.siteSize)
            label.textColor = Self.color(tones.site)
            label.lineBreakMode = .byTruncatingTail
            return label
        }
        // As wide as the name and the site on one line each, between Dia's 168 and 198 pt (TabHoverCard.width). Each
        // label's own size on one line, less its 2 pt on each side, so a name that fits gets its line.
        let oneLine = NSRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        func textWidth(_ label: NSTextField?) -> CGFloat { max((label?.cell?.cellSize(forBounds: oneLine).width ?? 0) - 4, 0) }
        let w = TabHoverCard.width(name: textWidth(title), site: textWidth(siteLabel))
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        let lines = ceil(lineHeight * CGFloat(TabHoverCardMetrics.titleLines))
        let textFrameWidth = w - textX - inset
        let fit = NSRect(x: 0, y: 0, width: textFrameWidth, height: .greatestFiniteMagnitude)
        let titleLines = (title.cell?.cellSize(forBounds: fit).height ?? 0) > lineHeight * 1.5 ? 2 : 1
        let m = Self.margin
        let h = TabHoverCard.cardHeight(titleLines: titleLines, showsSite: site != nil, lineHeight: lineHeight)
        let root = TabHoverCardTrackingView()
        root.wantsLayer = true
        contentView = root
        setContentSize(NSSize(width: w + 2 * m, height: h + 2 * m))
        card.frame = NSRect(x: m, y: m, width: w, height: h)
        card.wantsLayer = true
        if let layer = card.layer {
            layer.cornerRadius = TabHoverCardMetrics.corner
            layer.cornerCurve = .continuous
            layer.backgroundColor = Self.color(tones.fill).cgColor
            layer.borderWidth = TabHoverCardMetrics.ring
            layer.borderColor = Self.color(tones.ring).cgColor
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = Float(tones.shadow)
            layer.shadowRadius = 10
            layer.shadowOffset = CGSize(width: 0, height: -4)
            layer.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: TabHoverCardMetrics.corner,
                                      cornerHeight: TabHoverCardMetrics.corner, transform: nil)
        }
        root.addSubview(card)
        root.cardRect = card.frame
        title.frame = NSRect(x: textX, y: h - TabHoverCardMetrics.titleTop - lines, width: textFrameWidth, height: lines)
        card.addSubview(title)
        if let label = siteLabel {
            let height = ceil(NSLayoutManager().defaultLineHeight(for: label.font ?? font))
            label.frame = NSRect(x: textX, y: h - TabHoverCard.siteTop(titleLines: titleLines, lineHeight: lineHeight) - height,
                                 width: textFrameWidth, height: height)
            card.addSubview(label)
        }
        // The buttons, each in the middle of an equal share of the width, placed once the panel knows its screen. The card
        // never becomes key, so each takes the first click.
        var colors = SidebarColors()
        colors.isDark = dark
        colors.hoverFill = Self.color(tones.buttonHover)
        // The icon, beside the name and the site (TabHoverCard.iconMidY), on whole pixels once placed. The row's globe for a
        // page with no icon is in the glyphs' grey, as Dia's is; the buttons set their own tint.
        colors.textTertiary = Self.color(tones.glyph)
        let iconSize = TabHoverCardMetrics.iconSize
        let iconMid = TabHoverCard.iconMidY(titleLines: titleLines, showsSite: site != nil, lineHeight: lineHeight)
        favicon.frame = NSRect(x: TabHoverCardMetrics.titleInset, y: h - iconMid - iconSize / 2, width: iconSize, height: iconSize)
        favicon.show(icon, flip: flipIcon, colors: colors)
        card.addSubview(favicon)
        let size = TabHoverCardMetrics.buttonSize
        for (slot, x) in zip(slots, TabHoverCard.slotCenters(count: slots.count, width: w)) {
            let b = SidebarGlyphButton(symbol: slot.symbol, size: size, iconSize: TabHoverCardMetrics.glyphSize, weight: .regular,
                                       help: slot.help, colors: colors) { press(slot.kind) }
            b.takesFirstClick = true
            b.enabled = slot.enabled
            b.tint = Self.color(slot.enabled ? tones.glyph : tones.glyphOff)
            card.addSubview(b)
            buttons[slot.kind] = b
            buttonCenters.append((b, x))
        }
    }

    /// The buttons as `slots` read now: each one's glyph, tip and whether it can act, in the place it has.
    func update(_ slots: [TabHoverCard.Slot]) {
        for slot in slots {
            guard let b = buttons[slot.kind] else { continue }
            b.setSymbol(slot.symbol, iconSize: TabHoverCardMetrics.glyphSize, weight: .regular, help: slot.help)
            b.enabled = slot.enabled
            b.tint = Self.color(slot.enabled ? tones.glyph : tones.glyphOff)
        }
    }

    /// A button's action, as a click on it runs it; false when there is no such button or it can't act.
    func press(_ kind: TabHoverCard.Slot.Kind) -> Bool {
        guard let b = buttons[kind], b.enabled else { return false }
        b.action()
        return true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The card on screen (the window is larger, for the shadow).
    var cardFrame: NSRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }

    /// The card's top left corner at `p`, the card and its buttons on whole pixels of the screen the panel lands on
    /// (reviewing.md, "Pixel-aligned at 1x"): a 91 pt card centred on a row has its top on a half point, and a button's
    /// 28 pt square centred 18.5 pt above the bottom starts 4.5 pt up, both between two pixels at 1x.
    func place(cardTopLeft p: NSPoint) {
        setFrameTopLeftPoint(NSPoint(x: p.x - Self.margin, y: p.y + Self.margin))
        let scale = backingScaleFactor
        func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        setFrameOrigin(NSPoint(x: px(frame.minX), y: px(frame.minY)))
        favicon.setFrameOrigin(NSPoint(x: px(favicon.frame.minX), y: px(favicon.frame.minY)))
        let half = TabHoverCardMetrics.buttonSize / 2
        for (b, x) in buttonCenters {
            b.setFrameOrigin(NSPoint(x: px(x - half), y: px(TabHoverCardMetrics.buttonCenterY - half)))
        }
    }

    /// Grows from 80 % about the middle of the edge by the sidebar, fading in; ordered right above the row's window, so a
    /// browser window in the background stays there (#758).
    func open() {
        if let parent { order(.above, relativeTo: parent.windowNumber) } else { orderFront(nil) }
        guard let layer = card.layer else { return }
        setAnchor(layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        var animations: [CAAnimation] = [fade]
        if !ReduceMotion.isOn {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = TabHoverCardMotion.openScale
            grow.toValue = 1
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = TabHoverCardMotion.openDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "open")
    }

    func close(animated: Bool) {
        parent?.removeChildWindow(self)
        guard animated, let layer = card.layer else { orderOut(nil); return }
        setAnchor(layer)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.orderOut(nil) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = ReduceMotion.isOn ? 1 : TabHoverCardMotion.closeScale
        let group = CAAnimationGroup()
        group.animations = [fade, shrink]
        group.duration = TabHoverCardMotion.closeDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        layer.add(group, forKey: "close")
        CATransaction.commit()
    }

    private func setAnchor(_ layer: CALayer) {
        let anchor = CGPoint(x: growsFromRight ? 1 : 0, y: 0.5)
        let f = card.frame
        layer.anchorPoint = anchor
        layer.position = CGPoint(x: f.minX + anchor.x * f.width, y: f.minY + anchor.y * f.height)
    }

    static func color(_ i: TabHoverCardTones.Ink) -> NSColor {
        NSColor(srgbRed: i.rgb.r, green: i.rgb.g, blue: i.rgb.b, alpha: i.alpha)
    }
}

/// Tells the controller when the pointer comes onto the card and leaves it.
private final class TabHoverCardTrackingView: NSView {
    var cardRect: NSRect = .zero { didSet { updateTrackingAreas() } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: cardRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { MainActor.assumeIsolated { TabHoverCardController.shared.pointerEnteredCard() } }
    override func mouseExited(with event: NSEvent) { MainActor.assumeIsolated { TabHoverCardController.shared.pointerLeftCard() } }
}
