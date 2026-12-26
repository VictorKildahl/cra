import CraCore
import CraEngine
import Foundation
import ObjectiveC.runtime
import WebKit

/// Stubs for BlockLists and WebKitContentBlocking so both production services run in a fresh process.
@MainActor
enum CraLog {
    static var notes: [String] = []
    nonisolated static func note(_ message: String) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { notes.append(message) }
        } else {
            DispatchQueue.main.async { notes.append(message) }
        }
    }
}

enum AppPaths {
    static var supportDir: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }
}

@MainActor
enum ChromiumFilterLists {
    nonisolated(unsafe) static var available = false
    nonisolated static var directory: URL { AppPaths.supportDir.appendingPathComponent("ChromiumFilters", isDirectory: true) }
    static var onDeferredBrowserWake: (() -> Void)?
    nonisolated static func publish(_ rules: [DesktopNetworkRules.Rule], siteExceptions: [DesktopNetworkRules.Rule]) throws -> String { "rev-1" }
    static func wakeForRevision(_ revision: String) -> Bool { true }
    static func clearSyncedRevisions() {}
    nonisolated static func expectNetworkRules(_ expected: Bool) {}
    static func noteDefaultProfileSynced(_ revision: String) {}
    nonisolated static func isCurrent(_ revision: String) -> Bool { true }
}

@MainActor
enum FilterPageScripts {
    static var inChromium = true
    static func install(table: String?, inChromium: Bool) { self.inChromium = inChromium }
}

@MainActor
final class WebKitBrowser: NSObject {
    var applyCount = 0
    var scriptReinstallCount = 0
    func applyContentRules() { applyCount += 1 }
    func reinstallUserScripts() { scriptReinstallCount += 1 }
}

