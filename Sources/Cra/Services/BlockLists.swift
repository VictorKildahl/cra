import CraCore
import CraEngine
import CryptoKit
import Foundation
import Observation

/// Settings ▸ Privacy ▸ Block lists (#507): lists added on top of the one Cra ships. Each is
/// fetched (or read, for a file), kept in the data folder's Blocklists folder and fetched again
/// once it's old (CustomBlocklist.isDue). The engine gets Cra's own list and every added list's
/// domains as one set. Each source can be switched independently.
@MainActor
@Observable
final class BlockLists {
    /// Fetched copies, by address.
    private(set) var cached: [String: CachedBlocklist] = [:]

    /// Addresses being fetched now.
    private(set) var fetching: Set<String> = []

    /// Why the last fetch of an address failed; a good fetch clears it.
    private(set) var failures: [String: String] = [:]

    @ObservationIgnored private var addresses: [String] = []

    /// The lists Standard fetches for YouTube's rules (StandardYouTubeRules): fetched and kept like the person's own,
    /// but only their YouTube rules run.
    @ObservationIgnored private var youTubeSources: [String] = []

    /// The list Standard fetches for its `$popup` rules (StandardPopupRules, EasyList): kept like the person's own, but
    /// only its pop-up rules are used.
    @ObservationIgnored private var popupSources: [String] = []

    /// Every list fetched and kept: the person's, then Standard's YouTube and pop-up ones.
    private var fetchedAddresses: [String] { addresses + standardSources }

    /// The lists Standard fetches for its own use.
    private var standardSources: [String] { youTubeSources + popupSources.filter { !youTubeSources.contains($0) } }

    /// A scenario's local stand-in for StandardYouTubeRules.sources (a comma-separated list of addresses).
    nonisolated private static let youTubeSourceOverride: [String]? = ProcessInfo.processInfo.environment["CRA_STANDARD_YOUTUBE_LISTS"]
        .map { $0.split(separator: ",").map(String.init) }

    /// A scenario's local stand-in for StandardPopupRules.sources.
    nonisolated private static let popupSourceOverride: [String]? = ProcessInfo.processInfo.environment["CRA_STANDARD_POPUP_LISTS"]
        .map { $0.split(separator: ",").map(String.init) }

    @ObservationIgnored private var started = false

    @ObservationIgnored private var loaded = false

    @ObservationIgnored private var loadingKept: Set<String> = []

    private(set) var networkFailure: String?

    /// The rules in use and how many lists they come from (Settings ▸ Privacy ▸ Block lists); nil until
    /// the first set is built, and while a selection over Chromium's limit leaves the previous one active.
    private(set) var inUse: (rules: Int, lists: Int)?

    /// Each built-in list's rules ("adaway", "anudeep"), switched on or not.
    private(set) var builtInCounts: [String: BlockListCount] = [:]

    @ObservationIgnored private var refreshTimer: ScheduledWork?

    @ObservationIgnored private var clock: Scheduler = LiveScheduler.shared

    /// What the engine was last given: each address with its fetch date.
    @ObservationIgnored private var publishedKey: [String]?

    /// Reads and writes the folder and builds the engine's set, one job at a time.
    @ObservationIgnored private let queue = DispatchQueue(label: "dk.kildahl.cra.blocklists", qos: .utility)

    @ObservationIgnored var hidingChanged: (() -> Void)?

    @ObservationIgnored var onPublished: (() -> Void)?

    @ObservationIgnored private var pendingPublishWork: DispatchWorkItem?

    @ObservationIgnored private var hiding = DesktopHidingRules(lines: [])

    /// The lists' procedural hiding (#845), by host; their scriptlets go to FilterPageScripts.
    @ObservationIgnored private var procedural = ProceduralTable()

    /// The lists' `$popup` rules: the new tabs a page may not open (PopupFilters).
    @ObservationIgnored private var popups = PopupFilters()

    @ObservationIgnored private let styles = NSCache<NSString, NSString>()

    @ObservationIgnored private var personal = ""

    @ObservationIgnored private var bundledSources: [String] = []

    /// Settings ▸ Privacy ▸ Ad blocker: with uBlock Origin, the lists are built for pages on Safari's engine alone.
    @ObservationIgnored private var adBlocker = AdBlocker.cra

    @ObservationIgnored private var pausedHosts: Set<String> = []

