import CoreText
import CraCore
import SwiftUI

final class SpacesModel: ObservableObject {
    enum State {
        case loading, unavailable, nothingSynced
        case spaces(SidebarDocument)
    }

    @Published var state: State = .loading
    /// Folders opened by a tap; Arc Search shows them shut.
    @Published var openFolders = Set<UUID>()
    @Published var selected: UUID? { didSet { if let selected { looked(selected) } } }
    /// Open To ▸ Spaces: each Space shows a New Tab row.
    var showsNewTab = false
    /// The Space on show, which a tab left on the phone goes to when it came from no Space.
    var looked: (UUID) -> Void = { _ in }
    /// "Save links to Cra from other apps!" stands in front of the Spaces (asked once).
    @Published var asksToShare = false
    /// Opens a tab's address here, with the Space it is in.
    var open: (String, UUID) -> Void = { _, _ in }
    /// A Space's New Tab: a search for a tab of that Space, which goes to its Today on the Mac once left.
    var newTab: (UUID) -> Void = { _ in }
    /// Whether the share prompt was answered before, and recording that it now has been.
    var sharePromptSeen: () -> Bool = { true }
    var markSharePromptSeen: () -> Void = {}
    /// Opens the how-to sheet over this one; calls back once it is closed.
    var showShareGuide: (@escaping () -> Void) -> Void = { $0() }
    var favicon: (String) -> UIImage? = { _ in nil }
    /// Asks the site for its icon when the phone has none (its home page names it).
    var fetchFavicon: (String) -> Void = { _ in }
    var close: () -> Void = {}
    private var iconObserver: NSObjectProtocol?

