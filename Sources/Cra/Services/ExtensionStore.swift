import AppKit
import CraEngine
import CryptoKit
import Observation

/// Unpacked Chrome extensions, one folder each, loaded at start-up with
/// --load-extension by the Chrome-style page windows, plus the ones Chrome installed
/// into Cra's profile itself (Chrome Web Store, chrome://extensions "Load unpacked").
@MainActor
@Observable
final class ExtensionStore {
    /// After an install, switch or removal in Chromium: the extensions in any profile before and now (the app, #2817).
    @ObservationIgnored var installedChanged: ((_ before: Set<String>, _ now: Set<String>) -> Void)?

    /// Web Store copies whose store install was live this session ("<profile>/<id>"). The copy
    /// keeps its folder until the next launch, when the store install is on disk.
    @ObservationIgnored private var liveStoreInstalls: Set<String> = []

    @ObservationIgnored private var copyRemovals = ExtensionCopyRemovals()

    /// Set once a quit is confirmed: an install it cuts short says nothing about the store (#491).
    @ObservationIgnored var isQuitting = false

    /// Extension IDs asked of the store in a profile this session ("<profile>/<id>"), each once.
    @ObservationIgnored private var webStoreAsked: Set<String> = []
    /// Profiles already checked by `installFromWebStore` since the last extension reload.
    @ObservationIgnored private var webStoreCheckedProfiles: Set<String> = []
    /// Shares state already reconciled per profile since the last shares/reload change.
    @ObservationIgnored private var reconciledSharedProfiles: [String: SharedExtensions] = [:]

    /// The Web Store extensions shared with every profile (shared-extensions.json).
    private(set) var shares = ExtensionStore.loadShared()

    /// Shared extensions asked of the store in a profile this session ("<profile>/<id>"), each once.
    @ObservationIgnored var sharedAsked: Set<String> = []

    /// What Cra installed in each tab container's folder because its profile has it (container-extensions.json).
    @ObservationIgnored var containerRecord = ExtensionStore.loadContainerRecord()

    /// Set while a container folder is brought in line, so the settings change it makes doesn't start another.
    @ObservationIgnored var reconcilingContainers = false

    private(set) var entries: [Entry] = []

    /// Set once the folder changed in this session; a restart loads the change.
    private(set) var needsRestart = false

    init() {
        reload()
        // Keep what was taken over from another browser, so it is only read once.
        if !FileManager.default.fileExists(atPath: Self.pinnedFile.path), !pinned.shared.isEmpty { savePinned() }
    }

    // MARK: Proxy (GitHub #107)

    /// Per profile folder, the turned-on extensions that set the proxy, the one Chromium applies
    /// first. Two of them collide quietly: the others get "controlled_by_other_extensions",
    /// which only the extensions themselves show, so the log and diagnostics name them.
    private(set) var proxyControllers: [String: [ExtensionProxyControl.Controller]] = [:]

    /// Each profile's pins, like Arc's (GitHub #107).
    private(set) var pinned = ExtensionStore.loadPinned()

    private(set) var iconStyles: [String: IconStyle] = {
        guard let data = try? Data(contentsOf: ExtensionStore.iconStylesFile) else { return [:] }
        return (try? JSONDecoder().decode([String: IconStyle].self, from: data)) ?? [:]
    }()

    /// One image per extension for its manifest's icon (false) and one for an icon it set while running (true), so the
    /// toolbar and a tab group's card see the same object until the style or the image it was made from changes.
    @ObservationIgnored private var toolbarIcons: [String: [Bool: (base: NSImage?, image: NSImage?)]] = [:]

    // MARK: Live actions (GitHub #106: chrome.action.setIcon, setTitle)

    /// What extensions set on their toolbar actions while running, from Chromium
    /// (ExtensionActions forwards Extensions.actionUpdated).
    private(set) var actions = ExtensionActionStates()

    /// Decoded icons by their PNG bytes, so a redraw sees the same image until the icon changes.
    @ObservationIgnored private var actionIcons: [Data: NSImage] = [:]

    /// Recent badged icons, so a redraw sees the same image until icon, badge or ink change.
    @ObservationIgnored private var badgedIcons: [(icon: NSImage, badge: ExtensionBadge, tint: NSColor, image: NSImage)] = []
}

extension ExtensionStore {
    struct Entry: Identifiable, Hashable {
        let id: String          // folder name
        let name: String
        let version: String
        let description: String
        let url: URL
        /// Chromium's extension ID (from the manifest key, else the folder path).
        var extensionID: String = ""
        /// The action's manifest icon at 16 pt, with the files for 1x and 2x screens: its
        /// default_icon, else the extension's icons, as Chrome's toolbar picks it.
        var icon: NSImage?
        final class LazyLogo: Hashable {
            let icons: [String: String]
            let folder: URL
            private var decoded = false
            private var cached: NSImage?

            init(icons: [String: String], folder: URL) {
                self.icons = icons
                self.folder = folder
            }

            func load() -> NSImage? {
                if !decoded {
                    decoded = true
                    cached = icons.isEmpty ? nil : ExtensionImporter.icon(icons, folder: folder, points: ExtensionIcons.settingsPoints)
                }
                return cached
            }

            static func == (lhs: LazyLogo, rhs: LazyLogo) -> Bool { lhs.icons == rhs.icons && lhs.folder == rhs.folder }
            func hash(into hasher: inout Hasher) { hasher.combine(icons); hasher.combine(folder) }
        }

        /// The logo Settings ▸ Extensions shows before the name: the manifest's icons at 32 pt, as chrome://extensions
        /// shows them, else the action's. Decoded lazily on first read so cold launch avoids 32 pt PNG decoding.
        fileprivate let logoCache: LazyLogo
        var logo: NSImage? { logoCache.load() }
        /// action / browser_action / page_action default_popup, relative to the folder.
        var popupPath: String?
        /// options_ui.page or options_page, relative to the folder.
        var optionsPath: String?
        /// Installed by Chrome into the profile (Web Store); Chrome owns the folder and
        /// loads changes at once, so removing goes through chrome://extensions.
        var managedByChrome = false
        /// Chromium profile folders ("Default", "Profile <id>") it is installed in; nil for an
        /// --load-extension one that loads into every profile (extension-profiles.json, GitHub #131).
        var profiles: Set<String>?
        /// Profile folders where it is turned off in chrome://extensions. Chromium keeps it off
        /// there across launches, also when --load-extension loads the folder again.
        var disabledProfiles: Set<String> = []
        /// Profile folders that allow it in incognito (chrome://extensions ▸ Allow in Incognito, GitHub #620).
        var incognitoProfiles: Set<String> = []
        /// The Chrome Web Store's own install in some profile, which Settings can share with every profile
        /// (discussion #595).
        var fromWebStore = false
        /// Where Cra gets it from for another profile; nil: Settings can't share it.
        @MainActor var source: ExtensionSource? {
            ExtensionSource.of(id: extensionID, fromWebStore: fromWebStore, uBlockOrigin: UBlockOriginInstall.currentID,
                               installsPackages: ExtensionStore.canInstallPackages)
        }

        func isInstalled(inProfile name: String) -> Bool { profiles?.contains(name) ?? true }
        func isEnabled(inProfile name: String) -> Bool { isInstalled(inProfile: name) && !disabledProfiles.contains(name) }
        /// Turned on in the profile and, in an incognito window, allowed in incognito there.
        func isEnabled(inProfile name: String, incognito: Bool) -> Bool {
            isEnabled(inProfile: name) && ExtensionIncognito.lists(allowedInIncognito: incognitoProfiles.contains(name), incognito: incognito)
        }
    }

    /// The menu bar's Extensions menu and the toolbar read this one.
    static let shared: ExtensionStore = {
        let store = ExtensionStore()
        // An install, switch or removal in chrome://extensions or the Web Store (main queue).
        CraEngineRuntime.setExtensionSettingsChangeHandler { [weak store] in
            MainActor.assumeIsolated {
                guard let store else { return }
                let before = Set(store.entries.map(\.extensionID))
                store.reload()
                store.installedChanged?(before, Set(store.entries.map(\.extensionID)))
            }
        }
        return store
    }()

