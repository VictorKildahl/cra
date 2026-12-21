import Foundation

/// `downloads.json` in the iPhone app's data folder: what was downloaded, newest first. The files
/// themselves are in the app's Documents/Downloads, which the Files app shows.
public struct MobileDownloads: Codable, Equatable {
    public struct Item: Codable, Equatable, Identifiable {
        public var id: UUID
        /// The file's name in the Downloads folder.
        public var name: String
        public var source: String
        public var date: Date
        public var bytes: Int64
        /// From an incognito tab: listed while the app runs, never written to downloads.json (`saved`), as on the
        /// Mac (#899). Not encoded.
        public var incognito = false

        public init(id: UUID = UUID(), name: String, source: String, date: Date, bytes: Int64, incognito: Bool = false) {
            self.id = id
            self.name = name
            self.source = source
            self.date = date
            self.bytes = bytes
            self.incognito = incognito
        }

        private enum CodingKeys: String, CodingKey { case id, name, source, date, bytes }
    }

    public var items: [Item] = []

    public init() {}

    private enum CodingKeys: String, CodingKey { case items }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
    }

    public mutating func add(_ item: Item) {
        items.insert(item, at: 0)
    }

    public mutating func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
    }

    /// What downloads.json keeps: never an incognito tab's download.
    public var saved: MobileDownloads {
        var kept = self
        kept.items.removeAll(where: \.incognito)
        return kept
    }

    /// A name no file in the folder has yet. Arc Search numbers a repeated download instead of
    /// overwriting it: "report.pdf", then "report 2.pdf", "report 3.pdf".
    public static func freeName(for suggested: String, taken: Set<String>) -> String {
        let clean = safeName(suggested)
        guard taken.contains(clean) else { return clean }
        let url = URL(fileURLWithPath: clean)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? clean : String(clean.dropLast(ext.count + 1))
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }

    /// A file name with nothing that could leave the folder or hide the file.
    public static func safeName(_ suggested: String) -> String {
        var name = suggested.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? L10n.tr("Download") : name
    }

    /// A row's second line: where it came from and how big it is.
    public static func detail(for item: Item) -> String {
        let host = URL(string: item.source)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? ""
        let size = ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)
        return host.isEmpty ? size : "\(host) · \(size)"
    }

    public enum Opening: Equatable {
        /// A Wallet pass: offered to Wallet.
        case walletPass
        /// A bundle of Wallet passes: offered to Wallet together.
        case walletPasses
        /// Anything else: previewed.
        case preview
    }

    public static func opening(forName name: String) -> Opening {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "pkpass": .walletPass
        case "pkpasses": .walletPasses
        default: .preview
        }
    }

    /// What a finished download does on its own. Safari puts a Wallet pass straight into the Add Pass sheet: a boarding
    /// pass that only showed a passing toast sat in Downloads (#2245). A pass whose page isn't on screen (a tab in the
    /// background, or the page under the tab switcher, search or a sheet) is announced instead, so no sheet comes up over
    /// something else; a tap on the toast still offers it to Wallet. A file far bigger
    /// than any pass is announced too: it is read into memory to be offered, and a page shouldn't make that happen unasked.
    public enum Arrival: Equatable {
        case offerToWallet
        case announce
    }

    public static func arrival(forName name: String, bytes: Int64, onScreen: Bool) -> Arrival {
        guard onScreen else { return .announce }
        switch opening(forName: name) {
        case .walletPass: return bytes <= largestPass ? .offerToWallet : .announce
        case .walletPasses: return bytes <= largestBundle ? .offerToWallet : .announce
        case .preview: return .announce
        }
    }

    /// Wallet passes are a few hundred kilobytes; this leaves room for big images.
    public static let largestPass: Int64 = 10_000_000
    /// A bundle of passes (WalletPassBundle), and everything in it unzipped.
    public static let largestBundle: Int64 = 20_000_000

    /// The name a download is saved under: a Wallet pass served under another name gets the .pkpass that Wallet, Quick
    /// Look and the Files app know it by, and a bundle of passes (application/vnd.apple.pkpasses) its .pkpasses (#2282).
    public static func fileName(suggested: String, mimeType: String?) -> String {
        let name = safeName(suggested)
        switch mimeType?.lowercased() {
        case "application/vnd.apple.pkpass" where opening(forName: name) != .walletPass: return name + ".pkpass"
        case "application/vnd.apple.pkpasses" where opening(forName: name) != .walletPasses: return name + ".pkpasses"
        default: return name
        }
    }
}

