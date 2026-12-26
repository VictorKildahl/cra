import AppKit
import Observation
import SwiftUI

/// Colors derived from a space theme, the way Arc derives a
/// semanticColorPalette from the window theme.
struct SpacePalette: Equatable {
    let isDark: Bool
    let gradientColors: [Color]
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    let hoverFill: Color
    let selectedFill: Color
    let separator: Color
    /// The sidebar URL pill and a favorite tile at rest; both take `pillHoverFill` under the pointer.
    let pillFill: Color
    /// Arc 1.172.1 (live, 9 Nov 2026, GitHub #293): the URL pill and the favorite tiles share one hover,
    /// a shade darker on light themes and lighter on dark ones. Cra's pill went near-white instead.
    let pillHoverFill: Color
    let toolbarFill: Color
    let folderTint: Color
    /// Light themes: Arc's folder glyph (FolderTones), an opaque front in tintedLight, the outline in
    /// shadedDark and the back panel in midTone. Dark themes keep Cra's own: white at 14 % (fill) and
    /// 85 % (outline) over the sidebar, flattened onto the sidebar's colour so an open folder is opaque.
    let folderFill: Color
    let folderBack: Color
    /// A renamed split's pane count (Arc: the palette's cutoutColor). Arc 1.171 live, 3 Nov: the theme
    /// colour at ~60% on a dark theme; a light theme takes tintedLight, as the folder front does.
    let countBadgeFill: Color
    let noise: Double
    /// The grain's texture (Arc's overlay: grain, sand, denim, tweed; #1293).
    var texture: ThemeOverlay = .grain
    /// Opacity of the gradient over the blurred desktop at the top and bottom
    /// stops (1 when not vibrant). Arc's light themes get more opaque downwards.
    var gradientAlpha: Double
    var gradientAlphaBottom: Double
    /// Sidebar follows the page under "Translucent sidebar" (PageTint.glassFade): the page's colour is drawn opaque and
    /// a vertical mask fades it to this opacity, the glass's, below the toolbar's band. nil: no fade.
    var glassFade: Double?
    let vibrant: Bool
    /// One flat colour over Arc's solid-theme material (ShellView.solidBackdrop).
    let solid: Bool
    /// Whether that material is Arc's light one: the space's Light or Dark, or macOS' on Auto (#455).
    var lightMaterial = false
    /// A gradient whose colours read dark, over Arc's darker material for those (#643).
    var darkGradient = false
    /// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366): the colours over SidebarGlass's material.
    var glass = false
    /// One colour over Arc's material, and whether macOS itself shows Dark: with the window inactive, Arc lays both
    /// on a dark grey on macOS Dark (SidebarBackdrop.solidInactiveDark, #876).
    var oneColour = false
    var macOSDark = false
    /// The docked sidebar's own answer to `darkGradient` and `oneColour`: a theme made in the editor has Arc's light
    /// style, which keeps the lighter grey there but not in the floating sidebar (#2363).
    var dockedDarkGradient = false
    var dockedOneColour = false
    /// The sidebar's colour at the bottom of the tab list, opaque, as it shows over its material: what a
    /// now-playing card in the theme's colour is laid over (NowPlayingTint.theme, Ideas #366).
    var playerGround: Color = .clear
    /// The grey a see-through theme's colours are judged over: about what its material shows over a typical desktop,
    /// which Cra cannot know.
    var groundGrey = 0.0
    /// The sidebar's colour at both ends of `stretch` of the gradient, opaque, in Display P3 numbers: what a group's
    /// card is laid over, which its name reads against (GroupColor.title, #1268).
    func grounds(along stretch: ClosedRange<Double>) -> [RGB] {
        func rgba(_ color: Color, _ alpha: Double) -> SpaceGradient.RGBA {
            let c = NSColor(color).usingColorSpace(.extendedSRGB) ?? .gray
            return SpaceGradient.RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: alpha)
        }
        let last = Double(max(1, gradientColors.count - 1))
        let stops = gradientColors.enumerated().map { i, color in
            rgba(color, gradientAlpha + (gradientAlphaBottom - gradientAlpha) * Double(i) / last)
        }
        return SpaceGradient.grounds(stops, overlay: overlay.map { rgba($0, 1) }, over: groundGrey, along: stretch, fadingTo: glassFade)
    }
    /// Added to every channel of the gradient as drawn: an opaque theme in a window that isn't in front, as Arc's
    /// (OpaqueThemeInactive, #1401). Set per window by `shown(windowActive:)`; 0 everywhere else.
    var inactiveShift = 0.0
    /// The theme's intensity, which sets how far an opaque light theme moves while inactive (OpaqueThemeInactive, #1401).
    var themeIntensity = 0.5
    /// A three-colour theme's third colour, toned as the gradient's are: Arc's overlay, laid over the gradient from the top
    /// down (SpaceGradient.overlayOpacity, #1581). nil for one or two colours.
    var overlay: Color?

    /// This palette as a window draws it: an opaque theme shifted while the window is inactive (#1401). A see-through
    /// theme changes with its material instead (SidebarBackdrop).
    func shown(windowActive: Bool) -> SpacePalette {
        var p = self
        p.inactiveShift = OpaqueThemeInactive.shift(opaque: !vibrant, dark: isDark, windowActive: windowActive, intensity: themeIntensity)
        return p
    }

    /// Arc's one-colour opacity (SpaceTheme.solidAlpha, where the measurements are).
    static func solidAlpha(intensity: Double) -> Double { SpaceTheme.solidAlpha(intensity: intensity) }

    /// Outline and fill for a folder glyph; nil (Auto) is the theme's pair.
    func folderColors(_ style: FolderIconStyle?) -> (tint: Color, fill: Color, back: Color) {
        switch style {
        case nil: return (folderTint, folderFill, folderBack)
        case .white?: return (.white.opacity(0.92), .white.opacity(0.22), .white.opacity(0.22))
        case .black?: return (.black.opacity(0.8), .black.opacity(0.12), .black.opacity(0.12))
        }
    }
}

extension SpaceTheme {
    static func blend(_ a: String, _ b: String, _ t: Double) -> Color {
        let x = HexColor.components(a) ?? (0.5, 0.5, 0.5), y = HexColor.components(b) ?? (0.5, 0.5, 0.5)
        let k = max(0, min(1, t))
        return Color(.sRGB, red: x.r + (y.r - x.r) * k, green: x.g + (y.g - x.g) * k, blue: x.b + (y.b - x.b) * k, opacity: 1)
    }

