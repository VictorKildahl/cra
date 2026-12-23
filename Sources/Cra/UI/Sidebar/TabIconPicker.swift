import AppKit
import SwiftUI

/// Change Icon… on a favorite or a tab's row (GitHub #640): Arc's Emoji | Icon picker, the one a space's
/// icon uses, with Cra's picture choice kept in it. What is picked becomes the tab's custom icon
/// (TabCustomIcon); Remove goes back to the site's icon. On Open folders on cards a group's Change Icon…
/// opens it too, in place of the folder symbols: what is picked becomes the group's icon (GroupIcon), and Remove goes
/// back to its first tab's logo; under More folder icons its Icon tab has the Apple Intelligence row
/// (FolderIconSuggestionService). The logo is only the icon a group starts with (#1426): Tab's Logo | Folder under the
/// group's picker puts Arc's folder back, the one that opens and closes, or the logo again, and the picker still opens
/// on a group that shows the folder picked.
@MainActor
enum TabIconPicker {
    /// The picker on screen, for scenarios.
    private(set) static weak var shown: NSPopover?

    static func show(for id: UUID, store: SidebarStore, favicons: FaviconCache, anchor: NSView, rect: NSRect) {
        let makerIcon: (String) -> Bool = { SpaceListView.makerIcon($0, group: id, store: store) != nil }
        guard let item = store.item(id), let content = anchor.window?.contentView,
              item.tab != nil || GroupIcon.picksLikeATab(item, item: { store.item($0) }, cards: store.settings.folderCards,
                                                                      siteIcons: store.settings.siteIconsOnFolders, makerIcon: makerIcon)
        else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        let set: (SpaceIcon) -> Void = { [weak popover] icon in
            apply(icon, to: id, store: store, favicons: favicons)
            popover?.performClose(nil)
        }
        let look: GroupLookPicker? = item.isFolder ? GroupLookPicker(
            look: item.groupShowsFolder == true ? .folder : item.groupIconKey == nil ? .logo : nil,
            logoName: item.groupMaker.map(makerIcon) == true ? L10n.tr("Extension") : L10n.tr("Tab's Logo")
        ) { [weak popover] choice in
            choose(choice, for: id, store: store, favicons: favicons)
            popover?.performClose(nil)
        } : nil
        let picker = SpaceIconPicker(current: "", currentSymbol: nil,
                                     onPick: { set(.emoji($0)) }, onPickSymbol: { set(.symbol($0)) },
                                     onPickImage: { set(.image($0)) }, onRemove: { set(.none) },
                                     suggested: item.isFolder ? FolderIconSuggestionService.shared.suggestions(for: id, store: store) : nil,
                                     footer: look.map { AnyView($0) })
        let host = NSHostingController(rootView: picker)
        host.sizingOptions = []
        host.preferredContentSize = NSSize(width: SpaceIconPicker.size.width,
                                           height: SpaceIconPicker.size.height + (look == nil ? 0 : SpaceIconPicker.footerHeight))
        popover.contentViewController = host
        popover.contentSize = host.preferredContentSize
        // Arc hangs it under the tile or the icon, its arrow pointing up at it.
        popover.show(relativeTo: anchor.convert(rect, to: content), of: content, preferredEdge: content.isFlipped ? .maxY : .minY)
        shown = popover
    }

    /// A pick: the tab's custom icon, or the group's, the one it had before thrown away.
    static func apply(_ icon: SpaceIcon, to id: UUID, store: SidebarStore, favicons: FaviconCache) {
        guard let item = store.item(id) else { return }
        if item.isFolder {
            if case .none = icon { return choose(.logo, for: id, store: store, favicons: favicons) }
            guard let key = favicons.importCustomIcon(icon) else { NSSound.beep(); return }
            return choose(.picked(key), for: id, store: store, favicons: favicons)
        }
        let old = item.tab?.customIconKey
        if case .none = icon {
            store.setCustomIcon(nil, for: id)
        } else {
            guard let key = favicons.importCustomIcon(icon) else { NSSound.beep(); return }
            store.setCustomIcon(key, for: id)
        }
        if let old { favicons.removeCustomIcon(old) }
    }

    /// A group's pick (GroupIcon.Choice), the icon it replaces thrown away.
    static func choose(_ choice: GroupIcon.Choice, for id: UUID, store: SidebarStore, favicons: FaviconCache) {
        if let dropped = store.chooseGroupIcon(choice, for: id) { favicons.removeCustomIcon(dropped) }
    }
}

/// Tab's Logo | Folder under a group's picker on cards (#1426): its first tab's logo, the icon it starts with, or Arc's
/// folder that opens and closes; on a group an extension made, Extension | Folder. Neither is on while an icon picked
/// shows.
private struct GroupLookPicker: View {
    enum Look: Hashable { case logo, folder }
    @State var look: Look?
    let logoName: String
    let onPick: (GroupIcon.Choice) -> Void

    var body: some View {
        Picker("", selection: $look) {
            Text(logoName).tag(Look?.some(.logo))
            Text(L10n.tr("Folder")).tag(Look?.some(.folder))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 220)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: look) { _, picked in
            if let picked { onPick(picked == .folder ? .folder : .logo) }
        }
    }
}

extension FaviconCache {
    /// A pick from Change Icon…'s picker (#640) as a custom icon: an emoji or a symbol drawn into a
    /// picture, or the picture itself. nil for Remove, and for what can't be drawn.
    func importCustomIcon(_ icon: SpaceIcon) -> String? {
        guard let prefix = TabCustomIcon.keyPrefix(for: icon) else { return nil }
        let image: NSImage?
        switch icon {
        case .emoji(let e):
            image = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
                let font = NSFont.systemFont(ofSize: 100)
                let text = NSAttributedString(string: e, attributes: [.font: font])
                let size = text.size()
                text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
                return true
            }
        case .symbol(let name):
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 96, weight: .medium).applying(.init(paletteColors: [.black])))
        case .image(let data):
            image = NSImage(data: data)
        case .none:
            image = nil
        }
        return image.flatMap { importCustomIcon($0, prefix: prefix) }
    }
}