    /// The scriptlets last installed, so a paused site reaches the page script at once (setPausedHosts) instead of
    /// after the whole set is built again, which takes seconds with the built-in lists on.
    @ObservationIgnored private var scriptlets = ScriptletTable()

    @ObservationIgnored private var hadSyncedOnce = false

    @ObservationIgnored private var deferredConfirm: (() -> Void)?

    private init() {
        styles.totalCostLimit = 4 << 20
        styles.countLimit = 32
        ChromiumFilterLists.onDeferredBrowserWake = { [weak self] in
            guard let self, let pending = self.deferredConfirm else { return }
            self.deferredConfirm = nil
            pending()
        }
    }
}

extension BlockLists {
    static let shared = BlockLists()

    /// A list bigger than this isn't a block list.
    private static let maxBytes = 64 << 20

    nonisolated(unsafe) private static var lastDomainsDigest: SHA256.Digest? // only accessed on queue

    nonisolated(unsafe) private static var chromiumOwnsDomains = false // accessed on queue

    /// The last accepted inputs survive a restart with an oversized pending selection.
    private struct AcceptedFilters: Codable {
        let domains: [String]
        let hiding: [String]
        let rules: [DesktopNetworkRules.Rule]
    }

    nonisolated private static var acceptedURL: URL {
        ChromiumFilterLists.directory.appendingPathComponent("accepted-filters.json")
    }

    nonisolated private static var acceptedHashURL: URL {
        ChromiumFilterLists.directory.appendingPathComponent("accepted-filters.sha256")
    }

    func setPausedHosts(_ hosts: Set<String>) {
        guard hosts != pausedHosts else { return }
        pausedHosts = hosts
        let table = scriptlets
        let paused = hosts.sorted()
        queue.async {
            let json = table.json(paused: paused)
            DispatchQueue.main.async { [self] in
                if pausedHosts.sorted() == paused { FilterPageScripts.install(table: json, inChromium: blocks(on: .chromium)) }
            }
        }
        if CraEngineRuntime.responds(to: NSSelectorFromString("setContentBlockingPausedHosts:")) {
            CraEngineRuntime.setContentBlockingPausedHosts(hosts.sorted())
        }
        hidingChanged?()
        publish()
    }

    func setAdBlocker(_ choice: AdBlocker) {
        guard choice != adBlocker else { return }
        adBlocker = choice
        publish()
    }

    /// Whether the lists are for pages on `engine`: not Chromium's while uBlock Origin is the ad blocker.
    func blocks(on engine: PageEngine) -> Bool { adBlocker.blocker(on: engine) == .cra }

    /// Whether a page at `opener` may not open a tab at `url`, by the lists' `$popup` rules; never from a paused site.
    func blocksPopup(url: String, opener: String) -> Bool {
        !isPaused(url: opener) && popups.blocks(url: url, opener: opener)
    }

    func isPaused(url: String) -> Bool {
        guard let host = AppSettings.filterHost(url) else { return false }
        return pausedHosts.contains(host)
    }

    func setPersonal(_ text: String?) {
        let next = text ?? ""
        guard next != personal else { return }
        personal = next
        publish()
    }

    func style(for host: String) -> String {
        if pausedHosts.contains(host.lowercased()) { return "" }
        if let value = styles.object(forKey: host as NSString) { return value as String }
        let value = hiding.css(host: host)
        styles.setObject(value as NSString, forKey: host as NSString, cost: value.utf8.count)
        return value
    }

    /// The procedural selectors a page on `host` runs (#845): none while the site is paused.
    func procedural(for host: String) -> [String] {
        if pausedHosts.contains(host.lowercased()) { return [] }
        return procedural.selectors(for: host)
    }