    /// A colour of an opaque theme on Light, over Arc's grey (OpaqueThemeLight, #1401).
    static func overArcGround(_ hex: String, intensity: Double) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        return Color(.sRGB, red: OpaqueThemeLight.channel(c.r, intensity: intensity),
                     green: OpaqueThemeLight.channel(c.g, intensity: intensity),
                     blue: OpaqueThemeLight.channel(c.b, intensity: intensity), opacity: 1)
    }

    private static func mix(_ hex: String, towardWhite: Bool, amount: Double) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        let target = towardWhite ? 1.0 : 0.0
        let a = max(0, min(1, amount))
        return Color(.sRGB, red: c.r + (target - c.r) * a, green: c.g + (target - c.g) * a, blue: c.b + (target - c.b) * a, opacity: 1)
    }

    /// Arc's toolbar band: the first theme colour pushed to a dark, fully
    /// saturated shade on light themes (Victor: #72601D) and a muted,
    /// slightly darker one on dark themes (JYSK: #0E0B16).
    /// Light: 46% brightness, saturation +0.10 (Victor #F8D558 → #725F1D, Arc #72601D).
    /// Dark: 60% saturation, 80% brightness (JYSK #010220 → #0A0B19, Arc #0E0B16).
    /// Arc's light-theme ink: the first theme colour pushed to ~13% brightness
    /// (Victor #F8D558 → ≈#201A0C; Arc's row titles sample 32/26/0).
    static func inkColor(_ hex: String) -> Color {
        let o = ink(hex)
        return Color(.sRGB, red: o.r, green: o.g, blue: o.b, opacity: 1)
    }

    static func toolbarColor(_ hex: String, dark: Bool) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        var (h, s, v) = hsb(c.r, c.g, c.b)
        if dark { s *= 0.6; v *= 0.8 } else { s = min(1, s + 0.10); v *= 0.46 }
        let o = rgb(h: h, s: s, v: v)
        return Color(.sRGB, red: o.0, green: o.1, blue: o.2, opacity: 1)
    }

    /// The theme as macOS shows it now: an Auto theme's light or dark half. Read under
    /// observation tracking, a switch of macOS' appearance redraws whatever showed the old half.
    var shown: SpaceTheme { resolved(systemDark: SystemAppearance.shared.isDark) }

    var emptyCardGround: (appearance: String, lightness: Double) {
        (appearance, CardVeil.lightness(of: shown.colors))
    }

    var palette: SpacePalette { palette(forcedDark: SystemAppearance.shared.forcedDark) }

    /// The palette with View ▸ Appearance's forced Light or Dark (nil: none), which a page's colour ignores (PageTint).
    /// `arcGround`: Arc's grey under an opaque light theme (OpaqueThemeLight, #1401); a page's colour goes without it.
    func palette(forcedDark: Bool?, arcGround: Bool = true) -> SpacePalette {
        let systemDark = SystemAppearance.shared.isDark
        let glass = SidebarGlassSetting.shared.isOn
        let theme = resolved(systemDark: systemDark)
        let lightMaterial = usesLightMaterial(systemDark: systemDark, forcedDark: forcedDark)
        // Under the glass the space's Light or Dark (Auto: macOS) picks dark or pale glass and the text follows it,
        // as Arc's appearance picks its material (SidebarGlass.isDark, #1144); elsewhere the colours pick the text.
        let glassDark = glass ? SidebarGlass.isDark(self, systemDark: systemDark, forcedDark: forcedDark) : nil
        var p = theme.fixedPalette(lightMaterial: lightMaterial, glass: glass, dark: glassDark, arcGround: arcGround)
        p.lightMaterial = glassDark.map { !$0 } ?? lightMaterial
        p.darkGradient = !glass && theme.drawnOverDarkGradientMaterial
        p.glass = glass
        p.oneColour = !glass && theme.solid && theme.lightTranslucency != true
        p.macOSDark = SystemAppearance.shared.macOSDark
        p.dockedDarkGradient = !glass && theme.dockedOnDarkGradientGrey
        p.dockedOneColour = !glass && theme.dockedOnDarkGrey
        return p
    }

    /// The palette of a resolved theme (its appearance is light or dark, or judged by colour).
    /// `glass`: Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366), every theme thin over SidebarGlass.
    /// `dark`: the glass's side when it decides the text (SidebarGlass.isDark), else the colours' own.
    private func fixedPalette(lightMaterial: Bool, glass: Bool = false, dark glassDark: Bool? = nil, arcGround: Bool = true) -> SpacePalette {
        let dark = glassDark ?? isDark
        // Three colours are Arc's two-colour gradient and an overlay over it (#1581).
        let layers = SpaceGradient.layers(colors.isEmpty ? ["#DDDDDD"] : colors)
        let base = layers.base
        // Over Arc's material (one colour, or a gradient made in the editor, #643): the colours at
        // Arc's one-colour opacity. Vibrant (an imported Arc theme): its stops at `intensity` over the blur.
        // Opaque: intensity 1 = the raw colors; lower pulls toward white/black.
        let overMaterial = drawnOverMaterial || glass
        let opaque = !(vibrant || solid || glass)
        let overGrey = opaque && !dark && arcGround
        let pull = opaque ? (1 - intensity) * (dark ? 0.35 : 0.6) : 0
        // Light and opaque: Arc's grey under the gradient (OpaqueThemeLight, #1401), not a pull toward white.
        let tone = { (hex: String) -> Color in
            overGrey ? SpaceTheme.overArcGround(hex, intensity: intensity) : SpaceTheme.mix(hex, towardWhite: !dark, amount: pull)
        }
        let extendedColor: ([Double]) -> Color? = { rgb in
            guard rgb.count >= 3 else { return nil }
            return Color(nsColor: SpaceBackground.extendedColor(r: rgb[0], g: rgb[1], b: rgb[2], a: 1))
        }
        var stops: [Color]
        let overlay: Color?
        if !overGrey, pull == 0, let ext = extendedColors, ext.count >= base.count {
            stops = ext.prefix(base.count).enumerated().map { i, rgb in extendedColor(rgb) ?? tone(base[i]) }
            overlay = layers.overlay.map { hex in ext.count > 2 ? (extendedColor(ext[2]) ?? tone(hex)) : tone(hex) }
        } else {
            stops = base.map(tone)
            overlay = layers.overlay.map(tone)
        }
        if stops.count == 1 {
            stops.append(overGrey ? stops[0].blendedToward(.white, 0.15) : SpaceTheme.mix(base[0], towardWhite: !dark, amount: pull + 0.15))
        }

        let folder: FolderTones = {
            if let raw = extendedColors?.first, raw.count >= 3 {
                return FolderTones(themeRGB: RGB(raw[0], raw[1], raw[2]), dark: dark)
            }
            return FolderTones(themeColor: self.accent ?? base[0], dark: dark)
        }()
        let folderColor: (RGB) -> Color = { Color(nsColor: SpaceBackground.extendedColor($0)) }
        let alphaTop = glass ? SidebarGlass.alpha(intensity: intensity) : overMaterial ? SpacePalette.solidAlpha(intensity: intensity)
            : vibrant ? (dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 1.70)) : 1
        let alphaBottom = glass ? SidebarGlass.alpha(intensity: intensity) : overMaterial ? SpacePalette.solidAlpha(intensity: intensity)
            : vibrant ? (dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 2.35)) : 1
        // Dark themes: Arc's palette tones (shadedDark front, midTone back) read wrong next to Cra's
        // dark sidebar (Victor, 4 Nov), so the folder keeps the earlier white-over-sidebar look, made
        // opaque. Under a translucent theme the sidebar is the top colour over the dark material
        // (underWindowBackground with ShellView's lift), about 20 % white; a solid one on Light is over
        // Arc's light material instead, about 75 % white over a typical desktop (#455).
        let material = glass ? SidebarGlass.ground(dark: dark) : overMaterial && lightMaterial ? 0.75 : 0.2
        let ground = alphaTop < 1 ? Color(white: material).blendedToward(stops[0], alphaTop) : stops[0]
        let darkFill = ground.blendedToward(.white, 0.14)
        let bottom = overlay.map { stops[stops.count - 1].blendedToward($0, SpaceGradient.overlayOpacity(at: 1)) } ?? stops[stops.count - 1]
        let playerGround = alphaBottom < 1 ? Color(white: material).blendedToward(bottom, alphaBottom) : bottom
        var palette = SpacePalette(
            isDark: dark,
            gradientColors: stops,
            textPrimary: dark ? .white.opacity(0.92) : SpaceTheme.inkColor(self.accent ?? base[0]),
            textSecondary: dark ? .white.opacity(0.6) : .black.opacity(0.5),
            textTertiary: dark ? .white.opacity(0.38) : .black.opacity(0.38),
            // Arc 1.170 live: a hovered row darkens ~4.5% (220/210/171 → 210/200/163), it does not lighten.
            hoverFill: dark ? .white.opacity(0.07) : .black.opacity(0.045),
            selectedFill: dark ? .white.opacity(0.13) : .white.opacity(0.74),
            separator: dark ? .white.opacity(0.12) : .black.opacity(0.09),
            pillFill: Color(SidebarTones.pill(dark: dark)),
            pillHoverFill: Color(SidebarTones.pillHover(dark: dark)),
            // Arc: the toolbar is the first theme color at ~46% (dark) / lightened a touch (dark themes).
            toolbarFill: SpaceTheme.toolbarColor(self.accent ?? base[0], dark: dark),
            folderTint: dark ? ground.blendedToward(.white, 0.85) : folderColor(folder.outline),
            folderFill: dark ? darkFill : folderColor(folder.front),
            folderBack: dark ? darkFill : folderColor(folder.back),
            countBadgeFill: dark ? Color(hex: self.accent ?? base[0]).opacity(0.6) : folderColor(folder.front),
            noise: noise,
            // Calibrated against Arc's rendering of a 0.25-intensity vibrant theme.
            // Fitted to Arc's Victor theme (intensity 0.25) over white and black
            // backdrops: light vibrant themes run 0.45 → 0.59 over a HUD blur
            // (which passes ~55% of the backdrop and adds ~30/255 grey).
            // Re-fitted 25 Oct against Arc 1.170 over solid white/black backdrops (same
            // screen, same window frame): Arc's sidebar = c + k·backdrop with k 0.32 → 0.23
            // and c 123/116/83 → 159/129/95 (Victor theme). The dark HUD material (own tint
            // 27, passes 52 %) could not reach both, so light vibrant themes now blur through
            // an untinted CABackdropLayer with a 0.19 dim and a 0.16→0.18 lift (ShellView);
            // opacity 0.43 top / 0.59 bottom then matches Arc within ±5 over white and black.
            gradientAlpha: alphaTop,
            gradientAlphaBottom: alphaBottom,
            vibrant: vibrant || solid || glass,
            solid: overMaterial
        )
        palette.playerGround = playerGround
        // A light imported theme lies on its own backdrop, never darker than its 0.35 white lift and 0.56 over a mid-grey
        // desktop, not on the 0.2 of a dark material: judged over 0.2, a name that reads there was made darker (#1268).
        palette.groundGrey = dark || overMaterial ? material : SidebarBackdrop.lightImportActive.grey(over: 0.5)
        palette.overlay = overlay
        palette.texture = texture
        palette.themeIntensity = intensity
        return palette
    }
}

/// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366), which every palette reads: the windows'
/// refresh copies it from the store, and views drawn from a palette redraw when it changes.
@Observable
final class SidebarGlassSetting: @unchecked Sendable {
    static let shared = SidebarGlassSetting()
    /// Written on the main thread only.
    var isOn = false
}

/// Settings ▸ Tabs ▸ Tab height and Text size (Discussions #637, TabSize): the windows' refresh copies them from
/// the store, and the tab lists make their rows again when they change.
enum SidebarDensitySetting {
    /// Written on the main thread only.
    nonisolated(unsafe) static var current: TabSize = .arc
}

/// The app's light or dark appearance, which an Auto space theme follows (Arc: appearanceBased):
/// macOS', unless View ▸ Appearance sets NSApp.appearance to Light or Dark, as Arc's does (#362).
@Observable
final class SystemAppearance: @unchecked Sendable {
    static let shared = SystemAppearance()
    /// Written on the main thread only.
    private(set) var isDark = false
    /// View ▸ Appearance set to Dark (true) or Light (false), nil on Automatic: every space's sidebar
    /// takes it, as Arc's one appearance setting does (#700).
    private(set) var forcedDark: Bool?

    /// macOS's own Light or Dark, also while View ▸ Appearance forces the app's: what Arc's material follows when
    /// its window is inactive (#876). macOS writes AppleInterfaceStyle "Dark" in Dark and none in Light.
    var macOSDark: Bool {
        forcedDark == nil ? isDark : UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    /// View ▸ Appearance changed (WebsiteAppearance.forcesDark).
    @MainActor func setForced(_ dark: Bool?) { if dark != forcedDark { forcedDark = dark } }
    @ObservationIgnored private var observation: NSKeyValueObservation?

    @MainActor func start() {
        update()
        observation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    @MainActor private func update() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if dark != isDark { isDark = dark }
    }
}

extension Color {
    /// A sidebar tone: white or black at its opacity.
    init(_ tone: SidebarTones.Tone) { self = (tone.white ? Color.white : Color.black).opacity(tone.alpha) }

    /// Mix toward another color in sRGB (amount 0...1).
    func blendedToward(_ other: Color, _ amount: Double) -> Color {
        guard amount > 0 else { return self }
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .gray
        let t = max(0, min(1, amount))
        return Color(.sRGB, red: Double(a.redComponent + (b.redComponent - a.redComponent) * t),
                     green: Double(a.greenComponent + (b.greenComponent - a.greenComponent) * t),
                     blue: Double(a.blueComponent + (b.blueComponent - a.blueComponent) * t), opacity: 1)
    }
}

struct NoiseOverlay: View {
    let amount: Double
    let isDark: Bool
    var texture: ThemeOverlay = .grain
    var body: some View {
        Image(nsImage: NoiseTexture.image(texture))
            .resizable(resizingMode: .tile)
            .opacity(amount * NoiseTexture.strength(texture, isDark: isDark))
            .blendMode(isDark ? (texture == .grain ? .hardLight : .screen) : .multiply)
            .allowsHitTesting(false)
    }
}

struct SpaceBackground: View {
    let palette: SpacePalette

    var body: some View {
        gradient
    }

