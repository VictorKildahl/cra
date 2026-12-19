import Foundation

/// How the Spaces sheet in light mode mirrors the Mac's sidebar (#1446): the colour the Mac's sidebar shows, its
/// text and Arc's folder tones, and each folder's own icon from Change Icon….
extension MobileSpaces {
    /// The Spaces sheet in light mode, every colour "#RRGGBB". `lightText`: the theme reads dark, so the Mac
    /// writes white over it and so does the sheet.
    public struct SheetStyle: Equatable {
        public var fill: String
        public var lightText: Bool
        /// The rows' text and the Space's name: Arc's ink of a light theme (`SpaceTheme.ink`), white on a dark one.
        public var text: String
        /// The folder glyph: its outline, front and back panel, as the Mac draws them (`FolderTones`).
        public var folderEdge: String
        public var folderFront: String
        public var folderBack: String

        public init(fill: String, lightText: Bool, text: String, folderEdge: String, folderFront: String, folderBack: String) {
            (self.fill, self.lightText, self.text) = (fill, lightText, text)
            (self.folderEdge, self.folderFront, self.folderBack) = (folderEdge, folderFront, folderBack)
        }
    }

    /// The sheet in the colour the Mac's sidebar shows its top in on macOS Light (`SpaceTheme.sidebarTopOnLight`),
    /// with the Mac's text and folder colours. Before #1446 it was the first colour washed a third of the way to
    /// white whatever the theme's intensity, a guess from one TidBITS screenshot: a punchy red on the Mac came out
    /// pale on the phone.
    public static func sheetStyle(theme: SpaceTheme) -> SheetStyle {
        let shown = theme.resolved(systemDark: false)
        let dark = shown.isDark
        let fill = shown.sidebarTopOnLight
        let source = shown.accent ?? shown.colors.first ?? "#DDDDDD"
        if dark {
            // The Mac's dark themes: white over the sidebar, 85 % for the outline and 14 % for both panels (SpacePalette).
            let panels = fill.mixed(with: .white, 0.14)
            return SheetStyle(fill: fill.hex, lightText: true, text: RGB.white.mixed(with: fill, 0.08).hex,
                              folderEdge: fill.mixed(with: .white, 0.85).hex, folderFront: panels.hex, folderBack: panels.hex)
        }
        let tones = FolderTones(themeColor: source, dark: false)
        return SheetStyle(fill: fill.hex, lightText: false, text: SpaceTheme.ink(source).hex,
                          folderEdge: tones.outline.hex, folderFront: tones.front.hex, folderBack: tones.back.hex)
    }

    /// The Spaces sheet in dark mode in the colours the Mac's sidebar shows on macOS Dark (#1446, Brady): the theme's
    /// own colour, saturation and gradient, top to bottom as the sidebar runs (`SpaceTheme.sidebarOnDark`). Before,
    /// it was Arc Search's fixed shades of the theme's most colourful hue at one lightness, so an ink theme came out
    /// lilac and a muted one vivid. Text and folders are the Mac's for the theme's appearance; a theme too pale or
    /// too dark for that text at 4.5:1 takes the other side's, so every theme stays readable.
    public static func darkSheetStyle(theme: SpaceTheme) -> DarkSheetStyle {
        let shown = theme.resolved(systemDark: true)
        let (top, bottom) = shown.sidebarOnDark
        let source = shown.accent ?? shown.colors.first ?? "#DDDDDD"
        let white = RGB.white.mixed(with: top, 0.08)
        let ink = SpaceTheme.ink(source)
        func worst(_ text: RGB) -> Double { min(contrast(text, top), contrast(text, bottom)) }
        let lightText = worst(shown.isDark ? white : ink) >= 4.5 ? shown.isDark : worst(white) > worst(ink)
        if lightText {
            let panels = top.mixed(with: .white, 0.14)
            return DarkSheetStyle(top: top.hex, bottom: bottom.hex, bar: bottom.mixed(with: .white, 0.06).hex,
                                  title: white.hex, text: white.hex, closeDisc: top.mixed(with: .white, 0.18).hex,
                                  folderFront: panels.hex, folderBack: panels.hex, folderEdge: top.mixed(with: .white, 0.85).hex,
                                  lightText: true, closeGlyph: top.hex)
        }
        let tones = FolderTones(themeColor: source, dark: false)
        return DarkSheetStyle(top: top.hex, bottom: bottom.hex, bar: bottom.mixed(with: .black, 0.06).hex,
                              title: ink.hex, text: ink.hex, closeDisc: top.mixed(with: .black, 0.12).hex,
                              folderFront: tones.front.hex, folderBack: tones.back.hex, folderEdge: tones.outline.hex,
                              lightText: false, closeGlyph: top.mixed(with: .black, 0.5).hex)
    }

