import Foundation

/// Where Developer Mode's ⌄ after ↻ (#1544) opens its menu: as Arc's does (giladgd's recording on #942, #1733), with the
/// menu's top left where the pointer pressed, not under the ⌄.
public enum RefreshMenuChevron {
    /// The menu's top left in the ⌄'s coordinates (y down): the click, or 4 pt under the ⌄ when there was none (a press
    /// from Accessibility).
    public static func menuOrigin(click: (x: Double, y: Double)?, height: Double) -> (x: Double, y: Double) {
        click ?? (0, height + 4)
    }
}