    private var gradient: some View {
        let colors = Self.samples(palette)
        let stops = colors.enumerated().map { i, c in
            Gradient.Stop(color: Color(nsColor: c), location: Double(i) / Double(max(1, colors.count - 1)))
        }
        return ZStack {
            // Arc's axis (#669): 45° from the top left, the last colour 0.76 of the way to the far corner.
            GeometryReader { g in
                let e = SpaceGradient.unitEnd(width: g.size.width, height: g.size.height)
                LinearGradient(stops: stops, startPoint: .topLeading, endPoint: UnitPoint(x: e.x, y: e.y))
            }
            // A third colour: Arc's overlay over the gradient from the top down (#1581).
            if palette.overlay != nil {
                let overlay = Self.overlaySamples(palette)
                LinearGradient(stops: overlay.enumerated().map { i, c in
                    Gradient.Stop(color: Color(nsColor: c), location: Double(i) / Double(max(1, overlay.count - 1)))
                }, startPoint: .top, endPoint: .bottom)
            }
            NoiseOverlay(amount: palette.noise, isDark: palette.isDark, texture: palette.texture)
        }
        .ignoresSafeArea()
    }

    /// Colours sampled evenly along the gradient, blended in Oklab as Arc's are (#669); a gradient
    /// layer's straight blend between this many is within 1/255 of the curve.
    static let sampleCount = 9

    static func extendedColor(r: Double, g: Double, b: Double, a: Double = 1) -> NSColor {
        if r < 0 || r > 1 || g < 0 || g > 1 || b < 0 || b > 1 {
            let comps: [CGFloat] = [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)]
            return NSColor(colorSpace: .extendedSRGB, components: comps, count: 4)
        }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func extendedColor(_ c: RGB, a: Double = 1) -> NSColor {
        extendedColor(r: c.r, g: c.g, b: c.b, a: a)
    }

    static func samples(_ palette: SpacePalette) -> [NSColor] {
        let stops = stops(palette).map { s -> SpaceGradient.RGBA in
            let c = s.color.usingColorSpace(.extendedSRGB) ?? s.color.usingColorSpace(.sRGB) ?? .gray
            return SpaceGradient.RGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
        }
        let shift = palette.inactiveShift
        return SpaceGradient.samples(stops, count: sampleCount).map {
            let r = shift == 0 ? $0.r : OpaqueThemeInactive.apply($0.r, shift: shift)
            let g = shift == 0 ? $0.g : OpaqueThemeInactive.apply($0.g, shift: shift)
            let b = shift == 0 ? $0.b : OpaqueThemeInactive.apply($0.b, shift: shift)
            return extendedColor(r: r, g: g, b: b, a: $0.a)
        }
    }

    static func transmission(_ palette: SpacePalette) -> Double {
        let stops = stops(palette)
        guard let first = stops.first, let last = stops.last else { return 1 }
        // A page's colour fading into the glass (PageTint.glassFade): opaque at the top, the glass's at the bottom.
        if let fade = palette.glassFade { return 1 - (1 + fade) / 2 }
        return 1 - (first.color.alphaComponent + last.color.alphaComponent) / 2
    }

    /// Approximate the material over a neutral dark surface when previewing a
    /// Space without letting the outgoing page tint the floating sidebar.
    static func opaquePreview(_ palette: SpacePalette) -> [NSColor] {
        let ground: Double
        if palette.glass {
            ground = SidebarGlass.ground(dark: !palette.lightMaterial)
        } else if palette.lightMaterial || !palette.isDark {
            ground = 0.75
        } else if palette.solid {
            let shade = palette.darkGradient ? SidebarBackdrop.solidActiveDarkGradient
                : palette.macOSDark && palette.oneColour ? .solidActiveDarkOneColour : .solidActive
            let neutral = 0.18
            ground = shade.liftTop + (1 - shade.liftTop) * (1 - shade.dim) * neutral
        } else {
            // The dark floating material's measured black offset plus its
            // remaining live contribution over the same neutral reference.
            ground = 0.287 + (1 - 0.287) * (1 - 0.804) * 0.18
        }
        return samples(palette).map { tint in
            let a = tint.alphaComponent
            func composite(_ component: Double) -> Double { a * component + (1 - a) * ground }
            return extendedColor(r: composite(tint.redComponent), g: composite(tint.greenComponent),
                                 b: composite(tint.blueComponent), a: 1)
        }
    }

    /// A gradient layer's start and end for a frame of `size` (unit points, y up as Core Animation has them).
    static func layerAxis(_ size: CGSize) -> (start: CGPoint, end: CGPoint) {
        guard size.width > 0, size.height > 0 else { return (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)) }
        let e = SpaceGradient.unitEnd(width: size.width, height: size.height)
        return (CGPoint(x: 0, y: 1), CGPoint(x: e.x, y: 1 - e.y))
    }

    /// The theme's colours as drawn: each carries the palette's alpha from the first stop to the last.
    static func stops(_ palette: SpacePalette) -> [(color: NSColor, location: Double)] {
        let scale = palette.vibrant ? CraTuning.shared.gradientAlphaScale : 1
        let n = palette.gradientColors.count
        return palette.gradientColors.enumerated().map { i, c in
            let t = n > 1 ? Double(i) / Double(n - 1) : 0
            let top = palette.gradientAlpha * (palette.vibrant ? CraTuning.shared.gradientAlphaTopScale : 1)
            let bottom = palette.gradientAlphaBottom * (palette.vibrant ? CraTuning.shared.gradientAlphaBottomScale : 1)
            let a = min(1, (top + (bottom - top) * t) * scale)
            let rgb = NSColor(c).usingColorSpace(.extendedSRGB) ?? NSColor(c).usingColorSpace(.sRGB) ?? .gray
            return (rgb.withAlphaComponent(rgb.alphaComponent * a), t)
        }
    }

    /// A three-colour theme's overlay from the window's top down, `sampleCount` colours for a layer from top to bottom
    /// (#1581): the third colour at Arc's opacity (SpaceGradient.overlayLayerOpacity) over the gradient at the
    /// palette's. Clear for a theme without one, so it fades in and out on a swipe.
    static func overlaySamples(_ palette: SpacePalette) -> [NSColor] {
        let n = sampleCount
        guard let overlay = palette.overlay,
              let rgb = NSColor(overlay).usingColorSpace(.extendedSRGB) ?? NSColor(overlay).usingColorSpace(.sRGB) else {
            return Array(repeating: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0), count: n)
        }
        let scale = palette.vibrant ? CraTuning.shared.gradientAlphaScale : 1
        let top = palette.gradientAlpha * (palette.vibrant ? CraTuning.shared.gradientAlphaTopScale : 1)
        let bottom = palette.gradientAlphaBottom * (palette.vibrant ? CraTuning.shared.gradientAlphaBottomScale : 1)
        let shift = palette.inactiveShift
        let colour = extendedColor(
            r: shift == 0 ? rgb.redComponent : OpaqueThemeInactive.apply(rgb.redComponent, shift: shift),
            g: shift == 0 ? rgb.greenComponent : OpaqueThemeInactive.apply(rgb.greenComponent, shift: shift),
            b: shift == 0 ? rgb.blueComponent : OpaqueThemeInactive.apply(rgb.blueComponent, shift: shift),
            a: 1)
        return (0..<n).map { i in
            let t = Double(i) / Double(n - 1)
            let base = min(1, (top + (bottom - top) * t) * scale)
            return colour.withAlphaComponent(SpaceGradient.overlayLayerOpacity(at: t, baseOpacity: base))
        }
    }

    /// Whether any of these overlay colours shows; a layer of clear ones is hidden, not blended (#1068).
    static func showsOverlay(_ colors: [CGColor]) -> Bool { colors.contains { $0.alpha > 0.002 } }
}

