import AppKit
import SwiftUI

/// Settings' first tab, laid out as Arc 1.172.2's Account tab (Victor, 12 Nov 2026): the default-browser banner over
/// the window, the member card on the left with Share, Save and Copy under it, and on the right the cards: Sync where
/// Arc has the account and Sync Sidebar, then "Share Cra with a Friend" where Arc has "Gift Arc to a Friend".
struct SyncPane: View {
    @Bindable var nav: SettingsNavigation
    let actions: SettingsActions
    private let system = SystemIntegration.shared

    var body: some View {
        SettingsScrollView {
            VStack(spacing: 0) {
                if !system.isDefaultBrowser {
                    DefaultBrowserBanner(prompting: system.isPromptingDefault) {
                        Task { await system.makeDefaultBrowser() }
                    }
                    .padding(.top, 14)
                }
                HStack(alignment: .top, spacing: 34) {
                    MemberCardColumn()
                        .frame(width: MemberCardFace.size.width)
                    VStack(alignment: .leading, spacing: 0) {
                        SyncSection()
                        ShareCraCard { nav.sharing = true }.padding(.top, 20)
                        // Bringing your data in and taking it out, beside sync (Pacct's mockups, 11 Dec 2026; it was at the
                        // foot of Advanced).
                        YourDataSection(actions: actions).padding(.top, 20)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 28)
            }
            .padding(.horizontal, 34)
            .padding(.bottom, SettingsMetrics.paneBottom)
        }
        .scrollIndicators(.automatic)
        .onAppear { system.refreshSoon() }
        .sheet(isPresented: $nav.sharing) { ShareCraSheet() }
    }
}

/// Your data: import from another browser, and the two exports (bookmarks, and Arc 1.176's Export Data).
private struct YourDataSection: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader("Your data")
            SettingsFeatureCard {
                SettingsPlainRow("Import from another browser",
                                 detail: importDetail,
                                 trailing: { Button(L10n.tr("Import…")) { actions.importData() } })
                SettingsCardDivider()
                SettingsPlainRow("Export spaces and pinned tabs",
                                 detail: "Save favorites and pinned tabs as a bookmarks file.",
                                 trailing: { Button(L10n.tr("Export…")) { SidebarExport.run(store, in: NSApp.keyWindow) } })
                SettingsCardDivider()
                // Arc 1.176's Export Data (GitHub #1200).
                SettingsPlainRow("Export spaces and tabs as text",
                                 detail: "Save every space and its tabs as Markdown.",
                                 trailing: { Button(L10n.tr("Export Data")) { SidebarExport.runDataExport(store, in: NSApp.keyWindow) } })
            }
        }
    }

    private var importDetail: String {
        let names = ImportSource.allCases.filter { !$0.kind.takesExportedFile && $0.isAvailable }.map(\.name)
        return names.isEmpty
            ? L10n.tr("Bring bookmarks, tabs and passwords from Safari.")
            : L10n.tr("Bring tabs and passwords from \(names.prefix(2).joined(separator: ", ")) and more.")
    }
}

/// Arc's "Arc isn't your default browser." pill with its blue "Make Arc your default" button.
private struct DefaultBrowserBanner: View {
    let prompting: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(L10n.tr("Cra isn’t your default browser.")).font(.system(size: 13))
            Button(action: action) {
                Label(prompting ? L10n.tr("Confirm in the Dialog…") : L10n.tr("Make Cra your default"), systemImage: "heart.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.settingsAccent))
            }
            .buttonStyle(.plain)
            .disabled(prompting)
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.12)))
    }
}

// MARK: - The card

/// The card and Arc's three buttons under it: share it, save it as a picture, copy it. The card turns toward the
/// pointer and lights its art there, as Arc's does (MemberCardTilt); the buttons and the picture they make stay flat.
private struct MemberCardColumn: View {
    @Environment(SidebarStore.self) private var store
    @State private var copied = false
    @State private var showingNameEditor = false

    private var card: MemberCard {
        let c = MemberCard(fullName: store.memberFullName, since: Self.joined, now: Date())
        MemberCardHover.shared.name = c.name
        return c
    }

