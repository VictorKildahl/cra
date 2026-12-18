import Foundation

/// The rows of the sidebar's "Cra updated!" card (Arc's SidebarBanner `updateSummary`). Arc's had
/// its release notes, a referral row and a video row; Cra's has What's new, Sponsor Cra (Arc's Gift
/// Arc), and last a Star on GitHub row in the referral's place (an open-source app's word of mouth).
public enum UpdatedCardRow: String, CaseIterable, Sendable {
    case whatsNew
    case sponsor
    case star

    /// The site's redirects to GitHub (cra-website `go/[link]`): each click on the way to the repository or the
    /// sponsors page is counted there (by the button's tag, nothing about the person), which a link straight to
    /// GitHub can't be.
    public static let starLink = "https://crabrowser.app/go/star"
    public static let sponsorLink = "https://crabrowser.app/go/sponsor"

    /// Where the row goes, tagged with the card as its button.
    public var url: String {
        switch self {
        case .whatsNew: SiteLinks.tagged("https://crabrowser.app/release-notes", from: .whatsNew)
        case .sponsor: SiteLinks.tagged(Self.sponsorLink, from: .updatedCard)
        case .star: SiteLinks.tagged(Self.starLink, from: .updatedCard)
        }
    }

    /// Star on GitHub shows until it is clicked once: Cra can't see who starred, so the click
    /// stands in for it and the card stops asking.
    public static func rows(_ settings: AppSettings) -> [UpdatedCardRow] {
        allCases.filter { $0 != .star || !settings.askedToStar }
    }

    public var title: String {
        switch self {
        case .whatsNew: "See What’s New"
        case .star: "Star on GitHub"
        case .sponsor: "Sponsor Cra"
        }
    }

    /// The SF Symbol on the row's tile.
    public var symbol: String {
        switch self {
        case .whatsNew: "heart"
        case .star: "star"
        case .sponsor: "gift"
        }
    }

    /// The space the row's page opens in (#1334): Air Traffic Control as for a URL typed in ⌘T (#421), so a route
    /// to a space that matches the row's address takes it there. Nil opens it in the space in use, where a
    /// redirect to a routed address (crabrowser.app/go/star to GitHub) still moves it, as a link from another app.
    public func routedSpace(_ settings: AppSettings) -> UUID? {
        settings.space(forTypedURL: url)
    }

    /// The card's title (Arc's newer black card, #2002).
    public static let cardTitle = "Update Complete!"
    /// The title's band, its hairline, and how far apart the rows are (Arc's newer card: 80 pt with two rows, #2002).
    public static let titleBand: Double = 24
    public static let rowPitch: Double = 24
    /// Where the first row's middle sits below the card's top.
    public static let firstRowMiddle: Double = 40.5

    /// The card's height for its rows: the title band and its hairline, 24 pt a row and a little room below them
    /// (Arc's newer card is 80 pt with two). The white card with a heart Cra had before was 102 with two, 31.7 a row.
    public static func cardHeight(rows: Int) -> Double {
        32 + Double(max(0, rows)) * rowPitch
    }
}

public extension AppSettings {
    /// The card's Star on GitHub row was clicked.
    mutating func answerStarRow() { askedToStar = true }
}
