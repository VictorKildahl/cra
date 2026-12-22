import CraCore
import Foundation
import Testing

/// Fixtures/Model/input holds made-up data-folder files: current ones and the shapes older Cra
/// versions wrote. Fixtures/Model/recorded is what Cra saved after loading each of them, recorded
/// from the model code on main (c02cffa) before it moved into CraCore (#51), with JSONStore's
/// encoder and Arc's View ▸ Show Toolbar stubbed on. A file that loads differently from its
/// recording changes what people's settings or sidebars turn into on update.
struct ModelFixtureTests {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// JSONStore's encoder.
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func data(_ folder: String, _ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/Model/\(folder)"))
        return try Data(contentsOf: url)
    }

    /// The input as Cra loads it, and the recording, each decoded.
    static func load<T: Codable>(_ name: String, as type: T.Type) throws -> (loaded: T, recorded: T) {
        (try decoder.decode(T.self, from: data("input", name)), try decoder.decode(T.self, from: data("recorded", name)))
    }

    /// Ids the decoder makes up are random per process; the recordings have them zeroed.
    static let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// What SidebarStore does with settings.json: decode, then the one-time toolbar migration.
    static func loadSettings(_ name: String, arcShowsToolbar: Bool? = true) throws -> (loaded: AppSettings, recorded: AppSettings) {
        var (loaded, recorded) = try load(name, as: AppSettings.self)
        loaded.migrateToolbarDefault(arcShowsToolbar: arcShowsToolbar)
        for i in loaded.linkRoutes.indices where loaded.linkRoutes[i].id == LinkRoute.googleMeet.id { loaded.linkRoutes[i].id = zero }
        return (loaded, recorded)
    }

    /// Saving what was loaded and loading it again changes nothing.
    static func roundTrips<T: Codable & Equatable>(_ value: T) throws -> Bool {
        try decoder.decode(T.self, from: encoder.encode(value)) == value
    }

    /// Both files keep string values; an older Cra reads the URL file unchanged and ignores the scripts file.
    @Test(arguments: ["quick-actions-legacy.json", "quick-actions.json", "quick-action-scripts.json"])
    func quickActionsLoadAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.load(name, as: [String: String].self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        let actions = name == "quick-action-scripts.json" ? QuickActions(scripts: loaded) : QuickActions(loaded)
        #expect((name == "quick-action-scripts.json" ? actions.scripts : actions.destinations) == recorded)
    }

    @Test(arguments: ["sidebar.json", "sidebar-legacy.json", "sidebar-stacked-icon.json", "sidebar-auto-theme.json",
                     "sidebar-plugin-folder.json", "sidebar-image-icon.json", "sidebar-folder-system-symbol.json",
                     "sidebar-folder-emoji.json"])
    func sidebarLoadsAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.load(name, as: SidebarDocument.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
    }

    /// sidebar.json as Cra 0.1.37 reads it: a live folder's `source` is github or gitlab, and any
    /// other value fails the whole file (it is set aside as corrupt and the sidebar starts empty).
    private struct OlderSidebar: Decodable {
        struct Item: Decodable {
            struct Live: Decodable {
                enum Source: String, Decodable { case github, gitlab }
                var source: Source?
            }
            var id: UUID
            var liveFolder: Live?
        }
        var items: [Item]
    }

    /// A plugin's own folder (Jira here) saves under `pluginFolder`, so an older Cra still opens the
    /// sidebar and shows it as a plain folder with its tabs; a migrated GitHub folder stays a GitHub one.
    @Test func pluginFoldersStayReadableByOlderCra() throws {
        let (loaded, _) = try Self.load("sidebar-plugin-folder.json", as: SidebarDocument.self)
        let saved = try Self.encoder.encode(loaded)
        let older = try Self.decoder.decode(OlderSidebar.self, from: saved)
        let jira = UUID(uuidString: "D0000000-0000-0000-0000-0000000000A1")!
        let github = UUID(uuidString: "D0000000-0000-0000-0000-000000000005")!
        #expect(older.items.first { $0.id == jira }.map { $0.liveFolder == nil } == true)
        #expect(older.items.first { $0.id == github }?.liveFolder?.source == .github)
        let reloaded = try Self.decoder.decode(SidebarDocument.self, from: saved)
        #expect(reloaded.items.first { $0.id == jira }?.liveFolder?.plugin?.id == "cra.jira")
        #expect(reloaded.items.first { $0.id == jira }?.liveFolder?.source == .plugin)
    }

    /// sidebar.json as Cra 0.1.64 reads a folder: `folderSymbol` is one of Arc's 24 glyphs, and any other value fails
    /// the whole file (set aside as corrupt, the sidebar starting empty).
    private struct SidebarBeforeFolderSearch: Decodable {
        struct Item: Decodable {
            var id: UUID
            var folderSymbol: FolderSymbol?
        }
        var items: [Item]
    }

    /// A folder's SF Symbol (Change Icon…'s search, PR #1185) saves under `folderSystemSymbol`, so a Cra from before
    /// the search still opens the sidebar: that folder shows no icon there, Arc's glyphs stay as they were.
    @Test func folderSystemSymbolsStayReadableByOlderCra() throws {
        let (loaded, _) = try Self.load("sidebar-folder-system-symbol.json", as: SidebarDocument.self)
        let icon = { (n: Int) in loaded.items.first { $0.id == UUID(uuidString: "D0000000-0000-0000-0000-00000000000\(n)")! }?.folderIconPick }
        #expect(icon(1) == .system("house.fill"))
        #expect(icon(2) == .arc(.code))
        #expect(icon(3) == .system("leaf.fill"))
        let older = try Self.decoder.decode(SidebarBeforeFolderSearch.self, from: Self.encoder.encode(loaded))
        let symbol = { (n: Int) in older.items.first { $0.id == UUID(uuidString: "D0000000-0000-0000-0000-00000000000\(n)")! }?.folderSymbol }
        #expect(symbol(1) == .some(nil))
        #expect(symbol(2) == .code)
    }