    /// The day Cra's data folder was made: the first time Cra ran on this Mac with this profile.
    private static var joined: Date {
        (try? AppPaths.supportDir.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
    }

    var body: some View {
        let card = card
        VStack(spacing: 18) {
            TiltingMemberCard(card: card)
            HStack(spacing: 34) {
                if let image = Self.render(card) {
                    ShareLink(item: Image(nsImage: image), message: Text(ShareCra.text),
                              preview: SharePreview(L10n.tr("My Cra card"), image: Image(nsImage: image))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .help(L10n.tr("Share your card"))
                }
                Button { save(card) } label: { Image(systemName: "square.and.arrow.down") }
                    .help(L10n.tr("Save your card as a picture"))
                Button { copy(card) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                    .help(L10n.tr("Copy your card"))
                // Discussion #1585: a name of your own for the card, outside the card with the other actions.
                Button { showingNameEditor = true } label: { Image(systemName: "pencil") }
                    .help(L10n.tr("Edit the name on your card"))
                    .popover(isPresented: $showingNameEditor) {
                        MemberNameEditor(name: Binding(get: { store.settings.memberName },
                                                       set: { store.settings.memberName = $0 }),
                                         showing: $showingNameEditor)
                    }
            }
            .buttonStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(.secondary)
        }
    }

    @MainActor static func render(_ card: MemberCard) -> NSImage? {
        MemberCardHover.shared.pictures += 1
        let renderer = ImageRenderer(content: MemberCardFace(card: card).environment(\.colorScheme, .light))
        renderer.scale = 2
        return renderer.nsImage
    }

    private func save(_ card: MemberCard) {
        guard let image = Self.render(card), let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "My Cra Card.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? png.write(to: url)
    }

    private func copy(_ card: MemberCard) {
        guard let image = Self.render(card) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copied = true
        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
    }
}

/// A small editor for the name on the card: Done trims it, "Reset" clears it, and an empty name
/// means the macOS name too (Discussion #1585).
private struct MemberNameEditor: View {
    @Binding var name: String?
    @Binding var showing: Bool
    @State private var draft: String
    private let macName = NSFullUserName()

    init(name: Binding<String?>, showing: Binding<Bool>) {
        self._name = name
        self._showing = showing
        _draft = State(initialValue: name.wrappedValue ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("Name on your card")).font(.headline)
            TextField(L10n.tr("Full name"), text: $draft, prompt: Text(macName))
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
            HStack {
                Button(L10n.tr("Reset")) { name = nil; showing = false }
                    .help(L10n.tr("Use your macOS full name"))
                Spacer()
                Button(L10n.tr("Cancel")) { showing = false }
                Button(L10n.tr("Done")) {
                    let trimmed = draft.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    name = trimmed.isEmpty ? nil : trimmed
                    showing = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

/// The card on screen, turned toward the pointer. A view of its own, so a pointer move redraws the card alone: in the
/// column it reran the column's body, which draws the 480 × 720 share picture and reads the data folder's creation
/// date (docs/reviewing.md: nothing expensive per update; `cra://debug?memberCard=` counts the pictures).
private struct TiltingMemberCard: View {
    let card: MemberCard
    /// What the pointer did. It is drawn through Reduce Motion as the setting is now, so a change of the setting shows
    /// with the pointer at rest (MemberCardTilt.drawn).
    @State private var tilt = MemberCardTilt.flat
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// The setting, or what a scenario set: `cra://debug?memberCardReduceMotion=` for this card, else
    /// `cra://debug?reduceMotion=` for the app (ReduceMotion). SwiftUI's value is read-only.
    private var reduceMotion: Bool { MemberCardHover.shared.reduceMotion ?? ReduceMotion.forced ?? systemReduceMotion }

    var body: some View {
        let reach = MemberCardTilt.reach(in: MemberCardFace.size)
        let drawn = tilt.drawn(reduceMotion: reduceMotion)
        MemberCardFace(card: card, hover: drawn)
            .scaleEffect(drawn.scale)
            // SwiftUI turns the left edge (about y) and the bottom edge (about x) of a positive angle toward the
            // viewer, with the eye one card height away, as Arc's card turns.
            .rotation3DEffect(.degrees(-drawn.yaw), axis: (x: 0, y: 1, z: 0))
            .rotation3DEffect(.degrees(-drawn.pitch), axis: (x: 1, y: 0, z: 0))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            // The pointer is read in the flat card's points, so the turn doesn't move what is under it, and as far
            // around it as the grown, turned card reaches, so the card stays up while the pointer is on it near an
            // edge (MemberCardTilt.isOnCard). The padding back out keeps the layout to the flat card.
            .frame(width: MemberCardFace.size.width, height: MemberCardFace.size.height)
            // Where the flat card is in its window, for `cra://debug?memberCardPoint=` (a scripted Cra only).
            .clickTarget(MemberCardHover.target)
            .padding(reach)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): hover(at: CGPoint(x: point.x - reach, y: point.y - reach))
                case .ended: leave()
                }
            }
            .padding(-reach)
            .onChange(of: MemberCardHover.shared.point) { _, point in
                if let point { hover(at: point) } else { leave() }
            }
            // A change of the setting redraws the card with the pointer at rest, so the readout follows it too.
            .onChange(of: reduceMotion) { _, now in MemberCardHover.shared.shown = tilt.drawn(reduceMotion: now) }
    }

    private func hover(at point: CGPoint) {
        guard MemberCardTilt.isOnCard(point, in: MemberCardFace.size, hovered: tilt.lightStrength > 0,
                                      reduceMotion: reduceMotion) else { return leave() }
        // Turned as with Reduce Motion off; the body draws it as the setting is.
        let next = MemberCardTilt.hovered(at: point, in: MemberCardFace.size, reduceMotion: false)
        guard next != tilt else { return }
        let coming = tilt.lightStrength == 0
        withAnimation(.smooth(duration: coming ? MemberCardTilt.settle : MemberCardTilt.follow)) { tilt = next }
        MemberCardHover.shared.shown = next.drawn(reduceMotion: reduceMotion)
    }

    private func leave() {
        let next = tilt.left
        guard next != tilt else { return }
        withAnimation(.smooth(duration: MemberCardTilt.settle)) { tilt = next }
        MemberCardHover.shared.shown = next.drawn(reduceMotion: reduceMotion)
    }
}

/// The card itself, 240 × 360 pt like Arc's: a cream card, a picture of Cra's mark on the app icon's sand, the
/// member's name and nickname, the stamps, and a foot with the date they joined.
struct MemberCardFace: View {
    static let size = CGSize(width: 240, height: 360)
    static let cream = Color(.sRGB, red: 1, green: 0.99, blue: 0.92)
    static let blue = Color(.sRGB, red: 0x3f / 255, green: 0x6d / 255, blue: 0xf5 / 255)
    static let coral = Color(.sRGB, red: 0xf0 / 255, green: 0x57 / 255, blue: 0x4f / 255)
    static let green = Color(.sRGB, red: 0x4f / 255, green: 0xbe / 255, blue: 0x7e / 255)
    /// The card's own frame, which places the light over the art.
    fileprivate static let space = "member card"

    let card: MemberCard
    /// The pointer's light over the art, on screen only: nil in the picture Share, Save and Copy make.
    var hover: MemberCardTilt?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            art
            Text(card.name)
                .font(.system(size: 24, weight: .heavy))
                .foregroundStyle(theme.deep)
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 18)
            Text(card.nickname)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.deep)
                .padding(.top, 2)
            Spacer(minLength: 0)
            HStack(spacing: -6) {
                ForEach(Array(card.stamps.enumerated()), id: \.offset) { i, stamp in
                    // Older stamps fade, as Arc's first anniversary is paler than its second.
                    MemberStamp(stamp: stamp, color: theme.deep.opacity(i == card.stamps.count - 1 ? 1 : 0.5))
                        .rotationEffect(.degrees(i % 2 == 0 ? -8 : 6))
                }
            }
            .padding(.bottom, 10)
            HStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    Text("CRA").font(.system(size: 8, weight: .bold)).padding(.horizontal, 6)
                    Hatch().stroke(theme.deep.opacity(0.7), lineWidth: 0.6).frame(width: 12)
                        .clipped()
                        .overlay(Rectangle().stroke(theme.deep, lineWidth: 1))
                    Text(card.since.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.dateLocale())))
                        .font(.system(size: 8, weight: .bold)).padding(.horizontal, 6)
                }
                .frame(height: 15)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(theme.deep, lineWidth: 1))
                Spacer(minLength: 4)
                Text(L10n.tr("OPEN\nSOURCE")).font(.system(size: 9, weight: .regular, design: .serif))
                    .multilineTextAlignment(.trailing).lineSpacing(-2)
            }
            .foregroundStyle(theme.deep)
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.cream))
        .coordinateSpace(.named(Self.space))
        .accessibilityElement(children: .combine)
    }

    /// Arc's card shows a gradient with a wavy bite out of it, the cream showing through. Cra's bite is its own mark:
    /// the C's four ribbons, large and cropped by the right and bottom edges, each cut 72 % through the member's
    /// gradient so they overlap like the mark's translucent segments (Victor picked this, variant D, 12 Nov 2026).
    private var art: some View {
        LinearGradient(colors: [theme.light, theme.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { if let hover { ArtLight(hover: hover) } }
            .mask {
                ZStack {
                    Rectangle()
                    SegmentedC().blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .frame(height: 192)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    var theme: MemberCardTheme { MemberCardTheme.all[card.theme % MemberCardTheme.all.count] }
}

/// A member's colours: the gradient behind the C, from its light corner to its deep one, and the deep one for the
/// name and the ink. Pairs of Cra's mark colours (brand/README.md), the light end a tint of the deep one's neighbour.
struct MemberCardTheme {
    let light: Color
    let deep: Color

    private static func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    /// Coral, blue, green, sunset: MemberCard.themeCount of them.
    static let all = [
        MemberCardTheme(light: rgb(0xf7c2a6), deep: rgb(0xe23d2e)),
        MemberCardTheme(light: rgb(0xb9cbff), deep: rgb(0x2f5be8)),
        MemberCardTheme(light: rgb(0xd3efb9), deep: rgb(0x23945a)),
        MemberCardTheme(light: rgb(0xfbe3a0), deep: rgb(0xe8692a)),
    ]
}

/// Cra's C as the mark draws it (brand/cra-segments.svg): four round-capped ribbons on one circle, the opening on the
/// right. Here very large, its centre right of and below the middle, and the ribbons overlapping by 10°.
private struct SegmentedC: View {
    static let center = CGPoint(x: 0.72, y: 0.70)
    static let radius: CGFloat = 0.50, width: CGFloat = 0.27
    static let opening = 38.0, overlap = 10.0, cut = 0.72

    var body: some View {
        GeometryReader { g in
            let span = (360 - 2 * Self.opening + 3 * Self.overlap) / 4
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    let start = Self.opening + Double(i) * (span - Self.overlap)
                    Ribbon(start: start, end: start + span)
                        .stroke(.black.opacity(Self.cut), style: StrokeStyle(lineWidth: g.size.height * Self.width, lineCap: .round))
                }
            }
        }
    }

    private struct Ribbon: Shape {
        let start: Double, end: Double
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.addArc(center: CGPoint(x: rect.minX + rect.width * SegmentedC.center.x, y: rect.minY + rect.height * SegmentedC.center.y),
                     radius: rect.height * SegmentedC.radius, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
            return p
        }
    }
}

/// A round stamp in the style of Arc's anniversary stamps: two rings and what it stands for in the middle.
private struct MemberStamp: View {
    let stamp: MemberCard.Stamp
    let color: Color

    var body: some View {
        ZStack {
            Circle().fill(MemberCardFace.cream)
            Circle().stroke(color, lineWidth: 1.5)
            Circle().inset(by: 4).stroke(color, style: StrokeStyle(lineWidth: 0.8, dash: [2, 1.5]))
            VStack(spacing: 0) {
                switch stamp {
                case .early(let year):
                    Text(L10n.tr("EARLY")).font(.system(size: 6.5, weight: .heavy))
                    Text("’\(year % 100)").font(.system(size: 13, weight: .heavy, design: .rounded))
                case .months(let n):
                    Text("\(n)").font(.system(size: 15, weight: .heavy, design: .rounded))
                    Text(L10n.plural("MONTHS", n)).font(.system(size: 5.5, weight: .heavy))
                case .anniversary(let n):
                    Text("\(n)").font(.system(size: 15, weight: .heavy, design: .rounded))
                    Text(L10n.plural("YEARS", n)).font(.system(size: 5.5, weight: .heavy))
                }
            }
            .foregroundStyle(color)
        }
        .frame(width: 40, height: 40)
    }
}

/// The diagonal lines in the card's date box.
private struct Hatch: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 2.5
        }
        return p
    }
}

