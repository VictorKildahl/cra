import CraCore
import Foundation
import Testing

/// The Little Window's strip in the page's colour, and its controls and menu for a light or a dark strip.
struct LittleChromeTonesTests {
    static let space = SpaceTheme(colors: ["#D9F2E8"], intensity: 0.8, noise: 0, appearance: "auto", accent: "#D9F2E8")

    static func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    static func contrast(_ a: RGB, _ b: RGB) -> Double { AskOnPageTone.contrast((a.r, a.g, a.b), (b.r, b.g, b.b)) }

    /// A page's colour fills the strip, as it fills a browser window's toolbar and Peek's bar.
    @Test
    func thePagesColourFillsTheStrip() {
        let navy = LittleChromeTones(page: "#1E2A44", target: Self.space, systemDark: false)
        #expect(Self.bytes(navy.left) == [0x1E, 0x2A, 0x44] && navy.left == navy.right)
        #expect(!navy.light)
        let white = LittleChromeTones(page: "#FFFFFF", target: Self.space, systemDark: true)
        #expect(Self.bytes(white.left) == [255, 255, 255] && white.light)
    }

    /// Before the page reports one, Little Arc's own strip for the Mac's appearance (Arc 1.174.3 follows macOS).
    @Test
    func withoutAPageColourTheStripFollowsMacOS() {
        let dark = LittleChromeTones(page: nil, target: Self.space, systemDark: true)
        #expect(dark.left == LittleStripTones.stripLeft && dark.right == LittleStripTones.stripRight && !dark.light)
        let light = LittleChromeTones(page: "", target: Self.space, systemDark: false)
        #expect(Self.bytes(light.left) == [0xEB, 0xEC, 0xFE] && Self.bytes(light.right) == [0xFE, 0xF5, 0xF5] && light.light)
    }

    /// On its own strips the controls keep Arc's measured colours: the dark Little Arc's, and 1.174.3's light one.
    @Test
    func arcsOwnStripsKeepArcsColours() {
        let dark = LittleChromeTones(page: nil, target: Self.space, systemDark: true)
        #expect(Self.bytes(dark.text) == [163, 161, 169] && Self.bytes(dark.button) == [5, 6, 37])
        #expect(Self.bytes(dark.label) == [130, 131, 146] && Self.bytes(dark.menuGlyph) == [80, 81, 102])
        #expect(dark.spaceName == LittleStripTones(target: Self.space, systemDark: true).spaceName)
        let light = LittleChromeTones(page: nil, target: Self.space, systemDark: false)
        #expect(Self.bytes(light.text) == [0x2F, 0x30, 0x33] && Self.bytes(light.button) == [0xFD, 0xFD, 0xFF])
        #expect(Self.bytes(light.label) == [0x91, 0x91, 0x91] && Self.bytes(light.menuTitle) == [0x31, 0x33, 0x34])
    }

    /// The address reads on any page's colour: 4.5:1, or as far as white or black can on a strip the browser window's
    /// toolbar also calls dark or light (white on #FF0000 is 4:1).
    @Test(arguments: ["#FF0000", "#8C8C8C", "#1E2A44", "#2E7D32", "#FFFFFF", "#F8D558", "#000000", "#6C2BD9"])
    func theAddressReadsOnThePagesColour(page: String) {
        let tones = LittleChromeTones(page: page, target: Self.space, systemDark: false)
        #expect(tones.light == ToolbarColor.isLight(hex: page))
        let best = min(4.5, Self.contrast(tones.light ? .black : .white, tones.left)) - 0.01
        #expect(Self.contrast(tones.text, tones.left) >= best, "address on \(page)")
        #expect(Self.contrast(tones.icon, tones.left) >= best, "icons on \(page)")
    }

    /// The space's name reads on the light button in a dark shade of its colour, as Arc 1.174.3 draws it.
    @Test
    func theSpaceNameIsDarkenedOnALightButton() {
        let tones = LittleChromeTones(page: "#FFFFFF", target: Self.space, systemDark: false)
        #expect(Self.contrast(tones.spaceName, tones.button) >= 4.5)
        let mint = SpaceTheme.hsb(0xD9 / 255, 0xF2 / 255, 0xE8 / 255).h
        #expect(abs(SpaceTheme.hsb(tones.spaceName.r, tones.spaceName.g, tones.spaceName.b).h - mint) < 0.02)
    }

