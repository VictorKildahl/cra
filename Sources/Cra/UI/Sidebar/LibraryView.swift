import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Arc's Library: not a window but a mode of the sidebar (WindowState+Library, HomeButton/*),
/// so it never ends up behind the browser. Measured on Arc 1.170 (window captures + AX tree,
/// 1728×1084 window, 27 Oct 2026):
/// - The sidebar becomes 417 pt whatever the tab sidebar's width (LibraryWidth): a 113 pt rail (a faint white wash brightening
///   toward its right edge, ending in a 1 pt hairline) and the page's list.
/// - Rail tiles 97×80 at x 8, 100 pt apart, the group centred vertically; what is on a tile and how it
///   looks is `LibraryRailTile` and `LibraryRailIcons` in CraCore (Arc 1.174's rules, from its code).
/// - The list column: a 36 pt search field ("Search Archive…") from x 120 and a Filter button
///   at the top, 10 pt from the window top; day headers ("Today", 12 pt semibold); rows 56 pt
///   apart with a 24 pt icon at x 130, the title at x 164 (14 pt) and the URL under it (12 pt).
/// - A back arrow (32×32 at x 8, 8 pt above the bottom) leaves the Library; a gift button at x 73 on its row opens
///   "Share Arc with a friend", Cra's Share Cra with a Friend (LibraryRailTile.giftFrame).
/// - Arc leaves it by the shortcut, Escape, that arrow or a swipe (LibraryCloseSource), never by
///   clicking elsewhere, and reopens it on the page last shown.
/// - Opening takes 2–3 frames (the Library slides in from a little to the left); closing slides
///   it left over ~0.1 s while the tab list fades back in.
enum LibraryMetrics {
    static let rail = CGFloat(LibraryWidth.rail)
    static let searchTop: CGFloat = 10
    static let searchHeight: CGFloat = 36
    static let searchCenterY = searchTop + searchHeight / 2
}

/// The Library column: the page rail on the left, the page's search and list on the right.
@MainActor
final class LibraryView: NSView {
    private let store: SidebarStore
    private let actions: SidebarActions
    private let favicons: FaviconCache
    private let rail: LibraryRailView
    private let list: LibraryListView
    private let ui: SidebarUIState
    /// The Spaces page (Manage Spaces…) shows every space instead of a list.
    private var spaces: SpacesManagerView?
    var page: LibraryPage { didSet { if page != oldValue { pageChanged() } } }
    var palette: SpacePalette { didSet { apply() } }

    init(page: LibraryPage, palette: SpacePalette, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions, favicons: FaviconCache) {
        self.page = page
        self.palette = palette
        self.store = store
        self.ui = ui
        self.actions = actions
        self.favicons = favicons
        list = LibraryListView(page: page, store: store, actions: actions, favicons: favicons)
        list.incognito = ui.isIncognito
        // An incognito window's Library has Media, Downloads and Easels only, as Arc's (#942).
        rail = LibraryRailView(pages: LibraryPage.offered(incognito: ui.isIncognito))
        super.init(frame: .zero)
        rail.onPick = { actions.showLibrary($0) }
        rail.onBack = { actions.closeLibrary() }
        rail.onGift = { actions.shareCra() }
        rail.pageMenu = { [store, weak self] p in LibraryListView.pageMenu(p, store: store, profile: (self?.window?.windowController as? MainWindowController)?.profileDirectoryName, window: self?.window) }
        list.onEscape = { [weak self] in self?.escapeInLibrary() }
        addSubview(rail)
        addSubview(list)
        apply()
        pageChanged()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// Scenarios: see LibraryRailView.debug.
    func debugRail(page: LibraryPage, hover: Bool?, press: Bool?, done: @escaping (String) -> Void) {
        rail.debug(page: page, hover: hover, press: press, done: done)
    }

    /// Scenarios (#726): the rail's back arrow, as its click sends it.
    func debugBack() { rail.onBack() }

    /// Scenarios: the rail's gift button, as its click sends it; its glyph, tip and place beside the back arrow's.
    func debugGift() -> String { rail.pressGift() }

    /// Scenarios (#649): see LibraryListView.debugDownloadMore.
    func debugDownloadMore() -> String { list.debugDownloadMore() }

    /// Scenarios: see LibraryListView.debugTipStays.
    func debugTipStays(_ done: @escaping (String) -> Void) { list.debugTipStays(done) }

    /// Scenarios: see LibraryListView.debugRestore.
    func debugRestore(_ text: String) -> String { list.debugRestore(text) }

    /// Scenarios: the Media grid's files, a tile's menu and its preview (LibraryListView).
    var debugMediaFiles: [MediaLibrary.File] { list.debugMediaFiles }
    func debugMediaIntroduction(close: Bool) -> String { list.debugMediaIntroduction(close: close) }
    func debugMediaMenu(_ name: String) -> NSMenu? { list.debugMediaMenu(name) }
    func debugDownloadClick(_ name: String) -> Bool { list.debugDownloadClick(name) }
    func debugMediaPreview(_ name: String) -> Bool { list.debugMediaPreview(name) }

    /// Scenarios (#2320): see LibraryListView.debugFilterChip.
    func debugFilterChip(_ id: String) -> String { list.debugFilterChip(id) }

    /// Scenarios (#2320): the menu of that page's button on the rail.
    func debugPageMenu(_ page: LibraryPage) -> NSMenu? { rail.pageMenu(page) }

    private func pageChanged() {
        let wasShowingSpaces = list.isHidden
        rail.show(page: page)
        if page == .spaces {
            if spaces == nil {
                let v = SpacesManagerView(store: store, ui: ui, actions: actions, favicons: favicons)
                v.accent = accent
                addSubview(v)
                spaces = v
            }
        } else {
            list.page = page
        }
        list.isHidden = page == .spaces
        if wasShowingSpaces && !list.isHidden { list.animateEmptyAppearance() }
        spaces?.isHidden = page != .spaces
        needsLayout = true
    }

    /// Library ▸ Spaces' add button at rest. Arc 1.177 shows a light + on a black disc in a dark space.
    private var accent: (fill: NSColor, ink: NSColor) {
        palette.isDark ? (.black, NSColor.white.withAlphaComponent(0.94))
                       : (NSColor(palette.folderFill), NSColor(palette.folderTint))
    }

    private func apply() {
        // The icons take Arc's maxContrastColor and cutoutColor of the space's theme.
        let tones = LibraryRailTile.iconColors(theme: ui.shownTheme(of: store.focusedSpace(window: ui.windowID)).shown, dark: palette.isDark)
        rail.tones = (SpaceBackground.extendedColor(tones.lines), SpaceBackground.extendedColor(tones.inside))
        spaces?.accent = accent
        rail.colors = SidebarColors(palette)
        // Light themes: Arc's switch is the folder's shaded dark with a tinted-light knob.
        list.switchTint = palette.isDark ? NSColor.white.withAlphaComponent(0.85) : NSColor(palette.folderTint)
        list.switchKnob = palette.isDark ? NSColor(white: 0.15, alpha: 1) : NSColor(palette.folderFill)
        list.colors = SidebarColors(palette)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A swipe brings the Library in under the fingers; its search takes the keys once it lands.
        if ui.libraryReveal == nil { list.focusSearch() }
    }

    func focusSearch() { list.focusSearch() }

    /// How far the rail's panel reaches back past the Library's leading edge: past the Library, as a swipe
    /// rubber-bands, it stays against the column's edge and widens while its buttons go with the pages, as Arc's
    /// flexes (LibrarySwipe.railStretch, #942).
    var railStretch: CGFloat {
        get { rail.stretch }
        set { rail.stretch = newValue }
    }

    /// Scenarios (#942): the rail's pages and where its panel starts.
    var railReadout: String {
        "pages=\(rail.pages.map(\.rawValue).joined(separator: ",")) wash x=\(Int(rail.washFrame.minX.rounded())) w=\(Int(rail.washFrame.width.rounded()))"
    }

    override func cancelOperation(_ sender: Any?) { escapeInLibrary() }

    /// Esc in the Library (its view, or its search field): it leaves the Library, and with no page open in the user's
    /// full screen Arc's leaves full screen at once instead (#1398).
    private func escapeInLibrary() {
        if (window?.windowController as? MainWindowController)?.escapeLeavesWindowFullscreen(NSApp.currentEvent, origin: .window,
                                                                                              from: "the Library", inLibrary: true) == true { return }
        actions.closeLibrary()
    }

    override func layout() {
        super.layout()
        rail.frame = NSRect(x: 0, y: 0, width: LibraryMetrics.rail, height: bounds.height)
        list.frame = NSRect(x: LibraryMetrics.rail, y: 0, width: max(0, bounds.width - LibraryMetrics.rail), height: bounds.height)
        spaces?.frame = list.frame
    }

    // The Library's top stands in for the title bar, as the tab sidebar's top does (SidebarTopBarView, #685): a double
    // click there runs macOS's title-bar action, as Arc 1.178's Library does (#2114). It did nothing: the press went to the
    // window's background drag, which only moves the window. So the rail and the list hand the presses they leave alone on
    // to here, and a press anywhere else in them still drags the window, as the background did. The background's drag
    // also moved a window that wasn't in front, from its first press: so this and the two take that press.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var press = WindowDragGesture(source: "library")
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
}

/// The rail: a faint wash brightening to the right, ending in a hairline; the page buttons
/// centred; the back arrow and the gift button at the bottom.
private final class LibraryRailView: NSView {
    /// Its empty presses are the Library's: a drag moves the window, a double click on its top zooms it (#2114).
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var onPick: (LibraryPage) -> Void = { _ in }
    /// Arc's "Show media" folders, on a right-click of the Media button.
    var pageMenu: (LibraryPage) -> NSMenu? = { _ in nil }
    var onBack: () -> Void = {}
    var onGift: () -> Void = {}
    var colors = SidebarColors() { didSet { refresh() } }
    /// The icons' two colours, from the space's theme: their lines, and what fills the shown page's.
    var tones: (lines: NSColor, inside: NSColor) = (.white, .black) { didSet { refresh() } }
    private let wash = CAGradientLayer()
    private let hairline = CALayer()
    private var buttons: [LibraryRailButton] = []
    private var back: SidebarGlyphButton?
    private var gift: SidebarGlyphButton?
    private var page: LibraryPage = .downloads
    let pages: [LibraryPage]
    /// The panel's reach back past the rail's leading edge (LibraryView.railStretch).
    var stretch: CGFloat = 0 { didSet { if stretch != oldValue { placeWash() } } }
    var washFrame: NSRect { wash.frame }

