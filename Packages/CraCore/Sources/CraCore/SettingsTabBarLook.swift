import Foundation

/// How Settings draws its row of tabs, by the macOS it runs on (GitHub #2158). Arc's tab bar is the system toolbar, so it
/// looks the way each macOS draws one. Cra draws its own tabs (SettingsWindowController: macOS 26 would wrap toolbar
/// items in a glass capsule that Arc's don't have), so it follows Arc per release:
///
/// - macOS 26 and before (Arc 1.178.2 on 26.7, 20 Dec 2026): the bar is the page's own colour and the chosen tab an
///   outlined pill.
/// - macOS 27 (Arc on 27.3, ikoshura's capture): the bar is a step lighter than the page (41 over 33 in Dark: white at
///   3.6 %), with the hairline under it, and the chosen tab sits on Liquid Glass: a grey 68 over the bar's 41 (white at
///   12.6 %) under a rim that is lightest at the top (82: white at 7.5 % over the pill) and gone by the middle, its glyph and name still
///   in the accent colour. Drawn from that capture, since macOS 26's own glass draws it darker than the bar (32 here).
///   Light has no capture yet, so its bar stays the page's colour and the system's glass marks the tab.
public struct SettingsTabBarLook: Equatable, Sendable {
    /// The chosen tab on the system's Liquid Glass, rather than the outlined pill.
    public let glassPill: Bool
    /// White laid over the window's colour behind the tabs in Dark (0: the page's own colour).
    public let barLiftDark: Double
    /// Black laid over it in Light.
    public let barShadeLight: Double
    /// The glass pill in Dark: white laid over the bar, and the rim's white over that at the pill's top edge.
    public let pillFillDark: Double
    public let pillRimDark: Double

    public static let outlined = SettingsTabBarLook(glassPill: false, barLiftDark: 0, barShadeLight: 0, pillFillDark: 0, pillRimDark: 0)
    public static let toolbar27 = SettingsTabBarLook(glassPill: true, barLiftDark: 0.036, barShadeLight: 0,
                                                     pillFillDark: 0.126, pillRimDark: 0.075)

    public static func forMacOS(major: Int) -> SettingsTabBarLook { major >= 27 ? .toolbar27 : .outlined }

    /// For cra.log and the scenario.
    public var readout: String {
        glassPill ? String(format: "glass pill, bar lift %.3f dark %.3f light", barLiftDark, barShadeLight) : "outlined pill, flat bar"
    }
}
