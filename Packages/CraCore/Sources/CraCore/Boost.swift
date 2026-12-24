import Foundation

/// Arc's Boosts (Arc 1.172.1, its editor captured on 7 Nov 2026; docs/arc-parity.md "Boosts,
/// measured"): a site's own restyle, kept per host. The editor's controls, top to bottom: a colour
/// wheel (a tint: hue round the wheel, strength out from the middle), Invert lightness, Advanced
/// colour controls (Contrast, Brightness, Original Saturation, 0–100, 50 = as the site is), Reset
/// colours, a grid of 20 fonts, Size, Case, Zap (hide what you click) and Code (your own CSS and JS).
public struct Boost: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The site it applies to: a host, without "www.".
    public var host: String
    public var name: String
    public var enabled: Bool
    /// The tint: hue 0–1 round the wheel, strength 0–1 out from the middle (0: no tint).
    public var hue: Double
    public var strength: Double
    /// The small handle's place, in turns clockwise from the big one: the hue dark pixels take.
    /// Arc's `secondaryHueOffset`, an eighth of a turn until that handle is moved (#478).
    public var darkHue: Double
    public var invert: Bool
    public var contrast: Double
    public var brightness: Double
    public var saturation: Double
    /// One of `fonts` by index, nil for the site's own.
    public var font: Int?
    /// Text size, 1 = the site's own.
    public var textScale: Double
    public var textCase: TextCase
    /// CSS selectors of what Zap hid.
    public var zapped: [String]
    public var css: String
    public var js: String

    public enum TextCase: String, Codable, CaseIterable, Sendable {
        case none, upper, lower, capitalize
        public var title: String {
            switch self {
            case .none: L10n.tr("As Is")
            case .upper: L10n.tr("UPPERCASE")
            case .lower: L10n.tr("lowercase")
            case .capitalize: L10n.tr("Title Case")
            }
        }
    }

    public init(id: UUID = UUID(), host: String, name: String = "My Boost") {
        self.id = id
        self.host = Self.siteHost(host)
        self.name = name
        enabled = true
        hue = 0; strength = 0; darkHue = BoostWheel.accentOffset; invert = false
        contrast = 50; brightness = 50; saturation = 50
        font = nil; textScale = 1; textCase = .none
        zapped = []; css = ""; js = ""
    }

    /// Shuffle only the visual controls. Keep the site, code and Zap selections intact.
    public mutating func shuffleAppearance() {
        hue = Double.random(in: 0..<1)
        strength = Double.random(in: 0.3...0.8)
        darkHue = Double.random(in: 0..<1)
        invert = Bool.random()
        // Arc moves these too; how far wasn't seen, so not to the ends, where a page gets dim and flat.
        contrast = Double.random(in: 25...75)
        brightness = Double.random(in: 25...75)
        saturation = Double.random(in: 25...75)
        font = Self.editorFontIndices.randomElement()
        textScale = [0.9, 1, 1.1, 1.25, 1.5].randomElement() ?? 1
        textCase = TextCase.allCases.randomElement() ?? .none
    }

    public mutating func cycleSize() {
        switch textScale {
        case 1: textScale = 1.1
        case 1.1: textScale = 1.25
        case 1.25: textScale = 1.5
        case 1.5: textScale = 0.9
        default: textScale = 1
        }
    }

    public mutating func cycleCase() {
        switch textCase {
        case .none: textCase = .upper
        case .upper: textCase = .lower
        case .lower: textCase = .capitalize
        case .capitalize: textCase = .none
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, host, name, enabled, hue, strength, darkHue, invert, contrast, brightness, saturation,
             font, textScale, textCase, zapped, css, js
    }

    /// Boosts saved before the small handle was movable have no `darkHue`: they keep Arc's eighth turn.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        host = try c.decode(String.self, forKey: .host)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        hue = try c.decode(Double.self, forKey: .hue)
        strength = try c.decode(Double.self, forKey: .strength)
        darkHue = try c.decodeIfPresent(Double.self, forKey: .darkHue) ?? BoostWheel.accentOffset
        invert = try c.decode(Bool.self, forKey: .invert)
        contrast = try c.decode(Double.self, forKey: .contrast)
        brightness = try c.decode(Double.self, forKey: .brightness)
        saturation = try c.decode(Double.self, forKey: .saturation)
        font = try c.decodeIfPresent(Int.self, forKey: .font)
        textScale = try c.decode(Double.self, forKey: .textScale)
        textCase = try c.decode(TextCase.self, forKey: .textCase)
        zapped = try c.decode([String].self, forKey: .zapped)
        css = try c.decode(String.self, forKey: .css)
        js = try c.decode(String.self, forKey: .js)
    }

    /// Stored Boosts reference this list by index. Append new families without moving existing ones.
    public static let fonts = [
        "-apple-system", "ui-rounded", "ui-serif", "ui-monospace", "Helvetica Neue",
        "Avenir Next", "Futura", "Gill Sans", "Optima", "Georgia",
        "Palatino", "Baskerville", "Didot", "American Typewriter", "Menlo",
        "Snell Roundhand", "Copperplate", "Chalkboard SE", "Rockwell", "Marker Felt",
        "Avenir", "DIN Alternate", "PT Mono", "Courier", "Times New Roman", "Charter",
        "Hoefler Text", "Chalkboard", "SignPainter", "Papyrus", "Apple Chancery", "Luminari", "Wingdings",
    ]

    /// What a click on a Boost's row in Library ▸ Boosts opens: the site in a Peek with the editor beside it, as in Arc
    /// 1.178. Cra's own Boosts (BuiltInBoosts) have no editor.
    public struct LibraryOpen: Equatable, Sendable {
        public var url: String
        public var editor: Bool

        public init(url: String, editor: Bool) {
            self.url = url
            self.editor = editor
        }
    }

    public var libraryOpen: LibraryOpen {
        LibraryOpen(url: "https://\(host)/", editor: !BuiltInBoosts.isBuiltIn(id))
    }

    /// Five cells per row, independent of the order used on disk.
    public static let editorFontIndices = [
        "-apple-system", "Helvetica Neue", "Avenir", "Futura", "DIN Alternate",
        "ui-rounded", "PT Mono", "Courier", "Times New Roman", "Charter",
        "Baskerville", "Hoefler Text", "Palatino", "Chalkboard", "SignPainter",
        "Snell Roundhand", "Papyrus", "Apple Chancery", "Luminari", "Wingdings",
    ].compactMap { fonts.firstIndex(of: $0) }

    /// The host a boost is keyed by: lowercased, "www." dropped.
    public static func siteHost(_ host: String) -> String {
        let h = host.lowercased()
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// A site may have several Boosts of its own, one on at a time (Victor, 17 Dec 2026, GitHub #1857; it was one
    /// Boost per site, #1041): `id` on, and the other Boosts on its site (same `siteHost`) off. Those in `keeping`
    /// (Cra's built-in ones, BuiltInBoosts) and other sites' Boosts keep their switches; an id that isn't there
    /// changes nothing.
    public static func turningOn(_ id: UUID, in boosts: [Boost], keeping: Set<UUID> = []) -> [Boost] {
        guard let site = boosts.first(where: { $0.id == id }).map({ siteHost($0.host) }) else { return boosts }
        return boosts.map { b in
            var b = b
            if b.id == id { b.enabled = true } else if siteHost(b.host) == site && !keeping.contains(b.id) { b.enabled = false }
            return b
        }
    }

    /// Nothing set yet: a Boost as New Boost makes it, whatever its name and its switch.
    public var isUntouched: Bool {
        var b = self
        b.enabled = true
        return b == Boost(id: id, host: host, name: name)
    }

    /// The editor closed on the Boost New Boost made (#1857): left untouched, it goes, and the site's Boosts it
    /// turned off (`turnedOff`) come back on, so a New Boost pressed and closed changes nothing. Changed, it stays.
    public static func droppingUntouched(_ id: UUID, restoring turnedOff: [UUID], in boosts: [Boost]) -> [Boost] {
        guard let b = boosts.first(where: { $0.id == id }), b.isUntouched else { return boosts }
        return boosts.filter { $0.id != id }.map { b in
            var b = b
            if turnedOff.contains(b.id) { b.enabled = true }
            return b
        }
    }

    /// A new Boost's name on `host`, in Cra's language: "My Boost", then "My Boost 2", "My Boost 3"… past the ones the
    /// site has.
    public static func newName(forHost host: String, in boosts: [Boost]) -> String {
        let site = siteHost(host)
        let taken = Set(boosts.filter { siteHost($0.host) == site }.map(\.name))
        let name = L10n.tr("My Boost")
        if !taken.contains(name) { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }!
    }

    /// The boost for a page, if one applies: same host, or a subdomain of it.
    public static func applying(to url: String, from boosts: [Boost]) -> [Boost] {
        onSite(of: url, from: boosts).filter(\.enabled)
    }

    /// The Boosts whose look a page shows: those that are on, or while the editor is open on one that is off
    /// (`previewing`), the ones that would be on with it switched on, as Arc shows it (#2320, item 30).
    public static func showing(on url: String, from boosts: [Boost], previewing: UUID?) -> [Boost] {
        guard let previewing, onSite(of: url, from: boosts).contains(where: { $0.id == previewing && !$0.enabled }) else {
            return applying(to: url, from: boosts)
        }
        return applying(to: url, from: turningOn(previewing, in: boosts, keeping: Set(BuiltInBoosts.all.map(\.id))))
    }

    /// What a page gets from the Boosts on its site, nil for nothing: the look (`showing`) as a stylesheet and the
    /// engine's tint, and the JavaScript of the Boosts that are on. A Boost that is only previewed runs none of its own.
    public static func onPage(at url: String, from boosts: [Boost], previewing: UUID?,
                              engineTints: Bool) -> (css: String, js: String, tint: String?)? {
        let shown = showing(on: url, from: boosts, previewing: previewing), on = applying(to: url, from: boosts)
        guard !shown.isEmpty || !on.isEmpty else { return nil }
        // One tint, as the stylesheet's filters were: the last boost's wins.
        // The engine that tints also zooms by site (BoostZooms); a WebKit page's zoom is its own, so its size stays CSS.
        return (shown.map { $0.stylesheet(engineTints: engineTints, zoomsSite: engineTints) }.joined(separator: "\n"),
                on.map(\.js).filter { !$0.isEmpty }.joined(separator: ";\n"),
                shown.compactMap(\.tint?.engineString).last)
    }

    /// A boost's JavaScript as Cra hands it to a page it takes to be at `url` (GitHub #1740): it runs only when the
    /// page's own address is on that site. Chromium can report a page reached through a redirect committing before
    /// its address (#869), while Cra still holds the address the link had, on the linking site; that site's script
    /// then ran on the next site, and a script that ran can't be taken back. The check throws before the boost's
    /// first line, which keeps the script's own top-level declarations as they were (a block or a function around it
    /// would not). The right site's boost comes once its address arrives (PageStyle.addressChanged).
    public static func script(_ js: String, forPageAt url: String) -> String {
        let host = URL(string: url)?.host.map(siteHost) ?? ""
        let quoted = (try? JSONEncoder().encode(host)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return "if ((h => h.startsWith(\"www.\") ? h.slice(4) : h)(location.hostname.toLowerCase().replace(/^\\[|\\]$/g, \"\")) !== \(quoted))"
            + " throw new Error(\"Cra: this page's boost is for \" + \(quoted) + \", and this page is elsewhere\");\n" + js
    }

    /// Every boost on a page's site, on or off: the Site Control Center's Boosts section (#478).
    public static func onSite(of url: String, from boosts: [Boost]) -> [Boost] {
        guard let host = URL(string: url)?.host.map(siteHost) else { return [] }
        return boosts.filter { host == $0.host || host.hasSuffix("." + $0.host) }
    }

    /// Whether the editor's colour controls are at the site's own colours.
    public var colorsUntouched: Bool {
        strength == 0 && darkHue == BoostWheel.accentOffset && !invert && contrast == 50 && brightness == 50 && saturation == 50
    }

    /// The stylesheet the page gets.
    public var stylesheet: String { stylesheet(engineTints: false) }

    /// The tint as Arc draws it (#602): a colorize in sRGB's HSL that leaves images alone. Measured in an offline
    /// Arc 1.174 on 21 Nov 2026 (40 swatches at 18 handle positions, within 3/255 on average, 8 at most):
    /// a colour keeps its lightness, squeezed into a band that narrows with the strength, and takes the big
    /// handle's hue when light and the small one's (an eighth of a turn on) when dark, with the saturation the
    /// handle adds plus half its own. So every saturated colour of one lightness becomes the same colour.
    /// Cra's Chromium engine draws every colour of the page but its images through it. nil without a tint.
    /// Whether the page's engine draws the tint (`tint`) around the page's images, so the stylesheet leaves it out
    /// (`stylesheet(engineTints:)`): Cra's Chromium engine does (#602). A WebKit page (DRM sites) keeps the
    /// stylesheet's filter, images included: WebKit has no colour filter that spares pictures (#1016).
    public static func engineDrawsTint(webKitPage: Bool) -> Bool {
        !webKitPage
    }

    ///
    /// The three sliders are part of it, as in Arc (1.178.2, 22 Dec 2026, #1857: 48 colours at 41 slider places, within
    /// 1/255 of a line): Original Saturation is the share of the page's own saturation, the handle's filling the rest;
    /// Contrast how much of the lightness band stays; Brightness moves the lightness a fifth either way. At their far
    /// left the page is dimmer and flatter, never black.
    public var tint: Colorize? {
        guard strength > 0 else { return nil }
        let added = pow(min(1, strength), 1.2)
        let kept = Self.unit(saturation), squeeze = added * (1 - Self.unit(contrast))
        // Invert lightness turns the page over after the tint, so the shift goes the other way to end up the same.
        let shift = (Self.unit(brightness) - 0.5) * 2 * Self.brightnessReach * (invert ? -1 : 1)
        return Colorize(hue: hue, darkHue: darkHue, saturationAdded: added * (1 - kept), saturationKept: kept,
                        lightnessAtBlack: 0.4 * squeeze + shift, lightnessScale: 1 - 0.6 * squeeze)
    }

    /// How far Arc's Brightness slider moves the lightness at either end (#1857).
    static let brightnessReach = 0.2
    /// How far its Contrast slider stretches or flattens the page at either end, against the middle (0.58 and 1 for 0.79).
    static let contrastReach = 0.27

    /// A slider's 0–100 as 0–1, whatever a shared Boost's file says.
    private static func unit(_ slider: Double) -> Double { max(0, min(1, slider / 100)) }

    /// Arc's Boost colorize, in sRGB's HSL: hue = `hue` + `darkHue` × (1 − l) turns, saturation = `saturationAdded`
    /// + `saturationKept` × s, lightness = `lightnessAtBlack` + `lightnessScale` × l.
    public struct Colorize: Equatable, Sendable {
        public var hue, darkHue, saturationAdded, saturationKept, lightnessAtBlack, lightnessScale: Double

        /// What the engine reads (cc::ColorFilter::MakeCraColorize): the six numbers in that order.
        public var engineString: String {
            [hue, darkHue, saturationAdded, saturationKept, lightnessAtBlack, lightnessScale]
                .map { String(format: "%.6g", $0) }.joined(separator: ",")
        }

        /// An sRGB colour (0–1) as the page draws it under the tint.
        public func apply(_ r: Double, _ g: Double, _ b: Double) -> (r: Double, g: Double, b: Double) {
            let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
            let s = d <= 0 ? 0 : d / (1 - abs(2 * l - 1))
            let h = hue + darkHue * (1 - l)
            let sat = max(0, min(1, saturationAdded + saturationKept * s))
            let light = max(0, min(1, lightnessAtBlack + lightnessScale * l))
            let q = light < 0.5 ? light * (1 + sat) : light + sat - light * sat, p = 2 * light - q
            func channel(_ t: Double) -> Double {
                let t = t - floor(t)
                if t < 1.0 / 6 { return p + (q - p) * 6 * t }
                if t < 0.5 { return q }
                if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
                return p
            }
            return (channel(h + 1.0 / 3), channel(h), channel(h - 1.0 / 3))
        }
    }

    /// The stylesheet, without the tint's filter when the engine draws the tint itself (`tint`), so the
    /// page's images keep their colours (#602).
    /// One of the stylesheet's CSS filter functions on `html`, in order.
    public enum FilterStep: Equatable, Sendable {
        case invert, sepia(Double), hueRotate(degrees: Double), saturate(Double), contrast(Double), brightness(Double)
    }

    /// The filter functions the stylesheet puts on `html`: the tint (unless the engine draws it), invert and the three
    /// sliders (unless they are in the tint the engine draws). Without a tint the sliders keep the site's own hues, and
    /// Contrast and Brightness reach as far as Arc's (#1857): 0 used to give a black page or one flat grey.
    public func filterSteps(engineTints: Bool) -> [FilterStep] {
        var steps: [FilterStep] = []
        if invert { steps += [.invert, .hueRotate(degrees: 180)] }
        if strength > 0, !engineTints {
            // A tint: the page washed toward the hue, as much as the handle is out from the middle.
            steps += [.sepia(strength), .hueRotate(degrees: hue * 360 - 38), .saturate(1 + strength * 2)]
        }
        if strength > 0, engineTints { return steps }
        if contrast != 50 { steps.append(.contrast(1 + (Self.unit(contrast) - 0.5) * 2 * Self.contrastReach)) }
        if brightness != 50 { steps.append(.brightness(1 + (Self.unit(brightness) - 0.5) * 2 * Self.brightnessReach)) }
        if saturation != 50 { steps.append(.saturate(saturation / 50)) }
        return steps
    }

    /// The `html` filter as one colour matrix on sRGB values (0–1): rows r, g, b of [r, g, b, offset], from the
    /// matrices CSS Filter Effects gives each function, applied in the stylesheet's order. Nil with no filter. Where
    /// WebKit's PDF of a page (Capture Full Page) leaves CSS filters out, Cra lays this over that picture (#1857).
    public func filterMatrix(engineTints: Bool) -> [[Double]]? {
        let steps = filterSteps(engineTints: engineTints)
        guard !steps.isEmpty else { return nil }
        return steps.reduce(Self.identity) { Self.compose($1.matrix, after: $0) }
    }

    static let identity: [[Double]] = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0]]

    /// `outer` applied to what `inner` gives, both 3×4 affine maps.
    static func compose(_ outer: [[Double]], after inner: [[Double]]) -> [[Double]] {
        (0..<3).map { i in
            (0..<4).map { j in
                (0..<3).reduce(j == 3 ? outer[i][3] : 0) { $0 + outer[i][$1] * inner[$1][j] }
            }
        }
    }

    /// `zoomsSite`: the page's site is zoomed to the Boost's Size (BoostZooms), so the sheet leaves it out.
    public func stylesheet(engineTints: Bool, zoomsSite: Bool = false) -> String {
        var rules: [String] = []
        let filters = filterSteps(engineTints: engineTints).map { step -> String in
            switch step {
            case .invert: "invert(1)"
            case .sepia(let v): "sepia(\(fmt(v)))"
            case .hueRotate(let degrees): "hue-rotate(\(fmt(degrees))deg)"
            case .saturate(let v): "saturate(\(fmt(v)))"
            case .contrast(let v): "contrast(\(fmt(v)))"
            case .brightness(let v): "brightness(\(fmt(v)))"
            }
        }
        if !filters.isEmpty {
            rules.append("html { filter: \(filters.joined(separator: " ")) !important; }")
            // Pictures and video keep their own colours under an inverted page.
            if invert { rules.append("img, video, picture, canvas, iframe, svg image { filter: invert(1) hue-rotate(180deg) !important; }") }
        }
        if let font, Self.fonts.indices.contains(font) {
            rules.append("body, body * { font-family: \"\(Self.fonts[font])\", sans-serif !important; }")
        }
        if textScale != 1, !zoomsSite { rules.append("html { zoom: \(fmt(textScale)) !important; }") }
        switch textCase {
        case .none: break
        case .upper: rules.append("body, body * { text-transform: uppercase !important; }")
        case .lower: rules.append("body, body * { text-transform: lowercase !important; }")
        case .capitalize: rules.append("body, body * { text-transform: capitalize !important; }")
        }
        if !zapped.isEmpty { rules.append(zapped.joined(separator: ", ") + " { display: none !important; }") }
        if !css.isEmpty { rules.append(css) }
        return rules.joined(separator: "\n")
    }

    private func fmt(_ v: Double) -> String { String(format: "%.3g", v) }
}

