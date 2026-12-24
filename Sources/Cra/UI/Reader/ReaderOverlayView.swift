import AppKit
import WebKit

/// Reader on the Mac (#1202): the page's article alone (CraCore ReaderArticle), over the page in its card, the
/// way the iPhone's Reader lies over its page. The page stays loaded underneath with its history and scroll; ⌥⌘R,
/// View ▸ Hide Reader, the ✕ or Escape go back to it. A web view of its own, with page scripts off, no storage and
/// a policy that loads nothing but pictures; a clicked link leaves Reader and opens in the tab (⌘-click: a new tab
/// behind). The Aa button holds the reading settings, one set for the whole app (ReaderSettings).
@MainActor
final class ReaderOverlayView: NSView, WKNavigationDelegate, WKUIDelegate {
    let tabID: UUID
    let article: ReaderArticle
    private(set) var settings: ReaderSettings
    /// What the web view shows: the article's own page.
    private let web: ReaderWebView
    private let buttons = NSView()
    private let aa: ReaderChromeButton
    private let close: ReaderChromeButton
    /// The first load is the article; anything after it is a link followed, which goes to the tab.
    private var loadedArticle = false
    /// A link was clicked: where, and whether in a new tab (⌘ or the middle button).
    var onLink: (URL, Bool) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    /// The Aa menu changed a setting.
    var onSettings: (ReaderSettings) -> Void = { _ in }
    private var appearanceObservation: NSKeyValueObservation?
    private var popover: NSPopover?

    /// Every reader on screen, so a setting changed in one restyles them all.
    private static let live = NSHashTable<ReaderOverlayView>.weakObjects()

    init(tabID: UUID, article: ReaderArticle, settings: ReaderSettings) {
        self.tabID = tabID
        self.article = article
        self.settings = settings
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        web = ReaderWebView(frame: .zero, configuration: configuration)
        aa = ReaderChromeButton(symbol: "textformat.size", help: L10n.tr("Reader Settings"))
        close = ReaderChromeButton(symbol: "xmark", help: L10n.tr("Hide Reader (⌥⌘R)"))
        super.init(frame: .zero)
        wantsLayer = true
        web.navigationDelegate = self
        web.uiDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.setAccessibilityIdentifier("reader")
        web.onEscape = { [weak self] in self?.onClose() }
        addSubview(web)
        buttons.wantsLayer = true
        buttons.addSubview(aa)
        buttons.addSubview(close)
        addSubview(buttons)
        aa.action = { [weak self] in self?.showSettings() }
        close.action = { [weak self] in self?.onClose() }
        // Room above the title for the buttons, which stay at the top right.
        web.loadHTMLString(article.page(settings: settings, top: 56), baseURL: nil)
        Self.live.add(self)
        refreshAppearance()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refreshAppearance() }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Reader"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A press here is never a window drag, as on the page it covers.
    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        web.frame = bounds
        let size: CGFloat = 28, gap: CGFloat = 4, inset: CGFloat = 12
        let width = size * 2 + gap
        buttons.frame = NSRect(x: bounds.width - width - inset, y: bounds.height - size - inset, width: width, height: size)
        aa.frame = NSRect(x: 0, y: 0, width: size, height: size)
        close.frame = NSRect(x: size + gap, y: 0, width: size, height: size)
    }

    /// Keys go to the article: arrows, space and Page Down scroll it.
    func focus() {
        window?.makeFirstResponder(web)
    }

    var hasKeys: Bool { window?.firstResponder === web || (window?.firstResponder as? NSView)?.isDescendant(of: web) == true }

    // MARK: Settings

    /// A setting changed (here or in another reader): the page takes it in place, keeping its scroll.
    func apply(_ settings: ReaderSettings) {
        guard settings != self.settings else { return }
        self.settings = settings
        web.evaluateJavaScript(ReaderArticle.restyleScript(settings)) { _, _ in }
        refreshAppearance()
        (popover?.contentViewController as? ReaderSettingsController)?.show(settings)
    }

    static func applyEverywhere(_ settings: ReaderSettings) {
        for reader in live.allObjects { reader.apply(settings) }
    }

    /// Automatic follows the appearance pages get (the app's, which View ▸ Appearance can fix); the view's ground
    /// takes the theme's, so nothing white shows before the page paints.
    private func refreshAppearance() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let shown: Bool
        switch settings.theme {
        case .automatic: shown = dark
        case .light, .sepia: shown = false
        case .dark: shown = true
        }
        appearance = NSAppearance(named: shown ? .darkAqua : .aqua)
        layer?.backgroundColor = NSColor(hex: settings.colors(dark: dark).ground).cgColor
        for b in [aa, close] { b.tint = NSColor(hex: settings.colors(dark: dark).dim) }
    }

    private func showSettings() {
        if let popover, popover.isShown { popover.close(); return }
        let controller = ReaderSettingsController(settings: settings) { [weak self] s in self?.onSettings(s) }
        let p = NSPopover()
        p.behavior = .transient
        p.contentViewController = controller
        p.contentSize = controller.view.fittingSize
        p.show(relativeTo: aa.bounds, of: aa, preferredEdge: .minY)
        popover = p
    }

    /// The Aa menu, for checks without the pointer (cra://debug?readerSettings=).
    var settingsShown: Bool { popover?.isShown == true }

    // MARK: Reading the page, for cra://debug

    func evaluate(_ script: String, completion: @escaping (String) -> Void) {
        web.evaluateJavaScript(script) { value, error in
            completion(error.map { "error: \($0.localizedDescription)" } ?? value.map { "\($0)" } ?? "nil")
        }
    }

    // MARK: Links

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if !loadedArticle, action.navigationType == .other, action.request.url?.absoluteString == "about:blank" {
            return decisionHandler(.allow)
        }
        // Only the article's own page loads in here: a link goes to the tab, and nothing else navigates.
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            let newTab = action.modifierFlags.contains(.command) || action.buttonNumber == 2
            onLink(url, newTab)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadedArticle = true
    }

    /// The link menu's Open Link in New Window: a new tab behind, as ⌘-click.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { onLink(url, true) }
        return nil
    }
}

