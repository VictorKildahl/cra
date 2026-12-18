import AppKit
import SwiftUI

/// The space icon picker: Emoji, Icon (every SF Symbol, Arc's 56 first), and Image (a PNG or SVG with a live
/// Closed/Open dock preview). Opens in an `NSPopover` anchored to the icon; when `palette` is supplied (Change
/// Space Icon…), it uses a slightly roomier 288 × 300 pt popover and paints the Image studio stage in the space's
/// own palette.
struct SpaceIconPicker: View {
    let current: String
    let currentSymbol: String?
    /// The user's own picture (Space.iconImage), if that is the space's icon (not in Arc).
    var currentImage: Data? = nil
    /// The Image tab (a space's own picture, not in Arc). A split's picker has Arc's two tabs (#600).
    var showsImage: Bool = true
    let onPick: (String) -> Void
    let onPickSymbol: (String) -> Void
    var onPickImage: (Data) -> Void = { _ in }
    /// Called around the modal `NSOpenPanel` so a transient `NSPopover` can hold itself open while choosing a file.
    var onChoosingImage: ((Bool) -> Void)? = nil
    let onRemove: () -> Void
    /// False when the space currently has no icon, dimming the Remove button.
    var canRemove: Bool = true
    /// When set (Change Space Icon…), uses `spaceSize` and paints the Image preview stage in the window's currently
    /// active space palette so the preview harmonizes with the sidebar beneath the popover.
    var palette: SpacePalette? = nil
    /// Settings ▸ Design ▸ Sidebar ▸ Normalize space icon sizes: reflected in the Image studio's dock preview.
    var normalizeImageSize: Bool = false
    /// The Icon tab's grid before anything is typed, and what draws a cell that isn't an SF Symbol: a folder's opens on
    /// Arc's folder glyphs (FolderIconPick.pickerSuggestions), as Arc's folder picker does.
    var symbolSuggestions: [String] = SpaceSymbolGrid.symbols
    var symbolArtwork: (String) -> (image: NSImage, title: String)? = { _ in nil }
    /// More folder icons' Apple Intelligence row over the Icon tab's grid, for a folder or a group
    /// (FolderIconSuggestionService).
    var suggested: FolderIconSuggestions? = nil
    /// Under both tabs: a folder's Inside Folder | Replace Folder (More folder icons).
    var footer: AnyView? = nil

    /// Compact popover size (tabs, folders, splits, dialogs).
    static let size = NSSize(width: 272, height: 272)
    /// Space icon popover size (Change Space Icon…): 8 × 32 pt cells + 16 pt margins, Arc's 272 pt height.
    static let spaceSize = NSSize(width: 288, height: 272)
    /// The picker's height with a footer under it.
    static let footerHeight: CGFloat = 40

    @State private var tab = 0
    @State private var query = ""
    @State private var symbolQuery = ""
    @FocusState private var searchFocused: Bool

