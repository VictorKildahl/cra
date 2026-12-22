import AppKit

/// What the home page's extras (CraCore HomeExtra) show, as the window gathers it when the page shows.
struct HomeExtrasData {
    /// A widget with one thing in it: What's New.
    struct Line {
        /// Over it, small, beside `symbol`: "Updated".
        var caption: String
        var symbol: String
        var title: String
        var detail = ""
        /// The SF Symbol of its round button, if any, and what it says.
        var action: String?
        var actionLabel = ""
        /// A preview (cra://debug?homePagePreview=1): made up to show the look while there is nothing real to show.
        var sample = false
    }

    /// The page's switches (AppSettings.homePage).
    var choices = HomePageChoices()
    var greeting = ""
    var spaceTitle = ""
    var whatsNew: Line?
    var whatsNewVersion: String?
    /// The Default Browser bar at the page's foot, and the other browser's name for its buttons.
    var defaultBar: HomeDefaultBrowser.Bar = .none
    /// How many sites Remove (or Hide) has taken off the row, for Show Removed Sites.
    var removedSites = 0
    /// Sites for This Space Only is ticked: the row is the focused space's own (#1920).
    var ownSites = false
    /// An incognito or Blank Window: no Sites, Add Website… or Edit Theme… (MainWindowController.homeIsPrivate).
    var isPrivate = false
    /// The shortcut tip: its key caps (⇧, ⌘, T) and what it does.
    var tip: (keys: [String], text: String)?
}

/// What a click on an extra asks the window for.
enum HomeExtraAction {
    case open(String)
    case whatsNew, dismissWhatsNew(String)
    /// The Default Browser bar: macOS's own confirmation now, or for a week; its ×; at the week's end, Keep Cra or go
    /// back to the browser before.
    case setDefault, tryDefault, dismissDefault, keepDefault, switchBack
    /// The cards dragged into a new order (their hosts, left to right).
    case reorder([String])
    /// The corner button's Edit Theme…: the space's theme editor, over the button.
    case editTheme(NSView)
    case pin(FrequentSites.Site), unpin(FrequentSites.Site)
    /// A switch in the page's menu (right-click it).
    case toggle(HomeExtra)
    /// Add Website…: the address and name as typed.
    case addWebsite(url: String, name: String)
    /// A card's Edit…: the card, and its new address and name as typed.
    case editSite(FrequentSites.Site, url: String, name: String)
    /// A card's Remove, Move Left and Move Right (by host, -1 or +1); the page's Show Removed Sites.
    case removeSite(FrequentSites.Site), moveSite(String, Int), showRemovedSites
    /// Sites for This Space Only in the page's menu (#1920).
    case ownSites
    /// The corner button's Background ▸ one of its pictures, or Choose a Picture… (#1684).
    case background(HomeBackground.Kind), chooseBackgroundPicture
}

/// The Default Browser bar at the page's foot, after Dia's "Dia works best as your default browser" (Victor, 10 Dec
/// 2026): the Cra mark and a line on the left; the page's own buttons on the right, the quiet one outlined and the
/// main one filled like Go; a × at the end.
final class HomeDefaultBar: NSView {
    var light = true { didSet { restyle() } }
    var onPrimary: (() -> Void)?
    var onSecondary: (() -> Void)?
    var onClose: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let secondary = RiseCapsule()
    private let primary = RiseCapsule()
    private let close = NSButton()
    static let height: CGFloat = 32

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = HomeRowMark.image
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        label.font = .systemFont(ofSize: 13)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        secondary.kind = .chip
        primary.kind = .go
        for b in [secondary, primary] {
            b.textSize = 13
            addSubview(b)
        }
        secondary.onPress = { [weak self] in self?.onSecondary?() }
        primary.onPress = { [weak self] in self?.onPrimary?() }
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Close"))?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        close.target = self
        close.action = #selector(closePressed)
        close.setAccessibilityLabel(L10n.tr("Close"))
        addSubview(close)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(_ bar: HomeDefaultBrowser.Bar) {
        switch bar {
        case .none:
            break
        case .ask:
            show(icon: HomeRowMark.image, text: HomeDefaultBrowser.askText, secondary: HomeDefaultBrowser.tryLabel, primary: HomeDefaultBrowser.setLabel)
        case .trialEnded(let previous):
            show(icon: HomeRowMark.image, text: HomeDefaultBrowser.endedText(previous: previous),
                 secondary: HomeDefaultBrowser.switchBackLabel(previous: previous), primary: HomeDefaultBrowser.keepLabel)
        }
    }

