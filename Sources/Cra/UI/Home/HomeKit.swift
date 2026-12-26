import AppKit
import QuartzCore

/// The home page's motion: springs on Core Animation (CraCore HomeMotion), none under Reduce Motion.
@MainActor
enum HomeAnim {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// `keyPath` of `layer` becomes `to`, on `spring` from what shows now (or from `from`), `delay` seconds after `at`
    /// (CACurrentMediaTime's clock) or after now.
    static func spring(_ layer: CALayer?, _ keyPath: String, to: Any, from: Any? = nil, _ s: HomeMotion.Spring = HomeMotion.smooth,
                       delay: Double = 0, at start: CFTimeInterval? = nil, key: String? = nil) {
        guard let layer else { return }
        let shown = from ?? layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(to, forKeyPath: keyPath)
        CATransaction.commit()
        guard !reduceMotion, layer.delegate == nil || (layer.delegate as? NSView)?.window != nil else { return }
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 1
        a.stiffness = s.stiffness
        a.damping = s.damping
        a.fromValue = shown
        a.toValue = to
        a.duration = HomeMotion.settle(s)
        if delay > 0 || start != nil {
            a.beginTime = layer.convertTime(start ?? CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .backwards
        }
        layer.add(a, forKey: key ?? keyPath)
    }

    /// A transform that scales `s` about the centre of a `size` layer whose anchor AppKit keeps at its corner, then
    /// moves it `dx`, `dy` in the superlayer's coordinates.
    static func transform(size: CGSize, scale s: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0) -> CATransform3D {
        let cx = size.width / 2, cy = size.height / 2
        var t = CATransform3DMakeTranslation(cx + dx, cy + dy, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -cx, -cy, 0)
    }

    /// Whether +y goes down the screen in `layer`'s own coordinates (AppKit flips some layers for flipped views).
    static func yDown(_ layer: CALayer?) -> Bool { layer?.contentsAreFlipped() ?? false }

    /// The view's layer to `scale`/`dx`/`dy` on `spring`.
    static func move(_ view: NSView, scale: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0, _ s: HomeMotion.Spring = HomeMotion.smooth,
                     delay: Double = 0, from: CATransform3D? = nil, at start: CFTimeInterval? = nil) {
        guard let layer = view.layer else { return }
        // +dy is down the screen, whichever way the superlayer counts.
        let flip: CGFloat = yDown(view.superview?.layer) ? 1 : -1
        let t = transform(size: view.bounds.size, scale: scale, dx: dx, dy: dy * flip)
        spring(layer, "transform", to: NSValue(caTransform3D: t), from: from.map { NSValue(caTransform3D: $0) }, s, delay: delay, at: start)
    }

    static func fade(_ view: NSView, to alpha: Float, _ s: HomeMotion.Spring = HomeMotion.smooth, delay: Double = 0, from: Float? = nil,
                     at start: CFTimeInterval? = nil) {
        spring(view.layer, "opacity", to: alpha, from: from, s, delay: delay, at: start)
    }

    /// The transform a view would have offset by `dx`, `dy` and scaled by `scale`, for a `from:`.
    static func offset(_ view: NSView, scale: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0) -> CATransform3D {
        let flip: CGFloat = yDown(view.superview?.layer) ? 1 : -1
        return transform(size: view.bounds.size, scale: scale, dx: dx, dy: dy * flip)
    }
}

/// The search every design shares: the window's own command bar (its controller, its field, its rows), drawn in the
/// page instead of a panel over it. The design puts `field` where its search sits and `list` where the rows go, and
/// hears `onRows` when the number of rows in view changes so it can grow.
@MainActor
final class HomeSearch {
    let controller: CommandBarController
    let text: CommandTextField
    let list: HomeSuggestionList
    var field: NSTextField { text.field }
    /// The rows in view changed: (count, scoped).
    var onRows: ((Int) -> Void)?
    private(set) var rows = 0
    private var listHeight: CGFloat = 0
    private var live = false

    init(controller: CommandBarController, favicons: FaviconCache) {
        self.controller = controller
        text = CommandTextField(controller: controller)
        list = HomeSuggestionList(controller: controller, favicons: favicons)
    }

    func setFont(size: CGFloat, weight: NSFont.Weight = .medium) {
        field.font = .systemFont(ofSize: size, weight: weight)
        field.placeholderAttributedString = NSAttributedString(string: controller.placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(white: 0.5, alpha: 0.75),
        ])
    }

    func start() {
        live = true
        sync()
    }

    func stop() {
        live = false
        list.clear()
        rows = 0
    }