    private var isSpace: Bool { palette != nil }
    private var cellPitch: CGFloat { isSpace ? 32 : 31 }
    private var gridInset: CGFloat { isSpace ? 16 : 12 }
    private var barInset: CGFloat { isSpace ? 14 : 11 }
    private var boxSize: NSSize { isSpace ? Self.spaceSize : Self.size }
    private var columns: [GridItem] { Array(repeating: GridItem(.fixed(cellPitch), spacing: 0), count: 8) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                IconPickerTabBar(tab: $tab, showsImage: showsImage)
                IconPickerRemoveButton(enabled: canRemove, action: onRemove)
            }
            .padding(.horizontal, barInset)
            .padding(.top, isSpace ? 14 : 12)
            if tab == 0 {
                IconPickerSearchField(text: $query, focused: $searchFocused)
                    .padding(.horizontal, barInset)
                    .padding(.top, 10)
                emojiGrid
            } else if tab == 1 {
                SpaceSymbolGrid(current: currentSymbol, query: $symbolQuery, searchFocused: $searchFocused,
                                suggestions: symbolSuggestions, artwork: symbolArtwork, suggested: suggested,
                                cellPitch: cellPitch, gridInset: gridInset, barInset: barInset, onPick: onPickSymbol)
            } else {
                SpaceImageTab(current: currentImage, palette: palette,
                              normalizeSize: normalizeImageSize, inset: barInset,
                              onPick: onPickImage, onChoosing: onChoosingImage)
            }
            if let footer {
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5)
                footer.frame(height: Self.footerHeight - 1)
            }
        }
        .frame(width: boxSize.width, height: boxSize.height + (footer == nil ? 0 : Self.footerHeight))
        .background(IconPickerEscapeWatch(searchText: tab == 0 ? query : tab == 1 ? symbolQuery : "") {
            query = ""
            symbolQuery = ""
        })
        .onAppear {
            tab = currentImage != nil ? 2 : (currentSymbol == nil ? 0 : 1)
            searchFocused = tab != 2
        }
        .onChange(of: tab) { _, tab in searchFocused = tab != 2 }
    }

    private var emojiGrid: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 0) {
                        if query.isEmpty {
                            // One run across the categories, as in Arc (its 🐦 opens in the second column).
                            ForEach(EmojiCatalog.all, id: \.self) { e in
                                EmojiGridCell(entry: e, isCurrent: e.emoji == current, pitch: cellPitch) { onPick(e.emoji) }
                                    .id(e.emoji)
                            }
                        } else {
                            ForEach(EmojiCatalog.search(query), id: \.self) { e in
                                EmojiGridCell(entry: e, isCurrent: e.emoji == current, pitch: cellPitch) { onPick(e.emoji) }
                            }
                        }
                    }
                    .padding(.horizontal, gridInset)
                    .padding(.top, 6)
                    .padding(.bottom, 6)
                }
                .padding(.top, 4)
                .overlay {
                    if !query.isEmpty, EmojiCatalog.search(query).isEmpty {
                        Text("No Emoji").font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.45))
                    }
                }
                .onAppear { proxy.scrollTo(rowAnchor(current), anchor: .top) }
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5).padding(.horizontal, barInset)
                EmojiCategoryBar(inset: gridInset) { category in
                    query = ""
                    proxy.scrollTo(category.entries.first?.emoji, anchor: .top)
                }
            }
        }
    }

    /// The grid opens with the current emoji's row at the top; rows are 8 wide, so that is the
    /// first emoji of its row.
    private func rowAnchor(_ emoji: String) -> String? {
        guard let i = EmojiCatalog.all.firstIndex(where: { $0.emoji == emoji }) else { return nil }
        return EmojiCatalog.all[i - i % 8].emoji
    }
}

/// Ink for picker controls: white or black on the themed card, `Color.primary` inside a standard popover.
private struct IconPickerInkKey: EnvironmentKey { static let defaultValue = Color.primary }

extension EnvironmentValues {
    var iconPickerInk: Color {
        get { self[IconPickerInkKey.self] }
        set { self[IconPickerInkKey.self] = newValue }
    }
}

/// Custom sliding capsule tab bar (`Emoji` · `Icon` · `Image`) matching `SpaceStyleEditor`'s ink hierarchy instead of
/// a system-blue segmented control.
private struct IconPickerTabBar: View {
    @Binding var tab: Int
    let showsImage: Bool
    @Environment(\.iconPickerInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ns
    @State private var hovered: Int?

    private var tabs: [(Int, String)] {
        showsImage ? [(0, "Emoji"), (1, "Icon"), (2, "Image")] : [(0, "Emoji"), (1, "Icon")]
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.0) { id, label in
                let selected = tab == id
                let hot = hovered == id
                Text(label)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(ink.opacity(selected ? 0.94 : hot ? 0.80 : 0.54))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if selected {
                            Capsule()
                                .fill(ink.opacity(0.15))
                                .overlay(Capsule().strokeBorder(ink.opacity(0.10), lineWidth: 0.5))
                                .matchedGeometryEffect(id: "tabPill", in: ns)
                        } else if hot {
                            Capsule().fill(ink.opacity(0.06))
                        }
                    }
                    .contentShape(Capsule())
                    .onHover { inside in hovered = inside ? id : (hovered == id ? nil : hovered) }
                    .onTapGesture {
                        if reduceMotion || ReduceMotion.isOn {
                            tab = id
                        } else {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) { tab = id }
                        }
                    }
                    .editorPointer(.link)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { tab = id }
            }
        }
        .padding(3)
        .frame(height: 28)
        .background(Capsule().fill(ink.opacity(0.07)))
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