/// The same paged backdrop fills the window and the floating sidebar.
@MainActor
final class SpaceBackgroundView: NSView, FloatingSidebarTint {
    private let gradient: PagedGradientView

    init(store: SidebarStore, ui: SidebarUIState, floating: Bool = false) {
        gradient = PagedGradientView(store: store, ui: ui, premultiplied: floating)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(gradient)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func finishMaterialHandoff(to spaceID: UUID) { gradient.finishMaterialHandoff(to: spaceID) }

    /// The gradient's first colour on screen, 0–255 "r/g/b" (cra://debug?themeShown, #1401).
    var topColour: String {
        guard let first = gradient.layerColorsOnScreen?.first, let c = NSColor(cgColor: first)?.usingColorSpace(.sRGB) else { return "-" }
        return String(format: "%.0f/%.0f/%.0f", 255 * c.redComponent, 255 * c.greenComponent, 255 * c.blueComponent)
    }

    /// The fade's bottom opacity under the glass (PageTint.glassFade), or "none" (cra://debug?themeShown).
    var fadeReadout: String { gradient.fadeReadout }

    var tintCoverage: String {
        guard let colours = gradient.layerColorsOnScreen, let first = colours.first else { return "none" }
        return String(format: "%.3f", first.alpha)
    }

    override func layout() {
        super.layout()
        gradient.frame = bounds
    }
}

extension ThemeNoiseView {
    func apply(_ palette: SpacePalette) { apply(noise: palette.noise, isDark: palette.isDark, texture: palette.texture) }
}

/// SpaceBackground(palette:) in AppKit, for a view that shows one palette.
final class PaletteBackgroundView: NSView {
    var palette: SpacePalette { didSet { apply() } }
    private let gradient = CAGradientLayer()
    /// A three-colour theme's overlay (#1581), from the top down; y up, as layerAxis has it.
    private let overlay = CAGradientLayer()
    private let noise = ThemeNoiseView()

    init(palette: SpacePalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(gradient)
        overlay.startPoint = CGPoint(x: 0.5, y: 1)
        overlay.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(overlay)
        addSubview(noise)
        apply()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func apply() {
        let colors = SpaceBackground.samples(palette)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors.map(\.cgColor)
        gradient.locations = colors.indices.map { NSNumber(value: Double($0) / Double(max(1, colors.count - 1))) }
        let over = SpaceBackground.overlaySamples(palette).map(\.cgColor)
        overlay.colors = over
        overlay.locations = over.indices.map { NSNumber(value: Double($0) / Double(max(1, over.count - 1))) }
        overlay.isHidden = !SpaceBackground.showsOverlay(over)
        CATransaction.commit()
        noise.apply(palette)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        overlay.frame = bounds
        let axis = SpaceBackground.layerAxis(bounds.size)
        gradient.startPoint = axis.start
        gradient.endPoint = axis.end
        CATransaction.commit()
        noise.frame = bounds
    }
}

/// The window tint while paging between spaces: the two neighbouring spaces' gradients mixed
/// colour by colour at the fractional page position (Dia blends its space tint with the paging
/// progress). A gradient layer set straight from the swipe, and sprung by Core Animation when it
/// settles: in SwiftUI it re-rendered and re-laid out the window's background on every frame.
@MainActor
final class PagedGradientView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let premultiplied: Bool
    private let gradient = CAGradientLayer()
    /// A three-colour theme's overlay from the top down (Arc's overlayColors, #1581), inside the gradient so its fade
    /// mask covers both.
    private let overlay = CAGradientLayer()
    /// Sidebar follows the page under the glass: the vertical fade over the gradient (PageTint.glassFade); unset
    /// while no space shown fades.
    private let fadeMask = CAGradientLayer()
    private var fadeBottom: Double?
    private struct Grain: Hashable {
        let texture: ThemeOverlay
        let isDark: Bool

        init(_ palette: SpacePalette) {
            texture = palette.texture
            isDark = palette.isDark
        }
    }
    private var grainViews: [Grain: ThemeNoiseView] = [:]
    private var placed: (index: Int, ids: [UUID], swipe: CGFloat)?
    private var pendingVelocity = 0.0
    private var materialHandoff: (spaceID: UUID, colors: [CGColor])?
    private var materialCover: (layer: CAGradientLayer, spaceID: UUID)?
    private var retireMaterialCover: DispatchWorkItem?
    private var materialCoverLink: CADisplayLink?
    private var materialCoverStart: CFTimeInterval?
    private var materialCoverClearance = 0.0
    private static let materialClearance: Double = 0.07
    private static let materialFadeDuration: Double = 0.22
    private static let samples = SpaceBackground.sampleCount
    private static let settleKey = "settle"

    init(store: SidebarStore, ui: SidebarUIState, premultiplied: Bool = false) {
        self.store = store
        self.ui = ui
        self.premultiplied = premultiplied
        super.init(frame: .zero)
        wantsLayer = true
        gradient.locations = (0..<Self.samples).map { NSNumber(value: Double($0) / Double(Self.samples - 1)) }
        layer?.addSublayer(gradient)
        // Unit points with y up, as layerAxis has them: from the window's top down.
        fadeMask.startPoint = CGPoint(x: 0.5, y: 1)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 0)
        overlay.locations = gradient.locations
        overlay.startPoint = CGPoint(x: 0.5, y: 1)
        overlay.endPoint = CGPoint(x: 0.5, y: 0)
        overlay.isHidden = true
        gradient.addSublayer(overlay)
        ui.observeSpaceSwipe { [weak self] in self?.swipeChanged() }
        observe()
        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func observe() {
        withObservationTracking {
            // The space's theme, or the front page's colour for the space shown (Sidebar follows the page, PageTint).
            _ = store.pagedSpaces(window: ui.windowID).map { ui.shownTheme(of: $0) }
            // Auto themes resolve their colors against the current appearance.
            _ = SystemAppearance.shared.isDark
            _ = SystemAppearance.shared.forcedDark
            _ = store.focusedSpaceID(window: ui.windowID)
            _ = CraTuning.shared.gradientAlphaScale
            _ = CraTuning.shared.gradientAlphaTopScale
            _ = CraTuning.shared.gradientAlphaBottomScale
            _ = SidebarGlassSetting.shared.isOn
            _ = ui.windowActive
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
                self?.update()
            }
        }
    }