    /// Everything of the bar the field and the rows draw from; nil once the search stopped, which ends the watch.
    private struct Seen: Equatable {
        var open: Bool, mode: CommandBarMode, query: String, items: [Suggestion], completion: String?, selected: Int
        var fieldText: String, fieldVersion: Int, fieldSelected: Bool, allowCompletion: Bool
        var preview: String?, previewVersion: Int, placeholder: String, theme: SpaceTheme?, scope: CommandBarScope?
    }

    private func sync() {
        observeChanges(of: { [weak self] () -> Seen? in
            guard let self, self.live else { return nil }
            let c = self.controller
            return Seen(open: c.isOpen, mode: c.mode, query: c.query, items: c.result.items, completion: c.result.inlineCompletion,
                        selected: c.selectedIndex, fieldText: c.fieldText, fieldVersion: c.fieldTextVersion,
                        fieldSelected: c.fieldTextSelected, allowCompletion: c.allowCompletion, preview: c.previewText,
                        previewVersion: c.previewVersion, placeholder: c.placeholder, theme: c.theme, scope: c.scope)
        }) { [weak self] seen in
            if seen != nil { self?.apply() }
        }
    }

    private func apply() {
        guard controller.isOpen else { return }
        text.update()
        list.effectiveAppearance.performAsCurrentDrawingAppearance { list.apply() }
        if list.shownRows != rows || list.fullHeight != listHeight {
            rows = list.shownRows
            listHeight = list.fullHeight
            onRows?(rows)
        }
    }
}

/// The bar's rows in the page, five in view, the selected one always among them: Arc's row (CommandBarRowView), or
/// the page's own lighter one (HomeRowView) in a design's colours.
final class HomeSuggestionList: NSView {
    enum Style: Equatable {
        case arc
        /// HomeRowView: `height` tall at `pitch`, the selected row in `selection`.
        case light(height: CGFloat, pitch: CGFloat, radius: CGFloat, titleSize: CGFloat)
    }
    var style: Style = .arc { didSet { if style != oldValue { for r in rows.values { r.removeFromSuperview() }; rows = [:] } } }
    /// The light rows' selected fill (nil: the space's, as the bar's).
    var selection: NSColor?
    var rowHeight: CGFloat { if case .light(let h, _, _, _) = style { return h }; return 46 }
    var pitch: CGFloat { if case .light(_, let p, _, _) = style { return p }; return 50 }
    func height(rows n: Int) -> CGFloat { n == 0 ? 0 : CGFloat(n) * pitch - (pitch - rowHeight) }

    let controller: CommandBarController
    private let favicons: FaviconCache
    /// By their place in the list, each made when it first comes into view, as the ⌘T bar's (#2588).
    private var rows: [Int: HomeRow] = [:]
    private(set) var shownRows = 0
    /// Where the list is scrolled to, in points, as the ⌘T bar's (CraCore CommandBarRowWindow.Offset, #1333).
    private var offset: CGFloat = 0
    /// The selection and list the offset was last lined up for: a later pass (a favicon arriving) leaves a row cut by
    /// the trackpad alone, and so does a hover on it (CommandBarView's).
    private var alignedFor: (selected: Int, listed: Int, query: String)?
    /// A wheel's notches not yet a whole row.
    private var wheel = CommandBarRowWindow.Wheel()
    /// The search-suggestions notice (#314) in the last row's place, as the bar shows it.
    let notice = SearchSuggestionsBannerView()
    /// Side inset of the rows.
    var inset: CGFloat = 10 { didSet { needsLayout = true } }
    /// Rows come in one after another the first time the list fills (off: they just show, as Rise's do).
    var animatesRows = true
    private var wasEmpty = true