/// Quiet rounded remove tile beside the tab bar, dimmed when the space has no icon to remove.
private struct IconPickerRemoveButton: View {
    let enabled: Bool
    let action: () -> Void
    @Environment(\.iconPickerInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        let hot = enabled && hovered
        Image(systemName: "trash")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink.opacity(enabled ? (hot ? 0.92 : 0.56) : 0.22))
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ink.opacity(enabled ? (hot ? 0.14 : 0.07) : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.12), value: hot)
            .onHover { hovered = $0 }
            .onTapGesture { if enabled { action() } }
            .editorPointer(enabled ? .link : nil)
            .help("Remove Icon")
            .accessibilityElement()
            .accessibilityLabel("Remove Icon")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// A single emoji cell. Kept lightweight (no per-cell Environment or pointer-style tracking bridges) so opening the
/// picker over 1,800+ catalog entries stays free of main-thread stalls.
private struct EmojiGridCell: View {
    let entry: EmojiCatalog.Entry
    let isCurrent: Bool
    let pitch: CGFloat
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        let tile = pitch - 3
        Text(entry.emoji)
            .font(.system(size: 20))
            .frame(width: pitch, height: pitch)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.17 : hovered ? 0.09 : 0))
                    .frame(width: tile, height: tile)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .help(entry.name)
    }
}

/// Emoji category bar at the foot of the Emoji tab with subtle hover pills.
private struct EmojiCategoryBar: View {
    let inset: CGFloat
    let onSelect: (EmojiCatalog.Category) -> Void
    @Environment(\.iconPickerInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EmojiCatalog.categories) { c in
                let hot = hovered == c.id
                Image(systemName: c.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ink.opacity(hot ? 0.90 : 0.48))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(hot ? 0.10 : 0))
                            .padding(.horizontal, 2)
                            .padding(.vertical, 2)
                    )
                    .contentShape(Rectangle())
                    .onHover { inside in hovered = inside ? c.id : (hovered == c.id ? nil : hovered) }
                    .onTapGesture { onSelect(c) }
                    .editorPointer(.link)
                    .help(c.id.capitalized)
                    .accessibilityElement()
                    .accessibilityLabel(c.id.capitalized)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onSelect(c) }
            }
        }
        .padding(.horizontal, inset - 2)
        .padding(.vertical, 4)
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

/// Esc closes the icon picker it sits in, as Arc's does (IconPickerEscape): a space's, a split's, a tab's or a folder's.
struct IconPickerEscapeWatch: NSViewRepresentable {
    /// What the search field shows: "" on the Image tab, which has none.
    var searchText = ""
    var clearSearch: () -> Void = {}

    func makeNSView(context: Context) -> IconPickerEscapeView { IconPickerEscapeView() }

    func updateNSView(_ view: IconPickerEscapeView, context: Context) {
        view.searchText = searchText
        view.clearSearch = clearSearch
    }
}

/// NSPopover makes its own window key only when the window it hangs from can't become key (AppKit's
/// showRelativeToRect:ofView:preferredEdge:, read on macOS 26). A browser window can, so it stays key under the picker
/// and Esc is that window's press: it never reached the popover's window, whose cancelOperation: is what closes a
/// popover on Esc. While this view is in a picker's window it sees the app's key presses first, and takes an Esc pressed
/// there or in a window the picker hangs from.
final class IconPickerEscapeView: NSView {
    var searchText = ""
    var clearSearch: () -> Void = {}
    private var monitor: Any?
    /// Every picker made: the one whose window is on screen is open (`cra://debug?iconPicker=`).
    private static let all = NSHashTable<IconPickerEscapeView>.weakObjects()

