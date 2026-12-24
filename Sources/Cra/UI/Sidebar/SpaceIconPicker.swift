import AppKit
import SwiftUI

/// Arc 1.171's space icon picker (SpaceIconPickerState): a popover under the header's icon with
/// Emoji / Icon tabs and a trash button, a search field, an 8-wide grid that opens on the current
/// emoji's row, and a category bar. Measured from 2x captures (1 Nov): content 272 × 272 pt,
/// cells on a 31 pt pitch, the current emoji on a 27.5 pt rounded tile. A folder's under More folder icons is the same
/// picker with its Icon tab on the folder's list and a footer (FolderIconPicker.showMore).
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
    /// The picture takes the theme's ink, as a symbol does (Space.iconImageTinted), and the switch that changes it.
    var currentImageTinted = false
    var onTintImage: ((Bool) -> Void)? = nil
    let onRemove: () -> Void
    /// Return in the Icon tab's search, after its pick: the user is done, where a click may be one of several tries.
    var onReturn: () -> Void = {}
    /// The Icon tab's grid before anything is typed, and what draws a cell that isn't an SF Symbol: a folder's opens on
    /// Arc's folder glyphs (FolderIconPick.pickerSuggestions), as Arc's folder picker does.
    var symbolSuggestions: [String] = SpaceSymbolGrid.symbols
    var symbolArtwork: (String) -> (image: NSImage, title: String)? = { _ in nil }
    /// More folder icons' Apple Intelligence row over the Icon tab's grid, for a folder or a group
    /// (FolderIconSuggestionService).
    var suggested: FolderIconSuggestions? = nil
    /// Under both tabs: a folder's Inside Folder | Replace Folder (More folder icons).
    var footer: AnyView? = nil

    /// The width the footer's control needs.
    var footerWidth: CGFloat = 0

    static let footerHeight: CGFloat = 40

    /// The picker's size, for the popover it opens in. Wider than Arc's only for tabs or a footer that need it
    /// (`IconPickerWidth`).
    var size: NSSize { NSSize(width: width, height: 272 + (footer == nil ? 0 : Self.footerHeight)) }

    private var width: CGFloat {
        IconPickerWidth.fitting(header: tabsWidth + Self.trashGap + 16, footer: footerWidth)
    }

    private static let trashGap: CGFloat = 14

    private var tabTitles: [String] { [L10n.tr("Emoji"), L10n.tr("Icon")] + (showsImage ? [L10n.tr("Image")] : []) }

    private var tabsWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        return IconPickerWidth.tabs(labels: tabTitles.map { ($0 as NSString).size(withAttributes: [.font: font]).width },
                                    standard: showsImage ? 160 : 108)
    }

    @State private var tab = 0
    @State private var query = ""
    @State private var symbolQuery = ""
    @State private var hovered: String?
    /// The emoji whose skin tones are open under it.
    @State private var tonesOf: EmojiCatalog.Entry?
    /// What was picked here, highlighted instead of the icon it opened with: a space's picker stays open after a pick (#2320).
    @State private var picked: SpaceIcon?
    @FocusState private var searchFocused: Bool

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(31), spacing: 0), count: IconPickerWidth.columns(in: width))
    }

    private var shownEmoji: String { picked.map(\.emoji) ?? current }
    private var shownSymbol: String? { picked.map(\.symbol) ?? currentSymbol }
    private var shownImage: Data? { picked.map(\.image) ?? currentImage }

    private func pick(_ icon: SpaceIcon) {
        picked = icon
        switch icon {
        case .emoji(let emoji): onPick(emoji)
        case .symbol(let name): onPickSymbol(name)
        case .image, .none: break
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Self.trashGap) {
                Picker("", selection: $tab) {
                    ForEach(Array(tabTitles.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: tabsWidth)
                Button(action: onRemove) {
                    Image(systemName: "trash").font(.system(size: 14, weight: .regular))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .help(L10n.tr("Remove Icon"))
            }
            .padding(.top, 13.5)
            if tab == 0 {
                IconPickerSearchField(text: $query, focused: $searchFocused).padding(.horizontal, 8).padding(.top, 9.5)
                emojiGrid
            } else if tab == 1 {
                SpaceSymbolGrid(current: shownSymbol, query: $symbolQuery, searchFocused: $searchFocused,
                                suggestions: symbolSuggestions, artwork: symbolArtwork, suggested: suggested, columnCount: columns.count, onPick: { pick(.symbol($0)) },
                                onReturn: onReturn)
            } else {
                SpaceImageTab(current: shownImage, tinted: currentImageTinted, onPick: onPickImage, onTint: onTintImage)
            }
            if let footer {
                Divider()
                footer.frame(height: Self.footerHeight - 1)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(IconPickerEscapeWatch(searchText: tab == 0 ? query : tab == 1 ? symbolQuery : "", clearSearch: {
            query = ""
            symbolQuery = ""
        }, showsTones: tonesOf != nil, closeTones: { tonesOf = nil }))
        .onAppear {
            tab = currentImage != nil ? 2 : (currentSymbol == nil ? 0 : 1)
            searchFocused = true
        }
        .onChange(of: tab) { _, tab in
            tonesOf = nil
            searchFocused = tab != 2
        }
        .onChange(of: picked, initial: true) { Self.chosenShown = shownSymbol ?? (shownEmoji.isEmpty ? "none" : shownEmoji) }
    }

    /// `cra://debug?spaceIconPick=`: the icon highlighted in the open picker, or "closed", and a click on one in its grid.
    static var chosenReadout: String { IconPickerEscapeView.shownWindow == nil ? "closed" : chosenShown }
    private static var chosenShown = "none"
    static func debugPick(_ name: String) {
        if EmojiCatalog.all.contains(where: { $0.emoji == name }) { debugClick?(name) } else { SpaceSymbolGrid.debugClick?(name) }
    }

    /// `cra://debug?emojiPicker=`: what the Emoji tab's grid shows for what is typed, nil when no picker is on screen.
    /// As SpaceSymbolGrid.readout, the open window decides: a popover's onDisappear comes late.
    static var emojiReadout: String? { IconPickerEscapeView.shownWindow == nil ? nil : emojiShown }
    private static var emojiShown: String?

    /// `cra://debug?emojiTones=`: the skin tones open over the picker, and a click on an emoji in the strip or the grid.
    static var tonesReadout: String {
        IconPickerEscapeView.shownWindow == nil ? "closed" : tonesShown.isEmpty ? "none" : tonesShown.joined(separator: ",")
    }
    private static var tonesShown: [String] = []
    private(set) static var debugClick: ((String) -> Void)?

    private func click(_ emoji: String) {
        if tonesOf?.tones.contains(emoji) == true { return pickTone(emoji) }
        if let entry = EmojiCatalog.all.first(where: { $0.emoji == emoji }) { click(entry) }
    }

    /// Arc's: an emoji that comes in skin tones opens them, any other is picked.
    private func click(_ e: EmojiCatalog.Entry) {
        if e.hasTones { tonesOf = e } else { pick(.emoji(e.emoji)) }
    }

    private func pickTone(_ emoji: String) {
        tonesOf = nil
        pick(.emoji(emoji))
    }

    private var emojiGrid: some View {
        let found = EmojiCatalog.search(query)
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 0) {
                        if query.isEmpty {
                            // One run across the categories, as in Arc (its 🐦 opens in the second column).
                            ForEach(EmojiCatalog.all, id: \.self) { e in cell(e).id(e.emoji) }
                        } else {
                            ForEach(found, id: \.self) { e in cell(e) }
                        }
                    }
                    .padding(.horizontal, 11)
                }
                .padding(.top, 8.5)
                .onAppear { proxy.scrollTo(rowAnchor(shownEmoji), anchor: .top) }
                .onAppear { Self.debugClick = { click($0) } }
                .onChange(of: tonesOf, initial: true) { _, entry in Self.tonesShown = entry?.tones ?? [] }
                .onChange(of: query, initial: true) { _, query in
                    tonesOf = nil
                    Self.emojiShown = "search=\(query) count=\(found.count) first=\(found.first?.emoji ?? "none")"
                }
                Divider().padding(.horizontal, 11)
                HStack(spacing: 0) {
                    ForEach(EmojiCatalog.categories) { c in
                        Button {
                            query = ""
                            proxy.scrollTo(c.entries.first?.emoji, anchor: .top)
                        } label: {
                            Image(systemName: c.symbol).font(.system(size: 13)).frame(width: 31, height: 30)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }

    private func cell(_ e: EmojiCatalog.Entry) -> some View {
        EmojiCell(emoji: e.emoji, size: NSSize(width: 31, height: 31.5), isCurrent: e.isShown(by: shownEmoji), hovered: $hovered) { click(e) }
            .help(e.name)
            // Only the clicked cell carries a popover, not every one of the grid's.
            .overlay {
                if tonesOf == e {
                    Color.clear.allowsHitTesting(false)
                        .popover(isPresented: Binding { tonesOf == e } set: { if !$0, tonesOf == e { tonesOf = nil } }, arrowEdge: .bottom) {
                            EmojiToneStrip(tones: e.tones, current: shownEmoji, onPick: pickTone)
                        }
                }
            }
    }

    /// The grid opens with the current emoji's row at the top; rows are 8 wide, so that is the
    /// first emoji of its row.
    private func rowAnchor(_ emoji: String) -> String? {
        guard let i = EmojiCatalog.all.firstIndex(where: { $0.isShown(by: emoji) }) else { return nil }
        return EmojiCatalog.all[i - i % 8].emoji
    }
}

/// An emoji in the grid or among its skin tones, on a 27.5 pt tile while it is the current one or under the pointer.
private struct EmojiCell: View {
    let emoji: String
    let size: NSSize
    let isCurrent: Bool
    @Binding var hovered: String?
    let onClick: () -> Void

    var body: some View {
        Text(emoji)
            .font(.system(size: 21))
            .frame(width: size.width, height: size.height)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.16 : hovered == emoji ? 0.08 : 0))
                    .frame(width: 27.5, height: 27.5)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 ? emoji : (hovered == emoji ? nil : hovered) }
            .onTapGesture(perform: onClick)
    }
}

/// An emoji's skin tones, the default first, in a popover under it. Arc's, measured in #2320's picture against its 272 pt
/// picker: 198 × 37 pt, six cells on a 32 pt pitch, the grid's emoji and hover tile.
private struct EmojiToneStrip: View {
    let tones: [String]
    let current: String
    let onPick: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tones, id: \.self) { tone in
                EmojiCell(emoji: tone, size: NSSize(width: 32, height: 37), isCurrent: tone == current, hovered: $hovered) { onPick(tone) }
            }
        }
        .padding(.horizontal, 3)
        .fixedSize()
    }
}