    init(controller: CommandBarController, favicons: FaviconCache) {
        self.controller = controller
        self.favicons = favicons
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        notice.isHidden = true
        notice.onSettings = { [weak controller] in controller?.openNoticeSettings() }
        notice.onDismiss = { [weak controller] in controller?.dismissNotice() }
        notice.onLearnMore = { [weak controller] in controller?.openNoticeLearnMore() }
        addSubview(notice)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    /// The rows in view and the notice under them, as tall as the page draws them.
    var fullHeight: CGFloat { height(rows: shownRows) + (notice.isHidden ? 0 : CGFloat(SearchSuggestionsNotice.bannerHeight)) }

    private var rowsInView: Range<Int> {
        CommandBarRowWindow.Offset.rowsInView(Double(offset), count: controller.result.items.count, shown: shownRows,
                                              pitch: Double(pitch), rowHeight: Double(rowHeight))
    }

    func clear() {
        for r in rows.values { r.isHidden = true }
        shownRows = 0
        offset = 0
        alignedFor = nil
        wasEmpty = true
        notice.isHidden = true
    }

    func apply() {
        let c = controller
        let items = c.result.items
        let dark = self.dark
        let tones = CommandBarTones(theme: c.theme ?? SpaceTheme(colors: ["#010220"], intensity: 1, noise: 0, appearance: "dark"), dark: dark)
        var highlight: NSColor
        if case .site(let site) = c.scope, let hex = site.color { highlight = NSColor(hex: hex) } else {
            highlight = NSColor(srgbRed: tones.selection.rgb.r, green: tones.selection.rgb.g, blue: tones.selection.rgb.b, alpha: tones.selection.alpha)
        }
        if let sel = selection, case .light = style, c.scope == nil { highlight = sel }
        notice.isHidden = !c.showsNoticeBanner
        if !notice.isHidden { notice.apply(tones: tones) }
        shownRows = CommandBarRowWindow.shown(count: items.count, banner: c.showsNoticeBanner)
        // The bar's: a new selection or list lines the list up on the selected row; otherwise it stays where it was.
        let key = (selected: c.selectedIndex, listed: items.count, query: c.query)
        let target: Double
        if let a = alignedFor, a == key {
            target = min(Double(offset), CommandBarRowWindow.Offset.maximum(count: items.count, shown: shownRows, pitch: Double(pitch)))
        } else {
            target = CommandBarRowWindow.Offset.keeping(selected: c.selectedIndex, count: items.count, shown: shownRows,
                                                        previous: Double(offset), pitch: Double(pitch), rowHeight: Double(rowHeight))
        }
        alignedFor = key
        if CGFloat(target) != offset { c.listScrolled() }
        offset = CGFloat(target)
        let entering = wasEmpty && shownRows > 0
        wasEmpty = shownRows == 0
        let inView = rowsInView
        for i in inView where rows[i] == nil {
            let r: HomeRow
            if case .light(_, _, let radius, let size) = style { r = HomeRowView(radius: radius, titleSize: size) } else { r = CommandBarRowView() }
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
            addSubview(r, positioned: .below, relativeTo: notice)
        }
        for (i, r) in rows where !inView.contains(i) { r.isHidden = true }
        for i in inView {
            guard let r = rows[i] else { continue }
            let s = items[i]
            let icon = s.faviconKey.flatMap { favicons.image(forKey: $0) }
            if !favicons.hasOwnImage(forKey: s.faviconKey), let url = s.url {
                let incognito = c.store.window().isIncognito || s.tabID.map(c.store.isIncognito(item:)) == true
                SiteIconLoader.shared.want(.init(url: url, iconKey: s.faviconKey, preset: s.isPresetSite, incognito: incognito), into: favicons)
            }
            // The space a row names, as the bar's own rows do (CommandBarView).
            let space: Space?
            switch s.kind {
            case .switchSpace(let id), .moveToSpace(let id): space = c.store.space(id)
            case .switchToTab where s.spaceID != c.focusedSpaceID, .moveToFolder, .archived:
                space = s.spaceID.flatMap(c.store.space)
            default: space = nil
            }
            r.show(s, icon: icon, selected: i == c.selectedIndex, highlight: highlight, space: space,
                   dark: dark, compact: false, deletable: c.canDelete(row: i))
            let wasHidden = r.isHidden
            r.isHidden = false
            if animatesRows, entering || wasHidden {
                // In one after another, a few points down and faded, on the snappy spring.
                let n = Double(i - inView.lowerBound)
                HomeAnim.fade(r, to: 1, HomeMotion.snappy, delay: entering ? n * HomeMotion.stagger : 0, from: 0)
                HomeAnim.move(r, HomeMotion.smooth, delay: entering ? n * HomeMotion.stagger : 0, from: HomeAnim.offset(r, dy: -6))
            }
        }
        layoutRows()
    }

    /// Two-finger scrolling moves the list point by point and a wheel's notch a row, as the ⌘T bar's (#1333): only the
    /// list moves, the selected row stays selected.
    override func scrollWheel(with event: NSEvent) {
        let count = controller.result.items.count
        guard shownRows > 0, count > shownRows else { return }
        let before = offset
        if event.hasPreciseScrollingDeltas {
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), deltaY: Double(event.scrollingDeltaY),
                                                                 count: count, shown: shownRows, pitch: Double(pitch)))
        } else {
            let n = wheel.rows(deltaY: Double(event.scrollingDeltaY), precise: false, pitch: Double(pitch))
            offset = CGFloat(CommandBarRowWindow.Offset.scrolled(Double(offset), rows: n, count: count, shown: shownRows, pitch: Double(pitch)))
        }
        guard offset != before else { return }
        controller.listScrolled()
        alignedFor = (controller.selectedIndex, count, controller.query)
        apply()
    }

    /// cra://debug?homePageScroll (scenario home-page): a scroll over the list as the trackpad sends it; the first row
    /// in view after.
    func debugScroll(deltaY: Int32) -> Int {
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0),
           let event = NSEvent(cgEvent: cg) { scrollWheel(with: event) }
        return rowsInView.lowerBound
    }

    /// cra://debug?homePageRemove (#2812): the ✕ of the row in view whose address holds `text`.
    func debugRemove(_ text: String) -> NSView? {
        let items = controller.result.items
        return rowsInView.first { items[$0].url?.contains(text) == true }.flatMap { (rows[$0] as? HomeRowView)?.debugRemove }
    }

    /// Each row at its place in the whole list, less the offset; the clip shows the ones in view.
    private func layoutRows() {
        for (i, r) in rows where !r.isHidden {
            r.frame = NSRect(x: inset, y: CGFloat(i) * pitch - offset, width: max(0, bounds.width - 2 * inset), height: rowHeight)
        }
        // The rows may have moved under a resting pointer (a scroll, ↓ past the rows in view, a new list): each row's
        // shade follows the pointer where it is now (#1765).
        PointerHover.sweep(self)
        let nh = CGFloat(SearchSuggestionsNotice.bannerHeight)
        notice.frame = NSRect(x: 0, y: height(rows: shownRows), width: bounds.width, height: nh)
    }

    override func layout() {
        super.layout()
        layoutRows()
    }
}