    override init(frame: NSRect) {
        super.init(frame: frame)
        Self.all.add(self)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let picker = window, picker.isVisible, let pressedIn = event.window,
              sequence(first: picker, next: { $0.parent }).contains(where: { $0 === pressedIn }) else { return event }
        let hasMarkedText = (pressedIn.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
        guard let outcome = IconPickerEscape.outcome(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue,
                                                     isRepeat: event.isARepeat, searchText: searchText,
                                                     hasMarkedText: hasMarkedText) else { return event }
        let place = pressedIn === picker ? "in the picker" : "in the window under it"
        switch outcome {
        case .close:
            CraLog.note("icon picker escape \(place): closes it")
            // The popover's window closes its popover (performClose:) on cancelOperation:, as a transient one does on Esc.
            picker.cancelOperation(nil)
        case .clearSearch:
            CraLog.note("icon picker escape \(place): clears the search")
            clearSearch()
        }
        return nil
    }

    /// `cra://debug?iconPicker=`: "shown search=<text>" while a picker is on screen, else "closed".
    static var readout: String {
        guard let open = all.allObjects.first(where: { $0.window?.isVisible == true }) else { return "closed" }
        return "shown search=\(open.searchText)"
    }

    /// The open picker's window: `cra://debug?key=…&target=iconPicker` types into its search field.
    static var shownWindow: NSWindow? { all.allObjects.lazy.compactMap(\.window).first { $0.isVisible } }
}

/// The Emoji and Icon tabs' search field, matching `SpaceStyleEditor`'s `HexField` ink treatment (no heavy blue ring).
struct IconPickerSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}
    @Environment(\.iconPickerInk) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = focused.wrappedValue
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink.opacity(active ? 0.72 : 0.44))
            TextField("Search", text: $text, prompt: Text("Search").foregroundStyle(ink.opacity(0.38)))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(ink.opacity(0.92))
                .focused(focused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(ink.opacity(0.45))
                }
                .buttonStyle(.plain)
                .editorPointer(.link)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ink.opacity(active ? 0.11 : 0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(ink.opacity(active ? 0.26 : 0.07), lineWidth: 1)
        )
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.12), value: active)
    }
}

/// The Icon tab: Arc's 56 glyphs first, then Cra's extras, as SF Symbols. Arc's Icon tab has no
/// search; Cra's searches every SF Symbol the Mac can draw (SFSymbolCatalog), by name and by the
/// SF Symbols app's keywords, and its menu browses them by category. A folder's picker is the same
/// grid on its own list, Arc's folder glyphs first (FolderIconPicker).
struct SpaceSymbolGrid: View {
    let current: String?
    @Binding var query: String
    var searchFocused: FocusState<Bool>.Binding
    /// The grid before anything is typed. Search results are always SF Symbols.
    let suggestions: [String]
    /// What draws a suggestion that isn't an SF Symbol (Arc's folder glyphs), and its name.
    let artwork: (String) -> (image: NSImage, title: String)?
    /// More folder icons' Apple Intelligence row, at the top while nothing is typed (FolderIconSuggestionService).
    let suggested: FolderIconSuggestions?
    var cellPitch: CGFloat = 31
    var gridInset: CGFloat = 12
    var barInset: CGFloat = 8
    let onPick: (String) -> Void
    @Environment(\.iconPickerInk) private var ink
    @State private var scope: SFSymbolCatalog.Scope
    @State private var scopeHovered = false

    /// Arc's order, then Cra's extras (`SpaceIcon.pickerSymbols`).
    static var symbols: [String] { SpaceIcon.pickerSymbols }

    /// `cra://debug?symbolPicker=`: what the grid shows while the Icon tab is on screen, nil when no
    /// picker is. A popover's onDisappear comes late, after its window has closed or even after the
    /// next picker's grid has appeared, so the open window decides, and a grid only clears its own. A grid with More
    /// folder icons' Apple Intelligence row ends in "intelligence=<asking|none|symbols>", read when asked, as the model
    /// answers later.
    static var readout: String? {
        guard IconPickerEscapeView.shownWindow != nil, let shown else { return nil }
        return shown.text + (shown.suggested.map { " intelligence=" + $0.readout } ?? "")
    }
    private static var shown: (grid: UUID, text: String, suggested: FolderIconSuggestions?)?
    @State private var id = UUID()

    private var catalog: SFSymbolCatalog { .mac }

