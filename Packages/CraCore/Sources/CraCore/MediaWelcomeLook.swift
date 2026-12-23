import CoreGraphics

/// The Library's first visit to Media: rows of placeholders and the card that asks before Cra reads any folder.
/// Matched to Arc's side by side (#2418).
public enum MediaWelcomeLook {
    // The placeholder rows.
    public static let sectionTitleSize: CGFloat = 12
    public static let sectionTitleInk: Double = 0.38
    public static let rowCorner: CGFloat = 12
    public static let rowFill: Double = 0.05

    // The card.
    public static let cardCorner: CGFloat = 16
    /// The dark card's ground: this white, opaque.
    public static let darkCard: Double = 0.07
    public static let titleSize: CGFloat = 13
    public static let bodySize: CGFloat = 12.5
    public static let buttonTitleSize: CGFloat = 14
    public static let buttonCorner: CGFloat = 8
    public static let buttonEdge: Double = 0.2
    public static let lockSize: CGFloat = 13
    public static let noteSize: CGFloat = 11
    public static let noteInk: Double = 0.5
    public static let closeSize: CGFloat = 11
}
