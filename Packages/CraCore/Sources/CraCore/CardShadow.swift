import CoreGraphics

/// The soft shadow of a see-through card drawn in the browser window (the find bar, Ask on Page's card; #1927).
public enum CardShadow {
    public static let opacity: Float = 0.25
    public static let radius: CGFloat = 6
    public static let drop: CGFloat = 2

    /// Where the shadow may show, filled even-odd: around the card and never under it. The card's material lets what is
    /// behind it through, so a shadow under it made the card darker than in a window of its own.
    public static func mask(card: CGRect, cornerRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        // A blur reaches a little past its radius; three times it is past anything that can be seen.
        path.addRect(card.insetBy(dx: -(3 * radius + drop), dy: -(3 * radius + drop)))
        path.addRoundedRect(in: card, cornerWidth: cornerRadius, cornerHeight: cornerRadius)
        return path
    }
}