    init(current: String?, query: Binding<String>, searchFocused: FocusState<Bool>.Binding,
         suggestions: [String] = SpaceSymbolGrid.symbols, artwork: @escaping (String) -> (image: NSImage, title: String)? = { _ in nil },
         suggested: FolderIconSuggestions? = nil, cellPitch: CGFloat = 31, gridInset: CGFloat = 12, barInset: CGFloat = 8,
         onPick: @escaping (String) -> Void) {
        self.current = current
        _query = query
        self.searchFocused = searchFocused
        self.suggestions = suggestions
        self.artwork = artwork
        self.suggested = suggested
        self.cellPitch = cellPitch
        self.gridInset = gridInset
        self.barInset = barInset
        self.onPick = onPick
        // Set here, not in onAppear: a scope set after the first frame counts as a change, and a
        // change scrolls the grid to the top, away from the current symbol.
        _scope = State(initialValue: SFSymbolCatalog.mac.openingScope(current: current, suggestions: suggestions))
    }

    var body: some View {
        // Searched once per pass. Hover lives in the cells, so moving the pointer over the grid
        // doesn't run it again.
        let results = catalog.pickerResults(query: query, scope: scope, suggestions: suggestions)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // Return picks the first match of a search.
                IconPickerSearchField(text: $query, focused: searchFocused) {
                    if let pick = catalog.returnPick(query: query, scope: scope, suggestions: suggestions) { onPick(pick) }
                }
                scopeMenu
            }
            .padding(.horizontal, barInset)
            .padding(.top, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellPitch), spacing: 0), count: 8), spacing: 0) {
                        if let row = suggestedRow {
                            Section {
                                // Ids of their own, so scrolling to the current symbol finds its cell in the grid.
                                ForEach(Array(row.enumerated()), id: \.offset) { _, name in
                                    SpaceSymbolCell(name: name, artwork: nil, isCurrent: name == current, pitch: cellPitch) { onPick(name) }
                                }
                            } header: {
                                AppleIntelligenceSymbolsHeader(asking: suggested?.state == .asking)
                            } footer: {
                                Rectangle().fill(ink.opacity(0.10)).frame(height: 0.5).padding(.vertical, 6)
                            }
                        }
                        ForEach(results, id: \.self) { name in
                            SpaceSymbolCell(name: name, artwork: artwork(name), isCurrent: name == current, pitch: cellPitch) { onPick(name) }
                        }
                    }
                    .padding(.horizontal, gridInset)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }
                // The scroller flashes once as the tab opens, so it shows there is more below the
                // first rows (Victor, 20 Nov 2026, PR #638).
                .scrollIndicatorsFlash(onAppear: true)
                .overlay {
                    if results.isEmpty { Text("No Symbols").font(.system(size: 13)).foregroundStyle(ink.opacity(0.45)) }
                }
                .onAppear {
                    if let symbol = FolderIconSuggestion.gridOpensOn(current: current, rowShown: suggestedRow != nil) {
                        proxy.scrollTo(symbol, anchor: .center)
                    }
                }
                .onChange(of: query) { scrollToTop(proxy, of: results) }
                .onChange(of: scope) { scrollToTop(proxy, of: results) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: results, initial: true) {
            Self.shown = (id, "scope=\(scopeName) search=\(query) count=\(results.count) first=\(results.first ?? "none")",
                          searching ? nil : suggested)
        }
        .onDisappear { if Self.shown?.grid == id { Self.shown = nil } }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The Apple Intelligence row's symbols while nothing is typed: empty while the model thinks, nil with no row.
    private var suggestedRow: [String]? {
        guard !searching, let state = suggested?.state else { return nil }
        switch state {
        case .asking: return []
        case .ready(let symbols): return symbols
        case .none: return nil
        }
    }

    private var scopeMenu: some View {
        Menu {
            Picker("Symbols", selection: $scope) {
                Label("Suggested", systemImage: "star").tag(SFSymbolCatalog.Scope.suggested)
                Label("All Symbols", systemImage: "square.grid.2x2").tag(SFSymbolCatalog.Scope.all)
                Divider()
                ForEach(catalog.categories) { c in
                    Label(c.title, systemImage: c.icon).tag(SFSymbolCatalog.Scope.category(c.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: scopeIcon).font(.system(size: 12.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 28, height: 28)
        .foregroundStyle(ink.opacity(scopeHovered ? 0.90 : 0.56))
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ink.opacity(scopeHovered ? 0.14 : 0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(ink.opacity(0.07), lineWidth: 1)
                )
        )
        .onHover { scopeHovered = $0 }
        .editorPointer(.link)
        .help("Symbol Category")
    }

    private var scopeIcon: String {
        switch scope {
        case .suggested: "star"
        case .all: "square.grid.2x2"
        case .category(let id): catalog.categories.first { $0.id == id }?.icon ?? "square.grid.2x2"
        }
    }

    private var scopeName: String {
        switch scope {
        case .suggested: "suggested"
        case .all: "all"
        case .category(let id): id
        }
    }

    private func scrollToTop(_ proxy: ScrollViewProxy, of results: [String]) {
        if let first = results.first { proxy.scrollTo(first, anchor: .top) }
    }
}

/// The Apple Intelligence row's title, with its sparkles and a spinner while the model thinks (Discussion #915's
/// mockup). Not "Suggested": that is the scope menu's default, with its star, in the same tab.
private struct AppleIntelligenceSymbolsHeader: View {
    let asking: Bool
    @Environment(\.iconPickerInk) private var ink

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold)).foregroundStyle(.purple)
            Text("Apple Intelligence").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.opacity(0.58))
            if asking { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(asking ? "Apple Intelligence, loading" : "Apple Intelligence")
    }
}