/// The pointer's light over the art: white in its middle, fading out over more than the card's width, so it washes
/// the whole art and most on the pointer's side, as Arc's does. Placed by the card's frame, which the art is 16 pt
/// inside of. It comes up quickly and fades slowly.
private struct ArtLight: View {
    let hover: MemberCardTilt

    var body: some View {
        GeometryReader { g in
            let art = g.frame(in: .named(MemberCardFace.space))
            let card = MemberCardFace.size
            RadialGradient(colors: [.white.opacity(MemberCardTilt.lightOpacity), .white.opacity(0)],
                           center: UnitPoint(x: (hover.light.x * card.width - art.minX) / max(art.width, 1),
                                             y: (hover.light.y * card.height - art.minY) / max(art.height, 1)),
                           startRadius: 0, endRadius: MemberCardTilt.lightReach * card.width)
        }
        .opacity(hover.lightStrength)
        .animation(hover.lightStrength == 0 ? .easeOut(duration: MemberCardTilt.lightFade) : .smooth(duration: MemberCardTilt.follow),
                   value: hover.lightStrength)
        .allowsHitTesting(false)
    }
}

/// `cra://debug?memberCardHover=<x>,<y>|off`: the pointer on Settings' member card at that point (in the flat card's
/// points, 240 × 360, past them in the band the grown card reaches) or gone, as a mouse moves it, so a scenario turns
/// the card with no mouse. `memberCard=<label>`:
/// "member card <label>: yaw=… pitch=… scale=… light=<x>,<y> strength=… pictures=<n>", what the card last turned to,
/// and how many share pictures the column drew since the last readout, then none again.
@MainActor
@Observable
final class MemberCardHover {
    static let shared = MemberCardHover()
    var point: CGPoint?
    /// Reduce Motion as a scenario sets it (nil: the system's setting).
    var reduceMotion: Bool?
    @ObservationIgnored var shown = MemberCardTilt.flat
    /// The share pictures MemberCardColumn.render drew since the last readout: none for a pointer move.
    @ObservationIgnored var pictures = 0
    /// The name the card last drew, for the scenario readout (`cra://debug?memberCardName=`).
    @ObservationIgnored var name = ""

