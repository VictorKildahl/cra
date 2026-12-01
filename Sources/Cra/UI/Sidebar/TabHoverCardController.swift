import AppKit

/// Dia's card beside a resting sidebar tab (Settings ▸ Tabs ▸ "Tab card on hover", Cra's own, off by default; CraCore
/// TabHoverCard). It shows a moment after the pointer rests on a tab row, right of the sidebar and centred on the row,
/// with the tab's full name. It takes the pointer, and goes once the pointer has left both the row and the card; a
/// press on the row, its menu, a scroll, the row leaving the list, Cra going to the back or the row's window closing
/// take it away at once. The timing is Arc's Previews card's (TabHoverCardMotion) until Dia's is measured.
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
                guard row.isHovered else { return self.cancelShow() }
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
        guard let list = row.list, let window = row.window, window.isVisible, let m = row.model else { return dismiss() }
        let side = window.sidebarSide
        let p = TabHoverCardPanel(title: m.title, tones: TabHoverCardTones(dark: SystemAppearance.shared.isDark),
                                  growsFromRight: side == .right)
        // Right of the sidebar (left of one on the right, #464), centred on the row, kept inside the window, as a folder's
        // preview is. A floating sidebar's rows are in its own panel: the browser window under it bounds the card.
        let rowRect = window.convertToScreen(row.convert(row.bounds, to: nil))
        let sidebarRect = window.convertToScreen(list.convert(list.bounds, to: nil))
        let bounds = window.parent?.frame ?? window.frame
        let x = side.cardMinX(beside: sidebarRect, gap: FolderPreviewMetrics.gapFromSidebar, width: TabHoverCardMetrics.width)
        let top = TabHoverCard.cardTop(rowMidY: rowRect.midY, height: TabHoverCardMetrics.height, windowMinY: bounds.minY,
                                       windowMaxY: bounds.maxY, inset: FolderPreviewMetrics.windowInset)
        p.place(cardTopLeft: NSPoint(x: x, y: top))
        window.addChildWindow(p, ordered: .above)
        p.open()
        panel = p
        anchor = row
    }

    /// cra://debug?tabHoverCard=<label>: "none", or the card as shown, "<w>x<h> dy=<its middle less its row's> buttons=".
    /// dy is cut to whole points toward 0: on whole pixels at 1x, the 91 pt card centres within half a point.
    var readout: String {
        guard let panel else { return "none" }
        let card = panel.cardFrame
        let dy = anchor.flatMap { r in r.window.map { card.midY - $0.convertToScreen(r.convert(r.bounds, to: nil)).midY } } ?? 0
        return "\(Int(card.width))x\(Int(card.height)) dy=\(Int(dy.rounded(.towardZero))) buttons="
    }
}

/// The card's window: borderless and never key, a child of the row's window so it moves and hides with it.
private final class TabHoverCardPanel: NSPanel {
    /// Room round the card for its shadow.
    static let margin: CGFloat = 24
    private let card = NSView()
    private let growsFromRight: Bool

    init(title text: String, tones: TabHoverCardTones, growsFromRight: Bool) {
        self.growsFromRight = growsFromRight
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        let m = Self.margin, w = TabHoverCardMetrics.width, h = TabHoverCardMetrics.height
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
        // The name, two lines at most, cut at the end of the second. A label draws its text 2 pt in from its frame.
        let font = NSFont.systemFont(ofSize: TabHoverCardMetrics.titleSize, weight: .semibold)
        let title = NSTextField(wrappingLabelWithString: text)
        title.font = font
        title.textColor = Self.color(tones.title)
        title.maximumNumberOfLines = TabHoverCardMetrics.titleLines
        title.cell?.truncatesLastVisibleLine = true
        title.isSelectable = false
        let inset = TabHoverCardMetrics.titleInset - 2
        let lines = ceil(NSLayoutManager().defaultLineHeight(for: font) * CGFloat(TabHoverCardMetrics.titleLines))
        title.frame = NSRect(x: inset, y: h - TabHoverCardMetrics.titleTop - lines, width: w - 2 * inset, height: lines)
        card.addSubview(title)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The card on screen (the window is larger, for the shadow).
    var cardFrame: NSRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }

    /// The card's top left corner at `p`, on whole pixels of the screen the panel lands on (reviewing.md, "Pixel-aligned
    /// at 1x"): a 91 pt card centred on a row has its top on a half point, between two pixels at 1x.
    func place(cardTopLeft p: NSPoint) {
        setFrameTopLeftPoint(NSPoint(x: p.x - Self.margin, y: p.y + Self.margin))
        let scale = backingScaleFactor
        func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        setFrameOrigin(NSPoint(x: px(frame.minX), y: px(frame.minY)))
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
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
        shrink.toValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : TabHoverCardMotion.closeScale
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