/// How Arc 1.172.1's Boost editor moves (60 fps screen recordings of Victor's Arc, 7 Nov 2026).
/// Opening: the panel is there at 85 % on the first frame and grows to full size in 0.28 s about
/// the middle of its right edge, with no fade. Closing: gone from one frame to the next. Code
/// widens it (183 → 480 pt, the left edge moving) in 0.35 s; Back narrows it in 0.13 s. All three
/// follow an ease-out close to quadratic.
public enum BoostEditorMotion {
    public static let openScale = 0.85
    public static let openDuration = 0.28
    public static let widenDuration = 0.35
    public static let narrowDuration = 0.13
    /// The quadratic ease-out as a cubic Bézier's control points (x1, y1, x2, y2).
    public static let easeOut = (0.25, 0.46, 0.45, 0.94)
    /// The panel's anchor while it grows, in its own unit square from the bottom left.
    public static let openAnchor = (x: 1.0, y: 0.5)

    public static func resizeDuration(fromWidth old: Double, to new: Double) -> Double {
        new == old ? 0 : new > old ? widenDuration : narrowDuration
    }
}

extension Boost.FilterStep {
    /// The function's matrix from CSS Filter Effects (rows r, g, b of [r, g, b, offset]), on sRGB values as WebKit
    /// applies the shorthand functions.
    var matrix: [[Double]] {
        switch self {
        case .invert:
            return [[-1, 0, 0, 1], [0, -1, 0, 1], [0, 0, -1, 1]]
        case .sepia(let amount):
            let a = 1 - min(1, max(0, amount))
            return [[0.393 + 0.607 * a, 0.769 - 0.769 * a, 0.189 - 0.189 * a, 0],
                    [0.349 - 0.349 * a, 0.686 + 0.314 * a, 0.168 - 0.168 * a, 0],
                    [0.272 - 0.272 * a, 0.534 - 0.534 * a, 0.131 + 0.869 * a, 0]]
        case .hueRotate(let degrees):
            let c = cos(degrees * .pi / 180), s = sin(degrees * .pi / 180)
            return [[0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0],
                    [0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0],
                    [0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0]]
        case .saturate(let v):
            return [[0.213 + 0.787 * v, 0.715 - 0.715 * v, 0.072 - 0.072 * v, 0],
                    [0.213 - 0.213 * v, 0.715 + 0.285 * v, 0.072 - 0.072 * v, 0],
                    [0.213 - 0.213 * v, 0.715 - 0.715 * v, 0.072 + 0.928 * v, 0]]
        case .contrast(let v):
            let offset = 0.5 - 0.5 * v
            return [[v, 0, 0, offset], [0, v, 0, offset], [0, 0, v, offset]]
        case .brightness(let v):
            return [[v, 0, 0, 0], [0, v, 0, 0], [0, 0, v, 0]]
        }
    }
}
