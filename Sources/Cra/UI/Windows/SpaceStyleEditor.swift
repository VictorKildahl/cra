import AppKit
import SwiftUI

/// Arc 1.171's theme editor (SpaceStyleEditor), which Edit Theme Color… opens beside the
/// sidebar and the New Space sheet shows inline. Measured from 2x captures of an offline Arc
/// (1 Nov): a 355 × 503 pt card, the window behind it darkened by ~58%; a 340 pt dotted colour pad
/// with Auto / Light / Dark on top and − / + (none to three colours; none is Arc's colourless
/// theme, SpaceThemeVariants.colourless) at the bottom; nine swatches
/// between paging arrows, five pages of Arc's catalog colours (SpaceColorPresets); a wave slider
/// for the intensity and a dotted dial for the grain. Every change goes to `onChange` at once (the
/// caller previews it); nothing here writes. Like Arc's editor state it keeps the pad's colours,
/// the intensity, the grain and Auto / Light / Dark, and builds the theme from them
/// (SpaceThemeVariants): one colour is Arc's one-dot fill, two or three a gradient, and Auto
/// always gets a light and a dark half (#155).
struct SpaceStyleEditor: View {
    @State private var theme: SpaceTheme
    @State private var pad: PadState
    let onChange: (SpaceTheme) -> Void
    /// In its own panel over the window the card is see-through, over a blur of the page behind it that the panel
    /// puts under it (ThemeEditorCard, #942); inline in the New Space sheet or beside Create a Space it is the theme
    /// alone.
    let blursBehind: Bool
    /// Told whether the card is light, as it opens and as the sun and moon change it, for the blur under it.
    var onLightCard: (Bool) -> Void = { _ in }
    /// The sun, the moon or Auto pressed ("light", "dark", "auto"): View ▸ Appearance follows, as in Arc (#1144).
    var onAppearance: (String) -> Void = { _ in }

    init(theme: SpaceTheme, pad opened: ThemePad? = nil, blursBehind: Bool = false, onLightCard: @escaping (Bool) -> Void = { _ in },
         onAppearance: @escaping (String) -> Void = { _ in }, onChange: @escaping (SpaceTheme) -> Void) {
        self.blursBehind = blursBehind
        self.onLightCard = onLightCard
        self.onAppearance = onAppearance
        _theme = State(initialValue: theme)
        // The pad: the theme's own, or Arc's dots for a space imported from it (#1330).
        let opened = opened ?? theme.pad
        let key = opened.key
        // The sun or moon lit is what the sidebar shows: View ▸ Appearance while it is Light or Dark (#1144).
        let appearance = SpaceTheme.themeEditorAppearance(theme.appearance, forcedDark: SystemAppearance.shared.forcedDark)
        _pad = State(initialValue: PadState(key: key, wheel: opened.wheel,
                                            intensity: theme.intensity, noise: theme.noise, texture: theme.texture, appearance: appearance))
        // The page with the space's colour, else the one shown last (Arc: currentThemeEditorPresetPage).
        let last = UserDefaults.standard.integer(forKey: Self.pageKey)
        _swatchPage = State(initialValue: SpaceColorPresets.page(of: key)
            ?? (SpaceColorPresets.pages.indices.contains(last) ? last : 0))
        self.onChange = onChange
    }

    private static let pageKey = "themeEditorPresetPage"