    /// The padlock reads on any page's colour, a red one included (Arc's orange on #D32F2F was lost), and keeps
    /// Arc's orange where it already reads.
    @Test(arguments: ["#D32F2F", "#E93700", "#FF6A00", "#FFFFFF", "#1E2A44", "#000000", "#8C8C8C"])
    func thePadlockReadsOnThePagesColour(page: String) {
        let tones = LittleChromeTones(page: page, target: Self.space, systemDark: false)
        #expect(Self.contrast(tones.padlock, tones.left) >= 3 - 0.01, "padlock on \(page)")
    }

    @Test
    func thePadlockIsArcsOrangeWhereItReads() {
        #expect(Self.bytes(LittleChromeTones(page: "#FFFFFF", target: Self.space, systemDark: false).padlock) == [233, 55, 0])
        #expect(Self.bytes(LittleChromeTones(page: nil, target: Self.space, systemDark: true).padlock) == [233, 55, 0])
    }

    /// Little Arc takes the browser's appearance as it opens, View ▸ Appearance included, and never the page: a white
    /// page gave Cra a light strip under Dark (#1178), where Arc's is its dark one. The strip is Arc's own for the
    /// appearance the window opened in, whatever the page reports.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1178"))
    func theStripTakesTheAppearanceItOpenedIn() {
        let dark = LittleChromeTones(openedDark: true, target: Self.space)
        #expect(!dark.light && dark.left == LittleStripTones.stripLeft && dark.right == LittleStripTones.stripRight)
        #expect(dark == LittleChromeTones(page: nil, target: Self.space, systemDark: true))
        let light = LittleChromeTones(openedDark: false, target: Self.space)
        #expect(light.light && Self.bytes(light.left) == [0xEB, 0xEC, 0xFE] && Self.bytes(light.right) == [0xFE, 0xF5, 0xF5])
    }

