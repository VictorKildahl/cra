import Foundation

/// Settings ▸ Tabs ▸ "Darker floating sidebar" (GitHub #1153, not in Arc's own settings): when the sidebar
/// that slides out over a hidden one draws on Cra's dark material, it takes a panel darker than the page
/// behind it. Cra's takes the space's fill and blends into the page. This is the black laid over the panel's
/// fill, so one knob works over all three fills: the opaque palette, the white lift and the glass material.
/// A light panel draws exactly as before.
public enum FloatingSidebarDim {
    /// Arc's dark floating panel: 38 % black over the fill. A light panel draws no scrim at all.
    public static let darkAmount: Double = 0.38

    /// The black alpha while the setting is on and the panel's material is dark, else nil (Cra's look now).
    /// `isDark` is the panel's material darkness (SidebarBackdrop.floatingMaterialDark), which also follows
    /// the theme editor's sun and moon and View ▸ Appearance — not just the theme's own colours.
    public static func amount(enabled: Bool, isDark: Bool) -> Double? {
        guard enabled, isDark else { return nil }
        return darkAmount
    }
}
