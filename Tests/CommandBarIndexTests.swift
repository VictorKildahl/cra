import CraEngine
import Foundation
import SQLite3

enum PageWatchCommand {
    static let id = "watchPage"
    static func offered(url _: String?, incognito _: Bool) -> Bool { false }
}

/// Tests persistent SearchIndex reuse across opens, slice-level invalidation, cached historyURLSet,
/// bounded top-K ranking, prefix narrowing, and non-blocking SearchEngines keyword caching.
@main
enum CommandBarIndexTests {
    private static var checks = 0

    @MainActor
    static func main() {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cmdbar-index-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)

        indexReusedAcrossOpensAndSliceInvalidation()
        prepareIndexCoalescesAndEvictDropsCache()
        cachedHistoryURLSetAndTopKNarrowing()
        localResultCacheAvoidsRescanOnAsyncCallbacks()
        deleteArchivedTabAndQuickActions()
        searchEnginesCachedKeywordsDoesNotBlock()
        scopeHintReflectsSpaceTriggerSetting()
        crasOwnEnginesTakeTab()
        customSearchEnginesTakeTab()
        changedSiteShortcutTakesTab()
        dynamicAliasKeepsItsArgumentSeparator()
        oneWordHostFollowsTheProfilesHistory()
        siteSearchSeedWaitsForTheRows()
        actionsListsEveryCommand()
        arcsWordsFindCommands()
        lockCommandsFollowTheSpace()
        searchTabsHoldsMoreThanItShows()
        changedSiteShortcutHoldsOnceSeeded()
        print("Command bar index: \(checks) checks passed")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ what: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(what)\n".utf8))
            exit(1)
        }
        checks += 1
    }

    @MainActor
    private static func indexReusedAcrossOpensAndSliceInvalidation() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let space = store.orderedSpaces[0].id

        _ = store.createTab(url: "https://github.com/apple/swift", title: "Swift Repo", in: space, select: true)
        store.recordVisit(url: "https://developer.apple.com/documentation", title: "Apple Docs", profile: nil)
        let toArchive = store.createTab(url: "https://news.ycombinator.com/", title: "Hacker News", in: space, select: false)
        store.archiveTab(toArchive.id, reason: .manual)

        // First opening with prefill (⌘L path): prepareAsync false, builds each slice once without a duplicate async build.
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let first = engine.suggestions(for: "swift", mode: .editURL, currentTabID: nil)
        check(first.items.contains { $0.url == "https://github.com/apple/swift" }, "initial query finds open tab")
        check(engine.tabBuildCount == 1 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 1,
              "first query builds each slice once (got \(engine.tabBuildCount)/\(engine.archiveBuildCount)/\(engine.historyBuildCount))")
        engine.endSession()

        // Second opening with unchanged store: zero rebuilds.
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        _ = engine.suggestions(for: "apple", mode: .newTab, currentTabID: nil)
        check(engine.tabBuildCount == 1 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 1,
              "reopening with unchanged store reuses all slices")
        engine.endSession()

        // Creating a tab rebuilds only the tab slice, leaving archive and history slices cached.
        _ = store.createTab(url: "https://rust-lang.org/", title: "Rust Lang", in: space, select: false)
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let afterTab = engine.suggestions(for: "rust", mode: .newTab, currentTabID: nil)
        check(afterTab.items.contains { $0.url == "https://rust-lang.org/" }, "new tab is indexed")
        let scoped = engine.suggestions(for: "Repo Swift", inTabsOf: space, currentTabID: nil)
        check(scoped.items.compactMap(\.url) == ["https://github.com/apple/swift"], "Search Tabs matches both words in either order")
        check(engine.tabBuildCount == 2 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 1,
              "tab mutation rebuilds only tab slice")
        engine.endSession()

        // Recording a visit rebuilds only the history slice.
        store.recordVisit(url: "https://ziglang.org/", title: "Zig Language", profile: nil)
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let afterHistory = engine.suggestions(for: "zig", mode: .newTab, currentTabID: nil)
        check(afterHistory.items.contains { $0.url == "https://ziglang.org/" }, "new history entry is indexed")
        check(engine.tabBuildCount == 2 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 2,
              "history mutation rebuilds only history slice")
        engine.endSession()

        // Archiving a tab rebuilds tabs and archive, leaving history cached.
        let extra = store.createTab(url: "https://go.dev/", title: "Go Dev", in: space, select: false)
        store.archiveTab(extra.id, reason: .manual)
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let afterArchive = engine.suggestions(for: "go.dev", mode: .newTab, currentTabID: nil)
        check(afterArchive.items.contains { $0.url == "https://go.dev/" }, "archived tab is indexed")
        check(engine.archiveBuildCount == 2 && engine.historyBuildCount == 2,
              "archive mutation keeps history slice cached")
        engine.endSession()
    }

    @MainActor
    private static func prepareIndexCoalescesAndEvictDropsCache() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let space = store.orderedSpaces[0].id

        _ = store.createTab(url: "https://swift.org/", title: "Swift.org", in: space, select: true)
        for i in 0..<600 {
            store.recordVisit(url: "https://example.test/page/\(i)", title: "Page \(i)", profile: nil)
        }
        let archived = store.createTab(url: "https://webkit.org/", title: "WebKit", in: space, select: false)
        store.archiveTab(archived.id, reason: .manual)

        // Immediate query after prepareAsync: true coalesces with the in-flight build instead of rebuilding twice.
        engine.beginSession(spaceShown: nil, prepareAsync: true)
        let res = engine.suggestions(for: "swift", mode: .newTab, currentTabID: nil)
        check(res.items.contains { $0.url == "https://swift.org/" }, "coalesced query returns expected tab")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        check(engine.tabBuildCount == 1 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 1,
              "prepareIndex + immediate query builds each slice once (got \(engine.tabBuildCount)/\(engine.archiveBuildCount)/\(engine.historyBuildCount))")
        engine.endSession()

        // endSession keeps slices warm; evictCachedIndex drops them so the next query rebuilds lazily.
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        _ = engine.suggestions(for: "webkit", mode: .newTab, currentTabID: nil)
        check(engine.tabBuildCount == 1 && engine.archiveBuildCount == 1 && engine.historyBuildCount == 1,
              "endSession retains cached slices")
        engine.endSession()

        engine.evictCachedIndex()
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let afterEvict = engine.suggestions(for: "webkit", mode: .newTab, currentTabID: nil)
        check(afterEvict.items.contains { $0.url == "https://webkit.org/" }, "post-eviction query rebuilds index")
        check(engine.tabBuildCount == 2 && engine.archiveBuildCount == 2 && engine.historyBuildCount == 2,
              "evictCachedIndex forces lazy rebuild on next query")
        engine.endSession()
    }

    @MainActor
    private static func cachedHistoryURLSetAndTopKNarrowing() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)

        // Populate 200 history entries whose titles start with "g" plus a host-prefix completion candidate.
        for i in 0..<200 {
            store.recordVisit(url: "https://example\(i).test/page", title: "Guide \(i)", profile: nil)
        }
        store.recordVisit(url: "https://github.com/org/repo", title: "Repository", profile: nil)
        for _ in 0..<15 {
            store.recordVisit(url: "https://github.com/org/repo", title: "Repository", profile: nil)
        }

        engine.beginSession(spaceShown: nil, prepareAsync: false)
        // Single-character query preserves host-prefix completion even with 200 title-prefix rows.
        let one = engine.suggestions(for: "g", mode: .newTab, currentTabID: nil)
        check(one.inlineCompletion == "github.com", "single-character query keeps host-prefix completion (got \(one.inlineCompletion ?? "nil"))")

        // Extending query through prefix narrowing matches the exact same results as a fresh scan.
        _ = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        let narrowed = engine.suggestions(for: "gith", mode: .newTab, currentTabID: nil)
        engine.resetIndex()
        let fresh = engine.suggestions(for: "gith", mode: .newTab, currentTabID: nil)
        check(narrowed.items.map(\.id) == fresh.items.map(\.id), "prefix-narrowed results match fresh scan")

        // fetchHistory uses cached historyURLSet to exclude already-known history.json URLs.
        var doneCalled = false
        CraEngineRuntime.stubHistoryRows = [
            ["url": "https://github.com/org/repo", "title": "Repository", "visitCount": 20, "lastVisit": 1_800_000_000.0],
            ["url": "https://gitlab.com/older", "title": "Older GitLab", "visitCount": 3, "lastVisit": 1_800_000_000.0],
        ]
        engine.fetchHistory(for: "git", spaceShown: nil) { doneCalled = true }
        check(doneCalled, "fetchHistory callback runs")
        let withChromium = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        check(withChromium.items.contains { $0.url == "https://gitlab.com/older" }, "unknown Chromium history row is added")
        check(withChromium.items.filter { $0.url == "https://github.com/org/repo" }.count == 1,
              "known history.json URL is filtered via cached historyURLSet")
        engine.endSession()
    }

    @MainActor
    private static func localResultCacheAvoidsRescanOnAsyncCallbacks() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let space = store.orderedSpaces[0].id

        _ = store.createTab(url: "https://github.com/apple/swift", title: "Swift on GitHub", in: space, select: false)
        let arch = store.createTab(url: "https://github.com/apple/swift-nio", title: "Swift NIO", in: space, select: false)
        store.archiveTab(arch.id, reason: .manual)
        for i in 0..<150 {
            store.recordVisit(url: "https://git-docs-\(i).example.test/", title: "Git Guide \(i)", profile: nil)
        }

        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let initial = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        check(engine.localScoreCount == 1, "first query scores local sources once (got \(engine.localScoreCount))")
        check(initial.items.contains { $0.url == "https://github.com/apple/swift" }, "initial query finds local tab")

        // Async ChromiumHistory callback merges new rows without rescanning local tabs/archive/history.
        CraEngineRuntime.stubHistoryRows = [
            ["url": "https://git-scm.com/docs", "title": "Git Reference", "visitCount": 25, "lastVisit": 1_800_000_000.0],
        ]
        var historyDone = false
        engine.fetchHistory(for: "git", spaceShown: nil) { historyDone = true }
        check(historyDone, "fetchHistory finishes")
        let afterHistory = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        check(engine.localScoreCount == 1, "relisting after ChromiumHistory reuses cached local scores (got \(engine.localScoreCount))")
        check(afterHistory.items.contains { $0.url == "https://git-scm.com/docs" }, "ChromiumHistory row merges into cached local results")

        // Async SearchSuggestions callback also reuses cached local results.
        let afterSecondRelist = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        check(engine.localScoreCount == 1, "repeated relist for same query reuses cached local scores")
        check(afterSecondRelist.items.map(\.id) == afterHistory.items.map(\.id), "cached relist stays deterministic")

        // Store mutation bumps stamps and invalidates local cache.
        _ = store.createTab(url: "https://github.com/crabrowser/cra", title: "Cra GitHub", in: space, select: false)
        let afterMutation = engine.suggestions(for: "git", mode: .newTab, currentTabID: nil)
        check(engine.localScoreCount == 2, "tab mutation invalidates local result cache (got \(engine.localScoreCount))")
        check(afterMutation.items.contains { $0.url == "https://github.com/crabrowser/cra" }, "new tab appears after invalidation")
        engine.endSession()
    }

    @MainActor
    private static func deleteArchivedTabAndQuickActions() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let space = store.orderedSpaces[0].id

        let url = "https://archived-example.test/notes"
        store.recordVisit(url: url, title: "Archived Notes", profile: nil)
        let tab = store.createTab(url: url, title: "Archived Notes", in: space, select: false)
        store.archiveTab(tab.id, reason: .manual)

        engine.beginSession(spaceShown: nil, prepareAsync: false)
        // Warm the prefix-narrowing cache on the query before deleting the archived suggestion.
        _ = engine.suggestions(for: "arch", mode: .newTab, currentTabID: nil)
        let before = engine.suggestions(for: "archived", mode: .newTab, currentTabID: nil)
        guard let archivedRow = before.items.first(where: { $0.id.hasPrefix("arch:") && $0.url == url }) else {
            check(false, "archived tab appears in suggestions before deletion")
            return
        }
        let archiveVersionBefore = store.archiveVersion
        let historyVersionBefore = store.historyVersion
        check(engine.delete(archivedRow), "engine.delete removes archived tab suggestion")
        check(store.archiveVersion > archiveVersionBefore, "deleting archived tab bumps archiveVersion")
        check(store.historyVersion > historyVersionBefore, "deleting archived tab bumps historyVersion")

        let after = engine.suggestions(for: "archived", mode: .newTab, currentTabID: nil)
        check(!after.items.contains { $0.url == url }, "re-querying the same string drops deleted archived tab and history copy")
        engine.endSession()

        // URL aliases (Quick Actions) resolve live without invalidating or rebuilding the persistent SearchIndex.
        let buildsBefore = (engine.tabBuildCount, engine.archiveBuildCount, engine.historyBuildCount)
        check(store.saveQuickAction(alias: "docs", url: "https://docs.example.test/") == nil, "quick action saves cleanly")
        engine.beginSession(spaceShown: nil, prepareAsync: false)
        let aliased = engine.suggestions(for: "docs", mode: .newTab, currentTabID: nil)
        check(aliased.items.first?.id == "quickAction" && aliased.items.first?.url == "https://docs.example.test/",
              "exact URL alias wins with persistent SearchIndex")
        check((engine.tabBuildCount, engine.archiveBuildCount, engine.historyBuildCount) == buildsBefore,
              "quick action lookup reuses cached SearchIndex slices")
        store.removeQuickAction("docs")
        let removed = engine.suggestions(for: "docs", mode: .newTab, currentTabID: nil)
        check(removed.items.first?.id != "quickAction", "removing quick action takes effect immediately")
        engine.endSession()
    }

    @MainActor
    private static func searchEnginesCachedKeywordsDoesNotBlock() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-webdata-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Cold profile with no Web Data file returns empty immediately without blocking.
        let initial = SearchEngines.shared.cachedKeywords(profilePath: dir.path)
        check(initial.isEmpty, "cold cachedKeywords returns immediately")
    }

    // promise: #2048
    @MainActor
    private static func scopeHintReflectsSpaceTriggerSetting() {
        let profile = AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)

        let dbURL = profile.appendingPathComponent("Web Data")
        var db: OpaquePointer?
        check(sqlite3_open(dbURL.path, &db) == SQLITE_OK, "create Web Data fixture")
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE keywords (
            id INTEGER PRIMARY KEY, short_name TEXT, keyword TEXT, url TEXT, suggest_url TEXT,
            favicon_url TEXT, prepopulate_id INTEGER, safe_for_autoreplace INTEGER,
            is_active INTEGER, starter_pack_id INTEGER, sync_guid TEXT
        );
        INSERT INTO keywords VALUES
            (1, 'YouTube', 'yt', 'https://www.youtube.com/results?search_query={searchTerms}', '', '', 0, 0, 1, 0, ''),
            (2, 'DuckDuckGo', 'duckduckgo.com', 'https://duckduckgo.com/?q={searchTerms}', '', '', 92, 1, 0, 0, ''),
            (3, 'example.com', 'example.com', 'https://example.com/?s={searchTerms}', '', '', 0, 1, 0, 0, '');
        """
        check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "seed Web Data keywords")

        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        defer { CraEngineRuntime.stubPreferences.removeAll() }

        // With "Space or Tab" enabled, exact usable keywords advertise both Tab and Space.
        CraEngineRuntime.stubPreferences[SiteSearch.spaceTriggersPref] = "true"
        let exact = engine.suggestions(for: "yt", mode: .newTab, currentTabID: nil)
        check(exact.scope?.hint == "Search YouTube", "exact keyword offers Search YouTube")
        check(exact.scopeAcceptsSpace, "exact keyword accepts Space when Space or Tab is enabled")
        check(engine.spaceScope(before: "yt", after: "yt ", typed: true)?.name == "YouTube",
              "spaceScope agrees with scopeAcceptsSpace when enabled")

        let exactUpper = engine.suggestions(for: "YT", mode: .newTab, currentTabID: nil)
        check(exactUpper.scopeAcceptsSpace, "uppercase exact keyword accepts Space")

        let exactWWW = engine.suggestions(for: "www.duckduckgo.com", mode: .newTab, currentTabID: nil)
        check(exactWWW.scope?.hint == "Search DuckDuckGo" && exactWWW.scopeAcceptsSpace, "www. keyword accepts Space")

        // Partial prefix, trailing space (after Backspace out of scope), built-in-only site, and % tab scope keep Tab alone.
        let partial = engine.suggestions(for: "y", mode: .newTab, currentTabID: nil)
        check(partial.scope?.hint == "Search YouTube" && !partial.scopeAcceptsSpace, "partial prefix does not advertise Space")

        let partialKeyword = engine.suggestions(for: "duck", mode: .newTab, currentTabID: nil)
        check(partialKeyword.scope?.hint == "Search DuckDuckGo" && !partialKeyword.scopeAcceptsSpace,
              "partial Chromium keyword does not advertise Space")

        let trailingSpace = engine.suggestions(for: "yt ", mode: .newTab, currentTabID: nil)
        check(trailingSpace.scope?.hint == "Search YouTube" && !trailingSpace.scopeAcceptsSpace,
              "keyword with trailing space after Backspace does not advertise Space")

        let builtInOnly = engine.suggestions(for: "github.com", mode: .newTab, currentTabID: nil)
        check(builtInOnly.scope?.hint == "Search GitHub" && !builtInOnly.scopeAcceptsSpace,
              "built-in site absent from Chromium keywords does not advertise Space")

        let tabScope = engine.suggestions(for: "%", mode: .newTab, currentTabID: nil)
        check(tabScope.scope == .tabs && !tabScope.scopeAcceptsSpace, "tab scope does not advertise Space")

        // With Tab-only selected, exact keywords keep advertising Tab alone.
        CraEngineRuntime.stubPreferences[SiteSearch.spaceTriggersPref] = "false"
        let tabOnly = engine.suggestions(for: "yt", mode: .newTab, currentTabID: nil)
        check(tabOnly.scope?.hint == "Search YouTube" && !tabOnly.scopeAcceptsSpace,
              "exact keyword advertises Tab alone when Space triggering is off")
        check(engine.spaceScope(before: "yt", after: "yt ", typed: true) == nil,
              "spaceScope agrees with scopeAcceptsSpace when disabled")
    }

    /// Cra's own engines that the profile's Chromium list lacks (Kagi; Default's list here holds YouTube and DuckDuckGo)
    /// take Tab as Settings ▸ Profiles' engines do, read beside the list each time: nothing is written into it.
    @MainActor
    private static func crasOwnEnginesTakeTab() {
        let store = AppComposition(clock: ManualScheduler()).store
        // SuggestionEngine holds its bindings unowned: the local keeps the registry alive.
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let kagi = engine.suggestions(for: "kagi.com", mode: .newTab, currentTabID: nil)
        check(kagi.scope?.hint == "Search Kagi", "Cra's own Kagi offers Tab where the profile's list lacks it")
        if case .site(let site) = kagi.scope {
            check(site.searchURL("swift testing") == "https://kagi.com/search?q=swift%20testing", "Tab searches Kagi")
        } else {
            check(false, "Kagi's offer is a site scope")
        }
        check(engine.suggestions(for: "ecosia.org", mode: .newTab, currentTabID: nil).scope?.hint == "Search Ecosia",
              "Cra's own Ecosia offers Tab where the profile's list lacks it")
        check(!SearchEngines.shared.keywords(profilePath: nil).contains { $0.keyword == "kagi.com" || $0.keyword == "ecosia.org" },
              "the profile's Chromium list stays without them")
    }

    /// Settings ▸ Profiles' engines (CustomSearchEngine), through the calls its rows make: an engine added with its
    /// address takes Tab on the keyword made from its host, the pencil's keyword takes it instead and reaches the profile's
    /// default where the engine is that default, and a removed engine takes Tab no more. Runs last: it leaves Default's
    /// pick waiting for a profile that never loads here.
    @MainActor
    private static func customSearchEnginesTakeTab() {
        let store = AppComposition(clock: ManualScheduler()).store
        // SuggestionEngine holds its bindings unowned: the local keeps the registry alive, as in the tests above.
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let refused = SearchEngines.shared.addCustom("example.test/find?q=", profileID: nil, store: store)
        check(refused == .failure(.noQuery) && store.settings.customSearchEngines.isEmpty, "an address without %s is not added")
        guard case .success(let custom) = SearchEngines.shared.addCustom("example.test/find?q=%s", profileID: nil, store: store) else {
            return check(false, "an address with %s is added")
        }
        check(custom.keyword == "example.test" && store.settings.customSearchEngines == [custom], "the app's list holds it, its keyword from its host")
        let offered = engine.suggestions(for: "example.test", mode: .newTab, currentTabID: nil)
        check(offered.scope?.hint == "Search Example", "its keyword offers Tab")
        if case .site(let site) = offered.scope {
            check(site.searchURL("swift testing") == "https://example.test/find?q=swift%20testing", "Tab searches its address")
        }

        // Picked as Default's engine, then renamed: the default takes the new keyword.
        SearchEngines.shared.setDefault(custom.chromium, profileID: nil, store: store)
        check(SearchEngines.shared.editCustom(custom.id, name: "Example", keyword: "ex", profileID: nil, store: store) == nil, "the pencil's keyword is taken")
        check(SearchEngines.shared.defaultEngine(profilePath: nil, legacy: .google).keyword == "ex", "the default takes the new keyword")
        engine.resetIndex()
        check(engine.suggestions(for: "ex", mode: .newTab, currentTabID: nil).scope?.hint == "Search Example", "the new keyword offers Tab")
        check(engine.suggestions(for: "example.test", mode: .newTab, currentTabID: nil).scope == nil, "the old keyword offers nothing")

        SearchEngines.shared.removeCustom(custom.id, store: store)
        engine.resetIndex()
        check(store.settings.customSearchEngines.isEmpty, "the remove button takes it out of the list")
        check(engine.suggestions(for: "ex", mode: .newTab, currentTabID: nil).scope == nil, "a removed engine's keyword offers nothing")
    }

    /// Settings ▸ Profiles ▸ Site shortcuts (Discussion #2190): the bar offers Amazon on its changed address, and on
    /// its own again after Reset.
    @MainActor
    private static func changedSiteShortcutTakesTab() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        func search() -> String? {
            guard case .site(let site) = engine.suggestions(for: "amazon", mode: .newTab, currentTabID: nil).scope else { return nil }
            return site.searchURL("lamp")
        }
        check(search() == "https://www.amazon.com/s?k=lamp", "Amazon searches amazon.com")
        store.settings.setSiteSearchAddress("https://www.amazon.de/s?k=%s", forHost: "amazon.com")
        check(search() == "https://www.amazon.de/s?k=lamp", "changed, it searches amazon.de")
        store.settings.siteSearchAddresses["amazon.com"] = nil
        check(search() == "https://www.amazon.com/s?k=lamp", "reset, it searches amazon.com again")
        withExtendedLifetime(bindings) {}
    }

    // promise: #2344
    /// "go/docs" opens once go was entered as an address in the bar's profile, and is searched again once that is gone.
    @MainActor
    private static func oneWordHostFollowsTheProfilesHistory() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let home = store.orderedSpaces[0].id
        let work = store.createProfile(name: "Work \(UUID().uuidString)").id
        let typed = "go\(UUID().uuidString.prefix(8).lowercased())/docs"
        engine.beginSession(spaceShown: home, prepareAsync: false)
        func opens() -> Bool {
            engine.suggestions(for: typed, mode: .newTab, currentTabID: nil, spaceShown: home).items.contains { $0.id == "typed" && $0.url == "http://" + typed }
        }
        check(!opens() && !engine.isAddress(typed), "a host never entered is searched")
        store.recordTyped(url: "http://" + typed, profile: work)
        check(!opens() && store.isAddress(typed, profile: work), "entered in another profile, it opens only there")
        store.recordTyped(url: "http://" + typed, profile: store.profileID(space: home))
        check(opens() && engine.isAddress(typed), "entered in this profile, it opens")
        store.clearHistory(.allTime)
        check(!opens() && !store.isAddress(typed, profile: work), "clearing history forgets the host")
        engine.endSession()
        withExtendedLifetime(bindings) {}
    }

    // promise: #2181
    @MainActor
    private static func dynamicAliasKeepsItsArgumentSeparator() {
        let profile = AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        var db: OpaquePointer?
        check(sqlite3_open(profile.appendingPathComponent("Web Data").path, &db) == SQLITE_OK, "create dynamic alias fixture")
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE IF NOT EXISTS keywords (
            id INTEGER PRIMARY KEY, short_name TEXT, keyword TEXT, url TEXT, suggest_url TEXT,
            favicon_url TEXT, prepopulate_id INTEGER, safe_for_autoreplace INTEGER,
            is_active INTEGER, starter_pack_id INTEGER, sync_guid TEXT
        );
        INSERT OR REPLACE INTO keywords VALUES
            (1, 'YouTube', 'yt', 'https://www.youtube.com/results?search_query={searchTerms}', '', '', 0, 0, 1, 0, '');
        """
        check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "seed a keyword matching the alias")
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        defer { CraEngineRuntime.stubPreferences.removeAll() }

        // A dynamic alias owns the following space, even when Chromium has a keyword with the same name.
        CraEngineRuntime.stubPreferences[SiteSearch.spaceTriggersPref] = "true"
        check(store.saveQuickAction(alias: "yt", action: .javaScript("return null;")) == nil, "save a dynamic keyword alias")
        let dynamic = engine.suggestions(for: "yt", mode: .newTab, currentTabID: nil)
        check(dynamic.scope?.hint == "Search YouTube" && !dynamic.scopeAcceptsSpace,
              "a dynamic alias offers an explicit Tab scope, not an automatic Space scope")
        check(engine.spaceScope(before: "YT", after: "YT ", typed: true) == nil,
              "typing a space after the dynamic alias starts its arguments")
    }

    // promise: #2563
    /// Arc's sites into a profile's keywords once (#2563): nothing is marked while the engine can't seed, or before the
    /// seed's write lands in Web Data, so a launch after rows were lost seeds again; a write without a row the user removed
    /// in those seconds still lands; and once the marker is there, the next launch sends nothing. A profile with no Web
    /// Data yet is seeded in full; one whose Web Data can't be read isn't seeded.
    @MainActor
    private static func siteSearchSeedWaitsForTheRows() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-seed-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let marker = dir.appendingPathComponent(SiteSearchSeed.fileName)
        var db: OpaquePointer?
        check(sqlite3_open(dir.appendingPathComponent("Web Data").path, &db) == SQLITE_OK, "create the profile's Web Data")
        defer {
            sqlite3_close(db)
            try? FileManager.default.removeItem(at: dir)
            CraEngineRuntime.stubLoadState = 0
            CraEngineRuntime.stubSeedApplied = true
            SearchEngines.shared.engineSeedsSiteSearches = false
        }
        func exec(_ sql: String) { check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "Web Data: \(sql)") }
        exec("""
        CREATE TABLE keywords (
            id INTEGER PRIMARY KEY, short_name TEXT, keyword TEXT, url TEXT, suggest_url TEXT,
            favicon_url TEXT, prepopulate_id INTEGER, safe_for_autoreplace INTEGER,
            is_active INTEGER, starter_pack_id INTEGER, sync_guid TEXT
        );
        INSERT INTO keywords VALUES (1, 'X', 'x.com', 'https://x.com/search?q={searchTerms}', '', '', 0, 1, 0, 0, '');
        """)
        SearchEngines.shared.engineSeedsSiteSearches = true
        CraEngineRuntime.stubLoadState = 2
        CraEngineRuntime.stubSeedApplied = false
        SearchEngines.shared.seedSiteSearches(profilePath: dir.path)
        check(CraEngineRuntime.stubSeedSteps.count == SiteSearch.all.count, "every site is sent, Chromium's x.com row as an activation")
        check(CraEngineRuntime.stubSeedSteps.contains(["step": "activate", "keyword": "x.com"]), "Chromium's inactive x.com row is activated")
        check(!FileManager.default.fileExists(atPath: marker.path), "no marker while the engine can't seed")

        CraEngineRuntime.stubSeedApplied = true
        SearchEngines.shared.seedSiteSearches(profilePath: dir.path)
        check(!FileManager.default.fileExists(atPath: marker.path), "no marker before the seed's write lands")
        check(!SearchEngines.shared.rowsDecideSiteSearch(profilePath: dir.path), "Arc's list stands in until then")

        // Lost before the write (a crash): the next launch, a SearchEngines of its own, seeds again.
        let relaunched = SearchEngines()
        relaunched.engineSeedsSiteSearches = true
        CraEngineRuntime.stubSeedSteps = []
        relaunched.seedSiteSearches(profilePath: dir.path)
        check(CraEngineRuntime.stubSeedSteps.count == SiteSearch.all.count, "rows lost before the write: seeded again")

        // Chromium writes the rows a few seconds later, without YouTube, which the user removed meanwhile.
        var rows = "UPDATE keywords SET is_active = 1, safe_for_autoreplace = 0 WHERE keyword = 'x.com';"
        for (i, step) in CraEngineRuntime.stubSeedSteps.enumerated() where step["step"] == "add" && step["keyword"] != "youtube.com" {
            rows += "INSERT INTO keywords VALUES (\(i + 10), '\(step["name"] ?? "")', '\(step["keyword"] ?? "")', '\(step["url"] ?? "")', '', '', 0, 0, 1, 0, '');"
        }
        exec(rows)
        check(SearchEngines.shared.rowsDecideSiteSearch(profilePath: dir.path), "the profile's rows decide once the write lands")
        check(FileManager.default.fileExists(atPath: marker.path), "the marker is written though YouTube was removed before the write")

        // The next launch finds the marker and doesn't send YouTube again.
        let next = SearchEngines()
        next.engineSeedsSiteSearches = true
        CraEngineRuntime.stubSeedSteps = []
        next.seedSiteSearches(profilePath: dir.path)
        check(CraEngineRuntime.stubSeedSteps.isEmpty, "a seeded profile isn't seeded again at the next launch")
        check(next.rowsDecideSiteSearch(profilePath: dir.path), "and its rows decide from the start")

        // A profile with no Web Data yet: every site, which the engine's keywords service writes as it creates the file.
        let fresh = dir.appendingPathComponent("Fresh", isDirectory: true)
        try? FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        CraEngineRuntime.stubSeedApplied = false
        SearchEngines.shared.seedSiteSearches(profilePath: fresh.path)
        check(CraEngineRuntime.stubSeedSteps.count == SiteSearch.all.count, "no Web Data yet: every site is sent")

        // A Web Data that can't be read: nothing is sent.
        let broken = dir.appendingPathComponent("Broken", isDirectory: true)
        try? FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try? Data("not a database".utf8).write(to: broken.appendingPathComponent("Web Data"))
        CraEngineRuntime.stubSeedSteps = []
        SearchEngines.shared.seedSiteSearches(profilePath: broken.path)
        check(CraEngineRuntime.stubSeedSteps.isEmpty, "unreadable Web Data: nothing is sent")
    }

    // promise: #2588
    /// Tab on the empty bar: every action, not the five in view, so ↓ and the wheel have somewhere to go (Arc).
    @MainActor
    private static func actionsListsEveryCommand() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        func ids(_ query: String) -> [String] { engine.suggestions(forActionsMatching: query, currentTabID: nil).items.map(\.id) }
        let all = Set(ids(""))
        let expected = bindings.actions.filter { $0.inCommandBar && $0.id != "newTab" && $0.id != "editURL" && TabGroupEdits.offers(action: $0.id, cards: false)
            && SpaceLockCommand.offers($0.id, state: .off, standalone: false) }
        let missing = expected.filter { !all.contains("cmd:\($0.id)") }.map(\.id).filter { $0 != PageWatchCommand.id }
        check(missing.isEmpty && expected.count > 60, "Actions lists every command (missing \(missing))")
        check(ids("split").count > 5, "and every one the text names")
    }

    // promise: #929
    /// Typing "lock" offers what the space in front can do (Discussion #929), in the bar and in Actions.
    @MainActor
    private static func lockCommandsFollowTheSpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        let space = store.focusedSpaceID
        func titles() -> [String] {
            let bar = engine.suggestions(for: "lock", mode: .newTab, currentTabID: nil).items
            let actions = engine.suggestions(forActionsMatching: "lock", currentTabID: nil).items
            let ids = ["cmd:\(SpaceLockCommand.toggle)", "cmd:\(SpaceLockCommand.remove)"]
            let rows = [bar, actions].map { list in ids.compactMap { id in list.first { $0.id == id }?.title } }
            check(rows[0] == rows[1], "the bar and Actions offer the same lock commands (\(rows))")
            return rows[0]
        }
        check(titles() == ["Lock Space…"], "a space without a lock offers one (\(titles()))")
        store.setLocked(true, forSpace: space)
        check(titles() == ["Unlock Space…", "Remove Space Lock…"], "a locked one offers to open it (\(titles()))")
        store.unlock(space: space)
        check(titles() == ["Lock Space Now", "Remove Space Lock"], "an open one locks at once (\(titles()))")
        store.setLocked(false, forSpace: space)
        check(titles() == ["Lock Space…"], "and with the lock gone it's as before (\(titles()))")
    }

    // promise: #2590
    /// "close" in Actions, as in Arc: Close Tab, Close Window, then Clear Today and Restore Last Closed Tab, which only
    /// Arc's other words and a word of the name bring up.
    @MainActor
    private static func arcsWordsFindCommands() {
        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        func ids(_ query: String) -> [String] { engine.suggestions(forActionsMatching: query, currentTabID: nil).items.map(\.id) }
        let close = ids("close")
        check(Array(close.prefix(2)) == ["cmd:closeTab", "cmd:closeWindow"], "Close Tab, then Close Window (\(close))")
        guard let clear = close.firstIndex(of: "cmd:clearToday"), let reopen = close.firstIndex(of: "cmd:reopenClosedTab") else {
            return check(false, "close lists Clear Today and Restore Last Closed Tab (\(close))")
        }
        check(clear < reopen, "Clear Today before Restore Last Closed Tab (\(close))")
        check(ids("mood") == ["cmd:newEasel"], "mood board is New Easel")
        let bar = engine.suggestions(for: "close unp", mode: .newTab, currentTabID: nil).items.map(\.id)
        check(bar.contains("cmd:clearToday"), "the unscoped bar knows Arc's words too (\(bar))")
        let window = engine.suggestions(for: "close wi", mode: .newTab, currentTabID: nil).items.map(\.id)
        check(!window.contains("cmd:closeWindow"), "Close Window stays out of the unscoped bar")
    }

    // promise: #2563
    /// Default seeded with Arc's sites: Amazon's address changed in Settings ▸ Profiles ▸ Site shortcuts (Discussion #2190)
    /// still decides where the bar searches, with Tab and with Space, and Reset gives it back. Runs last: Default stays seeded.
    @MainActor
    private static func changedSiteShortcutHoldsOnceSeeded() {
        var db: OpaquePointer?
        check(sqlite3_open(AppPaths.chromiumCache.appendingPathComponent("Default/Web Data").path, &db) == SQLITE_OK, "open Default's Web Data")
        SearchEngines.shared.engineSeedsSiteSearches = true
        CraEngineRuntime.stubLoadState = 2
        CraEngineRuntime.stubPreferences[SiteSearch.spaceTriggersPref] = "true"
        defer {
            sqlite3_close(db)
            CraEngineRuntime.stubLoadState = 0
            CraEngineRuntime.stubPreferences.removeAll()
            SearchEngines.shared.engineSeedsSiteSearches = false
        }
        SearchEngines.shared.seedSiteSearches(profilePath: nil)
        let row = "INSERT INTO keywords VALUES (90, 'Amazon', 'amazon.com', 'https://www.amazon.com/s?k={searchTerms}', '', '', 0, 0, 1, 0, '');"
        check(sqlite3_exec(db, row, nil, nil, nil) == SQLITE_OK, "Chromium writes Amazon's row")
        check(SearchEngines.shared.rowsDecideSiteSearch(profilePath: nil), "Default's rows decide")

        let store = AppComposition(clock: ManualScheduler()).store
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        func search(_ typed: String) -> String? {
            guard case .site(let site) = engine.suggestions(for: typed, mode: .newTab, currentTabID: nil).scope else { return nil }
            return site.searchURL("lamp")
        }
        check(engine.suggestions(for: "github", mode: .newTab, currentTabID: nil).scope == nil, "a site without a row offers nothing once seeded")
        check(search("amazon") == "https://www.amazon.com/s?k=lamp", "Amazon's row searches amazon.com")
        store.settings.setSiteSearchAddress("https://www.amazon.de/s?k=%s", forHost: "amazon.com")
        for typed in ["amazon", "amazon.com", "amazon.de"] {
            check(search(typed) == "https://www.amazon.de/s?k=lamp", "\(typed) searches amazon.de once changed")
        }
        check(engine.suggestions(for: "amazon.com", mode: .newTab, currentTabID: nil).scopeAcceptsSpace, "Space is offered on it")
        check(engine.spaceScope(before: "amazon.com", after: "amazon.com ", typed: true)?.searchURL("lamp") == "https://www.amazon.de/s?k=lamp",
              "Space searches amazon.de too")
        store.settings.siteSearchAddresses["amazon.com"] = nil
        check(search("amazon.com") == "https://www.amazon.com/s?k=lamp", "reset, the row's own address is back")
        withExtendedLifetime(bindings) {}
    }

    // promise: #2588
    /// "%" Tab holds as many tabs as the unscoped bar holds rows, five of them in view.
    @MainActor
    private static func searchTabsHoldsMoreThanItShows() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.orderedSpaces[0].id
        for i in 0..<20 { _ = store.createTab(url: "https://zephyr\(i).example.com/", title: "Zephyr \(i)", in: space, select: false) }
        let bindings = KeyBindingRegistry()
        let engine = SuggestionEngine(store: store, bindings: bindings)
        check(engine.suggestions(for: "zephyr", inTabsOf: space, currentTabID: nil).items.count == 15, "Search Tabs holds fifteen")
    }
}