    /// Settings ▸ Links ▸ "Little Window color" (Discussions #1806). Default is Little Arc's strip in either
    /// appearance, as before the setting (#549, #1178).
    @Test
    func theDefaultColourKeepsLittleArcsStrip() {
        for dark in [false, true] {
            #expect(LittleChromeTones(openedDark: dark, target: Self.space, color: .standard)
                == LittleChromeTones(openedDark: dark, target: Self.space))
            let standard = LittleChromeTones(openedDark: dark, target: Self.space)
            #expect(standard.menuEmpty == standard.menuGlyph, "Arc's \"No results\" on its own strip")
        }
        #expect(AppSettings().littleWindowColor == .standard)
        #expect(LittleWindowColor.allCases.map(\.label) == ["Default", "Space color", "Black"])
    }

    /// The fixed colours from LittleChromeTones on main before the setting (3a6e64e41).
    @Test
    func defaultColoursKeepTheMeasuredValues() {
        for dark in [false, true] {
            let t = LittleChromeTones(openedDark: dark, target: Self.space, color: .standard)
            func rgb(_ r: Int, _ g: Int, _ b: Int) -> RGB { RGB(Double(r) / 255, Double(g) / 255, Double(b) / 255) }
            let actual = [t.left, t.right, t.text, t.icon, t.iconHot, t.label, t.button, t.buttonBorder,
                          t.buttonHover, t.badge, t.badgeText, t.menuGlyph, t.menuPlaceholder, t.menuEmpty]
            let expected: [RGB] = dark
                ? [rgb(36,36,56), rgb(49,35,57), rgb(163,161,169), rgb(110,111,128), rgb(170,168,180),
                   rgb(130,131,146), rgb(5,6,37), rgb(29,30,55), rgb(22,23,52), rgb(23,24,50),
                   rgb(139,140,153), rgb(80,81,102), rgb(142,143,157), rgb(80,81,102)]
                : [rgb(235,236,254), rgb(254,245,245), rgb(47,48,51), rgb(179,173,176), rgb(47,48,51),
                   rgb(145,145,145), rgb(253,253,255), rgb(233,233,234), rgb(246,246,248), rgb(238,238,240),
                   rgb(136,136,137), rgb(191,191,192), rgb(145,145,146), rgb(191,191,192)]
            #expect(actual == expected, "Default colours, dark=\(dark)")
            #expect(t.padlock == RGB(0.9137254901960784, 0.2156862745098039, 0))
            #expect(t.light == !dark)
            #expect(t.pill == LittleChromeTones.Wash(white: dark ? 1 : 0, alpha: dark ? 0.09 : 0.04))
            #expect(t.pillHover == LittleChromeTones.Wash(white: dark ? 1 : 0, alpha: dark ? 0.14 : 0.07))
            #expect(t.iconHover == LittleChromeTones.Wash(white: dark ? 1 : 0, alpha: dark ? 0.05 : 0.06))
            #expect(t.chip == LittleChromeTones.Wash(white: dark ? 1 : 0, alpha: dark ? 31 / 255 : 0.05))
            #expect(t.chipHover == LittleChromeTones.Wash(white: dark ? 1 : 0, alpha: dark ? 46 / 255 : 0.09))
            #expect(t.menuTitle == (dark ? RGB.white.mixed(with: rgb(5,6,37), 0.18) : rgb(49,51,52)))
            let name = dark ? RGB(0.9582745098039216, 0.9857254901960785, 0.9747450980392157)
                            : RGB(0.17588235294117627, 0.5141176470588226, 0.3788235294117641)
            #expect(t.spaceName == name)
        }
    }

    /// Black: a black strip with the dark strip's controls, on a light Mac too, the address readable on it.
    @Test
    func blackMakesTheStripBlack() {
        for dark in [false, true] {
            let black = LittleChromeTones(openedDark: dark, target: Self.space, color: .black)
            #expect(Self.bytes(black.left) == [0, 0, 0] && black.left == black.right && !black.light)
            #expect(Self.contrast(black.text, black.left) >= 4.5)
            // "No results" in the "Open in" menu reads on the menu (Arc's glyph colour there is 2.6:1).
            #expect(Self.contrast(black.menuEmpty, black.button) >= 4.5)
        }
    }

    /// Space color: the strip takes the colour of the space "Open in" names (its accent, else its first colour, of
    /// the half macOS shows), so it changes with the pick there, and its inks follow the strip, not macOS.
    @Test
    func spaceColourFollowsTheSpaceOpenInNames() {
        let navy = SpaceTheme(colors: ["#1E2A44", "#30406A"], intensity: 0.8, noise: 0, appearance: "auto")
        let onNavy = LittleChromeTones(openedDark: false, target: navy, color: .space)
        #expect(Self.bytes(onNavy.left) == [0x1E, 0x2A, 0x44] && onNavy.left == onNavy.right && !onNavy.light)
        let onMint = LittleChromeTones(openedDark: true, target: Self.space, color: .space)
        #expect(Self.bytes(onMint.left) == [0xD9, 0xF2, 0xE8] && onMint.light)
        #expect(Self.contrast(onMint.text, onMint.left) >= 4.5 && Self.contrast(onNavy.text, onNavy.left) >= 4.5)
    }

    /// The pick is kept in settings.json and reported like every other setting; a file from before it, or with a value
    /// this version doesn't know, reads as Default.
    @Test
    func theColourIsSaved() throws {
        for color in LittleWindowColor.allCases {
            var settings = AppSettings()
            settings.littleWindowColor = color
            let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
            #expect(saved.littleWindowColor == color)
        }
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).littleWindowColor == .standard)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"littleWindowColor":"rainbow"}"#.utf8)).littleWindowColor == .standard)
        #expect(UsageStats.reportedSettings.contains("littleWindowColor"))
    }
}

struct PickedLittleChromeTonesTests {
    private static func tones(_ colour: String, dark: Bool = false, pick: LittleWindowColor = .space) -> LittleChromeTones {
        let theme = SpaceTheme(colors: [colour], intensity: 0.8, noise: 0, appearance: "auto", accent: colour)
        return LittleChromeTones(openedDark: dark, target: theme, color: pick)
    }

    // Round each layer before painting the next. On black, the hovered pill gives #242424, then the chip
    // gives #3F3F3F. Rounding only at the end gives #3E3E3E and misses a failure at 4.48:1.
    private struct Pixel {
        let r, g, b: Int