/// What the page's certificate warning says, and for which hosts the user chose to go on anyway.
public struct MobileCertificateExceptions: Equatable {
    public private(set) var hosts: Set<String> = []

    public init() {}

    public mutating func allow(_ host: String) {
        hosts.insert(host.lowercased())
    }

    /// The exception is for that host alone, and lasts until the app quits.
    public func allows(_ host: String) -> Bool {
        hosts.contains(host.lowercased())
    }

    /// Whose list a tab's Continue Anyway goes in and its next load reads (#1210).
    public enum Keeper: Equatable, Sendable {
        /// The app's, for every normal tab until the app quits.
        case app
        /// The tab's own, gone with the tab.
        case tab
    }

    /// A private tab keeps its own, as it keeps its own cookies (each has a data store of its own): going on past a
    /// warning there trusted the host in every normal tab until the app quit. Chrome keeps an incognito window's
    /// certificate decisions apart from normal tabs' too.
    public static func keeper(incognito: Bool) -> Keeper { incognito ? .tab : .app }

    public static func warningTitle(host: String) -> String { L10n.tr("This connection is not private") }

    public static func warningMessage(host: String) -> String {
        L10n.tr("Cra can't verify the identity of \(host). Someone may be pretending to be this site. Go on only if you know why its certificate can't be checked.")
    }
}

/// A bundle of Wallet passes (application/vnd.apple.pkpasses), as airlines serve one for several passengers or legs: a zip
/// with one .pkpass per pass (#2282). iOS has no public zip reader and Wallet takes each pass's own data, so its passes are
/// taken out here. Only what a bundle needs: stored and deflated entries, no ZIP64, no encryption. Every size and offset
/// is checked against the file before it is read, and no pass may say it is bigger than one can be, so a page can't make
/// Cra unzip more than a bundle holds.
public enum WalletPassBundle {
    /// Far more passes than any booking holds.
    public static let mostPasses = 20

    /// The bundle's passes in the order it lists them, or nil when it isn't a bundle that can be read or holds none.
    /// `inflate` undoes a deflated entry (raw deflate) into at most the size given, or gives nil.
    public static func passes(in data: Data, inflate: (_ deflated: Data, _ size: Int) -> Data?) -> [Data]? {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int? { i >= 0 && i + 2 <= b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : nil }
        func u32(_ i: Int) -> Int? {
            i >= 0 && i + 4 <= b.count ? Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 : nil
        }
        // The end of the central directory: its last record, followed by a comment of at most 64 KB.
        guard b.count >= 22 else { return nil }
        var end = b.count - 22
        let lowest = max(0, end - 65_535)
        while end >= lowest, u32(end) != 0x0605_4B50 { end -= 1 }
        guard end >= lowest, let count = u16(end + 10), let directory = u32(end + 16), count <= 4 * mostPasses else { return nil }
        var at = directory, total = 0, passes: [Data] = []
        for _ in 0..<count {
            guard u32(at) == 0x0201_4B50, let flags = u16(at + 8), let method = u16(at + 10), let packed = u32(at + 20),
                  let size = u32(at + 24), let nameLength = u16(at + 28), let extra = u16(at + 30), let comment = u16(at + 32),
                  let local = u32(at + 42), at + 46 + nameLength <= b.count else { return nil }
            let name = String(decoding: b[at + 46 ..< at + 46 + nameLength], as: UTF8.self)
            at += 46 + nameLength + extra + comment
            // A folder, macOS's copy of a file's resource fork, a hidden file, or anything that isn't a pass.
            let file = name.split(separator: "/").last.map(String.init) ?? ""
            guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/"), !file.hasPrefix("."), file.lowercased().hasSuffix(".pkpass") else { continue }
            // Encrypted, ZIP64, or bigger than any pass.
            guard flags & 1 == 0, packed != 0xFFFF_FFFF, size != 0xFFFF_FFFF, Int64(size) <= MobileDownloads.largestPass else { return nil }
            total += size
            guard Int64(total) <= MobileDownloads.largestBundle, passes.count < mostPasses,
                  u32(local) == 0x0403_4B50, let localName = u16(local + 26), let localExtra = u16(local + 28) else { return nil }
            let start = local + 30 + localName + localExtra
            guard start + packed <= b.count else { return nil }
            let stored = Data(b[start ..< start + packed])
            switch method {
            case 0 where packed == size: passes.append(stored)
            case 8:
                guard let pass = inflate(stored, size), pass.count == size else { return nil }
                passes.append(pass)
            default: return nil
            }
        }
        return passes.isEmpty ? nil : passes
    }
}
