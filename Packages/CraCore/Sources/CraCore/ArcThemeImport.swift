import Foundation

/// An Arc space's `customInfo.windowTheme` (StorableSidebar.json) as a Cra theme.
public enum ArcThemeImport {
    /// Arc's blendedGradient → SpaceTheme. An Auto theme (appearanceBased) keeps both halves and
    /// follows macOS; Light and Dark ones (single) keep their one look.
    public static func theme(from space: [String: Any]) -> SpaceTheme? { theme(from: space, bakesOverlay: false) }

    /// `bakesOverlay`: the overlay baked into two stops, as Cra imported a three-colour space until #1581, so an import
    /// saved then still finds its Arc space (`pad(for:inSidebar:)`).
    static func theme(from space: [String: Any], bakesOverlay: Bool) -> SpaceTheme? {
        guard let info = space["customInfo"] as? [String: Any], let wt = info["windowTheme"] as? [String: Any],
              let bg = wt["background"] as? [String: Any] else { return nil }
        if let ab = bg["appearanceBased"] as? [String: Any] {
            let light = (ab["light"] as? [String: Any]).flatMap { theme(variant: $0, appearance: "light", windowTheme: wt, bakesOverlay: bakesOverlay) }
            let dark = (ab["dark"] as? [String: Any]).flatMap { theme(variant: $0, appearance: "dark", windowTheme: wt, bakesOverlay: bakesOverlay) }
            if let light, let dark {
                var t = SpaceTheme(light: light, dark: dark)
                // One texture for both halves, as Cra keeps it: the light half's, else the dark one's (#1293).
                t.texture = light.texture != .grain ? light.texture : dark.texture
                return t
            }
            return dark ?? light
        }
        guard let single = (bg["single"] as? [String: Any])?["_0"] as? [String: Any],
              var t = theme(variant: single, appearance: "auto", windowTheme: wt, bakesOverlay: bakesOverlay) else { return nil }
        // A `single` theme never follows macOS in Arc. Without `contentOverBackgroundAppearance` it
        // takes the side its colours suit (#171).
        if t.followsSystem { t.appearance = t.isDark ? "dark" : "light" }
        return t
    }

    /// The dots Arc's editor shows for a space (#1330): the gradient's base colours, and a third that is the overlay's
    /// visible colour, on the wheel Arc saved beside them (an Auto theme's light half, else its one half). nil for a
    /// one-colour theme, whose dot is its colour. Cra draws the space from stops baked out of these, which sit close
    /// together, so the editor put those on the pad and a press on one turned the set off Arc's wheel.
    public static func pad(from space: [String: Any]) -> ThemePad? {
        guard let bg = ((space["customInfo"] as? [String: Any])?["windowTheme"] as? [String: Any])?["background"] as? [String: Any],
              let half = ((bg["appearanceBased"] as? [String: Any]).flatMap { $0["light"] ?? $0["dark"] }
                          ?? (bg["single"] as? [String: Any])?["_0"]) as? [String: Any],
              let c0 = ((half["style"] as? [String: Any])?["color"] as? [String: Any])?["_0"] as? [String: Any],
              let g = (c0["blendedGradient"] as? [String: Any])?["_0"] as? [String: Any],
              let base = g["baseColors"] as? [[String: Any]], !base.isEmpty else { return nil }
        func comp(_ c: [String: Any], _ k: String) -> Double { max(0, min(1, c[k] as? Double ?? 0)) }
        let overlays = (g["overlayColors"] as? [[String: Any]] ?? []).filter { comp($0, "alpha") > 0 }
        let key = (base + overlays).prefix(3).map {
            String(format: "#%02X%02X%02X", Int((comp($0, "red") * 255).rounded()),
                   Int((comp($0, "green") * 255).rounded()), Int((comp($0, "blue") * 255).rounded()))
        }
        let wheel = (g["wheel"] as? [String: Any])?.keys.compactMap(SpaceThemeWheel.init(rawValue:)).first
        return ThemePad(key: key, wheel: wheel ?? SpaceColorPresets.wheel(of: key))
    }

