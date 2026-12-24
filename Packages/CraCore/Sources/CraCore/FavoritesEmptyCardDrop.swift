import CoreGraphics

/// Arc's empty Favorites card ("Drag to add Favorites", #157) closes for good with its ×, and then a tab dragged to the
/// top of the sidebar brings it back under the pointer: let go there, the tab becomes a favorite, and the card hides
/// again once the drag ends (Arc, screen recording, 2 Dec 2026). The 8 pt drop strip that stands in for the closed card
/// lies in front of the top of the space's name (#1095); a drag that reaches the strip first brings the card back too,
/// so the first favorite lands on Arc's card and not on the strip's own "Add to Favorites".
public enum FavoritesEmptyCardDrop {
    /// Fit whole dash-gap pairs around the rounded outline, keeping the original 5.5:4.5 ratio.
    public static func borderPattern(width: Double, height: Double, radius: Double) -> [Double] {
        let perimeter = 2 * (width + height) - (8 - 2 * .pi) * radius
        let period = perimeter / max(1, (perimeter / 10).rounded())
        return [0.55 * period, 0.45 * period]
    }

    /// The subtitle's width on a card this wide: Arc's 150 pt, or the whole card in a language whose text needs more
    /// than its two lines there (Turkish and French lost the third). `lines` counts the text's lines at a width.
    public static func subtitleWidth(card: CGFloat, lines: (CGFloat) -> Int) -> CGFloat {
        let room = max(0, card - 20), arc = min(150, room)
        return lines(arc) <= 2 ? arc : room
    }

    /// Whether the card stands in for the tiles: no favorites yet, not a Blank or incognito window's space (which has no
    /// card), and either never closed or a drag that these favorites take has come over the space's name.
    public static func shows(hasFavorites: Bool, standalone: Bool, closed: Bool, draggedOverName: Bool) -> Bool {
        !hasFavorites && !standalone && (!closed || draggedOverName)
    }

    /// What is dragged over the space's name. The favorites take a tab, and a split as one tile (a pane brings its
    /// split along); a folder or a group never becomes a favorite.
    public enum DraggedRow: Sendable { case tab, split, other }

    /// Whether a drag over the space's name brings the closed card back: only a row that the favorites would take. A
    /// folder or a group dragged to the top of the sidebar raises no card that cannot hold it.
    public static func comesBack(for row: DraggedRow, accepted: Bool) -> Bool {
        accepted && row != .other
    }

    /// How the card is drawn (Arc, 2x captures of a tab dragged in the sidebar, 2 Dec 2026). At rest: its dashed line
    /// and its ×. While a sidebar drag that the favorites take goes on, wherever the pointer is: no ×, and the fill's
    /// edge in the space's colour inside the dashed line. With the pointer over the card: the line turns solid, the
    /// inside dims to half, and the dragged row becomes a small favorite tile with only the site's icon.
    public enum Look: String, Sendable {
        case rest, drag, over

        /// `over`: the pointer of a drag that the card takes is over it, which is a drag too.
        public init(dragging: Bool, over: Bool) {
            self = over ? .over : dragging ? .drag : .rest
        }

        /// The line in the badge's ink: dashed (5.5 on, 4.5 off) until the pointer is over the card, then solid.
        public var dashedLine: Bool { self != .over }
        /// The × shows only at rest: Arc's card under a drag has none.
        public var showsClose: Bool { self == .rest }
        /// The fill's edge in the space's colour, strongest at the bottom: only under a drag.
        public var tintedEdge: Bool { self != .rest }
        /// Everything inside the card at half strength, and the fill a step lighter: only with the pointer over it.
        public var dimmed: Bool { self == .over }
        /// What follows the pointer.
        public var dragImage: DragImage { self == .over ? .tile : .row }
    }

    /// The dragged row as the drag began, or over the card a favorite tile with only the site's icon, grey and dimmed.
    public enum DragImage: String, Sendable { case row, tile }
}