/// What every design's site is: a click opens it (⌘ or a middle click behind), a right-click offers Open in New Tab,
/// Copy Link, and (where the design lets the row be edited) Edit…, Pin, Move Left and Right, Remove and Add Website…; it
/// presses down and springs back. The design draws it: `onState` hears hover and press.
class HomeSiteControl: NSView {
    let site: FrequentSites.Site
    var onOpen: ((NSEvent.ModifierFlags) -> Void)?
    var onHide: (() -> Void)?
    /// Pin or unpin it; nil leaves Pin out of its menu.
    var onPin: (() -> Void)?
    var pinned = false
    /// Edit…: its address and name; nil leaves it out.
    var onEdit: (() -> Void)?
    /// Move Left (-1) and Move Right (+1), each offered where the row goes on that way; nil leaves both out.
    var onMove: ((Int) -> Void)?
    var canMove: () -> (left: Bool, right: Bool) = { (false, false) }
    /// Add Website… from a card as from the page; nil leaves it out.
    var onAddWebsite: (() -> Void)?
    private(set) var hovered = false
    private(set) var pressed = false
    /// How far a press goes down (1: not at all).
    var pressScale: CGFloat = HomeMotion.pressScale
    /// What the press scales: the whole control unless the design says.
    weak var pressTarget: NSView?
    /// How far the target rises under the pointer.
    var hoverLift: CGFloat = 0
    /// False while the design has put it out of reach (faded behind the search's rows): clicks go past it.
    var clickable = true { didSet { setAccessibilityElement(clickable) } }
    /// A drag past a few points picks it up: `onDrag` hears it begin, move and end, the pointer in the superview's
    /// coordinates, and the click doesn't open it. Nil: it only clicks.
    enum DragPhase { case began, moved, ended }
    var onDrag: ((DragPhase, NSPoint) -> Void)?
    /// Picked up and following the pointer: a little bigger, with its hover look.
    private(set) var lifted = false
    private var downAt: NSPoint?
    private var dragging = false