    /// sidebar.json as a Cra from before More folder icons reads a folder's icon: Arc's glyph and the SF Symbol, and
    /// nothing of `folderEmoji` or `folderIconReplaces`.
    private struct SidebarBeforeMoreFolderIcons: Decodable {
        struct Item: Decodable {
            var id: UUID
            var folderSymbol: FolderSymbol?
            var folderSystemSymbol: String?
        }
        var items: [Item]
    }

    /// A folder's emoji and Replace Folder (More folder icons) load, and save under keys of their own only when set, so a
    /// Cra from before them still opens the sidebar: a folder with only an emoji shows no icon there, and one with an
    /// emoji over Arc's glyph shows the glyph.
    @Test func folderEmojisAndReplaceStayReadableByOlderCra() throws {
        let (loaded, _) = try Self.load("sidebar-folder-emoji.json", as: SidebarDocument.self)
        let folder = { (n: Int) in loaded.items.first { $0.id == UUID(uuidString: "D0000000-0000-0000-0000-00000000000\(n)")! } }
        #expect(folder(1)?.folderIconPick == .emoji("🍕"))
        #expect(folder(1)?.folderIconReplaces == true)
        #expect(folder(2)?.folderIconPick == .system("house.fill"))
        #expect(folder(2)?.folderIconReplaces == true)
        #expect(folder(3)?.folderIconPick == .emoji("🌿"))
        #expect(folder(3)?.folderIconReplaces == nil)
        let saved = try Self.encoder.encode(loaded)
        let items = try #require((JSONSerialization.jsonObject(with: saved) as? [String: Any])?["items"] as? [[String: Any]])
        #expect(items.filter { $0["folderEmoji"] != nil }.count == 2, "saved only when set")
        #expect(items.filter { $0["folderIconReplaces"] != nil }.count == 2, "saved only when set")
        let older = try Self.decoder.decode(SidebarBeforeMoreFolderIcons.self, from: saved)
        let item = { (n: Int) in older.items.first { $0.id == UUID(uuidString: "D0000000-0000-0000-0000-00000000000\(n)")! } }
        #expect(item(1).map { $0.folderSymbol == nil && $0.folderSystemSymbol == nil } == true)
        #expect(item(2)?.folderSystemSymbol == "house.fill")
        #expect(item(3)?.folderSymbol == .star)
    }

    /// sidebar.json as a Cra without group colors or icons reads an item: the keys it names, and nothing of `groupColor`
    /// or `groupIconKey`.
    private struct SidebarBeforeGroupColors: Decodable {
        struct Item: Decodable {
            var id: UUID
            var title: String?
            var children: [UUID]
            var data: ItemData
        }
        var items: [Item]
    }

    /// A group's color (Open folders on cards, `GroupColor`) loads, and saves under a key of its own only when set, so
    /// a Cra without colors reads the group as a plain folder with its name and tabs. A sidebar.json from before colors
    /// loads with none, and a color a newer Cra adds loads as none, not as a file that can't be read.
    @Test func groupColorsStayReadableByOlderCra() throws {
        let (loaded, _) = try Self.load("sidebar.json", as: SidebarDocument.self)
        let reading = UUID(uuidString: "D0000000-0000-0000-0000-000000000002")!
        #expect(loaded.items.first { $0.id == reading }?.groupColor == .blue)
        let saved = try Self.encoder.encode(loaded)
        let items = try #require((JSONSerialization.jsonObject(with: saved) as? [String: Any])?["items"] as? [[String: Any]])
        #expect(items.first { $0["id"] as? String == reading.uuidString }?["groupColor"] as? String == "blue")
        #expect(items.filter { $0["groupColor"] != nil }.count == 1, "saved only when set")
        let older = try Self.decoder.decode(SidebarBeforeGroupColors.self, from: saved)
        let folder = try #require(older.items.first { $0.id == reading })
        #expect(folder.data == .folder && folder.title == "Reading" && folder.children.count == 1)

        let legacy = try Self.load("sidebar-legacy.json", as: SidebarDocument.self).loaded
        #expect(!legacy.items.isEmpty && legacy.items.allSatisfy { $0.groupColor == nil })

        let newer = #"{"id": "D0000000-0000-0000-0000-000000000002", "children": [], "isUnread": false, "createdAt": "2026-10-03T08:00:00Z", "data": {"folder": {}}, "groupColor": "teal"}"#
        let item = try Self.decoder.decode(SidebarItem.self, from: Data(newer.utf8))
        #expect(item.isFolder && item.groupColor == nil)
    }

    /// The icon picked for a group in Today on cards (`GroupIcon`) loads, and saves under a key of its own only when set,
    /// so a Cra without it reads the group as a plain folder with its name and tabs. A sidebar.json from before loads
    /// with none.
    @Test func groupIconsStayReadableByOlderCra() throws {
        let (loaded, _) = try Self.load("sidebar.json", as: SidebarDocument.self)
        let reading = UUID(uuidString: "D0000000-0000-0000-0000-000000000002")!
        let key = "custom-emoji-3f2a9c1e-5b7d-4e8a-9c0f-1d2e3f4a5b6c"
        #expect(loaded.items.first { $0.id == reading }?.groupIconKey == key)
        let saved = try Self.encoder.encode(loaded)
        let items = try #require((JSONSerialization.jsonObject(with: saved) as? [String: Any])?["items"] as? [[String: Any]])
        #expect(items.first { $0["id"] as? String == reading.uuidString }?["groupIconKey"] as? String == key)
        #expect(items.filter { $0["groupIconKey"] != nil }.count == 1, "saved only when set")
        let older = try Self.decoder.decode(SidebarBeforeGroupColors.self, from: saved)
        let folder = try #require(older.items.first { $0.id == reading })
        #expect(folder.data == .folder && folder.title == "Reading" && folder.children.count == 1)

        let legacy = try Self.load("sidebar-legacy.json", as: SidebarDocument.self).loaded
        #expect(!legacy.items.isEmpty && legacy.items.allSatisfy { $0.groupIconKey == nil })
    }

