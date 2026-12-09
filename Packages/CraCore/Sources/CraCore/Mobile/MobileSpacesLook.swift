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

    /// A folder row's icon, as the Mac draws it (`FolderIconLook`): its Change Icon… pick inside the folder or in its
    /// place, and its White or Black glyph colour.
    public struct FolderLook: Equatable {
        public var icon: FolderIconLook
        public var style: FolderIconStyle?

        public init(icon: FolderIconLook, style: FolderIconStyle?) {
            self.icon = icon
            self.style = style
        }
    }

    /// `moreFolderIcons`: the Mac's Settings ▸ Tabs ▸ "More folder icons", read from its synced settings.json
    /// (`macMoreFolderIcons`). Off, the Mac draws an emoji pick as the plain folder and every icon inside it.
    public static func folderLook(_ folder: SidebarItem, moreFolderIcons: Bool) -> FolderLook {
        FolderLook(icon: FolderIconLook.drawn(folder, enabled: moreFolderIcons), style: folder.folderIcon)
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
