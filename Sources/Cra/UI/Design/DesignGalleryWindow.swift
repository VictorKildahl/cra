import AppKit
import SwiftUI

/// cra://design: CraCore's Design vocabulary drawn in a window of its own (docs/design-system.md). Every token is drawn
/// by its role on Arc's light and dark dialog grounds side by side, with its value and where it was measured, and the
/// roles the audit found drawn differently sit beside each other under "As drawn today". It draws from the tokens and
/// the shared components themselves, so it can't drift from the app.
@MainActor
final class DesignGalleryWindow {
    static let shared = DesignGalleryWindow()
    private(set) var window: NSWindow?

    /// The sections, top to bottom (`cra://debug?designGallery=` reads them).
    static let sections = ["Corners", "Inks", "Motion", "Shadows", "Type", "Components", "As drawn today"]

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let size = NSSize(width: 1120, height: 860)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Design"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 760, height: 480)
        w.contentView = NSHostingView(rootView: DesignGalleryView())
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        CraLog.note("design gallery: shown")
    }

    /// The whole gallery, unscrolled, drawn at 2x into a PNG at `url` without a window on screen: what its pictures in a
    /// PR or the docs are made from. Drawn on the main thread, encoded and written off it; `done` gets the picture's
    /// size in points, nil when it couldn't be written.
    static func renderPNG(to url: URL, width: CGFloat = 1120, done: @escaping @MainActor (NSSize?, _ filled: Bool) -> Void) {
        // The width is the view's own: fittingSize asks without one, and the grids would answer for another.
        let host = NSHostingView(rootView: DesignGalleryView(scrolls: false).frame(width: width).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 100)
        let size = NSSize(width: width, height: host.fittingSize.height.rounded(.up))
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return done(nil, false) }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        // A height measured wrong leaves the content centred with bare, clear strips above and below it.
        let filled = [0, rep.pixelsHigh - 1].allSatisfy { (rep.colorAt(x: 0, y: $0)?.alphaComponent ?? 0) > 0.99 }
        nonisolated(unsafe) let drawn = rep  // drawn to no more: only the encoder reads it from here
        DispatchQueue.global(qos: .userInitiated).async {
            let written = drawn.representation(using: .png, properties: [:]).map { (try? $0.write(to: url)) != nil } ?? false
            DispatchQueue.main.async { done(written ? size : nil, filled) }
        }
    }

    /// "visible=1 sections=Corners,Inks,… radii=12 inks=6 today=5": what a scenario checks.
    var readout: String {
        let visible = window?.isVisible == true ? 1 : 0
        return "visible=\(visible) sections=\(Self.sections.joined(separator: ",").replacingOccurrences(of: " ", with: "_")) "
            + "radii=\(DesignGallery.radii.count) inks=\(DesignGallery.inks.count) durations=\(DesignGallery.durations.count) "
            + "type=\(DesignGallery.typeSizes.count) shadows=\(DesignGallery.shadows.count) today=\(DesignGallery.glyphHoversToday.count)"
    }
}

private extension Design.Ink.Fill {
    var color: Color { Color(white: white, opacity: alpha) }
}

/// The two grounds every sample is drawn on: Arc's dialog card, light and dark.
private enum Ground: CaseIterable, Identifiable {
    case light, dark
    var id: Self { self }
    var palette: DialogPalette { self == .light ? .light : .dark }
    var isLight: Bool { self == .light }
    var fill: Color { Color(palette.card) }
    var ink: Color { Color(palette.title) }
    var name: String { isLight ? "Light" : "Dark" }
}

private struct DesignGalleryView: View {
    /// In the window it scrolls; drawn into a picture (renderPNG) it is laid out whole.
    var scrolls = true