    nonisolated static var folder: URL {
        let url = AppPaths.supportDir.appendingPathComponent("Blocklists", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated private static func cacheURL(_ address: String) -> URL {
        folder.appendingPathComponent(CustomBlocklist.cacheFileName(for: address))
    }

    /// `settings.customBlocklists` now. The first call (at launch) reads the kept copies, gives the
    /// engine its set and fetches what's old; later ones forget removed lists and fetch added ones.
    func set(addresses new: [String], clock: Scheduler) {
        guard started else {
            started = true
            self.clock = clock
            addresses = new
            youTubeSources = wantedYouTubeSources()
            popupSources = wantedPopupSources()
            let reading = fetchedAddresses
            let subscribed = Set(new)
            let ytSet = Set(youTubeSources)
            let popupSet = Set(popupSources)
            loadingKept.formUnion(reading)
            queue.async {
                let kept: [CachedBlocklist] = reading.compactMap { address in
                    guard let list = (try? String(contentsOf: Self.cacheURL(address), encoding: .utf8)).flatMap(CachedBlocklist.init(text:)) else {
                        return nil
                    }
                    // Retain a Standard subset on launch until the full download replaces it so protection never drops below Standard.
                    if subscribed.contains(address) {
                        return list
                    }
                    let compact = list.compactedForStandard(youTube: ytSet.contains(address), popups: popupSet.contains(address))
                    if !list.isStandardSubset || compact != list {
                        try? compact.text.write(to: Self.cacheURL(address), atomically: true, encoding: .utf8)
                    }
                    return compact
                }
                DispatchQueue.main.async { [self] in
                    loadingKept.subtract(reading)
                    loaded = true
                    for var list in kept where fetchedAddresses.contains(list.url) {
                        if !addresses.contains(list.url), !list.isStandardSubset {
                            list = list.compactedForStandard(youTube: youTubeSources.contains(list.url), popups: popupSources.contains(list.url))
                        }
                        if cached[list.url] == nil { cached[list.url] = list }
                    }
                    publish()
                    refreshDue(atLaunch: true)
                }
            }
            refreshTimer = clock.every(6 * 3600) { [weak self] in self?.refreshDue(atLaunch: false) }
            return
        }
        let (removed, added) = CustomBlocklist.changes(from: addresses, to: new)
        addresses = new
        let nextYT = Set(wantedYouTubeSources())
        let nextPopup = Set(wantedPopupSources())
        let stillFetched = nextYT.union(nextPopup)
        for address in removed {
            if !stillFetched.contains(address) {
                cached[address] = nil
                failures[address] = nil
                queue.async { try? FileManager.default.removeItem(at: Self.cacheURL(address)) }
                CraLog.note("block list \(Self.logName(address)) removed")
            } else if let existing = cached[address], !existing.isStandardSubset {
                let compact = existing.compactedForStandard(youTube: nextYT.contains(address), popups: nextPopup.contains(address))
                cached[address] = compact
                let text = compact.text
                queue.async { try? text.write(to: Self.cacheURL(address), atomically: true, encoding: .utf8) }
            }
        }
        updateStandardSources()
        publish()
        added.forEach { fetch($0) }
    }

    func setBundledSources(_ sources: [String]) {
        guard bundledSources != sources else { return }
        bundledSources = sources
        updateStandardSources()
        publish()
    }

    private func wantedYouTubeSources() -> [String] {
        StandardYouTubeRules.addresses(builtInSources: bundledSources, subscribed: addresses,
                                       sources: Self.youTubeSourceOverride ?? StandardYouTubeRules.sources)
    }

    private func wantedPopupSources() -> [String] {
        StandardPopupRules.addresses(builtInSources: bundledSources, subscribed: addresses,
                                     sources: Self.popupSourceOverride ?? StandardPopupRules.sources)
    }

    /// Standard's YouTube and pop-up lists follow the built-in lists: fetched when they come on, forgotten when they go
    /// off, left to the person's own subscription while they have one (Strict).
    private func updateStandardSources() {
        guard started else { return }
        let before = standardSources
        youTubeSources = wantedYouTubeSources()
        popupSources = wantedPopupSources()
        let wanted = standardSources
        guard wanted != before else { return }
        let (removed, added) = CustomBlocklist.changes(from: before, to: wanted)
        for address in removed where !addresses.contains(address) {
            cached[address] = nil
            failures[address] = nil
            queue.async { try? FileManager.default.removeItem(at: Self.cacheURL(address)) }
        }
        let missing = added.filter { cached[$0] == nil && !loadingKept.contains($0) }
        guard !missing.isEmpty else { return }
        let atLaunch = !loaded
        let ytSet = Set(youTubeSources)
        let popupSet = Set(popupSources)
        loadingKept.formUnion(missing)
        queue.async {
            let kept: [CachedBlocklist] = missing.compactMap { address in
                guard let list = (try? String(contentsOf: Self.cacheURL(address), encoding: .utf8)).flatMap(CachedBlocklist.init(text:)) else {
                    return nil
                }
                let compact = list.compactedForStandard(youTube: ytSet.contains(address), popups: popupSet.contains(address))
                if !list.isStandardSubset || compact != list {
                    try? compact.text.write(to: Self.cacheURL(address), atomically: true, encoding: .utf8)
                }
                return compact
            }
            DispatchQueue.main.async { [self] in
                loadingKept.subtract(missing)
                var changed = false
                for list in kept where fetchedAddresses.contains(list.url) && cached[list.url] == nil {
                    cached[list.url] = list
                    changed = true
                }
                if changed { publish() }
                guard loaded else { return }
                let active = missing.filter { fetchedAddresses.contains($0) }
                CustomBlocklist.due(active, fetched: fetchedDatesForDueCheck(),
                                    now: clock.now, atLaunch: atLaunch).forEach { fetch($0) }
            }
        }
    }

    /// A fetched list's rules, as it applies on this engine; nil without a copy yet.
    func count(_ address: String) -> BlockListCount? {
        cached[address].map { BlockListCount($0, networkRules: ChromiumFilterLists.available) }
    }

    /// The person's own filters: what Cra reads in them.
    func personalCount(_ text: String?) -> BlockListCount {
        BlockListCount(DesktopHidingRules.read(text ?? "", address: "", fetched: .distantPast), networkRules: ChromiumFilterLists.available)
    }

    // Subscribed addresses holding only a Standard subset stay due so they upgrade to full copies once online.
    private func fetchedDatesForDueCheck() -> [String: Date] {
        cached.filter { address, list in
            list.hasNetworkSource && (!addresses.contains(address) || !list.isStandardSubset)
        }.mapValues(\.fetched)
    }

    /// Fetches the lists that are old, or that have no copy yet.
    private func refreshDue(atLaunch: Bool) {
        let eligible = fetchedAddresses.filter { !loadingKept.contains($0) }
        CustomBlocklist.due(eligible, fetched: fetchedDatesForDueCheck(), now: clock.now, atLaunch: atLaunch).forEach { fetch($0) }
    }

    /// Fetches (or reads) one list now. A failure keeps the copy it had.
    func fetch(_ address: String) {
        guard fetchedAddresses.contains(address), !fetching.contains(address), let url = URL(string: address) else { return }
        fetching.insert(address)
        let fetchedAt = clock.now
        let isSubscribed = addresses.contains(address)
        let onlyYouTube = !isSubscribed && youTubeSources.contains(address)
        let onlyPopups = !isSubscribed && popupSources.contains(address)
        Task { [weak self] in
            let outcome = await Self.load(url)
            let result: Result<CachedBlocklist, BlockListError> = await Task.detached(priority: .utility) {
                outcome.flatMap { text in
                    if onlyYouTube || onlyPopups {
                        let list = DesktopHidingRules.readStandard(text, address: address, fetched: fetchedAt,
                                                                   youTube: onlyYouTube, popups: onlyPopups)
                        guard !list.hidingRules.isEmpty || !list.networkRules.isEmpty else { return .failure(.noDomains) }
                        return .success(list)
                    }
                    let list = DesktopHidingRules.read(text, address: address, fetched: fetchedAt)
                    guard !list.domains.isEmpty || !list.hidingRules.isEmpty || !list.networkRules.isEmpty else { return .failure(.noDomains) }
                    return .success(list)
                }
            }.value
            self?.finish(address, result)
        }
    }

    private func finish(_ address: String, _ result: Result<CachedBlocklist, BlockListError>) {
        fetching.remove(address)
        guard fetchedAddresses.contains(address) else { return }  // removed while it loaded
        switch result {
        case .success(var list):
            if addresses.contains(address), list.isStandardSubset {
                if cached[address]?.isStandardSubset != false {
                    cached[address] = list
                    let text = list.text
                    queue.async { try? text.write(to: Self.cacheURL(address), atomically: true, encoding: .utf8) }
                    publish(debounced: true)
                }
                fetch(address)
                return
            }
            if !addresses.contains(address), !list.isStandardSubset {
                list = list.compactedForStandard(youTube: youTubeSources.contains(address), popups: popupSources.contains(address))
            }
            cached[address] = list
            failures[address] = nil
            let text = list.text
            queue.async { try? text.write(to: Self.cacheURL(address), atomically: true, encoding: .utf8) }
            // Coalesce concurrent startup fetches into one publish once the batch settles or 350 ms elapses.
            publish(debounced: !fetching.isEmpty)
        case .failure(let error):
            failures[address] = error.message
            CraLog.note("block list \(Self.logName(address)) not fetched: \(error.message)")
            if fetching.isEmpty, pendingPublishWork != nil { publish() }
        }
    }

    /// Gives the engine Cra's list with every added one, when that changed.
    private func publish(debounced: Bool = false) {
        guard loaded else { return }
        if debounced {
            pendingPublishWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.pendingPublishWork = nil
                    self?.publishNow()
                }
            }
            pendingPublishWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            return
        }
        pendingPublishWork?.cancel()
        pendingPublishWork = nil
        publishNow()
    }

