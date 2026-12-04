import Foundation

/// A group's color on Open folders on cards (`TabGroupCards`), after Dia 1.58: one of Dia's 8, picked from the swatches
/// at the top of the group's menu. It tints the group's card, its name and its chevron; tab titles and favicons keep
/// their own colors. Saved on the group (`SidebarItem.groupColor`) only when set, so a Cra that predates it reads the
/// group as a plain folder. A group with no color saved inherits the nearest group around it that has one (`drawn`);
/// with none around it either, it is neutral, which draws the card and the header as they are without one.
public enum GroupColor: String, Codable, CaseIterable, Sendable {
    case neutral, green, blue, purple, amber, rose, red, orange

    /// What a color draws over a dark or a light space.
    public struct Tones: Equatable, Sendable {
        /// The card's fill, laid over the space at `boxAlpha`, as the neutral card's white or black is.
        public var box: RGB
        public var boxAlpha: Double
        /// The name and the chevron.
        public var title: RGB

        init(box: UInt32, boxAlpha: Double, title: UInt32) {
            self.box = GroupColor.rgb(box); self.boxAlpha = boxAlpha; self.title = GroupColor.rgb(title)
        }
    }

    /// The swatch in a dark and in a light menu, and the tones over a dark and a light space; no tones for neutral.
    public struct Look: Equatable, Sendable {
        public var darkSwatch: RGB
        public var lightSwatch: RGB
        public var dark: Tones?
        public var light: Tones?

        init(swatches: (dark: UInt32, light: UInt32), dark: Tones? = nil, light: Tones? = nil) {
            darkSwatch = GroupColor.rgb(swatches.dark); lightSwatch = GroupColor.rgb(swatches.light)
            self.dark = dark; self.light = light
        }
    }

    /// Dia's 8 colors, in the order of its swatches, measured on screenshots of Dia 1.59 on 2026-12-04: its group menu
    /// and its sidebar at 2x, in a dark and a light appearance, converted from Display P3 to sRGB.
    ///
    /// The swatches are measured, a dark one and a light one for each color. They are Dia's own `--dia-color-*` values,
    /// which Dia draws as Display P3, so green's, blue's, amber's and orange's fall outside sRGB and are clipped here.
    ///
    /// A box is one tone for each color, laid over the space at one share on a dark space and at another on a light
    /// one. Blue's box is measured: one tone at 25 % dark and 12 % light draws its boxes over three spaces, one of them
    /// darker, on an earlier screenshot of Dia 1.58.1. Its dark box falls outside sRGB, so its tone is the nearest one
    /// that sRGB holds. Rose's and orange's boxes are measured over one dark and one light space each, which cannot
    /// split a tone from its share, so their shares are the lowest that keep the tone inside Display P3. Green's,
    /// purple's, amber's and red's boxes are DERIVED, as no screenshot shows one: the dark swatch at full brightness, at
    /// the mean share of the measured three, 19 % dark and 11 % light.
    ///
    /// The names of rose and orange are measured, dark and light; orange's dark name is from Dia 1.58.1, as a group
    /// whose menu is open draws a lighter name on a dark space. The other names are DERIVED from the rule the measured
    /// ones follow: the dark swatch 22 % of the way to white on a dark space, the light swatch 12 % of the way to black
    /// on a light one.
    public var look: Look {
        switch self {
        case .neutral:
            return Look(swatches: (dark: 0x262E32, light: 0xE2EFF2))
        case .green:
            return Look(swatches: (dark: 0x008E59, light: 0x00B786),
                        dark: Tones(box: 0x00FFA3, boxAlpha: 0.19, title: 0x00A77E),
                        light: Tones(box: 0x00FFA3, boxAlpha: 0.11, title: 0x00A075))
        case .blue:
            return Look(swatches: (dark: 0x0081C2, light: 0x008AC9),
                        dark: Tones(box: 0x00A4FF, boxAlpha: 0.25, title: 0x009DD0),
                        light: Tones(box: 0x00A4FF, boxAlpha: 0.12, title: 0x0079B0))
        case .purple:
            return Look(swatches: (dark: 0x635DAA, light: 0x605BA3),
                        dark: Tones(box: 0x998FFF, boxAlpha: 0.19, title: 0x8580BD),
                        light: Tones(box: 0x998FFF, boxAlpha: 0.11, title: 0x54508F))
        case .amber:
            return Look(swatches: (dark: 0xD58000, light: 0xEDA900),
                        dark: Tones(box: 0xFFA200, boxAlpha: 0.19, title: 0xDF9C06),
                        light: Tones(box: 0xFFA200, boxAlpha: 0.11, title: 0xD09400))
        case .rose:
            return Look(swatches: (dark: 0xCC4D6A, light: 0xE1758A),
                        dark: Tones(box: 0xFF7D78, boxAlpha: 0.13, title: 0xD7758C),
                        light: Tones(box: 0xFF7D78, boxAlpha: 0.09, title: 0xC66779))
        case .red:
            return Look(swatches: (dark: 0xDD3D51, light: 0xD04E59),
                        dark: Tones(box: 0xFF4B65, boxAlpha: 0.19, title: 0xE76A78),
                        light: Tones(box: 0xFF4B65, boxAlpha: 0.11, title: 0xB7454E))
        case .orange:
            return Look(swatches: (dark: 0xD94608, light: 0xE86B3D),
                        dark: Tones(box: 0xFC6900, boxAlpha: 0.20, title: 0xE1704C),
                        light: Tones(box: 0xFC6900, boxAlpha: 0.13, title: 0xCB5D35))
        }
    }

    /// The swatch in a dark or a light menu.
    public func swatch(dark: Bool) -> RGB { dark ? look.darkSwatch : look.lightSwatch }

    /// The tones over a dark or a light space; none for neutral, which keeps the card's and the header's own.
    public func tones(dark: Bool) -> Tones? { dark ? look.dark : look.light }

    /// The color a group draws on cards: its own, else the color of the nearest group around it that has one, at any
    /// depth, so it follows that group's changes while it has none of its own, as Dia does. Neutral picked is a color of
    /// its own. With no color on the group or around it, neutral. With cards off, every group is Arc's and draws none:
    /// neutral, whatever is saved, so the colors come back when cards do.
    public static func drawn(_ group: UUID, cards: Bool, item: (UUID) -> SidebarItem?) -> GroupColor {
        guard cards else { return .neutral }
        var g = item(group)
        for _ in 0..<64 {
            guard let it = g else { break }
            if let own = it.groupColor { return own }
            guard let around = it.parentID.flatMap(item), around.isFolder else { break }
            g = around
        }
        return .neutral
    }

    /// Whether a click on `color` in a group's swatches removes `own`, the group's own color: a second click on the
    /// ringed swatch of its own color, which shows a small × under the pointer for it. Dia has no way to remove a
    /// color; this is Cra's own. A swatch ringed for a color the group inherits (`drawn`) has nothing of the group's
    /// to remove, so it shows no ×.
    public static func removes(_ color: GroupColor, own: GroupColor?) -> Bool { own == color }

    /// The group's own color after a click on `color` in its swatches: none when the click removes it (`removes`), so
    /// the group inherits again, or has none at the top level; else `color`, neutral and an inherited color too, so a
    /// pick stays when a group around it changes.
    public static func clicked(_ color: GroupColor, own: GroupColor?) -> GroupColor? {
        removes(color, own: own) ? nil : color
    }

    static func rgb(_ hex: UInt32) -> RGB {
        RGB(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}