    /// Arc's card follows its appearance, which the sun and moon set: here the pad's Light or Dark (#455).
    private var lightCard: Bool { SpaceTheme.isLight(pad.appearance, systemDark: SystemAppearance.shared.isDark) }
    @State private var swatchPage: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ColorPad(pad: $pad)
                .frame(width: 340, height: 340)
                // Over the pad, not in it: the pad's own drag would take a click meant for the field (#1454).
                .overlay(alignment: .bottomLeading) { HexField(pad: $pad).padding(.leading, 16).padding(.bottom, 20) }
                .padding(.top, 9)
            HStack(spacing: 0) {
                pageArrow("chevron.left", to: swatchPage - 1, label: L10n.tr("Move to previous preset page."))
                // Every page side by side, the row moved to the one shown: Arc slides it there (#2206).
                HStack(spacing: SpaceColorPresets.swatchGap) {
                    ForEach(SpaceColorPresets.pages.indices, id: \.self) { p in
                        let page = SpaceColorPresets.pages[p]
                        ForEach(Array(page.swatches.enumerated()), id: \.offset) { i, colors in
                            // Arc: a page-2 swatch is three colours on the analogous wheel, any other one
                            // colour that + takes across the wheel (#632).
                            Button { pad.key = colors; pad.wheel = page.wheel } label: {
                                Circle()
                                    .fill(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    // Arc's faint dark rim (#2206).
                                    .overlay(Circle().strokeBorder(.black.opacity(SpaceColorPresets.rim.opacity), lineWidth: SpaceColorPresets.rim.width))
                                    .frame(width: SpaceColorPresets.swatchSize, height: SpaceColorPresets.swatchSize)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(ColorPillButtonStyle())
                            // Arc: "Set space color to Catalog color: … ColorPickerBrandN".
                            .accessibilityLabel(L10n.tr("Set space color to \(page.name(i))"))
                            // Only the page shown takes a click or is read out.
                            .allowsHitTesting(p == swatchPage)
                            .accessibilityHidden(p != swatchPage)
                        }
                    }
                }
                .offset(x: SpaceColorPresets.pageOffset(swatchPage))
                .frame(width: SpaceColorPresets.rowWidth, alignment: .leading)
                .modifier(SwatchRowEnds())
                pageArrow("chevron.right", to: swatchPage + 1, label: L10n.tr("Move to next preset page."))
            }
            .padding(.top, 16.75)
            // With no colour on the pad Arc disables both, and the colourless theme keeps one tint (#1214).
            let controls = SpaceStyleControls.enabled(key: pad.key)
            HStack(spacing: 0) {
                WaveSlider(value: $pad.intensity, enabled: controls).frame(width: 224, height: 50)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SpaceStyleTick.sliderFrame = $0 }
                Spacer(minLength: 0)
                GrainDial(value: $pad.noise, texture: $pad.texture, enabled: controls).frame(width: 70, height: 70)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SpaceStyleTick.dialFrame = $0 }
            }
            .frame(height: 70)
            .padding(.leading, 17)
            .padding(.trailing, 23)
            .padding(.top, 22)
            Spacer(minLength: 0)
        }
        .frame(width: 355, height: 503)
        // The space's own theme, darkened ~58% (Arc: #CDC2A5 behind → #554F37) on Dark, and lightened to a
        // near-white tint of it on Light, where Arc's controls turn black at the same opacities (offline
        // Arc 1.172, 17 Nov 2026: navy card 237/241/246, red 253/237/238; #455). Auto follows macOS.
        .background(
            // Over the panel's blur, at the opacity that leaves as much of the page showing as Arc's (#942).
            ZStack {
                SpaceBackground(palette: theme.palette)
                lightCard ? Color.white.opacity(0.92) : Color.black.opacity(0.58)
            }
            .opacity(blursBehind ? ThemeEditorCard.tint : 1)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        )
        .onAppear { onLightCard(lightCard); SpaceStyleTick.shown(theme, controls: SpaceStyleControls.enabled(key: pad.key)) }
        .onChange(of: lightCard) { _, light in onLightCard(light) }
        .environment(\.colorScheme, lightCard ? .light : .dark)
        .environment(\.editorInk, lightCard ? .black : .white)
        // Opening the editor leaves the theme as it is; the first change rebuilds it from the pad.
        .onChange(of: pad) { previous, p in
            theme = SpaceThemeVariants.edited(from: theme, previousKey: previous.key, previousAppearance: previous.appearance,
                                              previousWheel: previous.wheel, key: p.key, intensity: p.intensity,
                                              noise: p.noise, appearance: p.appearance, wheel: p.wheel, texture: p.texture)
            SpaceStyleTick.shown(theme, controls: SpaceStyleControls.enabled(key: p.key))
            // Stage the new palette and its material in one update. Applying the
            // material first lets a frame of the old text and tint show through.
            SpaceThemeVariants.applyEditorPreview(theme, previousAppearance: previous.appearance, appearance: p.appearance,
                                                 preview: onChange, applyAppearance: onAppearance)
        }
        // A scenario moves the slider or the dial as a drag would (cra://debug?themeEditor=intensity:0.5).
        .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
            // A disabled control takes no drag (#1214).
            let controls = SpaceStyleControls.enabled(key: pad.key)
            if controls, let v = note.userInfo?["intensity"] as? Double { pad.intensity = min(max(v, 0), 1) }
            if controls, let v = note.userInfo?["noise"] as? Double { pad.noise = min(max(v, 0), 1) }
            // …or clicks the dial's centre: the next texture, off after the last, 80 % from off (#1293, #2206).
            if note.userInfo?["texture"] != nil {
                if controls { (pad.noise, pad.texture) = SpaceStyleControls.dialClick(noise: pad.noise, texture: pad.texture) }
                CraLog.note(String(format: "theme editor texture: %@ controls=%@ noise=%.2f", pad.texture.rawValue,
                                   controls ? "on" : "off", pad.noise))
            }
            // …or presses a paging arrow, page:1 the next and page:-1 the one before, as a click does (#2206).
            if let d = note.userInfo?["page"] as? Double {
                turn(to: swatchPage + Int(d))
                CraLog.note("theme editor page: \(swatchPage)")
            }
            // …or says how much of a swatch shows at each end of the row, at -8, -2, 0, 4 and 130 pt from it (#2320).
            if note.userInfo?["rowEnds"] != nil { CraLog.note("theme editor row ends: \(SwatchRowEnds.debugRead())") }
            // …or presses swatch <page><index> (swatch:13 is page 2's fourth), + or −, and reads the pad (#632).
            var pressed = false
            if let v = note.userInfo?["swatch"] as? Double, v >= 0, v < 100,
               SpaceColorPresets.pages.indices.contains(Int(v) / 10), (0..<9).contains(Int(v) % 10) {
                let page = SpaceColorPresets.pages[Int(v) / 10]
                swatchPage = Int(v) / 10
                pad.key = page.swatches[Int(v) % 10]
                pad.wheel = page.wheel
                pressed = true
            }
            // …or says where the slider and the dial stand and whether they're on, after a real drag on them (#1214).
            if let label = note.userInfo?["controls"] as? String {
                CraLog.note(String(format: "theme editor controls %@: %@ slider=%.2f dial=%.2f ticks=%d", label, controls ? "on" : "off",
                                   pad.intensity, pad.noise, SpaceStyleTick.count))
            }
            // …or reads the pad as it stands: its wheel, colours and knobs, each knob in points right of and below the
            // pad's centre as `drag theme-pad` takes them (#1330).
            if let label = note.userInfo?["pad"] as? String {
                let knobs = SpaceColorWheel.knobs(pad.key, wheel: pad.wheel, held: pad.held).map { k in
                    String(format: "%.0f,%.0f", k.distance * cos(k.hue * .pi / 180), k.distance * sin(k.hue * .pi / 180))
                }.joined(separator: " ")
                CraLog.note("theme editor pad \(label): wheel=\(pad.wheel.rawValue) key=\(pad.key.joined(separator: ",")) knobs=\(knobs)")
            }
            // …or presses the sun, the moon or Auto, as a click does (#1144).
            if let a = note.userInfo?["appearance"] as? String, ["light", "dark", "auto"].contains(a) {
                pad.appearance = a
                CraLog.note("theme editor appearance \(a): card \(SpaceTheme.isLight(a, systemDark: SystemAppearance.shared.isDark) ? "light" : "dark")")
            }
            // …or enters a hex code in the field, as typed and Return (#1454).
            if let code = note.userInfo?["hex"] as? String {
                let entered = SpaceThemeHex.entered(code, key: pad.key, wheel: pad.wheel)
                if let entered { pad.key = entered; pad.held = nil }
                CraLog.note("theme editor hex \(code): \(entered == nil ? "refused" : "entered") key=\(pad.key.joined(separator: ","))")
            }
            if note.userInfo?["add"] != nil { (pad.key, pad.wheel) = SpaceColorWheel.adding(to: pad.key, wheel: pad.wheel, held: pad.held); pressed = true }
            if note.userInfo?["remove"] != nil { pad.key = SpaceColorWheel.removing(from: pad.key, wheel: pad.wheel, held: pad.held); pressed = true }
            // …or presses the pad that many points right of its centre, as ColorPad's press does (#754).
            if let d = note.userInfo?["press"] as? Double, d >= 0 {
                (pad.key, pad.held) = SpaceColorWheel.dragged(pad.key, handle: 0, hue: 0, saturation: SpaceColorWheel.padSaturation(distance: d),
                                                              wheel: pad.wheel, held: pad.held)
                pressed = true
            }
            if pressed {
                SpaceStyleTick.padPresses += 1
                CraLog.note("theme editor pad \(SpaceStyleTick.padPresses): wheel=\(pad.wheel.rawValue) key=\(pad.key.joined(separator: ","))")
                // Where the knobs are drawn, in points from the pad's centre (#1196).
                let knobs = SpaceColorWheel.knobs(pad.key, wheel: pad.wheel, held: pad.held)
                CraLog.note("theme editor knobs \(SpaceStyleTick.padPresses): " + knobs.map { String(format: "%.0f pt at %.0f°", $0.distance, $0.hue) }.joined(separator: ", "))
            }
        }
    }

    /// What a paging arrow does: Arc slides the row there, a critically damped spring of about 0.2 s (#2206).
    private func turn(to page: Int) {
        guard SpaceColorPresets.pages.indices.contains(page) else { return }
        withAnimation(reduceMotion ? nil : .spring(response: SpaceColorPresets.pageSlideResponse, dampingFraction: 1)) { swatchPage = page }
        UserDefaults.standard.set(page, forKey: Self.pageKey)
    }

    private func pageArrow(_ symbol: String, to page: Int, label: String) -> some View {
        let ok = SpaceColorPresets.pages.indices.contains(page)
        return PageArrow(symbol: symbol, enabled: ok, label: label) {
            turn(to: page)
        }
    }
}

