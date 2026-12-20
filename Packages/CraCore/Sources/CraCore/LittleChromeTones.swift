import Foundation

/// The Little Window's colours: its strip, and the strip's controls and the "Open in" menu drawn for a light or a dark
/// strip. A Little Window takes Little Arc's own strip for the appearance it opened in (`init(openedDark:target:)`,
/// #1178); `init(page:)` can still put a page's colour on it, as a browser window's toolbar (ToolbarColor, #629).
///
/// Without a page colour the strip is Little Arc's own for the appearance: the dark gradient of
/// 1.172.1 (LittleStripTones) on a dark Mac, the light one of 1.174.3 on a light Mac. Arc 1.174.3's strip follows
/// macOS and never the page (a white, a navy and a green page gave the same strip, light and dark Mac, 25 Nov 2026).
/// The dark set is Arc's dark Little Arc as measured before; the light set is 1.174.3's light Little Arc.
public struct LittleChromeTones: Equatable, Sendable {
    /// Arc 1.174.3's strip on a light Mac, left to right (2x window captures, 25 Nov 2026).
    public static let lightStripLeft = RGB(0xEB / 255, 0xEC / 255, 0xFE / 255)
    public static let lightStripRight = RGB(0xFE / 255, 0xF5 / 255, 0xF5 / 255)

    /// A colour laid over the strip: white or black at `alpha`, so it follows the strip's colour.
    public typealias Wash = ToolbarColor.Fill

    public var left: RGB
    public var right: RGB
    /// Whether the strip is light: dark ink on it, and the light "Open in" button and menu.
    public var light: Bool
    public var pill: Wash
    public var pillHover: Wash
    /// The address and the profile chip's name.
    public var text: RGB
    public var icon: RGB
    public var iconHot: RGB
    public var iconHover: Wash
    public var chip: Wash
    public var chipHover: Wash
    /// "Open in" and the chevron.
    public var label: RGB
    public var button: RGB
    public var buttonBorder: RGB
    public var buttonHover: RGB
    public var badge: RGB
    public var badgeText: RGB
    /// The menu's magnifier, ∧ and "No results".
    public var menuGlyph: RGB
    public var menuPlaceholder: RGB
    public var menuTitle: RGB
    /// The menu's "No results": Arc's glyph colour on its own strips, made readable on a picked colour
    /// (Settings ▸ Links ▸ "Little Window color"), where Arc's #505166 on the dark menu is 2.6:1.
    public var menuEmpty: RGB
    /// The space's name in "Open in <Space>": its colour lightened on a dark button, darkened on a light one until it
    /// reads (Arc 1.174.3: a mint space's green as #0F7636 on the light button).
    public var spaceName: RGB
    /// The open padlock for a page that isn't served over https (#330): Arc's orange, its lightness moved until it
    /// reads on the strip as a graphic does (3:1), so it doesn't vanish on a red or an orange page.
    public var padlock: RGB

    /// A Little Window's strip: Little Arc's own for the appearance the window opened in (`openedDark`: the browser's,
    /// View ▸ Appearance included), never the page's colour. Arc takes the appearance as Little Arc opens and keeps it if
    /// it changes while open; a white page under Dark gave Cra a light strip (#1178, undoing #810's page colour).
    /// `color`: Settings ▸ Links ▸ "Little Window color"; the default keeps Little Arc's strip.
    public init(openedDark: Bool, target theme: SpaceTheme, color: LittleWindowColor = .standard) {
        self.init(page: color.strip(target: theme, systemDark: openedDark), target: theme, systemDark: openedDark, picked: color != .standard)
    }

    /// `page`: the colour the page reported ("#RRGGBB"), nil or malformed before it has one.
    public init(page: String?, target theme: SpaceTheme, systemDark: Bool) {
        self.init(page: page, target: theme, systemDark: systemDark, picked: false)
    }

