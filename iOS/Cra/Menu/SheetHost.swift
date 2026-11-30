import CraCore
import UIKit

/// A sheet of Cra's own: a dimmed page above, a rounded panel rising from the bottom edge, put
/// away by a tap on the dimmed part or a drag downwards. Arc Search's page menu is one of these
/// rather than a system sheet (it has no grabber and sits at one height).
final class SheetHost: UIView, UIGestureRecognizerDelegate {
    let panel = UIView()
    private let dim = UIControl()
    /// Light: nearly white (Arc Search's 2024 screenshots). Dark: Victor's recording (a phone in
    /// dark mode), grey ~130 over a white page dimmed to 206, its boxes a little lighter.
    private let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let content: UIView
    /// Holds the content: it scrolls only when the panel is taller than the screen (landscape).
    private let scroller = UIScrollView()
    private let panelHeight: (CGFloat, CGFloat) -> CGFloat
    private var shown = false
    private var dragOffset: CGFloat = 0
    var onDismiss: (() -> Void)?
    /// Called as the panel starts to go, by a tap, a drag let go or `dismiss`, before it has moved; `animated` false
    /// when it goes at once.
    var willDismiss: ((_ animated: Bool) -> Void)?

    /// Grown out of the bar whose top edge this gives, asked on every layout so a turn of the phone moves it too (the
    /// page menu, as the new tab drawer is): the panel rises from that edge rather than the screen's bottom and draws
    /// no surface of its own. Whoever `carry`s it reaches the bar's material up behind it, dims the page under the bar
    /// (`dimColour`) and fades the content in. None: a sheet of its own, rising from the bottom edge, as Arc Search's
    /// page menu does.
    var growsFromBarTop: (() -> CGFloat)? {
        didSet {
            material.isHidden = growsFromBarTop != nil
            // The page is dimmed under the bar by whoever carries the panel, so the bar's rounded top isn't dimmed
            // with it; this one only takes the tap that puts the panel away.
            dim.backgroundColor = growsFromBarTop == nil ? Self.dimColour : .clear
            setNeedsLayout()
        }
    }
    /// Hears, on every layout, where the panel's top is, how open it is (0 at its start, 1 in place) and whether a
    /// finger holds it, so the bar it grows out of can carry it and its content can grow out of the bar's own. Laid
    /// out inside the panel's own animations, so what it moves moves with it.
    var carry: ((_ top: CGFloat, _ openness: CGFloat, _ held: Bool) -> Void)?
    /// A finger is dragging the panel.
    private var held = false

    /// `height` gets the bottom safe area and the panel's width and returns the panel's height.
    init(content: UIView, cornerRadius: CGFloat, height: @escaping (CGFloat, CGFloat) -> CGFloat) {
        self.content = content
        panelHeight = height
        super.init(frame: .zero)
        dim.backgroundColor = Self.dimColour
        dim.alpha = 0
        dim.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        dim.accessibilityIdentifier = "sheet-dim"
        addSubview(dim)
        panel.layer.cornerRadius = cornerRadius
        panel.layer.cornerCurve = .continuous
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        panel.clipsToBounds = true
        addSubview(panel)
        panel.addSubview(material)
        let wash = UIView()
        wash.backgroundColor = Palette.dynamic(light: UIColor(white: 1, alpha: 0.45), dark: UIColor(white: 1, alpha: 0.02))
        wash.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        material.contentView.addSubview(wash)
        scroller.showsVerticalScrollIndicator = false
        scroller.alwaysBounceVertical = false
        scroller.contentInsetAdjustmentBehavior = .never
        panel.addSubview(scroller)
        scroller.addSubview(content)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        panel.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Over the page while the sheet is up.
    static let dimColour = UIColor(white: 0, alpha: 0.21)

    override func layoutSubviews() {
        super.layoutSubviews()
        dim.frame = bounds
        // The panel's own height, but never past the top of the screen: what doesn't fit scrolls.
        let width = min(bounds.width, 540)
        let full = panelHeight(safeAreaInsets.bottom, width)
        let height = min(full, bounds.height - safeAreaInsets.top - 8)
        let start = growsFromBarTop?() ?? bounds.height, open = bounds.height - height
        let top = shown ? open + dragOffset : start
        let openness = min(1, max(0, (start - top) / max(1, start - open)))
        // On iPad the panel keeps a phone-like width, centred (Arc Search's iPad menu was not seen).
        panel.frame = CGRect(x: (bounds.width - width) / 2, y: top, width: width, height: height)
        material.frame = panel.bounds
        scroller.frame = panel.bounds
        content.frame = CGRect(x: 0, y: 0, width: width, height: full)
        scroller.contentSize = content.frame.size
        scroller.isScrollEnabled = full > height
        guard growsFromBarTop != nil else {
            dim.alpha = shown ? max(0, 1 - dragOffset / max(1, height)) : 0
            return
        }
        dim.alpha = 1
        carry?(top, openness, held)
    }

    func present(in parent: UIView) {
        frame = parent.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.addSubview(self)
        layoutIfNeeded()
        shown = true
        UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    /// Puts the sheet away. `letGo`: a drag down let go, rather than a tap or a choice in it.
    func dismiss(animated: Bool = true, letGo: Bool = false, then: (() -> Void)? = nil) {
        guard shown else { return }
        shown = false
        willDismiss?(animated)
        let finish = {
            self.removeFromSuperview()
            self.onDismiss?()
            then?()
        }
        guard animated else { return finish() }
        let move = {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        // Grown out of the bar, it goes back into it as the new tab drawer does: let go of a drag, on the drawer's
        // short spring with its small overshoot; tapped away, on the keyboard's curve that carries the drawer down.
        switch (growsFromBarTop != nil, letGo) {
        case (true, true):
            UIView.animate(spring: MobileNewTabDrawer.bounce, animations: move, completion: finish)
        case (true, false):
            UIView.animate(withDuration: MobileSearchMotion.keyboardHideDuration, delay: 0,
                           options: [.keyboardCurve, .beginFromCurrentState], animations: move) { _ in finish() }
        case (false, _):
            UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseIn, .beginFromCurrentState],
                           animations: move) { _ in finish() }
        }
    }

    @objc private func dismissTapped() { dismiss() }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer else { return true }
        // While the content scrolls, a drag down first scrolls it back to the top.
        if scroller.isScrollEnabled, scroller.contentOffset.y > 0 { return false }
        let velocity = pan.velocity(in: self)
        return velocity.y > abs(velocity.x)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .changed:
            held = true
            dragOffset = max(0, pan.translation(in: self).y)
            setNeedsLayout()
            layoutIfNeeded()
        case .ended, .cancelled:
            held = false
            let away = pan.state == .ended && (dragOffset > panel.bounds.height * 0.3 || pan.velocity(in: self).y > 800)
            if away {
                dismiss(letGo: true)
            } else {
                UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: []) {
                    self.dragOffset = 0
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
            if away { dragOffset = 0 }
        default: break
        }
    }
}