/// The reader's web view: Escape leaves Reader, as it leaves full screen.
final class ReaderWebView: WKWebView {
    var onEscape: () -> Void = {}

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty { return onEscape() }
        super.keyDown(with: event)
    }
}

/// The Aa and ✕ buttons at the reader's top right: a glyph on a round fill that shows under the pointer.
final class ReaderChromeButton: NSView {
    private let image = NSImageView()
    private var hovering = false { didSet { refresh() } }
    var action: () -> Void = {}
    var tint: NSColor = .secondaryLabelColor { didSet { refresh() } }

    init(symbol: String, help: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        toolTip = help
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        image.imageScaling = .scaleNone
        addSubview(image)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(help)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override func layout() { super.layout(); image.frame = bounds }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { action(); return true }

    private func refresh() {
        image.contentTintColor = tint
        layer?.backgroundColor = tint.withAlphaComponent(hovering ? 0.16 : 0).cgColor
    }
}

/// The Aa menu: font, text size, column width and the light, sepia or dark page, AppKit controls in a popover.
@MainActor
final class ReaderSettingsController: NSViewController {
    private var settings: ReaderSettings
    private let changed: (ReaderSettings) -> Void
    private let font = NSSegmentedControl()
    private let smaller = NSButton()
    private let larger = NSButton()
    private let sizeLabel = NSTextField(labelWithString: "")
    private let width = NSSegmentedControl()
    private let themes = NSStackView()