    init(pages: [LibraryPage]) {
        self.pages = pages
        super.init(frame: .zero)
        wantsLayer = true
        wash.startPoint = CGPoint(x: 0, y: 0.5)
        wash.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(wash)
        layer?.addSublayer(hairline)
        for p in pages {
            let b = LibraryRailButton(page: p)
            b.onPress = { [weak self] in self?.onPick(p) }
            b.menuProvider = { [weak self] in self?.pageMenu(p) }
            buttons.append(b)
            addSubview(b)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // The window's buttons hang a few points below AppKit's title bar, over the rail. A press there reaches them through
    // CraWindow.pressOnLowLight (#2507), never through a hit test here: AppKit's title bar passes a cursor update on to
    // what the content's hit test finds under the pointer, so a button of its own as the answer sent it round and round
    // until the stack ran out (crash-window-button-cursor-loop, 1.0.4).

    /// The wash from `stretch` points before the rail to its hairline: the panel's gradient widens with it.
    private func placeWash() {
        let w = LibraryMetrics.rail - 1, h = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = NSRect(x: -stretch, y: 0, width: w + stretch, height: h)
        hairline.frame = NSRect(x: w, y: 0, width: 1, height: h)
        CATransaction.commit()
    }

    func show(page: LibraryPage) {
        // A change of page while the rail is on screen is the user's pick, and its icon plays for it.
        let picked = page != self.page && window != nil
        self.page = page
        refresh(picked: picked)
    }

    /// cra://debug?libraryRail=<page>[&hover=1|0][&press=1|0]: the pointer on that page's tile or gone,
    /// the button down or up; then, a second later (an icon picked just before has played out by then),
    /// what the tile shows.
    func debug(page: LibraryPage, hover: Bool?, press: Bool?, done: @escaping (String) -> Void) {
        guard let b = buttons.first(where: { $0.page == page }) else { return done("none") }
        b.debug(hover: hover, press: press)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { done(b.readout) }
    }

    private func refresh(picked: Bool = false) {
        let ink: NSColor = colors.isDark ? .white : .black
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.colors = [ink.withAlphaComponent(0.02).cgColor, ink.withAlphaComponent(0.045).cgColor]
        hairline.backgroundColor = ink.withAlphaComponent(0.09).cgColor
        CATransaction.commit()
        for b in buttons { b.show(selected: b.page == page, picked: picked, dark: colors.isDark, tones: tones) }
        if back == nil {
            let b = SidebarGlyphButton(symbol: "arrow.left", size: 32, height: 32, iconSize: 16, weight: .medium,
                                       help: L10n.tr("Exit the Library (Esc)"), colors: colors) { [weak self] in self?.onBack() }
            addSubview(b)
            back = b
        }
        if gift == nil {
            // Arc's gift beside its back arrow, drawn as that arrow is.
            let b = SidebarGlyphButton(symbol: "gift", size: 32, height: 32, iconSize: 16, weight: .medium,
                                       help: L10n.tr("Share Cra with a friend"), colors: colors) { [weak self] in self?.onGift() }
            addSubview(b)
            gift = b
        }
        back?.colors = colors
        gift?.colors = colors
        needsLayout = true
    }

    /// cra://debug?libraryGift: the gift button's click, and what it is and where, beside the back arrow.
    func pressGift() -> String {
        guard let gift, let back else { return "none" }
        func place(_ f: NSRect) -> String { "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))" }
        let readout = "\(gift.debugReadout) at \(place(gift.frame)), back arrow at \(place(back.frame))"
        gift.action()
        return readout
    }

    override func layout() {
        super.layout()
        let w = LibraryMetrics.rail - 1, h = bounds.height
        placeWash()
        // The tiles between the title area and the back arrow; a short window shrinks them and drops their labels.
        let column = LibraryRailTile.column(count: buttons.count, height: h)
        let width = LibraryRailTile.size.width
        for (i, b) in buttons.enumerated() {
            b.showsLabel = column.showsLabel
            b.frame = NSRect(x: (w - width) / 2, y: column.top + CGFloat(i) * column.slot, width: width, height: column.tileHeight)
        }
        back?.frame = LibraryRailTile.backFrame(railHeight: h)
        gift?.frame = LibraryRailTile.giftFrame(railHeight: h)
    }
}

private final class LibraryRailButton: NSView {
    let page: LibraryPage
    var onPress: () -> Void = {}
    var menuProvider: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
    /// The tile's fill: a layer of its own, because it alone draws in while the tile is pressed.
    private let wash = CALayer()
    private let icon: LibraryRailIconView
    private let label = NSTextField.sidebarLabel(size: LibraryRailTile.labelSize, weight: .bold)
    private(set) var selected = false
    private var dark = true
    private var tones: (lines: NSColor, inside: NSColor) = (.white, .black)
    private var hovering = false { didSet { if hovering != oldValue { refresh() } } }
    private(set) var pressed = false { didSet { if pressed != oldValue { placeWash(animated: true) } } }
    /// Off in a window too short for it: the icon alone, and the page's name as a tooltip (Arc's small style).
    var showsLabel = true {
        didSet {
            guard showsLabel != oldValue else { return }
            transitionLabel()
            tip?.removeFromSuperview()
            tip = nil
            if !showsLabel {
                let t = ArcTooltipAnchorView.attach(to: self, help: page.title)
                t.delay = LibraryRailTile.tooltipDelay
                tip = t
            }
            needsLayout = true
        }
    }
    /// Animate only the change of style. The tile itself must keep following the live resize.
    private func transitionLabel() {
        let alpha: CGFloat = showsLabel ? 1 : 0
        guard window != nil, !bounds.isEmpty, !ReduceMotion.isOn, let layer = icon.layer else {
            label.alphaValue = alpha
            return
        }
        let duration = showsLabel ? 0.14 : 0.10
        let timing = CAMediaTimingFunction(name: .easeInEaseOut)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            label.animator().alphaValue = alpha
        }
        // Offset the new centre by the old one, including any unfinished movement on reversal.
        let shift = (LibraryRailTile.iconLabelGap + LibraryRailTile.labelLine) / 2
        let move = CABasicAnimation(keyPath: "position.y")
        move.isAdditive = true
        move.fromValue = (layer.presentation()?.position.y ?? layer.position.y) - layer.position.y + (showsLabel ? shift : -shift)
        move.toValue = 0
        move.duration = duration
        move.timingFunction = timing
        layer.add(move, forKey: "label")
    }

    private var tip: ArcTooltipAnchorView?

    init(page: LibraryPage) {
        self.page = page
        icon = LibraryRailIconView(icon: page.railIcon)
        super.init(frame: .zero)
        wantsLayer = true
        wash.cornerRadius = LibraryRailTile.cornerRadius
        wash.cornerCurve = .continuous
        layer?.addSublayer(wash)
        addSubview(icon)
        label.wantsLayer = true
        label.stringValue = page.title
        label.alignment = .center
        addSubview(label)
        setAccessibilityLabel(page.title)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// `picked`: the page was chosen just now (a click, a shortcut), so its icon plays; a rail that only
    /// shows which page is up doesn't. `tones`: the theme's two icon colours.
    func show(selected: Bool, picked: Bool, dark: Bool, tones: (lines: NSColor, inside: NSColor)) {
        let becameSelected = selected && !self.selected
        self.selected = selected
        self.dark = dark
        self.tones = tones
        refresh()
        if becameSelected, picked { icon.playSelection() }
    }

    private func refresh() {
        let look = LibraryRailTile.look(selected: selected, hovered: hovering)
        // The system's label colour, as Arc's Color.primary: the wash and the label are shares of it.
        let ink = (dark ? NSColor.white : NSColor.black).withAlphaComponent(LibraryRailTile.inkStrength)
        icon.primary = tones.lines.withAlphaComponent(look.lines)
        icon.secondary = look.filled ? tones.inside : nil
        label.textColor = ink.withAlphaComponent(ink.alphaComponent * look.label)
        // No fade: Arc's wash comes and goes at once.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.backgroundColor = ink.withAlphaComponent(ink.alphaComponent * look.wash).cgColor
        CATransaction.commit()
    }

    /// The wash fills the tile, drawn in 2 pt all round while pressed, on Arc's spring.
    private func placeWash(animated: Bool) {
        let inset = pressed ? LibraryRailTile.pressedInset : 0
        let to = bounds.insetBy(dx: inset, dy: inset)
        let from = wash.presentation()?.frame ?? wash.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = to
        CATransaction.commit()
        guard animated, window != nil, !ReduceMotion.isOn, from != to else {
            wash.removeAnimation(forKey: "press")
            return
        }
        let spring = CASpringAnimation(perceptualDuration: LibraryRailTile.pressResponse, bounce: 1 - LibraryRailTile.pressDamping)
        spring.keyPath = "bounds.size"
        spring.fromValue = NSValue(size: from.size)
        spring.toValue = NSValue(size: to.size)
        spring.duration = spring.settlingDuration
        wash.add(spring, forKey: "press")
    }

    override func layout() {
        super.layout()
        placeWash(animated: false)
        let box = LibraryRailTile.iconBox
        icon.frame = NSRect(x: (bounds.width - box) / 2, y: LibraryRailTile.iconTop(tileHeight: bounds.height, showsLabel: showsLabel), width: box, height: box)
        // AppKit sets an 11 pt line half a point lower in its field than SwiftUI does in Arc's.
        label.frame = NSRect(x: 0, y: LibraryRailTile.labelTop(tileHeight: bounds.height) - 0.5, width: bounds.width, height: 14)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }

    /// cra://debug?libraryRail: the pointer on the tile or gone, and the button down or up.
    func debug(hover: Bool?, press: Bool?) {
        if let hover { hovering = hover }
        if let press { pressed = press }
    }

    /// For cra://debug?libraryRail: what the tile shows.
    var readout: String {
        func hex(_ c: NSColor?) -> String {
            guard let c = c?.usingColorSpace(.sRGB) else { return "none" }
            return String(format: "%02X%02X%02X/%.3f", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
                          Int((c.blueComponent * 255).rounded()), c.alphaComponent)
        }
        return "\(icon.readout) selected=\(selected ? "yes" : "no") tile=\(Int(bounds.width))x\(Int(bounds.height)) label=\(showsLabel ? "shown" : "dropped") tip=\(tip?.text ?? "none") wash=\(hex(wash.backgroundColor.flatMap(NSColor.init(cgColor:)))) "
            + "washSize=\(Int(wash.frame.width))x\(Int(wash.frame.height)) ink=\(hex(label.textColor)) lines=\(hex(icon.primary)) inside=\(hex(icon.secondary))"
    }
}

/// The page's list column: search, then the downloads or the archived tabs by day.
private final class LibraryListView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    /// Its empty presses are the Library's: a drag moves the window, a double click on its top zooms it (#2114).
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    enum Row {
        case header(String)
        case media([MediaLibrary.File])
        case easels([EaselEntry])
        case boost(Boost)
        case download(DownloadHistory.Listed)
        case archived(ArchivedItem)

        /// A key for rows whose content can refresh without replacing their view.
        var refreshKey: String? {
            switch self {
            case .header(let label): return "h:" + label
            case .download(let e): return "d:" + e.id
            case .boost(let boost): return "b:" + boost.id.uuidString
            default: return nil
            }
        }
    }

    private let store: SidebarStore
    private let actions: SidebarActions
    private let favicons: FaviconCache
    var onEscape: () -> Void = {}
    /// In an incognito window: Downloads lists only that window's kind of download (#899).
    var incognito = false
    var page: LibraryPage {
        didSet {
            guard page != oldValue else { return }
            field.stringValue = ""
            query = ""
            field.placeholderString = page.searchPrompt
            if filtering { filtering = false }
            reload(pageChanged: true)
        }
    }
    var colors = SidebarColors() { didSet { if colors != oldValue { refresh(); table.reloadData() } } }
    /// A boost's switch (Arc: the theme's dark shade, a light knob).
    var switchTint = NSColor.controlAccentColor
    var switchKnob = NSColor.white
    private var query = ""
    private var rows: [Row] = []
    private var mediaHiddenObserver: NSObjectProtocol?
    /// Its rows re-check the pointer as they scroll under it (#1546).
    private var scrollHover: NSObjectProtocol?
    /// This page's files at MediaScanner: each window's Media page reads its own search's.
    private let mediaPage = UUID()
    private var easelScan: Task<Void, Never>?
    private var easelRevision: Int?
    private var easelEntries: [EaselEntry]?
    /// The width the grid rows were last sized for.
    private var gridWidth: CGFloat = 0
    private let searchBox = NSView()
    private let searchGlyph = NSImageView()
    private let field = NSTextField()
    private let menuButton = NSView()
    private let menuGlyph = NSImageView()
    private let filterLabel = NSTextField.sidebarLabel(size: 14, weight: .medium)
    private let scroll = SidebarListScrollView()
    private let table = LibraryTable()

    /// Scenarios (#649): the first download row hovered: whether its ••• shows, and the menu it opens.
    func debugDownloadMore() -> String {
        guard let i = rows.firstIndex(where: { if case .download = $0 { return true } else { return false } }) else { return "no download" }
        table.scrollRowToVisible(i)
        guard let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? LibraryItemCell else { return "no cell" }
        let shown = cell.debugHoverMore()
        let items = cell.downloadMenu()?.items.map { $0.isSeparatorItem ? "|" : $0.title } ?? []
        return "more=\(shown ? 1 : 0) menu=\(items.joined(separator: ", ")) tip=\(cell.debugTip) icon=\(cell.debugIcon)"
    }

    /// Scenarios (#1172): over 2.5 s of a running download, how many tip anchors left the window (each one restarts the
    /// hovered row's wait, so a tip that waits 1.6 s never showed) and how many reloads kept the rows in place.
    func debugTipStays(_ done: @escaping (String) -> Void) {
        guard rows.contains(where: { if case .download(.live) = $0 { return true } else { return false } }) else { return done("no running download") }
        let detaches = ArcTooltipAnchorView.debugDetaches, inPlace = Self.debugInPlaceRefreshes
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            let tip = self?.firstDownloadCell?.debugTip ?? "none"
            done("detached=\(ArcTooltipAnchorView.debugDetaches - detaches) inPlace=\(Self.debugInPlaceRefreshes - inPlace) tip=\(tip)")
        }
    }

