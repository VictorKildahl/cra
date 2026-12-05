import Foundation

/// A group's color on Open folders on cards (`TabGroupCards`), after Dia: one of Dia's 8, picked from the swatches at the
/// top of the group's menu, or a color of the person's own from the ring after them (`custom`). It tints the group's
/// card, its name and its chevron; tab titles and favicons keep their own colors. Saved on the group
/// (`SidebarItem.groupColor`) only when set, so a Cra that predates it reads the group as a plain folder. A group with no
/// color saved inherits the nearest group around it that has one (`drawn`); with none around it either, it is neutral,
/// which draws the card and the header as they are without one.
public enum GroupColor: Hashable, Sendable {
    case neutral, green, blue, purple, amber, rose, red, orange
    /// A color of the person's own, from the picker the ring after Dia's 8 opens: its Display P3 value, 8 bits a
    /// channel, as 0xRRGGBB. Its tones are derived from it (`derived`), as Dia has no such color to measure.
    case custom(UInt32)

    /// Dia's 8, in the order of its swatches.
    public static let dias: [GroupColor] = [.neutral, .green, .blue, .purple, .amber, .rose, .red, .orange]

    /// A color of the person's own, not one of Dia's 8.
    public var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    /// A custom color from Display P3 numbers (0...1 a channel), kept to 8 bits a channel, as it is saved.
    public init(p3 c: RGB) {
        func byte(_ x: Double) -> UInt32 { UInt32((min(1, max(0, x)) * 255).rounded()) }
        self = .custom(byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b))
    }

    /// What a color draws over a dark or a light space, in Display P3 numbers (0...1 a channel), as Dia draws them.
    public struct Tones: Equatable, Sendable {
        /// The box's tone, laid over the space at `boxAlpha`: an open group's card, and the box a closed one gets.
        public var box: RGB
        public var boxAlpha: Double
        /// The name and the chevron, opaque; nil for neutral, which keeps the row's own tones.
        public var title: RGB?

        init(box: RGB, boxAlpha: Double, title: RGB?) {
            self.box = box; self.boxAlpha = boxAlpha; self.title = title
        }

        init(box: UInt32, boxAlpha: Double, title: UInt32?) {
            self.init(box: GroupColor.rgb(box), boxAlpha: boxAlpha, title: title.map(GroupColor.rgb))
        }
    }

    /// The swatch in a dark and in a light menu, and the tones over a dark and a light space, in Display P3 numbers.
    public struct Look: Equatable, Sendable {
        public var darkSwatch: RGB
        public var lightSwatch: RGB
        public var dark: Tones
        public var light: Tones

        init(swatches: (dark: RGB, light: RGB), dark: Tones, light: Tones) {
            darkSwatch = swatches.dark; lightSwatch = swatches.light
            self.dark = dark; self.light = light
        }

        init(swatches: (dark: UInt32, light: UInt32), dark: Tones, light: Tones) {
            self.init(swatches: (GroupColor.rgb(swatches.dark), GroupColor.rgb(swatches.light)), dark: dark, light: light)
        }
    }

    /// Dia's 8 colors, in the order of its swatches, measured on a running Dia 1.59 on 2026-12-04, in a dark and a light
    /// appearance at 2x. Every value is Display P3, as Dia blends and draws them, and Cra draws them as Display P3:
    /// several lie outside sRGB.
    ///
    /// The swatches are flat, and each is Dia's own `--dia-color-*` value, a dark one and a light one for each color.
    /// Neutral's is translucent over the menu; its value is the one over a neutral space.
    ///
    /// A box is one tone laid over the space at one share, box = share × tone + (1 − share) × space, channel by channel
    /// in Display P3 numbers. Each color's tone and share are fitted over 8 known spaces: a group inside a group whose
    /// color went through the 8, so its box lay over 8 different boxes. The fit misses by 0.3 units of 255 or less in
    /// dark; in light, rose's, red's and orange's tone and share trade against each other over the narrow range of light
    /// spaces, and the pair whose tone Display P3 can hold is used, which draws the same boxes within 1 unit there.
    /// Each fit draws the box of a group at the top level within 1.2 units. Neutral's box is not Dia's: it stays the card
    /// of #971 that every user of Open folders on cards sees, white 12 % on a dark space and black 7 % on a light one
    /// (Dia 1.58.1's TabGroupNeutralBackgroundEmphasized). Dia 1.59 draws white 10 % and black 5 % there, its
    /// TabGroupNeutralBackground, measured on the same run.
    ///
    /// The names are opaque, the same over all 8 spaces within 0.4 units. Neutral's are the row's own.
    ///
    /// A custom color is its own swatch in both menus, and its tones are derived from it (`derived`).
    public var look: Look {
        switch self {
        case .neutral:
            return Look(swatches: (dark: 0x1B1B1C, light: 0xEDECEE),
                        dark: Tones(box: 0xFFFFFF, boxAlpha: 0.12, title: nil),
                        light: Tones(box: 0x000000, boxAlpha: 0.07, title: nil))
        case .green:
            return Look(swatches: (dark: 0x008B5D, light: 0x3EB489),
                        dark: Tones(box: 0x00FDA1, boxAlpha: 0.1519, title: 0x5BA381),
                        light: Tones(box: 0x40FFB7, boxAlpha: 0.1293, title: 0x439F79))
        case .blue:
            return Look(swatches: (dark: 0x007FBD, light: 0x3A88C4),
                        dark: Tones(box: 0x04C5FF, boxAlpha: 0.1530, title: 0x599ACA),
                        light: Tones(box: 0x08C5FE, boxAlpha: 0.1264, title: 0x3277AC))
        case .purple:
            return Look(swatches: (dark: 0x625DA5, light: 0x5F5B9E),
                        dark: Tones(box: 0xC444FF, boxAlpha: 0.1533, title: 0x8581B7),
                        light: Tones(box: 0xD282F8, boxAlpha: 0.1205, title: 0x53508B))
        case .amber:
            return Look(swatches: (dark: 0xC98400, light: 0xE3AC38),
                        dark: Tones(box: 0xFFC901, boxAlpha: 0.1512, title: 0xD39E52),
                        light: Tones(box: 0xFCC800, boxAlpha: 0.1216, title: 0xC79732))
        case .rose:
            return Look(swatches: (dark: 0xBD556B, light: 0xD37B8B),
                        dark: Tones(box: 0xD57374, boxAlpha: 0.1453, title: 0xC97A8B),
                        light: Tones(box: 0xFFC1C1, boxAlpha: 0.1920, title: 0xBA6C7A))
        case .red:
            return Look(swatches: (dark: 0xCC4A55, light: 0xC1575C),
                        dark: Tones(box: 0xFF0008, boxAlpha: 0.1522, title: 0xD36F7A),
                        light: Tones(box: 0xFF7376, boxAlpha: 0.1737, title: 0xAA4D51))
        case .orange:
            return Look(swatches: (dark: 0xC95125, light: 0xD87249),
                        dark: Tones(box: 0xFF8A06, boxAlpha: 0.1842, title: 0xD27654),
                        light: Tones(box: 0xFF8B40, boxAlpha: 0.1592, title: 0xBE6440))
        case .custom(let hex):
            let c = Self.rgb(hex)
            return Look(swatches: (c, c), dark: Self.derived(c, dark: true), light: Self.derived(c, dark: false))
        }
    }

    /// A custom color's tones over a dark or a light space, derived from it by the rules Dia's 7 colors follow, in
    /// Display P3 numbers. The box is the color at full brightness, its largest channel at 1 with its hue and saturation
    /// kept, as Dia's boxes are bright tones of their swatches, at the median share of Dia's 7 colored boxes
    /// (`customBoxAlpha`). On a light space the name is 88 % of the color, as Dia's light names are 88 % of their
    /// swatches within 1 unit of 255 (green's red is 12 units off). On a dark space it is the color 11.6 % of the way to
    /// white in linear light, which puts Dia's 7 dark names within 7 units of their swatches so moved (amber's and
    /// orange's blue are 14 and 18 off).
    static func derived(_ c: RGB, dark: Bool) -> Tones {
        let top = max(c.r, c.g, c.b)
        let box = top > 0 ? RGB(c.r / top, c.g / top, c.b / top) : .white
        func lighter(_ x: Double) -> Double {
            let l = SpaceTheme.linear(x)
            return SpaceTheme.encoded(l + 0.116 * (1 - l))
        }
        let title = dark ? RGB(lighter(c.r), lighter(c.g), lighter(c.b)) : RGB(c.r * 0.88, c.g * 0.88, c.b * 0.88)
        return Tones(box: box, boxAlpha: dark ? customBoxAlpha.dark : customBoxAlpha.light, title: title)
    }

    /// The share a custom color's box takes over a dark and a light space: the median of Dia's 7 colored boxes, 15.2 %
    /// and 12.9 %.
    static let customBoxAlpha: (dark: Double, light: Double) = {
        func median(dark: Bool) -> Double {
            let shares = dias.filter { $0 != .neutral }.map { $0.tones(dark: dark).boxAlpha }.sorted()
            return shares[shares.count / 2]
        }
        return (median(dark: true), median(dark: false))
    }()

    /// The swatch in a dark or a light menu.
    public func swatch(dark: Bool) -> RGB { dark ? look.darkSwatch : look.lightSwatch }

    /// The tones over a dark or a light space.
    public func tones(dark: Bool) -> Tones { dark ? look.dark : look.light }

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

    /// How many custom colors the ring's picker keeps under Recent.
    public static let recentLimit = 3

    /// The ring's picker's recent colors after `color` is picked or shown there: custom colors only, newest first, each
    /// once, at most `recentLimit`. Dia's 8 never join them, as the menu row always holds those.
    public static func recents(_ recents: [GroupColor], adding color: GroupColor) -> [GroupColor] {
        guard color.isCustom else { return recents }
        return Array(([color] + recents.filter { $0 != color }).prefix(recentLimit))
    }

    static func rgb(_ hex: UInt32) -> RGB {
        RGB(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}

extension GroupColor: RawRepresentable, Codable {
    /// Dia's 8 by name; a custom color as its Display P3 value in hex, "#12A5A8". Anything else, such as a color a newer
    /// Cra adds, is no color.
    public init?(rawValue: String) {
        if let dia = Self.dias.first(where: { $0.rawValue == rawValue }) {
            self = dia
            return
        }
        let digits = rawValue.dropFirst()
        guard rawValue.first == "#", digits.count == 6, digits.allSatisfy(\.isHexDigit),
              let hex = UInt32(digits, radix: 16) else { return nil }
        self = .custom(hex)
    }

    public var rawValue: String {
        switch self {
        case .neutral: "neutral"
        case .green: "green"
        case .blue: "blue"
        case .purple: "purple"
        case .amber: "amber"
        case .rose: "rose"
        case .red: "red"
        case .orange: "orange"
        case .custom(let hex): String(format: "#%06X", hex)
        }
    }
}