    init(site: FrequentSites.Site) {
        self.site = site
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = site.host
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(site.title)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { clickable ? super.hitTest(point) : nil }

    /// The design's look for hover and press.
    func stateChanged() {}

    private func set(hovered h: Bool, pressed p: Bool) {
        let pressChanged = p != pressed
        guard h != hovered || pressChanged else { return }
        hovered = h
        pressed = p
        if let t = pressTarget ?? self as NSView? {
            let spring = pressChanged ? (p ? HomeMotion.press : HomeMotion.release) : HomeMotion.snappy
            HomeAnim.move(t, scale: p ? pressScale : 1, dy: h && !p ? -hoverLift : 0, spring)
        }
        stateChanged()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546, #2110).
        trackPointer(options: [.activeInKeyWindow, .inVisibleRect])
    }

    /// The page went (a click opened the site) or came back (the next New Tab): AppKit sends no mouseExited or
    /// mouseEntered then, so the site takes the pointer's word where it is now (#2110).
    override func viewDidHide() {
        super.viewDidHide()
        set(hovered: false, pressed: false)
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        recheckPointer()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        recheckPointer()
    }

    override func mouseEntered(with event: NSEvent) { set(hovered: true, pressed: pressed) }
    override func mouseExited(with event: NSEvent) { set(hovered: false, pressed: false) }
    override func mouseDown(with event: NSEvent) {
        downAt = event.locationInWindow
        set(hovered: true, pressed: true)
    }
    override func mouseDragged(with event: NSEvent) {
        let p = superview?.convert(event.locationInWindow, from: nil) ?? .zero
        if !dragging, let d = downAt, onDrag != nil, hypot(event.locationInWindow.x - d.x, event.locationInWindow.y - d.y) > 4 {
            dragging = true
            set(hovered: false, pressed: false)
            onDrag?(.began, p)
        }
        if dragging { onDrag?(.moved, p); return }
        set(hovered: hovered, pressed: bounds.contains(convert(event.locationInWindow, from: nil)))
    }
    /// Picks it up or puts it down: bigger and lit while it follows the pointer.
    func lift(_ on: Bool) {
        guard on != lifted else { return }
        lifted = on
        if let t = pressTarget ?? self as NSView? { HomeAnim.move(t, scale: on ? 1.08 : 1, on ? HomeMotion.snappy : HomeMotion.release) }
        stateChanged()
    }
    override func mouseUp(with event: NSEvent) {
        downAt = nil
        if dragging {
            dragging = false
            onDrag?(.ended, superview?.convert(event.locationInWindow, from: nil) ?? .zero)
            return
        }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let was = pressed
        set(hovered: inside, pressed: false)
        if was, inside { onOpen?(event.modifierFlags) }
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { onOpen?(.command) }
    }
    override func accessibilityPerformPress() -> Bool { onOpen?([]); return true }

    override func menu(for event: NSEvent) -> NSMenu? { siteMenu() }

    func siteMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        add(L10n.tr("Open in New Tab"), #selector(openBehind))
        add(L10n.tr("Copy Link"), #selector(copyLink))
        menu.addItem(.separator())
        if onEdit != nil { add(L10n.tr("Edit…"), #selector(edit)) }
        if onPin != nil { add(pinned ? L10n.tr("Unpin from Home Page") : L10n.tr("Pin to Home Page"), #selector(pin)) }
        if onMove != nil {
            let room = canMove()
            add(L10n.tr("Move Left"), #selector(moveCardLeft), enabled: room.left)
            add(L10n.tr("Move Right"), #selector(moveCardRight), enabled: room.right)
        }
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        add(onEdit != nil ? L10n.tr("Remove “\(site.title)”") : L10n.tr("Hide “\(site.title)”"), #selector(hide))
        if onAddWebsite != nil {
            menu.addItem(.separator())
            add(L10n.tr("Add Website…"), #selector(addWebsite))
        }
        return menu
    }

    /// cra://debug?homePageSiteMenu=<host>/<item> (scenario home-page): the card's menu item that starts with <item>, pressed.
    func debugPress(_ title: String) -> String {
        let menu = siteMenu()
        guard let i = menu.items.firstIndex(where: { $0.title.hasPrefix(title) }) else { return "missing \(title)" }
        guard menu.items[i].isEnabled else { return "disabled" }
        menu.performActionForItem(at: i)
        return "pressed"
    }

    @objc private func edit() { onEdit?() }
    @objc private func moveCardLeft() { onMove?(-1) }
    @objc private func moveCardRight() { onMove?(1) }
    @objc private func addWebsite() { onAddWebsite?() }
    @objc private func openBehind() { onOpen?(.command) }
    @objc private func copyLink() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CleanURL.withoutTrackers(site.url), forType: .string)
    }
    @objc private func hide() { onHide?() }
    @objc private func pin() { onPin?() }
}

/// A site's favicon, or its first letter on a soft square when there is none.
final class HomeSiteIcon: NSView {
    var icon: NSImage? { didSet { show() } }
    var letterColor: NSColor = .secondaryLabelColor { didSet { letter.textColor = letterColor } }
    var letterSize: CGFloat = 18 { didSet { letter.font = .systemFont(ofSize: letterSize, weight: .semibold); needsLayout = true } }
    /// On a light surface: a light, colourless mark (GitHub's white octocat, fetched for a dark Mac) is drawn by its
    /// shape in this colour, as the bar's rows do (#755); nil leaves it as it is.
    var markInk: NSColor? { didSet { show() } }
    private let image = NSImageView()
    private let letter = NSTextField(labelWithString: "")

    init(site: FrequentSites.Site, icon: NSImage?) {
        self.icon = icon
        super.init(frame: .zero)
        wantsLayer = true
        image.imageScaling = .scaleProportionallyUpOrDown
        image.wantsLayer = true
        image.layer?.cornerRadius = 4
        image.layer?.cornerCurve = .continuous
        image.layer?.masksToBounds = true
        addSubview(image)
        letter.alignment = .center
        letter.font = .systemFont(ofSize: letterSize, weight: .semibold)
        letter.stringValue = site.title.first.map { String($0).uppercased() } ?? "•"
        addSubview(letter)
        show()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func show() {
        if let icon, let ink = markInk, FaviconMarks.isLightMark(icon) {
            image.image = FaviconMarks.template(of: icon)
            image.contentTintColor = ink
        } else {
            image.image = icon
            image.contentTintColor = nil
        }
        image.isHidden = icon == nil
        letter.isHidden = icon != nil
    }

    override func layout() {
        super.layout()
        image.frame = bounds
        let lh = ceil(letter.intrinsicContentSize.height)
        letter.frame = NSRect(x: 0, y: (bounds.height - lh) / 2, width: bounds.width, height: lh)
    }
}

/// What the page tells its design, and what the design gives back.
@MainActor
protocol HomeDesignHost: AnyObject {
    var favicons: FaviconCache { get }
    func designSearch()
    func designOpen(_ site: FrequentSites.Site, _ mods: NSEvent.ModifierFlags)
    func designHide(_ site: FrequentSites.Site)
    /// What the extras (CraCore HomeExtra) show, gathered now.
    func designExtras() -> HomeExtrasData
    func designExtra(_ action: HomeExtraAction)
    /// The space's background (#1684), for the corner button's Background menu.
    func designBackground() -> HomeBackground?
}

/// The home page's drawing (RiseHomeView). The page owns the search and the sites; the design lays them out, draws them
/// and moves them.
class HomeDesignView: NSView {
    weak var host: HomeDesignHost?
    var light = true { didSet { if light != oldValue { restyle() } } }
    /// The space's colours, lightest first is not assumed: as the theme lists them.
    var palette: [NSColor] = [] { didSet { if palette != oldValue { paletteChanged() } } }
    /// The card's ground as drawn (CraCore HomePage.ground): what the space's colour as text has to read on.
    var ground: AskOnPageTone.RGB = (0.5, 0.5, 0.5) { didSet { if ground != oldValue { restyle() } } }
    /// The space's colour as text on the page: its hue, darkened or lightened until it reads on the ground.
    var readableAccent: NSColor {
        let c = (accent.usingColorSpace(.sRGB) ?? accent)
        let t = HomePage.readableAccent((Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)), on: ground, light: light)
        return NSColor(srgbRed: t.r, green: t.g, blue: t.b, alpha: 1)
    }
    /// The space's colour kept bright enough to read as a colour (a navy space would be a grey): selected rows, light.
    var accent: NSColor { Self.vivid(palette.first ?? .controlAccentColor) }
    /// HomeMark.vivid: a grey, black or white space stays neutral rather than turning red.
    static func vivid(_ color: NSColor) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? .systemBlue
        let v = HomeMark.vivid(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent))
        return NSColor(hue: v.hue, saturation: v.saturation, brightness: v.brightness, alpha: 1)
    }
    var sites: [FrequentSites.Site] = [] { didSet { if sites != oldValue { sitesChanged() } } }
    /// The search while it is open in the page.
    private(set) var search: HomeSearch?
    var placeholder = L10n.tr("Search or Enter URL…")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// Where the search sits, in this view (the bar's box, for the debug readout and a click).
    var searchFrame: NSRect { .zero }
    /// The site controls on screen, in order.
    var siteControls: [HomeSiteControl] { [] }

    func restyle() {}
    func paletteChanged() { restyle() }
    func sitesChanged() {}
    /// The page came on screen (first time for this tab: `first`): play what plays in.
    func appear(first: Bool) {}
    /// The extras' content or which are on changed.
    func extrasChanged() {}
    /// The search opened in the page: put its field and list in.
    func searchBegan(_ search: HomeSearch) { self.search = search }
    /// It closed.
    func searchEnded() { search = nil }

    func refreshIcons() {
        for c in siteControls { (c as? HomeIconRefreshing)?.refreshIcon(host?.favicons.image(for: c.site.url)) }
    }

    func makeControl<T: HomeSiteControl>(_ make: (FrequentSites.Site, NSImage?) -> T, site: FrequentSites.Site) -> T {
        let c = make(site, host?.favicons.image(for: site.url))
        c.onOpen = { [weak self] mods in self?.host?.designOpen(site, mods) }
        c.onHide = { [weak self] in self?.host?.designHide(site) }
        return c
    }

    var debugExtra: [String: Any] { [:] }

    /// cra://debug?homePageMenu=<A/B> (scenario home-page): the Customize New Tab menu's item at that path pressed.
    func debugPressMenu(_ path: [String]) -> String { "no menu" }
}

@MainActor
protocol HomeIconRefreshing { func refreshIcon(_ image: NSImage?) }

/// A click target that opens the search: the resting search surface of a design.
final class HomeSearchTarget: NSView {
    var onClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// A row of the page's list: Arc's, or the page's own.
@MainActor
protocol HomeRow: NSView {
    var onHover: () -> Void { get set }
    var onClick: () -> Void { get set }
    var onDelete: () -> Void { get set }
    func show(_ s: Suggestion, icon: NSImage?, selected: Bool, highlight: NSColor, space: Space?, dark: Bool, compact: Bool, deletable: Bool)
}

extension CommandBarRowView: HomeRow {}

/// The page's own row: a 16 pt icon, the title and its address after a dash on one line, a hint at the end; the
/// selected row filled in the design's colour, a hovered one faintly; a ✕ on a visited page while it is hovered or
/// selected.
final class HomeRowView: NSView, HomeRow {
    var onHover: () -> Void = {}
    var onClick: () -> Void = {}
    var onDelete: () -> Void = {}
    private let radius: CGFloat
    private let titleSize: CGFloat
    private let icon = NSImageView()
    private let letter = NSTextField(labelWithString: "")
    private let label = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let remove = HomeRemoveButton()
    /// The press began on the row itself: only then does letting go of it open the page (#2812).
    private var pressed = false
    private var hovered = false { didSet { if hovered != oldValue { paint() } } }
    private var selected = false
    private var deletable = false
    private var dark = false
    private var highlight: NSColor = .clear

    init(radius: CGFloat, titleSize: CGFloat) {
        self.radius = radius
        self.titleSize = titleSize
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 2
        icon.layer?.masksToBounds = true
        letter.alignment = .center
        letter.font = .systemFont(ofSize: 9, weight: .semibold)
        letter.wantsLayer = true
        letter.layer?.cornerRadius = 4.5
        letter.layer?.cornerCurve = .continuous
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        hint.font = .systemFont(ofSize: 12)
        hint.alignment = .right
        remove.isBordered = false
        remove.bezelStyle = .regularSquare
        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Remove from History"))?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
        remove.wantsLayer = true
        remove.layer?.cornerRadius = 4
        remove.toolTip = L10n.tr("Remove from History")
        remove.target = self
        remove.action = #selector(removePressed)
        for v in [icon, letter, label, hint, remove] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    @objc private func removePressed() { onDelete() }
    var debugRemove: NSView? { remove.isHidden ? nil : remove }

    func show(_ s: Suggestion, icon image: NSImage?, selected: Bool, highlight: NSColor, space: Space?, dark: Bool, compact: Bool, deletable: Bool) {
        let otherSpace = space?.title
        self.selected = selected
        self.deletable = deletable && s.tabID == nil
        self.dark = dark
        self.highlight = highlight
        let primary = dark ? NSColor.white : NSColor.black
        let secondary = primary.withAlphaComponent(0.5)
        if let image {
            // White on a light row it would vanish: a light, colourless mark goes by its shape in the ink (#755).
            let mark = !dark && FaviconMarks.isLightMark(image)
            icon.image = mark ? FaviconMarks.template(of: image) : image
            icon.contentTintColor = mark ? primary.withAlphaComponent(0.8) : nil
            icon.imageScaling = .scaleProportionallyUpOrDown
            letter.isHidden = true
        } else if s.url != nil, s.symbol == nil, case .history = s.kind {
            icon.image = nil
            letter.isHidden = false
            letter.stringValue = (URL(string: s.url ?? "")?.host?.replacingOccurrences(of: "www.", with: "").first).map { String($0).uppercased() } ?? "•"
            letter.textColor = secondary
            letter.layer?.backgroundColor = (dark ? NSColor(white: 0.97, alpha: 0.2) : NSColor(white: 0, alpha: 0.13)).cgColor
        } else {
            let name: String = {
                if case .search = s.kind { return "magnifyingglass" }
                return s.symbol ?? "globe"
            }()
            icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
            icon.imageScaling = .scaleNone
            icon.contentTintColor = secondary
            letter.isHidden = true
        }
        let t = NSMutableAttributedString(string: String(s.title.prefix(300)), attributes: [
            .font: NSFont.systemFont(ofSize: titleSize), .foregroundColor: primary,
        ])
        let accessory: String? = {
            switch s.kind {
            case .switchToTab: return otherSpace ?? L10n.tr("Switch to Tab")
            case .search, .command, .switchSpace, .moveToSpace, .moveToFolder, .revealFolder: return nil
            case .archived: return s.subtitle.isEmpty ? nil : s.subtitle
            default:
                guard let url = s.url else { return nil }
                let human = SuggestionEngine.humanURL(url)
                return human.lowercased() == s.title.lowercased() ? nil : human
            }
        }()
        if let accessory {
            t.append(NSAttributedString(string: " — " + accessory, attributes: [.font: NSFont.systemFont(ofSize: titleSize), .foregroundColor: secondary]))
        }
        label.attributedStringValue = t
        hint.stringValue = s.tabID == nil && s.pillName == nil ? (s.trailing ?? "") : ""
        hint.textColor = primary.withAlphaComponent(0.35)
        remove.contentTintColor = secondary
        setAccessibilityLabel(s.title)
        paint()
        needsLayout = true
    }

    private func paint() {
        let fill: NSColor = selected ? highlight : hovered ? (dark ? NSColor(srgbRed: 120 / 255, green: 125 / 255, blue: 134 / 255, alpha: 0.32)
                                                                   : NSColor(srgbRed: 15 / 255, green: 24 / 255, blue: 44 / 255, alpha: 0.05)) : .clear
        layer?.backgroundColor = fill.cgColor
        let showsRemove = deletable && (hovered || selected)
        remove.isHidden = !showsRemove
        hint.isHidden = showsRemove || hint.stringValue.isEmpty
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: 13, y: (h - 16) / 2, width: 16, height: 16)
        letter.frame = NSRect(x: 14, y: (h - 14) / 2, width: 14, height: 14)
        var right = bounds.width - 13
        if !remove.isHidden {
            remove.frame = NSRect(x: right - 22 + 4, y: (h - 22) / 2, width: 22, height: 22)
            right = remove.frame.minX - 8
        } else if !hint.isHidden {
            let w = ceil(hint.attributedStringValue.size().width) + 4
            hint.frame = NSRect(x: right - w, y: (h - 16) / 2, width: w, height: 16)
            right = hint.frame.minX - 8
        }
        let lh = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 13 + 16 + 11, y: (h - lh) / 2, width: max(0, right - 40), height: lh)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546, #1765).
        trackPointer(options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect])
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsLayout = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsLayout = true }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = false }
        if pressed, bounds.contains(convert(event.locationInWindow, from: nil)) { onClick() }
    }
}

/// The ✕ on a row: it keeps its press to itself, as the ⌘T bar's does (CommandBarDeleteTile). A system button hands a release
/// it has no press for on to the row, which would open the page instead of removing it (#2812).
final class HomeRemoveButton: NSButton {
    override func mouseDown(with event: NSEvent) { highlight(true) }
    override func mouseDragged(with event: NSEvent) { highlight(holds(event)) }
    override func mouseUp(with event: NSEvent) {
        highlight(false)
        if holds(event) { sendAction(action, to: target) }
    }
    private func holds(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
}

/// Rows scroll, or ↓ moves the list, under a resting pointer: AppKit sends them no mouseEntered or mouseExited then, so
/// each takes the pointer's word where it is now, as the sidebar's and the Library's rows do (#1546, #1765).
extension HomeRowView: PointerHovering {
    var pointerHovered: Bool { hovered }
    var pointerHoverNeedsActiveApp: Bool { true }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovered != inside else { return }
        hovered = inside
        needsLayout = true
    }
}

/// A site clicked on the page kept its hover look when the page came back with the pointer elsewhere: it set its hover only
/// from mouseEntered and mouseExited, and the page went before the mouseExited came (#2110). It takes the pointer's word
/// where it is now, as the page's search rows do (#1765). Not while pressed or carried: the press and the drag have the
/// pointer.
extension HomeSiteControl: PointerHovering {
    var pointerHovered: Bool { hovered }
    var pointerHoverNeedsActiveApp: Bool { true }
    func pointerHoverChecked(_ inside: Bool) {
        guard !pressed, !dragging, !lifted, inside != hovered else { return }
        set(hovered: inside, pressed: false)
    }
}

/// A plain container that lays out top-down, as the page does.
final class HomeFlippedView: NSView {
    override var isFlipped: Bool { true }
}