    /// CraEngine loads the same folder (it also honours CRA_DATA_DIR).
    nonisolated static var directory: URL { AppPaths.supportDir.appendingPathComponent("Extensions", isDirectory: true) }

    /// The folders --load-extension loads at start-up, in name order, and the switch that says
    /// which profiles load each (CraEngineRuntime.setExtensionPaths).
    nonisolated static func loadList(profileIsFree: Bool = true) -> (paths: [String], profiles: String?) {
        let fm = FileManager.default
        // Before Chromium starts: a copy the store already installed in a profile must not load
        // there again, or --load-extension would put the copy back over the store's install.
        let profiles = chromiumProfiles()
        if profileIsFree {
            let settings = ExtensionImporter.memoizedSettingsLookup { profile in
                ExtensionImporter.settings(inProfile: AppPaths.chromiumCache.appendingPathComponent(profile, isDirectory: true))
            }
            dropWebStoreCopies(profiles: profiles, settings: settings)
            dropUnpackedCopies(profiles: profiles, settings: settings)
        }
        let names = ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
            .filter { fm.fileExists(atPath: directory.appendingPathComponent($0).appendingPathComponent("manifest.json").path) }
        return (names.map { loadFolder(directory.appendingPathComponent($0, isDirectory: true)).path },
                loadProfiles().commandLineValue(forFolders: names, containers: containerFoldersForLoadList()))
    }

