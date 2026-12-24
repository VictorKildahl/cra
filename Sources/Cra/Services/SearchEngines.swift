import CraEngine
import Foundation
import SQLite3

/// Chromium's search engines, which chrome://settings/searchEngines edits (ChromiumSearchEngine):
/// the default from the profile's pref, read live, and the keywords from its Web Data, read again
/// when the file changes. Profiles are named as CraEngineRuntime takes them: nil is Default.
@MainActor
final class SearchEngines {
    static let shared = SearchEngines()

    /// The engine picked on the settings page; empty until one is.
    static let chosenPref = "default_search_provider_data.template_url_data"
    /// Chromium's copy of whichever engine is the default, its built-in one included.
    static let currentPref = "default_search_provider_data.mirrored_template_url_data"
    static let settingsPage = "chrome://settings/searchEngines"

    private var keywordCache: [String: (modified: Date, engines: [ChromiumSearchEngine])] = [:]
    private var keywordRefreshInFlight: Set<String> = []
    private var keywordRefreshCallbacks: [String: [@MainActor () -> Void]] = [:]
    /// Profiles whose older Cra engine setting went to Chromium this run (once, whatever came of it).
    private var migrated: Set<String> = []

    /// The engine typed searches go to. `legacy` is Cra's own setting: Chromium gets it once while
    /// it has no default of its own, and it stands in until the profile has loaded. A Kagi engine searches with the
    /// profile's saved session link though its row has none (#1297).
    func defaultEngine(profilePath: String?, legacy: SearchEngine) -> ChromiumSearchEngine {
        withKagiSession(profileDefault(profilePath: profilePath, legacy: legacy), profilePath: profilePath)
    }

    /// `engine` as the profile searches with it: a Kagi engine without a token takes the profile's saved one, so the
    /// Kagi Search extension's own provider, or one rebuilt without it, still searches signed in (#1297).
    func withKagiSession(_ engine: ChromiumSearchEngine, profilePath: String?) -> ChromiumSearchEngine {
        guard KagiSessionLink.offers(engine) else { return engine }
        return KagiSessionLink.searching(engine, saved: savedKagiToken(profilePath: profilePath))
    }

    private func profileDefault(profilePath: String?, legacy: SearchEngine) -> ChromiumSearchEngine {
        // A pick on the profile's card that waits for the profile to load (#1057).
        if let waiting = pending[profilePath ?? ""] { return waiting }
        if let chosen = engine(pref: Self.chosenPref, profilePath: profilePath) { return chosen }
        // A profile that hasn't loaded: the default it had when it last ran, from its Preferences file.
        if let profilePath, CraEngineRuntime.loadState(ofProfile: profilePath) != 2,
           let data = try? Data(contentsOf: Self.preferencesFile(profilePath)),
           let last = ProfileSearchEngine.engine(inPreferencesFile: data) { return last }
        let key = profilePath ?? ""
        // The pref reads as nil until the profile has loaded, as {} once it has and holds no engine.
        if legacy != .google, !migrated.contains(key), CraEngineRuntime.preference(Self.chosenPref, forProfile: profilePath) != nil {
            migrated.insert(key)
            // Chromium keeps a pick as the engine's GUID and empties the pref above once it has taken it: a profile
            // with a pick of its own keeps it, or Default's engine would take over every other profile at each launch (#1057).
            if hasOwnPick(profilePath: profilePath) { return engine(pref: Self.currentPref, profilePath: profilePath) ?? ChromiumSearchEngine(legacy) }
            let engine = ChromiumSearchEngine.migrating(legacy, among: keywords(profilePath: profilePath))
            if setDefault(engine, profilePath: profilePath) { return engine }
        }
        return engine(pref: Self.currentPref, profilePath: profilePath) ?? ChromiumSearchEngine(legacy)
    }

