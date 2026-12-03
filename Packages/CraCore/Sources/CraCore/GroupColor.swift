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

    /// The swatch in the menu, and the tones over a dark and a light space; none for neutral.
    public struct Look: Equatable, Sendable {
        public var swatch: RGB
        public var dark: Tones?
        public var light: Tones?
    }

    /// Dia's 8 colors, in the order of its swatches.
    ///
    /// Blue's and orange's dark tones are measured on screenshots of Dia at 2x: the box Dia draws over the space it was
    /// measured on (blue #155068 over #202D38, orange #493F31 over #23323D) and the name. A screenshot cannot split a
    /// box's tone from its share, so each keeps its share and takes the tone that draws the measured box over that
    /// space.
    ///
    /// The rest are ESTIMATES, to be measured before the pull request is merged. The swatches are read by eye from
    /// screenshots of Dia 1.58 on a dark space, not sampled. The other dark tones follow the blue card as first
    /// estimated (the swatch at about a third over the space) and a name halfway from the swatch to white. The light
    /// tones are a guess: the swatch at 16 % and a name a quarter of the way to black. Each color is to be measured on a
    /// running Dia, on a dark and a light space, as #971's card was, and the measured values replace these rows.
    public var look: Look {
        switch self {
        case .neutral:
            return Look(swatch: Self.rgb(0x24282E), dark: nil, light: nil)
        case .green:
            return Look(swatch: Self.rgb(0x128A5E), dark: Tones(box: 0x128A5E, boxAlpha: 0.32, title: 0x88C4AE),
                        light: Tones(box: 0x128A5E, boxAlpha: 0.16, title: 0x0E6846))
        case .blue:
            return Look(swatch: Self.rgb(0x0A84C8), dark: Tones(box: 0x0094C5, boxAlpha: 0.34, title: 0xB1CFE6),
                        light: Tones(box: 0x0A84C8, boxAlpha: 0.16, title: 0x086396))
        case .purple:
            return Look(swatch: Self.rgb(0x635FAE), dark: Tones(box: 0x635FAE, boxAlpha: 0.32, title: 0xB1AFD6),
                        light: Tones(box: 0x635FAE, boxAlpha: 0.16, title: 0x4A4782))
        case .amber:
            return Look(swatch: Self.rgb(0xD18A0B), dark: Tones(box: 0xD18A0B, boxAlpha: 0.32, title: 0xE8C485),
                        light: Tones(box: 0xD18A0B, boxAlpha: 0.16, title: 0x9D6808))
        case .rose:
            return Look(swatch: Self.rgb(0xC55A70), dark: Tones(box: 0xC55A70, boxAlpha: 0.32, title: 0xE2ACB8),
                        light: Tones(box: 0xC55A70, boxAlpha: 0.16, title: 0x944454))
        case .red:
            return Look(swatch: Self.rgb(0xD4444F), dark: Tones(box: 0xD4444F, boxAlpha: 0.32, title: 0xEAA2A7),
                        light: Tones(box: 0xD4444F, boxAlpha: 0.16, title: 0x9F333B))
        case .orange:
            return Look(swatch: Self.rgb(0xD0582A), dark: Tones(box: 0xA25D15, boxAlpha: 0.30, title: 0xD47755),
                        light: Tones(box: 0xD0582A, boxAlpha: 0.16, title: 0x9C4220))
        }
    }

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