    private var firstDownloadCell: LibraryItemCell? {
        guard let i = rows.firstIndex(where: { if case .download = $0 { return true } else { return false } }) else { return nil }
        return table.view(atColumn: 0, row: i, makeIfNecessary: false) as? LibraryItemCell
    }

    /// Scenarios (#2320): a Filter chip clicked ("auto", "manual", "little", "space:<id>"), as the panel's click sends it:
    /// the chips picked after it and how many rows show, "closed=manual places=little rows=1".
    func debugFilterChip(_ id: String) -> String {
        guard page == .archive else { return "not archived tabs" }
        toggleChip(id)
        let closed = [(ArchiveFilter.Closed.auto, "auto"), (.manual, "manual")].filter { archiveFilter.closed.contains($0.0) }.map(\.1)
        let places = archiveFilter.places.map { place -> String in
            switch place {
            case .littleWindow: "little"
            case .space(let id): store.space(id)?.title ?? id.uuidString
            }
        }.sorted()
        let shown = rows.filter { if case .archived = $0 { return true } else { return false } }.count
        return "closed=\(closed.joined(separator: ",")) places=\(places.joined(separator: ",")) rows=\(shown)"
    }

    /// Scenarios: the files the Media grid shows, newest first.
    var debugMediaFiles: [MediaLibrary.File] {
        rows.flatMap { row -> [MediaLibrary.File] in if case .media(let files) = row { files } else { [] } }
    }

    /// Scenarios: a Media tile's menu, as its right-click opens it, or its preview, as a click opens it.
    func debugMediaMenu(_ name: String) -> NSMenu? {
        debugMediaFiles.first { $0.name == name }.map { MediaMenu.make(for: $0, store: store) }
    }

    func debugMediaPreview(_ name: String) -> Bool {
        let files = debugMediaFiles
        guard let window, let index = files.firstIndex(where: { $0.name == name }) else { return false }
        MediaPreviewController.shared.show(files, at: index, from: nil, over: window) { nil }
        return true
    }

    /// Scenarios: the archived row whose address holds `text`, its Restore pressed as the button's click sends it.
    func debugRestore(_ text: String) -> String {
        guard let i = rows.firstIndex(where: { if case .archived(let e) = $0 { return e.item.tab?.url.contains(text) == true } else { return false } })
        else { return "no row" }
        table.scrollRowToVisible(i)
        guard let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? LibraryItemCell else { return "no cell" }
        cell.debugRestore()
        return "pressed"
    }
    private let empty = LibraryEmptyView()
    private var mediaCard: NSHostingView<MediaOptInCard>?