    var body: some View {
        if scrolls {
            ScrollView { content }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 36) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Cra design system").font(.system(size: Design.TypeSize.dialogTitle, weight: .semibold))
                Text("Each role's value, written down once in CraCore's Design, with the Arc it was measured on or 'not measured'. "
                     + "New views take them from there: scripts/lint.py fails a new number written in a view. docs/design-system.md")
                    .font(.system(size: Design.TypeSize.body)).foregroundStyle(.secondary)
            }
            GallerySection("Corners", note: "Continuous corners, smallest first. A shape inside another is concentric: outer − inset.") {
                Grounds { ground in
                    SampleGrid {
                        ForEach(DesignGallery.radii, id: \.role) { e in
                            Sample(role: e.role, value: "\(points(e.value)) pt", arc: e.arc, source: e.source, ground: ground) {
                                RoundedRectangle(cornerRadius: e.value, style: .continuous)
                                    .fill(Design.Ink.rowHover(light: ground.isLight).color)
                                    .overlay(RoundedRectangle(cornerRadius: e.value, style: .continuous)
                                        .strokeBorder(Design.Ink.separator(light: ground.isLight).color))
                                    .frame(width: 96, height: 60)
                            }
                        }
                        Sample(role: "Concentric", value: "\(points(Design.Radius.popover)) → 3 → "
                               + "\(points(Design.Radius.concentric(outer: Design.Radius.popover, inset: 3))) pt",
                               arc: nil, tagged: false, source: "Design.Radius.concentric", ground: ground) {
                            Concentric(outer: Design.Radius.popover, inset: 3, ground: ground)
                        }
                    }
                }
            }
            GallerySection("Inks", note: "Grey fills and text as white or black at an opacity, on either ground.") {
                Grounds { ground in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(DesignGallery.inks, id: \.role) { pair in
                            InkRow(pair: pair, ground: ground)
                        }
                    }
                }
            }
            GallerySection("Motion", note: "Point at a tile to see its hover fade; press it to see the press. "
                           + (ReduceMotion.isOn ? "Reduce motion is on: what moves doesn't." : "Reduce motion is off.")) {
                Grounds { ground in
                    SampleGrid {
                        ForEach(DesignGallery.durations, id: \.role) { e in
                            Sample(role: e.role, value: "\(Int((e.value * 1000).rounded())) ms", arc: e.arc, source: e.source, ground: ground) {
                                HoverTile(duration: e.value, ground: ground)
                            }
                        }
                    }
                }
            }
            GallerySection("Shadows", note: "Elevations, lowest first: opacity, blur, drop.") {
                Grounds { ground in
                    SampleGrid {
                        ForEach(DesignGallery.shadows, id: \.role) { e in
                            Sample(role: e.role, value: "\(Int(e.value.opacity * 100)) % · \(points(e.value.radius)) · \(points(-e.value.y))",
                                   arc: e.arc, source: e.source, ground: ground) {
                                ShadowTile(shadow: e.value, ground: ground)
                            }
                        }
                    }
                }
            }
            GallerySection("Type", note: "System font sizes by role.") {
                Grounds { ground in
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(DesignGallery.typeSizes, id: \.role) { e in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("\(points(e.value)) pt").font(.system(size: Design.TypeSize.caption).monospacedDigit())
                                    .foregroundStyle(Design.Ink.text(.tertiary, light: ground.isLight).color)
                                    .frame(width: 44, alignment: .trailing)
                                Text(e.role).font(.system(size: e.value)).foregroundStyle(ground.ink)
                            }
                        }
                    }
                }
            }
            GallerySection("Components", note: "The shared components themselves, as dialogs and Settings draw them.") {
                Grounds { ground in
                    ComponentsSample(ground: ground)
                }
            }
            GallerySection("As drawn today", note: "Roles the audit found drawn differently. The first of each is the token; "
                           + "the rest move onto it as they are fixed (docs/design-system.md, Known inconsistencies).") {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Glyph button hover, on each bar").font(.system(size: Design.TypeSize.body, weight: .semibold))
                    Grounds { ground in
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(DesignGallery.glyphHoversToday, id: \.role) { pair in
                                GlyphHoverRow(pair: pair, ground: ground)
                            }
                        }
                    }
                    Text("Card corners").font(.system(size: Design.TypeSize.body, weight: .semibold))
                    Grounds { ground in
                        SampleGrid {
                            ForEach(DesignGallery.cornersToday, id: \.role) { e in
                                Sample(role: e.role, value: "\(points(e.value)) pt", arc: e.arc, source: e.source, ground: ground) {
                                    RoundedRectangle(cornerRadius: e.value, style: .continuous)
                                        .fill(Design.Ink.rowHover(light: ground.isLight).color)
                                        .frame(width: 96, height: 60)
                                }
                            }
                        }
                    }
                    Text("Hover fades outside the sidebar").font(.system(size: Design.TypeSize.body, weight: .semibold))
                    Grounds { ground in
                        SampleGrid {
                            ForEach(DesignGallery.hoverFadesToday, id: \.role) { e in
                                Sample(role: e.role, value: "\(Int((e.value * 1000).rounded())) ms", arc: e.arc, source: e.source, ground: ground) {
                                    HoverTile(duration: e.value, ground: ground)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A value without a trailing ".0": 12, 5.5.
private func points(_ v: CGFloat) -> String {
    v.rounded() == v ? String(Int(v)) : String(format: "%.1f", Double(v))
}

private struct GallerySection<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: Content
    init(_ title: String, note: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: Design.TypeSize.toast, weight: .semibold))
            Text(note).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
            content
        }
    }
}