    /// A custom color from the ring's picker saves under the same key, as its Display P3 hex, and reads back as the same
    /// color; a Cra without colors reads the group as a plain folder. The picker's recent colors save in settings.json
    /// in the same form, newest first, and a settings.json without them, or with one this Cra can't read, still loads.
    @Test func aCustomGroupColorAndTheRecentOnesSaveAsTheirDisplayP3Hex() throws {
        let json = ##"{"id": "D0000000-0000-0000-0000-000000000002", "title": "Trip", "children": [], "isUnread": false, "createdAt": "2026-10-03T08:00:00Z", "data": {"folder": {}}, "groupColor": "#12A5A8"}"##
        let item = try Self.decoder.decode(SidebarItem.self, from: Data(json.utf8))
        #expect(item.groupColor == .custom(0x12A5A8))
        let saved = try Self.encoder.encode(item)
        #expect((try JSONSerialization.jsonObject(with: saved) as? [String: Any])?["groupColor"] as? String == "#12A5A8")
        #expect(try Self.decoder.decode(SidebarItem.self, from: saved) == item)
        let older = try Self.decoder.decode(SidebarBeforeGroupColors.self, from: Data(#"{"items": [\#(json)]}"#.utf8))
        #expect(older.items.first.map { $0.data == .folder && $0.title == "Trip" } == true)

        var settings = AppSettings()
        #expect(settings.recentGroupColors.isEmpty)
        settings.recentGroupColors = [.custom(0x12A5A8), .custom(0xA0B020)]
        let file = try Self.encoder.encode(settings)
        #expect((try JSONSerialization.jsonObject(with: file) as? [String: Any])?["recentGroupColors"] as? [String] == ["#12A5A8", "#A0B020"])
        #expect(try Self.decoder.decode(AppSettings.self, from: file).recentGroupColors == [.custom(0x12A5A8), .custom(0xA0B020)])
        #expect(try Self.decoder.decode(AppSettings.self, from: Data("{}".utf8)).recentGroupColors.isEmpty)
        let odd = try Self.decoder.decode(AppSettings.self, from: Data(##"{"recentGroupColors": ["#12A5A8", "chartreuse"], "folderCards": true}"##.utf8))
        #expect(odd.recentGroupColors == [.custom(0x12A5A8)] && odd.folderCards)
        let wrong = try Self.decoder.decode(AppSettings.self, from: Data(#"{"recentGroupColors": 3, "folderCards": true}"#.utf8))
        #expect(wrong.recentGroupColors.isEmpty && wrong.folderCards)
        #expect(UsageStats.unreportedSettings.contains("recentGroupColors"), "colors never go into a report")
    }

    /// A newer Cra's source this one doesn't know loads as a plugin folder, not as a corrupt file.
    @Test func unknownLiveFolderSourceLoads() throws {
        let live = try Self.decoder.decode(LiveFolderData.self, from: Data(#"{"source":"notion"}"#.utf8))
        #expect(live.source == .plugin)
    }

    /// Auto spaces keep both halves through a load (#155). A dark half without its optional fields
    /// gets them off, and one that can't be read is dropped with its space kept: until 0.1.33 either
    /// set the whole sidebar.json aside as corrupt.
    @Test(.bug("https://github.com/crabrowser/cra/issues/155"))
    func autoSpacesKeepBothHalves() throws {
        let (loaded, _) = try Self.load("sidebar-auto-theme.json", as: SidebarDocument.self)
        #expect(loaded.spaces.map(\.title) == ["Editor Auto", "Short half", "Broken half"])
        #expect(loaded.spaces.map { $0.theme.followsSystem } == [true, true, true])
        #expect(loaded.spaces.map { $0.theme.dark != nil } == [true, true, false])
        for space in loaded.spaces.prefix(2) {
            #expect(!space.theme.resolved(systemDark: false).isDark && space.theme.resolved(systemDark: true).isDark)
        }
    }

    /// 0.1.31's Edit Space… → Save wrote 🌱 beside an imported space's symbol (#205): the symbol
    /// stays and the emoji goes, so the sidebar draws one icon again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/205"))
    func stackedSpaceIconLoadsAsItsSymbol() throws {
        let (loaded, _) = try Self.load("sidebar-stacked-icon.json", as: SidebarDocument.self)
        #expect(loaded.spaces.map(\.emoji) == [""])
        #expect(loaded.spaces.map(\.icon) == [.symbol("square.on.square.fill")])
    }

    @Test(arguments: ["settings.json", "settings-legacy.json", "settings-empty.json", "settings-bad-routes.json", "settings-long-archive.json"])
    func settingsLoadAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.loadSettings(name)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
    }

    /// Easels/<id>.json. Since the Easels parity work (Nov 2026) an item carries its place in the stack
    /// as `z`, and link cards and captures sit in `cards`, which Cra 0.1.40 and older don't read
    /// (they'd fail on the whole easel if those were in `items`).
    @Test(arguments: ["easel-0140.json", "easel.json"])
    func easelsLoadAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.load(name, as: Easel.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        let saved = try #require(JSONSerialization.jsonObject(with: Self.encoder.encode(loaded)) as? [String: Any])
        let file = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", name)) as? [String: Any])
        #expect(NSDictionary(dictionary: saved).isEqual(to: file))
    }

    @Test func easelStackOrderSurvivesTheSplit() throws {
        let (easel, _) = try Self.load("easel.json", as: Easel.self)
        // z: link 0, rectangle 1, capture 2, picture 3, though they are saved in two lists.
        #expect(easel.items.map(\.id.uuidString.first) == ["7", "9", "8", "A"])
        #expect(easel.palette == .vibrant && easel.items[1].shade == .purple && easel.items[3].altText == "A cat")
    }

    @Test func windowsLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))

        var (legacy, legacyRecorded) = try Self.load("windows-legacy.json", as: WindowPrefs.self)
        legacy.windows[0].id = Self.zero
        #expect(legacy == legacyRecorded)
    }

    /// A Tidy Tabs group closed on Open folders on cards stays closed after a relaunch (TabGroupCards, #1093). Files from
    /// before it close none, so every group is open, as it always was.
    @Test func closedTabGroupsLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        let group = UUID(uuidString: "D0000000-0000-0000-0000-00000000000A")!
        #expect(loaded.collapsedTabGroups == [group] && recorded.collapsedTabGroups == [group])
        let saved = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "windows.json")) as? [String: Any])
        #expect(saved["collapsedTabGroups"] as? [String] == [group.uuidString])
        #expect(try Self.load("windows-legacy.json", as: WindowPrefs.self).loaded.collapsedTabGroups.isEmpty)
    }

