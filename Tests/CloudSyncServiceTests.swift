import Foundation

/// Settings ▸ Sync through CloudKit (#1670), wired: SettingsSyncService keeping "Sync with iCloud"'s bundle in the mirror
/// folder, CloudSyncMirror rounds moving it through the in-memory zone, two Macs, one with iCloud Drive off
/// (scripts/test-cloud-sync.sh). The rules themselves are CraCore's CloudSyncTests; the mirror alone is
/// CloudSyncMirrorTests.
@main
@MainActor
enum CloudSyncServiceTests {
    private static var checks = 0

    static func main() async {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cloud-service-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)
        theFolderWaitStopsEnumeratingAtItsLimit(data)
        await twoMacsSyncThroughCloudKitWithICloudDriveOff(data)
        await anOlderCraOnTheDocumentsContainerKeepsSyncing(data)
        await theIPhonesPinsReachAMacOnCloudKit(data)
        await theIPhoneAndAMacWithICloudDriveOffMeetInTheZone(data)
        await aRateLimitHoldsEveryRoundUntilCloudKitsWaitIsOver(data)
        await whySyncStoppedIsSaidUnderTheSwitch(data)
        await anAccountCheckThatNeverAnswersGivesUpAndAsksAgain(data)
        await syncedMeansEveryChangeIsInICloud(data)
        await theDetailsSheetSaysWhatTheRoundsDid(data)
        await aSettledRoundReadsNoneOfTheBundlesFiles(data)
        await aTestZoneStaysOutOfTheDocumentsContainerAndCanBeDeleted(data)
        await anInvalidTestZoneSyncsNothing(data)
        await theCloudKitSwitchMovesSyncAndBackWithICloudDriveOn(data)
        await theCloudKitSwitchOffWithICloudDriveOffTurnsSyncOff(data)
        await tabsRestoredAfterManyBundlesSurviveTheOtherMacsMerge(data)
        await oldTabsBroughtBackByCommandZAfterManyBundlesSurviveTheOtherMacsMerge(data)
        await theArchiveReachesTheOtherMacThroughCloudKit(data)
        await aDownloadIsAppliedWhenArchiveSyncFails(data)
        await aDownloadSurvivesAnOlderCraBundleWhenArchiveSyncFails(data)
        await aDownloadIsAppliedWhenArchiveSyncIsRateLimited(data)
        await thePollerLooksLessOftenInTheBackground(data)
        thePollerLooksLessOftenInTheBackgroundOnAFolder(data)
        thePollerRestsWhileNobodyIsAtTheMac(data)
        print("CloudKit sync service: \(checks) checks passed")
    }

    private static func theFolderWaitStopsEnumeratingAtItsLimit(_ folder: URL) {
        final class Files: NSEnumerator {
            var visited = 0
            override func nextObject() -> Any? {
                guard visited < 20_000 else { return nil }
                visited += 1
                return URL(fileURLWithPath: "/file-\(visited)")
            }
        }
        let files = Files()
        let urls = SettingsSyncService.coordinationURLs(folder, files: files)
        expect(urls.count == 1000 && urls.first == folder, "the folder and its first 999 entries")
        expect(files.visited == 999, "stop asking for files once the coordination list is full")
        expect(SettingsSyncService.coordinationURLs(folder, files: nil) == [folder], "still claim an unreadable folder")
    }

    private static func expect(_ ok: Bool, _ what: String, line: Int = #line) {
        guard ok else {
            FileHandle.standardError.write(Data("FAIL line \(line): \(what)\n".utf8))
            exit(1)
        }
        checks += 1
    }

    /// One Mac's service on its own mirror, with rounds held until `settle` runs them.
    @MainActor
    private final class Mac {
        let sync: SettingsSyncService
        let store: SidebarStore
        let clock: ManualScheduler
        var rounds: [@MainActor () async -> Void] = []
        var pushes = 0

        /// Mirrors the switch made (`offered`).
        var mirrorsMade = 0

        /// `offered`: CloudKit waits for Settings ▸ Sync ▸ Sync through CloudKit (offerCloudKit, a build signed for it)
        /// rather than being on from the start (useCloudKit).
        init(_ name: String, server: InMemoryCloudSyncTransport.Server, data: URL, drive: Bool, push: Bool, clock: ManualScheduler,
             transport: CloudSyncTransport? = nil, offered: Bool = false, signed: Bool = true) {
            self.clock = clock
            store = SidebarStore(clock: clock)
            let home = data.appendingPathComponent(name, isDirectory: true)
            sync = SettingsSyncService(store: store, clock: clock, device: name, deviceID: name.lowercased(),
                                       easels: home.appendingPathComponent("Easels", isDirectory: true))
            sync.hasDriveIdentity = { drive }
            sync.hasPushEntitlement = { push }
            sync.registerForPush = { [unowned self] in pushes += 1 }
            sync.startCloudRound = { [unowned self] round in rounds.append(round) }
            let transport = transport ?? InMemoryCloudSyncTransport(server: server)
            let mirror = { CloudSyncMirror(folder: home.appendingPathComponent(CloudSync.mirrorFolderName, isDirectory: true), transport: transport) }
            if offered {
                sync.offerCloudKit(signed: signed, environment: [:]) { [unowned self] in
                    mirrorsMade += 1
                    return mirror()
                }
            } else {
                sync.useCloudKit(mirror())
            }
        }

        /// Runs the rounds asked for, and the ones they ask for, until none is left.
        func settle() async {
            var n = 0
            while !rounds.isEmpty, n < 20 {
                let round = rounds.removeFirst()
                await round()
                n += 1
            }
        }
    }

    // promise: #1670
    /// GitHub #1670: a Mac whose profile turns iCloud Drive off couldn't turn "Sync with iCloud" on. Through CloudKit it
    /// can: its bundle goes up from the mirror, a second Mac is asked about it like with the Documents container, and each
    /// Mac's changes reach the other.
    private static func twoMacsSyncThroughCloudKitWithICloudDriveOff(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        // The managed Mac: no iCloud Drive identity, the account there.
        let a = Mac("Studio", server: server, data: data, drive: false, push: true, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Studio Space", emoji: "🎛️")
        await a.sync.refreshCloudAccount()
        expect(a.sync.iCloudAvailable && a.sync.cloudAvailability == .cloudKit, "with iCloud Drive off the switch can turn on (#1670)")
        expect(a.pushes == 1, "a build signed for push registers for it once")
        expect(a.sync.enableICloud() == .downloading && a.sync.location == .iCloud,
               "turning it on fetches the zone first, so another Mac's bundle is asked about")
        await a.settle()
        expect(a.sync.isEnabled && a.sync.pendingChoice == nil, "an empty zone: no question, sync is on")
        expect(server.paths[CloudSync.manifestRecordName] == SettingsSync.manifestName && server.paths.values.contains(SettingsSync.sidebarName),
               "the first Mac's bundle is in the zone")
        expect(server.subscriptions == 1, "the zone's subscription is made once")
        expect(!a.sync.readout().contains("round=-"), "the readout says what the last round did")

        // The second Mac, with iCloud Drive on: the same zone, and a copy in the Documents container for the iPhone.
        a.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let container = data.appendingPathComponent("container", isDirectory: true)
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        let b = Mac("MacBook", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        unsetenv("CRA_SYNC_ICLOUD_DIR")
        expect(b.pushes == 0, "without the push entitlement nothing registers; the poll runs the rounds")
        expect(b.sync.enableICloud() == .downloading, "the second Mac waits for its first round")
        await b.settle()
        expect(b.sync.pendingChoice?.device == "Studio", "the first Mac's bundle came down, and the second Mac is asked about it")
        let copied = container.appendingPathComponent("Documents/Cra/\(SettingsSync.manifestName)")
        expect(FileManager.default.fileExists(atPath: copied.path),
               "with iCloud Drive on, the bundle is also in the Documents container, where the iPhone reads it")
        b.sync.useRemote()
        await b.settle()
        expect(b.store.orderedSpaces.map(\.title).contains("Studio Space"), "Use That Sidebar: the second Mac takes the first's spaces")

        // The second Mac changes something: it goes up, and a push brings it to the first.
        _ = b.store.createSpace(title: "Laptop Space", emoji: "💻")
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        expect(server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains("Laptop Space") } == true,
               "a change on the second Mac is in the zone after its next round")
        a.sync.remoteNotification()
        await a.settle()
        expect(a.store.orderedSpaces.map(\.title).contains("Laptop Space"), "a push runs a round on the first Mac, which applies it")
        expect(server.subscriptions == 2, "each Mac subscribed once, however many rounds ran")

        // The poll does it without push.
        _ = a.store.createSpace(title: "Second Studio Space", emoji: "🎚️")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(b.store.orderedSpaces.map(\.title).contains("Second Studio Space"), "the 30-second poll runs a round too")

        // Signed out of iCloud: the switch says why, and nothing more goes up.
        server.account = .noAccount
        await a.sync.refreshCloudAccount()
        expect(!a.sync.iCloudAvailable && a.sync.error == "Sign in to iCloud in System Settings to sync this way.",
               "no account: sync waits, with a line that says what to do")
        let saves = server.saves
        _ = a.store.createSpace(title: "Offline Space", emoji: "📴")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(server.saves == saves, "nothing is saved while the account is gone")
        server.account = .available
        await a.sync.refreshCloudAccount()
        await a.settle()
        expect(a.sync.error == nil && server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains("Offline Space") } == true,
               "signed in again, sync resumes and what changed meanwhile goes up")

        a.sync.disable()
        b.sync.disable()
    }

    // promise: #2224
    /// GitHub #2224: the poller ran a CloudKit round every 30 seconds for as long as Cra ran, in the background too, 120
    /// an hour, most finding nothing. Behind other apps it runs one every 5 minutes (SyncPollPace), and coming forward one
    /// right away; CloudKit's push and a change made here still start one meanwhile.
    private static func thePollerLooksLessOftenInTheBackground(_ data: URL) async {
        for name in ["sidebar.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        let a = Mac("Behind", server: InMemoryCloudSyncTransport.Server(), data: data, drive: false, push: true,
                    clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_000_000)))
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        expect(a.rounds.count == 1, "in front, a round every 30 seconds as before")
        await a.settle()
        a.sync.appBecame(active: false)
        a.clock.advance(by: 30)
        expect(a.rounds.isEmpty, "in the background, no round within 30 seconds (#2224)")
        a.clock.advance(by: SyncPollPace.background - 30)
        expect(a.rounds.count == 1, "one every 5 minutes there")
        await a.settle()
        a.sync.appBecame(active: true)
        expect(a.rounds.count == 1, "coming forward, one round right away (#2224)")
        await a.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        expect(a.rounds.count == 1, "and one every 30 seconds again")
        await a.settle()
        a.sync.disable()
    }

    // promise: #2224
    /// The same on a folder (iCloud's Documents container, or one a file provider syncs): each look claimed the whole
    /// folder through the file coordinator. Nothing awaits here, so the folder's watcher can't start a look of its own.
    private static func thePollerLooksLessOftenInTheBackgroundOnAFolder(_ data: URL) {
        let folder = data.appendingPathComponent("behind-folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Folder", deviceID: "folder",
                                       easels: data.appendingPathComponent("behind-easels", isDirectory: true))
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        var reads = sync.coordinatedReads
        clock.advance(by: SettingsSyncService.pollInterval)
        expect(sync.coordinatedReads == reads + 1, "in front, a look every 30 seconds as before (\(sync.coordinatedReads - reads))")
        reads = sync.coordinatedReads
        sync.appBecame(active: false)
        clock.advance(by: 30)
        expect(sync.coordinatedReads == reads, "in the background, no look within 30 seconds (#2224)")
        clock.advance(by: SyncPollPace.background - 30)
        expect(sync.coordinatedReads == reads + 1, "one every 5 minutes there (\(sync.coordinatedReads - reads))")
        reads = sync.coordinatedReads
        sync.appBecame(active: true)
        expect(sync.coordinatedReads == reads + 1, "coming forward, one look right away (#2224)")
        sync.disable()
    }

    /// Cra left in front with nobody at the Mac looks as often as in the background (SyncPollPace.looks); back at it, the
    /// next look runs.
    private static func thePollerRestsWhileNobodyIsAtTheMac(_ data: URL) {
        let folder = data.appendingPathComponent("away-folder", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Away", deviceID: "away",
                                       easels: data.appendingPathComponent("away-easels", isDirectory: true))
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        clock.advance(by: SettingsSyncService.pollInterval)
        let reads = sync.coordinatedReads
        sync.secondsSinceInput = { 600 }
        clock.advance(by: SyncPollPace.background - 30)
        expect(sync.coordinatedReads == reads, "nobody there, no look for 5 minutes (\(sync.coordinatedReads - reads))")
        clock.advance(by: 30)
        expect(sync.coordinatedReads == reads + 1, "then one (\(sync.coordinatedReads - reads))")
        sync.secondsSinceInput = { 1 }
        clock.advance(by: SettingsSyncService.pollInterval)
        expect(sync.coordinatedReads == reads + 2, "someone is back: the next look runs (\(sync.coordinatedReads - reads))")
        sync.disable()
    }

    // promise: #2165
    /// GitHub #2165: tabs restored from the Archive right after an archive pass were deleted by the next merge. Each
    /// restore is a bundle, so the one written after the pass left the first Mac's last few; the second Mac, idle, had
    /// applied that one, merged the restores against an older bundle that still had the tabs, took them for tabs it
    /// closed, and the first Mac applied that. Its restored tabs went from the sidebar and weren't in the Archive.
    private static func tabsRestoredAfterManyBundlesSurviveTheOtherMacsMerge(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("Air", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        let tabs = (0...SyncHistory.limit).map { a.store.createTab(url: "https://example.com/restored-\($0)", title: "Restored \($0)", select: false).id }
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        fresh()
        let b = Mac("Mini", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        func holds(_ store: SidebarStore) -> Int { tabs.filter { store.items[$0] != nil }.count }
        expect(holds(b.store) == tabs.count, "the second Mac took the first's tabs")
        // A change on the second Mac reaches the first: a bundle both have, older than what comes next.
        _ = b.store.createSpace(title: "Mini Space", emoji: "🖥️")
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(a.store.orderedSpaces.map(\.title).contains("Mini Space"), "the first Mac applied the second's bundle")

        // The first Mac archives them (by hand here: the archive pass's own keep rule, SyncAutoArchive, isn't the point);
        // the second, idle, applies that.
        a.store.archiveTabs(tabs, reason: .manual)
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(holds(b.store) == 0, "the archive pass reached the second Mac")

        // Restored one by one from the Library within half a minute, before the first Mac looks again: a bundle each, as
        // many as the history keeps and one more, so the one after the archive is no longer among the parents named.
        for t in tabs {
            _ = a.store.restoreArchived(t, select: false)
            a.clock.advance(by: SettingsSync.writeSoonDelay + 0.1)
            await a.settle()
        }
        expect(holds(a.store) == tabs.count, "the first Mac has them back")

        // The second Mac merges the last restore bundle and writes its result; the first applies it.
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(holds(b.store) == tabs.count, "the second Mac keeps the restored tabs, not reading them as closed there (#2165)")
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(holds(a.store) == tabs.count, "and the first Mac still has them after the second's next bundle (#2165)")

        a.sync.disable()
        b.sync.disable()
    }

    // promise: #2165
    /// The sidebar's card for old tabs (OldTabsCard) with Sync on, after #2165: Clean Up Once archives the card's tabs as
    /// one Clear, and ⌘Z brings the whole batch back in one bundle, as a restore from the Archive does. A ⌘Z that comes
    /// after more bundles than the history keeps no longer names the clean-up bundle; the second Mac, idle, had applied
    /// that one, and an older bundle that still had the tabs made it read them as closed there and delete them on both Macs.
    private static func oldTabsBroughtBackByCommandZAfterManyBundlesSurviveTheOtherMacsMerge(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("Card Air", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        // The card shows only where the profile's archive waits longer than a day; a day later its tabs are old.
        let space = a.store.focusedSpace(window: nil)
        a.store.settings.setAutoArchive(.never, profileID: space.profileID, otherProfiles: a.store.profiles.map(\.id))
        // A profile asks Never until someone turns the row on (CleanUpTabsAsk.standard), and this Mac wants the card.
        a.store.settings.setAskToCleanUpTabs(.onceAWeek, profileID: space.profileID)
        let tabs = (1...OldTabsCard.minimumTabs + 2).map {
            a.store.createTab(url: "https://example.com/old-\($0)", title: "Old \($0)", in: space.id, select: false).id
        }
        a.clock.advance(by: 86400 + 1)
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        fresh()
        let b = Mac("Card Mini", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: a.clock.now))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        func holds(_ store: SidebarStore) -> Int { tabs.filter { store.items[$0] != nil }.count }
        expect(holds(b.store) == tabs.count, "the second Mac took the first's tabs")
        // A change on the second Mac reaches the first: a bundle both have, older than what comes next.
        _ = b.store.createSpace(title: "Mini Space", emoji: "🖥️")
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(a.store.orderedSpaces.map(\.title).contains("Mini Space"), "the first Mac applied the second's bundle")

        // The first Mac answers the card with Clean Up Once; the second, idle, applies that.
        guard let card = a.store.oldTabsCard(window: nil) else { return expect(false, "the first Mac shows the card for its day-old tabs") }
        expect(Set(card.tabs) == Set(tabs), "the card counts the day-old tabs")
        expect(a.store.answerOldTabsCard(.cleanUpOnce, space: card.spaceID) == tabs.count, "Clean Up Once archives them")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(holds(b.store) == 0, "the clean-up reached the second Mac")

        // Changes on the first Mac before the second looks again, a bundle each, one more than the history keeps: the
        // clean-up bundle is no longer among the parents the ⌘Z bundle names.
        for n in 1...(SyncHistory.limit + 1) {
            _ = a.store.createTab(url: "https://example.com/later-\(n)", title: "Later \(n)", in: space.id, select: false)
            a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
            await a.settle()
        }
        // ⌘Z (undoClosedTab) brings the whole Clear back in one change.
        a.store.reopenLastClosed(undo: true)
        expect(holds(a.store) == tabs.count, "⌘Z brings all of them back on the first Mac")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()

        // The second Mac merges the ⌘Z bundle and writes its result; the first applies it.
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(holds(b.store) == tabs.count, "the second Mac keeps the tabs ⌘Z brought back, not reading them as closed there (#2165)")
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(holds(a.store) == tabs.count, "and the first Mac still has them after the second's next bundle (#2165)")

        a.sync.disable()
        b.sync.disable()
    }

    // promise: #2166
    /// GitHub #2166: the Archive stayed on each Mac, so a tab one Mac archived went from the other's sidebar into no
    /// Archive there. Through CloudKit the Archive travels as a record of its own: the tab lands in the other Mac's
    /// Archive, a restore there takes it out of both, and the bundle's manifest never lists it (the Documents container,
    /// the iPhone and an older Cra see nothing new).
    private static func theArchiveReachesTheOtherMacThroughCloudKit(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("ArchiveAir", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        let tabs = (0..<3).map { a.store.createTab(url: "https://example.com/archived-\($0)", title: "Archived \($0)", select: false).id }
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        fresh()
        let b = Mac("ArchiveMini", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        expect(tabs.allSatisfy { b.store.items[$0] != nil }, "the second Mac took the first's tabs")

        // The first Mac archives one; the second applies the bundle, and a round later has it in its Archive.
        a.store.archiveTabs([tabs[0]], reason: .manual)
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(server.paths.values.contains(ArchiveSync.path), "the first Mac's Archive is a record in the zone (#2166)")
        for _ in 0..<2 {
            b.clock.advance(by: SettingsSyncService.pollInterval)
            await b.settle()
        }
        expect(b.store.items[tabs[0]] == nil, "the archive reached the second Mac's sidebar")
        expect(b.store.archive.contains { $0.id == tabs[0] }, "and the tab is in the second Mac's Archive (#2166)")
        let manifest = server.data(path: SettingsSync.manifestName).map { String(decoding: $0, as: UTF8.self) } ?? ""
        expect(!manifest.isEmpty && !manifest.contains("Archive/"), "the bundle's manifest doesn't list the Archive")

        // Restored on the second Mac: back in both sidebars, out of both Archives.
        _ = b.store.restoreArchived(tabs[0], select: false)
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        for _ in 0..<2 {
            a.clock.advance(by: SettingsSyncService.pollInterval)
            await a.settle()
        }
        expect(a.store.items[tabs[0]] != nil, "the restore reached the first Mac's sidebar")
        expect(!a.store.archive.contains { $0.id == tabs[0] }, "and took the tab out of the first Mac's Archive (#2166)")
        expect(server.paths.values.contains(ArchiveSync.path), "bundle uploads leave the Archive's record in the zone")

        a.sync.disable()
        b.sync.disable()
    }

    private static func sidebarHolds(_ text: String, in folder: URL) -> Bool {
        (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.sidebarName))).map { String(decoding: $0, as: UTF8.self).contains(text) } == true
    }

    // promise: #1670
    /// Option A (Victor, 15 Dec 2026): a Mac on CloudKit also reads the iCloud Documents container while it keeps a copy
    /// there, so a Mac still on an older Cra, which syncs only through that container, keeps syncing both ways. Before,
    /// the older Mac's changes reached no Mac on CloudKit, and the next copy wrote over them.
    private static func anOlderCraOnTheDocumentsContainerKeepsSyncing(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_100_000)
        let container = data.appendingPathComponent("container-older", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))

        // Two Macs on CloudKit: one with iCloud Drive off, one with it on (which keeps the Documents container).
        let a = Mac("Office", server: server, data: data, drive: false, push: true, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Office Space", emoji: "🏢")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let b = Mac("Laptop", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        expect(sidebarHolds("Office Space", in: documents), "the Mac with iCloud Drive on copies the bundle into the Documents container")

        // A third Mac still on an older Cra: it knows only the Documents container.
        b.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let oldClock = ManualScheduler(now: b.clock.now)
        let oldStore = SidebarStore(clock: oldClock)
        let old = SettingsSyncService(store: oldStore, clock: oldClock, device: "Old iMac", deviceID: "oldimac",
                                      easels: data.appendingPathComponent("Old iMac/Easels", isDirectory: true))
        guard case .bundleFound = old.enableICloud() else { return expect(false, "the older Cra is asked about the copied bundle") }
        old.useRemote()
        expect(oldStore.orderedSpaces.map(\.title).contains("Office Space"), "the older Cra takes it")

        // The older Cra changes something: it writes into the Documents container only.
        _ = oldStore.createSpace(title: "Old Cra Space", emoji: "🖥️")
        oldClock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(sidebarHolds("Old Cra Space", in: documents), "the older Cra wrote its bundle into the Documents container")
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(b.store.orderedSpaces.map(\.title).contains("Old Cra Space"),
               "the Mac on CloudKit with iCloud Drive on takes the older Cra's bundle from the Documents container")
        expect(server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains("Old Cra Space") } == true,
               "and sends it up to the zone")
        a.sync.remoteNotification()
        await a.settle()
        expect(a.store.orderedSpaces.map(\.title).contains("Old Cra Space"), "so a Mac with iCloud Drive off gets the older Cra's change too")

        // A change on CloudKit reaches the older Cra through the copy.
        _ = a.store.createSpace(title: "New Cra Space", emoji: "✨")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        b.sync.remoteNotification()
        await b.settle()
        expect(sidebarHolds("New Cra Space", in: documents) && sidebarHolds("Old Cra Space", in: documents),
               "the copy in the Documents container holds both changes; nothing of the older Cra's was written over")
        oldClock.advance(by: SettingsSyncService.pollInterval)
        expect(oldStore.orderedSpaces.map(\.title).contains("New Cra Space"), "the older Cra gets the change from CloudKit")

        // In step: no bundle goes back and forth.
        let saves = server.saves
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        oldClock.advance(by: SettingsSyncService.pollInterval)
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(server.saves == saves, "once every Mac has every change, nothing more goes up")

        a.sync.disable()
        b.sync.disable()
        old.disable()
    }

    // promise: #1670
    /// Trying CloudKit sync with two test copies on Victor's own Mac and Apple ID (CRA_SYNC_CLOUDKIT_ZONE) must not touch
    /// his real sync. A copy on a test zone, with iCloud Drive on, writes nothing into the iCloud Documents container and
    /// takes nothing from it, though a released Cra syncs a bundle there; `zone=` in the readout says which zone it uses;
    /// `deleteTestZone` deletes the test zone and forgets it, and never deletes CraSync. A copy that names a test zone but
    /// runs without CloudKit can't turn "Sync with iCloud" on.
    private static func aTestZoneStaysOutOfTheDocumentsContainerAndCanBeDeleted(_ data: URL) async {
        let start = Date(timeIntervalSince1970: 1_800_500_000)
        let container = data.appendingPathComponent("container-test-zone", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }

        // The released Cra on the same Apple ID syncs its bundle through the Documents container.
        let realClock = ManualScheduler(now: start)
        let realStore = SidebarStore(clock: realClock)
        _ = realStore.createSpace(title: "Real Space", emoji: "🏠")
        let real = SettingsSyncService(store: realStore, clock: realClock, device: "Real Mac", deviceID: "realmac",
                                       easels: data.appendingPathComponent("Real Mac/Easels", isDirectory: true))
        _ = real.enableICloud()
        expect(sidebarHolds("Real Space", in: documents), "the released Cra's bundle is in the Documents container")
        let manifestURL = documents.appendingPathComponent(SettingsSync.manifestName)
        let sidebarURL = documents.appendingPathComponent(SettingsSync.sidebarName)
        let realManifest = try? Data(contentsOf: manifestURL), realSidebar = try? Data(contentsOf: sidebarURL)
        real.disable()
        realStore.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))

        // A test copy, iCloud Drive on, on the test zone.
        let zone = CloudSyncZone.test("CraSyncTest")!
        let server = InMemoryCloudSyncTransport.Server()
        let a = Mac("Test A", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start),
                    transport: InMemoryCloudSyncTransport(server: server, zone: zone))
        _ = a.store.createSpace(title: "Test Space", emoji: "🧪")
        await a.sync.refreshCloudAccount()
        expect(a.sync.cloudAvailability == .cloudKit, "the test copy syncs through CloudKit")
        expect(a.sync.readout().contains(" zone=CraSyncTest ") && a.sync.readout().contains("copiesToDocuments=false"),
               "the readout names the test zone, and no Documents copy though iCloud Drive is on")
        _ = a.sync.enableICloud()
        await a.settle()
        expect(a.sync.isEnabled && server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains("Test Space") } == true,
               "the test copy's bundle is in the test zone")
        _ = a.store.createSpace(title: "Second Test Space", emoji: "🧫")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains("Second Test Space") } == true,
               "a change goes up to the test zone")
        expect((try? Data(contentsOf: manifestURL)) == realManifest && (try? Data(contentsOf: sidebarURL)) == realSidebar,
               "nothing of the test copy reached the Documents container: the released Cra's bundle there is as it wrote it")
        expect(!a.store.orderedSpaces.map(\.title).contains("Real Space"), "and nothing was taken from it")

        // Done: turn sync off, then delete the test zone. It goes from iCloud and from cloud-sync.json.
        a.sync.disable()
        let deleted = await a.sync.deleteTestZone()
        expect(deleted == "deleted zone=CraSyncTest syncOn=false", "deleteTestZone says what it did: \(deleted)")
        expect(server.paths.isEmpty, "the test zone's records are gone")
        let stateFile = data.appendingPathComponent("Test A/\(CloudSync.mirrorFolderName)/\(CloudSync.stateFileName)")
        let saved = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(CloudSyncState.self, from: $0) }
        expect(saved == CloudSyncState() && a.sync.cloud?.state == CloudSyncState(), "cloud-sync.json forgot the zone")

        // A copy on CraSync: deleteTestZone asks nothing of CloudKit and deletes nothing.
        a.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let realServer = InMemoryCloudSyncTransport.Server()
        let b = Mac("Standard", server: realServer, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        _ = b.store.createSpace(title: "Standard Space", emoji: "🌍")
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        expect(b.sync.readout().contains(" zone=CraSync "), "a copy without the switch uses CraSync")
        let paths = realServer.paths, requests = realServer.requests
        b.sync.disable()
        let refused = await b.sync.deleteTestZone()
        expect(refused == "refused: zone=CraSync is not a test zone", "never CraSync: \(refused)")
        expect(!paths.isEmpty && realServer.paths == paths && realServer.requests == requests, "CraSync's records stay, nothing was asked")

        // A copy that names a test zone but has no CloudKit can't sync through the Documents container.
        b.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let lostClock = ManualScheduler(now: start)
        let lostStore = SidebarStore(clock: lostClock)
        _ = lostStore.createSpace(title: "Lost Space", emoji: "❓")
        let lost = SettingsSyncService(store: lostStore, clock: lostClock, device: "No CloudKit", deviceID: "nocloudkit",
                                       easels: data.appendingPathComponent("No CloudKit/Easels", isDirectory: true))
        lost.zoneSetting = { .test(zone) }
        expect(lost.enableICloud() == .failed(CloudSyncZone.withoutCloudKit) && lost.location == nil,
               "a test copy without CloudKit can't turn Sync with iCloud on")
        lostClock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect((try? Data(contentsOf: manifestURL)) == realManifest && (try? Data(contentsOf: sidebarURL)) == realSidebar,
               "and wrote nothing into the Documents container")
    }

    // promise: #1670
    /// A CRA_SYNC_CLOUDKIT_ZONE that isn't a test zone's name ("CraSync Test") must not fall back to CraSync, the zone
    /// Victor's released Cra syncs through, nor to the Documents container: such a copy can't turn "Sync with iCloud" on,
    /// sends nothing to CloudKit and writes nothing into the Documents folder, and its readout says `zone=invalid`.
    private static func anInvalidTestZoneSyncsNothing(_ data: URL) async {
        let start = Date(timeIntervalSince1970: 1_800_600_000)
        let container = data.appendingPathComponent("container-invalid-zone", isDirectory: true)
        let documents = container.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let invalid = CloudSyncZone.from(environment: [CloudSyncZone.environmentKey: "CraSync Test"])
        let line = CloudSyncZone.invalidLine("CraSync Test")

        // With CloudKit, iCloud Drive on, the account there: the switch stays off.
        let server = InMemoryCloudSyncTransport.Server()
        let a = Mac("Typo", server: server, data: data, drive: true, push: true, clock: ManualScheduler(now: start))
        a.sync.zoneSetting = { invalid }
        _ = a.store.createSpace(title: "Typo Space", emoji: "⌨️")
        await a.sync.refreshCloudAccount()
        expect(a.sync.cloudAvailability == .unavailable(line) && !a.sync.iCloudAvailable, "an invalid test zone can't turn sync on: \(line)")
        expect(a.sync.readout().contains(" zone=invalid "), "the readout says zone=invalid")
        expect(a.sync.enableICloud() == .failed(line) && a.sync.location == nil, "turning it on fails with the line")
        a.sync.remoteNotification()
        a.sync.scheduleCloudRound()
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(server.requests == 0 && server.paths.isEmpty && server.subscriptions == 0 && server.saves == 0,
               "nothing was sent to CloudKit, CraSync or any other zone")
        expect(await a.sync.deleteTestZone() == "refused: zone=invalid", "and no zone is deleted")
        expect(!FileManager.default.fileExists(atPath: documents.path), "nothing was written into the Documents folder")
        a.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))

        // Without CloudKit: not the Documents container either.
        let clock = ManualScheduler(now: start)
        let store = SidebarStore(clock: clock)
        _ = store.createSpace(title: "Typo Documents Space", emoji: "📄")
        let b = SettingsSyncService(store: store, clock: clock, device: "Typo Documents", deviceID: "typodocuments",
                                    easels: data.appendingPathComponent("Typo Documents/Easels", isDirectory: true))
        b.zoneSetting = { invalid }
        expect(b.enableICloud() == .failed(line) && b.location == nil, "without CloudKit it can't turn on either")
        expect(b.readout().contains(" zone=invalid"), "and its readout says zone=invalid")
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(!FileManager.default.fileExists(atPath: documents.path), "nothing was written into the Documents folder")
    }

    // promise: #1670
    /// The iPhone writes its "Pin to Space:" requests (`phone-pins-<device>.json`) only into the Documents container. A
    /// Mac on CloudKit read the phone's file only in its mirror, which the zone never fills with it, so a pin from the
    /// phone never reached a Mac on CloudKit. Now a Mac that keeps the Documents copy reads it there, carries it out once,
    /// lists it as handled in the copy the phone reads, and sends it to the zone for the Mac with iCloud Drive off.
    private static func theIPhonesPinsReachAMacOnCloudKit(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_200_000)
        let container = data.appendingPathComponent("container-phone", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))

        let a = Mac("Desk", server: server, data: data, drive: false, push: true, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Desk Space", emoji: "🗂️")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let b = Mac("Travel", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        guard let space = b.store.orderedSpaces.first(where: { $0.title == "Desk Space" }) else {
            return expect(false, "the Mac with iCloud Drive on has the other Mac's Space")
        }
        expect(sidebarHolds("Desk Space", in: documents), "and keeps the copy the iPhone reads")

        // The phone pins a page: it writes only its own file, into the Documents container.
        let request = PhonePins.Request.pin(url: "https://phone.example/pinned", title: "From the phone", spaceID: space.id,
                                            at: b.clock.now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = documents.appendingPathComponent(PhonePins.fileName(device: "phone-1670"))
        try? encoder.encode(PhonePins(requests: [request])).write(to: file)
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        let pinned = b.store.document.items.filter { $0.id == request.id }
        expect(pinned.count == 1 && pinned.first?.parentID == space.pinnedContainerID,
               "the Mac on CloudKit carries out the phone's pin from the Documents container, once")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = (try? Data(contentsOf: documents.appendingPathComponent(SettingsSync.manifestName)))
            .flatMap { try? decoder.decode(SyncManifest.self, from: $0) }
        expect(manifest?.phonePinsHandled[request.id] != nil, "the copy the phone reads lists the request as handled, so it stops asking")

        // Looked at again: nothing more happens.
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        expect(b.store.document.items.filter { $0.id == request.id }.count == 1, "a request read again is not carried out twice")

        a.sync.remoteNotification()
        await a.settle()
        expect(a.store.document.items.contains { $0.id == request.id }, "the Mac with iCloud Drive off gets the pin through the zone")

        a.sync.disable()
        b.sync.disable()
    }

    /// The iPhone's side of the zone (iOS/Cra/Spaces/SidebarBundle.swift), on the Macs' in-memory server.
    private struct PhoneZone: SidebarZone {
        let transport: InMemoryCloudSyncTransport

        func files(_ names: [String]) async throws -> [MobileCloudSidebar.File] {
            try await transport.fetchChanges(since: nil).changed.filter { names.contains($0.record.name) }
                .map { MobileCloudSidebar.File(path: $0.record.path, hash: $0.record.hash, data: $0.data) }
        }

        func save(_ file: MobileCloudSidebar.File) async throws {
            let record = CloudSyncRecord(kind: .file, path: file.path, hash: file.hash, hashing: SidebarBundle.hash)
            let tags = try await transport.fetchChanges(since: nil).tags.filter { $0.key == record.name }
            _ = try await transport.save([CloudSyncPayload(record: record, data: file.data)], tags: tags, delete: [], atomically: true)
        }
    }

    // promise: #2814
    /// A Mac with iCloud Drive off syncs only through the zone, which the iPhone never read: its Spaces sheet stayed on
    /// Connecting. The phone now reads the Mac's sidebar there, sends its pins as a record of its own, and the Mac carries
    /// them out once and says so in its next bundle. The Mac's uploads leave the phone's record alone.
    private static func theIPhoneAndAMacWithICloudDriveOffMeetInTheZone(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let folder = data.appendingPathComponent("phone-2814/Cra", isDirectory: true)
        let phone = SidebarBundle(folder: folder, zone: PhoneZone(transport: InMemoryCloudSyncTransport(server: server)))
        var look = await phone.refresh()
        expect(look == .nothing && !phone.isThere, "before a Mac syncs the phone finds nothing: \(look)")

        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let mac = Mac("Managed", server: server, data: data, drive: false, push: false,
                      clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_300_000)))
        _ = mac.store.createSpace(title: "Work Space", emoji: "🗂️")
        await mac.sync.refreshCloudAccount()
        _ = mac.sync.enableICloud()
        await mac.settle()
        look = await phone.refresh()
        expect(look == .changed && sidebarHolds("Work Space", in: folder), "the phone has the Mac's Spaces from the zone: \(look)")
        look = await phone.refresh()
        expect(look == .same, "and a second look changes nothing: \(look)")
        guard let space = mac.store.orderedSpaces.first(where: { $0.title == "Work Space" }) else { return expect(false, "the Mac's Space") }

        // The phone pins a page, beside the bundle it keeps.
        let request = PhonePins.Request.pin(url: "https://phone.example/zone", title: "From the phone", spaceID: space.id, at: mac.clock.now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let name = PhonePins.fileName(device: "phone-2814")
        try? encoder.encode(PhonePins(requests: [request])).write(to: folder.appendingPathComponent(name))
        await phone.sendPins(name)
        let requests = server.requests
        await phone.sendPins(name)
        expect(server.requests == requests, "pins the zone has aren't sent again")
        mac.clock.advance(by: SettingsSyncService.pollInterval)
        await mac.settle()
        let pinned = mac.store.document.items.filter { $0.id == request.id }
        expect(pinned.count == 1 && pinned.first?.parentID == space.pinnedContainerID, "the Mac pins the phone's page, with nothing but the zone")

        mac.clock.advance(by: SettingsSyncService.pollInterval)
        await mac.settle()
        look = await phone.refresh()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.manifestName)))
            .flatMap { try? decoder.decode(SyncManifest.self, from: $0) }
        expect(look == .changed && manifest?.phonePinsHandled[request.id] != nil, "the phone reads that its pin was carried out")
        expect(server.paths.values.contains(name), "the Mac's uploads leave the phone's record in the zone")
        expect(mac.store.document.items.filter { $0.id == request.id }.count == 1, "the pin is carried out once")

        // iCloud can't be reached: what the phone kept stays. Cra's data deleted in iCloud: it goes.
        server.nextError = .notAvailable
        look = await phone.refresh()
        expect(look == .failed && phone.isThere, "offline the phone keeps what it has: \(look)")
        mac.sync.disable()
        server.deleteZone()
        look = await phone.refresh()
        expect(look == .changed && !phone.isThere, "with the zone gone so are the Mac's Spaces: \(look)")
    }

    private static func zoneHolds(_ text: String, _ server: InMemoryCloudSyncTransport.Server) -> Bool {
        server.data(path: SettingsSync.sidebarName).map { String(decoding: $0, as: UTF8.self).contains(text) } == true
    }

    // promise: #1670
    /// CloudKit's requestRateLimited, serviceUnavailable and zoneBusy say how long to wait. They were taken for "not
    /// available", and the 30-second poll, pushes and writes kept sending rounds, each refused again. Now no round runs
    /// until the wait is over, and one runs then, so what changed meanwhile goes up.
    private static func aRateLimitHoldsEveryRoundUntilCloudKitsWaitIsOver(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let a = Mac("Limited", server: server, data: data, drive: false, push: true, clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_300_000)))
        _ = a.store.createSpace(title: "Limited Space", emoji: "🚦")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        expect(zoneHolds("Limited Space", server), "sync is on and the bundle is in the zone")

        server.nextError = .rateLimited(retryAfter: 120)
        _ = a.store.createSpace(title: "Waiting Space", emoji: "⏳")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        let requests = server.requests
        expect(!zoneHolds("Waiting Space", server) && a.sync.readout().contains("rate limited for 120s"),
               "CloudKit refused the round and asked for two minutes")
        a.sync.remoteNotification()
        await a.settle()
        for _ in 0..<3 {
            a.clock.advance(by: SettingsSyncService.pollInterval)
            await a.settle()
        }
        _ = a.store.createSpace(title: "Another Waiting Space", emoji: "⌛")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(server.requests == requests, "no push, poll or write sends anything to CloudKit before the wait is over")
        a.clock.advance(by: 120)
        await a.settle()
        expect(zoneHolds("Waiting Space", server) && zoneHolds("Another Waiting Space", server),
               "after it, a round sends what changed meanwhile")
        expect(a.sync.cloudPause.until == nil, "a round that went through ends the wait")
        a.sync.disable()
    }

    // promise: #1670
    /// A full iCloud (quotaExceeded), an account CloudKit doesn't take (notAuthenticated) and a rate limit stopped sync
    /// with nothing under the switch: the round's failure went only to the log, and Settings ▸ Sync said "Synced 2 hours
    /// ago". Each now says why in Settings ▸ Sync's red line (`error`), until a round goes through.
    private static func whySyncStoppedIsSaidUnderTheSwitch(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let a = Mac("Stopped", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_400_000)))
        _ = a.store.createSpace(title: "Stopped Space", emoji: "🛑")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        expect(a.sync.isEnabled && a.sync.error == nil, "sync is on, with no error")

        let cases: [(CloudSyncTransportError, String, String)] = [
            (.quotaExceeded, "Your iCloud storage is full, so Sync with iCloud can't save.", "Full Space"),
            (.notAuthenticated, "signed in to iCloud", "Unsigned Space"),
            (.rateLimited(retryAfter: 60), "tries again", "Busy Space"),
        ]
        for (failure, words, title) in cases {
            server.nextError = failure
            _ = a.store.createSpace(title: title, emoji: "📦")
            a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
            await a.settle()
            expect(a.sync.error?.contains(words) == true, "\(failure): the line under the switch says why sync stopped")
            expect(a.sync.error == failure.failure.line, "\(failure): in CloudSyncFailure's words")
            if case .rateLimited = failure {
                _ = a.store.createSpace(title: "\(title) 2", emoji: "📦")
                a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
                await a.settle()
                expect(a.sync.error == failure.failure.line, "a bundle written while rounds wait doesn't take the line away")
                a.clock.advance(by: 60)
            } else {
                a.clock.advance(by: SettingsSyncService.pollInterval)
            }
            await a.settle()
            expect(a.sync.error == nil && zoneHolds(title, server), "\(failure): the next round that goes through takes the line away")
        }

        // A blip says nothing, and leaves no line.
        server.nextError = .notAvailable
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(a.sync.error == nil, "the network coming and going is no red line")
        a.sync.disable()
    }

    /// The zone in memory, with an account check that doesn't answer until the test says so, as
    /// `CKContainer.accountStatus()` can hang.
    private final class SilentAccountTransport: CloudSyncTransport {
        let memory: InMemoryCloudSyncTransport
        private(set) var asked = 0
        private var waiting: [CheckedContinuation<CloudSyncAvailability.Account, Never>] = []
        private var answer: CloudSyncAvailability.Account?

        init(server: InMemoryCloudSyncTransport.Server) { memory = InMemoryCloudSyncTransport(server: server) }

        @MainActor func answers(_ account: CloudSyncAvailability.Account) {
            answer = account
            waiting.forEach { $0.resume(returning: account) }
            waiting = []
        }

        @MainActor func account() async -> CloudSyncAvailability.Account {
            asked += 1
            if let answer { return answer }
            return await withCheckedContinuation { waiting.append($0) }
        }

        func fetchChanges(since token: Data?) async throws -> CloudSyncChanges { try await memory.fetchChanges(since: token) }
        func save(_ records: [CloudSyncPayload], tags: [String: String], delete: [String], atomically: Bool) async throws -> [String: String] {
            try await memory.save(records, tags: tags, delete: delete, atomically: atomically)
        }
        func subscribe() async throws { try await memory.subscribe() }
        var zone: CloudSyncZone { memory.zone }
        func deleteZone() async throws { try await memory.deleteZone() }
        var accountChanged: Notification.Name? { nil }
    }

    /// Lets the main actor's tasks run until `done` says so (or a thousand turns pass).
    private static func turns(until done: () -> Bool) async {
        for _ in 0..<1000 where !done() { await Task.yield() }
    }

    // promise: #1670
    /// `CKContainer.accountStatus()` can hang. Cra waited on it for ever: the switch stayed as it was, with no line and no
    /// sync, until the account changed. Now no answer within 10 s counts as "couldn't say": the line says so, and the
    /// next poll asks again (waiting on the same check, not piling up new ones). Once iCloud answers, sync runs.
    private static func anAccountCheckThatNeverAnswersGivesUpAndAsksAgain(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let transport = SilentAccountTransport(server: server)
        let a = Mac("Silent", server: server, data: data, drive: false, push: false,
                    clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_500_000)), transport: transport)
        _ = a.store.createSpace(title: "Silent Space", emoji: "🤫")
        var refreshed = false
        Task { @MainActor in
            await a.sync.refreshCloudAccount()
            refreshed = true
        }
        await turns { transport.asked > 0 }
        expect(transport.asked == 1 && !refreshed, "CloudKit is asked about the account, and doesn't answer")
        a.clock.advance(by: CloudSyncAvailability.Account.deadline - 1)
        await turns { refreshed }
        expect(!refreshed, "Cra waits for it for 10 s")
        a.clock.advance(by: 1)
        await turns { refreshed }
        expect(refreshed, "then gives up on it")
        expect(a.sync.cloudAvailability == .unavailable("iCloud can't be reached right now. Cra tries again by itself.")
               && !a.sync.iCloudAvailable, "as an account CloudKit couldn't say anything about, with the line that says so")

        // The next poll asks again: the check still out is waited on, not asked a second time.
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await turns { false }
        a.clock.advance(by: CloudSyncAvailability.Account.deadline)
        await turns { false }
        expect(transport.asked == 1, "a check still out isn't asked again on top of itself")
        expect(a.sync.cloudAvailability == .unavailable("iCloud can't be reached right now. Cra tries again by itself."),
               "and still no answer")

        // iCloud answers: the next poll's check turns the switch on, and sync runs.
        transport.answers(.available)
        await turns { false }
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await turns { a.sync.cloudAvailability == .cloudKit }
        expect(a.sync.cloudAvailability == .cloudKit && a.sync.iCloudAvailable, "once CloudKit answers, the switch can turn on")
        expect(a.sync.enableICloud() == .downloading, "and does")
        await a.settle()
        expect(zoneHolds("Silent Space", server), "the bundle goes up")
        a.clock.advance(by: SettingsSyncService.pollInterval * 3)
        await turns { false }
        expect(transport.asked == 2, "the poll's check was a new one, and with the account there nothing asks again by itself")
        a.sync.disable()
    }

    // promise: #1670
    /// With CloudKit, Settings ▸ Sync said "Synced" the moment the service wrote its bundle into the mirror, a folder on
    /// this Mac, whether or not it ever reached iCloud. "Synced" is now the end of a round that left nothing to send, and
    /// until then the line says "Sending to iCloud…".
    private static func syncedMeansEveryChangeIsInICloud(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let a = Mac("Honest", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_600_000)))
        _ = a.store.createSpace(title: "Honest Space", emoji: "🧾")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        expect(a.sync.lastSync == nil, "turning on: not synced yet")
        await a.settle()
        expect(a.sync.lastSync == a.clock.now && a.sync.cloudProgress == .upToDate && zoneHolds("Honest Space", server),
               "synced once the first bundle is in iCloud")
        a.clock.advance(by: 60)
        await a.settle()
        let first = a.sync.lastSync
        expect(first == a.clock.now, "a round that finds this Mac and iCloud in step is a sync too")

        // A change, written into the mirror, and a round that can't reach iCloud.
        server.nextError = .notAvailable
        _ = a.store.createSpace(title: "Unsent Space", emoji: "📮")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(!zoneHolds("Unsent Space", server), "the change didn't reach iCloud")
        expect(a.sync.lastSync == first, "so the line doesn't say it synced when the mirror was written")
        expect(a.sync.cloudProgress == .sending && a.sync.cloudProgress?.line == "Sending to iCloud…", "it says it's on the way")

        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(zoneHolds("Unsent Space", server) && a.sync.cloudProgress == .upToDate, "the next round sends it")
        expect(a.sync.lastSync == a.clock.now, "and synced is when it reached iCloud")

        // A relaunch keeps when it last synced with iCloud, not when the mirror was last written.
        a.store.flushSaves()
        let again = SettingsSyncService(store: a.store, clock: a.clock, device: "Honest", deviceID: "honest",
                                        easels: data.appendingPathComponent("Honest/Easels", isDirectory: true))
        again.useCloudKit(CloudSyncMirror(folder: data.appendingPathComponent("Honest/\(CloudSync.mirrorFolderName)", isDirectory: true),
                                          transport: InMemoryCloudSyncTransport(server: server)))
        expect(again.lastSync == a.sync.lastSync && again.cloudProgress == .upToDate, "after a relaunch too")
        a.sync.disable()
    }

    // promise: #1670
    /// Settings ▸ Sync ▸ Details…, with CloudKit: the last attempt and success, what the last round did, records sent,
    /// received and waiting, the last error in plain words, the account and push, the same in `cra://debug?sync=`; Copy
    /// Report holds no file's contents and no path on this Mac; Fetch Everything Again reads the whole zone again.
    private static func theDetailsSheetSaysWhatTheRoundsDid(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let a = Mac("Detailed", server: server, data: data, drive: false, push: true, clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_700_000)))
        _ = a.store.createSpace(title: "Detailed Space", emoji: "🔎")
        await a.sync.refreshCloudAccount()
        expect(a.sync.cloudDetails.account == .available && a.sync.cloudDetails.push && a.sync.cloudDetails.lastAttempt == nil,
               "before a round: the account and push, no attempt yet")
        _ = a.sync.enableICloud()
        await a.settle()
        var d = a.sync.cloudDetails
        expect(d.lastRound == .uploaded && d.sent == server.paths.count && d.sent >= 4 && d.waiting == 0 && d.lastFailure == nil,
               "the first round sent every record of the bundle, and nothing waits")
        expect(d.lastAttempt == a.clock.now && d.lastSuccess == a.clock.now, "attempted and went through now")
        expect(a.sync.readout().contains("lastRound=uploaded sent=\(d.sent) received=0 waiting=0 lastError=- account=available push=true"),
               "cra://debug?sync= reports the same")

        // A change that can't go up: it waits, and the last error says why.
        let success = a.clock.now
        a.clock.advance(by: 5)
        server.nextError = .quotaExceeded
        _ = a.store.createSpace(title: "Waiting Detail Space", emoji: "⏱️")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        d = a.sync.cloudDetails
        expect(d.lastRound == .failed && d.lastFailure == .storageFull && d.lastSuccess == success && d.lastAttempt == a.clock.now,
               "a failed round: when it was tried, when one last went through, and why it failed")
        expect(d.waiting == 2, "the changed sidebar and the manifest wait to go")
        let report = d.report(date: { "\($0.timeIntervalSince1970)" })
        expect(report.contains("Last error: Your iCloud storage is full") && report.contains("Waiting to send: 2 records"),
               "Copy Report says it in plain words")
        expect(!report.contains("/") && !report.contains("Detailed Space") && !report.contains(data.path),
               "with no file's contents and no path on this Mac")

        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        d = a.sync.cloudDetails
        expect(zoneHolds("Waiting Detail Space", server) && d.waiting == 0 && d.lastFailure == nil,
               "the next round sends the two, and the error goes: \(d)")

        // Fetch Everything Again: the next round reads the whole zone, and nothing goes up again.
        let saves = server.saves
        a.sync.fetchEverythingAgain()
        await a.settle()
        d = a.sync.cloudDetails
        expect(d.received == server.paths.count && d.lastRound == .idle && server.saves == saves,
               "every record is fetched again, and the bundle is in step without sending anything")
        expect(a.sync.lastSync == a.clock.now && a.sync.cloudProgress == .upToDate, "and it says so")
        a.sync.disable()
    }

    /// Every round, idle ones too, read and hashed the whole mirror three times, two of them on the main thread for the
    /// status line and the waiting count (CloudSyncMirror.fullReads).
    private static func aSettledRoundReadsNoneOfTheBundlesFiles(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let a = Mac("Settled", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: Date(timeIntervalSince1970: 1_800_800_000)))
        _ = a.store.createSpace(title: "Settled Space", emoji: "🪨")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        func reads() -> Int { a.sync.cloud?.fullReads ?? -1 }
        expect(zoneHolds("Settled Space", server) && reads() == 1, "turning on sends the bundle, read once: \(reads())")

        a.clock.advance(by: 60)
        await a.settle()
        expect(a.sync.cloudDetails.lastAttempt == a.clock.now && a.sync.cloudDetails.lastRound == .idle && a.sync.cloudProgress == .upToDate,
               "a round ran and found nothing to do")
        expect(reads() == 1, "without reading the bundle's files: \(reads())")

        // A change whose save fails: read once for the upload, and not again to say what waits.
        server.nextAtomicSaveError = .quotaExceeded
        _ = a.store.createSpace(title: "Refused Space", emoji: "🧱")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(a.sync.cloudDetails.lastRound == .failed && a.sync.cloudDetails.waiting == 2 && a.sync.cloudProgress == .sending,
               "the changed sidebar and the manifest wait to go")
        expect(reads() == 2, "one read for the failed round: \(reads())")

        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(zoneHolds("Refused Space", server) && a.sync.cloudDetails.waiting == 0, "the next round sends them")
        expect(reads() == 3, "read once more: \(reads())")
        a.sync.disable()
    }

    /// The zone in memory, with a fetch the test can hold: a round waits inside it until `release()`.
    private final class HeldFetchTransport: CloudSyncTransport {
        let memory: InMemoryCloudSyncTransport
        var holds = false
        private var waiting: CheckedContinuation<Void, Never>?
        private(set) var held = false

        init(server: InMemoryCloudSyncTransport.Server) { memory = InMemoryCloudSyncTransport(server: server) }

        @MainActor func release() {
            holds = false
            waiting?.resume()
            waiting = nil
        }

        @MainActor func fetchChanges(since token: Data?) async throws -> CloudSyncChanges {
            if holds {
                held = true
                await withCheckedContinuation { waiting = $0 }
            }
            return try await memory.fetchChanges(since: token)
        }
        func save(_ records: [CloudSyncPayload], tags: [String: String], delete: [String], atomically: Bool) async throws -> [String: String] {
            try await memory.save(records, tags: tags, delete: delete, atomically: atomically)
        }
        func account() async -> CloudSyncAvailability.Account { await memory.account() }
        func subscribe() async throws { try await memory.subscribe() }
        var zone: CloudSyncZone { memory.zone }
        func deleteZone() async throws { try await memory.deleteZone() }
        var accountChanged: Notification.Name? { nil }
    }

    private static func savedSyncState() -> SyncState? {
        (try? Data(contentsOf: AppPaths.file("sync.json"))).flatMap {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            return try? d.decode(SyncState.self, from: $0)
        }
    }

    // promise: #1670
    /// GitHub #1670: CloudKit sync ships behind Settings ▸ Sync ▸ Sync through CloudKit, per Mac and off by default, and
    /// flipping it while "Sync with iCloud" runs takes effect at once. On: the Mac moves from the Documents container to
    /// the zone as turning sync on through CloudKit does, a round first and the question about another Mac's bundle
    /// there. Off, with iCloud Drive on: back to the Documents container, where it kept its copy, with no question, and
    /// nothing more goes to the zone. A round that was running when it went off does nothing when it ends.
    private static func theCloudKitSwitchMovesSyncAndBackWithICloudDriveOn(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_600_000)
        let container = data.appendingPathComponent("container-switch", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        try? FileManager.default.removeItem(at: AppPaths.file("sync.json"))

        // A Mac already on CloudKit, with iCloud Drive off: its bundle is in the zone, not in the Documents container.
        let cloudMac = Mac("Cloud Mac", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        _ = cloudMac.store.createSpace(title: "Cloud Space", emoji: "☁️")
        await cloudMac.sync.refreshCloudAccount()
        _ = cloudMac.sync.enableICloud()
        await cloudMac.settle()
        expect(zoneHolds("Cloud Space", server), "the CloudKit Mac's bundle is in the zone")
        cloudMac.store.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))

        // This Mac, iCloud Drive on, a build signed for CloudKit with the switch off: the Documents container, as before.
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let held = HeldFetchTransport(server: server)
        let a = Mac("Switch Desk", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start), transport: held, offered: true)
        _ = a.store.createSpace(title: "Desk Space", emoji: "🗄️")
        a.sync.start()
        expect(!a.sync.cloudKitSwitch.usesCloudKit && a.sync.cloudKitSwitch.canChange && a.sync.cloud == nil && a.mirrorsMade == 0,
               "off by default: no CloudKit, nothing made for it")
        expect(a.sync.readout().contains(" cloudKitSwitch=off signedForCloudKit=true throughCloudKit=false"), "the readout says so")
        expect(a.sync.enableICloud() == .synced && sidebarHolds("Desk Space", in: documents), "Sync with iCloud runs on the Documents container")
        let zoneSaves = server.saves

        // On: a round first, then the question about the zone's bundle, as when Sync with iCloud is turned on.
        await a.sync.setThroughCloudKit(true)?.value
        expect(a.sync.cloud != nil && a.mirrorsMade == 1 && a.sync.cloudAvailability == .cloudKit, "turned on, this Mac syncs through CloudKit at once")
        a.sync.flushSaves()
        expect(savedSyncState()?.cloudKit == true && savedSyncState()?.location == .iCloud, "the switch is saved in sync.json")
        expect(a.sync.awaitingDownload && a.sync.pendingChoice == nil, "nothing is asked before the zone was fetched")
        await a.settle()
        expect(a.sync.pendingChoice?.device == "Cloud Mac", "the CloudKit Mac's bundle in the zone is asked about")
        expect(server.saves == zoneSaves, "and nothing of this Mac's went up before the answer")
        a.sync.useRemote()
        await a.settle()
        expect(a.store.orderedSpaces.map(\.title).contains("Cloud Space"), "Use That Sidebar takes the zone's spaces")
        _ = a.store.createSpace(title: "Both Space", emoji: "🤝")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        expect(zoneHolds("Both Space", server) && sidebarHolds("Both Space", in: documents),
               "a change goes up to the zone, and the copy in the Documents container keeps step (iCloud Drive on)")

        // A round is inside its fetch when the switch goes off: when it ends, it changes nothing.
        held.holds = true
        a.clock.advance(by: SettingsSyncService.pollInterval)
        guard !a.rounds.isEmpty else { return expect(false, "the poll asks for a round") }
        let round = a.rounds.removeFirst()
        let running = Task { @MainActor in await round() }
        await turns { held.held }
        expect(held.held, "a round waits inside its fetch")

        // Off, iCloud Drive on: back on the Documents container, no question.
        a.sync.setThroughCloudKit(false)
        expect(a.sync.cloud == nil && a.sync.cloudAvailability == nil && !a.sync.cloudKitSwitch.usesCloudKit, "turned off, CloudKit is gone at once")
        expect(a.sync.location == .iCloud && a.sync.isEnabled && a.sync.pendingChoice == nil && a.sync.error == nil,
               "Sync with iCloud stays on, through the Documents container, and nothing is asked: the copy there is this Mac's")
        expect(a.sync.folder?.standardizedFileURL == documents.standardizedFileURL, "its folder is the Documents container's again")
        a.sync.flushSaves()
        expect(savedSyncState()?.cloudKit == nil, "off is saved as no key")
        let saves = server.saves
        held.release()
        await running.value
        await a.settle()
        expect(a.sync.cloud == nil && a.sync.folder?.standardizedFileURL == documents.standardizedFileURL && a.sync.isEnabled,
               "the round that was running didn't turn CloudKit back on")
        expect(a.sync.cloudProgress == nil && a.sync.cloudDetails.lastSuccess == nil,
               "nor left its progress for the status line, which is the Documents container's again")
        _ = a.store.createSpace(title: "Documents Again Space", emoji: "📁")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(sidebarHolds("Documents Again Space", in: documents), "a change goes into the Documents container")
        expect(server.saves == saves && !zoneHolds("Documents Again Space", server) && a.rounds.isEmpty,
               "and nothing goes to the zone any more")

        a.sync.disable()
        cloudMac.sync.disable()
        try? FileManager.default.removeItem(at: AppPaths.file("sync.json"))
    }

    // promise: #1670
    /// GitHub #1670: on a Mac with iCloud Drive off, Sync with iCloud can't turn on through the Documents container; with
    /// Sync through CloudKit on it can. Turned off again there, sync has nowhere to go: it goes off, and the switch's line
    /// says why. The switch is kept across a relaunch, and a build not signed for CloudKit makes no mirror whatever sync.json
    /// says, and can't flip it.
    private static func theCloudKitSwitchOffWithICloudDriveOffTurnsSyncOff(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_700_000)
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        try? FileManager.default.removeItem(at: AppPaths.file("sync.json"))

        let a = Mac("Switch Managed", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start), offered: true)
        _ = a.store.createSpace(title: "Managed Space", emoji: "🏛️")
        a.sync.start()
        expect(!a.sync.iCloudAvailable && a.sync.cloud == nil, "iCloud Drive off, the switch off: Sync with iCloud can't turn on")
        expect(a.sync.cloudKitSwitch.unavailableLine(hasIdentity: false).contains("Sync through CloudKit"), "and its line points at the switch")
        guard case .failed = a.sync.enableICloud() else { return expect(false, "Sync with iCloud fails on the Documents container") }

        await a.sync.setThroughCloudKit(true)?.value
        expect(a.sync.iCloudAvailable && a.sync.cloudAvailability == .cloudKit && a.sync.location == nil,
               "with the switch on, Sync with iCloud can turn on; it isn't turned on by itself")
        expect(a.sync.enableICloud() == .downloading, "turning it on fetches the zone first")
        await a.settle()
        expect(a.sync.isEnabled && zoneHolds("Managed Space", server), "the bundle is in the zone with iCloud Drive off")

        // A relaunch keeps the switch: the next copy is on CloudKit from the start.
        a.sync.flushSaves()
        a.store.flushSaves()
        let clock = ManualScheduler(now: start)
        let relaunched = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Switch Managed", deviceID: "switch managed",
                                             easels: data.appendingPathComponent("Switch Managed/Easels", isDirectory: true))
        relaunched.hasDriveIdentity = { false }
        relaunched.startCloudRound = { _ in }
        var made = 0
        relaunched.offerCloudKit(signed: true, environment: [:]) {
            made += 1
            return CloudSyncMirror(folder: data.appendingPathComponent("Switch Managed relaunched/CloudSync", isDirectory: true),
                                   transport: InMemoryCloudSyncTransport(server: server))
        }
        relaunched.start()
        expect(made == 1 && relaunched.cloud != nil && relaunched.cloudKitSwitch.usesCloudKit, "after a relaunch, CloudKit is on from the start")

        // A build not signed for CloudKit, the same sync.json: no mirror, no CKContainer, and the switch can't be flipped.
        let unsigned = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Switch Managed", deviceID: "switch managed",
                                           easels: data.appendingPathComponent("Switch Managed/Easels", isDirectory: true))
        unsigned.hasDriveIdentity = { false }
        var unsignedMade = 0
        unsigned.offerCloudKit(signed: false, environment: [:]) {
            unsignedMade += 1
            return nil
        }
        unsigned.start()
        expect(unsignedMade == 0 && unsigned.cloud == nil && !unsigned.cloudKitSwitch.usesCloudKit && !unsigned.iCloudAvailable,
               "unsigned: the saved switch makes nothing, and sync can't run")
        expect(unsigned.cloudKitSwitch.note == CloudKitSwitch.unsignedLine && unsigned.setThroughCloudKit(false) == nil && unsigned.cloudKitSwitch.setting,
               "the switch says why, and flipping it changes nothing")
        expect(unsigned.readout().contains(" cloudKitSwitch=on signedForCloudKit=false throughCloudKit=false"), "the readout says so")

        // Off, iCloud Drive off: sync goes off, and the line says why and points at the switch again.
        a.sync.setThroughCloudKit(false)
        expect(a.sync.cloud == nil && a.sync.location == nil && !a.sync.iCloudAvailable && a.sync.error == nil,
               "nowhere to go: Sync with iCloud goes off")
        expect(a.sync.cloudKitSwitch.unavailableLine(hasIdentity: false).contains("Sync through CloudKit"), "its line points at the switch")
        let saves = server.saves
        _ = a.store.createSpace(title: "Off Space", emoji: "🚫")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        a.clock.advance(by: SettingsSyncService.pollInterval)
        await a.settle()
        expect(server.saves == saves && a.rounds.isEmpty, "nothing more goes to the zone")
        a.sync.flushSaves()
        expect(savedSyncState().map { $0.cloudKit == nil && $0.location == nil } == true, "sync.json: off, and the switch off")
        try? FileManager.default.removeItem(at: AppPaths.file("sync.json"))
    }

    private static func aDownloadIsAppliedWhenArchiveSyncFails(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_800_000)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("ArchiveFailA", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Base Space", emoji: "🏠")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        a.sync.flushSaves()
        fresh()
        let b = Mac("ArchiveFailB", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        let before = b.sync.lastSync

        // A new bundle on Mac A, and an unsent Archive entry on Mac B so syncArchive calls sendArchive.
        _ = a.store.createSpace(title: "Zone Space", emoji: "☁️")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        let archived = b.store.createTab(url: "https://example.com/archive-fail", title: "Archived Fail", select: false).id
        b.store.archiveTabs([archived], reason: .manual)
        b.clock.advance(by: 1)
        server.nextAtomicSaveError = .quotaExceeded

        await b.sync.cloudRound()
        expect(b.sync.cloudDetails.lastRound == .failed && b.sync.cloudDetails.lastFailure == .storageFull,
               "syncArchive failed with quotaExceeded: \(b.sync.cloudDetails)")
        expect(b.sync.lastSync == before, "a failed round does not bump lastSync")
        expect(b.store.orderedSpaces.map(\.title).contains("Zone Space"),
               "the downloaded bundle is still applied immediately when syncArchive throws")

        b.sync.disable()
        a.sync.disable()
        b.store.flushSaves()
        a.store.flushSaves()
        b.sync.flushSaves()
        a.sync.flushSaves()
    }

    private static func aDownloadSurvivesAnOlderCraBundleWhenArchiveSyncFails(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_850_000)
        let container = data.appendingPathComponent("container-archive-fail-docs", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("ArchiveDocsA", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Base Docs Space", emoji: "🏠")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        a.sync.flushSaves()
        fresh()
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let b = Mac("ArchiveDocsB", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        let before = b.sync.lastSync

        // An older Cra writes its bundle into the Documents container while Mac A pushes a newer bundle to the zone.
        b.store.flushSaves()
        b.sync.flushSaves()
        fresh()
        let oldClock = ManualScheduler(now: start.addingTimeInterval(1))
        let oldStore = SidebarStore(clock: oldClock)
        let old = SettingsSyncService(store: oldStore, clock: oldClock, device: "Old Mac Docs", deviceID: "oldmacdocs",
                                      easels: data.appendingPathComponent("Old Mac Docs/Easels", isDirectory: true))
        guard case .bundleFound = old.enableICloud() else { return expect(false, "the older Cra is asked about the copied bundle") }
        old.useRemote()
        _ = oldStore.createSpace(title: "Old Cra Space", emoji: "🖥️")
        oldClock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(sidebarHolds("Old Cra Space", in: documents), "the older Cra wrote its bundle into Documents")

        _ = a.store.createSpace(title: "Zone Docs Space", emoji: "☁️")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        let archived = b.store.createTab(url: "https://example.com/archive-docs", title: "Archived Docs", select: false).id
        b.store.archiveTabs([archived], reason: .manual)
        b.clock.advance(by: 1)
        server.nextAtomicSaveError = .quotaExceeded

        await b.sync.cloudRound()
        expect(b.sync.cloudDetails.lastRound == .failed && b.sync.cloudDetails.lastFailure == .storageFull,
               "syncArchive failed with quotaExceeded: \(b.sync.cloudDetails)")
        expect(b.sync.lastSync == before, "a failed round does not bump lastSync")
        expect(b.store.orderedSpaces.map(\.title).contains("Zone Docs Space"),
               "the downloaded bundle was applied instead of being clobbered by the older Cra's bundle")
        expect(sidebarHolds("Old Cra Space", in: documents) && !sidebarHolds("Zone Docs Space", in: documents),
               "Documents was left untouched while the mirror download was unlooked")

        // Next round takes the older Cra's bundle, merges it with Zone Docs Space, and uploads both to the zone.
        b.clock.advance(by: SettingsSyncService.pollInterval)
        await b.settle()
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        expect(zoneHolds("Zone Docs Space", server) && zoneHolds("Old Cra Space", server),
               "after recovery the zone keeps both the downloaded bundle and the older Cra's bundle")

        old.disable()
        b.sync.disable()
        a.sync.disable()
        oldStore.flushSaves()
        b.store.flushSaves()
        a.store.flushSaves()
        old.flushSaves()
        b.sync.flushSaves()
        a.sync.flushSaves()
    }

    private static func aDownloadIsAppliedWhenArchiveSyncIsRateLimited(_ data: URL) async {
        let server = InMemoryCloudSyncTransport.Server()
        let start = Date(timeIntervalSince1970: 1_800_900_000)
        let container = data.appendingPathComponent("container-archive-rate", isDirectory: true)
        let documents = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        func fresh() {
            for name in ["sidebar.json", "archive.json", "sync.json", "sync-history.json"] { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        fresh()
        let a = Mac("ArchiveRateA", server: server, data: data, drive: false, push: false, clock: ManualScheduler(now: start))
        _ = a.store.createSpace(title: "Base Rate Space", emoji: "🏠")
        await a.sync.refreshCloudAccount()
        _ = a.sync.enableICloud()
        await a.settle()
        a.store.flushSaves()
        a.sync.flushSaves()
        fresh()
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        let b = Mac("ArchiveRateB", server: server, data: data, drive: true, push: false, clock: ManualScheduler(now: start))
        await b.sync.refreshCloudAccount()
        _ = b.sync.enableICloud()
        await b.settle()
        b.sync.useRemote()
        await b.settle()
        let before = b.sync.lastSync

        // An older Cra writes into Documents while Mac A pushes a newer bundle to the zone.
        b.store.flushSaves()
        b.sync.flushSaves()
        fresh()
        let oldClock = ManualScheduler(now: start.addingTimeInterval(1))
        let oldStore = SidebarStore(clock: oldClock)
        let old = SettingsSyncService(store: oldStore, clock: oldClock, device: "Old Mac Rate", deviceID: "oldmacrate",
                                      easels: data.appendingPathComponent("Old Mac Rate/Easels", isDirectory: true))
        guard case .bundleFound = old.enableICloud() else { return expect(false, "the older Cra is asked about the copied bundle") }
        old.useRemote()
        _ = oldStore.createSpace(title: "Old Rate Space", emoji: "🖥️")
        oldClock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(sidebarHolds("Old Rate Space", in: documents), "the older Cra wrote its bundle into Documents")

        _ = a.store.createSpace(title: "Zone Rate Space", emoji: "🚦")
        a.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await a.settle()
        let archived = b.store.createTab(url: "https://example.com/archive-rate", title: "Archived Rate", select: false).id
        b.store.archiveTabs([archived], reason: .manual)
        b.clock.advance(by: 1)
        server.nextAtomicSaveError = .rateLimited(retryAfter: 60)

        await b.sync.cloudRound()
        expect(b.sync.cloudDetails.lastRound == .rateLimited && b.sync.cloudPause.until != nil,
               "syncArchive hit rateLimited and paused rounds: \(b.sync.cloudDetails)")
        expect(b.sync.lastSync == before, "a rate-limited round does not bump lastSync")
        expect(b.store.orderedSpaces.map(\.title).contains("Zone Rate Space"),
               "the downloaded bundle is applied immediately even before the rate-limit wait expires")
        expect(sidebarHolds("Old Rate Space", in: documents), "Documents keeps the older Cra's bundle during the wait")

        // After the 60s wait, the recovery round merges Documents with Zone Rate Space without clobbering it.
        b.clock.advance(by: 60)
        await b.settle()
        b.clock.advance(by: SettingsSync.writeSoonDelay + 1)
        await b.settle()
        expect(zoneHolds("Zone Rate Space", server) && zoneHolds("Old Rate Space", server),
               "after the rate-limit wait the zone keeps both the downloaded bundle and the older Cra's bundle")

        old.disable()
        b.sync.disable()
        a.sync.disable()
        oldStore.flushSaves()
        b.store.flushSaves()
        a.store.flushSaves()
        old.flushSaves()
        b.sync.flushSaves()
        a.sync.flushSaves()
    }
}