/// The same content on the light ground and on the dark one, side by side.
private struct Grounds<Content: View>: View {
    @ViewBuilder let content: (Ground) -> Content
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Ground.allCases) { ground in
                VStack(alignment: .leading, spacing: 10) {
                    Text(ground.name).font(.system(size: Design.TypeSize.caption, weight: .medium))
                        .foregroundStyle(Design.Ink.text(.tertiary, light: ground.isLight).color)
                    content(ground)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(ground.fill, in: RoundedRectangle(cornerRadius: Design.Radius.popover, style: .continuous))
                .environment(\.colorScheme, ground.isLight ? .light : .dark)
            }
        }
    }
}

/// Samples in as many columns as fit, each row's tops in line. Not LazyVGrid: that only estimates the height of rows it
/// hasn't laid out, and renderPNG's picture then has bare strips above and below it.
private struct SampleGrid: Layout {
    private static let minimum: CGFloat = 112, gap: CGFloat = 14, rowGap: CGFloat = 18

    /// Each row's height at `width`, and the column's width. As many columns as fit; four when asked without a width.
    private func measure(_ width: CGFloat?, _ subviews: Subviews) -> (width: CGFloat, columns: Int, column: CGFloat, rows: [CGFloat]) {
        let ideal = 4 * Self.minimum + 3 * Self.gap
        let total = width.map { $0.isFinite ? max($0, Self.minimum) : ideal } ?? ideal
        let columns = max(1, Int((total + Self.gap) / (Self.minimum + Self.gap)))
        let column = (total - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)
        let rows = stride(from: 0, to: subviews.count, by: columns).map { first in
            subviews[first..<min(first + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
        }
        return (total, columns, column, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let m = measure(proposal.width, subviews)
        return CGSize(width: m.width, height: m.rows.reduce(0, +) + CGFloat(max(0, m.rows.count - 1)) * Self.rowGap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(bounds.width, subviews)
        var y = bounds.minY
        for (row, height) in m.rows.enumerated() {
            for i in row * m.columns..<min((row + 1) * m.columns, subviews.count) {
                let x = bounds.minX + CGFloat(i - row * m.columns) * (m.column + Self.gap)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: m.column, height: nil))
            }
            y += height + Self.rowGap
        }
    }
}

/// A card with its shadow. Drawn in a Canvas: a view's own shadow comes out upside down in renderPNG's picture.
private struct ShadowTile: View {
    let shadow: Design.Shadow
    let ground: Ground
    private static let room: CGFloat = 16
    var body: some View {
        Canvas { context, size in
            let card = CGRect(origin: .zero, size: size).insetBy(dx: Self.room, dy: Self.room)
            context.addFilter(.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, x: 0, y: -shadow.y))
            context.fill(Path(roundedRect: card, cornerRadius: Design.Radius.hoverCard, style: .continuous), with: .color(ground.fill))
        }
        .frame(width: 96 + 2 * Self.room, height: 60 + 2 * Self.room)
        .padding(-Self.room)
        .padding(.bottom, 10)
    }
}

/// Where a value comes from: the Arc it was measured on, or that nobody has.
private func provenance(_ arc: String?) -> String { arc ?? "not measured" }

/// A type's name with places to break it, so it wraps between words: LinkSummary-CardLayout, Design.-Radius.
private func breakable(_ name: String) -> String {
    name.reduce(into: "") { out, c in
        if c.isUppercase, out.last?.isLowercase == true { out += "\u{200B}" }
        out.append(c)
        if c == "." { out += "\u{200B}" }
    }
}

/// A drawing with its role, value, Arc and source under it.
private struct Sample<Drawing: View>: View {
    let role: String
    let value: String
    let arc: String?
    /// Whether to say if it's measured: a rule (concentric corners) has nothing to measure.
    var tagged = true
    let source: String
    let ground: Ground
    @ViewBuilder let drawing: Drawing
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            drawing
            Text(role).font(.system(size: Design.TypeSize.caption, weight: .medium)).foregroundStyle(ground.ink)
            Text(value).font(.system(size: Design.TypeSize.caption).monospacedDigit())
                .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color)
            if tagged {
                Text(provenance(arc)).font(.system(size: Design.TypeSize.badge))
                    .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color)
            }
            Text(breakable(source)).font(.system(size: Design.TypeSize.badge))
                .foregroundStyle(Design.Ink.text(.tertiary, light: ground.isLight).color)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 112, alignment: .leading)
    }
}

