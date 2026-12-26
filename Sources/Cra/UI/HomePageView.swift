import AppKit

/// Cra's home page (CraCore HomePage): what a card with nothing to show draws. The ⌘T bar's search, in the page, and
/// the sites visited most in the space's profile (FrequentSites), drawn by RiseHomeView. The search is the window's own
/// command bar: its controller, its field and its rows, so suggestions, switch-to-tab and commands all work here.
final class HomePageView: NSView, HomeDesignHost {
    let favicons: FaviconCache
    /// The card's appearance: white on Light, faint on Dark (CardVeil.noTabCard), not the theme's darkness.
    var light = true { didSet { view.light = light; appearance = NSAppearance(named: light ? .aqua : .darkAqua) } }
    var sites: [FrequentSites.Site] = [] { didSet { view.sites = sites } }
    var palette: [NSColor] = [] { didSet { view.palette = palette } }
    var ground: AskOnPageTone.RGB = (0.5, 0.5, 0.5) { didSet { view.ground = ground } }
    /// The search was asked for (a click on it, Return).
    var onSearch: (() -> Void)?
    /// Text typed while the page had the keys: open the search with it.
    var onType: ((String) -> Void)?
    /// A site was clicked, with the keys held (⌘ opens it behind, as a link would).
    var onOpen: ((FrequentSites.Site, NSEvent.ModifierFlags) -> Void)?
    /// A site's Hide.
    var onHide: ((FrequentSites.Site) -> Void)?
    /// The window's other tabs, for a design's "Open a tab or file" (id, title, favicon).
    var otherTabs: () -> [(id: UUID, title: String, icon: NSImage?)] = { [] }
    var onSwitchTab: ((UUID) -> Void)?
    var onOpenFile: (() -> Void)?
    /// What the extras show (CraCore HomeExtra), and what a click on one asks for.
    var extrasData: () -> HomeExtrasData = { HomeExtrasData() }
    var onExtra: ((HomeExtraAction) -> Void)?
    /// The space's background (#1684), for the corner button's Background menu.
    var currentBackground: () -> HomeBackground? = { nil }

    /// What's behind the page when its space has a background picture (#1684), under the design.
    let background = HomeBackgroundView()
    /// How the space's theme has the page drawn (syncHomePage); a background's look takes over while one is drawn.
    private var themeLook: (light: Bool, ground: AskOnPageTone.RGB) = (true, (0.5, 0.5, 0.5))

    private(set) var view: HomeDesignView
    private(set) var search: HomeSearch?
    var searching: Bool { search != nil }
    private var endObserver: NSObjectProtocol?

    init(favicons: FaviconCache) {
        self.favicons = favicons
        view = RiseHomeView()
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .aqua)
        install()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func install() {
        background.frame = bounds
        background.autoresizingMask = [.width, .height]
        background.onLook = { [weak self] in self?.applyLook() }
        addSubview(background)
        view.host = self
        view.light = light
        view.palette = palette
        view.ground = ground
        view.sites = sites
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    override func layout() {
        super.layout()
        view.frame = bounds
        background.frame = bounds
    }

    /// The theme's light and ground for the page (CraCore HomePage.drawsLight, .ground); drawn unless a background is.
    func setThemeLook(light: Bool, ground: AskOnPageTone.RGB) {
        themeLook = (light, ground)
        applyLook()
    }

    /// The space's background (nil: none), drawn behind the page.
    func showBackground(_ source: HomeBackgroundView.Source?) {
        background.show(source)
        applyLook()
    }

    /// A background drawn sets how the page reads on it (CraCore HomeBackground.look); otherwise the theme does.
    private func applyLook() {
        let look = background.look.map { (light: $0.light, ground: $0.ground) } ?? themeLook
        if light != look.light { light = look.light }
        if ground != look.ground { ground = look.ground }
    }

    /// The page came on screen; `first`: for the first time in this tab, so what plays in plays.
    func appear(first: Bool) {
        layoutSubtreeIfNeeded()
        view.appear(first: first)
    }

    /// The search opens in the page, on the window's bar `controller`.
    func beginSearch(_ controller: CommandBarController) {
        if search != nil { endSearch() }
        let s = HomeSearch(controller: controller, favicons: favicons)
        search = s
        view.searchBegan(s)
        // The field takes the keys as the search starts, in its place by then.
        layoutSubtreeIfNeeded()
        s.start()
        s.text.takeKeys()
        // A click elsewhere in the window takes the keys from the field: the search closes, as the bar does.
        endObserver = NotificationCenter.default.addObserver(forName: NSControl.textDidEndEditingNotification, object: s.field, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let s = self.search, s.controller.isOpen else { return }
                // Arrowing or a click on a row keeps the field; anything taking the keys ends it.
                DispatchQueue.main.async {
                    guard self.search === s, s.controller.isOpen, s.field.currentEditor() == nil else { return }
                    s.controller.close()
                }
            }
        }
    }