    /// Settings ▸ Profiles' picker: `engine` becomes that profile's default only, as its own row for it where it has
    /// one, as in Arc (#1057). A profile that hasn't loaded takes it once it has. Cra's setting follows Default's pick
    /// only (ProfileSearchEngine.appSettingFollows), so profiles with no engine of their own take Default's.
    func setDefault(_ engine: ChromiumSearchEngine, profileID: UUID?, store: SidebarStore) {
        let path = store.profilePath(profile: profileID)
        let own = keywords(profilePath: path).first { ($0.isBuiltIn && $0.prepopulateID == engine.prepopulateID) || $0.keyword == engine.keyword }
        setProfileDefault(own ?? engine, profilePath: path)
        if ProfileSearchEngine.appSettingFollows(profile: profileID),
           let legacy = SearchEngine.allCases.first(where: { ChromiumSearchEngine($0).keyword == engine.keyword }) {
            store.settings.searchEngine = legacy
        }
    }

    /// Settings' pick of `engine` for the profile whose engine is now `current` (a keyword). An extension that sets the
    /// profile's engine (the Kagi Search extension from Arc's import) keeps Chromium from taking it: then nothing is set
    /// and that extension comes back, for Settings to ask whether to turn it off (`turnOff(_:andPick:)`), as Chrome's
    /// settings page offers "Turn off" (#1987). Nil once the pick is set.
    func pick(_ engine: ChromiumSearchEngine, current: String, profileID: UUID?, store: SidebarStore) -> ExtensionStore.Entry? {
        if let blocker = controllingExtension(profileID: profileID, store: store),
           ExtensionSearchControl.mustTurnOff(controller: blocker.extensionID, current: current, picked: engine.keyword) {
            CraLog.note("search engine: \(blocker.extensionID) sets it, so \(engine.keyword) waits to turn it off")
            return blocker
        }
        setDefault(engine, profileID: profileID, store: store)
        return nil
    }

    /// The turned-on extension whose search engine a loaded profile uses, if any (#1987).
    func controllingExtension(profileID: UUID?, store: SidebarStore) -> ExtensionStore.Entry? {
        let folder = store.profilePath(profile: profileID).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default"
        guard let settings = ExtensionStore.liveExtensionSettings(inProfile: folder) else { return nil }
        let extensions = ExtensionStore.shared.entries(inProfile: folder)
        guard let id = ExtensionSearchControl.controller(settings: settings, enabled: Set(extensions.map(\.extensionID))) else { return nil }
        return extensions.first { $0.extensionID == id }
    }

    /// Turns `blocker` off in the profile, in every profile it is shared with when it is shared (one switch turns
    /// them all), then makes `engine` the profile's default (#1987).
    func turnOff(_ blocker: ExtensionStore.Entry, andPick engine: ChromiumSearchEngine, profileID: UUID?, store: SidebarStore) {
        let path = store.profilePath(profile: profileID)
        let extensions = ExtensionStore.shared
        if ExtensionStore.canShareData, extensions.shares.isShared(blocker.extensionID) {
            extensions.setSharedOn(blocker, false)
        } else if !CraEngineRuntime.setExtensionEnabled(blocker.extensionID, enabled: false, profilePath: path) {
            return CraLog.note("search engine: \(blocker.extensionID) couldn't be turned off")
        }
        CraLog.note("search engine: turned \(blocker.extensionID) off for \(engine.keyword)")
        setDefault(engine, profileID: profileID, store: store)
    }

    /// Kagi's private session link on the profile's Kagi engine, or off it when `token` is nil (#1284). Chromium takes
    /// the engine's own row back with the new address (same GUID), so the token stays with Kagi when another engine is
    /// picked for a while, and lives only in the profile's Chromium files. False when the profile doesn't search Kagi.
    @discardableResult
    func setKagiToken(_ token: String?, profileID: UUID?, store: SidebarStore) -> Bool {
        let path = store.profilePath(profile: profileID)
        let current = defaultEngine(profilePath: path, legacy: store.settings.searchEngine)
        guard KagiSessionLink.offers(current) else { return false }
        saveKagiToken(token, profilePath: path)
        setProfileDefault(KagiSessionLink.engine(current, token: token), profilePath: path)
        CraLog.note("search engine: Kagi session link \(token == nil ? "cleared" : "set")")
        return true
    }