    private func buildWebKitNetworkRules(completion: @escaping @MainActor ([DesktopNetworkRules.Rule]) -> Void) {
        let lists = addresses.compactMap { cached[$0] }
        let personalText = personal
        let selected = bundledSources
        queue.async {
            let base = selected.flatMap { Self.readBundled($0) }
            let user = DesktopHidingRules.read(personalText, address: "", fetched: .distantPast)
            let sources = lists + [user]
            let lines = sources.flatMap(\.networkRules)
            let domains = lines.isEmpty
                ? CustomBlocklist.merged([base] + sources.map(\.domains))
                : CustomBlocklist.merged([base] + sources.map(\.plainDomains))
            let rules = DesktopNetworkRules.compile(domains: domains, lines: lines)
            DispatchQueue.main.async { completion(rules) }
        }
    }

    private func publishNow() {
        guard loaded else { return }
        let pauses = pausedHosts.sorted()
        let inChromium = blocks(on: .chromium)
        let webKitActivated = WebKitContentBlocking.shared.isActivated
        let key = [adBlocker.rawValue, personal, bundledSources.joined(separator: ","), pauses.joined(separator: ","),
                   addresses.joined(separator: ",")]
            + CustomBlocklist.engineKey(fetchedAddresses, fetched: cached.mapValues(\.fetched))
            + fetchedAddresses.compactMap { cached[$0].map { $0.isStandardSubset ? "s" : "f" } }
        guard key != publishedKey else { return }
        publishedKey = key
        let lists = addresses.compactMap { cached[$0] }
        let youTubeLists = youTubeSources.compactMap { cached[$0] }
        let popupLists = popupSources.compactMap { cached[$0] }
        let personalText = personal
        let selected = bundledSources
        queue.async {
            var localBundled: [String: [String]] = [:]
            for source in selected {
                localBundled[source] = Self.readBundled(source)
            }
            if Self.builtInCounts == nil {
                let counts = Dictionary(uniqueKeysWithValues: Self.builtInSources.map { source in
                    (source, BlockListCount(applied: (localBundled[source] ?? Self.readBundled(source)).count))
                })
                Self.builtInCounts = counts
                DispatchQueue.main.async { [self] in builtInCounts = counts }
            }
            // Hide explicitly marked ad regions when built-in ad blocking is enabled.
            // Use normal cosmetic rules so personal exceptions still apply.
            let adRegions = selected.isEmpty ? [] : [
                #"##[data-component="ad-slot"]"#,
                "##.ad-container",
                "##.dfp-slot",
                "##[data-ad][data-ad-unit]:empty",
                #"##[id^="div-gpt-ad"]"#,
                #"##[class~="adContainer"][aria-label="Advertisement"]"#,
            ]
            let base = selected.flatMap { localBundled[$0] ?? [] }
            // Standard's YouTube rules (uBlock Origin's, fetched while the built-in lists are on) run as their lists'.
            let builtInPageRules = selected.isEmpty ? [] : youTubeLists.flatMap { list in
                StandardYouTubeRules.rules(list).filter { ScriptletTable.counts($0, trusted: Scriptlets.isTrusted(source: list.url)) || Scriptlets.parse($0) == nil }
            }
            let user = DesktopHidingRules.read(personalText, address: "", fetched: .distantPast)
            let sources = lists + [user]
            let lines = sources.flatMap(\.networkRules)
            // Cra checks these itself when a page opens a tab, so Chromium's rule limit doesn't apply to them. Standard
            // adds EasyList's (StandardPopupRules) while the built-in lists are on.
            let standardPopupLines = selected.isEmpty ? [] : popupLists.flatMap(StandardPopupRules.rules)
            let popupFilters = PopupFilters(lines: lines + standardPopupLines)
            let mergedDomains = CustomBlocklist.merged([base] + sources.map(\.domains))
            let hosts = ChromiumFilterLists.available ? (lines.isEmpty ? mergedDomains : CustomBlocklist.merged([base] + sources.map(\.plainDomains))) : []
            let useNetwork = ChromiumFilterLists.available && (!lines.isEmpty || !hosts.isEmpty)
            // Arm CraContentBlocker before compiling DNR/WebKit/scriptlet rules so bundled domains block during slow launches.
            if inChromium && !Self.chromiumOwnsDomains && lines.isEmpty && !mergedDomains.isEmpty {
                Self.setNativeDomains(mergedDomains)
            }
            let candidate = AcceptedFilters(domains: mergedDomains,
                                            hiding: adRegions + builtInPageRules + sources.flatMap(\.hidingRules),
                                            rules: useNetwork ? DesktopNetworkRules.compile(domains: hosts, lines: lines) : [])
            // WebKit pages get the same network rules as content-blocker lists (WebKitContentBlocking). Chromium's
            // limit of 30,000 isn't WebKit's, so they get the whole selection.
            let hasWebKitBlocks = useNetwork
                ? candidate.rules.contains { $0.action.type == "block" }
                : (!mergedDomains.isEmpty || !lines.isEmpty)
            let webKitRules: [DesktopNetworkRules.Rule]? = webKitActivated
                ? (useNetwork ? candidate.rules : DesktopNetworkRules.compile(
                    domains: lines.isEmpty ? candidate.domains : CustomBlocklist.merged([base] + sources.map(\.plainDomains)), lines: lines))
                : nil
            // uBlock Origin blocks in Chromium pages: they get no domains or network rules of Cra's.
            var active = inChromium ? candidate : AcceptedFilters(domains: [], hiding: candidate.hiding, rules: [])
            var notice: String?
            let count = candidate.rules.count
            if inChromium && count > DesktopNetworkRules.dynamicRuleLimit {
                let prior = (try? Data(contentsOf: Self.acceptedURL)).flatMap { try? JSONDecoder().decode(AcceptedFilters.self, from: $0) }
                active = prior ?? AcceptedFilters(domains: base, hiding: [], rules: [])
                let kept = prior == nil ? L10n.tr("Only the selected built-in lists are active.") : L10n.tr("Your previous filters remain active.")
                notice = L10n.tr("Selection needs \(count) network rules. Chromium allows \(DesktopNetworkRules.dynamicRuleLimit).") + " " + kept
            }
            let limitNotice = notice
            let personalRules = BlockListCount(user, networkRules: useNetwork).applied
            let total = BlockListCount.total(builtIn: selected.map { localBundled[$0] ?? [] }, builtInHiding: adRegions + builtInPageRules,
                                             lists: sources, networkRules: useNetwork)
            let listsInUse = selected.filter { !(localBundled[$0] ?? []).isEmpty }.count
                + lists.filter { BlockListCount($0, networkRules: useNetwork).applied > 0 }.count + (personalRules > 0 ? 1 : 0)
            let usage: (rules: Int, lists: Int)? = notice == nil ? (total, listsInUse) : nil
            let domains = active.domains
            // Kept as the fallback for a selection over Chromium's limit, so only what Chromium was given.
            let accepted = inChromium ? candidate : nil
            let hiding = DesktopHidingRules(lines: active.hiding)
            // Scriptlets and procedural hiding (#845), each list with its own trust (`trusted-` scriptlets and
            // `:style()` only from uBlock Origin's lists and My filters).
            var scriptlets = ScriptletTable()
            var procedural = ProceduralTable()
            for list in youTubeLists where !selected.isEmpty {
                let trusted = Scriptlets.isTrusted(source: list.url)
                scriptlets.add(lines: StandardYouTubeRules.rules(list), trusted: trusted)
                procedural.add(lines: StandardYouTubeRules.rules(list), trusted: trusted)
            }
            let builtInPageCounts = (scriptlets.count, procedural.count)
            for list in lists {
                let trusted = Scriptlets.isTrusted(source: list.url)
                scriptlets.add(lines: list.hidingRules, trusted: trusted)
                procedural.add(lines: list.hidingRules, trusted: trusted)
            }
            scriptlets.add(lines: user.hidingRules, trusted: true)
            procedural.add(lines: user.hidingRules, trusted: true)
            let scriptletTable = scriptlets.json(paused: pauses)
            let pageRuleCounts = (scriptlets.count - builtInPageCounts.0, procedural.count - builtInPageCounts.1)
            DispatchQueue.main.async { [self] in
                guard publishedKey == key else { return }
                inUse = usage
                self.hiding = hiding
                self.procedural = procedural
                self.scriptlets = scriptlets
                popups = popupFilters
                styles.removeAllObjects()
                FilterPageScripts.install(table: scriptletTable, inChromium: inChromium)
                if let webKitRules {
                    WebKitContentBlocking.shared.set(networkRules: webKitRules)
                } else {
                    WebKitContentBlocking.shared.setDeferredNetworkRules(hasBlocks: hasWebKitBlocks) { [weak self] deliver in
                        self?.buildWebKitNetworkRules(completion: deliver)
                    }
                }
                hidingChanged?()
                onPublished?()
            }
            let rules = active.rules
            if !ChromiumFilterLists.available || rules.isEmpty || !Self.chromiumOwnsDomains {
                Self.setNativeDomains(domains)
            }
            if ChromiumFilterLists.available {
                let hasRules = !rules.isEmpty
                do {
                    let exceptions = hasRules ? DesktopNetworkRules.siteExceptions(for: pauses, after: 0) : []
                    let revision = try ChromiumFilterLists.publish(rules, siteExceptions: exceptions)
                    DispatchQueue.main.async { [self] in
                        guard publishedKey == key else { return }
                        deferredConfirm = nil
                        if hasRules {
                            let woke = ChromiumFilterLists.wakeForRevision(revision)
                            if !woke && hadSyncedOnce && CraEngineRuntime.liveBrowserCount() == 0 {
                                networkFailure = limitNotice
                                deferredConfirm = { [weak self] in
                                    guard let self, self.publishedKey == key else { return }
                                    self.confirm(revision, key: key, hasNetworkRules: hasRules, filters: accepted, fallback: domains, notice: limitNotice)
                                }
                                return
                            }
                        } else {
                            ChromiumFilterLists.clearSyncedRevisions()
                        }
                        confirm(revision, key: key, hasNetworkRules: hasRules, filters: accepted, fallback: domains, notice: limitNotice)
                    }
                } catch {
                    ChromiumFilterLists.expectNetworkRules(false)
                    Self.setNativeDomains(domains)
                    Self.chromiumOwnsDomains = false
                    DispatchQueue.main.async { [self] in
                        if publishedKey == key { networkFailure = L10n.tr("Couldn’t save the network filters on this Mac.") }
                    }
                }
            }
            CraLog.note("block lists: \(domains.count) domains, \(lists.count) added \(lists.count == 1 ? "list" : "lists")"
                + (usage.map { ", \($0.rules) rules in use from \($0.lists)" } ?? "")
                + ", \(pageRuleCounts.0) scriptlets, \(pageRuleCounts.1) procedural"
                + (builtInPageRules.isEmpty ? "" : "; YouTube: \(builtInPageCounts.0) scriptlets, \(builtInPageCounts.1) procedural")
                + (standardPopupLines.isEmpty ? "" : "; pop-ups: \(standardPopupLines.count) rules")
                + (inChromium ? "" : "; for Safari's engine only"))
        }
    }