/// An outer shape with one inset inside it, its corner concentric.
private struct Concentric: View {
    let outer: CGFloat
    let inset: CGFloat
    let ground: Ground
    var body: some View {
        RoundedRectangle(cornerRadius: outer, style: .continuous)
            .strokeBorder(Design.Ink.separator(light: ground.isLight).color)
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.concentric(outer: outer, inset: inset), style: .continuous)
                .fill(Design.Ink.rowHover(light: ground.isLight).color)
                .padding(inset))
            .frame(width: 96, height: 60)
    }
}

/// An ink role: its swatch (or its text, for a text ink) and its opacity.
private struct InkRow: View {
    let pair: DesignGallery.InkPair
    let ground: Ground
    var body: some View {
        let fill = pair.fill(light: ground.isLight)
        HStack(spacing: 12) {
            if pair.role.hasPrefix("Text") {
                Text("Aa").font(.system(size: Design.TypeSize.rowTitle, weight: .medium)).foregroundStyle(fill.color)
                    .frame(width: 56, height: 24, alignment: .leading)
            } else {
                RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous).fill(fill.color).frame(width: 56, height: 24)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(pair.role).font(.system(size: Design.TypeSize.caption, weight: .medium)).foregroundStyle(ground.ink)
                Text("\(fill.white == 1 ? "white" : "black") \(percent(fill.alpha)) · \(provenance(pair.arc(light: ground.isLight))) · \(pair.source)")
                    .font(.system(size: Design.TypeSize.badge))
                    .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color)
            }
        }
    }
}

private func percent(_ alpha: Double) -> String { String(format: "%g %%", (alpha * 1000).rounded() / 10) }

/// A tile that fades in the glyph hover under the pointer over `duration`, and presses down as a sidebar button does.
private struct HoverTile: View {
    let duration: Double
    let ground: Ground
    @State private var hot = false
    @State private var pressed = false
    var body: some View {
        RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous)
            .fill(Design.Ink.glyphHover(light: ground.isLight).color.opacity(hot ? 1 : 0))
            .overlay(Image(systemName: "arrow.clockwise").font(.system(size: Design.TypeSize.toast, weight: .medium))
                .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color))
            .overlay(RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous)
                .strokeBorder(Design.Ink.separator(light: ground.isLight).color))
            .frame(width: 96, height: 60)
            .scaleEffect(pressed ? SidebarButtonPress.fillScale : 1)
            .animation(.easeOut(duration: duration), value: hot)
            .animation(.easeOut(duration: Design.Motion.moving(Design.Motion.press, reduceMotion: ReduceMotion.isOn)), value: pressed)
            .onHover { hot = $0 }
            .onLongPressGesture(minimumDuration: .infinity, pressing: { pressed = $0 }, perform: {})
    }
}

/// A bar's glyph button with its hover shown, on the ground the bar would have.
private struct GlyphHoverRow: View {
    let pair: DesignGallery.InkPair
    let ground: Ground
    var body: some View {
        let fill = pair.fill(light: ground.isLight)
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: Design.Radius.glyphButton, style: .continuous)
                .fill(fill.color)
                .overlay(Image(systemName: "arrow.clockwise").font(.system(size: Design.TypeSize.body, weight: .medium))
                    .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(pair.role).font(.system(size: Design.TypeSize.caption, weight: .medium)).foregroundStyle(ground.ink)
                Text("\(fill.white == 1 ? "white" : "black") \(percent(fill.alpha)) · \(provenance(pair.arc(light: ground.isLight))) · \(pair.source)")
                    .font(.system(size: Design.TypeSize.badge))
                    .foregroundStyle(Design.Ink.text(.secondary, light: ground.isLight).color)
            }
        }
    }
}

/// Dialog buttons on a dialog card and a Settings card with a switch: the shared components, unchanged.
private struct ComponentsSample: View {
    let ground: Ground
    @State private var on = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                DialogButton(title: "Cancel", key: "ESC", enabled: true, style: .secondary) {}
                DialogButton(title: "Save", key: "↩", enabled: true, style: .primary) {}
                DialogButton(title: "Delete", key: "", enabled: true, style: .destructive) {}
            }
            .padding(14)
            .modifier(DialogSurface())
            .environment(\.dialogPalette, ground.palette)
            SettingsCard {
                SettingsToggleRow("A setting", detail: "What it does, in one short line.", isOn: $on)
                SettingsCardDivider()
                SettingsToggleRow("Another setting", detail: "Off and greyed while it can't apply.", isOn: .constant(false), enabled: false)
            }
            .frame(maxWidth: 420)
        }
    }
}