    private func swipeChanged() {
        if ui.spaceSwipe == 0, !ui.spaceSwipeTracking { pendingVelocity = ui.spaceSettleVelocity }
        // Under the fingers the tint follows at once. A release has already switched the space, so its
        // settle starts now too, on the render server, before that switch's work holds the main thread (#1069).
        update()
        if ui.spaceSwipe == 0 { needsLayout = true }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        overlay.frame = gradient.bounds
        for view in grainViews.values { view.frame = bounds }
        // Arc's axis across the whole window (#669).
        let axis = SpaceBackground.layerAxis(bounds.size)
        gradient.startPoint = axis.start
        gradient.endPoint = axis.end
        materialCover?.layer.startPoint = axis.start
        materialCover?.layer.endPoint = axis.end
        fadeMask.frame = bounds
        applyFade()
        CATransaction.commit()
        update()
    }

    private func update() {
        let spaces = store.pagedSpaces(window: ui.windowID)
        guard !spaces.isEmpty else { return }
        let ids = spaces.map(\.id)
        let index = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)) ?? 0
        let palettes = spaces.map { ui.shownPalette(of: $0).shown(windowActive: ui.windowActive) }
        let swipe = ui.spaceSwipe
        let position = Double(index) + Double(swipe)
        // The pager can rebase to the winning Space before its next write of
        // zero. The backdrop must settle from the last frame the fingers drew,
        // not redraw that frame with the winning Space's opacity rules.
        if premultiplied, swipe != 0, !ui.spaceSwipeTracking, placed?.swipe != 0 { return }
        var target = Self.colors(palettes, at: position, premultiplied: premultiplied)
        if premultiplied, ui.spaceSwipeTracking, swipe != 0 {
            let neighbor = min(palettes.count - 1, max(0, index + (swipe < 0 ? -1 : 1)))
            if !palettes[index].vibrant, palettes[neighbor].vibrant,
               (hasLivePage(in: ids[index]) || hasLivePage(in: ids[neighbor])) {
                // A bright outgoing web page must not become the backdrop of
                // the next Space before that Space is selected. Move the hue
                // with the fingers, then let its material in after commitment.
                // Composite against a neutral approximation of the material,
                // rather than displaying the raw, fully saturated tint.
                let origin = SpaceBackground.samples(palettes[index])
                let destination = SpaceBackground.opaquePreview(palettes[neighbor])
                let progress = min(1, abs(Double(swipe)))
                target = zip(origin, destination).map { Self.mix($0, $1, progress).cgColor }
            }
        }
        let releasedSwipe = placed.map { $0.swipe != 0 } ?? false
        let moved = placed.map { $0.index != index || $0.swipe != 0 } ?? false
        let sameSpaces = placed?.ids == ids
        placed = (index, ids, swipe)
        let dragging = swipe != 0 || ui.spaceSwipeTracking
        // Both the tint and texture must use the model value in the last drag
        // frame. The render server may not have displayed that frame yet.
        let overlayTarget = Self.overlayColors(palettes, at: position)
        let overlayFrom = releasedSwipe ? overlay.colors : overlay.presentation()?.colors ?? overlay.colors
        let interruptingCover = materialCover.map { dragging || $0.spaceID != ids[index] } ?? false
        let from = interruptingCover ? layerColorsOnScreen
            : releasedSwipe ? gradient.colors : gradient.presentation()?.colors ?? gradient.colors
        if interruptingCover { removeMaterialCover() }
        let releasesOpaqueTint = premultiplied && releasedSwipe && !dragging && sameSpaces
            && (from as? [CGColor])?.first?.alpha == 1 && (target.first?.alpha ?? 1) < 1
        if dragging || materialHandoff?.spaceID != ids[index] { materialHandoff = nil }
        if releasesOpaqueTint {
            // The profile is selected, but the outgoing page can still be in
            // the window server. Keep the opaque preview until the controller
            // has actually swapped the content underneath the floating panel.
            materialHandoff = (ids[index], target)
        }

        let spring: CASpringAnimation?
        if !dragging, moved, sameSpaces {
            let settle = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
            settle.initialVelocity = pendingVelocity
            settle.duration = settle.settlingDuration
            pendingVelocity = 0
            spring = settle
        } else {
            spring = nil
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if materialHandoff == nil { setColors(target) }
        overlay.colors = overlayTarget
        if let spring {
            gradient.removeAnimation(forKey: Self.settleKey)
            if materialHandoff == nil, let from, (from as? [CGColor]) != target {
                addSettle(spring, to: gradient, keyPath: "colors", from: from, toValue: target)
            }
            overlay.removeAnimation(forKey: Self.settleKey)
            if let overlayFrom, (overlayFrom as? [CGColor]) != overlayTarget {
                addSettle(spring, to: overlay, keyPath: "colors", from: overlayFrom, toValue: overlayTarget)
            }
        } else if dragging {
            gradient.removeAnimation(forKey: Self.settleKey)
            overlay.removeAnimation(forKey: Self.settleKey)
        }
        // A theme without a third colour on either side of the swipe blends no overlay at all (#1068).
        overlay.isHidden = !SpaceBackground.showsOverlay(overlayTarget)
            && !SpaceBackground.showsOverlay((overlayFrom as? [CGColor]) ?? [])
        updateGrain(palettes, at: position, dragging: dragging, releasedSwipe: releasedSwipe, spring: spring)
        let neighbor = min(palettes.count - 1, max(0, index + (swipe < 0 ? -1 : 1)))
        fadeBottom = PageTint.fadeBottom(palettes[index].glassFade, palettes[neighbor].glassFade,
                                         progress: neighbor == index ? 0 : min(1, abs(Double(swipe))))
        applyFade()
        CATransaction.commit()
    }

    var fadeReadout: String { fadeBottom.map { String(format: "%.2f", $0) } ?? "none" }

    /// The page's colour under the glass: opaque across the toolbar's band, fading to the glass below (PageTint).
    private func applyFade() {
        guard let bottom = fadeBottom else {
            if gradient.mask != nil { gradient.mask = nil }
            return
        }
        let stops = PageTint.glassFade(height: Double(bounds.height), bottom: bottom)
        fadeMask.colors = stops.map { NSColor.black.withAlphaComponent($0.alpha).cgColor }
        fadeMask.locations = stops.map { NSNumber(value: $0.location) }
        if gradient.mask !== fadeMask { gradient.mask = fadeMask }
    }

    private func hasLivePage(in spaceID: UUID) -> Bool {
        store.visiblePaneTabIDs(in: spaceID, window: ui.windowID)
            .contains { store.item($0)?.isEmptyTab == false }
    }

    func finishMaterialHandoff(to spaceID: UUID) {
        guard let handoff = materialHandoff, handoff.spaceID == spaceID else { return }
        materialHandoff = nil
        let from = gradient.colors ?? handoff.colors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removeMaterialCover()

        // Keep the new tint fully composed with its material below the
        // outgoing preview. Fading the opaque preview is a blend of the two
        // visible colours. Animating RGBA stops directly briefly mixed a
        // brighter raw tint with high opacity, above both visible endpoints.
        let cover = CAGradientLayer()
        cover.frame = gradient.frame
        cover.startPoint = gradient.startPoint
        cover.endPoint = gradient.endPoint
        cover.locations = gradient.locations
        cover.colors = from
        layer?.insertSublayer(cover, above: gradient)
        materialCover = (cover, spaceID)
        setColors(handoff.colors)

        CATransaction.commit()

        // A selected page already has its card attached at this handoff. Begin
        // fading on the next display frame instead of holding a flat tint over it.
        // On an empty destination, leave the existing clearance for the old page
        // window to disappear underneath the chrome.
        materialCoverClearance = hasLivePage(in: spaceID) ? 0 : Self.materialClearance
        materialCoverStart = nil
        let link = displayLink(target: self, selector: #selector(stepMaterialCover))
        materialCoverLink = link
        link.add(to: .main, forMode: .common)
        // If the display sleeps or the panel goes away, there is no frame on
        // which to finish. Retire a cover that never received a display tick.
        let retire = DispatchWorkItem { [weak self, weak cover] in
            guard let self, let cover, self.materialCover?.layer === cover else { return }
            self.removeMaterialCover()
        }
        retireMaterialCover = retire
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: retire)
    }

    @objc private func stepMaterialCover(_ link: CADisplayLink) {
        guard let cover = materialCover?.layer else { removeMaterialCover(); return }
        let start = materialCoverStart ?? link.targetTimestamp
        materialCoverStart = start
        let elapsed = link.targetTimestamp - start - materialCoverClearance
        guard elapsed > 0 else { return }
        let t = min(1, elapsed / Self.materialFadeDuration)
        if t >= 1 { removeMaterialCover(); return }
        // One scalar write to the live layer per frame. The old Chromium
        // surface has had time to clear, and no interpolated raw tint is used.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.opacity = Float(1 - t * t * (3 - 2 * t))
        CATransaction.commit()
    }

    private func removeMaterialCover() {
        retireMaterialCover?.cancel()
        retireMaterialCover = nil
        materialCoverLink?.invalidate()
        materialCoverLink = nil
        materialCoverStart = nil
        materialCover?.layer.removeFromSuperlayer()
        materialCover = nil
    }

    private func addSettle(_ spring: CASpringAnimation, to layer: CALayer,
                           keyPath: String, from: Any, toValue: Any) {
        guard let animation = spring.copy() as? CASpringAnimation else { return }
        animation.keyPath = keyPath
        animation.fromValue = from
        animation.toValue = toValue
        layer.add(animation, forKey: Self.settleKey)
    }

    private func updateGrain(_ palettes: [SpacePalette], at position: Double, dragging: Bool,
                             releasedSwipe: Bool, spring: CASpringAnimation?) {
        let (lo, hi, f) = Self.neighbors(palettes, at: position)
        var amounts: [Grain: Double] = [:]
        for (palette, weight) in [(palettes[lo], 1 - f), (palettes[hi], f)] where weight > 0 && palette.noise > 0 {
            amounts[Grain(palette), default: 0] += weight * palette.noise
        }
        for key in amounts.keys where grainViews[key] == nil {
            let view = ThemeNoiseView(frame: bounds)
            view.apply(noise: 0, isDark: key.isDark, texture: key.texture)
            grainViews[key] = view
            addSubview(view)
        }
        for (key, view) in grainViews {
            guard let layer = view.layer else { continue }
            let target = (amounts[key] ?? 0) * NoiseTexture.strength(key.texture, isDark: key.isDark)
            let from = releasedSwipe ? layer.opacity : layer.presentation()?.opacity ?? layer.opacity
            if view.alphaValue != target { view.alphaValue = target }
            // A screen or multiply layer too faint to change a pixel still costs a blend pass every frame (#1068):
            // hidden once its opacity settles there, at the end of any fade down to it.
            let visible = ThemeOverlay.isVisible(opacity: target)
            if visible { view.setBlendActive(true, isDark: key.isDark) }
            if let spring {
                layer.removeAnimation(forKey: Self.settleKey)
                if from != Float(target) {
                    if !visible { view.setBlendActive(true, isDark: key.isDark) }
                    CATransaction.begin()
                    if !visible {
                        // Not when a later fade replaced this one, or the texture came back in sight.
                        CATransaction.setCompletionBlock { [weak view] in
                            guard let view, view.layer?.animation(forKey: Self.settleKey) == nil,
                                  !ThemeOverlay.isVisible(opacity: view.alphaValue) else { return }
                            view.setBlendActive(false, isDark: key.isDark)
                        }
                    }
                    addSettle(spring, to: layer, keyPath: "opacity", from: from, toValue: Float(target))
                    CATransaction.commit()
                } else if !visible {
                    view.setBlendActive(false, isDark: key.isDark)
                }
            } else {
                if dragging { layer.removeAnimation(forKey: Self.settleKey) }
                // A fade still running (layout's update right after a swipe's release) hides it as it ends.
                if !visible, layer.animation(forKey: Self.settleKey) == nil { view.setBlendActive(false, isDark: key.isDark) }
            }
        }
    }

    var layerColorsOnScreen: [CGColor]? {
        guard let bottom = (gradient.presentation()?.colors ?? gradient.colors) as? [CGColor] else { return nil }
        guard let cover = materialCover?.layer, let top = cover.colors as? [CGColor] else { return bottom }
        let opacity = Double(cover.presentation()?.opacity ?? cover.opacity)
        return zip(bottom, top).map { lower, upper in
            guard let lower = NSColor(cgColor: lower), let upper = NSColor(cgColor: upper) else { return lower }
            let top = opacity * upper.alphaComponent
            let progress = top / max(0.0001, upper.alphaComponent + (1 - upper.alphaComponent) * top)
            return Self.mixVisible(lower, upper, progress).cgColor
        }
    }

    var debugColors: [CGColor] { gradient.colors as? [CGColor] ?? [] }
    var debugIsSettling: Bool { gradient.animation(forKey: Self.settleKey) != nil }

    /// `cra://debug?spaceGradient=<label>`: the layer's axis and colours, which run at Arc's 45° from
    /// the top left, the last colour 0.76 of the way to the far corner (#669); then each grain layer and whether
    /// it's hidden, as one too faint to change a pixel is (#1068).
    var debugReadout: String {
        let w = bounds.width, h = bounds.height
        let s = gradient.startPoint, e = gradient.endPoint
        // Where the layer puts the far corner and the top right / bottom left, as `SpaceGradient.position` does.
        func at(_ x: Double, _ y: Double) -> Double {
            let ex = e.x - s.x, ey = (1 - e.y) - (1 - s.y), n = ex * ex + ey * ey
            return n > 0 ? max(0, min(1, (x / w * ex + y / h * ey) / n)) : 0
        }
        let grain = grainViews.map { "\($0.key.texture.rawValue)=\($0.value.isHidden ? "hidden" : "shown")" }.sorted()
        return String(format: "size %dx%d start %.3f,%.3f end %.3f,%.3f topRight %.3f bottomLeft %.3f colours %d",
                      Int(w), Int(h), s.x, s.y, e.x, e.y, at(w, 0), at(0, h), gradient.colors?.count ?? 0)
            + " grain " + (grain.isEmpty ? "none" : grain.joined(separator: ",")) + " overlay " + overlayReadout
    }

    /// "none", or the overlay's colour (0–255 "r/g/b"), its direction and its opacity at the top and the bottom (#1581).
    private var overlayReadout: String {
        guard !overlay.isHidden, let colours = overlay.colors as? [CGColor], let first = colours.first, let last = colours.last,
              let c = NSColor(cgColor: last)?.usingColorSpace(.sRGB) else { return "none" }
        let down = overlay.startPoint.y > overlay.endPoint.y && overlay.startPoint.x == overlay.endPoint.x
        return String(format: "%.0f/%.0f/%.0f %@ top %.2f bottom %.2f", 255 * c.redComponent, 255 * c.greenComponent,
                      255 * c.blueComponent, down ? "down" : "sideways", first.alpha, last.alpha)
    }

    private func setColors(_ colors: [CGColor]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors
        CATransaction.commit()
    }

    private static func neighbors(_ palettes: [SpacePalette], at position: Double) -> (Int, Int, Double) {
        let last = max(0, palettes.count - 1)
        let p = min(max(position, 0), Double(last))
        let lo = Int(p.rounded(.down)), hi = min(last, lo + 1)
        return (lo, hi, p - Double(lo))
    }

    /// The overlay of the spaces either side of `position`, each colour's visible part mixed (#1581).
    static func overlayColors(_ palettes: [SpacePalette], at position: Double) -> [CGColor] {
        let (lo, hi, f) = neighbors(palettes, at: position)
        let a = SpaceBackground.overlaySamples(palettes[lo]), b = SpaceBackground.overlaySamples(palettes[hi])
        return zip(a, b).map { x, y in (f <= 0 ? x : f >= 1 ? y : mixVisible(x, y, f)).cgColor }
    }

    static func colors(_ palettes: [SpacePalette], at position: Double, premultiplied: Bool = false) -> [CGColor] {
        let (lo, hi, f) = neighbors(palettes, at: position)
        let a = SpaceBackground.samples(palettes[lo]), b = SpaceBackground.samples(palettes[hi])
        return zip(a, b).map { x, y in
            guard premultiplied, f > 0, f < 1, x.alphaComponent != y.alphaComponent else { return mix(x, y, f).cgColor }
            return mixVisible(x, y, f).cgColor
        }
    }

    // Weight the visible contribution, not the colours of clear pixels.
    private static func mixVisible(_ x: NSColor, _ y: NSColor, _ f: Double) -> NSColor {
        let x = x.usingColorSpace(.extendedSRGB) ?? x.usingColorSpace(.sRGB) ?? x
        let y = y.usingColorSpace(.extendedSRGB) ?? y.usingColorSpace(.sRGB) ?? y
        let wa = (1 - f) * x.alphaComponent, wb = f * y.alphaComponent
        let alpha = wa + wb
        guard alpha > 0 else { return .clear }
        func blend(_ x: Double, _ y: Double) -> Double { (wa * x + wb * y) / alpha }
        return SpaceBackground.extendedColor(r: blend(x.redComponent, y.redComponent),
                                             g: blend(x.greenComponent, y.greenComponent),
                                             b: blend(x.blueComponent, y.blueComponent), a: alpha)
    }

    private static func mix(_ x: NSColor, _ y: NSColor, _ f: Double) -> NSColor {
        let x = x.usingColorSpace(.extendedSRGB) ?? x.usingColorSpace(.sRGB) ?? x
        let y = y.usingColorSpace(.extendedSRGB) ?? y.usingColorSpace(.sRGB) ?? y
        let a = SpaceGradient.RGBA(r: x.redComponent, g: x.greenComponent, b: x.blueComponent, a: x.alphaComponent)
        let b = SpaceGradient.RGBA(r: y.redComponent, g: y.greenComponent, b: y.blueComponent, a: y.alphaComponent)
        let mixed = SpaceGradient.mix(a, b, f)
        return SpaceBackground.extendedColor(r: mixed.r, g: mixed.g, b: mixed.b, a: mixed.a)
    }
}