    init() {
        iconObserver = NotificationCenter.default.addObserver(forName: FaviconStore.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    deinit { iconObserver.map(NotificationCenter.default.removeObserver) }

    var spaces: [MobileSpaces.SpaceView] {
        guard case .spaces(let document) = state else { return [] }
        return MobileSpaces.spaces(in: document, openFolders: openFolders, moreFolderIcons: SyncedSidebar.moreFolderIcons, newTab: showsNewTab)
    }

    /// Before the sheet shows: what the last read found, so a reopened sheet has its Spaces at
    /// once instead of "Connecting" (#556). `load()` then reads the Mac's sidebar again.
    func showLastRead() {
        if LaunchOptions.holdsConnecting { return }
        if let read = SyncedSidebar.sheet.opening { show(read) }
    }

    func load() {
        if LaunchOptions.holdsConnecting { return }
        SyncedSidebar.load { [weak self] in self?.show($0) }
    }

    private func show(_ read: SyncedSidebar.State) {
        switch read {
        case .spaces(let document):
            asksToShare = MobileSyncIntro.showsSharePrompt(hasSpaces: true, seen: sharePromptSeen())
            state = .spaces(document)
            if selected == nil || !spaces.contains(where: { $0.id == selected }) { selected = spaces.first?.id }
            fetchIcons(MobileSpaces.spaces(in: document, openFolders: Set(document.items.map(\.id))))
        case .nothingSynced: state = .nothingSynced
        case .unavailable: state = .unavailable
        }
    }

    /// "Set up" keeps the prompt behind the how-to sheet (Arc's pushed-back card shows it) until
    /// that is closed; then, or after "No, thanks", the Spaces.
    func answerSharePrompt(setUp: Bool) {
        markSharePromptSeen()
        if setUp {
            showShareGuide { [weak self] in self?.asksToShare = false }
        } else {
            asksToShare = false
        }
    }

    /// Every tab's icon, folders' contents included, so opening a folder shows them at once.
    private func fetchIcons(_ spaces: [MobileSpaces.SpaceView]) {
        for space in spaces {
            for row in space.rows {
                if case .tab(let url) = row.kind, favicon(url) == nil { fetchFavicon(url) }
            }
        }
    }
}

/// Arc Search's Spaces view (Victor's screenshots of 1.49, 13 Nov, iPhone 16 Pro Max): the
/// desktop's Spaces, one a page, each in its colour: the Space's name and a close disc, its pinned
/// tabs and folders (shut until tapped), a line, Today; the Spaces' icons in a bar along the
/// bottom. The sheet is the colour the Mac's sidebar shows for the Space's theme (#1446): on macOS Dark in dark
/// mode (`MobileSpaces.darkSheetStyle`), on macOS Light in light mode (`MobileSpaces.sheetStyle`).
struct SpacesView: View {
    @ObservedObject var model: SpacesModel
    @Environment(\.colorScheme) private var scheme

    /// Measured on the 440 pt screen: name and close disc centred 40 pt below the sheet's top,
    /// rows 56 pt apart, 21 pt icons at x 29, text at x 61 (MobileSpaces.RowLook, #1744), a folder's rows 21 pt in.
    private enum Metrics {
        static let side = MobileSpaces.RowLook.side
        static let row = MobileSpaces.RowLook.pitch
        static let icon = MobileSpaces.RowLook.icon
        static let gap = MobileSpaces.RowLook.gap
        static let indent: CGFloat = 21
        static let bar: CGFloat = 50
        static let header: CGFloat = 80
        static let rowsTop: CGFloat = 64
    }

    var body: some View {
        let spaces = model.spaces
        let current = spaces.first { $0.id == model.selected }
        let palette = palette(for: current)
        ZStack {
            if spaces.isEmpty || model.asksToShare { palette.background.ignoresSafeArea() }
            if case .loading = model.state {
                ConnectingView().transition(.opacity)
            } else if spaces.isEmpty {
                empty
            } else if model.asksToShare {
                SharePromptView(setUp: { model.answerSharePrompt(setUp: true) }, noThanks: { model.answerSharePrompt(setUp: false) })
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    TabView(selection: $model.selected) {
                        ForEach(spaces) { space in
                            page(space, palette: self.palette(for: space)).tag(Optional(space.id))
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    if spaces.count > 1 { icons(spaces, palette: palette) }
                }
                .background(palette.background.ignoresSafeArea())
                // The list's own bottom corners (IMG_1900: 27.3 pt in 0.3 pt up, a continuous 26 pt);
                // "Connecting" and the share prompt run square to the edge.
                .mask(UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26, style: .continuous).ignoresSafeArea())
                .overlay(alignment: .bottomLeading) { rowTypeReadout }
            }
        }
        .overlay(alignment: .topTrailing) {
            // Arc Search's "Connecting" and share prompt have no close button.
            if case .loading = model.state {
            } else if model.asksToShare && !spaces.isEmpty {
            } else if !spaces.isEmpty {
                closeButton(palette)
            } else {
                closeButton(palette).environment(\.colorScheme, .light)
            }
        }
        .environment(\.colorScheme, palette.lightText ? .dark : .light)
        .animation(.easeInOut(duration: 0.25), value: model.selected)
        .animation(.easeInOut(duration: 0.3), value: model.asksToShare)
        .onAppear { model.load() }
    }

    /// `-CraSyncedRowTypeReadout YES`: a hidden `synced-row-type` element says the rows' type and where their icons and
    /// titles sit, from the values they are drawn with (MobileSpaces.RowLook.readout, #1744). UI tests can't read fonts.
    @ViewBuilder private var rowTypeReadout: some View {
        if LaunchOptions.value("CraSyncedRowTypeReadout") == "YES" {
            Rectangle().fill(.clear).frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(L10n.tr("Row type"))
                .accessibilityValue(MobileSpaces.RowLook.readout(text: MobileSpaces.RowLook.text, icon: Metrics.icon, side: Metrics.side,
                                                                 gap: Metrics.gap, pitch: Metrics.row))
                .accessibilityIdentifier("synced-row-type")
        }
    }

    private func closeButton(_ palette: Palette) -> some View {
        Button(action: model.close) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.closeGlyph)
                .frame(width: 24, height: 24)
                .background(palette.closeDisc, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 18)
        .padding(.trailing, 21)
        .accessibilityLabel(L10n.tr("Close"))
        .accessibilityIdentifier("spaces-close")
    }

    /// A Space's page: its rows scroll under a fixed header with the name (centred 40 pt down, 80
    /// tall, the first row's top 16 pt under it), which gets a hairline once they do.
    private func page(_ space: MobileSpaces.SpaceView, palette: Palette) -> some View {
        SpacePage(header: Metrics.header, rowsTop: Metrics.rowsTop, edge: palette.text.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(space.rows) { row in
                    rowView(row, in: space.id, palette: palette)
                }
            }
            .padding(.horizontal, Metrics.side)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        } title: {
            Text(space.title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(palette.title)
                .lineLimit(1)
                .padding(.leading, Metrics.side)
                .padding(.trailing, 70)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityValue(LaunchOptions.value("CraSheetColourReadout") == "YES" ? palette.readout : "")
                .accessibilityIdentifier("space-title")
        }
    }

    @ViewBuilder private func rowView(_ row: MobileSpaces.Row, in space: UUID, palette: Palette) -> some View {
        switch row.kind {
        case .newTab:
            // The Mac sidebar's "+ New Tab": its plus where a tab's icon is, in the rows' own type.
            Button { model.newTab(space) } label: {
                label(row, palette: palette, icon: Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(palette.text.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-new-tab")
        case .todayHeader:
            Rectangle().fill(palette.text.opacity(0.14)).frame(height: 1)
                .frame(height: 30)
                .accessibilityHidden(true)
        case .folder(let open):
            Button {
                if open { model.openFolders.remove(row.id) } else { model.openFolders.insert(row.id) }
            } label: {
                label(row, palette: palette, icon: FolderGlyph(open: open, front: palette.folderFront, back: palette.folderBack,
                                                               edge: palette.folderEdge, look: row.folder))
            }
            .buttonStyle(.plain)
            .accessibilityValue(folderValue(open: open, look: row.folder))
            .accessibilityIdentifier("space-folder-\(row.title)")
        case .tab(let url):
            Button { model.open(url, space) } label: {
                label(row, palette: palette, icon: icon(for: url, palette: palette))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-tab-\(row.title)")
        }
    }

    /// Open or Closed; `-CraFolderGlyphReadout YES` adds what the glyph draws for a UI test (#1446): "star inside",
    /// "💡 alone" or nothing for the plain folder, and the White or Black colour.
    private func folderValue(open: Bool, look: MobileSpaces.FolderLook?) -> String {
        let state = open ? L10n.tr("Open") : L10n.tr("Closed")
        guard LaunchOptions.value("CraFolderGlyphReadout") == "YES", let look else { return state }
        var parts = [state]
        if let plugin = look.livePlugin, UIImage(named: "live-folder-\(plugin)") != nil {
            parts.append("\(plugin) inside")
            if let style = look.style { parts.append(style.rawValue) }
            return parts.joined(separator: ", ")
        }
        switch look.icon.pick {
        case .arc(let symbol)?: parts.append("\(symbol.rawValue) \(look.icon.replacesFolder ? "alone" : "inside")")
        case .system(let name)?: parts.append("\(name) \(look.icon.replacesFolder ? "alone" : "inside")")
        case .emoji(let emoji)?: parts.append("\(emoji) \(look.icon.replacesFolder ? "alone" : "inside")")
        case nil: break
        }
        if let style = look.style { parts.append(style.rawValue) }
        return parts.joined(separator: ", ")
    }

    /// The site's icon, or Arc Search's plain rounded square while there is none.
    @ViewBuilder private func icon(for url: String, palette: Palette) -> some View {
        if let image = model.favicon(url) {
            if palette.lightText, FaviconStore.isMark(image) {
                Image(uiImage: image.withRenderingMode(.alwaysTemplate)).resizable().interpolation(.high).scaledToFit()
                    .foregroundStyle(palette.text)
            } else {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.placeholder)
        }
    }

    private func label(_ row: MobileSpaces.Row, palette: Palette, icon: some View) -> some View {
        HStack(spacing: Metrics.gap) {
            icon.frame(width: Metrics.icon, height: Metrics.icon)
            Text(row.title).font(Font(MobileSpaces.RowLook.text)).lineLimit(1).foregroundStyle(palette.text)
            Spacer(minLength: 0)
        }
        .frame(height: Metrics.row)
        .padding(.leading, CGFloat(row.depth) * Metrics.indent)
        .contentShape(Rectangle())
    }

    /// The bar: the Spaces' icons 63 pt apart, the shown one bright, the rest faded into the bar.
    /// Icons wider than the sheet scroll sideways, keeping the shown one in view; a row that asked
    /// for their full width pushed the whole sheet past both edges of a small phone (#885).
    private func icons(_ spaces: [MobileSpaces.SpaceView], palette: Palette) -> some View {
        GeometryReader { proxy in
            let scrolls = MobileSpaceBar.scrolls(count: spaces.count, width: proxy.size.width)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    iconRow(spaces, palette: palette)
                        .padding(.horizontal, scrolls ? MobileSpaceBar.margin : 0)
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
                .scrollDisabled(!scrolls)
                // The icons sit 14 pt low, past the bar's middle; a scroll view would clip them.
                .scrollClipDisabled()
                .onAppear { if scrolls { reveal(model.selected, with: reader, animated: false) } }
                .onChange(of: model.selected) { _, id in if scrolls { reveal(id, with: reader, animated: true) } }
            }
        }
        .frame(height: Metrics.bar)
        .background {
            palette.bar.ignoresSafeArea(edges: [.horizontal, .bottom])
                .overlay(alignment: .top) { Rectangle().fill(palette.barEdge).frame(height: 1 / 3) }
        }
    }

    private func reveal(_ id: UUID?, with reader: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated { withAnimation(.easeInOut(duration: 0.25)) { reader.scrollTo(id, anchor: .center) } } else { reader.scrollTo(id, anchor: .center) }
    }

    private func iconRow(_ spaces: [MobileSpaces.SpaceView], palette: Palette) -> some View {
        HStack(spacing: MobileSpaceBar.spacing) {
            ForEach(spaces) { space in
                Button { model.selected = space.id } label: {
                    Group {
                        if let data = space.iconImage, let picture = UIImage(data: data) {
                            // The Space's own picture, tinted in the sheet's ink when the Mac tints it.
                            if space.iconImageTinted {
                                Image(uiImage: picture.withRenderingMode(.alwaysTemplate)).resizable().interpolation(.high)
                                    .scaledToFit().frame(width: 20, height: 20).foregroundStyle(palette.text)
                            } else {
                                Image(uiImage: picture).resizable().interpolation(.high).scaledToFit().frame(width: 20, height: 20)
                            }
                        } else if let symbol = space.symbol, UIImage(systemName: symbol) != nil {
                            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(palette.text)
                        } else {
                            Text(space.emoji.isEmpty ? "•" : space.emoji).font(.system(size: 20))
                        }
                    }
                    .saturation(space.id == model.selected ? 1 : 0.3)
                    .opacity(space.id == model.selected ? 1 : 0.45)
                    .frame(width: MobileSpaceBar.icon, height: MobileSpaceBar.icon)
                    // Centred 39 pt under the bar's top edge, past the middle of its 50.
                    .offset(y: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(space.title)
                .accessibilityValue(iconValue(space))
                .accessibilityAddTraits(space.id == model.selected ? .isSelected : [])
                .accessibilityIdentifier("space-icon-\(space.title)")
                .id(space.id)
            }
        }
    }

    /// `-CraFolderGlyphReadout YES`: what the bar draws for a Space, for a UI test: "picture" (", tinted"), its
    /// symbol, its emoji, or "•".
    private func iconValue(_ space: MobileSpaces.SpaceView) -> String {
        guard LaunchOptions.value("CraFolderGlyphReadout") == "YES" else { return "" }
        if let data = space.iconImage, UIImage(data: data) != nil { return space.iconImageTinted ? "picture, tinted" : "picture" }
        if let symbol = space.symbol, UIImage(systemName: symbol) != nil { return symbol }
        return space.emoji.isEmpty ? "•" : space.emoji
    }

    private var empty: some View {
        SyncIntroView(iCloud: { if case .unavailable = model.state { return false } else { return true } }())
    }

    /// The colours of one Space's sheet.
    private struct Palette {
        var background: AnyView
        var bar: Color
        var barEdge: Color
        var title: Color
        var text: Color
        var folderFront: Color
        var folderBack: Color
        var folderEdge: Color
        var placeholder: Color
        var closeDisc: Color
        var closeGlyph: Color
        var lightText: Bool
        /// `-CraSheetColourReadout YES`: the sheet's colours as the title's value for a UI test (#1446): top, bottom
        /// and text in dark mode, the fill and text in light.
        var readout = ""
    }

    private func palette(for space: MobileSpaces.SpaceView?) -> Palette {
        func color(_ hex: String) -> Color { UIColor(hex: hex).map(Color.init) ?? .clear }
        // Dark: the Mac's sidebar as it shows on macOS Dark, its gradient top to bottom, with its text and folders (#1446).
        if scheme == .dark, let dark = space.map({ MobileSpaces.darkSheetStyle(theme: $0.theme) }) {
            let ink: Color = dark.lightText ? .white : .black
            return Palette(
                background: AnyView(LinearGradient(colors: [color(dark.top), color(dark.bottom)], startPoint: .top, endPoint: .bottom)),
                bar: color(dark.bar), barEdge: color(dark.title).opacity(0.3),
                title: color(dark.title), text: color(dark.text),
                folderFront: color(dark.folderFront), folderBack: color(dark.folderBack), folderEdge: color(dark.folderEdge),
                placeholder: ink.opacity(dark.lightText ? 0.16 : 0.12),
                closeDisc: color(dark.closeDisc), closeGlyph: color(dark.closeGlyph), lightText: dark.lightText,
                readout: "\(dark.top) \(dark.bottom) \(dark.text)")
        }
        // Light: the Mac's sidebar as it shows on macOS Light, with its text and Arc's folder tones (#1446).
        let style = space.map { MobileSpaces.sheetStyle(theme: $0.theme) }
        let fill = style.flatMap { UIColor(hex: $0.fill) }.map(Color.init) ?? Color(.systemGroupedBackground)
        let light = style?.lightText == true
        let ink: Color = light ? .white : .black
        let text = style.map { color($0.text) } ?? ink.opacity(0.85)
        return Palette(
            background: AnyView(fill), bar: fill.opacity(1), barEdge: ink.opacity(0.08),
            title: text, text: text,
            folderFront: style.map { color($0.folderFront) } ?? ink.opacity(0.45),
            folderBack: style.map { color($0.folderBack) } ?? ink.opacity(0.25),
            folderEdge: style.map { color($0.folderEdge) } ?? ink.opacity(0.6),
            placeholder: ink.opacity(0.12), closeDisc: ink.opacity(0.12), closeGlyph: ink.opacity(0.5), lightText: light,
            readout: style.map { "\($0.fill) \($0.text)" } ?? "")
    }
}

/// A Space's rows under a fixed header that takes a hairline once they scroll under it.
private struct SpacePage<Rows: View, Title: View>: View {
    let header: CGFloat
    let rowsTop: CGFloat
    let edge: Color
    @ViewBuilder let rows: Rows
    @ViewBuilder let title: Title
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            rows
                .padding(.top, rowsTop)
                .background(alignment: .top) {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ScrollTopKey.self, value: proxy.frame(in: .named("space-page")).minY)
                    }
                }
        }
        .coordinateSpace(.named("space-page"))
        // Rows passing under the header are hidden rather than covered, so the sheet behind it shows: a flat
        // top colour there left a seam across a gradient theme's sheet in dark mode (#1446).
        .mask {
            VStack(spacing: 0) {
                Color.clear.frame(height: header)
                Color.black
            }
        }
        .onPreferenceChange(ScrollTopKey.self) { top in
            let now = top < -0.5
            if now != scrolled { scrolled = now }
        }
        .modifier(ScrolledWatch(scrolled: $scrolled))
        .overlay(alignment: .top) {
            title
                .frame(height: header)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(edge).frame(height: 1 / 3).opacity(scrolled ? 1 : 0)
                }
                .animation(.easeOut(duration: 0.15), value: scrolled)
                // The first row runs under the header: taps there are the row's.
                .allowsHitTesting(false)
        }
    }
}

/// On iOS 18 the scroll view says itself whether it has moved; the preference above can miss it.
private struct ScrolledWatch: ViewModifier {
    @Binding var scrolled: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 0.5 } action: { _, now in
                if now != scrolled { scrolled = now }
            }
        } else {
            content
        }
    }
}

