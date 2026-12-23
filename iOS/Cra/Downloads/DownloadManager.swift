import Compression
import CraCore
import PassKit
import QuickLook
import SwiftUI
import UIKit
import WebKit

/// Downloads: files go to the app's Documents/Downloads (the Files app shows it), numbered when a
/// name is taken, and are listed in `downloads.json` (`MobileDownloads`). An incognito tab's download is listed only
/// while the app runs: the file is kept, but nothing on disk says where it came from (`MobileDownloads.saved`).
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()

    private(set) var list = MobileDownloads()
    private var listURL: URL?
    private var inFlight: [ObjectIdentifier: (file: URL, source: String, incognito: Bool)] = [:]
    /// Called on the main thread when a download has finished, with the web view it came from.
    var onFinish: ((MobileDownloads.Item, WKWebView?) -> Void)?

    static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func load(from directory: URL) {
        let url = directory.appendingPathComponent("downloads.json")
        listURL = url
        if let data = try? Data(contentsOf: url), let loaded = try? JSONDecoder().decode(MobileDownloads.self, from: data) { list = loaded }
    }

    private func save() {
        guard let listURL, let data = try? JSONEncoder().encode(list.saved) else { return }
        try? data.write(to: listURL, options: .atomic)
    }

    func file(for item: MobileDownloads.Item) -> URL {
        Self.folder.appendingPathComponent(item.name)
    }

    func remove(_ ids: Set<UUID>) {
        for item in list.items where ids.contains(item.id) { try? FileManager.default.removeItem(at: file(for: item)) }
        list.remove(ids)
        save()
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let taken = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? [])
        let name = MobileDownloads.fileName(suggested: suggestedFilename, mimeType: response.mimeType)
        let file = Self.folder.appendingPathComponent(MobileDownloads.freeName(for: name, taken: taken))
        // Only an incognito tab's page keeps its website data in memory (`WebPage`).
        let incognito = download.webView?.configuration.websiteDataStore.isPersistent == false
        inFlight[ObjectIdentifier(download)] = (file, response.url?.absoluteString ?? download.originalRequest?.url?.absoluteString ?? "",
                                                incognito)
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let done = inFlight.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: done.file.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let item = MobileDownloads.Item(name: done.file.lastPathComponent, source: done.source, date: Date(), bytes: bytes,
                                        incognito: done.incognito)
        list.add(item)
        save()
        onFinish?(item, download.webView)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let failed = inFlight.removeValue(forKey: ObjectIdentifier(download)) { try? FileManager.default.removeItem(at: failed.file) }
    }

    // MARK: Opening

    /// Opens a download: a Wallet pass, or a bundle of them, goes to Wallet; anything else is previewed.
    func open(_ item: MobileDownloads.Item, from presenter: UIViewController) {
        if let add = walletSheet(for: item) { return presenter.present(add, animated: true) }
        let url = file(for: item)
        let preview = QLPreviewController()
        let source = PreviewSource(url: url)
        preview.dataSource = source
        objc_setAssociatedObject(preview, &PreviewSource.key, source, .OBJC_ASSOCIATION_RETAIN)
        presenter.present(preview, animated: true)
    }

    /// The Add Pass sheet for a Wallet pass, or one Add Passes sheet for every pass in a bundle of them, as Safari shows
    /// (#2282). Nil when the file isn't one, holds no valid pass, is bigger than a bundle can be, or this device has no
    /// Wallet (an iPad without it: `PKAddPassesViewController` is nil there).
    func walletSheet(for item: MobileDownloads.Item) -> UIViewController? {
        let url = file(for: item)
        let passes: [Data]
        switch MobileDownloads.opening(forName: item.name) {
        case .walletPass:
            guard let data = try? Data(contentsOf: url) else { return nil }
            passes = [data]
        case .walletPasses:
            // Read only when it can be a bundle: a file in Downloads can be any size.
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) <= MobileDownloads.largestBundle,
                  let data = try? Data(contentsOf: url), let inside = WalletPassBundle.passes(in: data, inflate: Self.inflate) else { return nil }
            passes = inside
        case .preview:
            return nil
        }
        if LaunchOptions.fakesWallet { return Self.fakeWalletSheet(passes: passes.count) }
        let valid = passes.compactMap { try? PKPass(data: $0) }
        guard !valid.isEmpty else { return nil }
        return PKAddPassesViewController(passes: valid)
    }

    /// `-CraFakeWallet YES` (LaunchOptions.fakesWallet): the passes a test's file holds, offered in a plain alert.
    private static func fakeWalletSheet(passes: Int) -> UIViewController {
        let alert = UIAlertController(title: passes == 1 ? "Add 1 Pass" : "Add \(passes) Passes", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.tr("Cancel"), style: .cancel))
        return alert
    }

    /// A deflated entry of a bundle of passes undone into at most the size it said, plus one byte to tell one that comes
    /// out bigger (WalletPassBundle refuses it), so a bundle never unzips into more memory than it claims.
    static func inflate(_ deflated: Data, size: Int) -> Data? {
        guard size > 0, !deflated.isEmpty else { return size == 0 ? Data() : nil }
        var out = Data(count: size + 1)
        let written = out.withUnsafeMutableBytes { dst in
            deflated.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size + 1,
                                          src.bindMemory(to: UInt8.self).baseAddress!, deflated.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? out.prefix(size) : nil
    }
}

private final class PreviewSource: NSObject, QLPreviewControllerDataSource {
    static var key = 0
    let url: URL

    init(url: URL) { self.url = url }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
}

final class DownloadsModel: ObservableObject {
    @Published var items: [MobileDownloads.Item]
    var open: (MobileDownloads.Item) -> Void = { _ in }
    var done: () -> Void = {}

    init() { items = DownloadManager.shared.list.items }

    func remove(_ ids: Set<UUID>) {
        DownloadManager.shared.remove(ids)
        items = DownloadManager.shared.list.items
    }
}

/// Settings ▸ Downloads.
struct DownloadsView: View {
    @ObservedObject var model: DownloadsModel

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.items) { item in
                    Button { model.open(item) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).lineLimit(1).foregroundStyle(.primary)
                                Text(MobileDownloads.detail(for: item)).font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("download-row-\(item.name)")
                }
                .onDelete { offsets in model.remove(Set(offsets.map { model.items[$0].id })) }
            }
            .overlay {
                if model.items.isEmpty { Text(L10n.tr("No Downloads")).foregroundStyle(.secondary) }
            }
            .navigationTitle(L10n.tr("Downloads"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L10n.tr("Done")) { model.done() }.fontWeight(.semibold) } }
        }
    }
}