    init(page: LibraryPage, store: SidebarStore, actions: SidebarActions, favicons: FaviconCache) {
        self.page = page
        self.store = store
        self.actions = actions
        self.favicons = favicons
        super.init(frame: .zero)
        searchBox.wantsLayer = true
        searchBox.layer?.cornerRadius = 12
        searchBox.layer?.cornerCurve = .continuous
        addSubview(searchBox)
        searchGlyph.image = SidebarSymbols.image("magnifyingglass", size: 15)
        searchGlyph.imageScaling = .scaleNone
        searchBox.addSubview(searchGlyph)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.placeholderString = page.searchPrompt
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        searchBox.addSubview(field)
        menuButton.wantsLayer = true
        menuButton.layer?.cornerRadius = 12
        menuButton.layer?.cornerCurve = .continuous
        // Arc's Filter button: a line.3 circle and "Filter", 73 × 36 pt.
        menuGlyph.image = SidebarSymbols.image("line.3.horizontal.decrease.circle", size: 15)
        menuGlyph.imageScaling = .scaleNone
        menuGlyph.frame = NSRect(x: 8.5, y: 0, width: 18, height: 36)
        menuButton.addSubview(menuGlyph)
        filterLabel.stringValue = L10n.tr("Filter")
        menuButton.addSubview(filterLabel)
        menuButton.setAccessibilityElement(true)
        menuButton.setAccessibilityRole(.button)
        menuButton.setAccessibilityLabel(L10n.tr("Filter"))
        addSubview(menuButton)
        let column = NSTableColumn(identifier: .init("row"))
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        // An easel's tile grows past its row under the pointer (EaselTileHover); the list's own
        // edge still clips what scrolls out.
        table.clipsToBounds = false
        table.selectionHighlightStyle = .none
        table.style = .plain
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.menu = NSMenu()
        table.menu?.delegate = self
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        scroll.automaticallyAdjustsContentInsets = false
        addSubview(scroll)
        addSubview(empty)
        observe()
        scrollHover = PointerHover.followScrolling(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let scrollHover { NotificationCenter.default.removeObserver(scrollHover) }
        if let mediaHiddenObserver { NotificationCenter.default.removeObserver(mediaHiddenObserver) }
        // Its files and its walk, if one waits, are no one's now.
        easelScan?.cancel()
        let page = mediaPage
        Task { @MainActor in MediaScanner.shared.forget(page) }
    }

    override var isFlipped: Bool { true }

    func animateEmptyAppearance() { empty.animateAppearance() }

    func focusSearch() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window else { return }
            // Media's first visit has no search yet, and Spaces hides it: the window takes the keys from the page, so Esc
            // still leaves the Library, and ⌘Z brings a deleted space back instead of undoing in a field no one sees (#2320).
            w.makeFirstResponder(self.mediaCard?.isHidden == false || self.isHiddenOrHasHiddenAncestor ? nil : self.field)
        }
    }

    private func observe() {
        withObservationTracking {
            _ = store.shownArchive
            _ = DownloadHistory.shared.entries
            _ = DownloadHistory.shared.live
            _ = DownloadHistory.shared.thumbnails.count
            _ = MediaScanner.shared.generation
            _ = BoostStore.shared.boosts
            // An easel made, renamed or deleted, or a capture sent to one (it was only the archive
            // changing, when a tab closed, that brought a new easel onto the page).
            _ = EaselFiles.Changes.shared.count
            _ = store.settings.mediaLibraryEnabled
            _ = store.settings.mediaFolders
            _ = MediaIntroduction.shared.closed
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        // Drawn on or renamed, an easel is written 0.4 s later or as its tab closes: whatever brings the list back here
        // reads the files again. Typing in the search field doesn't.
        easelRevision = nil
        reload()
    }

    private var needle: String { query.lowercased().trimmingCharacters(in: .whitespaces) }

    /// A page owns one index, read again when something it observes changes. Typing filters the last scan.
    private func scanEaselsIfNeeded() {
        let revision = EaselFiles.Changes.shared.count
        guard easelRevision != revision else { return }
        easelRevision = revision
        easelScan?.cancel()
        let folder = AppPaths.file(SettingsSync.easelsName)
        easelScan = Task.detached(priority: .userInitiated) { [weak self] in
            let entries = EaselFolder.entries(in: folder)
            await self?.showEasels(entries, revision: revision)
        }
    }

    private func showEasels(_ entries: [EaselEntry], revision: Int) {
        guard !Task.isCancelled, page == .easels, revision == EaselFiles.Changes.shared.count else { return }
        easelScan = nil
        easelEntries = entries
        reload()
    }

    private func reload(pageChanged: Bool = false) {
        if pageChanged {
            easelScan?.cancel()
            easelScan = nil
            easelEntries = nil
            easelRevision = nil
        }
        var out: [Row] = []
        mediaCard?.isHidden = true
        searchBox.alphaValue = 1
        if page != .media || !store.settings.mediaLibraryEnabled { MediaScanner.shared.rest(mediaPage) }
        switch page {
        case .media:
            switch mediaContent {
            case .files: break
            case .introduction:
                showMediaCard()
                empty.show(symbol: "photo.on.rectangle", title: "", detail: nil)
            case .nothing: showEmptyMedia(scanned: [])
            }
            guard mediaContent == .files else { break }
            // Read again whenever the page shows, a search changes or the folders change; the scan is
            // cheap, off the main thread, and reads only the folders ticked.
            // The search goes into the scan, so it finds what is older than the newest 500 too.
            MediaScanner.shared.rescan(store.settings.mediaFolders, query: query, hidden: Set(store.settings.mediaHidden), for: mediaPage)
            if mediaHiddenObserver == nil {
                mediaHiddenObserver = NotificationCenter.default.addObserver(forName: MediaPreviewController.hidden, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if self?.page == .media { self?.reload() } }
                }
            }
            let all = MediaScanner.shared.files(for: mediaPage)
            let shown = MediaLibrary.shown(all, query: query, hidden: Set(store.settings.mediaHidden))
            out = MediaLibrary.rows(shown).map { .media($0) }
            showEmptyMedia(scanned: all)
        case .downloads:
            // Running, failed and cancelled downloads too, as in the tray (#245).
            let all = DownloadHistory.shared.library(query: "", incognito: incognito)
            let shown = (needle.isEmpty ? all : DownloadHistory.shared.library(query: query, incognito: incognito)).filter {
                guard case .finished(let e) = $0 else { return downloadFilter.isEmpty }
                return downloadFilter.shows(profile: e.profile ?? "Default")
            }
            for (label, indices) in Self.grouped(shown, date: \.date) {
                out.append(.header(label))
                for i in indices { out.append(.download(shown[i])) }
            }
            // Arc's words.
            empty.show(symbol: "arrow.down.circle", title: all.isEmpty ? L10n.tr("Nothing here yet!") : L10n.tr("No matches"),
                       detail: all.isEmpty ? L10n.tr("Come back after you’ve found some cool stuff to save.") : nil)
        case .easels:
            scanEaselsIfNeeded()
            guard let scanned = easelEntries else { break }
            let all = EaselFiles.all(onDisk: scanned)
            // An open easel's name stays once its canvas has gone, also when the scan came before the file had it.
            easelEntries = all
            let text = needle
            let entries = text.isEmpty ? all : all.filter { $0.title.lowercased().contains(text) }
            // Arc: one grid, newest edit first, two to a row, no day headers.
            out = stride(from: 0, to: entries.count, by: 2).map { .easels(Array(entries[$0..<min($0 + 2, entries.count)])) }
            // Arc's empty Easels page: "Out of ideas!"
            empty.show(symbol: "pencil.and.scribble", title: all.isEmpty ? L10n.tr("Out of ideas!") : L10n.tr("No matches"),
                       detail: all.isEmpty ? L10n.tr("Choose File ▸ New Easel to create a new Easel.") : nil)
        case .boosts:
            let all = BoostStore.shared.boosts
            let shown = needle.isEmpty ? all : all.filter { $0.name.lowercased().contains(needle) || $0.host.contains(needle) }
            out = shown.sorted { $0.host < $1.host }.map { .boost($0) }
            // Arc's empty Boosts page.
            empty.show(symbol: "paintbrush.pointed", title: all.isEmpty ? L10n.tr("Nothing Boosted Yet!") : L10n.tr("No matches"),
                       detail: all.isEmpty ? L10n.tr("Type “New Boost” in the command bar on any site to make your own.") : nil)
        case .spaces:
            break
        case .archive:
            let filter = archiveFilter
            let text = needle
            let archive = store.shownArchive
            let shown = text.isEmpty && filter.isEmpty ? archive : archive.filter {
                filter.shows($0) && (text.isEmpty || $0.item.displayTitle.lowercased().contains(text)
                    || ($0.item.tab?.url.lowercased().contains(text) ?? false))
            }
            let groups = Self.grouped(shown, date: \.archivedAt)
            out.reserveCapacity(shown.count + groups.count)
            for (label, indices) in groups {
                out.append(.header(label))
                for i in indices { out.append(.archived(shown[i])) }
            }
            empty.show(symbol: "archivebox", title: store.shownArchive.isEmpty ? L10n.tr("Nothing here yet!") : L10n.tr("No matches"),
                       detail: store.shownArchive.isEmpty ? L10n.tr("Tabs you close end up here.") : nil)
        }
        let inPlace = !pageChanged && (page == .downloads || page == .boosts)
            && ListRefresh.inPlace(old: rows.map(\.refreshKey), new: out.map(\.refreshKey))
        rows = out
        needsLayout = true
        let wasHidden = empty.isHidden
        empty.isHidden = !out.isEmpty || (page == .media && mediaContent == .introduction) || (page == .easels && easelEntries == nil)
        if empty.isHidden {
            empty.cancelAppearance()
        } else if wasHidden || pageChanged {
            empty.animateAppearance()
        }
        scroll.isHidden = out.isEmpty
        // Progress tips and Boost switch animations need their visible rows to survive model updates.
        if inPlace { refreshVisibleRows() } else { table.reloadData() }
        refresh()
    }