/// A paging arrow: white 0.55, brighter under the pointer with a pointing hand (Arc's
/// SpaceStyleButtonStyle); the arrow past the last page is 0.2 and does neither. Not a SwiftUI
/// Button: a Button keeps the plain arrow pointer whatever pointer style it's given.
private struct PageArrow: View {
    @Environment(\.editorInk) private var ink
    let symbol: String
    let enabled: Bool
    let label: String
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hot = enabled && isHovered
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 36, height: 30)
            .contentShape(Rectangle())
            .foregroundStyle(ink.opacity(enabled ? (hot ? 0.85 : 0.55) : 0.2))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hot)
            .onHover { isHovered = $0 }
            .onTapGesture { if enabled { action() } }
            .editorPointer(enabled ? .link : nil)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityAction { if enabled { action() } }
    }
}

/// The pad's first colour as a hex code, in the pad's bottom-left corner across from − and + (#1454, Discussion #1308,
/// asked on Discord; not in Arc). A code typed there and Return is the space's colour, exactly; two or three codes are
/// the gradient's colours (SpaceThemeHex). Anything else, or leaving the field without Return, puts the pad's colour back.
/// The editor's ink at the opacities of its other controls, on a tile like the appearance toggles'.
private struct HexField: View {
    @Environment(\.editorInk) private var ink
    @Binding var pad: PadState
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(L10n.tr("Hex"), text: $text, prompt: Text(L10n.tr("#Hex")).foregroundStyle(ink.opacity(0.3)))
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(ink.opacity(focused ? 0.85 : 0.55))
            .focused($focused)
            .onSubmit(enter)
            .frame(width: 66, height: 24)
            .padding(.horizontal, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ink.opacity(focused ? 0.12 : 0.06)))
            .help(L10n.tr("Type a hex code and press Return. Two or three codes make a gradient."))
            .accessibilityLabel(L10n.tr("Hex color"))
            .onAppear { show(pad.key) }
            .onChange(of: pad.key) { _, key in if !focused { show(key) } }
            .onChange(of: focused) { _, now in if !now { show(pad.key) } }
            // themeEditor=hexField:<label>: what the field shows (#1454).
            .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
                if let label = note.userInfo?["hexField"] as? String { CraLog.note("theme editor hex field \(label): \(text.isEmpty ? "empty" : text)") }
            }
    }

    private func show(_ key: [String]) { text = SpaceThemeHex.shown(key) }

    private func enter() {
        if let key = SpaceThemeHex.entered(text, key: pad.key, wheel: pad.wheel) {
            pad.key = key
            pad.held = nil
        }
        show(pad.key)
    }
}

