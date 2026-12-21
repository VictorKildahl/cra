import CraCore
import UIKit

/// Open in Safari in Cra's share sheets. iOS's own (Safari's action extension) opens the plain address, which iOS gives
/// to the default browser: with Cra the default, the page came back as a Cra tab (#2246). This one opens Safari's
/// x-safari-https address, which only Safari answers.
final class OpenInSafariActivity: UIActivity {
    private var target: URL?

    override class var activityCategory: UIActivity.Category { .action }
    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("dk.kildahl.cra.open-in-safari") }
    override var activityTitle: String? { "Open in Safari" }
    override var activityImage: UIImage? { UIImage(systemName: "safari") }

    /// Not when Safari is gone (it can be deleted): iOS then has no Open in Safari either.
    override func canPerform(withActivityItems activityItems: [Any]) -> Bool {
        guard let url = activityItems.lazy.compactMap(Self.safariURL).first else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    override func prepare(withActivityItems activityItems: [Any]) {
        target = activityItems.lazy.compactMap(Self.safariURL).first
    }

    override func perform() {
        guard let target else { return activityDidFinish(false) }
        UIApplication.shared.open(target) { [weak self] opened in self?.activityDidFinish(opened) }
    }

    private static func safariURL(_ item: Any) -> URL? {
        (item as? URL).flatMap { MobilePageShare.safariAddress($0.absoluteString) }.flatMap(URL.init(string:))
    }
}

extension UIActivityViewController {
    /// A share sheet for a web address (and whatever goes with it), with Cra's Open in Safari in place of iOS's for an
    /// https page. An http page keeps iOS's: Safari has no x-safari-http, so with Cra the default it still opens in Cra.
    static func sharing(_ items: [Any]) -> UIActivityViewController {
        let safari = OpenInSafariActivity()
        let share = UIActivityViewController(activityItems: items, applicationActivities: [safari])
        if safari.canPerform(withActivityItems: items) {
            share.excludedActivityTypes = [UIActivity.ActivityType(MobilePageShare.systemOpenInSafari)]
        }
        return share
    }
}
