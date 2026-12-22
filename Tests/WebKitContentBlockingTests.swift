import CraCore
import CraEngine
import Foundation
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
            "youtube.com##+js(set-constant, ytInitialPlayerResponse.adPlacements, undefined)\n",
            address: ytURL, fetched: now
        )
        let popupCached = DesktopHidingRules.read(
            "||popads.example^$popup\n",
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
        blockLists.setBundledSources(["adaway"])
        wait {
            blockLists.cached[ytURL] != nil
                && blockLists.cached[popupURL] != nil
                && blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/")
        }
        check(blockLists.cached[ytURL] != nil, "enabling built-in blocking must load kept YouTube list on demand")
        check(blockLists.cached[popupURL] != nil, "enabling built-in blocking must load kept popup list on demand")
        check(!WebKitContentBlocking.shared.hasStore, "enabling built-in blocking without a WebKit page must still keep store uncreated")
        check(blockLists.blocksPopup(url: "https://popads.example/ad", opener: "https://site.example/"),
              "on-demand popup list must activate popup blocking")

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

        _ = data
        print("WebKit content blocking and BlockLists: 12 checks passed")
    }
}