    private func refreshVisibleRows() {
        let visible = table.rows(in: table.visibleRect)
        for i in visible.location..<(visible.location + visible.length) where rows.indices.contains(i) {
            let view = table.view(atColumn: 0, row: i, makeIfNecessary: false)
            switch (rows[i], view) {
            case (.download(let entry), let cell as LibraryItemCell):
                cell.showDownload(entry, colors: colors)
            case (.boost(let boost), let cell as BoostRowCell):
                configure(cell, for: boost)
            default: break
            }
        }
        Self.debugInPlaceRefreshes += 1
    }

    /// For scenarios (#1172): how many reloads refreshed the rows in place.
    static var debugInPlaceRefreshes = 0

    private func configure(_ cell: BoostRowCell, for boost: Boost) {
        cell.show(boost, icon: boostIcon(boost), ink: colors.isDark ? .white : .black,
                  hoverFill: colors.hoverFill, tint: switchTint, knob: switchKnob)
        cell.open = { [actions] in actions.openBoost(boost) }
    }

    private func refresh() {
        let ink: NSColor = colors.isDark ? .white : .black
        searchBox.layer?.backgroundColor = ink.withAlphaComponent(0.08).cgColor
        searchGlyph.contentTintColor = ink.withAlphaComponent(0.5)
        field.textColor = colors.textPrimary
        // Picked chips show on the button: Arc's dark pill.
        menuButton.layer?.backgroundColor = (filterActive ? ink.withAlphaComponent(colors.isDark ? 0.85 : 0.68) : ink.withAlphaComponent(0.08)).cgColor
        let label = filterActive ? (colors.isDark ? NSColor.black : NSColor.white) : ink.withAlphaComponent(0.7)
        menuGlyph.contentTintColor = label
        filterLabel.textColor = label
        empty.ink = ink
        if let mediaCard, mediaCard.rootView.dark != colors.isDark { mediaCard.rootView.dark = colors.isDark }
    }

    private var mediaContent: MediaLibrary.Content {
        MediaLibrary.content(enabled: store.settings.mediaLibraryEnabled, introductionClosed: MediaIntroduction.shared.closed)
    }

    private func showEmptyMedia(scanned: [MediaLibrary.File]) {
        let state = MediaLibrary.emptyState(scanned: scanned, query: query)
        empty.show(symbol: "photo.on.rectangle", title: state.title,
                   detail: state.explains ? L10n.tr("Screenshots, pictures and videos in the folders you show appear here.") : nil)
    }

    /// Scenarios (#2320): what Media shows, its introduction's × pressed first with `close`.
    func debugMediaIntroduction(close: Bool) -> String {
        guard page == .media else { return "not media" }
        if close { mediaCard?.rootView.close() }
        let card = mediaCard?.isHidden == false
        return "card=\(card ? 1 : 0) empty=\(empty.isHidden ? "-" : empty.debugTitle) search=\(searchBox.alphaValue)"
    }

    /// Arc's opt-in card, over the page until Show Media or its × is pressed.
    private func showMediaCard() {
        let card = MediaOptInCard(dark: colors.isDark, close: { MediaIntroduction.shared.closed = true }) { [store] in store.settings.mediaLibraryEnabled = true }
        if let mediaCard { mediaCard.rootView = card } else {
            let host = NSHostingView(rootView: card)
            addSubview(host)
            mediaCard = host
        }
        mediaCard?.isHidden = false
        searchBox.alphaValue = 0.5
        needsLayout = true
    }

    private static func grouped<T>(_ items: [T], date: KeyPath<T, Date>) -> [(String, [Int])] {
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = L10n.dateLocale()
        df.dateStyle = .medium
        return LibraryDayGroups.group(items, date: date, calendar: cal) { d in
            cal.isDateInToday(d) ? L10n.tr("Today") : (cal.isDateInYesterday(d) ? L10n.tr("Yesterday") : df.string(from: d))
        }
    }

    override func layout() {
        super.layout()
        // The header starts 10 pt down, 7 pt in and ends 8 pt from the right.
        // Downloads and Archived Tabs have Filter beside the search field.
        let w = bounds.width
        menuButton.isHidden = !hasFilter || filtering
        searchBox.isHidden = filtering
        let labelSize = filterLabel.attributedStringValue.size()
        let fw = LibraryFilterButton.filter.width(labelWidth: labelSize.width, availableWidth: w - 18)
        searchBox.frame = NSRect(x: 7, y: LibraryMetrics.searchTop, width: max(0, w - 7 - 8 - (hasFilter ? 3 + fw : 0)), height: LibraryMetrics.searchHeight)
        menuButton.frame = NSRect(x: w - 8 - fw, y: searchBox.frame.minY, width: fw, height: searchBox.frame.height)
        let labelHeight = ceil(filterLabel.intrinsicContentSize.height)
        filterLabel.frame = NSRect(x: 27, y: (36 - labelHeight) / 2, width: max(0, fw - 35), height: labelHeight)
        let gw = searchGlyph.image?.size.width ?? 18
        searchGlyph.frame = NSRect(x: 13, y: 0, width: gw, height: 36)
        let fh = ceil(field.intrinsicContentSize.height)
        let fx: CGFloat = 44
        field.frame = NSRect(x: fx - SidebarText.inset, y: (36 - fh) / 2, width: max(0, searchBox.bounds.width - fx - 12) + 2 * SidebarText.inset, height: fh)
        // Arc leaves room between the search and the first item (Arc 1.172.1, 8 Nov 2026, 2x stills):
        // 10.5 pt to a boost's card, 14 pt to a Media tile and 15 pt to an Easel; 10 pt before the grouped list.
        let gap: CGFloat
        switch rows.first {
        case .media?: gap = 14
        case .easels?: gap = 15
        case nil: gap = 0
        default: gap = 10
        }
        var top: CGFloat = 46
        if let host = filterHost {
            if host.rootView.width != w { host.rootView = filterPanel() }
            let h = host.fittingSize.height
            host.frame = NSRect(x: 0, y: 0, width: w, height: h)
            top = h + 4
        }
        // Media and Easels tiles grow under the pointer. The list starts that much higher
        // with its first row where it was, so the top row's tiles aren't cut off by the list's edge.
        var room: CGFloat = page == .media && !rows.isEmpty ? MediaTile.hoverOverhang(side: MediaGridMetrics.mediaTile(width: w)) : 0
        if case .easels? = rows.first { room = EaselTileHover.overhang(side: MediaGridMetrics.tile(width: w)) }
        let mediaGrid: Bool
        if case .media? = rows.first { mediaGrid = true } else { mediaGrid = false }
        let bottomInset: CGFloat = mediaGrid ? 0 : 12
        scroll.frame = NSRect(x: mediaGrid ? -MediaGridMetrics.viewportOffset : 0, y: top + gap - room,
                              width: w, height: max(0, bounds.height - top - gap + room))
        if scroll.contentInsets.top != room || scroll.contentInsets.bottom != bottomInset {
            let atTop = scroll.contentView.bounds.minY <= -scroll.contentInsets.top + 0.5
            scroll.contentInsets = NSEdgeInsets(top: room, left: 0, bottom: bottomInset, right: 0)
            if atTop {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -room))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        table.tableColumns.first?.width = w
        if w != gridWidth {
            gridWidth = w
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        }
        empty.frame = scroll.frame
        let start = searchBox.frame.maxY + 10
        mediaCard?.frame = NSRect(x: 0, y: start, width: w, height: max(0, bounds.height - start))
    }

    // MARK: Search

    func controlTextDidChange(_ obj: Notification) {
        query = field.stringValue
        reload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { onEscape(); return true }
        return false
    }

    // MARK: ⋯ menu (Arc's Filter button; Cra's holds the page's actions)

    /// Arc's "Show media" folders (its Library button's right-click menu; Cra's Media button).
    static func mediaFoldersMenu(_ store: SidebarStore) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: L10n.tr("Show media"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for f in MediaLibrary.Folder.allCases {
            let on = store.settings.mediaFolders.contains(f)
            MenuItems.add(menu, f.title, on: on) {
                if on { store.settings.mediaFolders.removeAll { $0 == f } } else { store.settings.mediaFolders.append(f) }
            }
        }
        if store.settings.mediaLibraryEnabled {
            menu.addItem(.separator())
            MenuItems.add(menu, L10n.tr("Hide Media")) { store.settings.mediaLibraryEnabled = false }
        }
        return menu
    }

    /// A rail button's right-click: Media's folders (Arc's Library button menu), and what Cra's ⋯
    /// held before Arc's Filter took its place (Open Downloads Folder, Clear Archive).
    static func pageMenu(_ page: LibraryPage, store: SidebarStore, profile: String?, window: NSWindow?) -> NSMenu? {
        switch page {
        case .media: return mediaFoldersMenu(store)
        case .downloads:
            let m = NSMenu()
            MenuItems.add(m, L10n.tr("Open Downloads Folder")) {
                NSWorkspace.shared.open(DownloadDestinations.folder(profileID: DownloadDestinations.profileID(profilePath: profile)))
            }
            return m
        case .archive:
            let m = NSMenu()
            m.autoenablesItems = false
            MenuItems.add(m, L10n.tr("Clear Archive"), enabled: !store.shownArchive.isEmpty) { SidebarMenus.confirmClearArchive(store, in: window) }
            return m
        default: return nil
        }
    }

