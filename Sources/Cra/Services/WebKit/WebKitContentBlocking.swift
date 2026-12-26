import CraCore
import CryptoKit
import Foundation
import WebKit

/// Ad and tracker blocking in WebKit pages (the protected-media tabs and the sites switched to Safari's engine). The
/// lists Chromium pages block with (BlockLists) go to WebKit as content-blocker lists (WebKitContentRules), which
/// WebKit compiles into the data folder's Blocklists/WebKit store once per change and keeps across launches. Each
/// list's name is its rules' digest, so an unchanged selection compiles nothing. The store is not created until a
/// WebKit page registers, so Chromium-only launches avoid loading WebKit's rule compiler and JS allocator. A page takes
/// the lists before it loads a site, and leaves them off on a site whose Ad Blocking is paused. The filter lists'
/// scriptlets and hiding reach WebKit pages the way they reach Chromium's (FilterPageScripts,
/// PageStyle.applyElementHiding).
@MainActor
final class WebKitContentBlocking {
    static let shared = WebKitContentBlocking()

    /// The compiled lists in use; empty while nothing blocks.
    private(set) var lists: [WKContentRuleList] = []
    /// Settings ▸ Privacy's switch, with every list and My filters (AppSettings.hasActiveBlockFilters).
    var enabled = true {
        didSet {
            guard enabled != oldValue else { return }
            if enabled && pages.count > 0 { activate() }
            pagesChanged()
            if !enabled { flushFirstLoadWaiters() }
        }
    }
    private var identifiers: [String] = []
    private var complete = false
    private var hasLoadedOnce = false
    /// How many rules the lists hold (cra.log); unknown for the lists kept from the last run.
    private var ruleCount: Int?
    private var generation = 0
    private var buildGeneration = 0
    private var activated = false
    private var shouldRestore = false
    private var pendingRules: [DesktopNetworkRules.Rule]?
    private var pendingRuleProvider: ((@escaping @MainActor ([DesktopNetworkRules.Rule]) -> Void) -> Void)?
    private var pendingSources: (sources: [String], rules: Int)?
    private var store: WKContentRuleListStore?
    private let pages = NSHashTable<WebKitBrowser>.weakObjects()

    private struct FirstLoadWaiter {
        let id: Int
        let completion: @MainActor () -> Void
        let timeoutWork: DispatchWorkItem
    }
    private var nextWaiterID = 0
    private var firstLoadWaiters: [FirstLoadWaiter] = []
    nonisolated static let defaultFirstLoadTimeout: TimeInterval = 5.0

    var hasStore: Bool { store != nil }
    var isActivated: Bool { activated }

    private var isReadyForFirstLoad: Bool {
        guard enabled else { return true }
        guard activated else { return complete && pendingRules == nil && pendingRuleProvider == nil && pendingSources == nil }
        return hasLoadedOnce && pendingRules == nil && pendingRuleProvider == nil && pendingSources == nil
    }

    nonisolated static var folder: URL { BlockLists.folder.appendingPathComponent("WebKit", isDirectory: true) }
    nonisolated private static var keptURL: URL { folder.appendingPathComponent("lists.json") }

    init() {}

    private func ensureStore() -> WKContentRuleListStore? {
        if store == nil {
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            store = WKContentRuleListStore(url: Self.folder)
        }
        return store
    }

    /// The lists a page loading `url` gets: none on a paused site or with blocking off.
    func lists(for url: URL?) -> [WKContentRuleList] {
        guard enabled, !lists.isEmpty else { return [] }
        if let url, BlockLists.shared.isPaused(url: url.absoluteString) { return [] }
        return lists
    }

    func register(_ page: WebKitBrowser) {
        pages.add(page)
        if enabled { activate() }
    }