/// What the editor's controls set (Arc: SpaceStyleEditor.State's colours, factors and darkModeBiasSetting).
struct PadState: Equatable {
    var key: [String]
    /// Where + , − and a drag put the second and third colours (Arc's `wheel`, #632).
    var wheel: SpaceColorWheel.Wheel
    var intensity: Double
    var noise: Double
    /// The grain's texture, which a click on the dial's centre changes (Arc's overlay, #1293).
    var texture: ThemeOverlay = .grain
    /// "auto", "light" or "dark".
    var appearance: String
    /// Where the pointer last put the first colour (P3 hue, saturation, brightness). The knobs, + and −
    /// go on from it while the first colour is still the one it gives: the saved hex comes back
    /// clipped near the centre, and a knob drawn from it stopped short of the pointer (#1196).
    var held: SpaceColorWheel.Place? = nil
}

/// The dotted pad, a colour wheel: a handle's angle (clockwise from three o'clock) is its Display P3
/// hue, and its P3 saturation is full at the centre and falls to none at the 178 pt rim, which the
/// handle doesn't pass, as Arc's (SpaceColorWheel.padSaturation, #754); a drag keeps
/// the colour's brightness (0.95 on an empty pad). A second and third colour sit where the pad's
/// wheel puts them, 40° either side or across the wheel (SpaceColorWheel, #632); dragging any handle
/// turns the set. + is off on a grey, as Arc's is (#455).
private struct ColorPad: View {
    @Environment(\.editorInk) private var ink
    @Binding var pad: PadState
    @State private var hoveredKnob: Int?
    @State private var draggingKnob: Int?
    /// The press began on a knob and the pointer hasn't moved off it yet: the colours stay (#1330).
    @State private var pressedOnKnob = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ink.opacity(0.04))
                Canvas { ctx, s in
                    var p = Path()
                    for x in stride(from: 4.0, to: s.width, by: 4) {
                        for y in stride(from: 4.0, to: s.height, by: 4) { p.addEllipse(in: CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1)) }
                    }
                    ctx.fill(p, with: .color(ink.opacity(0.12)))
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                if pad.key.isEmpty {
                    Text(L10n.tr("Tap to pick a color for this space"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.85))
                        .allowsHitTesting(false)
                }
                let knobs = Self.points(pad, centre: centre)
                ForEach(Array(pad.key.prefix(3).enumerated()), id: \.offset) { i, hex in
                    let main = i == 0
                    Circle()
                        .fill(Color(hex: hex))
                        .overlay(Circle().strokeBorder(.white, lineWidth: main ? 4.5 : 2.5))
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                        .frame(width: main ? 44 : 27, height: main ? 44 : 27)
                        // Arc's PadWheel knobs: the pointer on any one grows them all, a held one shrinks (#1220).
                        .scaleEffect(SpaceStyleControls.knobScale(i, hovered: hoveredKnob, dragging: draggingKnob))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hoveredKnob != nil)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: draggingKnob == i)
                        .onHover { inside in
                            if inside { hoveredKnob = i } else if hoveredKnob == i { hoveredKnob = nil }
                        }
                        // Arc: an open hand over a knob, a closed one while dragging it.
                        .editorPointer(draggingKnob == i ? .grabbing : .grab)
                        .position(knobs[min(i, knobs.count - 1)])
                }
                // A scenario puts the pointer on a knob or takes it off (cra://debug?themeEditor=hoverKnob:<n>, -1 for none).
                Color.clear.allowsHitTesting(false)
                    .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
                        guard let k = note.userInfo?["hoverKnob"] as? Double else { return }
                        hoveredKnob = k < 0 ? nil : Int(k)
                        let scales = pad.key.prefix(3).indices.map {
                            String(format: "%.2f", Double(SpaceStyleControls.knobScale($0, hovered: hoveredKnob, dragging: draggingKnob)))
                        }
                        CraLog.note("theme editor hover knob \(hoveredKnob.map(String.init) ?? "none"): scales=\(scales.joined(separator: ","))")
                    }
                VStack {
                    AppearanceToggles(appearance: $pad.appearance).padding(.top, 24)
                    Spacer()
                    HStack(spacing: 16) {
                        // − takes the last colour too: an empty pad is Arc's colourless theme (#300).
                        padButton("minus", label: L10n.tr("Remove a color"), enabled: SpaceColorWheel.canRemove(pad.key.count)) {
                            pad.key = SpaceColorWheel.removing(from: pad.key, wheel: pad.wheel, held: pad.held)
                        }
                        padButton("plus", label: L10n.tr("Add a color"), enabled: SpaceColorWheel.canAdd(pad.key)) { addColor() }
                    }
                    .padding(.bottom, 20)
                }
            }
            .contentShape(Rectangle())
            // One drag for the whole pad (#754): a press takes the knob under it, else the main colour
            // comes to the press, as Arc's does, and that knob follows the drag. Each knob had a drag of
            // its own over the pad's, and a knob just placed often didn't move.
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if draggingKnob == nil { pressedOnKnob = knob(at: g.startLocation, centre: centre) != nil }
                    let i = draggingKnob ?? grabbed(at: g.startLocation, centre: centre)
                    // SwiftUI re-reads pointer styles on moves, not drags: hold the closed hand.
                    if #available(macOS 15, *) { NSCursor.closedHand.set() }
                    draggingKnob = i
                    // A press on a knob takes it; the colours move once the pointer does (#1330).
                    guard SpaceColorWheel.pressMoves(onKnob: pressedOnKnob, from: g.startLocation, to: g.location) else { return }
                    pressedOnKnob = false
                    place(handle: i, at: g.location, centre: centre)
                }
                .onEnded { g in
                    // Where the dragged knob is drawn against where the pointer let go, for a scenario's
                    // real drag (#1196): the knob was drawn from the saved hex and stopped short of the
                    // pointer in the pad's middle.
                    if let i = draggingKnob {
                        let knobs = Self.points(pad, centre: centre)
                        if knobs.indices.contains(i) {
                            let off = hypot(knobs[i].x - g.location.x, knobs[i].y - g.location.y)
                            let reach = hypot(g.location.x - centre.x, g.location.y - centre.y)
                            CraLog.note(String(format: "theme editor drag: let go %.0f pt from the centre, knob %.0f pt from the pointer", reach, off))
                        }
                    }
                    draggingKnob = nil
                })
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SpaceStyleTick.padFrame = $0 }
            .onDisappear { SpaceStyleTick.padFrame = nil }
        }
    }

    /// The knob a press at `p` takes: SpaceColorWheel.grabbedKnob over the knobs as drawn, main 44 pt, others 27 pt.
    private func grabbed(at p: CGPoint, centre: CGPoint) -> Int {
        SpaceColorWheel.grabbedKnob(at: p, knobs: drawnKnobs(centre: centre))
    }

    /// The knob under a press at `p`, nil on the empty pad.
    private func knob(at p: CGPoint, centre: CGPoint) -> Int? {
        SpaceColorWheel.knobUnder(p, knobs: drawnKnobs(centre: centre))
    }

    private func drawnKnobs(centre: CGPoint) -> [(centre: CGPoint, radius: CGFloat)] {
        Self.points(pad, centre: centre).enumerated().map { i, point in (centre: point, radius: CGFloat(i == 0 ? 22 : 13.5)) }
    }

    private func padButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(SpaceStyleButtonStyle(opacity: enabled ? 0.55 : 0.18, enabled: enabled))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Handle `i` goes under the pointer; the others keep their place around it, and every colour
    /// keeps the first one's brightness (SpaceColorWheel.placed, #455).
    private func place(handle i: Int, at p: CGPoint, centre c: CGPoint) {
        let dx = p.x - c.x, dy = p.y - c.y
        let angle = Double(atan2(dy, dx) * 180 / .pi)
        let sat = SpaceColorWheel.padSaturation(distance: Double(hypot(dx, dy)))
        (pad.key, pad.held) = SpaceColorWheel.dragged(pad.key, handle: i, hue: angle, saturation: sat, wheel: pad.wheel, held: pad.held)
    }

    private func addColor() { (pad.key, pad.wheel) = SpaceColorWheel.adding(to: pad.key, wheel: pad.wheel, held: pad.held) }

    /// The knobs' centres: where the pointer left the colours, else where their hex puts them
    /// (SpaceColorWheel.knobs, #1196).
    static func points(_ pad: PadState, centre c: CGPoint) -> [CGPoint] {
        SpaceColorWheel.knobs(pad.key, wheel: pad.wheel, held: pad.held).map { k in
            let a = k.hue * .pi / 180, r = k.distance
            return CGPoint(x: c.x + CGFloat(r * cos(a)), y: c.y + CGFloat(r * sin(a)))
        }
    }
}