    /// The folder Chromium loads for Extensions/<name>: an extension an app ships is a link to its folder in the app
    /// (UnpackedCopies.linksInPlace, #1328), and loads from there, so it keeps the ID that folder's path gives it.
    nonisolated static func loadFolder(_ folder: URL) -> URL {
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) != nil else { return folder }
        return folder.resolvingSymlinksInPath()
    }

    /// Puts the unpacked extension at `source` in as `dest`: a link to an extension an app ships, a copy of any other.
    nonisolated private static func place(_ source: URL, at dest: URL) throws {
        let fm = FileManager.default
        if UnpackedCopies.linksInPlace(path: source.path) {
            try? fm.removeItem(at: dest)
            try fm.createSymbolicLink(at: dest, withDestinationURL: source)
        } else {
            try fm.copyItem(at: source, to: dest)
        }
    }

    nonisolated static func isInstalled(id: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(id).appendingPathComponent("manifest.json").path)
    }

    /// Copies an extension imported from Arc or Dia in as Extensions/<id>,
    /// replacing an older copy of the same extension. It loads in `profiles` (nil: every
    /// profile) from the next launch.
    nonisolated static func importExtension(_ ext: ImportableExtension, profiles: Set<String>?) throws {
        let existed = isInstalled(id: ext.id)
        try importExtension(ext)
        // Imported again: the store may take it now (#491).
        var refusals = loadRefusals()
        if refusals.forget(folder: ext.id) { saveRefusals(refusals) }
        var scopes = loadProfiles()
        scopes.add(folder: ext.id, profiles: profiles, folderExisted: existed)
        try saveProfiles(scopes)
    }

    /// Rebuild from Arc (#131): an extension an older import left loading everywhere gets the
    /// profiles that had it. One that already has its own list keeps it.
    nonisolated static func scopeImported(folder: String, profiles: Set<String>?) {
        var scopes = loadProfiles()
        guard scopes.profiles(ofFolder: folder) == nil, let profiles else { return }
        scopes.add(folder: folder, profiles: profiles, folderExisted: false)
        try? saveProfiles(scopes)
    }

    private nonisolated static func importExtension(_ ext: ImportableExtension) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = directory.appendingPathComponent(ext.id, isDirectory: true)
        if UnpackedCopies.linksInPlace(path: ext.folder.path) { return try place(ext.folder, at: dest) }
        let staging = directory.appendingPathComponent(".\(ext.id).importing", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.copyItem(at: ext.folder, to: staging)
        // Web Store verification hashes (_metadata) do not apply to an unpacked copy.
        try? fm.removeItem(at: staging.appendingPathComponent("_metadata"))
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: staging, to: dest)
    }

    /// Cra's Chromium profile folders ("Default", "Profile <id>"), sorted.
    nonisolated static func chromiumProfiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.chromiumCache.path)) ?? [])
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted()
    }

    // MARK: Web Store installs (GitHub #203)

    /// The folders in Extensions/ that hold a Web Store extension (an import from Arc, Dia or
    /// Chrome), with their manifest.
    nonisolated static func webStoreCopies() -> [(folder: String, manifest: [String: Any])] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        return names.compactMap { name in
            let dir = directory.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  WebStoreInstalls.isWebStoreCopy(folder: name, extensionID: chromiumID(key: m["key"] as? String, folder: dir),
                                                  updateURL: m["update_url"] as? String) else { return nil }
            return (name, m)
        }
    }

    /// Each profile where the store has installed a copy's extension stops loading the copy;
    /// a copy no profile loads any more is deleted. True when anything changed.
    @discardableResult
    nonisolated private static func dropWebStoreCopies(profiles: [String], settings: (String) -> [String: Any]) -> Bool {
        var scopes = loadProfiles()
        var changed = false
        for copy in webStoreCopies() {
            for profile in profiles where scopes.loads(folder: copy.folder, inProfile: profile)
                && hasStoreInstall(copy.folder, inProfile: profile, settings: settings(profile)) {
                var next = scopes
                let removeCopy = next.movedToWebStore(folder: copy.folder, profile: profile, allProfiles: Set(profiles))
                if removeCopy {
                    do { try FileManager.default.removeItem(at: directory.appendingPathComponent(copy.folder, isDirectory: true)) }
                    catch {
                        CraLog.note("extension \(copy.folder): could not remove its migrated copy (\(error.localizedDescription))")
                        continue
                    }
                }
                scopes = next
                changed = true
                CraLog.note("extension \(copy.folder) is the Web Store's install in \(profile) now")
                if removeCopy { break }
            }
        }
        if changed {
            do { try saveProfiles(scopes) }
            catch { CraLog.note("extension migration: could not save profile scopes (\(error.localizedDescription))") }
        }
        return changed
    }

    // MARK: Copies of extensions loaded in place (GitHub #299)

    /// A copy in Extensions/ stops loading in each profile that loads its original folder with
    /// chrome://extensions' "Load unpacked", or chrome://extensions lists both; a copy no profile
    /// loads any more is deleted. Before Chromium starts, as dropWebStoreCopies.
    nonisolated private static func dropUnpackedCopies(profiles: [String], settings: (String) -> [String: Any]) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        var scopes = loadProfiles()
        var changed = false
        for folder in names where !folder.hasPrefix(".") {
            for profile in profiles where scopes.loads(folder: folder, inProfile: profile)
                && isLoadedInPlace(folder: folder, settings: settings(profile)) {
                var next = scopes
                let removeCopy = next.stopsLoading(folder: folder, inProfile: profile, allProfiles: Set(profiles))
                if removeCopy {
                    do { try FileManager.default.removeItem(at: directory.appendingPathComponent(folder, isDirectory: true)) }
                    catch {
                        CraLog.note("extension \(folder): could not remove its copy (\(error.localizedDescription))")
                        continue
                    }
                }
                scopes = next
                changed = true
                CraLog.note("extension \(folder) is loaded unpacked from its own folder in \(profile); its copy stops loading there")
                if removeCopy { break }
            }
        }
        if changed {
            do { try saveProfiles(scopes) }
            catch { CraLog.note("extension copies: could not save profile scopes (\(error.localizedDescription))") }
        }
    }

    /// Whether a profile with these extensions.settings loads Extensions/<folder>'s extension
    /// from the folder it was copied from (UnpackedCopies).
    nonisolated private static func isLoadedInPlace(folder: String, settings: [String: Any]) -> Bool {
        let dir = directory.appendingPathComponent(folder, isDirectory: true)
        guard let manifest = manifest(in: dir) else { return false }
        return UnpackedCopies.isLoadedInPlace(copyFolder: folder, copyPath: dir.resolvingSymlinksInPath().path,
                                              copyExtensionID: chromiumID(key: manifest["key"] as? String, folder: dir),
                                              copyName: manifest["name"] as? String, settings: settings) { path in
            Self.manifest(in: URL(fileURLWithPath: path, isDirectory: true))?["name"] as? String
        }
    }

    nonisolated private static func manifest(in folder: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    nonisolated private static func hasStoreInstall(_ id: String, inProfile profile: String, settings: [String: Any]) -> Bool {
        let profileDirectory = AppPaths.chromiumCache.appendingPathComponent(profile, isDirectory: true).resolvingSymlinksInPath()
        guard let installed = WebStoreInstalls.storeInstallDirectory(settings: settings[id] as? [String: Any], extensionID: id,
                                                                    profileDirectory: profileDirectory)?.resolvingSymlinksInPath(),
              installed.deletingLastPathComponent() == profileDirectory.appendingPathComponent("Extensions/\(id)", isDirectory: true),
              let data = try? Data(contentsOf: installed.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = manifest["version"] as? String, !version.isEmpty,
              manifest["manifest_version"] is Int else { return false }
        return true
    }

    /// A store install seen this session that has left its profile's live settings was removed
    /// (chrome://extensions deletes an INTERNAL extension's entry), so its copy stops loading
    /// there, or the next launch would bring the extension back. The copy goes once no profile
    /// loads it; Chromium stopped reading it when the store install replaced it.
    private func dropRemovedStoreInstalls(profiles: [String], live: [String: [String: Any]]) {
        var scopes = Self.loadProfiles()
        var changed = false
        for copy in Self.webStoreCopies() {
            for profile in profiles where scopes.loads(folder: copy.folder, inProfile: profile) {
                guard let settings = live[profile] else { continue }
                let key = "\(profile)/\(copy.folder)"
                if Self.hasStoreInstall(copy.folder, inProfile: profile, settings: settings) {
                    liveStoreInstalls.insert(key)
                    continue
                }
                guard liveStoreInstalls.contains(key), settings[copy.folder] == nil else { continue }
                var next = scopes
                if next.movedToWebStore(folder: copy.folder, profile: profile, allProfiles: Set(profiles)) {
                    do { try FileManager.default.removeItem(at: Self.directory.appendingPathComponent(copy.folder, isDirectory: true)) }
                    catch {
                        CraLog.note("extension \(copy.folder): could not remove its copy (\(error.localizedDescription))")
                        continue
                    }
                }
                liveStoreInstalls.remove(key)
                scopes = next
                changed = true
                CraLog.note("extension \(copy.folder) was removed from \(profile) after its Web Store install; its copy stops loading there")
            }
        }
        if changed {
            do { try Self.saveProfiles(scopes) }
            catch { CraLog.note("extension migration: could not save profile scopes (\(error.localizedDescription))") }
        }
    }

    /// A copy in Extensions/ removed in chrome://extensions stops loading in that profile, or the
    /// next launch would load it again (Chromium only deletes its record of a --load-extension
    /// install). The folder goes once no profile loads it.
    private func dropRemovedCopies(profiles: [String], live: [String: [String: Any]]) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: Self.directory.path)) ?? []).sorted()
        var scopes = Self.loadProfiles()
        var changed = false
        for folder in names where !folder.hasPrefix(".") {
            let dir = Self.directory.appendingPathComponent(folder, isDirectory: true)
            guard let manifest = Self.manifest(in: dir) else { continue }
            let id = Self.chromiumID(key: manifest["key"] as? String, folder: dir)
            for profile in profiles where scopes.loads(folder: folder, inProfile: profile) {
                guard let settings = live[profile],
                      copyRemovals.wasRemoved(folder: folder, copyPath: dir.path, extensionID: id, profile: profile, settings: settings)
                else { continue }
                var next = scopes
                if next.stopsLoading(folder: folder, inProfile: profile, allProfiles: Set(profiles)) {
                    do { try fm.removeItem(at: dir) } catch {
                        CraLog.note("extension \(folder): could not remove its folder (\(error.localizedDescription))")
                        continue
                    }
                }
                scopes = next
                changed = true
                CraLog.note("extension \(folder) was removed from \(profile); it stops loading there")
            }
        }
        if changed {
            do { try Self.saveProfiles(scopes) }
            catch { CraLog.note("extension removal: could not save profile scopes (\(error.localizedDescription))") }
        }
    }

    /// A page in `profile` has loaded, so the profile's extensions are up: its Web Store copies
    /// are installed from the store there (Cra.installFromWebStore, the store's own install).
    /// The store's version may not ask for more permissions than the copy the person picked.
    func installFromWebStore(using browser: CraBrowser, profile: String) {
        guard !webStoreCheckedProfiles.contains(profile) else { return }
        webStoreCheckedProfiles.insert(profile)
        let copies = Self.webStoreCopies()
        guard !copies.isEmpty else { return }
        let scopes = Self.loadProfiles()
        let refused = Self.loadRefusals()
        let live = Self.extensionSettings(inProfile: profile)
        for copy in copies where !webStoreAsked.contains("\(profile)/\(copy.folder)") {
            if refused.isRefused(folder: copy.folder, inProfile: profile), scopes.loads(folder: copy.folder, inProfile: profile),
               !WebStoreInstalls.isStoreInstall(settings: live[copy.folder] as? [String: Any]) {
                webStoreAsked.insert("\(profile)/\(copy.folder)")
                CraLog.note("extension \(copy.folder): the Web Store refused it in \(profile) before; it stays the imported copy there")
                continue
            }
            guard !WebStoreInstalls.pendingProfiles(folder: copy.folder, extensionID: copy.folder, scopes: scopes,
                                                    profiles: [profile], settings: { _ in live }, refused: refused).isEmpty,
                  let params = try? JSONSerialization.data(withJSONObject: ["id": copy.folder, "manifest": copy.manifest]) else { continue }
            webStoreAsked.insert("\(profile)/\(copy.folder)")
            CraLog.note("extension \(copy.folder): installing from the Web Store in \(profile)")
            browser.sendDevToolsMethod("Cra.installFromWebStore", params: String(decoding: params, as: UTF8.self)) { [weak self] _, error in
                DispatchQueue.main.async {
                    if let error {
                        CraLog.note("extension \(copy.folder): Web Store install in \(profile) failed (\(error)); it keeps loading from its folder")
                        // The store's no stands: later launches don't download it again (#491). A quit cutting
                        // the install short is no answer.
                        if self?.isQuitting != true {
                            var refusals = Self.loadRefusals()
                            if refusals.refuse(folder: copy.folder, inProfile: profile) { Self.saveRefusals(refusals) }
                        }
                    }
                    self?.reload()
                }
            }
        }
    }

    // MARK: Shared extensions (GitHub discussion #595)

    nonisolated private static var sharedFile: URL { AppPaths.file("shared-extensions.json") }

    /// Cra's profile folders, Default first, in Settings' order: the profiles a shared extension belongs in, also one
    /// whose Chromium folder isn't made yet. AppDelegate points it at the sidebar's profiles; read live, so a profile
    /// made a moment ago counts.
    static var profileFoldersSource: @MainActor () -> [String] = { ["Default"] + chromiumProfiles().filter { $0 != "Default" } }

    static var profileFolders: [String] { profileFoldersSource() }

    /// Chromium's path for a profile folder (nil for Default), as CraEngineRuntime takes it.
    nonisolated static func profilePath(_ folder: String) -> String? {
        folder == "Default" ? nil : AppPaths.chromiumCache.appendingPathComponent(folder, isDirectory: true).path
    }

    /// Whether this engine can keep a shared extension installed (Chrome's management policy). Engines from
    /// before discussion #595 can't: Settings offers no sharing there.
    static var canShare: Bool { CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setManagedExtensionIDs(_:))) }

    /// Whether this engine installs a signed package in a chosen profile (engine -17, #2521).
    static var canInstallPackages: Bool {
        CraEngineRuntime.responds(to: #selector(CraEngineRuntime.installPackage(_:extension:manifest:profilePath:completion:)))
    }

    nonisolated static func loadShared() -> SharedExtensions {
        guard let data = try? Data(contentsOf: sharedFile) else { return SharedExtensions() }
        return (try? JSONDecoder().decode(SharedExtensions.self, from: data)) ?? SharedExtensions()
    }

    private func saveShared(_ next: SharedExtensions) {
        guard next != shares else { return }
        shares = next
        reconciledSharedProfiles.removeAll()
        do {
            if next.isEmpty {
                if FileManager.default.fileExists(atPath: Self.sharedFile.path) { try FileManager.default.removeItem(at: Self.sharedFile) }
            } else {
                try JSONEncoder().encode(next).write(to: Self.sharedFile, options: .atomic)
            }
        } catch { CraLog.note("shared extensions: could not save (\(error.localizedDescription))") }
        pushManagedExtensions()
    }

    /// Chrome keeps each profile's shared extensions installed, and chrome://extensions says Cra manages them.
    /// A tab container's folder keeps the profiles' Web Store extensions too, and they use a profile's data there
    /// (ContainerExtensions).
    func pushManagedExtensions() {
        guard Self.canShare else { return }
        let folders = Self.profileFolders
        CraEngineRuntime.setManagedExtensionIDs(ContainerExtensions.managedIDs(base: shares.managedIDs(allProfiles: folders),
                                                                            wanted: containerWanted.has, folders: folders))
        // Shares that use one profile's data (discussion #595's follow-up): the engine routes their chrome.storage.
        if Self.canShareData {
            CraEngineRuntime.setSharedExtensionStorage(containerStorageHomes(folders: folders)
                .mapValues { ["home": $0.home, "profiles": $0.profiles] as [String: Any] })
        }
    }

    /// Whether this engine shares an extension's data between profiles and has its one switch: engines from before
    /// the follow-up on discussion #595 keep each profile's own data, and Settings says so.
    static var canShareData: Bool {
        CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setSharedExtensionStorage(_:)))
    }

    /// The extensions a profile's extensions.settings holds, of any install location.
    nonisolated static func installedIDs(_ settings: [String: Any]) -> Set<String> {
        Set(settings.compactMap { id, value in (value as? [String: Any])?["location"] != nil ? id : nil })
    }

    /// Loaded profiles that no longer have an extension owed an uninstall there are done with it.
    private func settleShared(live: [String: [String: Any]]) {
        var next = shares
        for (profile, settings) in live { next.settle(profile: profile, installed: Self.installedIDs(settings)) }
        saveShared(next)
        pushManagedExtensions()
    }

    /// A loaded profile gets the shared extensions it lacks, from the store, and loses the ones taken out of it.
    /// `browser`, a page in that profile, installs them on an engine from before discussion #595.
    func reconcileShared(profile: String, using browser: CraBrowser? = nil) {
        guard !shares.isEmpty, reconciledSharedProfiles[profile] != shares,
              let live = Self.liveExtensionSettings(inProfile: profile) else { return }
        reconciledSharedProfiles[profile] = shares
        // A profile made since the last push: Chrome keeps its shared extensions too.
        pushManagedExtensions()
        let installed = Self.installedIDs(live)
        var next = shares
        next.settle(profile: profile, installed: installed)
        saveShared(next)
        let plan = shares.plan(profile: profile, installed: installed, refused: Self.loadRefusals())
        let removed = plan.uninstall.filter { uninstallShared($0, profile: profile, using: browser) }
        if !removed.isEmpty {
            // Done: an install the person makes there later is left alone.
            next = shares
            next.settle(profile: profile, installed: installed.subtracting(removed))
            saveShared(next)
        }
        for id in plan.install where !sharedAsked.contains("\(profile)/\(id)") { installShared(id, profile: profile, using: browser) }
    }

    /// Every profile that has loaded, after a change in Settings. One that hasn't follows when it loads.
    func reconcileLoadedProfiles() {
        for profile in Self.profileFolders where CraEngineRuntime.loadState(ofProfile: Self.profilePath(profile)) == 2 {
            reconcileShared(profile: profile)
        }
    }

    @discardableResult
    func uninstallShared(_ id: String, profile: String, using browser: CraBrowser?) -> Bool {
        // The policy has let go of it there already (saveShared): Chrome would refuse otherwise.
        pushManagedExtensions()
        var removed = false
        if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.uninstallExtension(_:profilePath:))) {
            removed = CraEngineRuntime.uninstallExtension(id, profilePath: Self.profilePath(profile))
        } else if let browser, browser.responds(to: #selector(CraBrowser.uninstallExtension(_:))) {
            removed = browser.uninstallExtension(id)
        }
        CraLog.note("shared extension \(id): \(removed ? "removed from" : "could not be removed from") \(profile)")
        return removed
    }

    func installShared(_ id: String, profile: String, using browser: CraBrowser?) {
        // The manifest of an install another profile has: the store's version may not ask for more than it.
        guard let folder = entries.first(where: { $0.extensionID == id })?.url,
              let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            CraLog.note("shared extension \(id): no profile has it to install from; not added to \(profile)")
            return
        }
        let finish = { [weak self] (error: String?) in
            if let error {
                CraLog.note("shared extension \(id): the install in \(profile) failed (\(error))")
                // The store's no stands (#491); a quit cutting the install short is no answer.
                if self?.isQuitting != true {
                    var refusals = Self.loadRefusals()
                    if refusals.refuse(folder: id, inProfile: profile) { Self.saveRefusals(refusals) }
                }
            } else {
                CraLog.note("shared extension \(id): installed in \(profile)")
            }
            self?.reload()
        }
        if id == UBlockOriginInstall.currentID, Self.canInstallPackages {
            installUBlockOrigin(id, manifest: String(decoding: data, as: UTF8.self), profile: profile, finish: finish)
        } else if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.installWebStoreExtension(_:manifest:profilePath:completion:))) {
            sharedAsked.insert("\(profile)/\(id)")
            CraLog.note("shared extension \(id): installing from the Web Store in \(profile)")
            CraEngineRuntime.installWebStoreExtension(id, manifest: String(decoding: data, as: UTF8.self),
                                                   profilePath: Self.profilePath(profile)) { error in finish(error) }
        } else if let browser, let params = try? JSONSerialization.data(withJSONObject: ["id": id, "manifest": manifest]) {
            sharedAsked.insert("\(profile)/\(id)")
            CraLog.note("shared extension \(id): installing from the Web Store in \(profile)")
            browser.sendDevToolsMethod("Cra.installFromWebStore", params: String(decoding: params, as: UTF8.self)) { _, error in
                DispatchQueue.main.async { finish(error) }
            }
        }
    }

    /// uBlock Origin in another profile (#2521): its current signed package, from its own releases. A download that fails
    /// is no answer about the package, so the next launch, or a change in Settings, tries again.
    private func installUBlockOrigin(_ id: String, manifest: String, profile: String, finish: @escaping (String?) -> Void) {
        let key = "\(profile)/\(id)"
        sharedAsked.insert(key)
        CraLog.note("shared extension \(id): installing uBlock Origin's package in \(profile)")
        Task { [weak self] in
            do {
                let file = try await UBlockOriginInstall.shared.package()
                CraEngineRuntime.installPackage(file.path, extension: id, manifest: manifest,
                                              profilePath: Self.profilePath(profile)) { error in finish(error) }
            } catch {
                CraLog.note("shared extension \(id): uBlock Origin's package didn't download for \(profile): \(error)")
                self?.sharedAsked.remove(key)
            }
        }
    }

    /// The line under an extension in Settings ▸ Extensions: which of `profiles` (folder and name, Default first) have it.
    func profilesLine(for e: Entry, profiles: [(folder: String, name: String)]) -> String {
        shares.profilesLine(id: e.extensionID, installedIn: e.profiles, allProfiles: profiles.map(\.folder),
                            names: Dictionary(profiles.map { ($0.folder, $0.name) }, uniquingKeysWith: { a, _ in a }))
    }

    /// Settings ▸ Extensions ▸ Share: a store install goes into every profile, managed by Cra from now on.
    func share(_ e: Entry) {
        var next = shares
        next.share(e.extensionID)
        askStoreAgain(e.extensionID)
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): shared with every profile")
        reconcileLoadedProfiles()
    }

    /// Settings ▸ Extensions ▸ Share across Profiles… (discussion #595's follow-up): the extension set up in `home`
    /// goes into exactly `profiles`, each using home's data; a profile that had its own install keeps it, now on home's
    /// data (Settings asked first). Profiles made later don't get it.
    func share(_ e: Entry, from home: String, with profiles: [String]) {
        var next = shares
        next.share(e.extensionID, from: home, with: profiles, off: e.disabledProfiles.contains(home))
        askStoreAgain(e.extensionID)
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): shared from \(home) with \(next.profiles(of: e.extensionID, allProfiles: Self.profileFolders).joined(separator: ", "))")
        reconcileLoadedProfiles()
        applySharedSwitch(e.extensionID)
    }

    /// Settings' switch for a shared extension: on or off in every profile it is in.
    func setSharedOn(_ e: Entry, _ on: Bool) {
        var next = shares
        guard next.setOn(e.extensionID, on) else { return }
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): turned \(on ? "on" : "off") in all its profiles")
        applySharedSwitch(e.extensionID)
    }

    /// Chrome's switch in each loaded profile follows the shared one; a profile turned the other way in
    /// chrome://extensions turns them all (SharedExtensions.followSwitch).
    private func applySharedSwitch(_ id: String, changed: Set<String> = []) {
        guard Self.canShareData, shares.isShared(id), let e = entries.first(where: { $0.extensionID == id }) else { return }
        let loaded = Self.profileFolders.filter { CraEngineRuntime.loadState(ofProfile: Self.profilePath($0)) == 2 }
        var next = shares
        let result = next.followSwitch(id, offIn: e.disabledProfiles, changed: changed, loaded: loaded, allProfiles: Self.profileFolders)
        saveShared(next)
        for (profile, on) in result.apply.sorted(by: { $0.key < $1.key }) {
            let done = CraEngineRuntime.setExtensionEnabled(id, enabled: on, profilePath: Self.profilePath(profile))
            CraLog.note("shared extension \(id): \(on ? "on" : "off") in \(profile)\(done ? "" : " failed")")
        }
    }

    /// A profile's checkmark under a shared extension: put in (installed there) or taken out (removed there, with its
    /// data in that profile).
    func setShared(_ e: Entry, profile: String, included: Bool) {
        var next = shares
        guard included || next.canExclude(e.extensionID, profile: profile, allProfiles: Self.profileFolders) else {
            CraLog.note("shared extension \(e.extensionID): stays in \(profile), the last of its profiles or not one of \(Self.profileFolders.count)")
            return
        }
        next.setIncluded(e.extensionID, profile: profile, included)
        if included { askStoreAgain(e.extensionID) }
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): \(included ? "put back in" : "taken out of") \(profile)")
        reconcileLoadedProfiles()
    }

    /// Stop Sharing: every install stays where it is, each profile's own again. A share that uses one profile's data
    /// stops only when that profile is the last one in it (SharedExtensions.canStopSharing).
    func stopSharing(_ e: Entry) {
        guard shares.home(of: e.extensionID) == nil || shares.canStopSharing(e.extensionID, allProfiles: Self.profileFolders) else {
            CraLog.note("shared extension \(e.extensionID): still shared with more than one profile; not stopped")
            return
        }
        var next = shares
        next.stopSharing(e.extensionID)
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): no longer shared")
        reload()
    }

    /// Remove for a shared extension: from every profile, each with its data there.
    func removeShared(_ e: Entry) {
        var next = shares
        next.removeEverywhere(e.extensionID, allProfiles: Self.profileFolders)
        saveShared(next)
        CraLog.note("shared extension \(e.extensionID): removed from every profile")
        reconcileLoadedProfiles()
    }

    private func askStoreAgain(_ id: String) {
        sharedAsked = sharedAsked.filter { !$0.hasSuffix("/\(id)") }
        var refusals = Self.loadRefusals()
        if refusals.forget(folder: id) { Self.saveRefusals(refusals) }
    }

    // MARK: Profiles of the Extensions/ folders (GitHub #131)

    nonisolated private static var profilesFile: URL { AppPaths.file("extension-profiles.json") }

    // MARK: Store refusals (GitHub #491)

    nonisolated private static var refusalsFile: URL { AppPaths.file("web-store-refused.json") }

    /// This version's answers: a new Cra asks the store once more (GitHub #2402).
    nonisolated static func loadRefusals() -> WebStoreRefusals {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let saved = (try? Data(contentsOf: refusalsFile)).flatMap { try? JSONDecoder().decode(WebStoreRefusals.self, from: $0) }
        return (saved ?? WebStoreRefusals()).asked(by: version)
    }

    nonisolated private static func saveRefusals(_ refusals: WebStoreRefusals) {
        do {
            if refusals.profiles.isEmpty {
                if FileManager.default.fileExists(atPath: refusalsFile.path) { try FileManager.default.removeItem(at: refusalsFile) }
            } else {
                try JSONEncoder().encode(refusals).write(to: refusalsFile, options: .atomic)
            }
        } catch { CraLog.note("extension store refusals: could not save (\(error.localizedDescription))") }
    }

    nonisolated static func loadProfiles() -> ExtensionProfiles {
        guard let data = try? Data(contentsOf: profilesFile) else { return ExtensionProfiles() }
        return (try? JSONDecoder().decode(ExtensionProfiles.self, from: data)) ?? ExtensionProfiles()
    }

    nonisolated private static func saveProfiles(_ profiles: ExtensionProfiles) throws {
        if profiles.folders.isEmpty {
            if FileManager.default.fileExists(atPath: profilesFile.path) { try FileManager.default.removeItem(at: profilesFile) }
        } else {
            try JSONEncoder().encode(profiles).write(to: profilesFile, options: .atomic)
        }
    }

    func reload() {
        webStoreCheckedProfiles.removeAll()
        reconciledSharedProfiles.removeAll()
        let fm = FileManager.default
        try? fm.createDirectory(at: ExtensionStore.directory, withIntermediateDirectories: true)
        let root = AppPaths.chromiumCache
        let profiles = Self.chromiumProfiles()
        let live = Dictionary(uniqueKeysWithValues: profiles.compactMap { p in Self.liveExtensionSettings(inProfile: p).map { (p, $0) } })
        let settings = Dictionary(uniqueKeysWithValues: profiles.map {
            ($0, live[$0] ?? ExtensionImporter.settings(inProfile: root.appendingPathComponent($0, isDirectory: true)))
        })
        dropRemovedStoreInstalls(profiles: profiles, live: live)
        dropRemovedCopies(profiles: profiles, live: live)
        let names = (try? fm.contentsOfDirectory(atPath: ExtensionStore.directory.path)) ?? []
        let disabled = settings.mapValues(ExtensionImporter.disabledIDs(settings:))
        let incognito = settings.mapValues(ExtensionIncognito.allowedIDs(settings:))
        let scopes = Self.loadProfiles()
        var list = names.sorted().compactMap { name -> Entry? in
            guard var entry = Self.entry(id: name, folder: ExtensionStore.directory.appendingPathComponent(name, isDirectory: true),
                                         extensionID: nil) else { return nil }
            entry.profiles = scopes.profiles(ofFolder: name)
            // The store's install, or the folder it copies loaded in place (#299), stands in for it there.
            let migrated = Set(profiles.filter {
                scopes.loads(folder: name, inProfile: $0)
                    && (Self.hasStoreInstall(entry.extensionID, inProfile: $0, settings: settings[$0] ?? [:])
                        || Self.isLoadedInPlace(folder: name, settings: settings[$0] ?? [:]))
            })
            if !migrated.isEmpty {
                entry.profiles = (entry.profiles ?? Set(profiles)).subtracting(migrated)
                if entry.profiles?.isEmpty == true { return nil }
            }
            entry.disabledProfiles = Set(profiles.filter { disabled[$0]?.contains(entry.extensionID) == true })
            entry.incognitoProfiles = Set(profiles.filter { incognito[$0]?.contains(entry.extensionID) == true })
            return entry
        }
        let loaded = Set(list.map(\.extensionID))
        // Each profile has its own Web Store extensions: note which profiles hold each one.
        var managed: [Entry] = []
        for profile in profiles {
            // Turned-off ones stay listed (as off) so their pins come back with them.
            for e in ExtensionImporter.extensions(settings: settings[profile] ?? [:], inProfile: root.appendingPathComponent(profile, isDirectory: true)) {
                // The store's install of a copy that still loads from its folder in other profiles.
                if loaded.contains(e.id) {
                    guard let i = list.firstIndex(where: { $0.extensionID == e.id }), list[i].profiles?.contains(profile) == false else { continue }
                    list[i].profiles?.insert(profile)
                    if !e.isEnabled { list[i].disabledProfiles.insert(profile) }
                    if incognito[profile]?.contains(e.id) == true { list[i].incognitoProfiles.insert(profile) }
                    continue
                }
                var i = managed.firstIndex(where: { $0.extensionID == e.id })
                if i == nil, var entry = Self.entry(id: e.id, folder: e.folder, extensionID: e.id) {
                    entry.managedByChrome = true
                    entry.profiles = []
                    managed.append(entry)
                    i = managed.count - 1
                }
                guard let i else { continue }
                managed[i].profiles?.insert(profile)
                if WebStoreInstalls.isStoreInstall(settings: settings[profile]?[e.id] as? [String: Any]) { managed[i].fromWebStore = true }
                if !e.isEnabled { managed[i].disabledProfiles.insert(profile) }
                if incognito[profile]?.contains(e.id) == true { managed[i].incognitoProfiles.insert(profile) }
            }
        }
        let next = list + managed.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // chrome://extensions switches, in the log: a report of a click on a turned-off extension
        // shows when Cra learned about it.
        for e in next {
            guard let old = entries.first(where: { $0.extensionID == e.extensionID }) else { continue }
            for p in e.disabledProfiles.subtracting(old.disabledProfiles).sorted() { CraLog.note("extension \(e.extensionID) turned off in \(p)") }
            for p in old.disabledProfiles.subtracting(e.disabledProfiles).sorted() { CraLog.note("extension \(e.extensionID) turned on in \(p)") }
        }
        let before = entries
        entries = next
        // A shared extension turned on or off in one profile's chrome://extensions: the same in all of them. Only a
        // profile that had it before and switched since counts; one that just loaded follows (#595 follow-up).
        for e in next where shares.isShared(e.extensionID) {
            let old = before.first { $0.extensionID == e.extensionID }
            let flipped = e.disabledProfiles.symmetricDifference(old?.disabledProfiles ?? [])
                .intersection(old?.profiles ?? []).intersection(e.profiles ?? [])
            applySharedSwitch(e.extensionID, changed: flipped)
        }
        pinned.removeAll { id in !entries.contains { $0.extensionID == id } }
        noteProxyControllers(settings: settings)
        settleShared(live: live)
        // A change in a profile's extensions reaches the containers' folders that are open.
        reconcileLoadedContainers()
    }

    private func noteProxyControllers(settings: [String: [String: Any]]) {
        var next: [String: [ExtensionProxyControl.Controller]] = [:]
        for (profile, s) in settings {
            let on = Set(entries(inProfile: profile).map(\.extensionID))
            let c = ExtensionProxyControl.controllers(settings: s, enabled: on)
            if !c.isEmpty { next[profile] = c }
        }
        // By what the line says: --load-extension reinstalls (new times) on every launch.
        for profile in Set(next.keys).union(proxyControllers.keys).sorted() {
            let line = Self.proxyLine(next[profile] ?? [])
            if line != Self.proxyLine(proxyControllers[profile] ?? []) { CraLog.note("proxy in \(profile): " + line) }
        }
        proxyControllers = next
    }

    /// The line for one profile folder, as a page's failed load in cra.log names it.
    func proxyLine(inProfile name: String) -> String { Self.proxyLine(proxyControllers[name] ?? []) }

    /// "set by <id> (<config>), overriding <id>, <id>", or "not set by an extension".
    static func proxyLine(_ controllers: [ExtensionProxyControl.Controller]) -> String {
        guard let first = controllers.first else { return "not set by an extension" }
        let others = controllers.dropFirst().map(\.extensionID)
        return "set by \(first.extensionID) (\(first.config))" + (others.isEmpty ? "" : ", overriding " + others.joined(separator: ", "))
    }

    /// The extensions a page in this Chromium profile folder can run; running another
    /// profile's extension there, or one turned off there, crashes Chromium. Arc's toolbar and
    /// Site Control Center leave turned-off extensions out (Chrome's toolbar model), and an incognito
    /// window the ones its profile doesn't allow in incognito (#620).
    func entries(inProfile name: String, incognito: Bool = false) -> [Entry] {
        entries.filter { $0.isEnabled(inProfile: name, incognito: incognito) }
    }

    /// The icon of an extension in a profile, turned on or not, for a tab group it made (GroupIcon): its manifest's, in the
    /// style picked for its toolbar button. An icon it sets while running (chrome.action.setIcon) is left out: that can be
    /// one tab's, or change many times a second, and each change would rebuild the sidebar's list. nil once it is removed
    /// there, or while its icon can't be read.
    func groupIcon(_ extensionID: String, inProfile name: String) -> NSImage? {
        entries.first { $0.extensionID == extensionID && $0.isInstalled(inProfile: name) }.flatMap { styledIcon(for: $0, live: $0.icon) }
    }

    // MARK: Installed, turned on and off in chrome://extensions (GitHub #41, #43)

    /// A profile's extensions.settings. Chromium writes its prefs to disk ~10 s after an install
    /// or a switch, so a profile that has loaded answers from memory (and says when it changes);
    /// the files only for one no space has opened yet, where nothing can have changed.
    private static func extensionSettings(inProfile name: String) -> [String: Any] {
        liveExtensionSettings(inProfile: name)
            ?? ExtensionImporter.settings(inProfile: AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true))
    }

    /// A loaded profile's extensions.settings from Chromium's memory; nil before it loads or
    /// once it has shut down.
    static func liveExtensionSettings(inProfile name: String) -> [String: Any]? {
        let dir = AppPaths.chromiumCache.appendingPathComponent(name, isDirectory: true)
        guard let json = CraEngineRuntime.extensionSettings(forProfile: name == "Default" ? nil : dir.path) else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    }

    /// The extension whose options page `url` is (its options_ui/options_page, or Chrome's
    /// chrome://extensions page for it). Chrome keeps one such tab and opening it again selects it.
    func optionsPageOwner(_ url: String) -> String? {
        guard let u = URLComponents(string: url) else { return nil }
        if u.scheme == "chrome", u.host == "extensions" {
            return u.queryItems?.first(where: { $0.name == "options" || $0.name == "id" })?.value
        }
        guard u.scheme == "chrome-extension", let id = u.host,
              let options = entries.first(where: { $0.extensionID == id })?.optionsPath else { return nil }
        let path = options.split(separator: "?", maxSplits: 1).first.map(String.init) ?? options
        return u.path == "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ? id : nil
    }

    private static func entry(id: String, folder dir: URL, extensionID: String?) -> Entry? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func str(_ k: String) -> String { (m[k] as? String) ?? "" }
        var title = ExtensionImporter.localized(str("name"), manifest: m, folder: dir)
        if title.hasPrefix("__MSG_") { title = id }
        let action = (m["action"] ?? m["browser_action"] ?? m["page_action"]) as? [String: Any]
        let options = (m["options_ui"] as? [String: Any])?["page"] as? String ?? m["options_page"] as? String
        // A path or {size: path} (React DevTools' grey "disabled" icon until a page uses React).
        let actionIcons = ExtensionImporter.actionIcons(manifest: m)
        let logoIcons = ExtensionIcons.logo(manifest: m["icons"] as? [String: String], action: actionIcons)
        let description = ExtensionImporter.localizedDescription(manifest: m, folder: dir)
        return Entry(id: id, name: title.isEmpty ? id : title, version: str("version"), description: description, url: dir,
                     extensionID: extensionID ?? chromiumID(key: m["key"] as? String, folder: dir),
                     icon: actionIcons.flatMap { ExtensionImporter.icon($0, folder: dir, points: 16) }
                        ?? ExtensionImporter.icon(manifest: m, folder: dir, points: 16),
                     logoCache: Entry.LazyLogo(icons: logoIcons, folder: dir),
                     popupPath: (action?["default_popup"] as? String).flatMap { $0.isEmpty ? nil : $0 }, optionsPath: options)
    }

    /// Chromium's ID: the first 128 bits of SHA-256 over the manifest key (or the
    /// unpacked folder's path), each hex digit mapped 0-f → a-p. A link in Extensions/ is the folder it loads (#1328).
    nonisolated static func chromiumID(key: String?, folder: URL) -> String {
        let input = key.flatMap { Data(base64Encoded: $0) } ?? Data(loadFolder(folder).path.utf8)
        let digest = SHA256.hash(data: input).prefix(16)
        let a = UInt8(ascii: "a")
        return String(decoding: digest.flatMap { [a + ($0 >> 4), a + ($0 & 0xF)] }, as: UTF8.self)
    }

    // MARK: Pinned extensions (Dia's Extensions ▸ Pin Extensions…; toolbar buttons)

    private static var pinnedFile: URL { AppPaths.file("pinned-extensions.json") }

    /// Before Cra has a list of its own, the browser it replaces supplies one: Arc keeps its
    /// pinned extensions in Chromium's `extensions.pinned_extensions` pref, as do Dia and Chrome.
    /// Only a browser the person imported from: Cra reads no other browser's folder unasked (#757).
    private static func loadPinned() -> PinnedExtensions {
        if let data = try? Data(contentsOf: pinnedFile) { return (try? JSONDecoder().decode(PinnedExtensions.self, from: data)) ?? PinnedExtensions() }
        let imported = NativeMessagingHosts.importedBrowsers()
        for source in ([ImportSource.arc, .dia] + ImportSource.allCases.filter({ $0.id == "chrome" })) where imported.contains(source.id) {
            guard let ids = ExtensionImporter.pinnedIDs(inProfile: source.dataDir.appendingPathComponent("Default", isDirectory: true)),
                  !ids.isEmpty else { continue }
            return PinnedExtensions(shared: ids)
        }
        return PinnedExtensions()
    }

    /// Chromium extension IDs in toolbar order, for spaces on this profile folder.
    func pinnedIDs(inProfile profile: String) -> [String] { pinned.ids(inProfile: profile) }

    func isPinned(_ id: String, inProfile profile: String) -> Bool { pinned.isPinned(id, inProfile: profile) }

    func setPinned(_ id: String, _ isPinned: Bool, inProfile profile: String) {
        let before = pinned
        pinned.setPinned(id, isPinned, inProfile: profile)
        if pinned != before { savePinned() }
    }

    /// The pins a profile had in the browser the import came from (GitHub #131): a profile the
    /// import made gets them as its own. Default's become everyone's list while Cra has none
    /// saved yet, as they would at the first launch after the import (loadPinned).
    func seedPinned(_ ids: [String], inProfile profile: String) {
        let before = pinned
        if profile == "Default" {
            guard !FileManager.default.fileExists(atPath: Self.pinnedFile.path), pinned.shared.isEmpty else { return }
            pinned.shared = ids
        } else {
            pinned.seed(ids, inProfile: profile)
        }
        if pinned != before { savePinned() }
    }

    func movePinned(_ id: String, to index: Int, inProfile profile: String) {
        let before = pinned
        pinned.move(id, to: index, inProfile: profile)
        if pinned != before { savePinned() }
    }

    func movePinned(_ id: String, onto target: String, inProfile profile: String) {
        if pinned.move(id, onto: target, inProfile: profile) { savePinned() }
    }

    private func savePinned() {
        try? JSONEncoder().encode(pinned).write(to: Self.pinnedFile, options: .atomic)
        NotificationCenter.default.post(name: .craPinnedExtensionsChanged, object: self)
    }

    // MARK: Toolbar icons (GitHub #9: a pinned extension's button in Cra's monochrome ink)

    /// How a pinned extension's button draws, keyed by Chromium extension ID, so it survives
    /// restarts and extension updates. The extension's own icon is untouched elsewhere.
    struct IconStyle: Codable, Equatable {
        /// Drawn as a template in the toolbar's ink instead of the extension's colours.
        var monochrome = false
        /// An SF Symbol in place of the extension's icon (always monochrome).
        var symbol: String?
        /// An image the user picked, copied into "Extension Icons".
        var imageFile: String?
    }

    /// Symbols offered in place of an extension's icon.
    static let iconSymbols = ["shield.lefthalf.filled", "lock.shield", "key", "lock", "person.badge.key",
                              "eye.slash", "hand.raised", "checkmark.shield", "bolt", "star", "bookmark",
                              "doc.text", "paintbrush", "globe", "puzzlepiece.extension"]

    private static var iconStylesFile: URL { AppPaths.file("extension-icons.json") }

    private static var customIconsDir: URL { AppPaths.supportDir.appendingPathComponent("Extension Icons", isDirectory: true) }

    func iconStyle(_ id: String) -> IconStyle { iconStyles[id] ?? IconStyle() }

    func setIconStyle(_ id: String, _ style: IconStyle) {
        let old = iconStyle(id)
        guard style != old else { return }
        if let file = old.imageFile, file != style.imageFile {
            try? FileManager.default.removeItem(at: Self.customIconsDir.appendingPathComponent(file))
        }
        iconStyles[id] = style == IconStyle() ? nil : style
        toolbarIcons[id] = nil
        try? JSONEncoder().encode(iconStyles).write(to: Self.iconStylesFile, options: .atomic)
    }

    /// Copies `url` in as the extension's toolbar icon.
    func setCustomIcon(_ id: String, from url: URL) throws {
        guard NSImage(contentsOf: url) != nil else {
            throw NSError(domain: "Cra", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("That file is not an image.")])
        }
        let fm = FileManager.default
        try fm.createDirectory(at: Self.customIconsDir, withIntermediateDirectories: true)
        // A new name each time: the old file is removed once the style no longer points at it.
        let name = "\(id)-\(UUID().uuidString.prefix(8)).\(url.pathExtension.isEmpty ? "png" : url.pathExtension)"
        try fm.copyItem(at: url, to: Self.customIconsDir.appendingPathComponent(name))
        var style = iconStyle(id)
        style.symbol = nil
        style.imageFile = name
        setIconStyle(id, style)
    }

    /// The pinned button's image: the extension's icon as it is now on `tab`, the user's
    /// replacement, or either as a template image (the button tints templates with the toolbar's
    /// ink). A monochrome icon follows the extension's own changes.
    func toolbarIcon(for e: Entry, profile: String, tab: UUID?) -> NSImage? {
        styledIcon(for: e, live: liveIcon(for: e, profile: profile, tab: tab))
    }

    /// `live`, the manifest's icon or one the extension set, in the style picked for its button.
    private func styledIcon(for e: Entry, live: NSImage?) -> NSImage? {
        let style = iconStyle(e.extensionID)
        if style == IconStyle() { return live }
        let set = live === e.icon ? nil : live
        if let cached = toolbarIcons[e.extensionID]?[set != nil], cached.base === set { return cached.image }
        var image: NSImage?
        if let symbol = style.symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: e.name)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
            image?.isTemplate = true
        } else {
            if let file = style.imageFile {
                image = NSImage(contentsOf: Self.customIconsDir.appendingPathComponent(file)) ?? live
            } else if style.monochrome, set == nil {
                // From the largest icon: in the 16 px one a plate's edge and the mark blur together.
                let manifest = (try? Data(contentsOf: e.url.appendingPathComponent("manifest.json")))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                image = manifest.flatMap { ExtensionImporter.icon(manifest: $0, folder: e.url, minPixels: 128) } ?? e.icon
            } else {
                image = live
            }
            if style.monochrome { image = image.flatMap(Self.monochrome) }
        }
        toolbarIcons[e.extensionID, default: [:]][set != nil] = (set, image)
        return image
    }

    func applyActionUpdate(_ update: ExtensionActionUpdate, tab: UUID?) {
        var next = actions
        next.apply(update, tab: tab)
        guard next != actions else { return }
        actions = next
    }

    /// Drops the values extensions set for a tab whose page is gone (closed or asleep).
    func forgetActionTab(_ tab: UUID) {
        var next = actions
        next.removeTab(tab)
        guard next != actions else { return }
        actions = next
    }

    /// The icon the extension shows on `tab` (any tab when nil): the one it set there, else
    /// the one it set for every tab, else its manifest's.
    func liveIcon(for e: Entry, profile: String, tab: UUID?) -> NSImage? {
        guard let png = actions.state(extensionID: e.extensionID, profile: profile, tab: tab).icon else { return e.icon }
        if let image = actionIcons[png] { return image }
        guard let image = NSImage(data: png), image.size.width > 0 else { return e.icon }
        // Action icons are 16 pt; Chromium sends the largest scale it has (32 px on Retina).
        image.size = NSSize(width: 16, height: 16 * image.size.height / image.size.width)
        if actionIcons.count > 64 { actionIcons.removeAll() }
        actionIcons[png] = image
        return image
    }

    /// The badge the extension shows on `tab` (chrome.action.setBadgeText), laid out as Arc does.
    func badge(for e: Entry, profile: String, tab: UUID?) -> ExtensionBadge? {
        let font = Self.badgeFont(size: ExtensionBadge.measuringFontSize)
        return ExtensionBadge(state: actions.state(extensionID: e.extensionID, profile: profile, tab: tab),
                              defaultBackground: Self.badgeDefaultBackground) { text in
            Double((text as NSString).size(withAttributes: [.font: font]).width)
        }
    }

    /// The badge's colour when the extension set none: Chromium's neutral container (kColorRefNeutral15
    /// dark, 94 light). Arc's dark one measures the same (1.171); light mode not seen in Arc.
    static var badgeDefaultBackground: ExtensionBadge.RGBA {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return ExtensionBadge.RGBA(hex: dark ? "#282828" : "#EFEDED")!
    }

    /// cra://debug?topBarCost= (#2260): the badge fonts built since launch.
    static var debugBadgeFontBuilds = 0

    /// The badge's bold system font at SF's optical size 24, between its text and display designs:
    /// with it "7", "42" and "1234" take Arc's widths exactly (CoreText's own choice at 9 pt is wider,
    /// the display design narrower; measured 2 Nov 2026).
    static func badgeFont(size: Double) -> NSFont {
        // Built once a size: the top bar measures every pinned extension's badge on each pass (#2260).
        if let font = badgeFonts[size] { return font }
        debugBadgeFontBuilds += 1
        let opticalSize = 0x6F70737A // 'opsz'
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [opticalSize: 24],
        ])
        let font = NSFont(descriptor: descriptor, size: size) ?? base
        badgeFonts[size] = font
        return font
    }
    private static var badgeFonts: [Double: NSFont] = [:]

    /// `icon` with `badge` drawn into it the way Chromium does (IconWithBadgeImageSource): a ring
    /// cut out of the icon, then the badge. The buttons draw the result as is, so a template icon
    /// takes `tint` first and the badge keeps its own colours.
    func badged(_ icon: NSImage?, _ badge: ExtensionBadge?, tint: NSColor) -> NSImage? {
        guard let icon, let badge else { return icon }
        if let hit = badgedIcons.first(where: { $0.icon === icon && $0.badge == badge && $0.tint == tint }) { return hit.image }
        let side = 16.0
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let fit = min(side / max(icon.size.width, 1), side / max(icon.size.height, 1))
            let w = icon.size.width * fit, h = icon.size.height * fit
            let box = NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
            icon.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            if icon.isTemplate {
                tint.setFill()
                box.fill(using: .sourceAtop)
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(roundedRect: badge.cutout, xRadius: badge.cutoutCornerRadius, yRadius: badge.cutoutCornerRadius).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            badge.background.color.setFill()
            NSBezierPath(roundedRect: badge.frame, xRadius: badge.cornerRadius, yRadius: badge.cornerRadius).fill()
            let font = Self.badgeFont(size: ExtensionBadge.fontSize)
            let centred = NSMutableParagraphStyle()
            centred.alignment = .center
            centred.lineBreakMode = .byClipping
            let line = font.ascender - font.descender
            (badge.text as NSString).draw(in: NSRect(x: badge.frame.minX, y: badge.frame.midY - line / 2, width: badge.frame.width, height: line),
                                          withAttributes: [.font: font, .foregroundColor: badge.textColor.color, .paragraphStyle: centred])
            return true
        }
        badgedIcons.append((icon, badge, tint, image))
        if badgedIcons.count > 32 { badgedIcons.removeFirst() }
        return image
    }

    /// An icon as a one-ink template, the way Arc's own toolbar glyphs read. An icon drawn on a
    /// plate (one colour covering most of it: Bitwarden's blue square, Vercel's black disc) keeps
    /// what stands out from the plate, so Bitwarden becomes its shield. Without a plate, colour
    /// reads as ink and white as none, so a white badge keeps only its mark. Ink is scaled so the
    /// strongest is solid; a one-colour glyph (nothing stands out) keeps its silhouette.
    static func monochrome(_ source: NSImage) -> NSImage? {
        let n = 64
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        source.draw(in: NSRect(x: 0, y: 0, width: n, height: n), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let count = n * n
        // Premultiplied: divide the alpha back out before judging the colour.
        func rgb(_ i: Int) -> (Double, Double, Double) {
            let a = Double(data[i * 4 + 3]) / 255
            return (Double(data[i * 4]) / 255 / a, Double(data[i * 4 + 1]) / 255 / a, Double(data[i * 4 + 2]) / 255 / a)
        }
        // The plate: the most common opaque colour (16 levels a channel), if it covers 40 % of the icon.
        var buckets: [Int: (n: Int, r: Double, g: Double, b: Double)] = [:]
        var visible = 0
        for i in 0..<count where data[i * 4 + 3] > 12 {
            visible += 1
            guard data[i * 4 + 3] > 240 else { continue }
            let (r, g, b) = rgb(i)
            let key = Int(r * 15.99) << 8 | Int(g * 15.99) << 4 | Int(b * 15.99)
            let o = buckets[key] ?? (0, 0, 0, 0)
            buckets[key] = (o.n + 1, o.r + r, o.g + g, o.b + b)
        }
        let top = buckets.values.max { $0.n < $1.n }
        let plate = top.flatMap { t in Double(t.n) >= Double(visible) * 0.4 ? (t.r / Double(t.n), t.g / Double(t.n), t.b / Double(t.n)) : nil }
        var ink = [Double](repeating: 0, count: count)
        var inkMax = 0.0
        for i in 0..<count {
            let a = Double(data[i * 4 + 3]) / 255
            guard a > 0 else { continue }
            let (r, g, b) = rgb(i)
            if let p = plate {
                ink[i] = a * min(1, ((r - p.0) * (r - p.0) + (g - p.1) * (g - p.1) + (b - p.2) * (b - p.2)).squareRoot() / 0.5)
            } else {
                ink[i] = a * max(0, 1 - (0.2126 * r + 0.7152 * g + 0.0722 * b))
            }
            inkMax = max(inkMax, ink[i])
        }
        let silhouette = inkMax < 0.08
        for i in 0..<count {
            let a = Double(data[i * 4 + 3]) / 255
            let v = silhouette ? a : min(max((ink[i] / inkMax - 0.1) / 0.5, 0), 1)
            let byte = UInt8((v * 255).rounded())
            data[i * 4] = 0; data[i * 4 + 1] = 0; data[i * 4 + 2] = 0; data[i * 4 + 3] = byte
        }
        guard let cg = ctx.makeImage() else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        return image
    }

    /// Copies an unpacked extension folder (one that holds manifest.json) in; one an app ships is linked, as
    /// Extensions/<its ID> (UnpackedCopies.linksInPlace, #1328).
    func add(folder: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) else {
            throw NSError(domain: "Cra", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("That folder has no manifest.json.")])
        }
        if UnpackedCopies.linksInPlace(path: folder.path) {
            try fm.createDirectory(at: ExtensionStore.directory, withIntermediateDirectories: true)
            let key = Self.manifest(in: folder)?["key"] as? String
            try Self.place(folder, at: ExtensionStore.directory.appendingPathComponent(Self.chromiumID(key: key, folder: folder), isDirectory: true))
            needsRestart = true
            reload()
            return
        }
        var dest = ExtensionStore.directory.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = ExtensionStore.directory.appendingPathComponent("\(folder.lastPathComponent)-\(n)", isDirectory: true)
            n += 1
        }
        try fm.copyItem(at: folder, to: dest)
        needsRestart = true
        reload()
    }

    func remove(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.url)
        if !entry.managedByChrome {
            var scopes = Self.loadProfiles()
            scopes.remove(folder: entry.id)
            try? Self.saveProfiles(scopes)
        }
        needsRestart = true
        reload()
    }
}

extension Notification.Name {
    static let craPinnedExtensionsChanged = Notification.Name("craPinnedExtensionsChanged")
}

extension ExtensionBadge.RGBA {
    var color: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
}