    /// Keep native host protection during startup and compilation. An acknowledgement means
    /// Chromium has swapped rules atomically. A superseded acknowledgement cannot change the engine.
    private func confirm(_ revision: String, key: [String], hasNetworkRules: Bool, filters: AcceptedFilters?, fallback: [String], notice: String?) {
        networkFailure = notice
        if !hasNetworkRules && CraEngineRuntime.responds(to: NSSelectorFromString("synchronizeBundledNetworkFilter")) {
            CraEngineRuntime.synchronizeBundledNetworkFilter()
            queue.async {
                guard ChromiumFilterLists.isCurrent(revision) else { return }
                Self.chromiumOwnsDomains = false
                if notice == nil, let filters { Self.keep(filters) }
                Self.setNativeDomains(fallback)
                CraLog.note("native domain filters active: " + revision)
            }
            return
        }
        Task { [weak self] in
            for _ in 0..<100 {
                guard let self, publishedKey == key else { return }
                let folder = ChromiumFilterLists.directory
                if (try? String(contentsOf: folder.appendingPathComponent("applied"), encoding: .utf8)) == revision {
                    let dynamicReused = (try? String(contentsOf: folder.appendingPathComponent("applied-mode"), encoding: .utf8)) == "reused"
                    hadSyncedOnce = true
                    ChromiumFilterLists.noteDefaultProfileSynced(revision)
                    queue.async {
                        guard ChromiumFilterLists.isCurrent(revision) else { return }
                        if notice == nil, let filters { Self.keep(filters) }
                        if hasNetworkRules {
                            Self.setNativeDomains([])
                            Self.chromiumOwnsDomains = true
                        } else {
                            Self.chromiumOwnsDomains = false
                        }
                        CraLog.note("network filter revision active: \(revision)\(dynamicReused ? " (dynamic rules reused)" : "")")
                    }
                    return
                }
                if (try? String(contentsOf: folder.appendingPathComponent("failed"), encoding: .utf8)) == revision { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let self, publishedKey == key else { return }
            ChromiumFilterLists.clearSyncedRevisions()
            queue.async {
                guard ChromiumFilterLists.isCurrent(revision) else { return }
                ChromiumFilterLists.expectNetworkRules(false)
                Self.setNativeDomains(fallback)
                Self.chromiumOwnsDomains = false
            }
            networkFailure = L10n.tr("Chromium couldn’t apply these network filters. The domain blocker is active. Try fewer lists and update again.")
        }
    }

    nonisolated private static func keep(_ filters: AcceptedFilters) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(filters)
            let digest = SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
            if (try? String(contentsOf: acceptedHashURL, encoding: .utf8)) == digest,
               FileManager.default.fileExists(atPath: acceptedURL.path) {
                return
            }
            try encoded.write(to: acceptedURL, options: .atomic)
            try? Data(digest.utf8).write(to: acceptedHashURL, options: .atomic)
        } catch {
            CraLog.note("Could not save the accepted filters for restart: " + error.localizedDescription)
        }
    }

