import Foundation

/// Arc Search's "Pin to Space:" and "Pin to Folder…": the iPhone pins a page into a Space of the Mac's sidebar, or
/// unpins one, through the sync folder. The phone never writes the Mac's bundle, which each Mac writes whole, manifest
/// last (`SettingsSync`). Each phone keeps its own `phone-pins-<device>.json` beside it instead, a list of requests. A
/// Mac reads every such file at its look, carries the requests out on its sidebar (`plan`), lists them as handled in its
/// own `sync.json` and in the manifest it writes next (`SyncManifest.phonePins`), and writes its bundle as for any
/// change. A pinned tab takes the request's id, so two Macs that both carry it out make the same tab, which a merge
/// keeps once. The phone drops a request once a manifest lists it, or the sidebar shows it done, or it is
/// `lifetime` old. An older Cra ignores the file and the manifest's key.
public struct PhonePins: Codable, Equatable {
    public static let currentVersion = 1
    /// How long a request waits for a Mac. Older ones are dropped by the phone and ignored by a Mac.
    public static let lifetime: TimeInterval = 30 * 24 * 3600
    /// How long a Mac remembers a request it handled: longer than `lifetime`, so a request it handled never comes back.
    public static let remembered: TimeInterval = 60 * 24 * 3600
    public static let filePrefix = "phone-pins-"

    public var version: Int
    public var requests: [Request]

    public init(version: Int = PhonePins.currentVersion, requests: [Request] = []) {
        self.version = version
        self.requests = requests
    }

    /// One change the phone asks for.
    public struct Request: Codable, Equatable, Identifiable {
        public enum Action: String, Codable { case pin, unpin }

        /// A pin's id is the id of the tab it makes.
        public var id: UUID
        public var action: Action
        public var createdAt: Date
        /// A pin: the page, its title, the Space and the folder in its pinned part (nil: the Space's pinned tabs).
        public var url: String?
        public var title: String?
        public var spaceID: UUID?
        public var folderID: UUID?
        /// An unpin: the pinned tab.
        public var tabID: UUID?

        public static func pin(id: UUID = UUID(), url: String, title: String, spaceID: UUID, folderID: UUID? = nil, at: Date) -> Request {
            Request(id: id, action: .pin, createdAt: at, url: url, title: title, spaceID: spaceID, folderID: folderID, tabID: nil)
        }

        public static func unpin(id: UUID = UUID(), tabID: UUID, at: Date) -> Request {
            Request(id: id, action: .unpin, createdAt: at, url: nil, title: nil, spaceID: nil, folderID: nil, tabID: tabID)
        }
    }