    /// WCAG 2's contrast ratio, 1 to 21.
    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        func luminance(_ c: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// A folder row's icon, as the Mac draws it (`FolderIconLook`): its Change Icon… pick inside the folder or in its
    /// place, and its White or Black glyph colour.
    public struct FolderLook: Equatable {
        public var icon: FolderIconLook
        public var style: FolderIconStyle?
        /// A live folder's plugin id (`cra.github`): the Mac prints the plugin's icon on the front in place of any
        /// Change Icon… pick, and the phone carries the bundled plugins' icons under the same ids.
        public var livePlugin: String?

        public init(icon: FolderIconLook, style: FolderIconStyle?, livePlugin: String? = nil) {
            self.icon = icon
            self.style = style
            self.livePlugin = livePlugin
        }
    }

    /// `moreFolderIcons`: the Mac's Settings ▸ Tabs ▸ "More folder icons", read from its synced settings.json
    /// (`macMoreFolderIcons`). Off, the Mac draws an emoji pick as the plain folder and every icon inside it.
    public static func folderLook(_ folder: SidebarItem, moreFolderIcons: Bool) -> FolderLook {
        FolderLook(icon: FolderIconLook.drawn(folder, enabled: moreFolderIcons), style: folder.folderIcon,
                   livePlugin: folder.liveFolder.flatMap(livePlugin))
    }

    /// The plugin that draws a live folder, as the Mac's `LiveFolderPluginStore.entry(for:)` finds it: its own id, or
    /// for a folder from before plugins the bundled one that took over its source.
    static func livePlugin(_ live: LiveFolderData) -> String? {
        if let id = live.plugin?.id { return id }
        switch live.source {
        case .github: return "cra.github"
        case .gitlab: return "cra.gitlab"
        case .plugin: return nil
        }
    }

    /// "More folder icons" in the Mac's synced settings.json. Only a Mac with the switch on writes an emoji pick or
    /// Replace Folder, so while that file isn't on the phone (iCloud brings another device's files down only when
    /// asked) what the sidebar holds is shown: nil reads as on.
    public static func macMoreFolderIcons(settings data: Data?) -> Bool {
        struct Switch: Decodable { var moreFolderIcons: Bool? }
        guard let data, let read = try? JSONDecoder().decode(Switch.self, from: data) else { return true }
        return read.moreFolderIcons ?? false
    }
}

extension SpaceTheme {
    /// The top of the Mac's sidebar as it shows on macOS Light, over a white window behind (the phone's light mode
    /// has no desktop of its own), opaque. A theme made in the editor, or one colour, is its colour at Arc's
    /// one-colour opacity over Arc's material, light or dark by the theme's appearance (`SidebarBackdrop`); an
    /// imported vibrant one its first stop at its opacity over the blurred window (CraTuning's dim 0.36 and lift
    /// 0.35); any other is opaque, its colour pulled toward white (or black, dark) as its intensity drops. The same
    /// sums as `SpacePalette` and `ShellView` on the Mac. Call it on a resolved theme.
    public var sidebarTopOnLight: RGB {
        let dark = isDark
        let base = HexColor.components(colors.first ?? "#DDDDDD") ?? (0.5, 0.5, 0.5)
        let pull = vibrant || solid ? 0 : (1 - intensity) * (dark ? 0.35 : 0.6)
        let stop = RGB(base.r, base.g, base.b).mixed(with: dark ? .black : .white, max(0, min(1, pull)))
        func over(_ backdrop: SidebarBackdrop, alpha: Double) -> RGB {
            // The material over white: its lift, then the backdrop it passes under the dim.
            let ground = backdrop.liftTop + (1 - backdrop.liftTop) * (1 - backdrop.dim)
            return RGB(ground, ground, ground).mixed(with: stop, alpha)
        }
        if drawnOverMaterial {
            let material: SidebarBackdrop = usesLightMaterial(systemDark: false) ? .solidActiveLight
                : drawnOverDarkGradientMaterial ? .solidActiveDarkGradient : .solidActive
            return over(material, alpha: Self.solidAlpha(intensity: intensity))
        }
        if vibrant {
            let alpha = dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 1.70)
            let blur = dark ? SidebarBackdrop(source: .blur, dim: 0.804, liftTop: 0.287, liftBottom: 0.287)
                : SidebarBackdrop(source: .blur, dim: 0.36, liftTop: 0.35, liftBottom: 0.35)
            return over(blur, alpha: alpha)
        }
        return stop
    }

