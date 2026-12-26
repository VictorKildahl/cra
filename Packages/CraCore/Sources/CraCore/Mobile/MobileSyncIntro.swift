import Foundation

/// Cra's version of Arc Search 1.49's "Sync with Arc Desktop" (Victor's recording, 3:30): the
/// Spaces sheet before anything has synced, and the "Every tab, anywhere." card over the tab
/// row's Spaces button. Arc signs in to an Arc account; Cra has none, its Mac sends its Spaces
/// through iCloud, so the two buttons lead to how to turn that on, or where to get Cra.
public enum MobileSyncIntro {
    public enum Page: Equatable { case intro, haveMac, noMac }

    public static let title = L10n.tr("Sync with Cra for Mac")
    public static let body = L10n.tr("Search and browse your Cra Spaces on the go.")
    public static let haveMacButton = L10n.tr("I have Cra on my Mac")
    public static let noMacButton = L10n.tr("I don\u{2019}t have Cra yet")
    public static let goBack = L10n.tr("Go back")

    public static let haveMacTitle = L10n.tr("Turn on Sync on your Mac")
    /// iCloud signed in on the phone or not.
    public static func haveMacBody(iCloud: Bool) -> String {
        // Sync is on Settings' first tab, the one named after the user (General before #377; #897).
        // One sentence for each case, so a translation reads whole (#2389).
        iCloud ? L10n.tr("In Cra on your Mac, open Settings and, on its first tab (the one with your name), turn on \(SettingsTab.syncSwitch). Your Spaces come over through iCloud.")
            : L10n.tr("In Cra on your Mac, open Settings and, on its first tab (the one with your name), turn on \(SettingsTab.syncSwitch). Your Spaces come over through iCloud. Sign in to iCloud on this iPhone too.")
    }

    public static let noMacTitle = L10n.tr("Get Cra on your computer first")
    public static let noMacBody = L10n.tr("Visit crabrowser.app to download Cra for Mac.")

    public static let cardTitle = L10n.tr("Every tab, anywhere.")
    public static let cardDetail = L10n.tr("Sync with Cra for Mac")

    /// The card shows over the tab row until it is closed, and never once the Mac's Spaces are here.
    public static func showsCard(hasSpaces: Bool, dismissed: Bool) -> Bool { !hasSpaces && !dismissed }

    /// The Spaces sheet while iCloud is asked for the Mac's sidebar (Arc Search 1.49: a cloud with
    /// two waves over it and "Connecting").
    public static let connecting = L10n.tr("Connecting")

    /// Arc Search 1.49 asks once, after the desktop's Spaces first show up, to set up its share
    /// extension (Victor's screenshot IMG_1898, 13 Nov). Cra's extension saves to the phone's tabs.
    public static let shareTitle = L10n.tr("Save links to Cra from other apps!")
    public static let shareBody = L10n.tr("Set up Cra\u{2019}s share extension to add links from other apps to your tabs.")
    public static let shareSetUp = L10n.tr("Set up")
    public static let shareNoThanks = L10n.tr("No, thanks")

    /// The prompt comes once, the first time the Mac's Spaces are on the phone.
    public static func showsSharePrompt(hasSpaces: Bool, seen: Bool) -> Bool { hasSpaces && !seen }

    /// The how-to sheet "Set up" opens (IMG_1899): three steps, then a button that opens a share
    /// menu to try it in.
    public static let guideTitle = L10n.tr("Save to Cra from any app")
    /// A step: its blue label, then its text (a line break where Arc breaks it), with the SF Symbol `symbol` drawn where `{icon}` is.
    public struct GuideStep: Equatable, Sendable {
        public let label: String
        public let text: String
        public let symbol: String?
    }
    public static let guideSteps = [
        GuideStep(label: L10n.tr("Step 1:"), text: L10n.tr("Open a {icon} share menu"), symbol: "square.and.arrow.up"),
        GuideStep(label: L10n.tr("Step 2:"), text: L10n.tr("Scroll past the apps and\ntap \u{201C}More\u{201D}"), symbol: nil),
        GuideStep(label: L10n.tr("Step 3:"), text: L10n.tr("Tap Edit, find \u{201C}Cra\u{201D}, tap {icon}"), symbol: "plus.circle.fill"),
    ]
    public static let guideButton = L10n.tr("Show share menu")
    /// The title of the share sheet's Apps list, in step 3's picture. A key of its own: the Mac's "Apps" are the sites
    /// installed with Cra, which a language can name differently (French, "Applications web").
    public static var appsListTitle: String { L10n.lookup(L10n.key("Share sheet’s Apps list"), english: L10n.tr("Apps")) }
}