private struct ScrollTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Arc Search's folder: a light back panel with its tab, a deeper front, both edged in the
/// Space's light tint; open, the front tips forward. The Mac's folder icon (#1446) sits on the front, tinted as the
/// edge is (an emoji in its own colours), or stands alone in the folder's place; White and Black are the Mac's.
private struct FolderGlyph: View {
    let open: Bool
    let front: Color
    let back: Color
    let edge: Color
    var look: MobileSpaces.FolderLook? = nil

    private static let size = CGSize(width: 22, height: 18)

    private var colors: (edge: Color, front: Color, back: Color) {
        switch look?.style {
        case .white?: return (.white.opacity(0.92), .white.opacity(0.22), .white.opacity(0.22))
        case .black?: return (.black.opacity(0.8), .black.opacity(0.12), .black.opacity(0.12))
        case nil: return (edge, front, back)
        }
    }

    var body: some View {
        Group {
            if look?.livePlugin == nil, let pick = look?.icon.pick, look?.icon.replacesFolder == true {
                // Alone in the folder's place, filling its height as Arc's glyph fills the Mac's 16 pt square.
                FolderEmblem(pick: pick, side: Self.size.height, tint: colors.edge)
            } else {
                folder.overlay(alignment: .topLeading) {
                    // A live folder's plugin icon wins over any Change Icon… pick, as on the Mac.
                    if let plugin = look?.livePlugin, let mark = UIImage(named: "live-folder-\(plugin)") {
                        let frontHeight = Self.size.height * (open ? 0.58 : 0.7)
                        Image(uiImage: mark.withRenderingMode(.alwaysTemplate)).resizable().scaledToFit()
                            .foregroundStyle(colors.edge)
                            .frame(width: (frontHeight - 2.8) * 0.8, height: (frontHeight - 2.8) * 0.8)
                            .frame(width: Self.size.width, height: frontHeight)
                            .offset(x: open ? Self.size.width * 0.02 : 0, y: Self.size.height - frontHeight)
                    } else if let pick = look?.icon.pick {
                        // On the front panel, 2.5 pt inside its shorter side as on the Mac, following it as it tips.
                        let frontHeight = Self.size.height * (open ? 0.58 : 0.7)
                        FolderEmblem(pick: pick, side: frontHeight - 2.8, tint: colors.edge)
                            .frame(width: Self.size.width, height: frontHeight)
                            .offset(x: open ? Self.size.width * 0.02 : 0, y: Self.size.height - frontHeight)
                    }
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private var folder: some View {
        let (edge, front, back) = colors
        return Canvas { context, size in
            let w = size.width, h = size.height
            let line: CGFloat = 1.6
            var backPath = Path()
            backPath.move(to: CGPoint(x: 0, y: h * 0.12))
            backPath.addQuadCurve(to: CGPoint(x: w * 0.1, y: 0), control: CGPoint(x: 0, y: 0))
            backPath.addLine(to: CGPoint(x: w * 0.36, y: 0))
            backPath.addLine(to: CGPoint(x: w * 0.47, y: h * 0.16))
            backPath.addLine(to: CGPoint(x: w * 0.9, y: h * 0.16))
            backPath.addQuadCurve(to: CGPoint(x: w, y: h * 0.28), control: CGPoint(x: w, y: h * 0.16))
            backPath.addLine(to: CGPoint(x: w, y: h * 0.88))
            backPath.addQuadCurve(to: CGPoint(x: w * 0.9, y: h), control: CGPoint(x: w, y: h))
            backPath.addLine(to: CGPoint(x: w * 0.1, y: h))
            backPath.addQuadCurve(to: CGPoint(x: 0, y: h * 0.88), control: CGPoint(x: 0, y: h))
            backPath.closeSubpath()
            context.fill(backPath, with: .color(back))
            context.stroke(backPath, with: .color(edge), lineWidth: line)
            let frontPath: Path
            if open {
                var p = Path()
                p.move(to: CGPoint(x: w * 0.2, y: h * 0.42))
                p.addLine(to: CGPoint(x: w * 1.04, y: h * 0.42))
                p.addLine(to: CGPoint(x: w * 0.86, y: h))
                p.addLine(to: CGPoint(x: -w * 0.02, y: h))
                p.closeSubpath()
                frontPath = p
            } else {
                frontPath = Path(roundedRect: CGRect(x: 0, y: h * 0.3, width: w, height: h * 0.7), cornerRadius: w * 0.12, style: .continuous)
            }
            context.fill(frontPath, with: .color(front))
            context.stroke(frontPath, with: .color(edge), lineWidth: line)
        }
    }
}

/// A folder's icon from the Mac (#1446): Arc's glyph in Ionicons, an SF Symbol, or an emoji. A symbol this phone
/// doesn't have (a Mac-only name) shows nothing, as on a Mac that can't draw it.
private struct FolderEmblem: View {
    let pick: FolderIconPick
    let side: CGFloat
    let tint: Color

    var body: some View {
        Group {
            switch pick {
            case .arc(let symbol):
                // Arc's glyphs fill about 14 of their 16 pt.
                if let font = Ionicons.font(size: side) {
                    Text(symbol.ionicon).font(font).foregroundStyle(tint)
                }
            case .system(let name):
                if UIImage(systemName: name) != nil {
                    Image(systemName: name).resizable().scaledToFit().fontWeight(.semibold).foregroundStyle(tint)
                        .frame(width: side * 0.875, height: side * 0.875)
                }
            case .emoji(let emoji):
                Text(emoji).font(.system(size: side * 0.8))
            }
        }
        .frame(width: side, height: side)
    }
}

/// The Ionicons font the Mac draws Arc's folder icons in, bundled with the app.
private enum Ionicons {
    private static let graphics: CGFont? = {
        guard let url = Bundle.main.url(forResource: "Ionicons", withExtension: "ttf"),
              let provider = CGDataProvider(url: url as CFURL) else { return nil }
        return CGFont(provider)
    }()

    static func font(size: CGFloat) -> Font? {
        graphics.map { Font(CTFontCreateWithGraphicsFont($0, size, nil, nil)) }
    }
}

extension UIColor {
    /// "#RRGGBB" or "RRGGBB".
    convenience init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// This colour turned `amount` of the way to `other`, alpha too. Resolve dynamic colours first.
    func blended(with other: UIColor, by amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount, blue: b1 + (b2 - b1) * amount,
                       alpha: a1 + (a2 - a1) * amount)
    }
}

/// Before anything has synced: Cra's version of Arc Search's "Sync with Arc Desktop" sheet
/// (`MobileSyncIntro`), pale with a coral and blue glow at the top, the logo, the title in
/// Arc's blue and two buttons; each leads to a page with a drawn smile and "Go back".
struct SyncIntroView: View {
    let iCloud: Bool
    @State private var page: MobileSyncIntro.Page = .intro

    private let blue = Color(red: 0.208, green: 0.31, blue: 1)

    var body: some View {
        ZStack {
            SyncGlow(background: SyncGlow.connectingBackground).ignoresSafeArea(edges: [.horizontal, .bottom])
            Group {
                switch page {
                case .intro: intro
                case .haveMac: detail(MobileSyncIntro.haveMacTitle, MobileSyncIntro.haveMacBody(iCloud: iCloud))
                case .noMac: detail(MobileSyncIntro.noMacTitle, MobileSyncIntro.noMacBody)
                }
            }
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.3), value: page)
        .environment(\.colorScheme, .light)
        // A container, so the identifier isn't copied onto every text inside.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spaces-empty")
    }

    private var intro: some View {
        VStack(spacing: 10) {
            Spacer()
            Image("LaunchMark").resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            Text(MobileSyncIntro.title).font(.system(size: 30, weight: .heavy)).foregroundStyle(blue).multilineTextAlignment(.center)
                .accessibilityIdentifier("sync-title")
            Text(MobileSyncIntro.body).font(.system(size: 16)).foregroundStyle(Color(white: 0.25)).multilineTextAlignment(.center)
            Spacer()
            button(MobileSyncIntro.haveMacButton, id: "sync-have-mac") { page = .haveMac }
            button(MobileSyncIntro.noMacButton, id: "sync-no-mac") { page = .noMac }
                .padding(.bottom, 24)
        }
        .padding(.horizontal, 22)
    }

    private func detail(_ title: String, _ body: String) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Smile().stroke(blue, style: StrokeStyle(lineWidth: 6, lineCap: .round)).frame(width: 64, height: 56).accessibilityHidden(true)
            Text(title).font(.system(size: 30, weight: .heavy)).foregroundStyle(blue).multilineTextAlignment(.center)
                .accessibilityIdentifier("sync-detail-title")
            Text(body).font(.system(size: 16)).foregroundStyle(Color(white: 0.3)).multilineTextAlignment(.center)
                .accessibilityIdentifier("sync-detail-body")
            Spacer()
            Spacer()
            Button { page = .intro } label: {
                Label(MobileSyncIntro.goBack, systemImage: "arrow.left").font(.system(size: 16, weight: .medium)).foregroundStyle(.black)
            }
            .accessibilityIdentifier("sync-go-back")
            .padding(.bottom, 30)
        }
        .padding(.horizontal, 44)
    }

    private func button(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(blue, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        // No wider than SheetHost's content on a wide screen (the open iPhone Duo, #866); a phone is narrower anyway.
        .frame(maxWidth: MobileScreenClass.contentCap)
        .accessibilityIdentifier(id)
    }
}

/// Arc Search's drawn smile: two short strokes for eyes over a curve.
private struct Smile: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.36, y: 0)); path.addLine(to: CGPoint(x: rect.width * 0.33, y: rect.height * 0.4))
        path.move(to: CGPoint(x: rect.width * 0.66, y: rect.height * 0.05)); path.addLine(to: CGPoint(x: rect.width * 0.66, y: rect.height * 0.38))
        path.move(to: CGPoint(x: 0, y: rect.height * 0.7))
        path.addQuadCurve(to: CGPoint(x: rect.width, y: rect.height * 0.85), control: CGPoint(x: rect.width * 0.45, y: rect.height * 1.15))
        return path
    }
}

extension Font {
    /// The system font in a CraCore type's size and weight (MobilePageMenu.TextStyle).
    init(_ style: MobilePageMenu.TextStyle) {
        let weight: Font.Weight = switch style.weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        }
        self = .system(size: style.size, weight: weight)
    }
}