/// Auto (sparkles), Light (sun) and Dark (moon) over the pad; the chosen one on a 32 pt tile.
/// Under the pointer, as in Arc (#1220), a toggle gets the chosen one's tile and its glyph grows; its ink stays.
/// The chosen glyph moves on its own as Arc's does (AppearanceGlyph).
private struct AppearanceToggles: View {
    @Environment(\.editorInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var appearance: String
    @State private var hovered: String?

    private static let toggles = [("auto", "sparkles"), ("light", "sun.max.fill"), ("dark", "moon.stars.fill")]

    var body: some View {
        HStack(spacing: 7.5) {
            ForEach(Self.toggles, id: \.0) { toggle($0.0, symbol: $0.1) }
        }
        // A scenario puts the pointer on one (cra://debug?themeEditor=hoverToggle:light, none to take it off).
        .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
            // themeEditor=glyphs: which glyph moves, and how (#1220).
            if note.userInfo?["glyphs"] != nil {
                let moving = !(ReduceMotion.forced ?? reduceMotion)
                let shown = Self.toggles.map { value, _ in
                    "\(value)=\(appearance == value && moving ? AppearanceGlyph.motion(value) : "still")"
                }
                CraLog.note("theme editor glyphs: \(shown.joined(separator: " "))")
                return
            }
            guard let v = note.userInfo?["hoverToggle"] as? String else { return }
            hovered = v == "none" ? nil : v
            let shown = Self.toggles.map { value, _ in
                let chosen = appearance == value, hot = hovered == value
                return "\(value)=\(SpaceStyleControls.toggleTileShown(chosen: chosen, hovered: hot) ? "tile" : "-")/"
                    + String(format: "%.2f", Double(SpaceStyleControls.toggleGlyphScale(chosen: chosen, hovered: hot)))
            }
            CraLog.note("theme editor hover \(v): \(shown.joined(separator: " "))")
        }
    }