    private init(page: String?, target theme: SpaceTheme, systemDark: Bool, picked: Bool) {
        let dark = LittleStripTones(target: theme, systemDark: systemDark)
        let reported = ToolbarColor.hex(reported: page, remembered: nil)
        let pageColour = reported.flatMap(HexColor.components).map { RGB($0.r, $0.g, $0.b) }
        light = reported.map { ToolbarColor.isLight(hex: $0) } ?? !systemDark
        if picked, let c = pageColour { light = Self.ratio(.black, c) >= Self.ratio(.white, c) }
        left = pageColour ?? (systemDark ? dark.left : Self.lightStripLeft)
        right = pageColour ?? (systemDark ? dark.right : Self.lightStripRight)
        // Arc's inks on its own strip; on a page's colour (a red, a mid grey) the same inks, taken further from
        // the strip until they read on it.
        let strip = left, isLight = light
        let orange = Self.rgb(233, 55, 0)
        padlock = picked ? orange : Self.graphic(orange, on: strip, lighter: !isLight)
        func ink(_ measured: RGB) -> RGB {
            guard !picked, pageColour != nil else { return measured }
            let c = AskOnPageTone.readable((measured.r, measured.g, measured.b), on: (strip.r, strip.g, strip.b), lighter: !isLight)
            return RGB(c.r, c.g, c.b)
        }
        guard light else {
            pill = Wash(white: 1, alpha: 0.09)
            pillHover = Wash(white: 1, alpha: 0.14)
            text = ink(Self.rgb(163, 161, 169))
            icon = ink(Self.rgb(110, 111, 128))
            iconHot = ink(Self.rgb(170, 168, 180))
            // Arc's #413946 over the pill's #38394A.
            iconHover = Wash(white: 1, alpha: 0.05)
            chip = Wash(white: 1, alpha: 31 / 255)
            chipHover = Wash(white: 1, alpha: 46 / 255)
            label = Self.rgb(130, 131, 146)
            button = Self.rgb(5, 6, 37)
            buttonBorder = Self.rgb(29, 30, 55)
            buttonHover = Self.rgb(22, 23, 52)
            badge = Self.rgb(23, 24, 50)
            badgeText = Self.rgb(139, 140, 153)
            menuGlyph = Self.rgb(80, 81, 102)
            menuPlaceholder = Self.rgb(142, 143, 157)
            menuTitle = RGB.white.mixed(with: button, 0.18)
            menuEmpty = pageColour == nil ? menuGlyph : menuPlaceholder
            spaceName = dark.spaceName
            if picked { makePickedReadable() }
            return
        }
        // Arc 1.174.3, light Mac: the pill a faint grey over the strip, #2F3033 text, the button #FDFDFF with "Open in"
        // #919191, a #EEEEF0 badge with #888889 text and a #BFBEBF chevron; the menu #FDFDFF with a #F6F6F8
        // highlight, #313334 names, a #BFBFC0 magnifier and a #919192 placeholder. The hovers weren't measured.
        pill = Wash(white: 0, alpha: 0.04)
        pillHover = Wash(white: 0, alpha: 0.07)
        text = ink(Self.rgb(0x2F, 0x30, 0x33))
        icon = ink(Self.rgb(0xB3, 0xAD, 0xB0))
        iconHot = text
        iconHover = Wash(white: 0, alpha: 0.06)
        chip = Wash(white: 0, alpha: 0.05)
        chipHover = Wash(white: 0, alpha: 0.09)
        label = Self.rgb(0x91, 0x91, 0x91)
        button = Self.rgb(0xFD, 0xFD, 0xFF)
        buttonBorder = Self.rgb(0xE9, 0xE9, 0xEA)
        buttonHover = Self.rgb(0xF6, 0xF6, 0xF8)
        badge = Self.rgb(0xEE, 0xEE, 0xF0)
        badgeText = Self.rgb(0x88, 0x88, 0x89)
        menuGlyph = Self.rgb(0xBF, 0xBF, 0xC0)
        menuPlaceholder = Self.rgb(0x91, 0x91, 0x92)
        menuTitle = Self.rgb(0x31, 0x33, 0x34)
        menuEmpty = pageColour == nil ? menuGlyph : menuPlaceholder
        let shown = theme.resolved(systemDark: systemDark)
        let c = HexColor.components(shown.accent ?? shown.colors.first ?? "#888888") ?? (0.5, 0.5, 0.5)
        let ink = picked ? c : AskOnPageTone.readable(c, on: (button.r, button.g, button.b), lighter: false)
        spaceName = RGB(ink.r, ink.g, ink.b)
        if picked { makePickedReadable() }
    }

