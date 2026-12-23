import CraCore
import UIKit

/// Arc Search's link menu (#2269), shown in place of WebKit's: a glass panel headed by the link's
/// address, its rows with their symbols on the left, over the page as it is (no blur, no dimming).
/// A touch anywhere off the panel puts it away; the rows and the layout are `MobileLinkMenu`'s.
final class LinkMenuView: UIView {
    private let panel = UIVisualEffectView(effect: nil)
    private let header = UILabel()
    private var rows: [Row] = []
    private let link: CGRect
    private let onPick: (MobileLinkMenu.Item) -> Void
    private var closing = false

    /// The menu on screen, so a second press replaces it rather than stacking another.
    private static weak var shown: LinkMenuView?

    /// Puts the menu up over `window` for `url`, by `link` (the link's box, in the window's coordinates).
    @discardableResult
    static func show(in window: UIWindow, url: URL, items: [MobileLinkMenu.Item], link: CGRect,
                     onPick: @escaping (MobileLinkMenu.Item) -> Void) -> LinkMenuView {
        shown?.removeFromSuperview()
        let menu = LinkMenuView(url: url, items: items, link: link, onPick: onPick)
        menu.frame = window.bounds
        menu.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(menu)
        shown = menu
        menu.appear()
        return menu
    }

    private init(url: URL, items: [MobileLinkMenu.Item], link: CGRect, onPick: @escaping (MobileLinkMenu.Item) -> Void) {
        self.link = link
        self.onPick = onPick
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        accessibilityIdentifier = "link-menu"

        panel.clipsToBounds = true
        if #available(iOS 26.0, *) {
            panel.cornerConfiguration = .corners(radius: .fixed(MobileLinkMenu.cornerRadius))
        } else {
            panel.layer.cornerRadius = MobileLinkMenu.cornerRadius
            panel.layer.cornerCurve = .continuous
        }
        addSubview(panel)

        header.text = MobileLinkMenu.header(for: url.absoluteString)
        header.font = .preferredFont(forTextStyle: .subheadline)
        header.textColor = .secondaryLabel
        header.numberOfLines = 3
        header.lineBreakMode = .byCharWrapping
        header.accessibilityIdentifier = "link-menu-address"
        panel.contentView.addSubview(header)

        for item in items {
            let row = Row(item: item)
            // A plain UIControl sends no .primaryActionTriggered of its own: a lift inside the row picks it.
            row.addAction(UIAction { [weak self] _ in self?.pick(item) }, for: .touchUpInside)
            panel.contentView.addSubview(row)
            rows.append(row)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = MobileLinkMenu.width
        let inset = MobileLinkMenu.headerInset
        let headerWidth = width - inset.x * 2
        let headerHeight = ceil(header.sizeThatFits(CGSize(width: headerWidth, height: .greatestFiniteMagnitude)).height)
        header.frame = CGRect(x: inset.x, y: inset.y, width: headerWidth, height: headerHeight)
        var y = header.frame.maxY + MobileLinkMenu.headerGap
        for row in rows {
            let height = row.height(width: width)
            row.frame = CGRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        let size = CGSize(width: width, height: y + MobileLinkMenu.bottomInset)
        let safe = bounds.inset(by: safeAreaInsets)
        let frame = MobileLinkMenu.frame(size: size, link: link, safe: safe)
        // Kept untransformed while laid out, so the appearing scale doesn't skew the frame.
        let transform = panel.transform
        panel.transform = .identity
        panel.frame = frame
        panel.transform = transform
    }

    /// Grows out of the link on a spring with a tap of haptics, as a system menu does; the glass
    /// is set inside the animation so it materializes rather than popping in.
    private func appear() {
        layoutIfNeeded()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let anchor = CGPoint(x: link.midX, y: link.midY)
        let center = panel.center
        panel.transform = CGAffineTransform(translationX: (anchor.x - center.x) * 0.6, y: (anchor.y - center.y) * 0.6)
            .scaledBy(x: 0.5, y: 0.5)
        panel.alpha = 0
        UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) {
            self.panel.effect = Self.material
            self.panel.transform = .identity
            self.panel.alpha = 1
        }
        UIAccessibility.post(notification: .screenChanged, argument: rows.first)
    }

    private static var material: UIVisualEffect {
        if #available(iOS 26.0, *) {
            return UIGlassEffect(style: .regular)
        }
        return UIBlurEffect(style: .systemChromeMaterial)
    }

    /// Puts the menu away, then runs `then` (a picked row's action).
    func close(then: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        isUserInteractionEnabled = false
        // Gone for VoiceOver (and the UI tests) at once, not after the fade.
        accessibilityElementsHidden = true
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseIn) {
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            self.panel.effect = nil
        } completion: { _ in
            self.removeFromSuperview()
        }
        then?()
    }

    private func pick(_ item: MobileLinkMenu.Item) {
        close { [onPick] in onPick(item) }
    }

    /// A touch off the panel puts the menu away and goes no further, as with a system menu.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, !panel.frame.contains(touch.location(in: self)) else { return }
        close()
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    /// Turning the phone moves the link: the menu goes, as a system menu does.
    override var bounds: CGRect {
        didSet { if oldValue.size != bounds.size, oldValue.size != .zero { close() } }
    }

    /// One of the menu's rows: its symbol centred at `symbolCenterX`, its title from `titleX`.
    private final class Row: UIControl {
        private let symbol = UIImageView()
        private let title = UILabel()
        private let highlight = UIView()

        init(item: MobileLinkMenu.Item) {
            super.init(frame: .zero)
            highlight.backgroundColor = .label.withAlphaComponent(0.1)
            highlight.alpha = 0
            highlight.isUserInteractionEnabled = false
            addSubview(highlight)
            symbol.image = UIImage(systemName: item.symbol)
            symbol.preferredSymbolConfiguration = .init(textStyle: .body)
            symbol.tintColor = .label
            symbol.contentMode = .center
            addSubview(symbol)
            title.text = item.title
            title.font = .preferredFont(forTextStyle: .body)
            title.textColor = .label
            title.numberOfLines = 2
            addSubview(title)
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = item.title
            accessibilityIdentifier = "link-menu-\(item.rawValue)"
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        private func titleWidth(_ width: CGFloat) -> CGFloat {
            width - MobileLinkMenu.titleX - MobileLinkMenu.headerInset.x
        }

        /// At least a row's height; a title that wraps ("Open in Background Tab") takes more.
        func height(width: CGFloat) -> CGFloat {
            let text = title.sizeThatFits(CGSize(width: titleWidth(width), height: .greatestFiniteMagnitude)).height
            return max(MobileLinkMenu.rowHeight, ceil(text) + 16)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            highlight.frame = bounds
            symbol.frame = CGRect(x: MobileLinkMenu.symbolCenterX - 16, y: 0, width: 32, height: bounds.height)
            title.frame = CGRect(x: MobileLinkMenu.titleX, y: 0, width: titleWidth(bounds.width), height: bounds.height)
        }

        /// VoiceOver's double tap picks the row as a touch does.
        override func accessibilityActivate() -> Bool {
            sendActions(for: .touchUpInside)
            return true
        }

        override var isHighlighted: Bool {
            didSet { UIView.animate(withDuration: isHighlighted ? 0 : 0.2) { self.highlight.alpha = self.isHighlighted ? 1 : 0 } }
        }
    }
}