@MainActor
@main
enum WebKitContentBlockingTests {
    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }

    private static func check(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    private static func wait(timeout: TimeInterval = 10, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    static func main() {
        let data = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_DATA_DIR"]!, isDirectory: true)
        let keptURL = WebKitContentBlocking.folder.appendingPathComponent("lists.json")
        let sampleRules = DesktopNetworkRules.compile(domains: ["ads.example"], lines: [])
        let sampleBuilt = WebKitContentRules.build(from: sampleRules)

        // 1. Lazy WebKitContentBlocking before any WebKitBrowser registers.
        let blocking = WebKitContentBlocking()
        blocking.restore()
        check(!blocking.hasStore, "restore() before register must not instantiate WKContentRuleListStore")

        blocking.set(networkRules: sampleRules)
        check(!blocking.hasStore, "set(networkRules: nonEmpty) before register must not instantiate WKContentRuleListStore")
        check(!FileManager.default.fileExists(atPath: keptURL.path), "non-empty set before register must not write lists.json")

        CraLog.notes.removeAll()
        blocking.set(networkRules: [])
        check(!blocking.hasStore, "set(networkRules: []) before register must not instantiate WKContentRuleListStore")
        check(!FileManager.default.fileExists(atPath: keptURL.path), "empty set before register must not write lists.json")
        check(CraLog.notes.contains("webkit content rules: 0 lists in use (0 rules)"),
              "empty set before register must log 0 lists in use; got \(CraLog.notes)")

        let logCountAfterEmpty = CraLog.notes.count
        blocking.set(networkRules: [])
        check(CraLog.notes.count == logCountAfterEmpty, "repeated empty set before register must not log again")

        // 2. Stale lists.json is cleared on empty set without opening store, and non-empty pending rules compile on register.
        try? FileManager.default.createDirectory(at: WebKitContentBlocking.folder, withIntermediateDirectories: true)
        try? Data("[\"cra-stale\"]".utf8).write(to: keptURL, options: .atomic)
        let clearing = WebKitContentBlocking()
        clearing.restore()
        check(!clearing.hasStore, "restore() with existing lists.json must not open store before register")
        clearing.set([], rules: 0)
        check(!clearing.hasStore, "set([], rules: 0) with existing lists.json must not open store before register")
        check(!FileManager.default.fileExists(atPath: keptURL.path), "empty set should remove stale lists.json")

        // 3. Registering a WebKitBrowser activates pending rules, compiles them, writes lists.json, and notifies page.
        let activating = WebKitContentBlocking()
        let page = WebKitBrowser()
        CraLog.notes.removeAll()
        activating.set(networkRules: sampleRules)
        check(!activating.hasStore, "pending rules must stay lazy until register")
        activating.register(page)
        wait { activating.lists.count == 1 && page.applyCount >= 1 }
        check(activating.hasStore, "register with pending rules must create store")
        check(activating.lists.count == 1, "register with pending rules must compile 1 list")
        check(page.applyCount >= 1, "register must notify page when rules load")
        check(FileManager.default.fileExists(atPath: keptURL.path), "active compile must persist lists.json")
        check(CraLog.notes.contains(where: { $0.hasPrefix("webkit content rules: 1 list in use (") }),
              "active compile must log 1 list in use; got \(CraLog.notes)")

        // 4. Deferred restore loads previously compiled lists only once a WebKitBrowser registers.
        let restored = WebKitContentBlocking()
        let page2 = WebKitBrowser()
        CraLog.notes.removeAll()
        restored.restore()
        check(!restored.hasStore, "restore() with kept lists.json must defer until register")
        restored.register(page2)
        wait { restored.lists.count == 1 && page2.applyCount >= 1 }
        check(restored.hasStore, "register after restore must open store")
        check(restored.lists.count == 1, "register after restore must load kept list")
        check(CraLog.notes.contains("webkit content rules: 1 list in use (kept from the last run)"),
              "restore must log kept from the last run; got \(CraLog.notes)")

        // 5. Clearing rules after activation empties lists and notifies the open page.
        let appliesBeforeClear = page.applyCount
        CraLog.notes.removeAll()
        activating.set(networkRules: [])
        wait { activating.lists.isEmpty && page.applyCount > appliesBeforeClear }
        check(activating.lists.isEmpty, "clearing after activation must empty lists")
        check(CraLog.notes.contains("webkit content rules: 0 lists in use (0 rules)"),
              "clearing after activation must log 0 lists in use; got \(CraLog.notes)")

        // 6. Direct set(_ sources:rules:) stays lazy until register.
        let direct = WebKitContentBlocking()
        let page3 = WebKitBrowser()
        direct.set(sampleBuilt.lists, rules: sampleBuilt.rules)
        check(!direct.hasStore, "direct set(sources:rules:) must stay lazy before register")
        direct.register(page3)
        wait { direct.lists.count == 1 && page3.applyCount >= 1 }
        check(direct.lists.count == 1, "register after direct set must load list")

        // 7. BlockLists skips reading unused cached standard lists at launch when built-in blocking is off,
        //    and loads them on demand when built-in sources are enabled later.
        let ytURL = ProcessInfo.processInfo.environment["CRA_STANDARD_YOUTUBE_LISTS"]!
        let popupURL = ProcessInfo.processInfo.environment["CRA_STANDARD_POPUP_LISTS"]!
        let blocklistsFolder = BlockLists.folder
        let now = Date()
        let ytCached = DesktopHidingRules.read(
            """
            youtube.com##+js(set-constant, ytInitialPlayerResponse.adPlacements, undefined)
            youtube.com##.yt-ad-slot
            example.com##.unrelated-banner
            ||unrelated-tracker.example^
            """,
            address: ytURL, fetched: now
        )
        let popupCached = DesktopHidingRules.read(
            """
            ||popads.example^$popup
            ||unrelated-ad.example^$third-party
            example.com##.unrelated-slot
            """,
            address: popupURL, fetched: now
        )
        try! ytCached.text.write(to: blocklistsFolder.appendingPathComponent(CustomBlocklist.cacheFileName(for: ytURL)),
                                 atomically: true, encoding: .utf8)
        try! popupCached.text.write(to: blocklistsFolder.appendingPathComponent(CustomBlocklist.cacheFileName(for: popupURL)),
                                    atomically: true, encoding: .utf8)

        let blockLists = BlockLists.shared
        CraLog.notes.removeAll()
        blockLists.setBundledSources([])
        blockLists.set(addresses: [], clock: LiveScheduler.shared)
        wait { CraLog.notes.contains("webkit content rules: 0 lists in use (0 rules)") }
        check(blockLists.cached[ytURL] == nil, "launch with built-in blocking off must not load cached YouTube list")
        check(blockLists.cached[popupURL] == nil, "launch with built-in blocking off must not load cached popup list")
        check(!WebKitContentBlocking.shared.hasStore, "Chromium-only launch with BlockLists must not create WKContentRuleListStore")

        // Enabling built-in sources loads the kept standard lists from disk on demand.
        var publishCallbacks = 0
        blockLists.onPublished = { publishCallbacks += 1 }
        blockLists.setBundledSources(["adaway"])
        wait {
            blockLists.cached[ytURL] != nil
                && blockLists.cached[popupURL] != nil
                && blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/")
                && publishCallbacks > 0
        }
        check(blockLists.cached[ytURL] != nil, "enabling built-in blocking must load kept YouTube list on demand")
        check(blockLists.cached[popupURL] != nil, "enabling built-in blocking must load kept popup list on demand")
        check(blockLists.cached[ytURL]?.isStandardSubset == true
              && blockLists.cached[ytURL]?.domains.isEmpty == true
              && blockLists.cached[ytURL]?.hidingRules == [
                  "youtube.com##+js(set-constant, ytInitialPlayerResponse.adPlacements, undefined)",
                  "youtube.com##.yt-ad-slot",
              ],
              "standard YouTube list must be compacted on load to drop unrelated rules")
        check(blockLists.cached[popupURL]?.isStandardSubset == true
              && blockLists.cached[popupURL]?.domains.isEmpty == true
              && blockLists.cached[popupURL]?.hidingRules.isEmpty == true
              && blockLists.cached[popupURL]?.networkRules == ["||popads.example^$popup"],
              "standard popup list must be compacted on load to drop unrelated rules")
        let ytCacheFile = blocklistsFolder.appendingPathComponent(CustomBlocklist.cacheFileName(for: ytURL))
        let popupCacheFile = blocklistsFolder.appendingPathComponent(CustomBlocklist.cacheFileName(for: popupURL))
        let ytOnDisk = try? String(contentsOf: ytCacheFile, encoding: .utf8)
        let popupOnDisk = try? String(contentsOf: popupCacheFile, encoding: .utf8)
        check(ytOnDisk?.contains("unrelated-tracker.example") == false && popupOnDisk?.contains("unrelated-ad.example") == false,
              "legacy standard list files must be compacted on disk")
        check(!WebKitContentBlocking.shared.hasStore, "enabling built-in blocking without a WebKit page must still keep store uncreated")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "on-demand popup list must activate popup blocking")
        check(blockLists.style(for: "youtube.com").contains(".yt-ad-slot"),
              "on-demand YouTube list must activate YouTube hiding")
        check(publishCallbacks > 0, "onPublished must fire after BlockLists publishes")

        // 7c. Switching Standard -> Strict while offline retains Standard popup and YouTube protection, then upgrades once fetched.
        blockLists.set(addresses: [popupURL, ytURL], clock: LiveScheduler.shared)
        check(blockLists.cached[popupURL]?.isStandardSubset == true,
              "switching to Strict must keep Standard popup subset active before full list arrives")
        check(blockLists.cached[ytURL]?.isStandardSubset == true,
              "switching to Strict must keep Standard YouTube subset active before full list arrives")
        wait { blockLists.fetching.isEmpty && blockLists.failures[popupURL] != nil && blockLists.failures[ytURL] != nil }
        check(blockLists.cached[popupURL]?.isStandardSubset == true && blockLists.cached[ytURL]?.isStandardSubset == true,
              "failed Strict fetch must keep Standard subsets in memory")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "offline Strict switch must keep Standard popup blocking active")
        check(blockLists.style(for: "youtube.com").contains(".yt-ad-slot"),
              "offline Strict switch must keep Standard YouTube hiding active")
        check(!blockLists.style(for: "example.com").contains(".strict-banner"),
              "offline Strict switch must not have full Strict rules before download")
        let popupOnDiskOffline = try? String(contentsOf: popupCacheFile, encoding: .utf8)
        check(popupOnDiskOffline?.contains("popads.example") == true,
              "offline Strict switch must keep Standard subset on disk")

        // Write full Strict lists to the file:// sources and retry fetch; upgrades seamlessly to full copies.
        let fullYTText = """
        ! Title: uBlock Test Full
        youtube.com##+js(set-constant, ytInitialPlayerResponse.adPlacements, undefined)
        youtube.com##.yt-ad-slot
        example.com##.strict-banner
        ||strict-tracker.example^
        """
        let fullPopupText = """
        ! Title: EasyList Test Full
        ||popads.example^$popup
        ||strict-ad.example^$third-party
        example.com##.strict-popup-banner
        """
        try! fullYTText.write(to: URL(string: ytURL)!, atomically: true, encoding: .utf8)
        try! fullPopupText.write(to: URL(string: popupURL)!, atomically: true, encoding: .utf8)
        blockLists.fetch(ytURL)
        blockLists.fetch(popupURL)
        wait {
            blockLists.fetching.isEmpty
                && blockLists.cached[ytURL]?.isStandardSubset == false
                && blockLists.cached[popupURL]?.isStandardSubset == false
                && blockLists.style(for: "example.com").contains(".strict-banner")
        }
        check(blockLists.cached[ytURL]?.isStandardSubset == false && blockLists.cached[popupURL]?.isStandardSubset == false,
              "Strict fetch must upgrade Standard subsets to full copies")
        check(blockLists.failures[ytURL] == nil && blockLists.failures[popupURL] == nil,
              "successful Strict fetch must clear prior offline failures")
        check(blockLists.style(for: "example.com").contains(".strict-banner"),
              "upgraded Strict list must apply full hiding rules")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "upgraded Strict list must keep popup blocking active")
        check((try? String(contentsOf: ytCacheFile, encoding: .utf8))?.contains("strict-tracker.example") == true,
              "upgraded Strict list must persist full copy on disk")

        // Switching back Strict -> Standard compacts cached copies in RAM and on disk while keeping Standard rules.
        blockLists.set(addresses: [], clock: LiveScheduler.shared)
        wait { !blockLists.style(for: "example.com").contains(".strict-banner") }
        check(blockLists.cached[ytURL]?.isStandardSubset == true && blockLists.cached[popupURL]?.isStandardSubset == true,
              "switching Strict -> Standard must compact cached copies to Standard subsets")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "switching Strict -> Standard must preserve popup blocking")
        check(blockLists.style(for: "youtube.com").contains(".yt-ad-slot"),
              "switching Strict -> Standard must preserve YouTube hiding")

        // Direct Standard-mode fetch uses DesktopHidingRules.readStandard and coalesces concurrent finishes.
        blockLists.fetch(ytURL)
        blockLists.fetch(popupURL)
        wait { blockLists.fetching.isEmpty }
        check(blockLists.cached[ytURL]?.isStandardSubset == true && blockLists.cached[ytURL]?.domains.isEmpty == true,
              "Standard-mode fetch must parse via readStandard and keep no full domains")
        check(blockLists.cached[popupURL]?.isStandardSubset == true && blockLists.cached[popupURL]?.networkRules == ["||popads.example^$popup"],
              "Standard-mode popup fetch must parse via readStandard and retain only popup rules")

        // 7b. uBlock Origin chosen: the lists stay built for WebKit pages, and Chromium pages get no scriptlets of theirs.
        check(FilterPageScripts.inChromium, "Cra's lists run in Chromium pages by default")
        CraLog.notes.removeAll()
        blockLists.setAdBlocker(.uBlockOrigin)
        wait { CraLog.notes.contains { $0.hasSuffix("; for Safari's engine only") } }
        check(!FilterPageScripts.inChromium, "uBlock Origin chosen: Chromium pages must not run the lists' scriptlets")
        check(!blockLists.blocks(on: .chromium) && blockLists.blocks(on: .webKit), "only WebKit pages keep Cra's lists")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "the lists stay built for WebKit pages")
        check(CraLog.notes.contains { $0.hasPrefix("block lists: 0 domains") }, "Chromium must get none of the lists' domains")
        blockLists.setAdBlocker(.cra)
        wait { FilterPageScripts.inChromium }
        check(FilterPageScripts.inChromium, "back on Cra: Chromium pages run the lists' scriptlets again")

        // 8. whenReadyForFirstLoad completes synchronously when empty or disabled, without opening store.
        let readyEmpty = WebKitContentBlocking()
        readyEmpty.set(networkRules: [])
        var emptyRanSync = false
        readyEmpty.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { emptyRanSync = true }
        check(emptyRanSync, "whenReadyForFirstLoad must run synchronously when rules are empty")
        check(!readyEmpty.hasStore, "whenReadyForFirstLoad with empty rules must not open store")

        let readyDisabled = WebKitContentBlocking()
        readyDisabled.enabled = false
        readyDisabled.set(networkRules: sampleRules)
        var disabledRanSync = false
        readyDisabled.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { disabledRanSync = true }
        check(disabledRanSync, "whenReadyForFirstLoad must run synchronously when blocking is disabled")
        check(!readyDisabled.hasStore, "whenReadyForFirstLoad when disabled must not open store")

        // 9. whenReadyForFirstLoad holds the first load until pending rules compile and apply, then subsequent loads are immediate.
        let heldPending = WebKitContentBlocking()
        let heldPage = WebKitBrowser()
        heldPending.set(networkRules: sampleRules)
        heldPending.register(heldPage)
        var heldDone = false
        var listsAtCallback = 0
        var appliesAtCallback = 0
        heldPending.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) {
            heldDone = true
            listsAtCallback = heldPending.lists.count
            appliesAtCallback = heldPage.applyCount
        }
        check(!heldDone, "whenReadyForFirstLoad must wait while pending rules are compiling")
        wait { heldDone }
        check(heldDone, "whenReadyForFirstLoad must fire once pending rules compile")
        check(listsAtCallback == 1, "lists must be populated before first-load completion runs; got \(listsAtCallback)")
        check(appliesAtCallback >= 1, "registered page must receive applyContentRules before first-load completion")

        var secondRanSync = false
        heldPending.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { secondRanSync = true }
        check(secondRanSync, "subsequent whenReadyForFirstLoad must run synchronously once loaded")

        // 10. whenReadyForFirstLoad on restore() waits until kept lists load from store.
        let heldRestore = WebKitContentBlocking()
        let restorePage = WebKitBrowser()
        heldRestore.restore()
        heldRestore.register(restorePage)
        var restoreDone = false
        var restoreListsAtCallback = 0
        heldRestore.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) {
            restoreDone = true
            restoreListsAtCallback = heldRestore.lists.count
        }
        check(!restoreDone, "whenReadyForFirstLoad must wait while kept lists are loading")
        wait { restoreDone }
        check(restoreDone && restoreListsAtCallback == 1, "restore waiter must fire with kept list loaded")

        // 11. whenReadyForFirstLoad waits when neither restore nor set has delivered rules yet, then fires on set.
        try? FileManager.default.removeItem(at: keptURL)
        let earlyPageBlocking = WebKitContentBlocking()
        let earlyPage = WebKitBrowser()
        earlyPageBlocking.restore()
        earlyPageBlocking.register(earlyPage)
        var earlyDone = false
        var earlyListsAtCallback = 0
        earlyPageBlocking.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) {
            earlyDone = true
            earlyListsAtCallback = earlyPageBlocking.lists.count
        }
        check(!earlyDone, "whenReadyForFirstLoad must wait for initial BlockLists publish when no kept lists exist")
        earlyPageBlocking.set(networkRules: sampleRules)
        wait { earlyDone }
        check(earlyDone && earlyListsAtCallback == 1, "early waiter must fire once set(networkRules:) compiles")

        // 12. whenReadyForFirstLoad honors its timeout so a stalled store never hangs navigation.
        try? FileManager.default.removeItem(at: keptURL)
        let timedOut = WebKitContentBlocking()
        var timeoutFired = false
        timedOut.whenReadyForFirstLoad(for: URL(string: "http://localhost/"), timeout: 0.1) {
            timeoutFired = true
        }
        check(!timeoutFired, "timeout waiter must not fire synchronously")
        wait(timeout: 2) { timeoutFired }
        check(timeoutFired, "whenReadyForFirstLoad must fire when timeout expires")

        // 13. Deferred WebKit rule provider invokes nothing until register(), then compiles and unblocks first load.
        let deferred = WebKitContentBlocking()
        var providerCalls = 0
        deferred.setDeferredNetworkRules(hasBlocks: true) { deliver in
            providerCalls += 1
            DispatchQueue.global(qos: .utility).async {
                DispatchQueue.main.async { deliver(sampleRules) }
            }
        }
        check(providerCalls == 0 && !deferred.hasStore && !deferred.isActivated,
              "deferred provider must not run or open store before register")
        let deferredPage = WebKitBrowser()
        var deferredReady = false
        deferred.register(deferredPage)
        deferred.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { deferredReady = true }
        wait { deferredReady }
        check(providerCalls == 1 && deferred.isActivated && deferred.lists.count == 1 && deferredPage.applyCount >= 1,
              "register must invoke deferred provider once and load compiled list")

        // Deferred provider with no blocking rules after activation clears cleanly, and before activation stays lazy.
        let deferredEmptyBefore = WebKitContentBlocking()
        deferredEmptyBefore.setDeferredNetworkRules(hasBlocks: false) { _ in fail("empty deferred provider must not run") }
        check(!deferredEmptyBefore.hasStore, "empty deferred set before activation must not open store")

        let appliesBeforeDeferredClear = deferredPage.applyCount
        deferred.setDeferredNetworkRules(hasBlocks: true) { deliver in deliver([]) }
        wait { deferred.lists.isEmpty && deferredPage.applyCount > appliesBeforeDeferredClear }
        check(deferred.lists.isEmpty, "deferred provider returning no block rules must clear active lists")
        deferred.setDeferredNetworkRules(hasBlocks: false) { _ in fail("hasBlocks: false after activation must not run provider") }

        // 14. BlockLists deferred WebKit builder activates lazily when a WebKitBrowser registers on the shared instance.
        let domainListFile = data.appendingPathComponent("deferred-webkit-hosts.txt")
        try! "ads.deferred-webkit.example\n".write(to: domainListFile, atomically: true, encoding: .utf8)
        var publishedDomainList = false
        blockLists.onPublished = {
            publishCallbacks += 1
            if blockLists.cached[domainListFile.absoluteString] != nil { publishedDomainList = true }
        }
        blockLists.set(addresses: [domainListFile.absoluteString], clock: LiveScheduler.shared)
        wait { publishedDomainList }
        check(!WebKitContentBlocking.shared.hasStore && !WebKitContentBlocking.shared.isActivated,
              "BlockLists publish must keep WebKitContentBlocking.shared deferred before any WebKitBrowser registers")
        let sharedPage = WebKitBrowser()
        var sharedReady = false
        WebKitContentBlocking.shared.register(sharedPage)
        WebKitContentBlocking.shared.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { sharedReady = true }
        wait { sharedReady }
        check(WebKitContentBlocking.shared.isActivated && WebKitContentBlocking.shared.lists.count == 1 && sharedPage.applyCount >= 1,
              "registering a WebKitBrowser must run BlockLists.buildWebKitNetworkRules and compile the list")
        blockLists.set(addresses: [], clock: LiveScheduler.shared)
        wait { WebKitContentBlocking.shared.lists.isEmpty }

        // 15. Stale async keep() callback from a superseded load must not remove freshly compiled lists.
        checkStaleKeepAndPartialCompile(keptURL: keptURL)

        _ = data
        print("WebKit content blocking and BlockLists: 18 checks passed")
    }

    private static func readKeptIDs(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return ids
    }

    private static func availableIDs(in store: WKContentRuleListStore) -> [String] {
        var result: [String]?
        store.getAvailableContentRuleListIdentifiers { ids in result = ids ?? [] }
        wait { result != nil }
        return result ?? []
    }

    /// Defers `WKContentRuleListStore` calls via a scoped ObjC swizzle restored on exit.
    @MainActor
    private final class StoreMethodDeferrer {
        typealias IDsBlock = @convention(block) (NSArray?) -> Void
        typealias ListBlock = @convention(block) (WKContentRuleList?, NSError?) -> Void
        typealias GetAvailable = @convention(c) (AnyObject, Selector, IDsBlock?) -> Void
        typealias LookUp = @convention(c) (AnyObject, Selector, NSString, ListBlock?) -> Void

        private let method: Method
        private let originalIMP: IMP
        private let replacementIMP: IMP
        private var restored = false

        private init(method: Method, originalIMP: IMP, replacementIMP: IMP) {
            self.method = method
            self.originalIMP = originalIMP
            self.replacementIMP = replacementIMP
            method_setImplementation(method, replacementIMP)
        }

        func restore() {
            guard !restored else { return }
            restored = true
            method_setImplementation(method, originalIMP)
            imp_removeBlock(replacementIMP)
        }

        static func deferGetAvailable(count: Int,
                                      onCaptured: @escaping () -> Void,
                                      onCompleted: @escaping () -> Void,
                                      enqueue: @escaping (@escaping () -> Void) -> Void) -> StoreMethodDeferrer {
            let selector = NSSelectorFromString("getAvailableContentRuleListIdentifiers:")
            guard let method = class_getInstanceMethod(WKContentRuleListStore.self, selector) else {
                fail("WKContentRuleListStore missing getAvailableContentRuleListIdentifiers:")
            }
            let originalIMP = method_getImplementation(method)
            let original = unsafeBitCast(originalIMP, to: GetAvailable.self)
            var remaining = count
            let block: @convention(block) (AnyObject, IDsBlock?) -> Void = { me, handler in
                if remaining > 0 {
                    remaining -= 1
                    let wrapped: IDsBlock = { ids in
                        handler?(ids)
                        onCompleted()
                    }
                    enqueue { original(me, selector, wrapped) }
                    onCaptured()
                } else {
                    original(me, selector, handler)
                }
            }
            return StoreMethodDeferrer(method: method, originalIMP: originalIMP, replacementIMP: imp_implementationWithBlock(block))
        }

        static func deferLookUp(matching identifier: String,
                                onCompleted: @escaping () -> Void,
                                enqueue: @escaping (@escaping () -> Void) -> Void) -> StoreMethodDeferrer {
            let selector = NSSelectorFromString("lookUpContentRuleListForIdentifier:completionHandler:")
            guard let method = class_getInstanceMethod(WKContentRuleListStore.self, selector) else {
                fail("WKContentRuleListStore missing lookUpContentRuleListForIdentifier:completionHandler:")
            }
            let originalIMP = method_getImplementation(method)
            let original = unsafeBitCast(originalIMP, to: LookUp.self)
            var armed = true
            let block: @convention(block) (AnyObject, NSString, ListBlock?) -> Void = { me, id, handler in
                if armed && (id as String) == identifier {
                    armed = false
                    let wrapped: ListBlock = { list, error in
                        handler?(list, error)
                        onCompleted()
                    }
                    enqueue { original(me, selector, id, wrapped) }
                } else {
                    original(me, selector, id, handler)
                }
            }
            return StoreMethodDeferrer(method: method, originalIMP: originalIMP, replacementIMP: imp_implementationWithBlock(block))
        }
    }

    private static func removeAllCraLists(in store: WKContentRuleListStore) {
        let existing = availableIDs(in: store).filter { $0.hasPrefix("cra-") }
        var remaining = existing.count
        for id in existing {
            store.removeContentRuleList(forIdentifier: id) { _ in remaining -= 1 }
        }
        wait { remaining == 0 }
    }

    private static func checkStaleKeepAndPartialCompile(keptURL: URL) {
        let realStore = WKContentRuleListStore(url: WebKitContentBlocking.folder)!
        let built1 = WebKitContentRules.build(from: DesktopNetworkRules.compile(domains: ["stale-one.example"], lines: []))
        let built2 = WebKitContentRules.build(from: DesktopNetworkRules.compile(domains: ["fresh-two.example"], lines: []))
        let built3 = WebKitContentRules.build(from: DesktopNetworkRules.compile(domains: ["obsolete-three.example"], lines: []))
        removeAllCraLists(in: realStore)

        // 15. Stale keep() callback from superseded load(ids1) must not delete freshly compiled ids2.
        var deferred: [() -> Void] = []
        var captured = 0
        var staleCompleted = 0
        let keepDeferrer = StoreMethodDeferrer.deferGetAvailable(
            count: 1,
            onCaptured: { captured += 1 },
            onCompleted: { staleCompleted += 1 },
            enqueue: { deferred.append($0) }
        )
        defer { keepDeferrer.restore() }

        let race = WebKitContentBlocking()
        let racePage = WebKitBrowser()
        race.register(racePage)
        race.set(built1.lists, rules: built1.rules)
        wait { captured == 1 && race.lists.count == 1 && !readKeptIDs(keptURL).isEmpty }
        let id1 = readKeptIDs(keptURL)[0]

        race.set(built2.lists, rules: built2.rules)
        wait { race.lists.count == 1 && readKeptIDs(keptURL).first != id1 && !readKeptIDs(keptURL).isEmpty }
        let id2 = readKeptIDs(keptURL)[0]
        wait { !availableIDs(in: realStore).contains(id1) && availableIDs(in: realStore).contains(id2) }

        deferred.removeFirst()()
        wait { staleCompleted == 1 }
        // Round-trip on the store so any queued removeContentRuleList completes before asserting.
        let idsAfterStaleKeep = availableIDs(in: realStore)
        check(idsAfterStaleKeep.contains(id2), "stale keep() callback must not remove freshly compiled \(id2); store has \(idsAfterStaleKeep)")
        let restoredAfterRace = WebKitContentBlocking()
        var restoreAfterRaceDone = false
        restoredAfterRace.restore()
        restoredAfterRace.register(WebKitBrowser())
        restoredAfterRace.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { restoreAfterRaceDone = true }
        wait { restoreAfterRaceDone }
        check(restoredAfterRace.lists.count == 1 && restoredAfterRace.lists.first?.identifier == id2,
              "fresh restore after stale keep() callback must load \(id2); got \(restoredAfterRace.lists.map(\.identifier))")
        keepDeferrer.restore()

        // 16. Deallocated WebKitContentBlocking's delayed keep() callback must not remove a newer owner's list.
        var deferredDead: [() -> Void] = []
        var capturedDead = 0
        var deadCompleted = 0
        let deadDeferrer = StoreMethodDeferrer.deferGetAvailable(
            count: 1,
            onCaptured: { capturedDead += 1 },
            onCompleted: { deadCompleted += 1 },
            enqueue: { deferredDead.append($0) }
        )
        defer { deadDeferrer.restore() }

        var shortLived: WebKitContentBlocking? = WebKitContentBlocking()
        shortLived?.register(WebKitBrowser())
        shortLived?.set(built1.lists, rules: built1.rules)
        wait { capturedDead == 1 && shortLived?.lists.count == 1 && readKeptIDs(keptURL).first == id1 }
        weak var weakShortLived = shortLived
        shortLived = nil
        check(weakShortLived == nil, "short-lived instance must release before delayed keep() runs")

        let newer = WebKitContentBlocking()
        newer.register(WebKitBrowser())
        newer.set(built2.lists, rules: built2.rules)
        wait { newer.lists.count == 1 && readKeptIDs(keptURL).first == id2 }
        wait { !availableIDs(in: realStore).contains(id1) && availableIDs(in: realStore).contains(id2) }

        deferredDead.removeFirst()()
        wait { deadCompleted == 1 }
        let idsAfterDeadKeep = availableIDs(in: realStore)
        check(idsAfterDeadKeep.contains(id2), "deallocated instance's stale keep() must not remove \(id2); store has \(idsAfterDeadKeep)")
        deadDeferrer.restore()

        // 17. Partial compile failure persists only compiled IDs; total failure removes lists.json and prunes old lists.
        let partial = WebKitContentBlocking()
        partial.register(WebKitBrowser())
        CraLog.notes.removeAll()
        partial.set([built2.lists[0], "not-valid-json"], rules: built2.rules)
        wait { partial.lists.count == 1 && CraLog.notes.contains(where: { $0.contains("not compiled") }) }
        let partialKept = readKeptIDs(keptURL)
        check(partialKept == [id2], "partial compile failure must persist only compiled IDs [\(id2)]; got \(partialKept)")
        let restoredPartial = WebKitContentBlocking()
        var restorePartialDone = false
        restoredPartial.restore()
        restoredPartial.register(WebKitBrowser())
        restoredPartial.whenReadyForFirstLoad(for: URL(string: "http://localhost/")) { restorePartialDone = true }
        wait { restorePartialDone }
        check(restoredPartial.lists.count == 1 && restoredPartial.lists.first?.identifier == id2,
              "restore after partial compile failure must load \(id2); got \(restoredPartial.lists.map(\.identifier))")

        CraLog.notes.removeAll()
        partial.set(["not-valid-json"], rules: 1)
        wait {
            partial.lists.isEmpty
                && CraLog.notes.contains("webkit content rules: 0 lists in use")
                && CraLog.notes.contains(where: { $0.contains("not compiled") })
        }
        wait { !availableIDs(in: realStore).contains(id2) }
        check(!FileManager.default.fileExists(atPath: keptURL.path),
              "total compile failure must remove lists.json instead of persisting failed IDs or []")
        check(!availableIDs(in: realStore).contains(id2),
              "total compile failure must still prune previous compiled list \(id2)")

        // 18. Superseded lookup must stop immediately instead of compiling obsolete lists.
        let prewarm = WebKitContentBlocking()
        prewarm.register(WebKitBrowser())
        prewarm.set(built1.lists, rules: built1.rules)
        wait { prewarm.lists.count == 1 && readKeptIDs(keptURL).first == id1 }

        var deferredLookUp: [() -> Void] = []
        var lookUpCompleted = false
        let lookUpDeferrer = StoreMethodDeferrer.deferLookUp(
            matching: id1,
            onCompleted: { lookUpCompleted = true },
            enqueue: { deferredLookUp.append($0) }
        )
        defer { lookUpDeferrer.restore() }

        let lookupRace = WebKitContentBlocking()
        lookupRace.register(WebKitBrowser())
        lookupRace.set([built1.lists[0], built3.lists[0]], rules: built1.rules + built3.rules)
        wait { deferredLookUp.count == 1 }

        lookupRace.set(built2.lists, rules: built2.rules)
        wait { lookupRace.lists.count == 1 && readKeptIDs(keptURL).first == id2 }
        wait { !availableIDs(in: realStore).contains(id1) && availableIDs(in: realStore).contains(id2) }

        deferredLookUp.removeFirst()()
        wait { lookUpCompleted }
        // Let the resumed Task run on @MainActor before probing the store queue.
        var resumed = false
        Task { @MainActor in resumed = true }
        wait { resumed }
        let idsAfterStaleLookUp = availableIDs(in: realStore)
        check(idsAfterStaleLookUp == [id2],
              "superseded lookup must not compile obsolete lists; expected [\(id2)], got \(idsAfterStaleLookUp)")
        lookUpDeferrer.restore()
    }
}
