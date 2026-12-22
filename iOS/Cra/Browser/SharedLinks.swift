import CraCore
import UIKit

/// Links saved through the share extension ("Saved" in other apps' share sheets) wait in the App
/// Group's inbox; the browser takes them whenever it comes to the front.
extension BrowserViewController {
    static var shareInboxFolder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MobileShareInbox.appGroup)
    }

    /// `-CraFakeShare <url>`: a test puts a link in the inbox as the extension would, in the real
    /// App Group, before the browser looks.
    /// `-CraFakeShareTo` is `tabs`, `favorites` or `space:<id>`.
    /// `-CraDataDir fresh` is a fresh install, whose App Group holds no inbox either: the inbox outlived the data
    /// folder, so a UI test's share picker opened on the place the test before it saved to (a Mac Space, "Work"),
    /// and its link went there instead of to Tabs (ShareExtensionTests, #829).
    static func saveFakeShareForTest() {
        if LaunchOptions.value("CraDataDir") == "fresh", let folder = shareInboxFolder {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(MobileShareInbox.fileName))
        }
        guard let url = LaunchOptions.value("CraFakeShare"), let folder = shareInboxFolder else { return }
        let to = LaunchOptions.value("CraFakeShareTo") ?? ""
        var place = MobileShareInbox.Place.phone(MobileShareInbox.Destination(rawValue: to) ?? .tabs)
        if to.hasPrefix("space:"), let id = UUID(uuidString: String(to.dropFirst(6))) { place = .space(id) }
        MobileShareInbox.update(in: folder) { (inbox: inout MobileShareInbox) in
            inbox.save(url: url, title: L10n.tr("Shared page"), to: place, at: Date())
        }
    }

    /// Takes the links the share extension saved. One saved to a Mac Space is pinned there as the pin menu does,
    /// once the Mac's sidebar has been read this run; until then it waits in the inbox (a read is started, and its
    /// end takes it). A Space the Mac no longer has gets the link as a tab here instead.
    func takeSharedLinks() {
        guard let folder = Self.shareInboxFolder else { return }
        let canPin = SyncedSidebar.mac != nil
        guard let (links, waiting) = MobileShareInbox.update(in: folder, { (inbox: inout MobileShareInbox) in
            (inbox.take { $0.spaceID == nil || canPin }, !inbox.items.isEmpty)
        }) else { return }
        if waiting { SyncedSidebar.readAhead() }
        guard !links.isEmpty else { return }
        for link in links {
            switch link.place {
            case .phone(.tabs): store.add(url: link.url, title: link.title)
            case .phone(.favorites): favorites.add(url: link.url, title: link.title)
            case .space(let id):
                if !SyncedSidebar.pin(url: link.url, title: link.title, spaceID: id) { store.add(url: link.url, title: link.title) }
            }
        }
        refreshTabStack()
        if isSearching, sheet.text.isEmpty {
            sheet.setFavorites(favorites.value.shown().map { ($0, favicons.icon(for: $0.url)) })
        }
    }
}
