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
        if LaunchOptions.hangsServices {
            let held = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                MobileShareInbox.update(in: folder) { (_: inout MobileShareInbox) in
                    held.signal()
                    Thread.sleep(forTimeInterval: 600)
                }
            }
            held.wait()
        }
    }

    /// One look at the inbox at a time, off the main thread.
    private static let inboxQueue = DispatchQueue(label: "dk.kildahl.cra.share-inbox", qos: .userInitiated)

    /// Takes the links the share extension saved. One saved to a Mac Space is pinned there as the pin menu does,
    /// once the Mac's sidebar has been read this run; until then it waits in the inbox (a read is started, and its
    /// end takes it). A Space the Mac no longer has gets the link as a tab here instead.
    /// The inbox is read in the background: finding and locking it asks other processes, and one that never let go of it
    /// froze Cra as it opened (#2479).
    func takeSharedLinks() {
        let canPin = SyncedSidebar.mac != nil
        Self.inboxQueue.async {
            guard let folder = Self.shareInboxFolder, MobileShareInbox.hasLinks(in: folder),
                  let (links, waiting) = MobileShareInbox.update(in: folder, { (inbox: inout MobileShareInbox) in
                      (inbox.take { $0.spaceID == nil || canPin }, !inbox.items.isEmpty)
                  }) else { return }
            DispatchQueue.main.async { [weak self] in self?.place(links, waiting: waiting) }
        }
    }

    private func place(_ links: [MobileShareInbox.Item], waiting: Bool) {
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
