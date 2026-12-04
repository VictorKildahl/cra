import Foundation

/// iOS takes its app switcher picture of the screen as the app leaves the front. Over a private tab that picture
/// showed its page in full, readable in Cra's card (#1190); Safari and Chrome cover private pages there. Cra covers
/// its whole window, bar included, in the incognito bar's dark with the incognito mask in the middle, as the app
/// stops being active, and lifts the cover as it comes back.
public enum MobilePrivacyCover {
    /// Whether the window is covered as the app stops being active: whenever anything private is on screen. That is a
    /// private page (also shrunk behind the search sheet), an incognito search (what is typed), or the tab row while
    /// it holds a private tab (its title is on its card, and the page it was opened from crossfades into its blur).
    public static func covers(pageIsIncognito: Bool, searchIsIncognito: Bool, rowShowsIncognito: Bool) -> Bool {
        pageIsIncognito || searchIsIncognito || rowShowsIncognito
    }

    /// The cover's colour, as hex: the incognito bar's near-black, as a private tab's band.
    public static let fill = MobileStatusBand.incognitoFill

    /// How many times larger than in the search field the mask is drawn in the cover's middle.
    public static let maskScale: CGFloat = 2.5

    /// How long the cover takes to fade as the app comes back, from the switcher or Control Centre.
    public static let liftDuration: TimeInterval = 0.15
}