    /// The Mac's sidebar on macOS Dark over a black window behind (the phone's dark mode has no desktop of its own),
    /// opaque: its top, and its bottom-left corner in a 1440 × 900 window, where the 45° gradient has run about half
    /// its length. The same sums as `sidebarTopOnLight`, with the stops `SpacePalette` makes (one colour gets a
    /// second, pulled 0.15 further) and the material macOS Dark draws them over: over black only its lift is left.
    /// Call it on a resolved theme.
    public var sidebarOnDark: (top: RGB, bottom: RGB) {
        let dark = isDark
        let base = colors.isEmpty ? ["#DDDDDD"] : colors
        let pull = vibrant || solid ? 0 : (1 - intensity) * (dark ? 0.35 : 0.6)
        func pulled(_ hex: String, _ amount: Double) -> RGB {
            let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
            return RGB(c.r, c.g, c.b).mixed(with: dark ? .black : .white, max(0, min(1, amount)))
        }
        var stops = base.map { pulled($0, pull) }
        if stops.count == 1 { stops.append(pulled(base[0], pull + 0.15)) }
        let ground: Double, alphaTop: Double, alphaBottom: Double
        if drawnOverMaterial {
            let material: SidebarBackdrop = usesLightMaterial(systemDark: true) ? .solidActiveLight
                : drawnOverDarkGradientMaterial ? .solidActiveDarkGradient : solid ? .solidActiveDarkOneColour : .solidActive
            ground = material.liftTop
            (alphaTop, alphaBottom) = (Self.solidAlpha(intensity: intensity), Self.solidAlpha(intensity: intensity))
        } else if vibrant {
            ground = dark ? 0.287 : 0.35
            alphaTop = dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 1.70)
            alphaBottom = dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 2.35)
        } else {
            (ground, alphaTop, alphaBottom) = (0, 1, 1)
        }
        let n = stops.count
        let drawn = stops.enumerated().map { i, c in
            SpaceGradient.RGBA(r: c.r, g: c.g, b: c.b, a: alphaTop + (alphaBottom - alphaTop) * Double(i) / Double(n - 1))
        }
        func opaque(_ c: SpaceGradient.RGBA) -> RGB { RGB(ground, ground, ground).mixed(with: RGB(c.r, c.g, c.b), c.a) }
        let corner = SpaceGradient.position(x: 0, y: 900, width: 1440, height: 900)
        return (opaque(drawn[0]), opaque(SpaceGradient.color(drawn, at: corner)))
    }

    /// Arc's light-theme ink: the colour at 13.5 % of its brightness, a touch more saturated.
    public static func ink(_ hex: String) -> RGB {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        var (h, s, v) = hsb(c.r, c.g, c.b)
        s = min(1, s + 0.10)
        v *= 0.135
        let o = rgb(h: h, s: s, v: v)
        return RGB(o.0, o.1, o.2)
    }
}

extension RGB {
    /// "#RRGGBB", each channel clamped to 0...1.
    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