    /// Saved session links by profile folder ("" is Default), read from their files once (#1297).
    private var kagiTokens: [String: String?] = [:]

    private func savedKagiToken(profilePath: String?) -> String? {
        let key = profilePath ?? ""
        if let known = kagiTokens[key] { return known }
        let token = KagiSessionLink.saved(fromFile: try? Data(contentsOf: kagiTokenFile(profilePath: profilePath)))
        kagiTokens[key] = token
        return token
    }

    /// The token in a file of its own in the profile's folder, readable by this user only, or no file when it is nil.
    private func saveKagiToken(_ token: String?, profilePath: String?) {
        let file = kagiTokenFile(profilePath: profilePath)
        kagiTokens[profilePath ?? ""] = token
        guard let token else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: file.path, contents: KagiSessionLink.fileContents(token), attributes: [.posixPermissions: 0o600]) else {
            return CraLog.note("search engine: the Kagi session link couldn't be saved")
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func kagiTokenFile(profilePath: String?) -> URL {
        profileFolder(profilePath).appendingPathComponent(KagiSessionLink.fileName)
    }

    /// Picks on profiles' cards waiting for the profile to load, by profile folder ("" is Default).
    private var pending: [String: ChromiumSearchEngine] = [:]

    private func setProfileDefault(_ engine: ChromiumSearchEngine, profilePath: String?) {
        let key = profilePath ?? ""
        if CraEngineRuntime.loadState(ofProfile: profilePath) == 2 {
            pending[key] = nil
            if !setDefault(engine, profilePath: profilePath) { CraLog.note("search engine: the profile refused \(engine.keyword)") }
            return
        }
        // Chromium takes a profile's prefs only once it has loaded it (a space's page loads it): until then the pick
        // waits here, and searches and the card read it.
        let waiting = pending[key] != nil
        pending[key] = engine
        CraLog.note("search engine: \(engine.keyword) waits for its profile to load")
        if !waiting { applyWhenLoaded(profilePath) }
    }

    private func applyWhenLoaded(_ profilePath: String?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, let engine = self.pending[profilePath ?? ""] else { return }
            guard CraEngineRuntime.loadState(ofProfile: profilePath) == 2 else { return self.applyWhenLoaded(profilePath) }
            self.pending[profilePath ?? ""] = nil
            let ok = self.setDefault(engine, profilePath: profilePath)
            CraLog.note("search engine: \(engine.keyword) \(ok ? "set" : "refused") once its profile loaded")
        }
    }

    /// Chromium's record of an engine picked as the profile's default (DefaultSearchManager): empty until one is.
    static let pickedGUIDPref = "default_search_provider.guid"