/// Esc closes the icon picker it sits in, as Arc's does (IconPickerEscape): a space's, a split's, a tab's or a folder's.
struct IconPickerEscapeWatch: NSViewRepresentable {
    /// What the search field shows: "" on the Image tab, which has none.
    var searchText = ""
    /// No default: with one, a trailing closure meant for it went to `closeTones`, and Esc left a folder's search as it was.
    var clearSearch: () -> Void
    var showsTones = false
    var closeTones: () -> Void = {}

    func makeNSView(context: Context) -> IconPickerEscapeView { IconPickerEscapeView() }

    func updateNSView(_ view: IconPickerEscapeView, context: Context) {
        view.searchText = searchText
        view.clearSearch = clearSearch
        view.showsTones = showsTones
        view.closeTones = closeTones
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
    var showsTones = false
    var closeTones: () -> Void = {}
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
                                                     hasMarkedText: hasMarkedText, showsTones: showsTones) else { return event }
        let place = pressedIn === picker ? "in the picker" : "in the window under it"
        switch outcome {
        case .close:
            CraLog.note("icon picker escape \(place): closes it")
            // The popover's window closes its popover (performClose:) on cancelOperation:, as a transient one does on Esc.
            picker.cancelOperation(nil)
        case .clearSearch:
            CraLog.note("icon picker escape \(place): clears the search")
            clearSearch()
        case .closeTones:
            CraLog.note("icon picker escape \(place): closes the skin tones")
            closeTones()
        }
        return nil
    }

    /// `cra://debug?iconPicker=`: "shown search=<text>" while a picker is on screen, else "closed".
    static var readout: String {
        guard let open = all.allObjects.first(where: { $0.window?.isVisible == true }) else { return "closed" }
        return "shown search=\(open.searchText)"
    }

    /// `cra://debug?iconPickerSize=`: the open popover's content size, the picker's in it, and the first and last point
    /// across that Emoji | Icon | Image takes.
    static var sizeReadout: String {
        guard let open = all.allObjects.first(where: { $0.window?.isVisible == true }) else { return "closed" }
        func size(_ view: NSView) -> String { "\(Int(view.bounds.width.rounded()))x\(Int(view.bounds.height.rounded()))" }
        func tabs(under view: NSView) -> NSSegmentedControl? {
            (view as? NSSegmentedControl) ?? view.subviews.lazy.compactMap { tabs(under: $0) }.first
        }
        guard let content = sequence(first: open as NSView, next: \.superview).first(where: { $0.nextResponder is NSViewController }),
              let tabs = tabs(under: content) else { return "no tabs" }
        let across = tabs.convert(tabs.bounds, to: open)
        return "popover=\(size(content)) picker=\(size(open)) tabs=\(Int(across.minX.rounded()))-\(Int(across.maxX.rounded()))"
    }

    /// The open picker's window: `cra://debug?key=…&target=iconPicker` types into its search field.
    static var shownWindow: NSWindow? { all.allObjects.lazy.compactMap(\.window).first { $0.isVisible } }
}

