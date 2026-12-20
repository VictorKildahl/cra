import Foundation

/// Settings ▸ Links ▸ "Little Window color" (not in Arc, Discussions #1806): the colour of a Little Window's strip.
/// Arc draws Little Arc's own strip in every space (#549, #329), and that stays the default. The other two put one
/// colour on the strip through the page-colour path of `LittleChromeTones`, whose inks are taken until they read on it.
public enum LittleWindowColor: String, Codable, CaseIterable, Sendable {
    /// Little Arc's own strip for the appearance the window opened in (#1178).
    case standard
    /// The colour of the space "Open in" names, as the tab switcher takes it (`SpaceTheme.accentSource`): it follows
    /// the pick in "Open in", as the space's name there does.
    case space
    case black

    public var label: String {
        switch self {
        case .standard: "Default"
        case .space: "Space color"
        case .black: "Black"
        }
    }

    /// The strip's one colour ("#RRGGBB"), nil for Little Arc's own.
    public func strip(target theme: SpaceTheme, systemDark: Bool) -> String? {
        switch self {
        case .standard: nil
        case .space: theme.accentSource(systemDark: systemDark)
        case .black: "#000000"
        }
    }
}