    /// Any line of the bar's shape (What's New's Bar at the Bottom): an icon, the line, a button or two, and ×.
    func show(icon: NSImage?, text: String, secondary second: String?, primary first: String) {
        self.icon.image = icon
        label.stringValue = text
        secondary.title = second ?? ""
        secondary.isHidden = second == nil
        primary.title = first
        for b in [secondary, primary] { b.setAccessibilityLabel(b.title) }
        needsLayout = true
    }

    /// As wide as its line and buttons want, for the page to centre it.
    var fittingWidth: CGFloat {
        16 + 10 + ceil(label.attributedStringValue.size().width) + 28 + (secondary.isHidden ? 0 : secondary.fittingWidth + 8)
            + primary.fittingWidth + 12 + 20
    }

    private func restyle() {
        let ink: NSColor = light ? .black : .white
        icon.contentTintColor = ink.withAlphaComponent(0.45)
        label.textColor = ink.withAlphaComponent(0.6)
        close.contentTintColor = ink.withAlphaComponent(0.45)
        for b in [secondary, primary] { b.light = light }
    }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        close.frame = NSRect(x: w - 20, y: (h - 20) / 2, width: 20, height: 20)
        let pw = primary.fittingWidth, sw = secondary.fittingWidth
        primary.frame = NSRect(x: max(26, close.frame.minX - 12 - pw), y: (h - 28) / 2, width: pw, height: 28)
        // A bar too narrow for both buttons beside the mark keeps the main one; the other steps out rather than drawing
        // past the bar's left edge, where it couldn't be clicked (review, 11 Dec 2026).
        let secondaryFits = primary.frame.minX - 8 - sw >= 26
        secondary.alphaValue = secondaryFits ? 1 : 0
        secondary.frame = secondary.isHidden || !secondaryFits ? NSRect(x: primary.frame.minX, y: 0, width: 0, height: 0)
            : NSRect(x: primary.frame.minX - 8 - sw, y: (h - 28) / 2, width: sw, height: 28)
        icon.frame = NSRect(x: 0, y: (h - 16) / 2, width: 16, height: 16)
        let lh = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 26, y: (h - lh) / 2, width: max(0, secondary.frame.minX - 16 - 26), height: lh)
    }

    @objc private func closePressed() { onClose?() }
}

/// What's New's line under the search (CraCore HomeWhatsNew): a sparkle, "Cra 0.1.71 is here", See
/// What's New in the space's colour, and a faint ×. No box: it reads as the page's own line, as the tip does.
final class HomeNoteLine: NSView {
    var light = true { didSet { restyle() } }
    var accent: NSColor = .controlAccentColor { didSet { restyle() } }
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let link = NSButton()
    private let close = NSButton()
    static let height: CGFloat = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        icon.imageScaling = .scaleNone
        addSubview(icon)
        label.font = .systemFont(ofSize: 13)
        addSubview(label)
        link.isBordered = false
        link.target = self
        link.action = #selector(openPressed)
        addSubview(link)
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.tr("Close"))?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        close.target = self
        close.action = #selector(closePressed)
        close.setAccessibilityLabel(L10n.tr("Close"))
        addSubview(close)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(text: String, link title: String) {
        label.stringValue = text
        link.title = title
        restyle()
        needsLayout = true
    }

    var fittingWidth: CGFloat { 14 + 6 + ceil(label.attributedStringValue.size().width) + 8 + ceil(link.attributedTitle.size().width) + 10 + 16 }

    private func restyle() {
        let ink: NSColor = light ? .black : .white
        icon.contentTintColor = accent
        label.textColor = ink.withAlphaComponent(0.6)
        link.attributedTitle = NSAttributedString(string: link.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: accent,
        ])
        close.contentTintColor = ink.withAlphaComponent(0.35)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let lw = ceil(label.attributedStringValue.size().width) + 4, lh = ceil(label.intrinsicContentSize.height)
        let kw = ceil(link.attributedTitle.size().width) + 2
        icon.frame = NSRect(x: 0, y: (h - 14) / 2, width: 14, height: 14)
        label.frame = NSRect(x: 20 - 2, y: (h - lh) / 2, width: lw, height: lh)
        link.frame = NSRect(x: label.frame.maxX + 4, y: (h - 18) / 2, width: kw, height: 18)
        close.frame = NSRect(x: link.frame.maxX + 8, y: (h - 16) / 2, width: 16, height: 16)
    }

    override func resetCursorRects() { addCursorRect(link.frame, cursor: .pointingHand) }
    @objc private func openPressed() { onOpen?() }
    @objc private func closePressed() { onClose?() }
}