/// The Emoji and Icon tabs' search field. Only one is on screen at a time, so they share the focus.
struct IconPickerSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            TextField(L10n.tr("Search"), text: $text).textFieldStyle(.plain).font(.system(size: 13)).focused(focused)
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(focused.wrappedValue ? 0.75 : 0), lineWidth: 3))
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
    let onPick: (String) -> Void
    let onReturn: () -> Void
    @State private var scope: SFSymbolCatalog.Scope
    /// A click on a symbol of the grid on screen (SpaceIconPicker.debugPick).
    fileprivate(set) static var debugClick: ((String) -> Void)?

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

    private let columnCount: Int

    init(current: String?, query: Binding<String>, searchFocused: FocusState<Bool>.Binding,
         suggestions: [String] = SpaceSymbolGrid.symbols, artwork: @escaping (String) -> (image: NSImage, title: String)? = { _ in nil },
         suggested: FolderIconSuggestions? = nil, columnCount: Int = 8, onPick: @escaping (String) -> Void, onReturn: @escaping () -> Void = {}) {
        self.current = current
        _query = query
        self.searchFocused = searchFocused
        self.suggestions = suggestions
        self.artwork = artwork
        self.suggested = suggested
        self.columnCount = columnCount
        self.onPick = onPick
        self.onReturn = onReturn
        // Set here, not in onAppear: a scope set after the first frame counts as a change, and a
        // change scrolls the grid to the top, away from the current symbol.
        _scope = State(initialValue: SFSymbolCatalog.mac.openingScope(current: current, suggestions: suggestions))
    }

    var body: some View {
        // Searched once per pass. Hover lives in the cells, so moving the pointer over the grid
        // doesn't run it again.
        let results = catalog.pickerResults(query: query, scope: scope, suggestions: suggestions)
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                // Return picks the first match of a search.
                IconPickerSearchField(text: $query, focused: searchFocused) {
                    guard let pick = catalog.returnPick(query: query, scope: scope, suggestions: suggestions) else { return }
                    onPick(pick)
                    onReturn()
                }
                scopeMenu
            }
            .padding(.horizontal, 8)
            .padding(.top, 9.5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(31), spacing: 0), count: columnCount), spacing: 0) {
                        if let row = suggestedRow {
                            Section {
                                // Ids of their own, so scrolling to the current symbol finds its cell in the grid.
                                ForEach(Array(row.enumerated()), id: \.offset) { _, name in
                                    SpaceSymbolCell(name: name, artwork: nil, isCurrent: name == current) { onPick(name) }
                                }
                            } header: {
                                AppleIntelligenceSymbolsHeader(asking: suggested?.state == .asking)
                            } footer: {
                                Divider().padding(.vertical, 5)
                            }
                        }
                        ForEach(results, id: \.self) { name in
                            SpaceSymbolCell(name: name, artwork: artwork(name), isCurrent: name == current) { onPick(name) }
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                }
                // The scroller flashes once as the tab opens, so it shows there is more below the
                // first rows (Victor, 20 Nov 2026, PR #638).
                .scrollIndicatorsFlash(onAppear: true)
                .overlay {
                    if results.isEmpty { Text(L10n.tr("No Symbols")).font(.system(size: 13)).foregroundStyle(.secondary) }
                }
                .onAppear {
                    Self.debugClick = { name in if results.contains(name) { onPick(name) } }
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
            Picker(L10n.tr("Symbols"), selection: $scope) {
                Label(L10n.tr("Suggested"), systemImage: "star").tag(SFSymbolCatalog.Scope.suggested)
                Label(L10n.tr("All Symbols"), systemImage: "square.grid.2x2").tag(SFSymbolCatalog.Scope.all)
                Divider()
                ForEach(catalog.categories) { c in
                    Label(c.title, systemImage: c.icon).tag(SFSymbolCatalog.Scope.category(c.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: scopeIcon).font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 27, height: 27)
        .foregroundStyle(.secondary)
        .help(L10n.tr("Symbol Category"))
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

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold)).foregroundStyle(.purple)
            Text(L10n.tr("Apple Intelligence")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            if asking { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(asking ? L10n.tr("Apple Intelligence, loading") : L10n.tr("Apple Intelligence"))
    }
}

/// A cell of the Icon tab's grid. Hover is the cell's own state: in the grid it would rerun the
/// search for every cell the pointer crosses.
private struct SpaceSymbolCell: View {
    let name: String
    let artwork: (image: NSImage, title: String)?
    let isCurrent: Bool
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        glyph
            .foregroundStyle(.primary)
            .frame(width: 31, height: 31)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(isCurrent ? 0.16 : hovered ? 0.1 : 0))
                    .frame(width: 29, height: 29)
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: pick)
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { pick() }
    }

    /// Arc's name for a glyph of its own ("shapes"), not the SF Symbol it is stored under.
    private var label: String { artwork?.title ?? ArcSpaceIcon.ionicon(forSymbol: name) ?? name }

    @ViewBuilder private var glyph: some View {
        if let artwork {
            // Arc's folder glyphs, at the size Arc's folder picker drew them.
            Image(nsImage: artwork.image).resizable().scaledToFit().frame(width: 14, height: 14)
        } else {
            SpaceSymbolImage(name: name, size: 13, weight: .medium)
        }
    }
}