    /// The editor's pad for `theme`, an import that has none of its own, from the StorableSidebar.json it came from:
    /// the dots of the Arc space whose theme imports with the same colours, whatever the sliders and texture were
    /// moved to since. nil for a theme with its pad, a one-colour theme, or when no space matches.
    public static func pad(for theme: SpaceTheme, inSidebar data: Data) -> ThemePad? {
        guard theme.key == nil, !theme.solid,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (root["sidebar"] as? [String: Any])?["containers"] as? [[String: Any]] else { return nil }
        // A container's `spaces` is Arc's id, value pairs: the values are the dictionaries.
        for space in containers.flatMap({ ($0["spaces"] as? [Any] ?? []).compactMap { $0 as? [String: Any] } }) {
            // A three-colour space imported before #1581 has its overlay baked into two stops.
            let matches = [Self.theme(from: space), Self.theme(from: space, bakesOverlay: true)].contains { t in
                t.map { $0.colors == theme.colors && $0.accent == theme.accent && $0.dark?.colors == theme.dark?.colors } ?? false
            }
            guard matches, let pad = pad(from: space) else { continue }
            return pad
        }
        return nil
    }

    /// One half of `background`: its own `contentOverBackgroundAppearance` wins over `appearance`.
    private static func theme(variant v: [String: Any], appearance: String, windowTheme wt: [String: Any],
                              bakesOverlay: Bool) -> SpaceTheme? {
        var appearance = appearance
        if let a = v["contentOverBackgroundAppearance"] as? String { appearance = a }
        let vibrant = v["isVibrant"] as? Bool ?? false
        func rawComp(_ c: [String: Any], _ k: String) -> Double { c[k] as? Double ?? 0 }
        func comp(_ c: [String: Any], _ k: String) -> Double { max(0, min(1, rawComp(c, k))) }
        func rawRGB(_ c: [String: Any]) -> [Double] { [rawComp(c, "red"), rawComp(c, "green"), rawComp(c, "blue")] }
        func isOutOfSRGB(_ rgb: [Double]) -> Bool { rgb.contains { $0 < -0.002 || $0 > 1.002 } }
        func hexOf(_ c: [String: Any]) -> String {
            String(format: "#%02X%02X%02X", Int((comp(c, "red") * 255).rounded()),
                   Int((comp(c, "green") * 255).rounded()), Int((comp(c, "blue") * 255).rounded()))
        }
        let c0 = ((v["style"] as? [String: Any])?["color"] as? [String: Any])?["_0"] as? [String: Any]
        // A solid colour (Arc's colour picker with one dot) is `blendedSingleColor`. Themes
        // Cra can't read still carry Arc's derived palette, whose mid tone keeps the hue.
        if let s = (c0?["blendedSingleColor"] as? [String: Any])?["_0"] as? [String: Any], let c = s["color"] as? [String: Any] {
            let mods = s["modifiers"] as? [String: Any]
            var t = solidTheme(hexOf(c), intensity: mods?["intensityFactor"] as? Double ?? 1,
                               noise: mods?["noiseFactor"] as? Double ?? 0, appearance: appearance)
            t.texture = overlay(mods)
            if vibrant && appearance == "dark", (s["translucencyStyle"] as? String) == "light" { t.lightTranslucency = true }
            let raw = rawRGB(c)
            if isOutOfSRGB(raw) { t.extendedColors = [raw, raw] }
            return t
        }
        guard let bg2 = c0?["blendedGradient"] as? [String: Any], let g = bg2["_0"] as? [String: Any],
              let base = g["baseColors"] as? [[String: Any]], !base.isEmpty else {
            guard let mid = (wt["primaryColorPalette"] as? [String: Any])?["midTone"] as? [String: Any] else { return nil }
            return solidTheme(hexOf(mid), intensity: 1, noise: 0, appearance: appearance)
        }
        let saved = g["overlayColors"] as? [[String: Any]] ?? []
        // Arc's third colour is the overlay's visible end ([clear, third]), a gradient of its own over the base from the
        // top down (SpaceGradient.overlayOpacity, #1581): it comes over as the theme's third colour, and the base's two
        // stops are what a two-colour theme of the same base makes. Until #1581 it was baked into those two stops.
        let third = bakesOverlay ? nil : saved.last(where: { comp($0, "alpha") > 0 })
        let overlays = third == nil ? saved : []
        // Arc blends an overlay gradient onto the base gradient and the wheel
        // mixes the two base colours; bake both into our two stops (fitted to
        // Arc's rendering: top stop leans toward the second base colour).
        func hex(_ i: Int) -> String {
            let b = base[min(i, base.count - 1)]
            let other = base[min(i == 0 ? 1 : 0, base.count - 1)]
            var r = comp(b, "red"), gg = comp(b, "green"), bl = comp(b, "blue")
            if i == 0 {
                r += (comp(other, "red") - r) * 0.1; gg += (comp(other, "green") - gg) * 0.1; bl += (comp(other, "blue") - bl) * 0.1
            }
            if i < overlays.count {
                let o = overlays[i]
                let a = comp(o, "alpha") * 0.85
                r += (comp(o, "red") - r) * a; gg += (comp(o, "green") - gg) * a; bl += (comp(o, "blue") - bl) * a
            }
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((gg * 255).rounded()), Int((bl * 255).rounded()))
        }
        var colors = [hex(0), hex(1)]
        let mods = g["modifiers"] as? [String: Any]
        var intensity = mods?["intensityFactor"] as? Double ?? 0.5
        if vibrant && appearance != "dark" {
            // Fitted to Arc over white and black backdrops: the top stop is the
            // first base colour nudged toward the second and 30% toward white;
            // the bottom stop is the base colour pulled 30% toward the overlay's
            // end colour (or the second base colour) and 20% toward white.
            // Opacity ramps 0.45 → 0.59 (see SpacePalette).
            func rgb(_ c: [String: Any]) -> (Double, Double, Double) { (comp(c, "red"), comp(c, "green"), comp(c, "blue")) }
            func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (Double, Double, Double) {
                (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
            }
            func hexOf(_ c: (Double, Double, Double)) -> String {
                String(format: "#%02X%02X%02X", Int((c.0 * 255).rounded()), Int((c.1 * 255).rounded()), Int((c.2 * 255).rounded()))
            }
            let b0 = rgb(base[0]), b1 = rgb(base[min(1, base.count - 1)])
            let end = overlays.last(where: { comp($0, "alpha") > 0 }).map(rgb) ?? b1
            let white = (1.0, 1.0, 1.0)
            colors = [hexOf(mix(mix(b0, b1, 0.15), white, 0.30)), hexOf(mix(mix(b0, end, 0.30), white, 0.20))]
        }
        let accent = String(format: "#%02X%02X%02X", Int((comp(base[0], "red") * 255).rounded()),
                            Int((comp(base[0], "green") * 255).rounded()), Int((comp(base[0], "blue") * 255).rounded()))
        if let third {
            let o = (comp(third, "red"), comp(third, "green"), comp(third, "blue"))
            // Over the vibrant light material the overlay takes the bottom stop's pull toward white.
            let shown = vibrant && appearance != "dark" ? (o.0 + (1 - o.0) * 0.2, o.1 + (1 - o.1) * 0.2, o.2 + (1 - o.2) * 0.2) : o
            colors.append(String(format: "#%02X%02X%02X", Int((shown.0 * 255).rounded()), Int((shown.1 * 255).rounded()),
                                 Int((shown.2 * 255).rounded())))
        }
        if appearance == "dark" && !vibrant {
            // Measured from Arc: dark themes show ~27% of the colour over a
            // slightly purple dark grey (#2B2632).
            colors = colors.map { c in
                let k = HexColor.components(c) ?? (0, 0, 0)
                func ch(_ v: Double, _ base: Double) -> Int { Int((v * 255 * 0.27 + base).rounded()) }
                return String(format: "#%02X%02X%02X", ch(k.r, 43), ch(k.g, 38), ch(k.b, 50))
            }
            intensity = 1
        }
        var t = SpaceTheme(colors: colors, intensity: intensity,
                           noise: mods?["noiseFactor"] as? Double ?? 0.15, appearance: appearance, vibrant: vibrant, accent: accent)
        t.texture = overlay(mods)
        if vibrant && appearance == "dark" {
            if (g["translucencyStyle"] as? String) == "light" { t.lightTranslucency = true }
            var rawList = [rawRGB(base[0]), rawRGB(base[min(1, base.count - 1)])]
            if let third { rawList.append(rawRGB(third)) }
            if rawList.contains(where: isOutOfSRGB) { t.extendedColors = rawList }
        }
        return t
    }

    /// The modifiers' `overlay` (grain, sand, denim, tweed), grain when it is missing or one Cra doesn't know (#1293).
    private static func overlay(_ mods: [String: Any]?) -> ThemeOverlay {
        (mods?["overlay"] as? String).flatMap(ThemeOverlay.init(rawValue:)) ?? .grain
    }

    /// One flat colour (SpaceTheme.solid). Arc draws it the same whether or not it is
    /// marked vibrant, so only the colour, intensity and text appearance carry over.
    private static func solidTheme(_ hex: String, intensity: Double, noise: Double, appearance: String) -> SpaceTheme {
        SpaceTheme(colors: [hex, hex], intensity: intensity, noise: noise, appearance: appearance, accent: hex, solid: true)
    }
}
