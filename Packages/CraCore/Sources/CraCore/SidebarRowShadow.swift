import Foundation

/// The shadow under the open tab's row in the sidebar on a light theme, Arc's (GitHub #831, joodaloop's
/// side-by-side, measured 4 Dec 2026 at 2x): one tight Gaussian of the row's shape, black at 16 %, σ 0.8 pt, 1 pt
/// below the row. It darkens the sidebar 13 % right under the row, 6 % beside it and next to nothing above, so the
/// row reads as lifted. Cra's had 6 % spread over 3 pt, sat above the row (a flipped view turned its offset up) and
/// was cut to the row's bounds, so the row read as inset instead.
public enum SidebarRowShadow {
    public static let opacity = 0.16
    /// The Gaussian's standard deviation, in points.
    public static let sigma = 0.8
    /// How far below the row the shadow sits, in points.
    public static let drop = 1.0

    /// What Core Animation needs to draw that shadow, matched through the window server on a 2x screen against Arc's
    /// pixels: at this size it spreads as σ ≈ its radius and darkens to about 80 % of its shadowOpacity.
    public static let layerOpacity = 0.2
    public static let layerRadius = sigma
    public static let layerDrop = drop

    /// The layer's shadowOffset height that puts the shadow below the row: Core Animation's y runs up, except in a
    /// layer whose contents are flipped (a flipped view's).
    public static func layerOffsetHeight(contentsFlipped: Bool) -> Double {
        contentsFlipped ? layerDrop : -layerDrop
    }

    /// How far outside the row the shadow still shows, in points: the drop and four σ, where it darkens by less than
    /// half a level of 255. The layer that casts it is masked to everything outside the row out to here, so none of it
    /// falls inside the row, under its translucent white fill. Unmasked, Core Animation cast it from the row's whole shape
    /// and it showed through the fill: the open row came out a flat grey, 236 on a 245 sidebar instead of about 252
    /// (joodaloop on #831, 6 Dec 2026).
    public static let reach = drop + 4 * sigma

    public enum Edge: Sendable { case above, beside, below }

    /// How much the shadow darkens what lies `d` points outside a straight edge of the row, far from its corners.
    public static func darkness(outside d: Double, edge: Edge) -> Double {
        let shift: Double = switch edge { case .above: drop; case .beside: 0; case .below: -drop }
        return opacity * 0.5 * erfc((d + shift) / (sigma * 2.0.squareRoot()))
    }
}