/// A cell of the Icon tab's grid. Hover is the cell's own state: in the grid it would rerun the
/// search for every cell the pointer crosses. Kept lightweight so large symbol grids open without stalling.
private struct SpaceSymbolCell: View {
    let name: String
    let artwork: (image: NSImage, title: String)?
    let isCurrent: Bool
    let pitch: CGFloat
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        let tile = pitch - 3
        glyph
            .foregroundStyle(Color.primary.opacity(isCurrent || hovered ? 0.94 : 0.78))
            .frame(width: pitch, height: pitch)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.17 : hovered ? 0.09 : 0))
                    .frame(width: tile, height: tile)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .help(artwork?.title ?? name)
            .accessibilityElement()
            .accessibilityLabel(artwork?.title ?? name)
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick() }
    }

    @ViewBuilder private var glyph: some View {
        if let artwork {
            // Arc's folder glyphs, at the size Arc's folder picker drew them.
            Image(nsImage: artwork.image).resizable().scaledToFit().frame(width: 14, height: 14)
        } else {
            SpaceSymbolImage(name: name, size: 13.5, weight: .medium)
        }
    }
}

extension SFSymbolCatalog {
    /// The symbols this Mac can draw. Built the first time the Icon tab opens.
    static let mac = SFSymbolCatalog(platform: .macOS, version: ProcessInfo.processInfo.operatingSystemVersion)
}

/// The Image tab (not in Arc): a PNG or SVG, or any picture, from a file chooser or dropped on the
/// stage. When a picture is set it shows a Closed / Open dock preview on the window's active theme
/// with bare icons (no tile boxes) and a quiet Replace button below.
struct SpaceImageTab: View {
    let current: Data?
    var palette: SpacePalette? = nil
    var normalizeSize: Bool = false
    var inset: CGFloat = 14
    let onPick: (Data) -> Void
    var onChoosing: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var targeted = false
    @State private var stageHovered = false
    @State private var buttonHovered = false
    @State private var failed = false

    private var compact: Bool { palette == nil }
    private var stageInk: Color { palette?.textPrimary ?? .primary }