    private func toggle(_ value: String, symbol: String) -> some View {
        let chosen = appearance == value, hot = hovered == value
        return Button { appearance = value } label: {
            AppearanceGlyph(value: value, symbol: symbol, moving: chosen && !(ReduceMotion.forced ?? reduceMotion))
                .scaleEffect(SpaceStyleControls.toggleGlyphScale(chosen: chosen, hovered: hot))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ink.opacity(SpaceStyleControls.toggleTileShown(chosen: chosen, hovered: hot) ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        // The ink doesn't brighten under the pointer here (Arc keeps it); the tile and the glyph's size say it.
        .buttonStyle(SpaceStyleButtonStyle(opacity: chosen ? 0.8 : 0.55, enabled: false))
        .onHover { inside in
            if inside { hovered = value } else if hovered == value { hovered = nil }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hot)
    }
}

/// One appearance toggle's glyph. While it is the chosen one it moves as Arc's does (AppearanceGlyphMotion, #1220):
/// Auto's sparkles and the moon's stars shrink and spring back in turn every 1.5 s, the sun turns. Each star is the
/// symbol masked to the diamond through its four tips, scaled about its centre; the rest (the moon) is the symbol with
/// those diamonds cut out. Auto's symbol is drawn flipped, as Arc's sparkles face.
private struct AppearanceGlyph: View {
    let value: String
    let symbol: String
    let moving: Bool
    @State private var since = Date()

    /// What a moving glyph does, for the readout.
    static func motion(_ value: String) -> String {
        value == "light" ? "turning" : AppearanceGlyphMotion.stars(value).isEmpty ? "still" : "twinkling"
    }

    var body: some View {
        TimelineView(.animation(paused: !moving)) { context in
            glyph(moving ? context.date.timeIntervalSince(since) : 0)
        }
        .onChange(of: moving) { _, now in if now { since = Date() } }
    }

    private var image: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .scaleEffect(x: AppearanceGlyphMotion.mirrored(value) ? -1 : 1, y: 1)
    }

    @ViewBuilder private func glyph(_ t: Double) -> some View {
        let stars = AppearanceGlyphMotion.stars(value)
        if stars.isEmpty {
            image.rotationEffect(.degrees(value == "light" ? AppearanceGlyphMotion.sunAngle(at: t) : 0))
        } else {
            ZStack {
                image.mask(StarDiamonds(stars: stars, cutOut: true).fill(style: FillStyle(eoFill: true)))
                ForEach(stars.indices, id: \.self) { i in
                    image.mask(StarDiamonds(stars: [stars[i]], cutOut: false))
                        .scaleEffect(AppearanceGlyphMotion.scale(stars[i], at: t),
                                     anchor: UnitPoint(x: stars[i].centreX, y: stars[i].centreY))
                }
            }
        }
    }
}

/// The diamonds through stars' tips (a little larger, for their soft edges), or the whole rect with them cut out.
private struct StarDiamonds: Shape {
    let stars: [AppearanceGlyphMotion.Star]
    let cutOut: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if cutOut { path.addRect(rect) }
        for s in stars {
            let cx = rect.minX + s.centreX * rect.width, cy = rect.minY + s.centreY * rect.height
            let hx = s.halfWidth * rect.width * 1.1, hy = s.halfHeight * rect.height * 1.1
            path.addLines([CGPoint(x: cx, y: cy - hy), CGPoint(x: cx + hx, y: cy), CGPoint(x: cx, y: cy + hy),
                           CGPoint(x: cx - hx, y: cy)])
            path.closeSubpath()
        }
        return path
    }
}

/// The intensity: a wave over a 15 pt track with a white thumb. As in Arc both grow with the value
/// (SpaceStyleControls): the wave from a flat line to its full height, the thumb from 11.5 × 40.5 to
/// 25.5 × 53 pt, a tenth larger under the pointer or held. The wave is bright up to the thumb and
/// faint after it, and the value ticks as it crosses each tenth.
private struct WaveSlider: View {
    @Environment(\.editorInk) private var ink
    @Binding var value: Double
    /// Off with no colour on the pad, as Arc has it: the whole wave one light tone, nothing lit, no thumb, no drag
    /// (SpaceStyleControls.disabledLook, #1214).
    var enabled = true
    @State private var hovered = false
    @State private var dragging = false

    private var off: SpaceStyleControls.DisabledLook { SpaceStyleControls.disabledLook(lightCard: ink == .black) }

    /// What `cra://debug?themeEditor=look` reads: the wave one tone or lit up to the thumb (#1214).
    private var look: String {
        enabled ? "wave lit to the thumb" : String(format: "wave one tone %.2f on track %.2f", off.wave, off.track)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let inset = SpaceStyleControls.trackInset
            let x = inset + (w - 2 * inset) * CGFloat(value)
            let wave = Path { p in
                let amp = SpaceStyleControls.waveAmplitude(value: value)
                for px in stride(from: inset, through: w - inset, by: 1) {
                    let y = h / 2 - amp * sin((px - inset) / (w - 2 * inset) * CGFloat.pi * 14)
                    px == inset ? p.move(to: CGPoint(x: px, y: y)) : p.addLine(to: CGPoint(x: px, y: y))
                }
            }
            let style = StrokeStyle(lineWidth: SpaceStyleControls.waveLine, lineCap: .round, lineJoin: .round)
            let thumb = SpaceStyleControls.thumbSize(value: value, held: hovered || dragging)
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(enabled ? 0.1 : off.track)).frame(height: 15)
                if enabled {
                    wave.stroke(ink.opacity(ink == .black ? 0.12 : 0.25), style: style)
                    // Arc's light card draws the lit wave at about half black (130 on 237), its dark one brighter.
                    wave.stroke(ink.opacity(ink == .black ? 0.36 : 0.75), style: style).mask(Rectangle().frame(width: x).frame(maxWidth: .infinity, alignment: .leading))
                } else {
                    wave.stroke(ink.opacity(off.wave), style: style)
                }
                if enabled {
                    Capsule().fill(.white).frame(width: thumb.width, height: thumb.height).position(x: x, y: h / 2)
                        .animation(.spring(response: SpaceStyleControls.heldSpring.response, dampingFraction: SpaceStyleControls.heldSpring.damping),
                                   value: hovered || dragging)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard enabled else { return }
                    dragging = true
                    value = min(max((g.location.x - inset) / (w - 2 * inset), 0), 1)
                }
                .onEnded { _ in dragging = false })
            // Last, over the content shape and the drag: before them, the shape made the slider take a drag again (#1214).
            .allowsHitTesting(enabled)
        }
        .onChange(of: value) { old, new in
            if SpaceStyleControls.ticks(from: old, to: new, step: SpaceStyleControls.intensityStep) { SpaceStyleTick.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
            if note.userInfo?["look"] != nil { CraLog.note("theme editor slider: \(look)") }
        }
    }
}