    init(settings: ReaderSettings, changed: @escaping (ReaderSettings) -> Void) {
        self.settings = settings
        self.changed = changed
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        font.segmentCount = ReaderSettings.Font.allCases.count
        for (i, f) in ReaderSettings.Font.allCases.enumerated() {
            font.setLabel(f.title, forSegment: i)
        }
        font.target = self
        font.action = #selector(pickFont)

        for (b, symbol, help, action) in [(smaller, "textformat.size.smaller", L10n.tr("Smaller Text"), #selector(shrink)),
                                          (larger, "textformat.size.larger", L10n.tr("Larger Text"), #selector(grow))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
            b.bezelStyle = .rounded
            b.toolTip = help
            b.target = self
            b.action = action
        }
        sizeLabel.alignment = .center
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let size = NSStackView(views: [smaller, sizeLabel, larger])
        size.spacing = 8

        width.segmentCount = ReaderSettings.Width.allCases.count
        for (i, w) in ReaderSettings.Width.allCases.enumerated() {
            width.setLabel(w.title, forSegment: i)
        }
        width.target = self
        width.action = #selector(pickWidth)

        themes.distribution = .fillEqually
        themes.spacing = 0
        for (index, theme) in ReaderSettings.Theme.allCases.enumerated() {
            let button = NSButton(title: theme.title, target: self, action: #selector(pickTheme(_:)))
            button.tag = index
            button.isBordered = false
            button.imagePosition = .imageAbove
            button.image = Self.swatch(theme, selected: false)
            button.font = .systemFont(ofSize: Design.TypeSize.caption)
            button.setAccessibilityLabel(theme.title)
            themes.addArrangedSubview(button)
        }
        for control in [font, width] {
            control.segmentDistribution = .fillEqually
        }
        let contentWidth: CGFloat = 288
        for button in [smaller, larger] {
            button.widthAnchor.constraint(equalToConstant: (contentWidth - 44 - 2 * size.spacing) / 2).isActive = true
        }
        let stack = NSStackView()
        stack.widthAnchor.constraint(equalToConstant: contentWidth + 32).isActive = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        func row(_ title: String, _ control: NSView) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            label.textColor = .secondaryLabelColor
            control.setAccessibilityLabel(title)
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(control)
            control.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
            stack.setCustomSpacing(14, after: control)
        }
        row(L10n.tr("Text Size"), size)
        row(L10n.tr("Font"), font)
        row(L10n.tr("Width"), width)
        row(L10n.tr("Page"), themes)
        view = stack
        show(settings)
    }

    func show(_ settings: ReaderSettings) {
        self.settings = settings
        guard isViewLoaded else { return }
        font.selectedSegment = ReaderSettings.Font.allCases.firstIndex(of: settings.font) ?? 0
        width.selectedSegment = ReaderSettings.Width.allCases.firstIndex(of: settings.width) ?? 1
        for case let button as NSButton in themes.arrangedSubviews {
            let theme = ReaderSettings.Theme.allCases[button.tag]
            let selected = theme == settings.theme
            button.image = Self.swatch(theme, selected: selected)
            button.setAccessibilitySelected(selected)
        }
        sizeLabel.stringValue = L10n.tr("\(Int(settings.shownSize)) pt")
        smaller.isEnabled = settings.canShrink
        larger.isEnabled = settings.canGrow
    }

    private func change(_ new: ReaderSettings) {
        show(new)
        changed(new)
    }

    /// cra://debug?readerMenu=<label>: the page's themes, the picked one starred, and how many controls are narrower
    /// than their text ("Automatic Light Sepia* Dark cut=0").
    var readout: String {
        view.setFrameSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let buttons = themes.arrangedSubviews.compactMap { $0 as? NSButton }
        let cut = (buttons + [font, width]).filter { $0.frame.width < $0.intrinsicContentSize.width }.count
        return buttons.map { $0.title + ($0.isAccessibilitySelected() ? "*" : "") }.joined(separator: " ") + " cut=\(cut)"
    }

    @objc private func pickFont() { var s = settings; s.font = ReaderSettings.Font.allCases[max(0, font.selectedSegment)]; change(s) }
    @objc private func pickWidth() { var s = settings; s.width = ReaderSettings.Width.allCases[max(0, width.selectedSegment)]; change(s) }
    @objc private func pickTheme(_ sender: NSButton) {
        var next = settings
        next.theme = ReaderSettings.Theme.allCases[sender.tag]
        change(next)
    }
    @objc private func shrink() { change(settings.smaller()) }
    @objc private func grow() { change(settings.larger()) }

    /// A dot in the theme's ground (Automatic: half light, half dark), ringed so a light one shows on a light menu.
    private static func swatch(_ theme: ReaderSettings.Theme, selected: Bool) -> NSImage {
        let light = NSColor(hex: ReaderSettings.lightColors.ground), dark = NSColor(hex: ReaderSettings.darkColors.ground)
        return NSImage(size: NSSize(width: 38, height: 38), flipped: false) { rect in
            if selected {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                NSColor.controlAccentColor.setStroke()
                ring.lineWidth = 2
                ring.stroke()
            }
            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 5, dy: 5))
            switch theme {
            case .automatic:
                light.setFill(); dot.fill()
                NSGraphicsContext.saveGraphicsState()
                dot.addClip()
                dark.setFill()
                NSRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            case .light: light.setFill(); dot.fill()
            case .sepia: NSColor(hex: ReaderSettings.sepiaColors.ground).setFill(); dot.fill()
            case .dark: dark.setFill(); dot.fill()
            }
            NSColor(white: 0.5, alpha: 0.5).setStroke()
            dot.lineWidth = 1
            dot.stroke()
            return true
        }
    }
}