    static func move(_ value: String) {
        let xy = value.split(separator: ",").compactMap { Double($0) }
        shared.point = xy.count == 2 ? CGPoint(x: xy[0], y: xy[1]) : nil
    }

    static func readout(_ label: String) -> String {
        let t = shared.shown, pictures = shared.pictures
        shared.pictures = 0
        func n(_ v: Double) -> String { String(format: "%.2f", v) }
        return "member card \(label): yaw=\(n(t.yaw)) pitch=\(n(t.pitch)) scale=\(n(t.scale)) "
            + "light=\(n(t.light.x)),\(n(t.light.y)) strength=\(n(t.lightStrength)) pictures=\(pictures)"
    }

    /// The flat card's name in DialogClick.frames.
    static let target = "member card"

    /// `cra://debug?memberCardPoint=<x>,<y>`: "member card point: <x> <y>", that point of the flat card (its 240 × 360
    /// points, past them in the band the grown card reaches) in top-left screen points, as `rowPoint` gives a row's:
    /// where scripts/scenario.sh's `click member-card <x>,<y> move` puts the real pointer, so the card's own
    /// `.onContinuousHover` reads it. "none" with no Settings window on the card's tab.
    static func screenPoint(_ value: String, in window: NSWindow?) -> String {
        let xy = value.split(separator: ",").compactMap { Double($0) }
        guard xy.count == 2, let card = DialogClick.frames[target], let window, let root = window.contentView,
              let top = NSScreen.screens.first?.frame.maxY else { return "member card point: none" }
        let x = card.minX + xy[0], y = card.minY + xy[1]
        let p = window.convertPoint(toScreen: root.convert(NSPoint(x: x, y: root.isFlipped ? y : root.bounds.height - y), to: nil))
        return "member card point: \(Int(p.x)) \(Int(top - p.y))"
    }
}