    // MARK: Filter (Arc's, on Archived Tabs and Downloads)

    private var archiveFilter = ArchiveFilter()
    private var downloadFilter = DownloadFilter()
    private var filtering = false { didSet { showFilterPanel() } }
    private var filterHost: NSHostingView<LibraryFilterPanel>?

    private var hasFilter: Bool { page == .archive || page == .downloads }
    private var filterActive: Bool { page == .archive ? !archiveFilter.isEmpty : page == .downloads ? !downloadFilter.isEmpty : false }

    private func filterPanel() -> LibraryFilterPanel {
        typealias Chip = LibraryFilterPanel.Chip
        var sections: [LibraryFilterPanel.Section] = []
        if page == .archive {
            let f = archiveFilter
            sections.append(.init(title: L10n.tr("How was the tab closed?"), chips: [
                Chip(id: "auto", label: L10n.tr("Auto-Closed"), on: f.closed.contains(.auto)),
                Chip(id: "manual", label: L10n.tr("Manually Closed"), on: f.closed.contains(.manual)),
            ]))
            var places = [Chip(id: "little", label: L10n.tr("Little Window"), on: f.places.contains(.littleWindow))]
            for id in store.spaceOrder {
                guard let sp = store.space(id) else { continue }
                places.append(Chip(id: "space:" + id.uuidString, label: sp.title, icon: SpaceMenuIcon.image(for: sp),
                                   on: f.places.contains(.space(id))))
            }
            sections.append(.init(title: L10n.tr("Where was the tab?"), chips: places))
        } else {
            var chips = [Chip(id: "Default", label: store.profileName(nil), on: downloadFilter.profiles.contains("Default"))]
            for p in store.profiles { chips.append(Chip(id: p.directoryName, label: p.name, on: downloadFilter.profiles.contains(p.directoryName))) }
            sections.append(.init(title: L10n.tr("Profiles"), chips: chips))
        }
        return LibraryFilterPanel(title: page == .archive ? L10n.tr("Filter Archived Tabs") : L10n.tr("Filter Downloads…"), sections: sections, width: max(200, bounds.width),
                                  dark: colors.isDark, toggle: { [weak self] id in self?.toggleChip(id) },
                                  done: { [weak self] in self?.filtering = false })
    }

    private func toggleChip(_ id: String) {
        func flip<T: Hashable>(_ set: inout Set<T>, _ v: T) { if set.contains(v) { set.remove(v) } else { set.insert(v) } }
        if page == .archive {
            switch id {
            case "auto": archiveFilter.pick(.auto)
            case "manual": archiveFilter.pick(.manual)
            case "little": archiveFilter.toggle(.littleWindow)
            default: if let u = UUID(uuidString: String(id.dropFirst(6))) { archiveFilter.toggle(.space(u)) }
            }
        } else {
            flip(&downloadFilter.profiles, id)
        }
        filterHost?.rootView = filterPanel()
        reload()
    }

    private func showFilterPanel() {
        if filtering, hasFilter {
            let host = filterHost ?? NSHostingView(rootView: filterPanel())
            // The window's title bar is no inset here: the panel takes the search row's place.
            host.safeAreaRegions = []
            host.rootView = filterPanel()
            if filterHost == nil { addSubview(host); filterHost = host }
        } else {
            filterHost?.removeFromSuperview()
            filterHost = nil
            window?.makeFirstResponder(field)
        }
        searchBox.isHidden = filtering
        menuButton.isHidden = filtering || !hasFilter
        refresh()
        needsLayout = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard hasFilter, !filtering, menuButton.frame.contains(p) else { return super.mouseDown(with: event) }
        filtering = true
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        rowView.clipsToBounds = false
        // A reused row keeps the shade it had where it was: it takes the pointer's word where it is now (#1546).
        PointerHover.sweep(rowView)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 27 }
        // The list's own width: the table may not have its width yet when this is first asked.
        if case .media = rows[row] {
            let m = MediaGridMetrics.self
            return m.mediaTile(width: bounds.width) + (row == rows.count - 1 ? m.bottomPadding : m.rowGap)
        }
        if case .easels = rows[row] { return MediaGridMetrics.rowHeight(width: bounds.width) }
        return 56
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let label):
            let v = tableView.makeView(withIdentifier: .init("header"), owner: nil) as? LibraryHeaderCell ?? LibraryHeaderCell()
            v.identifier = .init("header")
            v.show(label, ink: colors.isDark ? .white : .black)
            return v
        case .boost(let b):
            let v = tableView.makeView(withIdentifier: .init("boost"), owner: nil) as? BoostRowCell ?? BoostRowCell()
            v.identifier = .init("boost")
            configure(v, for: b)
            return v
        case .easels(let entries):
            let v = tableView.makeView(withIdentifier: .init("easels"), owner: nil) as? EaselRowCell ?? EaselRowCell()
            v.identifier = .init("easels")
            v.open = { [weak self] e in
                // Arc opens an easel picked here in Peek (its ⤢ makes it a tab); the Library stays.
                guard let self, let main = self.window?.windowController as? MainWindowController,
                      let app = NSApp.delegate as? AppDelegate else { return }
                app.openPeek(url: Easel(id: e.id).url, over: main)
                CraLog.note("easel opens in Peek")
            }
            v.share = { [weak self, actions] e in EaselShare.share(e.id, over: self?.window, toast: actions.showToast) }
            v.delete = { [weak self] e in self?.deleteEasel(e) }
            v.show(entries, ink: colors.isDark ? .white : .black)
            return v
        case .media(let files):
            let v = tableView.makeView(withIdentifier: .init("media"), owner: nil) as? MediaRowCell ?? MediaRowCell()
            v.identifier = .init("media")
            v.open = { [weak self, weak v] file, thumbnail in
                // Arc previews the pick over the dimmed window; the Library and the space stay as they were.
                guard let self, let window = v?.window else { return }
                let files = self.rows.flatMap { row -> [MediaLibrary.File] in if case .media(let f) = row { return f } else { return [] } }
                MediaPreviewController.shared.show(files, at: files.firstIndex(of: file) ?? 0, from: thumbnail, over: window) { [weak v] in
                    v?.thumbnailFrame(for: file)
                }
            }
            v.fileMenu = { [weak self, store] file in MediaMenu.make(for: file, store: store) { if $0 == .hide { self?.reload() } } }
            v.show(files, ink: colors.isDark ? .white : .black)
            return v
        case .download(let e):
            let v = tableView.makeView(withIdentifier: .init("item"), owner: nil) as? LibraryItemCell ?? LibraryItemCell()
            v.identifier = .init("item")
            v.previewDownload = { [weak self] in self?.previewDownload($0, from: $1) ?? false }
            v.showDownload(e, colors: colors)
            return v
        case .archived(let e):
            let v = tableView.makeView(withIdentifier: .init("item"), owner: nil) as? LibraryItemCell ?? LibraryItemCell()
            v.identifier = .init("item")
            v.showArchived(e, icon: favicons.image(forKey: e.item.tab?.faviconKey), colors: colors,
                           preview: { [actions] in actions.previewArchived(e) },
                           restore: { [actions] in actions.restoreArchived(e.id) },
                           remove: { [store] in store.removeFromArchive(e.id) })
            return v
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    /// A click on a download: a picture grows out of its row into Media's preview, as in Arc (#2320).
    private func previewDownload(_ entry: DownloadHistory.Entry, from tile: NSRect?) -> Bool {
        guard let window, FileManager.default.fileExists(atPath: entry.path) else { return false }
        let pictures = DownloadPreview.pictures(in: downloads)
        guard let index = pictures.firstIndex(where: { $0.path == entry.path }) else { return false }
        MediaPreviewController.shared.show(pictures, at: index, from: tile, over: window, hide: { [weak self] file in
            if let row = self?.downloads.first(where: { $0.path == file.path }) { DownloadHistory.shared.hide(row) }
        }) { [weak self] in
            self?.downloadCell(entry.path)?.tileOnScreen
        }
        return true
    }

    private var downloads: [DownloadHistory.Listed] { rows.compactMap { if case .download(let d) = $0 { return d } else { return nil } } }

    private func downloadCell(_ path: String) -> LibraryItemCell? {
        rows.firstIndex { if case .download(.finished(let e)) = $0 { return e.path == path } else { return false } }
            .flatMap { table.view(atColumn: 0, row: $0, makeIfNecessary: false) as? LibraryItemCell }
    }

    /// Scenarios (#2320): the download of that name clicked, an app it would open in named in cra.log instead.
    func debugDownloadClick(_ name: String) -> Bool {
        LibraryItemCell.openInApp = { CraLog.note("library download opens \($0.lastPathComponent) in its app") }
        guard let row = downloads.first(where: { $0.name == name }), let cell = downloadCell(row.path) else { return false }
        cell.click()
        return true
    }

    /// Library ▸ Easels ▸ Delete: asked first (its drawing and pictures go), its tabs close.
    private func deleteEasel(_ e: EaselEntry) {
        guard let window = window ?? AppDialog.parentWindow else { return }
        let dialog = AppDialog.easelDeletion()
        dialog.present(over: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, let app = NSApp.delegate as? AppDelegate else { return }
            app.closeEasel(e.id, closingTabs: self.actions.closeTab)
            EaselFiles.delete(e.id)
            CraLog.note("easel deleted")
            self.reload()
        }
    }

    /// The boost's site icon: the site's own, else that of a tab on it (icons are kept per page).
    private func boostIcon(_ b: Boost) -> NSImage? {
        if let i = favicons.image(for: "https://\(b.host)/") { return i }
        let key = store.allTabs().lazy.compactMap { $0.tab }.first { t in
            guard let host = URL(string: t.url)?.host?.lowercased() else { return false }
            return host == b.host || host.hasSuffix("." + b.host)
        }?.faviconKey
        if let i = favicons.image(forKey: key) { return i }
        // Never shown in a tab here: fetch the site's own icon, then draw the row again.
        SiteIconLoader.shared.want(.init(url: "https://\(b.host)/", iconKey: b.host, incognito: false), into: favicons) { [weak self] in self?.table.reloadData() }
        return nil
    }
}