    var body: some View {
        VStack(spacing: compact ? 10 : 12) {
            if let current {
                previewStage(for: current)
                replaceButton
                if failed {
                    errorCaption
                }
            } else {
                emptyDropPad
                if failed {
                    errorCaption
                }
            }
        }
        .padding(.horizontal, inset)
        .padding(.top, compact ? 12 : 14)
        .padding(.bottom, compact ? 12 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.18), value: current != nil)
    }

    /// Closed / Open dock preview on the window's currently active theme.
    private func previewStage(for data: Data) -> some View {
        let iconPoints: CGFloat = compact ? 24 : 26
        return ZStack {
            if let palette {
                SpaceBackground(palette: palette)
            } else {
                Color.primary.opacity(0.05)
            }
            HStack(spacing: 0) {
                dockPreviewSide(data: data, open: false, points: iconPoints)
                Rectangle()
                    .fill(stageInk.opacity(0.12))
                    .frame(width: 0.5, height: 56)
                dockPreviewSide(data: data, open: true, points: iconPoints)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial.opacity(0.85))
                    .overlay(
                        Label("Drop to replace", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    )
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(stageInk.opacity(targeted ? 0.50 : stageHovered ? 0.24 : 0.14),
                              lineWidth: targeted ? 1.5 : 0.75)
        )
        .scaleEffect(targeted ? 1.015 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.14), value: stageHovered)
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.14), value: targeted)
        .onHover { stageHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: handleDrop)
        .editorPointer(.link)
        .help("Click or drop a PNG or SVG to replace")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Space image preview. Click to replace.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    /// Bare dock icon floating on the active theme (no tile box), matching `SpaceCellView.refreshInk`.
    private func dockPreviewSide(data: Data, open: Bool, points: CGFloat) -> some View {
        let dark = palette?.isDark ?? (colorScheme == .dark)
        let inkNS: NSColor = palette != nil ? NSColor(stageInk) : .labelColor
        return VStack(spacing: 12) {
            if let image = SpaceIconImage.picture(data, points: points, open: open, ink: inkNS, dark: dark,
                                                  normalized: normalizeSize) {
                Image(nsImage: image)
                    .foregroundStyle(stageInk)
                    .saturation(open ? 1 : 0.2)
                    .opacity(open ? 1 : 0.45)
                    .frame(width: 32, height: 32)
            }
            Text(open ? "Open" : "Closed")
                .font(.system(size: 10.5, weight: open ? .semibold : .medium))
                .foregroundStyle(stageInk.opacity(open ? 0.86 : 0.54))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Quiet custom pill button below the preview stage, keeping the preview uncluttered.
    private var replaceButton: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .medium))
            Text("Choose Another…")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Color.primary.opacity(buttonHovered ? 0.92 : 0.72))
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            Capsule()
                .fill(Color.primary.opacity(buttonHovered ? 0.14 : 0.08))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(buttonHovered ? 0.14 : 0.07), lineWidth: 0.5))
        )
        .contentShape(Capsule())
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.12), value: buttonHovered)
        .onHover { buttonHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .editorPointer(.link)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Choose Another Image")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    /// Dotted drop pad echoing `SpaceStyleEditor`'s `ColorPad` when no picture is chosen yet.
    private var emptyDropPad: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(targeted ? 0.12 : stageHovered ? 0.08 : 0.04))
            DottedPadTexture(ink: .primary, opacity: 0.11)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(targeted ? 0.65 : stageHovered ? 0.34 : 0.20),
                              style: StrokeStyle(lineWidth: targeted ? 1.5 : 1, dash: [5, 4]))
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(Color.primary.opacity(stageHovered || targeted ? 0.14 : 0.08))
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(stageHovered || targeted ? 0.92 : 0.72))
                }
                .frame(width: 44, height: 44)
                VStack(spacing: 3) {
                    Text(targeted ? "Drop to use as icon" : "Drop a PNG or SVG")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.88))
                    Text("or click to choose a file")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.primary.opacity(0.46))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(targeted ? 1.015 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.14), value: stageHovered)
        .animation(reduceMotion || ReduceMotion.isOn ? nil : .easeOut(duration: 0.14), value: targeted)
        .onHover { stageHovered = $0 }
        .onTapGesture(perform: chooseImage)
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: handleDrop)
        .editorPointer(.link)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Choose or drop an image")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { chooseImage() }
    }

    private var errorCaption: some View {
        Text("That file isn't a picture Cra can read.")
            .font(.system(size: 11))
            .foregroundStyle(Color.red)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private func chooseImage() {
        failed = false
        onChoosing?(true)
        SpaceIconImage.choose(completion: onPick)
        onChoosing?(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            DispatchQueue.main.async {
                guard let url, let data = SpaceIconImage.normalized(from: url) else { failed = true; return }
                failed = false
                onPick(data)
            }
        }
        return true
    }
}

/// Subtle dotted grid echoing `SpaceStyleEditor`'s `ColorPad`.
private struct DottedPadTexture: View {
    let ink: Color
    let opacity: Double

    var body: some View {
        Canvas { ctx, s in
            var p = Path()
            for x in stride(from: 6.0, to: s.width, by: 6) {
                for y in stride(from: 6.0, to: s.height, by: 6) {
                    p.addEllipse(in: CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1))
                }
            }
            ctx.fill(p, with: .color(ink.opacity(opacity)))
        }
        .allowsHitTesting(false)
    }
}