    /// On a picked strip the address shares its ink with the profile name, and the hovered name with the
    /// hovered icons. Leave 0.15 above 4.5:1 and 3:1 for small differences in rounding. Even where the strip
    /// changes from dark to light, black on the lightened pill can still reach 4.66:1.
    private mutating func makePickedReadable() {
        let strip = left, lighter = !light
        let textRatio = 4.65, graphicRatio = 3.15
        func fill(_ base: RGB, _ wash: Wash) -> RGB {
            Self.pixel(RGB(wash.white, wash.white, wash.white), over: base, alpha: wash.alpha)
        }
        func grounds() -> (pills: [RGB], chips: [RGB], hotChip: RGB, hotIcons: [RGB]) {
            let normal = fill(strip, pill), hover = fill(strip, pillHover)
            // Only one control is hovered, but the puzzle piece stays lit while its menu is open.
            return ([normal, hover], [fill(normal, chip), fill(hover, chip)], fill(normal, chipHover),
                    [fill(normal, iconHover), fill(hover, iconHover)])
        }
        // If even black or white falls short, turn the washes towards the other end. Keep the appearance
        // the strip gave the traffic lights and use that direction for all its inks.
        let endpoint: RGB = light ? .black : .white
        var backgrounds = grounds()
        let washes = backgrounds.pills + backgrounds.chips + [backgrounds.hotChip] + backgrounds.hotIcons
        if washes.contains(where: { Self.ratio(endpoint, $0) < textRatio }) {
            let white = light ? 1.0 : 0.0
            pill.white = white
            pillHover.white = white
            chip.white = white
            chipHover.white = white
            iconHover.white = white
            backgrounds = grounds()
        }

        func ink(_ colour: RGB, reads: (RGB) -> Bool) -> RGB {
            var candidate = Self.pixel(colour)
            let (h, s, initial) = AskOnPageTone.hsl((colour.r, colour.g, colour.b))
            var l = initial
            while !reads(candidate), lighter ? l < 1 : l > 0 {
                l = lighter ? min(1, l + 0.005) : max(0, l - 0.005)
                let c = AskOnPageTone.at(h, s, l)
                candidate = Self.pixel(RGB(c.r, c.g, c.b))
            }
            return candidate
        }
        // ProfileAvatarView draws the eyes and smile on a disc of the same ink. Like the padlock's tile,
        // the disc changes with each candidate.
        func profile(_ c: RGB, on chip: RGB) -> Bool {
            Self.ratio(c, chip) >= textRatio && Self.ratio(c, Self.pixel(c, over: chip, alpha: 26 / 255)) >= graphicRatio
        }
        text = ink(text) { c in
            backgrounds.pills.allSatisfy { Self.ratio(c, $0) >= textRatio }
                && backgrounds.chips.allSatisfy { profile(c, on: $0) }
        }
        // Back shares the pill's icon inks but sits on the strip, with only its own wash on hover.
        let icons = backgrounds.pills + [strip]
        let hotIcons = backgrounds.hotIcons + [fill(strip, iconHover)]
        icon = ink(icon) { c in icons.allSatisfy { Self.ratio(c, $0) >= graphicRatio } }
        iconHot = ink(iconHot) { c in
            profile(c, on: backgrounds.hotChip) && hotIcons.allSatisfy { Self.ratio(c, $0) >= graphicRatio }
        }
        padlock = ink(padlock) { c in
            backgrounds.pills.allSatisfy {
                Self.ratio(c, $0) >= graphicRatio && Self.ratio(c, Self.pixel(c, over: $0, alpha: 0.1)) >= graphicRatio
            }
        }
        // The button, badge and menu are opaque. The selected space takes the button's hover colour.
        func buttonText(_ c: RGB) -> Bool {
            Self.ratio(c, button) >= textRatio && Self.ratio(c, buttonHover) >= textRatio
        }
        label = ink(label, reads: buttonText)
        spaceName = ink(spaceName, reads: buttonText)
        badgeText = ink(badgeText) { Self.ratio($0, badge) >= textRatio }
        menuGlyph = ink(menuGlyph) { Self.ratio($0, button) >= graphicRatio }
        menuPlaceholder = ink(menuPlaceholder) { Self.ratio($0, button) >= textRatio }
        menuEmpty = menuPlaceholder
        menuTitle = ink(menuTitle, reads: buttonText)
    }

    // Composite in sRGB bytes so that the next layer starts with the colour below it as drawn.
    private static func pixel(_ ink: RGB, over ground: RGB = .black, alpha: Double = 1) -> RGB {
        func channel(_ fg: Double, _ bg: Double) -> Double {
            let base = bg * 255
            return (base + (fg * 255 - base) * alpha).rounded() / 255
        }
        return RGB(channel(ink.r, ground.r), channel(ink.g, ground.g), channel(ink.b, ground.b))
    }

    private static func ratio(_ a: RGB, _ b: RGB) -> Double {
        AskOnPageTone.contrast((a.r, a.g, a.b), (b.r, b.g, b.b))
    }

    /// `c` with its HSL lightness stepped until it reaches 3:1 on `bg` (WCAG's minimum for a graphic), hue kept:
    /// lighter or darker as asked, the other way when that end can't reach it (white on a bright orange is 2.6:1).
    static func graphic(_ c: RGB, on bg: RGB, lighter: Bool) -> RGB {
        let (h, s, l0) = AskOnPageTone.hsl((c.r, c.g, c.b))
        func reads(_ l: Double) -> Bool { AskOnPageTone.contrast(AskOnPageTone.at(h, s, l), (bg.r, bg.g, bg.b)) >= 3 }
        func stepped(lighter: Bool) -> Double {
            var l = l0
            while !reads(l), lighter ? l < 1 : l > 0 { l = lighter ? min(1, l + 0.005) : max(0, l - 0.005) }
            return l
        }
        var l = stepped(lighter: lighter)
        if !reads(l) { l = stepped(lighter: !lighter) }
        let x = AskOnPageTone.at(h, s, l)
        return RGB(x.r, x.g, x.b)
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> RGB { RGB(Double(r) / 255, Double(g) / 255, Double(b) / 255) }
}