    /// Cra's own lists in resources/blocklist, which the Privacy pane switches one by one.
    nonisolated static let builtInSources = ["adaway", "anudeep"]

    nonisolated(unsafe) private static var builtInCounts: [String: BlockListCount]? // only accessed on queue

    /// A built-in list's domains. Only called on the publication queue.
    nonisolated private static func readBundled(_ source: String) -> [String] {
        let path = Bundle.main.path(forResource: source, ofType: "txt", inDirectory: "blocklist")
        return path.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }.map { ParsedBlocklist(text: $0).domains } ?? []
    }

    /// Only called on the publication queue.
    nonisolated private static func setNativeDomains(_ domains: [String]) {
        var hasher = SHA256()
        for domain in domains {
            hasher.update(data: Data(domain.utf8))
            hasher.update(data: Data([0]))
        }
        let digest = hasher.finalize()
        guard digest != lastDomainsDigest else { return }
        CraEngineRuntime.setBlockedDomains(domains)
        lastDomainsDigest = digest
    }

    /// A list as cra.log names it: its host, never the whole address (CraLog).
    private static func logName(_ address: String) -> String {
        URL(string: address).flatMap { $0.isFileURL ? "file" : $0.host } ?? "?"
    }

    private static func load(_ url: URL) async -> Result<String, BlockListError> {
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
            return text(data)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpShouldHandleCookies = false
        request.setValue("text/plain, */*", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failure(.status(http.statusCode))
            }
            return text(data)
        } catch {
            return .failure(.network)
        }
    }

    private static func text(_ data: Data) -> Result<String, BlockListError> {
        guard data.count <= maxBytes else { return .failure(.tooBig) }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return .failure(.unreadable) }
        return .success(text)
    }
}

enum BlockListError: Error {
    case network, status(Int), unreadable, tooBig, noDomains

    var message: String {
        switch self {
        case .network: return L10n.tr("Couldn’t reach the list. Cra tries again later.")
        case .status(let code): return L10n.tr("The server answered \(code). Cra tries again later.")
        case .unreadable: return L10n.tr("Cra couldn’t read the file.")
        case .tooBig: return L10n.tr("The list is bigger than 64 MB.")
        case .noDomains: return L10n.tr("Cra found no supported domain, network or element-hiding rules in this list.")
        }
    }
}