        init(_ r: Int, _ g: Int, _ b: Int) { (self.r, self.g, self.b) = (r, g, b) }

        init(_ c: RGB) {
            r = Int((c.r * 255).rounded())
            g = Int((c.g * 255).rounded())
            b = Int((c.b * 255).rounded())
        }

        var hex: String { String(format: "#%02X%02X%02X", r, g, b) }

        func contrast(_ other: Pixel) -> Double {
            func luminance(_ pixel: Pixel) -> Double {
                func linear(_ byte: Int) -> Double {
                    let c = Double(byte) / 255
                    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(pixel.r) + 0.7152 * linear(pixel.g) + 0.0722 * linear(pixel.b)
            }
            let a = luminance(self), b = luminance(other)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }

        func adding(_ colour: RGB, _ alpha: Double) -> Pixel {
            let ink = Pixel(colour)
            // The opacities in the views are hundredths or 255ths. Keep half-byte ties exact.
            let scale = 5100, weight = Int((alpha * Double(scale)).rounded())
            func channel(_ base: Int, _ top: Int) -> Int {
                (base * (scale - weight) + top * weight + scale / 2) / scale
            }
            return Pixel(channel(r, ink.r), channel(g, ink.g), channel(b, ink.b))
        }

        func adding(_ wash: LittleChromeTones.Wash) -> Pixel {
            adding(RGB(wash.white, wash.white, wash.white), wash.alpha)
        }
    }

    @Test
    func pickedInksOnRoundedBackgrounds() {
        func check(_ name: String, _ ink: RGB, _ background: Pixel, _ minimum: Double, _ foreground: String, _ ground: String) {
            let pixel = Pixel(ink)
            #expect(pixel.hex == foreground && background.hex == ground, "\(name)")
            #expect(pixel.contrast(background) >= minimum, "\(name)")
        }

        let black = Self.tones("#000000", pick: .black)
        let hover = Pixel(black.left).adding(black.pillHover)
        check("profile during pill hover", black.text, hover.adding(black.chip), 4.5, "#ADACB3", "#3F3F3F")
        let blue = Self.tones("#0000FF")
        check("hovered profile", blue.iconHot, Pixel(blue.left).adding(blue.pill).adding(blue.chipHover), 4.5, "#E1E0E4", "#4141FF")
        let grey = Self.tones("#767676")
        check("tiled padlock", grey.padlock, Pixel(grey.left).adding(grey.pill).adding(grey.padlock, 0.1), 3, "#481100", "#76706F")
        // Back sits left of the pill. Ink chosen for the pill alone gave 2.99:1 on grey and 2.68:1 on magenta.
        check("Back", grey.icon, Pixel(grey.left), 3.15, "#2C292A", "#767676")
        check("hovered Back", grey.iconHot, Pixel(grey.left).adding(grey.iconHover), 3.15, "#1D1D1F", "#7E7E7E")
        let magenta = Self.tones("#CE00CE")
        check("Back", magenta.icon, Pixel(magenta.left), 3.15, "#D4D4DA", "#CE00CE")
        check("hovered Back", magenta.iconHot, Pixel(magenta.left).adding(magenta.iconHover), 3.15, "#CDCCD3", "#C400C4")
        let teal = Self.tones("#003333")
        check("icons during pill hover", teal.icon, Pixel(teal.left).adding(teal.pillHover), 3, "#9999A7", "#245050")
        let olive = Self.tones("#708040")
        check("hovered space name", olive.spaceName, Pixel(olive.buttonHover), 4.5, "#66743A", "#F6F6F8")
        let chip = Pixel(black.left).adding(black.pill).adding(black.chipHover)
        check("hovered face", black.iconHot, chip.adding(black.iconHot, 26 / 255), 3, "#B1AFBA", "#4C4C4D")
        check("open puzzle during pill hover", black.iconHot, hover.adding(black.iconHover), 3, "#B1AFBA", "#2F2F2F")
    }