    /// Each window saves its own folders (#1664). A windows.json from before kept one set for all windows at the top level:
    /// each window opens with it, and the top level is still written, for builds from before to read.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1664"))
    func eachWindowLoadsItsOwnFolders() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        let shared = FolderState(expandedFolders: [UUID(uuidString: "D0000000-0000-0000-0000-000000000002")!],
                                 collapsedTabGroups: [UUID(uuidString: "D0000000-0000-0000-0000-00000000000A")!],
                                 peekedFolders: [UUID(uuidString: "D0000000-0000-0000-0000-000000000005")!:
                                                    [UUID(uuidString: "D0000000-0000-0000-0000-000000000004")!]])
        #expect(loaded.windows.map(\.folders) == [shared, shared])
        #expect(recorded.windows.map(\.folders) == [shared, shared] && recorded.lastFolders == shared)
        let saved = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "windows.json")) as? [String: Any])
        let windows = try #require(saved["windows"] as? [[String: Any]])
        #expect(windows.allSatisfy { ($0["folders"] as? [String: Any])?["expandedFolders"] as? [String] == ["D0000000-0000-0000-0000-000000000002"] })
        #expect(saved["expandedFolders"] as? [String] == ["D0000000-0000-0000-0000-000000000002"])
    }

    /// A window quit in macOS full screen opens in full screen again. Files from before #426
    /// have no `fullScreen` and open windowed, as they always did.
    @Test(.bug("https://github.com/crabrowser/cra/issues/426"))
    func windowsRememberFullScreen() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        #expect(loaded.windows.map(\.fullScreen) == [true, false])
        #expect(recorded.windows.map(\.fullScreen) == [true, false])
        #expect(try Self.roundTrips(loaded))
        let legacy = try Self.load("windows-legacy.json", as: WindowPrefs.self).loaded
        #expect(legacy.windows.allSatisfy { !$0.fullScreen })
    }

    /// A new window opens with the sidebar choice made last, as Arc's sidebarViewPreferences.sidebarMode
    /// does (#644). Files from before it carry no choice: the first saved window's sidebar stands in.
    @Test(.bug("https://github.com/crabrowser/cra/issues/644"))
    func newWindowsTakeTheLastSidebarChoice() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        #expect(loaded.windows.map(\.sidebarVisible) == [false, true])
        #expect(!loaded.sidebarVisibleInNewWindows && !recorded.sidebarVisibleInNewWindows)
        let saved = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "windows.json")) as? [String: Any])
        #expect(saved["sidebarVisibleInNewWindows"] as? Bool == false)
        #expect(!(try Self.load("windows-legacy.json", as: WindowPrefs.self).loaded.sidebarVisibleInNewWindows))
        #expect(WindowPrefs().sidebarVisibleInNewWindows)
        var shown = loaded
        shown.sidebarVisibleInNewWindows = true
        #expect(try Self.roundTrips(shown))
    }

    /// The profile picked for each site in a Little Window outlives a relaunch, as Arc's
    /// domainToProfilePreferences does. Files from before it pick none, and an unreadable entry costs
    /// only the picks, not the windows.
    @Test(.bug("https://github.com/crabrowser/cra/issues/768")) func littleWindowSiteProfilesLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("windows.json", as: WindowPrefs.self)
        let work = UUID(uuidString: "C0000000-0000-0000-0000-000000000001")!
        #expect(loaded.siteProfiles.profile(for: "https://www.youtube.com/watch") == RememberedProfile(id: work))
        #expect(loaded.siteProfiles.profile(for: "https://gitlab.example.com/a") == RememberedProfile(id: nil))
        #expect(recorded.siteProfiles == loaded.siteProfiles)
        #expect(try Self.load("windows-legacy.json", as: WindowPrefs.self).loaded.siteProfiles == SiteProfiles())

        let broken = Data(#"{"siteProfiles": ["youtube.com"], "littleWindowSize": "{480, 640}"}"#.utf8)
        let prefs = try Self.decoder.decode(WindowPrefs.self, from: broken)
        #expect(prefs.siteProfiles == SiteProfiles() && prefs.littleWindowSize == "{480, 640}")
    }

    /// sync-history.json (#474): the last bundles sync wrote or applied, each a whole sidebar, so a
    /// bundle the other Mac wrote from one of them is merged rather than applied whole.
    @Test func syncHistoryLoadsAsRecorded() throws {
        let (loaded, recorded) = try Self.load("sync-history.json", as: SyncHistory.self)
        #expect(loaded == recorded)
        #expect(loaded.ids.map { $0.uuidString.suffix(2) } == ["01", "02"])
        #expect(try Self.roundTrips(loaded))
        let saved = try #require(JSONSerialization.jsonObject(with: Self.encoder.encode(loaded)) as? [String: Any])
        let file = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "sync-history.json")) as? [String: Any])
        #expect(NSDictionary(dictionary: saved).isEqual(to: file))
    }

    /// sync.json as Cra before Sync through CloudKit reads it (SettingsSyncService.State, Cra 0.1.71): synthesized,
    /// so it ignores keys it doesn't know.
    private struct OlderSyncState: Decodable {
        enum Location: Decodable, Equatable {
            case iCloud
            case folder(String)
        }
        var location: Location?
        var lastApplied: SyncManifest?
        var lastWritten: SyncManifest?
        var devices: [String] = []
        var phonePins: [String: Date]?
    }

    /// GitHub #1670: Settings ▸ Sync ▸ "Sync through CloudKit" is per Mac, so it's saved in sync.json (which never
    /// syncs), not settings.json, as an optional key: there only while on, and an older Cra reading the file still finds
    /// its location and last bundle. A sync.json from before the switch loads with it off and saves as it was.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1670"))
    func syncStateLoadsAsRecordedWithTheCloudKitSwitch() throws {
        let (loaded, recorded) = try Self.load("sync.json", as: SyncState.self)
        #expect(loaded == recorded)
        #expect(loaded.cloudKit == true && loaded.throughCloudKit)
        #expect(loaded.location == .iCloud && loaded.devices == ["MacBook Air"] && loaded.lastWritten?.device == "Studio")
        #expect(loaded.phonePinsHandled.keys.map(\.uuidString) == ["E1000000-0000-0000-0000-000000000001"])
        #expect(try Self.roundTrips(loaded))
        let saved = try #require(JSONSerialization.jsonObject(with: Self.encoder.encode(loaded)) as? [String: Any])
        let file = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "sync.json")) as? [String: Any])
        #expect(NSDictionary(dictionary: saved).isEqual(to: file))

        let older = try Self.decoder.decode(OlderSyncState.self, from: Self.encoder.encode(loaded))
        #expect(older.location == .iCloud && older.lastWritten == loaded.lastWritten && older.devices == loaded.devices,
                "an older Cra reads the file the switch is saved in")

        let (legacy, legacyRecorded) = try Self.load("sync-legacy.json", as: SyncState.self)
        #expect(legacy == legacyRecorded && legacy.cloudKit == nil && !legacy.throughCloudKit, "a file from before the switch: off")
        #expect(legacy.location == .folder("/Users/someone/Dropbox"))
        let legacySaved = try #require(JSONSerialization.jsonObject(with: Self.encoder.encode(legacy)) as? [String: Any])
        #expect(legacySaved["cloudKit"] == nil, "off is saved as no key, so the file is as an older Cra wrote it")
        let legacyFile = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "sync-legacy.json")) as? [String: Any])
        #expect(NSDictionary(dictionary: legacySaved).isEqual(to: legacyFile))

        var turnedOff = loaded
        turnedOff.throughCloudKit = false
        #expect(turnedOff.cloudKit == nil, "turned off, the key goes")
    }

    /// Since easels sync, each bundle in sync-history.json keeps its easels (without pictures), what
    /// Easel.merge merges against. An entry, or a whole history, from an older Cra has none.
    @Test func syncHistoryWithEaselsLoadsAsRecorded() throws {
        let (loaded, recorded) = try Self.load("sync-history-easels.json", as: SyncHistory.self)
        #expect(loaded == recorded)
        #expect(loaded.entries.map { $0.easels?.map(\.title) } == [["Board", "Plan"], nil])
        #expect(try Self.load("sync-history.json", as: SyncHistory.self).loaded.entries.allSatisfy { $0.easels == nil })
        #expect(try Self.roundTrips(loaded))
        let saved = try #require(JSONSerialization.jsonObject(with: Self.encoder.encode(loaded)) as? [String: Any])
        let file = try #require(JSONSerialization.jsonObject(with: Self.data("recorded", "sync-history-easels.json")) as? [String: Any])
        #expect(NSDictionary(dictionary: saved).isEqual(to: file))
    }

    @Test func archiveHistoryAndRankingLoadAsRecorded() throws {
        let archive = try Self.load("archive.json", as: [ArchivedItem].self)
        #expect(archive.loaded == archive.recorded)
        let history = try Self.load("history.json", as: [HistoryEntry].self)
        #expect(history.loaded == history.recorded)
        let ranking = try Self.load("commandbar.json", as: RankingData.self)
        #expect(ranking.loaded == ranking.recorded)
        #expect(try Self.roundTrips(archive.loaded) && Self.roundTrips(history.loaded) && Self.roundTrips(ranking.loaded))
    }

    /// `archive.ndjson` and `history.ndjson` load byte-for-byte as recorded and replay deterministically onto
    /// `archive.json` and `history.json`.
    @Test func archiveAndHistoryJournalsLoadAndReplayAsRecorded() throws {
        let sortedEncoder = NDJSONJournal.makeEncoder(sortedKeys: true)

        let archiveInput = NDJSONJournal.decode(ArchiveJournalOp.self, from: try Self.data("input", "archive.ndjson"))
        let archiveRecordedData = try Self.data("recorded", "archive.ndjson")
        let archiveRecorded = NDJSONJournal.decode(ArchiveJournalOp.self, from: archiveRecordedData)
        #expect(!archiveInput.hadTornTail && !archiveRecorded.hadTornTail)
        #expect(archiveInput.ops == archiveRecorded.ops)
        #expect(try NDJSONJournal.encode(archiveInput.ops, encoder: sortedEncoder) == archiveRecordedData)

        var replayedArchive = try Self.load("archive.json", as: [ArchivedItem].self).loaded
        ArchiveJournal.replay(&replayedArchive, ops: archiveInput.ops)
        #expect(replayedArchive.map(\.id) == [
            UUID(uuidString: "D0000000-0000-0000-0000-0000000000A3")!,
            UUID(uuidString: "D0000000-0000-0000-0000-0000000000A1")!,
        ])

        let historyInput = NDJSONJournal.decode(HistoryJournalOp.self, from: try Self.data("input", "history.ndjson"))
        let historyRecordedData = try Self.data("recorded", "history.ndjson")
        let historyRecorded = NDJSONJournal.decode(HistoryJournalOp.self, from: historyRecordedData)
        #expect(!historyInput.hadTornTail && !historyRecorded.hadTornTail)
        #expect(historyInput.ops == historyRecorded.ops)
        #expect(try NDJSONJournal.encode(historyInput.ops, encoder: sortedEncoder) == historyRecordedData)

        var replayedHistory = try Self.load("history.json", as: [HistoryEntry].self).loaded
        HistoryJournal.replay(&replayedHistory, ops: historyInput.ops)
        #expect(replayedHistory.map(\.url) == ["https://docs.example.com/guide"])
        #expect(replayedHistory.first?.profiles == ["default"] && replayedHistory.first?.typedCount == 1)
    }

    /// keybindings.json keeps its bytes: KeyChord encodes exactly as the AppKit Shortcut did.
    /// A file from before the priorities (#374) loads with every action at its default.
    @Test func keybindingsSaveByteForByte() throws {
        let loaded = try Self.decoder.decode(KeyBindingOverrides.self, from: Self.data("input", "keybindings.json"))
        #expect(try Self.encoder.encode(loaded) == Self.data("recorded", "keybindings.json"))
        #expect(loaded.shortcuts["nextTab"] == [KeyChord(key: KeyChord.tab, modifiers: 1 << 18), KeyChord(key: KeyChord.right, modifiers: 1 << 20 | 1 << 19)])
        #expect(loaded.priorities.isEmpty)
    }

    /// keybindings.json with priorities (#374): each action's on its chords, kept as written; a value
    /// this Cra doesn't know ("askEveryTime" on reload) loads as the default and is dropped on save.
    /// Cra from before the priorities reads the same shortcuts from it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/374"))
    func keybindingsPrioritiesLoadAsRecorded() throws {
        let input = try Self.data("input", "keybindings-priority.json")
        let loaded = try Self.decoder.decode(KeyBindingOverrides.self, from: input)
        #expect(try Self.encoder.encode(loaded) == Self.data("recorded", "keybindings-priority.json"))
        #expect(loaded.priorities == ["closeTab": .preferWebsites, "find": .useBoth, "nextTab": .preferCra])
        #expect(loaded.priority(for: "reload") == .preferWebsites && loaded.priority(for: "newTab") == .preferCra)
        #expect(try Self.decoder.decode([String: [KeyChord]].self, from: input) == loaded.shortcuts)
        #expect(try Self.roundTrips(loaded))
    }

    /// pinned-extensions.json: the one list of before #107 loads as every profile's and stays an
    /// array when saved; per-profile lists keep an emptied profile's empty list.
    /// protected-media.json (docs/protected-media.md): the Safari's Engine choices and closed toasts,
    /// kept as written; a file from before a key existed loads with that list empty.
    @Test func protectedMediaChoicesLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("protected-media.json", as: ProtectedMediaChoices.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        #expect(try Self.encoder.encode(loaded) == Self.data("recorded", "protected-media.json").dropLast(
            try Self.data("recorded", "protected-media.json").last == 0x0A ? 1 : 0))
        let sites = ProtectedMediaSites(extraHosts: loaded.added, removedHosts: loaded.removed)
        #expect(sites.engine(for: "https://www.viaplay.dk/film") == .webKit)
        #expect(sites.engine(for: "https://stream.example.org/") == .webKit)
        #expect(sites.engine(for: "https://www.netflix.com/") == .chromium)
        let empty = try Self.decoder.decode(ProtectedMediaChoices.self, from: Data(#"{"told":["Netflix"]}"#.utf8))
        #expect(empty == ProtectedMediaChoices(told: ["Netflix"]))
        #expect(empty.telling("Netflix") == empty && empty.telling("Max").told == ["Netflix", "Max"])
        #expect(empty.choosing(.webKit, for: "https://www.viaplay.dk/").added == ["www.viaplay.dk"])
    }

    /// page-watches.json (Notify Me): a watch's snapshot is saved normalised; a watch from before a key existed loads
    /// with its default (the registration page: no title, sentence or history, a daily interval for one it can't
    /// read); a watch without an address and a history event it can't read are left out, not the file. The reading of
    /// a watch's sentence (`condition`, added with the staged judgement, 5 Dec 2026) is kept; one of a kind this Cra
    /// doesn't know, or on a watch for any change, loads as none and is read again at the next check. Added 5 Dec 2026
    /// with the watch that says when it keeps failing and remembers changes it dismissed: `dismissed` (absent or
    /// unreadable loads empty), an event's `reason` (one this Cra doesn't know loads as none, the event stays) and
    /// `seenBefore`, and `reading` (the line a watched number stands on, kept normalised, only with a condition about a
    /// number).
    @Test func pageWatchesLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("page-watches.json", as: PageWatches.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        #expect(try Self.encoder.encode(loaded) == Self.data("recorded", "page-watches.json").dropLast(
            try Self.data("recorded", "page-watches.json").last == 0x0A ? 1 : 0))
        #expect(loaded.watches.map(\.url) == ["https://shop.example.com/kettle", "https://events.example.org/registration",
                                              "https://tickets.example.com/tour", "https://news.example.com/"])
        let kettle = loaded.watches[0], registration = loaded.watches[1]
        #expect(kettle.condition == PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is the price below $100?"))
        #expect(loaded.watches[2].condition == nil && loaded.watches[2].lookFor == "tickets go on sale", "a kind this Cra doesn't know")
        #expect(loaded.watches[3].condition == nil && loaded.watches[3].watchesAnyChange, "nothing to read without a sentence")
        #expect(kettle.snapshot == ["Kettle", "Price: $95", "In stock"])
        #expect(kettle.history.map(\.outcome) == [.changed, .matched, .unchanged])
        #expect(kettle.dismissed == ["6cff37092fca41e0"] && registration.dismissed.isEmpty)
        #expect(kettle.reading == "Price: $95" && loaded.watches[3].reading == nil, "where the price stands; none without a number watched")
        #expect(registration.history.map(\.reason) == [nil, nil, .signIn] && registration.history.first?.seenBefore == true)
        #expect(kettle.profileID == UUID(uuidString: "B0000000-0000-0000-0000-000000000002") && kettle.interval == .hourly)
        #expect(registration.interval == .daily && registration.failures == 3 && registration.watchesAnyChange)
        #expect(registration.dueDate() == registration.lastCheckedAt?.addingTimeInterval(1200), "three failures: 20 minutes")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/107"), arguments: ["pinned-extensions.json", "pinned-extensions-profiles.json"])
    func pinnedExtensionsLoadAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.load(name, as: PinnedExtensions.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        if loaded.profiles.isEmpty {
            #expect(try JSONSerialization.jsonObject(with: JSONEncoder().encode(loaded)) is [String])
            #expect(loaded.ids(inProfile: "Profile B0000000-0000-0000-0000-000000000001") == loaded.shared)
        } else {
            #expect(loaded.ids(inProfile: "Default").isEmpty && loaded.ids(inProfile: "Profile 9") == loaded.shared)
        }
    }

    /// extension-profiles.json (#131): a folder's profiles; a folder it doesn't name loads everywhere.
    @Test func extensionProfilesLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("extension-profiles.json", as: ExtensionProfiles.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        #expect(!loaded.loads(folder: "aeblfdkhhhdcdjpifhhbdiojplfjncoa", inProfile: "Default"))
        #expect(loaded.loads(folder: "some-folder", inProfile: "Profile 9"))
    }

    /// web-store-refused.json (#491): the Web Store copies the store refused, by profile.
    @Test(.bug("https://github.com/crabrowser/cra/issues/491"))
    func webStoreRefusalsLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("web-store-refused.json", as: WebStoreRefusals.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        #expect(loaded.isRefused(folder: "aeblfdkhhhdcdjpifhhbdiojplfjncoa", inProfile: "Default"))
        #expect(!loaded.isRefused(folder: "aeblfdkhhhdcdjpifhhbdiojplfjncoa", inProfile: "Profile 9"))
    }

    /// boosts.json holds the user's own Boosts, and disabled-built-in-boosts.json the ids of the Boosts built into Cra
    /// that are turned off. A built-in itself is never saved, so each Cra brings its own version of it; an id no Cra
    /// builds in any more is dropped. A Boost saved before the small wheel handle moved keeps Arc's eighth turn.
    @Test func boostsLoadAsRecorded() throws {
        let (saved, recordedSaved) = try Self.load("boosts.json", as: [Boost].self)
        let (off, recordedOff) = try Self.load("disabled-built-in-boosts.json", as: [UUID].self)
        let boosts = BuiltInBoosts.merged(saved, off: Set(off))
        #expect(BuiltInBoosts.saved(boosts) == recordedSaved)
        #expect(BuiltInBoosts.off(in: boosts) == recordedOff)
        #expect(try Self.roundTrips(BuiltInBoosts.saved(boosts)))
        #expect(boosts.first { $0.id == BuiltInBoosts.webStore.id }?.enabled == false)
    }

    /// shared-extensions.json (discussion #595): the shared extensions, the profiles each was taken out of, and the
    /// uninstalls a profile still owes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/595"))
    func sharedExtensionsLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("shared-extensions.json", as: SharedExtensions.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        let all = ["Default", "Profile B0000000-0000-0000-0000-000000000001", "Profile B0000000-0000-0000-0000-000000000002"]
        #expect(loaded.profiles(of: "cjpalhdlnbpafiamejdnhcphjbkeiagm", allProfiles: all) == Array(all.prefix(2)))
        #expect(loaded.profiles(of: "nngceckbapebfimnlniiiahkandclblb", allProfiles: all) == all)
        #expect(loaded.plan(profile: all[2], installed: ["cjpalhdlnbpafiamejdnhcphjbkeiagm", "nngceckbapebfimnlniiiahkandclblb"])
                == .init(uninstall: ["cjpalhdlnbpafiamejdnhcphjbkeiagm"]))
    }

    /// shared-extensions.json after discussion #595's follow-up: an opt-in share (its profiles, the profile whose data
    /// it uses, switched off) beside a share from before (every profile but the excluded), which keeps its shape.
    @Test(.bug("https://github.com/crabrowser/cra/issues/595"))
    func optInSharedExtensionsLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("shared-extensions-opt-in.json", as: SharedExtensions.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        let all = ["Default", "Profile B0000000-0000-0000-0000-000000000001", "Profile B0000000-0000-0000-0000-000000000002"]
        #expect(loaded.profiles(of: "bpoadfkcbjbfhfodiogcnhhhpibjhbnh", allProfiles: all) == Array(all.prefix(2)))
        #expect(loaded.home(of: "bpoadfkcbjbfhfodiogcnhhhpibjhbnh") == all[1])
        #expect(!loaded.isOn("bpoadfkcbjbfhfodiogcnhhhpibjhbnh"))
        #expect(loaded.profiles(of: "cjpalhdlnbpafiamejdnhcphjbkeiagm", allProfiles: all) == Array(all.prefix(2)))
        #expect(loaded.home(of: "cjpalhdlnbpafiamejdnhcphjbkeiagm") == nil)
    }

    /// imported-browsers.json (#757): the browsers imported from, whose own folders Cra may read
    /// at launch; a browser listed twice loads once, and it saves as a plain array.
    @Test(.bug("https://github.com/crabrowser/cra/issues/757"))
    func importedBrowsersLoadAsRecorded() throws {
        let (loaded, recorded) = try Self.load("imported-browsers.json", as: ImportedBrowsers.self)
        #expect(loaded == recorded)
        #expect(try Self.roundTrips(loaded))
        #expect(try Self.encoder.encode(loaded) == Self.data("recorded", "imported-browsers.json").dropLast())
        #expect(loaded.contains("chrome") && !loaded.contains("brave"))
    }

    /// mcp.json (Settings ▸ AI ▸ Agents): a file from before Discussion #1183 has no `profiles` and keeps All profiles; a
    /// limited one keeps its list, each profile once, and drops the remembered selection, which only All profiles keeps.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1183"), arguments: ["mcp.json", "mcp-profiles.json"])
    func mcpSettingsLoadAsRecorded(name: String) throws {
        let (loaded, recorded) = try Self.load(name, as: MCPSettings.self)
        #expect(loaded == recorded)
        #expect(MCPSettings.decode(loaded.encoded()) == loaded)
        #expect(try loaded.encoded() == Self.data("recorded", name).dropLast())
        #expect(loaded.profileAccess.isLimited == (name == "mcp-profiles.json"))
    }

    /// mcp.json saved with Ring around the icon (0.1.64, 0.1.65) loads with Glow around the row, which replaced it, and
    /// saves it as "glow" (Discussion #1227).
    @Test(.bug("https://github.com/crabrowser/cra/discussions/1227"))
    func mcpSettingsWithTheRingLoadWithTheGlow() throws {
        let (loaded, recorded) = try Self.load("mcp-ring.json", as: MCPSettings.self)
        #expect(loaded == recorded)
        #expect(loaded.sidebarMark == .glow)
        #expect(try loaded.encoded() == Self.data("recorded", "mcp-ring.json").dropLast())
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1361"))
    func damagedMCPSettingsKeepTheReadableAnswers() throws {
        let (loaded, recorded) = try Self.load("mcp-damaged.json", as: MCPSettings.self)
        #expect(loaded == recorded)
        #expect(loaded.profileAccess == MCPProfileAccess(allowed: ["default"]))
        #expect(loaded.agents.count == 1)
        #expect(!loaded.approvesAgents && !loaded.allowsScripts && loaded.allowsHistory)
        #expect(try loaded.encoded() == Self.data("recorded", "mcp-damaged.json").dropLast())
    }

    // MARK: What the old shapes turn into

    @Test func legacySidebarGetsWhatTheStoreRepairsFrom() throws {
        let doc = try Self.load("sidebar-legacy.json", as: SidebarDocument.self).loaded
        #expect(doc.favoritesContainerID != nil && doc.profiles == nil)
        let shared = try #require(doc.items.first { $0.id == doc.favoritesContainerID })
        #expect(shared.container == .favorites(spaceID: ContainerKind.sharedFavoritesSpaceID),
                "favorites without a space stand for the container every space shared")
        let tab = try #require(doc.items.first { $0.isTab }?.tab)
        #expect(tab.savedURL == tab.url && tab.savedTitle.isEmpty && !tab.muted)
        #expect(tab.faviconKey == "Calendar.Example.com", "a missing favicon key is the host as written")
        let live = try #require(doc.items.first { $0.isLiveFolder }?.liveFolder)
        #expect(live.lastError == nil, "an error this version doesn't know is dropped, not fatal")
        #expect(live.filter.attributes == .reviewRequests && live.hiddenItems.isEmpty && live.ssoOrganizations.isEmpty)
        let split = try #require(doc.items.first { $0.isSplit }?.split)
        #expect(split == SplitData())
    }

    @Test func legacySettingsMigrate() throws {
        let legacy = try Self.loadSettings("settings-legacy.json").loaded
        #expect(legacy.defaultLinkDestination == .mostRecentSpace && !legacy.openExternalLinksInLittleWindow,
                "Links from other apps → Little Window off becomes the most recent space")
        #expect(legacy.linkRoutes.map(\.text) == ["meet.google.com"], "settings from before Air Traffic Control get Arc's Meet route")
        #expect(legacy.newTabButtonAtTop, "the New Tab row goes back above Today once")
        #expect(legacy.showToolbar, "Arc's toolbar preference wins over the 0.1.0 value")

        let bad = try Self.loadSettings("settings-bad-routes.json").loaded
        #expect(bad.defaultLinkDestination == .littleWindowInUse && bad.linkRoutes.isEmpty)
    }

    @Test func legacyWindowsBecomeOneWindow() throws {
        let prefs = try Self.load("windows-legacy.json", as: WindowPrefs.self).loaded
        #expect(prefs.windows.count == 1 && prefs.sidebarWidth == 300 && prefs.littleWindowSize == nil)
        let w = prefs.windows[0]
        #expect(!w.sidebarVisible && w.frame == "{{0, 0}, {1200, 800}}" && !w.isIncognito)
        #expect(w.selectedTabPerSpace[try #require(w.focusedSpaceID)] != nil)
    }

    // MARK: The toolbar migration, moved out of the decoder

    @Test func decodingNeverReadsArc() throws {
        let settings = try Self.decoder.decode(AppSettings.self, from: Self.data("input", "settings-empty.json"))
        #expect(!settings.toolbarDefaultMigrated && !settings.showToolbar, "the decoder leaves the toolbar for the migration")
    }

    @Test(arguments: [(true as Bool?, true), (false, false), (nil, false)])
    func unmarkedSettingsTakeArcsToolbarOnce(arc: Bool?, shown: Bool) throws {
        var settings = try Self.decoder.decode(AppSettings.self, from: Self.data("input", "settings-legacy.json"))
        settings.migrateToolbarDefault(arcShowsToolbar: arc)
        #expect(settings.showToolbar == shown && settings.toolbarDefaultMigrated)
        settings.migrateToolbarDefault(arcShowsToolbar: !shown)
        #expect(settings.showToolbar == shown, "a second launch keeps the migrated value")
    }

    @Test func markedSettingsNeverAskArc() throws {
        var settings = try Self.decoder.decode(AppSettings.self, from: Self.data("input", "settings.json"))
        settings.migrateToolbarDefault(arcShowsToolbar: { Issue.record("Arc's preference was read"); return false }())
        #expect(settings.showToolbar)
        var fresh = AppSettings()
        fresh.migrateToolbarDefault(arcShowsToolbar: { Issue.record("Arc's preference was read"); return true }())
        #expect(!fresh.showToolbar, "a first launch (no settings.json) starts with the toolbar off")
    }
}