/// Arc's tick for the slider and the dial: a generic haptic, now.
@MainActor
enum SpaceStyleTick {
    /// How many have played, for a scenario, and the note a scenario moves a control with.
    static var count = 0
    /// Swatches, + and − a scenario has pressed, numbering its "theme editor pad" lines.
    static var padPresses = 0
    /// The open pad's frame in its window (SwiftUI's global space, top-left), where scenario.sh's
    /// `drag theme-pad` aims a real drag (cra://debug?themePadPoint=<dx>,<dy>, #1196).
    static var padFrame: CGRect?
    /// The slider's and the dial's frames the same way, where `drag theme-slider` and `drag theme-dial` aim (#1214).
    static var sliderFrame: CGRect?
    static var dialFrame: CGRect?
    static let debugSet = Notification.Name("CraDebugThemeEditorSet")
    /// Whether the slider and the dial are on and the intensity and grain of the theme the editor shows, for
    /// "theme editor <control> <v>: … controls=on|off intensity=… noise=…" (#1214).
    static var controlsOn = true
    static var shownIntensity = 0.0
    static var shownNoise = 0.0

    static func shown(_ theme: SpaceTheme, controls: Bool) {
        controlsOn = controls
        shownIntensity = theme.intensity
        shownNoise = theme.noise
    }

    static func play() {
        count += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
}

/// The grain: a dark disc showing it, a ring of dots lit from twelve o'clock round to a white knob;
/// turning the knob sets the value in 20 steps, with a tick at each.
private struct GrainDial: View {
    @Environment(\.editorInk) private var ink
    @Binding var value: Double
    /// Arc's dial centre: it shows the texture, and a click on it goes on to the next one, then off (#1293, #2206).
    @Binding var texture: ThemeOverlay
    /// Off with no colour on the pad, as Arc has it: an empty ring, every dot one light tone, no knob, no turn
    /// (SpaceStyleControls.disabledLook, #1214).
    var enabled = true
    private let count = SpaceStyleControls.dialSteps
    private let radius: CGFloat = 32

    private var off: SpaceStyleControls.DisabledLook { SpaceStyleControls.disabledLook(lightCard: ink == .black) }

    /// What `cra://debug?themeEditor=look` reads: an empty ring or the grain with its dots lit to the knob (#1214).
    /// At no grain, Arc's own empty ring with every dot unlit, the knob still on it (#1304).
    private var look: String {
        guard enabled else { return String(format: "empty ring %.2f, dots one tone %.2f", off.ring, off.dots) }
        return centre == .grain ? "grain disc, dots lit to the knob"
            : String(format: "no grain: empty ring %.2f, dots one tone %.2f, knob", SpaceStyleControls.emptyRingTone, SpaceStyleControls.unlitDotTone)
    }

    private var centre: SpaceStyleControls.DialCentre { SpaceStyleControls.dialCentre(noise: value) }

    private func dotTone(_ i: Int) -> Double {
        guard enabled else { return off.dots }
        return SpaceStyleControls.dotLit(i, of: count, noise: value) ? SpaceStyleControls.litDotTone : SpaceStyleControls.unlitDotTone
    }

    /// Inside the dial's 41 pt centre.
    static func onCentre(_ p: CGPoint, _ c: CGPoint) -> Bool { hypot(p.x - c.x, p.y - c.y) <= 20.5 }