extension SFSymbolCatalog {
    /// The symbols this Mac can draw. Built the first time the Icon tab opens.
    static let mac = SFSymbolCatalog(platform: .macOS, version: ProcessInfo.processInfo.operatingSystemVersion)
}

/// The Image tab (not in Arc): a PNG or SVG, or any picture, from a file chooser or dropped on the
/// tile. It is scaled down once and kept in the space, so the original file can go.
struct SpaceImageTab: View {
    let current: Data?
    var tinted = false
    let onPick: (Data) -> Void
    var onTint: ((Bool) -> Void)? = nil
    @State private var targeted = false
    @State private var failed = false
    @State private var tintOn: Bool?

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.25),
                                  style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: current == nil ? [5, 4] : []))
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                if let current, let image = SpaceIconImage.image(current, points: 64, template: tintOn ?? tinted) {
                    Image(nsImage: image).foregroundStyle(.primary)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 22, weight: .regular)).foregroundStyle(.secondary)
                        Text(L10n.tr("Drop a PNG or SVG here")).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 120, height: 120)
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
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
            Button(current == nil ? L10n.tr("Choose Image…") : L10n.tr("Choose Another…")) {
                failed = false
                SpaceIconImage.choose(completion: onPick)
            }
            if current != nil, let onTint {
                // In the theme's ink, as the symbols are; a one-colour picture starts that way.
                Toggle(L10n.tr("Tint with theme"), isOn: Binding(get: { tintOn ?? tinted }, set: { tintOn = $0; onTint($0) }))
                    .toggleStyle(.checkbox).font(.system(size: 12))
            }
            Text(failed ? L10n.tr("That file isn't a picture Cra can read.")
                 : (tintOn ?? tinted) ? L10n.tr("Drawn in the theme's colour, as the symbols are.") : L10n.tr("Shown in full colour when the space is open, faded when it isn't."))
                .font(.system(size: 11))
                .foregroundStyle(failed ? Color.red : Color.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(.top, 6)
    }
}
