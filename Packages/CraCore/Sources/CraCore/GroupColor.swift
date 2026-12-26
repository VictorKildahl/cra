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

    /// The color's name in Cra's language, which VoiceOver reads for its swatch: Dia's by name, a custom one as its hex.
    public var title: String {
        switch self {
        case .neutral: L10n.tr("Neutral")
        case .green: L10n.tr("Green")
        case .blue: L10n.tr("Blue")
        case .purple: L10n.tr("Purple")
        case .amber: L10n.tr("Amber")
        case .rose: L10n.tr("Rose")
        case .red: L10n.tr("Red")
        case .orange: L10n.tr("Orange")
        case .custom: L10n.tr("Custom color \(rawValue)")
        }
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
        /// The name and the chevron, opaque; nil for neutral and a grey custom color, which keep the row's own tones.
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
    /// A custom color is its own swatch in both menus. Its box is derived from it, no more colorful than Dia's most
    /// colorful card, and its name takes the OKLCH lightness and chroma of Dia's name nearest it in hue, at its own hue,
    /// so a pure pick draws a name as calm as Dia's (`derived`).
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
    /// (`customBoxAlpha`), less where that card would be more colorful than Dia's most colorful one (`cappedShare`). The
    /// name and the chevron are `customName`. A name made from the color itself, lightened, drew a pure pick such as
    /// #4AC925 at OKLCH lightness 0.77 and chroma 0.20, where Dia's 7 dark names stay within 0.63-0.74 and 0.087-0.153.
    static func derived(_ c: RGB, dark: Bool) -> Tones {
        let top = max(c.r, c.g, c.b)
        let box = top > 0 ? RGB(c.r / top, c.g / top, c.b / top) : .white
        let share = dark ? customBoxAlpha.dark : customBoxAlpha.light
        return Tones(box: box, boxAlpha: cappedShare(box, share, dark: dark), title: customName(c, dark: dark))
    }

    /// A custom color's name and chevron over a dark or a light space: the OKLCH lightness and chroma of Dia's name
    /// nearest it in hue there (`diaNames`), at its own hue, in Display P3. Through Dia's 7 swatches this gives Dia's own
    /// 7 names within 7 units of 255. Nil, the row's own tones as neutral keeps, for a color of chroma under
    /// `nameChromaFloor`, a grey, whose hue means nothing.
    static func customName(_ c: RGB, dark: Bool) -> RGB? {
        let own = oklch(c)
        guard own.c >= nameChromaFloor else { return nil }
        func apart(_ h: Double) -> Double {
            let d = abs(h - own.h).truncatingRemainder(dividingBy: 360)
            return min(d, 360 - d)
        }
        guard let near = (dark ? diaNames.dark : diaNames.light).min(by: { apart($0.h) < apart($1.h) }) else { return nil }
        return p3(oklch: (near.l, near.c, own.h))
    }

    /// The chroma under which a custom color keeps the row's own name.
    static let nameChromaFloor = 0.04

    /// Dia's 7 names over a dark and a light space, in OKLCH.
    static let diaNames: (dark: [(l: Double, c: Double, h: Double)], light: [(l: Double, c: Double, h: Double)]) = {
        func names(dark: Bool) -> [(l: Double, c: Double, h: Double)] { dias.compactMap { $0.tones(dark: dark).title.map(oklch) } }
        return (names(dark: true), names(dark: false))
    }()

    /// The spaces Dia's boxes were measured over, beside a group at the top level of a space with no tint: Display P3
    /// grey, dark and light.
    static let measuredSpace: (dark: Double, light: Double) = (22.19 / 255, 244.73 / 255)

    /// The OKLCH chroma of a card: `box` laid over the measured dark or light space at `share`.
    static func cardChroma(_ box: RGB, _ share: Double, dark: Bool) -> Double {
        let s = dark ? measuredSpace.dark : measuredSpace.light
        return oklch(RGB(s + share * (box.r - s), s + share * (box.g - s), s + share * (box.b - s))).c
    }

    /// The chroma of Dia's most colorful card over the measured space: red's 0.074 dark and amber's 0.036 light.
    static let cardChromaCap: (dark: Double, light: Double) = {
        func most(dark: Bool) -> Double {
            dias.filter { $0 != .neutral }.map { color -> Double in
                let t = color.tones(dark: dark)
                return cardChroma(t.box, t.boxAlpha, dark: dark)
            }.max() ?? 0
        }
        return (most(dark: true), most(dark: false))
    }()

    /// `share`, or less where `box` laid over the measured space at it would draw a card more colorful than Dia's most
    /// colorful one (`cardChromaCap`), as a pure pick such as #FF00FF did, at chroma 0.104: then the share at which the
    /// card is as colorful as Dia's, found by halving.
    static func cappedShare(_ box: RGB, _ share: Double, dark: Bool) -> Double {
        let cap = dark ? cardChromaCap.dark : cardChromaCap.light
        guard cardChroma(box, share, dark: dark) > cap else { return share }
        var (low, high) = (0.0, share)
        for _ in 0..<30 {
            let mid = (low + high) / 2
            if cardChroma(box, mid, dark: dark) > cap { high = mid } else { low = mid }
        }
        return low
    }

    /// A color's OKLCH from its Display P3 numbers: lightness 0...1, chroma, and hue in degrees, through linear sRGB,
    /// where a color outside sRGB has a channel under 0 or over 1, which Oklab takes as it is.
    public static func oklch(_ c: RGB) -> (l: Double, c: Double, h: Double) {
        let lms = times(sRGBToLMS, times(p3ToSRGB, [c.r, c.g, c.b].map(SpaceTheme.linear))).map(cbrt)
        let lab = times(lmsToLab, lms)
        let h = atan2(lab[2], lab[1]) * 180 / .pi
        return (lab[0], hypot(lab[1], lab[2]), h < 0 ? h + 360 : h)
    }

    /// Display P3 numbers from OKLCH, each channel kept to 0...1.
    static func p3(oklch o: (l: Double, c: Double, h: Double)) -> RGB {
        let p = p3Channels(oklch: o).map { min(1, max(0, $0)) }
        return RGB(p[0], p[1], p[2])
    }

    /// Display P3 numbers from OKLCH at its lightness and hue, at its chroma or, where Display P3 cannot hold that, the
    /// most it can, found by halving: a colorful name made lighter or darker leaves the gamut before white or black.
    static func p3Held(oklch o: (l: Double, c: Double, h: Double)) -> RGB {
        func held(_ c: Double) -> Bool { p3Channels(oklch: (o.l, c, o.h)).allSatisfy { $0 >= -1e-6 && $0 <= 1 + 1e-6 } }
        guard !held(o.c) else { return p3(oklch: o) }
        var (low, high) = (0.0, o.c)
        for _ in 0..<nameHalvings {
            let mid = (low + high) / 2
            if held(mid) { low = mid } else { high = mid }
        }
        return p3(oklch: (o.l, low, o.h))
    }

    /// Display P3 numbers from OKLCH as they come out, under 0 or over 1 where Display P3 cannot hold the color.
    private static func p3Channels(oklch o: (l: Double, c: Double, h: Double)) -> [Double] {
        let lab = [o.l, o.c * cos(o.h * .pi / 180), o.c * sin(o.h * .pi / 180)]
        let lms = times(labToLMS, lab).map { $0 * $0 * $0 }
        return times(sRGBToP3, times(lmsToSRGB, lms)).map(SpaceTheme.encoded)
    }

    /// Linear Display P3 to linear sRGB and back, and Oklab's matrices (Björn Ottosson's).
    private static let p3ToSRGB: [[Double]] = [[1.2247452726, -0.2249043923, 0], [-0.0420579676, 1.0420809496, 0],
                                               [-0.0196422696, -0.0786548574, 1.0985371988]]
    private static let sRGBToP3: [[Double]] = [[0.8225928603, 0.1775339496, 0], [0.0331995173, 0.9667835499, 0],
                                               [0.0170853514, 0.0723957205, 0.9103014476]]
    private static let sRGBToLMS: [[Double]] = [[0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566],
                                                [0.0883024619, 0.2817188376, 0.6299787005]]
    private static let lmsToLab: [[Double]] = [[0.2104542553, 0.7936177850, -0.0040720468], [1.9779984951, -2.4285922050, 0.4505937099],
                                               [0.0259040371, 0.7827717662, -0.8086757660]]
    private static let labToLMS: [[Double]] = [[1, 0.3963377774, 0.2158037573], [1, -0.1055613458, -0.0638541728],
                                               [1, -0.0894841775, -1.2914855480]]
    private static let lmsToSRGB: [[Double]] = [[4.0767416621, -3.3077115913, 0.2309699292], [-1.2684380046, 2.6097574011, -0.3413193965],
                                                [-0.0041960863, -0.7034186147, 1.7076147010]]

    private static func times(_ m: [[Double]], _ v: [Double]) -> [Double] {
        m.map { row in zip(row, v).reduce(0) { $0 + $1.0 * $1.1 } }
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

    /// The WCAG 2 ratio a group's name and chevron reach on the card under them. Dia's 7 dark names all read above 3 : 1
    /// on each of the 8 dark spaces Dia itself draws, its purple at 3.27 to 4.10 : 1 (Dia 1.62.2), so at this line every
    /// one stays Dia's there. WCAG's 4.5 : 1 for text of this size would move most of them.
    public static let nameContrast = 3.0

    /// The halvings that find a name's tone, and at each of them the most chroma Display P3 holds. 16 end within 1/65536
    /// of the lightness, far under one step of a channel; each row of a colored group works its name out as it is drawn.
    static let nameHalvings = 16

    /// The name and the chevron of a group of this color over a dark or a light space, whose card lies on `grounds`: the
    /// space as drawn under the list, in Display P3 numbers, at its top and its bottom where a gradient makes them
    /// differ. Dia's name (`Tones.title`) as it is where it reads at `nameContrast` on the card over each ground. Else
    /// its OKLCH hue and chroma, lighter over a dark space and darker over a light one, only until it reads on all of
    /// them, the chroma lowered only where Display P3 cannot hold it; white or black where no tone of the hue reads.
    /// Dia's names are fixed, while the card is a tint that follows the space: on a teal space, #547C7B, lighter than
    /// any dark one Dia draws, purple's name read at 1.3 : 1 on its card (#1268). Nil for neutral and a grey custom color,
    /// which keep the row's own name.
    public func title(dark: Bool, over grounds: [RGB]) -> RGB? {
        let t = tones(dark: dark)
        guard let name = t.title else { return nil }
        let cards = grounds.map { $0.mixed(with: t.box, t.boxAlpha) }
        func reads(_ c: RGB) -> Bool { cards.allSatisfy { Self.contrast(c, $0) >= Self.nameContrast } }
        guard !reads(name) else { return name }
        let own = Self.oklch(name)
        func tone(_ l: Double) -> RGB { Self.p3Held(oklch: (l, own.c, own.h)) }
        // Halving between the name's lightness, which does not read, and white or black, the end it moves toward.
        var (near, far) = (own.l, dark ? 1.0 : 0.0)
        for _ in 0..<Self.nameHalvings {
            let mid = (near + far) / 2
            if reads(tone(mid)) { far = mid } else { near = mid }
        }
        return tone(far)
    }

    /// The WCAG 2 ratio of two Display P3 colors, 1 to 21, from their luminance in Display P3.
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (SpaceTheme.p3Luminance(a), SpaceTheme.p3Luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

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

    /// Whether a click on the ring after Dia's 8 removes `own`, the group's own color, instead of opening the picker:
    /// when it is a custom color, which the ring holds and marks as the swatch of the group's own color does, so the ring
    /// shows the × under the pointer as that swatch does, and the click leaves `clicked(own, own: own)`, none. A group
    /// with no color, one of Dia's 8 or a custom color it inherits (`drawn`) opens the picker.
    public static func ringRemoves(own: GroupColor?) -> Bool { own?.isCustom == true }

    /// How many custom colors the ring's picker keeps under Recent.
    public static let recentLimit = 3

    /// The ring's picker's recent colors after `color` is picked or shown there: custom colors only, newest first, each
    /// once, at most `recentLimit`. Dia's 8 never join them, as the menu row always holds those.
    public static func recents(_ recents: [GroupColor], adding color: GroupColor) -> [GroupColor] {
        guard color.isCustom else { return recents }
        return Array(([color] + recents.filter { $0 != color }).prefix(recentLimit))
    }

    /// Chromium's tab group colors, `tab_groups::TabGroupColorId` as the engine sends them, in its order.
    public enum Chromium: Int, CaseIterable, Sendable {
        case grey, blue, red, yellow, green, pink, purple, cyan, orange

        /// The one an extension gets for a group's color in Cra (`EngineTabGroup.look`): the one `GroupColor(_:)` shows as
        /// that color, and for a custom color the nearest in hue. A grey custom color, whose hue means nothing, is grey.
        public init(nearest color: GroupColor) {
            switch color {
            case .neutral: self = .grey
            case .green: self = .green
            case .blue: self = .blue
            case .purple: self = .purple
            case .amber: self = .yellow
            case .rose: self = .pink
            case .red: self = .red
            case .orange: self = .orange
            case .custom(let hex):
                let own = GroupColor.oklch(GroupColor.rgb(hex))
                guard own.c >= GroupColor.nameChromaFloor else { self = .grey; return }
                func apart(_ hue: Double) -> Double { min(abs(hue - own.h), 360 - abs(hue - own.h)) }
                self = Self.hues.min { apart($0.hue) < apart($1.hue) }?.color ?? .grey
            }
        }

        /// The OKLCH hues of the colors Chrome 159 draws on a light tab strip (`chrome_color_mixer.cc`'s classic palette):
        /// #1A73E8, #D93025, #F9AB00, #188038, #D01884, #A142F4, #007B83 and #FA903E.
        private static let hues: [(color: Chromium, hue: Double)] = [
            (.blue, 257.9), (.red, 29.0), (.yellow, 76.0), (.green, 148.4), (.pink, 352.4), (.purple, 303.9), (.cyan, 202.8),
            (.orange, 54.7),
        ]
    }

    /// An extension's group color as Dia shows it: grey is neutral, yellow amber and pink rose, and cyan, which Dia
    /// has no swatch for, blue.
    public init(_ chromium: Chromium) {
        switch chromium {
        case .grey: self = .neutral
        case .blue, .cyan: self = .blue
        case .red: self = .red
        case .yellow: self = .amber
        case .green: self = .green
        case .pink: self = .rose
        case .purple: self = .purple
        case .orange: self = .orange
        }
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