/// One key cap in the page's greys, the tooltips' design (ArcTooltipLabel): a face over a darker edge 2.5 pt deeper at
/// the bottom, 19 pt tall; wider for a word (tab). The shortcut tip's keys and the search's "Search YouTube  tab" hint.
final class HomeKeycap: NSView {
    var light = true { didSet { restyle() } }
    var text = "" {
        didSet {
            glyph.stringValue = text == "⇥" ? "tab" : text
            needsLayout = true
        }
    }
    static let height: CGFloat = 19
    private let face = NSView()
    private let glyph = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 4.5
        layer?.cornerCurve = .continuous
        face.wantsLayer = true
        face.layer?.cornerRadius = 3.5
        face.layer?.cornerCurve = .continuous
        addSubview(face)
        glyph.font = .systemFont(ofSize: 10, weight: .bold)
        glyph.alignment = .center
        face.addSubview(glyph)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    var fittingWidth: CGFloat { max(Self.height, ceil(glyph.attributedStringValue.size().width) + 10) }

    private func restyle() {
        let ink: NSColor = light ? .black : .white
        // Solid, so the edge doesn't show through the face: a step off the page each way.
        layer?.backgroundColor = (light ? NSColor(white: 0.78, alpha: 1) : NSColor(white: 0.24, alpha: 1)).cgColor
        face.layer?.backgroundColor = (light ? NSColor(white: 1, alpha: 1) : NSColor(white: 0.42, alpha: 1)).cgColor
        glyph.textColor = ink.withAlphaComponent(light ? 0.62 : 0.82)
    }

    override func layout() {
        super.layout()
        // The face 1 pt in at the sides and top, 2.5 pt short of the bottom (y up here: it starts 2.5 pt up).
        face.frame = NSRect(x: 1, y: 2.5, width: bounds.width - 2, height: bounds.height - 3.5)
        let gh = ceil(glyph.intrinsicContentSize.height)
        glyph.frame = NSRect(x: -2, y: (face.frame.height - gh) / 2, width: face.frame.width + 4, height: gh)
    }
}

/// The shortcut tip at the page's foot: the shortcut as key caps (HomeKeycap), then what it does.
final class HomeTipView: NSView {
    var light = true { didSet { restyle() } }
    private var caps: [HomeKeycap] = []
    private let label = NSTextField(labelWithString: "")
    private static let capGap: CGFloat = 3
    private static let capsToText: CGFloat = 7

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(keys: [String], text: String) {
        for c in caps { c.removeFromSuperview() }
        caps = keys.map { k in
            let cap = HomeKeycap()
            cap.text = k
            addSubview(cap)
            return cap
        }
        label.stringValue = text
        restyle()
        needsLayout = true
    }

    var fittingWidth: CGFloat {
        let capsW = caps.reduce(0) { $0 + $1.fittingWidth + Self.capGap }
        return (caps.isEmpty ? 0 : capsW - Self.capGap + Self.capsToText) + ceil(label.attributedStringValue.size().width) + 4
    }

    private func restyle() {
        let ink: NSColor = light ? .black : .white
        for c in caps { c.light = light }
        label.textColor = ink.withAlphaComponent(light ? 0.45 : 0.5)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        var x: CGFloat = max(0, (bounds.width - fittingWidth) / 2)
        for c in caps {
            c.frame = NSRect(x: x, y: (h - HomeKeycap.height) / 2, width: c.fittingWidth, height: HomeKeycap.height)
            x += c.fittingWidth + Self.capGap
        }
        if !caps.isEmpty { x += Self.capsToText - Self.capGap }
        let lh = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: x - 2, y: (h - lh) / 2 - 0.5, width: max(0, bounds.width - x + 2), height: lh)
    }
}
