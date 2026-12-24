import AppKit
import SwiftUI

/// Change Icon… on a folder: Arc's folder icon picker (an "Icon" title, Remove while the folder has one, and its 24
/// glyphs eight to a row), with the search a space's Icon tab has (Cra's own, asked for on PR #1185). The grid opens
/// on Arc's glyphs, then the space picker's symbols so a folder can match its space; typing searches every SF Symbol
/// the Mac can draw, Return picks the first match, and the menu beside the field browses them by category.
struct FolderIconPicker: View {
    let current: FolderIconPick?
    let onPick: (FolderIconPick?) -> Void
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    static let size = NSSize(width: 272, height: 272)

    private static let removeIcon: NSImage = {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="black" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/></svg>"#
        guard let image = NSImage(data: Data(svg.utf8)) else {
            preconditionFailure("Invalid folder icon removal artwork")
        }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(L10n.tr("Icon")).font(.system(size: 13, weight: .bold))
                if current != nil {
                    Button { onPick(nil) } label: {
                        Image(nsImage: Self.removeIcon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("Remove Icon"))
                    .help(L10n.tr("Remove Icon"))
                }
            }
            .frame(height: 18)
            .padding(.top, 13.5)
            SpaceSymbolGrid(current: current?.pickerID, query: $query, searchFocused: $searchFocused,
                            suggestions: FolderIconPick.pickerSuggestions, artwork: Self.artwork) { id in
                if let pick = FolderIconPick(pickerID: id) { onPick(pick) }
            }
        }
        .foregroundStyle(.primary)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(IconPickerEscapeWatch(searchText: query, clearSearch: { query = "" }))
        .onAppear { searchFocused = true }
    }

    /// Arc's glyphs are the folder's own artwork; every other cell is an SF Symbol.
    private static func artwork(_ id: String) -> (image: NSImage, title: String)? {
        guard case .arc(let symbol)? = FolderIconPick(pickerID: id) else { return nil }
        return (symbol.image, symbol.title)
    }

    @MainActor
    static func show(current: FolderIconPick?, anchor: NSView, rect: NSRect, onPick: @escaping (FolderIconPick?) -> Void) {
        guard let content = anchor.window?.contentView else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let picker = FolderIconPicker(current: current) { [weak popover] pick in
            onPick(pick)
            popover?.performClose(nil)
        }
        let host = NSHostingController(rootView: picker)
        host.sizingOptions = []
        host.preferredContentSize = size
        popover.contentViewController = host
        popover.contentSize = host.preferredContentSize
        popover.show(relativeTo: anchor.convert(rect, to: content), of: content,
                     preferredEdge: content.isFlipped ? .maxY : .minY)
    }
}

extension FolderIconPicker {
    /// Change Icon… on a folder under Settings ▸ Tabs ▸ "More folder icons" (FolderIconLook): a tab's Emoji | Icon picker,
    /// as a group's on Open folders on cards opens (#1260). It opens on the Emoji tab while the folder has no icon or an
    /// emoji, as that one does. Its Icon tab is this picker's grid, Arc's 24 glyphs first and the search over every SF
    /// Symbol, with the Apple Intelligence row over it (FolderIconSuggestionService), and Inside Folder | Replace
    /// Folder sits under both tabs. A pick is the folder's icon and closes the picker; the place changes at once and keeps
    /// it open; Remove goes back to the plain folder.
    @MainActor
    static func showMore(for id: UUID, store: SidebarStore, anchor: NSView, rect: NSRect) {
        guard let item = store.item(id), let content = anchor.window?.contentView else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let set: (FolderIconPick?) -> Void = { [weak popover] pick in
            store.setFolderIconPick(pick, for: id)
            popover?.performClose(nil)
        }
        let current = item.folderIconPick
        var emoji = "", symbol: String?
        switch current {
        case .emoji(let e)?: emoji = e
        case .arc?, .system?: symbol = current?.pickerID
        case nil: break
        }
        let place = FolderIconPlacePicker(replaces: item.folderIconReplaces == true) { store.setFolderIconReplaces($0, for: id) }
        let picker = SpaceIconPicker(current: emoji, currentSymbol: symbol, showsImage: false,
                                     onPick: { set(.emoji($0)) },
                                     onPickSymbol: { if let pick = FolderIconPick(pickerID: $0) { set(pick) } },
                                     onRemove: { set(nil) },
                                     symbolSuggestions: FolderIconPick.pickerSuggestions, symbolArtwork: artwork,
                                     suggested: FolderIconSuggestionService.shared.suggestions(for: id, store: store),
                                     footer: AnyView(place), width: IconPickerWidth.fitting(footer: place.width))
        let host = NSHostingController(rootView: picker)
        host.sizingOptions = []
        host.preferredContentSize = NSSize(width: picker.width, height: SpaceIconPicker.size.height + SpaceIconPicker.footerHeight)
        popover.contentViewController = host
        popover.contentSize = host.preferredContentSize
        popover.show(relativeTo: anchor.convert(rect, to: content), of: content,
                     preferredEdge: content.isFlipped ? .maxY : .minY)
    }
}

/// Inside Folder | Replace Folder under a folder's picker (More folder icons, Discussion #915's mockup): the icon on the
/// folder's front, as in Arc, or alone in the folder's place.
private struct FolderIconPlacePicker: View {
    @State var replaces: Bool
    let onChange: (Bool) -> Void

    private var insideTitle: String { L10n.tr("Inside Folder") }
    private var replaceTitle: String { L10n.tr("Replace Folder") }

    var width: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let longestTitle = [insideTitle, replaceTitle].map {
            ($0 as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 0
        // Both segments need room for the longer label in its selected state.
        return max(220, 2 * (ceil(longestTitle) + 14))
    }

    var body: some View {
        FolderIconSegments(titles: [insideTitle, replaceTitle], width: width,
                           replaces: replaces) { on in
            replaces = on
            onChange(on)
        }
        .frame(width: width, height: 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FolderIconSegments: NSViewRepresentable {
    let titles: [String]
    let width: CGFloat
    let replaces: Bool
    let onChange: (Bool) -> Void

    final class Coordinator: NSObject {
        var onChange: (Bool) -> Void

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
        }

        @objc func select(_ sender: NSSegmentedControl) {
            onChange(sender.selectedSegment == 1)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: titles, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.select(_:)))
        control.segmentDistribution = .fillEqually
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.onChange = onChange
        for (index, title) in titles.enumerated() {
            control.setLabel(title, forSegment: index)
            // A point goes to the line between the two.
            control.setWidth((width - 1) / 2, forSegment: index)
        }
        control.selectedSegment = replaces ? 1 : 0
    }
}
