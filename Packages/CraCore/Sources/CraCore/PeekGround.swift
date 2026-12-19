import Foundation

/// The fill the page behind a Peek fades over (#2034). Kept out of PeekLayout, which scripts/test-peek-dim-panel.sh
/// compiles on its own.
public enum PeekGround {
    /// The theme's top colour as the window shows it, at the `opacity` it is drawn at over its material (`material`,
    /// that grey), so a translucent theme stays as muted as around the card. The raw colour at full strength tinted a
    /// dark page yellow under a Victor-like theme. Arc 1.171's pixels (233/240/254 at 30 % → 178/172/151) put its
    /// ground near 154/143/107, Victor's #F8D558 muted, not the raw yellow.
    public static func color(top: RGB, opacity: Double, material: Double) -> RGB {
        opacity >= 1 ? top : RGB(material, material, material).mixed(with: top, max(0, opacity))
    }
}