    // Every byte along the dark and light halves of each hue, including pastels and the change of
    // appearance. A single channel step can change which ink clears the minimum.
    @Test(arguments: Array(stride(from: 0, to: 360, by: 5)))
    func pickedColoursKeepEveryInkReadable(hue: Int) {
        var text = (ratio: Double.infinity, sample: ""), graphic = text
        func measure(_ colour: String, dark: Bool, pick: LittleWindowColor = .space) {
            let t = Self.tones(colour, dark: dark, pick: pick)
            func check(_ ink: Pixel, _ background: Pixel, _ name: String, graphic isGraphic: Bool = false) {
                let ratio = ink.contrast(background)
                if ratio < (isGraphic ? graphic.ratio : text.ratio) {
                    let sample = "\(name) \(ink.hex) on \(background.hex), \(pick) \(colour), dark=\(dark)"
                    if isGraphic { graphic = (ratio, sample) } else { text = (ratio, sample) }
                }
            }
            func profile(_ ink: RGB, on chip: Pixel) {
                check(Pixel(ink), chip, "profile name and chevron")
                check(Pixel(ink), chip.adding(ink, 26 / 255), "profile face", graphic: true)
            }
            let strip = Pixel(t.left), normal = strip.adding(t.pill)
            check(Pixel(t.icon), strip, "Back", graphic: true)
            check(Pixel(t.iconHot), strip.adding(t.iconHover), "hovered Back", graphic: true)
            for pill in [normal, strip.adding(t.pillHover)] {
                check(Pixel(t.text), pill, "address")
                check(Pixel(t.icon), pill, "magnifier and icons", graphic: true)
                check(Pixel(t.iconHot), pill.adding(t.iconHover), "hovered icon or open puzzle", graphic: true)
                check(Pixel(t.padlock), pill, "address padlock", graphic: true)
                check(Pixel(t.padlock), pill.adding(t.padlock, 0.1), "tiled padlock", graphic: true)
                profile(t.text, on: pill.adding(t.chip))
                if (Pixel(.black).contrast(pill) > Pixel(.white).contrast(pill)) != t.light {
                    Issue.record("Pill \(pill.hex) and traffic lights disagree on \(colour)")
                }
            }
            profile(t.iconHot, on: normal.adding(t.chipHover))
            let menu = Pixel(t.button)
            for background in [menu, Pixel(t.buttonHover)] {
                check(Pixel(t.label), background, "Open in and chevron")
                check(Pixel(t.spaceName), background, "space name")
                check(Pixel(t.menuTitle), background, "space row")
            }
            check(Pixel(t.badgeText), Pixel(t.badge), "shortcut")
            check(Pixel(t.menuGlyph), menu, "menu magnifier and chevron", graphic: true)
            check(Pixel(t.menuPlaceholder), menu, "placeholder")
            check(t.light ? Pixel(t.menuTitle) : menu.adding(.white, 0.9), menu, "search")
            check(Pixel(t.menuEmpty), menu, "No results")
            if let tile = HexColor.components(colour) {
                check(Pixel(LittleMoveMenu.iconColor(onTile: colour)), Pixel(RGB(tile.r, tile.g, tile.b)), "space icon", graphic: true)
            }
            let extensionInk = Pixel(t.light ? t.menuTitle : .white)
            check(extensionInk, menu, "extension name and icon")
            check(extensionInk, Pixel(t.light ? t.buttonHover : LittleExtensionsMenu.darkHighlight), "selected extension")
        }

        for dark in [false, true] {
            if hue == 0 {
                // Work, the hovered space name, the weakest lightened and darkened pills, and the teal icons.
                for colour in ["#6E9A72", "#708040", "#EC0307", "#A16932", "#003333"] {
                    measure(colour, dark: dark)
                    measure(colour, dark: dark, pick: .black)
                }
                for grey in 0...255 { measure(String(format: "#%06X", grey * 0x010101), dark: dark) }
            }
            for level in 1..<510 {
                let lightness = Double(level) / 510
                for saturation in [0.5, 1.0] {
                    let v = lightness + saturation * min(lightness, 1 - lightness)
                    let (r, g, b) = SpaceTheme.rgb(h: Double(hue) / 360, s: 2 * (1 - lightness / v), v: v)
                    measure(Pixel(RGB(r, g, b)).hex, dark: dark)
                }
            }
        }
        #expect(text.ratio >= 4.65, "\(text.sample)")
        #expect(graphic.ratio >= 3.15, "\(graphic.sample)")
    }
}