extension LibraryListView: NSMenuDelegate {
    /// The row's context menu, built for the row under the pointer.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.menuRow
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .header, .media, .easels: break
        case .boost(let b) where BuiltInBoosts.isBuiltIn(b.id):
            // Cra's own Boosts (BuiltInBoosts) keep their name and stay: turning one off is all there is.
            MenuItems.add(menu, b.enabled ? L10n.tr("Turn Off") : L10n.tr("Turn On")) {
                guard var current = BoostStore.shared.boost(b.id) else { return }
                current.enabled.toggle()
                BoostStore.shared.update(current)
            }
        case .boost(let b):
            // Arc 1.172.1: Rename (in place) and Delete. Edit is Cra's own: what a click on the row does (Discussion #2358).
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? BoostRowCell
            let openBoost = actions.openBoost
            MenuItems.add(menu, L10n.tr("Edit Boost…")) { openBoost(b) }
            MenuItems.add(menu, L10n.tr("Rename")) { cell?.beginRename() }
            // Cra's own: the boost's look in a crabrowser.app link (SharedBoost), like Share Folder….
            let toast = actions.showToast
            MenuItems.add(menu, L10n.tr("Share Boost…"), enabled: BoostInstall.canShare(b)) { BoostInstall.share(b, toast: toast) }
            MenuItems.add(menu, L10n.tr("Delete")) { BoostStore.shared.delete(b.id) }
        case .archived(let e):
            let actions = actions, store = store
            MenuItems.add(menu, L10n.tr("Restore")) { actions.restoreArchived(e.id) }
            MenuItems.add(menu, L10n.tr("Copy Link")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(CleanURL.withoutTrackers(e.item.tab?.url ?? ""), forType: .string)
            }
            menu.addItem(.separator())
            MenuItems.add(menu, L10n.tr("Remove from Archive")) { store.removeFromArchive(e.id) }
        case .download(let d):
            // Arc's Download Context Menu, the tray's too (#272).
            DownloadRowMenu.fill(menu, for: d)
        }
    }
}

/// Arc draws no ring round the row a right-click is on: the table hands out the row's menu itself
/// (NSTableView's own path outlines the clicked row).
private final class LibraryTable: NSTableView {
    private(set) var menuRow = -1
    override func menu(for event: NSEvent) -> NSMenu? {
        menuRow = row(at: convert(event.locationInWindow, from: nil))
        guard let m = menu else { return nil }
        m.delegate?.menuNeedsUpdate?(m)
        return m.items.isEmpty ? nil : m
    }
}

private final class LibraryHeaderCell: NSView {
    private let label = NSTextField.sidebarLabel(size: 12, weight: .semibold)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ text: String, ink: NSColor) {
        label.stringValue = text
        label.textColor = ink.withAlphaComponent(0.6)
    }

    override func layout() {
        super.layout()
        // Arc 1.177 leaves 8 pt above the heading and 4 pt below its 15 pt line.
        label.frame = NSRect(x: 11 - SidebarText.inset, y: 8, width: bounds.width - 11, height: 15)
    }
}

