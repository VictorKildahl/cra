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
                Text("Icon").font(.system(size: 13, weight: .bold))
                if current != nil {
                    Button { onPick(nil) } label: {
                        Image(nsImage: Self.removeIcon)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove Icon")
                    .help("Remove Icon")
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
        .background(IconPickerEscapeWatch(searchText: query) { query = "" })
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