    func endSearch() {
        guard let s = search else { return }
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = nil
        search = nil
        s.stop()
        view.searchEnded()
    }

    /// The search in screen coordinates.
    var boxOnScreen: NSRect? {
        guard let window, !isHidden, view.searchFrame.width > 0 else { return nil }
        return window.convertToScreen(view.convert(view.searchFrame, to: nil))
    }

    /// A key typed on the page starts the search with it; the rest (⌘ shortcuts, arrows, Escape) goes on as before.
    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .function])
        if mods.isEmpty, let chars = event.characters, let first = chars.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(first), !chars.trimmingCharacters(in: .whitespaces).isEmpty {
            onType?(chars)
            return
        }
        if mods.isEmpty, event.keyCode == 36 || event.keyCode == 76 { onSearch?(); return }  // Return
        super.keyDown(with: event)
    }

    /// Icons that arrived after the sites were drawn.
    func refreshIcons() { view.refreshIcons() }

    // MARK: HomeDesignHost

    func designSearch() { onSearch?() }
    func designOpen(_ site: FrequentSites.Site, _ mods: NSEvent.ModifierFlags) { onOpen?(site, mods) }
    func designHide(_ site: FrequentSites.Site) { onHide?(site) }
    func designExtras() -> HomeExtrasData { extrasData() }
    func designExtra(_ action: HomeExtraAction) { onExtra?(action) }
    func designBackground() -> HomeBackground? { currentBackground() }

    /// The extras' content changed (Today's Tabs came back, a track paused): the design shows it again.
    func extrasChanged() { view.extrasChanged() }

    func debugPressMenu(_ path: [String]) -> String { view.debugPressMenu(path) }
    var debugScope: String { (view as? RiseHomeView)?.debugScope ?? "none" }
    func debugRemove(_ text: String) -> NSView? { (view as? RiseHomeView)?.debugRemove(text) }
    func debugScroll(_ points: Int32) -> String { (view as? RiseHomeView)?.debugScroll(points) ?? "none" }
    func debugPressSiteMenu(host: String, item: String) -> String {
        (view as? RiseHomeView)?.debugPressSiteMenu(host: host, item: item) ?? "no cards"
    }

    /// cra://debug?homePage= (scenario home-page): what the page shows, in its card's coordinates.
    var debugSummary: [String: Any] {
        func r(_ f: NSRect) -> [Double] { [f.minX, f.minY, f.width, f.height].map { Double($0) } }
        var d: [String: Any] = [
            "light": light,
            "box": r(view.searchFrame),
            "tiles": view.siteControls.filter { !$0.isHidden && $0.clickable }.map { ["host": $0.site.host, "title": $0.site.title, "frame": r($0.frame)] },
            "sites": sites.map(\.host),
        ]
        for (k, v) in view.debugExtra { d[k] = v }
        return d
    }
}