// MARK: - Sharing Cra

/// Arc's "Gift Arc to a Friend" card. Arc unlocks icons for gifts it counts on its server; Cra counts nothing, so the
/// card only asks.
private struct ShareCraCard: View {
    let share: () -> Void

    var body: some View {
        SettingsCard {
            SettingsCardRow {
                Text(L10n.tr("Share Cra with a Friend")).font(.system(size: 13))
            } trailing: {
                Button(action: share) { Label(L10n.tr("Share Cra"), systemImage: "gift") }
            }
            SettingsCardDivider()
            Text(L10n.tr("Cra is free and open source, and it grows by word of mouth. Know someone who’d like it? Send them the link."))
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SettingsMetrics.cardRowInset)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Arc's "Share Arc with a friend" sheet: the mark, a big title, and a ticket with the message and the link over a
/// COPY LINK button. Cra's adds the system's share menu under the ticket (Messages, Mail and the rest).
struct ShareCraSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    /// Set when AppKit hangs the sheet on a browser window (the Library's gift button): SwiftUI's dismiss closes only
    /// what SwiftUI presented, as Settings' sheet is.
    var close: (() -> Void)?

    private static let background = Color(.sRGB, red: 0.11, green: 0.11, blue: 0.12)
    private static let ticket = Color(.sRGB, red: 0.13, green: 0.19, blue: 0.2)
    private static let green = MemberCardFace.green

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { if let close { close() } else { dismiss() } } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            BrandMark(size: 64).padding(.top, 4)
            Text(L10n.tr("Share Cra\nwith a friend"))
                .font(.system(size: 44, weight: .black, design: .rounded))
                .multilineTextAlignment(.center).lineSpacing(-6)
                .foregroundStyle(.white)
                .padding(.top, 14)
            Text(L10n.tr("Thanks for sharing Cra!")).font(.system(size: 15)).foregroundStyle(.white.opacity(0.85))
                .padding(.top, 14)
            ticket.padding(.top, 26)
            ShareLink(item: URL(string: ShareCra.link)!, message: Text(ShareCra.message)) {
                Label(L10n.tr("Share…"), systemImage: "square.and.arrow.up").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.top, 18)
        }
        .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 26)
        .frame(width: 470)
        .background(Self.background)
        .environment(\.colorScheme, .dark)
    }

    private var ticket: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text(ShareCra.message)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { Self.shown["message"] = $0 }
                Text(ShareCra.link).textSelection(.enabled)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { Self.shown["link"] = $0 }
            }
            .font(Self.font)
            .foregroundStyle(.white)
            // As tall as its lines, so they wrap as Arc's do: the sheet's stack gave the ticket less height than they
            // need, and each stopped at the end of its first line with "…".
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 24)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ShareCra.link, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            } label: {
                Text(copied ? L10n.tr("COPIED!") : L10n.tr("COPY LINK"))
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.green))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .padding(.bottom, 4)
            .background(Self.green.opacity(0.75))
        }
        .background(Self.ticket)
        .clipShape(TicketEdges())
        .overlay(TicketEdges().stroke(Self.green, lineWidth: 1.5))
        .frame(width: 340)
    }
}

