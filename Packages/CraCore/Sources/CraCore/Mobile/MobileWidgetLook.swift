import Foundation

/// What the iPhone app's widgets show for Cra (#1949). Each carries Cra's mark, as Arc Search's widgets carry Arc
/// Search's logo: the Home Screen ones in its colours, the Lock Screen ones as its outline in the Lock Screen's one
/// colour, which iOS tints. The Lock Screen widgets used to show a magnifying glass instead.
public enum MobileWidgetLook {
    public enum Family: CaseIterable { case small, medium, lockCircular, lockRectangular }

    public enum Glyph: Equatable {
        /// Cra's mark: in colour, or its outline only (a template image).
        case mark(outline: Bool)
    }

    public static func glyph(_ family: Family) -> Glyph {
        switch family {
        case .small, .medium: .mark(outline: false)
        case .lockCircular, .lockRectangular: .mark(outline: true)
        }
    }

    /// The words beside the mark: the rectangular Lock Screen widget says what a tap does.
    public static func label(_ family: Family) -> String? { family == .lockRectangular ? "Search" : nil }
}