/// Layout constants measured from Arc 1.168 at 2x (see docs).
enum CraMetrics {
    static let sidebarDefaultWidth: CGFloat = 328
    /// Arc's 40 pt row, 1 pt apart, with a 10 pt corner; Settings ▸ Tabs ▸ Tab height
    /// (Discussions #637, TabSize) closes them up.
    static var rowHeight: CGFloat { SidebarDensitySetting.current.rowHeight }
    static var rowSpacing: CGFloat { SidebarDensitySetting.current.rowSpacing }
    static var rowCorner: CGFloat { SidebarDensitySetting.current.rowCorner }
    /// A tab's fill, its hover regions and the rings round it: Arc 1.177's 12 pt continuous at 40 (TabSize.tabFillCorner).
    static var tabFillCorner: CGFloat { SidebarDensitySetting.current.tabFillCorner }
    /// Settings ▸ Design ▸ Sidebar ▸ Tab size ▸ Corners (Cra's own, not in Arc): Cra's own corners as a share of Arc's.
    static var roundness: CornerRoundness { SidebarDensitySetting.current.roundness }
    /// A favorite tile's continuous corner: Arc 1.177's 12 pt, times the roundness (TabSize.tileCorner).
    static var tileCorner: CGFloat { SidebarDensitySetting.current.tileCorner }
    /// A tab, folder, split or New Tab row's title: Arc's 14 pt, Settings ▸ Tabs ▸ Text size makes it smaller.
    static var titleSize: CGFloat { SidebarDensitySetting.current.textSize }
    static let favicon: CGFloat = 16
    /// A nested row's step in (Arc 1.171, measured at 1x: favicon 26 → 42, text 45 → 61; GitHub #139).
    static let indent: CGFloat = 16
    /// Arc 1.171 at 1x (GitHub #139): a row's fill starts 8 pt in from the sidebar's edge and its
    /// favicon 10 pt into the fill (18 pt in), the same on the right (fill ends 8 pt short).
    static let rowInset: CGFloat = 8
    static let rowLeading: CGFloat = 10
    static let contentInset: CGFloat = 10
    static let contentCornerRadius: CGFloat = Design.Radius.pageCard
    static let toolbarHeight = CGFloat(PaneBar.height)
    static let developerToolbarHeight = CGFloat(PaneBar.developerHeight)
    /// Traffic lights, sidebar toggle and nav buttons share this centre line.
    static let titleRowCenter: CGFloat = 24
    static let titleAreaHeight: CGFloat = 44
    static let commandBarWidth: CGFloat = 766
    static let findBarSize = NSSize(width: FindBarLayout.size.width, height: FindBarLayout.size.height)
    /// Gap between the find bar and the page's top and trailing edges.
    static let findBarInset: CGFloat = 10
}