    /// Runs `completion` once the first content-rule load has settled, or immediately when blocking is off, the site
    /// is paused, or rules are already loaded. Bounded by `timeout` so a stalled store cannot hang navigation.
    func whenReadyForFirstLoad(for url: URL?, timeout: TimeInterval = defaultFirstLoadTimeout,
                               completion: @escaping @MainActor () -> Void) {
        guard enabled else {
            completion()
            return
        }
        activate()
        if isReadyForFirstLoad || (url.map { BlockLists.shared.isPaused(url: $0.absoluteString) } ?? false) {
            completion()
            return
        }
        nextWaiterID += 1
        let id = nextWaiterID
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.fireFirstLoadWaiter(id: id)
            }
        }
        firstLoadWaiters.append(FirstLoadWaiter(id: id, completion: completion, timeoutWork: work))
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func fireFirstLoadWaiter(id: Int) {
        guard let index = firstLoadWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = firstLoadWaiters.remove(at: index)
        waiter.timeoutWork.cancel()
        waiter.completion()
    }

    private func flushFirstLoadWaiters() {
        guard !firstLoadWaiters.isEmpty else { return }
        let waiters = firstLoadWaiters
        firstLoadWaiters = []
        for waiter in waiters {
            waiter.timeoutWork.cancel()
            waiter.completion()
        }
    }

    private func activate() {
        guard !activated else { return }
        activated = true
        if let rules = pendingRules {
            pendingRules = nil
            buildAndLoad(rules)
        } else if let provider = pendingRuleProvider {
            pendingRuleProvider = nil
            runDeferredProvider(provider)
        } else if let pending = pendingSources {
            pendingSources = nil
            let ids = pending.sources.map(Self.identifier)
            ruleCount = pending.rules
            load(ids, sources: pending.sources)
        } else if shouldRestore {
            shouldRestore = false
            restoreFromDisk()
        }
    }

    /// At launch: defers loading the last run's compiled lists until a WebKit page opens, so Chromium-only launches
    /// never instantiate WKContentRuleListStore.
    func restore() {
        guard identifiers.isEmpty, pendingRules == nil, pendingRuleProvider == nil, pendingSources == nil else { return }
        guard activated else {
            shouldRestore = true
            return
        }
        restoreFromDisk()
    }

    private func restoreFromDisk() {
        guard identifiers.isEmpty, let data = try? Data(contentsOf: Self.keptURL),
              let kept = try? JSONDecoder().decode([String].self, from: data), !kept.isEmpty else { return }
        ruleCount = nil
        load(kept, sources: nil)
    }

    /// The network rules in use now (from BlockLists); converted to WebKit JSON only once a WebKit page exists.
    func set(networkRules: [DesktopNetworkRules.Rule]) {
        buildGeneration += 1
        pendingRuleProvider = nil
        pendingSources = nil
        shouldRestore = false
        let hasBlocks = networkRules.contains { $0.action.type == "block" }
        if !activated {
            if !hasBlocks {
                clearBeforeActivation()
            } else {
                pendingRules = networkRules
                identifiers = []
                complete = false
                hasLoadedOnce = false
            }
            return
        }
        pendingRules = nil
        guard hasBlocks else {
            applyBuilt([], rules: 0)
            return
        }
        buildAndLoad(networkRules)
    }

    // Keeps domain rule arrays out of memory until a WebKit page actually registers.
    func setDeferredNetworkRules(hasBlocks: Bool,
                                 provide: @escaping (@escaping @MainActor ([DesktopNetworkRules.Rule]) -> Void) -> Void) {
        buildGeneration += 1
        pendingRules = nil
        pendingSources = nil
        shouldRestore = false
        if !activated {
            if !hasBlocks {
                clearBeforeActivation()
            } else {
                pendingRuleProvider = provide
                identifiers = []
                complete = false
                hasLoadedOnce = false
            }
            return
        }
        pendingRuleProvider = nil
        guard hasBlocks else {
            applyBuilt([], rules: 0)
            return
        }
        runDeferredProvider(provide)
    }

    private func runDeferredProvider(_ provide: @escaping (@escaping @MainActor ([DesktopNetworkRules.Rule]) -> Void) -> Void) {
        buildGeneration += 1
        let currentBuild = buildGeneration
        provide { [weak self] rules in
            guard let self, self.buildGeneration == currentBuild else { return }
            if rules.contains(where: { $0.action.type == "block" }) {
                self.buildAndLoad(rules)
            } else {
                self.applyBuilt([], rules: 0)
            }
        }
    }

    /// The lists for the rules in use now (WebKitContentRules.lists, from BlockLists); none blocks nothing.
    func set(_ sources: [String], rules: Int) {
        buildGeneration += 1
        pendingRules = nil
        pendingRuleProvider = nil
        shouldRestore = false
        let ids = sources.map(Self.identifier)
        if !activated {
            if ids.isEmpty {
                clearBeforeActivation()
            } else {
                pendingSources = (sources, rules)
                identifiers = ids
                ruleCount = rules
                complete = false
                hasLoadedOnce = false
            }
            return
        }
        applyBuilt(sources, rules: rules, ids: ids)
    }

    private func buildAndLoad(_ networkRules: [DesktopNetworkRules.Rule]) {
        buildGeneration += 1
        let currentBuild = buildGeneration
        Task.detached(priority: .utility) {
            let built = WebKitContentRules.build(from: networkRules)
            await MainActor.run { [weak self] in
                guard let self, self.buildGeneration == currentBuild else { return }
                self.applyBuilt(built.lists, rules: built.rules)
            }
        }
    }

    private func applyBuilt(_ sources: [String], rules: Int, ids: [String]? = nil) {
        let ids = ids ?? sources.map(Self.identifier)
        guard ids != identifiers || !complete else {
            if !hasLoadedOnce {
                hasLoadedOnce = true
                flushFirstLoadWaiters()
            }
            return
        }
        ruleCount = rules
        load(ids, sources: sources)
    }

    private func clearBeforeActivation() {
        let hadPending = pendingRules != nil || pendingRuleProvider != nil || pendingSources != nil
        pendingRules = nil
        pendingRuleProvider = nil
        pendingSources = nil
        shouldRestore = false
        guard hadPending || !identifiers.isEmpty || !complete else {
            if !hasLoadedOnce {
                hasLoadedOnce = true
                flushFirstLoadWaiters()
            }
            return
        }
        generation += 1
        identifiers = []
        lists = []
        ruleCount = 0
        complete = true
        hasLoadedOnce = true
        CraLog.note("webkit content rules: 0 lists in use (0 rules)")
        removeKeptIfPresent()
        flushFirstLoadWaiters()
    }

    private func removeKeptIfPresent() {
        if FileManager.default.fileExists(atPath: Self.keptURL.path) {
            try? FileManager.default.removeItem(at: Self.keptURL)
        }
    }

    private static func identifier(_ json: String) -> String {
        "cra-" + SHA256.hash(data: Data(json.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Looks each list up in the store and compiles the ones it lacks (`sources`; nil at launch, when a missing one
    /// waits for the filter lists).
    private func load(_ ids: [String], sources: [String]?) {
        generation += 1
        let current = generation
        identifiers = ids
        complete = false
        if ids.isEmpty && store == nil {
            lists = []
            complete = true
            hasLoadedOnce = true
            CraLog.note("webkit content rules: 0 lists in use (0 rules)")
            removeKeptIfPresent()
            pagesChanged()
            flushFirstLoadWaiters()
            return
        }
        guard let store = ensureStore() else {
            hasLoadedOnce = true
            flushFirstLoadWaiters()
            return
        }
        Task { @MainActor [weak self] in
            var found: [WKContentRuleList] = []
            var compiled = 0
            let started = Date()
            for (i, id) in ids.enumerated() {
                let existing = try? await store.contentRuleList(forIdentifier: id)
                guard self?.generation == current else { return }
                if let existing {
                    found.append(existing)
                    continue
                }
                guard let sources, i < sources.count else { continue }
                do {
                    if let list = try await store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: sources[i]) {
                        found.append(list)
                        compiled += 1
                    }
                } catch {
                    CraLog.note("webkit content rules: list \(i + 1) of \(ids.count) not compiled: \(error.localizedDescription)")
                }
                guard self?.generation == current else { return }
            }
            guard let self, generation == current else { return }
            lists = found
            complete = found.count == ids.count
            CraLog.note("webkit content rules: \(found.count) \(found.count == 1 ? "list" : "lists") in use"
                + (sources != nil && found.count == ids.count ? " (\(ruleCount ?? 0) rules)" : sources == nil ? " (kept from the last run)" : "")
                + (compiled > 0 ? ", \(compiled) compiled in \(String(format: "%.1f", Date().timeIntervalSince(started))) s" : ""))
            if sources != nil { keep(found.map(\.identifier), in: store, generation: current) }
            pagesChanged()
            if sources != nil || !found.isEmpty {
                hasLoadedOnce = true
                flushFirstLoadWaiters()
            }
        }
    }

    /// Remembers the lists for the next launch and drops the ones no selection names any more.
    private func keep(_ ids: [String], in store: WKContentRuleListStore, generation expected: Int) {
        if ids.isEmpty {
            removeKeptIfPresent()
        } else if let data = try? JSONEncoder().encode(ids) {
            try? data.write(to: Self.keptURL, options: .atomic)
        }
        store.getAvailableContentRuleListIdentifiers { [weak self] available in
            guard let self, self.generation == expected else { return }
            for old in available ?? [] where old.hasPrefix("cra-") && !ids.contains(old) {
                store.removeContentRuleList(forIdentifier: old) { _ in }
            }
        }
    }

    /// Open pages take the new lists for their next load.
    private func pagesChanged() {
        for page in pages.allObjects { page.applyContentRules() }
    }

    /// The filter lists' scriptlets changed (FilterPageScripts): open pages run the new ones from their next load.
    func scriptsChanged() {
        for page in pages.allObjects { page.reinstallUserScripts() }
    }
}