extension ShareCraSheet {
    /// The ticket's message and link.
    private static let font = Font.system(size: 14)
    /// The size the ticket's message and link were last laid out at.
    private static var shown: [String: CGSize] = [:]

    /// `cra://debug?shareTicket=<label>`: how many lines the ticket shows of the message and of the link, and cut=1
    /// when one needs more lines than that at its width, so it ends in "…".
    static func readout(_ label: String) -> String {
        let lines = [("message", ShareCra.message), ("link", ShareCra.link)].map { name, text in
            guard let size = shown[name] else { return "\(name) not shown" }
            // SwiftUI measures the same text a point wider than it was laid out: one line of it, and all of it.
            let measure = NSHostingController(rootView: Text(text).font(Self.font))
            let line = measure.sizeThatFits(in: NSSize(width: size.width + 1, height: 0)).height
            let whole = measure.sizeThatFits(in: NSSize(width: size.width + 1, height: .greatestFiniteMagnitude)).height
            return "\(name) lines=\(Int((size.height / line).rounded())) cut=\(whole - size.height > line / 2 ? 1 : 0)"
        }
        return "share ticket \(label): " + lines.joined(separator: ", ")
    }
}

/// A ticket's torn top and bottom: a zigzag across each end, straight sides.
private struct TicketEdges: Shape {
    var tooth: CGFloat = 9
    var depth: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let n = max(1, Int((rect.width / tooth).rounded()))
        let w = rect.width / CGFloat(n)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + depth))
        for i in 0..<n {
            let x = rect.minX + CGFloat(i) * w
            p.addLine(to: CGPoint(x: x + w / 2, y: rect.minY))
            p.addLine(to: CGPoint(x: x + w, y: rect.minY + depth))
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - depth))
        for i in 0..<n {
            let x = rect.maxX - CGFloat(i) * w
            p.addLine(to: CGPoint(x: x - w / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x - w, y: rect.maxY - depth))
        }
        p.closeSubpath()
        return p
    }
}