    var body: some View {
        GeometryReader { geo in
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let knob = value * 2 * .pi - .pi / 2
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    let a = Double(i) / Double(count) * 2 * .pi - .pi / 2
                    Circle()
                        .fill(ink.opacity(dotTone(i)))
                        .frame(width: 5, height: 5)
                        .position(x: c.x + radius * cos(a), y: c.y + radius * sin(a))
                }
                if enabled, centre == .grain {
                    Circle().fill(.black.opacity(0.12)).overlay(NoiseDisc(amount: value, texture: texture)).clipShape(Circle())
                        .overlay(Circle().strokeBorder(ink.opacity(0.12), lineWidth: 1))
                        .frame(width: 41, height: 41)
                } else if enabled {
                    // Still the centre a click goes to the next texture on: the ring keeps its hit area.
                    Circle().strokeBorder(ink.opacity(SpaceStyleControls.emptyRingTone), lineWidth: 1).frame(width: 41, height: 41)
                } else {
                    Circle().strokeBorder(ink.opacity(off.ring), lineWidth: 1).frame(width: 41, height: 41)
                }
                if enabled {
                    Capsule().fill(.white).frame(width: 8, height: 16)
                        .rotationEffect(.radians(knob + .pi / 2))
                        .position(x: c.x + radius * cos(knob), y: c.y + radius * sin(knob))
                }
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                // A press on the centre is a click on it, not a turn (#1293).
                guard enabled, !Self.onCentre(g.startLocation, c) else { return }
                var a = atan2(g.location.y - c.y, g.location.x - c.x) + .pi / 2
                if a < 0 { a += 2 * .pi }
                // Arc's 20 fixed steps, the knob on the nearer dot (#2206).
                let stepped = SpaceStyleControls.dialValue(turn: a / (2 * .pi))
                if stepped != value { value = stepped }
            }.onEnded { g in
                guard enabled, Self.onCentre(g.startLocation, c), Self.onCentre(g.location, c) else { return }
                // The next texture, no grain after the last, 80 % from none, as Arc's does (#2206). A click that
                // moves the knob ticks through onChange below; one that only changes the texture ticks here.
                let before = value
                (value, texture) = SpaceStyleControls.dialClick(noise: value, texture: texture)
                if value == before { SpaceStyleTick.play() }
            })
            // Last, as on the slider: before the shape and the drag it let the dial turn (#1214).
            .allowsHitTesting(enabled)
        }
        // Arc's dial ticks once at each of its 20 steps (#2206).
        .onChange(of: value) { old, new in
            if SpaceStyleControls.ticks(from: old, to: new, step: SpaceStyleControls.grainStep) { SpaceStyleTick.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SpaceStyleTick.debugSet)) { note in
            if note.userInfo?["look"] != nil { CraLog.note("theme editor dial: \(look)") }
        }
    }
}

/// The dial's face: the theme's texture at the chosen strength.
private struct NoiseDisc: View {
    let amount: Double
    var texture: ThemeOverlay = .grain
    var body: some View {
        Rectangle().fill(ImagePaint(image: Image(nsImage: NoiseTexture.knob(texture)), scale: NoiseTexture.knobScale(texture))).opacity(0.15 + 0.6 * amount)
    }
}

/// Arc's ColorPillButtonStyle for the preset swatches: a circle grows a little under the pointer and
/// shrinks while pressed, both eased; scaled, never resized, so the row keeps its 29.5 pt pitch.
/// The pad's knobs use the same scales (GitHub #189).
struct ColorPillButtonStyle: ButtonStyle {
    static let hovered: CGFloat = 1.08
    static let pressed: CGFloat = 0.92
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? Self.pressed : isHovered ? Self.hovered : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

/// One page of swatches wide: those sliding in or out fade beside the arrows, as Arc's do (#2320). It reaches a little
/// past the row, so a hovered swatch's 1.08 scale isn't cut.
private struct SwatchRowEnds: ViewModifier {
    func body(content: Content) -> some View {
        let fade = SpaceColorPresets.edgeFade
        content.mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: fade.width)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: fade.width)
            }
            .padding(.horizontal, -fade.outside)
            .padding(.vertical, -3)
        }
    }

    /// A white strip through the same mask, drawn as the row is: its opacity at a few points from each end.
    @MainActor static func debugRead() -> String {
        let width = SpaceColorPresets.rowWidth, margin = 10.0
        let strip = Color.white.frame(width: width + 2 * margin, height: 24).padding(.horizontal, -margin)
            .frame(width: width).modifier(SwatchRowEnds()).padding(.horizontal, margin)
        guard let image = ImageRenderer(content: strip).cgImage else { return "not drawn" }
        let bitmap = NSBitmapImageRep(cgImage: image)
        func shown(_ x: Double) -> String {
            String(format: "%.2f", bitmap.colorAt(x: Int(x + margin), y: bitmap.pixelsHigh / 2)?.alphaComponent ?? -1)
        }
        let at = [-8.0, -2, 0, 4, 130]
        return "left=\(at.map { shown($0) }.joined(separator: ",")) right=\(at.map { shown(width - 1 - $0) }.joined(separator: ","))"
    }
}

/// Arc's SpaceStyleButtonStyle (paging arrows, − / +, Auto / Light / Dark): white at `opacity`,
/// brighter under the pointer while it can be pressed.
struct SpaceStyleButtonStyle: ButtonStyle {
    var opacity: Double
    var enabled = true
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.editorInk) private var ink

    func makeBody(configuration: Configuration) -> some View {
        let hot = enabled && isHovered
        return configuration.label
            .foregroundStyle(ink.opacity(hot ? min(1, opacity + 0.3) : opacity))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hot)
            .onHover { isHovered = $0 }
    }
}

/// The pointer Arc shows over the editor: a pointing hand on a paging arrow, an open hand over a
/// pad knob and a closed one while dragging it. SwiftUI's pointer styles (macOS 15 and later; on 14
/// the arrow stays).
enum EditorPointer { case link, grab, grabbing }

extension View {
    @ViewBuilder func editorPointer(_ pointer: EditorPointer?) -> some View {
        if #available(macOS 15, *), let pointer {
            switch pointer {
            case .link: self.pointerStyle(.link)
            case .grab: self.pointerStyle(.grabIdle)
            case .grabbing: self.pointerStyle(.grabActive)
            }
        } else {
            self
        }
    }
}

/// The editor controls' ink: white on Arc's dark card, black on its light one (#455).
private struct EditorInkKey: EnvironmentKey { static let defaultValue = Color.white }

extension EnvironmentValues {
    var editorInk: Color {
        get { self[EditorInkKey.self] }
        set { self[EditorInkKey.self] = newValue }
    }
}