    /// A newer phone's request this Cra can't read (another action) is left out, never the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        requests = try c.decodeIfPresent([Lenient].self, forKey: .requests)?.compactMap(\.request) ?? []
    }

    private struct Lenient: Decodable {
        var request: Request?
        init(from decoder: Decoder) throws { request = try? Request(from: decoder) }
    }

    // MARK: The file

    /// The file a phone writes, named by its own id: two phones never write the same file.
    public static func fileName(device: String) -> String { "\(filePrefix)\(device).json" }

    /// Whether a name in the sync folder is a phone's file: `phone-pins-<letters, digits, dashes>.json`.
    public static func isFileName(_ name: String) -> Bool {
        guard name.hasPrefix(filePrefix), name.hasSuffix(".json") else { return false }
        let device = name.dropFirst(filePrefix.count).dropLast(5)
        return !device.isEmpty && device.count <= 64 && device.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// The phone file an iCloud placeholder (`.<name>.icloud`) stands for.
    public static func fileName(placeholder: String) -> String? {
        guard placeholder.hasPrefix("."), placeholder.hasSuffix(".icloud") else { return nil }
        let name = String(placeholder.dropFirst().dropLast(7))
        return isFileName(name) ? name : nil
    }

    /// Only addresses a pinned tab opens as a web page: a request for any other is dropped.
    public static func isPinnable(_ url: String) -> Bool {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), u.host?.isEmpty == false else { return false }
        return scheme == "https" || scheme == "http"
    }

    // MARK: On a Mac

    /// What a Mac does for the requests in the folder.
    public enum Step: Equatable {
        /// A pinned tab, its `parentID` the Space's pinned tabs or a folder there, at the end.
        case add(SidebarItem)
        /// A pinned tab to archive, as unpinning it there would.
        case unpin(UUID)
    }

    public struct Plan: Equatable {
        public var steps: [Step] = []
        /// Every request this Mac now counts as handled: carried out, done already, or dropped.
        public var handled: [UUID] = []

        public init(steps: [Step] = [], handled: [UUID] = []) {
            self.steps = steps
            self.handled = handled
        }
    }

    /// The steps for `requests`, oldest first, on `document`. Each request is handled once: one in `handled` (this
    /// Mac's, and those the manifests it read list) is skipped, and one `lifetime` old is dropped. A pin whose tab is
    /// in the sidebar already (another Mac carried it out) or whose Space is gone is handled with nothing to do; a
    /// folder that is gone, or not in that Space's pinned part, leaves the tab at the end of the Space's pinned tabs;
    /// a page that is there already is not pinned twice. An unpin archives the tab while it is still pinned.
    public static func plan(_ requests: [Request], in document: SidebarDocument, handled: Set<UUID>, now: Date) -> Plan {
        var doc = document
        var plan = Plan()
        for request in requests.sorted(by: { $0.createdAt < $1.createdAt }) where !handled.contains(request.id) && !plan.handled.contains(request.id) {
            plan.handled.append(request.id)
            guard now.timeIntervalSince(request.createdAt) <= lifetime else { continue }
            let step: Step?
            switch request.action {
            case .pin: step = pinStep(request, in: doc)
            case .unpin: step = request.tabID.flatMap { pinnedPlace(of: $0, in: doc) != nil ? .unpin($0) : nil }
            }
            if let step {
                plan.steps.append(step)
                apply(step, to: &doc)
            }
        }
        return plan
    }

    private static func pinStep(_ request: Request, in doc: SidebarDocument) -> Step? {
        guard let url = request.url, isPinnable(url), let spaceID = request.spaceID,
              !doc.items.contains(where: { $0.id == request.id }),
              let space = doc.spaces.first(where: { $0.id == spaceID && $0.standaloneWindowID == nil }) else { return nil }
        let items = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var parent = space.pinnedContainerID
        if let folder = request.folderID, items[folder]?.isFolder == true, items[folder]?.isLiveFolder == false,
           container(above: folder, items: items) == space.pinnedContainerID {
            parent = folder
        }
        guard items[parent] != nil else { return nil }
        let there = items[parent]!.children.contains { items[$0]?.tab.map { $0.savedURL == url || $0.url == url } ?? false }
        if there { return nil }
        let title = request.title ?? ""
        return .add(SidebarItem(id: request.id, parentID: parent, title: nil, children: [], isUnread: false,
                                createdAt: request.createdAt, data: .tab(TabData(url: url, title: title))))
    }

    /// The container an item sits in, up its parents (with a bound: the file comes from another device).
    static func container(above id: UUID, items: [UUID: SidebarItem]) -> UUID? {
        var current = items[id]?.parentID
        for _ in 0..<64 {
            guard let c = current, let item = items[c] else { return nil }
            if item.container != nil { return c }
            current = item.parentID
        }
        return nil
    }

    /// The Space a tab is pinned in, nil when it isn't a pinned tab of a Space the phone sees.
    public static func pinnedPlace(of tabID: UUID, in doc: SidebarDocument) -> UUID? {
        let items = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard items[tabID]?.isTab == true, let box = container(above: tabID, items: items),
              case .pinned(let spaceID)? = items[box]?.container,
              doc.spaces.contains(where: { $0.id == spaceID && $0.standaloneWindowID == nil }) else { return nil }
        return spaceID
    }

    /// A step done on a document as the Mac's store does it, for the phone's own view while a request waits.
    public static func apply(_ step: Step, to doc: inout SidebarDocument) {
        switch step {
        case .add(let item):
            guard let parent = item.parentID, let index = doc.items.firstIndex(where: { $0.id == parent }) else { return }
            doc.items[index].children.append(item.id)
            doc.items.append(item)
        case .unpin(let id):
            guard let item = doc.items.first(where: { $0.id == id }) else { return }
            if let parent = item.parentID, let index = doc.items.firstIndex(where: { $0.id == parent }) {
                doc.items[index].children.removeAll { $0 == id }
            }
            doc.items.removeAll { $0.id == id }
        }
    }

    // MARK: On the phone

    /// The requests still waiting: not listed as handled by a Mac, not `lifetime` old, and for a pin, its tab not in
    /// the sidebar the phone read. An unpin waits for a Mac to list it even when the tab looks gone: the phone's copy
    /// of the sidebar can be older than a Mac's pin of that tab.
    public func pending(document: SidebarDocument?, handled: Set<UUID>, now: Date) -> [Request] {
        let ids = document.map { Set($0.items.map(\.id)) }
        return requests.filter { request in
            guard !handled.contains(request.id), now.timeIntervalSince(request.createdAt) <= Self.lifetime else { return false }
            if request.action == .pin, let ids { return !ids.contains(request.id) }
            return true
        }
    }

    /// The Mac's sidebar as it will be once a Mac carries out the waiting requests: what the phone shows meanwhile.
    public func applied(to document: SidebarDocument, handled: Set<UUID>, now: Date) -> SidebarDocument {
        var doc = document
        for step in Self.plan(pending(document: document, handled: handled, now: now), in: document, handled: [], now: now).steps {
            Self.apply(step, to: &doc)
        }
        return doc
    }

    /// Pins `url` in a Space (and a folder there), or, when `existing` names the tab it has there, unpins it. A pin
    /// still waiting is taken back, and asked to be unpinned too: a Mac may have carried it out already. Whether the
    /// page ends up pinned there.
    @discardableResult
    public mutating func toggle(url: String, title: String, spaceID: UUID, folderID: UUID?, existing: UUID?, now: Date) -> Bool {
        if let existing {
            requests.removeAll { $0.id == existing && $0.action == .pin }
            if !requests.contains(where: { $0.action == .unpin && $0.tabID == existing }) {
                requests.append(.unpin(tabID: existing, at: now))
            }
            return false
        }
        requests.append(.pin(url: url, title: title, spaceID: spaceID, folderID: folderID, at: now))
        return true
    }
}

public extension PhonePins {
    /// A Mac's list of handled requests after a look: what it handled now (dated `now`) and what a manifest it read
    /// lists, each kept from when it was first handled until `remembered` has passed.
    static func handledList(_ list: [UUID: Date], adding handled: [UUID], listed: [UUID: Date], now: Date) -> [UUID: Date] {
        var out = list
        for (id, at) in listed { out[id] = min(out[id] ?? at, at) }
        for id in handled where out[id] == nil { out[id] = now }
        return out.filter { now.timeIntervalSince($0.value) <= remembered }
    }
}

public extension SyncManifest {
    /// `phonePins` by id.
    var phonePinsHandled: [UUID: Date] {
        var out: [UUID: Date] = [:]
        for (k, v) in phonePins ?? [:] { if let id = UUID(uuidString: k) { out[id] = v } }
        return out
    }
}