/// A 56 pt card for a download or an archived tab, with a 24 pt slot for its artwork.
private final class LibraryItemCell: NSView, NSDraggingSource {
    private static let tileSide: CGFloat = 24
    private let card = FlippedView()
    private let tile = NSView()
    /// A running download's ring in the tile's place (#1172).
    private let progressBadge = DownloadProgressBadgeView(side: DownloadBin.rowBadgeSize)
    private let icon = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 14)
    private let detail = NSTextField.sidebarLabel(size: 12)
    private var tip: ArcTooltipAnchorView?
    private var colors = SidebarColors()
    /// A finished download's file: opened by a click, dragged out.
    private var download: DownloadHistory.Entry?
    private var isDownloadRow = false
    private var restore: (() -> Void)?
    /// A click on an archived tab's row, clear of its buttons: its page in a Peek, as in Arc (#2320).
    private var preview: (() -> Void)?
    /// An archived tab's hover buttons (Arc 1.172.1): the bin removes it from the archive, the
    /// curved arrow brings it back.
    private var remove: (() -> Void)?
    private let binButton = LibraryRowAction(symbol: "trash", label: L10n.tr("Delete"))
    private let restoreButton = LibraryRowAction(symbol: "arrow.uturn.backward", label: L10n.tr("Restore"))
    /// A download's ••• on hover (Arc 1.17x, #649): Arc's row menu from a click, as a right-click gives it.
    private let moreButton = LibraryRowAction(symbol: "ellipsis", label: L10n.tr("More"))
    private var listed: DownloadHistory.Listed?
    private var downAt: NSPoint?
    private var hovering = false { didSet { if hovering != oldValue { refreshHover(); needsLayout = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        card.wantsLayer = true
        card.layer?.cornerRadius = 12
        card.layer?.cornerCurve = .continuous
        addSubview(card)
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 6
        tile.layer?.cornerCurve = .continuous
        tile.layer?.masksToBounds = true
        tile.layer?.contentsGravity = .resizeAspectFill
        card.addSubview(tile)
        icon.imageScaling = .scaleProportionallyUpOrDown
        tile.addSubview(icon)
        progressBadge.isHidden = true
        card.addSubview(progressBadge)
        card.addSubview(title)
        card.addSubview(detail)
        [binButton, restoreButton, moreButton].forEach(card.addSubview)
    }

    /// The download's menu, as the ••• and a right-click show it (DownloadRowMenu, Arc's Download Context Menu).
    func downloadMenu() -> NSMenu? {
        guard let listed else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        DownloadRowMenu.fill(menu, for: listed)
        return menu
    }

    /// Scenarios (#649): the row as the pointer leaves it hovered, and whether its ••• shows.
    func debugHoverMore() -> Bool {
        hovering = true
        layoutSubtreeIfNeeded()
        return !moreButton.isHidden
    }

    /// Scenarios (#1172): the tip the row shows on hover, "none" without one.
    var debugTip: String { tip.map { $0.text.isEmpty ? "none" : $0.text } ?? "none" }
    /// Scenarios (#1172): what stands in the row's tile, a running download's ring or the file's picture.
    var debugIcon: String { progressBadge.isHidden ? "file" : "ring \(Int(progressBadge.side))pt" }

    /// Scenarios: an archived row's Restore, as its click sends it.
    func debugRestore() { restore?() }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func showArchived(_ e: ArchivedItem, icon image: NSImage?, colors: SidebarColors, preview: @escaping () -> Void,
                      restore: @escaping () -> Void, remove: @escaping () -> Void) {
        self.colors = colors
        download = nil
        listed = nil
        isDownloadRow = false
        progressBadge.isHidden = true
        self.preview = preview
        self.restore = restore
        self.remove = remove
        let ink: NSColor = colors.isDark ? .white : .black
        tile.layer?.contents = nil
        tile.layer?.backgroundColor = image == nil ? ink.withAlphaComponent(0.04).cgColor : nil
        icon.isHidden = image == nil
        icon.image = image
        title.stringValue = e.item.displayTitle
        title.lineBreakMode = .byTruncatingTail
        detail.stringValue = SuggestionEngine.humanURL(e.item.tab?.url ?? "")
        let url = e.item.tab?.url ?? ""
        if let tip { (tip.text, tip.keys) = (url, []) } else if !url.isEmpty { tip = ArcTooltipAnchorView.attach(to: self, help: url) }
        tip?.text = url
        apply(ink: ink)
    }

    /// A download on Library ▸ Downloads: a finished file (thumbnail, name, kind and site) or one still
    /// running, failed or cancelled (its type's icon, name, progress or what went wrong; #245).
    func showDownload(_ listed: DownloadHistory.Listed, colors: SidebarColors) {
        self.colors = colors
        isDownloadRow = true
        self.listed = listed
        preview = nil
        restore = nil
        remove = nil
        let ink: NSColor = colors.isDark ? .white : .black
        icon.isHidden = true
        let image: NSImage?
        var progress: Double?
        switch listed {
        case .finished(let e):
            download = e
            image = DownloadHistory.shared.thumbnail(for: e.path)
            // Arc's Library: the kind and the site it came from, not its age (#898).
            detail.stringValue = DownloadRowMenu.libraryDetail(for: e)
        case .live(let l):
            download = nil
            // Running: Arc's ring in the tile's place, as on the Library button (#1172); else the file type's icon.
            if case let .downloading(received, total, _) = l.row {
                image = nil
                progress = total > 0 ? Double(received) / Double(total) : 0
            } else {
                image = NSWorkspace.shared.icon(for: UTType(filenameExtension: (l.name as NSString).pathExtension) ?? .data)
            }
            detail.stringValue = DownloadRow.subtitle(l.row, now: Date())
        }
        progressBadge.isHidden = progress == nil
        if let progress { progressBadge.set(progress: progress) }
        if progress != nil {
            tile.layer?.contents = nil
            tile.layer?.backgroundColor = nil
        } else if let image {
            var rect = NSRect(x: 0, y: 0, width: Self.tileSide, height: Self.tileSide)
            let scale = window?.backingScaleFactor ?? 2
            tile.layer?.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
            tile.layer?.contentsScale = scale
            tile.layer?.backgroundColor = nil
        } else {
            tile.layer?.contents = nil
            tile.layer?.backgroundColor = ink.withAlphaComponent(0.04).cgColor
        }
        title.stringValue = listed.name
        title.lineBreakMode = .byTruncatingMiddle
        // A running download's speed on hover, Arc's tip off the row's corner (#1172).
        let speed: String? = if case .live(let l) = listed, case .downloading = l.row { DownloadRow.speedText(l.bytesPerSecond) } else { nil }
        if let speed, tip == nil { tip = ArcTooltipAnchorView.attach(to: self, help: speed) }
        tip?.text = speed ?? ""
        apply(ink: ink)
    }

    private func apply(ink: NSColor) {
        title.textColor = ink.withAlphaComponent(0.82)
        detail.textColor = ink.withAlphaComponent(0.55)
        binButton.ink = ink
        restoreButton.ink = ink
        moreButton.ink = ink
        refreshHover()
        needsLayout = true
    }

    private func refreshHover() {
        card.layer?.backgroundColor = (hovering ? colors.hoverFill : .clear).cgColor
    }

    override func layout() {
        super.layout()
        // Arc's card is 8 pt in from either edge. Cra's list starts 1 pt to the right of Arc's.
        card.frame = bounds.insetBy(dx: 8, dy: 0).offsetBy(dx: -1, dy: 0)
        let h = card.bounds.height
        // Both page types align their text 44 pt into the card, 10 pt after the artwork.
        let t = Self.tileSide
        let x: CGFloat = 10
        tile.frame = NSRect(x: x, y: (h - t) / 2, width: t, height: t)
        let b = progressBadge.side
        progressBadge.frame = NSRect(x: tile.frame.midX - b / 2, y: tile.frame.midY - b / 2, width: b, height: b)
        icon.frame = NSRect(x: (t - 16) / 2, y: (t - 16) / 2, width: 16, height: 16)
        // Arc gives the trailing action the same space on its right as above and below.
        let showsButtons = hovering && remove != nil && !isDownloadRow
        let side = LibraryRowAction.side
        let inset = (h - side) / 2
        restoreButton.frame = NSRect(x: card.bounds.width - inset - side, y: inset, width: side, height: side)
        binButton.frame = restoreButton.frame.offsetBy(dx: -34, dy: 0)
        binButton.isHidden = !showsButtons
        restoreButton.isHidden = !showsButtons
        // Downloads uses the same trailing slot for its menu (#649).
        let showsMore = hovering && isDownloadRow && listed != nil
        moreButton.frame = restoreButton.frame
        moreButton.isHidden = !showsMore
        // HStack(spacing: 10) ends in a Spacer, so the text stops 10 + 8 pt short of the edge.
        let end = showsButtons ? binButton.frame.minX - 4 : showsMore ? moreButton.frame.minX - 8 : card.bounds.width - 18
        let tx = x + t + 10, tw = max(0, end - tx)
        // Arc centres the 17 and 15 pt lines with 2 pt between them.
        let top = (h - 34) / 2
        title.frame = NSRect(x: tx - SidebarText.inset, y: top, width: tw + 2 * SidebarText.inset, height: 17)
        detail.frame = NSRect(x: tx - SidebarText.inset, y: top + 19, width: tw + 2 * SidebarText.inset, height: 15)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, let download else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
        downAt = nil
        let item = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: download.path) as NSURL)
        item.setDraggingFrame(convert(tile.frame, from: card), contents: DownloadHistory.shared.thumbnail(for: download.path) ?? NSWorkspace.shared.icon(forFile: download.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer { downAt = nil }
        guard downAt != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        let p = card.convert(event.locationInWindow, from: nil)
        if !binButton.isHidden, binButton.frame.contains(p) { remove?(); return }
        // The ••• opens the row's menu where the click is, as Arc's does (#649).
        if !moreButton.isHidden, moreButton.frame.contains(p) {
            if let menu = downloadMenu() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        if !restoreButton.isHidden, restoreButton.frame.contains(p) { restore?(); return }
        click()
    }

    /// A finished picture in the Library's preview; false leaves the file to its app.
    var previewDownload: ((DownloadHistory.Entry, NSRect?) -> Bool)?
    /// Scenarios put a note in its place, so no app opens over the user's.
    static var openInApp: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func click() {
        guard let download else { preview?(); return }
        if previewDownload?(download, tileOnScreen) != true { Self.openInApp(URL(fileURLWithPath: download.path)) }
    }

    var tileOnScreen: NSRect? { window?.convertToScreen(tile.convert(tile.bounds, to: nil)) }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .generic] : .copy
    }
}

/// A Library row reveals its actions on row hover. Only the action under the pointer gets a wash.
private final class LibraryRowAction: NSImageView, PointerHovering {
    static let side: CGFloat = 32
    var ink = NSColor.black { didSet { if ink != oldValue { refresh() } } }
    private(set) var pointerHovered = false { didSet { if pointerHovered != oldValue { refresh() } } }

    init(symbol: String, label: String) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        imageScaling = .scaleNone
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        // Arc 1.177: a 13% wash and brighter ink on top of the row's own hover shade.
        SidebarHoverFade.fill(ink.withAlphaComponent(pointerHovered ? 0.13 : 0).cgColor, on: layer)
        contentTintColor = ink.withAlphaComponent(pointerHovered ? 0.92 : 0.60)
    }

    // The row owns clicks and drags, including the download menu's event location.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidHide() { pointerHovered = false }
    override func viewDidUnhide() { recheckPointer() }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackPointer() }
    override func mouseEntered(with event: NSEvent) { pointerHovered = true }
    override func mouseExited(with event: NSEvent) { pointerHovered = false }
    func pointerHoverChecked(_ inside: Bool) { pointerHovered = inside }
}

private final class LibraryEmptyView: NSView {
    private static let appearanceKey = "libraryEmptyAppearance"
    var ink = NSColor.white { didSet { refresh() } }
    private let glyph = NSImageView()
    private let title = NSTextField.sidebarLabel(size: 17, weight: .semibold)
    var debugTitle: String { title.stringValue }
    private let detail = NSTextField(wrappingLabelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
        title.alignment = .center
        addSubview(title)
        detail.font = .systemFont(ofSize: 14)
        detail.alignment = .center
        addSubview(detail)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animateAppearance()
    }

    func cancelAppearance() { layer?.removeAnimation(forKey: Self.appearanceKey) }

    func animateAppearance() {
        cancelAppearance()
        guard window != nil, !isHiddenOrHasHiddenAncestor, !ReduceMotion.isOn, let layer else { return }

        let rise = CASpringAnimation(keyPath: "position.y")
        rise.isAdditive = true
        rise.fromValue = 18
        rise.toValue = 0
        rise.stiffness = 330
        rise.damping = 23
        rise.duration = 0.36

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.14
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.33, 0, 0.30, 1)

        let entrance = CAAnimationGroup()
        entrance.animations = [rise, fade]
        entrance.duration = rise.duration
        layer.add(entrance, forKey: Self.appearanceKey)
    }

    func show(symbol: String, title text: String, detail d: String?) {
        glyph.image = SidebarSymbols.image(symbol, size: 48)
        title.stringValue = text
        detail.stringValue = d ?? ""
        detail.isHidden = d == nil
        refresh()
    }

    private func refresh() {
        glyph.contentTintColor = ink.withAlphaComponent(0.25)
        title.textColor = ink.withAlphaComponent(0.9)
        detail.textColor = ink.withAlphaComponent(0.7)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The Downloads empty glyph starts 35 pt above the Library's midpoint, including the image's top inset.
        let w = max(0, bounds.width - 32)
        let gh: CGFloat = 56
        let detailWidth = min(248, w)
        let dh = detail.isHidden ? 0 : ceil(detail.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: detailWidth, height: 200)).height ?? 17)
        let stackHeight = gh + 12 + 21 + (detail.isHidden ? 0 : 7 + dh)
        let middle = superview.map { convert(NSPoint(x: 0, y: $0.bounds.midY), from: $0).y } ?? bounds.midY
        var y = max(0, min(middle - 39, bounds.height - stackHeight))
        glyph.frame = NSRect(x: 16, y: y, width: w, height: gh)
        y += gh + 12
        title.frame = NSRect(x: 16, y: y, width: w, height: 21)
        y += 21 + 7
        detail.frame = NSRect(x: (bounds.width - detailWidth) / 2, y: y, width: detailWidth, height: dh)
    }
}

extension LibraryItemCell: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}

extension LibraryRailButton: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}