    private func hasOwnPick(profilePath: String?) -> Bool {
        guard let json = CraEngineRuntime.preference(Self.pickedGUIDPref, forProfile: profilePath),
              let guid = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) as? String else { return false }
        return !guid.isEmpty
    }

    private static func preferencesFile(_ profilePath: String) -> URL {
        URL(fileURLWithPath: profilePath, isDirectory: true).appendingPathComponent("Preferences")
    }

    /// Makes `engine` the profile's default, as picking it on the settings page does.
    @discardableResult
    func setDefault(_ engine: ChromiumSearchEngine, profilePath: String?) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: engine.templateURLData),
              let json = String(data: data, encoding: .utf8) else { return false }
        return CraEngineRuntime.setPreference(Self.chosenPref, json: json, forProfile: profilePath)
    }

    private func engine(pref: String, profilePath: String?) -> ChromiumSearchEngine? {
        guard let json = CraEngineRuntime.preference(pref, forProfile: profilePath),
              let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        return ChromiumSearchEngine(templateURLData: d)
    }

    /// Profiles whose space-trigger choice was looked at this run (#944).
    private var spaceDefaultChecked: Set<String> = []

    /// Whether Space after a keyword scopes the command bar in this profile, as "Activate keyword shortcuts with" on
    /// the settings page says. A loaded profile that never picked takes Arc's Tab alone, once (SiteSearch.takesArcSpaceDefault).
    func spaceTriggers(profilePath: String?) -> Bool {
        let key = profilePath ?? ""
        let live = CraEngineRuntime.preference(SiteSearch.spaceTriggersPref, forProfile: profilePath)
        if live != nil, !spaceDefaultChecked.contains(key) {
            spaceDefaultChecked.insert(key)
            let dir = profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
            let file = try? Data(contentsOf: dir.appendingPathComponent("Preferences"))
            if SiteSearch.takesArcSpaceDefault(livePrefJSON: live, preferencesFile: file),
               CraEngineRuntime.setPreference(SiteSearch.spaceTriggersPref, json: "false", forProfile: profilePath) {
                CraLog.note("search engines: keyword shortcuts take Tab alone, as Arc's, in a profile that never picked")
                return false
            }
        }
        return SiteSearch.spaceTriggers(prefJSON: live)
    }

    /// Every row of the profile's keywords table, as the settings page lists them.
    func keywords(profilePath: String?) -> [ChromiumSearchEngine] {
        let file = keywordsFile(profilePath: profilePath)
        guard let modified = Self.modificationDate(file) else { return [] }
        let cached = keywordCache[file.path]
        if let cached, cached.modified == modified { return cached.engines }
        guard let engines = Self.readKeywords(file) else { return cached?.engines ?? [] }
        keywordCache[file.path] = (modified, engines)
        return engines
    }

    /// The profile's keywords and then the engines added in Settings ▸ Profiles, which every profile has (CustomSearchEngine).
    func keywords(profilePath: String?, custom: [CustomSearchEngine]) -> [ChromiumSearchEngine] {
        CustomSearchEngine.joined(keywords(profilePath: profilePath), custom)
    }

    // MARK: Arc's sites in the profile's keywords (SiteSearchSeed, #2563)

    /// Whether the engine has the seeding call (SiteSearchSeeding sets it at launch): with an older one nothing is seeded,
    /// and Arc's list stands in.
    var engineSeedsSiteSearches = false
    /// Profiles seeded, by profile folder ("" is Default): their marker is in their folder, or their seed landed this
    /// session though the marker couldn't be saved yet.
    private var seeded: [String: Bool] = [:]
    /// Seeded profiles whose marker still has to be saved: only the file is tried again, never the steps.
    private var unsavedMarkers: Set<String> = []
    /// Profiles whose seed the engine is carrying out.
    private var seeding: Set<String> = []
    /// Seeds carried out whose write Chromium hasn't landed in Web Data yet (it batches it for five seconds): the steps,
    /// and the watch on the file that looks for them.
    private var unconfirmed: [String: (steps: [SiteSearchSeed.Step], watch: DispatchSourceFileSystemObject?)] = [:]

    /// Whether the profile's own rows decide which sites Tab offers from the typed text's start (it's seeded), or Arc's
    /// list still stands in.
    func rowsDecideSiteSearch(profilePath: String?) -> Bool {
        confirmSeed(profilePath: profilePath)
        return isSeeded(profilePath: profilePath)
    }

    /// Puts Arc's sites into a loaded profile's keywords, once. The marker is written when Web Data shows the seed's
    /// write landed, so a site removed on the search engines page after that never comes back, and a crash before it
    /// seeds again. A profile that hasn't loaded waits until it has. One whose Web Data is there but can't be read, as
    /// while Chromium is still creating it, is tried again each second.
    func seedSiteSearches(profilePath: String?) {
        let key = profilePath ?? ""
        guard engineSeedsSiteSearches else { return }
        if isSeeded(profilePath: profilePath) {
            if unsavedMarkers.contains(key) { saveMarker(profilePath: profilePath) }
            return
        }
        guard !seeding.contains(key), unconfirmed[key] == nil, CraEngineRuntime.loadState(ofProfile: profilePath) == 2 else { return }
        guard let rows = seedRows(profilePath: profilePath) else { return seedLater(profilePath: profilePath) }
        seedTries[key] = nil
        let steps = SiteSearchSeed.steps(for: rows)
        guard !steps.isEmpty else { return markSeeded(profilePath: profilePath) }
        seeding.insert(key)
        CraEngineRuntime.seedSiteSearches(steps.map(\.fields), profilePath: profilePath) { [weak self] applied in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.seeding.remove(key)
                guard applied else { return CraLog.note("search engines: site searches not seeded yet") }
                let watch = self.watchKeywords(profilePath: profilePath) { [weak self] in self?.confirmSeed(profilePath: profilePath) }
                self.unconfirmed[key] = (steps, watch)
                CraLog.note("search engines: Arc's site searches put in \(SearchEngines.profileName(profilePath)), \(steps.count) step(s)")
                self.confirmSeed(profilePath: profilePath)
                // A Web Data the watch couldn't open (a profile's first, not yet created) is looked at again each second.
                if watch == nil { self.confirmLater(profilePath: profilePath, tries: 60) }
            }
        }
    }

    /// Tries left for a loaded profile whose keywords couldn't be read, by profile folder.
    private var seedTries: [String: Int] = [:]
    /// Profiles with a try on its way.
    private var seedWaits: Set<String> = []
    /// CRA_TEST_KEYWORDS_UNREADABLE=<n>: seeding finds the keywords unreadable its first n times (scenario
    /// site-search-seed-waits-for-keywords).
    private var unreadableForTest = Int(ProcessInfo.processInfo.environment["CRA_TEST_KEYWORDS_UNREADABLE"] ?? "") ?? 0

    private func seedRows(profilePath: String?) -> [ChromiumSearchEngine]? {
        if unreadableForTest > 0 { unreadableForTest -= 1; return nil }
        return freshKeywords(profilePath: profilePath)
    }

    private func seedLater(profilePath: String?) {
        let key = profilePath ?? ""
        let left = seedTries[key] ?? 60
        guard left > 0, seedWaits.insert(key).inserted else { return }
        if left == 60 { CraLog.note("search engines: the keywords in \(SearchEngines.profileName(profilePath)) can't be read yet") }
        seedTries[key] = left - 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.seedWaits.remove(key)
            self?.seedSiteSearches(profilePath: profilePath)
        }
    }

    /// The marker, once Web Data shows the seed's write landed.
    private func confirmSeed(profilePath: String?) {
        let key = profilePath ?? ""
        guard let seed = unconfirmed[key], let rows = freshKeywords(profilePath: profilePath),
              SiteSearchSeed.landed(seed.steps, in: rows) else { return }
        seed.watch?.cancel()
        unconfirmed[key] = nil
        markSeeded(profilePath: profilePath)
    }

    private func confirmLater(profilePath: String?, tries: Int) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.unconfirmed[profilePath ?? ""] != nil else { return }
            self.confirmSeed(profilePath: profilePath)
            self.confirmLater(profilePath: profilePath, tries: tries - 1)
        }
    }

    private func isSeeded(profilePath: String?) -> Bool {
        let key = profilePath ?? ""
        if let known = seeded[key] { return known }
        let found = FileManager.default.fileExists(atPath: seedFile(profilePath: profilePath).path)
        seeded[key] = found
        return found
    }

    /// The profile counts as seeded from now on, this session whether or not its marker can be saved yet.
    private func markSeeded(profilePath: String?) {
        let key = profilePath ?? ""
        seeded[key] = true
        unsavedMarkers.insert(key)
        CraLog.note("search engines: Arc's site searches seeded in \(SearchEngines.profileName(profilePath))")
        saveMarker(profilePath: profilePath)
    }

    private func saveMarker(profilePath: String?) {
        do {
            try SiteSearchSeed.fileContents.write(to: seedFile(profilePath: profilePath), options: .atomic)
            unsavedMarkers.remove(profilePath ?? "")
        } catch {
            // Tried again as a profile loads or the bar opens.
            CraLog.note("search engines: the site search marker couldn't be saved")
        }
    }

    /// The profile's rows read now: none when it has no Web Data yet (seeding then loads its keywords, which creates
    /// the file), nil when the file is there but can't be read, which seeding never goes by.
    private func freshKeywords(profilePath: String?) -> [ChromiumSearchEngine]? {
        let file = keywordsFile(profilePath: profilePath)
        guard let modified = Self.modificationDate(file) else { return [] }
        if let cached = keywordCache[file.path], cached.modified == modified { return cached.engines }
        guard let engines = Self.readKeywords(file) else { return nil }
        keywordCache[file.path] = (modified, engines)
        return engines
    }

    private func seedFile(profilePath: String?) -> URL {
        profileFolder(profilePath).appendingPathComponent(SiteSearchSeed.fileName)
    }

    /// No "<profile>: …" in a log line: "Default:" holds "fault:", which every scenario's reject-log fault: refuses.
    private static func profileName(_ profilePath: String?) -> String {
        profilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Default"
    }

    // MARK: Settings ▸ Profiles' engines (CustomSearchEngine)

    /// The field on profile `profileID`'s card: the engine `text` makes joins the app's list, or the reason it doesn't.
    /// That profile's own keywords count as taken.
    func addCustom(_ text: String, profileID: UUID?, store: SidebarStore) -> Result<CustomSearchEngine, CustomSearchEngine.Problem> {
        let added = store.settings.addSearchEngine(text, others: keywords(profilePath: store.profilePath(profile: profileID)))
        switch added {
        case .success(let engine): CraLog.note("search engines: added \(engine.name) as \(engine.keyword), \(engine.chromium.url)")
        case .failure(let problem): CraLog.note("search engines: not added, \(problem)")
        }
        return added
    }

    /// The pencil: engine `id`'s new name and keyword, or the reason they aren't taken. A profile whose default it is
    /// takes them too, as the default is Chromium's copy of the engine (same GUID), or its old keyword would stay there.
    func editCustom(_ id: UUID, name: String, keyword: String, profileID: UUID?, store: SidebarStore) -> CustomSearchEngine.Problem? {
        let others = keywords(profilePath: store.profilePath(profile: profileID))
        if let problem = store.settings.editSearchEngine(id, name: name, keyword: keyword, others: others) {
            CraLog.note("search engines: not changed, \(problem)")
            return problem
        }
        guard let engine = store.settings.customSearchEngines.first(where: { $0.id == id }) else { return nil }
        var defaults = 0
        let profiles: [UUID?] = [nil] + store.profiles.map(\.id)
        for profile in profiles {
            let path = store.profilePath(profile: profile)
            guard profile == nil || path != nil,
                  engine.isSame(as: defaultEngine(profilePath: path, legacy: store.settings.searchEngine)) else { continue }
            setProfileDefault(engine.chromium, profilePath: path)
            defaults += 1
        }
        // No "default: <n>" here: "default:" holds "fault:", which every scenario's reject-log fault: refuses.
        CraLog.note("search engines: changed to \(engine.name) as \(engine.keyword); the default in \(defaults) profile(s)")
        return nil
    }

    /// The remove button. A profile whose default it is keeps it, as Chromium's copy, until another engine is picked.
    func removeCustom(_ id: UUID, store: SidebarStore) {
        guard let engine = store.settings.customSearchEngines.first(where: { $0.id == id }) else { return }
        store.settings.removeSearchEngine(id)
        CraLog.note("search engines: removed \(engine.name) (\(engine.keyword))")
    }

    /// Returns cached keywords without blocking the main thread on SQLite, refreshing off-thread when Web Data changed.
    func cachedKeywords(profilePath: String?, onRefresh: (@MainActor () -> Void)? = nil) -> [ChromiumSearchEngine] {
        let file = keywordsFile(profilePath: profilePath)
        refreshKeywordsAsync(file: file, onRefresh: onRefresh)
        return keywordCache[file.path]?.engines ?? []
    }

    /// Preloads or refreshes the profile's Web Data keywords off the main thread.
    func warmKeywords(profilePath: String?, onRefresh: (@MainActor () -> Void)? = nil) {
        refreshKeywordsAsync(file: keywordsFile(profilePath: profilePath), onRefresh: onRefresh)
    }

    private func refreshKeywordsAsync(file: URL, onRefresh: (@MainActor () -> Void)?) {
        let path = file.path
        if let onRefresh { keywordRefreshCallbacks[path, default: []].append(onRefresh) }
        guard !keywordRefreshInFlight.contains(path) else { return }
        keywordRefreshInFlight.insert(path)
        let cachedModified = keywordCache[path]?.modified
        DispatchQueue.global(qos: .userInitiated).async {
            let modified = Self.modificationDate(file)
            let updated: (Date, [ChromiumSearchEngine])?
            if let modified, modified != cachedModified, let engines = Self.readKeywords(file) {
                updated = (modified, engines)
            } else {
                updated = nil
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.keywordRefreshInFlight.remove(path)
                let callbacks = self.keywordRefreshCallbacks.removeValue(forKey: path) ?? []
                if let (modified, engines) = updated {
                    let previous = self.keywordCache[path]
                    let cachedDate = previous?.modified ?? .distantPast
                    if cachedDate.isAtOrBefore(modified) {
                        self.keywordCache[path] = (modified, engines)
                        if previous?.engines != engines {
                            for callback in callbacks { callback() }
                        }
                    }
                }
            }
        }
    }

    /// Chromium batches keyword writes for up to five seconds. A bar opened in that gap can
    /// pick up the saved shortcuts as soon as Web Data changes.
    func watchKeywords(profilePath: String?, onChange: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        let file = keywordsFile(profilePath: profilePath)
        let fd = open(file.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self, weak source] in
            guard let modified = Self.modificationDate(file), let engines = Self.readKeywords(file),
                  Self.modificationDate(file) == modified else { return }
            DispatchQueue.main.async { [weak self, weak source] in
                guard let self, source?.isCancelled == false else { return }
                // Another bar may already have picked up a newer edit.
                let cachedDate = self.keywordCache[file.path]?.modified ?? .distantPast
                if cachedDate.isAtOrBefore(modified) {
                    self.keywordCache[file.path] = (modified, engines)
                }
                onChange()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    private func keywordsFile(profilePath: String?) -> URL {
        profileFolder(profilePath).appendingPathComponent("Web Data")
    }

    private func profileFolder(_ profilePath: String?) -> URL {
        profilePath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
    }

    private nonisolated static func modificationDate(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
    }

    /// Chromium holds the database open with an exclusive lock, so it is read as immutable: no
    /// locks taken, nothing written. A failed read leaves the last complete result cached.
    nonisolated static func readKeywords(_ file: URL) -> [ChromiumSearchEngine]? {
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2("file:\(path)?immutable=1", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT id, short_name, keyword, url, suggest_url, favicon_url, prepopulate_id, safe_for_autoreplace,
               is_active, starter_pack_id, sync_guid FROM keywords
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        var out: [ChromiumSearchEngine] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            out.append(ChromiumSearchEngine(
                id: sqlite3_column_int64(stmt, 0), name: text(1), keyword: text(2), url: text(3), suggestURL: text(4), faviconURL: text(5),
                prepopulateID: Int(sqlite3_column_int(stmt, 6)), safeForAutoreplace: sqlite3_column_int(stmt, 7) != 0,
                isActive: Int(sqlite3_column_int(stmt, 8)), starterPackID: Int(sqlite3_column_int(stmt, 9)), syncGUID: text(10)))
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { return nil }
        return out.filter { !$0.keyword.isEmpty && !$0.url.isEmpty }
    }
}
