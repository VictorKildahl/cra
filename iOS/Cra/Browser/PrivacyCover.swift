import CraCore
import UIKit

/// What covers the whole window, bar included, while the app is not active and something private is on screen, so the
/// picture iOS takes for its app switcher shows no private page (#1190, `MobilePrivacyCover`): the incognito bar's
/// dark with the incognito mask, its eyes shut, in the middle.
final class PrivacyCover: UIView {
    private let eyes = IncognitoEyesView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Palette.color(hex: MobilePrivacyCover.fill)
        isAccessibilityElement = true
        accessibilityIdentifier = "privacy-cover"
        accessibilityLabel = MobileStatusBand.incognitoLabel
        eyes.ink = .white
        eyes.setClosed(true, animated: false)
        eyes.transform = CGAffineTransform(scaleX: MobilePrivacyCover.maskScale, y: MobilePrivacyCover.maskScale)
        addSubview(eyes)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        eyes.bounds = CGRect(origin: .zero, size: IncognitoEyesView.size)
        eyes.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

/// For `-CraTracePrivacyCover`: whether the window was covered when the app last went to the background, which is when
/// iOS keeps its picture for the app switcher.
final class PrivacyCoverTrace: UIView {
    var atBackground = "never"
    override var accessibilityValue: String? {
        get { "at background: \(atBackground)" }
        set {}
    }
}

extension BrowserViewController {
    /// Covers the window if anything private is on screen, as the app stops being active.
    func coverPrivateScreen() {
        guard let window = view.window,
              MobilePrivacyCover.covers(pageIsIncognito: shownPage?.isIncognito ?? false,
                                        searchIsIncognito: isSearching && incognitoSearch,
                                        rowShowsIncognito: switcher != nil && store.tabs.contains(where: \.isIncognito))
        else { return }
        privacyCover.layer.removeAllAnimations()
        privacyCover.alpha = 1
        privacyCover.frame = window.bounds
        privacyCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Over everything in the window, sheets presented over the browser included.
        window.addSubview(privacyCover)
    }

    /// Fades the cover away as the app is active again.
    func liftPrivacyCover() {
        guard privacyCover.superview != nil else { return }
        UIView.animate(withDuration: MobilePrivacyCover.liftDuration, animations: { self.privacyCover.alpha = 0 },
                       completion: { _ in if self.privacyCover.alpha == 0 { self.privacyCover.removeFromSuperview() } })
    }

    @objc func appDidEnterBackground() {
        privacyCoverTraceView.atBackground = privacyCover.superview != nil && privacyCover.alpha == 1 ? "covered" : "shown"
    }
}
