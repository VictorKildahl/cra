import Foundation

/// Links saved from other apps' share sheets (the "Cra" share extension), waiting for the app:
/// `share-inbox.json` in the App Group both share. Arc Search's extension shows "Saved" with a
/// picker of where the link goes and remembers the last place: there the Mac's Spaces, here also the
/// phone's tabs and "Favorite in App". The app takes the links the next time it comes to the front,
/// and pins one saved to a Space as its pin menu does (PhonePins, #829). The extension can't read the
/// Mac's sidebar, so the app keeps the Spaces it last read here for the picker (`macSpaces`).
public struct MobileShareInbox: Codable, Equatable {
    public static let appGroup = "group.dk.kildahl.cra"
    public static let fileName = "share-inbox.json"
    /// More waiting than this and the oldest go: the extension can run many times before the app does.
    public static let limit = 50

    public enum Destination: String, Codable, CaseIterable, Identifiable {
        /// A new tab in the tab row (not opened over what is on screen).
        case tabs
        /// "Favorite in App": under the empty search field.
        case favorites

        public var id: String { rawValue }

        /// The iPhone's own places, beside the Mac's Spaces in the picker: plain "Tabs" read as if the link went to the
        /// Mac (#829).
        public var label: String {
            switch self {
            case .tabs: return L10n.tr("iPhone Tabs")
            case .favorites: return L10n.tr("iPhone Favorites")
            }
        }

        public var symbol: String {
            switch self {
            case .tabs: return "square.on.square"
            case .favorites: return "pin.fill"
            }
        }
    }

    /// One of the Mac's Spaces, as the picker lists it.
    public struct MacSpace: Codable, Equatable, Identifiable {
        public var id: UUID
        public var title: String
        /// The Space's emoji, or empty when it uses a symbol.
        public var emoji: String
        public var symbol: String?

        public init(id: UUID, title: String, emoji: String, symbol: String?) {
            self.id = id
            self.title = title
            self.emoji = emoji
            self.symbol = symbol
        }
    }

    /// Where a link goes: a place on the phone, or a Space on the Mac.
    public enum Place: Equatable {
        case phone(Destination)
        case space(UUID)
    }

    public struct Item: Codable, Equatable {
        public var url: String
        public var title: String
        /// The phone's place; for a link to a Space, `.tabs`, which an app from before Spaces opens it in.
        public var destination: Destination
        /// The Mac's Space the link is pinned in, when it went to one.
        public var spaceID: UUID?
        public var savedAt: Date

        public init(url: String, title: String, destination: Destination, spaceID: UUID? = nil, savedAt: Date) {
            self.url = url
            self.title = title
            self.destination = destination
            self.spaceID = spaceID
            self.savedAt = savedAt
        }

        public var place: Place { spaceID.map(Place.space) ?? .phone(destination) }
    }

    public var items: [Item] = []
    /// Where the picker starts next time.
    public var lastDestination: Destination = .tabs
    /// The Space the picker starts on next time, when the last link went to one (and it is still in `macSpaces`).
    public var lastSpaceID: UUID?
    /// The Mac's Spaces as the app last read them, in the Mac's order: the picker's other places.
    public var macSpaces: [MacSpace] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([Item].self, forKey: .items)) ?? []
        lastDestination = (try? c.decodeIfPresent(Destination.self, forKey: .lastDestination)) ?? .tabs
        lastSpaceID = (try? c.decodeIfPresent(UUID.self, forKey: .lastSpaceID)) ?? nil
        macSpaces = (try? c.decodeIfPresent([MacSpace].self, forKey: .macSpaces)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case items, lastDestination, lastSpaceID, macSpaces }

    /// Where the picker starts: the last place, unless that was a Space the Mac no longer has.
    public var lastPlace: Place {
        if let id = lastSpaceID, macSpaces.contains(where: { $0.id == id }) { return .space(id) }
        return .phone(lastDestination)
    }

    /// Keeps a web page for the app. Anything but an http(s) address is refused; the same page
    /// for the same place waiting already is kept once. Returns whether it was kept.
    @discardableResult
    public mutating func save(url: String, title: String, to destination: Destination, at date: Date) -> Bool {
        save(url: url, title: title, to: .phone(destination), at: date)
    }

    @discardableResult
    public mutating func save(url: String, title: String, to place: Place, at date: Date) -> Bool {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http", parsed.host?.isEmpty == false else { return false }
        let item: Item
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = name.isEmpty ? (parsed.host ?? url) : name
        switch place {
        case .phone(let destination):
            lastDestination = destination
            lastSpaceID = nil
            item = Item(url: url, title: shown, destination: destination, savedAt: date)
        case .space(let id):
            lastSpaceID = id
            item = Item(url: url, title: shown, destination: .tabs, spaceID: id, savedAt: date)
        }
        items.removeAll { $0.url == url && $0.place == place }
        items.append(item)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
        return true
    }

    /// The waiting links, oldest first, leaving the inbox empty (the last place stays).
    public mutating func take() -> [Item] {
        defer { items = [] }
        return items
    }

    /// The waiting links `taking` accepts, oldest first; the rest wait on (a link to a Space waits for the Mac's
    /// sidebar to be read).
    public mutating func take(where taking: (Item) -> Bool) -> [Item] {
        let taken = items.filter(taking)
        items.removeAll(where: taking)
        return taken
    }

    /// Whether links wait in `folder`'s inbox, read without coordination (every write replaces the file whole): `update`
    /// waits for as long as another process holds the file, so it is only for when there is something to take (#2479).
    public static func hasLinks(in folder: URL) -> Bool {
        (try? Data(contentsOf: folder.appendingPathComponent(fileName)))
            .flatMap { try? JSONDecoder.inbox.decode(MobileShareInbox.self, from: $0) }?.items.isEmpty == false
    }

    /// Reads, changes and writes the inbox in `folder` as one coordinated step, so the extension
    /// and the app never write over each other.
    @discardableResult
    public static func update<T>(in folder: URL, _ change: (inout MobileShareInbox) -> T) -> T? {
        let file = folder.appendingPathComponent(fileName)
        var result: T?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { url in
            var inbox = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.inbox.decode(MobileShareInbox.self, from: $0) } ?? MobileShareInbox()
            let before = inbox
            result = change(&inbox)
            guard inbox != before, let data = try? JSONEncoder.inbox.encode(inbox) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        return result
    }
}

private extension JSONDecoder {
    static var inbox: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

private extension JSONEncoder {
    static var inbox: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
