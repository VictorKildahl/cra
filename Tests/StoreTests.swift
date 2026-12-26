import AppKit
import Compression
import CryptoKit
import Foundation
import Observation
import SQLite3

/// The production store and the Arc importer, booted through AppComposition with a manual
/// clock and a throwaway data folder: timed work (auto-archive, tab sleep cadence) and the
/// import run in milliseconds, against a made-up Arc profile (Tests/Fixtures/Arc).
@main
enum StoreTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-store-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        // Before AppPaths and ArcImporter read them: they are fixed for the process.
        setenv("CRA_DATA_DIR", data.path, 1)
        setenv("CRA_ARC_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc").path, 1)
        setenv("CRA_DIA_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Dia").path, 1)
        setenv("CRA_ARDIA_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Ardia").path, 1)
        setenv("CRA_YAB_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Yab").path, 1)
        setenv("CRA_PHI_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Phi").path, 1)
        setenv("CRA_CREST_DIR", URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Crest").path, 1)

        // scripts/test-store.sh runs the tests in `apart` in processes of their own, beside the rest.
        let arguments = CommandLine.arguments
        if arguments.contains("--parts") { return print(apart.map(\.name).joined(separator: "\n")) }
        if let i = arguments.firstIndex(of: "--part") {
            guard i + 1 < arguments.count, let part = apart.first(where: { $0.name == arguments[i + 1] }) else {
                FileHandle.standardError.write(Data("FAIL: --part names none of \(apart.map(\.name))\n".utf8))
                exit(2)
            }
            part.run()
            return print("Store, \(part.name): \(checks) checks passed")
        }

        // Every n-th test from the k-th with --rest k/n: scripts/test-store.sh runs the rest as n processes at once,
        // beside the parts in `apart` (each test sets up its own store and clock; one process ran them all in ~10 s).
        let rest: [@MainActor () throws -> Void] = [
            { pinnedClicksOpenFreshTodayTabs() },
            { pinnedFoldersOpenSavedPagesInOrder() },
            { pinnedCopiesKeepTheWindowAndContainer() },
            { reuseTabsWithinTheirSpaceAndContainer() },
            { try arcImport() },
            { try arcImportBringsArcsSwitches() },
            { try arcSwitchesNeedTheSettingsTick() },
            { try arcKeepsAnyAddress() },
            { try importedTabsKeepTheirOwnIcons() },
            { try arcIconsBeyondTheSidebarCache() },
            { try diaImport() },
            { try diaIconsFromItsDatabase() },
            { try diaProfiles() },
            { try importBringsTypedAddresses() },
            { try zenAndFirefoxBringTypedAddresses() },
            { try importHandsTheWholeHistoryToTheEngine() },
            { try theWholeHistoryIsCopiedBeforeTheEngineTakesIt() },
            { try arcImportBringsCommandBarPicks() },
            { repeatedCommandBarPickSkipsSave() },
            { deletingASuggestionWritesOffTheMainThread() },
            { try secondArcImportAddsNoPicks() },
            { try arcImportWithoutRankingFile() },
            { try ardiaImport() },
            { try phiImport() },
            { try phiImporterGuardsFolderCycles() },
            { try crestImport() },
            { try arcImportReport() },
            { try arcSpacesOnOneProfileCountTheirFavoritesOnce() },
            { try arcArchiveBeyondTheArchiveLimitIsListed() },
            { try arcTabThatIsNoLiveItemIsListed() },
            { try diaImportReport() },
            { try ardiaImportReport() },
            { try yabImportReport() },
            { try yabFavoritesCountAsYabHoldsThem() },
            { try yabSharedSpacesReadTheSharedHistory() },
            { yabOwnHistoryIsCopiedForTheEngine() },
            { try arcCraAddressesAreListed() },
            { diaSidebarCraAddressesAreListed() },
            { try diaLegacyLeftOutAreListed() },
            { chromiumImportReport() },
            { firefoxImportReport() },
            { zenImportReport() },
            { zenWorkspacesComeAsTheirOwnSpaces() },
            { try safariImportReport() },
            { try yabImport() },
            { try yabOwnIcons() },
            { pinPickerReadsTheImportsIconStores() },
            { iconFilesAreDecodedSmall() },
            { faviconDatabaseLookup() },
            { try chromiumAndFirefoxPlansBringIcons() },
            { plansReadOffTheMainThread() },
            { planLoaderReadsOffMainAndKeepsTheLastPick() },
            { try yabKeepsAnyAddress() },
            { chromiumProfile() },
            { try firefoxImport() },
            { try zenImport() },
            { try zenImporterBreaksSplitFolderCycles() },
            { try safariImport() },
            { try bookmarksFileImport() },
            { bookmarksFileIsAlwaysOfferedAndTakesAFile() },
            { try safariImporterUnescapesOnceAndHoistsUnclosedBar() },
            { deletedBrowserStillImports() },
            { protectedBrowserAsksForFullDiskAccess() },
            { importListReadsNothingInsideABrowsersFolder() },
            { signedInChromeProfileImports() },
            { chromiumManifestV2Import() },
            { zenFaviconSize() },
            { autoArchive() },
            { restoredWithoutSelectingOutlivesTheNextArchivePass() },
            { autoArchiveCounts() },
            { longAutoArchive() },
            { profileAutoArchive() },
            { oldTabsCard() },
            { oldTabsCardDoesNotObservePrefsWhenOff() },
            { tabSleepCadence() },
            { tabRestTimes() },
            { integrity() },
            { liveFolderExpiry() },
            { pluginFolderResults() },
            { liveRepositoryFiltering() },
            { liveRepositoryMenus() },
            { liveFolderExpiryKeepsNavigatedPages() },
            { mergedPullRequestsLeaveAnUpdatedFolder() },
            { closedPullRequestsLeaveFromTheirOwnPages() },
            { closedPullRequestsStayOutAcrossRefreshes() },
            { gitLabHiddenItems() },
            { gitLabFolderExpiryAndDeletion() },
            { gitLabMultipleServers() },
            { liveFoldersRejectStandaloneSpaces() },
            { gitLabProfileChangeClearsResults() },
            { gitLabFolderMovesRejectDuplicateServers() },
            { gitLabProfileChangeKeepsNavigatedPages() },
            { stampsUseTheClock() },
            { visitsRememberTheirProfile() },
            { deletedSpacesArchiveKeepsItsProfile() },
            { littleWindowArchiveKeepsItsProfile() },
            { reopenPassesOverALittleWindow() },
            { aLateTitleRetitlesTheVisit() },
            { historyFromBeforeProfilesTakesThemFromChromium() },
            { pagesDeletedInHistoryLeaveCrasToo() },
            { persistenceFaults() },
            { try sharedEaselNeedsItsDocument() },
            { incognitoStaysOffDisk() },
            { incognitoReopensItsClosedTabs() },
            { chromePagesLeaveIncognito() },
            { incognitoKeepsItsSpacesProfile() },
            { blankWindowKeepsItsSpacesProfile() },
            { mcpExcludesPrivateTabs() },
            { pinnedURL() },
            { tabFavicons() },
            { folderSymbols() },
            { folderSystemSymbols() },
            { moveTabToSpace() },
            { moveTabToFolder() },
            { moveFolderToSpace() },
            { dropOnTheItemsOwnSpace() },
            { folderPeek() },
            { folderPeekAfterClosing() },
            { collapsedPinnedPeek() },
            { collapsedPinnedShowsWithoutTheHeader() },
            { foldersArePerWindow() },
            { closeSuccessor() },
            { closeSuccessorWalksFurtherBack() },
            { closeInSidebarOrder() },
            { closeAboveWithNewLinksBelow() },
            { closedFolderLoadedTabsOnClose() },
            { favoritesEmptyState() },
            { sharedFavorites() },
            { movingToAnotherProfileIsAskedAbout() },
            { restoredTabGoesToTheSpaceItsRouteNames() },
            { sharedFavoritesKeepACopysIcon() },
            { selectSharedFavoriteInSpace() },
            { removedFavoriteComesBackOnUndo() },
            { deletedEmptySpaceComesBackOnUndo() },
            { undoneSpaceForgetsARemovedContainer() },
            { profileTabsSpaceBySpace() },
            { newDocumentApps() },
            { themePreview() },
            { pageThemeAndCookieCSS() },
            { try arcSpacesWithoutAThemeShareOneDefault() },
            { try arcFolderIconsImport() },
            { try arcItemListedTwice() },
            { try arcLiveFolderImportsLive() },
            { linkGroupsFormAndGo() },
            { pinnedLinkGroupsGather() },
            { aClosedTabsLinksEndItsOpenersList() },
            { pinnedLinkTabsLineUpInToday() },
            { aCommandClickGroupThatGetsAFolderStays() },
            { try arcSplitViewsImportAsSplits() },
            { try arcSpaceWithoutAnIconImportsAsADot() },
            { try arcSpaceIconTabGlyphImports() },
            { try arcStubContainerBeforeTheSpaces() },
            { littleWindowProfile() },
            { tidyTabs() },
            { tidyExistingGroupIdentity() },
            { tidyConsideredSnapshots() },
            { tidySingletonGroups() },
            { tidyTabsGroupOpensAndClosesOnCards() },
            { tidyTabsIntoAClosedGroupKeepsTheOpenTabInSight() },
            { aTabPickedWhileCardsAreOffIsInSightWhenTheyAreBack() },
            { aGroupKeepsTheColorPicked() },
            { aCustomGroupColorIsKeptAndJoinsTheRecentColors() },
            { groupsStayInTodayOnCards() },
            { aGroupSitsInsideAGroupInToday() },
            { aCommandClickGroupThatGetsAGroupStays() },
            { aGroupKeepsTheIconPicked() },
            { newGroupWithTabStaysWithOneTab() },
            { moveToGroupGoesToTheEnd() },
            { closeAndDeleteArchiveAGroupsTabs() },
            { todaysArchiveTakesTheGroupsItEmpties() },
            { clearAndArchiveTabsBelowOrAboveTakeTheGroupsTheyEmpty() },
            { commandWOnAGroupsLastTabTakesTheGroup() },
            { emptyTabGroupsPrunedByTrackedIDs() },
            { try appPathsHonorsExplicitUserDataDir() },
            { lockedSpaceHidesItsTabs() }, { aLockTakenOffOnAnotherMacTellsTheWindows() }, { lockedSpaceKeepsClosedTabsHidden() }, { lockedSpaceLocksAgain() }, { spaceLockIsKept() },
            { closeAndCommandWOnCardsReopenTheGroupWhole() },
            { aNameFromTidyGroupNamesIsNoRename() },
            { pickedTabsBecomeAGroupOnCards() },
            { newFolderMakesAnEmptyGroupInTodayOnCards() },
            { newFolderGoesToTheEndOfPinned() },
            { pinAndUnpinMoveAGroupAcrossTheLine() },
            { duplicateCopiesAGroupBelowIt() },
            { separateTabsLeaveTheTabsInTheGroupsPlace() },
            { commandZTakesBackANewGroup() },
            { pinHook() },
            { dropOnPinnedTabSplits() },
            { reopenClosedTabs() },
            { reopenClosedPinnedTabs() },
            { reopenClosedTabInThisSpaceOnly() },
            { reopenClosedTabKeepingTheSelection() },
            { reopenedUnselectedTabOutlastsTheNextArchivePass() },
            { reopenClosedTabWhereItWas() },
            { reopenClosedTabAfterTheListChanged() },
            { reopenAndUndoBringBackAClosedGroup() },
            { reopenAndUndoBringBackACommandClickGroupThatWentWithItsTab() },
            { duplicateFavoritesAndSplits() },
            { duplicateRenamedTabKeepsCustomName() },
            { tabContainersFollowTheirTabs() },
            { tabContainersShareTheirLoginsAcrossSpaces() },
            { aSpaceUsesAProfileOrContainers() },
            { aSpaceOpensNewTabsInItsDefaultContainer() },
            { deletingTheShownSpaceShowsTheOneOnItsLeft() },
            { aContainerTabMovedIntoAProfileSpaceAsks() },
            { aSplitPaneALinkOpensStaysInItsContainer() },
            { optionDragCopiesTab() },
            { windowsShareTheSidebar() },
            { clearTodayArchivesInOnePass() },
            { settingsSync() },
            { twoUsersOfOneMacSync() },
            { syncKeepsChangesHereWhenTheOtherMacWroteFromAnOlderBundle(exchanged: true) },
            { syncKeepsChangesHereWhenTheOtherMacWroteFromAnOlderBundle(exchanged: false) },
            { syncKeepsTheSelectedTodayTabInPlace() },
            { syncKeepsASplitMadeWhileTheOtherMacLooked() },
            { thinSplitsGoOnLoad() },
            { syncLeavesBlankWindowsOnTheirMac() },
            { blankWindows() },
            { blankWindowWithoutItsWindow() },
            { tornOffTabMovesToABlankWindow() },
            { draggedOutWindowShowsFavorites() },
            { tornOffTabKeepsItsProfile() },
            { archiveTabsBelow() },
            { archiveTabsAboveAndOthers() },
            { splitIconAndReset() },
            { numberedSidebarItems() },
            { collapsedShortcutTabs() },
            { clearTodayKeepsSelectedAndPlaying() },
            { clearTodayCanClearLastTabAndUndoEachPass() },
            { tabsMenuCountsStopEarly() },
            { allFoldersExpanded() },
            { dropIntoFolderGoesOnTop() },
            { dropOnCollapsedSpaceNamePins() },
            { revealInSidebar() },
            { oneWindowAtLaunch() },
            { openLinkInSplit() },
            { openLinkInSplitAddsAtTheEnd() },
            { fullSplitTakesNoMorePanes() },
            { splitCopyIsTheOneJustMade() },
            { backToReferrer() },
            { recentTabsTakeBackgroundTabs() },
            { recentTabsTakeDuplicates() },
            { recentTabsOnlyThisSession() },
            { recentTabsKeepTheLaunchTabLeftBySpace() },
            { recentTabsPerWindow() },
            { recentTabsInAllSpacesGoBack() },
            { recentCardsKeepSplitsWhole() },
            { try repairImportedCookiesMarkerSkipsSubsequentScans() },
            { try tableInserterMatchesSchemaAndFinalizesCleanly() },
            { try importedSignInBoxPasswordsKeepTheirKind() },
            { passwordFilesNameSignInBoxes() },
            { trimHistoryBatchesDownToTarget() },
            { supersededSavesReleaseTheirSnapshots() },
            { lazyJSONStoreEvaluatesOnlyWhenTimerFires() },
            { savesWithinAWindowJoinTheFirst() },
            { unchangedSavesLeaveTheFileAlone() },
            { browsingWritesHistoryOncePerWindow() },
            { closedTabsDoNotRewriteTheArchive() },
            { theArchiveLoadedBehindTheWindowKeepsBothFiles() },
            { whatLeavesTheArchiveStaysOut() },
            { aDamagedArchiveKeepsWhatWasClosedLast() },
            { archiveLoadReadsWholeFileOnce() },
            { syncLetsBrowsingSettle() },
            { saveAllWritesAllSixStoresUnconditionally() },
            { jsonStoreCompactOutputAndReplaceEISDIR() },
            { jsonStoreReplaceStoppedAfterBackupKeepsOldFile() },
            { incognitoTabUpdatesAndSwitchesSkipSaves() },
            { incognitoSpaceKeepsItsContext() },
            { newWindowsTakeTheLastSidebarChoice() },
            { rerouteTabKeepsOriginSelection() },
            { quickActionsSurviveRelaunch() },
            { dynamicQuickActionsSurviveRelaunch() },
            { try quickActionFilesStayReadableByOlderCra() },
            { tabCountAndHasTabsMatchStore() },
            { jsonStoreShortBurstCollapsesAndLongDelayKeepsEarlierDeadline() },
            { launchWithUnchangedSettingsAndWindowsSkipsWrites() },
            { selectTabDelaysSidebarAndCommandBarButKeepsWindowsShort() },
            { referencedFaviconKeysIncludesHistoryAndPinnedSavedURLOnPrune() },
            { iconsInUseWaitForHistoryAndTheArchive() },
            { deferredSecondaryLoadMergesPreHydrationMutations() },
            { deferredSecondaryLoadPreservesPreHydrationClearsAndMutations() },
            { safeStoragePrepareDefersKeychainLookup() },
            { launchAutoArchiveTabsKeptForPageHistoryPrune() },
            { anImportWaitsForTheFilesBehindTheWindow() },
            { repairOfALongList() },
            { try sidebarBackupSurvivesFreshWrites() },
            { try sidebarRecoveryChoice() },
            { try sidebarRecoveryFailures() },
            { try unreadableSidebarKeepsItsWindows() },
        ]
        var k = 1, n = 1
        if let i = arguments.firstIndex(of: "--rest") {
            let kn = i + 1 < arguments.count ? arguments[i + 1].split(separator: "/").compactMap { Int($0) } : []
            guard kn.count == 2, kn[1] >= 1, (1...kn[1]).contains(kn[0]) else {
                FileHandle.standardError.write(Data("FAIL: --rest takes k/n\n".utf8)); exit(2)
            }
            k = kn[0]; n = kn[1]
        }
        for (j, test) in rest.enumerated() where j % n == k - 1 {
            try test()
            // Each test starts from an empty data folder. A store's save lands 0.4 s after its change if the store is
            // still alive then, so on a slow runner a test that took longer left archive.json behind for the next one in
            // this process (littleWindowArchiveKeepsItsProfile then saw Arc's archived example.com/old/1, CI 7 Dec 2026).
            waitForPersistenceWrites()
            let files = (try? FileManager.default.contentsOfDirectory(at: AppPaths.supportDir, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
            for file in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                try? FileManager.default.removeItem(at: file)
            }
        }
        print("Store: \(checks) checks passed")
    }

    @MainActor
    private static func arcImport() throws {
        let plan = try ArcImporter.plan()
        expect(plan.spaces.map(\.title) == ["Home", "Work"], "both spaces come over in Arc's order")
        expect(plan.spaces.map(\.emoji) == ["🏠", "💼"], "emoji_v2 and the older numeric emoji both read")
        let home = plan.spaces[0], work = plan.spaces[1]
        expect(home.favorites.compactMap(\.url) == ["https://example.com/mail", "https://example.com/calendar"],
               "the profile's top apps become the space's favorites")
        expect(home.pinned.count == 1 && home.pinned[0].isFolder && home.pinned[0].customTitle == "Reading"
               && home.pinned[0].children.count == 2, "a pinned folder keeps its title and tabs")
        expect(home.pinned[0].children[1].customTitle == "My blog", "a renamed tab keeps its custom title")
        expect(home.today.count == 3, "Today tabs come over")
        expect(work.pinned.isEmpty && work.today.count == 1 && work.today[0].split != nil && work.today[0].children.count == 2,
               "a split view comes over as a split of its tabs (#979)")
        expect(plan.archive.map(\.pageTitle) == ["Old two", "Old one"], "archived tabs are newest first, about:blank and blob: ones left out")
        expect(plan.archive.map(\.reason) == [.manual, .auto] && plan.archive.map(\.spaceTitle) == ["Work", "Home"],
               "archive entries keep their reason and space")
        expect(plan.settings.sidebarWidth == 280, "the sidebar width comes from StorableWindows.json")

        let composition = AppComposition(clock: ManualScheduler())
        let result = composition.store.apply(plan, includeArchive: true, includeSettings: true)
        expect(result.spaces == 2 && result.archived == 2, "applying the plan adds both spaces and the archive")
        let titles = composition.store.orderedSpaces.map(\.title)
        expect(titles.contains("Home") && titles.contains("Work"), "the imported spaces are in the sidebar")
        expect(composition.store.integrityProblems().isEmpty, "the imported sidebar is sound")
        arcLinkRoutes(store: composition.store)
        arcProfiles(plan: plan, store: composition.store)
        arcSiteProfiles(plan: plan, store: composition.store)
    }

    // promise: #2420
    @MainActor
    private static func pinnedClicksOpenFreshTodayTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "Pinned copies", emoji: "", focus: true)
        let folder = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let pin = store.createTab(url: "https://example.com/saved", title: "Saved", in: space.id, parent: folder.id)
        store.updateTab(pin.id, url: "https://example.com/away")
        let before = store.item(pin.id)
        let existing = store.createTab(url: "https://example.com/saved", in: space.id)
        store.settings.openPinnedTabsInToday = false
        expect(!store.openPinnedTabInToday(pin.id, window: nil), "with the switch off a pin keeps its normal click")
        store.settings.openPinnedTabsInToday = true
        store.settings.reuseExistingTabs = true
        store.settings.linksStayInPinnedFolders = true
        expect(!store.openPinnedTabInToday(pin.id, modified: true, window: nil), "modified clicks keep their normal behavior")
        expect(store.selectedTabID == existing.id, "ignored clicks leave the selection alone")

        expect(store.openPinnedTabInToday(pin.id, window: nil), "a plain click opens the saved page")
        let first = store.selectedTabID
        expect(store.openPinnedTabInToday(pin.id, window: nil), "a second click opens another copy")
        let second = store.selectedTabID
        expect(first != nil && second != nil && first != second && first != existing.id, "clicks select distinct fresh tabs")
        expect(store.children(of: space.todayContainerID).count == 3, "the existing Today tab is not reused")
        expect(second.flatMap { store.item($0)?.tab?.url } == "https://example.com/saved", "the copy opens the saved URL, not the current page")
        expect(second.flatMap { store.item($0)?.parentID } == space.todayContainerID, "copies bypass pinned-folder placement")
        expect(store.item(pin.id) == before && store.integrityProblems().isEmpty, "the pin and sidebar stay intact")
    }

    // promise: #2420
    @MainActor
    private static func pinnedFoldersOpenSavedPagesInOrder() {
        for atTop in [false, true] {
            let store = AppComposition(clock: ManualScheduler()).store
            let space = store.createSpace(title: "Folder copies", emoji: "", focus: true)
            let folder = store.createFolder(named: "Work", in: space.pinnedContainerID)
            let first = store.createTab(url: "https://example.com/first", in: space.id, parent: folder.id, index: 0)
            let nested = store.createFolder(named: "Nested", in: folder.id)
            let second = store.createTab(url: "https://example.com/second", in: space.id, parent: nested.id)
            let duplicate = store.createTab(url: "https://example.com/first", in: space.id, parent: folder.id, index: 2)
            store.updateTab(first.id, url: "https://example.com/away")
            let ids = [folder.id, nested.id, first.id, second.id, duplicate.id]
            let before = ids.compactMap { store.item($0) }
            let existing = store.createTab(url: "https://example.com/existing", in: space.id)
            store.settings.newTabsAtTop = atTop
            store.settings.reuseExistingTabs = true
            store.settings.openPinnedTabsInToday = false
            store.openPinnedFolderInToday(folder.id, window: nil)

            let today = store.children(of: space.todayContainerID)
            let copies = today.filter { $0.id != existing.id }
            expect(copies.compactMap { $0.tab?.url } == ["https://example.com/first", "https://example.com/second", "https://example.com/first"],
                   "folder copies keep depth-first order and duplicate URLs with new-tabs-at-top \(atTop)")
            expect((atTop ? today.last?.id : today.first?.id) == existing.id, "the whole batch goes where new tabs belong")
            expect(store.selectedTabID == copies.first?.id, "the first copied page is selected")
            expect(ids.compactMap { store.item($0) } == before, "opening a folder changes none of its items")

            let empty = store.createFolder(named: "Empty", in: space.pinnedContainerID)
            let outside = store.createFolder(named: "Today", in: space.todayContainerID)
            store.openPinnedFolderInToday(empty.id, window: nil)
            store.openPinnedFolderInToday(outside.id, window: nil)
            expect(store.tabs(under: space.todayContainerID).count == 4, "empty and non-pinned folders open nothing")
            expect(store.integrityProblems().isEmpty, "batch opening preserves sidebar integrity")
        }
    }

    // promise: #2420
    @MainActor
    private static func pinnedCopiesKeepTheWindowAndContainer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "Window copies", emoji: "", focus: true)
        store.settings.tabContainersEnabled = true
        store.settings.openPinnedTabsInToday = true
        let container = store.tabContainers.first!.id
        let folder = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let pin = store.createTab(url: "https://example.com/work", in: space.id, parent: folder.id, index: 0, container: container)
        let plain = store.createTab(url: "https://example.com/plain", in: space.id, parent: folder.id, index: 1)
        let first = store.addWindow(spaceID: space.id, frame: nil)
        let other = store.addWindow(spaceID: space.id, frame: nil)
        store.selectTab(pin.id, window: first.id)
        store.selectTab(plain.id, window: other.id)

        expect(store.openPinnedTabInToday(pin.id, window: first.id), "the click opens in its source window")
        let copy = store.selectedTabID(window: first.id).flatMap { store.item($0) }
        expect(copy?.id != pin.id && copy?.tab?.containerID == container, "the fresh copy keeps the pin's container")
        expect(store.selectedTabID(window: other.id) == plain.id, "opening a copy does not change another window's selection")

        store.openPinnedFolderInToday(folder.id, window: first.id)
        let copies = store.children(of: space.todayContainerID).filter { $0.id != copy?.id }
        expect(copies.compactMap { $0.tab?.url } == ["https://example.com/work", "https://example.com/plain"],
               "a folder batch keeps its saved order")
        expect(copies.first?.tab?.containerID == container && copies.last?.tab?.containerID == nil,
               "each folder copy keeps its own sign-in context")
        expect(store.selectedTabID(window: first.id) == copies.first?.id && store.selectedTabID(window: other.id) == plain.id,
               "only the source window selects the batch's first tab")
        expect(store.integrityProblems().isEmpty, "window-scoped copies keep the sidebar sound")
    }

    // promise: #1726
    /// Arc's switches come over with Settings ticked (#1726): Peek, Little Window and Max, from the fixture's
    /// preferences rather than this Mac's Arc, and only the ones Arc stored as a Bool.
    @MainActor
    private static func arcImportBringsArcsSwitches() throws {
        let plan = try ArcImporter.plan()
        expect(plan.settings.habits.map { "\($0.name) \($0.isOn)" }
               == ["peekLinksToOtherSites false", "peekOnShiftClick false", "littleWindowOnOptionCommandClick true", "tidyTabs true"],
               "the switches Arc stored come from the fixture's preferences: disableShiftClickToOpenLinksInModal turned round, a number left out")
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings = arcSwitchesBeforeImport(store.settings)
        let result = store.apply(plan, includeArchive: false, includeSettings: true)
        let imported = store.settings
        expect(!imported.peekLinksToOtherSites && !imported.peekOnShiftClick && imported.littleWindowOnOptionCommandClick && imported.tidyTabs,
               "with Settings ticked, Cra's switches take Arc's values")
        expect(result.habits == 3, "Tidy Tabs was on already, so three switches changed")
        expect(imported.instantLinks && !imported.tidyDownloads, "a switch Arc never stored, or stored as a number, keeps Cra's value")
        store.flushSaves()
        let reloaded = AppComposition(clock: ManualScheduler()).store.settings
        expect(ArcHabitsImport.all.allSatisfy { reloaded[keyPath: $0.setting] == imported[keyPath: $0.setting] }, "the switches are saved in settings.json")
        let again = store.apply(plan, includeArchive: false, includeSettings: true)
        expect(again.habits == 0 && ArcHabitsImport.all.allSatisfy { store.settings[keyPath: $0.setting] == imported[keyPath: $0.setting] },
               "importing again changes no switch")
    }

    // promise: #1726
    /// Without Settings ticked, the import leaves every switch as it was.
    @MainActor
    private static func arcSwitchesNeedTheSettingsTick() throws {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings = arcSwitchesBeforeImport(store.settings)
        let before = store.settings
        let result = store.apply(try ArcImporter.plan(), includeArchive: false, includeSettings: false)
        expect(result.habits == 0 && store.settings == before, "without Settings ticked no switch changes")
    }

    /// Switches set the other way from the fixture's Arc (Tidy Tabs as it has it, Instant Links on, which it never
    /// stored), so the import tests don't lean on Cra's defaults or on what an earlier test saved.
    private static func arcSwitchesBeforeImport(_ settings: AppSettings) -> AppSettings {
        var s = settings
        s.peekLinksToOtherSites = true
        s.peekOnShiftClick = true
        s.littleWindowOnOptionCommandClick = false
        s.tidyTabs = true
        s.tidyDownloads = false
        s.instantLinks = true
        return s
    }

    // promise: #742
    /// Arc import keeps a tab whatever its address, as it always has, and leaves out what every
    /// importer leaves out: a blank or new tab page and a blob:.
    private static func arcKeepsAnyAddress() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        let tabs = ["file:///Users/me/notes.html", "javascript:void(document.title)", "chrome://extensions/",
                    "about:blank", "chrome://newtab/", "blob:https://example.com/5f1c"]
        let ids = tabs.indices.map { "work-t\($0)" }
        for (id, url) in zip(ids, tabs) {
            items += [id, ["id": id, "parentID": "work-today", "childrenIds": [String](), "isUnread": false, "originatingDevice": "FIXTURE",
                           "createdAt": 800000000.0, "data": ["tab": ["savedURL": url, "savedTitle": id]]] as [String: Any]]
        }
        let today = items.firstIndex { ($0 as? String) == "work-today" }! + 1
        var container = items[today] as! [String: Any]
        container["childrenIds"] = (container["childrenIds"] as! [String]) + ids
        items[today] = container
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))
        expect(plan.spaces[1].today.compactMap(\.url) == Array(tabs.prefix(3)),
               "Arc's Today tabs come over whatever their address; about:blank, a new tab page and blob: left out")
    }

    // promise: #673
    /// Arc keeps one favicon per sidebar item, and the importer has each one's file. They were all
    /// copied under the host alone, so every imported Google Doc, Sheet and Slide showed one icon,
    /// and the icon of whichever page on the host loaded last (#673). Each imported tab keeps its own.
    @MainActor
    private static func importedTabsKeepTheirOwnIcons() throws {
        func saved(_ key: String?) -> Data? {
            key.flatMap { try? Data(contentsOf: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName($0))) }
        }
        // From Arc's own files: the fixture's pinned folder has two tabs on example.com, with an icon
        // each in SidebarItemsFaviconCache.
        let arc = AppComposition(clock: ManualScheduler()).store
        let home = arc.apply(try ArcImporter.plan(), includeArchive: false, includeSettings: false).spaceIDs[0]
        let fromArc = (arc.space(home)?.pinnedContainerID).map(arc.tabs(under:)) ?? []
        let news = fromArc.first { $0.tab?.url == "https://example.com/news" }, blog = fromArc.first { $0.tab?.url == "https://example.com/blog" }
        let cached = { (item: String) in ArcImporter.faviconFile(forItemID: item).flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } }
        expect(cached("home-p1") != nil && cached("home-p1") != cached("home-p2"), "the fixture has a different icon for each of the two tabs")
        expect(news?.tab?.faviconKey == news.map { FaviconKey.key(site: "example.com", tabID: $0.id) }
               && saved(news?.tab?.faviconKey) == cached("home-p1") && saved(blog?.tab?.faviconKey) == cached("home-p2"),
               "each tab imported from Arc keeps the icon Arc cached for it")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-icons-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func icon(_ name: String, _ color: NSColor) -> (path: String, data: Data) {
            let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in color.setFill(); r.fill(); return true }
            let data = ZenImporter.faviconPNG(image) ?? Data()
            let file = dir.appendingPathComponent(name)
            try? data.write(to: file)
            return (file.path, data)
        }
        let doc = icon("doc", .blue), sheet = icon("sheet", .green), other = icon("other", .red)
        let docURL = "https://docs.example.com/document/d/1/edit", sheetURL = "https://docs.example.com/spreadsheets/d/2/edit"
        var plan = ImportPlan(source: "Arc")
        plan.spaces = [ImportedSpace(title: "Icons", emoji: "📄", pinned: [
            ImportedItem(customTitle: "Files", pageTitle: "Files", isFolder: true, children: [
                ImportedItem(pageTitle: "Doc", url: docURL, faviconPath: doc.path),
                ImportedItem(pageTitle: "Sheet", url: sheetURL, faviconPath: sheet.path),
            ]),
            ImportedItem(pageTitle: "No icon", url: "https://docs.example.com/presentation/d/3/edit"),
            ImportedItem(pageTitle: "Elsewhere", url: "https://other.example.com/", faviconPath: other.path),
        ])]
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.apply(plan, includeArchive: false, includeSettings: false).spaceIDs[0]
        guard let pinned = store.space(space)?.pinnedContainerID else { return expect(false, "the imported space is there") }
        let tabs = store.tabs(under: pinned)
        func tab(_ url: String) -> SidebarItem? { tabs.first { $0.tab?.url == url } }
        guard let d = tab(docURL), let s = tab(sheetURL) else { return expect(false, "both tabs on the host are imported") }
        expect(d.tab?.faviconKey == FaviconKey.key(site: "docs.example.com", tabID: d.id)
               && s.tab?.faviconKey == FaviconKey.key(site: "docs.example.com", tabID: s.id),
               "an imported tab's icon goes under the tab's own key, not its host's")
        expect(saved(d.tab?.faviconKey) == doc.data && saved(s.tab?.faviconKey) == sheet.data,
               "two imported tabs on one host each keep the icon Arc had for them")
        // Another page on the host loads: its icon becomes the host's (BrowserManager's didLoadFavicon).
        let cache = FaviconCache()
        cache.store(NSImage(contentsOfFile: other.path) ?? NSImage(), forKey: "docs.example.com", persist: false)
        func pixels(_ image: NSImage?) -> Data? { image.flatMap { ZenImporter.faviconPNG($0) } }
        expect(pixels(cache.image(forKey: d.tab?.faviconKey)) == pixels(NSImage(contentsOfFile: doc.path))
               && pixels(cache.image(forKey: s.tab?.faviconKey)) == pixels(NSImage(contentsOfFile: sheet.path)),
               "and neither changes when another page on the host loads its icon")
        expect(saved("docs.example.com") == doc.data, "the host still has an icon, for suggestions and tabs with none")
        expect(tab("https://docs.example.com/presentation/d/3/edit")?.tab?.faviconKey == "docs.example.com",
               "a tab imported with no icon shows its host's until its page loads")
        expect(saved(tab("https://other.example.com/")?.tab?.faviconKey) == other.data, "a tab alone on its host keeps its icon too")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
    }

    /// Arc keeps icons beyond SidebarItemsFaviconCache: an archived tab's in ArchiveItemsFaviconCache
    /// (md5 of its id, Tests/Fixtures/Arc), and every page it loaded in its profiles' Favicons databases.
    @MainActor
    private static func arcIconsBeyondTheSidebarCache() throws {
        let cached = try Data(contentsOf: ArcImporter.supportDir.appendingPathComponent("ArchiveItemsFaviconCache/8a8bb7cd343aa2ad99b7d762030857a2"))
        let plan = try ArcImporter.plan()
        let old1 = plan.archive.first { $0.url == "https://example.com/old/1" }, old2 = plan.archive.first { $0.url == "https://example.com/old/2" }
        expect(old1?.faviconPath.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } == cached, "an archived tab comes with the icon Arc cached for it")
        expect(old2 != nil && old2?.faviconPath == nil, "an archived tab Arc cached no icon for comes without one")

        let store = AppComposition(clock: ManualScheduler()).store
        store.apply(plan, includeArchive: true, includeSettings: false)
        let archived = store.archive.first { $0.item.tab?.url == "https://example.com/old/1" }?.item
        expect(archived?.tab?.faviconKey == archived.map { FaviconKey.key(site: "example.com", tabID: $0.id) },
               "an archived tab's icon goes under its own key, the one the Library's row reads")
        expect(savedFavicon(archived?.tab?.faviconKey) == cached, "and it is the icon Arc had for it")

        // Arc's Favicons database, for the tabs Arc's sidebar cache has no file for.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-arc-icons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let userData = root.appendingPathComponent("User Data", isDirectory: true)
        makeChromiumUserData(userData, bookmarks: [], icons: [("http://example.com/", 20)])
        let withDatabase = try ArcImporter.plan(favicons: userData)
        func all(_ items: [ImportedItem]) -> [ImportedItem] { items.flatMap { $0.isFolder ? all($0.children) : [$0] } }
        let home = withDatabase.spaces.first { $0.title == "Home" }.map { all($0.pinned) + all($0.today) } ?? []
        let uncached = home.first { $0.url == "https://example.com/today/1" }, news = home.first { $0.url == "https://example.com/news" }
        expect(pixelsWide(uncached?.faviconPath) == 20, "a tab Arc cached no icon for takes its host's from Arc's Favicons database")
        expect(news?.faviconPath != nil && news?.faviconPath == ArcImporter.faviconFile(forItemID: "home-p1"), "a tab Arc cached an icon for keeps that one")
    }

    // promise: #258
    /// Air Traffic Control comes over pointed at the spaces of the same name; a Little Arc that
    /// names a space becomes a Little Window in it (#258).
    @MainActor
    private static func arcLinkRoutes(store: SidebarStore) {
        let work = store.orderedSpaces.first { $0.title == "Work" }!.id, home = store.orderedSpaces.first { $0.title == "Home" }!.id
        let routes = store.settings.linkRoutes.map { "\($0.match.rawValue) \($0.text)" }
        expect(routes == ["contains meet.google.com", "contains work.example.com", "equals example.com/standup"],
               "the routes come over in Arc's order, Meet once")
        let to = { (text: String) in store.settings.linkRoutes.first { $0.text == text }?.destination }
        expect(to("work.example.com") == .littleWindow(space: work), "a Little Arc in Work opens a Little Window in Work")
        expect(to("example.com/standup") == .space(home) && to("meet.google.com") == .mostRecentSpace, "space routes keep their space")
        expect(store.settings.defaultLinkDestination == .littleWindowInUse, "Little Arc as the default stays in the space in use")
    }

    // promise: #768
    /// Arc's domainToProfilePreferences: the profile picked for each site in a Little Arc comes over on the
    /// Cra profile its folder became.
    @MainActor
    private static func arcSiteProfiles(plan: ImportPlan, store: SidebarStore) {
        let work = store.orderedSpaces.first { $0.title == "Work" }!, home = store.orderedSpaces.first { $0.title == "Home" }!
        let client = store.profiles.first { $0.name == "Client" }
        let sites = store.prefs.siteProfiles
        expect(plan.settings.siteProfiles.map { "\($0.site) \($0.folder)" } == ["example.com Default", "other.example.com Profile 9", "work.example.com Profile 2"],
               "the profile picked for each site in a Little Arc comes from the fixture's preferences, not this Mac's Arc")
        expect(sites.profile(for: "https://work.example.com/a") == RememberedProfile(id: client?.id)
               && sites.profile(for: "https://www.example.com/") == RememberedProfile(id: nil),
               "each site keeps its Little Arc profile, on the Cra profile its folder became")
        expect(sites.profile(for: "https://other.example.com/") == nil, "a site on a profile no imported space is on follows the window used last")
        expect(sites.space(for: "https://work.example.com/", lastUsed: home.id, in: store.orderedSpaces) == work.id,
               "so a Little Window on it opens in Work")
    }

    // promise: #131
    /// Arc's spaces keep their profiles (GitHub #131): Work is on "Profile 2", named Client.
    @MainActor
    private static func arcProfiles(plan: ImportPlan, store: SidebarStore) {
        expect(plan.spaces[0].profile == nil && plan.spaces[1].profile == ImportedProfile(folder: "Profile 2", name: "Client"),
               "a space on Arc's Default has no profile, one on Profile 2 carries it with Local State's name")
        let work = store.orderedSpaces.first { $0.title == "Work" }!, home = store.orderedSpaces.first { $0.title == "Home" }!
        let client = store.profiles.first { $0.name == "Client" }
        expect(store.profiles.count == 1 && client != nil && work.profileID == client?.id && home.profileID == nil,
               "the import makes one Cra profile per Arc profile besides Default and puts its spaces on it")
        expect(store.profileDirectoryName(space: work.id) == client?.directoryName && store.profileDirectoryName(space: home.id) == "Default",
               "pages of Work load in the new profile's folder")

        let again = store.apply(plan, includeArchive: false, includeSettings: false)
        expect(store.profiles.count == 1 && again.profiles.folders == ["Default": "Default", "Profile 2": client!.directoryName],
               "importing again reuses the profile of the same name")
        let map = again.profiles
        let all: Set<String> = ["Default", client!.directoryName]

        let exts = ExtensionImporter.extensions(inUserData: ArcImporter.userData)
        func ext(_ name: String) -> ImportableExtension { exts.first { $0.name == name }! }
        expect(exts.map(\.name) == ["Fixture Client", "Fixture Everywhere", "Fixture Personal Off"], "one entry per extension across profiles")
        expect(ext("Fixture Everywhere").profiles == ["Default": true, "Profile 2": true] && ext("Fixture Personal Off").profiles == ["Default": false],
               "each extension knows the profiles that have it and whether it is on there")
        expect(map.extensionProfiles(sources: ext("Fixture Everywhere").sourceProfiles, allFolders: all) == nil,
               "an extension in every profile loads everywhere, as before")
        expect(map.extensionProfiles(sources: ext("Fixture Client").sourceProfiles, allFolders: all) == [client!.directoryName],
               "an extension only Client had loads only in its Cra profile")
        expect(map.extensionProfiles(sources: ext("Fixture Personal Off").sourceProfiles, allFolders: all) == ["Default"],
               "a turned-off extension picked anyway goes where it was installed")
        expect(ExtensionImporter.pinnedIDs(inProfile: ArcImporter.userData.appendingPathComponent("Profile 2")) == [String(repeating: "c", count: 32), String(repeating: "a", count: 32)],
               "Arc's pins of a profile come from its Preferences")
        newProfileDatabases()
        rebuildFromArc(plan: plan)
    }

    // promise: #131
    /// Rebuild from Arc (#131): a sidebar imported before profiles came over gets them afterwards.
    @MainActor
    private static func rebuildFromArc(plan: ImportPlan) {
        let store = AppComposition(clock: ManualScheduler()).store
        var flat = plan
        for i in flat.spaces.indices { flat.spaces[i].profile = nil }
        store.apply(flat, includeArchive: false, includeSettings: false)
        expect(store.profiles.isEmpty, "an import that drops the profiles, as before #131")
        let moves = store.arcProfileMoves(plan)
        expect(moves.map(\.spaceTitle) == ["Work"] && moves.first?.folder == "Profile 2", "only Work is on an Arc profile")
        let map = store.applyArcProfileMoves(moves)
        let work = store.orderedSpaces.first { $0.title == "Work" }!
        let client = store.profiles.first { $0.name == "Client" }
        expect(store.profiles.count == 1 && work.profileID == client?.id && map.folders == ["Default": "Default", "Profile 2": client!.directoryName],
               "Work goes on a Client profile, Home stays on Default")
        expect(store.arcProfileMoves(plan).isEmpty, "a second rebuild finds nothing to move")
    }

    // promise: #131
    /// A profile Chromium hasn't opened gets its sign-in databases with Default's schema (#131).
    private static func newProfileDatabases() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let template = root.appendingPathComponent("Default/Cookies"), target = root.appendingPathComponent("Profile X/Cookies")
        try? FileManager.default.createDirectory(at: template.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        sqlite3_open(template.path, &db)
        sqlite3_exec(db, """
            CREATE TABLE meta(key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
            INSERT INTO meta VALUES ('version', '24'), ('last_compatible_version', '24');
            CREATE TABLE cookies(creation_utc INTEGER NOT NULL, host_key TEXT NOT NULL, name TEXT NOT NULL);
            CREATE UNIQUE INDEX cookies_unique_index ON cookies(host_key, name);
            INSERT INTO cookies VALUES (1, 'example.com', 'secret');
            """, nil, nil, nil)
        sqlite3_close(db)
        CredentialImport.createDatabase(target, like: template)
        sqlite3_open(target.path, &db)
        defer { sqlite3_close(db) }
        let meta = SQLite.rows(db, "SELECT key, value FROM meta ORDER BY key").compactMap { $0["value"] as? String }
        let objects = SQLite.rows(db, "SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name").compactMap { $0["name"] as? String }
        expect(meta == ["24", "24"] && objects == ["cookies", "cookies_unique_index", "meta"]
               && SQLite.rows(db, "SELECT 1 FROM cookies").isEmpty, "same tables, index and schema version, none of Default's rows")
        let mode = { (u: URL) in (try? FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int) ?? 0 }
        expect(mode(target) == 0o600 && mode(target.deletingLastPathComponent()) == 0o700, "owner only, like Chromium's own")
    }

    // promise: #809
    // promise: #1761
    /// An import brings what was typed in the other browser (Chromium History's typed counts) onto the Cra
    /// profile its spaces landed on, so ⌘T completes "youtube" to youtube.com as Arc did after its own import,
    /// not to one of the YouTube tabs that came over. Chrome's "Profile 1" space lands on Default and brings
    /// Profile 1's typing, not Default's; Arc's Work brings Profile 2's onto Client; Dia's spaces name their profile.
    @MainActor
    private static func importBringsTypedAddresses() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-typed-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        // 1 November 2026 in Chromium's microseconds since 1601.
        let visited: Int64 = (1_793_491_200 + 11_644_473_600) * 1_000_000
        func profile(_ folder: String, bookmarks: [String], typed: [(url: String, title: String, typed: Int, visits: Int)]) {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let bar = bookmarks.map { ["type": "url", "name": "Video", "url": $0] }
            try? JSONSerialization.data(withJSONObject: ["roots": ["bookmark_bar": ["type": "folder", "children": bar]]])
                .write(to: dir.appendingPathComponent("Bookmarks"))
            var sql = """
                CREATE TABLE urls(id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0 NOT NULL,
                  typed_count INTEGER DEFAULT 0 NOT NULL, last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL);
                INSERT INTO urls(url, title, visit_count, typed_count, last_visit_time, hidden) VALUES ('https://www.youtube.com/hidden', '', 9, 9, \(visited), 1);
                """
            for t in typed {
                sql += "INSERT INTO urls(url, title, visit_count, typed_count, last_visit_time) VALUES ('\(t.url)', '\(t.title)', \(t.visits), \(t.typed), \(visited));\n"
            }
            writeSQLite(dir.appendingPathComponent("History"), sql)
        }
        profile("Default", bookmarks: ["https://example.com/"], typed: [("https://default-only.example/", "Default", 7, 7)])
        profile("Profile 1", bookmarks: ["https://www.youtube.com/watch?v=alpha809", "https://www.youtube.com/watch?v=beta809"],
                typed: [("https://www.youtube.com/", "YouTube", 12, 40), ("https://www.youtube.com/watch?v=alpha809", "Alpha", 1, 3),
                        ("https://www.youtube.com/watch?v=beta809", "Beta", 0, 5)])

        let plan = try ChromiumImporter.plan(browser: "Chrome", userData: root)
        expect(plan.spaces.map(\.historySource) == ["Default", "Profile 1"], "each Chrome space names the profile it came from")
        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan.selecting(spaces: [1], favorites: false), includeArchive: false, includeSettings: false)
        expect(result.historySources == [ImportHistorySource(folder: "Profile 1", profile: nil)],
               "only the picked space's profile, on Default: \(result.historySources)")
        func importTyped() -> Int {
            var changed: Int?
            store.importTypedHistory(userData: root, sources: result.historySources) { changed = $0 }
            let deadline = Date().addingTimeInterval(10)
            while changed == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            expect(changed != nil, "the typed addresses are read")
            return changed ?? -1
        }
        expect(importTyped() == 3, "the homepage and the video typed once come over, and the video only watched (#1761)")
        let home = store.history["https://www.youtube.com/"]
        expect(home?.typedCount == 12 && home?.visitCount == 40 && home?.title == "YouTube" && home?.profiles == ["default"]
               && home?.lastVisit == Date(timeIntervalSince1970: 1_793_491_200), "the homepage keeps Chrome's counts, title and last visit")
        expect(store.history["https://www.youtube.com/hidden"] == nil && store.history["https://default-only.example/"] == nil,
               "a hidden row and a profile whose space wasn't picked stay behind")
        // #1761: a page visited and never typed comes over for ⌘T's history rows, without a typed count, so typed
        // completion still leads only to what was typed.
        let beta = store.history["https://www.youtube.com/watch?v=beta809"]
        expect(beta?.visitCount == 5 && beta?.typedCount == nil && beta?.title == "Beta" && beta?.profiles == ["default"],
               "the video only watched comes with its visits, untyped: \(String(describing: beta))")
        let pages = store.history.values.compactMap { e in e.typedCount.flatMap { TypedCompletion.Page(url: e.url, typedCount: $0) } }
        expect(TypedCompletion.lead(for: "youtube", pages: pages)?.completion == "youtube.com", "⌘T completes the site's name to its homepage")
        let saved = JSONStore<[HistoryEntry]>("history.json").load(or: { [] })
        expect(saved.first { $0.url == "https://www.youtube.com/" }?.typedCount == 12, "history.json has it at once")
        expect(importTyped() == 0, "importing the same browser again changes nothing")
        var outside: Int?
        store.importTypedHistory(userData: root.appendingPathComponent("Default"), sources: [ImportHistorySource(folder: "..", profile: nil),
                                                                                            ImportHistorySource(folder: "../Profile 1", profile: nil)]) { outside = $0 }
        expect(outside == 0, "a folder name from the other browser's files never reaches outside its User Data")
        // The tests after this one share history.json.
        JSONStore<[HistoryEntry]>("history.json").saveNow([])

        // Arc: Work is on Profile 2, which becomes the Client profile; Home is on Default.
        let arc = AppComposition(clock: ManualScheduler()).store
        let arcResult = arc.apply(try ArcImporter.plan(), includeArchive: false, includeSettings: false)
        let client = arc.profiles.first { $0.name == "Client" }
        expect(client != nil && Set(arcResult.historySources) == [ImportHistorySource(folder: "Default", profile: nil),
                                                                  ImportHistorySource(folder: "Profile 2", profile: client?.id)],
               "Arc's Profile 2 typing goes on Client: \(arcResult.historySources)")

        // Dia 1.55's sidebar: its spaces land on Default and name the Dia profile they were read from.
        let dia = try DiaImporter.plan(secret: "cra-test-secret")
        expect(!dia.spaces.isEmpty && dia.spaces.allSatisfy { $0.historySource == "Profile 1" && $0.profile == nil },
               "Dia's spaces bring Profile 1's typing: \(dia.spaces.map(\.historySource))")
    }

    // promise: #1726
    // promise: #1761
    /// GitHub #1726 (Ian-Georgii) and #1761 (giladgd, about 400,000 pages in Arc): an import brings the other browser's
    /// whole history into the profile's Chromium history, which ⌘T searches (#730), as Arc's own import fills its
    /// profiles' history. history.json kept the 3,000 visited last, so older pages never came up. The import doesn't wait
    /// for it: the rest is copied into a file of the data folder after the import is done, the engine takes it in on its
    /// history thread, and the file stays until the engine has every row, so a quit halfway goes on at the next launch.
    @MainActor
    private static func importHandsTheWholeHistoryToTheEngine() throws {
        let fm = FileManager.default
        let folder = AppPaths.file(WholeHistoryImport.folder)
        try? fm.removeItem(at: folder)
        defer { try? fm.removeItem(at: folder) }
        let root = fm.temporaryDirectory.appendingPathComponent("cra-whole-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("Default", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // From 1 November 2026 back, one page a minute, in Chromium's microseconds since 1601.
        let newest: Int64 = (1_793_491_200 + 11_644_473_600) * 1_000_000
        var sql = """
            CREATE TABLE urls(id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0 NOT NULL,
              typed_count INTEGER DEFAULT 0 NOT NULL, last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL);
            BEGIN;
            INSERT INTO urls(url, title, visit_count, typed_count, last_visit_time, hidden) VALUES ('https://frame.example/', '', 4, 0, \(newest), 1);

            """
        for i in 0..<6_000 {
            sql += "INSERT INTO urls(url, title, visit_count, last_visit_time) VALUES ('https://page.example/\(i)', 'Page \(i)', 1, \(newest - Int64(i) * 60_000_000));\n"
        }
        writeSQLite(dir.appendingPathComponent("History"), sql + "COMMIT;")

        let store = AppComposition(clock: ManualScheduler()).store
        var asked: [(file: URL, query: String, profilePath: String?)] = []
        var answer: (@MainActor (Int) -> Void)?
        SidebarStore.wholeHistory.engine = { file, query, profilePath, done in
            asked.append((file, query, profilePath))
            answer = done
        }
        var askedWhenDone: Int?
        store.importTypedHistory(userData: root, sources: [ImportHistorySource(folder: "Default", profile: nil)]) { _ in askedWhenDone = asked.count }
        let deadline = Date().addingTimeInterval(20)
        while asked.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(askedWhenDone == 0, "the import is done before the engine is asked: nothing waits on the whole history")
        expect(store.history.count == ImportedVisitHistory.limit, "history.json still gets the pages visited last at once: \(store.history.count)")
        guard let job = asked.first else { expect(false, "the engine is handed the whole history"); return }
        expect(job.query == WholeHistoryImport.engineQuery && job.profilePath == store.profilePath(profile: nil),
               "read with the engine's query, into Default's history")
        var db: OpaquePointer?
        sqlite3_open_v2(job.file.path, &db, SQLITE_OPEN_READONLY, nil)
        let rows = SQLite.rows(db, job.query)
        sqlite3_close(db)
        expect(rows.count == 6_000, "every visited page, not the 3,000 history.json keeps: \(rows.count)")
        expect(rows.last?["url"] as? String == "https://page.example/5999", "the oldest page comes too, last")

        // Cra quits while the engine takes it in: the file stays, and the next launch hands it over again.
        answer?(-2)
        expect(fm.fileExists(atPath: job.file.path) && !SidebarStore.wholeHistory.taking, "a quit leaves the file for the next launch")
        store.takeWholeHistory(atLaunch: true)
        expect(asked.count == 2 && asked[1].file == job.file, "the next launch goes on with it")
        store.takeWholeHistory()
        expect(asked.count == 2, "one file at a time")
        answer?(6_000)
        expect(!fm.fileExists(atPath: job.file.path), "taken in: the file goes")

        // A file for a profile deleted since goes without the engine.
        let gone = folder.appendingPathComponent(WholeHistoryImport.Job(profile: UUID()).fileName)
        fm.createFile(atPath: gone.path, contents: Data())
        store.takeWholeHistory()
        expect(asked.count == 2 && !fm.fileExists(atPath: gone.path), "a deleted profile's file is removed")

        // The launch's clean-up comes 10 s in, when an import begun at once (the first launch's) may still be copying: its
        // half-written file stays. Before, a slow copy of 100,000 pages lost its file this way and nothing went in.
        let writing = folder.appendingPathComponent(WholeHistoryImport.Job(profile: nil).fileName + ".part")
        var again = false
        store.importTypedHistory(userData: root, sources: [ImportHistorySource(folder: "Default", profile: nil)]) { _ in again = true }
        fm.createFile(atPath: writing.path, contents: Data())
        store.takeWholeHistory(atLaunch: true)
        expect(fm.fileExists(atPath: writing.path), "a copy being written as the launch cleans up is left to finish")
        while (!again || asked.count < 3) && Date() < deadline.addingTimeInterval(20) { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(asked.count == 3, "the second import's copy goes to the engine")
        answer?(6_000)
        // With nothing copying, a half-written file is one a quit cut short: the launch removes it.
        store.takeWholeHistory(atLaunch: true)
        expect(!fm.fileExists(atPath: writing.path), "a copy a quit cut short is removed")
        SidebarStore.wholeHistory.engine = nil
        JSONStore<[HistoryEntry]>("history.json").saveNow([])
    }

    // promise: #1726
    /// The copy counts as finished by the time the engine is handed its file. The count went down in a block of its own
    /// after the one that handed the file over, so a launch's clean-up between the two (10 s in, while a first import
    /// copies) took the next half-written copy for one still being written and left it; a test caught it under load.
    @MainActor
    private static func theWholeHistoryIsCopiedBeforeTheEngineTakesIt() throws {
        let fm = FileManager.default
        let folder = AppPaths.file(WholeHistoryImport.folder)
        try? fm.removeItem(at: folder)
        defer { try? fm.removeItem(at: folder) }
        let root = fm.temporaryDirectory.appendingPathComponent("cra-whole-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("Default", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let newest: Int64 = (1_793_491_200 + 11_644_473_600) * 1_000_000
        writeSQLite(dir.appendingPathComponent("History"), """
            CREATE TABLE urls(id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0 NOT NULL,
              typed_count INTEGER DEFAULT 0 NOT NULL, last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL);
            INSERT INTO urls(url, title, visit_count, last_visit_time) VALUES ('https://page.example/a', 'A', 1, \(newest));
            INSERT INTO urls(url, title, visit_count, last_visit_time) VALUES ('https://page.example/b', 'B', 1, \(newest - 60_000_000));
            """)
        let store = AppComposition(clock: ManualScheduler()).store
        var copyingWhenAsked: [Int] = []
        var answer: (@MainActor (Int) -> Void)?
        SidebarStore.wholeHistory.engine = { _, _, _, done in
            copyingWhenAsked.append(SidebarStore.wholeHistory.copying)
            answer = done
        }
        defer {
            SidebarStore.wholeHistory.engine = nil
            JSONStore<[HistoryEntry]>("history.json").saveNow([])
        }
        store.importTypedHistory(userData: root, sources: [ImportHistorySource(folder: "Default", profile: nil)])
        let deadline = Date().addingTimeInterval(20)
        while copyingWhenAsked.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(copyingWhenAsked == [0], "nothing is copying any more when the engine is handed the file: \(copyingWhenAsked)")
        answer?(2)
    }

    // promise: #1341
    // promise: #1761
    /// A Zen or Firefox import brings what was typed in its address bar, as a Chromium browser's import does (#809):
    /// before, Zen's history stayed behind and ⌘T completed nothing it knew there.
    @MainActor
    private static func zenAndFirefoxBringTypedAddresses() throws {
        let root = try firefoxRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        // 1 November 2026 in Firefox's microseconds since 1970.
        let visited: Int64 = 1_793_491_200 * 1_000_000
        var db: OpaquePointer?
        sqlite3_open(root.appendingPathComponent("abc.default-release/places.sqlite").path, &db)
        sqlite3_exec(db, """
            ALTER TABLE moz_places ADD COLUMN visit_count INTEGER DEFAULT 0;
            ALTER TABLE moz_places ADD COLUMN hidden INTEGER DEFAULT 0 NOT NULL;
            ALTER TABLE moz_places ADD COLUMN typed INTEGER DEFAULT 0 NOT NULL;
            ALTER TABLE moz_places ADD COLUMN last_visit_date INTEGER;
            CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, from_visit INTEGER, place_id INTEGER, visit_date INTEGER, visit_type INTEGER);
            INSERT INTO moz_places(id, url, title, visit_count, typed, last_visit_date) VALUES (20, 'https://www.youtube.com/', 'YouTube', 40, 1, \(visited));
            UPDATE moz_places SET visit_count = 3, last_visit_date = \(visited) WHERE id = 1;
            INSERT INTO moz_historyvisits(place_id, visit_date, visit_type) VALUES (20, \(visited), 2), (20, \(visited), 2), (20, \(visited), 1),
              (1, \(visited), 1);
            """, nil, nil, nil)
        sqlite3_close(db)
        for kind in [ImportSource.Kind.zen, .firefox] {
            JSONStore<[HistoryEntry]>("history.json").saveNow([])
            expect(kind.keepsTypedHistory, "\(kind) brings typed addresses")
            let plan = kind == .zen ? try ZenImporter.plan(root: root) : try FirefoxImporter.plan(browser: "Firefox", root: root)
            let store = AppComposition(clock: ManualScheduler()).store
            let result = store.apply(plan, includeArchive: false, includeSettings: false)
            func importTyped() -> Int {
                var changed: Int?
                store.importTypedHistory(userData: root, sources: result.historySources, kind: kind) { changed = $0 }
                let deadline = Date().addingTimeInterval(10)
                while changed == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                expect(changed != nil, "\(kind): the typed addresses are read")
                return changed ?? -1
            }
            expect(importTyped() == 2, "\(kind): the homepage typed twice comes over, and the page only clicked to (#1761)")
            let home = store.history["https://www.youtube.com/"]
            expect(home?.typedCount == 2 && home?.visitCount == 40 && home?.title == "YouTube"
                   && home?.lastVisit == Date(timeIntervalSince1970: 1_793_491_200), "\(kind): with its typed visits, visits, title and last visit")
            let news = store.history["https://example.com/news"]
            expect(news?.visitCount == 3 && news?.typedCount == nil, "\(kind): a page only clicked to comes untyped (#1761): \(String(describing: news))")
            let pages = store.history.values.compactMap { e in e.typedCount.flatMap { TypedCompletion.Page(url: e.url, typedCount: $0) } }
            expect(TypedCompletion.lead(for: "youtube", pages: pages)?.completion == "youtube.com", "\(kind): ⌘T completes the site's name")
            expect(importTyped() == 0, "\(kind): importing the same browser again changes nothing")
        }
        // The tests after this one share history.json.
        JSONStore<[HistoryEntry]>("history.json").saveNow([])
    }

    @MainActor
    private static func repeatedCommandBarPickSkipsSave() {
        let store = AppComposition(clock: ManualScheduler()).store
        let url = "https://example.com/guide"
        store.recordQuerySelection(query: "Guide", url: url)
        store.flushSaves()
        waitForPersistenceWrites()

        Perf.attach(nil)
        var writes = 0
        Perf.attach { fact in
            if case .count(.fileSaved, "commandbar.json", _, _) = fact { writes += 1 }
        }
        defer { Perf.attach(nil) }

        store.recordQuerySelection(query: " guide ", url: url)
        store.flushSaves()
        expect(writes == 0, "picking the same address for the same text skips the ranking write")
        store.recordQuerySelection(query: "guide", url: url + "/new")
        store.flushSaves()
        expect(writes == 1, "a different address still writes once")
        let saved = JSONStore<RankingData>("commandbar.json").load(or: { RankingData() })
        expect(saved.queriesToSelected["guide"] == url + "/new", "the next launch remembers the new address")
    }

    /// A write whose encoding holds the persistence queue until the test lets it go.
    private struct HeldWrite: Codable {
        static let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        nonisolated(unsafe) static var waitedOut = false

        func encode(to encoder: Encoder) throws {
            Self.started.signal()
            // Bounds the wait a main-thread write would start; the fixed code never reaches it.
            Self.waitedOut = Self.release.wait(timeout: .now() + 2) == .timedOut
            var value = encoder.singleValueContainer()
            try value.encode(0)
        }
    }

    // promise: #2223
    /// Deleting a suggestion (#779) wrote history.json and commandbar.json on the main thread, waiting for any write in
    /// flight: ~30 ms with a 1.5 MB history.json. It returns at once, the files lose the page as soon as the queue gets
    /// to them, and quitting still writes them.
    @MainActor
    private static func deletingASuggestionWritesOffTheMainThread() {
        let store = AppComposition(clock: ManualScheduler()).store
        let page = "https://example.com/deleted-2223", other = "https://example.com/quit-2223"
        for url in [page, other] {
            store.recordVisit(url: url, title: "Page", profile: nil)
            store.recordQuerySelection(query: url, url: url)
        }
        store.saveAll()
        func onDisk(_ url: String) -> (history: Bool, ranking: Bool) {
            (JSONStore<[HistoryEntry]>("history.json").load(or: { [] }).contains { $0.url == url },
             JSONStore<RankingData>("commandbar.json").load(or: { RankingData() }).queriesToSelected.values.contains(url))
        }
        expect(onDisk(page) == (true, true), "the page is in both files before it is deleted")

        let held = JSONStore<HeldWrite>("held-write.json")
        held.save(HeldWrite(), delay: 0)
        HeldWrite.started.wait()
        store.deleteHistoryPage(page, profile: nil)
        expect(!HeldWrite.waitedOut && onDisk(page) == (true, true), "deleting returns before its write runs, without waiting for the queue")
        HeldWrite.release.signal()
        waitForPersistenceWrites()
        expect(onDisk(page) == (false, false), "history.json and commandbar.json no longer hold the page once the queue drains")

        store.deleteHistoryPage(other, profile: nil)
        store.saveAll()
        expect(onDisk(other) == (false, false), "quitting right after a delete leaves both files written without the page")
    }

    // promise: #1726
    /// An Arc import brings Arc's ⌘T memory: what was picked for each text typed in Arc's bar, in both of the fixture's
    /// profiles (StorableCommandBarAdditionalRanking.json), joins what Cra's bar learned, so "ma" leads to the mail page
    /// as it did in Arc. A text Cra already learned keeps Cra's pick, and a search's results page stays behind.
    @MainActor
    private static func arcImportBringsCommandBarPicks() throws {
        let plan = try ArcImporter.plan()
        expect(Set(plan.commandBarPicks.map(\.query)) == ["ma", "cal", "blog", "news", "weather", "docs", "tr"],
               "the plan has both Arc profiles' picks, from the fixture and not this Mac's Arc: \(plan.commandBarPicks.map(\.query))")
        let store = AppComposition(clock: ManualScheduler()).store
        // An earlier test's save can be in the data folder: this one counts from what its store loaded.
        let before = store.ranking.queriesToSelected
        store.recordQuerySelection(query: "News", url: "https://example.com/today/1")
        store.apply(plan, includeArchive: false, includeSettings: false)
        let arc = ["ma": "https://example.com/mail", "cal": "https://example.com/calendar", "blog": "https://example.com/blog",
                   "docs": "https://example.com/docs", "tr": "https://example.com/tracker"]
        let picks = store.ranking.queriesToSelected
        expect(arc.allSatisfy { picks[$0.key] == $0.value }, "Arc's page picks and its tab picks, as their pages, are Cra's bar's: \(picks)")
        expect(picks["news"] == "https://example.com/today/1", "a text Cra already learned keeps Cra's pick, not Arc's")
        expect(picks["weather"] == nil, "a search's results page stays behind")
        expect(picks.count == Set(before.keys).union(arc.keys).union(["news"]).count
               && before.allSatisfy { $0.key == "news" || picks[$0.key] == $0.value }, "and nothing else changes")
        store.flushSaves()
        // Only what every store that applied the fixture has: an earlier test's store saves commandbar.json 0.4 s after
        // its own import, and that save can land between this flush and the load (testing.md rule 7).
        let reloaded = AppComposition(clock: ManualScheduler()).store.ranking.queriesToSelected
        expect(arc.allSatisfy { reloaded[$0.key] == $0.value }, "commandbar.json has them, as Cra's own loader reads it")
    }

    // promise: #1726
    /// Importing Arc again adds no ⌘T pick: every text it brings is there already.
    @MainActor
    private static func secondArcImportAddsNoPicks() throws {
        let plan = try ArcImporter.plan()
        let store = AppComposition(clock: ManualScheduler()).store
        store.apply(plan, includeArchive: false, includeSettings: false)
        // Whatever an earlier test left in the data folder, each of the fixture's texts has a pick now.
        let between = store.ranking.queriesToSelected
        expect(["ma", "cal", "news", "docs", "blog", "tr"].allSatisfy { between[$0] != nil },
               "after the first import Cra's bar has the fixture's six page and tab picks: \(between.keys.sorted())")
        store.apply(plan, includeArchive: false, includeSettings: false)
        expect(store.ranking.queriesToSelected == between, "the second brings none")
        expect(store.adoptCommandBarPicks(plan.commandBarPicks) == 0, "and has nothing left to add")
        store.flushSaves()
    }

    // promise: #1726
    /// Without Arc's ranking file, or with a damaged one, the import goes on as before: its spaces come, no pick, no fault.
    @MainActor
    private static func arcImportWithoutRankingFile() throws {
        let sidebar = try Data(contentsOf: ArcImporter.supportDir.appendingPathComponent("StorableSidebar.json"))
        let file = try Data(contentsOf: ArcImporter.supportDir.appendingPathComponent("StorableCommandBarAdditionalRanking.json"))
        let faults = CraLog.faultCount
        for ranking in [nil, file.prefix(file.count / 2), Data("not json".utf8)] as [Data?] {
            let plan = try ArcImporter.plan(sidebar: sidebar, archive: nil, ranking: ranking)
            expect(plan.commandBarPicks.isEmpty && plan.spaces.map(\.title) == ["Home", "Work"],
                   "the spaces come and no pick (\(ranking.map { "\($0.count) bytes" } ?? "no file"))")
            let store = AppComposition(clock: ManualScheduler()).store
            let before = store.ranking.queriesToSelected
            let result = store.apply(plan, includeArchive: false, includeSettings: false)
            expect(result.spaces == 2 && store.ranking.queriesToSelected == before, "the import applies and the bar's picks stay as they were")
            store.flushSaves()
        }
        expect(CraLog.faultCount == faults, "and nothing is logged as a fault")
    }

    /// Dia's plan brings each tab's icon from its profiles' Favicons databases, here a copy of the
    /// fixture's sidebar beside a Favicons made for the test.
    @MainActor
    private static func diaIconsFromItsDatabase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-dia-icons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let userData = root.appendingPathComponent("User Data", isDirectory: true)
        makeChromiumUserData(userData, bookmarks: [], icons: [("https://example.com/", 21)])
        let fixture = DiaImporter.userData.appendingPathComponent("Profile 1", isDirectory: true)
        let profile = userData.appendingPathComponent("Profile 1", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        for name in ["tabs.db", "tabs.db-wal"] {
            try FileManager.default.copyItem(at: fixture.appendingPathComponent(name), to: profile.appendingPathComponent(name))
        }
        let plan = try DiaImporter.plan(secret: "cra-test-secret", userData: userData)
        let home = plan.spaces.first { $0.title == "Home" }
        expect(home?.favorites.first?.url == "https://example.com/mail" && pixelsWide(home?.favorites.first?.faviconPath) == 21,
               "a Dia tab comes with its host's icon from Dia's Favicons database")
    }

    // promise: #1913
    /// Dia's profiles become Cra profiles (GitHub #1913): Tests/Fixtures/DiaProfiles has Dia's first profile
    /// (Profile 1, "Personal") with Home and Work and a second one (Profile 3, "Side Project") with Side.
    /// Dia names even its only profile "Profile <n>", so the first one in Local State's order stays on Default.
    @MainActor
    private static func diaProfiles() throws {
        let fixture = DiaImporter.supportDir.deletingLastPathComponent().appendingPathComponent("DiaProfiles", isDirectory: true)
        let userData = fixture.appendingPathComponent("User Data", isDirectory: true)
        let plan = try DiaImporter.plan(secret: "cra-test-secret", supportDir: fixture, userData: userData)
        expect(plan.spaces.map(\.title) == ["Home", "Work", "Side"], "both Dia profiles' spaces come over")
        let side = plan.spaces.first { $0.title == "Side" }
        expect(plan.spaces.filter { $0.title != "Side" }.allSatisfy { $0.profile == nil && $0.historySource == "Profile 1" },
               "the first Dia profile's spaces stay on Default and bring its typed addresses")
        expect(side?.profile == ImportedProfile(folder: "Profile 3", name: "Side Project") && side?.pinned.compactMap(\.url) == ["https://example.com/side"],
               "a second Dia profile's space carries it, with Local State's name")

        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        let spaces = result.spaceIDs.compactMap { store.space($0) }
        let sideSpace = spaces.first { $0.title == "Side" }, home = spaces.first { $0.title == "Home" }
        expect(sideSpace?.profileID != nil && store.profile(sideSpace?.profileID)?.name == "Side Project" && home?.profileID == nil,
               "the import makes a Cra profile for Dia's second profile and puts its space on it, Home stays on Default")
        expect(result.profiles.craFolder(forSource: "Profile 3") != "Default", "Side's sign-ins go to that profile")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
        for id in result.spaceIDs { store.deleteSpace(id) }

        // Local State puts Profile 3 first: then Side is the one on Default.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-dia-profiles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.copyItem(at: fixture, to: root)
        let state = #"{"profile":{"info_cache":{"Profile 1":{"name":"Personal"},"Profile 3":{"name":"Side Project"}},"profiles_order":["Profile 3","Profile 1"]}}"#
        try Data(state.utf8).write(to: root.appendingPathComponent("User Data/Local State"))
        let swapped = try DiaImporter.plan(secret: "cra-test-secret", supportDir: root, userData: root.appendingPathComponent("User Data"))
        expect(swapped.spaces.first { $0.title == "Side" }?.profile == nil
               && swapped.spaces.first { $0.title == "Home" }?.profile == ImportedProfile(folder: "Profile 1", name: "Personal"),
               "the profile Dia lists first is the one that stays on Default")
    }

    /// Dia 1.55's encrypted sidebar (Tests/Fixtures/Dia, rebuilt by its make-fixture.py with the
    /// Safe Storage secret "cra-test-secret").
    @MainActor
    private static func diaImport() throws {
        expect(DiaImporter.isAvailable && DiaImporter.hasEncryptedSidebar, "a profile with tabs.db counts as Dia data")
        let plan = try DiaImporter.plan(secret: "cra-test-secret")
        expect(plan.spaces.map(\.title) == ["Home", "Work"], "Dia's spaces come over oldest first")
        let home = plan.spaces[0], work = plan.spaces[1]
        expect(home.theme?.colors.first == "#F8D558" && work.theme == nil, "a named Dia colour becomes a theme, neutral the default")
        expect(home.favorites.compactMap(\.url) == ["https://example.com/mail", "https://example.com/calendar"]
               && work.favorites.compactMap(\.url) == ["https://example.com/jira"], "each space keeps its own favorites")
        expect(home.pinned.map { $0.customTitle ?? $0.pageTitle } == ["Docs", "Reading"], "pinned tabs and folders in order, deleted ones left out")
        expect(home.pinned[0].pageTitle == "Docs page", "a renamed pinned tab keeps both titles")
        let reading = home.pinned[1]
        expect(reading.isFolder && reading.children.count == 2 && reading.children[1].isFolder
               && reading.children[1].children.compactMap(\.url) == ["https://example.com/read/deep"], "folders nest")
        expect(home.today.compactMap(\.url) == ["https://example.com/open", "https://example.com/left", "https://example.com/right",
                                                "file:///Users/me/notes.html", "javascript:void(document.title)", "chrome://settings/"],
               "open tabs come over whatever their address, a split as its tabs; a new tab page, about:blank and blob: left out")
        expect(work.pinned.count == 1 && work.pinned[0].customTitle == "Tools" && work.pinned[0].children.compactMap(\.url) == ["https://example.com/ci"],
               "edits still in the -wal come over")

        expect((try? DiaImporter.plan(secret: "wrong")) == nil,
               "a secret that opens no sidebar database fails instead of importing Dia's stale older files")
        expect((try? DiaImporter.plan())?.spaces.contains { $0.title == "Home" } == false, "without the secret nothing comes from the database")
        let legacy = try DiaImporter.plan()
        expect(legacy.favorites.compactMap(\.url) == ["https://example.com/mail", "chrome://settings/"],
               "Dia's older files: favorites whatever their address, about:blank and a new tab page left out")
        expect(legacy.spaces.first { $0.title == "Dia" }?.today.compactMap(\.url)
               == ["https://example.com/open", "file:///Users/me/notes.html", "javascript:void(document.title)", "chrome://settings/"],
               "Dia's older open tabs whatever their address; about:blank, a new tab page and blob: left out")
        expect(legacy.spaces.first { $0.title == "Reading" }?.pinned.compactMap(\.url)
               == ["https://example.com/read", "file:///Users/me/notes.html", "javascript:void(document.title)"],
               "a bookmarks bar folder keeps its file: and javascript: bookmarks, about:blank and blob: left out")
        expect(!legacy.spaces.contains { $0.title == "Blank" }, "a folder of only blank bookmarks is left out")

        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let result = composition.store.apply(plan, includeArchive: false, includeSettings: false)
        expect(result.spaces == 2 && result.folders == 3, "applying adds both spaces and their folders")
        // The space this import made, not the first one called Home: CI once found a space by that name it didn't expect.
        let homeSpace = result.spaceIDs.first.flatMap(composition.store.space)
        let open = homeSpace.map { composition.store.tabs(under: $0.todayContainerID) } ?? []
        let active = open.filter { $0.tab?.timeLastActiveAt == clock.now }.count
        expect(open.count == 6 && active == 6,
               "open tabs count as active at the import, so auto-archive doesn't take weeks-old Dia tabs at once "
                   + "(\(open.count) open in \(homeSpace?.title ?? "no space"), \(active) active at the import; spaces: "
                   + "\(composition.store.orderedSpaces.map { $0.title ?? "" }))")
        expect(composition.store.integrityProblems().isEmpty, "the imported sidebar is sound")
    }

    // MARK: Import reports

    /// After an import the tabs, favorites and archive tiles each read "N of M" of their own kind,
    /// on the base each showed before the import, so the numbers match. Arc's profile leaves
    /// nothing out, and a second import of it counts what Cra already has as copied, not as skipped.
    @MainActor
    private static func arcImportReport() throws {
        let plan = try ArcImporter.plan()
        let store = AppComposition(clock: ManualScheduler()).store
        let first = store.apply(plan, includeArchive: true, includeSettings: false)
        let pinnedAndToday = plan.spaces.reduce(0) { $0 + $1.itemCount }
        expect(first.report[.tabs] == ImportReport(.tabs, copied: pinnedAndToday) && first.report[.tabs].summary == "\(pinnedAndToday) of \(pinnedAndToday) tabs",
               "the tabs tile counts the pinned and Today tabs, as before the import")
        let download = ImportSkip(title: "Download", url: "blob:https://example.com/5f1c", reason: .onlyInItsBrowser, kind: .archive)
        expect(first.report[.archive] == ImportReport(.archive, copied: 2, skipped: [download]) && first.report[.archive].summary == "2 of 3 tabs",
               "the archive tile counts the archive, its blob: tab listed")
        // Work's profile has no favorites of its own, so it shows Default's: Arc holds two favorites.
        expect(plan.spaces.allSatisfy { $0.favorites.count == 2 } && first.report[.favorites] == ImportReport(.favorites, copied: 2),
               "a space borrowing another profile's favorites counts them in that list, once, as Arc holds them")
        let again = store.apply(plan, includeArchive: true, includeSettings: false)
        expect(again.archived == 0, "the second import finds the archive already in Cra")
        expect(again.report == first.report, "and counts it as copied: the same N of N, nothing listed")
        for id in first.spaceIDs + again.spaceIDs { store.deleteSpace(id) }

        // Favorites that belong to no space go to the focused one, where the second import finds them.
        var favorites = ImportPlan(source: "Arc")
        favorites.favorites = plan.spaces[0].favorites
        _ = store.apply(favorites, includeArchive: false, includeSettings: false)
        let twice = store.apply(favorites, includeArchive: false, includeSettings: false)
        expect(twice.tabs == 0 && twice.report[.favorites] == ImportReport(.favorites, copied: favorites.favorites.count),
               "favorites Cra already has count as copied, not as skipped")
    }

    /// Two Arc spaces on one profile share its favorites: the favorites tile counts the profile's
    /// two, not two per space.
    @MainActor
    private static func arcSpacesOnOneProfileCountTheirFavoritesOnce() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var spaces = containers[main]["spaces"] as! [Any]
        let work = spaces.firstIndex { ($0 as? String) == "work" }! + 1
        var space = spaces[work] as! [String: Any]
        space["profile"] = ["default": true]
        spaces[work] = space
        containers[main]["spaces"] = spaces
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))
        expect(plan.spaces.map(\.profile) == [nil, nil] && plan.spaces.allSatisfy { $0.favorites.compactMap(\.url) == ["https://example.com/mail", "https://example.com/calendar"] },
               "both spaces are on Default and carry its favorites")
        expect(plan.report(includeArchive: false)[.favorites].summary == "2 of 2 favorites", "the tile reads the profile's two")
        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        expect(result.report[.favorites] == ImportReport(.favorites, copied: 2), "and so does the import")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    // promise: #1726
    /// Cra takes as many of Arc's archived tabs as its own archive keeps (ArchiveLimit, #614), newest first, as the
    /// Crest import does. It took the newest 1500, a cut from when the archive kept 2,000 (before #614; #1726).
    /// The older ones are listed, and only when the archive comes over. The whole lot goes in newest first, and a
    /// second import finds it already there.
    @MainActor
    private static func arcArchiveBeyondTheArchiveLimitIsListed() throws {
        let sidebar = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json"))
        let entries: [[String: Any]] = (0...ArchiveLimit.kept).map { i in
            ["sidebarItem": ["id": "old-\(i)", "data": ["tab": ["savedURL": "https://example.com/old/\(i)", "savedTitle": "Old \(i)"]]],
             "reason": "auto", "archivedAt": 700000000.0 + Double(i)]
        }
        let plan = try ArcImporter.plan(sidebar: sidebar, archive: JSONSerialization.data(withJSONObject: ["items": entries]))
        expect(plan.archive.count == ArchiveLimit.kept
               && plan.archiveSkipped == [ImportSkip(title: "Old 0", url: "https://example.com/old/0", reason: .olderArchive(limit: ArchiveLimit.kept), kind: .archive)],
               "only the oldest archived tab past the archive's \(ArchiveLimit.kept) is listed as left out "
                   + "(\(plan.archive.count) kept, \(plan.archiveSkipped.count) left out)")
        var archiveOnly = ImportPlan(source: "Arc")
        archiveOnly.archiveSkipped = plan.archiveSkipped
        let store = AppComposition(clock: ManualScheduler()).store
        expect(!store.apply(archiveOnly, includeArchive: false, includeSettings: false).report[.archive].isShown,
               "without the archive its skipped tabs aren't listed")
        let archiveKept = store.apply(archiveOnly, includeArchive: true, includeSettings: false).report
        expect(archiveKept[.archive].isShown && archiveKept[.archive].skipped == plan.archiveSkipped && archiveKept[.archive].skipped.first?.kind == .archive,
               "with the archive and no space picked, they are on the archive tile")

        store.clearArchive()  // an earlier test's saved archive (Arc's example.com/old/1) would be found already there
        let first = store.apply(plan, includeArchive: true, includeSettings: false)
        expect(first.archived == ArchiveLimit.kept && store.archive.count == ArchiveLimit.kept,
               "every kept tab goes into the archive (\(first.archived) imported, \(store.archive.count) in it)")
        expect(zip(store.archive, store.archive.dropFirst()).allSatisfy { $0.archivedAt >= $1.archivedAt }
               && store.archive.first?.item.tab?.url == "https://example.com/old/\(ArchiveLimit.kept)",
               "the archive reads newest first after the import")
        let again = store.apply(plan, includeArchive: true, includeSettings: false)
        expect(again.archived == 0 && store.archive.count == ArchiveLimit.kept,
               "a second import adds none of them again (\(again.archived) imported)")
        for id in first.spaceIDs + again.spaceIDs { store.deleteSpace(id) }
    }

    /// A tab someone put in Arc's GitHub live folder by hand stands for no pull request: the live
    /// folder refills itself and leaves it out, and the list says so.
    @MainActor
    private static func arcTabThatIsNoLiveItemIsListed() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        func item(_ id: String, children: [String] = [], data: [String: Any]) -> [Any] {
            [id, ["id": id, "childrenIds": children, "createdAt": 800000000.0, "data": data] as [String: Any]]
        }
        let pr = "https://github.com/example/app/pull/1"
        items += item("work-prs", children: ["work-pr1", "work-notes", "work-group"],
                      data: ["list": ["automaticLiveFolderData": ["dataSource": ["github": [String: Any]()]]]])
        items += item("work-pr1", data: ["tab": ["savedURL": pr, "savedTitle": "Pull 1", "liveItemID": ["url": ["_0": pr]]]])
        items += item("work-notes", data: ["tab": ["savedURL": "https://example.com/notes", "savedTitle": "Notes"]])
        items += item("work-group", children: ["work-deep"], data: ["list": [String: Any]()])
        items += item("work-deep", data: ["tab": ["savedURL": "https://example.com/deep", "savedTitle": "Deep"]])
        let pinned = items.firstIndex { ($0 as? String) == "work-pinned" }! + 1
        var container = items[pinned] as! [String: Any]
        container["childrenIds"] = ["work-prs"]
        items[pinned] = container
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))

        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        let tabs = plan.spaces.reduce(0) { $0 + $1.itemCount }
        expect(result.report[.tabs].skipped == [ImportSkip(title: "Notes", url: "https://example.com/notes", reason: .notALiveItem),
                                                ImportSkip(title: "Deep", url: "https://example.com/deep", reason: .notALiveItem)],
               "the hand-added tab, and the tab in a hand-added folder, are listed as no item of the live folder")
        expect(result.report[.tabs].total == tabs && result.report[.tabs].copied == tabs - 2, "and count in the total only")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    /// Dia's archive takes web pages only (Tests/Fixtures/Dia/StorableAutoArchive.json has a
    /// chrome:// one): the page is listed when the archive comes over.
    @MainActor
    private static func diaImportReport() throws {
        let plan = try DiaImporter.plan(secret: "cra-test-secret")
        expect(plan.archive.map(\.url) == ["https://example.com/archived"]
               && plan.archiveSkipped == [ImportSkip(title: "Settings", url: "chrome://settings/", reason: .notAWebPage, kind: .archive)],
               "a chrome:// page in Dia's archive is left out and listed; its blank and new tab pages were never tabs")
        let store = AppComposition(clock: ManualScheduler()).store
        let without = store.apply(plan, includeArchive: false, includeSettings: false)
        expect(!without.report[.archive].isShown
               && without.report[.tabs].skipped == [ImportSkip(title: "Odd 4", url: "blob:https://example.com/5f1c", reason: .onlyInItsBrowser)],
               "without the archive, only the sidebar's blob: tab is listed")
        let with = store.apply(plan, includeArchive: true, includeSettings: false)
        expect(with.report[.archive] == ImportReport(.archive, copied: 1, skipped: plan.archiveSkipped)
               && with.report[.archive].summary == "1 of 2 tabs", "with it, the archive tile lists its chrome:// page")
        expect(with.report[.tabs] == without.report[.tabs], "and the tabs tile stays as it was")
        var noSpaces = plan
        noSpaces.spaces = []
        expect(plan.report(includeArchive: true)[.archive].isShown && noSpaces.report(includeArchive: true)[.archive].skipped == plan.archiveSkipped,
               "with every space left out, the archive tile still shows its skipped page")
        for id in without.spaceIDs + with.spaceIDs { store.deleteSpace(id) }
    }

    /// A skip for a tab or bookmark at Cra's own cra: address, which an import leaves behind (#742).
    private static func cra(_ title: String, _ url: String, _ kind: ImportKind = .tabs) -> ImportSkip {
        ImportSkip(title: title, url: url, reason: .craAddress, kind: kind)
    }

    /// Ardia's cra: tab and blob: tab (Tests/Fixtures/Ardia) are listed; its empty new tab and blank
    /// page were never tabs, and its other addresses come over (#742).
    @MainActor
    private static func ardiaImportReport() throws {
        let plan = try ArdiaImporter.plan()
        let download = ImportSkip(title: "Download", url: "blob:https://design.example.com/5f1c", reason: .onlyInItsBrowser)
        expect(plan.spaces.map(\.skipped) == [[cra("Cra Settings", "cra://settings")], [download], []],
               "Ardia's cra: tab and blob: tab are listed in their spaces, nothing else")
        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        let tabs = plan.spaces.reduce(0) { $0 + $1.itemCount }
        expect(result.report[.tabs].copied == tabs && result.report[.tabs].summary == "\(tabs) of \(tabs + 2) tabs", "two short of the total")
        var picked = plan
        picked.spaces.removeFirst()
        let others = store.apply(picked, includeArchive: false, includeSettings: false)
        expect(others.report[.tabs].skipped == [download], "a space not picked lists nothing of its own")
        for id in result.spaceIDs + others.spaceIDs { store.deleteSpace(id) }
    }

    /// Yab's about:blank tab (Tests/Fixtures/Yab/session.json) is a blank page, never a tab: nothing
    /// is listed.
    private static func yabImportReport() throws {
        let plan = try YabImporter.plan(supportDir: YabImporter.supportDir, pinsInEverySpace: false)
        expect(plan.spaces.allSatisfy(\.skipped.isEmpty), "Yab's blank page is not listed")
    }

    /// The favorites tile counts favorites as the source holds them: two Yab
    /// spaces that each own a github.com tile bring two, the shared tiles every space shows bring
    /// theirs once. Both spaces here sign in on one Chromium profile.
    private static func yabFavoritesCountAsYabHoldsThem() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-yab-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let work = "4D3C2B1A-0000-4000-8000-0000000000AA"
        func write(_ name: String, _ json: Any) throws { try JSONSerialization.data(withJSONObject: json).write(to: dir.appendingPathComponent(name)) }
        let tiles: [[String: Any]] = [["id": "g", "url": "https://github.com/", "title": "GitHub", "pin": "G"],
                                      ["id": "c", "url": "cra://settings", "title": "Cra Settings", "pin": "C"]]
        try write("spaces.json", [["id": YabImporter.firstID, "name": "Personal"], ["id": work, "name": "Work"]])
        try write("session.json", ["tabs": tiles + [["id": "n", "url": "https://news.example.com/", "title": "News"]]])
        try write("session-\(work).json", ["tabs": tiles + [["id": "d", "url": "https://design.example.com/", "title": "Design"]]])
        try write("session-\(YabImporter.sharedPinsID).json", ["tabs": tiles])
        let settings = cra("Cra Settings", "cra://settings", .favorites)

        let own = try YabImporter.plan(supportDir: dir, pinsInEverySpace: false).report(includeArchive: false)[.favorites]
        expect(own.copied == 2 && own.skipped == [settings, settings], "each space's own tiles count for that space: 2 GitHub tiles, 2 rows")
        let shared = try YabImporter.plan(supportDir: dir, pinsInEverySpace: true).report(includeArchive: false)[.favorites]
        expect(shared.copied == 1 && shared.skipped == [settings], "the shared tiles count once, though every space shows them")
    }

    // promise: #2107
    /// A Yab space on the first space's sign-ins brings its history from the shared Chromium folder,
    /// `space-<physical>` (from `<firstID>-shared.json`, else the first space's id), not from the empty
    /// `Default` Yab leaves unused (#2107). A space with sign-ins of its own reads its own folder.
    private static func yabSharedSpacesReadTheSharedHistory() throws {
        let plan = try YabImporter.plan(supportDir: YabImporter.supportDir, pinsInEverySpace: nil)
        expect(plan.spaces.map(\.historySource)
               == ["space-\(YabImporter.firstID)", "space-9C6B1E52-3D1F-4C2B-8E37-5A0F1D2C3B4A"],
               "the shared space reads space-<first id> without a receipt; Work reads its own folder")

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-yab-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("ChromiumProfiles"), withIntermediateDirectories: true)
        func write(_ name: String, _ json: Any) throws { try JSONSerialization.data(withJSONObject: json).write(to: dir.appendingPathComponent(name)) }
        let physical = "7E1D0C9B-0000-4000-8000-0000000000CC"
        try write("spaces.json", [["id": YabImporter.firstID, "name": "Personal", "ownSignIns": false],
                                  ["id": "4D3C2B1A-0000-4000-8000-0000000000AA", "name": "Work", "ownSignIns": false]])
        try fm.createDirectory(at: dir.appendingPathComponent("Chromium/Default"), withIntermediateDirectories: true)
        let before = try YabImporter.plan(supportDir: dir, pinsInEverySpace: nil).spaces.map(\.historySource)
        expect(before == ["Default", "Default"],
               "without a shared folder on disk, the history stays on Default")
        try fm.createDirectory(at: dir.appendingPathComponent("Chromium/space-\(physical)"), withIntermediateDirectories: true)
        try write("ChromiumProfiles/\(YabImporter.firstID)-shared.json",
                  ["physical": physical.lowercased(), "shared": true, "logical": YabImporter.firstID])
        let after = try YabImporter.plan(supportDir: dir, pinsInEverySpace: nil).spaces.map(\.historySource)
        expect(after == ["space-\(physical)", "space-\(physical)"],
               "every space on the shared sign-ins reads the folder the receipt names")
    }

    // promise: #2108
    /// Yab's own history.json (Tests/Fixtures/Yab) is written into a file of the shape the engine reads, its times turned
    /// into Chromium's; nothing without one.
    private static func yabOwnHistoryIsCopiedForTheEngine() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-yab-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("Default.\(UUID().uuidString).sqlite")
        expect(ImportSource.Kind.yab.copyOwnHistory(dataDir: YabImporter.userData, to: file), "Yab's history.json is copied")
        let rows = SQLiteSnapshot(copying: file)?.rows(WholeHistoryImport.engineQuery) ?? []
        expect(rows.map { "\($0["url"] ?? "") \($0["title"] ?? "") \($0["visit_count"] ?? "") \($0["typed_count"] ?? "") \($0["last_visit_time"] ?? "")" }
               == ["https://yab.example.com/older Yab Older 9 0 13348627200000000",
                   "https://yab.example.com/from-chrome Yab From Chrome 1 0 13348540800250000"],
               "the engine reads both pages, the newest first, at Chromium's times")
        expect(!fm.fileExists(atPath: file.appendingPathExtension("part").path), "no half-written file is left")
        let none = dir.appendingPathComponent("none.sqlite")
        expect(!ImportSource.Kind.yab.copyOwnHistory(dataDir: dir.appendingPathComponent("Chromium"), to: none)
               && !fm.fileExists(atPath: none.path), "a Yab without history.json writes nothing")
        expect(!ImportSource.Kind.arc.copyOwnHistory(dataDir: YabImporter.userData, to: none), "only Yab keeps a history of its own")
    }

    /// Arc's cra: tab, favorite and archived tab are listed, each on its own tile.
    private static func arcCraAddressesAreListed() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        func add(_ id: String, _ url: String, _ title: String, to container: String) {
            items += [id, ["id": id, "childrenIds": [String](), "createdAt": 800000000.0, "data": ["tab": ["savedURL": url, "savedTitle": title]]] as [String: Any]]
            let at = items.firstIndex { ($0 as? String) == container }! + 1
            var c = items[at] as! [String: Any]
            c["childrenIds"] = (c["childrenIds"] as? [String] ?? []) + [id]
            items[at] = c
        }
        add("home-cra", "cra://settings", "Cra Settings", to: "home-today")
        add("fav-cra", "cra://downloads", "Downloads", to: "fav")
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let archive = ["items": [["sidebarItem": ["id": "old-cra", "data": ["tab": ["savedURL": "cra://history", "savedTitle": "History"]]],
                                  "reason": "auto", "archivedAt": 700000000.0]]]
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root), archive: JSONSerialization.data(withJSONObject: archive))
        let report = plan.report(includeArchive: true)
        expect(report[.tabs].skipped == [cra("Cra Settings", "cra://settings")], "a cra: tab is listed on the tabs tile")
        expect(plan.skipped.isEmpty && report[.favorites].skipped.map(\.url) == ["cra://downloads"] && report[.favorites].total == 3,
               "a cra: favorite on the favorites tile, once, though Home and Work both show Default's Top Apps")
        expect(report[.archive].skipped == [cra("History", "cra://history", .archive)], "a cra: archived tab on the archive tile")
        expect(plan.selecting(spaces: [1], favorites: true).report(includeArchive: false)[.favorites].skipped.map(\.url) == ["cra://downloads"]
               && !plan.selecting(spaces: [], favorites: true).report(includeArchive: false)[.favorites].isShown,
               "it shows with a space that shows its list, and not with none picked")

        // Work's profile with Top Apps of its own, holding the same cra: favorite: Arc holds two.
        let work: [String: Any] = ["custom": ["_0": ["directoryBasename": "Profile 2", "machineID": "fixture-machine"]]]
        items += ["fav2", ["id": "fav2", "childrenIds": ["fav2-cra"], "createdAt": 800000000.0,
                           "data": ["itemContainer": ["containerType": ["topApps": ["_0": work]]]]] as [String: Any]]
        items += ["fav2-cra", ["id": "fav2-cra", "childrenIds": [String](), "createdAt": 800000000.0,
                               "data": ["tab": ["savedURL": "cra://downloads", "savedTitle": "Downloads"]]] as [String: Any]]
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let two = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root), archive: nil).report(includeArchive: false)[.favorites]
        expect(two.skipped.map(\.url) == ["cra://downloads", "cra://downloads"], "a left-out favorite counts once per Top Apps container")
    }

    /// Dia's sidebar database (a plain one made here, in tabs.db's schema): a cra: tab is listed, a
    /// cra: favorite on the favorites tile.
    private static func diaSidebarCraAddressesAreListed() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cra-dia-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        sqlite3_exec(db, """
            CREATE TABLE spaces (id TEXT PRIMARY KEY, title TEXT, creation_date DATE, theme TEXT);
            CREATE TABLE nodes (id INTEGER PRIMARY KEY, kind TEXT, entity_id TEXT, parent_id INTEGER, "order" INTEGER, deleted_at DATETIME, space_id TEXT);
            CREATE TABLE tabs (id TEXT PRIMARY KEY, node_id INTEGER, creation_date DATE);
            CREATE TABLE tab_groups (id TEXT PRIMARY KEY, node_id INTEGER, title TEXT);
            CREATE TABLE content_panes (id TEXT PRIMARY KEY, node_id INTEGER, custom_title TEXT);
            CREATE TABLE web_contents (id INTEGER PRIMARY KEY, content_pane_id TEXT, url TEXT, title TEXT);
            INSERT INTO spaces VALUES ('home', 'Home', '2026-10-01 08:00:00.000', 'neutral');
            INSERT INTO nodes VALUES (1, 'window', 'w', NULL, 0, NULL, 'home'), (2, 'tab', 't-2', 1, 0, NULL, 'home'), (3, 'content_pane', 'p-3', 2, 0, NULL, 'home'),
                (4, 'tab', 't-4', 1, 1, NULL, 'home'), (5, 'content_pane', 'p-5', 4, 0, NULL, 'home'),
                (6, 'favorites', 'f', NULL, 1, NULL, 'home'), (7, 'tab', 't-7', 6, 0, NULL, 'home'), (8, 'content_pane', 'p-8', 7, 0, NULL, 'home');
            INSERT INTO content_panes VALUES ('p-3', 3, NULL), ('p-5', 5, NULL), ('p-8', 8, NULL);
            INSERT INTO web_contents (content_pane_id, url, title) VALUES ('p-3', 'https://example.com/open', 'Open'),
                ('p-5', 'cra://settings', 'Cra Settings'), ('p-8', 'cra://downloads', 'Downloads');
            """, nil, nil, nil)
        sqlite3_close(db)
        let spaces = SQLiteSnapshot(copying: file).map(DiaSidebar.spaces(in:)) ?? []
        expect(spaces.first?.today.compactMap(\.url) == ["https://example.com/open"], "Dia's web page comes over")
        expect(spaces.first?.skipped == [cra("Downloads", "cra://downloads", .favorites), cra("Cra Settings", "cra://settings")],
               "its cra: favorite and cra: tab are listed, each on its own tile")
    }

    /// Dia's files from before 1.55 (a copy of Tests/Fixtures/Dia with cra: entries added): its open
    /// tabs and favorites, and its bookmarks bar, list what they leave out, each on its tile.
    private static func diaLegacyLeftOutAreListed() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-dia-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.copyItem(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Dia"), to: dir)
        func tab(_ url: String, _ title: String) -> [String: Any] {
            ["contents": [["variant": ["webContent": ["_0": ["url": url, "title": title]]]]], "creationDate": 800000000.0]
        }
        let containers = dir.appendingPathComponent("StorableProfileContainers.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: containers)) as! [String: Any]
        var list = root["containers"] as! [[String: Any]]
        list[0]["tabs"] = (list[0]["tabs"] as! [Any]) + [tab("cra://downloads", "Downloads")]
        list[1]["tabs"] = (list[1]["tabs"] as! [Any]) + [tab("cra://settings", "Cra Settings")]
        root["containers"] = list
        try JSONSerialization.data(withJSONObject: root).write(to: containers)
        let bookmarksFile = dir.appendingPathComponent("User Data/Profile 1/Bookmarks")
        var bookmarks = try JSONSerialization.jsonObject(with: Data(contentsOf: bookmarksFile)) as! [String: Any]
        var roots = bookmarks["roots"] as! [String: Any], bar = roots["bookmark_bar"] as! [String: Any]
        var kids = bar["children"] as! [[String: Any]]
        kids[0]["children"] = (kids[0]["children"] as! [Any]) + [["type": "url", "name": "History", "url": "cra://history"]]
        kids.append(["type": "url", "name": "Extensions", "url": "cra://extensions"])
        bar["children"] = kids
        roots["bookmark_bar"] = bar
        bookmarks["roots"] = roots
        try JSONSerialization.data(withJSONObject: bookmarks).write(to: bookmarksFile)

        let plan = try DiaImporter.plan(supportDir: dir, userData: dir.appendingPathComponent("User Data"))
        let download = ImportSkip(title: "Download", url: "blob:https://example.com/5f1c", reason: .onlyInItsBrowser)
        let all = plan.report(includeArchive: false)
        expect(all[.favorites].skipped == [cra("Downloads", "cra://downloads", .favorites), cra("Extensions", "cra://extensions", .favorites)]
               && Set(all[.tabs].skipped.map(\.url)) == ["blob:https://example.com/5f1c", "cra://settings", "cra://history"] && all[.tabs].skipped.count == 4,
               "a favorite and the bar's own bookmark go on the favorites tile, open tabs and folders' bookmarks on the tabs tile")
        let dia = plan.spaces.firstIndex { $0.title == "Dia" }, reading = plan.spaces.firstIndex { $0.title == "Reading" }
        expect(dia.map { plan.spaces[$0].skipped } == [download, cra("Cra Settings", "cra://settings")]
               && reading.map { plan.spaces[$0].skipped } == [download, cra("History", "cra://history")],
               "the open tabs' rows go with the Dia space, a folder's with the space it becomes")
        let nothing = plan.selecting(spaces: [], favorites: false).report(includeArchive: false)
        expect(!nothing[.tabs].isShown && !nothing[.favorites].isShown, "with no space and no favorites picked, nothing is listed")
    }

    /// Chrome's file: bookmark and its other addresses come over (#742); its new tab page and closed
    /// tab were never tabs. A cra: bookmark or tab is listed. A session or Bookmarks file that can't
    /// be read is one row.
    @MainActor
    private static func chromiumImportReport() {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Chromium")
        let plan = (try? ChromiumImporter.plan(browser: "Chrome", userData: fixtures)) ?? ImportPlan(source: "Chrome")
        let download = ImportSkip(title: "Download", url: "blob:https://example.com/5f1c", reason: .onlyInItsBrowser)
        expect(plan.spaces.count == 1 && plan.spaces.first?.skipped == [download, download],
               "Chrome's blob: bookmark and blob: tab are listed; its new tab page, blank page and closed tab are not")

        // SNSS version 1: one tab at a cra: address. Pickles: uint32 payload size, then 4-byte aligned fields.
        func pickle(_ fields: [Data]) -> Data { let body = fields.reduce(Data(), +); return le32(UInt32(body.count)) + body }
        func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        func string(_ s: String) -> Data { let d = Data(s.utf8); return le32(UInt32(d.count)) + d + Data(count: (4 - d.count % 4) % 4) }
        func string16(_ s: String) -> Data {
            let units = Array(s.utf16), d = units.reduce(Data()) { $0 + withUnsafeBytes(of: $1.littleEndian) { Data($0) } }
            return le32(UInt32(units.count)) + d + Data(count: (4 - d.count % 4) % 4)
        }
        func command(_ id: UInt8, _ body: Data) -> Data { withUnsafeBytes(of: UInt16(body.count + 1).littleEndian) { Data($0) } + Data([id]) + body }
        let session = Data("SNSS".utf8) + le32(1)
            + command(6, pickle([le32(7), le32(0), string("cra://settings"), string16("Cra Settings")]))
            + command(7, le32(7) + le32(0))
        var rows: [ImportSkip] = []
        _ = ChromiumImporter.parseSession(session, file: "Session_8") { rows.append($0) }
        expect(rows == [cra("Cra Settings", "cra://settings")], "a cra: tab in the session is listed")
        rows = []
        _ = ChromiumImporter.parseSession(Data("SNSS".utf8) + Data([4, 0, 0, 0]) + Data(repeating: 1, count: 16), file: "Session_9") { rows.append($0) }
        expect(rows == [.unreadable("Open tabs", file: "Session_9")], "an encrypted session is one row")

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-unreadable-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try? fm.createDirectory(at: root.appendingPathComponent("Default"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("Profile 1"), withIntermediateDirectories: true)
        try? Data(#"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Docs","url":"https://docs.example.com/"},{"type":"url","name":"Cra Settings","url":"cra://settings"}]}}}"#.utf8)
            .write(to: root.appendingPathComponent("Profile 1/Bookmarks"))
        let bookmarks = root.appendingPathComponent("Default/Bookmarks")
        try? Data("{not json".utf8).write(to: bookmarks)
        let broken = (try? ChromiumImporter.plan(browser: "Chrome", userData: root)) ?? ImportPlan(source: "Chrome")
        expect(broken.spaces.map(\.skipped) == [[cra("Cra Settings", "cra://settings")]], "a cra: bookmark is listed in its profile's space")
        expect(broken.skipped == [.unreadable("Bookmarks", file: bookmarks.path)],
               "a damaged Bookmarks file is one row, kept though the profile brings no space")
        var noSpaces = broken
        noSpaces.spaces = []
        expect(noSpaces.report(includeArchive: false)[.tabs].isShown, "with no space to import, the tabs tile still shows, for the row")
        let result = AppComposition(clock: ManualScheduler()).store.apply(noSpaces, includeArchive: false, includeSettings: false)
        expect(result.report[.tabs].skipped == broken.skipped && result.report[.tabs].summary == "No tabs", "the row shows without a count")
    }

    /// A Firefox or Zen profile in a temporary folder: profiles.ini and the given files.
    private static func firefoxProfile(_ files: [String: Data]) -> (root: URL, profile: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-firefox-\(UUID().uuidString)", isDirectory: true)
        let profile = root.appendingPathComponent("abc.default-release", isDirectory: true)
        try? fm.createDirectory(at: profile.appendingPathComponent("sessionstore-backups"), withIntermediateDirectories: true)
        try? Data("[Profile0]\nName=default-release\nIsRelative=1\nPath=abc.default-release\nDefault=1\n".utf8)
            .write(to: root.appendingPathComponent("profiles.ini"))
        fm.createFile(atPath: profile.appendingPathComponent("places.sqlite").path, contents: Data())
        for (name, data) in files { try? data.write(to: profile.appendingPathComponent(name)) }
        return (root, profile)
    }

    /// Firefox's cra: and place: bookmarks and cra: and blob: tabs are listed; a session store that
    /// can't be read is one row.
    private static func firefoxImportReport() {
        let session = (try? mozLz4(["windows": [["tabs": [
            ["entries": [["url": "https://example.com/open", "title": "Open"]], "index": 1],
            ["entries": [["url": "cra://history", "title": "History"]], "index": 1],
            ["entries": [["url": "blob:https://example.com/5f1c", "title": "Download"]], "index": 1],
        ]]]])) ?? Data()
        let (root, profile) = firefoxProfile(["sessionstore.jsonlz4": session])
        defer { try? FileManager.default.removeItem(at: root) }
        var db: OpaquePointer?
        sqlite3_open(profile.appendingPathComponent("places.sqlite").path, &db)
        sqlite3_exec(db, """
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, dateAdded INTEGER, guid TEXT);
            INSERT INTO moz_places VALUES (1, 'https://example.com/docs', 'Docs'), (2, 'cra://settings', NULL), (3, 'place:sort=8&maxResults=10', NULL);
            INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 'root________'), (2, 2, NULL, 1, 0, 'toolbar', 0, 'toolbar_____'),
                (3, 1, 1, 2, 0, 'Docs', 0, 'b1'), (4, 1, 2, 2, 1, 'Cra Settings', 0, 'b2'), (5, 1, 3, 2, 2, 'Most Visited', 0, 'b3');
            """, nil, nil, nil)
        sqlite3_close(db)
        let plan = (try? FirefoxImporter.plan(browser: "Firefox", root: root)) ?? ImportPlan(source: "Firefox")
        expect(plan.spaces.first?.pinned.map(\.url) == ["https://example.com/docs"] && plan.spaces.first?.today.map(\.url) == ["https://example.com/open"],
               "Firefox's web pages come over")
        expect(plan.spaces.first?.skipped == [cra("Cra Settings", "cra://settings"),
                                              ImportSkip(title: "Most Visited", url: "place:sort=8&maxResults=10", reason: .onlyInItsBrowser),
                                              cra("History", "cra://history"),
                                              ImportSkip(title: "Download", url: "blob:https://example.com/5f1c", reason: .onlyInItsBrowser)],
               "its cra: bookmark, place: query, cra: tab and blob: tab are listed")

        let (brokenRoot, brokenProfile) = firefoxProfile(["sessionstore.jsonlz4": Data("mozLz40\0garbage".utf8)])
        defer { try? FileManager.default.removeItem(at: brokenRoot) }
        var rows: [ImportSkip] = []
        _ = FirefoxImporter.openTabs(profile: brokenProfile) { rows.append($0) }
        expect(rows == [.unreadable("Open tabs", file: brokenProfile.appendingPathComponent("sessionstore.jsonlz4").path)],
               "a session store that can't be read is one row")
    }

    /// Zen's cra: tab is listed, its cra: Essential on the favorites tile; its empty and glance tabs
    /// were never tabs.
    private static func zenImportReport() {
        let sidebar = (try? mozLz4(["spaces": [["uuid": "s1", "name": "Home", "position": 0], ["uuid": "s2", "name": "Work", "position": 1]], "folders": [], "tabs": [
            ["zenWorkspace": "s2", "entries": [["url": "https://example.com/b", "title": "B"]], "index": 1],
            ["zenWorkspace": "s1", "entries": [["url": "https://example.com/a", "title": "A"]], "index": 1],
            ["zenWorkspace": "s1", "entries": [["url": "cra://downloads", "title": "Downloads"]], "index": 1],
            ["zenWorkspace": "s1", "zenEssential": true, "entries": [["url": "cra://settings", "title": "Cra Settings"]], "index": 1],
            ["zenWorkspace": "s1", "zenIsEmpty": true, "entries": [["url": "about:blank", "title": ""]], "index": 1],
            ["zenWorkspace": "s1", "zenIsGlance": true, "entries": [["url": "cra://history", "title": "History"]], "index": 1],
        ]])) ?? Data()
        let (root, _) = firefoxProfile(["zen-sessions.jsonlz4": sidebar])
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = (try? ZenImporter.plan(root: root)) ?? ImportPlan(source: "Zen")
        expect(plan.spaces.first?.today.map(\.url) == ["https://example.com/a"], "Zen's web page comes over")
        let settings = cra("Cra Settings", "cra://settings", .favorites)
        expect(plan.spaces.first?.skipped == [cra("Downloads", "cra://downloads"), settings],
               "its cra: tab is listed on the tabs tile, its cra: Essential on the favorites tile, the empty and glance tabs nowhere")
        var work = plan
        work.spaces.removeFirst()
        expect(work.spaces.map(\.title) == ["Work"] && work.report(includeArchive: false)[.favorites].skipped == [settings],
               "the Essentials come with every space, and so does the row of the one left out")
        expect(plan.report(includeArchive: false)[.favorites].skipped == [settings], "listed once with both spaces picked")
    }

    // promise: #1853
    /// Zen 1.25's session file (Tests/Fixtures/Zen: spaces with braced uuids and a default container, tabs pointing at
    /// them by zenWorkspace, Essentials by userContextId and no workspace): each workspace comes as its own space with
    /// its pinned tabs. With "separate Essentials" on (zen.workspaces.separate-essentials in prefs.js) a workspace's
    /// Essentials are its container's, as Zen shows them (ZenSpaceManager: those matching its containerTabId, or,
    /// without one, those in no workspace's container); they were all put on every space. With it off, Zen shows
    /// every Essential everywhere, and so does Cra.
    private static func zenWorkspacesComeAsTheirOwnSpaces() {
        let fm = FileManager.default
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Zen")
        for separate in [true, false] {
            let root = fm.temporaryDirectory.appendingPathComponent("cra-zen-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: root) }
            try? fm.copyItem(at: fixture, to: root)
            if !separate {
                let prefs = root.appendingPathComponent("abc.default-release/prefs.js")
                let text = (try? String(contentsOf: prefs, encoding: .utf8)) ?? ""
                try? text.replacingOccurrences(of: "separate-essentials\", true", with: "separate-essentials\", false")
                    .write(to: prefs, atomically: true, encoding: .utf8)
            }
            let plan = (try? ZenImporter.plan(root: root)) ?? ImportPlan(source: "Zen")
            expect(plan.spaces.map(\.title) == ["Personal", "Reconstruct", "Gilles"], "a space per workspace: \(plan.spaces.map(\.title))")
            guard plan.spaces.count == 3 else { continue }
            expect(plan.spaces.map { $0.pinned.compactMap(\.url) } == [["https://notes.example.com/"], ["https://repo.example.com/"],
                                                                     ["https://board.example.com/"]],
                   "each workspace's pinned tabs pinned in its space: \(plan.spaces.map { $0.pinned.compactMap(\.url) })")
            expect(plan.spaces[1].today.compactMap(\.url) == ["https://news.example.com/"], "and its open tabs in its Today")
            let favorites = plan.spaces.map { $0.favorites.compactMap(\.url) }
            if separate {
                expect(favorites == [["https://mail.example.com/"], ["https://build.example.com/"], ["https://gilles.example.com/"]],
                       "separate Essentials: each workspace's own as its favorites: \(favorites)")
            } else {
                let all = ["https://mail.example.com/", "https://build.example.com/", "https://gilles.example.com/"]
                expect(favorites == [all, all, all], "shared Essentials: every one on every space, as Zen shows them: \(favorites)")
            }
        }
    }

    /// Safari's exported cra: bookmark is listed. The Reading List isn't bookmarks: nothing in it is.
    private static func safariImportReport() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("cra-safari-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
            <DL><p>
            <DT><H3>Favorites</H3>
            <DL><p>
            <DT><A HREF="https://example.com/docs">Docs</A>
            <DT><A HREF="cra://settings">Cra Settings</A>
            </DL><p>
            <DT><H3>Reading List</H3>
            <DL><p>
            <DT><A HREF="https://example.com/later">Later</A>
            <DT><A HREF="cra://history">History</A>
            </DL><p>
            </DL><p>
            """.utf8).write(to: folder.appendingPathComponent("Bookmarks.html"))
        let plan = try SafariImporter.read(folder).plan
        expect(plan.spaces.first?.pinned.map(\.url) == ["https://example.com/docs"]
               && plan.spaces.first?.skipped == [cra("Cra Settings", "cra://settings")],
               "Safari's cra: bookmark is listed; the Reading List stays out whole, so nothing in it is")
    }

    /// Ardia (X request, 18 Nov): its profiles are its spaces (Tests/Fixtures/Ardia/session.json).
    /// Top Apps become favorites, pinned rows and pinned groups the pinned section with nested
    /// folders, the rest Today; pins mirrored into a second window come over once, and a profile
    /// with no window brings the pins Ardia parked for it. Spaces on their own Chromium profile
    /// land on a Cra profile, so their sign-ins follow.
    @MainActor
    private static func ardiaImport() throws {
        expect(ArdiaImporter.isAvailable, "a session.json counts as Ardia data")
        let plan = try ArdiaImporter.plan()
        expect(plan.source == "Ardia" && plan.spaces.map(\.title) == ["Personal", "Work", "Side"], "Ardia's profiles come over as spaces, in its order")
        let personal = plan.spaces[0], work = plan.spaces[1], side = plan.spaces[2]
        expect(personal.favorites.compactMap(\.url) == ["https://mail.example.com/"],
               "a Top App comes over once, at the page it was pinned with, though every window holds a copy")
        expect(personal.pinned.count == 1 && personal.pinned[0].isFolder && personal.pinned[0].pageTitle == "Dev", "a pinned group is a pinned folder")
        let dev = personal.pinned[0].children
        expect(dev.count == 2 && dev[0].url == "https://code.example.com/" && dev[0].customTitle == "Code"
               && dev[1].isFolder && dev[1].pageTitle == "Reading" && dev[1].children.compactMap(\.url) == ["https://docs.example.com/"],
               "folders nest, each tab in its deepest group, renamed tabs keep their name")
        expect(personal.today.compactMap(\.url) == ["https://news.example.com/", "https://other.example.com/"],
               "unpinned tabs of every window come over, an empty new tab left out, an unpinned group flattened")
        expect(personal.profile == nil && personal.emoji == "" && personal.theme?.accent == "#C07A98",
               "the first profile stays on Default; no icon is a dot; its swatch becomes the theme")
        expect(work.favorites.compactMap(\.url) == ["https://tasks.example.com/"], "a Top Apps folder's tiles come over as favorites")
        expect(work.today.compactMap(\.url) == ["https://design.example.com/", "file:///Users/me/notes.html",
                                                "javascript:void(document.title)", "chrome://settings/"],
               "open tabs come over whatever their address; about:blank and blob: left out")
        expect(work.pinned.compactMap(\.url) == ["https://status.example.com/now"] && work.pinned.first?.pageTitle == "Status now",
               "a tab pinned with a new tab page comes over pinned, at the page it shows and that page's title")
        expect(work.profile == ImportedProfile(folder: "Profile p-work", name: "Work") && work.emoji == "💼",
               "a profile signs in on Chromium's \"Profile <id>\" folder")
        expect(side.pinned.count == 1 && side.pinned[0].pageTitle == "Talk" && side.pinned[0].children.compactMap(\.url) == ["https://chat.example.com/"],
               "a profile with no window open brings its parked pins")
        expect(side.profile == work.profile, "a profile sharing another's sign-ins goes on that profile")
        expect(side.symbol == "star" && side.theme?.colors == ["#FF8000", "#0000FF"] && side.theme?.appearance == "dark",
               "an SF Symbol icon and a custom gradient come over")

        let composition = AppComposition(clock: ManualScheduler())
        let store = composition.store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        expect(result.spaces == 3 && result.folders == 3, "applying adds the spaces and their folders")
        let ids = result.spaceIDs.compactMap { store.space($0) }
        expect(ids[0].profileID == nil && ids[1].profileID != nil && ids[1].profileID == ids[2].profileID
               && store.profile(ids[1].profileID)?.name == "Work", "Work and Side share one Cra profile, Personal stays on Default")
        expect(result.profiles.craFolder(forSource: "Profile p-work") != "Default", "Work's cookies go to that profile")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    // promise: #802
    /// Phi (#802): its SwiftData store (Tests/Fixtures/Phi/Phi/users/<account>/localDB, made with
    /// Phi's own models, see make-store.swift.txt). Spaces come in Phi's order without its agent
    /// spaces; a space's bookmark tree is its pinned section, folders nested and split bookmarks
    /// a page each; pinned tabs are favorites, read in the store's Pinned Tab Scope (a space's own,
    /// a profile's shared by its spaces, or one set for every space). A space on another Chromium
    /// profile lands on a Cra profile, so its sign-ins follow.
    @MainActor
    private static func phiImport() throws {
        expect(PhiImporter.isAvailable, "a LocalStore.sqlite under Phi/users counts as Phi data")
        let plan = try PhiImporter.plan()
        expect(plan.source == "Phi" && plan.spaces.map(\.title) == ["Home", "Work", "Reading"],
               "Phi's spaces come over in its order; its agent spaces stay behind")
        let home = plan.spaces[0], work = plan.spaces[1], reading = plan.spaces[2]
        expect(home.favorites.compactMap(\.url) == ["https://mail.google.com/mail/u/0/", "https://www.youtube.com/"],
               "a space's pinned tabs are its favorites, in Phi's order; other scopes' copies and open tabs stay out")
        expect(home.pinned.map { $0.url ?? "folder " + $0.pageTitle } == ["folder Docs", "https://mail.google.com/", "https://calendar.google.com/",
                                                                         "https://news.ycombinator.com/", "https://github.com/", "chrome://settings/"],
               "the bookmark tree is the pinned section, in Phi's order; a split bookmark brings each page")
        let docs = home.pinned[0].children
        expect(docs.count == 2 && docs[0].url == "https://www.swift.org/" && docs[1].isFolder && docs[1].pageTitle == "Deep"
               && docs[1].children.compactMap(\.url) == ["https://developer.apple.com/"], "folders nest")
        expect(home.pinned[4].customTitle == "Code" && home.pinned[4].pageTitle == "GitHub · Where software is built"
               && home.pinned[2].pageTitle == "Calendar", "a renamed bookmark keeps its name; a split's second page its own title")
        expect(home.skipped == [cra("Cra Settings", "cra://settings")], "a cra: bookmark is listed")
        expect(home.emoji == "🏠" && home.profile == nil && home.theme?.accent == "#3A6FF8",
               "an emoji icon, the Default profile, the space's colour as its theme")
        expect(work.favorites.compactMap(\.url) == ["https://app.slack.com/"] && work.skipped == [cra("Downloads", "cra://downloads", .favorites)]
               && work.pinned.compactMap(\.url) == ["https://linear.app/"], "each space has its own favorites and pinned section")
        expect(work.profile == ImportedProfile(folder: "Profile 1", name: "Work") && work.emoji == "" && work.symbol == nil,
               "a space on \"Profile 1\" signs in there; a Phi artwork icon is a dot")
        expect(reading.emoji == "9️⃣" && reading.pinned.isEmpty && reading.favorites.isEmpty && reading.profile == nil,
               "an empty space still comes over; a many-code-point emoji is read whole")
        expect(plan.favorites.isEmpty && home.today.isEmpty, "nothing is left without a space; Phi keeps open tabs in Chromium's session, not here")

        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Phi/scopes")
        let byProfile = try PhiImporter.plan(store: fixtures.appendingPathComponent("profile.sqlite"))
        expect(byProfile.spaces.map { $0.favorites.compactMap(\.url) } == [["https://profile.example/"], ["https://work-profile.example/"], ["https://profile.example/"]]
               && byProfile.spaces.map(\.favoritesList) == ["profile Default", "profile Profile 1", "profile Default"],
               "Pinned Tab Scope Profile: a profile's pinned tabs show in each of its spaces, counted once; a dormant one stays out")
        let byApp = try PhiImporter.plan(store: fixtures.appendingPathComponent("app.sqlite"))
        expect(byApp.spaces.allSatisfy { $0.favorites.compactMap(\.url) == ["https://app.example/"] && $0.favoritesList == "app" },
               "Pinned Tab Scope App: the same pinned tabs in every space")

        let phi = ImportSource.allCases.first { $0.id == "phi" }
        expect(phi?.isAvailable == true && phi?.keychainService == "Phi Safe Storage" && phi?.keychainAccount == "Phi",
               "Phi is listed from its folder, its passwords and cookies open with Phi's Keychain item")
        expect(phi?.credentialProfiles.map(\.id) == ["Default", "Profile 1"], "Phi's Chromium profiles sit right in its folder")

        let composition = AppComposition(clock: ManualScheduler())
        let store = composition.store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        expect(result.spaces == 3 && result.folders == 2, "applying adds the three spaces and the two folders")
        let spaces = result.spaceIDs.compactMap { store.space($0) }
        expect(spaces[0].profileID == nil && spaces[1].profileID != nil && spaces[2].profileID == nil,
               "Work goes on a Cra profile of its own, Home and Reading stay on Default")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    /// A corrupted Phi bookmark tree with folder parent cycles must not stack overflow,
    /// while preserving non-cyclic sibling folders and bookmarks and keeping sidebar integrity sound.
    @MainActor
    private static func phiImporterGuardsFolderCycles() throws {
        func makeStore(name: String, primaryKey: Bool = true, tabRows: String, bookmarkRoot: String = "1") throws -> URL {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-phi-cycle-\(name)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("LocalStore.sqlite")
            var db: OpaquePointer?
            guard sqlite3_open(url.path, &db) == SQLITE_OK else {
                sqlite3_close(db)
                throw ImportError.unreadableSpaces("Phi")
            }
            defer { sqlite3_close(db) }
            let pk = primaryKey ? "INTEGER PRIMARY KEY" : "INTEGER"
            let sql = """
                CREATE TABLE ZSPACEMODEL (Z_PK INTEGER PRIMARY KEY, ZSORTORDER INTEGER, ZBOOKMARKROOT INTEGER, ZCOLORHEX VARCHAR, ZICONNAME VARCHAR, ZNAME VARCHAR, ZPROFILEID VARCHAR, ZSPACEID VARCHAR);
                CREATE TABLE ZTABDATAMODEL (Z_PK \(pk), ZINDEX INTEGER, ZTYPE INTEGER, ZPARENT INTEGER, ZISPINNEDTABDORMANT INTEGER, ZCREATEDDATE TIMESTAMP, ZOVERRIDETITLE VARCHAR, ZPROFILEID VARCHAR, ZSECONDARYTITLE VARCHAR, ZSECONDARYURL VARCHAR, ZSPACEID VARCHAR, ZSPLITEXTRAPANES VARCHAR, ZTITLE VARCHAR, ZURL VARCHAR);
                INSERT INTO ZSPACEMODEL (Z_PK, ZSORTORDER, ZBOOKMARKROOT, ZCOLORHEX, ZICONNAME, ZNAME, ZPROFILEID, ZSPACEID) VALUES (1, 0, \(bookmarkRoot), '#3A6FF8', '', 'Cycles', 'Default', 'space-1');
                \(tabRows)
                """
            let rc = sqlite3_exec(db, sql, nil, nil, nil)
            let msg = rc == SQLITE_OK ? "" : String(cString: sqlite3_errmsg(db))
            expect(rc == SQLITE_OK, "fixture \(name) SQL succeeds: \(msg)")
            return url
        }

        func folderTitlesAndURLs(_ items: [ImportedItem]) -> [String] {
            items.map { item in
                if item.isFolder {
                    return "folder \(item.pageTitle)[\(folderTitlesAndURLs(item.children).joined(separator: ","))]"
                }
                return item.url ?? ""
            }
        }

        // 1. root -> root (with valid sibling bookmark and nested folder)
        let rootSelf = try makeStore(name: "root-self", tabRows: """
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (1, 0, 3, 1, 'space-1', 'Root');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (2, 1, 2, 1, 'space-1', 'OK', 'https://ok.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (3, 2, 3, 1, 'space-1', 'Good');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (4, 0, 2, 3, 'space-1', 'Good Page', 'https://good.example/');
            """)
        defer { try? FileManager.default.removeItem(at: rootSelf.deletingLastPathComponent()) }
        let rootSelfPlan = try PhiImporter.plan(store: rootSelf)
        expect(rootSelfPlan.spaces.count == 1, "root -> root keeps the space")
        expect(folderTitlesAndURLs(rootSelfPlan.spaces[0].pinned) == ["https://ok.example/", "folder Good[https://good.example/]"],
               "root -> root skips re-entering root and keeps valid siblings: \(folderTitlesAndURLs(rootSelfPlan.spaces[0].pinned))")

        // 2. root -> A -> root (with bookmark inside A and sibling under root)
        let rootCycle = try makeStore(name: "root-a-root", tabRows: """
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (1, 0, 3, 2, 'space-1', 'Root');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 1, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (3, 1, 2, 2, 'space-1', 'Inside A', 'https://inside-a.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (4, 1, 2, 1, 'space-1', 'Sibling', 'https://sibling.example/');
            """)
        defer { try? FileManager.default.removeItem(at: rootCycle.deletingLastPathComponent()) }
        let rootCyclePlan = try PhiImporter.plan(store: rootCycle)
        expect(folderTitlesAndURLs(rootCyclePlan.spaces[0].pinned) == ["folder A[https://inside-a.example/]", "https://sibling.example/"],
               "root -> A -> root breaks the cycle without re-entering root: \(folderTitlesAndURLs(rootCyclePlan.spaces[0].pinned))")

        // 3. root -> A -> B -> A via root = A (valid schema: B.parent = A, A.parent = B)
        let mutualRoot = try makeStore(name: "mutual-root", tabRows: """
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 3, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (3, 0, 3, 2, 'space-1', 'B');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (4, 1, 2, 3, 'space-1', 'Inside B', 'https://inside-b.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (5, 1, 2, 2, 'space-1', 'Sibling', 'https://sibling.example/');
            """, bookmarkRoot: "2")
        defer { try? FileManager.default.removeItem(at: mutualRoot.deletingLastPathComponent()) }
        let mutualRootPlan = try PhiImporter.plan(store: mutualRoot)
        expect(folderTitlesAndURLs(mutualRootPlan.spaces[0].pinned) == ["folder B[https://inside-b.example/]", "https://sibling.example/"],
               "mutual cycle through root breaks cleanly: \(folderTitlesAndURLs(mutualRootPlan.spaces[0].pinned))")

        // 4. root -> A -> A (self-parent cycle under a separate root in a damaged table with duplicate Z_PK)
        let selfNested = try makeStore(name: "root-a-a", primaryKey: false, tabRows: """
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (1, 0, 3, NULL, 'space-1', 'Root');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 1, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 2, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (3, 1, 2, 2, 'space-1', 'Inside A', 'https://inside-a.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (4, 1, 2, 1, 'space-1', 'Sibling', 'https://sibling.example/');
            """)
        defer { try? FileManager.default.removeItem(at: selfNested.deletingLastPathComponent()) }
        let selfNestedPlan = try PhiImporter.plan(store: selfNested)
        expect(folderTitlesAndURLs(selfNestedPlan.spaces[0].pinned) == ["folder A[https://inside-a.example/]", "https://sibling.example/"],
               "root -> A -> A stops on repeated folder id and keeps bookmarks: \(folderTitlesAndURLs(selfNestedPlan.spaces[0].pinned))")

        // 5. root -> A -> B -> A (mutual cycle under a separate root in a damaged table with duplicate Z_PK)
        let mutualNested = try makeStore(name: "root-a-b-a", primaryKey: false, tabRows: """
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (1, 0, 3, NULL, 'space-1', 'Root');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 1, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (3, 0, 3, 2, 'space-1', 'B');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE) VALUES (2, 0, 3, 3, 'space-1', 'A');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (4, 1, 2, 2, 'space-1', 'Inside A', 'https://inside-a.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (5, 1, 2, 3, 'space-1', 'Inside B', 'https://inside-b.example/');
            INSERT INTO ZTABDATAMODEL (Z_PK, ZINDEX, ZTYPE, ZPARENT, ZSPACEID, ZTITLE, ZURL) VALUES (6, 1, 2, 1, 'space-1', 'Sibling', 'https://sibling.example/');
            """)
        defer { try? FileManager.default.removeItem(at: mutualNested.deletingLastPathComponent()) }
        let mutualNestedPlan = try PhiImporter.plan(store: mutualNested)
        expect(folderTitlesAndURLs(mutualNestedPlan.spaces[0].pinned) == ["folder A[folder B[https://inside-b.example/],https://inside-a.example/]", "https://sibling.example/"],
               "root -> A -> B -> A breaks the cycle and keeps non-cyclic items: \(folderTitlesAndURLs(mutualNestedPlan.spaces[0].pinned))")

        // Verify applying the imported plan preserves sidebar integrity.
        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(mutualNestedPlan, includeArchive: false, includeSettings: false)
        expect(result.spaces == 1 && result.folders == 2, "applying cyclic-guarded plan imports space and two folders")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    // promise: #688
    /// Crest (Discussion #688): its session file (Tests/Fixtures/Crest/ControlPlane/session.sqlite, in
    /// Crest's own format, see make-session.txt). Spaces come in Crest's order; tile-row tabs are
    /// favorites and saved tabs the pinned section, both at the page they were saved with, saved
    /// folders nested; current tabs are Today, a current folder's tabs on their own. Crest's own
    /// pages and blank tabs stay behind, cra: addresses are listed, and archived tabs come over
    /// newest first. The first Space stays on Default; the others land on a Cra profile for their
    /// "Crest-<id>" Chromium folder, Spaces sharing one on the same Cra profile.
    @MainActor
    private static func crestImport() throws {
        expect(CrestImporter.isAvailable, "ControlPlane/session.sqlite counts as Crest data")
        let plan = try CrestImporter.plan()
        expect(plan.source == "Crest" && plan.spaces.map(\.title) == ["Work", "Personal", "Side"], "Crest's Spaces come over in its order")
        let work = plan.spaces[0], personal = plan.spaces[1], side = plan.spaces[2]
        expect(work.favorites.compactMap(\.url) == ["https://mail.example.com/"] && work.favorites[0].pageTitle == "Inbox",
               "a tile-row tab is a favorite, at the page it was saved with")
        expect(work.skipped == [cra("Cra Settings", "cra://settings", .favorites)], "a cra: favorite is listed")
        expect(work.pinned.map { $0.url ?? "folder " + $0.pageTitle } == ["folder Projects", "https://status.example.com/now"],
               "saved tabs are the pinned section, a folder where its first tab is; Crest's own Settings page stays behind")
        let projects = work.pinned[0].children
        expect(projects.count == 2 && projects[0].url == "https://github.com/" && projects[0].customTitle == "Code"
               && projects[1].isFolder && projects[1].pageTitle == "Reading" && projects[1].children.compactMap(\.url) == ["https://docs.example.com/"],
               "saved folders nest through parentID, renamed tabs keep their name")
        expect(work.today.compactMap(\.url) == ["https://news.example.com/", "https://left.example.com/"],
               "current tabs are Today, a current folder's tabs on their own; a blank tab and the Start Page stay behind")
        expect(work.profile == nil && work.emoji == "" && work.symbol == "hammer.fill" && work.theme?.colors == ["#3C0E1A", "#722030"],
               "the first Space stays on Default, with its SF Symbol and its branding colours")
        expect(personal.favorites.compactMap(\.url) == ["https://calendar.example.com/"] && personal.pinned.compactMap(\.url) == ["file:///Users/me/notes.html"],
               "each Space reads its own tabs; a file: page comes over")
        expect(personal.emoji == "🏡" && personal.theme?.accent == "#1F7D85", "a crest.emoji: icon, and the accent's swatch without branding colours")
        expect(personal.profile == ImportedProfile(folder: "Crest-B0000000-0000-4000-8000-00000000000B", name: "Personal"),
               "a later Space signs in on its own \"Crest-<id>\" folder")
        expect(side.profile == personal.profile && side.pinned.isEmpty && side.symbol == "leaf",
               "a Space sharing another's Chromium profile goes on the same one; an empty Space still comes over")
        expect(plan.archive.map(\.url) == ["https://spec.example.com/", "https://plan.example.com/"]
               && plan.archive.map(\.reason) == [.manual, .auto] && plan.archive[0].customTitle == "Spec" && plan.archive[0].spaceTitle == "Work",
               "archived tabs come over newest first, a cleanup as auto-archived")
        expect(plan.archiveSkipped.map(\.url) == ["blob:https://files.example.com/5c1e"], "an archived blob: tab is listed")

        let crest = ImportSource.allCases.first { $0.id == "crest" }
        expect(crest?.isAvailable == true && crest?.keychainService == "Crest Safe Storage" && crest?.keychainAccount == "com.pauldavis.crest",
               "Crest is listed from its folder, its passwords and cookies open with Crest's Keychain item")
        expect(crest?.credentialProfiles.map(\.id) == ["Crest-A0000000-0000-4000-8000-00000000000A", "Crest-B0000000-0000-4000-8000-00000000000B"]
               && crest?.credentialProfiles.map(\.name) == ["Work", "Personal"],
               "Crest's \"Crest-<id>\" folders are found, shown by Space; its Default and a folder no Space uses are left out")

        let composition = AppComposition(clock: ManualScheduler())
        let store = composition.store
        let result = store.apply(plan, includeArchive: true, includeSettings: false)
        expect(result.spaces == 3 && result.folders == 2 && result.archived == 2, "applying adds the Spaces, their folders and the archive")
        let spaces = result.spaceIDs.compactMap { store.space($0) }
        expect(spaces[0].profileID == nil && spaces[1].profileID != nil && spaces[1].profileID == spaces[2].profileID,
               "Personal and Side share one Cra profile, Work stays on Default")
        expect(result.profiles.craFolder(forSource: "Crest-B0000000-0000-4000-8000-00000000000B") != "Default"
               && result.profiles.craFolder(forSource: "Crest-A0000000-0000-4000-8000-00000000000A") == "Default",
               "Personal's cookies go to its Cra profile, Work's to Default")
        expect(store.integrityProblems().isEmpty, "the imported sidebar is sound")
        for id in result.spaceIDs { store.deleteSpace(id) }
    }

    // promise: #734
    /// Yab (X request, 18 Nov): spaces.json plus one session file per space
    /// (Tests/Fixtures/Yab). Tiles are favorites, kept tabs the pinned section in their folders,
    /// the rest Today. With "pins in every space" on, a space that signs in where the first one does
    /// shows the shared tiles and a space with sign-ins of its own keeps its own (PR #734, Yab's
    /// SharedPins.showsShared). A space with sign-ins of its own is on the Chromium folder its
    /// receipt names.
    @MainActor
    private static func yabImport() throws {
        expect(YabImporter.isAvailable, "spaces.json counts as Yab data")
        let plan = try YabImporter.plan(supportDir: YabImporter.supportDir, pinsInEverySpace: nil)
        expect(plan.source == "Yab" && plan.spaces.map(\.title) == ["Personal", "Work"], "Yab's spaces come over in its order")
        let personal = plan.spaces[0], work = plan.spaces[1]
        expect(personal.favorites.compactMap(\.url) == ["https://mail.example.com/"] && personal.favorites[0].pageTitle == "Inbox",
               "a tile is a favorite, at the page it was pinned with")
        expect(personal.pinned.map(\.pageTitle) == ["Clients", "Code"] && personal.pinned[0].isFolder,
               "kept tabs are pinned, a folder where its first tab is")
        let clients = personal.pinned[0].children
        expect(clients.count == 1 && clients[0].pageTitle == "Work" && clients[0].children.first?.url == "https://tasks.example.com/"
               && clients[0].children.first?.customTitle == "Tasks", "folders nest through folderPath, renamed tabs keep their name")
        expect(personal.today.compactMap(\.url) == ["https://news.example.com/"], "today's tabs come over, about:blank left out")
        expect(personal.emoji == "🏠" && personal.profile == nil && personal.theme?.accent == "#8DB6E6",
               "an emoji icon, the shared sign-ins on Default, a swatch as the theme")
        expect(work.favorites.compactMap(\.url) == ["https://docs.example.com/"],
               "pins in every space unset is Yab's In Each Space for a Mac in use: each space keeps its own tiles")
        expect(work.pinned.compactMap(\.url) == ["https://wiki.example.com/"] && work.today.compactMap(\.url) == ["https://design.example.com/"],
               "each space reads its own session file")
        expect(work.profile == ImportedProfile(folder: "space-9C6B1E52-3D1F-4C2B-8E37-5A0F1D2C3B4A", name: "Work"),
               "own sign-ins: the Chromium folder the receipt names, not the space id")
        expect(work.symbol == "briefcase" && work.theme?.accent == "#7FB8A3" && work.theme?.noise == 0.4,
               "an Icon-tab symbol and a colour of its own with grain")
        let shared = try YabImporter.plan(supportDir: YabImporter.supportDir, pinsInEverySpace: true)
        expect(shared.spaces[0].favorites.compactMap(\.url) == ["https://calendar.example.com/"],
               "with pins in every space on, a space that signs in where the first one does shows the shared tiles")
        expect(shared.spaces[1].favorites.compactMap(\.url) == ["https://docs.example.com/"],
               "with pins in every space on, a space with sign-ins of its own keeps its own tiles, not the shared ones")
        let apart = try YabImporter.plan(supportDir: YabImporter.supportDir, pinsInEverySpace: false)
        expect(apart.spaces[0].favorites.compactMap(\.url) == ["https://mail.example.com/"]
               && apart.spaces[1].favorites.compactMap(\.url) == ["https://docs.example.com/"],
               "with pins in every space off, each space keeps its own tiles and none gets the shared ones")

        let yab = ImportSource.allCases.first { $0.id == "yab" }, ardia = ImportSource.allCases.first { $0.id == "ardia" }
        expect(yab?.isAvailable == true && ardia?.isAvailable == true, "both are listed in the picker from their data alone")
        expect(yab?.keychainService == "Yab Safe Storage" && ardia?.keychainService == "Ardia Safe Storage",
               "cookies and passwords open with each browser's own Keychain item")
        let profiles = yab?.credentialProfiles ?? []
        expect(Set(profiles.map(\.name)) == ["Shared", "Work"] && !profiles.contains { $0.id == "Default" },
               "Yab's space-<id> profiles are found and shown by space; its unused Default is left out")
        expect(ardia?.credentialProfiles.map(\.id) == ["Default", "Profile p-work"]
               && ardia?.credentialProfiles.map(\.name) == ["Personal", "Work"], "Ardia's \"Profile <id>\" folders are found, shown by space")

        let composition = AppComposition(clock: ManualScheduler())
        let result = composition.store.apply(plan, includeArchive: false, includeSettings: false)
        expect(result.spaces == 2 && result.folders == 2, "applying adds the spaces and their folders")
        expect(result.profiles.craFolder(forSource: "space-9C6B1E52-3D1F-4C2B-8E37-5A0F1D2C3B4A") != "Default"
               && result.profiles.craFolder(forSource: "space-00000000-0000-0000-0000-000000000001") == "Default",
               "the Work space's cookies go to its Cra profile, the shared ones to Default")
        expect(composition.store.integrityProblems().isEmpty, "the imported sidebar is sound")
    }

    /// Yab keeps icons of its own (Tests/Fixtures/Yab/icons): per page, listed in pages.json as
    /// "<host><path>" and stored as pages/<hash>.png, else per host as <host>.png.
    @MainActor
    private static func yabOwnIcons() throws {
        // A copy of the fixture with a second tab on news.example.com, at the page with an icon of its own.
        let fixture = YabImporter.supportDir
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("cra-yab-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixture, to: copy)
        setenv("CRA_YAB_DIR", copy.path, 1)
        defer { setenv("CRA_YAB_DIR", fixture.path, 1); try? FileManager.default.removeItem(at: copy) }
        let session = copy.appendingPathComponent("session.json")
        guard var root = try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any], var tabs = root["tabs"] as? [[String: Any]] else {
            return expect(false, "the Yab fixture's session.json reads")
        }
        tabs.append(["id": "i", "url": "https://news.example.com/sport", "title": "Sport"])
        root["tabs"] = tabs
        try JSONSerialization.data(withJSONObject: root).write(to: session)

        let icons = YabImporter.supportDir.appendingPathComponent("icons", isDirectory: true)
        func shrunk(_ file: String) -> Data? { (try? Data(contentsOf: icons.appendingPathComponent(file))).flatMap { FaviconCache.png($0) } }
        func icon(_ item: ImportedItem?) -> Data? { item?.faviconPath.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } }
        let plan = try YabImporter.plan(pinsInEverySpace: nil)
        let personal = plan.spaces[0], work = plan.spaces[1]
        let news = personal.today.first { $0.url == "https://news.example.com/" }, sport = personal.today.first { $0.url == "https://news.example.com/sport" }
        expect(icon(sport) != nil && icon(sport) == shrunk("pages/5f0a1c2e3d4b5a6978695a4b.png"), "a tab on a page Yab has an icon for gets that page's icon")
        expect(icon(news) != nil && icon(news) == shrunk("news.example.com.png"), "a tab on another page of the host gets the host's icon")
        expect(icon(personal.favorites.first) != nil && icon(personal.favorites.first) == shrunk("mail.example.com.png"), "a tile gets its host's icon")
        expect(work.today.first?.url == "https://design.example.com/" && work.today.first?.faviconPath == nil,
               "a host with no icon file and no Favicons row gets none")

        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.apply(plan, includeArchive: false, includeSettings: false).spaceIDs[0]
        let today = (store.space(space)?.todayContainerID).map(store.tabs(under:)) ?? []
        let newsTab = today.first { $0.tab?.url == "https://news.example.com/" }, sportTab = today.first { $0.tab?.url == "https://news.example.com/sport" }
        expect(icon(news) != icon(sport) && savedFavicon(newsTab?.tab?.faviconKey) == icon(news) && savedFavicon(sportTab?.tab?.faviconKey) == icon(sport),
               "two tabs on one host keep their different icons after the import")
    }

    /// The onboarding pin picker shows each site's icon from the stores the import reads: Yab's own
    /// icons/ folder before its Favicons databases.
    private static func pinPickerReadsTheImportsIconStores() {
        let found = ImportSource.allCases.first { $0.id == "yab" }?.favicons(hosts: ["mail.example.com", "design.example.com"]) ?? [:]
        expect(found["mail.example.com"] != nil, "a site Yab has an icon file for shows it in the pin picker")
        expect(found["design.example.com"] == nil, "a site with no icon anywhere shows none")
    }

    /// Icon files come from other browsers' stores and, for unit 2, from sites: a bitmap is shrunk
    /// without being decoded at the size it claims, so a 20000 px PNG of a few KB costs nothing.
    private static func iconFilesAreDecodedSmall() {
        // Measured by memory, not time: decoded at its size it takes 1.6 GB, which no load on the Mac can hide, and the
        // PNG is made before (deflating its 50 MB of zero rows took over a second of a busy CI runner's time).
        let huge = hugePNG(side: 20000)
        let peakBefore = peakFootprint()
        let bomb = FaviconCache.png(huge)
        expect(peakFootprint() - peakBefore < 200 << 20, "a PNG claiming 20000 px is handled at once, not decoded at that size")
        expect(bomb.flatMap(NSBitmapImageRep.init(data:)).map { $0.pixelsWide <= 64 } ?? true, "and gives at most a 64 px icon")

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 128, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let wide = rep?.representation(using: .png, properties: [:]).flatMap { FaviconCache.png($0) }.flatMap(NSBitmapImageRep.init(data:))
        expect(wide?.pixelsWide == 64 && wide?.pixelsHigh == 32, "a 256 px bitmap icon is shrunk to 64 px, keeping its shape")
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="3000" height="2000"><rect width="3000" height="2000" fill="orange"/></svg>"#
        let drawn = FaviconCache.png(Data(svg.utf8)).flatMap(NSBitmapImageRep.init(data:))
        expect(drawn != nil && (drawn?.pixelsWide ?? .max) <= 64, "an SVG, which ImageIO can't read, is drawn at 64 px")
    }

    /// The most memory this process has held at once, in bytes.
    private static func peakFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.ledger_phys_footprint_peak : 0
    }

    /// A black 1-bit PNG `side` px square, a few KB of zlib: a decoder that trusts its size allocates GBs.
    private static func hugePNG(side: Int) -> Data {
        func be32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        func crc32(_ d: Data) -> UInt32 {
            var c: UInt32 = 0xFFFF_FFFF
            for byte in d {
                c ^= UInt32(byte)
                for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
            }
            return ~c
        }
        func chunk(_ type: String, _ body: Data) -> Data { let t = Data(type.utf8) + body; return be32(UInt32(body.count)) + t + be32(crc32(t)) }
        let raw = side * (1 + (side + 7) / 8)  // every row: filter byte 0, then zero bits
        let deflated = ((try? (Data(count: raw) as NSData).compressed(using: .zlib)) as Data?) ?? Data()
        // zlib wraps the deflate stream: a header, and an Adler-32 that for zeros is (n mod 65521) << 16 | 1.
        let zlib = Data([0x78, 0x01]) + deflated + be32(UInt32(raw % 65521) << 16 | 1)
        let header = be32(UInt32(side)) + be32(UInt32(side)) + Data([1, 0, 0, 0, 0])
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header) + chunk("IDAT", zlib) + chunk("IEND", Data())
    }

    /// Chromium's Favicons and Firefox's favicons.sqlite hold icons by page address. A tab finds its
    /// host's under http or https, on any port, with www. added or dropped, but never a sibling's.
    private static func faviconDatabaseLookup() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-favicon-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let rows: [(page: String, side: Int)] = [
            ("http://plain.example.com/page", 11), ("https://ported.example.com:8443/", 12), ("https://bare.example.com/", 13),
            ("https://www.prefixed.example.com/", 14), ("https://mail.example.com/", 15), ("https://look.example.com.evil.test/", 17),
            ("https://wide.example.com/a", 16), ("https://wide.example.com/b", 32),
        ]
        let hosts = ["plain.example.com", "ported.example.com", "www.bare.example.com", "prefixed.example.com", "drive.example.com",
                     "look.example.com", "wide.example.com"]
        let chromium = root.appendingPathComponent("Chromium", isDirectory: true), firefox = root.appendingPathComponent("Firefox", isDirectory: true)
        makeChromiumUserData(chromium, bookmarks: [], icons: rows)
        makeFirefoxData(firefox, bookmarks: [], icons: rows)
        for (name, found) in [("Chromium", ChromiumImporter.favicons(userData: chromium, hosts: hosts)), ("Firefox", FirefoxImporter.favicons(root: firefox, hosts: hosts))] {
            let side = found.mapValues { NSBitmapImageRep(data: $0)?.pixelsWide ?? 0 }
            expect(side["plain.example.com"] == 11, "\(name): a page loaded over http gives its host an icon")
            expect(side["ported.example.com"] == 12, "\(name): so does a page on a port")
            expect(side["www.bare.example.com"] == 13, "\(name): a www. host finds the bare host's icon")
            expect(side["prefixed.example.com"] == 14, "\(name): a bare host finds the www. host's icon")
            expect(side["drive.example.com"] == nil, "\(name): a host never takes a sibling subdomain's icon")
            expect(side["look.example.com"] == nil, "\(name): nor that of a longer host that starts with it")
            expect(side["wide.example.com"] == 32, "\(name): the widest icon of the host wins")
        }
    }

    /// Chrome-family and Firefox imports bring each tab's icon from the profile's favicon database.
    private static func chromiumAndFirefoxPlansBringIcons() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-favicon-plans-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = ["https://plain.example.com/", "https://drive.example.com/"], icons: [(page: String, side: Int)] = [("http://plain.example.com/page", 11)]
        let chromium = root.appendingPathComponent("Chromium", isDirectory: true), firefox = root.appendingPathComponent("Firefox", isDirectory: true)
        makeChromiumUserData(chromium, bookmarks: pages, icons: icons)
        makeFirefoxData(firefox, bookmarks: pages, icons: icons)
        let plans = [("Chrome", try ChromiumImporter.plan(browser: "Chrome", userData: chromium)), ("Firefox", try FirefoxImporter.plan(browser: "Firefox", root: firefox))]
        for (name, plan) in plans {
            let items = plan.spaces.first?.pinned ?? []
            expect(pixelsWide(items.first { $0.url == pages[0] }?.faviconPath) == 11, "\(name): a bookmark comes with its host's icon from the profile's database")
            expect(items.count == 2 && items[1].faviconPath == nil, "\(name): a bookmark on a host the database has no icon for comes without one")
        }
        // The import preview caches icons by path: another browser's plan must not overwrite them.
        let other = root.appendingPathComponent("Other", isDirectory: true)
        makeChromiumUserData(other, bookmarks: pages, icons: [("https://plain.example.com/", 12)])
        let second = try ChromiumImporter.plan(browser: "Brave", userData: other)
        expect(pixelsWide(second.spaces.first?.pinned.first?.faviconPath) == 12 && pixelsWide(plans[0].1.spaces.first?.pinned.first?.faviconPath) == 11,
               "a second browser's plan leaves the first one's icon files alone")
    }

    /// The import window reads the picked browser's plan on a background thread (#748 made it slow
    /// with icons): each fixture browser's plan reads there without the main thread, as it does on main.
    private static func plansReadOffTheMainThread() {
        func lines(_ plan: ImportPlan?) -> [String] {
            func icon(_ path: String?) -> String { path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }?.base64EncodedString() ?? "-" }
            func items(_ list: [ImportedItem]) -> [String] {
                list.flatMap { ["\($0.customTitle ?? $0.pageTitle) \($0.url ?? "folder") \(icon($0.faviconPath))"] + items($0.children) }
            }
            guard let plan else { return [] }
            return items(plan.favorites) + plan.spaces.flatMap { ["space \($0.title)"] + items($0.favorites + $0.pinned + $0.today) }
                + plan.archive.map { "archive \($0.url) \(icon($0.faviconPath))" }
        }
        for source in ImportSource.allCases where [.arc, .dia, .yab, .ardia, .phi].contains(source.kind) {
            let onMain = lines(try? source.plan())
            var offMain: [String] = []
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async { offMain = lines(try? source.plan()); done.signal() }
            expect(done.wait(timeout: .now() + 60) == .success, "\(source.name): its plan reads on a background thread without waiting for the main thread")
            expect(!onMain.isEmpty && offMain == onMain, "\(source.name): read on a background thread, the plan is the one read on main")
            expect(source.kind != .arc || offMain.contains { !$0.hasSuffix(" -") && !$0.hasPrefix("space ") }, "Arc's plan read there brings its icons")
        }
    }

    /// Picking a browser reads its plan through ImportPlanLoader: off the main thread, and a read for
    /// an earlier pick never lands after a later one, slow archive or not.
    @MainActor
    private static func planLoaderReadsOffMainAndKeepsTheLastPick() {
        let loader = ImportPlanLoader()
        var delivered: [String] = []
        func record(_ result: Result<ImportPlan, Error>) { delivered.append((try? result.get().source) ?? "error") }
        func spin(until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        /// A read that waits for `gate`.
        func slowRead(_ gate: DispatchSemaphore) -> @Sendable () throws -> ImportPlan {
            { gate.wait(); return ImportPlan(source: "slow") }
        }
        /// Spins until `load`'s task has delivered or dropped its result.
        func finish(_ load: Task<Void, Never>) {
            var finished = false
            Task { @MainActor in await load.value; finished = true }
            spin { finished }
            expect(finished, "the earlier pick's read finishes")
        }

        loader.load({ ImportPlan(source: Thread.isMainThread ? "main thread" : "background") }, done: record)
        spin { !delivered.isEmpty }
        expect(delivered == ["background"], "the plan is read off the main thread")

        delivered = []
        loader.load({ throw CocoaError(.fileReadNoPermission) }, done: record)
        spin { !delivered.isEmpty }
        expect(delivered == ["error"], "a read that fails hands over its error")

        delivered = []
        var gate = DispatchSemaphore(value: 0)
        var slow = loader.load(slowRead(gate), done: record)
        loader.load({ ImportPlan(source: "fast") }, done: record)
        spin { !delivered.isEmpty }
        gate.signal()
        finish(slow)
        expect(delivered == ["fast"], "a slow read for an earlier pick is dropped once a later pick's plan is in")

        delivered = []
        gate = DispatchSemaphore(value: 0)
        slow = loader.load(slowRead(gate), done: record)
        loader.cancel()
        gate.signal()
        finish(slow)
        expect(delivered.isEmpty, "a later pick that reads nothing (Full Disk Access, Safari's export) drops the read in flight")
    }

    /// A Chrome-family "User Data" folder whose Default profile has `bookmarks` on its bar and an icon
    /// `side` px wide in its Favicons for each page of `icons`.
    private static func makeChromiumUserData(_ userData: URL, bookmarks: [String], icons: [(page: String, side: Int)]) {
        let profile = userData.appendingPathComponent("Default", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: profile.appendingPathComponent("Preferences"))
        let bar = bookmarks.enumerated().map { ["type": "url", "name": "Mark \($0.offset)", "url": $0.element] }
        try? JSONSerialization.data(withJSONObject: ["roots": ["bookmark_bar": ["type": "folder", "children": bar]]])
            .write(to: profile.appendingPathComponent("Bookmarks"))
        var sql = """
            CREATE TABLE icon_mapping(id INTEGER PRIMARY KEY, page_url LONGVARCHAR NOT NULL, icon_id INTEGER, page_url_type INTEGER DEFAULT 0);
            CREATE INDEX icon_mapping_page_url_idx ON icon_mapping(page_url);
            CREATE TABLE favicons(id INTEGER PRIMARY KEY, url LONGVARCHAR NOT NULL, icon_type INTEGER DEFAULT 1);
            CREATE TABLE favicon_bitmaps(id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, last_updated INTEGER DEFAULT 0, image_data BLOB,
              width INTEGER DEFAULT 0, height INTEGER DEFAULT 0, last_requested INTEGER DEFAULT 0);
            """
        for (i, icon) in icons.enumerated() {
            sql += """
                INSERT INTO favicons VALUES (\(i + 1), 'https://icons.test/\(i + 1).png', 1);
                INSERT INTO icon_mapping(page_url, icon_id) VALUES ('\(icon.page)', \(i + 1));
                INSERT INTO favicon_bitmaps(icon_id, image_data, width, height) VALUES (\(i + 1), \(squarePNG(icon.side)), \(icon.side), \(icon.side));
                """
        }
        writeSQLite(profile.appendingPathComponent("Favicons"), sql)
    }

    /// A Firefox data folder whose default profile has `bookmarks` on its toolbar and an icon `side`
    /// px wide in its favicons.sqlite for each page of `icons`.
    private static func makeFirefoxData(_ root: URL, bookmarks: [String], icons: [(page: String, side: Int)]) {
        let profile = root.appendingPathComponent("Profiles/test.default", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try? Data("[Profile0]\nName=default\nIsRelative=1\nPath=Profiles/test.default\nDefault=1\n".utf8).write(to: root.appendingPathComponent("profiles.ini"))
        var places = """
            CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR);
            CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER,
              title LONGVARCHAR, dateAdded INTEGER, guid TEXT);
            INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 'root________'), (2, 2, NULL, 1, 0, 'toolbar', 0, 'toolbar_____');
            """
        for (i, url) in bookmarks.enumerated() {
            places += "INSERT INTO moz_places VALUES (\(i + 1), '\(url)', ''); INSERT INTO moz_bookmarks VALUES (\(i + 3), 1, \(i + 1), 2, \(i), 'Mark \(i)', 0, 'mark\(i)');"
        }
        writeSQLite(profile.appendingPathComponent("places.sqlite"), places)
        var sql = """
            CREATE TABLE moz_icons (id INTEGER PRIMARY KEY, icon_url TEXT NOT NULL, fixed_icon_url_hash INTEGER NOT NULL, width INTEGER NOT NULL DEFAULT 0,
              root INTEGER NOT NULL DEFAULT 0, color INTEGER, expire_ms INTEGER NOT NULL DEFAULT 0, data BLOB);
            CREATE TABLE moz_pages_w_icons (id INTEGER PRIMARY KEY, page_url TEXT NOT NULL, page_url_hash INTEGER NOT NULL);
            CREATE TABLE moz_icons_to_pages (page_id INTEGER NOT NULL, icon_id INTEGER NOT NULL, expire_ms INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (page_id, icon_id)) WITHOUT ROWID;
            """
        for (i, icon) in icons.enumerated() {
            sql += """
                INSERT INTO moz_icons(id, icon_url, fixed_icon_url_hash, width, data) VALUES (\(i + 1), 'https://icons.test/\(i + 1).png', \(i + 1), \(icon.side), \(squarePNG(icon.side)));
                INSERT INTO moz_pages_w_icons VALUES (\(i + 1), '\(icon.page)', \(i + 1));
                INSERT INTO moz_icons_to_pages(page_id, icon_id) VALUES (\(i + 1), \(i + 1));
                """
        }
        writeSQLite(profile.appendingPathComponent("favicons.sqlite"), sql)
    }

    /// A square PNG `side` px wide, as an SQL blob literal.
    private static func squarePNG(_ side: Int) -> String {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { r in NSColor.orange.setFill(); r.fill(); return true }
        return "X'" + (FaviconCache.png(image) ?? Data()).map { String(format: "%02x", $0) }.joined() + "'"
    }

    private static func writeSQLite(_ file: URL, _ sql: String) {
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        defer { sqlite3_close(db) }
        expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "the test's database \(file.lastPathComponent) is written")
    }

    /// The icon a key has in Cra's Favicons folder.
    @MainActor
    private static func savedFavicon(_ key: String?) -> Data? {
        key.flatMap { try? Data(contentsOf: AppPaths.favicons.appendingPathComponent(FaviconCache.fileName($0))) }
    }

    /// How many pixels wide the image in a file is.
    private static func pixelsWide(_ path: String?) -> Int? {
        path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap(NSBitmapImageRep.init(data:))?.pixelsWide
    }

    // promise: #742
    /// Yab import keeps a tab whatever its address, and a kept tab pinned with a page that can't be
    /// imported comes over pinned, at the page it shows. A copy of Tests/Fixtures/Yab with such tabs.
    private static func yabKeepsAnyAddress() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-yab-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.copyItem(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Yab"), to: dir)
        let session = dir.appendingPathComponent("session.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as! [String: Any]
        let rows = root["tabs"] as! [[String: Any]]
        let kept: [[String: Any]] = [
            ["id": "k", "url": "file:///Users/me/notes.html", "title": "Notes", "kept": true],
            ["id": "s", "url": "https://status.example.com/now", "title": "Status now", "kept": true, "home": "about:newtab", "homeTitle": "New Tab"],
        ]
        let open = ["javascript:void(document.title)", "chrome://settings/", "chrome://newtab/", "blob:https://news.example.com/5f1c"]
            .enumerated().map { ["id": "o\($0.offset)", "url": $0.element, "title": $0.element] as [String: Any] }
        root["tabs"] = rows.filter { $0["kept"] as? Bool == true || $0["pin"] != nil } + kept + rows.filter { $0["kept"] == nil && $0["pin"] == nil } + open
        try JSONSerialization.data(withJSONObject: root).write(to: session)

        let personal = try YabImporter.plan(supportDir: dir, pinsInEverySpace: nil).spaces[0]
        expect(personal.pinned.compactMap(\.url).contains("file:///Users/me/notes.html"), "a kept tab on a file on disk comes over")
        expect(personal.pinned.last?.url == "https://status.example.com/now" && personal.pinned.last?.pageTitle == "Status now",
               "a kept tab pinned with a new tab page comes over pinned, at the page it shows and that page's title")
        expect(personal.today.compactMap(\.url) == ["https://news.example.com/", "javascript:void(document.title)", "chrome://settings/"],
               "today's tabs come over whatever their address; about:blank, a new tab page and blob: left out")
    }

    /// Chrome-family profiles (Tests/Fixtures/Chromium/Default): the last session's open tabs,
    /// bookmarks and which extensions are turned off.
    private static func chromiumProfile() {
        let profile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Chromium/Default")
        let tabs = ChromiumImporter.openTabs(profile: profile)
        expect(tabs.map(\.url) == ["https://example.com/one", "https://example.com/two-b", "file:///Users/me/notes.html",
                                   "javascript:void(document.title)", "chrome://settings/"],
               "open tabs: the selected navigation of each, whatever its address, in window order; closed tabs, a new tab page, about:blank and blob: left out")
        expect(tabs.prefix(2).map(\.pageTitle) == ["One", "Two, then Ü"], "titles come from the session's UTF-16 strings")
        let marks = ChromiumImporter.bookmarks(profile: profile)
        expect(marks.bar.map(\.pageTitle) == ["Docs", "Reading", "Local", "Tools"] && marks.bar[1].children.map(\.url) == ["https://example.com/read"],
               "the bookmarks bar keeps file: links and folders with something in them, drops empty folders")
        expect(marks.bar[2].url == "file:///etc/hosts", "a file: bookmark comes over")
        expect(marks.bar[3].children.map(\.url) == ["javascript:void(document.title)", "chrome://settings/"],
               "a folder of a bookmarklet and a browser page comes over with both")
        expect(marks.other.map(\.url) == ["https://example.com/other"], "other and mobile bookmarks come after")
        expect(ChromiumImporter.parseSession(Data("SNSS".utf8) + Data([4, 0, 0, 0]) + Data(repeating: 1, count: 16)).isEmpty,
               "an encrypted session (version 4) gives nothing rather than garbage")
        expect(ExtensionImporter.disabledIDs(inProfile: profile).contains("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
               && !ExtensionImporter.disabledIDs(inProfile: profile).contains("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
               "an extension with disable_reasons is off, one in state 1 is on")
    }

    // promise: #742
    /// Firefox (a profile made here, as Firefox writes it): bookmarks from places.sqlite and open
    /// tabs from the session store come over whatever their address. Left out: a blank or new tab
    /// page, a blob: and the place: queries Firefox keeps as smart bookmarks.
    private static func firefoxImport() throws {
        let root = try firefoxRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try FirefoxImporter.plan(browser: "Firefox", root: root)
        let marks = plan.spaces.first?.pinned ?? []
        expect(marks.map(\.pageTitle) == ["News", "Notes", "Bookmarklet", "Settings", "Tools"],
               "toolbar bookmarks come over whatever their address; place:, about:blank and blob: left out, and a folder of only place: ones")
        expect(marks.compactMap(\.url) == ["https://example.com/news", "file:///Users/me/notes.html", "javascript:void(document.title)", "about:preferences"],
               "each at its own address")
        expect(marks.last?.children.compactMap(\.url) == ["javascript:alert(1)"], "a folder of a bookmarklet comes over")
        expect(plan.spaces.first?.today.compactMap(\.url) == ["https://example.com/news", "file:///Users/me/notes.html",
                                                              "javascript:void(document.title)", "about:preferences"],
               "open tabs come over whatever their address; about:blank, about:newtab, about:home and blob: left out")
    }

    // promise: #742
    /// Zen (a profile made here): tabs come over whatever their address, and a pinned tab whose
    /// pinned page is a new tab page comes over pinned, at the page it shows.
    private static func zenImport() throws {
        let root = try firefoxRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try ZenImporter.plan(root: root)
        let home = plan.spaces.first
        expect(home?.today.compactMap(\.url) == ["file:///Users/me/notes.html", "javascript:void(document.title)", "about:preferences"],
               "Zen's tabs come over whatever their address; about:blank, about:newtab and blob: left out")
        expect(home?.pinned.compactMap(\.url) == ["https://status.example.com/now"] && home?.pinned.first?.pageTitle == "Status now",
               "a tab pinned with a new tab page comes over pinned, at the page it shows and that page's title")
    }

    /// Cyclic splitViewGroup chains terminate without hanging while non-cyclic splitViewGroup flattening and
    /// normal folder cycles keep their folder hierarchy.
    private static func zenImporterBreaksSplitFolderCycles() throws {
        let sidebar = try mozLz4([
            "spaces": [["uuid": "s1", "name": "Work", "position": 0]],
            "folders": [
                ["id": "self-split", "name": "Self Split", "parentId": "self-split", "splitViewGroup": true],
                ["id": "split-a", "name": "Split A", "parentId": "split-b", "splitViewGroup": true],
                ["id": "split-b", "name": "Split B", "parentId": "split-a", "splitViewGroup": true],
                ["id": "reg-in-cycle", "name": "Regular", "parentId": "split-a", "splitViewGroup": false],
                ["id": "outer", "name": "Outer", "splitViewGroup": false],
                ["id": "mid-split", "name": "Mid Split", "parentId": "outer", "splitViewGroup": true],
                ["id": "inner", "name": "Inner", "parentId": "mid-split", "splitViewGroup": false],
                ["id": "norm-a", "name": "Norm A", "parentId": "norm-b", "splitViewGroup": false],
                ["id": "norm-b", "name": "Norm B", "parentId": "norm-a", "splitViewGroup": false],
            ],
            "tabs": [
                ["zenWorkspace": "s1", "groupId": "self-split", "entries": [["url": "https://example.com/self", "title": "Self"]], "index": 1],
                ["zenWorkspace": "s1", "groupId": "split-a", "pinned": true, "entries": [["url": "https://example.com/mutual", "title": "Mutual"]], "index": 1],
                ["zenWorkspace": "s1", "groupId": "reg-in-cycle", "entries": [["url": "https://example.com/reg", "title": "Reg"]], "index": 1],
                ["zenWorkspace": "s1", "groupId": "mid-split", "entries": [["url": "https://example.com/mid", "title": "Mid"]], "index": 1],
                ["zenWorkspace": "s1", "groupId": "inner", "entries": [["url": "https://example.com/inner", "title": "Inner"]], "index": 1],
                ["zenWorkspace": "s1", "groupId": "norm-a", "entries": [["url": "https://example.com/norm", "title": "Norm"]], "index": 1],
            ],
        ])
        let (root, _) = firefoxProfile(["zen-sessions.jsonlz4": sidebar])
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = try ZenImporter.plan(root: root)
        guard let space = plan.spaces.first else { return expect(false, "Zen plan keeps Work space") }
        expect(space.today.compactMap(\.url) == ["https://example.com/self"],
               "tab only in a self-cyclic splitViewGroup lands in Today: \(space.today.compactMap(\.url))")
        expect(space.pinned.map { $0.isFolder ? $0.pageTitle : ($0.url ?? "") }
               == ["https://example.com/mutual", "Regular", "Outer", "Norm B"],
               "top-level pinned order preserves flattened split views and breaks cycles: \(space.pinned.map { $0.isFolder ? $0.pageTitle : ($0.url ?? "") })")
        let regular = space.pinned.first { $0.isFolder && $0.pageTitle == "Regular" }
        expect(regular?.children.compactMap(\.url) == ["https://example.com/reg"],
               "regular folder parented to a splitViewGroup cycle keeps its tab")
        let outer = space.pinned.first { $0.isFolder && $0.pageTitle == "Outer" }
        expect(outer?.children.map { $0.isFolder ? $0.pageTitle : ($0.url ?? "") } == ["https://example.com/mid", "Inner"],
               "non-cyclic splitViewGroup flattens into its outer folder")
        let inner = outer?.children.first { $0.isFolder && $0.pageTitle == "Inner" }
        expect(inner?.children.compactMap(\.url) == ["https://example.com/inner"],
               "folder nested inside a non-cyclic splitViewGroup stays under its outer folder")
        let normB = space.pinned.first { $0.isFolder && $0.pageTitle == "Norm B" }
        expect(normB?.children.first?.pageTitle == "Norm A" && normB?.children.first?.children.compactMap(\.url) == ["https://example.com/norm"],
               "normal folder cycle still terminates in outermost-to-innermost order")
    }

    // promise: #742
    /// Safari's exported Bookmarks.html (Tests/Fixtures/Safari): bookmarks come over whatever
    /// their address, and a folder of only blank ones is left out.
    private static func safariImport() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Safari")
        let pinned = try SafariImporter.read(folder).plan.spaces.first?.pinned ?? []
        expect(pinned.map(\.pageTitle) == ["News", "Notes", "Bookmarklet", "Open in Safari", "Tools"],
               "Favorites and folders come over whatever their address; about:blank and blob: left out, and a folder of only about:blank")
        expect(pinned.compactMap(\.url) == ["https://example.com/news", "file:///Users/me/notes.html", "javascript:void(document.title)",
                                            "x-safari-https://example.com/"], "each at its own address")
    }

    // promise: #928
    /// A bookmarks file another browser exported (Chrome's Bookmark Manager ▸ Export bookmarks, here with a German bookmarks
    /// bar): one space of its bookmarks. The bookmarks bar's own items lead, as a Chrome import's do; the rest follow, a
    /// folder each; a bookmark at an address Cra can't open is left out and listed (#928).
    private static func bookmarksFileImport() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/BookmarksFile/bookmarks_11_28_26.html")
        let export = try BookmarksFileImporter.read(file)
        expect(export.logins.isEmpty && export.topSites.isEmpty, "only bookmarks come over")
        expect(export.plan.spaces.count == 1, "one space: \(export.plan.spaces.map(\.title))")
        let space = export.plan.spaces.first
        expect(space?.title == "Bookmarks", "named Bookmarks: \(space?.title ?? "-")")
        let pinned = space?.pinned ?? []
        expect(pinned.map(\.pageTitle) == ["News & Views", "Work", "Read later", "Mobile bookmarks"],
               "the bar's items first, whatever the bar is called, then the rest: \(pinned.map(\.pageTitle))")
        expect(pinned.first?.url == "https://example.com/news", "a bookmark keeps its address")
        let work = pinned.count > 1 ? pinned[1] : nil
        expect(work?.isFolder == true && work?.children.compactMap(\.url) == ["https://example.com/tracker"],
               "a folder keeps its bookmarks, about:blank and blob: left out")
        expect(space?.skipped.map(\.url) == ["blob:https://example.com/5f1c"], "the blob: bookmark is listed as left out: \(space?.skipped.map(\.url) ?? [])")

        // Anything else is refused with a reason.
        let notHTML = FileManager.default.temporaryDirectory.appendingPathComponent("cra-bookmarks-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: notHTML)
        defer { try? FileManager.default.removeItem(at: notHTML) }
        expect((try? BookmarksFileImporter.read(notHTML)) == nil, "a file that isn't .html is refused")
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("cra-bookmarks-\(UUID().uuidString).html")
        try Data("<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p></DL><p>".utf8).write(to: empty)
        defer { try? FileManager.default.removeItem(at: empty) }
        expect((try? BookmarksFileImporter.read(empty)) == nil, "a file with no bookmarks is refused")
    }

    // promise: #928
    /// The import list always offers a bookmarks file, as it does Safari, and it is read from a file the person picks,
    /// not from a folder on disk (#928).
    private static func bookmarksFileIsAlwaysOfferedAndTakesAFile() {
        let source = ImportSource.allCases.first { $0.kind == .bookmarksFile }
        expect(source?.isAvailable == true, "a bookmarks file is always offered")
        expect(source?.needsExportedFile == true && source?.needsFullDiskAccess == false, "it is read from the file picked, without Full Disk Access")
    }

    /// HTML entities in Safari/Netscape bookmarks decode in a single pass (`&amp;` last) so literal entity text is not
    /// double-unescaped, and an unclosed `PERSONAL_TOOLBAR_FOLDER="true"` bar hoists its items at EOF just as `</DL>` does.
    private static func safariImporterUnescapesOnceAndHoistsUnclosedBar() throws {
        let entitiesHTML = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <DL><p>
            <DT><H3>Folder &lt;a&gt; &quot;b&quot; &#39;c&#39; &amp; d | &amp;lt; &amp;gt; &amp;quot; &amp;#39; &amp;amp;</H3>
            <DL><p>
            <DT><A HREF="https://example.com/single?x=&lt;1&gt;&amp;y=&quot;2&quot;&amp;z=&#39;3&#39;">Single &lt;&gt;&quot;&#39;&amp;</A>
            <DT><A HREF="https://example.com/double?a=&amp;lt;&amp;b=&amp;gt;&amp;c=&amp;quot;&amp;d=&amp;#39;&amp;e=&amp;amp;">Double &amp;lt; &amp;gt; &amp;quot; &amp;#39; &amp;amp;</A>
            </DL><p>
            </DL><p>
            """
        let expectedFolder = "Folder <a> \"b\" 'c' & d | &lt; &gt; &quot; &#39; &amp;"
        let expectedSingleURL = "https://example.com/single?x=<1>&y=\"2\"&z='3'"
        let expectedSingleTitle = "Single <>\"'&"
        let expectedDoubleURL = "https://example.com/double?a=&lt;&b=&gt;&c=&quot;&d=&#39;&e=&amp;"
        let expectedDoubleTitle = "Double &lt; &gt; &quot; &#39; &amp;"

        let (_, entityFolders) = SafariImporter.bookmarks(html: entitiesHTML)
        expect(entityFolders.count == 1 && entityFolders[0].pageTitle == expectedFolder,
               "folder name decodes entities once without double-unescaping: \(entityFolders.first?.pageTitle ?? "-")")
        let entityChildren = entityFolders.first?.children ?? []
        expect(entityChildren.count == 2, "both entity bookmarks kept: \(entityChildren.count)")
        if entityChildren.count == 2 {
            expect(entityChildren[0].url == expectedSingleURL && entityChildren[0].pageTitle == expectedSingleTitle,
                   "single entities decode in URL and title: \(entityChildren[0].url ?? "-") | \(entityChildren[0].pageTitle)")
            expect(entityChildren[1].url == expectedDoubleURL && entityChildren[1].pageTitle == expectedDoubleTitle,
                   "double-escaped entities decode only once in URL and title: \(entityChildren[1].url ?? "-") | \(entityChildren[1].pageTitle)")
        }

        let unclosedBarHTML = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <DL><p>
            <DT><H3 PERSONAL_TOOLBAR_FOLDER="true">Leiste</H3>
            <DL><p>
            <DT><A HREF="https://example.com/bar">Bar Link</A>
            <DT><H3>Bar Sub</H3>
            <DL><p>
            <DT><A HREF="https://example.com/nested">Nested Link</A>
            """
        let closedBarHTML = unclosedBarHTML + "\n</DL><p>\n</DL><p>\n</DL><p>\n"
        let (unclosedFavs, unclosedFolders) = SafariImporter.bookmarks(html: unclosedBarHTML, barLeads: true)
        let (closedFavs, closedFolders) = SafariImporter.bookmarks(html: closedBarHTML, barLeads: true)
        func shape(_ items: [ImportedItem]) -> [String] {
            items.map { item in
                let label = "\(item.isFolder ? "F" : "B"):\(item.customTitle ?? "-"):\(item.pageTitle):\(item.url ?? "-")"
                return item.isFolder ? "\(label)[\(shape(item.children).joined(separator: ","))]" : label
            }
        }
        expect(unclosedFolders.isEmpty,
               "unclosed PERSONAL_TOOLBAR_FOLDER bar must not wrap into folders: \(unclosedFolders.map(\.pageTitle))")
        expect(shape(unclosedFavs) == shape(closedFavs) && shape(unclosedFolders) == shape(closedFolders),
               "unclosed bar with nested subfolder matches closed </DL> output: \(shape(unclosedFavs)) vs \(shape(closedFavs))")
        expect(unclosedFavs.count == 2
               && unclosedFavs[0].url == "https://example.com/bar"
               && unclosedFavs[1].isFolder
               && unclosedFavs[1].pageTitle == "Bar Sub"
               && unclosedFavs[1].children.compactMap(\.url) == ["https://example.com/nested"],
               "unclosed bar hoists direct item and nested subfolder into favorites")

        let (noLeadFavs, noLeadFolders) = SafariImporter.bookmarks(html: unclosedBarHTML, barLeads: false)
        expect(noLeadFavs.isEmpty && noLeadFolders.count == 1 && noLeadFolders[0].pageTitle == "Leiste",
               "unclosed bar stays a folder when barLeads is false: \(noLeadFolders.map(\.pageTitle))")

        let emptyBarHTML = "<DL><p><DT><H3 PERSONAL_TOOLBAR_FOLDER=\"true\">Empty</H3><DL><p>"
        let (emptyFavs, emptyFolders) = SafariImporter.bookmarks(html: emptyBarHTML, barLeads: true)
        expect(emptyFavs.isEmpty && emptyFolders.isEmpty, "unclosed empty bar yields no items")

        let regularUnclosedHTML = "<DL><p><DT><H3>Later</H3><DL><p><DT><A HREF=\"https://example.com/later\">Later</A>"
        let (regFavs, regFolders) = SafariImporter.bookmarks(html: regularUnclosedHTML, barLeads: true)
        expect(regFavs.isEmpty && regFolders.count == 1 && regFolders[0].pageTitle == "Later"
               && regFolders[0].children.compactMap(\.url) == ["https://example.com/later"],
               "regular unclosed folder still lands in folders")

        let readingListHTML = """
            <DL><p>
            <DT><H3>Reading List</H3>
            <DL><p>
            <DT><A HREF="https://example.com/read">Read</A>
            <DT><A HREF="cra://history">History</A>
            """
        var readingSkipped: [ImportSkip] = []
        let (readFavs, readFolders) = SafariImporter.bookmarks(html: readingListHTML, barLeads: true, skip: { readingSkipped.append($0) })
        expect(readFavs.isEmpty && readFolders.isEmpty && readingSkipped.isEmpty,
               "unclosed Reading List stays skipped whole")

        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("cra-safari-edge-\(UUID().uuidString).html")
        let fileHTML = unclosedBarHTML + "\n<DT><A HREF=\"https://example.com/q?v=&amp;lt;x&amp;gt;\">Raw &amp;quot;tag&amp;quot;</A>\n"
        try Data(fileHTML.utf8).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }
        let filePinned = try BookmarksFileImporter.read(tempFile).plan.spaces.first?.pinned ?? []
        expect(filePinned.count == 2
               && filePinned[0].url == "https://example.com/bar"
               && filePinned[1].isFolder
               && filePinned[1].pageTitle == "Bar Sub"
               && filePinned[1].children.map(\.url) == ["https://example.com/nested", "https://example.com/q?v=&lt;x&gt;"]
               && filePinned[1].children.map(\.pageTitle) == ["Nested Link", "Raw &quot;tag&quot;"],
               "BookmarksFileImporter preserves single-pass unescaping and unclosed bar hoisting: \(filePinned.map(\.pageTitle))")
    }

    /// A Firefox root as Firefox and Zen write it: profiles.ini, then one profile with
    /// places.sqlite, Firefox's session store and Zen's sidebar file, each with tabs and
    /// bookmarks at every kind of address.
    private static func firefoxRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-firefox-\(UUID().uuidString)", isDirectory: true)
        let profile = root.appendingPathComponent("abc.default-release", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("[Profile0]\nName=default-release\nIsRelative=1\nPath=abc.default-release\nDefault=1\n".utf8)
            .write(to: root.appendingPathComponent("profiles.ini"))
        var db: OpaquePointer?
        sqlite3_open(profile.appendingPathComponent("places.sqlite").path, &db)
        sqlite3_exec(db, """
            CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
            CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER,
                                        title TEXT, guid TEXT, dateAdded INTEGER);
            INSERT INTO moz_places VALUES (1, 'https://example.com/news', 'News'), (2, 'file:///Users/me/notes.html', 'Notes'),
                (3, 'javascript:void(document.title)', ''), (4, 'about:preferences', ''), (5, 'place:sort=8&maxResults=10', ''),
                (6, 'about:blank', ''), (7, 'blob:https://example.com/5f1c', ''), (8, 'place:type=6', ''), (9, 'javascript:alert(1)', '');
            INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 'root________', 0), (3, 2, NULL, 1, 0, 'toolbar', 'toolbar_____', 0),
                (10, 1, 1, 3, 0, 'News', 'b10', 0), (11, 1, 2, 3, 1, 'Notes', 'b11', 0), (12, 1, 3, 3, 2, 'Bookmarklet', 'b12', 0),
                (13, 1, 4, 3, 3, 'Settings', 'b13', 0), (14, 1, 5, 3, 4, 'Most Visited', 'b14', 0), (15, 1, 6, 3, 5, 'Blank', 'b15', 0),
                (16, 1, 7, 3, 6, 'Download', 'b16', 0), (17, 2, NULL, 3, 7, 'Smart', 'b17', 0), (18, 1, 8, 17, 0, 'Recent Tags', 'b18', 0),
                (19, 2, NULL, 3, 8, 'Tools', 'b19', 0), (20, 1, 9, 19, 0, 'Alert', 'b20', 0);
            """, nil, nil, nil)
        sqlite3_close(db)
        func entry(_ url: String) -> [String: Any] { ["entries": [["url": url, "title": url]], "index": 1, "zenWorkspace": "s1"] }
        let addresses = ["https://example.com/news", "file:///Users/me/notes.html", "javascript:void(document.title)", "about:preferences",
                         "about:blank", "about:newtab", "about:home", "blob:https://example.com/5f1c"]
        try mozLz4(["windows": [["tabs": addresses.map(entry)]]]).write(to: profile.appendingPathComponent("sessionstore.jsonlz4"))
        var pinned = entry("https://status.example.com/now")
        pinned["entries"] = [["url": "https://status.example.com/now", "title": "Status now"]]
        pinned["pinned"] = true
        pinned["_zenPinnedInitialState"] = ["entry": ["url": "about:newtab", "title": "New Tab"]]
        let zenTabs = [pinned] + ["file:///Users/me/notes.html", "javascript:void(document.title)", "about:preferences",
                                  "about:blank", "about:newtab", "blob:https://example.com/5f1c"].map(entry)
        try mozLz4(["spaces": [["uuid": "s1", "name": "Home", "position": 0]], "tabs": zenTabs, "folders": [Any]()])
            .write(to: profile.appendingPathComponent("zen-sessions.jsonlz4"))
        return root
    }

    /// Firefox's mozLz4: "mozLz40\0", the size as a little-endian uint32, one raw LZ4 block.
    private static func mozLz4(_ object: Any) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: object)
        var block = Data(count: json.count + json.count / 255 + 64)
        let n = block.withUnsafeMutableBytes { out in json.withUnsafeBytes { src in
            compression_encode_buffer(out.bindMemory(to: UInt8.self).baseAddress!, out.count,
                                      src.bindMemory(to: UInt8.self).baseAddress!, json.count, nil, COMPRESSION_LZ4_RAW)
        } }
        var size = UInt32(json.count).littleEndian
        return Data("mozLz40\0".utf8) + Data(bytes: &size, count: 4) + block.prefix(n)
    }

    /// A browser someone has already deleted still leaves its profile behind, and the import
    /// reads only that: Chrome and Firefox are offered from their data alone, as Arc, Dia and Zen
    /// are. Requiring the app too left a Chrome switcher with only Safari (X DM, 12 Nov).
    private static func deletedBrowserStillImports() {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let chrome = ImportSource(id: "chrome", name: "Chrome", bundleID: "app.cra.tests.not-installed", kind: .chromium,
                                  dataDir: fixtures.appendingPathComponent("Chromium"))
        expect(!chrome.isInstalled && chrome.isAvailable, "a Chrome profile without the app is offered")
        let firefoxRoot = FileManager.default.temporaryDirectory.appendingPathComponent("cra-firefox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: firefoxRoot) }
        try? FileManager.default.createDirectory(at: firefoxRoot.appendingPathComponent("abc.default-release"), withIntermediateDirectories: true)
        try? Data("[Profile0]\nName=default-release\nIsRelative=1\nPath=abc.default-release\nDefault=1\n".utf8)
            .write(to: firefoxRoot.appendingPathComponent("profiles.ini"))
        FileManager.default.createFile(atPath: firefoxRoot.appendingPathComponent("abc.default-release/places.sqlite").path, contents: Data())
        let firefox = ImportSource(id: "firefox", name: "Firefox", bundleID: "app.cra.tests.not-installed", kind: .firefox, dataDir: firefoxRoot)
        expect(!firefox.isInstalled && firefox.isAvailable, "a Firefox profile without the app is offered")
        let empty = ImportSource(id: "chrome", name: "Chrome", bundleID: "app.cra.tests.not-installed", kind: .chromium,
                                 dataDir: firefoxRoot.appendingPathComponent("none"))
        expect(!empty.isAvailable, "no profile, nothing to offer")
    }

    /// Current macOS can keep Chrome's and Brave's folders from other apps. Cra listed only the
    /// browsers it could read, so Chrome vanished from the picker while Ardia, which asks for
    /// Full Disk Access instead, imported it (X DM, 15 Nov). A folder that is there but refused
    /// is offered, flagged as needing Full Disk Access.
    private static func protectedBrowserAsksForFullDiskAccess() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-protected-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root.appendingPathComponent("Default"), withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("Default/History").path, contents: Data())
        let chrome = ImportSource(id: "chrome", name: "Chrome", bundleID: "app.cra.tests.not-installed", kind: .chromium, dataDir: root)
        expect(chrome.isAvailable && !chrome.needsFullDiskAccess, "a readable Chrome folder needs nothing more")
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? fm.removeItem(at: root)
        }
        expect(chrome.isAvailable, "a Chrome folder macOS won't let Cra read is still offered")
        expect(chrome.needsFullDiskAccess, "and it asks for Full Disk Access")
        let missing = ImportSource(id: "brave", name: "Brave", bundleID: "app.cra.tests.not-installed", kind: .chromium,
                                   dataDir: root.deletingLastPathComponent().appendingPathComponent("cra-none-\(UUID().uuidString)"))
        expect(!missing.isAvailable && !missing.needsFullDiskAccess, "a browser never used is neither offered nor asks")
    }

    // promise: #757
    /// The import list decides from a browser's own folder being there, never from what's inside:
    /// reading inside Chrome's folder on first launch made macOS show "Data Access Blocked … tried
    /// to access your data from other apps" before anything was picked (#757). A folder with
    /// nothing readable in it is offered; reading it waits until it's picked.
    private static func importListReadsNothingInsideABrowsersFolder() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-757-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? fm.removeItem(at: root)
        }
        let chrome = ImportSource(id: "chrome", name: "Chrome", bundleID: "app.cra.tests.not-installed", kind: .chromium, dataDir: root)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        expect(chrome.isAvailable, "an empty Chrome folder that's there is offered: whether it holds a profile shows once it's picked")
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        expect(chrome.isAvailable, "and so is one macOS won't let Cra read")
        let arcHome = fm.temporaryDirectory.appendingPathComponent("cra-757-arc-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: arcHome, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: arcHome) }
        let arc = ImportSource(id: "arc", name: "Arc", bundleID: "app.cra.tests.not-installed", kind: .arc,
                               dataDir: arcHome.appendingPathComponent("User Data"), ownFolder: arcHome)
        expect(arc.isAvailable, "Arc is offered from its own folder, not from StorableSidebar.json inside it")
        let gone = ImportSource(id: "brave", name: "Brave", bundleID: "app.cra.tests.not-installed", kind: .chromium,
                                dataDir: root.appendingPathComponent("never-made"))
        expect(!gone.isAvailable, "a browser whose folder isn't there is listed dimmed")
    }

    /// Chrome signed in to a Google account keeps the bookmarks saved there in AccountBookmarks,
    /// and Local State lists every profile folder. Ardia reads both; Cra looked only for
    /// Bookmarks, History, Cookies and Login Data in folders named Default or "Profile N".
    private static func signedInChromeProfileImports() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-signed-in-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let profile = root.appendingPathComponent("Work", isDirectory: true)
        try? fm.createDirectory(at: profile, withIntermediateDirectories: true)
        try? Data(#"{"profile":{"info_cache":{"Work":{"name":"Work"}},"profiles_order":["Work"]}}"#.utf8)
            .write(to: root.appendingPathComponent("Local State"))
        try? Data("{}".utf8).write(to: profile.appendingPathComponent("Preferences"))
        try? Data(#"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"Docs","url":"https://docs.example.com/"}]}}}"#.utf8)
            .write(to: profile.appendingPathComponent("AccountBookmarks"))
        let profiles = ChromiumImporter.profiles(userData: root)
        expect(profiles.map(\.id) == ["Work"] && profiles.first?.name == "Work", "a profile Local State lists is found by its folder")
        expect(ChromiumImporter.bookmarks(profile: profile).bar.map(\.url) == ["https://docs.example.com/"],
               "bookmarks saved to the Google account come over")
        let chrome = ImportSource(id: "chrome", name: "Chrome", bundleID: "app.cra.tests.not-installed", kind: .chromium, dataDir: root)
        expect(chrome.isAvailable, "a signed-in Chrome with only account bookmarks is offered")
    }

    // promise: #228
    /// Chrome 139 and later turn every Manifest V2 extension off (disable reason 1 << 23);
    /// Cra runs them (extensions-manifest-v2.patch), so an import from Chrome brings uBlock
    /// Origin over turned on unless the person had turned it off too.
    private static func chromiumManifestV2Import() {
        let profile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Chromium/Default")
        expect(ExtensionImporter.disabledIDs(inProfile: profile) == ["bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "dddddddddddddddddddddddddddddddd"],
               "off only for being Manifest V2 counts as on; off by the person as well stays off")
    }

    /// Arc archives unused Today tabs on a 30-minute pass; the selected tab stays.
    @MainActor
    private static func autoArchive() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        store.settings.autoArchiveEnabled = true
        store.settings.autoArchive = .twelveHours
        let idle = store.createTab(url: "https://example.com/idle", select: false)
        let shown = store.createTab(url: "https://example.com/shown", select: true)
        composition.startPeriodicWork {}
        func archived(_ id: UUID) -> Bool { store.item(id) == nil }
        clock.advance(by: 12 * 3600 - 1)
        expect(!archived(idle.id), "a tab is kept until it has been unused for the whole threshold")
        // The model stamps createdAt from the real clock, a moment after this one started:
        // the pass at exactly 12 h still sees the tab as fresh, the one after archives it.
        clock.advance(by: AppComposition.autoArchiveInterval + 1)
        expect(archived(idle.id), "the next pass after the threshold archives it")
        expect(!archived(shown.id), "the selected tab is never archived")
        store.settings.autoArchiveEnabled = false
        let later = store.createTab(url: "https://example.com/later", select: false)
        clock.advance(by: 48 * 3600)
        expect(!archived(later.id), "with auto-archive off nothing is archived")
    }

    // promise: #1129
    /// Library ▸ Archived Tabs' Restore leaves the window on its tab (#1129, Arc 1.176), so the restored tab isn't shown and
    /// noteShown doesn't stamp it. It came back all the same: the next 30-minute pass must not archive it again for an
    /// age from before it was archived. Restore that selects it (⇧⌘T, the command bar) stamped it already.
    @MainActor
    private static func restoredWithoutSelectingOutlivesTheNextArchivePass() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        store.settings.autoArchiveEnabled = true
        store.settings.autoArchive = .twelveHours
        defer { store.settings.autoArchiveEnabled = false }
        let idle = store.createTab(url: "https://example.com/idle-restored", select: false)
        _ = store.createTab(url: "https://example.com/shown-while-restoring", select: true)
        composition.startPeriodicWork {}
        clock.advance(by: 12 * 3600 + AppComposition.autoArchiveInterval + 1)
        guard store.item(idle.id) == nil, store.archive.contains(where: { $0.id == idle.id }) else {
            return expect(false, "the idle tab is auto-archived first")
        }
        guard store.restoreArchived(idle.id, select: false) != nil else { return expect(false, "Restore brings it back") }
        clock.advance(by: AppComposition.autoArchiveInterval + 1)
        expect(store.item(idle.id) != nil, "a tab restored without selecting it stays past the next archive pass")
        clock.advance(by: 12 * 3600 + AppComposition.autoArchiveInterval)
        expect(store.item(idle.id) == nil, "and is archived again once it has been unused for the whole threshold since")
    }

    /// Each pass says how many tabs it sent to the Archive, for Arc's "Auto archived N tabs" toast (X, 25 Nov 2026:
    /// tabs archived overnight looked lost). The launch's pass counts too: after a night away or an update restart it
    /// is the one that archives. An empty tab leaves nothing in the Archive and isn't counted.
    @MainActor
    private static func autoArchiveCounts() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        store.settings.autoArchiveEnabled = true
        store.settings.autoArchive = .twelveHours
        _ = store.createTab(url: "https://example.com/night-one", select: false)
        _ = store.createTab(url: "https://example.com/night-two", select: false)
        _ = store.createTab(url: "", select: false)
        _ = store.createTab(url: "https://example.com/shown", select: true)
        // Away all night: the next launch's pass archives them.
        clock.advance(by: 13 * 3600)
        var passes: [Int] = []
        composition.startPeriodicWork(autoArchived: { passes.append($0) }) {}
        expect(passes == [2], "the launch's pass counts the two pages, not the empty tab or the selected one: \(passes)")
        _ = store.createTab(url: "https://example.com/later", select: false)
        clock.advance(by: 12 * 3600 + AppComposition.autoArchiveInterval + 1)
        expect(passes.last == 1, "a later pass counts its own: \(passes)")
        expect(passes.dropFirst().dropLast().allSatisfy { $0 == 0 }, "passes that archive nothing say 0: \(passes)")
    }

    // promise: #278
    /// 180 days, past Arc's 30 (#278): kept until the whole threshold has passed unused, archived
    /// by the next pass after it; the selected tab and pinned tabs never are.
    @MainActor
    private static func longAutoArchive() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        store.settings.autoArchiveEnabled = true
        store.settings.autoArchive = .oneHundredEightyDays
        let idle = store.createTab(url: "https://example.com/idle-long", select: false)
        let pinned = store.createTab(url: "https://example.com/pinned-long", pinned: true, select: false)
        let shown = store.createTab(url: "https://example.com/shown-long", select: true)
        composition.startPeriodicWork {}
        func archived(_ id: UUID) -> Bool { store.item(id) == nil }
        clock.advance(by: 179 * 86400)
        expect(!archived(idle.id), "a Today tab unused for 179 days is kept at 180")
        clock.advance(by: 86400 + AppComposition.autoArchiveInterval + 1)
        expect(archived(idle.id), "the next pass after 180 days archives it")
        expect(!archived(shown.id), "the selected tab is never archived")
        expect(!archived(pinned.id), "pinned tabs are never auto-archived")
    }

    // promise: #693
    /// Each profile's own "Archive tabs after", as in Arc: a space on a Work profile set to 7 days keeps
    /// its tabs while the Default space's go after 12 hours, and a profile set to Never keeps them all.
    @MainActor
    private static func profileAutoArchive() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        let work = store.createProfile(name: "Work")
        let school = store.createProfile(name: "School")
        let profiles = store.profiles.map(\.id)
        store.settings.setAutoArchive(.after(.twelveHours), profileID: nil, otherProfiles: profiles)
        store.settings.setAutoArchive(.after(.sevenDays), profileID: work.id, otherProfiles: profiles)
        store.settings.setAutoArchive(.never, profileID: school.id, otherProfiles: profiles)
        let home = store.focusedSpaceID
        var workSpace = store.createSpace(title: "Work", emoji: "", focus: false)
        workSpace.profileID = work.id
        store.updateSpace(workSpace)
        var schoolSpace = store.createSpace(title: "School", emoji: "", focus: false)
        schoolSpace.profileID = school.id
        store.updateSpace(schoolSpace)
        let personal = store.createTab(url: "https://example.com/personal", in: home, select: false)
        let job = store.createTab(url: "https://example.com/job", in: workSpace.id, select: false)
        let homework = store.createTab(url: "https://example.com/homework", in: schoolSpace.id, select: false)
        composition.startPeriodicWork {}
        func archived(_ id: UUID) -> Bool { store.item(id) == nil }
        clock.advance(by: 12 * 3600 + AppComposition.autoArchiveInterval + 1)
        expect(archived(personal.id), "the Default space's tab goes after Default's 12 hours")
        expect(!archived(job.id), "the Work space's tab stays: Work archives after 7 days")
        clock.advance(by: 7 * 86400)
        expect(archived(job.id), "after 7 days the Work tab goes too")
        expect(!archived(homework.id), "School's Never keeps its tab")
    }

    /// The sidebar's card for old tabs, after Dia's, in a Space whose profile never archives: it comes with the archive
    /// pass once 10 Today tabs are a day old, Not Now hides it for the profile's week, and Clean Up archives exactly the
    /// tabs it counted, as one Clear that ⌘Z brings back. The old empty tabs do not count, and Clean Up archives them with
    /// the rest, as the pass does. Clean Up Daily sets the profile's Archive tabs after to 24 hours.
    /// OldTabsCardTests (CraCore) has the rule; this is the store that feeds it and acts on it.
    @MainActor
    private static func oldTabsCard() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        let profile = store.createProfile(name: "Old Tabs")
        store.settings.setAutoArchive(.never, profileID: profile.id, otherProfiles: store.profiles.map(\.id))
        // A new profile asks Never, so nobody sees the card until they turn the row on (CleanUpTabsAsk.standard).
        expect(store.settings.askToCleanUpTabs(profileID: profile.id) == .never, "a new profile asks never")
        store.settings.setAskToCleanUpTabs(.onceAWeek, profileID: profile.id)
        var space = store.createSpace(title: "Old Tabs", emoji: "", focus: false)
        space.profileID = profile.id
        store.updateSpace(space)
        store.focusSpace(space.id)
        let old = (1...10).map { store.createTab(url: "https://example.com/old-\($0)", in: space.id, select: false).id }
        let empty = (1...2).map { _ in store.createTab(url: "", in: space.id, select: false).id }
        let shown = store.createTab(url: "https://example.com/shown-old", in: space.id, select: true).id
        let week = 7 * 86400 + 2 * AppComposition.autoArchiveInterval
        composition.startPeriodicWork {}
        expect(store.oldTabsCard(window: nil) == nil, "new tabs bring no card")
        clock.advance(by: 86400 + AppComposition.autoArchiveInterval + 1)
        guard let card = store.oldTabsCard(window: nil) else { return expect(false, "the pass after a day brings the card") }
        // New tabs go to the top of Today (newTabsAtTop), so the sidebar lists the old tabs last made first.
        let listed = (store.item(space.todayContainerID)?.children ?? []).filter { $0 != shown && !empty.contains($0) }
        expect(card.tabs == listed && Set(listed) == Set(old) && card.spaceID == space.id,
               "it counts the 10 old tabs in the sidebar's order, not the empty ones or the one the window shows")
        expect(card.title == "10 tabs haven’t been touched in a while", "the title leaves the empty tabs out: \(card.title)")
        expect(Set(card.due) == Set(old + empty), "Clean Up's due set holds the old empty tabs too")
        expect(!card.offersDontAskAgain, "a first card has no Don't Ask Again")

        expect(store.answerOldTabsCard(.notNow, space: space.id) == 0, "Not Now archives nothing")
        expect(store.oldTabsCard(window: nil) == nil && old.allSatisfy { store.item($0) != nil }, "Not Now hides it, the tabs stay")
        clock.advance(by: 6 * 86400)
        expect(store.oldTabsCard(window: nil) == nil, "hidden for the profile's week")
        clock.advance(by: week - 6 * 86400)
        expect(store.oldTabsCard(window: nil)?.offersDontAskAgain == true, "after the week it comes back with Don't Ask Again")
        store.answerOldTabsCard(.dontAskAgain, space: space.id)
        expect(store.settings.askToCleanUpTabs(profileID: profile.id) == .never && store.oldTabsCard(window: nil) == nil,
               "Don't Ask Again sets the profile's row to Never")
        store.settings.setAskToCleanUpTabs(.onceAWeek, profileID: profile.id)
        expect(store.oldTabsCard(window: nil) != nil, "the row back at Once a week shows it again")

        expect(store.answerOldTabsCard(.cleanUpOnce, space: space.id) == 12,
               "Clean Up Once archives the 10 tabs it counted and the 2 old empty tabs")
        expect(old.allSatisfy { id in store.item(id) == nil && store.archive.contains { $0.id == id && $0.reason == .clear } },
               "into the Archive, as a Clear")
        expect(empty.allSatisfy { id in store.item(id) == nil && !store.archive.contains { $0.id == id } },
               "the old empty tabs go with them and leave no Archive entry, as with the pass")
        expect(store.item(shown) != nil, "the tab the window shows stays")
        expect(store.settings.autoArchive(profileID: profile.id) == .never, "Clean Up Once changes no setting")
        store.reopenLastClosed(undo: true)
        expect(old.allSatisfy { store.item($0) != nil }, "⌘Z brings all of them back")
        expect(store.oldTabsCard(window: nil) == nil, "Clean Up Once waits the week too")

        clock.advance(by: week)
        expect(store.answerOldTabsCard(.cleanUpDaily, space: space.id) == 10, "Clean Up Daily archives them too")
        expect(store.settings.autoArchive(profileID: profile.id) == .after(.twentyFourHours),
               "and sets the profile's Archive tabs after to 24 hours")
        expect(store.oldTabsCard(window: nil) == nil, "at 24 hours the card no longer shows")
    }

    /// Calling oldTabsCard(window:) when Ask to clean up tabs is Never (default) or every enabled profile
    /// auto-archives under 7 days must not read store.prefs, so UpdateBannerView does not re-run on window
    /// resizes, sidebar drags, or tab switches. When enabled, it tracks prefs and updates the card.
    @MainActor
    private static func oldTabsCardDoesNotObservePrefsWhenOff() {
        final class Flag: @unchecked Sendable { var on = false }
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        let store = composition.store
        let space = store.focusedSpace
        let tab = store.createTab(url: "https://example.com/idle-0", in: space.id, select: false).id

        // Default: askToCleanUpTabs is Never. Mutating prefs must not trigger onChange.
        let offChanged = Flag()
        let offCard = withObservationTracking {
            store.oldTabsCard(window: nil)
        } onChange: {
            offChanged.on = true
        }
        expect(offCard == nil, "off by default returns no card")
        store.prefs.sidebarWidth = 280
        store.updateWindow(nil) { $0.frame = "{{0, 0}, {1200, 800}}" }
        store.selectTab(tab)
        expect(!offChanged.on, "ask == .never must not subscribe to store.prefs")

        // Turning ask on while autoArchive is still 12 hours (< 7 days) still cannot show the card.
        store.settings.setAskToCleanUpTabs(.onceAWeek, profileID: nil)
        expect(offChanged.on, "changing settings wakes the observer")
        let shortArchiveChanged = Flag()
        let shortCard = withObservationTracking {
            store.oldTabsCard(window: nil)
        } onChange: {
            shortArchiveChanged.on = true
        }
        expect(shortCard == nil, "archive under 7 days returns no card")
        store.prefs.sidebarWidth = 260
        store.selectTab(nil)
        expect(!shortArchiveChanged.on, "archive < 7 days must not subscribe to store.prefs")

        // With archive == .never and 10 day-old tabs, ask == .never still must not observe store.prefs.
        store.settings.setAskToCleanUpTabs(.never, profileID: nil)
        store.settings.setAutoArchive(.never, profileID: nil, otherProfiles: store.profiles.map(\.id))
        expect(shortArchiveChanged.on, "changing archive wakes the observer")
        let oldTabs = (1...10).map { store.createTab(url: "https://example.com/idle-\($0)", in: space.id, select: false).id }
        composition.startPeriodicWork {}
        clock.advance(by: 86400 + AppComposition.autoArchiveInterval + 1)

        let neverWithOldChanged = Flag()
        let neverWithOldCard = withObservationTracking {
            store.oldTabsCard(window: nil)
        } onChange: {
            neverWithOldChanged.on = true
        }
        expect(neverWithOldCard == nil, "ask == .never returns no card even with 10 day-old tabs")
        store.prefs.sidebarWidth = 290
        store.selectTab(tab)
        expect(!neverWithOldChanged.on, "ask == .never with archive == .never must not subscribe to store.prefs")

        // Turning ask on activates the card and tracks selection changes in store.prefs.
        store.settings.setAskToCleanUpTabs(.onceAWeek, profileID: nil)
        expect(neverWithOldChanged.on, "turning ask on wakes the observer")
        let onChanged = Flag()
        let activeCard = withObservationTracking {
            store.oldTabsCard(window: nil)
        } onChange: {
            onChanged.on = true
        }
        expect(activeCard?.tabs.count == 10, "enabled card counts all 10 idle tabs")
        store.selectTab(oldTabs[0])
        expect(onChanged.on, "when enabled, selecting a tab triggers observation")
        expect(store.oldTabsCard(window: nil) == nil, "selecting one of 10 old tabs drops the card below minimumTabs")
    }

    // promise: #136
    /// Tab sleeping asks the windows once a minute; like Arc, it has no switch.
    @MainActor
    private static func tabSleepCadence() {
        let clock = ManualScheduler()
        let composition = AppComposition(clock: clock)
        var passes = 0
        composition.startPeriodicWork { passes += 1 }
        clock.advance(by: 59)
        expect(passes == 0, "no pass before the first minute")
        clock.advance(by: 1)
        expect(passes == 1, "a pass every minute")
        clock.advance(by: 9 * 60)
        expect(passes == 10, "ten passes in ten minutes")
        composition.startPeriodicWork { passes += 100 }
        expect(clock.pendingCount == 2, "starting again replaces the timers instead of adding to them")
    }

    // promise: #136
    /// Tabs rest on Arc 1.171's own numbers (#136): a page out of sight 30 minutes is voted to
    /// freeze, one out of sight 4 hours sleeps, and the 10 tabs used last are never touched.
    private static func tabRestTimes() {
        expect(AppComposition.tabFreezeAfter == 30 * 60, "a hidden page is voted to freeze after 30 minutes, Arc's timeToFreezeTab")
        expect(TabSleepPolicy.timer(AppSettings().tabSleepAfter).hiddenFor == 4 * 3600 && AppSettings().tabSleepTimerEnabled,
               "a hidden page sleeps after 4 hours, with no setting to turn on, Arc's timeToDiscardTab")
        expect(TabSleepPolicy.protectedRecentTabs == 10 && TabSleepPolicy.timer(AppSettings().tabSleepAfter).keepsRecentTabs,
               "the 10 tabs used last keep their pages, Arc's protectedLRUTabCount")
    }

    /// The integrity check stays quiet through ordinary changes and names a broken link.
    @MainActor
    private static func integrity() {
        let store = AppComposition(clock: ManualScheduler()).store
        expect(store.integrityProblems().isEmpty, "a fresh sidebar is sound")
        let a = store.createTab(url: "https://example.com/a")
        let b = store.createTab(url: "https://example.com/b", pinned: true)
        store.createTab(url: "https://example.com/c", select: false)
        store.archiveTab(a.id, reason: .manual)
        store.reopenLastArchived()
        expect(store.integrityProblems().isEmpty, "creating, pinning, archiving and reopening keep it sound")
        var parent = store.item(b.parentID!)!
        parent.children.removeAll { $0 == b.id }
        store.items[parent.id] = parent
        let problems = store.integrityProblems()
        expect(problems.count == 1 && problems[0].contains("not listed by its parent"), "a tab its parent lost is reported")
        parent.children.append(b.id)
        store.items[parent.id] = parent
        let today = store.focusedSpace.todayContainerID
        var other = store.item(today)!
        other.children.append(b.id)
        store.items[today] = other
        expect(store.integrityProblems().contains { $0.contains("listed by both") }, "a tab listed by two parents is reported")
        other.children.removeLast()
        store.items[today] = other
        let second = store.createSpace(title: "Second", emoji: "2", focus: false)
        store.prefs.windows[0].selectedTabPerSpace[second.id] = b.id
        expect(store.integrityProblems().contains { $0.contains("lives elsewhere") }, "a window selecting another space's tab is reported")
    }

    /// Every kind of damage repair mends, in one flat list of 5,000 tabs; the orphans join Today's list in one write.
    @MainActor
    private static func repairOfALongList() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.space(store.spaceOrder[0])!
        let pinned = space.pinnedContainerID, today = space.todayContainerID
        let pinnedBefore = store.item(pinned)!.children, todayBefore = store.item(today)!.children
        func tab(_ name: String, _ parent: UUID?) -> SidebarItem { .tab("https://example.com/\(name)", parent: parent) }

        let tabs = (0..<5000).map { tab("\($0)", pinned) }
        let empty = SidebarItem.split(parent: pinned)
        var single = SidebarItem.split(parent: pinned), pair = SidebarItem.split(parent: pinned), stray = SidebarItem.split(parent: UUID())
        let lone = tab("lone", single.id), left = tab("left", pair.id), right = tab("right", pair.id)
        single.children = [lone.id]
        pair.children = [left.id, right.id]
        // Unlisted by its parent, under a parent that is gone, under nothing, listed by a list it doesn't point at, and
        // the pane of a split whose own parent is gone (listed until the split collapses).
        let misfiled = tab("misfiled", today), pane = tab("pane", stray.id)
        let orphans = [tab("unlisted", pinned), tab("lost", UUID()), tab("nowhere", nil), misfiled, pane]
        stray.children = [pane.id]
        for it in tabs + [empty, single, pair, stray, lone, left, right] + orphans { store.items[it.id] = it }
        var damaged = tabs.map(\.id), mended = damaged
        damaged.insert(contentsOf: [UUID(), empty.id, single.id, misfiled.id, pair.id], at: 2500)
        damaged += [tabs[0].id, UUID()]
        mended.insert(contentsOf: [lone.id, pair.id], at: 2500)
        mended.append(tabs[0].id)
        store.items[pinned]?.children += damaged
        store.repair()

        expect(store.item(pinned)?.children == pinnedBefore + mended,
               "the long list keeps its order and its duplicate, without what is missing or lives elsewhere")
        expect((tabs + [lone, pair]).allSatisfy { store.item($0.id)?.parentID == pinned }, "what it lists stays under it")
        expect(store.item(pair.id)?.children == [left.id, right.id], "a split with two panes stays")
        expect([empty, single, stray].allSatisfy { store.item($0.id) == nil }, "a split with fewer goes")
        let rescued = store.item(today)!.children
        expect(Array(rescued.prefix(todayBefore.count)) == todayBefore && rescued.count == todayBefore.count + orphans.count
               && Set(rescued.dropFirst(todayBefore.count)) == Set(orphans.map(\.id)), "each orphan joins Today once, after its tabs")
        expect(orphans.allSatisfy { store.item($0.id)?.parentID == today }, "and points at it")
        expect(store.integrityProblems() == ["\(pinned.uuidString.prefix(8)) lists a child twice"], "only the duplicate is left to report")

        for i in 0..<500 {
            let lost = tab("lost/\(i)", UUID())
            store.items[lost.id] = lost
        }
        var changes = store.items.changeCount
        store.repair()
        expect(store.items.changeCount - changes == 501, "500 orphans are 500 tabs changed and one write of Today's list")
        expect(store.item(today)?.children.count == rescued.count + 500, "with all of them in it")
        changes = store.items.changeCount
        store.repair()
        expect(store.items.changeCount == changes, "a list already repaired isn't written")
    }

    /// A pull request that left the results stays for the grace period, then goes, all on the clock.
    @MainActor
    private static func liveFolderExpiry() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        guard let folder = store.createLiveFolder(.github, inSpace: store.focusedSpaceID) else { return expect(false, "a live folder is made") }
        let one = LivePullRequest(owner: "cra", repo: "cra", number: 1, title: "One")
        let two = LivePullRequest(owner: "cra", repo: "cra", number: 2, title: "Two")
        store.applyLiveResults([one, two], to: folder.id, ssoOrganizations: [])
        expect(store.item(folder.id)?.liveFolder?.lastFetch == clock.now && store.children(of: folder.id).count == 2,
               "a refresh fills the folder and stamps the fetch with the clock")
        clock.advance(by: 600)
        store.applyLiveResults([one], to: folder.id, ssoOrganizations: [])
        let gone = store.children(of: folder.id).first { $0.tab?.liveItemURL == two.url }
        expect(gone?.tab?.liveGoneAt == clock.now, "a pull request that left the results is marked gone now")
        expect(store.firstGoneLiveItem == clock.now, "and the background wake-up can be set for it")
        if let gone {
            let selected = store.prefs.windows[0].selectedTabPerSpace
            store.prefs.windows[0].selectedTabPerSpace[store.focusedSpaceID] = gone.id
            expect(store.firstGoneLiveItem == nil, "one open in a window isn't waited for")
            store.prefs.windows[0].selectedTabPerSpace = selected
        }
        clock.advance(by: 3599)
        store.expireLiveItems(olderThan: 3600)
        expect(store.children(of: folder.id).count == 2, "it stays through the grace period")
        clock.advance(by: 1)
        store.expireLiveItems(olderThan: 3600)
        expect(store.children(of: folder.id).map(\.tab?.liveItemURL) == [one.url], "and goes when it ends")
        expect(store.firstGoneLiveItem == nil, "nothing is waited for once it's gone")
        expect(store.integrityProblems().isEmpty, "live folder changes keep the sidebar sound")
    }

    @MainActor
    private static func pluginFolderResults() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let configuration = LiveFolderPluginConfiguration(id: "custom.tasks", settings: [:], filters: ["mine"], sessionOrigins: ["https://example.test"])
        guard let folder = store.createPluginFolder(configuration, title: "Tasks", inSpace: store.focusedSpaceID) else {
            return expect(false, "a plugin folder is created")
        }
        let one = LiveFolderPluginItem(id: "one", url: "https://example.test/one", title: "One", subtitle: "alice", group: "team/app")
        let two = LiveFolderPluginItem(id: "two", url: "https://example.test/two", title: "Two", group: "protected/app")
        store.applyPluginResults(.init(items: [one, two], state: ["cursor": "v1"]), to: folder.id)
        expect(store.item(folder.id)?.liveFolder?.plugin?.state["cursor"] == "v1", "successful plugin results persist updated state")
        expect(store.children(of: folder.id).count == 2, "plugin results create native tabs")
        expect(store.children(of: folder.id).first?.tab?.liveSubtitle == "alice", "plugin subtitles reach the row model")
        guard let tab = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == one.url }) else {
            return expect(false, "the plugin item has a tab")
        }
        store.updateTab(tab.id, url: "https://example.test/other", title: "Other page")
        expect(store.item(tab.id)?.tab?.savedTitle == "Other page", "navigation away uses the page title")
        store.updateTab(tab.id, url: one.url)
        expect(store.item(tab.id)?.tab?.savedTitle == one.title, "returning restores the plugin title without a refresh")
        store.updateTab(tab.id, title: "Page title after returning")
        expect(store.item(tab.id)?.tab?.savedTitle == one.title, "a later page title does not replace the restored plugin title")
        store.updateTab(tab.id, url: "https://example.test/other", title: "Other page")
        store.updateTab(tab.id, url: one.url, title: "Page title on return")
        expect(store.item(tab.id)?.tab?.savedTitle == one.title, "combined URL and title events restore the plugin title")
        let context = store.liveRequestContext(folder.id)
        store.updateLiveFolder(folder.id) { $0.plugin?.filters = [] }
        store.applyPluginResults(.init(items: []), to: folder.id, context: context)
        expect(store.children(of: folder.id).allSatisfy { $0.tab?.liveGoneAt == nil }, "old-filter responses do not remove tabs")
        store.applyPluginResults(.init(items: [one], preservedGroups: ["protected/app"]), to: folder.id)
        store.applyPluginResults(.init(items: [one], preservedGroups: ["protected/app"]), to: folder.id)
        expect(store.children(of: folder.id).allSatisfy { $0.tab?.liveGoneAt == nil }, "protected groups survive consecutive partial authorizations")
        store.updateLiveFolder(folder.id) { $0.plugin?.filters = ["mine"] }
        store.applyPluginResults(.init(items: [one, two]), to: folder.id)
        store.updateLiveFolder(folder.id) { $0.plugin?.filters = [] }
        expect(store.children(of: folder.id).count == 2, "changing a filter waits for its refresh result")
        store.applyLiveFailure(.notSignedIn, to: folder.id)
        expect(store.children(of: folder.id).count == 2, "a failed filter refresh preserves existing tabs")
        store.applyPluginResults(.init(items: [one]), to: folder.id)
        expect(store.children(of: folder.id).map(\.tab?.liveItemURL) == [one.url], "a successful filter refresh removes excluded items without retention")
        store.applyPluginResults(.init(items: []), to: folder.id)
        expect(store.children(of: folder.id).first?.tab?.liveGoneAt != nil, "a later background refresh still retains disappeared items")
        store.applyPluginResults(.init(items: [one, two]), to: folder.id)
        store.updateLiveFolder(folder.id) { $0.hiddenItems = [one.url] }
        store.applyPluginResults(.init(items: [one, two]), to: folder.id)
        clock.advance(by: 121)
        store.expireLiveItems(olderThan: 120)
        expect(store.children(of: folder.id).map(\.tab?.liveItemURL) == [two.url], "hidden plugin items do not return")
        expect(store.integrityProblems().isEmpty, "plugin updates preserve sidebar integrity")
    }

    @MainActor
    private static func liveRepositoryFiltering() {
        for source in [LiveFolderSource.github, .gitlab] {
            let clock = ManualScheduler()
            let store = AppComposition(clock: clock).store
            let space = store.createSpace(title: "Repository filters", emoji: "R", focus: true)
            let server = "https://git.example.test:8443/gitlab"
            guard let folder = store.createLiveFolder(source, inSpace: space.id, serverURL: source == .gitlab ? server : nil) else {
                return expect(false, "a live folder exists for repository filtering")
            }
            let one = source == .gitlab ? gitLabRequest(70, server: server) : LivePullRequest(owner: "company", repo: "app", number: 70, title: "One")
            let two = source == .gitlab ? gitLabRequest(71, server: server) : LivePullRequest(owner: "company", repo: "app", number: 71, title: "Two")
            var other = LivePullRequest(owner: "company", repo: "other", number: 72, title: "Other")
            if source == .gitlab { other.webURL = "\(server)/company/other/-/merge_requests/72" }
            let requests = [one, two, other]
            store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
            guard let selected = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == one.url }),
                  let navigated = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == two.url }) else {
                return expect(false, "the repository's request tabs exist")
            }
            store.selectTab(selected.id)
            store.updateTab(navigated.id, url: "https://example.test/reading", title: "Reading")
            store.updateLiveFolder(folder.id) { $0.filter.hiddenRepositories = [one.repository.uppercased()] }
            store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
            expect(store.item(selected.id) == nil, "excluding a repository removes its request immediately after refresh, even when selected")
            expect(store.selectedTabID == nil, "excluding the selected request clears the window's selection")
            expect(Set(store.children(of: folder.id).compactMap { $0.tab?.liveItemURL }) == [two.url, other.url],
                   "excluding one repository keeps other repositories and a tab navigated away from its request")
            expect(store.item(navigated.id)?.tab?.url == "https://example.test/reading" && store.item(navigated.id)?.tab?.liveGoneAt == nil,
                   "the navigated tab stays in its live folder without an expiry timer")
            clock.advance(by: 600)
            store.expireLiveItems(olderThan: 120)
            expect(store.item(navigated.id) != nil, "the expiry pass does not remove a navigated request tab")
            store.updateLiveFolder(folder.id) { $0.filter.hiddenRepositories = [] }
            store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
            expect(store.children(of: folder.id).count == 3 && store.item(navigated.id)?.tab?.url == "https://example.test/reading",
                   "including the repository restores its requests without replacing a navigated tab")
            store.updateLiveFolder(folder.id) { $0.filter.hiddenRepositories = [one.repository] }
            store.applyLiveResults([other], to: folder.id, ssoOrganizations: [])
            expect(store.item(navigated.id) != nil, "a navigated tab survives even when its excluded request is absent from the response")
            store.updateTab(navigated.id, url: two.url, title: "Two")
            store.applyLiveResults([other], to: folder.id, ssoOrganizations: [])
            expect(store.item(navigated.id) == nil, "returning to the excluded request removes it on the next refresh")
            expect(store.item(folder.id)?.liveFolder?.hiddenItems.isEmpty == true,
                   "excluding a repository does not permanently hide individual requests")
            expect(store.integrityProblems().isEmpty, "repository filtering keeps the sidebar sound")
        }
    }

    @MainActor
    private static func liveRepositoryMenus() {
        for source in [LiveFolderSource.github, .gitlab] {
            let store = AppComposition(clock: ManualScheduler()).store
            let space = store.createSpace(title: "Repository menu", emoji: "R", focus: true)
            let server = "https://git.example.test/gitlab"
            guard let folder = store.createLiveFolder(source, inSpace: space.id, serverURL: source == .gitlab ? server : nil) else {
                return expect(false, "a live folder exists for the repository menu")
            }
            let request = source == .gitlab ? gitLabRequest(80, server: server) : LivePullRequest(owner: "company", repo: "app", number: 80, title: "One")
            store.applyLiveResults([request], to: folder.id, ssoOrganizations: [])
            expect(store.liveRepositories(folder.id) == [request.repository],
                   "the repository menu can use saved live tabs before the manager has fetched anything")
            store.updateLiveFolder(folder.id) { $0.filter.hiddenRepositories = [request.repository.uppercased(), "company/hidden"] }
            let repositories = store.liveRepositories(folder.id)
            expect(repositories.count == 2 && repositories.contains(request.repository) && repositories.contains("company/hidden"),
                   "the repository menu includes hidden repositories without case-only duplicates")
            expect(store.liveRepositories(folder.id, fetched: []).map { $0.lowercased() }.sorted() == [request.repository, "company/hidden"].sorted(),
                   "hidden repositories stay available to reenable even after empty results")
            store.updateLiveFolder(folder.id) { $0.filter.hiddenRepositories = [] }
            expect(store.liveRepositories(folder.id, fetched: ["company/new"]) == ["company/new"],
                   "fresh results replace the saved-tab fallback")
            expect(store.liveRepositories(UUID()).isEmpty, "a deleted folder has no repository menu")
        }
    }

    // promise: #523
    /// A folder that 0.1.47 filled with merged pull requests (GitHub #523) cleans itself up after the
    /// update: the fixed plugin's first refresh leaves them out, they get the usual 120 s grace and go,
    /// except one showing in a window, which goes once the window shows something else.
    @MainActor
    private static func mergedPullRequestsLeaveAnUpdatedFolder() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        guard let folder = store.createLiveFolder(.github, inSpace: store.focusedSpaceID) else { return expect(false, "a live folder is made") }
        func pr(_ number: Int, _ title: String) -> LiveFolderPluginItem {
            let url = "https://github.com/team/app/pull/\(number)"
            return LiveFolderPluginItem(id: url, url: url, title: title, group: "team/app")
        }
        let open = pr(1, "Open"), merged = pr(2, "Merged"), shown = pr(3, "Merged and on screen")
        store.applyPluginResults(.init(items: [open, merged, shown]), to: folder.id)
        expect(store.children(of: folder.id).count == 3, "the folder as 0.1.47 left it, merged ones included")
        guard let shownTab = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == shown.url }) else {
            return expect(false, "the shown pull request has a tab")
        }
        store.prefs.windows[0].selectedTabPerSpace[store.focusedSpaceID] = shownTab.id

        clock.advance(by: 600)
        store.applyPluginResults(.init(items: [open]), to: folder.id)
        expect(store.children(of: folder.id).filter { $0.tab?.liveGoneAt == clock.now }.compactMap(\.tab?.liveItemURL).sorted()
               == [merged.url, shown.url], "the first refresh after the update marks both merged ones gone")
        clock.advance(by: 119)
        store.expireLiveItems(olderThan: 120)
        expect(store.children(of: folder.id).count == 3, "they stay through the grace period")
        clock.advance(by: 1)
        store.expireLiveItems(olderThan: 120)
        expect(store.children(of: folder.id).compactMap(\.tab?.liveItemURL).sorted() == [open.url, shown.url],
               "then the merged one goes, the one on screen stays")
        guard let openTab = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == open.url }) else {
            return expect(false, "the open pull request has a tab")
        }
        store.prefs.windows[0].selectedTabPerSpace[store.focusedSpaceID] = openTab.id
        store.expireLiveItems(olderThan: 120)
        expect(store.children(of: folder.id).compactMap(\.tab?.liveItemURL) == [open.url],
               "and it goes once the window shows another tab; only the open pull request is left")
        clock.advance(by: 600)
        store.applyPluginResults(.init(items: [open]), to: folder.id)
        store.expireLiveItems(olderThan: 120)
        expect(store.children(of: folder.id).compactMap(\.tab?.liveItemURL) == [open.url], "later refreshes don't bring them back")
        expect(store.integrityProblems().isEmpty, "the cleanup keeps the sidebar sound")
    }

    // promise: #697
    /// A pull request merged or closed while its tab sits on one of its own pages (Files changed, a
    /// comment link, owner/repo in another case, a query) leaves the folder after the grace like an
    /// unopened one. Before #697 only a tab on exactly the listed address could go, so a pull
    /// request you'd looked at stayed in the folder for good. A tab on another page stays (Arc).
    @MainActor
    private static func closedPullRequestsLeaveFromTheirOwnPages() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        guard let folder = store.createLiveFolder(.github, inSpace: store.focusedSpaceID) else { return expect(false, "a live folder is made") }
        func pr(_ number: Int) -> LiveFolderPluginItem {
            let url = "https://github.com/team/app/pull/\(number)"
            return LiveFolderPluginItem(id: url, url: url, title: "PR \(number)", group: "team/app")
        }
        let open = pr(1), files = pr(5), comment = pr(6), query = pr(7), other = pr(8), longer = pr(9)
        store.applyPluginResults(.init(items: [open, files, comment, query, other, longer]), to: folder.id)
        func tab(_ item: LiveFolderPluginItem) -> UUID? { store.children(of: folder.id).first { $0.tab?.liveItemURL == item.url }?.id }
        guard let filesTab = tab(files), let commentTab = tab(comment), let queryTab = tab(query),
              let otherTab = tab(other), let longerTab = tab(longer), let openTab = tab(open) else {
            return expect(false, "every pull request has a tab")
        }
        store.updateTab(filesTab, url: files.url + "/files", title: "Files")
        store.updateTab(commentTab, url: "https://github.com/Team/App/pull/6#issuecomment-42", title: "Comment")
        store.updateTab(queryTab, url: query.url + "?w=1", title: "Query")
        store.updateTab(otherTab, url: "https://example.test/reading", title: "Reading")
        store.updateTab(longerTab, url: "https://github.com/team/app/pull/90", title: "Another pull request")
        store.prefs.windows[0].selectedTabPerSpace[store.focusedSpaceID] = openTab

        clock.advance(by: 600)
        store.applyPluginResults(.init(items: [open]), to: folder.id)
        clock.advance(by: 120)
        store.expireLiveItems(olderThan: 120)
        let left = Set(store.children(of: folder.id).compactMap(\.tab?.liveItemURL))
        expect(left == [open.url, other.url, longer.url],
               "merged pull requests on their own pages go; one on another page or another pull request stays: \(left)")
        expect(store.item(longerTab)?.tab?.savedTitle == "Another pull request", "pull request 90's page keeps its own title, not pull request 9's")
        expect(store.item(filesTab) == nil || store.item(filesTab)?.tab?.savedTitle == "PR 5", "a pull request's own pages keep its title")
        expect(store.integrityProblems().isEmpty, "the cleanup keeps the sidebar sound")
    }

    // promise: #697
    /// The other half of #697 stays as Arc has it (its hiddenItems): a pull request closed out of the
    /// folder by hand stays out on every refresh, and Reopen Closed Tab (⇧⌘T) puts it back.
    @MainActor
    private static func closedPullRequestsStayOutAcrossRefreshes() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        guard let folder = store.createLiveFolder(.github, inSpace: store.focusedSpaceID) else { return expect(false, "a live folder is made") }
        let items = [1, 2].map { n -> LiveFolderPluginItem in
            let url = "https://github.com/team/app/pull/\(n)"
            return LiveFolderPluginItem(id: url, url: url, title: "PR \(n)", group: "team/app")
        }
        store.applyPluginResults(.init(items: items), to: folder.id)
        guard let closed = store.children(of: folder.id).first(where: { $0.tab?.liveItemURL == items[1].url }) else {
            return expect(false, "the pull request has a tab")
        }
        store.archiveTab(closed.id, reason: .manual)
        for _ in 0..<3 {
            clock.advance(by: 600)
            store.applyPluginResults(.init(items: items), to: folder.id)
            store.expireLiveItems(olderThan: 120)
        }
        expect(store.children(of: folder.id).compactMap(\.tab?.liveItemURL) == [items[0].url], "refreshes leave the closed pull request out")
        if let archived = store.archive.first(where: { $0.item.tab?.liveItemURL == items[1].url }) { store.restoreArchived(archived.id, select: false) }
        clock.advance(by: 600)
        store.applyPluginResults(.init(items: items), to: folder.id)
        expect(Set(store.children(of: folder.id).compactMap(\.tab?.liveItemURL)) == Set(items.map(\.url)),
               "Reopen Closed Tab puts it back, and the next refresh keeps it")
        expect(store.item(folder.id)?.liveFolder?.hiddenItems.isEmpty == true, "nothing is hidden once it's back")
    }

    @MainActor
    private static func liveFolderExpiryKeepsNavigatedPages() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let space = store.createSpace(title: "Navigated live request", emoji: "R", focus: true)
        guard let folder = store.createLiveFolder(.github, inSpace: space.id) else { return expect(false, "a live folder exists") }
        let request = LivePullRequest(owner: "company", repo: "app", number: 90, title: "One")
        store.applyLiveResults([request], to: folder.id, ssoOrganizations: [])
        guard let tab = store.children(of: folder.id).first else { return expect(false, "a live request tab exists") }
        store.applyLiveResults([], to: folder.id, ssoOrganizations: [])
        store.updateTab(tab.id, url: "https://example.test/reading", title: "Reading")
        clock.advance(by: 600)
        store.expireLiveItems(olderThan: 120)
        expect(store.item(tab.id)?.tab?.url == "https://example.test/reading", "expiry preserves the page a closed request navigated to")
        store.updateTab(tab.id, url: request.url, title: "One")
        store.expireLiveItems(olderThan: 120)
        expect(store.item(tab.id) == nil, "a closed request can expire once the tab is back on its request page")
        expect(store.integrityProblems().isEmpty, "expiry of a navigated live request keeps the sidebar sound")
    }

    private static func gitLabRequest(_ number: Int, server: String = "https://git.example.test") -> LivePullRequest {
        var request = LivePullRequest(owner: "company/team", repo: "app", number: number, title: "Merge request \(number)", createdByMe: true)
        request.webURL = "\(server)/company/team/app/-/merge_requests/\(number)"
        return request
    }

    @MainActor
    private static func liveFoldersRejectStandaloneSpaces() {
        let store = AppComposition(clock: ManualScheduler()).store
        let windows = [store.addBlankWindow(frame: nil), store.addIncognitoWindow(frame: nil)]
        for window in windows {
            let space = store.focusedSpaceID(window: window.id)
            for source in [LiveFolderSource.github, .gitlab] {
                expect(store.createLiveFolder(source, inSpace: space, serverURL: source == .gitlab ? "https://gitlab.com" : nil) == nil,
                       "neither provider creates live folders inside Blank or Incognito windows")
            }
        }
        expect(store.integrityProblems().isEmpty, "rejected live folders leave standalone windows unchanged")
    }

    @MainActor
    private static func gitLabProfileChangeKeepsNavigatedPages() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "GitLab navigated pages", emoji: "G", focus: true)
        guard let folder = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test") else { return expect(false, "a GitLab folder exists") }
        store.applyLiveResults([gitLabRequest(60)], to: folder.id, ssoOrganizations: [])
        guard let tab = store.tabs(under: folder.id).first else { return expect(false, "an MR tab exists") }
        store.selectTab(tab.id)
        store.updateTab(tab.id, url: "https://example.test/reading", title: "Reading")
        let profile = store.createProfile(name: "Other account")
        store.setProfile(profile.id, forSpace: space.id)
        expect(store.item(tab.id)?.tab?.url == "https://example.test/reading" && store.item(tab.id)?.tab?.savedTitle == "Reading",
               "a profile change keeps the page a live tab navigated to")
        expect(store.item(tab.id)?.parentID == space.todayContainerID && store.selectedTabID == tab.id,
               "the navigated page remains selected as an ordinary Today tab")
        expect(store.item(tab.id)?.tab?.liveItemURL == nil && store.integrityProblems().isEmpty,
               "the preserved page is no longer controlled by the live folder")
    }

    @MainActor
    private static func gitLabProfileChangeClearsResults() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "GitLab profiles", emoji: "G", focus: true)
        guard let folder = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test") else { return expect(false, "a GitLab folder exists") }
        store.applyLiveResults([gitLabRequest(41)], to: folder.id, ssoOrganizations: [])
        let oldContext = store.liveRequestContext(folder.id)
        store.updateLiveFolder(folder.id) { $0.hiddenItems = ["https://git.example.test/private/mr"] }
        let profile = store.createProfile(name: "Other GitLab account")
        store.setProfile(profile.id, forSpace: space.id)
        expect(store.tabs(under: folder.id).isEmpty, "changing profile clears the previous account's MR tabs")
        expect(store.item(folder.id)?.liveFolder?.lastFetch == nil, "changing profile makes the folder refresh at once")
        expect(store.item(folder.id)?.liveFolder?.hiddenItems.isEmpty == true, "the new profile does not inherit another account's exclusions")
        store.applyLiveResults([gitLabRequest(41)], to: folder.id, ssoOrganizations: [], context: oldContext)
        store.applyLiveFailure(.notSignedIn, to: folder.id, context: oldContext)
        expect(store.tabs(under: folder.id).isEmpty && store.item(folder.id)?.liveFolder?.lastError == nil,
               "late successes and failures from the previous profile are ignored")
        store.setProfile(nil, forSpace: space.id)
        expect(store.liveRequestContext(folder.id) != oldContext, "switching away and back still invalidates the original request")
        store.applyLiveResults([gitLabRequest(41)], to: folder.id, ssoOrganizations: [], context: oldContext)
        expect(store.tabs(under: folder.id).isEmpty, "returning to the original profile cannot revive an obsolete response")
        expect(store.integrityProblems().isEmpty, "profile invalidation keeps the tree sound")
    }

    @MainActor
    private static func gitLabFolderMovesRejectDuplicateServers() {
        let store = AppComposition(clock: ManualScheduler()).store
        let a = store.createSpace(title: "GitLab A", emoji: "A", focus: true)
        let b = store.createSpace(title: "GitLab B", emoji: "B", focus: false)
        guard let one = store.createLiveFolder(.gitlab, inSpace: a.id, serverURL: "https://git.example.test"),
              let two = store.createLiveFolder(.gitlab, inSpace: b.id, serverURL: "https://git.example.test") else { return expect(false, "both spaces have a server folder") }
        store.moveTab(one.id, toSpace: b.id)
        expect(store.spaceID(ofItem: one.id) == a.id && store.spaceID(ofItem: two.id) == b.id, "a folder move cannot create a duplicate server in the destination")
        let wrapper = store.createFolder(named: "Work", in: a.pinnedContainerID)
        store.moveItem(one.id, to: wrapper.id, index: nil)
        store.moveTab(wrapper.id, toSpace: b.id)
        expect(store.spaceID(ofItem: wrapper.id) == a.id, "wrapping a live folder does not bypass server uniqueness")
        let c = store.createSpace(title: "GitLab C", emoji: "C", focus: false)
        let profile = store.createProfile(name: "GitLab C account")
        store.setProfile(profile.id, forSpace: c.id)
        store.applyLiveResults([gitLabRequest(42)], to: one.id, ssoOrganizations: [])
        let context = store.liveRequestContext(one.id)
        store.moveTab(wrapper.id, toSpace: c.id)
        expect(store.spaceID(ofItem: one.id) == c.id && store.tabs(under: one.id).isEmpty,
               "moving a wrapper to a different profile invalidates its live folder results")
        store.applyLiveResults([gitLabRequest(42)], to: one.id, ssoOrganizations: [], context: context)
        expect(store.tabs(under: one.id).isEmpty, "a pre-move response cannot cross into the new profile")
        expect(store.integrityProblems().isEmpty, "rejected moves keep both spaces sound")
    }

    @MainActor
    private static func gitLabMultipleServers() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "GitLab servers", emoji: "G", focus: true)
        guard let one = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test"),
              let two = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://gitlab.com") else {
            return expect(false, "folders for two GitLab servers can be created")
        }
        expect(one.id != two.id && one.title == "Merge Requests" && two.title == "Merge Requests",
               "each server has its own folder, named like Arc's Pull Requests folder")
        expect(one.liveFolder?.filter.attributes == [.authored, .reviewRequests, .assigned], "every filter starts on, as in Arc")
        let duplicate = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "HTTPS://GIT.EXAMPLE.TEST:443/")
        expect(duplicate?.id == one.id, "equivalent server URLs reuse the existing folder")
        expect(store.liveFolder(.gitlab, inSpace: space.id, serverURL: "gitlab.com/")?.id == two.id, "server lookup identifies the right folder")
        store.applyLiveResults([gitLabRequest(30)], to: one.id, ssoOrganizations: [])
        store.applyLiveResults([gitLabRequest(30, server: "https://gitlab.com")], to: two.id, ssoOrganizations: [])
        if let tab = store.tabs(under: one.id).first { store.archiveTab(tab.id, reason: .manual) }
        expect(store.item(one.id)?.liveFolder?.hiddenItems.count == 1 && store.item(two.id)?.liveFolder?.hiddenItems.isEmpty == true,
               "hidden lists are independent even for matching project names and MR numbers")
        let three = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test:8443/gitlab")
        expect(three != nil && three?.id != one.id, "ports and installation paths distinguish GitLab instances")
        expect(store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "file:///etc") == nil, "invalid servers are rejected")
        let github = store.createLiveFolder(.github, inSpace: space.id)
        expect(store.createLiveFolder(.github, inSpace: space.id)?.id == github?.id, "GitHub still has one folder per space")
        store.deleteFolder(one.id)
        expect(store.item(two.id) != nil && store.tabs(under: two.id).count == 1, "deleting a server folder leaves the other server untouched")
        expect(store.integrityProblems().isEmpty, "multiple server folders keep the sidebar sound")
    }

    @MainActor
    private static func gitLabHiddenItems() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "GitLab hidden", emoji: "G", focus: true)
        guard let folder = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test") else {
            return expect(false, "a GitLab live folder is made")
        }
        let requests = [gitLabRequest(10), gitLabRequest(11)]
        store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
        for tab in store.tabs(under: folder.id) { store.archiveTab(tab.id, reason: .manual) }
        expect(Set(store.item(folder.id)?.liveFolder?.hiddenItems ?? []) == Set(requests.map(\.url)), "closing an MR's tab hides it, as in Arc")
        store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
        expect(store.tabs(under: folder.id).isEmpty, "refreshing does not restore hidden merge requests")
        if let archived = store.archive.first(where: { $0.item.tab?.liveItemURL == requests[1].url }) { store.restoreArchived(archived.id, select: false) }
        expect(store.tabs(under: folder.id).map(\.tab?.liveItemURL) == [requests[1].url], "Reopen Closed Tab puts the MR back in its folder")
        expect(store.item(folder.id)?.liveFolder?.hiddenItems == [requests[0].url], "the other MR remains hidden")
        guard let moved = store.tabs(under: folder.id).first else { return expect(false, "a tab can be moved out") }
        store.moveItem(moved.id, to: space.todayContainerID, index: 0)
        expect(store.item(folder.id)?.liveFolder?.hiddenItems.count == 2 && store.item(moved.id)?.tab?.liveItemURL == nil,
               "dragging an MR out of the folder hides it too")
        expect(store.integrityProblems().isEmpty, "hide and restore keep the sidebar sound")
    }

    @MainActor
    private static func gitLabFolderExpiryAndDeletion() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let space = store.createSpace(title: "GitLab expiry", emoji: "G", focus: true)
        guard let folder = store.createLiveFolder(.gitlab, inSpace: space.id, serverURL: "https://git.example.test") else {
            return expect(false, "a GitLab live folder is made")
        }
        let requests = [gitLabRequest(20), gitLabRequest(21)]
        store.applyLiveResults(requests, to: folder.id, ssoOrganizations: [])
        store.applyLiveResults([requests[0]], to: folder.id, ssoOrganizations: [])
        clock.advance(by: 121)
        store.expireLiveItems(olderThan: 120)
        expect(store.tabs(under: folder.id).map(\.tab?.liveItemURL) == [requests[0].url], "a merged MR leaves after the grace period")
        expect(store.item(folder.id)?.liveFolder?.hiddenItems.isEmpty == true, "automatic expiry never hides an MR")
        let tabs = store.tabs(under: folder.id).map(\.id)
        store.deleteFolder(folder.id)
        expect(store.item(folder.id) == nil && tabs.allSatisfy { store.item($0) == nil }, "deleting the folder deletes its MR tabs")
        expect(store.integrityProblems().isEmpty, "deleting a live folder leaves no orphan tabs")
    }

    /// Every date the store writes comes from its clock.
    @MainActor
    private static func stampsUseTheClock() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        clock.advance(by: 86400)
        let a = store.createTab(url: "https://example.com/a"), b = store.createTab(url: "https://example.com/b")
        expect(store.item(b.id)?.tab?.timeLastActiveAt == clock.now, "selecting a tab stamps it with the clock")
        let split = store.createSplit(with: [a.id, b.id])
        expect(split?.split?.timeLastActiveAt == clock.now, "a new split is stamped with the clock")
        store.recordVisit(url: "https://example.com/a", title: "A", profile: nil)
        expect(store.history["https://example.com/a"]?.lastVisit == clock.now, "history visits use the clock")
        store.archiveLittleWindowPage(url: "https://example.com/little", title: "Little", profile: nil)
        expect(store.archive.first?.archivedAt == clock.now, "a Little Window's page is archived at the clock's time")
        let incognito = store.addIncognitoWindow(frame: nil)
        expect(incognito.focusedSpaceID.flatMap { store.spaces[$0] }?.createdAt == clock.now, "an incognito space is made at the clock's time")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #2320
    /// ⇧⌘T after a tab and then a Little Window closed brings back the tab, as in Arc: the Little Window's page stays in
    /// the archive, and is no hindrance to undoing Delete Space or Remove Favorite either.
    @MainActor
    private static func reopenPassesOverALittleWindow() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let kept = store.createTab(url: "https://example.com/kept"), closed = store.createTab(url: "https://example.com/closed", select: false)
        store.selectTab(kept.id)
        store.archiveTabClosedWithCommandW(closed.id)
        store.archiveLittleWindowPage(url: "https://example.com/little", title: "Little", profile: nil)
        expect(store.archive.first?.fromLittleWindow == true, "set up: the Little Window closed last")
        expect(store.reopenLastClosed() == .archived(closed.id) && store.item(closed.id) != nil, "⇧⌘T brings back the tab")
        expect(store.archive.compactMap { $0.item.tab?.url } == ["https://example.com/little"], "the Little Window's page stays in the archive")
        expect(store.reopenLastClosed() == nil && store.archive.count == 1, "and ⇧⌘T again brings back nothing")
    }

    // promise: #1019
    /// A Little Window's archived page keeps the profile it was on, so another profile's ⌘T doesn't suggest it; one
    /// archived before Cra kept it is still suggested everywhere. Tabs closed in a space go by that space's profile.
    @MainActor
    private static func littleWindowArchiveKeepsItsProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        store.archiveLittleWindowPage(url: "https://example.com/work-little", title: "Work little", profile: work.id)
        store.archiveLittleWindowPage(url: "https://example.com/home-little", title: "Home little", profile: nil)
        store.appendArchived(ArchivedItem(archivedAt: Date(timeIntervalSince1970: 1_700_000_000), reason: .manual, sourceSpaceID: nil,
                                          wasPinned: false, item: SidebarItem.tab("https://example.com/old-little", title: "Old", parent: nil),
                                          fromLittleWindow: true))
        func suggested(_ profile: UUID?) -> Set<String> {
            Set(store.archive.filter { CommandBarProfileScope.suggests($0, spaceProfile: { store.profileID(space: $0) }, on: profile) }
                .compactMap { $0.item.tab?.url })
        }
        expect(store.archive.first { $0.item.tab?.url == "https://example.com/work-little" }?.sourceProfile == work.id.uuidString,
               "the Little Window's profile is kept on its entry")
        expect(suggested(work.id) == ["https://example.com/work-little", "https://example.com/old-little"], "Work's bar: \(suggested(work.id))")
        expect(suggested(nil) == ["https://example.com/home-little", "https://example.com/old-little"], "Default's bar: \(suggested(nil))")
        let fresh = store.createProfile(name: "Fresh")
        expect(suggested(fresh.id) == ["https://example.com/old-little"], "a new profile gets none of the others' Little Window pages")
    }

    // promise: #2811
    /// A deleted space's archived tabs keep the profile they were on, so Default's ⌘T doesn't suggest them and their own
    /// profile's still does: those open as it goes, those closed in it before, and one archived before Cra kept the profile.
    @MainActor
    private static func deletedSpacesArchiveKeepsItsProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        let space = store.createSpace(title: "Work", emoji: "").id
        store.setProfile(work.id, forSpace: space)
        let closed = store.createTab(url: "https://deleted.example/closed", in: space, select: false).id
        store.archiveTab(closed, reason: .manual)
        store.createTab(url: "https://deleted.example/open", in: space, select: false)
        store.appendArchived(ArchivedItem(archivedAt: Date(timeIntervalSince1970: 1_700_000_000), reason: .manual, sourceSpaceID: space,
                                          wasPinned: false, item: SidebarItem.tab("https://deleted.example/old", title: "Old", parent: nil)))
        func suggested(_ profile: UUID?) -> Set<String> {
            Set(store.archive.filter { CommandBarProfileScope.suggests($0, spaceProfile: { store.liveProfile(space: $0) }, on: profile) }
                .compactMap { $0.item.tab?.url })
        }
        let all: Set = ["https://deleted.example/closed", "https://deleted.example/open", "https://deleted.example/old"]
        store.deleteSpace(space)
        expect(store.liveProfile(space: space) == nil, "a deleted space has no profile, not Default's")
        expect(suggested(work.id) == all, "their own profile's bar: \(suggested(work.id))")
        expect(suggested(nil).isDisjoint(with: all), "Default's bar has none: \(suggested(nil))")
    }

    /// Linear loads as "Linear" and puts the issue's title in after its load ended: the visit saved with
    /// "Linear" takes the issue's (HistoryTitle), so the pinned tab's recent pages card lists the issues.
    /// A page with no visit gets none, and the visit keeps its count and date (30 Nov 2026).
    @MainActor
    private static func aLateTitleRetitlesTheVisit() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let url = "https://linear.app/cra/issue/CRA-12/command-bar-jumps"
        store.recordVisit(url: url, title: "Linear", profile: nil)
        let visited = store.history[url]
        clock.advance(by: 1)
        store.retitleVisit(url: url, title: "CRA-12 Command bar jumps")
        expect(store.history[url]?.title == "CRA-12 Command bar jumps", "the visit takes the title the page set after its load")
        expect(store.history[url]?.visitCount == visited?.visitCount && store.history[url]?.lastVisit == visited?.lastVisit,
               "and stays one visit, at the time it was made")
        store.retitleVisit(url: "https://linear.app/cra/issue/CRA-13/other", title: "CRA-13 Other")
        expect(store.history["https://linear.app/cra/issue/CRA-13/other"] == nil, "an address the page moved to is no visit")
        store.retitleVisit(url: url, title: "")
        expect(store.history[url]?.title == "CRA-12 Command bar jumps", "an empty title leaves it")
    }

    // promise: #609
    /// A page's history entry keeps the profiles it was visited in, so a space's ⌘T suggests only its
    /// own profile's pages (CommandBarProfileScope). One visited on two profiles is suggested on both.
    @MainActor
    private static func visitsRememberTheirProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        store.recordVisit(url: "https://example.com/work", title: "Work page", profile: work.id)
        store.recordVisit(url: "https://example.com/home", title: "Home page", profile: nil)
        store.recordVisit(url: "https://example.com/both", title: "Both", profile: nil)
        store.recordVisit(url: "https://example.com/both", title: "Both", profile: work.id)
        store.recordVisit(url: "https://example.com/both", title: "Both", profile: work.id)
        let suggested = { (profile: UUID?) in
            Set(store.history.values.filter { CommandBarProfileScope.suggests($0, on: profile) }.map(\.url))
        }
        expect(suggested(work.id) == ["https://example.com/work", "https://example.com/both"], "Work's bar: \(suggested(work.id))")
        expect(suggested(nil) == ["https://example.com/home", "https://example.com/both"], "Default's bar: \(suggested(nil))")
        expect(store.history["https://example.com/both"]?.profiles == ["default", work.id.uuidString], "each profile once, in visit order")
        expect(store.history["https://example.com/both"]?.visitCount == 3, "visits still count across profiles")
    }

    @MainActor
    private static func quickActionsSurviveRelaunch() {
        let store = AppComposition(clock: ManualScheduler()).store
        expect(store.quickActions.destinations.isEmpty, "no presets")
        expect(store.saveQuickAction(alias: "doc", url: "https://docs.new") == nil, "add an alias")
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.quickActions.url(for: "doc") == "https://docs.new", "quit saves a pending edit")
        reloaded.removeQuickAction("doc")
        reloaded.flushSaves()
        expect(AppComposition(clock: ManualScheduler()).store.quickActions.destinations.isEmpty, "a removed alias stays gone")
    }

    // promise: #2181
    @MainActor
    private static func dynamicQuickActionsSurviveRelaunch() {
        let store = AppComposition(clock: ManualScheduler()).store
        expect(store.quickActions.entries.isEmpty, "no presets")
        expect(store.saveQuickAction(alias: "work", url: "https://example.test/team") == nil, "a static destination")
        let script = "return currentURL;"
        expect(store.saveQuickAction(alias: "gh", action: .javaScript(script)) == nil, "a script body")
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.quickActions.url(for: "work") == "https://example.test/team", "the static URL is unchanged")
        expect(reloaded.quickActions.entries["gh"] == .javaScript(script), "the script body survives relaunch")
        expect(reloaded.saveQuickAction(alias: "gh", url: "https://github.com", replacing: "gh") == nil, "change destination type")
        expect(AppComposition(clock: ManualScheduler()).store.quickActions.url(for: "gh") == "https://github.com", "changing type is persisted")
        reloaded.removeQuickAction("gh")
        reloaded.removeQuickAction("work")
        expect(AppComposition(clock: ManualScheduler()).store.quickActions.entries.isEmpty, "removal is persisted")
    }

    // promise: #2181
    @MainActor
    private static func quickActionFilesStayReadableByOlderCra() throws {
        let store = AppComposition(clock: ManualScheduler()).store
        let urls = ["work": "https://example.test/team"]
        let script = "return currentURL;"
        expect(store.saveQuickAction(alias: "work", url: urls["work"]!) == nil, "add a URL")
        expect(store.saveQuickAction(alias: "gh", action: .javaScript(script)) == nil, "add a script")

        func read(_ name: String) throws -> [String: String] {
            let data = try Data(contentsOf: AppPaths.supportDir.appendingPathComponent(name))
            return try JSONDecoder().decode([String: String].self, from: data)
        }
        let savedURLs = try read("quick-actions.json")
        let savedScripts = try read("quick-action-scripts.json")
        expect(savedURLs == urls, "an older Cra reads every URL even with scripts present")
        expect(savedScripts == ["gh": script], "scripts have their own string dictionary")

        expect(store.saveQuickAction(alias: "gh", url: "https://github.com", replacing: "gh") == nil, "script becomes URL")
        let scriptsAfterReplacement = try read("quick-action-scripts.json")
        expect(scriptsAfterReplacement.isEmpty, "changing type removes the old script")
        expect(store.saveQuickAction(alias: "work", action: .javaScript(script), replacing: "work") == nil, "URL becomes script")
        let urlsAfterReplacement = try read("quick-actions.json")
        expect(urlsAfterReplacement == ["gh": "https://github.com"], "changing type removes the old URL")
        expect(store.saveQuickAction(alias: "gh", action: .javaScript(script), replacing: "work") != nil, "types share one namespace")
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.quickActions.entries["work"] == .javaScript(script), "both files load together")
        expect(reloaded.quickActions.url(for: "gh") == "https://github.com", "the other type survives relaunch")
        reloaded.removeQuickAction("work")
        reloaded.removeQuickAction("gh")
        let removedURLs = try read("quick-actions.json")
        let removedScripts = try read("quick-action-scripts.json")
        expect(removedURLs.isEmpty, "URL removal is persisted")
        expect(removedScripts.isEmpty, "script removal is persisted")
    }

    // promise: #729
    /// history.json from before #609 has no profiles, so every profile's ⌘T suggested it. At launch each
    /// such entry takes the profiles whose Chromium History has its page: Work's page is suggested on
    /// Work only, Default's on Default only; one no History has stays on every profile. A History that
    /// can't be read changes nothing.
    @MainActor
    private static func historyFromBeforeProfilesTakesThemFromChromium() {
        func old(_ url: String) -> HistoryEntry {
            HistoryEntry(url: url, title: "Old", lastVisit: Date(timeIntervalSince1970: 1_700_000_000), visitCount: 2)
        }
        let urls = ["https://example.com/work-only", "https://example.com/home-only", "https://example.com/expired"]
        JSONStore<[HistoryEntry]>("history.json").saveNow(urls.map(old))
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-chromium-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func history(_ folder: String, _ pages: [String]) {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var db: OpaquePointer?
            sqlite3_open(dir.appendingPathComponent("History").path, &db)
            sqlite3_exec(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR)", nil, nil, nil)
            for p in pages { sqlite3_exec(db, "INSERT INTO urls (url, title) VALUES ('\(p)', '')", nil, nil, nil) }
            sqlite3_close(db)
        }
        func attribute() {
            var finished = false
            store.attributeHistoryProfiles(chromium: root) { finished = true }
            let deadline = Date().addingTimeInterval(10)
            while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            expect(finished, "the attribution finishes")
        }
        func suggested(_ profile: UUID?) -> Set<String> {
            Set(store.history.values.filter { urls.contains($0.url) && CommandBarProfileScope.suggests($0, on: profile) }.map(\.url))
        }
        expect(urls.allSatisfy { store.history[$0]?.profiles == nil }, "entries from before #609 load with no profile")

        // Work's History is there but isn't a Chromium History: nothing changes.
        try? FileManager.default.createDirectory(at: root.appendingPathComponent(work.directoryName), withIntermediateDirectories: true)
        try? Data("not a database".utf8).write(to: root.appendingPathComponent(work.directoryName).appendingPathComponent("History"))
        history("Default", ["https://example.com/home-only"])
        attribute()
        expect(urls.allSatisfy { store.history[$0]?.profiles == nil }, "an unreadable History changes nothing")

        try? FileManager.default.removeItem(at: root.appendingPathComponent(work.directoryName))
        history(work.directoryName, ["https://example.com/work-only", "https://example.com/other"])
        attribute()
        expect(suggested(work.id) == ["https://example.com/work-only", "https://example.com/expired"], "Work's bar: \(suggested(work.id))")
        expect(suggested(nil) == ["https://example.com/home-only", "https://example.com/expired"], "Default's bar: \(suggested(nil))")
        expect(store.history["https://example.com/work-only"]?.visitCount == 2, "the entry keeps its visits")
    }

    /// Pages deleted on Work's chrome://history: Cra forgets the ones Work's Chromium History has no visits to any more,
    /// their archived tabs too. A page with an earlier visit stays, last visited then, and one only reloaded since; Default
    /// keeps its own; a container's History changes nothing; one that can't be read takes no archived tab.
    @MainActor
    private static func pagesDeletedInHistoryLeaveCrasToo() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        guard let folder = store.profilePath(profile: work.id) else { return expect(false, "Work has a folder") }
        let gone = "https://example.com/deleted-page?it's", marked = "https://example.com/deleted-bookmark"
        let often = "https://example.com/deleted-today-only", shared = "https://example.com/deleted-on-work"
        let reloaded = "https://example.com/deleted-then-reloaded"
        let urls = [gone, marked, often, shared, reloaded]
        for url in urls { store.recordVisit(url: url, title: "Page", profile: work.id) }
        store.recordVisit(url: shared, title: "Page", profile: nil)
        store.recordQuerySelection(query: "gone", url: gone)
        store.archiveLittleWindowPage(url: gone, title: "Page", profile: work.id)
        store.archiveLittleWindowPage(url: gone, title: "Page", profile: nil)
        store.archiveLittleWindowPage(url: often, title: "Page", profile: work.id)
        store.archiveLittleWindowPage(url: reloaded, title: "Page", profile: work.id)
        func archived(_ url: String) -> [String?] { store.archive.filter { $0.item.tab?.url == url }.map(\.sourceProfile) }

        // What Chromium has left: a bookmarked page's row without visits, one visit of an earlier day, and a reload, which
        // it doesn't count.
        let earlier = Date(timeIntervalSince1970: 1_600_000_000)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        sqlite3_open(folder + "/History", &db)
        sqlite3_exec(db, "CREATE TABLE urls (id INTEGER PRIMARY KEY, url LONGVARCHAR, visit_count INTEGER, last_visit_time INTEGER)", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO urls (url, visit_count, last_visit_time) VALUES ('\(marked)', 0, 0)", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO urls (url, visit_count, last_visit_time) VALUES ('\(often)', 1, 13244473600000000)", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO urls (url, visit_count, last_visit_time) VALUES ('\(reloaded)', 0, 13244473600000000)", nil, nil, nil)
        sqlite3_exec(db, "CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER, transition INTEGER)", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO visits (url, visit_time, transition) SELECT id, last_visit_time, 0x30000008 FROM urls WHERE last_visit_time > 0", nil, nil, nil)
        sqlite3_close(db)
        func delete(_ urls: [String], on path: String?) {
            var finished = false
            store.forgetPagesDeletedInHistory(urls, profilePath: path) { finished = true }
            let deadline = Date().addingTimeInterval(10)
            while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            expect(finished, "the deletion finishes")
        }

        delete(urls, on: AppPaths.chromiumCache.appendingPathComponent("Container-not-a-profile").path)
        expect(urls.allSatisfy { store.history[$0] != nil } && archived(gone).count == 2, "a container's History changes nothing")

        delete(urls, on: folder)
        expect(store.history[gone] == nil && store.history[marked] == nil, "the deleted pages are gone, a bookmarked one too")
        expect(store.ranking.queriesToSelected["gone"] == nil, "and what was typed for one")
        expect(store.history[often]?.lastVisit == earlier, "a page with an earlier visit stays: \(String(describing: store.history[often]))")
        expect(store.history[shared]?.profiles == ["default"], "Default keeps the page it visited itself")
        expect(archived(gone) == ["default"], "Work's archived tab of a deleted page goes, Default's stays: \(archived(gone))")
        expect(archived(often) == [work.id.uuidString], "the archived tab of a page that stays is kept")
        expect(store.history[reloaded] != nil && archived(reloaded) == [work.id.uuidString], "a page reloaded on another day stays")
        waitForPersistenceWrites()
        expect(!JSONStore<[HistoryEntry]>("history.json").load(or: { [] }).contains { $0.url == gone }, "history.json no longer has it")

        // A History that isn't a database: the page is forgotten as asked, its archived tab stays.
        let faults = CraLog.faultCount
        try? Data(repeating: 7, count: 4096).write(to: URL(fileURLWithPath: folder + "/History"))
        delete([often], on: folder)
        expect(store.history[often] == nil, "the deleted page is forgotten")
        expect(archived(often) == [work.id.uuidString], "but no archived tab goes on a failed read")
        expect(CraLog.faultCount == faults + 1, "and cra.log says so")
    }

    /// A file that can't be read or written says so (a fault) instead of failing silently.
    private static func persistenceFaults() {
        let before = CraLog.faultCount
        try? Data("{ not json".utf8).write(to: AppPaths.file("broken.json"))
        let loaded = JSONStore<[String]>("broken.json").load(or: { ["fallback"] })
        expect(loaded == ["fallback"] && FileManager.default.fileExists(atPath: AppPaths.file("broken.json.corrupt").path),
               "a corrupt file is set aside and the fallback used")
        expect(CraLog.faultCount == before + 1, "and the log has a fault for it")
        expect(!JSONStore<[Double]>("nan.json").saveNow([.nan]), "saveNow reports an encoding failure")
        expect(CraLog.faultCount == before + 2, "a value JSON can't hold is a fault, not a silent skip")
        expect(!JSONStore<[String]>("missing-folder/x.json").saveNow(["x"]), "saveNow reports a write failure")
        expect(CraLog.faultCount == before + 3, "a write that fails is a fault")
    }

    @MainActor private static func sidebarBackupSurvivesFreshWrites() throws {
        let url = AppPaths.file("sidebar.json")
        let backup = url.appendingPathExtension("bak")
        let recovery = url.appendingPathExtension("recovery")
        let original = SidebarDocument.fresh()
        expect(JSONStore<SidebarDocument>("sidebar.json").saveNow(original), "seed a readable sidebar")
        let bytes = try Data(contentsOf: url)
        try bytes.write(to: backup)
        try bytes.prefix(12).write(to: url)
        let fresh = SidebarStore(clock: ManualScheduler())
        var asked = 0
        let windows = AppPaths.file("windows.json"), windowsBefore = try? Data(contentsOf: windows)
        fresh.offerSidebarRecovery {
            asked += 1
            fresh.saveAll()
            waitForPersistenceWrites()
            expect((try? Data(contentsOf: windows)) == windowsBefore, "windows.json stays the old sidebar's while the question is open")
            return false
        }
        fresh.offerSidebarRecovery { asked += 1; return true }
        expect(asked == 1, "ask only once, and only about a valid backup")
        expect(fresh.spaceOrder != original.spaceOrder, "no silent restoration")
        fresh.saveAll()
        _ = fresh.createSpace(title: "After recovery", emoji: "🌱")
        fresh.saveAll()
        let reopened = SidebarStore(clock: ManualScheduler())
        expect(reopened.spaceOrder == fresh.spaceOrder, "new work survives the next launch")
        expect((try? Data(contentsOf: recovery)) == bytes, "the last good sidebar survives normal backup rotation")
        expect((try? Data(contentsOf: url.appendingPathExtension("corrupt"))) == bytes.prefix(12), "keep the damaged file too")
    }

    @MainActor private static func sidebarRecoveryChoice() throws {
        let url = AppPaths.file("sidebar.json")
        let store = SidebarStore(clock: ManualScheduler())
        let sid = store.createSpace(title: "Work", emoji: "🌊").id
        let pins = (0..<12).map { i in
            let tab = store.createTab(url: "https://example.org/\(i)", in: sid, select: false)
            store.pinTab(tab.id)
            return tab.id
        }
        let blank = store.addBlankWindow(frame: nil).id
        let local = store.createTab(url: "https://example.org/standalone", window: blank)
        store.saveAll()
        let bytes = try Data(contentsOf: url)
        try bytes.write(to: url.appendingPathExtension("bak"))
        try Data().write(to: url)
        let recovered = SidebarStore(clock: ManualScheduler(), deferSecondaryLoad: true)
        recovered.offerSidebarRecovery { true }
        expect(recovered.spaceOrder == store.spaceOrder && recovered.integrityProblems().isEmpty, "restore both spaces and their containers")
        recovered.saveAll()
        let reopened = SidebarStore(clock: ManualScheduler())
        reopened.offerSidebarRecovery { fatalError("a readable primary needs no prompt") }
        expect(reopened.spaceOrder == store.spaceOrder, "an immediate quit keeps the recovered sidebar")
        expect(pins.allSatisfy { reopened.item($0)?.parentID == reopened.spaces[sid]?.pinnedContainerID },
               "all twelve pinned tabs keep their identities and original space")
        expect(reopened.isBlank(window: blank) && reopened.selectedTabID(window: blank) == local.id,
               "local recovery includes a blank window and its tab, unlike a sync from another Mac")
        try Data("{".utf8).write(to: url)
        let next = SidebarDocument.fresh()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(next).write(to: url.appendingPathExtension("bak"))
        let again = SidebarStore(clock: ManualScheduler())
        again.offerSidebarRecovery { true }
        expect(again.spaceOrder == next.spaceOrder, "a new incident gets the latest backup")
        expect((try? Data(contentsOf: url.appendingPathExtension("recovery"))) == bytes, "never overwrite the first recovery")
    }

    /// A sidebar.json that can't be read is left alone, and so is windows.json, which names its spaces and Blank Windows.
    @MainActor private static func unreadableSidebarKeepsItsWindows() throws {
        let store = SidebarStore(clock: ManualScheduler())
        let blank = store.addBlankWindow(frame: nil).id
        let local = store.createTab(url: "https://example.org/kept", window: blank)
        store.saveAll()
        waitForPersistenceWrites()
        let url = AppPaths.file("sidebar.json"), windows = AppPaths.file("windows.json")
        let saved = (try Data(contentsOf: url), try Data(contentsOf: windows))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let standIn = SidebarStore(clock: ManualScheduler())
        standIn.offerSidebarRecovery { fatalError("nothing was found damaged") }
        _ = standIn.createSpace(title: "Meanwhile", emoji: "🌱")
        standIn.saveAll()
        standIn.flushSaves()
        waitForPersistenceWrites()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        expect((try? Data(contentsOf: url)) == saved.0, "the unreadable sidebar is untouched")
        expect((try? Data(contentsOf: windows)) == saved.1, "and so are its windows")
        let again = SidebarStore(clock: ManualScheduler())
        expect(again.isBlank(window: blank) && again.selectedTabID(window: blank) == local.id, "readable again, its Blank Window is back")
    }

    private static func sidebarRecoveryFailures() throws {
        let store = JSONStore<[Int]>("missing-sidebar.json")
        let url = store.url
        let backup = url.appendingPathExtension("bak")
        let good = Data("[1]".utf8)
        try good.write(to: backup)
        let missing = store.loadProtectingBackup(or: { [] })
        expect(missing.value.isEmpty && missing.backup == nil && store.saveNow([2]), "a missing primary starts fresh even with an old backup")
        let normal = store.loadProtectingBackup(or: { [] }) { path in
            expect(path == url, "the healthy path reads only the primary")
            return try Data(contentsOf: path)
        }
        expect(normal.value == [2] && normal.backup == nil, "a healthy sidebar loads as before")
        for path in [url, backup] {
            let blocked = JSONStore<[Int]>("missing-sidebar.json")
            let primary = path == url ? good : Data("{".utf8)
            try primary.write(to: url)
            let unreadable = blocked.loadProtectingBackup(or: { [] }) { file in
                if file == path { throw CocoaError(.fileReadNoPermission) }
                return try Data(contentsOf: file)
            }
            expect(unreadable.backup == nil && !blocked.saveNow([3]), "do not save over unreadable files")
            expect((try? Data(contentsOf: url)) == primary && (try? Data(contentsOf: backup)) == good, "permission failure keeps both files")
        }
        try Data().write(to: backup)
        let broken = store.loadProtectingBackup(or: { [] })
        expect(broken.backup == nil && broken.value.isEmpty && store.saveNow([4]), "two broken files start a usable new sidebar")
        expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("recovery").path), "no invalid recovery copy")
        try FileManager.default.removeItem(at: backup)
        try Data().write(to: url)
        let alone = store.loadProtectingBackup(or: { [] })
        expect(alone.backup == nil && store.saveNow([5]), "a missing backup does not prevent new work")
    }

    /// Open in Cra has written the pictures, but a directory at the document's path blocks the final write.
    private static func sharedEaselNeedsItsDocument() throws {
        let (easel, images) = pictured("Shared board")
        let store = JSONStore<Easel>("Easels/\(easel.id.uuidString).json")
        let pictures = store.url.deletingPathExtension()
        let fm = FileManager.default
        try fm.createDirectory(at: pictures, withIntermediateDirectories: true)
        for (name, data) in images { try data.write(to: pictures.appendingPathComponent(name)) }
        try fm.createDirectory(at: store.url, withIntermediateDirectories: false)

        expect(!EaselFolder.saveShared(easel, to: store, pictures: pictures), "a failed save must not report Easel Added")
        expect(!fm.fileExists(atPath: pictures.path), "the failed import leaves no orphan pictures")
        expect(fm.fileExists(atPath: store.url.path), "the existing directory is left alone")
    }

    @MainActor
    private static func mcpExcludesPrivateTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let normal = store.createTab(url: "https://example.com/public")
        let privateWindow = store.addIncognitoWindow(frame: nil)
        let secret = store.createTab(url: "https://example.com/private", window: privateWindow.id)
        expect(store.mcpTab(normal.id)?.id == normal.id, "MCP accepts a normal tab")
        expect(store.mcpTab(secret.id) == nil, "MCP refuses private tabs even by known ID")
        expect(!store.allTabs().filter { store.mcpTab($0.id) != nil }.contains { $0.id == secret.id },
               "MCP discovery excludes private tabs")
        expect(store.mcpTab(UUID()) == nil, "MCP refuses unknown IDs")
        expect(store.spaces.values.allSatisfy { store.mcpTab($0.todayContainerID) == nil },
               "MCP refuses containers")
    }

    // promise: #620
    /// Each Chrome profile has its own incognito: an incognito window opened from a space with a profile of
    /// its own loads in that profile's off-the-record one, with its extensions and their "Allow in Incognito".
    /// Cra put every incognito window in Default's, so a profile's extensions found nothing to work on there.
    @MainActor
    private static func incognitoKeepsItsSpacesProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        let fromWork = store.addIncognitoWindow(frame: nil, profileID: work.id)
        let space = fromWork.focusedSpaceID!
        expect(store.isIncognito(space: space), "a window of its own, incognito")
        expect(store.profileDirectoryName(space: space) == work.directoryName, "in Work's profile, whose off-the-record one it uses")
        expect(store.profilePath(space: space) == store.profilePath(profile: work.id), "its pages load from Work's folder")
        expect(store.profileID(space: space) == work.id, "and it counts as Work's for extensions and profile choices")
        let tab = store.createTab(url: "https://example.com/private", window: fromWork.id)
        expect(store.profileDirectoryName(item: tab.id) == work.directoryName && store.isIncognito(item: tab.id), "and so do its tabs")
        let fromDefault = store.addIncognitoWindow(frame: nil)
        expect(store.profileDirectoryName(space: fromDefault.focusedSpaceID!) == "Default"
               && store.profilePath(space: fromDefault.focusedSpaceID!) == nil, "from a space on Default it is Default's, as before")
        let gone = store.addIncognitoWindow(frame: nil, profileID: UUID())
        expect(store.profileDirectoryName(space: gone.focusedSpaceID!) == "Default", "a profile that is gone falls back to Default")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #954
    /// Arc's Blank Window takes the profile of the space it was opened from (measured in Arc 1.174.3, discussion
    /// #728): from a space on Work its pages load in Work's cookies. Cra opened every Blank Window on Default.
    @MainActor
    private static func blankWindowKeepsItsSpacesProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        let fromWork = store.addBlankWindow(frame: nil, profileID: work.id)
        let space = fromWork.focusedSpaceID!
        expect(store.isBlank(space: space) && !store.isIncognito(space: space), "a Blank Window, not incognito")
        expect(store.profileDirectoryName(space: space) == work.directoryName, "in Work's profile")
        expect(store.profilePath(space: space) == store.profilePath(profile: work.id), "its pages load from Work's folder")
        let tab = store.createTab(url: "https://example.com/signed-in", window: fromWork.id)
        expect(store.profileDirectoryName(item: tab.id) == work.directoryName, "and so do its tabs")
        let fromDefault = store.addBlankWindow(frame: nil)
        expect(store.profileDirectoryName(space: fromDefault.focusedSpaceID!) == "Default", "from a space on Default it is Default's")
        let gone = store.addBlankWindow(frame: nil, profileID: UUID())
        expect(store.profileDirectoryName(space: gone.focusedSpaceID!) == "Default", "a profile that is gone falls back to Default")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #412
    /// Chrome keeps chrome://extensions, settings, history and the password manager out of
    /// incognito; Cra built the incognito page for chrome://extensions and quit (#412). From an
    /// incognito window they open in the normal window in use last, which becomes the active one;
    /// pages Chrome allows there stay.
    @MainActor
    private static func chromePagesLeaveIncognito() {
        let store = AppComposition(clock: ManualScheduler()).store
        let normal = store.activeWindowID
        let normalSpace = store.focusedSpaceID(window: normal)
        let incognito = store.addIncognitoWindow(frame: nil)
        store.activeWindowID = incognito.id
        var fronted: [UUID] = []
        store.pageLeftIncognito = { fronted.append($0) }
        let extensions = store.createTab(url: "chrome://extensions", select: true, window: incognito.id)
        expect(store.spaceID(ofItem: extensions.id) == normalSpace, "chrome://extensions from incognito opens in the normal window's space")
        expect(store.selectedTabID(window: normal) == extensions.id, "and is the tab the normal window shows")
        expect(store.selectedTabID(window: incognito.id) == nil, "the incognito window keeps none")
        expect(store.activeWindowID == normal && fronted == [normal], "and the normal window comes to the front")
        let settings = store.createTab(url: "chrome://settings/privacy", in: incognito.focusedSpaceID, select: false)
        expect(store.spaceID(ofItem: settings.id) == normalSpace, "a page asked for in the incognito space by name goes too")
        store.activeWindowID = incognito.id
        let version = store.createTab(url: "chrome://version", select: true, window: incognito.id)
        expect(store.isIncognito(item: version.id) && store.activeWindowID == incognito.id, "chrome://version stays in incognito, as in Chrome")
        let web = store.createTab(url: "https://example.com", select: true, window: incognito.id)
        expect(store.isIncognito(item: web.id), "and so does a web page")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Incognito tabs never reach sidebar.json (#46's review: updateTab saved every item), and
    /// what older versions left there goes on load instead of turning into a normal tab.
    @MainActor
    private static func incognitoStaysOffDisk() {
        let store = AppComposition(clock: ManualScheduler()).store
        let normal = store.createTab(url: "https://example.com/normal")
        let window = store.addIncognitoWindow(frame: nil)
        let secret = store.createTab(url: "https://example.com/secret", in: window.focusedSpaceID, select: false)
        store.updateTab(secret.id, url: "https://example.com/secret-later", title: "Secret")
        store.setThemeColor(secret.id, "#101010")
        expect(store.item(secret.id)?.tab?.themeColor == nil, "an incognito tab keeps no toolbar colour")
        store.setThemeColor(normal.id, "#203040")
        store.updateTab(normal.id, title: "Normal")
        // Both save on a 2 s debounce on the persistence queue, not on the clock: written now, as then.
        store.flushSaves()
        // JSONEncoder writes "/" as "\/".
        let saved = ((try? String(contentsOf: AppPaths.file("sidebar.json"), encoding: .utf8)) ?? "").replacingOccurrences(of: "\\/", with: "/")
        expect(saved.contains("https://example.com/normal") && saved.contains("#203040"), "a normal tab and its toolbar colour are saved")
        expect(!saved.contains("example.com/secret") && !saved.contains("Secret"), "nothing of the incognito tab is")
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.item(normal.id)?.tab?.themeColor == "#203040", "the toolbar colour reads back after a relaunch")

        // What 0.1.23 left behind when it crashed with an incognito window open.
        var container = SidebarItem.container(.today(spaceID: UUID()))
        let leftover = SidebarItem.tab("https://example.com/left-behind", title: "Left behind", parent: container.id)
        container.children = [leftover.id]
        store.items[container.id] = container
        store.items[leftover.id] = leftover
        store.repair()
        expect(store.item(container.id) == nil && store.item(leftover.id) == nil, "a gone space's container goes with its tabs")
        expect(!store.allTabs().contains { $0.tab?.url == "https://example.com/left-behind" }, "rather than landing in a space")
        expect(store.item(secret.id) != nil, "an open incognito window keeps its tabs")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1369
    /// ⇧⌘T in an Incognito window brings back the tab closed there last, at its place and selected, as Arc and Chrome do.
    /// Nothing of it reaches the Archive or the disk, another window's ⇧⌘T doesn't see it, and closing the window forgets it.
    @MainActor
    private static func incognitoReopensItsClosedTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let normal = store.createTab(url: "https://example.com/normal-1369")
        let mainWindow = store.activeWindowID
        let window = store.addIncognitoWindow(frame: nil)
        guard let sid = window.focusedSpaceID, let today = store.space(sid)?.todayContainerID else {
            return expect(false, "set up: an incognito window with its Today")
        }
        func tab(_ name: String) -> UUID { store.createTab(url: "https://example.com/\(name)-1369", in: sid, select: false).id }
        let c = tab("c"), b = tab("b"), a = tab("a")
        store.selectTab(a, window: window.id)
        let rows = store.children(of: today).map(\.id)
        store.archiveTabClosedWithCommandW(b)
        store.archiveTabClosedWithCommandW(c)
        expect(!store.archive.contains { [b, c].contains($0.id) }, "an incognito tab closed with ⌘W stays out of the Archive")
        expect(store.reopenLastClosed(in: mainWindow) == nil || store.item(c) == nil, "a normal window's ⇧⌘T doesn't bring it back")
        expect(store.reopenLastClosed(in: window.id) == .archived(c) && store.item(c) != nil
               && store.selectedTabID(window: window.id) == c, "⇧⌘T brings back the tab closed last, selected")
        store.reopenLastClosed(in: window.id)
        expect(store.children(of: today).map(\.id) == rows, "and the one before it, each at its place: \(store.children(of: today).map(\.id)) \(rows)")
        expect(store.spaceID(ofItem: b) == sid && store.isIncognito(item: b), "back in the incognito window")
        store.flushSaves()
        let saved = (((try? String(contentsOf: AppPaths.file("sidebar.json"), encoding: .utf8)) ?? "")
            + ((try? String(contentsOf: AppPaths.file("archive.json"), encoding: .utf8)) ?? "")).replacingOccurrences(of: "\\/", with: "/")
        expect(saved.contains("normal-1369") && !["a-1369", "b-1369", "c-1369"].contains(where: saved.contains),
               "the normal tab is saved, nothing of the incognito tabs is")
        store.archiveTabClosedWithCommandW(b)
        store.removeWindow(window.id)
        expect(store.closedIncognitoTabs == 0, "closing the window forgets what was closed in it")
        expect(store.item(normal.id) != nil && store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// An Arc sidebar that lists an item's id twice imports as if it were listed once, the later
    /// entry winning as in a dictionary decoded from Arc's key-value array. The nightly fuzzer
    /// found the importer trapping on such a file ("Duplicate values for key") every night from
    /// 3 Nov 2026.
    @MainActor
    private static func arcItemListedTwice() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        let data = try Data(contentsOf: fixture)
        var root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        let id = items.firstIndex { $0 is String }!
        // A stale copy of the first item, listed before the real one: the real one must win.
        var stale = items[id + 1] as! [String: Any]
        stale["title"] = "Stale copy"
        items.insert(contentsOf: [items[id], stale], at: id)
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let twice = try JSONSerialization.data(withJSONObject: root)
        let once = try ArcImporter.plan(sidebar: data), listedTwice = try ArcImporter.plan(sidebar: twice)
        expect(String(describing: listedTwice) == String(describing: once),
               "an item listed twice imports once, as its later entry")
    }

    // promise: #979
    /// Arc's split views come over as Cra splits, panes in Arc's order with its orientation, widths,
    /// focused pane and name, pinned ones staying pinned. They arrived as a folder named "Split" holding
    /// the tabs (#979). A split Arc has with no tabs left is left out, not an empty folder.
    @MainActor
    private static func arcSplitViewsImportAsSplits() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        func item(_ id: String, parent: String, children: [String] = [], data: [String: Any], title: String? = nil) -> [Any] {
            [id, ["id": id, "title": title as Any, "parentID": parent, "childrenIds": children, "isUnread": false,
                  "originatingDevice": "FIXTURE", "createdAt": 800000000.0, "data": data] as [String: Any]]
        }
        func tab(_ url: String) -> [String: Any] { ["tab": ["savedURL": url, "savedTitle": url]] }
        func set(_ id: String, _ change: (inout [String: Any]) -> Void) {
            let at = items.firstIndex { ($0 as? String) == id }! + 1
            var value = items[at] as! [String: Any]
            change(&value)
            items[at] = value
        }
        // The fixture's Today split, resized, stacked and renamed in Arc, its second pane focused.
        set("work-split") {
            $0["title"] = "Research"
            $0["data"] = ["splitView": ["itemWidthFactors": ["work-s1", 0.3835, "work-s2", 0.6165], "layoutOrientation": "vertical",
                                        "focusItemID": "work-s2", "timeLastActiveAt": 800000000.0, "customInfo": NSNull()] as [String: Any]]
        }
        // A pinned split never resized (Arc keeps one factor) and a zombie split with no tabs.
        items += item("work-pin-split", parent: "work-pinned", children: ["work-p1", "work-p2"],
                      data: ["splitView": ["itemWidthFactors": ["work-p1", 0.5], "layoutOrientation": "horizontal"] as [String: Any]])
        items += item("work-p1", parent: "work-pin-split", data: tab("https://example.com/left"))
        items += item("work-p2", parent: "work-pin-split", data: tab("https://example.com/right"))
        items += item("work-zombie", parent: "work-pinned", data: ["splitView": [String: Any]()])
        set("work-pinned") { $0["childrenIds"] = ["work-pin-split", "work-zombie"] }
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))

        let store = AppComposition(clock: ManualScheduler()).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        guard let work = result.spaceIDs.last.flatMap(store.space) else { return expect(false, "the Work space comes over") }
        let today = store.children(of: work.todayContainerID)
        expect(today.count == 1 && today[0].isSplit, "Arc's Today split is one split in Today, not a folder")
        let panes = today.first.map { store.children(of: $0.id) } ?? []
        expect(panes.map(\.tab?.url) == ["https://example.com/docs", "https://example.com/tracker"], "its panes keep Arc's order")
        let split = today.first?.split
        expect(split?.orientation == .vertical, "a stacked split stays stacked")
        expect(panes.count == 2 && split?.widthFactors == [panes[0].id: 0.3835, panes[1].id: 0.6165], "the panes keep Arc's widths")
        expect(split?.focusTabID == panes.last?.id, "the pane that had the keyboard keeps it")
        expect(today.first?.title == "Research", "a renamed split keeps its name")

        let pinned = store.children(of: work.pinnedContainerID)
        expect(pinned.count == 1 && pinned[0].isSplit && pinned[0].title == nil, "a pinned split stays pinned, and the zombie is left out")
        let pinnedPanes = pinned.first.map { store.children(of: $0.id) } ?? []
        expect(pinnedPanes.map(\.tab?.url) == ["https://example.com/left", "https://example.com/right"]
               && pinned.first?.split?.orientation == .horizontal, "a pinned split keeps its panes side by side")
        expect(store.integrityProblems().isEmpty, "the imported splits keep the sidebar sound")
    }

    // promise: #999
    /// Settings ▸ Links ▸ "Group links you ⌘-click" (after Dia 1.58.1): a link ⌘-clicked in a loose Today tab makes a
    /// "Group N" folder in that tab's place, open, with the tab and then the link's in it; more links from it go to
    /// its end. A move inside the group keeps it; down to one tab, it goes and that tab is back in its place. A group
    /// someone renames stays. Off, nothing is grouped (a pinned tab's links: pinnedLinkGroupsGather).
    @MainActor
    private static func linkGroupsFormAndGo() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.focusedSpace
        let a = store.createTab(url: "https://a.example/", select: false)
        let source = store.createTab(url: "https://source.example/", select: false)
        expect(store.linkGroupSlot(for: source.id) == nil, "off, a ⌘-clicked link isn't grouped")
        store.settings.groupCommandClickedLinks = true
        let before = store.children(of: space.todayContainerID).map(\.id)
        let at = before.firstIndex(of: source.id) ?? -1
        func click(from tab: UUID, _ url: String) -> SidebarItem? {
            guard let slot = store.linkGroupSlot(for: tab) else { return nil }
            return store.createTab(url: url, select: false, parent: slot.parent, index: slot.index, referrer: tab)
        }
        guard let l1 = click(from: source.id, "https://one.example/") else { return expect(false, "a Today tab's link is grouped") }
        let today = store.children(of: space.todayContainerID)
        guard today.indices.contains(at), let group = Optional(today[at]), group.isLinkGroup else {
            return expect(false, "the group is in the tab's place in Today")
        }
        expect(group.title == "Group 1" && store.isExpanded(group.id), "named Group 1 and open")
        expect(group.children == [source.id, l1.id], "the tab, then its link's tab")
        expect(today.contains { $0.id == a.id } && !today.contains { $0.id == source.id }, "the other tabs stay where they were")
        guard let l2 = click(from: source.id, "https://two.example/") else { return expect(false, "a second link is grouped") }
        expect(store.item(group.id)?.children == [source.id, l1.id, l2.id], "a second link goes to the group's end")
        store.moveItem(l2.id, to: group.id, index: 0)
        expect(store.item(group.id)?.children == [l2.id, source.id, l1.id], "a move inside the group keeps it")
        store.archiveTab(l1.id, reason: .manual)
        expect(store.item(group.id)?.isLinkGroup == true, "with two tabs left it stays")
        store.archiveTab(l2.id, reason: .manual)
        expect(store.item(group.id) == nil, "down to one tab, the group goes")
        expect(store.children(of: space.todayContainerID).map(\.id) == before, "and the tab is back in its place")

        // Renamed, it's a folder to keep.
        guard let l3 = click(from: source.id, "https://three.example/"), let kept = store.item(source.id)?.parentID else {
            return expect(false, "a new group forms")
        }
        expect(store.item(kept)?.title == "Group 1", "Group 1 is free again")
        store.rename(kept, to: "Research")
        store.archiveTab(l3.id, reason: .manual)
        expect(store.item(kept)?.title == "Research" && store.item(kept)?.isLinkGroup == false && store.item(kept)?.children == [source.id],
               "a renamed group stays when its links go")

        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    // promise: #999
    /// brady-sewall on #999: links ⌘-clicked in a pinned tab or a favorite (a pinned YouTube, say) group in Today the way
    /// Dia 1.58.2 does it, and the pinned tab or favorite stays where it is. The first link opens loose where new tabs go;
    /// the second makes "Group N" in its place with both; later ones go to the group's end, also after a relaunch. The
    /// group goes at one tab like any other, and the next link starts over with a loose tab. Off, nothing is grouped.
    @MainActor
    private static func pinnedLinkGroupsGather() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.focusedSpace
        store.settings.newTabsAtTop = true
        let loose = store.createTab(url: "https://loose.example/", select: false)
        let youtube = store.createTab(url: "https://youtube.example/", pinned: true, select: false)
        let mail = store.createTab(url: "https://mail.example/", select: false, parent: space.favoritesContainerID)
        // What BrowserManager does with a ⌘-click: the group's slot, or where new tabs go and then tell the store.
        func click(from tab: UUID, _ url: String) -> SidebarItem {
            if let slot = store.linkGroupSlot(for: tab) {
                return store.createTab(url: url, select: false, parent: slot.parent, index: slot.index, referrer: tab)
            }
            let opened = store.createTab(url: url, select: false, referrer: tab)
            store.linkOpenedUngrouped(opened.id, from: tab)
            return opened
        }
        func today() -> [UUID] { store.children(of: space.todayContainerID).map(\.id) }
        let base = today()
        expect(base.first == loose.id, "Today starts with the loose tab on top")
        let off1 = click(from: youtube.id, "https://youtube.example/off1"), off2 = click(from: youtube.id, "https://youtube.example/off2")
        expect(today() == [off2.id, off1.id] + base, "off, a pinned tab's links aren't grouped")
        store.archiveTab(off1.id, reason: .manual)
        store.archiveTab(off2.id, reason: .manual)

        store.settings.groupCommandClickedLinks = true
        let pinnedBefore = store.children(of: space.pinnedContainerID).map(\.id)
        let v1 = click(from: youtube.id, "https://youtube.example/v1")
        expect(today() == [v1.id] + base, "the first link opens loose at the top of Today")
        let v2 = click(from: youtube.id, "https://youtube.example/v2")
        guard let groupID = store.item(v1.id)?.parentID, let group = store.item(groupID), group.isLinkGroup else {
            return expect(false, "the second link gathers the first into a link group")
        }
        expect(today() == [groupID] + base, "the group is in the first link's place")
        expect(group.title == "Group 1" && store.isExpanded(groupID) && group.children == [v1.id, v2.id], "named Group 1, open, both links")
        expect(store.children(of: space.pinnedContainerID).map(\.id) == pinnedBefore, "the pinned tab stays where it was")
        let v3 = click(from: youtube.id, "https://youtube.example/v3")
        expect(store.item(groupID)?.children == [v1.id, v2.id, v3.id], "a third link joins the group's end")

        let m1 = click(from: mail.id, "https://mail.example/m1"), m2 = click(from: mail.id, "https://mail.example/m2")
        let mailGroup = store.item(m1.id)?.parentID
        expect(mailGroup != nil && mailGroup != groupID && store.item(m2.id)?.parentID == mailGroup
               && mailGroup.flatMap(store.item)?.title == "Group 2", "a favorite's links make a group of their own")
        expect(store.item(mail.id)?.parentID == space.favoritesContainerID, "the favorite stays a favorite")

        // A relaunch: the next link still finds its group.
        store.saveAll()
        let restored = AppComposition(clock: ManualScheduler()).store
        let slot = restored.linkGroupSlot(for: youtube.id)
        expect(slot?.parent == groupID && slot?.index == 3, "after a relaunch the next link joins the same group")

        let groupAt = today().firstIndex(of: groupID)
        store.archiveTab(v3.id, reason: .manual)
        store.archiveTab(v2.id, reason: .manual)
        expect(store.item(groupID) == nil && groupAt != nil && today().firstIndex(of: v1.id) == groupAt,
               "down to one tab, the group goes and that tab is back in its place")
        let v4 = click(from: youtube.id, "https://youtube.example/v4")
        expect(store.item(v4.id)?.parentID == space.todayContainerID && store.item(v1.id)?.parentID == space.todayContainerID,
               "the next link starts over loose; the tab left over isn't gathered")
        let v5 = click(from: youtube.id, "https://youtube.example/v5")
        expect(store.item(v4.id)?.parentID == store.item(v5.id)?.parentID && store.item(v5.id)?.parentID.flatMap(store.item)?.title == "Group 1",
               "and the one after gathers it into a new Group 1")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    /// A opens 1 and 2, 1 opens 1a and 1b, A opens 3, and 1 closes. 1a and 1b are no longer in A's list, so A's next
    /// link goes right below A, above them, as Arc 1.177.0 puts it (LinkTabPlacement.afterList). Its Archive entry, which
    /// says A opened 1, doesn't keep them in the list.
    @MainActor
    private static func aClosedTabsLinksEndItsOpenersList() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Closed opener", emoji: "🔗", focus: false).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Closed opener") }
        // What BrowserManager does with a ⌘-click with "Open background tabs below the current tab" on.
        func click(from tab: UUID, _ url: String) -> SidebarItem? {
            guard let slot = store.linkTabSlot(below: tab, afterEarlierLinks: true) else { return nil }
            return store.createTab(url: url, in: sid, select: false, parent: slot.parent, index: slot.index, referrer: tab)
        }
        let a = store.createTab(url: "https://a.example/", in: sid, select: false)
        guard let one = click(from: a.id, "https://one.example/"), click(from: a.id, "https://two.example/") != nil,
              click(from: one.id, "https://one.example/a") != nil, click(from: one.id, "https://one.example/b") != nil,
              click(from: a.id, "https://three.example/") != nil else { return expect(false, "set up: A's links have a slot below it") }
        store.archiveTab(one.id, reason: .manual)
        let at = store.children(of: today).map(\.id).firstIndex(of: a.id) ?? -1
        let slot = store.linkTabSlot(below: a.id, afterEarlierLinks: true)
        expect(slot?.parent == today && slot.map { $0.index - at } == 1, "A's next link goes right below A, above 1a")
    }

    /// A pinned tab's links line up in its space's Today, as Arc 1.177.0 reads them: the first goes where new tabs go, and
    /// with P ⌘-clicking 1 and 2, 1 ⌘-clicking 1a and 1b, and P ⌘-clicking 3, Today reads 1, 1a, 1b, 2, 3.
    @MainActor
    private static func pinnedLinkTabsLineUpInToday() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Pinned links", emoji: "📌", focus: false).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Pinned links") }
        let p = store.createTab(url: "https://pinned.example/", in: sid, pinned: true, select: false)
        // What BrowserManager does with a ⌘-click with "Open background tabs below the current tab" on.
        func click(from tab: UUID, _ url: String) -> UUID {
            let slot = store.linkTabSlot(below: tab, afterEarlierLinks: true)
            return store.createTab(url: url, in: sid, select: false, parent: slot?.parent, index: slot?.index, referrer: tab).id
        }
        expect(store.linkTabSlot(below: p.id, afterEarlierLinks: true) == nil, "the first link goes where new tabs go")
        let one = click(from: p.id, "https://one.example/")
        let two = click(from: p.id, "https://two.example/")
        let oneA = click(from: one, "https://one.example/a"), oneB = click(from: one, "https://one.example/b")
        let three = click(from: p.id, "https://three.example/")
        let order = store.children(of: today).map(\.id)
        let at = order.firstIndex(of: one) ?? order.endIndex
        expect(Array(order[at...].prefix(5)) == [one, oneA, oneB, two, three], "Today reads 1, 1a, 1b, 2, 3")
    }

    /// Settings ▸ Links ▸ "Group links you ⌘-click": a ⌘-click group that gets a folder inside it, by New Folder Inside or
    /// by a drag, is the person's from then on, as a renamed one is (LinkGroupFolder.taking). It stays when its tabs go,
    /// holding the folder, where a ⌘-click group would go at one row and leave the folder in its place.
    @MainActor
    private static func aCommandClickGroupThatGetsAFolderStays() {
        let store = AppComposition(clock: ManualScheduler()).store
        let grouping = store.settings.groupCommandClickedLinks
        store.settings.groupCommandClickedLinks = true
        defer { store.settings.groupCommandClickedLinks = grouping }
        let sid = store.createSpace(title: "Links with a folder", emoji: "🔗", focus: false).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Links with a folder") }
        func click(from source: UUID, _ url: String) -> (group: UUID, tab: UUID)? {
            guard let slot = store.linkGroupSlot(for: source) else { return nil }
            return (slot.parent, store.createTab(url: url, in: sid, select: false, parent: slot.parent, index: slot.index, referrer: source).id)
        }

        // New Folder Inside, as the folder menu does it.
        let first = store.createTab(url: "https://first.example/links-folder", in: sid, select: false)
        guard let made = click(from: first.id, "https://one.example/links-folder") else { return expect(false, "set up: a ⌘-click group of two tabs") }
        let inner = store.createFolder(named: "New Folder", in: made.group, index: 0).id
        expect(store.item(made.group)?.isLinkGroup == false && store.item(made.group)?.linkGroupSource == nil,
               "New Folder Inside makes a ⌘-click group the person's folder")
        store.archiveTab(made.tab, reason: .manual)
        store.moveItem(first.id, to: today, index: 0)
        expect(store.item(made.group)?.children == [inner] && store.item(inner)?.parentID == made.group,
               "it stays when its tabs go, holding the folder made inside it")

        // A drag: a ⌘-click group let go on another's row goes in, as a plain folder unpacks there.
        let second = store.createTab(url: "https://second.example/links-folder", in: sid, select: false)
        let third = store.createTab(url: "https://third.example/links-folder", in: sid, select: false)
        guard let target = click(from: second.id, "https://two.example/links-folder"),
              let dragged = click(from: third.id, "https://three.example/links-folder") else {
            return expect(false, "set up: two more ⌘-click groups")
        }
        store.dropIntoFolder([dragged.group], folder: target.group)
        expect(store.item(dragged.group)?.parentID == target.group && store.item(target.group)?.isLinkGroup == false,
               "a ⌘-click group let go on another makes that one the person's folder too")
        store.archiveTab(target.tab, reason: .manual)
        store.moveItem(second.id, to: today, index: 0)
        expect(store.item(target.group)?.children == [dragged.group] && store.item(dragged.group)?.children == [third.id, dragged.tab],
               "and it stays when its tabs go, holding the group let go on it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #215
    /// Arc's GitHub live folder (a `list` with `automaticLiveFolderData`, Arc 1.170's shape) imports
    /// as a Cra live folder with its filter, hidden repositories and closed pull requests, so it
    /// refreshes and has the live folder's menu. It used to arrive as a plain folder holding the
    /// pull requests of import day, which never changed again (#215).
    @MainActor
    private static func arcLiveFolderImportsLive() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var items = containers[main]["items"] as! [Any]
        func item(_ id: String, parent: String, children: [String] = [], data: [String: Any], title: String? = nil) -> [Any] {
            [id, ["id": id, "title": title as Any, "parentID": parent, "childrenIds": children, "isUnread": false,
                  "originatingDevice": "FIXTURE", "createdAt": 800000000.0, "data": data] as [String: Any]]
        }
        func pr(_ n: Int) -> String { "https://github.com/example/app/pull/\(n)" }
        let live: [String: Any] = ["list": [
            "customInfo": ["iconType": ["icon": "github"]],
            "automaticLiveFolderData": [
                "dataSource": ["github": [String: Any]()],
                "filter": ["github": ["_0": ["attributes": 3, "hiddenRepositories": [["owner": "example", "name": "old", "provider": "github"]]]]],
                "hiddenItems": [["url": ["_0": pr(9)]]],
                "lastFetch": ["timestamp": 800000000.0, "status": ["success": [String: Any]()]],
            ] as [String: Any],
        ]]
        func prTab(_ n: Int) -> [String: Any] {
            ["tab": ["savedURL": pr(n), "savedTitle": "Pull \(n)", "liveItemID": ["url": ["_0": pr(n)]]]]
        }
        items += item("work-prs", parent: "work-pinned", children: ["work-pr1", "work-pr2"], data: live, title: "Pull Requests")
        items += item("work-pr1", parent: "work-prs", data: prTab(1))
        items += item("work-pr2", parent: "work-prs", data: prTab(2))
        let pinned = items.firstIndex { ($0 as? String) == "work-pinned" }! + 1
        var container = items[pinned] as! [String: Any]
        container["childrenIds"] = ["work-prs"]
        items[pinned] = container
        containers[main]["items"] = items
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))

        let folder = plan.spaces[1].pinned.first
        expect(folder?.liveFolder?.filter == GitHubLiveFilter(attributes: [.authored, .reviewRequests], hiddenRepositories: ["example/old"])
               && folder?.liveFolder?.hiddenItems == [pr(9)], "Arc's live folder keeps its filter and hidden pull requests")
        expect(folder?.children.map(\.liveItemURL) == [pr(1), pr(2)], "its tabs keep the pull requests they stand for")

        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let result = store.apply(plan, includeArchive: false, includeSettings: false)
        guard let work = result.spaceIDs.last, let imported = store.liveFolder(.github, inSpace: work) else {
            return expect(false, "the Work space has a GitHub live folder after the import")
        }
        expect(imported.title == "Pull Requests" && imported.liveFolder?.lastFetch == nil,
               "it keeps its title and is due for a refresh at once")
        expect(store.children(of: imported.id).map(\.tab?.liveItemURL) == [pr(1), pr(2)], "its tabs are the folder's live items")
        store.applyLiveResults([LivePullRequest(owner: "example", repo: "app", number: 2, title: "Pull 2, renamed"),
                                LivePullRequest(owner: "example", repo: "app", number: 3, title: "Pull 3")], to: imported.id, ssoOrganizations: [])
        let kids = store.children(of: imported.id)
        expect(kids.count == 3 && kids.filter { $0.tab?.liveItemURL == pr(2) }.count == 1,
               "the first refresh updates the imported tabs instead of adding them again")
        expect(kids.first { $0.tab?.liveItemURL == pr(1) }?.tab?.liveGoneAt == clock.now,
               "an imported pull request that left the results goes like any other")
        expect(kids.allSatisfy { !$0.isUnread }, "nothing the first refresh brings is marked unread")
        expect(store.integrityProblems().isEmpty, "the imported live folder keeps the sidebar sound")
    }

    // promise: #252
    /// An Arc space with no `customInfo.iconType` (Remove Icon in Arc's picker) is a dot in Arc's
    /// dock, and imports with no icon so Cra's dock draws the same dot. It used to come over as 🗂️.
    /// A space with an icon the importer can't read still gets 🗂️ rather than a dot (#252).
    @MainActor
    private static func arcSpaceWithoutAnIconImportsAsADot() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var spaces = containers[main]["spaces"] as! [Any]
        let home = spaces.firstIndex { ($0 as? [String: Any])?["title"] as? String == "Home" }!
        let work = spaces.firstIndex { ($0 as? [String: Any])?["title"] as? String == "Work" }!
        var homeSpace = spaces[home] as! [String: Any], workSpace = spaces[work] as! [String: Any]
        homeSpace["customInfo"] = nil
        workSpace["customInfo"] = ["iconType": ["icon": "some-future-glyph"]]
        spaces[home] = homeSpace
        spaces[work] = workSpace
        containers[main]["spaces"] = spaces
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))
        expect(plan.spaces.map(\.emoji) == ["", "🗂️"], "an icon-less Arc space comes over with no icon, an unreadable one as 🗂️ (#252)")

        let store = AppComposition(clock: ManualScheduler()).store
        let ids = store.apply(plan, includeArchive: false, includeSettings: false).spaceIDs
        expect(ids.first.flatMap { store.space($0) }?.icon == SpaceIcon.none, "the imported space has no icon, a dot in the dock (#252)")
        for id in ids { store.deleteSpace(id) }
    }

    /// An Arc space with a glyph from the Icon tab of Arc's picker (`iconType.icon`, e.g. "star")
    /// imports with the SF Symbol in the same slot of Cra's Icon tab, not 🗂️, so nobody picks it
    /// again. A name Cra has no symbol for (Arc's "github") still gets 🗂️.
    @MainActor
    private static func arcSpaceIconTabGlyphImports() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        var spaces = containers[main]["spaces"] as! [Any]
        for (title, icon) in [("Home", "star"), ("Work", "github")] {
            let i = spaces.firstIndex { ($0 as? [String: Any])?["title"] as? String == title }!
            var space = spaces[i] as! [String: Any]
            space["customInfo"] = ["iconType": ["icon": icon]]
            spaces[i] = space
        }
        containers[main]["spaces"] = spaces
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))

        let store = AppComposition(clock: ManualScheduler()).store
        let ids = store.apply(plan, includeArchive: false, includeSettings: false).spaceIDs
        let icons = ids.map { store.space($0)?.icon }
        expect(icons == [.symbol("star.fill"), .emoji("🗂️")], "Arc's Icon-tab star imports as Cra's star, an unknown glyph as 🗂️ (\(icons))")
        for id in ids { store.deleteSpace(id) }
    }

    // promise: #749
    /// A StorableSidebar.json can hold a second, older spaces container ahead of the real one: one
    /// untitled space whose only container is an empty Today (the reporter's file, with a
    /// `littleBrowser` container first). The import takes the container that holds the spaces' items,
    /// not the first with a `spaces` key, which brought over one empty "Space" and none of the
    /// real spaces (#749).
    @MainActor
    private static func arcStubContainerBeforeTheSpaces() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Arc/StorableSidebar.json")
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as! [String: Any]
        var sidebar = root["sidebar"] as! [String: Any]
        var containers = sidebar["containers"] as! [[String: Any]]
        let stub: [String: Any] = [
            "spaces": ["STUB-SPACE", ["id": "STUB-SPACE", "profile": ["default": [:]], "customInfo": [:],
                                      "containerIDs": ["unpinned", "STUB-TODAY"],
                                      "newContainerIDs": [["unpinned": ["_0": ["shared": [:]]]], "STUB-TODAY"]] as [String: Any]],
            "items": ["STUB-TODAY", ["id": "STUB-TODAY", "title": NSNull(), "parentID": NSNull(), "childrenIds": [],
                                     "data": ["itemContainer": ["containerType": ["spaceItems": ["_0": "STUB-SPACE"]]]]] as [String: Any]],
            "topAppsContainerIDs": [],
        ]
        let main = containers.firstIndex { $0["spaces"] != nil }!
        containers.insert(stub, at: main)
        containers.insert(["littleBrowser": [:]], at: 0)
        sidebar["containers"] = containers
        root["sidebar"] = sidebar
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root))
        let titles = plan.spaces.map(\.title)
        expect(titles == ["Home", "Work"], "the spaces come from the container holding them, not the stub ahead of it (#749: \(titles))")
        expect(plan.spaces.contains { !$0.pinned.isEmpty }, "the real spaces bring their pinned tabs (#749)")
    }

    // promise: #30
    /// Arc spaces without a `windowTheme` (both in the made-up profile) import with one fixed
    /// default, not the next preset each, which shifted every later space's colour (#30).
    @MainActor
    private static func arcSpacesWithoutAThemeShareOneDefault() throws {
        let plan = try ArcImporter.plan()
        expect(plan.spaces.count == 2 && plan.spaces.allSatisfy { $0.theme == SpaceTheme.presets[0] },
               "every themeless Arc space gets the same default theme")
    }

    @MainActor
    private static func arcFolderIconsImport() throws {
        let root: [String: Any] = [
            "sidebar": [
                "containers": [[
                    "spaces": ["S1", [
                        "id": "S1", "title": "Work", "profile": ["default": [:]], "customInfo": [:],
                        "containerIDs": ["pinned", "P1", "unpinned", "U1"],
                    ] as [String: Any]],
                    "items": [
                        "P1", ["id": "P1", "childrenIds": ["F1", "F1b", "F2", "F3", "F4", "F4b"],
                               "data": ["itemContainer": ["containerType": ["spaceItems": ["_0": "S1"]]]]] as [String: Any],
                        "U1", ["id": "U1", "childrenIds": [],
                               "data": ["itemContainer": ["containerType": ["spaceItems": ["_0": "S1"]]]]] as [String: Any],
                        "F1", ["id": "F1", "title": "Flights", "childrenIds": [],
                               "data": ["list": ["customInfo": ["iconType": ["icon": "airplane"]]]]] as [String: Any],
                        "F1b", ["id": "F1b", "title": "Flights", "childrenIds": [],
                                "data": ["list": ["customInfo": ["iconType": ["emoji_v2": "🔥"]]]]] as [String: Any],
                        "F2", ["id": "F2", "title": "Launch", "childrenIds": [],
                               "data": ["list": ["customInfo": ["iconType": ["icon": "flash"]]]]] as [String: Any],
                        "F3", ["id": "F3", "title": "Ideas", "childrenIds": [],
                               "data": ["list": ["customInfo": ["iconType": ["emoji_v2": "🚀"]]]]] as [String: Any],
                        "F4", ["id": "F4", "title": "Later", "childrenIds": [],
                               "data": ["list": ["customInfo": [:]]]] as [String: Any],
                        "F4b", ["id": "F4b", "title": "Later", "childrenIds": [],
                                "data": ["list": ["customInfo": ["iconType": ["icon": "star"]]]]] as [String: Any],
                    ] as [Any],
                ]],
            ],
        ]
        let plan = try ArcImporter.plan(sidebar: JSONSerialization.data(withJSONObject: root), archive: nil, ranking: nil)
        let store = AppComposition(clock: ManualScheduler()).store
        let imported = store.apply(plan, includeArchive: false, includeSettings: false)
        let space = store.spaces[imported.spaceIDs[0]]!
        let folders = Dictionary(uniqueKeysWithValues: store.children(of: space.pinnedContainerID).map { ($0.title ?? "", $0) })
        expect(folders["Flights"]?.folderIconPick == .arc(.airplane), "Arc airplane folder icon imports and is not overwritten by a later duplicate")
        expect(folders["Launch"]?.folderIconPick == .arc(.bolt), "Arc flash folder icon imports as FolderSymbol.bolt")
        expect(folders["Ideas"]?.folderIconPick == .emoji("🚀"), "Arc emoji folder icon imports as FolderIconPick.emoji")
        expect(folders["Later"]?.folderIconPick == .arc(.star), "merging into an existing plain folder backfills its imported icon")
    }

    // promise: #172
    /// A Little Window loads in the profile of the space it opens into and a Peek in its tab's
    /// (#172): the store answers both with that profile's Chromium folder, nil for Default, and
    /// the Little Window's profile chip names the page's profile from that folder.
    @MainActor
    private static func littleWindowProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Little Home", emoji: "🏠", focus: false).id
        store.setProfile(nil, forSpace: home)
        let homeTab = store.createTab(url: "https://example.com/home", in: home, select: false)
        expect(store.profilePath(space: home) == nil && store.profilePath(item: homeTab.id) == nil && store.profileID(item: homeTab.id) == nil,
               "a space on the Default profile gives its Little Windows and Peeks no profile folder (#172)")

        let work = store.createProfile(name: "Little Work")
        let space = store.createSpace(title: "Little Work", emoji: "💼", focus: false).id
        store.setProfile(work.id, forSpace: space)
        let tab = store.createTab(url: "https://example.com/work", in: space, select: false)
        let folder = store.profilePath(space: space)
        expect(folder != nil && folder == store.profilePath(profile: work.id) && store.profilePath(item: tab.id) == folder,
               "a Little Window opened into a space and a Peek from its tab load in that space's profile folder (#172)")
        expect(store.profileID(item: tab.id) == work.id && store.profileID(path: folder) == work.id,
               "the page's profile reads back from its folder, for the Little Window's profile chip (#172)")
        expect(store.profileID(path: nil) == nil && store.profilePath(profile: UUID()) == nil,
               "Default, and a profile that is gone, have no folder (#172)")
        store.deleteSpace(space)
        store.deleteSpace(home)
        store.deleteProfile(work.id)
    }

    // promise: #375
    /// Arc's per-profile "New documents" (#375): the command bar offers the app of the focused space's
    /// profile, and deleting a profile drops its choice.
    @MainActor
    private static func newDocumentApps() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Docs Home", emoji: "🏠", focus: false).id
        store.setProfile(nil, forSpace: home)
        let work = store.createProfile(name: "Docs Work")
        let space = store.createSpace(title: "Docs Work", emoji: "💼", focus: false).id
        store.setProfile(work.id, forSpace: space)
        store.settings.setNewDocumentApp(.notionPage, profileID: work.id)
        store.settings.setNewDocumentApp(.googleDoc, profileID: nil)
        expect(store.profileID(space: space) == work.id && store.settings.newDocumentApp(profileID: store.profileID(space: space)) == .notionPage,
               "a space on a profile makes that profile's New documents app (#375)")
        expect(store.profileID(space: home) == nil && store.settings.newDocumentApp(profileID: store.profileID(space: home)) == .googleDoc,
               "a space on Default makes Default's (#375)")
        store.deleteSpace(space)
        store.deleteProfile(work.id)
        expect(store.settings.newDocumentApps == ["Default": .googleDoc], "deleting a profile drops its New documents app (#375)")
        store.settings.setNewDocumentApp(nil, profileID: nil)
        store.deleteSpace(home)
    }

    // promise: #1739
    /// What a page gets from its space, by tab or by space (a Little Window's "Open in" space): "Allow websites to get
    /// your theme data" gives a themed space's palette, none to an incognito space or with the setting off; Block
    /// Cookie Banners gives the banner rules only when it is on.
    @MainActor
    private static func pageThemeAndCookieCSS() {
        let store = AppComposition(clock: ManualScheduler()).store
        let id = store.focusedSpace.id
        if var s = store.space(id) { s.theme = SpaceThemeVariants.theme(key: ["#F25E6B"], intensity: 0.8, noise: 0, appearance: "light"); store.updateSpace(s) }
        let tab = store.createTab(url: "https://example.com/themed")
        store.settings.shareThemeWithWebsites = true
        let css = store.themeDataCSS(space: id, systemDark: false)
        expect(css?.contains("--arc-palette-title: #") == true, "a themed space gives its pages its palette")
        expect(store.themeDataCSS(item: tab.id, systemDark: false) == css, "a tab gets its space's, as a Little Window opening into it does")
        expect(store.themeDataCSS(space: nil, systemDark: false) == nil, "no space, no theme data")
        let incognito = store.addIncognitoWindow(frame: nil, profileID: nil).focusedSpaceID
        expect(store.themeDataCSS(space: incognito, systemDark: false) == nil, "an incognito space gives none")
        store.settings.shareThemeWithWebsites = false
        expect(store.themeDataCSS(space: id, systemDark: false) == nil, "with the setting off, none")
        store.settings.shareThemeWithWebsites = true
        store.settings.blockCookieBanners = false
        expect(store.cookieBannerCSS == nil && store.cookieBannerCSS(item: tab.id) == nil, "Block Cookie Banners off: no banner rules")
        store.settings.blockCookieBanners = true
        expect(store.cookieBannerCSS?.contains("#onetrust-banner-sdk") == true && store.cookieBannerCSS(item: tab.id) == store.cookieBannerCSS,
               "on: the banner rules, for a tab and a Little Window alike")
        store.settings.blockCookieBanners = false
    }

    // promise: #170
    /// The theme editor (#170): a change shows at once but goes to disk only when the editor
    /// commits; Escape or Cancel puts the stored theme back, and a save in between keeps it off disk.
    @MainActor
    private static func themePreview() {
        let store = AppComposition(clock: ManualScheduler()).store
        let id = store.focusedSpace.id, stored = store.focusedSpace.theme
        let red = SpaceThemeVariants.theme(key: ["#F25E6B"], intensity: 0.8, noise: 0, appearance: "light")
        func savedTheme() -> SpaceTheme? {
            store.save()
            store.flushSaves()
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            let doc = try? d.decode(SidebarDocument.self, from: Data(contentsOf: AppPaths.file("sidebar.json")))
            return doc?.spaces.first { $0.id == id }?.theme
        }
        store.previewTheme(red, forSpace: id)
        expect(store.space(id)?.theme == red, "a previewed theme shows at once")
        store.rename(store.createTab(url: "https://example.com/during").id, to: "During")
        expect(savedTheme() == stored, "a save while the editor is open writes the stored theme")
        store.endThemePreview(forSpace: id, keep: false)
        expect(store.space(id)?.theme == stored, "Escape puts the stored theme back")
        let blue = SpaceThemeVariants.theme(key: ["#6CBAD9"], intensity: 0.8, noise: 0, appearance: "light")
        store.previewTheme(red, forSpace: id)
        store.previewTheme(blue, forSpace: id)
        store.endThemePreview(forSpace: id, keep: false)
        expect(store.space(id)?.theme == stored, "several changes undo to the theme from before the editor opened")
        store.previewTheme(blue, forSpace: id)
        store.endThemePreview(forSpace: id, keep: true)
        expect(store.space(id)?.theme == blue && savedTheme() == blue, "a commit keeps the theme and writes it")
        store.previewTheme(red, forSpace: id)
        if var s = store.space(id) { s.title = "Saved"; s.theme = red; store.updateSpace(s) }
        store.endThemePreview(forSpace: id, keep: false)
        expect(store.space(id)?.theme == red && savedTheme() == red, "Save in the sheet writes the theme and ends the preview")
    }

    /// Tabs on one host keep their own icons (GitHub #211: every AWS console or localhost tab
    /// took the icon the last one loaded).
    @MainActor
    private static func tabFavicons() {
        let store = AppComposition(clock: ManualScheduler()).store
        let rds = store.createTab(url: "https://console.aws.amazon.com/rds/home", pinned: true, select: false)
        let eks = store.createTab(url: "https://console.aws.amazon.com/eks/home", pinned: true, select: false)
        let rdsIcon = FaviconKey.key(site: "console.aws.amazon.com", tabID: rds.id)
        let eksIcon = FaviconKey.key(site: "console.aws.amazon.com", tabID: eks.id)
        store.setFaviconKey(rds.id, rdsIcon)
        store.setFaviconKey(eks.id, eksIcon)
        expect(store.item(rds.id)?.tab?.iconKey == rdsIcon && store.item(eks.id)?.tab?.iconKey == eksIcon && rdsIcon != eksIcon,
               "two tabs on one host show their own icons")
        store.updateTab(rds.id, url: "https://console.aws.amazon.com/rds/home#databases", title: "Databases")
        expect(store.item(rds.id)?.tab?.faviconKey == rdsIcon, "a page on the same host keeps the tab's icon until its own loads")
        store.updateTab(rds.id, url: "https://example.org/")
        expect(store.item(rds.id)?.tab?.faviconKey == "example.org", "another host shows that site's icon")
        expect(store.item(eks.id)?.tab?.faviconKey == eksIcon, "and the other tab never changes")
    }

    // promise: #54
    /// Edit Pinned URL… (#54, PR #55 by Anoninz): a new pinned URL keeps the item's
    /// name, icon, colour and place, and survives a relaunch.
    @MainActor
    private static func pinnedURL() {
        let store = AppComposition(clock: ManualScheduler()).store
        let folder = store.createFolder(named: "Links", in: store.focusedSpace.pinnedContainerID)
        let pinned = store.createTab(url: "https://example.com/old", title: "Old page", pinned: true, select: false, parent: folder.id)
        store.rename(pinned.id, to: "My link")
        store.setCustomIcon("custom-test", for: pinned.id)
        store.setTileColor("#123456", for: [pinned.id])
        let before = store.item(pinned.id)!
        let order = store.children(of: folder.id).map(\.id)
        expect(store.setPinnedURL(pinned.id, to: "https://example.org/new?q=1#section"), "a pinned tab takes a new pinned URL")
        let after = store.item(pinned.id)!
        expect(after.tab?.savedURL == "https://example.org/new?q=1#section" && after.tab?.url == after.tab?.savedURL,
               "a tab on its pinned page goes to the new one")
        expect(after.tab?.savedTitle == "" && after.tab?.faviconKey == "example.org", "and drops the old page's title and icon")
        expect(after.title == before.title && after.parentID == before.parentID && after.tab?.customIconKey == before.tab?.customIconKey
               && after.tab?.tileColor == before.tab?.tileColor && store.children(of: folder.id).map(\.id) == order,
               "its name, icon, colour and place stay")

        store.updateTab(pinned.id, url: "https://example.org/elsewhere", title: "Elsewhere")
        expect(store.setPinnedURL(pinned.id, to: "https://example.org/newer"), "a tab navigated away takes one too")
        expect(store.item(pinned.id)?.tab?.url == "https://example.org/elsewhere" && store.item(pinned.id)?.tab?.savedTitle == "Elsewhere",
               "and keeps the page it is on")
        expect(store.resetPinnedTab(pinned.id) == "https://example.org/newer", "Back to Pinned Page goes to the new URL")
        store.updateTab(pinned.id, url: "https://example.org/current")
        store.setPinnedHomeToCurrent(pinned.id)
        expect(store.item(pinned.id)?.tab?.savedURL == "https://example.org/current", "Replace Pinned URL with Current still works")

        let favorite = store.createTab(url: "https://example.com/favorite", select: false)
        store.addToFavorites(favorite.id)
        expect(store.setPinnedURL(favorite.id, to: "https://example.org/favorite") && store.isFavorite(favorite.id),
               "a favorite takes a new pinned URL and stays a favorite")
        let today = store.createTab(url: "https://example.com/today", select: false)
        expect(!store.setPinnedURL(today.id, to: "https://example.org/") && store.item(today.id)?.tab?.url == "https://example.com/today",
               "a Today tab has no pinned URL to edit")
        expect(!store.setPinnedURL(folder.id, to: "https://example.org/") && !store.setPinnedURL(UUID(), to: "https://example.org/"),
               "nor has a folder or a missing item")
        let live = store.createTab(url: "https://github.com/example/repo/pull/1", pinned: true, select: false)
        if var t = store.item(live.id)?.tab, var it = store.item(live.id) {
            t.liveItemURL = t.url
            it.data = .tab(t)
            store.items[live.id] = it
        }
        expect(!store.setPinnedURL(live.id, to: "https://example.org/"), "nor has a live folder's entry")

        store.saveAll()
        let restored = AppComposition(clock: ManualScheduler()).store
        expect([pinned.id, favorite.id].allSatisfy { restored.item($0)?.tab?.savedURL == store.item($0)?.tab?.savedURL },
               "the pinned URLs read back after a relaunch")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #157
    /// Arc's "Drag to add Favorites" card (#157): its × closes it for that space's favorites only,
    /// for good, and readers see the change.
    @MainActor
    private static func favoritesEmptyState() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false).id
        guard let homeFavorites = store.space(home)?.favoritesContainerID,
              let workFavorites = store.space(work)?.favoritesContainerID else { return expect(false, "both spaces have favorites") }
        expect(!store.isFavoritesEmptyStateDismissed(homeFavorites), "a space starts with the card")
        final class Flag: @unchecked Sendable { var on = false }
        let changed = Flag()
        withObservationTracking { _ = store.isFavoritesEmptyStateDismissed(homeFavorites) } onChange: { changed.on = true }
        store.dismissFavoritesEmptyState(homeFavorites)
        expect(changed.on && store.isFavoritesEmptyStateDismissed(homeFavorites), "the × closes it, and the grid hears about it")
        expect(!store.isFavoritesEmptyStateDismissed(workFavorites), "another space keeps its card")
        store.saveAll()
        let restored = AppComposition(clock: ManualScheduler()).store
        expect(restored.isFavoritesEmptyStateDismissed(homeFavorites) && !restored.isFavoritesEmptyStateDismissed(workFavorites),
               "and it stays closed after a relaunch")
    }

    // promise: #617
    /// ⌘T's tabs (profileTabs) were every tab walked up to its space: most of the first keystroke at 5,000
    /// tabs. Gathered space by space now; the same tabs, in folders, groups and splits, pinned, favorites
    /// shared across spaces and another profile's, and none from a Blank Window's space.
    @MainActor
    private static func profileTabsSpaceBySpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        func asBefore() -> Set<UUID> {
            Set(store.allTabs().filter { store.spaceID(ofItem: $0.id).map { !store.isStandalone(space: $0) } ?? false }.map(\.id))
        }
        func now() -> [UUID] { store.profileTabs(window: nil).map(\.id) }
        let home = store.focusedSpaceID
        let work = store.createSpace(title: "PT Work", emoji: "💼", focus: false).id
        let client = store.createProfile(name: "PT Client")
        let other = store.createSpace(title: "PT Client", emoji: "🧾", focus: false).id
        store.setProfile(client.id, forSpace: other)
        let a = store.createTab(url: "https://example.com/pt-a", in: home, select: false).id
        let b = store.createTab(url: "https://example.com/pt-b", in: home, select: false).id
        _ = store.createFolder(with: [a, b], named: "PT Folder")
        let c = store.createTab(url: "https://example.com/pt-c", in: work, select: false).id
        let d = store.createTab(url: "https://example.com/pt-d", in: work, select: false).id
        _ = store.createSplit(with: [c, d])
        let e = store.createTab(url: "https://example.com/pt-e", in: other, select: false).id
        store.addToFavorites(e, in: other)
        let f = store.createTab(url: "https://example.com/pt-f", in: home, pinned: true, select: false).id
        let g = store.createTab(url: "https://example.com/pt-g", in: home, select: false).id
        let h = store.createTab(url: "https://example.com/pt-h", in: home, select: false).id
        store.applyTidy(TidyTabs.Plan(newGroups: [.init(name: "PT Group", tabs: [0, 1])], joins: [:]), tabIDs: [g, h], in: home)
        expect(Set(now()) == asBefore() && Set([a, b, c, d, e, f, g, h]).isSubset(of: Set(now())),
               "⌘T's tabs are the same, folders, splits, groups, pinned and favorites included (#617)")
        expect(now().count == Set(now()).count, "no tab twice")
        store.setFavoritesShared(true)
        expect(Set(now()) == asBefore() && now().count == Set(now()).count, "favorites shared by spaces are listed once")
        store.setFavoritesShared(false)
    }

    // promise: #806
    /// ⌘Z after Remove Favorite (#806, asked for on X): the favorite goes back where it was in the
    /// favorites, shared or a space's own, unless something closed since comes back first.
    @MainActor
    private static func removedFavoriteComesBackOnUndo() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let sid = store.createSpace(title: "Undo Favorites", emoji: "↩️").id
        let list = store.space(sid)!.favoritesContainerID
        func favorites() -> [UUID] { store.children(of: list).map(\.id) }
        func favorite(_ url: String) -> UUID {
            let t = store.createTab(url: url, in: sid, select: false)
            store.addToFavorites(t.id, in: sid)
            return t.id
        }
        let a = favorite("https://example.com/undo-a"), b = favorite("https://example.com/undo-b"), c = favorite("https://example.com/undo-c")
        let order = favorites()
        store.setTileColor("#FF0000", for: [b])
        store.selectTab(b)
        let w = store.window(nil).id

        store.removeFavorite(b)
        expect(store.item(b) == nil && store.archive.first?.id == b && store.selectedTabID(window: w) != b,
               "Remove Favorite on a space's own favorite archives it")
        expect(store.undoRemoveFavorite(in: w), "⌘Z undoes it")
        expect(favorites() == order && store.item(b)?.tab?.tileColor == "#FF0000" && !store.archive.contains { $0.id == b }
               && store.selectedTabID(window: w) == b && store.integrityProblems().isEmpty,
               "the favorite is back in its place, with its colour, out of the archive, shown again")
        expect(!store.undoRemoveFavorite(in: w), "once")

        // Arc's undo is a stack: a tab closed after the removal comes back first, then the favorite.
        store.removeFavorite(a)
        clock.advance(by: 1)
        let today = store.createTab(url: "https://example.com/undo-today", in: sid, select: false)
        store.archiveTab(today.id, reason: .manual)
        expect(!store.undoRemoveFavorite(in: w), "a tab closed since comes first")
        expect(store.reopenLastClosed(in: w) == .archived(today.id), "⇧⌘T's reopen takes it")
        expect(store.undoRemoveFavorite(in: w) && favorites() == order, "then ⌘Z brings the favorite back")

        // The Library brought it back first: nothing left to undo.
        store.removeFavorite(c)
        _ = store.restoreArchived(c)
        expect(!store.undoRemoveFavorite(in: w), "a favorite the Library restored isn't put back twice")
        store.removeFromArchive(c)
        store.moveItem(c, to: list, index: nil)

        // Share Favorites: Remove Favorite deletes it, and ⌘Z still brings it back.
        store.setFavoritesShared(true)
        let shared = store.space(sid)!.favoritesContainerID
        let sharedOrder = store.children(of: shared).map(\.id)
        let x = sharedOrder.first!
        store.removeFavorite(x)
        expect(store.item(x) == nil && !store.archive.contains { $0.id == x }, "a shared favorite is deleted, unarchived (Arc)")
        expect(store.undoRemoveFavorite(in: w) && store.children(of: shared).map(\.id) == sharedOrder && store.integrityProblems().isEmpty,
               "⌘Z puts a shared favorite back in its place")

        // A split favorite comes back whole.
        if let split = store.createSplit(with: [sharedOrder[1], sharedOrder[2]], inPlace: true) {
            let splitOrder = store.children(of: shared).map(\.id)
            let panes = store.children(of: split.id).map(\.id)
            store.removeFavorite(panes[0])
            expect(store.item(split.id) == nil && panes.allSatisfy { store.item($0) == nil }, "Remove Favorite on a shared split deletes it")
            expect(store.undoRemoveFavorite(in: w) && store.children(of: shared).map(\.id) == splitOrder
                   && store.children(of: split.id).map(\.id) == panes && store.integrityProblems().isEmpty,
                   "⌘Z puts the split back with its panes")
        } else {
            expect(false, "two favorites make a split")
        }
        store.setFavoritesShared(false)
        store.deleteSpace(sid)
    }

    // promise: #2320
    /// ⌘Z after Delete Space on an empty space (#2320, item 19): the same space is back in its place and shown, unless
    /// something closed or removed since comes back first.
    @MainActor
    private static func deletedEmptySpaceComesBackOnUndo() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let home = store.focusedSpaceID, w = store.window(nil).id
        for s in store.orderedSpaces where s.id != home { store.deleteSpace(s.id) }
        let client = store.createProfile(name: "Undo Client")
        let studio = store.createSpace(title: "Studio", emoji: "⭐️", focus: false).id
        let last = store.createSpace(title: "Last", emoji: "🌊", focus: false).id
        store.setProfile(client.id, forSpace: studio)
        let before = store.space(studio), order = store.spaceOrder
        expect(!store.undoDeleteSpace(in: w), "nothing to undo yet")

        store.focusSpace(studio)
        expect(store.deleteEmptySpace(studio) && store.space(studio) == nil && store.focusedSpaceID == home, "the space goes")
        expect(store.undoDeleteSpace(in: w) && store.space(studio) == before && store.spaceOrder == order
               && store.focusedSpaceID == studio && store.integrityProblems().isEmpty,
               "⌘Z: the same space, in its place, in front, the sidebar sound")
        let tab = store.createTab(url: "https://example.com/undo-space", in: studio, select: false)
        expect(store.spaceID(ofItem: tab.id) == studio, "it takes tabs again")
        store.archiveTab(tab.id, reason: .manual)
        expect(!store.undoDeleteSpace(in: w), "once")

        // A stack, newest first; a tab closed or a favorite removed since comes back before the space.
        clock.advance(by: 1)
        expect(store.deleteEmptySpace(studio), "gone again")
        clock.advance(by: 1)
        expect(store.deleteEmptySpace(last) && store.spaceOrder == [home], "and the one after it")
        clock.advance(by: 1)
        let closed = store.createTab(url: "https://example.com/undo-space-closed", in: home, select: false)
        store.archiveTab(closed.id, reason: .manual)
        expect(!store.undoDeleteSpace(in: w), "a tab closed since comes first")
        expect(store.reopenLastClosed(in: w) == .archived(closed.id), "⌘Z's reopen takes it")
        clock.advance(by: 1)
        store.addToFavorites(closed.id, in: home)
        store.removeFavorite(closed.id)
        expect(!store.undoDeleteSpace(in: w) && store.undoRemoveFavorite(in: w), "so does a favorite removed since")
        expect(store.undoDeleteSpace(in: w) && store.spaceOrder.count == 2 && store.space(last) != nil, "then the last space")
        expect(store.undoDeleteSpace(in: w) && store.spaceOrder == order, "then the one before, each in its place")

        // Favorites shared when it went and not when it's back: it has a list of its own.
        store.setFavoritesShared(true)
        expect(store.deleteEmptySpace(last), "an empty space with shared favorites goes")
        store.setFavoritesShared(false)
        expect(store.undoDeleteSpace(in: w) && store.item(store.space(last)!.favoritesContainerID) != nil
               && store.space(last)!.favoritesContainerID != store.space(home)!.favoritesContainerID
               && store.integrityProblems().isEmpty, "its own favorites, the sidebar sound")

        // Its profile deleted since: it's back on Default.
        expect(store.deleteEmptySpace(studio), "gone")
        store.deleteProfile(client.id)
        expect(store.undoDeleteSpace(in: w) && store.space(studio)?.profileID == nil && store.integrityProblems().isEmpty,
               "back on Default when its profile is gone")

        store.deleteSpace(studio)
        expect(!store.undoDeleteSpace(in: w), "only Delete Space on an empty space is undone")
        store.deleteSpace(last)
        expect(!store.deleteEmptySpace(home), "the only space stays")
    }

    // promise: #2320
    /// ⌘Z brings an empty space back after the container its new tabs opened in was removed: it has none now.
    @MainActor
    private static func undoneSpaceForgetsARemovedContainer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let w = store.window(nil).id
        let kept = store.addContainer(name: "Kept", color: .orange), gone = store.addContainer(name: "Gone", color: .orange)
        let a = store.createSpace(title: "A", emoji: "⭐️", focus: false).id
        let b = store.createSpace(title: "B", emoji: "🌊", focus: false).id
        store.setDefaultContainer(kept.id, forSpace: a)
        store.setDefaultContainer(gone.id, forSpace: b)
        expect(store.space(b)?.defaultContainerID == gone.id, "the space opens its tabs in the container")
        expect(store.deleteEmptySpace(a) && store.deleteEmptySpace(b), "both empty spaces go")
        store.removeContainer(gone.id)
        expect(store.undoDeleteSpace(in: w) && store.space(b) != nil && store.space(b)?.defaultContainerID == nil,
               "back without the container removed since")
        expect(store.undoDeleteSpace(in: w) && store.space(a)?.defaultContainerID == kept.id, "and one still there is kept")
        store.deleteSpace(a)
        store.deleteSpace(b)
        store.removeContainer(kept.id)
    }

    // promise: #1830
    /// Two Spaces on one profile with the same favorite, a custom icon and name on the second Space's copy: sharing
    /// makes them one, and the one kept shows the icon and name in both Spaces (#1830).
    @MainActor
    private static func sharedFavoritesKeepACopysIcon() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        for s in store.orderedSpaces where s.id != home { store.deleteSpace(s.id) }
        let music = store.createSpace(title: "Music 1830", emoji: "🎵", focus: false).id
        func favorite(_ url: String, in sid: UUID) -> UUID {
            let t = store.createTab(url: url, in: sid, select: false)
            store.addToFavorites(t.id, in: sid)
            return t.id
        }
        let mail = favorite("https://example.com/mail-1830", in: home)
        let copy = favorite("https://example.com/mail-1830", in: music)
        store.setCustomIcon("custom:envelope-1830", for: copy)
        store.rename(copy, to: "Mail")
        store.setFavoritesShared(true)
        let kept = store.item(mail)
        expect(store.item(copy) == nil && kept?.tab?.customIconKey == "custom:envelope-1830" && kept?.title == "Mail",
               "the kept favorite has the copy's icon and name")
        expect(store.space(home)!.favoritesContainerID == store.space(music)!.favoritesContainerID && store.integrityProblems().isEmpty,
               "one list in both Spaces, the sidebar sound")
        store.setFavoritesShared(false)
        store.deleteSpace(music)
    }

    // promise: #154
    /// Settings ▸ Tabs ▸ Share Favorites (#154): Arc's one favorites list per profile.
    @MainActor
    private static func sharedFavorites() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        // Spaces earlier tests saved would share Default's list too.
        for s in store.orderedSpaces where s.id != home { store.deleteSpace(s.id) }
        let work = store.createSpace(title: "Shared Work", emoji: "💼", focus: false).id
        let client = store.createProfile(name: "Shared Client")
        let other = store.createSpace(title: "Shared Client", emoji: "🧾", focus: false).id
        store.setProfile(client.id, forSpace: other)
        func list(_ sid: UUID) -> UUID { store.space(sid)!.favoritesContainerID }
        func favorites(_ sid: UUID) -> [UUID] { store.children(of: list(sid)).map(\.id) }
        func favorite(_ url: String, in sid: UUID) -> UUID {
            let t = store.createTab(url: url, in: sid, select: false)
            store.addToFavorites(t.id, in: sid)
            return t.id
        }
        let before = favorites(home)
        let mail = favorite("https://example.com/shared-mail", in: home)
        let music = favorite("https://example.com/shared-music", in: work)
        let mailAgain = favorite("https://example.com/shared-mail", in: work)
        let jira = favorite("https://example.com/shared-jira", in: other)
        store.selectTab(mailAgain)

        store.setFavoritesShared(true)
        expect(list(home) == list(work) && list(other) != list(home), "spaces on one profile show one list, another profile its own")
        expect(store.profileFavorites.map(\.profileID) == [nil, client.id], "one list per profile")
        expect(favorites(home) == before + [mail, music] && favorites(other) == [jira],
               "the spaces' favorites in sidebar order, a page they both had once")
        expect(store.item(mailAgain) == nil && store.focusedSpaceID == work && store.selectedTabID == mail,
               "the window that had the dropped copy open shows the kept one, in the space it was in")
        expect(store.spaceID(ofItem: mail) == work && store.isInSpace(mail, home) && store.isInSpace(mail, work) && !store.isInSpace(mail, other),
               "a shared favorite is in the window's space, and in every space of its profile")
        expect(store.integrityProblems().isEmpty, "sharing leaves the sidebar sound")

        let third = store.createSpace(title: "Shared Third", emoji: "3️⃣", focus: false).id
        expect(list(third) == list(home), "a new space shows its profile's list")
        store.moveTab(music, toSpace: home)
        expect(favorites(home) == before + [mail, music], "moving a favorite to a space that shows it changes nothing")

        store.focusSpace(third)
        store.selectTab(music)
        store.focusSpace(work)
        store.selectTab(music)
        store.archiveTab(music, reason: .manual)
        expect(store.selectedTabID(in: work) != music && store.selectedTabID(in: third) != music,
               "closing a shared favorite closes it in every space that had it open")

        let defaults = list(home)
        store.selectTab(mail)
        store.setProfile(client.id, forSpace: work)
        expect(list(work) == list(other) && favorites(work) == [jira] && favorites(home) == before + [mail],
               "a space changing profile shows its new profile's list and takes nothing along (Arc)")
        expect(store.selectedTabID(in: work) == mail && store.profileDirectoryName(item: mail) == "Default"
               && store.profileDirectoryName(item: jira) == client.directoryName && store.integrityProblems().isEmpty,
               "a favorite it had open stays open in the profile it was opened in (Arc)")
        expect(store.profileID(item: mail) == nil && store.profileID(item: jira) == client.id
               && store.profileID(path: store.profilePath(item: jira)) == client.id && store.profileID(path: nil) == nil
               && store.profilePath(profile: UUID()) == nil,
               "a page's profile reads back from its folder; Default and a missing profile have none (#172)")

        store.deleteSpace(home)
        store.setProfile(client.id, forSpace: third)
        expect(store.item(defaults) != nil && store.children(of: defaults).map(\.id) == before + [mail],
               "Default's list stays while no space uses Default (Arc)")
        expect(store.spaceIDs(ofItem: mail).isEmpty && store.spaceID(ofItem: mail) == nil, "no space shows it")
        expect(!store.profileTabs(window: nil).contains { $0.id == mail }, "and the command bar doesn't offer it")
        store.setProfile(nil, forSpace: third)
        expect(list(third) == defaults, "a space back on Default shows that list again")

        store.setFavoritesShared(false)
        expect(list(work) != list(other) && favorites(work) == [jira] && favorites(other).count == 1 && favorites(other) != [jira]
               && store.item(favorites(other)[0])?.tab?.savedURL == "https://example.com/shared-jira",
               "turning it off gives each space its own copy, the first in the sidebar keeping the favorites themselves")
        expect(favorites(third) == before + [mail] && store.profileFavorites.isEmpty, "every list was shown, so none is left")
        expect(store.integrityProblems().isEmpty, "unsharing leaves the sidebar sound")
        store.setFavoritesShared(true)
        expect(list(work) == list(other) && favorites(work) == [jira], "on again, the copies fold back into one list")
        store.setProfile(nil, forSpace: other)
        let unused = store.createProfile(name: "Shared Unused")
        store.setProfile(unused.id, forSpace: other)
        store.setProfile(client.id, forSpace: other)
        let unusedList = store.profileFavorites.first { $0.profileID == unused.id }?.containerID
        store.deleteProfile(unused.id)
        expect(unusedList.map { store.item($0) == nil } == true && !store.profileFavorites.contains { $0.profileID == unused.id },
               "deleting a profile deletes its favorites")
        let moving = favorite("https://example.com/shared-move", in: work)
        store.moveFavorite(moving, toProfile: nil)
        expect(store.profileList(ofItem: moving)?.profileID == nil && !store.isInSpace(moving, work) && store.isInSpace(moving, third),
               "Move to ▸ Profile puts a favorite on the other profile's list (Arc)")
        store.removeFromFavorites(moving)
        expect(store.item(moving) == nil && !store.archive.contains { $0.id == moving }, "Remove Favorite deletes it, unarchived (Arc)")
        store.setFavoritesShared(false)
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(!reloaded.settings.sharedFavorites && reloaded.space(work)!.favoritesContainerID != reloaded.space(other)!.favoritesContainerID
               && reloaded.integrityProblems().isEmpty, "the lists load as they were saved")

        // A Little Window keeps the profile of the space it opens into (#172).
        let paths = store.createProfile(name: "Shared Paths")
        let pathSpace = store.createSpace(title: "Shared Paths", emoji: "🧭", focus: false).id
        store.setProfile(paths.id, forSpace: pathSpace)
        let pathTab = store.createTab(url: "https://example.com/paths", in: pathSpace, select: false)
        expect(store.profileID(item: pathTab.id) == paths.id && store.profilePath(space: pathSpace) == store.profilePath(profile: paths.id)
               && store.profileID(path: store.profilePath(space: pathSpace)) == paths.id && store.profilePath(space: pathSpace) != nil,
               "a tab in a space reads back its space's profile and folder (#172)")
        store.deleteSpace(pathSpace)
        store.deleteProfile(paths.id)
    }

    // promise: #843
    /// Selecting a shared favorite with an explicit origin space (Picture in Picture's Back to Tab,
    /// #843) focuses that space instead of staying in the current space or falling back to the
    /// first space in sidebar order, while falling back cleanly if the space no longer holds it.
    @MainActor
    private static func selectSharedFavoriteInSpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        for s in store.orderedSpaces where s.id != home { store.deleteSpace(s.id) }
        store.setProfile(nil, forSpace: home)
        let entertainment = store.createSpace(title: "Entertainment", emoji: "🎬", focus: false).id
        let workProfile = store.createProfile(name: "PiP Work")
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false).id
        store.setProfile(workProfile.id, forSpace: work)
        store.setFavoritesShared(true)

        let video = store.createTab(url: "https://example.com/pip-video", in: entertainment, select: false).id
        store.addToFavorites(video, in: entertainment)

        // Baseline: without an origin space, selecting a shared favorite from another profile's
        // space lands on Home (the first space in sidebar order that shares it).
        store.focusSpace(work)
        store.selectTab(video)
        expect(store.focusedSpaceID == home && store.selectedTabID == video,
               "without an origin space, a shared favorite falls back to the first space that shares it")

        // From a space on a different profile: with `in: entertainment`, it returns to Entertainment.
        store.focusSpace(work)
        store.selectTab(video, in: entertainment)
        expect(store.focusedSpaceID == entertainment && store.selectedTabID == video,
               "selecting a shared favorite with its origin space returns there from another profile's space")

        // From another space on the same profile (Home also shares the favorite): returns to Entertainment.
        store.focusSpace(home)
        store.selectTab(video, in: entertainment)
        expect(store.focusedSpaceID == entertainment && store.selectedTabID == video,
               "selecting a shared favorite with its origin space returns there even when the current space shares it")

        // If the origin space no longer lists the favorite (different profile or deleted), fall back cleanly.
        store.focusSpace(work)
        store.selectTab(video, in: work)
        expect(store.focusedSpaceID == home && store.selectedTabID == video,
               "a space that no longer shares the favorite falls back to the default space lookup")

        store.deleteSpace(entertainment)
        store.focusSpace(work)
        store.selectTab(video, in: entertainment)
        expect(store.focusedSpaceID == home && store.selectedTabID == video,
               "a deleted origin space falls back cleanly instead of focusing a missing space")

        store.removeFromFavorites(video)
        store.setFavoritesShared(false)
        store.deleteSpace(work)
        store.deleteProfile(workProfile.id)
    }

    // promise: #1040
    /// The command bar's "Pin to <space> / <folder>" (Arc 1.174.3): the open tab goes last into the folder, nested or not;
    /// a folder in another space takes the window there with the tab still open; a pane brings its split.
    @MainActor
    private static func moveTabToFolder() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false).id
        let blandet = store.createFolder(named: "Blandet", in: store.space(work)!.pinnedContainerID)
        let release = store.createFolder(named: "Release", in: blandet.id)
        _ = store.createTab(url: "https://example.com/first", in: work, select: false)
        let already = store.createTab(url: "https://example.com/already", in: work, select: false)
        store.moveItem(already.id, to: release.id, index: nil)
        let local = store.createFolder(named: "Local", in: store.space(home)!.pinnedContainerID)
        let tab = store.createTab(url: "https://example.com/move")

        expect(store.moveTabToFolder(tab.id, folder: local.id) && store.item(tab.id)?.parentID == local.id,
               "a folder in the same space takes the tab")
        expect(store.focusedSpaceID == home && store.selectedTabID == tab.id, "and the tab stays open where it was")

        expect(store.moveTabToFolder(tab.id, folder: release.id), "a nested folder in another space takes it too")
        expect(store.children(of: release.id).map(\.id) == [already.id, tab.id], "last in the folder")
        expect(store.focusedSpaceID == work && store.selectedTabID == tab.id, "and the window follows it there with it open")

        let left = store.createTab(url: "https://example.com/left", in: home, select: false)
        let right = store.createTab(url: "https://example.com/right", in: home, select: false)
        let split = store.createSplit(with: [left.id, right.id])!
        store.focusSpace(home)
        store.selectTab(right.id)
        expect(store.moveTabToFolder(right.id, folder: blandet.id) && store.item(split.id)?.parentID == blandet.id
               && store.children(of: split.id).map(\.id) == [left.id, right.id], "a pane brings its whole split")

        expect(!store.moveTabToFolder(tab.id, folder: UUID()) && store.item(tab.id)?.parentID == release.id, "a folder that isn't there does nothing")
        expect(!store.moveTabToFolder(blandet.id, folder: local.id), "only tabs move this way")
    }

    // promise: #86
    /// Move Tab to Space N (#86) and the command bar's Move Tab to <space>, like Arc's "Move to
    /// Today in <space>": the tab goes to the top of the other space's Today, the window follows
    /// it there with the tab selected, and the space it left opens another tab.
    @MainActor
    private static func moveTabToSpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.focusedSpaceID
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false).id
        _ = store.createTab(url: "https://example.com/work", in: work, select: false)
        let stay = store.createTab(url: "https://example.com/stay")
        let tab = store.createTab(url: "https://example.com/move")
        let other = store.addWindow(spaceID: home, frame: nil)
        store.selectTab(tab.id, window: other.id)
        expect(store.moveTabAndFollow(tab.id, toSpace: work), "a tab moves to another space")
        expect(store.focusedSpaceID == work && store.selectedTabID == tab.id, "the window follows it there with the tab selected")
        expect(store.children(of: store.space(work)!.todayContainerID).first?.id == tab.id, "it lands at the top of Today")
        expect(store.selectedTabID(in: home) == nil, "the window that went along leaves nothing selected in the space it left (Arc)")
        expect(store.focusedSpaceID(window: other.id) == home && store.selectedTabID(in: home, window: other.id) == stay.id,
               "another window that had it open stays in its space and opens the next tab")
        expect(!store.moveTabAndFollow(tab.id, toSpace: work) && store.focusedSpaceID == work, "moving to its own space does nothing")
        expect(!store.moveTabAndFollow(tab.id, toSpace: UUID()) && store.spaceID(ofItem: tab.id) == work, "nor does a space that isn't there")

        let pinned = store.createTab(url: "https://example.com/pinned", pinned: true)
        expect(store.moveTabAndFollow(pinned.id, toSpace: home) && store.isPinned(pinned.id) && store.spaceID(ofItem: pinned.id) == home,
               "a pinned tab stays pinned in the new space")
        expect(store.selectedTabID(in: work) != pinned.id, "and leaves no selection behind")

        let left = store.createTab(url: "https://example.com/left")
        let right = store.createTab(url: "https://example.com/right", select: false)
        let split = store.createSplit(with: [left.id, right.id])!
        store.selectTab(right.id)
        expect(store.moveTabAndFollow(right.id, toSpace: work) && store.spaceID(ofItem: split.id) == work
               && store.children(of: split.id).map(\.id) == [left.id, right.id], "a pane brings its whole split")
        expect(store.focusedSpaceID == work && store.selectedTabID == right.id, "with the same pane focused")

        store.selectTab(stay.id)
        let background = store.createTab(url: "https://example.com/background", select: false)
        store.moveTab(background.id, toSpace: work, window: nil)
        expect(store.spaceID(ofItem: background.id) == work && store.focusedSpaceID == home && store.selectedTabID == stay.id,
               "the sidebar's Move to on another tab moves it and stays")
        store.moveTab(stay.id, toSpace: work, window: nil)
        expect(store.focusedSpaceID == work && store.selectedTabID == stay.id && store.selectedTabID(in: home) != stay.id,
               "on the open tab it takes the window along, like Arc")
        store.selectTab(right.id)
        store.moveTab(split.id, toSpace: home, window: nil)
        expect(store.spaceID(ofItem: split.id) == home && store.focusedSpaceID == home && store.selectedTabID == right.id,
               "and on the open tab's split too")

        store.moveTab(split.id, toSpace: work)
        expect(store.focusedSpaceID == home && store.selectedTabID(in: home) != right.id,
               "a move that doesn't follow (a drop on a space) opens another tab in the space it left")

        // Picked tabs dropped on a space go together, each section keeping their order.
        let p1 = store.createTab(url: "https://example.com/p1", pinned: true, select: false)
        let p2 = store.createTab(url: "https://example.com/p2", pinned: true, select: false)
        let t1 = store.createTab(url: "https://example.com/t1", select: false)
        let t2 = store.createTab(url: "https://example.com/t2", select: false)
        let t3 = store.createTab(url: "https://example.com/t3")
        let picks = store.listedTabIDs(in: home).filter { [p1.id, p2.id, t1.id, t2.id, t3.id].contains($0) }
        let todayOrder = picks.filter { !store.isPinned($0) }
        store.moveTabs(picks, toSpace: work)
        expect(picks.allSatisfy { store.spaceID(ofItem: $0) == work }, "every picked tab moves to the space")
        expect(Array(store.children(of: store.space(work)!.todayContainerID).map(\.id).prefix(3)) == todayOrder,
               "Today tabs lead its Today in their order")
        expect(Array(store.children(of: store.space(work)!.pinnedContainerID).map(\.id).suffix(2)) == [p1.id, p2.id],
               "pinned tabs stay pinned, in their order")
        expect(store.focusedSpaceID == home && store.selectedTabID(in: home).map { !picks.contains($0) } ?? true,
               "the window stays, with none of the moved tabs open")

        let incognito = store.addIncognitoWindow(frame: nil)
        let secret = store.createTab(url: "https://example.com/secret", window: incognito.id)
        expect(!store.moveTabAndFollow(secret.id, toSpace: home, window: incognito.id)
               && store.isIncognito(item: secret.id) && store.focusedSpaceID(window: incognito.id) != home,
               "an incognito tab never leaves its window")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    // promise: #662
    @MainActor
    private static func moveFolderToSpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        let a = store.createSpace(title: "Folder source", emoji: "🏠", focus: false)
        let b = store.createSpace(title: "Folder destination", emoji: "💼", focus: false)
        let first = store.createTab(url: "https://example.com/first", in: a.id, pinned: true, select: false)
        let folder = store.createFolder(named: "F", in: a.pinnedContainerID)
        let last = store.createTab(url: "https://example.com/last", in: a.id, pinned: true, select: false)
        let t1 = store.createTab(url: "https://example.com/t1", pinned: true, select: false, parent: folder.id)
        let nested = store.createFolder(named: "N", in: folder.id)
        let t2 = store.createTab(url: "https://example.com/t2", pinned: true, select: false, parent: nested.id)
        let t3 = store.createTab(url: "https://example.com/t3", pinned: true, select: false, parent: folder.id)
        let existing = store.createTab(url: "https://example.com/existing", in: b.id, pinned: true, select: false)
        store.setExpanded(folder.id, true)
        store.setExpanded(nested.id, false)
        let window = store.addWindow(spaceID: a.id, frame: nil)
        store.selectTab(t2.id, window: window.id)
        store.setExpanded(nested.id, false)
        let count = store.orderedSpaces.reduce(0) { $0 + store.tabs(under: $1.pinnedContainerID).count + store.tabs(under: $1.todayContainerID).count + store.tabs(under: $1.favoritesContainerID).count }
        store.moveTab(folder.id, toSpace: b.id, window: nil)
        expect(store.children(of: b.pinnedContainerID).map(\.id) == [existing.id, folder.id], "folder appends to target pinned")
        expect(store.children(of: a.pinnedContainerID).map(\.id) == [first.id, last.id], "folder leaves source pinned")
        expect(store.children(of: folder.id).map(\.id) == [t1.id, nested.id, t3.id] && store.children(of: nested.id).map(\.id) == [t2.id], "folder subtree keeps ids and order")
        expect([folder.id, nested.id, t1.id, t2.id, t3.id].allSatisfy { store.spaceID(ofItem: $0) == b.id }, "whole subtree belongs to target")
        let after = store.orderedSpaces.reduce(0) { $0 + store.tabs(under: $1.pinnedContainerID).count + store.tabs(under: $1.todayContainerID).count + store.tabs(under: $1.favoritesContainerID).count }
        expect(count == after && store.integrityProblems().isEmpty, "moving preserves tabs and sidebar integrity")
        expect(store.isExpanded(folder.id) && !store.isExpanded(nested.id), "folder expansion states survive")
        expect(store.selectedTabID(in: a.id, window: window.id).map { ![t1.id, t2.id, t3.id].contains($0) } ?? true, "source selection does not follow moved tab")
        store.moveTab(folder.id, toSpace: b.id, window: nil)
        expect(store.children(of: b.pinnedContainerID).map(\.id) == [existing.id, folder.id] && store.children(of: folder.id).map(\.id) == [t1.id, nested.id, t3.id], "moving to own space does nothing")
    }

    /// Items let go on the icon of the space they are in stay where they are: Today tabs went to the top of Today, and
    /// pinned ones to the end of Pinned, out of their folder or group.
    @MainActor
    private static func dropOnTheItemsOwnSpace() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        let home = store.focusedSpace
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false)
        let favorite = store.createTab(url: "https://example.com/favorite", select: false)
        store.addToFavorites(favorite.id, in: home.id, at: 0)
        store.addToFavorites(store.createTab(url: "https://example.com/favorite2", select: false).id, in: home.id, at: 1)
        let folder = store.createFolder(named: "F", in: home.pinnedContainerID)
        let inFolder = store.createTab(url: "https://example.com/in-folder", pinned: true, select: false, parent: folder.id)
        _ = store.createTab(url: "https://example.com/pinned", pinned: true, select: false)
        let group = store.createFolder(named: "G", in: home.todayContainerID)
        let inGroup = store.createTab(url: "https://example.com/in-group", select: false, parent: group.id)
        let low = store.createTab(url: "https://example.com/low", select: false)
        _ = store.createTab(url: "https://example.com/top", select: false)
        store.moveItem(low.id, to: home.todayContainerID, index: nil)
        store.selectTab(low.id)
        func places() -> [[UUID]] {
            [home.favoritesContainerID, home.pinnedContainerID, folder.id, home.todayContainerID, group.id]
                .map { store.children(of: $0).map(\.id) }
        }
        let before = places()
        for id in [favorite.id, folder.id, inFolder.id, group.id, inGroup.id, low.id] {
            store.moveTabs([id], toSpace: home.id)
            expect(places() == before, "an item let go on its own space's icon stays where it is")
        }
        expect(store.selectedTabID(in: home.id) == low.id, "and the open tab stays open")
        // The drag rested on Work's icon first, so the window shows Work: Home is still the tab's own space.
        store.focusSpace(work.id)
        store.moveTabs([low.id], toSpace: home.id)
        expect(places() == before, "also with another space on screen")
        // Dragged with one from Work, only that one goes to the top of Today.
        let other = store.createTab(url: "https://example.com/other", in: work.id, select: false)
        store.moveTabs([low.id, other.id, inFolder.id], toSpace: home.id)
        expect(store.children(of: home.todayContainerID).map(\.id) == [other.id] + before[3], "a tab from another space leads Today")
        store.moveItem(other.id, to: work.todayContainerID, index: nil)
        expect(places() == before, "and the ones already there stay")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    // promise: #1664
    /// Each window keeps its own open and closed folders, as in Arc (#1664, Arc 1.177 checked 14 Dec 2026): a folder
    /// closed in one window stays open in the other, the tab a closed folder keeps in sight is that window's, and a new
    /// window opens with the folders of the window it was opened from.
    @MainActor
    private static func foldersArePerWindow() {
        let store = AppComposition(clock: ManualScheduler()).store
        let today = store.focusedSpace.todayContainerID
        let folder = store.createFolder(named: "F", in: today)
        let inside = store.createTab(url: "https://example.com/inside", select: false, parent: folder.id)
        let loose = store.createTab(url: "https://example.com/loose", select: false)
        let first = store.activeWindowID
        store.selectTab(loose.id, window: first)
        store.setExpanded(folder.id, true)
        let second = store.addWindow(spaceID: store.focusedSpaceID, frame: nil).id
        store.activeWindowID = second
        expect(store.isExpanded(folder.id), "a new window opens with the folders of the window it was opened from")
        store.setExpanded(folder.id, false)
        expect(!store.isExpanded(folder.id), "closed in the second window")
        store.activeWindowID = first
        expect(store.isExpanded(folder.id), "closing it in the second window leaves it open in the first")
        expect(Set(store.shownTabs(under: today)) == [inside.id, loose.id], "so the first window's list still shows its tabs")

        store.activeWindowID = second
        store.selectTab(inside.id, window: second)
        expect(store.peekedTabs(in: folder.id).map(\.id) == [inside.id] && Set(store.shownTabs(under: today)) == [inside.id, loose.id],
               "the second window keeps the tab it opened in sight under its closed folder")
        store.activeWindowID = first
        store.setExpanded(folder.id, false)
        expect(store.peekedTabs(in: folder.id).isEmpty && store.shownTabs(under: today) == [loose.id],
               "the first window, showing another tab, keeps none in sight when it closes the folder")
        store.setExpanded(folder.id, true)
        store.activeWindowID = second
        expect(!store.isExpanded(folder.id), "opening it again in the first leaves the second's closed")
    }

    // promise: #105
    /// The tab shown after ⌘W (Arc 1.171, GitHub #105): the one shown before while its page is
    /// loaded, else the Today neighbour above (below at the top), else nothing; it reads as read.
    @MainActor
    private static func closeSuccessor() {
        let store = AppComposition(clock: ManualScheduler()).store
        var loaded: Set<UUID> = []
        store.hasPage = { loaded.contains($0) }
        // Earlier tests left tabs in the data folder.
        for tab in store.tabs(under: store.focusedSpace.todayContainerID) { store.archiveTab(tab.id, reason: .manual) }
        let source = store.createTab(url: "https://example.com/list", pinned: true)
        // Opened in the background from the pinned list: Today is c, b, a.
        let a = store.createTab(url: "https://example.com/a", select: false)
        let b = store.createTab(url: "https://example.com/b", select: false)
        let c = store.createTab(url: "https://example.com/c", select: false)
        loaded = [source.id, a.id, b.id, c.id]
        store.selectTab(a.id)
        store.archiveTab(a.id, reason: .manual)
        expect(store.selectedTabID == source.id, "closing a post picked from the list goes back to the list")

        store.selectTab(c.id)
        store.selectTab(b.id)
        store.archiveTab(b.id, reason: .manual)
        expect(store.selectedTabID == c.id, "back to the tab shown before, not to the tab it was opened from")

        loaded.remove(source.id)
        let d = store.createTab(url: "https://example.com/d", select: false)
        store.selectTab(source.id)
        store.selectTab(c.id)
        expect(store.item(d.id)?.isUnread == true, "a tab opened in the background is unread")
        store.archiveTab(c.id, reason: .manual)
        expect(store.selectedTabID == d.id, "a closed pinned tab isn't reloaded: the neighbour above instead")
        expect(store.item(d.id)?.isUnread == false, "the tab a close hands over to is read")

        let e = store.createTab(url: "https://example.com/e", select: false)
        store.archiveTab(d.id, reason: .manual)
        expect(store.selectedTabID == e.id, "the tab shown before has closed: the neighbour above")
        store.archiveTab(e.id, reason: .manual)
        expect(store.selectedTabID == nil, "the last tab hands over to nothing, not to a pinned tab")

        let p2 = store.createTab(url: "https://example.com/p2", pinned: true)
        loaded = [source.id, p2.id]
        store.selectTab(source.id)
        store.selectTab(p2.id)
        expect(store.closeSuccessor(ofPinned: p2.id, window: store.activeWindowID) == source.id,
               "a closed pinned tab goes back to the tab shown before")
        loaded.remove(p2.id)
        store.selectTab(source.id)
        loaded.remove(source.id)
        expect(store.closeSuccessor(ofPinned: source.id, window: store.activeWindowID) == nil,
               "and to nothing when that one was closed too")

        // A Today folder above: its tabs are the neighbour only while it's open (Arc).
        let today = store.focusedSpace.todayContainerID
        let folder = store.createFolder(named: "Folder", in: today, index: 0)
        let x = store.createTab(url: "https://example.com/x", select: false, parent: folder.id)
        let y = store.createTab(url: "https://example.com/y", select: false, parent: folder.id, index: 1)
        let f = store.createTab(url: "https://example.com/f", select: false, index: 1)
        loaded = []
        store.setExpanded(folder.id, false)
        store.selectTab(f.id)
        expect(store.shownTabs(under: today) == [f.id], "a closed folder shows none of its tabs")
        store.archiveTab(f.id, reason: .manual)
        expect(store.selectedTabID == nil, "so a close doesn't open a tab hidden in it")
        let g = store.createTab(url: "https://example.com/g", select: false, index: 1)
        store.setExpanded(folder.id, true)
        store.selectTab(g.id)
        expect(store.shownTabs(under: today) == [x.id, y.id, g.id], "an open folder shows its tabs")
        store.archiveTab(g.id, reason: .manual)
        expect(store.selectedTabID == y.id, "and the row above it, inside the folder, takes over")

        // Two windows on one space: each goes back to the tab it showed before.
        store.setExpanded(folder.id, false)
        let main = store.activeWindowID
        let second = store.addWindow(spaceID: store.focusedSpaceID, frame: nil).id
        let h = store.createTab(url: "https://example.com/h", select: false)
        let i = store.createTab(url: "https://example.com/i", select: false)
        let j = store.createTab(url: "https://example.com/j", select: false)
        let k = store.createTab(url: "https://example.com/k", select: false)
        loaded = [h.id, i.id, j.id, k.id]
        store.selectTab(h.id, window: main)
        store.selectTab(i.id, window: main)
        store.selectTab(j.id, window: second)
        store.selectTab(k.id, window: second)
        store.archiveTab(k.id, reason: .manual)
        expect(store.selectedTabID(in: store.focusedSpaceID, window: second) == j.id
               && store.selectedTabID(in: store.focusedSpaceID, window: main) == i.id, "the second window goes back to its own previous tab")
        store.archiveTab(i.id, reason: .manual)
        expect(store.selectedTabID(in: store.focusedSpaceID, window: main) == h.id, "and the first to its own")

        // Moving the open tab to another space without following it: the space it left
        // hands over as on a close, and the tab shown there is read.
        let work = store.createSpace(title: "Work", emoji: "💼", focus: false).id
        let m = store.createTab(url: "https://example.com/m", select: false, window: main)
        let n = store.createTab(url: "https://example.com/n", select: false, window: main)
        loaded.insert(m.id)
        store.selectTab(m.id, window: main)
        store.selectTab(n.id, window: main)
        store.markUnread(m.id)
        store.moveTab(n.id, toSpace: work)
        expect(store.selectedTabID(in: store.focusedSpaceID(window: main), window: main) == m.id, "moving it away goes back to the tab shown before")
        expect(store.item(m.id)?.isUnread == false, "which is read")

        // A space switch counts as showing another tab (Arc): after going away and back, the
        // tab shown before is in the other space, so a close walks past it to the tab picked before (#1443; Arc
        // goes back one step only and takes the neighbour above, y1).
        let space1 = store.focusedSpaceID(window: main)
        let w1 = store.createTab(url: "https://example.com/w1", select: false, window: main)
        let x1 = store.createTab(url: "https://example.com/x1", select: false, window: main)
        let y1 = store.createTab(url: "https://example.com/y1", select: false, window: main)
        let other = store.createTab(url: "https://example.com/other", in: work, select: false)
        loaded = [w1.id, x1.id, y1.id, other.id]
        store.selectTab(other.id, window: main)
        store.selectTab(w1.id, window: main)
        store.selectTab(x1.id, window: main)
        store.focusSpace(work, window: main)
        store.focusSpace(space1, window: main)
        expect(store.shownTabs(under: store.space(space1)!.todayContainerID).prefix(3) == [y1.id, x1.id, w1.id], "new tabs go to the top of Today")
        store.archiveTab(x1.id, reason: .manual)
        expect(store.selectedTabID(in: space1, window: main) == w1.id,
               "a round trip through another space: past the other space's tab to the one picked before (#1443)")

        // Closing a pane keeps the tab shown before the split.
        let before = store.createTab(url: "https://example.com/before", select: false, window: main)
        let l = store.createTab(url: "https://example.com/l", select: false, window: main)
        let r = store.createTab(url: "https://example.com/r", select: false, window: main)
        _ = store.createSplit(with: [l.id, r.id])
        loaded = [before.id, l.id, r.id]
        store.selectTab(before.id, window: main)
        store.selectTab(l.id, window: main)
        store.archiveTab(l.id, reason: .manual)
        expect(store.selectedTabID(in: space1, window: main) == r.id, "the other pane stays")
        store.archiveTab(r.id, reason: .manual)
        expect(store.selectedTabID(in: space1, window: main) == before.id, "then the split goes back to the tab shown before it")

        // A pinned split closing hands over to nothing, even with the tab shown before loaded.
        let pl = store.createTab(url: "https://example.com/pl", select: false, window: main)
        let pr = store.createTab(url: "https://example.com/pr", select: false, window: main)
        _ = store.createSplit(with: [pl.id, pr.id])
        store.togglePinned(pl.id)
        expect(store.isPinned(pl.id) && store.splitContaining(pl.id) != nil, "a pinned split")
        loaded = [before.id, pl.id, pr.id]
        store.selectTab(before.id, window: main)
        store.selectTab(pl.id, window: main)
        expect(store.closeSuccessor(ofPinned: pl.id, window: main) == nil, "a pinned split hands over to nothing (Arc)")
    }

    // promise: #1443
    /// Closing tab after tab walks back through the tabs the window showed, past the ones already closed, to the newest
    /// still loaded in the space (#1443, Victor 9 Dec 2026, as a Favorite's ⌘W does, #870). Arc goes back one step only
    /// (1.171, #105; 1.176.1): there the second close shows nothing for a pinned tab and the neighbour above for Today.
    @MainActor
    private static func closeSuccessorWalksFurtherBack() {
        let store = AppComposition(clock: ManualScheduler()).store
        var loaded: Set<UUID> = []
        store.hasPage = { loaded.contains($0) }
        for tab in store.tabs(under: store.focusedSpace.todayContainerID) { store.archiveTab(tab.id, reason: .manual) }

        // The report: pinned P1, then pinned P2, then a new Today tab; close it, then close P2.
        let p1 = store.createTab(url: "https://example.com/p1", pinned: true)
        let p2 = store.createTab(url: "https://example.com/p2", pinned: true)
        let t = store.createTab(url: "https://example.com/t", select: false)
        loaded = [p1.id, p2.id, t.id]
        store.selectTab(p1.id)
        store.selectTab(p2.id)
        store.selectTab(t.id)
        store.archiveTab(t.id, reason: .manual)
        expect(store.selectedTabID == p2.id, "closing the new tab goes back to the pinned tab shown before it")
        expect(store.closeSuccessor(ofPinned: p2.id, window: store.activeWindowID) == p1.id,
               "closing that pinned tab goes back past the closed tab to P1, shown before it")
        loaded.remove(p1.id)
        expect(store.closeSuccessor(ofPinned: p2.id, window: store.activeWindowID) == nil,
               "with P1 unloaded too there is nothing to go back to")

        // Today tabs V, Z, X, Y: Z → X → Y, back up to X and Z, close Z → X, close X → Y (shown before X), where
        // Arc 1.176.1 takes the neighbour above, V.
        for tab in [p1, p2] { store.archiveTab(tab.id, reason: .manual) }
        let y = store.createTab(url: "https://example.com/y", select: false)
        let x = store.createTab(url: "https://example.com/x", select: false)
        let z = store.createTab(url: "https://example.com/z", select: false)
        let v = store.createTab(url: "https://example.com/v", select: false)
        loaded = [v.id, z.id, x.id, y.id]
        expect(store.shownTabs(under: store.focusedSpace.todayContainerID) == [v.id, z.id, x.id, y.id], "Today reads V, Z, X, Y")
        for tab in [v, z, x, y, x, z] { store.selectTab(tab.id) }
        store.archiveTab(z.id, reason: .manual)
        expect(store.selectedTabID == x.id, "closing Z goes back to X")
        store.archiveTab(x.id, reason: .manual)
        expect(store.selectedTabID == y.id, "closing X goes back to Y, shown before it, not the neighbour above")
        store.archiveTab(y.id, reason: .manual)
        expect(store.selectedTabID == v.id, "and closing Y goes back to V, the first tab shown")
    }

    /// A new link below the tab being read doesn't reverse an upward run of closes.
    @MainActor
    private static func closeAboveWithNewLinksBelow() {
        let store = AppComposition(clock: ManualScheduler()).store
        let old = store.settings
        defer { store.settings = old }
        store.settings.followSidebarOrderOnClose = true
        store.settings.sidebarCloseDirection = .above
        let space = store.createSpace(title: "Queue", emoji: "📚")
        let a = store.createTab(url: "https://example.com/a")
        let b = store.createTab(url: "https://example.com/b", index: 1)
        let c = store.createTab(url: "https://example.com/c", index: 2)
        store.hasPage = { _ in true }
        store.archiveTabClosedWithCommandW(c.id)
        expect(store.selectedTabID == b.id, "start at the bottom")
        let link = store.createTab(url: "https://example.com/link", select: false, index: 2, referrer: b.id)
        expect(store.shownTabs(under: space.todayContainerID) == [a.id, b.id, link.id], "a new link is below B")
        store.archiveTabClosedWithCommandW(b.id)
        expect(store.selectedTabID == a.id, "Above keeps going up instead of following the new link")
        store.archiveTab(a.id, reason: .manual)
        expect(store.selectedTabID == link.id, "the sidebar close button at the top falls back below")
    }

    /// Discussion #1807: closing links from the same page follows visible Today rows, even unloaded ones.
    @MainActor
    private static func closeInSidebarOrder() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "Reading", emoji: "📚")
        let pin = store.createTab(url: "https://example.com/pin", pinned: true)
        let a = store.createTab(url: "https://example.com/a")
        let b = store.createTab(url: "https://example.com/b", select: false, index: 1, referrer: a.id)
        let folder = store.createFolder(named: "Later", in: space.todayContainerID, index: 2)
        _ = store.createTab(url: "https://example.com/hidden", select: false, parent: folder.id)
        store.setExpanded(folder.id, false)
        let c = store.createTab(url: "https://example.com/c", select: false, index: 3, referrer: a.id)
        let d = store.createTab(url: "https://example.com/d", select: false, index: 4, referrer: a.id)
        store.hasPage = { $0 == pin.id || $0 == a.id || $0 == b.id || $0 == d.id }
        store.settings.followSidebarOrderOnClose = true
        defer { store.settings.followSidebarOrderOnClose = false }

        let other = store.createSpace(title: "Work", emoji: "💼", focus: false)
        let moving = store.createTab(url: "https://example.com/moving", index: 1, referrer: a.id)
        store.moveTab(moving.id, toSpace: other.id)
        expect(store.selectedTabID == a.id, "moving a tab to another Space still returns to its opener, not the row below")

        store.selectTab(b.id)
        store.archiveTab(b.id, reason: .manual)
        expect(store.selectedTabID == c.id, "the row’s ✕ skips the closed folder and shows C, even with its opener A loaded")
        store.selectTab(d.id)
        store.archiveTabClosedWithCommandW(d.id)
        expect(store.selectedTabID == c.id, "⌘W at the bottom goes up to C instead of returning to A")
        store.archiveTabClosedWithCommandW(c.id)
        expect(store.selectedTabID == a.id, "another ⌘W continues up the visible list")
        store.archiveTab(a.id, reason: .manual)
        expect(store.selectedTabID == pin.id, "without another visible Today tab the usual return to a pin still works")

        let left = store.createTab(url: "https://example.com/left")
        let right = store.createTab(url: "https://example.com/right")
        _ = store.createSplit(with: [left.id, right.id])
        _ = store.createTab(url: "https://example.com/next", select: false)
        store.selectTab(left.id)
        store.archiveTabClosedWithCommandW(left.id)
        expect(store.selectedTabID == right.id, "closing one pane stays in the split")
    }

    /// Settings ▸ General ▸ "Show loaded tabs in closed folders" (Discussion #1031): ⌘W hands over among the rows in
    /// sight, so a loaded tab a closed folder keeps in sight is the row above, and a tab that never loaded stays skipped
    /// with the folder. Off, as in Arc, the closed folder hands over to nothing.
    @MainActor
    private static func closedFolderLoadedTabsOnClose() {
        let store = AppComposition(clock: ManualScheduler()).store
        var loaded: Set<UUID> = []
        store.hasPage = { loaded.contains($0) }
        defer { store.settings.showLoadedTabsInClosedFolders = false }
        // Earlier tests left tabs in the data folder.
        for tab in store.tabs(under: store.focusedSpace.todayContainerID) { store.archiveTab(tab.id, reason: .manual) }
        // Today: the closed Folder (x loaded, y never loaded), then f, the open tab, shown after a tab with no page.
        let today = store.focusedSpace.todayContainerID
        let folder = store.createFolder(named: "Folder", in: today, index: 0)
        let x = store.createTab(url: "https://example.com/x", select: false, parent: folder.id)
        let y = store.createTab(url: "https://example.com/y", select: false, parent: folder.id, index: 1)
        let f = store.createTab(url: "https://example.com/f", select: false, index: 1)
        let g = store.createTab(url: "https://example.com/g", select: false, index: 2)
        store.setExpanded(folder.id, false)
        loaded = [x.id, f.id]

        store.settings.showLoadedTabsInClosedFolders = false
        store.selectTab(g.id)
        store.selectTab(f.id)
        expect(store.shownTabs(under: today) == [f.id, g.id], "off: the closed folder shows none of its tabs")
        store.settings.showLoadedTabsInClosedFolders = true
        expect(store.shownTabs(under: today) == [x.id, f.id, g.id],
               "on: its loaded tab is a row, as in the sidebar, and the one that never loaded is not")
        // ⌘1…⌘9 and Next/Previous Tab walk the rows the window draws (#1209): on, the loaded tab in sight under the
        // closed folder is one of them, and the one that never loaded is not; off, neither, as the sidebar hides both.
        let keys: Set = [x.id, y.id, f.id, g.id]
        expect(store.numberedTabs(in: store.focusedSpaceID).filter(keys.contains) == [x.id, f.id, g.id],
               "on: ⌘1…⌘9 reach the loaded tab the closed folder keeps in sight, in its place")
        expect(store.shortcutTabs(in: store.focusedSpaceID).filter(keys.contains) == [x.id, f.id, g.id],
               "on: and so does Next/Previous Tab")
        store.settings.showLoadedTabsInClosedFolders = false
        expect(store.numberedTabs(in: store.focusedSpaceID).filter(keys.contains) == [f.id, g.id],
               "off: ⌘1…⌘9 skip the closed folder's tabs, which the sidebar hides")
        store.settings.showLoadedTabsInClosedFolders = true
        store.archiveTab(f.id, reason: .manual)
        expect(store.selectedTabID == x.id, "so ⌘W hands over to the loaded row above, not past it to the one below")
        expect(store.peekedTabs(in: folder.id).map(\.id) == [x.id] && !store.isExpanded(folder.id),
               "which stays in sight under the closed folder")
        expect(store.item(y.id) != nil && !store.shownTabs(under: today).contains(y.id), "and the one that never loaded stays inside")

        // ⇧-click ranges and picked tabs move in the listed order: on, the loaded tab in sight under the closed folder is in
        // it, so a pick of it moves with the others; off, a closed folder adds none, as before.
        let mine: Set = [x.id, y.id, g.id]
        let listed = { store.listedTabIDs(in: store.focusedSpaceID).filter(mine.contains) }
        expect(listed() == [x.id, g.id],
               "on: the loaded tab under the closed folder is a listed row, so a pick of it moves with the others")
        store.settings.showLoadedTabsInClosedFolders = false
        expect(listed() == [g.id], "off: a closed folder adds none of its tabs")
    }

    /// Change Icon…'s search on a folder (PR #1185): any SF Symbol, saved beside Arc's glyph, one replacing the other.
    @MainActor private static func folderSystemSymbols() {
        let store = AppComposition(clock: ManualScheduler()).store
        let folder = store.createFolder(named: "Home", in: store.focusedSpace.pinnedContainerID)
        store.setFolderSymbol(.code, for: folder.id)
        store.setFolderIconPick(.system("house.fill"), for: folder.id)
        expect(store.item(folder.id)?.folderIconPick == .system("house.fill") && store.item(folder.id)?.folderSymbol == nil,
               "an SF Symbol replaces Arc's glyph")
        store.setFolderIconPick(.system("leaf"), for: store.focusedSpace.pinnedContainerID)
        expect(store.item(store.focusedSpace.pinnedContainerID)?.folderSystemSymbol == nil, "SF Symbols are only set on folders")
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.item(folder.id)?.folderIconPick == .system("house.fill"), "a folder's SF Symbol survives a store reload")
        reloaded.setFolderSymbol(.star, for: folder.id)
        expect(reloaded.item(folder.id)?.folderIconPick == .arc(.star) && reloaded.item(folder.id)?.folderSystemSymbol == nil,
               "Arc's glyph replaces the SF Symbol")
        reloaded.setFolderIconPick(.system("house.fill"), for: folder.id)
        reloaded.setFolderIconPick(nil, for: folder.id)
        expect(reloaded.item(folder.id)?.folderIconPick == nil, "Remove Icon clears an SF Symbol")
        reloaded.saveAll()
    }

    @MainActor
    private static func folderSymbols() {
        let store = AppComposition(clock: ManualScheduler()).store
        let folder = store.createFolder(named: "Symbols", in: store.focusedSpace.pinnedContainerID)
        let nested = store.createFolder(named: "Nested", in: folder.id)
        let tab = store.createTab(url: "https://example.com", pinned: true, select: false, parent: folder.id)
        store.setFolderIcon(.white, for: folder.id)
        store.setFolderSymbol(.code, for: folder.id)
        store.setFolderSymbol(.star, for: nested.id)
        expect(store.item(folder.id)?.folderSymbol == .code && store.item(nested.id)?.folderSymbol == .star,
               "each folder keeps its own symbol")
        store.setFolderSymbol(.heart, for: tab.id)
        store.setFolderSymbol(.heart, for: store.focusedSpace.pinnedContainerID)
        store.setFolderSymbol(.heart, for: UUID())
        expect(store.item(tab.id)?.folderSymbol == nil && store.item(store.focusedSpace.pinnedContainerID)?.folderSymbol == nil,
               "symbols are only set on folders")
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.item(folder.id)?.folderSymbol == .code && reloaded.item(nested.id)?.folderSymbol == .star,
               "folder symbols survive a store reload")
        reloaded.setFolderSymbol(nil, for: folder.id)
        expect(reloaded.item(folder.id)?.folderSymbol == nil && reloaded.item(folder.id)?.folderIcon == .white,
               "removing a symbol keeps the folder color")
        reloaded.setFolderIcon(.black, for: nested.id)
        expect(reloaded.item(nested.id)?.folderIcon == .black && reloaded.item(nested.id)?.folderSymbol == .star,
               "changing the folder color keeps its symbol")
        reloaded.setFolderIcon(nil, for: folder.id)
        expect(reloaded.item(folder.id)?.folderIcon == nil && reloaded.item(folder.id)?.folderSymbol == nil,
               "removing both choices restores the default folder")
        expect(reloaded.item(folder.id)?.children == [nested.id, tab.id], "changing the icon preserves folder contents")
        reloaded.saveAll()
    }

    // promise: #85
    /// A closed folder keeps its open tab in sight (Arc, GitHub #85): picking a tab two closed
    /// folders down lists it under the outer one without opening either.
    @MainActor
    private static func folderPeek() {
        let store = AppComposition(clock: ManualScheduler()).store
        let outer = store.createFolder(named: "Outer", in: store.focusedSpace.pinnedContainerID)
        let inner = store.createFolder(named: "Inner", in: outer.id)
        let tab = store.createTab(url: "https://example.org/", pinned: true, select: false, parent: inner.id)
        let sibling = store.createTab(url: "https://example.org/sibling", pinned: true, select: false, parent: inner.id)
        let elsewhere = store.createTab(url: "https://example.net/", select: true)
        store.setExpanded(outer.id, false)
        store.setExpanded(inner.id, false)
        expect(store.peekedTabs(in: outer.id).isEmpty, "a closed folder shows nothing to begin with")

        store.selectTab(tab.id)
        expect(!store.isExpanded(outer.id) && !store.isExpanded(inner.id), "picking the tab leaves both folders closed")
        expect(store.peekedTabs(in: outer.id).map(\.id) == [tab.id] && store.peekedTabs(in: inner.id).isEmpty,
               "and lists it under the outer one")
        store.selectTab(elsewhere.id)
        expect(store.peekedTabs(in: outer.id).map(\.id) == [tab.id], "it stays there when another tab is picked")

        store.setExpanded(outer.id, true)
        expect(store.peekedTabs(in: outer.id).isEmpty && store.prefs.peekedFolders[outer.id] == nil, "opening the folder drops the peek")
        store.selectTab(tab.id)
        expect(store.peekedTabs(in: inner.id).map(\.id) == [tab.id], "with the outer one open, the inner one hosts it")
        store.setExpanded(outer.id, false)
        expect(store.peekedTabs(in: outer.id).map(\.id) == [tab.id], "closing a folder keeps the open tab in sight")
        store.selectTab(sibling.id)
        expect(store.peekedTabs(in: outer.id).map(\.id) == [tab.id, sibling.id], "a second tab joins, in sidebar order")

        store.saveAll()
        let restored = AppComposition(clock: ManualScheduler()).store
        expect(restored.peekedTabs(in: outer.id).map(\.id) == [tab.id, sibling.id], "the peek reads back after a relaunch")

        _ = store.resetPinnedTab(sibling.id)
        expect(store.peekedTabs(in: outer.id).map(\.id) == [tab.id], "closing a tab (⌘W) takes it out")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #557
    /// The steps of #557: a tab open inside an open folder, the folder closed, another tab picked. The
    /// tab stays listed under the closed folder, as in Arc; opening the folder or ⌘W takes it out.
    @MainActor
    private static func folderPeekAfterClosing() {
        let store = AppComposition(clock: ManualScheduler()).store
        let folder = store.createFolder(named: "tools", in: store.focusedSpace.pinnedContainerID)
        let pdf = store.createTab(url: "https://example.org/pdf", pinned: true, select: false, parent: folder.id)
        let cobalt = store.createTab(url: "https://example.org/cobalt", pinned: true, select: false, parent: folder.id)
        let elsewhere = store.createTab(url: "https://example.net/", select: false)
        store.setExpanded(folder.id, true)
        store.selectTab(pdf.id)
        expect(store.peekedTabs(in: folder.id).isEmpty, "an open folder keeps nothing to peek")

        store.setExpanded(folder.id, false)
        expect(store.peekedTabs(in: folder.id).map(\.id) == [pdf.id], "closing it keeps only the open tab in sight")
        store.selectTab(elsewhere.id)
        expect(store.peekedTabs(in: folder.id).map(\.id) == [pdf.id], "picking a tab outside it keeps the tab there (Arc)")
        expect(!store.isExpanded(folder.id) && !store.peekedTabs(in: folder.id).contains { $0.id == cobalt.id },
               "the folder stays closed and its other tabs stay hidden")

        store.setExpanded(folder.id, true)
        store.setExpanded(folder.id, false)
        expect(store.peekedTabs(in: folder.id).isEmpty, "opening and closing it while another tab is open drops the peek")
        store.selectTab(pdf.id)
        store.selectTab(elsewhere.id)
        _ = store.resetPinnedTab(pdf.id)
        expect(store.peekedTabs(in: folder.id).isEmpty, "closing the tab (⌘W) takes it out")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1715
    /// Pinned tabs collapsed under the space's header, then the header hidden (Settings ▸ Space header ▸ Never, or Arc's
    /// Hide Space Header with one space): nothing on screen expanded them again. They show while the header is hidden,
    /// come back collapsed with it, and Collapse Pinned Tabs does nothing it couldn't show.
    @MainActor
    private static func collapsedPinnedShowsWithoutTheHeader() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.focusedSpace
        let folder = store.createFolder(named: "Talents", in: space.pinnedContainerID)
        let pinned = store.createTab(url: "https://reddit.com/", pinned: true, select: false, parent: space.pinnedContainerID)
        _ = store.createTab(url: "https://example.net/", select: true)
        store.togglePinnedCollapsed(space.id)
        let listed = { Set(store.listedPinnedItems(in: store.focusedSpace).map(\.id)) }
        expect(store.isPinnedCollapsed(space.id) && listed().isEmpty, "collapsed under the header, nothing is listed")

        store.settings.showSpaceHeader = false
        expect(store.hidesSpaceHeader(space.id), "Never hides the header")
        expect(!store.isPinnedCollapsed(space.id), "with no header, the pinned section isn't collapsed")
        expect(listed() == [folder.id, pinned.id], "its folder and tab are back")
        store.togglePinnedCollapsed(space.id)
        expect(!store.isPinnedCollapsed(space.id) && listed() == [folder.id, pinned.id], "Collapse Pinned Tabs can't hide them now")

        store.settings.showSpaceHeader = true
        expect(store.isPinnedCollapsed(space.id) && listed().isEmpty, "the header back, they're collapsed as they were")

        // Arc's single-space mode hides the header the same way.
        store.settings.showSpaceHeaderOnSingleSpace = false
        expect(store.spaceOrder.count == 1 && !store.isPinnedCollapsed(space.id), "one space with Hide Space Header shows them too")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// A collapsed pinned section keeps the pinned tab you were last on in sight once you pick a
    /// favorite or a Today tab (Arc's peekedPinnedSidebarItemID; X DM 6 Nov 2026: Reddit vanished
    /// from under the space name as soon as YouTube was picked).
    @MainActor
    private static func collapsedPinnedPeek() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.focusedSpace
        let favorite = store.createTab(url: "https://youtube.com/", pinned: true, select: false, parent: space.favoritesContainerID)
        let reddit = store.createTab(url: "https://reddit.com/", pinned: true, select: false, parent: space.pinnedContainerID)
        let mail = store.createTab(url: "https://mail.example/", pinned: true, select: false, parent: space.pinnedContainerID)
        let today = store.createTab(url: "https://example.net/", select: true)
        store.togglePinnedCollapsed(space.id)
        let listed = { store.listedPinnedItems(in: store.focusedSpace).map(\.id) }
        expect(listed().isEmpty, "a collapsed section on a Today tab lists nothing")

        store.selectTab(reddit.id)
        expect(listed() == [reddit.id], "picking a pinned tab lists it")
        store.selectTab(favorite.id)
        expect(listed() == [reddit.id], "it stays in sight when a favorite is picked")
        store.selectTab(today.id)
        expect(listed() == [reddit.id], "and when a Today tab is picked")
        store.selectTab(mail.id)
        store.selectTab(favorite.id)
        expect(listed() == [mail.id], "only the last pinned tab stays, not every one you were on")

        let other = store.addWindow(spaceID: space.id, frame: nil)
        expect(store.listedPinnedItems(in: store.focusedSpace, window: other.id).isEmpty, "another window keeps its own")

        store.togglePinnedCollapsed(space.id)
        store.togglePinnedCollapsed(space.id)
        expect(listed().isEmpty, "collapsing again keeps only the open tab's row, as a closed folder does")
        store.selectTab(reddit.id)
        store.selectTab(today.id)
        _ = store.resetPinnedTab(reddit.id)
        expect(listed().isEmpty, "closing it (⌘W) takes it out")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Tidy Tabs (Arc's tab groups in Today): the model's plan applied, undone, and the header's
    /// actions, on the production store.
    @MainActor
    private static func tidyTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        // A space of its own: earlier checks leave tabs in the first one.
        let sid = store.createSpace(title: "Tidy", emoji: "🧹").id
        let today = store.focusedSpace.todayContainerID
        let names = ["Mars", "Baguette", "Saturn", "Croissant", "Python", "Mail"]
        let tabs = names.map { store.createTab(url: "https://example.org/\($0)", in: sid, select: false) }
        let byName = Dictionary(uniqueKeysWithValues: zip(names, tabs.map(\.id)))
        expect(store.tabGroups(in: sid).isEmpty && store.canTidy(sid), "six loose Today tabs offer Tidy")
        let before = store.item(today)!.children
        // The model sees the loose tabs in sidebar order (new tabs at the top: Mail first).
        let loose = store.looseTodayTabs(sid).map(\.id)
        func at(_ name: String) -> Int { loose.firstIndex(of: byName[name]!)! }
        let plan = TidyTabs.plan([.init(name: "Planets", tabs: [at("Mars"), at("Saturn")]),
                                  .init(name: "Bread", tabs: [at("Baguette"), at("Croissant")])],
                                 tabCount: loose.count, existingGroups: [])
        store.applyTidy(plan, tabIDs: loose, in: sid)
        var groups = store.tabGroups(in: sid)
        expect(groups.map(\.title) == ["Bread", "Planets"], "groups follow their first tab's place")
        expect(store.item(today)!.children == [byName["Mail"]!, byName["Python"]!] + groups.map(\.id),
               "tabs left loose stay above the groups")
        expect(groups[1].children == [byName["Saturn"]!, byName["Mars"]!], "a group keeps its tabs in sidebar order")
        expect(groups.allSatisfy { store.isExpanded($0.id) } && store.tabs(under: today).count == 6, "groups are always open")
        expect(!store.canTidy(sid), "after a run Tidy waits for a new tab")
        expect(store.integrityProblems().isEmpty, "the tidied sidebar is sound")

        expect(store.undoTidy() && store.tabGroups(in: sid).isEmpty && store.item(today)!.children == before,
               "⌘Z puts every tab back and the groups go")
        expect(!store.undoTidy() && store.canTidy(sid), "once; then Tidy is offered again")

        store.applyTidy(plan, tabIDs: loose, in: sid)
        let fresh = store.createTab(url: "https://example.org/Jupiter", in: sid, select: false)
        expect(store.canTidy(sid), "a new loose tab brings Tidy back")
        let loose2 = store.looseTodayTabs(sid).map(\.id)
        let existing = store.tabGroups(in: sid).map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") }
        let join = TidyTabs.plan([.init(name: "planets", tabs: [loose2.firstIndex(of: fresh.id)!])], tabCount: loose2.count, existingGroups: existing)
        store.applyTidy(join, tabIDs: loose2, in: sid)
        groups = store.tabGroups(in: sid)
        expect(groups[1].children.last == fresh.id, "a second run adds a tab to the group the model named")

        // Moves: groups stay at the top of Today and hold tabs.
        let pinned = store.focusedSpace.pinnedContainerID
        store.moveItem(groups[0].id, to: pinned, index: 0)
        expect(store.item(groups[0].id)?.parentID == today, "a group doesn't move into the pinned tabs")
        let folder = store.createFolder(named: "F", in: pinned)
        store.moveItem(folder.id, to: groups[0].id, index: 0)
        expect(store.item(folder.id)?.parentID == pinned, "a folder doesn't go into a group")
        store.moveItem(byName["Mail"]!, to: groups[0].id, index: 0)
        expect(store.item(groups[0].id)!.children.first == byName["Mail"], "a tab dropped on a group joins it")
        store.moveItem(byName["Mail"]!, to: today, index: 0)

        // The header's actions; after one, ⌘Z no longer undoes the tidy.
        store.removeGroupHeader(groups[0].id)
        expect(!store.undoTidy(), "a header action since the tidy takes ⌘Z's undo off")

        expect(store.item(groups[0].id) == nil && store.item(today)!.children.prefix(4) == [byName["Mail"]!, byName["Python"]!, byName["Croissant"]!, byName["Baguette"]!],
               "Remove header leaves the tabs loose where the group was")
        let made = store.folderFromGroup(groups[1].id)
        expect(made?.title == "Planets" && store.item(pinned)!.children.first == made?.id && made?.children.count == 3
               && store.item(groups[1].id) == nil && store.isExpanded(made!.id) && store.isPinned(byName["Mars"]!),
               "Create Folder makes an open folder at the top of Pinned with the group's tabs, now pinned")

        store.applyTidy(TidyTabs.plan([.init(name: "Bread", tabs: [0, 1])], tabCount: 2, existingGroups: []),
                        tabIDs: [byName["Baguette"]!, byName["Croissant"]!], in: sid)
        let bread = store.tabGroups(in: sid)[0]
        store.archiveTab(byName["Baguette"]!, reason: .manual)
        expect(store.item(bread.id)?.children == [byName["Croissant"]!], "closing one tab keeps the group")
        expect(!store.undoTidy(), "a close since the tidy owns ⌘Z")
        store.saveAll()
        let restored = AppComposition(clock: ManualScheduler()).store
        expect(restored.item(bread.id)?.isTabGroup == true && restored.item(bread.id)?.title == "Bread", "a group reads back after a relaunch")
        store.archiveTab(byName["Croissant"]!, reason: .manual)
        expect(store.item(bread.id) == nil && !store.item(today)!.children.contains(bread.id), "its last tab takes the header with it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// A model result retains the original destination while headers and tab membership change.
    @MainActor
    private static func tidyExistingGroupIdentity() {
        let store = AppComposition(clock: ManualScheduler()).store
        for change in ["remove earlier header", "reorder headers", "rename destination", "remove destination",
                       "replace destination", "close destination", "pin destination"] {
            let space = store.createSpace(title: "Pending tidy", emoji: "🧹")
            for i in 0..<6 { store.createTab(url: "https://example.org/identity/\(i)", in: space.id, select: false) }
            let tabs = store.looseTodayTabs(space.id).map(\.id)
            let initial = TidyTabs.plan([.init(name: "A", tabs: [0, 1]), .init(name: "B", tabs: [2, 3]),
                                         .init(name: "C", tabs: [4, 5])], tabCount: tabs.count, existingGroups: [])
            store.applyTidy(initial, tabIDs: tabs, in: space.id)
            let groups = store.tabGroups(in: space.id)
            let destination = groups[1].id
            let fresh = store.createTab(url: "https://example.org/identity/fresh", in: space.id, select: false).id
            let pending = TidyTabs.plan([.init(name: "B", tabs: [0])], tabCount: 1,
                                        existingGroups: groups.map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") })
            switch change {
            case "remove earlier header": store.removeGroupHeader(groups[0].id)
            case "reorder headers": store.moveItem(destination, to: space.todayContainerID, index: 0)
            case "rename destination": store.rename(destination, to: "Renamed B")
            case "remove destination": store.removeGroupHeader(destination)
            case "replace destination":
                store.removeGroupHeader(destination)
                let replacement = TidyTabs.plan([.init(name: "B", tabs: [0, 1])], tabCount: 2, existingGroups: [])
                store.applyTidy(replacement, tabIDs: groups[1].children, in: space.id)
            case "close destination": store.deleteFolder(destination)
            case "pin destination": store.folderFromGroup(destination)
            default: fatalError("unknown destination change")
            }
            let destinationSurvives = ["remove earlier header", "reorder headers", "rename destination"].contains(change)
            let before = store.item(space.todayContainerID)!.children
            store.applyTidy(pending, tabIDs: [fresh], in: space.id)
            expect(store.item(fresh)?.parentID == (destinationSurvives ? destination : space.todayContainerID),
                   "pending tidy uses original group identity after \(change)")
            expect(!store.item(groups[2].id)!.children.contains(fresh), "pending tidy never retargets neighboring C after \(change)")
            if destinationSurvives {
                expect(store.undoTidy() && store.item(fresh)?.parentID == space.todayContainerID
                       && store.item(space.todayContainerID)?.children == before && store.item(destination) != nil,
                       "undo restores loose order and retains original destination after \(change)")
            } else {
                expect(!store.undoTidy(), "skipping a removed destination creates no tidy undo after \(change)")
            }
            expect(store.integrityProblems().isEmpty, "pending tidy preserves sidebar integrity after \(change)")
        }

        let space = store.createSpace(title: "Changed members", emoji: "🧹")
        for i in 0..<4 { store.createTab(url: "https://example.org/members/grouped/\(i)", in: space.id, select: false) }
        let grouped = store.looseTodayTabs(space.id).map(\.id)
        store.applyTidy(TidyTabs.plan([.init(name: "Destination", tabs: [0, 1]), .init(name: "Other", tabs: [2, 3])],
                                     tabCount: grouped.count, existingGroups: []), tabIDs: grouped, in: space.id)
        let groups = store.tabGroups(in: space.id)
        let members = (0..<5).map { store.createTab(url: "https://example.org/members/pending/\($0)", in: space.id, select: false).id }
        let pending = TidyTabs.plan([.init(name: "Destination", tabs: Array(members.indices))], tabCount: members.count,
                                    existingGroups: groups.map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") })
        store.archiveTab(members[0], reason: .manual)
        store.moveItem(members[1], to: space.pinnedContainerID, index: nil)
        store.moveItem(members[2], to: groups[1].id, index: nil)
        let elsewhere = store.createSpace(title: "Elsewhere", emoji: "🌍")
        store.moveItem(members[3], to: elsewhere.todayContainerID, index: nil)
        store.applyTidy(pending, tabIDs: members, in: space.id)
        expect(store.item(groups[0].id)?.children == grouped.prefix(2) + [members[4]],
               "pending tidy joins only original members still loose in the source Today")
        expect(store.item(members[0]) == nil && store.item(members[1])?.parentID == space.pinnedContainerID
               && store.item(members[2])?.parentID == groups[1].id && store.item(members[3])?.parentID == elsewhere.todayContainerID,
               "pending tidy does not revive closed tabs or steal pinned, grouped or moved tabs")
        expect(store.undoTidy() && store.item(members[4])?.parentID == space.todayContainerID
               && store.item(groups[0].id)?.children == Array(grouped.prefix(2)), "undo moves back only the surviving joined member")
        expect(store.integrityProblems().isEmpty, "changed-member completion and undo preserve integrity")
    }

    /// Only successfully considered request IDs are consumed, including when requests fit a prefix.
    @MainActor
    private static func tidyConsideredSnapshots() {
        let store = AppComposition(clock: ManualScheduler()).store
        for groupsTabs in [false, true] {
            let space = store.createSpace(title: "Tidy snapshot", emoji: "🧹")
            for i in 0..<6 { store.createTab(url: "https://example.org/snapshot/\(i)", in: space.id, select: false) }
            let captured = store.looseTodayTabs(space.id).map(\.id)
            let plan = TidyTabs.plan(groupsTabs ? [.init(name: "Captured", tabs: [0, 1])] : [],
                                     tabCount: captured.count, existingGroups: [])
            let arrival = store.createTab(url: "https://example.org/snapshot/new", in: space.id, select: false)
            store.applyTidy(plan, tabIDs: captured, in: space.id)
            expect(store.canTidy(space.id) && store.item(arrival.id)?.parentID == space.todayContainerID,
                   "a \(groupsTabs ? "grouping" : "successful empty") request leaves an unseen arrival eligible")
            expect(store.tidiedTabs[space.id] == Set(captured), "successful tidy consumes only its captured snapshot")
            if groupsTabs {
                expect(store.undoTidy() && store.tidiedTabs[space.id] == nil && store.canTidy(space.id),
                       "undo clears considered state after a snapshot-only grouping")
            } else {
                store.applyTidy(TidyTabs.plan([], tabCount: 1, existingGroups: []), tabIDs: [arrival.id], in: space.id)
                expect(!store.canTidy(space.id) && store.tidiedTabs[space.id] == Set(captured + [arrival.id]),
                       "successfully considering the arrival retains earlier considered IDs and ends offered state")
            }
            expect(store.integrityProblems().isEmpty, "snapshot-only completion and undo preserve integrity")
        }

        let mixed = store.createSpace(title: "Prompt priority", emoji: "🧹")
        for i in 0..<6 { store.createTab(url: "https://example.org/priority/\(i)", in: mixed.id, select: false) }
        let old = store.looseTodayTabs(mixed.id).map(\.id)
        store.applyTidy(TidyTabs.plan([], tabCount: old.count, existingGroups: []), tabIDs: old, in: mixed.id)
        let fresh = (0..<2).map { store.createTab(url: "https://example.org/priority/new/\($0)", in: mixed.id, select: false).id }
        store.moveItem(old[0], to: mixed.todayContainerID, index: 0)
        let before = store.item(mixed.todayContainerID)!.children
        let request = store.tidyCandidates(mixed.id).map(\.id)
        expect(request == fresh.reversed() + old, "request priority retains unseen-first mapping even when an old tab leads Today")
        func at(_ id: UUID) -> Int { request.firstIndex(of: id)! }
        let plan = TidyTabs.plan([.init(name: "Second", tabs: [at(fresh[1]), at(old[1])]),
                                  .init(name: "First", tabs: [at(fresh[0]), at(old[0])])],
                                 tabCount: request.count, existingGroups: [])
        expect(plan.newGroups.map(\.name) == ["Second", "First"], "model plan remains in captured request order")
        store.applyTidy(plan, tabIDs: request, in: mixed.id)
        let groups = store.tabGroups(in: mixed.id)
        expect(groups.map(\.title) == ["First", "Second"], "new groups follow visible Today order, not unseen-first prompt priority")
        expect(groups[0].children == [old[0], fresh[0]] && groups[1].children == [fresh[1], old[1]],
               "group members retain Today order while resolving the captured prompt mapping")
        expect(store.undoTidy() && store.item(mixed.todayContainerID)?.children == before,
               "undo restores exact Today order after a prioritized request")
        expect(store.integrityProblems().isEmpty, "prioritized mapping and undo preserve sidebar integrity")

        for limit in [TidyTabs.maximumTabs, 7] {
            let space = store.createSpace(title: "Fitted tidy", emoji: "🧹")
            for i in 0..<75 { store.createTab(url: "https://example.org/fitted/\(i)", in: space.id, select: false) }
            let original = store.looseTodayTabs(space.id).map(\.id)
            var seen = Set<UUID>()
            let attempts = (original.count + limit - 1) / limit
            for attempt in 0..<attempts {
                expect(store.canTidy(space.id), "a fitted request leaves unconsidered tabs eligible before attempt \(attempt)")
                let selected = Array(store.tidyCandidates(space.id).prefix(limit).map(\.id))
                let unseen = original.filter { !seen.contains($0) }
                expect(Array(selected.prefix(unseen.count)) == Array(unseen.prefix(limit)),
                       "each fitted request prioritizes remaining unseen IDs in Today order")
                store.applyTidy(TidyTabs.plan([], tabCount: selected.count, existingGroups: []), tabIDs: selected, in: space.id)
                seen.formUnion(selected)
                expect(store.tidiedTabs[space.id] == seen, "successful fitted prefixes accumulate considered IDs")
                expect(store.canTidy(space.id) == (seen.count < original.count),
                       "fitted requests remain offered exactly while an unseen loose tab survives")
            }
            expect(seen == Set(original) && !store.canTidy(space.id),
                   "successful empty requests converge across all 75 tabs with prefix limit \(limit)")
            let old = original[0]
            store.archiveTab(old, reason: .manual)
            let arrival = store.createTab(url: "https://example.org/fitted/new", in: space.id, select: false)
            let selected = Array(store.tidyCandidates(space.id).prefix(limit).map(\.id))
            expect(selected.first == arrival.id, "new loose tabs precede previously considered context")
            store.applyTidy(TidyTabs.plan([], tabCount: selected.count, existingGroups: []), tabIDs: selected, in: space.id)
            expect(!store.canTidy(space.id) && store.tidiedTabs[space.id] == Set(original.filter { $0 != old } + [arrival.id]),
                   "completion prunes absent IDs while retaining all surviving considered tabs")
            expect(store.item(space.todayContainerID)?.children == [arrival.id] + original.filter { $0 != old },
                   "request prioritization never reorders the visible loose tabs")
            expect(store.integrityProblems().isEmpty, "fitted request convergence preserves sidebar integrity")
        }
    }

    /// Arc's decoded singleton example must survive live filtering, undo and empty-header pruning.
    @MainActor
    private static func tidySingletonGroups() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "Singleton tidy", emoji: "🧹")
        for i in 0..<6 { store.createTab(url: "https://example.org/singleton/\(i)", in: space.id, select: false) }
        let original = store.looseTodayTabs(space.id).map(\.id)
        let calendar = TidyTabs.Plan(newGroups: [.init(name: "Calendar", tabs: [0])], joins: [:])
        store.applyTidy(calendar, tabIDs: original, in: space.id)
        var groups = store.tabGroups(in: space.id)
        expect(groups.count == 1 && groups[0].children == [original[0]], "a live singleton assignment creates its named header")
        expect(store.undoTidy() && store.tabGroups(in: space.id).isEmpty
               && store.item(space.todayContainerID)?.children == original,
               "undo restores exact loose order and prunes the new singleton header")
        let pair = TidyTabs.Plan(newGroups: [.init(name: "Survivor", tabs: [0, 1])], joins: [:])
        store.archiveTab(original[0], reason: .manual)
        store.applyTidy(pair, tabIDs: original, in: space.id)
        groups = store.tabGroups(in: space.id)
        expect(groups.count == 1 && groups[0].children == [original[1]], "one eligible survivor of a pair still forms a valid group")
        let groupID = groups[0].id
        store.archiveTab(original[1], reason: .manual)
        expect(store.item(groupID) == nil && store.tabGroups(in: space.id).isEmpty, "closing the sole member prunes its empty header")
        store.applyTidy(pair, tabIDs: original, in: space.id)
        expect(store.tabGroups(in: space.id).isEmpty, "zero surviving eligible members never create an empty header")
        store.applyTidy(calendar, tabIDs: [original[2]], in: space.id)
        let removedHeader = store.tabGroups(in: space.id)[0].id
        store.removeGroupHeader(removedHeader)
        expect(store.item(removedHeader) == nil && store.item(original[2])?.parentID == space.todayContainerID,
               "Remove header leaves a singleton loose and prunes its former header")
        expect(store.integrityProblems().isEmpty, "singleton application, undo and pruning preserve sidebar integrity")
    }

    /// A Tidy Tabs group named Reading over the first two of three new loose tabs in a space of its own, and the third.
    @MainActor
    private static func tidyGroup(in store: SidebarStore, space title: String) -> (sid: UUID, group: UUID, inside: [UUID], loose: UUID)? {
        let sid = store.createSpace(title: title, emoji: "🧹").id
        for i in 0..<3 { store.createTab(url: "https://example.org/\(title)/\(i)", in: sid, select: false) }
        let loose = store.looseTodayTabs(sid).map(\.id)
        store.applyTidy(TidyTabs.plan([.init(name: "Reading", tabs: [0, 1])], tabCount: loose.count, existingGroups: []),
                        tabIDs: loose, in: sid)
        guard let group = store.tabGroups(in: sid).first, let inside = store.item(group.id)?.children, inside.count == 2 else { return nil }
        return (sid, group.id, inside, loose[2])
    }

    // promise: #1093
    /// Settings ▸ Tabs ▸ "Open folders on cards" covers Tidy Tabs groups (#1093): a group opens and closes as a folder does,
    /// recorded apart from the folders (windows.json's collapsedTabGroups), Collapse All Folders closes it too, and closed
    /// it keeps in sight only the tab open as it closed. With cards off it is open whatever was recorded, as Arc's always is.
    @MainActor
    private static func tidyTabsGroupOpensAndClosesOnCards() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = false
        defer { store.settings.folderCards = false }
        guard let made = tidyGroup(in: store, space: "Group cards") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, group, inside, elsewhere) = made
        let today = store.space(sid)!.todayContainerID
        let folder = store.createFolder(named: "Folder", in: store.space(sid)!.pinnedContainerID)

        // Cards off: Arc's group, open whatever is recorded.
        store.setExpanded(group, false)
        expect(store.isExpanded(group) && store.prefs.collapsedTabGroups.contains(group) && !store.prefs.expandedFolders.contains(group),
               "with cards off a closed Tidy Tabs group is open, its close recorded apart from the folders")
        store.setExpanded(group, true)
        expect(store.isExpanded(group) && !store.prefs.collapsedTabGroups.contains(group), "and opening it takes the record off")

        // Cards on: it opens and closes, and is open until a person closes it.
        store.settings.folderCards = true
        expect(store.isExpanded(group), "turning cards on leaves the group open")
        store.selectTab(elsewhere)
        store.setExpanded(group, false)
        expect(!store.isExpanded(group) && store.prefs.collapsedTabGroups.contains(group) && !store.prefs.expandedFolders.contains(group),
               "on cards it closes, recorded in collapsedTabGroups")
        expect(store.peekedTabs(in: group).isEmpty && !store.shownTabs(under: today).contains { inside.contains($0) },
               "closed with the open tab elsewhere, it keeps none of its tabs in sight")
        store.settings.folderCards = false
        expect(store.isExpanded(group) && Set(store.shownTabs(under: today)).isSuperset(of: inside),
               "with cards off again it is open, with all its tabs")
        store.settings.folderCards = true
        expect(!store.isExpanded(group), "and with cards back it is closed again")
        store.setExpanded(group, true)
        expect(store.isExpanded(group) && !store.prefs.collapsedTabGroups.contains(group), "it opens again")

        // Closed around the open tab, it keeps only that tab in sight, as a closed folder does (FolderPeek).
        store.selectTab(inside[1])
        store.setExpanded(group, false)
        expect(store.peekedTabs(in: group).map(\.id) == [inside[1]], "closing it around the open tab keeps that tab in sight")
        expect(store.shownTabs(under: today).contains(inside[1]) && !store.shownTabs(under: today).contains(inside[0]),
               "listed under it, with its other tab hidden")
        store.selectTab(elsewhere)
        expect(store.peekedTabs(in: group).map(\.id) == [inside[1]], "it stays in sight when a tab elsewhere is picked")
        store.setExpanded(group, true)
        expect(store.peekedTabs(in: group).isEmpty, "opening the group drops the peek")
        store.setExpanded(group, false)
        expect(store.peekedTabs(in: group).isEmpty, "closing it while a tab elsewhere is open keeps nothing in sight")

        // Collapse All Folders: with cards off the Tidy Tabs group stays as it is; on cards it closes too.
        store.setExpanded(group, true)
        store.setExpanded(folder.id, true)
        store.settings.folderCards = false
        store.setAllFoldersExpanded(false, inSpace: sid)
        expect(!store.isExpanded(folder.id) && !store.prefs.collapsedTabGroups.contains(group),
               "with cards off Collapse All Folders closes the folders and leaves the Tidy Tabs group alone")
        store.settings.folderCards = true
        expect(store.isExpanded(group), "so it is open when cards come on")
        store.setExpanded(folder.id, true)
        store.setAllFoldersExpanded(false, inSpace: sid)
        expect(!store.isExpanded(group) && !store.isExpanded(folder.id), "on cards Collapse All Folders closes the group too")
        store.setAllFoldersExpanded(true, inSpace: sid)
        expect(store.isExpanded(group) && store.isExpanded(folder.id), "and Expand All Folders opens both")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Tidy Tabs puts loose tabs, the open one too, into groups Today already has. On cards such a group may be closed,
    /// and it keeps the open tab it took in sight, as a closed folder keeps an open tab dropped on it (#266).
    @MainActor
    private static func tidyTabsIntoAClosedGroupKeepsTheOpenTabInSight() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        guard let made = tidyGroup(in: store, space: "Closed group") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, group) = (made.sid, made.group)
        let open = store.createTab(url: "https://example.org/closed-group/open", in: sid, select: true).id
        let other = store.createTab(url: "https://example.org/closed-group/other", in: sid, select: false).id
        store.setExpanded(group, false)
        expect(!store.isExpanded(group) && store.peekedTabs(in: group).isEmpty, "set up: Reading is closed and the open tab loose")

        let loose = store.looseTodayTabs(sid).map(\.id)
        guard let o = loose.firstIndex(of: open), let t = loose.firstIndex(of: other) else { return expect(false, "set up: both tabs loose") }
        store.applyTidy(TidyTabs.plan([.init(name: "Reading", tabs: [o, t])], tabCount: loose.count,
                                      existingGroups: [TidyTabs.ExistingGroup(id: group, name: "Reading")]), tabIDs: loose, in: sid)
        expect(store.item(open)?.parentID == group && store.item(other)?.parentID == group, "Tidy puts both tabs in Reading")
        expect(!store.isExpanded(group), "Reading stays closed")
        expect(store.peekedTabs(in: group).map(\.id) == [open], "and keeps in sight the open tab it took, and only that one")
        expect(store.shownTabs(under: store.space(sid)!.todayContainerID).contains(open), "so the open tab is still listed")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// A Tidy Tabs group closed on cards, cards turned off, a tab in the group picked, cards on again: the group is closed
    /// and lists the picked tab, as it would had cards stayed on.
    @MainActor
    private static func aTabPickedWhileCardsAreOffIsInSightWhenTheyAreBack() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        guard let made = tidyGroup(in: store, space: "Cards off") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (group, inside, elsewhere) = (made.group, made.inside, made.loose)
        store.selectTab(elsewhere)
        store.setExpanded(group, false)
        expect(store.peekedTabs(in: group).isEmpty, "set up: Reading is closed with the open tab elsewhere, nothing in sight")

        store.settings.folderCards = false
        store.selectTab(inside[0])
        expect(store.isExpanded(group), "with cards off Reading is open")
        store.selectTab(elsewhere)
        store.settings.folderCards = true
        expect(!store.isExpanded(group), "with cards back Reading is closed")
        expect(store.peekedTabs(in: group).map(\.id) == [inside[0]], "and lists the tab picked while cards were off")

        store.setExpanded(group, true)
        store.settings.folderCards = false
        store.selectTab(inside[1])
        expect(store.peekedTabs(in: group).isEmpty, "a tab picked in a group left open is kept in sight under none")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: a folder keeps the color picked from its swatches, after a relaunch too; neutral picked is
    /// its own, and none saves none. A tab takes none. Create Folder on a Tidy Tabs group makes a folder with the
    /// group's color and tabs.
    @MainActor
    private static func aGroupKeepsTheColorPicked() {
        let store = AppComposition(clock: ManualScheduler()).store
        guard let made = tidyGroup(in: store, space: "Group colors") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, tidy, inside) = (made.sid, made.group, made.inside)
        let folder = store.createFolder(named: "Trip", in: store.space(sid)!.pinnedContainerID).id

        store.setGroupColor(.blue, for: folder)
        expect(store.item(folder)?.groupColor == .blue, "the color picked is saved on the folder")
        store.setGroupColor(.red, for: inside[0])
        expect(store.item(inside[0])?.groupColor == nil, "a tab takes none")
        store.saveAll()
        expect(AppComposition(clock: ManualScheduler()).store.item(folder)?.groupColor == .blue, "and reads back after a relaunch")
        store.setGroupColor(.neutral, for: folder)
        expect(store.item(folder)?.groupColor == .neutral, "neutral picked is the folder's own")
        store.setGroupColor(nil, for: folder)
        expect(store.item(folder).map { $0.groupColor == nil } == true, "none saves none")

        store.setGroupColor(.green, for: tidy)
        let pinned = store.folderFromGroup(tidy)
        expect(pinned?.groupColor == .green && pinned?.children == inside, "Create Folder on the group keeps its color and tabs")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: a custom color picked in the ring's picker is the folder's own, after a relaunch too, and
    /// goes first under the picker's Recent, which keeps the last 3, newest first, each once. Dia's 8 never join Recent.
    /// None removes the folder's own and leaves Recent as it is; a tab takes none, and Recent stays.
    @MainActor
    private static func aCustomGroupColorIsKeptAndJoinsTheRecentColors() {
        let store = AppComposition(clock: ManualScheduler()).store
        guard let made = tidyGroup(in: store, space: "Custom colors") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let folder = store.createFolder(named: "Travel", in: store.space(made.sid)!.pinnedContainerID).id
        // Recent is on disk from this test only, whatever an earlier test or run saved.
        store.settings.recentGroupColors = []
        let teal = GroupColor.custom(0x12A5A8), olive = GroupColor.custom(0xA0B020), plum = GroupColor.custom(0xB040C0)
        let indigo = GroupColor.custom(0x2050E0)

        store.pickGroupColor(teal, for: folder)
        expect(store.item(folder)?.groupColor == teal && store.settings.recentGroupColors == [teal],
               "the custom color is the folder's own and first under Recent")
        for c in [olive, plum, indigo] { store.pickGroupColor(c, for: folder) }
        expect(store.settings.recentGroupColors == [indigo, plum, olive], "at most 3, newest first")
        store.pickGroupColor(olive, for: folder)
        expect(store.settings.recentGroupColors == [olive, indigo, plum], "one picked again goes to the front, once")
        store.pickGroupColor(.blue, for: folder)
        expect(store.item(folder)?.groupColor == .blue && store.settings.recentGroupColors == [olive, indigo, plum],
               "Dia's 8 never join Recent")
        store.pickGroupColor(teal, for: made.inside[0])
        expect(store.item(made.inside[0])?.groupColor == nil && store.settings.recentGroupColors == [olive, indigo, plum],
               "a tab takes none, and Recent stays")

        store.pickGroupColor(olive, for: folder)
        store.saveAll()
        let relaunched = AppComposition(clock: ManualScheduler()).store
        expect(relaunched.item(folder)?.groupColor == olive && relaunched.settings.recentGroupColors == [olive, indigo, plum],
               "the folder's custom color and Recent read back after a relaunch")
        store.pickGroupColor(nil, for: folder)
        expect(store.item(folder).map { $0.groupColor == nil } == true && store.settings.recentGroupColors == [olive, indigo, plum],
               "none removes the folder's own, and Recent stays")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Arc unpacks a folder dropped into Today: its tabs take its place. On Open folders on cards a group stays a group
    /// there, as Dia's groups live in Today, also one dropped into a group in Today; with cards off again, Arc's rule holds
    /// in such a group too.
    // promise: #1405
    @MainActor
    private static func groupsStayInTodayOnCards() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = false
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Groups in Today", emoji: "📥").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Groups in Today") }
        let today = space.todayContainerID
        let loose = store.createTab(url: "https://loose.example/today", in: sid, select: false)
        func folder(_ name: String) -> (id: UUID, tabs: [UUID]) {
            let f = store.createFolder(named: name, in: space.pinnedContainerID)
            let tabs = (0..<2).map { (i: Int) -> UUID in
                store.createTab(url: "https://\(name.lowercased()).example/\(i)", in: sid, select: false, parent: f.id, index: i).id
            }
            return (f.id, tabs)
        }

        let arc = folder("Arc")
        store.moveItem(arc.id, to: today, index: 0)
        expect(store.item(arc.id) == nil, "with cards off a folder dropped into Today unpacks")
        expect(Array(store.children(of: today).map(\.id).prefix(3)) == arc.tabs + [loose.id], "and its tabs take its place")

        store.settings.folderCards = true
        let dia = folder("Dia")
        store.moveItem(dia.id, to: today, index: 0)
        expect(store.item(dia.id)?.parentID == today && store.item(dia.id)?.children == dia.tabs,
               "on cards a group dropped into Today stays a group, with its tabs")
        let inner = folder("Inner")
        store.moveItem(inner.id, to: dia.id, index: nil)
        expect(store.item(inner.id)?.parentID == dia.id && store.item(inner.id)?.children == inner.tabs,
               "and a group dropped into a group in Today stays a group inside it")

        store.settings.folderCards = false
        let off = folder("Off")
        store.moveItem(off.id, to: dia.id, index: nil)
        expect(store.item(off.id) == nil && Array(store.item(dia.id)?.children.prefix(2) ?? []) == off.tabs,
               "with cards off again a folder dropped into a group in Today unpacks there")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: a group sits inside a group, a box in a box, in Today as in Pinned. New Group in a group's
    /// menu puts an empty group named Group N at its top, open, the closed group around it opened so the name can be
    /// typed, and inside that one too, with no depth limit of its own; it draws its outermost group's color. A group let
    /// go on a group in Today goes in at its top, a group still, and so does a pinned folder. A Tidy Tabs group holds no
    /// group, gets no New Group and goes into no group. With cards off New Group makes nothing.
    @MainActor
    private static func aGroupSitsInsideAGroupInToday() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Box in a box", emoji: "🗃️").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Box in a box") }
        let today = space.todayContainerID
        let trip = store.createFolder(named: "Trip", in: today, index: 0).id
        let a = store.createTab(url: "https://a.example/box", in: sid, select: false, parent: trip, index: 0)
        let b = store.createTab(url: "https://b.example/box", in: sid, select: false)

        store.settings.folderCards = false
        expect(store.newGroupPlace(inside: trip) == nil && store.newGroup(inside: trip) == nil, "with cards off New Group makes nothing")
        expect(store.item(trip)?.children == [a.id], "and the group is as it was")

        store.settings.folderCards = true
        store.setExpanded(trip, false)
        guard let inner = store.newGroup(inside: trip), let made = store.item(inner) else {
            return expect(false, "on cards New Group makes a group inside a group in Today")
        }
        expect(store.item(trip)?.children == [inner, a.id] && store.item(trip)?.parentID == today,
               "at the top of the group, which stays in Today")
        expect(made.title == "Group 1" && made.children.isEmpty && !made.isLinkGroup && !made.isTabGroup, "named Group 1, empty, a plain group")
        expect(store.isExpanded(inner) && store.isExpanded(trip), "open, and the closed group around it opens, so the name can be typed")
        guard let deeper = store.newGroup(inside: inner) else { return expect(false, "a group inside a group takes one too") }
        expect(store.item(inner)?.children == [deeper] && store.item(deeper)?.title == "Group 2", "a third level, named Group 2")
        var levels = 0, around = deeper
        while levels < 10, let next = store.newGroup(inside: around) { around = next; levels += 1 }
        expect(levels == 10, "and ten more inside that: nesting sets no depth limit of its own")
        store.setGroupColor(.blue, for: trip)
        expect(GroupColor.drawn(around, cards: true, item: { store.item($0) }) == .blue, "the deepest draws its outermost group's color")

        let work = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let w = store.createTab(url: "https://w.example/box", in: sid, select: false, parent: work.id, index: 0)
        guard let pinnedInner = store.newGroup(inside: work.id) else { return expect(false, "a pinned group takes a group too") }
        expect(store.item(work.id)?.children == [pinnedInner, w.id] && store.isPinned(pinnedInner), "above the line too")

        let other = store.createFolder(named: "Other", in: today, index: 0).id
        store.moveItem(b.id, to: other, index: nil)
        store.dropIntoFolder([other], folder: trip)
        expect(store.item(trip)?.children.first == other && store.item(other)?.children == [b.id],
               "a group let go on a group in Today goes in at its top, a group still, with its tab")
        store.dropIntoFolder([work.id], folder: trip)
        expect(store.item(trip)?.children.first == work.id && store.item(work.id)?.children == [pinnedInner, w.id],
               "and a pinned folder let go there stays a folder, with what it holds")

        if let tidy = tidyGroup(in: store, space: "Box in a box, Tidy") {
            let tidyToday = store.space(tidy.sid)?.todayContainerID ?? UUID()
            let loose = store.createFolder(named: "Loose", in: tidyToday, index: nil).id
            store.moveItem(tidy.loose, to: loose, index: nil)
            store.dropIntoFolder([loose], folder: tidy.group)
            expect(store.item(loose)?.parentID == tidyToday && store.item(tidy.group)?.children == tidy.inside,
                   "a Tidy Tabs group holds no group: one let go on it stays where it was")
            expect(store.newGroupPlace(inside: tidy.group) == nil && store.newGroup(inside: tidy.group) == nil, "and it gets no New Group")
            store.dropIntoFolder([tidy.group], folder: loose)
            expect(store.item(tidy.group)?.parentID == tidyToday && store.item(loose)?.children == [tidy.loose],
                   "nor does it go into a group: it stays at the top of Today")
        } else { expect(false, "set up: Tidy makes the group Reading of two tabs") }
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: a ⌘-click group that gets a group inside it, by New Group or by a drag, is the person's
    /// from then on, as a renamed one is (LinkGroupFolder.taking). It stays when its tabs go, holding the group inside
    /// it, where a ⌘-click group would go at one row and leave that group in its place. With cards off New Folder Inside
    /// does the same (aCommandClickGroupThatGetsAFolderStays).
    @MainActor
    private static func aCommandClickGroupThatGetsAGroupStays() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        store.settings.groupCommandClickedLinks = true
        defer { store.settings.folderCards = false; store.settings.groupCommandClickedLinks = false }
        let sid = store.createSpace(title: "Links with a group", emoji: "🔗").id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Links with a group") }
        func click(from source: UUID, _ url: String) -> (group: UUID, tab: UUID)? {
            guard let slot = store.linkGroupSlot(for: source) else { return nil }
            return (slot.parent, store.createTab(url: url, in: sid, select: false, parent: slot.parent, index: slot.index, referrer: source).id)
        }

        let first = store.createTab(url: "https://first.example/links-group", in: sid, select: false)
        guard let made = click(from: first.id, "https://one.example/links-group") else { return expect(false, "set up: a ⌘-click group of two tabs") }
        guard let inner = store.newGroup(inside: made.group) else { return expect(false, "New Group makes a group inside a ⌘-click group") }
        expect(store.item(made.group)?.isLinkGroup == false && store.item(made.group)?.linkGroupSource == nil,
               "which is then the person's group")
        store.archiveTab(made.tab, reason: .manual)
        store.moveItem(first.id, to: today, index: 0)
        expect(store.item(made.group)?.children == [inner] && store.item(inner)?.parentID == made.group,
               "it stays when its tabs go, holding the group made inside it")

        let second = store.createTab(url: "https://second.example/links-group", in: sid, select: false)
        let loose = store.createTab(url: "https://loose.example/links-group", in: sid, select: false)
        guard let dragged = click(from: second.id, "https://two.example/links-group") else {
            return expect(false, "set up: a second ⌘-click group")
        }
        let other = store.createFolder(named: "Other", in: today, index: 0).id
        store.moveItem(loose.id, to: other, index: nil)
        store.dropIntoFolder([other], folder: dragged.group)
        expect(store.item(dragged.group)?.isLinkGroup == false, "a group let go on a ⌘-click group makes it the person's too")
        store.archiveTab(dragged.tab, reason: .manual)
        store.archiveTab(second.id, reason: .manual)
        expect(store.item(dragged.group)?.children == [other] && store.item(other)?.children == [loose.id],
               "and it stays when its tabs go, holding the group let go on it")

        store.settings.folderCards = false
        let third = store.createTab(url: "https://third.example/links-group", in: sid, select: false)
        guard let off = click(from: third.id, "https://three.example/links-group") else {
            return expect(false, "set up: a ⌘-click group with cards off")
        }
        _ = store.createFolder(named: "New Folder", in: off.group, index: 0)
        expect(store.item(off.group)?.isLinkGroup == false,
               "with cards off New Folder Inside makes it the person's too")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: the icon picked in the Change Icon… of a group in Today is saved on the group and reads back
    /// after a relaunch, and the group shows it in place of its first tab's logo; none picked again shows that logo. A
    /// tab, a Tidy Tabs group and a live folder take none. Moved to Pinned the group keeps the icon saved and shows it
    /// there too, as a group in Today does, and back in Today as well; with cards off a folder's glyph, the icon kept.
    @MainActor
    private static func aGroupKeepsTheIconPicked() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        guard let made = tidyGroup(in: store, space: "Group icons") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, tidy, inside, loose) = made
        guard let space = store.space(sid) else { return expect(false, "set up: the space Group icons") }
        let group = store.createFolder(named: "Trip", in: space.todayContainerID, index: nil).id
        store.moveItem(loose, to: group, index: nil)
        func shown(_ id: UUID) -> GroupIcon? {
            store.item(id).map { GroupIcon.shown($0, item: { store.item($0) }, cards: store.settings.folderCards) }
        }
        let logo = GroupIcon.tab(loose, key: store.item(loose)?.tab?.iconKey)
        expect(shown(group) == logo, "a group in Today shows its first tab's logo")

        store.setGroupIcon("custom-emoji-trip", for: group)
        expect(store.item(group)?.groupIconKey == "custom-emoji-trip", "the icon picked is saved on the group")
        expect(shown(group) == .picked("custom-emoji-trip"), "and shown in place of the logo")
        store.setGroupIcon("custom-emoji-tab", for: inside[0])
        expect(store.item(inside[0]).map { $0.groupIconKey == nil } == true, "a tab takes none")
        store.setGroupIcon("custom-emoji-tidy", for: tidy)
        expect(store.item(tidy).map { $0.groupIconKey == nil } == true && shown(tidy) == .folder,
               "a Tidy Tabs group takes none and keeps its glyph")
        if let live = store.createLiveFolder(.github, inSpace: sid) {
            store.setGroupIcon("custom-emoji-live", for: live.id)
            expect(store.item(live.id).map { $0.groupIconKey == nil } == true && shown(live.id) == .folder,
                   "a live folder takes none and keeps its glyph")
        } else {
            expect(false, "set up: a live folder")
        }
        // The extension that made it (EngineTabGroups) is saved beside the icon, for when that is taken away.
        store.setGroupMaker("claude", for: group)
        store.setGroupMaker("claude", for: inside[0])
        expect(store.item(inside[0]).map { $0.groupMaker == nil } == true, "no extension made a tab")
        store.saveAll()
        expect(AppComposition(clock: ManualScheduler()).store.item(group)?.groupIconKey == "custom-emoji-trip", "and reads back after a relaunch")
        expect(AppComposition(clock: ManualScheduler()).store.item(group)?.groupMaker == "claude", "and so does the extension that made it")

        store.moveItem(group, to: space.pinnedContainerID, index: 0)
        expect(store.item(group)?.groupIconKey == "custom-emoji-trip" && shown(group) == .picked("custom-emoji-trip"),
               "moved to Pinned it keeps the icon saved and shows it there too")
        store.moveItem(group, to: space.todayContainerID, index: 0)
        expect(store.item(group)?.parentID == space.todayContainerID && shown(group) == .picked("custom-emoji-trip"),
               "and back in Today, the icon")
        store.settings.folderCards = false
        expect(shown(group) == .folder && store.item(group)?.groupIconKey == "custom-emoji-trip", "with cards off a folder's glyph, the icon kept")
        store.settings.folderCards = true
        store.setGroupIcon(nil, for: group)
        expect(store.item(group).map { $0.groupIconKey == nil } == true && shown(group) == logo, "none picked shows the logo again")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: New Group with Tab puts a group named Group N in the tab's place, open, holding the tab, a
    /// plain group that stays with one tab through changes that take a ⌘-click group away. A pinned tab gets a pinned group,
    /// and a tab in a closed folder a group inside it, the folder opened so the name can be typed. With cards off, and on a
    /// favorite or a tab in a Tidy Tabs group, nothing is made. A ⌘-click group still goes at one tab on cards, unless it
    /// was renamed.
    @MainActor
    private static func newGroupWithTabStaysWithOneTab() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = false
        defer { store.settings.folderCards = false; store.settings.groupCommandClickedLinks = false }
        let sid = store.createSpace(title: "New groups", emoji: "🗂️").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space New groups") }
        let a = store.createTab(url: "https://a.example/new-group", in: sid, select: false)
        let b = store.createTab(url: "https://b.example/new-group", in: sid, select: false)
        let c = store.createTab(url: "https://c.example/new-group", in: sid, select: true)
        let before = store.children(of: space.todayContainerID).map(\.id)
        expect(store.newGroupPlace(with: b.id) == nil && store.newGroup(with: b.id) == nil, "with cards off New Group with Tab makes nothing")
        expect(store.children(of: space.todayContainerID).map(\.id) == before, "and Today is as it was")

        store.settings.folderCards = true
        guard let at = before.firstIndex(of: b.id), let group = store.newGroup(with: b.id), let made = store.item(group) else {
            return expect(false, "on cards New Group with Tab makes a group")
        }
        expect(store.children(of: space.todayContainerID).map(\.id)[at] == group, "the group is in the tab's place in Today")
        expect(made.title == "Group 1" && made.children == [b.id] && !made.isLinkGroup && !made.isTabGroup,
               "named Group 1, holding the tab, a plain group")
        expect(store.isExpanded(group), "and open")
        store.archiveTab(a.id, reason: .manual)
        store.moveItem(c.id, to: space.todayContainerID, index: 0)
        expect(store.item(group)?.children == [b.id], "it stays with one tab through later changes")
        expect(store.newGroup(with: c.id).flatMap { store.item($0)?.title } == "Group 2", "the next group is Group 2")

        let pinnedTab = store.createTab(url: "https://p.example/new-group", in: sid, pinned: true, select: false)
        guard let pinnedGroup = store.newGroup(with: pinnedTab.id) else { return expect(false, "a pinned tab gets a group") }
        expect(store.item(pinnedGroup)?.parentID == space.pinnedContainerID && store.item(pinnedTab.id)?.parentID == pinnedGroup,
               "a pinned tab's group is a pinned group, holding it")

        let folder = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let inFolder = store.createTab(url: "https://w.example/new-group", in: sid, select: false, parent: folder.id, index: 0)
        store.setExpanded(folder.id, false)
        guard let nested = store.newGroup(with: inFolder.id) else { return expect(false, "a tab in a folder gets a group") }
        expect(store.item(folder.id)?.children == [nested] && store.item(nested)?.children == [inFolder.id],
               "inside the folder, in the tab's place")
        expect(store.isExpanded(folder.id) && store.isExpanded(nested), "the closed folder opens, so the new group's name can be typed")

        let favorite = store.createTab(url: "https://f.example/new-group", in: sid, select: false)
        store.addToFavorites(favorite.id)
        expect(store.isFavorite(favorite.id) && store.newGroupPlace(with: favorite.id) == nil, "a favorite gets no group")
        if let tidy = tidyGroup(in: store, space: "New groups, Tidy") {
            expect(store.newGroupPlace(with: tidy.inside[0]) == nil, "nor does a tab in a Tidy Tabs group, which holds only tabs")
        } else { expect(false, "set up: Tidy makes the group Reading of two tabs") }

        // A ⌘-click group goes at one tab on cards, as with cards off, unless it was renamed.
        store.settings.groupCommandClickedLinks = true
        let source = store.createTab(url: "https://source.example/new-group", in: sid, select: false)
        func click(_ url: String) -> (group: UUID, tab: UUID)? {
            guard let slot = store.linkGroupSlot(for: source.id) else { return nil }
            return (slot.parent, store.createTab(url: url, in: sid, select: false, parent: slot.parent, index: slot.index, referrer: source.id).id)
        }
        guard let first = click("https://one.example/new-group") else { return expect(false, "a ⌘-click group forms on cards") }
        store.archiveTab(first.tab, reason: .manual)
        expect(store.item(first.group) == nil, "a ⌘-click group goes at one tab on cards")
        guard let second = click("https://two.example/new-group") else { return expect(false, "a second ⌘-click group forms") }
        store.rename(second.group, to: "Research")
        store.archiveTab(second.tab, reason: .manual)
        expect(store.item(second.group)?.children == [source.id], "renamed, it stays with one tab")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: Move to Group ▸ lists the space's groups, Pinned's then Today's, and moves the tab to the end
    /// of the group picked. A closed group keeps the open tab it took in sight.
    @MainActor
    private static func moveToGroupGoesToTheEnd() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Move to group", emoji: "📦").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Move to group") }
        let work = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let w = store.createTab(url: "https://w.example/move", in: sid, select: false, parent: work.id, index: 0)
        let a = store.createTab(url: "https://a.example/move", in: sid, select: false)
        let b = store.createTab(url: "https://b.example/move", in: sid, select: false)
        guard let group = store.newGroup(with: a.id) else { return expect(false, "set up: a group in Today") }
        expect(store.groupsToMoveTo(b.id) == [work.id, group], "Move to Group lists Pinned's groups, then Today's")
        store.moveTabToGroup(b.id, group: group)
        expect(store.item(group)?.children == [a.id, b.id], "the tab goes to the group's end")
        store.moveTabToGroup(b.id, group: work.id)
        expect(store.item(work.id)?.children == [w.id, b.id] && store.item(group)?.children == [a.id], "also into a pinned group")

        let open = store.createTab(url: "https://open.example/move", in: sid, select: true)
        store.setExpanded(group, false)
        store.moveTabToGroup(open.id, group: group)
        expect(store.item(group)?.children == [a.id, open.id] && !store.isExpanded(group), "into a closed group, which stays closed")
        expect(store.peekedTabs(in: group).map(\.id) == [open.id], "and keeps the open tab it took in sight")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: Close on a group below the line, as its ✕, and Delete on a pinned group archive every tab of
    /// the group and remove it (deleteFolder), a group inside it too.
    @MainActor
    private static func closeAndDeleteArchiveAGroupsTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Close groups", emoji: "🧹").id
        func archived(_ ids: [UUID]) -> Bool { ids.allSatisfy { id in store.item(id) == nil && store.archive.contains { $0.id == id } } }
        let loose = store.createTab(url: "https://loose.example/close", in: sid, select: false)
        let extra = store.createTab(url: "https://extra.example/close", in: sid, select: false)
        guard let group = store.newGroup(with: loose.id), let innerGroup = store.newGroup(with: extra.id) else {
            return expect(false, "set up: two groups below the line")
        }
        store.moveItem(innerGroup, to: group, index: nil)
        expect(store.item(innerGroup)?.parentID == group, "set up: a group inside the group below the line")
        store.deleteFolder(group)
        expect(store.item(group) == nil && store.item(innerGroup) == nil, "Close removes the group and the group inside it")
        expect(archived([loose.id, extra.id]), "and archives every tab in them")

        let pinnedTab = store.createTab(url: "https://pinned.example/close", in: sid, pinned: true, select: false)
        guard let pinnedGroup = store.newGroup(with: pinnedTab.id) else { return expect(false, "set up: a pinned group") }
        store.deleteFolder(pinnedGroup)
        expect(store.item(pinnedGroup) == nil && archived([pinnedTab.id]), "Delete on a pinned group archives its tab and removes it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: when Today's automatic archive takes every tab of a group, the group goes
    /// too, and a tab brought back from the Archive, from the Library or with ⇧⌘T, comes back at the top of Today in no
    /// group. A group that keeps a tab stays, and its archived tab goes back into it. With cards off the pass leaves the
    /// emptied group, as Cra does today.
    @MainActor
    private static func todaysArchiveTakesTheGroupsItEmpties() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let (enabled, threshold) = (store.settings.autoArchiveEnabled, store.settings.autoArchive)
        store.settings.autoArchiveEnabled = true
        store.settings.autoArchive = .twelveHours
        store.settings.folderCards = true
        defer {
            store.settings.autoArchiveEnabled = enabled
            store.settings.autoArchive = threshold
            store.settings.folderCards = false
        }
        let sid = store.createSpace(title: "Archive groups", emoji: "🗄️").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Archive groups") }
        let today = space.todayContainerID
        let shown = store.createTab(url: "https://shown.example/archive", in: sid, select: true)
        let tabs = ["d0", "d1", "k0", "k1"].map { store.createTab(url: "https://\($0).example/archive", in: sid, select: false).id }
        let (d0, d1, k0, k1) = (tabs[0], tabs[1], tabs[2], tabs[3])
        guard let done = store.newGroup(with: d0), let kept = store.newGroup(with: k0) else { return expect(false, "set up: two groups in Today") }
        store.moveTabToGroup(d1, group: done)
        store.moveTabToGroup(k1, group: kept)

        clock.advance(by: 13 * 3600)
        store.selectTab(k1)
        store.selectTab(shown.id)
        store.runAutoArchive()
        expect(store.item(d0) == nil && store.item(d1) == nil && store.item(k0) == nil, "the pass archives the idle tabs")
        expect(store.item(done) == nil, "it takes every tab of Done, and Done goes too")
        expect(store.item(kept)?.children == [k1], "Kept, with a tab looked at since, stays with that tab")

        store.restoreArchived(d0, select: false)
        expect(store.item(d0)?.parentID == today && store.children(of: today).first?.id == d0,
               "a tab of Done brought back from the Library comes back at the top of Today, in no group")
        store.restoreArchived(d1, select: false, inPlace: true)
        expect(store.item(d1)?.parentID == today && store.children(of: today).first?.id == d1, "and one brought back with ⇧⌘T too")
        store.restoreArchived(k0, select: false)
        expect(store.item(kept)?.children == [k0, k1], "a tab of Kept goes back into Kept, in its place")

        let e0 = store.createTab(url: "https://e0.example/archive", in: sid, select: false)
        guard let left = store.newGroup(with: e0.id) else { return expect(false, "set up: a group made on cards") }
        store.settings.folderCards = false
        clock.advance(by: 13 * 3600)
        store.selectTab(shown.id)
        store.runAutoArchive()
        expect(store.item(e0.id) == nil && store.item(left)?.children == [], "with cards off the pass leaves the emptied group, as Cra does today")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }


    /// Open folders on cards: Clear, Archive Tabs Below and Archive Tabs Above take a group whose every tab they
    /// archive, as the automatic archive does, since they too are there to clear Today. A tab brought back comes back
    /// at the top of Today in no group, and a group that keeps a tab stays whole. With cards off Clear leaves the
    /// emptied group.
    @MainActor
    private static func clearAndArchiveTabsBelowOrAboveTakeTheGroupsTheyEmpty() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Clear groups", emoji: "🧺").id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Clear groups") }
        // A group at `index` in Today holding a tab per name, made as a person makes one.
        func group(_ names: [String], at index: Int) -> (id: UUID, tabs: [UUID])? {
            let tabs = names.enumerated().map { i, name in
                store.createTab(url: "https://\(name).example/clear", in: sid, select: false, parent: today, index: index + i).id
            }
            guard let g = store.newGroup(with: tabs[0]) else { return nil }
            for t in tabs.dropFirst() { store.moveTabToGroup(t, group: g) }
            return (g, tabs)
        }
        let shown = store.createTab(url: "https://shown.example/clear", in: sid, parent: today, index: 0)
        guard let done = group(["d0", "d1"], at: 1), let kept = group(["k0", "k1"], at: 2) else {
            return expect(false, "set up: two groups in Today")
        }
        expect(store.children(of: today).map(\.id) == [shown.id, done.id, kept.id] && store.selectedTabID == shown.id,
               "set up: the tab on screen, then Done and Kept")

        let before = store.revision
        store.clearToday(sid, playing: [kept.tabs[1]])
        expect(store.item(done.id) == nil && done.tabs.allSatisfy { store.item($0) == nil }, "Clear archives every tab of Done, and Done goes too")
        expect(store.revision == before + 1, "and the tabs and Done go in one change to the sidebar (#614), was \(store.revision - before)")
        expect(store.item(kept.id)?.children == kept.tabs, "Kept, with a tab playing, stays whole")
        store.restoreArchived(done.tabs[0], select: false)
        expect(store.item(done.tabs[0])?.parentID == today && store.children(of: today).first?.id == done.tabs[0],
               "a tab of Done brought back from the Library comes back at the top of Today, in no group")

        store.archiveTabsBelow(shown.id)
        expect(store.item(kept.id) == nil && kept.tabs.allSatisfy { store.item($0) == nil },
               "Archive Tabs Below archives every tab of Kept, and Kept goes too")
        expect(store.children(of: today).map(\.id) == [done.tabs[0], shown.id], "and the rows above it stay")

        guard let above = group(["a0"], at: 0) else { return expect(false, "set up: a group at the top of Today") }
        store.archiveTabsAbove(done.tabs[0])
        expect(store.item(above.id) == nil && store.children(of: today).map(\.id) == [done.tabs[0], shown.id],
               "Archive Tabs Above archives the group over the tab, and the group goes too")

        guard let left = group(["e0"], at: 0) else { return expect(false, "set up: a group made on cards") }
        store.settings.folderCards = false
        store.clearToday(sid, playing: [])
        expect(store.item(left.tabs[0]) == nil && store.item(left.id)?.children == [],
               "with cards off Clear leaves the emptied group, as Cra does today")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }


    /// Open folders on cards: ⌘W on the last tab of a group in Today takes the group too, and the group around it that then
    /// holds nothing, as in Dia. A group with another tab stays, a tab closed by its ✕ leaves its group, a pinned group
    /// goes only by Delete, and with cards off ⌘W leaves the emptied group, as Cra does today.
    @MainActor
    private static func commandWOnAGroupsLastTabTakesTheGroup() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Command W groups", emoji: "⌘").id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Command W groups") }
        let t0 = store.createTab(url: "https://t0.example/cmdw", in: sid, select: false)
        let t1 = store.createTab(url: "https://t1.example/cmdw", in: sid, select: false)
        guard let inner = store.newGroup(with: t0.id), let outer = store.newGroup(with: t1.id) else {
            return expect(false, "set up: two groups in Today")
        }
        store.moveItem(inner, to: outer, index: 0)
        expect(store.item(outer)?.children == [inner, t1.id], "set up: Inner inside Outer, beside a tab")
        store.archiveTabClosedWithCommandW(t1.id)
        expect(store.item(outer)?.children == [inner], "⌘W on a tab beside a group leaves the group around it")
        store.archiveTabClosedWithCommandW(t0.id)
        expect(store.item(inner) == nil && store.item(outer) == nil, "⌘W on the last tab takes its group and the one around it")
        expect(store.archive.contains { $0.id == t0.id }, "and archives the tab")

        let x0 = store.createTab(url: "https://x0.example/cmdw", in: sid, select: false)
        guard let byX = store.newGroup(with: x0.id) else { return expect(false, "set up: a group for the ✕") }
        store.archiveTab(x0.id, reason: .manual)
        expect(store.item(byX)?.children == [], "a tab closed by its ✕ leaves its group")

        let p0 = store.createTab(url: "https://p0.example/cmdw", in: sid, pinned: true, select: false)
        guard let pinnedGroup = store.newGroup(with: p0.id) else { return expect(false, "set up: a pinned group") }
        store.archiveTabClosedWithCommandW(p0.id)
        expect(store.item(pinnedGroup)?.children == [], "a pinned group goes only by Delete")

        let o0 = store.createTab(url: "https://o0.example/cmdw", in: sid, select: false)
        guard let off = store.newGroup(with: o0.id) else { return expect(false, "set up: a group made on cards") }
        store.settings.folderCards = false
        store.archiveTabClosedWithCommandW(o0.id)
        expect(store.item(off)?.parentID == today && store.item(off)?.children == [], "with cards off ⌘W leaves the emptied group")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: Close on a group below the line, as its ✕, and ⌘W on a group's last tab write a header ✕'s
    /// record (#1207), so one ⇧⌘T brings back the whole group in its place with its tabs and the group inside it, as in
    /// Dia, and not the folder first and then one tab per press. Delete on a pinned group keeps Delete Folder's record, as
    /// Arc 1.176.1 does: the first ⇧⌘T brings back the folder alone (TabGroupEdits.closesWhole).
    @MainActor
    private static func closeAndCommandWOnCardsReopenTheGroupWhole() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.clearArchive()
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Reopen whole groups", emoji: "🧳", focus: true).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Reopen whole groups") }
        func list(_ container: UUID) -> [UUID] { store.children(of: container).map(\.id) }
        func tab(_ name: String, pinned: Bool = false) -> UUID {
            store.createTab(url: "https://\(name).example/whole", in: sid, pinned: pinned, select: false).id
        }
        store.selectTab(tab("shown"))

        let hotel = tab("hotel"), museum = tab("museum")
        guard let trip = store.newGroup(with: hotel), let museums = store.newGroup(with: museum) else {
            return expect(false, "set up: Trip and Museums below the line")
        }
        store.moveItem(museums, to: trip, index: nil)
        let rows = list(today)
        guard store.item(trip)?.children == [hotel, museums] else { return expect(false, "set up: Trip holds hotel and Museums") }
        expect(store.groupToClose(with: hotel) == trip && store.groupToClose(with: museum) == museums,
               "Close Group takes the innermost group around the open tab")
        store.deleteFolder(trip, closing: TabGroupEdits.closesWhole(belowLine: true, cards: true))
        expect(store.item(trip) == nil && store.item(museums) == nil, "set up: Close removes Trip and Museums")
        store.reopenLastClosed()
        expect(store.item(trip)?.children == [hotel, museums] && store.item(museums)?.children == [museum] && list(today) == rows,
               "one ⇧⌘T after Close brings back Trip in its place, with hotel and Museums with museum")
        expect(!store.archive.contains { [hotel, museum].contains($0.id) }, "and takes both tabs out of the Archive")

        let other = tab("other"), solo = tab("solo")
        guard let wrap = store.newGroup(with: other), let alone = store.newGroup(with: solo) else {
            return expect(false, "set up: Wrap and Alone below the line")
        }
        store.moveItem(alone, to: wrap, index: nil)
        store.archiveTabClosedWithCommandW(other)
        let rows2 = list(today)
        guard store.item(wrap)?.children == [alone] else { return expect(false, "set up: Wrap holds only Alone with solo") }
        store.archiveTabClosedWithCommandW(solo)
        expect(store.item(wrap) == nil && store.item(alone) == nil, "set up: ⌘W on solo takes Alone and Wrap")
        store.reopenLastClosed()
        expect(store.item(wrap)?.children == [alone] && store.item(alone)?.children == [solo] && list(today) == rows2,
               "one ⇧⌘T after ⌘W brings back Wrap in its place, with Alone and solo")

        let pinnedTab = tab("pinned", pinned: true)
        guard let pinnedGroup = store.newGroup(with: pinnedTab) else { return expect(false, "set up: a pinned group") }
        store.deleteFolder(pinnedGroup, closing: TabGroupEdits.closesWhole(belowLine: false, cards: true))
        store.reopenLastClosed()
        expect(store.item(pinnedGroup)?.children == [] && store.archive.contains { $0.id == pinnedTab },
               "after Delete on a pinned group the first ⇧⌘T brings back the folder alone, as after Delete Folder")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: a name from Max ▸ Tidy Group Names is not a rename. The ⌘-click group it names stays a
    /// ⌘-click group, so ⌘W on its second tab takes it away and leaves the first in its place, as for Group N; a name the
    /// person types makes it theirs, and it stays with one tab (SidebarStore.nameLinkGroup, rename,
    /// LinkGroupFolder.dissolves).
    @MainActor
    private static func aNameFromTidyGroupNamesIsNoRename() {
        let store = AppComposition(clock: ManualScheduler()).store
        let links = store.settings.groupCommandClickedLinks
        store.settings.groupCommandClickedLinks = true
        store.settings.folderCards = true
        defer { store.settings.groupCommandClickedLinks = links; store.settings.folderCards = false }
        let sid = store.createSpace(title: "Tidy group names", emoji: "🏷️", focus: true).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space Tidy group names") }
        func tab(_ name: String) -> UUID {
            store.createTab(url: "https://\(name).example/tidy-name", in: sid, select: false, parent: today, index: 0).id
        }
        func click(from tab: UUID, _ name: String) -> UUID? {
            guard let slot = store.linkGroupSlot(for: tab) else { return nil }
            return store.createTab(url: "https://\(name).example/tidy-name", in: sid, select: false, parent: slot.parent,
                                   index: slot.index, referrer: tab).id
        }

        let source = tab("source")
        guard let link = click(from: source, "link"), let group = store.item(source)?.parentID,
              store.item(group)?.isLinkGroup == true else { return expect(false, "set up: a ⌘-click group of source and link") }
        store.nameLinkGroup(group, to: "Lisbon Trip")
        expect(store.item(group)?.title == "Lisbon Trip" && store.item(group)?.isLinkGroup == true,
               "Tidy Group Names names the group, and it stays a ⌘-click group")
        store.archiveTabClosedWithCommandW(link)
        expect(store.item(group) == nil && store.item(source)?.parentID == today,
               "at one tab it goes, as Group N does, and source takes its place")

        let other = tab("other")
        guard let second = click(from: other, "second"), let kept = store.item(other)?.parentID,
              store.item(kept)?.isLinkGroup == true else { return expect(false, "set up: a ⌘-click group of other and second") }
        store.rename(kept, to: "Reading")
        store.archiveTabClosedWithCommandW(second)
        expect(store.item(kept)?.children == [other], "a name the person types makes it theirs, and it stays with one tab")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: New Group with N Tabs on tabs picked with ⌘/⇧-click puts a group named Group N in the place of
    /// the first pick in Today, open, holding the picks in sidebar order, a pinned pick too; with every pick pinned the
    /// group stands in Pinned, in the first pick's place. With cards off it makes nothing, and the row is Arc's New
    /// Folder, which puts a folder at the top of Pinned, as on main.
    @MainActor
    private static func pickedTabsBecomeAGroupOnCards() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Picked groups", emoji: "🧺").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Picked groups") }
        let pinned = space.pinnedContainerID, today = space.todayContainerID
        for n in 0..<2 { store.createTab(url: "https://p\(n).example/picked", in: sid, pinned: true, select: false) }
        for n in 0..<4 { store.createTab(url: "https://t\(n).example/picked", in: sid, select: false) }
        let p = store.children(of: pinned).map(\.id), t = store.children(of: today).map(\.id)
        guard p.count == 2, t.count == 4 else { return expect(false, "set up: two pinned tabs and four Today tabs") }

        guard let first = store.newGroup(with: [t[1], t[2]]), let made = store.item(first) else {
            return expect(false, "on cards New Group with N Tabs makes a group")
        }
        expect(store.children(of: today).map(\.id) == [t[0], first, t[3]], "the group stands in Today in the first pick's place")
        expect(made.title == "Group 1" && made.children == [t[1], t[2]] && !made.isLinkGroup && !made.isTabGroup,
               "named Group 1, holding the picks in their order, a plain group")
        expect(store.isExpanded(first), "and open")

        guard let mixed = store.newGroup(with: [p[1], t[0]]) else { return expect(false, "a pinned pick and a Today pick make a group") }
        expect(store.children(of: today).first?.id == mixed && store.item(mixed)?.children == [p[1], t[0]],
               "with a Today pick among the picks the group stands in Today, in that pick's place, the pinned pick in it")
        expect(store.children(of: pinned).map(\.id) == [p[0]] && store.item(mixed)?.title == "Group 2", "Pinned keeps the rest; Group 2")

        store.createTab(url: "https://p2.example/picked", in: sid, pinned: true, select: false)
        let pinnedPicks = store.children(of: pinned).map(\.id)
        guard pinnedPicks.count == 2, let inPinned = store.newGroup(with: pinnedPicks) else {
            return expect(false, "every pick pinned makes a group")
        }
        expect(store.children(of: pinned).map(\.id) == [inPinned] && store.item(inPinned)?.children == pinnedPicks,
               "with every pick pinned the group stands in Pinned, in the first pick's place, holding the picks")

        store.settings.folderCards = false
        let x = store.createTab(url: "https://x.example/picked", in: sid, select: false).id
        let y = store.createTab(url: "https://y.example/picked", in: sid, select: false).id
        expect(store.newGroupPlace(with: [x, y]) == nil && store.newGroup(with: [x, y]) == nil, "with cards off it makes nothing")
        let folder = store.createFolder(with: [x, y])
        expect(store.children(of: pinned).first?.id == folder.id && store.item(folder.id)?.title == "New Folder"
               && store.item(folder.id)?.children == [x, y], "and Arc's New Folder puts a folder at the top of Pinned, as on main")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1649
    /// Arc's New Folder (Tabs menu, command bar, + menu, a space's menu) puts an empty folder named New Folder at the end of
    /// the space's Pinned, below its pinned tabs and folders, open, as Arc 1.177.0 does; it was put first. A collapsed
    /// Pinned opens for it, an empty Pinned gets it as its one row, and the next one goes below it. Only that space's
    /// Pinned changes. With "New folders at the top" on, it goes first.
    @MainActor
    private static func newFolderGoesToTheEndOfPinned() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "New folders", emoji: "📁").id
        let other = store.createSpace(title: "Elsewhere", emoji: "🌿").id
        guard let space = store.space(sid), let elsewhere = store.space(other) else { return expect(false, "set up: two spaces") }
        let pinned = space.pinnedContainerID
        guard let first = store.newFolder(inSpace: sid) else { return expect(false, "New Folder makes a folder") }
        expect(store.children(of: pinned).map(\.id) == [first.id], "an empty Pinned gets it as its one row")

        let a = store.createTab(url: "https://a.example/new-folder", in: sid, select: false).id
        let b = store.createTab(url: "https://b.example/new-folder", in: sid, select: false).id
        store.moveItem(a, to: pinned, index: nil)
        store.moveItem(b, to: pinned, index: nil)
        store.togglePinnedCollapsed(sid)
        expect(store.isPinnedCollapsed(sid), "set up: Pinned collapsed")
        guard let second = store.newFolder(inSpace: sid), let made = store.item(second.id) else {
            return expect(false, "a second New Folder makes a folder")
        }
        expect(store.children(of: pinned).map(\.id) == [first.id, a, b, second.id], "at the end of Pinned, below what is there")
        expect(made.title == "New Folder" && made.children.isEmpty && store.isExpanded(second.id), "named New Folder, empty, open")
        expect(!store.isPinnedCollapsed(sid), "a collapsed Pinned opens, so its row and name field show")
        expect(store.children(of: elsewhere.pinnedContainerID).isEmpty, "another space's Pinned gets nothing")

        // "New folders at the top" (Cra's own): the next one goes first instead.
        let atTop = store.settings.newFoldersAtTop
        store.settings.newFoldersAtTop = true
        defer { store.settings.newFoldersAtTop = atTop }
        guard let third = store.newFolder(inSpace: sid) else { return expect(false, "New Folder with the setting on makes a folder") }
        expect(store.children(of: pinned).map(\.id) == [third.id, first.id, a, b, second.id], "with New folders at the top, first in Pinned")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: New Folder in the + menu, the Tabs menu, a space's menu and the command bar is New Group, an empty
    /// group named Group N at the top of Today, open; none in an incognito space. With cards off it makes nothing, and
    /// New Folder puts a folder at the end of Pinned.
    @MainActor
    private static func newFolderMakesAnEmptyGroupInTodayOnCards() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "New groups", emoji: "🆕").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space New groups") }
        let today = space.todayContainerID
        let a = store.createTab(url: "https://a.example/new-group", in: sid, select: false).id
        guard let first = store.newGroup(inSpace: sid), let made = store.item(first) else {
            return expect(false, "on cards New Group makes a group")
        }
        expect(store.children(of: today).map(\.id) == [first, a], "at the top of Today")
        expect(made.title == "Group 1" && made.children.isEmpty && !made.isLinkGroup && !made.isTabGroup && store.isExpanded(first),
               "named Group 1, empty, a plain group, open")
        expect(store.newGroup(inSpace: sid).flatMap { store.item($0)?.title } == "Group 2", "the next one is Group 2, above it")
        expect(store.children(of: space.pinnedContainerID).isEmpty, "Pinned gets nothing")

        if let isid = store.addIncognitoWindow(frame: nil).focusedSpaceID {
            expect(store.newGroupPlace(inSpace: isid) == nil && store.newGroup(inSpace: isid) == nil, "none in an incognito space")
        } else {
            expect(false, "set up: an incognito window")
        }

        store.settings.folderCards = false
        expect(store.newGroupPlace(inSpace: sid) == nil && store.newGroup(inSpace: sid) == nil, "with cards off it makes nothing")
        let folder = store.newFolder(inSpace: sid)
        expect(folder != nil && store.children(of: space.pinnedContainerID).last?.id == folder?.id,
               "and New Folder puts a folder at the end of Pinned, as Arc does (newFolderGoesToTheEndOfPinned)")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: ⌘Z right after New Group with N Tabs or New Group with Tab removes the group and puts each tab
    /// back in its place and its list, a pinned tab in Pinned with the page it is pinned to, a split's pane back in its
    /// split, and a closed group around the new one closed again; a collapsed Pinned that the group opened collapses again.
    /// Not once Today got a tab since, nor after a tab closed since; a Peek closed since comes back first, and the group
    /// after it. With cards off nothing is taken back, as before.
    @MainActor
    private static func commandZTakesBackANewGroup() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        let sid = store.createSpace(title: "Undo new groups", emoji: "↩️").id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Undo new groups") }
        let pinned = space.pinnedContainerID, today = space.todayContainerID
        // Each list of the space with what it holds, nested, and what each tab is pinned to: what ⌘Z puts back.
        func shape(_ id: UUID) -> String {
            guard let it = store.item(id) else { return "?" }
            if let t = it.tab { return t.savedURL }
            return (it.isSplit ? "split" : it.title ?? "-") + "{" + it.children.map(shape).joined(separator: ",") + "}"
        }
        func sidebar() -> String { shape(pinned) + " " + shape(today) }
        for n in 0..<2 { store.createTab(url: "https://p\(n).example/undo-group", in: sid, pinned: true, select: false) }
        for n in 0..<4 { store.createTab(url: "https://t\(n).example/undo-group", in: sid, select: false) }
        let p = store.children(of: pinned).map(\.id), t = store.children(of: today).map(\.id)
        guard p.count == 2, t.count == 4 else { return expect(false, "set up: two pinned tabs and four Today tabs") }
        let trip = store.createFolder(named: "Trip", in: today, index: 4).id
        let hotel = store.createTab(url: "https://hotel.example/undo-group", in: sid, select: false, parent: trip, index: 0).id
        store.setExpanded(trip, false)
        let was = sidebar()

        guard let group = store.newGroup(with: [p[1], t[1], t[3]]) else { return expect(false, "set up: New Group with 3 Tabs") }
        store.rename(group, to: "Reading")
        store.updateTab(p[1], url: "https://p1.example/next")
        expect(store.groupToUndo == group && store.undoNewGroup(), "⌘Z right after New Group with N Tabs takes the group back")
        expect(store.item(group) == nil && sidebar() == was, "every tab back in its place and list, p1 pinned to its page: \(sidebar())")
        expect(store.item(p[1])?.tab?.url == "https://p1.example/next", "p1 stays on the page it went on to")
        expect(!store.undoNewGroup(), "a second ⌘Z takes nothing more back")

        guard let inTrip = store.newGroup(with: hotel) else { return expect(false, "set up: New Group with Tab in the closed Trip") }
        expect(store.isExpanded(trip) && store.item(trip)?.children == [inTrip], "set up: Trip opens around the new group")
        expect(store.undoNewGroup() && sidebar() == was && !store.isExpanded(trip), "⌘Z after New Group with Tab: hotel back in Trip, closed again")

        guard let split = store.createSplit(with: [t[0], t[2]]) else { return expect(false, "set up: a split of t0 and t2") }
        let withSplit = sidebar()
        guard store.newGroup(with: [t[0], t[1]]) != nil else { return expect(false, "set up: New Group on a split's pane and t1") }
        expect(store.item(split.id) == nil, "set up: the split goes with its pane")
        expect(store.undoNewGroup() && sidebar() == withSplit && store.item(split.id)?.children.count == 2, "⌘Z: the split back with both panes")

        store.togglePinnedCollapsed(sid)
        guard store.newGroup(with: p) != nil else { return expect(false, "set up: every pick pinned") }
        expect(!store.isPinnedCollapsed(sid), "set up: Pinned opens for the group's name")
        expect(store.undoNewGroup() && sidebar() == withSplit && store.isPinnedCollapsed(sid), "⌘Z: the pinned tabs back, Pinned collapsed again")
        store.togglePinnedCollapsed(sid)

        guard let stays = store.newGroup(with: [t[1]]) else { return expect(false, "set up: New Group with Tab on t1") }
        store.createTab(url: "https://new.example/undo-group", in: sid, select: false)
        expect(!store.undoNewGroup() && store.item(stays)?.children == [t[1]], "a tab opened in Today since: the group stays")

        guard let closedSince = store.newGroup(with: [t[3]]) else { return expect(false, "set up: New Group with Tab on t3") }
        store.archiveTab(hotel, reason: .manual)
        expect(!store.undoNewGroup() && store.item(closedSince) != nil, "a tab closed since: ⌘Z brings that tab back first, and the group stays")

        guard let peeked = store.newGroup(with: [t[0]]) else { return expect(false, "set up: New Group with Tab on t0") }
        clock.advance(by: 1)
        let peek = ReopenClosedTab.ClosedPeek(url: "https://peek.example", tabID: nil, closedAt: clock.now)
        expect(!store.undoNewGroup(peek: peek) && store.item(peeked) != nil, "a Peek closed since comes back first")
        expect(store.undoNewGroup() && store.item(peeked) == nil, "and the group goes on the next ⌘Z")

        guard let cardsOff = store.newGroup(with: [t[0]]) else { return expect(false, "set up: New Group with Tab on t0 again") }
        store.settings.folderCards = false
        expect(!store.undoNewGroup() && store.item(cardsOff) != nil, "with cards off ⌘Z takes no group back")
        expect(store.newGroup(with: [t[2]]) == nil, "and no group is made, as before")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: Separate Tabs in a group's menu leaves what the group holds loose in the group's place, in
    /// its order, a group inside it too, and removes the group with its open or closed state and the tab it kept in sight
    /// closed. Below the line, above it, and on a Tidy Tabs group, as Remove header does.
    @MainActor
    private static func separateTabsLeaveTheTabsInTheGroupsPlace() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false }
        guard let made = tidyGroup(in: store, space: "Separate groups") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, tidy, inside, loose) = made
        guard let space = store.space(sid) else { return expect(false, "set up: the space Separate groups") }
        let today = space.todayContainerID
        let b = store.createTab(url: "https://b.example/separate", in: sid, select: false)
        let c = store.createTab(url: "https://c.example/separate", in: sid, select: false)
        guard let group = store.newGroup(with: loose) else { return expect(false, "set up: a group below the line") }
        store.moveTabToGroup(b.id, group: group)
        store.moveTabToGroup(c.id, group: group)
        guard let inner = store.newGroup(with: c.id) else { return expect(false, "set up: a group inside the group") }
        expect(store.item(group)?.children == [loose, b.id, inner], "set up: the group holds two tabs and a group")
        store.selectTab(loose)
        store.setExpanded(group, false)
        expect(store.peekedTabs(in: group).map(\.id) == [loose], "set up: closed around the open tab, it keeps it in sight")

        var expected = store.children(of: today).map(\.id)
        guard let at = expected.firstIndex(of: group) else { return expect(false, "set up: the group is in Today") }
        expected.replaceSubrange(at...at, with: [loose, b.id, inner])
        store.separateTabs(group)
        expect(store.item(group) == nil, "Separate Tabs removes the group")
        expect(store.children(of: today).map(\.id) == expected, "and leaves what it held loose in its place, in its order")
        expect([loose, b.id, inner].allSatisfy { store.item($0)?.parentID == today }, "each in Today now")
        expect(store.item(inner)?.children == [c.id] && store.item(inner)?.isFolder == true, "the group inside it stays a group")
        expect(!store.prefs.expandedFolders.contains(group) && store.prefs.peekedFolders[group] == nil,
               "the group's open or closed state and its peek go with it")
        expect(store.shownTabs(under: today).contains(loose), "the open tab it kept in sight is listed loose")

        let p0 = store.createTab(url: "https://p0.example/separate", in: sid, pinned: true, select: false)
        let p1 = store.createTab(url: "https://p1.example/separate", in: sid, pinned: true, select: false)
        guard let pinnedGroup = store.newGroup(with: p0.id) else { return expect(false, "set up: a pinned group") }
        store.moveTabToGroup(p1.id, group: pinnedGroup)
        var pinnedRows = store.children(of: space.pinnedContainerID).map(\.id)
        guard let pinnedAt = pinnedRows.firstIndex(of: pinnedGroup) else { return expect(false, "set up: the group is pinned") }
        pinnedRows.replaceSubrange(pinnedAt...pinnedAt, with: [p0.id, p1.id])
        store.separateTabs(pinnedGroup)
        expect(store.item(pinnedGroup) == nil && store.children(of: space.pinnedContainerID).map(\.id) == pinnedRows,
               "a pinned group's tabs stay pinned, loose in its place")

        var tidyRows = store.children(of: today).map(\.id)
        guard let tidyAt = tidyRows.firstIndex(of: tidy) else { return expect(false, "set up: the Tidy Tabs group is in Today") }
        tidyRows.replaceSubrange(tidyAt...tidyAt, with: inside)
        store.separateTabs(tidy)
        expect(store.item(tidy) == nil && store.children(of: today).map(\.id) == tidyRows,
               "a Tidy Tabs group's tabs stay loose in its place, as Remove header leaves them")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Open folders on cards: Pin moves a group to the top of Pinned with its tabs, each tab's page its pinned page, a
    /// ⌘-click group a plain group that stays at one tab, and a Tidy Tabs group a pinned folder; Unpin moves a pinned group
    /// to the top of Today, a group still. With cards off neither does anything.
    @MainActor
    private static func pinAndUnpinMoveAGroupAcrossTheLine() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false; store.settings.groupCommandClickedLinks = false }
        guard let made = tidyGroup(in: store, space: "Pin groups") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, tidy, inside, loose) = made
        guard let space = store.space(sid) else { return expect(false, "set up: the space Pin groups") }
        let (today, pinned) = (space.todayContainerID, space.pinnedContainerID)
        store.createTab(url: "https://first.example/pin", in: sid, pinned: true, select: false)
        let b = store.createTab(url: "https://b.example/pin", in: sid, select: false)
        store.updateTab(b.id, title: "Bee")
        guard let group = store.newGroup(with: loose) else { return expect(false, "set up: a group below the line") }
        store.moveTabToGroup(b.id, group: group)
        expect(store.item(b.id)?.tab?.homeTitle == nil, "set up: a Today tab has no pinned page's title")

        store.settings.folderCards = false
        expect(store.pinGroup(group) == nil && store.item(group)?.parentID == today, "with cards off Pin does nothing")
        store.settings.folderCards = true
        expect(store.pinGroup(group) == group, "Pin pins the group")
        expect(store.children(of: pinned).first?.id == group && store.item(group)?.children == [loose, b.id],
               "at the top of Pinned, with its tabs")
        expect(store.isPinned(loose) && store.isPinned(b.id), "its tabs are pinned")
        expect(store.item(b.id)?.tab.map { $0.savedURL == $0.url && $0.homeTitle == "Bee" } == true,
               "each tab's page is its pinned page, as when a tab is pinned on its own")
        expect(store.pinGroup(group) == nil, "Pin on a pinned group does nothing")

        store.settings.folderCards = false
        store.unpinGroup(group)
        expect(store.item(group)?.parentID == pinned, "with cards off Unpin does nothing, which would unpack the group")
        store.settings.folderCards = true
        store.unpinGroup(group)
        expect(store.children(of: today).first?.id == group && store.item(group)?.children == [loose, b.id],
               "Unpin moves the group to the top of Today, a group with its tabs")
        expect(!store.isPinned(loose) && !store.isPinned(b.id), "its tabs are Today's")

        // A ⌘-click group goes at one tab; pinned, it is the person's and stays.
        store.settings.groupCommandClickedLinks = true
        let source = store.createTab(url: "https://source.example/pin", in: sid, select: false)
        guard let slot = store.linkGroupSlot(for: source.id) else { return expect(false, "set up: a ⌘-click group forms") }
        let link = store.createTab(url: "https://link.example/pin", in: sid, select: false, parent: slot.parent, index: slot.index,
                                   referrer: source.id)
        expect(store.item(slot.parent)?.isLinkGroup == true, "set up: a ⌘-click group of two tabs")
        store.pinGroup(slot.parent)
        expect(store.children(of: pinned).first?.id == slot.parent && store.item(slot.parent)?.isLinkGroup == false,
               "a pinned ⌘-click group is a plain group at the top of Pinned")
        store.archiveTab(link.id, reason: .manual)
        expect(store.item(slot.parent)?.children == [source.id], "and stays with one tab")

        // Arc's Create Folder: a pinned folder named as the Tidy Tabs group, holding its tabs, and the group goes.
        guard let folder = store.pinGroup(tidy) else { return expect(false, "Pin on a Tidy Tabs group makes a folder") }
        expect(store.item(tidy) == nil, "the Tidy Tabs group goes")
        expect(store.children(of: pinned).first?.id == folder && store.item(folder)?.title == "Reading" && store.item(folder)?.isTabGroup == false,
               "a pinned folder of its name leads Pinned")
        expect(store.item(folder)?.children == inside && inside.allSatisfy { store.isPinned($0) }, "holding its tabs, pinned")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1288
    /// Open folders on cards: Duplicate in a group's menu puts a copy of the group right below it, holding a copy of each
    /// tab and group in it, in order, each group open or closed as its original, and leaves the group as it was. The icon
    /// picked for the group goes with the copy as a picture of its own. A ⌘-click group's copy stays with one tab, and a
    /// Tidy Tabs group's copy is a plain group.
    @MainActor
    private static func duplicateCopiesAGroupBelowIt() {
        let store = AppComposition(clock: ManualScheduler()).store
        store.settings.folderCards = true
        defer { store.settings.folderCards = false; store.settings.groupCommandClickedLinks = false }
        guard let made = tidyGroup(in: store, space: "Duplicate groups") else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        let (sid, tidy, inside, loose) = made
        guard let space = store.space(sid) else { return expect(false, "set up: the space Duplicate groups") }
        let today = space.todayContainerID
        let b = store.createTab(url: "https://b.example/duplicate", in: sid, select: false)
        let c = store.createTab(url: "https://c.example/duplicate", in: sid, select: false)
        guard let group = store.newGroup(with: loose) else { return expect(false, "set up: a group below the line") }
        store.moveTabToGroup(b.id, group: group)
        store.moveTabToGroup(c.id, group: group)
        guard let inner = store.newGroup(with: c.id) else { return expect(false, "set up: a group inside the group") }
        store.rename(b.id, to: "Bee")
        store.setExpanded(inner, false)
        store.setGroupIcon("custom-emoji-trip", for: group)
        let original = store.item(group)?.children

        var pictures: [String: String] = [:]
        guard let copy = store.duplicateGroup(group, copyIcon: { pictures[$1] = $0 }), let copied = store.item(copy)?.children else {
            return expect(false, "Duplicate makes a copy of the group")
        }
        expect(store.item(copy)?.groupIconKey.map { $0 != "custom-emoji-trip" && pictures == [$0: "custom-emoji-trip"] } == true,
               "the copy's picked icon is a picture of its own, copied from the group's, so a later pick on one keeps the other's")
        let rows = store.children(of: today).map(\.id)
        expect(rows.firstIndex(of: copy).map { $0 > 0 && rows[$0 - 1] == group } == true, "right below the group")
        expect(store.item(copy)?.title == store.item(group)?.title && store.item(group)?.children == original,
               "named as the group, which stays as it was")
        expect(copied.count == 3 && Set(copied).isDisjoint(with: [loose, b.id, inner]), "holding three new rows")
        let url = { (id: UUID) in store.item(id)?.tab?.url }
        expect(url(copied[0]) == url(loose) && url(copied[1]) == url(b.id) && store.item(copied[1])?.title == "Bee",
               "a copy of each tab, in order, with its name")
        let innerCopy = store.item(copied[2])
        expect(innerCopy?.isFolder == true && innerCopy?.children.count == 1 && innerCopy?.children.first.flatMap(url) == url(c.id),
               "and a copy of the group inside, with a copy of its tab")
        expect(store.isExpanded(copy) && !store.isExpanded(copied[2]), "each group open or closed as its original")
        expect(store.item(copied[0])?.isUnread == false && store.item(copied[0])?.tab?.timeLastActiveAt == nil,
               "the copies are read and never visited, as Duplicate leaves a tab")

        // A ⌘-click group's copy is the person's group: it stays with one tab.
        store.settings.groupCommandClickedLinks = true
        let source = store.createTab(url: "https://source.example/duplicate", in: sid, select: false)
        guard let slot = store.linkGroupSlot(for: source.id) else { return expect(false, "set up: a ⌘-click group forms") }
        store.createTab(url: "https://link.example/duplicate", in: sid, select: false, parent: slot.parent, index: slot.index, referrer: source.id)
        guard let linkCopy = store.duplicateGroup(slot.parent), let linkTabs = store.item(linkCopy)?.children, linkTabs.count == 2 else {
            return expect(false, "Duplicate copies a ⌘-click group of two tabs")
        }
        expect(store.item(linkCopy)?.isLinkGroup == false, "the copy is no ⌘-click group")
        store.archiveTab(linkTabs[1], reason: .manual)
        expect(store.item(linkCopy)?.children == [linkTabs[0]], "and stays with one tab")

        guard let tidyCopy = store.duplicateGroup(tidy) else { return expect(false, "Duplicate copies a Tidy Tabs group") }
        let tidyRows = store.children(of: today).map(\.id)
        expect(tidyRows.firstIndex(of: tidyCopy).map { $0 > 0 && tidyRows[$0 - 1] == tidy } == true, "right below the Tidy Tabs group")
        expect(store.item(tidyCopy)?.isTabGroup == false && store.item(tidyCopy)?.title == "Reading"
               && store.item(tidyCopy)?.children.count == inside.count, "a plain group of its name, with a copy of each tab")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Tidy Tab Titles hears of a tab pinned from elsewhere, once, and only while it has no name.
    @MainActor
    private static func pinHook() {
        let store = AppComposition(clock: ManualScheduler()).store
        var heard: [UUID] = []
        store.tabPinned = { heard.append($0) }
        let sid = store.createSpace(title: "Pins", emoji: "📌").id
        let a = store.createTab(url: "https://example.org/a", in: sid, select: false)
        let b = store.createTab(url: "https://example.org/b", in: sid, select: false)
        store.rename(b.id, to: "Mine")
        store.pinTab(a.id)
        store.pinTab(b.id)
        expect(heard == [a.id], "pinning tells Tidy Tab Titles about an unnamed tab, not a named one")
        let pinned = store.focusedSpace.pinnedContainerID
        store.moveItem(a.id, to: pinned, index: 0)
        let folder = store.createFolder(named: "F", in: pinned)
        store.moveItem(a.id, to: folder.id, index: nil)
        expect(heard == [a.id], "moves inside the pinned tabs don't count")
        store.unpinTab(a.id)
        store.togglePinned(a.id)
        expect(heard == [a.id, a.id], "pinning it again does")
    }

    // promise: #191 #180
    /// A tab dropped on the middle of a pinned tab makes a split, not a folder (#191), in the
    /// pinned tab's place, as Arc 1.172 does (#180, observed live): a Today tab becomes a pinned
    /// split with it, two pinned tabs combine where the target was, inside its folder if it has
    /// one. Both tabs move into the split (no copies), the dropped one on the side it was dropped,
    /// its pane focused.
    @MainActor
    private static func dropOnPinnedTabSplits() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Drop", emoji: "🪂").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let first = store.createTab(url: "https://example.com/first", title: "First", in: sid, pinned: true, select: false)
        let pinned = store.createTab(url: "https://example.com/pinned", title: "Pinned", in: sid, pinned: true, select: false)
        let last = store.createTab(url: "https://example.com/last", title: "Last", in: sid, pinned: true, select: false)
        let older = store.createTab(url: "https://example.com/older", in: sid, select: false)
        let dragged = store.createTab(url: "https://example.com/dragged", in: sid, select: false)

        // A Today tab on the left half of the pinned row: .split(with: pinned, leading: true).
        guard let split = store.combineIntoSplit(dragged.id, onto: pinned.id, leading: true) else {
            return expect(false, "the drop makes a split")
        }
        expect(store.children(of: space.pinnedContainerID).map(\.id) == [first.id, split.id, last.id],
               "the split is pinned, in the pinned tab's place")
        expect(store.children(of: space.todayContainerID).map(\.id) == [older.id], "the dropped tab left Today; nothing opened there")
        expect(store.children(of: split.id).map(\.id) == [dragged.id, pinned.id],
               "both tabs are the panes, the dropped one on the side it was dropped")
        expect(store.isPinned(dragged.id) && store.item(dragged.id)?.tab?.savedURL == "https://example.com/dragged",
               "the dropped tab is pinned, its page its home")
        expect(store.item(split.id)?.split?.focusTabID == dragged.id, "the dropped tab's pane is focused")

        // Pinned on pinned (the reporter's case), inside a folder, on the right half.
        let folder = store.createFolder(named: "F", in: space.pinnedContainerID)
        let a = store.createTab(url: "https://example.com/a", in: sid, pinned: true, select: false, parent: folder.id)
        let b = store.createTab(url: "https://example.com/b", in: sid, pinned: true, select: false, parent: folder.id)
        guard let inner = store.combineIntoSplit(last.id, onto: b.id, leading: false) else {
            return expect(false, "the second drop makes a split")
        }
        expect(store.children(of: folder.id).map(\.id) == [a.id, inner.id] && store.children(of: inner.id).map(\.id) == [b.id, last.id],
               "two pinned tabs combine in the target's folder, with no new folder and no copy")
        expect(store.children(of: space.pinnedContainerID).map(\.id) == [first.id, split.id, folder.id], "the dropped tab left its slot")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #21
    /// ⌘Z (Arc, #21) brings back the tab closed last, open, then the one closed before it, each
    /// where it was: a pinned tab closed with its ✕ comes back pinned.
    @MainActor
    private static func reopenClosedTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Undo", emoji: "↩️").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let pinned = store.createTab(url: "https://example.com/undo-pinned", in: sid, pinned: true, select: false)
        let first = store.createTab(url: "https://example.com/undo-first", in: sid)
        let second = store.createTab(url: "https://example.com/undo-second", in: sid)
        store.archiveTab(pinned.id, reason: .manual)
        store.archiveTab(first.id, reason: .manual)
        store.archiveTab(second.id, reason: .manual)
        expect(store.reopenLastArchived()?.id == second.id && store.selectedTabID == second.id
               && store.spaceID(ofItem: second.id) == sid && !store.isPinned(second.id),
               "⌘Z brings back the tab closed last, in its space's Today, open")
        expect(store.reopenLastArchived()?.id == first.id && store.selectedTabID == first.id, "again: the one closed before it")
        expect(store.reopenLastArchived()?.id == pinned.id && store.isPinned(pinned.id)
               && store.children(of: space.pinnedContainerID).map(\.id) == [pinned.id], "a pinned tab comes back pinned")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #566
    /// ⇧⌘T after ⌘W on the open pinned tab (Close and Keep Pinned) brings the tab back at the page
    /// it was on, not at its pinned page (#566), taking turns with archived tabs by when each
    /// closed. A pinned split comes back with every pane where it was.
    @MainActor
    private static func reopenClosedPinnedTabs() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()  // what earlier tests archived (and saved) would come back first
        let sid = store.createSpace(title: "Pinned Undo", emoji: "📌").id
        let pinned = store.createTab(url: "https://example.com/pinned", title: "Home", in: sid, pinned: true, select: false)
        let today = store.createTab(url: "https://example.com/today", in: sid)

        store.archiveTab(today.id, reason: .manual)
        clock.advance(by: 60)
        store.selectTab(pinned.id)
        store.updateTab(pinned.id, url: "https://example.com/pinned/video", title: "Video")
        store.closePinnedTab(pinned.id, wasOpen: true)
        store.selectTab(nil)
        expect(store.item(pinned.id)?.tab?.url == "https://example.com/pinned",
               "⌘W puts the pinned tab back on its pinned page")

        expect(store.reopenLastClosed() != nil && store.selectedTabID == pinned.id
               && store.item(pinned.id)?.tab?.url == "https://example.com/pinned/video"
               && store.item(pinned.id)?.tab?.savedTitle == "Video",
               "⇧⌘T brings back the pinned tab closed last at the page it was on (#566)")
        expect(store.item(pinned.id)?.tab?.savedURL == "https://example.com/pinned" && store.isPinned(pinned.id),
               "and its pinned page stays what it was")
        expect(store.reopenLastClosed() == .archived(today.id) && store.selectedTabID == today.id,
               "⇧⌘T again brings back the tab archived before it")

        // A pinned tab closed from the background isn't on the stack: only the open one is.
        store.updateTab(pinned.id, url: "https://example.com/pinned/elsewhere")
        store.closePinnedTab(pinned.id, wasOpen: false)
        expect(store.reopenLastClosed() == nil, "a pinned tab closed in the background leaves nothing to reopen")

        // A pinned split closes as one and comes back with each pane on its page.
        let left = store.createTab(url: "https://example.com/left", in: sid, pinned: true, select: false)
        let right = store.createTab(url: "https://example.com/right", in: sid, pinned: true, select: false)
        guard store.createSplit(with: [left.id, right.id], inPlace: true) != nil, store.isPinned(left.id) else { return expect(false, "the split is made") }
        store.selectTab(right.id)
        store.updateTab(left.id, url: "https://example.com/left/deep")
        store.updateTab(right.id, url: "https://example.com/right/deep")
        let panes = store.closePinnedTab(right.id, wasOpen: true)
        store.selectTab(nil)
        expect(Set(panes) == [left.id, right.id] && store.item(left.id)?.tab?.url == "https://example.com/left",
               "⌘W on a pinned split takes every pane home")
        store.reopenLastClosed()
        expect(store.selectedTabID == right.id && store.item(left.id)?.tab?.url == "https://example.com/left/deep"
               && store.item(right.id)?.tab?.url == "https://example.com/right/deep",
               "⇧⌘T brings the split back with both panes where they were")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #601
    /// Settings ▸ Tabs ▸ "Reopen tabs from this Space only" (#601, not in Arc). The issue's steps:
    /// Tab 1 closed in Space A, Tab 2 in Space B, then ⇧⌘T back in Space A. Arc switches to Space B
    /// for Tab 2, and so does Cra by default; with the switch on, Tab 1 comes back in Space A.
    @MainActor
    private static func reopenClosedTabInThisSpaceOnly() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let a = store.createSpace(title: "Reopen A", emoji: "A", focus: true).id
        let b = store.createSpace(title: "Reopen B", emoji: "B", focus: false).id
        let pinnedA = store.createTab(url: "https://example.com/a-pinned", in: a, pinned: true, select: false)
        let tab1 = store.createTab(url: "https://example.com/tab1", in: a)
        store.archiveTab(tab1.id, reason: .manual)
        clock.advance(by: 60)
        store.focusSpace(b)
        let tab2 = store.createTab(url: "https://example.com/tab2", in: b)
        store.archiveTab(tab2.id, reason: .manual)
        clock.advance(by: 60)
        store.focusSpace(a)

        expect(store.reopenLastClosed() == .archived(tab2.id) && store.focusedSpaceID == b,
               "by default ⇧⌘T brings back the tab closed last, in its own Space, as in Arc")
        store.archiveTab(tab2.id, reason: .manual)
        clock.advance(by: 60)
        store.focusSpace(a)

        store.settings.reopenClosedTabCurrentSpaceOnly = true
        expect(store.reopenLastClosed() == .archived(tab1.id) && store.focusedSpaceID == a && store.selectedTabID == tab1.id,
               "with the switch on, ⇧⌘T brings back the tab closed in this Space and stays in it")

        // A pinned tab closed in B waits for B; A's own comes back first.
        store.selectTab(pinnedA.id)
        store.updateTab(pinnedA.id, url: "https://example.com/a-pinned/deep")
        store.closePinnedTab(pinnedA.id, wasOpen: true)
        clock.advance(by: 60)
        store.selectTab(nil)
        let reopened = store.reopenLastClosed()
        expect(reopened?.tabID == pinnedA.id && store.item(pinnedA.id)?.tab?.url == "https://example.com/a-pinned/deep"
               && store.focusedSpaceID == a,
               "a pinned tab closed in this Space comes back in it")
        expect(store.reopenLastClosed() == nil && store.focusedSpaceID == a,
               "with nothing left closed in this Space, ⇧⌘T stays put though Space B has a closed tab")
        store.focusSpace(b)
        expect(store.reopenLastClosed() == .archived(tab2.id) && store.focusedSpaceID == b,
               "and Space B's tab is still there for Space B")
        store.settings.reopenClosedTabCurrentSpaceOnly = false
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Settings ▸ General ▸ "Reopen tabs without switching to them" (not in Arc): a tab closed with its ✕ while another
    /// tab was selected comes back in its place, and the selected tab stays selected; a tab closed while selected (⌘W)
    /// comes back selected. Off, as in Arc, ⇧⌘T and ⌘Z select whatever they bring back.
    @MainActor
    private static func reopenClosedTabKeepingTheSelection() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let keeps = store.settings.reopenClosedTabKeepsSelection
        defer { store.settings.reopenClosedTabKeepsSelection = keeps }
        let sid = store.createSpace(title: "Reopen Keeps", emoji: "👆", focus: true).id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let open = store.createTab(url: "https://example.com/keep-open", in: sid).id
        let hovered = store.createTab(url: "https://example.com/keep-hovered", in: sid).id
        let other = store.createTab(url: "https://example.com/keep-other", in: sid).id
        let order = store.children(of: space.todayContainerID).map(\.id)
        func close(_ id: UUID) {
            store.archiveTab(id, reason: .manual)
            clock.advance(by: 1)
        }

        store.settings.reopenClosedTabKeepsSelection = false
        store.selectTab(open)
        close(hovered)
        expect(store.selectedTabID == open, "the ✕ on a tab that isn't open leaves the open tab open")
        expect(store.reopenLastClosed() == .archived(hovered) && store.selectedTabID == hovered,
               "off, as in Arc, ⇧⌘T opens the tab it brings back")

        store.settings.reopenClosedTabKeepsSelection = true
        store.selectTab(open)
        close(hovered)
        expect(store.reopenLastClosed() == .archived(hovered) && store.selectedTabID == open
               && store.children(of: space.todayContainerID).map(\.id) == order,
               "on, it comes back in its place and the open tab stays open")
        close(open)
        expect(store.selectedTabID != open, "⌘W on the open tab opens another")
        expect(store.reopenLastClosed() == .archived(open) && store.selectedTabID == open,
               "on, a tab closed while open comes back open")

        // A mark goes with its archive entry, and none is kept while the switch is off (#1133's review).
        close(hovered)
        close(other)
        expect(store.closedWhileUnselected == [hovered, other], "on, tabs closed with another one open are marked")
        store.removeFromArchive(hovered)
        expect(store.closedWhileUnselected == [other], "Remove from the Archive takes its mark")
        store.clearArchive()
        expect(store.closedWhileUnselected.isEmpty, "Clear the Archive takes every mark")
        store.settings.reopenClosedTabKeepsSelection = false
        let later = store.createTab(url: "https://example.com/keep-later", in: sid).id
        store.selectTab(open)
        close(later)
        expect(store.closedWhileUnselected.isEmpty, "off, a background close leaves no mark")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// "Reopen tabs without switching to them": a Today tab the archive pass took comes back on ⇧⌘T without being
    /// opened, and is active from then for the archive pass, as a tab opened in the background is. With its old time, the
    /// next pass took it again. restoreArchived(select: false) stamps it for the Library's Restore (#1129,
    /// restoredWithoutSelectingOutlivesTheNextArchivePass); this pins the same stamp on ⇧⌘T's way through reopenLastClosed.
    @MainActor
    private static func reopenedUnselectedTabOutlastsTheNextArchivePass() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let keeps = store.settings.reopenClosedTabKeepsSelection
        let after = store.settings.autoArchive(profileID: nil)
        defer {
            store.settings.reopenClosedTabKeepsSelection = keeps
            store.settings.setAutoArchive(after, profileID: nil, otherProfiles: [])
        }
        store.settings.reopenClosedTabKeepsSelection = true
        store.settings.setAutoArchive(.after(.twelveHours), profileID: nil, otherProfiles: [])
        let sid = store.createSpace(title: "Reopen Idle", emoji: "💤", focus: true).id
        let open = store.createTab(url: "https://example.com/idle-open", in: sid).id
        let idle = store.createTab(url: "https://example.com/idle-closed", in: sid, select: false).id
        clock.advance(by: 12 * 3600 + 1)
        // As the pass takes it; the pass itself would also take what earlier tests left in other spaces.
        store.archiveTab(idle, reason: .auto)
        expect(store.reopenLastClosed() == .archived(idle) && store.selectedTabID == open,
               "⇧⌘T brings back the tab the pass took, and the open tab stays open")
        clock.advance(by: AppComposition.autoArchiveInterval)
        store.runAutoArchive()
        expect(store.item(idle) != nil, "the next pass leaves it: it came back just now")
        clock.advance(by: 12 * 3600)
        store.runAutoArchive()
        expect(store.item(idle) == nil && store.item(open) != nil, "12 idle hours later the pass takes it again, not the open tab")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// ⇧⌘T puts a closed tab back where it was in its list, as Arc 1.176.0 does, not at the top of Today
    /// with the new tabs: with new tabs at the top or at the bottom, three closed in turn back in their
    /// order, at the end of a list that got shorter meanwhile, at its place in Pinned, in its folder, and
    /// with "Reopen tabs from this Space only" on (#601). The Library and the command bar put a Today tab
    /// at the top of Today and a pinned tab at the end of Pinned, as Arc 1.176.0's View Archive puts a
    /// tab at the top. A tab whose folder or space is gone goes there on ⇧⌘T too.
    @MainActor
    private static func reopenClosedTabWhereItWas() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let newTabsAtTop = store.settings.newTabsAtTop
        defer { store.settings.newTabsAtTop = newTabsAtTop }
        let sid = store.createSpace(title: "Reopen Here", emoji: "📍", focus: true).id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        func list(_ container: UUID) -> [UUID] { store.children(of: container).map(\.id) }
        func close(_ id: UUID) {
            store.archiveTab(id, reason: .manual)
            clock.advance(by: 1)
        }
        let today = space.todayContainerID
        let pinned = space.pinnedContainerID

        store.settings.newTabsAtTop = true
        let a = store.createTab(url: "https://example.com/here-a", in: sid).id
        let b = store.createTab(url: "https://example.com/here-b", in: sid).id
        let c = store.createTab(url: "https://example.com/here-c", in: sid).id
        let d = store.createTab(url: "https://example.com/here-d", in: sid).id
        let order = list(today)
        expect(order == [d, c, b, a], "new tabs go on top")
        close(b)
        expect(store.reopenLastClosed() == .archived(b) && list(today) == order && store.selectedTabID == b,
               "⇧⌘T puts a Today tab back where it was, not at the top with the new tabs")

        close(c)
        close(a)
        close(d)
        let reopened = (0..<3).map { _ in store.reopenLastClosed() }
        expect(reopened == [.archived(d), .archived(a), .archived(c)] && list(today) == order,
               "three tabs closed in turn come back in their order")

        // The list got shorter meanwhile: the tab goes as near its place as the list now allows.
        close(a)
        store.moveItem(c, to: pinned, index: 0)
        store.reopenLastClosed()
        expect(list(today) == [d, b, a], "a tab from the bottom of a list that got shorter comes back at its end")
        store.moveItem(c, to: today, index: 1)

        store.settings.newTabsAtTop = false
        close(b)
        expect(store.reopenLastClosed() == .archived(b) && list(today) == order,
               "with new tabs at the bottom too, the tab comes back where it was")

        let pins = ["p", "q", "r"].map { store.createTab(url: "https://example.com/here-\($0)", in: sid, pinned: true, select: false).id }
        expect(list(pinned) == pins, "pinned tabs go at the end of Pinned")
        close(pins[1])
        expect(store.reopenLastClosed() == .archived(pins[1]) && list(pinned) == pins,
               "a pinned tab archived from the middle of Pinned comes back at its place")

        // The Library's restore, which the command bar's archive rows share, keeps the top of Today and the end of Pinned.
        close(b)
        store.restoreArchived(b)
        expect(list(today) == [b, d, c, a], "a Today tab restored from the Library goes to the top of Today, as from Arc's View Archive")
        store.moveItem(b, to: today, index: 3)
        close(pins[1])
        store.restoreArchived(pins[1])
        expect(list(pinned) == [pins[0], pins[2], pins[1]], "a pinned tab restored from the Library goes to the end of Pinned")
        store.moveItem(pins[1], to: pinned, index: 1)

        // Folders live in Pinned (createFolder(combining:with:)).
        let folder = store.createFolder(named: "Kept", in: pinned, index: 0).id
        let inFolder = ["x", "y", "z"].map { store.createTab(url: "https://example.com/here-\($0)", in: sid, parent: folder).id }
        expect(list(folder) == inFolder, "with new tabs at the bottom, a folder fills in order")
        close(inFolder[1])
        store.reopenLastClosed()
        expect(list(folder) == inFolder, "a tab closed out of a folder comes back at its place in it")
        close(inFolder[1])
        store.restoreArchived(inFolder[1])
        expect(list(folder) == inFolder, "and from the Library too")

        close(inFolder[1])
        store.moveItem(inFolder[0], to: pinned, index: nil)
        store.moveItem(inFolder[2], to: pinned, index: nil)
        store.deleteFolder(folder)
        expect(store.reopenLastClosed() == .archived(inFolder[1]) && list(pinned) == pins + [inFolder[0], inFolder[2], inFolder[1]],
               "a tab whose folder is gone comes back at the end of Pinned, not at its place in the folder")

        store.settings.reopenClosedTabCurrentSpaceOnly = true
        close(c)
        expect(store.reopenLastClosed() == .archived(c) && list(today) == order && store.focusedSpaceID == sid,
               "with \"Reopen tabs from this Space only\" on, the tab comes back where it was in this Space")
        store.settings.reopenClosedTabCurrentSpaceOnly = false

        let gone = store.createSpace(title: "Reopen Gone", emoji: "🕳️", focus: false).id
        let away = ["g", "h"].map { store.createTab(url: "https://example.com/here-\($0)", in: gone, select: false).id }
        close(away[1])
        store.moveItem(away[0], to: today, index: nil)
        store.deleteSpace(gone)
        expect(store.reopenLastClosed() == .archived(away[1]) && list(today) == [away[1]] + order + [away[0]] && store.focusedSpaceID == sid,
               "a tab whose space is gone comes back at the top of this space's Today, not at its place in the other's")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// ⇧⌘T puts a tab back at the index it was closed from, not next to the neighbours it had, as Arc 1.176.0
    /// does (measured by hand): with Today A, B, C, D, E, close C, then move E to the top or open a new tab
    /// at the top, and C comes back at index 2 either way.
    @MainActor
    private static func reopenClosedTabAfterTheListChanged() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let newTabsAtTop = store.settings.newTabsAtTop
        defer { store.settings.newTabsAtTop = newTabsAtTop }
        func list(_ container: UUID) -> [UUID] { store.children(of: container).map(\.id) }
        /// A fresh Space whose Today reads A, B, C, D, E from the top, with C closed.
        func spaceWithCClosed(_ title: String) -> (sid: UUID, today: UUID, tabs: [UUID])? {
            store.settings.newTabsAtTop = false
            let sid = store.createSpace(title: title, emoji: "📍", focus: true).id
            guard let space = store.space(sid) else { return nil }
            let tabs = ["a", "b", "c", "d", "e"].map { store.createTab(url: "https://example.com/index-\($0)", in: sid).id }
            expect(list(space.todayContainerID) == tabs, "Today reads A, B, C, D, E from the top")
            store.archiveTab(tabs[2], reason: .manual)
            clock.advance(by: 1)
            return (sid, space.todayContainerID, tabs)
        }

        guard let moved = spaceWithCClosed("Reopen Moved") else { return expect(false, "the space is made") }
        let (a, b, c, d, e) = (moved.tabs[0], moved.tabs[1], moved.tabs[2], moved.tabs[3], moved.tabs[4])
        store.moveItem(e, to: moved.today, index: 0)
        expect(list(moved.today) == [e, a, b, d], "E moved to the top of Today while C is closed")
        expect(store.reopenLastClosed() == .archived(c) && list(moved.today) == [e, a, c, b, d],
               "⇧⌘T after E moved to the top puts C back at its old index, E, A, C, B, D, as in Arc 1.176.0, not next to its old neighbours (E, A, B, C, D)")

        guard let opened = spaceWithCClosed("Reopen New") else { return expect(false, "the second space is made") }
        let (a2, b2, c2, d2, e2) = (opened.tabs[0], opened.tabs[1], opened.tabs[2], opened.tabs[3], opened.tabs[4])
        store.settings.newTabsAtTop = true
        let n = store.createTab(url: "https://example.com/index-n", in: opened.sid).id
        expect(list(opened.today) == [n, a2, b2, d2, e2], "a new tab goes to the top of Today while C is closed")
        expect(store.reopenLastClosed() == .archived(c2) && list(opened.today) == [n, a2, c2, b2, d2, e2],
               "⇧⌘T after a new tab opened at the top puts C back at its old index, N, A, C, B, D, E, as in Arc 1.176.0, not next to its old neighbours (N, A, B, C, D, E)")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// ⇧⌘T and ⌘Z after a group's header ✕ (Discussion #1104): one press brings the group back as it was, in its place,
    /// with its tabs, open or closed as it was. The ✕ (SpaceListView.closeTabGroup) keeps the record, then closes each tab
    /// as MainWindowController.closeTab does a Today tab's, the open one last: a ⌘-click group goes at one link, a Tidy
    /// Tabs group with its last tab. The tabs behind the one shown count from now for auto-archive. The Library brings a
    /// tab back alone and ends the record, and so does a page's "Leave site?" Cancel during the ✕ (Greptile on #1207).
    /// After Delete Folder on a pinned folder, as Arc 1.176.1 does (review of #1207): ⇧⌘T brings back the folder and the
    /// folder in it first, empty, then one tab per press into its folder, pinned; ⌘Z brings it back with its tabs at once,
    /// and on a folder inside it, back in that folder.
    @MainActor
    private static func reopenAndUndoBringBackAClosedGroup() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let links = store.settings.groupCommandClickedLinks, cards = store.settings.folderCards
        defer { store.settings.groupCommandClickedLinks = links; store.settings.folderCards = cards }
        store.settings.groupCommandClickedLinks = true
        let sid = store.createSpace(title: "Reopen closed groups", emoji: "🗂️", focus: true).id
        guard let space = store.space(sid) else { return expect(false, "set up: the space Reopen closed groups") }
        let today = space.todayContainerID, pinned = space.pinnedContainerID
        func list(_ container: UUID) -> [UUID] { store.children(of: container).map(\.id) }
        // AppDelegate.undoClosedTab: the last Tidy, then a removed favorite, then what ⇧⌘T reopens, with ⌘Z's own step
        // after Delete Folder.
        func commandZ() {
            if store.undoTidy() || store.undoRemoveFavorite() { return }
            store.reopenLastClosed(undo: true)
        }
        // The header's ✕ (SpaceListView.closeTabGroup): the record first, then each tab, the open one last (closeTabs).
        func pressClose(_ group: UUID) {
            store.keepClosedGroup(group)
            let open = store.selectedTabID
            let ids = store.tabs(under: group).map(\.id)
            for id in ids.filter({ $0 != open }) + ids.filter({ $0 == open }) { store.archiveTab(id, reason: .manual) }
            clock.advance(by: 1)
        }
        func tab(_ name: String, parent: UUID, at index: Int) -> UUID {
            store.createTab(url: "https://\(name).example/reopen-group", in: sid, select: false, parent: parent, index: index).id
        }

        // A ⌘-click group: Group 1, open, with source and its two links, between above and below.
        let above = tab("above", parent: today, at: 0), source = tab("source", parent: today, at: 1)
        let below = tab("below", parent: today, at: 2)
        func click(from tab: UUID, _ name: String) -> UUID? {
            guard let slot = store.linkGroupSlot(for: tab) else { return nil }
            return store.createTab(url: "https://\(name).example/reopen-group", in: sid, select: false, parent: slot.parent,
                                   index: slot.index, referrer: tab).id
        }
        guard let l1 = click(from: source, "l1"), let l2 = click(from: source, "l2"), let group = store.item(source)?.parentID,
              let before = store.item(group), before.isLinkGroup, before.children == [source, l1, l2],
              list(today) == [above, group, below], store.isExpanded(group) else {
            return expect(false, "set up: Group 1, open, with source, l1 and l2, between above and below")
        }
        store.selectTab(l1)
        func groupIsBack(_ label: String) {
            expect(store.item(group) == before && list(today) == [above, group, below] && store.isExpanded(group),
                   "\(label): Group 1 as it was, open, in its place between above and below")
            expect(!store.archive.contains { before.children.contains($0.id) } && store.selectedTabID == l1,
                   "\(label): its tabs out of the Archive, and l1, open when the ✕ was pressed, in front")
        }

        pressClose(group)
        expect(store.item(group) == nil && list(today) == [above, below] && store.archive.count == 3,
               "set up: the ✕ archives source, l1 and l2, and Group 1 goes with them")
        expect(store.reopenLastClosed() == .archived(l1), "⇧⌘T takes l1, closed last")
        groupIsBack("⇧⌘T")
        expect([source, l2].allSatisfy { store.item($0)?.tab?.timeLastActiveAt == clock.now },
               "source and l2, back behind l1, count from now for auto-archive")
        pressClose(group)
        commandZ()
        groupIsBack("⌘Z")

        pressClose(group)
        store.restoreArchived(l2, select: false)
        expect(store.item(group) == nil && list(today).first == l2, "the Library brings l2 back alone, at the top of Today")
        expect(store.reopenLastClosed() == .archived(l1) && store.item(group) == nil && store.item(l1)?.parentID == today,
               "and ends the record: the next ⇧⌘T brings l1 back alone, as before")

        // Delete Folder on a pinned folder: Project, open, with p1, Docs closed with p2, and p3, between first and last.
        let first = store.createTab(url: "https://first.example/reopen-group", in: sid, pinned: true, select: false).id
        let project = store.createFolder(named: "Project", in: pinned).id
        let last = store.createTab(url: "https://last.example/reopen-group", in: sid, pinned: true, select: false).id
        let p1 = tab("p1", parent: project, at: 0)
        let docs = store.createFolder(named: "Docs", in: project).id
        let p2 = tab("p2", parent: docs, at: 0), p3 = tab("p3", parent: project, at: 2)
        store.setFolderSymbol(.airplane, for: project)
        store.setExpanded(project, true)
        store.setExpanded(docs, false)
        guard let projectBefore = store.item(project), let docsBefore = store.item(docs), projectBefore.children == [p1, docs, p3],
              docsBefore.children == [p2], list(pinned) == [first, project, last] else {
            return expect(false, "set up: Project in Pinned between first and last, holding p1, Docs with p2, and p3")
        }
        store.deleteFolder(project)
        expect(store.item(project) == nil && store.item(docs) == nil && list(pinned) == [first, last],
               "set up: Delete Folder takes Project and Docs away")
        clock.advance(by: 1)
        var projectAlone = projectBefore, docsAlone = docsBefore
        projectAlone.children = [docs]
        docsAlone.children = []
        func archived(_ ids: [UUID]) -> Bool { ids.allSatisfy { id in store.archive.contains { $0.id == id } } }
        expect(store.reopenLastClosed() == .archived(p3) && store.item(project) == projectAlone && store.item(docs) == docsAlone
               && list(pinned) == [first, project, last] && archived([p1, p2, p3]),
               "the first ⇧⌘T: Project with Docs in it and no tab, with Project's icon, in its place in Pinned; p1, p2 and p3 stay in the Archive")
        expect(store.isExpanded(project) && !store.isExpanded(docs), "Project open and Docs closed, as they were")
        expect(store.reopenLastClosed() == .archived(p3) && store.item(project)?.children == [docs, p3] && store.isPinned(p3)
               && archived([p1, p2]), "the next ⇧⌘T: p3, archived last, back into Project after Docs, pinned")
        expect(store.reopenLastClosed() == .archived(p2) && store.item(docs)?.children == [p2] && store.isPinned(p2),
               "the next: p2 back into Docs")
        expect(store.reopenLastClosed() == .archived(p1) && store.item(project) == projectBefore && store.item(docs) == docsBefore
               && !archived([p1]) && store.isPinned(p1), "the next: p1 first in Project, which is as it was again")
        store.deleteFolder(project)
        clock.advance(by: 1)
        commandZ()
        expect(store.item(project) == projectBefore && store.item(docs) == docsBefore && list(pinned) == [first, project, last]
               && !store.archive.contains { [p1, p2, p3].contains($0.id) } && [p1, p2, p3].allSatisfy(store.isPinned),
               "⌘Z after Delete Folder: Project back with Docs and all three tabs at once, in its place, pinned")
        store.deleteFolder(docs)
        clock.advance(by: 1)
        commandZ()
        expect(store.item(docs) == docsBefore && store.item(project)?.children == [p1, docs, p3] && store.isPinned(p2),
               "⌘Z after Delete Folder on Docs puts it back in Project, in its place, p2 pinned in it")

        // A Tidy Tabs group closed on cards: the ✕ archives both tabs and the group goes; ⇧⌘T brings it back, closed.
        guard let made = tidyGroup(in: store, space: "Reopen closed Tidy"), let tidyToday = store.space(made.sid)?.todayContainerID
        else { return expect(false, "set up: Tidy makes the group Reading of two tabs") }
        store.settings.folderCards = true
        store.setExpanded(made.group, false)
        guard let readingBefore = store.item(made.group) else { return expect(false, "set up: Reading") }
        let tidyList = list(tidyToday)
        pressClose(made.group)
        expect(store.item(made.group) == nil && list(tidyToday) == tidyList.filter { $0 != made.group },
               "set up: the ✕ takes Reading away with its tabs")
        store.reopenLastClosed()
        expect(store.item(made.group) == readingBefore && list(tidyToday) == tidyList && !store.isExpanded(made.group),
               "a Tidy Tabs group comes back as one, with its tabs, in its place, closed on cards as it was")

        // The ✕ on Reading again, but one tab's page asks and Cancel keeps it (MainWindowController.askPagesBeforeClosing):
        // the other tab goes, and the record with the Cancel. Closing the kept tab later takes Reading away, and ⇧⌘T then
        // brings back that tab alone, not Reading.
        guard let kept = store.item(made.group)?.children.first else { return expect(false, "set up: Reading's first tab") }
        store.keepClosedGroup(made.group)
        for id in store.tabs(under: made.group).map(\.id) where id != kept { store.archiveTab(id, reason: .manual) }
        store.closeCanceled(kept)
        clock.advance(by: 1)
        store.archiveTab(kept, reason: .manual)
        expect(store.item(made.group) == nil, "set up: closing the kept tab later takes Reading away")
        expect(store.reopenLastClosed() == .archived(kept) && store.item(made.group) == nil && store.item(kept)?.parentID == tidyToday,
               "⇧⌘T after a canceled ✕: the kept tab back alone in Today, not Reading")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// A ⌘-click group of two goes at one tab when the other closes by its row's ✕, ⌘W or its menu (each archives a Today
    /// tab through archiveTab), and the tab left takes its place. One ⇧⌘T, or ⌘Z, builds the group again as it was, in its
    /// place, open, with both tabs in their order. The header's ✕ still brings both back on one press, and the Library
    /// brings a tab back alone and ends the record.
    @MainActor
    private static func reopenAndUndoBringBackACommandClickGroupThatWentWithItsTab() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        store.clearArchive()
        let links = store.settings.groupCommandClickedLinks
        defer { store.settings.groupCommandClickedLinks = links }
        store.settings.groupCommandClickedLinks = true
        let sid = store.createSpace(title: "Reopen a group gone with its tab", emoji: "🔗", focus: true).id
        guard let today = store.space(sid)?.todayContainerID else { return expect(false, "set up: the space") }
        func list() -> [UUID] { store.children(of: today).map(\.id) }
        // AppDelegate.undoClosedTab, as in reopenAndUndoBringBackAClosedGroup.
        func commandZ() {
            if store.undoTidy() || store.undoRemoveFavorite() { return }
            store.reopenLastClosed(undo: true)
        }
        func tab(_ name: String, at index: Int) -> UUID {
            store.createTab(url: "https://\(name).example/gone-with-its-tab", in: sid, select: false, parent: today, index: index).id
        }
        let above = tab("above", at: 0), source = tab("source", at: 1), below = tab("below", at: 2)
        guard let slot = store.linkGroupSlot(for: source) else { return expect(false, "set up: a ⌘-click in source groups") }
        let link = store.createTab(url: "https://link.example/gone-with-its-tab", in: sid, select: false, parent: slot.parent,
                                   index: slot.index, referrer: source).id
        guard let group = store.item(source)?.parentID, let before = store.item(group), before.isLinkGroup,
              before.children == [source, link], list() == [above, group, below], store.isExpanded(group) else {
            return expect(false, "set up: Group 1, open, with source and link, between above and below")
        }
        func groupIsBack(_ label: String) {
            expect(store.item(group) == before && list() == [above, group, below] && store.isExpanded(group),
                   "\(label): Group 1 as it was, open, in its place between above and below, with source and link")
            expect(!store.archive.contains { $0.id == source || $0.id == link }, "\(label): no tab of it left in the Archive")
        }
        store.selectTab(source)

        store.archiveTab(link, reason: .manual)
        expect(store.item(group) == nil && list() == [above, source, below],
               "set up: link closes, and Group 1 goes at one tab, source left in its place")
        clock.advance(by: 1)
        expect(store.reopenLastClosed() == .archived(link), "⇧⌘T takes link, closed last")
        groupIsBack("⇧⌘T")

        store.archiveTab(source, reason: .manual)
        expect(store.item(group) == nil && list() == [above, link, below],
               "set up: source closes, and Group 1 goes at one tab, link left in its place")
        clock.advance(by: 1)
        commandZ()
        groupIsBack("⌘Z")

        // The header's ✕ (SpaceListView.closeTabGroup): its record first, then each tab. Group 1 goes at the first one.
        store.keepClosedGroup(group)
        for id in [source, link] { store.archiveTab(id, reason: .manual) }
        clock.advance(by: 1)
        expect(store.reopenLastClosed() == .archived(link), "⇧⌘T after the header's ✕ takes link, closed last")
        groupIsBack("the header's ✕, then ⇧⌘T")

        store.archiveTab(link, reason: .manual)
        store.restoreArchived(link, select: false)
        expect(store.item(group) == nil && list() == [link, above, source, below],
               "the Library brings link back alone, at the top of Today, and source stays loose")
        store.archiveTab(link, reason: .manual)
        expect(store.reopenLastClosed() == .archived(link) && store.item(group) == nil && list() == [link, above, source, below],
               "and the record ended: link, closed loose, comes back alone in its place")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1067
    /// Arc's ⌥-drag (#1067, Arc 1.175): a new tab of the dragged tab's page goes where it's let go and is the one
    /// open; the dragged tab stays where it was. Into Today between two tabs, into a folder at its top, into the
    /// pinned list (pinned there), and a favorite's copy is a plain tab where it lands.
    @MainActor
    private static func optionDragCopiesTab() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Copies", emoji: "🐑").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let one = store.createTab(url: "https://example.com/1", title: "One", in: sid, select: false)
        let two = store.createTab(url: "https://example.com/2", title: "Two", in: sid, select: false)
        let three = store.createTab(url: "https://example.com/3", title: "Three", in: sid)
        let today = space.todayContainerID
        let at = store.children(of: today).map(\.id).firstIndex(of: three.id)! + 1
        guard let copy = store.copyTab(two.id, to: today, index: at) else { return expect(false, "a tab copies (#1067)") }
        let rows = store.children(of: today).map(\.id)
        expect(rows.contains(two.id) && rows.firstIndex(of: copy.id) == at && copy.id != two.id,
               "the copy goes where it was let go, and the dragged tab stays where it was")
        expect(store.item(copy.id)?.tab?.url == "https://example.com/2" && store.selectedTabID == copy.id,
               "it is a new tab of the same page, and the one open, as in Arc")

        let folder = store.createFolder(named: "Folder", in: today)
        guard let inFolder = store.copyTab(one.id, to: folder.id, index: 0) else { return expect(false, "a tab copies into a folder") }
        expect(store.item(folder.id)?.children.first == inFolder.id && store.children(of: today).contains { $0.id == one.id },
               "into a folder at its top, the dragged tab staying in Today")

        guard let pinned = store.copyTab(one.id, to: space.pinnedContainerID, index: 0) else { return expect(false, "a tab copies into pinned") }
        expect(store.isPinned(pinned.id) && !store.isPinned(one.id), "into the pinned list it is pinned, and the original isn't")

        store.addToFavorites(two.id, in: sid)
        guard let fromFavorite = store.copyTab(two.id, to: today, index: 0) else { return expect(false, "a favorite copies") }
        expect(store.children(of: today).first?.id == fromFavorite.id && store.children(of: space.favoritesContainerID).contains { $0.id == two.id },
               "a favorite's copy is a tab where it lands, and the favorite stays")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #2179
    @MainActor
    private static func reuseTabsWithinTheirSpaceAndContainer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Reuse", emoji: "🏠").id
        store.settings.tabContainersEnabled = true
        let otherSpace = store.createSpace(title: "Other", emoji: "📦").id
        let url = "https://reuse.example.test/inbox?account=1#unread"
        let source = store.createTab(url: "https://reuse.example.test/source", in: home).id
        let elsewhere = store.createTab(url: url, in: otherSpace).id
        store.settings.reuseExistingTabs = false
        expect(store.reusableTab(for: url, in: home, fresh: true) == nil, "reuse is disabled by default")
        store.settings.reuseExistingTabs = true
        expect(store.reusableTab(for: url, in: home, fresh: true) == nil, "another space's tab is not reused")
        expect(store.reusableTab(for: url, in: otherSpace, fresh: true) == elsewhere, "only the destination space is searched")

        let plain = store.createTab(url: url, in: home).id
        let work = store.tabContainers.first!
        let containerTab = store.createTab(url: url, in: home, container: work.id).id
        store.setContainer(work.id, forTabs: [source])
        expect(store.reusableTab(for: url, in: home, referrer: source) == containerTab, "a page link keeps its opener's container")
        expect(store.reusableTab(for: url, in: home, fresh: true) == plain, "the command bar does not inherit the selected tab's container")
        store.setDefaultContainer(work.id, forSpace: home)
        expect(store.reusableTab(for: url, in: home, fresh: true) == containerTab, "the command bar uses the space's default container")
        store.setContainer(nil, forTabs: [source])
        expect(store.reusableTab(for: url, in: home, referrer: source) == plain, "a link outside containers ignores the space's default")
        expect(store.reusableTab(for: url, in: home, referrer: plain) == plain, "a link to its own address reuses the source without opening a duplicate")

        let before = store.allTabs().count
        let duplicate = store.duplicateTab(plain)
        expect(duplicate != nil && store.allTabs().count == before + 1, "explicit duplication remains available")
        store.updateTab(plain, url: url + "2")
        store.archiveTab(duplicate!.id, reason: .manual)
        expect(store.reusableTab(for: url, in: home, referrer: source) == nil, "matching uses the current URL and excludes archived tabs")

        // A routed link uses the destination profile, not its source's container.
        let profile = store.createProfile(name: "Reuse profile")
        store.setProfile(profile.id, forSpace: otherSpace)
        store.setContainer(work.id, forTabs: [source])
        expect(store.reusableTab(for: url, in: otherSpace, referrer: source) == elsewhere,
               "routing to another profile drops the source's incompatible container")
        expect(store.reusableTab(for: url, in: home, fresh: true) == containerTab,
               "another profile does not change the original space's match")

        store.settings.tabContainersEnabled = false
        let withoutContainer = store.createTab(url: url, in: home, fresh: true).id
        expect(store.reusableTab(for: url, in: home, fresh: true) == withoutContainer,
               "a disabled default container is ignored just as when creating a tab")

        // Private and Blank Windows never participate, even with an exact match.
        let privateWindow = store.addIncognitoWindow(frame: nil)
        let privateSpace = privateWindow.focusedSpaceID!
        store.createTab(url: url, in: privateSpace, window: privateWindow.id)
        expect(store.reusableTab(for: url, in: privateSpace, window: privateWindow.id) == nil,
               "an incognito destination never reuses a tab")
        expect(store.reusableTab(for: url, in: home, window: privateWindow.id) == nil,
               "an incognito source window cannot reuse a normal tab")
        let blankWindow = store.addBlankWindow(frame: nil)
        store.createTab(url: url, in: blankWindow.focusedSpaceID!, window: blankWindow.id)
        expect(store.reusableTab(for: url, in: blankWindow.focusedSpaceID!, window: blankWindow.id) == nil,
               "a Blank Window keeps its existing behavior")
    }

    // promise: #1535
    /// Tab containers (#1535): a tab in one loads in the container's Chromium folder; a link's tab, a duplicate and an
    /// ⌥-drag copy stay in it, a tab from nothing has none, and removing the container puts its tabs back in the space's
    /// profile. The sidebar file keeps them.
    @MainActor
    private static func tabContainersFollowTheirTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Containers", emoji: "📦").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let mail = store.createTab(url: "https://mail.example.com/", title: "Mail", in: sid)
        let spacePath = store.profilePath(item: mail.id)
        let offered = store.containersForMenu
        expect(offered.map(\.name) == ["Personal", "Work", "Banking", "Shopping"] && store.tabContainers == offered,
               "containers are on from the start: Settings and Move to Container list Firefox's four (#1535, Victor 14 Dec)")
        expect(store.document.tabContainers == nil && store.chromiumFolders.allSatisfy { !$0.hasPrefix("Container ") },
               "untouched, the sidebar file keeps no list and no container has a folder")
        guard let work = offered.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        store.moveTabs([mail.id], to: work, offered: offered)
        expect(store.tabContainers.map(\.name) == ["Personal", "Work", "Banking", "Shopping"]
               && store.document.tabContainers?.map(\.id) == offered.map(\.id), "picking one keeps the four, now in the file")
        expect(store.container(ofItem: mail.id)?.id == work.id
               && store.profilePath(item: mail.id) == AppPaths.chromiumCache.appendingPathComponent(work.directoryName).path,
               "the tab's pages load in Work's own folder")
        expect(store.chromiumFolders.contains(work.directoryName)
               && store.chromiumProfilePaths.contains(AppPaths.chromiumCache.appendingPathComponent(work.directoryName, isDirectory: true).path),
               "and the settings Cra keeps in each profile reach it")
        let link = store.createTab(url: "https://mail.example.com/inbox", in: sid, select: false, referrer: mail.id)
        expect(store.container(ofItem: link.id)?.id == work.id, "a link's tab stays in its opener's container")
        let fresh = store.createTab(url: "https://mail.example.com/new", in: sid, select: false)
        expect(store.container(ofItem: fresh.id) == nil && store.profilePath(item: fresh.id) == spacePath, "a new tab has none")
        let copy = store.duplicateTab(mail.id)
        expect(copy.flatMap { store.container(ofItem: $0.id) }?.id == work.id, "a duplicate stays in it")
        let dragged = store.copyTab(mail.id, to: space.todayContainerID, index: 0)
        expect(dragged.flatMap { store.container(ofItem: $0.id) }?.id == work.id, "an ⌥-drag copy too")
        let reloaded = (try? JSONEncoder().encode(store.document)).flatMap { try? JSONDecoder().decode(SidebarDocument.self, from: $0) }
        expect(reloaded?.tabContainers?.map(\.id) == store.tabContainers.map(\.id)
               && reloaded?.items.first { $0.id == mail.id }?.tab?.containerID == work.id, "the sidebar file keeps them")
        store.setContainer(nil, forTabs: [link.id])
        expect(store.container(ofItem: link.id) == nil && store.profilePath(item: link.id) == spacePath, "No Container takes a tab out")
        let travel = store.addContainer(name: "  ", color: .turquoise)
        expect(travel.name == "Container" && store.tabContainers.last?.id == travel.id, "New Container with no name is \"Container\"")
        var renamed = travel
        renamed.name = "Travel"
        renamed.color = .purple
        store.updateContainer(renamed)
        expect(store.container(travel.id)?.name == "Travel" && store.container(travel.id)?.color == .purple, "Settings renames and recolours it")
        store.removeContainer(work.id)
        expect(store.container(ofItem: mail.id) == nil && store.profilePath(item: mail.id) == spacePath
               && !store.tabContainers.contains { $0.id == work.id },
               "removing the container puts its tabs back in the space's profile")
        for c in store.tabContainers { store.removeContainer(c.id) }
        let emptied = (try? JSONEncoder().encode(store.document)).flatMap { try? JSONDecoder().decode(SidebarDocument.self, from: $0) }
        expect(emptied?.tabContainers == [] && TabContainerRule.shown(saved: emptied?.tabContainers).isEmpty,
               "with every container removed the list stays empty after a relaunch; the starters don't come back")
    }

    // promise: #1751 #1752
    /// A link a container's tab opens in Split View (an ⌥-click, Open Link in Split View, a middle click in a split) is a
    /// pane in the same container, as a ⌘-click's tab is. The pane had none: an ⌥-click's page loaded in the space's
    /// profile, signed in to another account (#1751), and a middle click's page, which keeps its opener's folder, sat on
    /// a row that showed no container (#1752). Toni Biočić's tests on Cra 1.0 (Discussion #1749).
    @MainActor
    private static func aSplitPaneALinkOpensStaysInItsContainer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Split", emoji: "🪟").id
        let mail = store.createTab(url: "https://mail.example.com/", title: "Mail", in: sid)
        guard let work = store.containersForMenu.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        store.moveTabs([mail.id], to: work, offered: store.containersForMenu)
        guard let pane = store.openLinkInSplit("https://mail.example.com/inbox", from: mail.id) else {
            return expect(false, "the link opens in a pane beside the tab")
        }
        expect(store.container(ofItem: pane.id)?.id == work.id
               && store.profilePath(item: pane.id) == store.profilePath(item: mail.id),
               "the pane is in the tab's container and loads in its folder")
        guard let next = store.openLinkInSplit("https://mail.example.com/sent", from: pane.id) else {
            return expect(false, "a link in that pane opens another pane")
        }
        expect(store.container(ofItem: next.id)?.id == work.id, "and a pane that pane opens stays in it too")
        let plain = store.createTab(url: "https://example.com/", in: sid)
        let plainPane = store.openLinkInSplit("https://example.com/next", from: plain.id)
        expect(plainPane.flatMap { store.container(ofItem: $0.id) } == nil, "a tab in no container opens a pane in none")
        let agentBesidePlain = store.openLinkInSplit("https://example.com/agent", from: plain.id, byPage: false)
        let agentBesideMail = store.openLinkInSplit("https://example.com/agent2", from: mail.id, byPage: false)
        expect(agentBesidePlain != nil && agentBesideMail.flatMap { store.container(ofItem: $0.id) } == nil,
               "an agent's page beside a tab (MCP tab_open's splitWith) is no link of the tab's: it has none")
        let empty = store.addEmptyPane(nextTo: mail.id)
        expect(empty.flatMap { store.container(ofItem: $0.id) } == nil, "an empty pane the person adds (⌘T in a split) has none")
    }

    // promise: #1535
    /// A container is one Chromium folder for every space, so its logins are the same in each (Victor, 15 Dec 2026, after
    /// Macstein23's 1Password ask on Discord: the container gets the profiles' extensions in that one folder). Since way 3
    /// (Discussion #1749, Victor 16 Dec 2026) only spaces on Default have containers, so that is every space on Default.
    /// Removing the container deletes it.
    @MainActor
    private static func tabContainersShareTheirLoginsAcrossSpaces() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let side = store.createSpace(title: "Side", emoji: "🎲").id
        guard let work = store.containersForMenu.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        let here = store.createTab(url: "https://mail.example.com/", in: home)
        let there = store.createTab(url: "https://mail.example.com/", in: side)
        store.setContainer(work.id, forTabs: [here.id, there.id])
        let path = AppPaths.chromiumCache.appendingPathComponent(work.directoryName, isDirectory: true).path
        expect(store.profilePath(item: here.id) == path && store.profilePath(item: there.id) == path,
               "Work in two spaces on Default: the same folder, so the same logins")
        expect(store.chromiumFolders.filter(ChromiumProfileFolder.isContainer).contains(work.directoryName)
               && store.chromiumFolders.filter { $0.hasPrefix(work.directoryName) }.count == 1,
               "the settings Cra keeps in each folder (and the containers' extensions) reach its one folder")
        store.removeContainer(work.id)
        expect(Set(JSONStore<[String]>("deleted-profiles.json").load(or: { [] })).contains(work.directoryName),
               "removing a container deletes its folder")
    }

    // promise: #1943
    /// Deleting the space a window shows takes the window to the space on its left, as Arc does (ikoshura's videos);
    /// Cra went to the first space. The first space has nothing on its left, so its window goes to the next one.
    @MainActor
    private static func deletingTheShownSpaceShowsTheOneOnItsLeft() {
        let store = AppComposition(clock: ManualScheduler()).store
        let a = store.createSpace(title: "A", emoji: "🅰️").id
        let b = store.createSpace(title: "B", emoji: "🅱️").id
        let c = store.createSpace(title: "C", emoji: "🌊").id
        let d = store.createSpace(title: "D", emoji: "🌲").id
        store.focusSpace(c)
        store.deleteSpace(c)
        expect(store.focusedSpaceID == b, "deleting C, shown, shows B on its left, not the first space")
        store.focusSpace(a)
        store.deleteSpace(d)
        expect(store.focusedSpaceID == a, "deleting a space the window doesn't show leaves the window where it is")
        let first = store.spaceOrder[0]
        store.focusSpace(first)
        store.deleteSpace(first)
        expect(store.focusedSpaceID == store.spaceOrder[0], "deleting the first space, shown, shows the one that comes first now")
    }

    /// A space on Default picks a default container (Discussion #1749, YamauchiT, Victor 17 Dec 2026): a tab from nothing opens
    /// in it, a tab opened from another keeps that one's, a space on a profile takes none, and removing the container clears it.
    @MainActor
    private static func aSpaceOpensNewTabsInItsDefaultContainer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let side = store.createSpace(title: "Side", emoji: "🎲").id
        store.setProfile(store.createProfile(name: "Acme").id, forSpace: side)
        guard let work = store.containersForMenu.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        let before = store.createTab(url: "https://mail.example.com/", in: home, fresh: true)
        store.setDefaultContainer(work.id, forSpace: home)
        expect(store.space(home)?.defaultContainerID == work.id && store.document.tabContainers != nil,
               "Home takes Work, and the containers list is saved now one is in use")
        expect(store.container(ofItem: before.id) == nil, "a tab already open stays where it is")
        let fresh = store.createTab(url: "https://mail.example.com/", in: home, fresh: true)
        expect(store.container(ofItem: fresh.id)?.id == work.id
               && store.profilePath(item: fresh.id) != store.profilePath(item: before.id), "a tab from nothing opens in Work's folder")
        let link = store.createTab(url: "https://mail.example.com/inbox", in: home, select: false, referrer: before.id)
        expect(store.container(ofItem: link.id) == nil, "a link from a tab in none stays in none")
        let copy = store.duplicateTab(before.id)
        expect(copy.map { store.container(ofItem: $0.id) == nil } == true, "a duplicate keeps its tab's none")
        store.setDefaultContainer(work.id, forSpace: side)
        expect(store.space(side)?.defaultContainerID == nil, "a space on a profile takes no default container")
        expect(store.container(ofItem: store.createTab(url: "https://mail.example.com/", in: side, fresh: true).id) == nil,
               "and its new tabs take its profile")
        store.removeContainer(work.id)
        expect(store.space(home)?.defaultContainerID == nil, "removing Work leaves Home with none")
        expect(store.container(ofItem: store.createTab(url: "https://mail.example.com/", in: home, fresh: true).id) == nil,
               "and its new tabs open in none")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Each space uses a profile or containers, never both (Discussion #1749, Toni's way 3, Victor 16 Dec 2026): a space on
    /// a profile has no containers, a tab that lands in one takes its profile, a tab opened straight into a container goes
    /// to a space on Default (one is made when there is none), and a profile space with container tabs is asked about them.
    @MainActor
    private static func aSpaceUsesAProfileOrContainers() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let acme = store.createProfile(name: "Acme")
        let side = store.createSpace(title: "Side", emoji: "🎲").id
        store.setProfile(acme.id, forSpace: side)
        guard let work = store.containersForMenu.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        // Each profile has its own (#2012): both offer containers, the profile space only Acme's, so Work stays out of it.
        expect(store.offersContainers(space: home) && store.offersContainers(space: side), "every space offers its profile's containers")
        let mail = store.createTab(url: "https://mail.example.com/", in: home)
        store.setContainer(work.id, forTabs: [mail.id])
        let there = store.createTab(url: "https://mail.example.com/", in: side)
        store.setContainer(work.id, forTabs: [there.id])
        expect(store.container(ofItem: mail.id)?.id == work.id && store.container(ofItem: there.id) == nil,
               "Move to Container puts a Default space's tab in Work and leaves a profile space's tab out")
        let link = store.createTab(url: "https://mail.example.com/inbox", in: side, select: false, referrer: mail.id)
        expect(store.container(ofItem: link.id) == nil && store.profilePath(item: link.id) == store.profilePath(item: there.id),
               "a Work tab's link opened in the profile space takes its profile")
        let routed = store.createTab(url: "https://mail.example.com/routed", in: home, select: false, referrer: mail.id)
        expect(store.container(ofItem: routed.id)?.id == work.id, "in the space on Default it stays in Work")
        store.rerouteTab(routed.id, toSpace: side, window: nil)
        expect(store.spaceID(ofItem: routed.id) == side && store.container(ofItem: routed.id) == nil,
               "Air Traffic Control sending it to the profile space takes it out of Work")
        expect(store.spaceForContainerTab(window: nil, make: false) != nil, "a container link has a space on Default to go to")
        expect(!store.asksAboutContainerTabs(inSpace: home) && !store.asksAboutContainerTabs(inSpace: side),
               "nobody is asked while each space holds only its own kind of tab")
        // Home gets a profile too (rule 4): it asks, and Move makes a space on Default, there being none left.
        for s in store.orderedSpaces where s.id != home { store.setProfile(acme.id, forSpace: s.id) }
        let spacesBefore = store.orderedSpaces.count
        store.setProfile(acme.id, forSpace: home)
        expect(store.asksAboutContainerTabs(inSpace: home) && store.containerTabs(inSpace: home) == [mail.id],
               "a Default space with a Work tab that gets a profile asks about it")
        store.containerQuestionAsked.insert(home)
        expect(!store.asksAboutContainerTabs(inSpace: home), "once a session")
        guard let target = store.moveContainerTabs(ofSpace: home, window: nil) else { return expect(false, "Move finds a space") }
        expect(store.orderedSpaces.count == spacesBefore + 1 && store.space(target)?.title == "Containers"
               && store.space(target)?.profileID == nil, "with no space on Default left, one named Containers is made")
        expect(store.spaceID(ofItem: mail.id) == target && store.container(ofItem: mail.id)?.id == work.id
               && store.containerTabs(inSpace: home).isEmpty, "the tab goes there and keeps Work, sign-ins and all")
        // Keep: a profile space's 1.0 container tab leaves its container.
        let old = store.createTab(url: "https://bank.example.com/", in: target)
        store.setContainer(work.id, forTabs: [old.id])
        store.setProfile(acme.id, forSpace: target)
        expect(store.asksAboutContainerTabs(inSpace: target) && store.spaceForContainerTab(window: nil, make: false) == nil,
               "every space on a profile: asked, with no space on Default to name")
        store.keepContainerTabs(inSpace: target)
        expect(store.containerTabs(inSpace: target).isEmpty && store.container(ofItem: old.id) == nil
               && !store.asksAboutContainerTabs(inSpace: target), "Keep takes them out of their containers, so it never asks again")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// A container tab the person drags or moves into a space on a profile keeps its container until they answer the same
    /// question a 1.0 setup gets, at once and whichever space the window shows (Victor 16 Dec 2026, Discussion #1749): move
    /// it to a space on Default, or keep it here out of its container. Air Traffic Control asks nothing: its link takes the
    /// space's profile, as Toni asked.
    @MainActor
    private static func aContainerTabMovedIntoAProfileSpaceAsks() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let acme = store.createProfile(name: "Acme")
        let side = store.createSpace(title: "Side", emoji: "🎲", focus: false).id
        store.setProfile(acme.id, forSpace: side)
        guard let work = store.containersForMenu.first(where: { $0.name == "Work" }) else { return expect(false, "Work is offered") }
        let mail = store.createTab(url: "https://mail.example.com/", in: home)
        store.setContainer(work.id, forTabs: [mail.id])
        store.containerQuestionAsked.insert(side)
        store.moveTabs([mail.id], toSpace: side)
        expect(store.spaceID(ofItem: mail.id) == side && store.container(ofItem: mail.id)?.id == work.id,
               "dragged into the profile space, the tab keeps Work until the person answers")
        expect(store.asksAboutContainerTabs(inSpace: side), "and the space asks, even if it was asked about before this session")
        expect(store.focusedSpaceID(window: nil) == home && store.spaceToAskAboutContainers(window: nil) == side,
               "at once, from the window that stays on Home")
        store.containerQuestionAsked.insert(side)
        store.containerQuestionDue.remove(side)
        expect(store.spaceToAskAboutContainers(window: nil) == nil, "asked, it isn't due any more")
        guard let back = store.moveContainerTabs(ofSpace: side, window: nil) else { return expect(false, "Move finds a space") }
        expect(back == home && store.container(ofItem: mail.id)?.id == work.id, "Move to a space on Default takes it back to Home, in Work")
        // Air Traffic Control: no question, the link takes the profile.
        let link = store.createTab(url: "https://mail.example.com/routed", in: home, select: false, referrer: mail.id)
        store.rerouteTab(link.id, toSpace: side, window: nil)
        expect(store.spaceID(ofItem: link.id) == side && store.container(ofItem: link.id) == nil
               && store.spaceToAskAboutContainers(window: nil) == nil, "a routed link takes Side's profile, unasked")
    }

    // promise: #600
    /// Arc's Duplicate on a tab's, a favorite's and a split's menu (#600), checked in Arc 1.173.1:
    /// the copy goes right after the original, in the same list (a pinned tab's copy is pinned), and
    /// stays in the background. A favorite's copy is a Today tab where new tabs go, not a favorite. A
    /// split comes back whole: each pane's page in order, its orientation and sizes. Duplicate on one
    /// pane of a split puts a copy of that page below the split, not a pane more inside it. `select`
    /// opens the copy (the folder preview's Duplicate).
    @MainActor
    private static func duplicateFavoritesAndSplits() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Duplicates", emoji: "🐑").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }
        let mail = store.createTab(url: "https://example.com/mail", title: "Mail", in: sid, select: false)
        let other = store.createTab(url: "https://example.com/other", title: "Other", in: sid, select: false)
        store.addToFavorites(mail.id, in: sid)
        store.addToFavorites(other.id, in: sid)
        let open = store.createTab(url: "https://example.com/open", title: "Open", in: sid)
        guard let copy = store.duplicateTab(mail.id) else { return expect(false, "a favorite duplicates") }
        expect(store.children(of: space.favoritesContainerID).map(\.id) == [mail.id, other.id],
               "a favorite's copy is no favorite (#600)")
        expect(store.children(of: space.todayContainerID).first?.id == copy.id && copy.tab?.url == "https://example.com/mail",
               "it is a Today tab of the same page, where new tabs go, as in Arc")
        expect(store.selectedTabID == open.id, "and it stays in the background")
        expect(store.item(copy.id)?.isUnread == false && store.item(copy.id)?.tab?.timeLastActiveAt == nil,
               "saved read, with no unread dot, and not among ⌃Tab's recent tabs, as Arc saves its copies")

        guard let tabCopy = store.duplicateTab(open.id) else { return expect(false, "a tab duplicates") }
        let today = store.children(of: space.todayContainerID).map(\.id)
        expect(today.firstIndex(of: tabCopy.id) == today.firstIndex(of: open.id).map { $0 + 1 } && store.selectedTabID == open.id,
               "a Today tab's copy is right after it, and the open tab stays open")
        expect(store.item(tabCopy.id)?.isUnread == false, "with no unread dot")
        let pinned = store.createTab(url: "https://example.com/pinned", in: sid, pinned: true, select: false)
        guard let pinnedCopy = store.duplicateTab(pinned.id) else { return expect(false, "a pinned tab duplicates") }
        expect(store.children(of: space.pinnedContainerID).map(\.id).suffix(2) == [pinned.id, pinnedCopy.id] && store.isPinned(pinnedCopy.id),
               "a pinned tab's copy is pinned, right after it")
        guard let opened = store.duplicateTab(open.id, select: true) else { return expect(false, "Duplicate Tab duplicates") }
        expect(store.selectedTabID == opened.id, "select opens the copy (the folder preview's Duplicate)")

        let left = store.createTab(url: "https://example.com/left", title: "Left", in: sid)
        let right = store.createTab(url: "https://example.com/right", title: "Right", in: sid)
        guard let split = store.createSplit(with: [left.id, right.id]) else { return expect(false, "the split is made") }
        store.flipSplitOrientation(split.id)
        store.setSplitWidthFactors(split.id, [left.id: 0.7, right.id: 0.3])
        store.selectTab(right.id)
        guard let twin = store.duplicateSplit(split.id), let twinData = twin.split else { return expect(false, "a split duplicates (#600)") }
        let rows = store.children(of: space.todayContainerID).map(\.id)
        expect(rows.firstIndex(of: twin.id) == rows.firstIndex(of: split.id).map { $0 + 1 }, "the split's copy goes right after it")
        let panes = twin.children.compactMap { store.item($0)?.tab?.url }
        expect(panes == ["https://example.com/left", "https://example.com/right"] && Set(twin.children).isDisjoint(with: [left.id, right.id]),
               "with a new tab for each pane's page, in order")
        expect(twinData.orientation == .vertical && twinData.widthFactors[twin.children[0]] == 0.7 && twinData.widthFactors[twin.children[1]] == 0.3,
               "the split's orientation and sizes come along")
        expect(store.selectedTabID == right.id && store.item(split.id)?.children == [left.id, right.id],
               "the original split stays open with its panes")
        expect(twin.children.allSatisfy { store.item($0)?.isUnread == false && store.item($0)?.tab?.timeLastActiveAt == nil },
               "its panes are saved read too")

        guard let paneCopy = store.duplicateTab(left.id) else { return expect(false, "a pane duplicates") }
        let after = store.children(of: space.todayContainerID).map(\.id)
        expect(store.item(split.id)?.children == [left.id, right.id] && store.splitContaining(paneCopy.id) == nil
               && after.firstIndex(of: paneCopy.id) == after.firstIndex(of: split.id).map { $0 + 1 },
               "Duplicate on a split's pane leaves the split as it was and puts the page's copy right below it")

        let pinnedLeft = store.createTab(url: "https://example.com/pl", in: sid, pinned: true, select: false)
        let pinnedRight = store.createTab(url: "https://example.com/pr", in: sid, pinned: true, select: false)
        guard let pinnedSplit = store.createSplit(with: [pinnedLeft.id, pinnedRight.id], inPlace: true),
              let pinnedTwin = store.duplicateSplit(pinnedSplit.id) else { return expect(false, "a pinned split duplicates") }
        expect(store.children(of: space.pinnedContainerID).map(\.id).suffix(2) == [pinnedSplit.id, pinnedTwin.id]
               && pinnedTwin.children.allSatisfy(store.isPinned), "a pinned split's copy is pinned, right after it")

        store.addToFavorites(pinnedSplit.id, in: sid)
        guard store.isFavorite(pinnedSplit.id), let favoriteTwin = store.duplicateSplit(pinnedSplit.id) else { return expect(false, "a favorite split duplicates") }
        expect(store.children(of: space.todayContainerID).first?.id == favoriteTwin.id && !store.isFavorite(favoriteTwin.id),
               "a favorite split's copy is a Today split, as a favorite tab's is")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #2376
    /// Duplicating a renamed tab preserves its custom name across Today, pinned, folder, favorite,
    /// split-pane, and foreground copies, while leaving unrenamed tabs on their page title (#2376).
    @MainActor
    private static func duplicateRenamedTabKeepsCustomName() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Renamed Duplicates", emoji: "🏷️").id
        guard let space = store.space(sid) else { return expect(false, "the space is made") }

        let regular = store.createTab(url: "https://example.com/regular", title: "Regular Page", in: sid)
        store.rename(regular.id, to: "Custom Regular")
        guard let bgCopy = store.duplicateTab(regular.id) else { return expect(false, "a renamed Today tab duplicates") }
        expect(bgCopy.title == "Custom Regular" && bgCopy.displayTitle == "Custom Regular",
               "a background duplicate keeps the tab's custom name (#2376)")
        expect(bgCopy.tab?.savedTitle == "Regular Page", "the duplicate still carries the underlying page title")
        expect(store.selectedTabID == regular.id && !bgCopy.isUnread && bgCopy.tab?.timeLastActiveAt == nil,
               "the background duplicate stays unselected and read")

        guard let fgCopy = store.duplicateTab(regular.id, select: true) else { return expect(false, "a renamed tab duplicates in front") }
        expect(fgCopy.title == "Custom Regular" && fgCopy.displayTitle == "Custom Regular"
               && store.item(fgCopy.id)?.title == "Custom Regular" && store.selectedTabID == fgCopy.id,
               "a foreground duplicate returns and stores the custom name (#2376)")

        // Later page title updates on the duplicate keep the custom name, and clearing it affects only the duplicate.
        store.updateTab(bgCopy.id, title: "Updated Page")
        expect(store.item(bgCopy.id)?.title == "Custom Regular"
               && store.item(bgCopy.id)?.displayTitle == "Custom Regular"
               && store.item(bgCopy.id)?.tab?.savedTitle == "Updated Page",
               "a page title update on the duplicate does not overwrite its custom name")
        store.rename(bgCopy.id, to: nil)
        expect(store.item(bgCopy.id)?.title == nil && store.item(bgCopy.id)?.displayTitle == "Updated Page"
               && store.item(regular.id)?.title == "Custom Regular",
               "clearing the duplicate's custom name leaves the original tab's custom name untouched")

        let pinned = store.createTab(url: "https://example.com/pinned", title: "Pinned Page", in: sid, pinned: true, select: false)
        store.rename(pinned.id, to: "Custom Pinned")
        guard let pinnedCopy = store.duplicateTab(pinned.id) else { return expect(false, "a renamed pinned tab duplicates") }
        expect(pinnedCopy.title == "Custom Pinned" && pinnedCopy.displayTitle == "Custom Pinned" && store.isPinned(pinnedCopy.id),
               "a renamed pinned tab's duplicate keeps its custom name (#2376)")

        let folder = store.createFolder(named: "Work", in: space.pinnedContainerID)
        let folderTab = store.createTab(url: "https://example.com/folder", title: "Folder Page", in: sid, select: false, parent: folder.id)
        store.rename(folderTab.id, to: "Custom Folder Tab")
        guard let folderCopy = store.duplicateTab(folderTab.id) else { return expect(false, "a renamed folder tab duplicates") }
        expect(folderCopy.title == "Custom Folder Tab" && folderCopy.parentID == folder.id,
               "a renamed tab in a folder duplicates with its custom name (#2376)")

        let favorite = store.createTab(url: "https://example.com/fav", title: "Fav Page", in: sid, select: false)
        store.addToFavorites(favorite.id, in: sid)
        store.rename(favorite.id, to: "Custom Favorite")
        guard let favCopy = store.duplicateTab(favorite.id) else { return expect(false, "a renamed favorite duplicates") }
        expect(favCopy.title == "Custom Favorite" && favCopy.displayTitle == "Custom Favorite" && !store.isFavorite(favCopy.id),
               "a renamed favorite's Today duplicate keeps its custom name (#2376)")

        let left = store.createTab(url: "https://example.com/left", title: "Left Page", in: sid)
        let right = store.createTab(url: "https://example.com/right", title: "Right Page", in: sid)
        guard store.createSplit(with: [left.id, right.id]) != nil else { return expect(false, "the split is made") }
        store.rename(left.id, to: "Custom Pane")
        guard let paneCopy = store.duplicateTab(left.id) else { return expect(false, "a renamed split pane duplicates") }
        expect(paneCopy.title == "Custom Pane" && paneCopy.displayTitle == "Custom Pane",
               "a renamed split pane's duplicate keeps its custom name (#2376)")

        let plain = store.createTab(url: "https://example.com/plain", title: "Plain Page", in: sid, select: false)
        guard let plainCopy = store.duplicateTab(plain.id) else { return expect(false, "an unrenamed tab duplicates") }
        expect(plainCopy.title == nil && plainCopy.displayTitle == "Plain Page",
               "an unrenamed tab's duplicate keeps nil custom title")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #2 #4
    /// ⌘N (#2): a new window opens on the space in use, every window lists the same tabs, and
    /// each window shows a space of its own. A tab open in two windows stays selected in both (#4).
    @MainActor
    private static func windowsShareTheSidebar() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Windows Home", emoji: "🏠").id
        let work = store.createSpace(title: "Windows Work", emoji: "💼", focus: false).id
        let first = store.activeWindowID
        let tab = store.createTab(url: "https://example.com/both-windows", in: home, window: first)
        let second = store.addWindow(spaceID: store.focusedSpaceID(window: first), frame: nil).id
        expect(store.focusedSpaceID(window: second) == home, "a new window opens on the space in use")
        let made = store.createTab(url: "https://example.com/second-window", window: second)
        let today = store.space(home)!.todayContainerID
        expect(store.spaceID(ofItem: made.id) == home && store.tabs(under: today).map(\.id).contains(made.id),
               "a tab opened in the new window is in the space's Today, which the first window shows too")
        store.selectTab(tab.id, window: second)
        expect(store.selectedTabID(in: home, window: second) == tab.id && store.selectedTabID(in: home, window: first) == tab.id,
               "a tab opened in the second window stays selected in the first (#4)")
        store.focusSpace(work, window: second)
        expect(store.focusedSpaceID(window: second) == work && store.focusedSpaceID(window: first) == home
               && store.selectedTabID(in: home, window: first) == tab.id, "each window shows a space of its own")
        store.removeWindow(second)
        expect(store.item(tab.id) != nil && store.item(made.id) != nil, "closing a window keeps the tabs")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #614
    /// Clear Today, auto-archive, deleting a space and Archive Tabs Above/Below archived tab by tab, each
    /// with a full touch() (the document copied, empty groups pruned, a save): quadratic at 5,000 tabs.
    /// A batch is one change, with the archive in the order one-by-one archiving gave.
    @MainActor
    private static func clearTodayArchivesInOnePass() {
        let store = SidebarStore(clock: ManualScheduler())
        let sid = store.focusedSpaceID
        let ids = (0..<50).map { store.createTab(url: "https://example.com/batch/\($0)", select: false).id }
        let shown = store.createTab(url: "https://example.com/shown").id
        let before = store.revision
        store.clearToday(sid, playing: [])
        expect(store.revision == before + 1, "Clear Today on 50 tabs is one change to the sidebar (#614), was \(store.revision - before)")
        // (The store may have loaded tabs an earlier test saved; they're archived too.)
        expect(Set(store.archive.map(\.id)).isSuperset(of: ids) && ids.allSatisfy { store.item($0) == nil } && store.item(shown) != nil,
               "the 50 tabs are archived, the one on screen stays")
        // The order sequential archiving gave: each went in at the top.
        let sequential = SidebarStore(clock: ManualScheduler())
        let again = (0..<3).map { sequential.createTab(url: "https://example.com/one/\($0)", select: false).id }
        for id in again { sequential.archiveTab(id, reason: .manual) }
        let batch = SidebarStore(clock: ManualScheduler())
        let lot = (0..<3).map { batch.createTab(url: "https://example.com/lot/\($0)", select: false).id }
        batch.archiveTabs(lot, reason: .manual)
        let one = sequential.archive.prefix(3).map { again.firstIndex(of: $0.id) ?? -1 }
        let many = batch.archive.prefix(3).map { lot.firstIndex(of: $0.id) ?? -1 }
        expect(one == many && one == [2, 1, 0], "a batch archives in the order one-by-one archiving did (\(one) vs \(many))")
    }

    // promise: #1199
    /// Two users of one Mac through OneDrive (Discord #help, 4 Dec): the first pinned two tabs and turned on a setting,
    /// and wrote a bundle at every change, more than SyncHistory.limit; the second, whose folder hadn't brought any of
    /// it yet, wrote from the bundle both had before. That bundle had no base on the first Mac any more and replaced its
    /// sidebar and settings whole. Now the bundle both Macs had outlasts the limit, so the merge keeps both Macs'
    /// changes and a tab closed on the second goes on the first too (`exchanged`). With no bundle in common (the second
    /// never wrote between), nothing here is lost: the two are put together and nothing is deleted.
    @MainActor
    private static func syncKeepsChangesHereWhenTheOtherMacWroteFromAnOlderBundle(exchanged: Bool) {
        let what = "older bundle (\(exchanged ? "after an exchange" : "no bundle in common"))"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        let delayed = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: delayed) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA)
        let shared = a.createTab(url: "https://example.com/shared", title: "Shared")
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "MacBook Pro", deviceID: "user-1")
        expect(syncA.enable(folder: folder) == .synced, "\(what): the first user writes its bundle")
        let b = SidebarStore(clock: clockB)
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook Pro", deviceID: "user-2")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "\(what): the second user finds the bundle") }
        syncB.useRemote()
        if exchanged {
            clockB.advance(by: 10)
            let fromB = b.createTab(url: "https://example.com/from-b", title: "From B")
            syncB.poll()
            clockA.advance(by: 10)
            syncA.poll()
            expect(a.item(fromB.id) != nil, "\(what): the second user's tab reaches the first")
        }
        // What the second user's folder holds from here on: OneDrive brings it nothing for hours.
        let bundle = folder.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        try? FileManager.default.copyItem(at: bundle, to: delayed)

        clockA.advance(by: 20)
        let pins = [a.createTab(url: "https://example.com/pin-1", title: "Pin 1", pinned: true),
                    a.createTab(url: "https://example.com/pin-2", title: "Pin 2", pinned: true)]
        a.settings.fadeUnloadedPinnedTabs = true
        syncA.poll()
        var busy: [UUID] = []
        for i in 0..<(SyncHistory.limit + 4) {
            clockA.advance(by: 30)
            busy.append(a.createTab(url: "https://example.com/busy-\(i)", title: "Busy \(i)").id)
            syncA.poll()
        }

        try? FileManager.default.removeItem(at: bundle)
        try? FileManager.default.copyItem(at: delayed, to: bundle)
        clockB.advance(by: 3600)
        b.archiveTab(shared.id, reason: .manual)
        syncB.poll()
        clockA.advance(by: 3600)
        syncA.poll()
        expect(pins.allSatisfy { a.item($0.id) != nil }, "\(what): the first user's new pinned tabs stay")
        expect(a.settings.fadeUnloadedPinnedTabs, "\(what): and the setting it turned on stays on")
        expect(busy.allSatisfy { a.item($0) != nil }, "\(what): and every tab opened there since")
        if exchanged { expect(a.item(shared.id) == nil, "\(what): the tab the second user closed goes on the first too") }
        expect(a.integrityProblems().isEmpty, "\(what): the first user's sidebar is sound: \(a.integrityProblems())")
        clockB.advance(by: 60)
        syncB.poll()
        expect(pins.allSatisfy { b.item($0.id) != nil } && b.settings.fadeUnloadedPinnedTabs,
               "\(what): the pins and the setting reach the second user with the next bundle")
        syncA.disable()
        syncB.disable()
    }

    /// Two macOS users on one MacBook, each with its own Cra and the same folder synced by OneDrive (Discord #help,
    /// 30 Nov): the hardware alone named both, so each took the other's bundle for its own and wrote over it. Now the
    /// second user is asked about the first's bundle and the two keep each other's changes. A bundle an older Cra wrote
    /// here, under the hardware alone, stays this Mac's own after the update; the other user's is applied.
    @MainActor
    private static func twoUsersOfOneMacSync() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hw = "6B29FC40-CA47-1067-B31D-00DD010662DA"
        let clockW = ManualScheduler(), clockP = ManualScheduler(now: clockW.now)
        let work = SidebarStore(clock: clockW), personal = SidebarStore(clock: clockP)
        _ = work.createSpace(title: "Work Space", emoji: "💼")
        let syncW = SettingsSyncService(store: work, clock: clockW, device: "MacBook Pro", hardware: (hw, 501))
        let syncP = SettingsSyncService(store: personal, clock: clockP, device: "MacBook Pro", hardware: (hw, 502))
        expect(syncW.deviceID != syncP.deviceID, "two users of one Mac are two devices in the folder")
        expect(syncW.enable(folder: folder) == .synced, "the first user writes its bundle")
        guard case .bundleFound = syncP.enable(folder: folder) else {
            return expect(false, "the second user of the same Mac is asked about the first's bundle, not handed it as its own")
        }
        syncP.useRemote()
        expect(personal.orderedSpaces.map(\.title).contains("Work Space"), "and takes its sidebar")
        clockW.advance(by: 10); clockP.advance(by: 10)
        _ = personal.createSpace(title: "Personal Later", emoji: "🏠", focus: false)
        syncP.poll()
        syncW.poll()
        expect(work.orderedSpaces.map(\.title).contains("Personal Later"), "a space made by the second user reaches the first")
        clockW.advance(by: 10); clockP.advance(by: 10)
        _ = work.createSpace(title: "Work Later", emoji: "🕐", focus: false)
        syncW.poll()
        syncP.poll()
        expect(personal.orderedSpaces.map(\.title).contains("Work Later"), "and one made by the first reaches the second")
        syncW.disable()
        syncP.disable()

        // After the update: a Mac's last bundle in the folder names the hardware alone.
        let upgraded = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: upgraded, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: upgraded) }
        let mac = SidebarStore(clock: clockW)
        let older = SettingsSyncService(store: mac, clock: clockW, device: "MacBook Pro",
                                        deviceID: SettingsSyncService.deviceID(seed: SettingsSync.legacyDeviceSeed(hardwareUUID: hw)))
        expect(older.enable(folder: upgraded) == .synced, "an older Cra wrote its bundle under the hardware alone")
        older.flushSaves()
        clockW.advance(by: 10)
        let updated = SettingsSyncService(store: mac, clock: clockW, device: "MacBook Pro", hardware: (hw, 501))
        let known = updated.otherDevices
        let revision = mac.revision
        updated.poll()
        expect(updated.isEnabled && updated.otherDevices == known && mac.revision == revision,
               "the updated Cra knows its own last bundle and doesn't apply it")
        older.disable()
        updated.disable()
    }

    /// Two Macs on one sync folder: the second takes the first's sidebar, a change on either reaches
    /// the other on its next look, a Mac never applies its own write, a half-synced bundle waits.
    @MainActor
    private static func settingsSync() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = AppComposition(clock: clockA).store
        _ = a.createSpace(title: "Studio Space", emoji: "🎛️")
        a.settings.searchEngine = .kagi
        a.settings.setDownloadLocation(DownloadLocation(folder: "/Volumes/Studio"), profileID: nil)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle at once")
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        expect(FileManager.default.fileExists(atPath: bundle.appendingPathComponent(SettingsSync.manifestName).path)
               && FileManager.default.fileExists(atPath: bundle.appendingPathComponent(SettingsSync.sidebarName).path),
               "the bundle sits in a Cra folder inside the chosen one")
        expect(syncA.isEnabled && syncA.lastSync == clockA.now, "sync is on and dated by the app's clock")
        let relaunched = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(relaunched.folder?.standardizedFileURL == bundle.standardizedFileURL,
               "after a relaunch the bundle still goes to the Cra folder, never over the chosen folder's own files")
        try? FileManager.default.removeItem(at: bundle)
        syncA.poll()
        expect(FileManager.default.fileExists(atPath: bundle.appendingPathComponent(SettingsSync.manifestName).path),
               "a Cra folder deleted from the provider is written again on the next look")

        // The second Mac starts with no sidebar of its own. Both stores share this process's data folder, and the first
        // one's save lands 0.4 s after its change: on a slow CI runner that was before this store read the folder.
        a.flushSaves()
        try? FileManager.default.removeItem(at: AppPaths.file("sidebar.json"))
        let b = SidebarStore(clock: clockB)
        b.settings.setDownloadLocation(DownloadLocation(askWhereToSave: true), profileID: nil)
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        var reloads = 0
        syncB.keybindingsChanged = { reloads += 1 }
        guard case .bundleFound(let found) = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked about the bundle it finds") }
        expect(found.device == "Studio" && found.spaces == a.orderedSpaces.count, "the question names the other Mac and its spaces")
        expect(!syncB.isEnabled && !b.orderedSpaces.map(\.title).contains("Studio Space"), "nothing is applied before the answer")
        syncB.useRemote()
        expect(b.orderedSpaces.map(\.title) == a.orderedSpaces.map(\.title), "Use That Sidebar: the second Mac shows the first's spaces")
        expect(b.settings.searchEngine == .kagi, "and its settings")
        expect(b.settings.downloadLocation(profileID: nil).askWhereToSave, "but keeps its own download folder")
        expect(reloads == 1 && syncB.otherDevices == ["Studio"], "shortcuts are read again and the other Mac is listed")
        expect(b.integrityProblems().isEmpty, "the applied sidebar is sound")

        let own = SettingsSyncService(store: b, clock: clockB).deviceID
        expect(own.count == 32 && own == SettingsSyncService(store: a, clock: clockA).deviceID
               && own != SettingsSyncService.deviceID(seed: SettingsSync.legacyDeviceSeed(hardwareUUID: "6B29FC40-CA47-1067-B31D-00DD010662DA")),
               "a Mac is known in the folder by a hash of its hardware and user, the same each launch")
        // Migration Assistant gives the new Mac the old one's name: the two still sync.
        let twin = SidebarStore(clock: ManualScheduler(now: clockA.now))
        let syncTwin = SettingsSyncService(store: twin, clock: clockA, device: "Studio", deviceID: "studio-new")
        guard case .bundleFound = syncTwin.enable(folder: folder) else { return expect(false, "a Mac with the same name as the writer is asked about its bundle") }
        syncTwin.useRemote()
        expect(twin.orderedSpaces.map(\.title) == a.orderedSpaces.map(\.title), "and takes its sidebar")
        syncTwin.disable()

        // A change on the first Mac reaches the second on its next look.
        clockA.advance(by: 10)
        _ = a.createSpace(title: "Studio Later", emoji: "🕐", focus: false)
        syncA.poll()
        syncB.poll()
        expect(b.orderedSpaces.map(\.title).contains("Studio Later"), "a space made on the first Mac shows on the second")
        let manifestURL = bundle.appendingPathComponent(SettingsSync.manifestName)
        let before = try? Data(contentsOf: manifestURL)
        syncB.poll()
        expect((try? Data(contentsOf: manifestURL)) == before, "a look that finds nothing new writes nothing")

        // And back: the second Mac's setting reaches the first, which never applies its own write.
        clockB.advance(by: 20)
        b.settings.httpsOnly = true
        syncB.poll()
        syncA.poll()
        expect(a.settings.httpsOnly, "a setting changed on the second Mac reaches the first")
        expect(a.settings.downloadLocation(profileID: nil).folder == "/Volumes/Studio", "the first keeps its own download folder")
        expect(a.orderedSpaces.map(\.title).contains("Studio Later"), "its spaces are the same, so nothing was lost")
        expect(syncA.otherDevices == ["MacBook"], "the first Mac now lists the second")
        let spacesA = a.orderedSpaces.map(\.title)
        syncA.poll()
        expect(a.orderedSpaces.map(\.title) == spacesA && (try? Data(contentsOf: manifestURL)) != before, "the first Mac leaves its own bundle alone")

        // A manifest that names files not yet downloaded waits.
        clockA.advance(by: 30)
        let stale = SyncManifest(device: "Mini", deviceID: "mini", writtenAt: clockA.now, files: [SettingsSync.sidebarName: "not-there"])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(stale).write(to: manifestURL)
        syncB.poll()
        expect(!syncB.otherDevices.contains("Mini"), "a bundle whose files have not all arrived is not applied")

        syncB.disable()
        expect(syncB.folder == nil && !syncB.isEnabled && b.settings.httpsOnly, "Stop Syncing keeps what is on the Mac")

        // replace(document:) repairs like a launch: a space on a profile the other Mac deleted goes to Default.
        var doc = a.document
        doc.profiles = nil
        let gone = UUID()
        doc.spaces[0].profileID = gone
        var replacedTold = 0
        let replacedObserver = NotificationCenter.default.addObserver(forName: SidebarStore.documentReplaced, object: b, queue: nil) { _ in replacedTold += 1 }
        b.replace(document: doc)
        NotificationCenter.default.removeObserver(replacedObserver)
        expect(b.orderedSpaces[0].profileID == nil && b.integrityProblems().isEmpty, "a space on a missing profile falls back to Default")
        expect(replacedTold == 1, "a replaced document is told once, for the pages to put their own addresses back")
    
        // Stopped before the tests below: every service here saves the one sync.json, and this
        // one's debounced save must not land in the middle of theirs.
        syncA.disable()
        iCloudSync(first: a, firstClock: clockA)
        syncGoesOnWithoutAsking()
        syncWritesSoonAfterAChange()
        syncDoesNotRewriteAfterItsOwnWrite()
        syncWaitsForTheFolderOffTheMainThread()
        syncLooksWithoutEncodingWhatDidNotChange()
        syncLooksUnderOneClaim()
        syncPutsAMixedBundleRight()
        syncPutsAFileThatNeverArrivesRight()
        syncLeavesAMixToItsWriterOnANewMac()
        syncKeepsAClosedTabClosed()
        syncKeepsAClosedTabClosedAfterTwoWritesThere()
        syncKeepsASettingChangedBeforeTheOtherMacWrote()
        syncKeepsGlassWhenAnOlderMacOmitsIt()
        syncCarriesOutPinsFromThePhone()
        syncPutsTabsLeftOnThePhoneInToday()
    }

    /// Tests that run in processes of their own, at the same time as the rest (scripts/test-store.sh): each takes
    /// seconds of sync looks on a manual clock that runs for hours, and one after another they were most of this suite.
    /// Each makes its own stores and folder.
    @MainActor
    private static var apart: [(name: String, run: @MainActor () -> Void)] {
        [("syncKeepsATabSeenOnTheOtherMac", syncKeepsATabSeenOnTheOtherMac),
         ("syncKeepsATabSeenHereThatTheOtherMacArchivedFirst", syncKeepsATabSeenHereThatTheOtherMacArchivedFirst),
         ("syncEasels", syncEasels)]
    }

    /// A tab closed on one Mac came back (reported by a user, 13 Nov 2026). The other Mac still
    /// had it and wrote its own bundle (a page there changed its title) from the bundle before
    /// the close, and the first Mac took that whole sidebar. A bundle now says which bundle it was
    /// written from, and a Mac that has that one merges the two: what changed on either Mac
    /// since then is kept, and a tab closed on either stays closed.
    @MainActor
    private static func syncKeepsAClosedTabClosed() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-closed-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let doomed = a.createTab(url: "https://example.com/doomed", title: "Doomed")
        let kept = a.createTab(url: "https://example.com/kept", title: "Kept")
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()
        expect(b.item(doomed.id) != nil && b.item(kept.id) != nil, "both Macs have both tabs")

        // The first Mac closes a tab and writes. The provider is slow: the second Mac still sees the
        // bundle before the close when a page there changes its title and a tab opens, and it writes.
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let names = [SettingsSync.manifestName] + SettingsSync.fileNames
        let before = Dictionary(uniqueKeysWithValues: names.map { ($0, try? Data(contentsOf: bundle.appendingPathComponent($0))) })
        clockA.advance(by: 10); clockB.advance(by: 10)
        a.archiveTab(doomed.id, reason: .manual)
        syncA.poll()
        for name in names { try? before[name]??.write(to: bundle.appendingPathComponent(name)) }
        clockB.advance(by: 5)
        b.updateTab(kept.id, title: "Kept, renamed")
        let opened = b.createTab(url: "https://example.com/opened-on-macbook", title: "Opened")
        syncB.poll()
        expect(b.item(doomed.id) != nil, "the second Mac has not seen the close yet")

        // The second Mac's bundle is what the provider keeps. The first Mac merges it with its close.
        clockA.advance(by: 10)
        syncA.poll()
        expect(a.item(doomed.id) == nil, "a tab closed on the first Mac stays closed when the second wrote before it saw the close")
        expect(a.item(kept.id)?.displayTitle == "Kept, renamed", "the title changed on the second Mac reaches the first")
        expect(a.item(opened.id) != nil, "and so does the tab opened there")
        expect(a.integrityProblems().isEmpty, "the merged sidebar is sound")

        // And the second Mac takes the merge: the closed tab goes there too.
        clockB.advance(by: 10)
        syncB.poll()
        expect(b.item(doomed.id) == nil, "the close reaches the second Mac")
        expect(b.item(kept.id)?.displayTitle == "Kept, renamed" && b.item(opened.id) != nil, "and its own changes stay")
        expect(b.integrityProblems().isEmpty, "its sidebar is sound")
        syncA.disable(); syncB.disable()
    }

    /// The same close, but the second Mac wrote twice before the first looked (it writes on each
    /// look that finds a change, and iCloud hands over only the later bundle). That bundle was
    /// written from the second Mac's own earlier one, which never reached the first Mac; it also
    /// names the bundle before that, which the first Mac has, and the merge is against that one.
    @MainActor
    private static func syncKeepsAClosedTabClosedAfterTwoWritesThere() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-twice-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let doomed = a.createTab(url: "https://example.com/doomed", title: "Doomed")
        let kept = a.createTab(url: "https://example.com/kept", title: "Kept")
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()

        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let names = [SettingsSync.manifestName] + SettingsSync.fileNames
        let before = Dictionary(uniqueKeysWithValues: names.map { ($0, try? Data(contentsOf: bundle.appendingPathComponent($0))) })
        clockA.advance(by: 10); clockB.advance(by: 10)
        a.archiveTab(doomed.id, reason: .manual)
        syncA.poll()
        for name in names { try? before[name]??.write(to: bundle.appendingPathComponent(name)) }
        clockB.advance(by: 5)
        b.updateTab(kept.id, title: "Kept, renamed")
        syncB.poll()
        clockB.advance(by: 30)
        let opened = b.createTab(url: "https://example.com/opened-on-macbook", title: "Opened")
        syncB.poll()
        expect(b.item(doomed.id) != nil, "the second Mac has not seen the close yet")

        clockA.advance(by: 60)
        syncA.poll()
        expect(a.item(doomed.id) == nil, "a tab closed on the first Mac stays closed when the second wrote twice before it looked")
        expect(a.item(kept.id)?.displayTitle == "Kept, renamed" && a.item(opened.id) != nil, "both of the second Mac's writes reach the first")
        expect(a.integrityProblems().isEmpty, "the merged sidebar is sound")
        clockB.advance(by: 60)
        syncB.poll()
        expect(b.item(doomed.id) == nil && b.item(opened.id) != nil, "the close reaches the second Mac and its tab stays")
        syncA.disable(); syncB.disable()
    }

    /// A setting changed on one Mac was lost when the other Mac, before iCloud brought it the change, wrote its bundle
    /// for a change of its own: the bundle's settings replaced this Mac's whole, while its sidebar was merged (X, Chris
    /// Coyier, 25 Nov 2026: "Archive tabs after" Never on one Mac, 12 hours on the other). Settings are merged field by
    /// field against the bundle both Macs had, as the sidebar is.
    @MainActor
    private static func syncKeepsASettingChangedBeforeTheOtherMacWrote() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-settings-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        a.settings.autoArchiveEnabled = true
        a.settings.autoArchive = .twelveHours
        a.settings.warnBeforeQuitting = false
        let tab = a.createTab(url: "https://example.com/kept", title: "Kept")
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()
        expect(b.settings.autoArchive(profileID: nil) == .after(.twelveHours), "both Macs start on 12 hours")

        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let names = [SettingsSync.manifestName] + SettingsSync.fileNames
        let before = Dictionary(uniqueKeysWithValues: names.map { ($0, try? Data(contentsOf: bundle.appendingPathComponent($0))) })
        // The first Mac turns auto-archive off and writes; iCloud hasn't brought it to the second Mac yet.
        clockA.advance(by: 10); clockB.advance(by: 10)
        a.settings.setAutoArchive(.never, profileID: nil, otherProfiles: [])
        syncA.poll()
        for name in names { try? before[name]??.write(to: bundle.appendingPathComponent(name)) }
        // Meanwhile the second Mac renames a tab and changes a setting of its own, and writes.
        clockB.advance(by: 5)
        b.updateTab(tab.id, title: "Kept, renamed")
        b.settings.warnBeforeQuitting = true
        syncB.poll()

        clockA.advance(by: 60)
        syncA.poll()
        expect(a.settings.autoArchive(profileID: nil) == .never, "the first Mac keeps Never when the second Mac's bundle arrives")
        expect(a.settings.warnBeforeQuitting, "and takes the setting the second Mac changed")
        expect(a.item(tab.id)?.displayTitle == "Kept, renamed", "and its sidebar change")
        clockB.advance(by: 60)
        syncB.poll()
        expect(b.settings.autoArchive(profileID: nil) == .never, "Never reaches the second Mac")
        expect(b.settings.warnBeforeQuitting, "which keeps its own change")
        syncA.disable(); syncB.disable()
    }

    // promise: #1723
    /// A Cra from before Liquid Glass reads an enabled setting, then writes back a bundle without those keys.
    @MainActor
    private static func syncKeepsGlassWhenAnOlderMacOmitsIt() {
        let pair = EaselMacs()
        defer { pair.done() }
        pair.a.settings.liquidGlassSidebarControls = true
        pair.a.settings.sidebarGlassActiveOnly = true
        pair.a.settings.sidebarGlassMonochromeTint = true
        pair.a.settings.sidebarGlassOpacity = 35
        pair.syncAToB()
        expect(pair.b.settings.liquidGlassSidebarControls, "the common bundle has glass on")

        pair.b.settings.warnBeforeQuitting.toggle()
        pair.clockB.advance(by: 10)
        pair.syncB.poll()
        let url = pair.bundle.appendingPathComponent(SettingsSync.settingsName)
        guard var manifest = pair.manifest, manifest.deviceID == "macbook",
              let data = try? Data(contentsOf: url),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return expect(false, "the second Mac wrote the next bundle")
        }
        for key in ["liquidGlassSidebarControls", "sidebarGlassActiveOnly", "sidebarGlassMonochromeTint", "sidebarGlassOpacity"] {
            fields.removeValue(forKey: key)
        }
        guard let older = try? JSONSerialization.data(withJSONObject: fields) else { return expect(false, "older settings encode") }
        try? older.write(to: url)
        manifest.files[SettingsSync.settingsName] = SettingsSyncService.hash(older)
        pair.write(manifest)
        pair.clockA.advance(by: 20)
        pair.syncA.poll()
        expect(pair.a.settings.warnBeforeQuitting == pair.b.settings.warnBeforeQuitting, "the other setting still syncs")
        expect(pair.a.settings.usesMonochromeFavoriteGlass && pair.a.settings.sidebarGlassOpacity == 35,
               "an older Mac omitting glass settings must not reset them")

        // A Mac that knows about glass can still turn it off.
        pair.clockB.advance(by: 20)
        pair.syncB.poll()
        pair.b.settings.liquidGlassSidebarControls = false
        pair.clockB.advance(by: 10)
        pair.syncB.poll()
        pair.clockA.advance(by: 30)
        pair.syncA.poll()
        expect(!pair.a.settings.liquidGlassSidebarControls, "an explicit off still syncs")
    }

    /// A tab looked at on one Mac is in use: the other Mac's archive pass doesn't take it, also when that pass ran before
    /// the other Mac's bundle arrived (at launch, after waking, iCloud still downloading). Its sidebar knew only the older
    /// look, archived the tab, and the close went back to the first Mac, where it was gone and in neither Archive there.
    @MainActor
    private static func syncKeepsATabSeenOnTheOtherMac() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-seen-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        a.settings.autoArchiveEnabled = true
        a.settings.autoArchive = .twelveHours
        let shown = a.createTab(url: "https://example.com/shown", title: "Shown", select: true)
        let seenAfterLook = a.createTab(url: "https://example.com/seen-after-look", title: "Seen, B looks first", select: false)
        let seenBeforeLook = a.createTab(url: "https://example.com/seen-before-look", title: "Seen, B archives first", select: false)
        let idle = a.createTab(url: "https://example.com/idle", title: "Idle on both", select: false)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()
        b.selectTab(shown.id)

        // Eleven hours on, both tabs are looked at on the first Mac, which writes.
        clockA.advance(by: 11 * 3600); clockB.advance(by: 11 * 3600)
        a.selectTab(seenAfterLook.id)
        a.selectTab(seenBeforeLook.id)
        a.selectTab(shown.id)
        syncA.poll()

        // Two hours later on the second Mac: one pass after its look, as every 30 minutes.
        clockA.advance(by: 2 * 3600); clockB.advance(by: 2 * 3600)
        syncB.poll()
        b.runAutoArchive()
        expect(b.item(seenAfterLook.id) != nil, "a pass after the look keeps a tab looked at on the other Mac")
        expect(b.item(idle.id) == nil, "a tab idle on both Macs is archived")

        // The race: a pass before the look, as at launch or waking, then the look and the other Mac's.
        a.selectTab(seenBeforeLook.id)
        a.selectTab(shown.id)
        syncA.poll()
        clockA.advance(by: 13 * 3600 - 60); clockB.advance(by: 13 * 3600 - 60)
        a.selectTab(seenAfterLook.id); a.selectTab(shown.id)
        syncA.poll()
        clockB.advance(by: 60)
        b.runAutoArchive()
        syncB.poll()
        clockA.advance(by: 60)
        syncA.poll()
        expect(b.item(seenAfterLook.id) != nil, "the second Mac's early pass is undone for a tab the other Mac had looked at")
        expect(!b.archive.contains { $0.id == seenAfterLook.id }, "and it leaves the second Mac's Archive")
        expect(a.item(seenAfterLook.id) != nil, "the first Mac keeps the tab it looked at")
        expect(a.item(seenBeforeLook.id) == nil && b.item(seenBeforeLook.id) == nil, "a tab idle past the limit on both is archived")
        syncA.disable(); syncB.disable()
    }

    /// The other way round: the second Mac's pass took the tab and its bundle went up before iCloud brought it the first
    /// Mac's look. The bundle lists its auto-archives, and the first Mac, which had looked at the tab, keeps it; the second
    /// Mac then gets it back, out of its Archive.
    @MainActor
    private static func syncKeepsATabSeenHereThatTheOtherMacArchivedFirst() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-seen-here-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        a.settings.autoArchiveEnabled = true
        a.settings.autoArchive = .twelveHours
        let shown = a.createTab(url: "https://example.com/shown-here", title: "Shown", select: true)
        let seen = a.createTab(url: "https://example.com/seen-here", title: "Seen here", select: false)
        let manual = a.createTab(url: "https://example.com/closed-there", title: "Closed there", select: false)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()
        b.selectTab(shown.id)

        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let names = [SettingsSync.manifestName] + SettingsSync.fileNames
        let before = Dictionary(uniqueKeysWithValues: names.map { ($0, try? Data(contentsOf: bundle.appendingPathComponent($0))) })
        // Thirteen hours on, the first Mac looks at the tab and writes; iCloud hasn't brought that to the second Mac.
        clockA.advance(by: 13 * 3600); clockB.advance(by: 13 * 3600)
        a.selectTab(seen.id); a.selectTab(manual.id); a.selectTab(shown.id)
        syncA.poll()
        for name in names { try? before[name]??.write(to: bundle.appendingPathComponent(name)) }
        // Someone closes the other tab there by hand, the second Mac's pass takes this one, and it writes.
        clockB.advance(by: 60)
        b.archiveTab(manual.id, reason: .manual)
        b.runAutoArchive()
        syncB.poll()
        expect(b.item(seen.id) == nil, "the second Mac archived it, knowing only the older look")

        clockA.advance(by: 120)
        syncA.poll()
        expect(a.item(seen.id) != nil, "the first Mac keeps the tab it looked at")
        expect(a.item(manual.id) == nil, "a tab closed by hand on the other Mac still closes")
        clockB.advance(by: 120)
        syncB.poll()
        expect(b.item(seen.id) != nil, "the tab comes back on the second Mac")
        expect(!b.archive.contains { $0.id == seen.id }, "and leaves its Archive")
        syncA.disable(); syncB.disable()
    }

    /// iCloud is the same bundle in the app's container, with two differences a test folder can
    /// stand in for (CRA_SYNC_ICLOUD_DIR): the bundle goes to `Documents/Cra`, and a file iCloud
    /// has not downloaded is a placeholder, which Cra waits for instead of writing over it.
    @MainActor
    private static func iCloudSync(first a: SidebarStore, firstClock clockA: ManualScheduler) {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent("cra-icloud-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }

        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.iCloudAvailable, "with a container the iCloud switch is offered")
        expect(syncA.enableICloud() == .synced && syncA.location == .iCloud, "the first Mac turns iCloud on and writes its bundle")
        let bundle = container.appendingPathComponent("Documents/Cra", isDirectory: true)
        expect(FileManager.default.fileExists(atPath: bundle.appendingPathComponent(SettingsSync.manifestName).path),
               "the bundle sits in Documents/Cra of the container, where iCloud Drive shows it")

        // iCloud delivered the manifest but not yet the sidebar: a placeholder stands in for it.
        let sidebar = bundle.appendingPathComponent(SettingsSync.sidebarName)
        let placeholder = bundle.appendingPathComponent(SettingsSync.placeholderName(for: SettingsSync.sidebarName))
        try? FileManager.default.moveItem(at: sidebar, to: placeholder)
        let clockB = ManualScheduler(now: clockA.now)
        let b = SidebarStore(clock: clockB)
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        expect(syncB.enableICloud() == .downloading && syncB.awaitingDownload && !syncB.isEnabled,
               "the second Mac waits for the download instead of writing its own sidebar over it")
        expect(FileManager.default.fileExists(atPath: placeholder.path), "nothing in the bundle was touched while waiting")
        syncB.poll()
        expect(syncB.awaitingDownload && syncB.pendingChoice == nil, "a look while the file is still a placeholder keeps waiting")
        // The download finished.
        try? FileManager.default.moveItem(at: placeholder, to: sidebar)
        syncB.poll()
        expect(!syncB.awaitingDownload && syncB.pendingChoice?.device == "Studio", "once the bundle is whole the user is asked which sidebar to keep")
        syncB.useRemote()
        expect(b.orderedSpaces.map(\.title) == a.orderedSpaces.map(\.title) && syncB.isEnabled, "Use That Sidebar: the second Mac takes the first's spaces")

        // Since macOS 14 a file iCloud has not downloaded keeps its name (a dataless file), and
        // reading it waits for the download on the main thread: Cra asks for it and looks again.
        let clockC = ManualScheduler(now: clockA.now)
        let syncC = SettingsSyncService(store: SidebarStore(clock: clockC), clock: clockC, device: "Mini", deviceID: "mini")
        var downloaded = false
        syncC.downloadStatus = { url in url.lastPathComponent == SettingsSync.sidebarName && !downloaded ? .notDownloaded : nil }
        expect(syncC.enableICloud() == .downloading && syncC.awaitingDownload, "a file iCloud has not downloaded yet is waited for, not read")
        downloaded = true
        syncC.poll()
        expect(syncC.pendingChoice?.device == "Studio", "once it is current the question comes")
        syncC.disable()

        // The three share one data folder: the first Mac's save still waiting out its delay (0.4 s, real time) would land
        // after the second's Stop Syncing and bring its location back (once on a loaded CI runner).
        syncA.flushSaves()
        syncB.disable()
        let fresh = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        expect(fresh.location == nil, "Stop Syncing is remembered across a relaunch")
        syncA.disable()
    }

    // promise: #598
    // promise: #957
    /// Another process holding the sync folder (iCloud's file provider while it syncs, a write in progress) never
    /// holds the main thread: the look waits for the folder off it, then looks. On 0.1.59 a coordinated read on the
    /// main thread waited instead, three launch hangs of up to 7.8 s (#957).
    @MainActor
    private static func syncWaitsForTheFolderOffTheMainThread() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-wait-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        sync.waitsForFolderOffMain = true  // as the app does (LiveScheduler)
        let manifest = folder.appendingPathComponent(SettingsSync.folderName).appendingPathComponent(SettingsSync.manifestName)
        // The manifest gone: the look writes the bundle again, so it can be seen to have run.
        try? FileManager.default.removeItem(at: manifest)
        // Another writer's claim on the manifest, held for 1.5 s.
        let claimed = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: manifest, options: [], error: nil) { _ in
                claimed.signal()
                Thread.sleep(forTimeInterval: 1.5)
            }
        }
        claimed.wait()
        let start = Date()
        var looked = false
        sync.poll { looked = true }
        let held = Date().timeIntervalSince(start)
        expect(held < 0.3, "a busy folder doesn't hold the main thread (held for \(String(format: "%.2f", held)) s)")
        let deadline = Date().addingTimeInterval(5)
        while !looked && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        expect(looked && FileManager.default.fileExists(atPath: manifest.path), "once the folder is free the look runs and writes the bundle again")
        sync.disable()
    }

    /// A change made here was written only at the next 30-second look. It goes up 3 s after the last
    /// change; a tab switch alone (last-active times) waits for the look, as before.
    @MainActor
    private static func syncWritesSoonAfterAChange() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-soon-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let first = a.createTab(url: "https://example.com/one").id
        let second = a.createTab(url: "https://example.com/two").id
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        let manifest = folder.appendingPathComponent(SettingsSync.folderName).appendingPathComponent(SettingsSync.manifestName)
        let written = try? Data(contentsOf: manifest)

        // A tab switch: only last-active times change. Nothing goes up before the look.
        clock.advance(by: 5)
        a.selectTab(first)
        a.selectTab(second)
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect((try? Data(contentsOf: manifest)) == written, "a tab switch alone waits for the 30-second look")

        // A rename: written 3 s after the last change, well before the look.
        a.rename(second, to: "Renamed here")
        clock.advance(by: 1)
        a.rename(second, to: "Renamed here, twice")
        clock.advance(by: SettingsSync.writeSoonDelay - 1)
        expect((try? Data(contentsOf: manifest)) == written, "not while changes keep coming")
        clock.advance(by: 1)
        let soon = try? Data(contentsOf: manifest)
        expect(soon != written, "the bundle is written 3 s after the last change (#598)")
        let sidebar = (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.folderName).appendingPathComponent(SettingsSync.sidebarName))) ?? Data()
        expect(String(decoding: sidebar, as: UTF8.self).contains("Renamed here, twice"), "with the change in it")
        sync.disable()
    }

    // promise: #1707
    /// A page that keeps changing its title (a "come back" tab animation) in a saved tab: each of Cra's own writes made
    /// the folder watcher look again a second later, and that look wrote again, since the title had changed by then.
    /// The bundle was rewritten every 2 s and iCloud never finished uploading (#1707). A look after a folder change that
    /// finds this Mac's own bundle writes nothing; the title goes up with the 30-second look.
    @MainActor
    private static func syncDoesNotRewriteAfterItsOwnWrite() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-own-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let tab = a.createTab(url: "https://example.com/blink", title: "Browsertab", pinned: true).id
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let manifest = bundle.appendingPathComponent(SettingsSync.manifestName)
        let written = try? Data(contentsOf: manifest)

        // The page swaps its title every second; every time, the folder watcher fires (iCloud uploading Cra's write).
        for second in 0..<12 {
            a.updateTab(tab, title: second.isMultiple(of: 2) ? "Inaktiver" : "Browsertab blinkt")
            sync.folderChanged()
            clock.advance(by: 1)
        }
        expect((try? Data(contentsOf: manifest)) == written, "a look at this Mac's own write writes nothing (#1707)")

        // The 30-second look still sends the title up.
        clock.advance(by: SettingsSyncService.pollInterval)
        expect((try? Data(contentsOf: manifest)) != written, "the 30-second look writes what changed here")
        let sidebar = (try? Data(contentsOf: bundle.appendingPathComponent(SettingsSync.sidebarName))) ?? Data()
        expect(String(decoding: sidebar, as: UTF8.self).contains("Browsertab blinkt"), "with the page's last title in it")
        sync.disable()
    }

    /// A look claims the bundle's four files from the file coordinator in one call: each call is a round trip to
    /// filecoordinationd, about a millisecond, a look runs every 30 seconds on each Mac, and the tests' clocks run days of them.
    @MainActor
    private static func syncLooksUnderOneClaim() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-claim-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        _ = a.createTab(url: "https://example.com/claimed")
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        let reads = sync.coordinatedReads
        sync.poll()
        expect(sync.coordinatedReads == reads + 1, "a look claims the bundle's files in one call, not one a file (\(sync.coordinatedReads - reads))")
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        try? FileManager.default.removeItem(at: bundle.appendingPathComponent(SettingsSync.keybindingsName))
        sync.poll()
        expect(sync.readout().hasPrefix("folder=arriving "),
               "a file missing from the claim reads as on its way, not as the bundle gone (\(sync.readout()))")
        sync.disable()
    }

    // promise: #615
    /// A look every 30 seconds sorted, encoded and hashed the whole sidebar and decoded the folder's,
    /// also when nothing had changed: with thousands of tabs, a stall on the main thread twice a
    /// minute (#615). An idle look now does neither. A title, a favicon, a setting or a shortcut
    /// changed here still goes up at the next look, encoded once and to the same bytes as before.
    @MainActor
    private static func syncLooksWithoutEncodingWhatDidNotChange() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-idle-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shortcuts = AppPaths.file(SettingsSync.keybindingsName)
        let shortcutsBefore = try? Data(contentsOf: shortcuts)
        defer {
            if let shortcutsBefore { try? shortcutsBefore.write(to: shortcuts) } else { try? FileManager.default.removeItem(at: shortcuts) }
        }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let tabs = (0..<1_500).map { a.createTab(url: "https://example.com/\($0)").id }
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        func files() -> [String: Data] {
            Dictionary(uniqueKeysWithValues: ([SettingsSync.manifestName] + SettingsSync.fileNames).map {
                ($0, (try? Data(contentsOf: bundle.appendingPathComponent($0))) ?? Data())
            })
        }
        func sidebarText() -> String { String(decoding: files()[SettingsSync.sidebarName] ?? Data(), as: UTF8.self) }

        // Idle: the first look reads the bundle written; later looks encode and decode nothing.
        sync.poll()
        let written = files()
        let (encodes, decodes) = (sync.localEncodes, sync.folderDecodes)
        for _ in 0..<3 {
            clock.advance(by: 30)
            sync.poll()
        }
        expect(sync.localEncodes == encodes, "an idle look encodes nothing (\(sync.localEncodes - encodes) times)")
        expect(sync.folderDecodes == decodes, "an idle look decodes nothing (\(sync.folderDecodes - decodes) times)")
        expect(files() == written, "and writes nothing")

        // A title (updateTab moves no revision): written at the next look, encoded once, in the
        // bytes the bundle always had: pretty-printed, sorted keys, items by id string.
        a.updateTab(tabs[3], title: "Retitled here")
        sync.poll()
        expect(sync.localEncodes == encodes + 1, "one change, one encode (\(sync.localEncodes - encodes))")
        expect(sidebarText().contains("Retitled here"), "the title goes up")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var expected = a.document.forSync()
        expected.items.sort { $0.id.uuidString < $1.id.uuidString }
        expect(files()[SettingsSync.sidebarName] == (try? encoder.encode(expected)), "the same bytes as before #615")
        let afterTitle = files()
        sync.poll()
        expect(sync.localEncodes == encodes + 1 && files() == afterTitle, "and the look after it is idle again")

        // A favicon, a setting and a shortcut each go up too.
        a.setFaviconKey(tabs[5], "favicon.example")
        sync.poll()
        expect(sidebarText().contains("favicon.example"), "a favicon goes up")
        a.settings.httpsOnly.toggle()
        sync.poll()
        let settingsText = String(decoding: files()[SettingsSync.settingsName] ?? Data(), as: UTF8.self)
        expect(settingsText.contains("\"httpsOnly\" : \(a.settings.httpsOnly)"), "a setting goes up")
        try? Data(#"{"shortcuts":{"newTab":[{"key":"y","modifiers":1048576}]}}"#.utf8).write(to: shortcuts)
        sync.poll()
        expect(String(decoding: files()[SettingsSync.keybindingsName] ?? Data(), as: UTF8.self).contains("newTab"), "a shortcut goes up")
        let settled = sync.localEncodes
        sync.poll()
        expect(sync.localEncodes == settled, "idle again")
        sync.disable()
    }

    /// The question comes once, when sync is turned on. After the answer a bundle from the other
    /// Mac is applied by itself, also when iCloud delivers it in parts. Cra 0.1.38 took every
    /// later download for the first one: it asked again (only seen in Settings) and synced
    /// nothing until the answer.
    @MainActor
    private static func syncGoesOnWithoutAsking() {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent("cra-icloud-later-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        setenv("CRA_SYNC_ICLOUD_DIR", container.path, 1)
        defer { unsetenv("CRA_SYNC_ICLOUD_DIR") }
        // Every store here loads settings.json from the one data folder, as the test before this one
        // left it once its 0.4 s save landed: with HTTPS-Only on. Under load it had landed, the second
        // Mac's change below changed nothing, and the third Mac was offered the first Mac's bundle
        // (18 Nov 2026). It is on disk every time now.
        let earlier = SidebarStore(clock: ManualScheduler())
        earlier.settings.httpsOnly = true
        earlier.saveAll()
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enableICloud() == .synced, "the first Mac turns iCloud on")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enableICloud() else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()

        // The first Mac opens a tab. iCloud brings the manifest to the second Mac before the sidebar.
        clockA.advance(by: 10)
        let tab = a.createTab(url: "https://example.com/opened-on-studio")
        syncA.poll()
        var downloaded = false
        syncB.downloadStatus = { url in url.lastPathComponent == SettingsSync.sidebarName && !downloaded ? .notDownloaded : nil }
        syncB.poll()
        expect(syncB.pendingChoice == nil && b.document.items.first { $0.id == tab.id } == nil, "a bundle still downloading is not applied yet")
        downloaded = true
        syncB.poll()
        expect(syncB.pendingChoice == nil, "a later bundle from the other Mac brings no second question")
        expect(b.document.items.contains { $0.id == tab.id }, "the tab opened on the first Mac shows on the second")
        expect(syncB.isEnabled, "and sync stays on")

        // And back, with no question on the first Mac either.
        clockB.advance(by: 20)
        // A change whatever the loaded settings held: the second Mac turns HTTPS-Only the other way.
        let httpsOnly = !b.settings.httpsOnly
        b.settings.httpsOnly = httpsOnly
        syncB.poll()
        downloaded = false
        syncA.downloadStatus = { url in url.lastPathComponent == SettingsSync.settingsName && !downloaded ? .notDownloaded : nil }
        syncA.poll()
        downloaded = true
        syncA.poll()
        expect(syncA.pendingChoice == nil && a.settings.httpsOnly == httpsOnly, "a setting changed on the second Mac reaches the first without a question")

        // The first two Macs stop here, so that neither's debounced save of sync.json lands between
        // the third Mac's save and its relaunch.
        syncA.disable(); syncB.disable()

        // Cra quit while the first download was still coming in: the question is still asked.
        // The third Mac shares the first two's data folder here, and their 0.4 s saves of a sidebar
        // with the tab could land before it loads (under load, 18 Nov 2026): they are on disk now,
        // and the third Mac starts from a sidebar of its own, as it would on its own disk.
        a.saveAll(); b.saveAll()
        let clockC = ManualScheduler(now: clockB.now)
        let c = SidebarStore(clock: clockC)
        c.replace(document: .fresh())
        expect(!c.document.items.contains { $0.id == tab.id }, "the third Mac hasn't seen the tab")
        let syncC = SettingsSyncService(store: c, clock: clockC, device: "Mini", deviceID: "mini")
        syncC.downloadStatus = { url in url.lastPathComponent == SettingsSync.sidebarName ? .notDownloaded : nil }
        expect(syncC.enableICloud() == .downloading, "a third Mac turns iCloud on while the bundle downloads")
        let relaunched = SettingsSyncService(store: c, clock: clockC, device: "Mini", deviceID: "mini")
        relaunched.poll()
        expect(relaunched.pendingChoice?.device == "MacBook" && !c.document.items.contains { $0.id == tab.id },
               "after a relaunch the first bundle still waits for the answer")
        relaunched.disable()
        unsetenv("CRA_SYNC_ICLOUD_DIR")

        // The same in a folder a provider syncs (Dropbox, OneDrive): the manifest lands before a
        // file it names, then the file. No question, and the bundle is applied.
        let folder = container.appendingPathComponent("provider", isDirectory: true)
        let clockD = ManualScheduler(now: clockC.now), clockE = ManualScheduler(now: clockC.now)
        let d = SidebarStore(clock: clockD), e = SidebarStore(clock: clockE)
        let syncD = SettingsSyncService(store: d, clock: clockD, device: "Studio", deviceID: "studio")
        expect(syncD.enable(folder: folder) == .synced, "the first Mac syncs through a folder")
        let syncE = SettingsSyncService(store: e, clock: clockE, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncE.enable(folder: folder) else { return expect(false, "the second Mac is asked once about the folder's bundle") }
        syncE.useRemote()
        clockD.advance(by: 10)
        let later = d.createTab(url: "https://example.com/opened-on-studio-folder")
        let sidebarURL = folder.appendingPathComponent(SettingsSync.folderName).appendingPathComponent(SettingsSync.sidebarName)
        let old = try? Data(contentsOf: sidebarURL)
        syncD.poll()
        let arrived = try? Data(contentsOf: sidebarURL)
        try? old?.write(to: sidebarURL)
        syncE.poll()
        expect(syncE.pendingChoice == nil && !e.document.items.contains { $0.id == later.id }, "a bundle the provider has not finished is not applied yet")
        try? arrived?.write(to: sidebarURL)
        syncE.poll()
        expect(syncE.pendingChoice == nil && e.document.items.contains { $0.id == later.id } && syncE.isEnabled,
               "once the provider has delivered it, it is applied with no second question")
        syncD.disable(); syncE.disable()
    }

    // promise: #378
    /// Two writes that crossed leave the folder with one write's settings and the other's manifest
    /// (two Macs at once, or a provider that keeps one Mac's file and the other Mac's manifest).
    /// No download is coming, so after a short wait the Mac whose manifest it is writes its whole
    /// bundle again, with the tab opened meanwhile, and the other Mac applies it. Cra 0.1.40 took
    /// the mix for a download and both Macs stopped syncing for good.
    @MainActor
    private static func syncPutsAMixedBundleRight() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-mixed-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        let manifestURL = bundle.appendingPathComponent(SettingsSync.manifestName)
        let settingsURL = bundle.appendingPathComponent(SettingsSync.settingsName)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        func manifest() -> SyncManifest? { (try? Data(contentsOf: manifestURL)).flatMap { try? decoder.decode(SyncManifest.self, from: $0) } }
        /// The files are the ones the manifest names: a whole bundle.
        func whole() -> Bool {
            guard let m = manifest() else { return false }
            let hashes = Dictionary(uniqueKeysWithValues: SettingsSync.fileNames.compactMap { name in
                (try? Data(contentsOf: bundle.appendingPathComponent(name))).map { (name, SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()) }
            })
            return SettingsSync.isComplete(m, hashes: hashes)
        }
        /// Another write's settings: valid, but not the file the manifest names.
        func mixIn(httpsOnly: Bool) {
            var other = AppSettings()
            other.httpsOnly = httpsOnly
            other.searchEngine = .duckduckgo
            try? encoder.encode(other).write(to: settingsURL)
        }

        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: root) == .synced, "the first Mac syncs through a folder")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: root) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()

        // The issue's steps: settings.json from another write, the manifest left as it was, a tab opened.
        // The stores read the shared test data folder: the mix is whichever httpsOnly this Mac doesn't have.
        let httpsOnly = a.settings.httpsOnly
        mixIn(httpsOnly: !httpsOnly)
        let mixed = try? Data(contentsOf: settingsURL)
        let tab = a.createTab(url: "https://example.com/opened-during-the-mix")
        syncA.poll()
        expect(!whole() && (try? Data(contentsOf: settingsURL)) == mixed, "the first look leaves the mix alone: it may still be arriving")
        clockA.advance(by: 30)
        expect((try? Data(contentsOf: settingsURL)) == mixed, "so does the next")
        clockA.advance(by: 30)
        clockA.advance(by: 30)
        expect(whole(), "a mix that stays put is written over with a whole bundle")
        expect(manifest()?.deviceID == "studio" && !syncA.awaitingDownload && syncA.error == nil, "by the Mac whose manifest it was, which syncs again")
        expect(a.settings.httpsOnly == httpsOnly, "the mixed-in file was never applied")
        clockB.advance(by: 90)
        expect(b.document.items.contains { $0.id == tab.id }, "the tab opened during the mix reaches the other Mac")

        // The writer is gone (asleep, Cra quit): the other Mac puts the mix right itself, later.
        syncA.disable()
        mixIn(httpsOnly: !b.settings.httpsOnly)
        let before = clockB.now
        let tabB = b.createTab(url: "https://example.com/opened-on-the-other-mac")
        while !whole() && clockB.now.timeIntervalSince(before) < 600 { clockB.advance(by: 30) }
        let waited = clockB.now.timeIntervalSince(before)
        expect(whole() && manifest()?.deviceID == "macbook" && waited > 90,
               "the other Mac writes its bundle too, after giving the writer time (\(waited) s)")
        expect(manifest()?.files[SettingsSync.sidebarName] != nil
               && (try? decoder.decode(SidebarDocument.self, from: Data(contentsOf: bundle.appendingPathComponent(SettingsSync.sidebarName))))?
                .items.contains { $0.id == tabB.id } == true, "with its own changes in it")

        // A newer Cra's bundle, which this Cra can't read, is never written over.
        let unreadable = Data(#"{"newTabsAtTop": {"a later Cra's": "shape"}}"#.utf8)
        try? unreadable.write(to: settingsURL)
        if var m = manifest() {
            m.files[SettingsSync.settingsName] = SHA256.hash(data: unreadable).map { String(format: "%02x", $0) }.joined()
            m.device = "Mini"; m.deviceID = "mini"
            try? encoder.encode(m).write(to: manifestURL)
        }
        _ = b.createTab(url: "https://example.com/opened-after-the-update")
        for _ in 0..<10 { clockB.advance(by: 30) }
        expect((try? Data(contentsOf: settingsURL)) == unreadable && manifest()?.deviceID == "mini",
               "a whole bundle this Cra can't read is left for the newer Cra")
        expect(syncB.error != nil, "and Settings says why this Mac stopped syncing")
        syncB.disable()
    }

    /// A sync folder in a temporary directory, and what its bundle holds, for the tests below.
    private struct SyncFolder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        var bundle: URL { root.appendingPathComponent(SettingsSync.folderName, isDirectory: true) }
        func url(_ name: String) -> URL { bundle.appendingPathComponent(name) }
        func data(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }
        var manifest: SyncManifest? {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return data(SettingsSync.manifestName).flatMap { try? decoder.decode(SyncManifest.self, from: $0) }
        }
        /// The files are the ones the manifest names: a whole bundle.
        var whole: Bool {
            guard let m = manifest else { return false }
            let hashes = Dictionary(uniqueKeysWithValues: SettingsSync.fileNames.compactMap { name in
                data(name).map { (name, SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()) }
            })
            return SettingsSync.isComplete(m, hashes: hashes)
        }
        func sidebarHas(_ id: UUID) -> Bool {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return data(SettingsSync.sidebarName).flatMap { try? decoder.decode(SidebarDocument.self, from: $0) }?
                .items.contains { $0.id == id } == true
        }
    }

    // promise: #378
    /// A file the manifest names that is gone from the folder, with no iCloud placeholder for it
    /// (deleted, or left out by a provider), never arrives. The Mac that wrote the manifest writes
    /// its bundle again after a minute; another Mac waits ten, since a provider that only shows a
    /// file once it has downloaded may still be delivering it. ebce13c1 waited on it for ever.
    @MainActor
    private static func syncPutsAFileThatNeverArrivesRight() {
        let folder = SyncFolder()
        try? FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.root) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder.root) == .synced, "the first Mac syncs through a folder")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder.root) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()

        try? FileManager.default.removeItem(at: folder.url(SettingsSync.settingsName))
        let tab = a.createTab(url: "https://example.com/opened-with-a-file-gone")
        syncA.poll()
        expect(!folder.whole && syncA.awaitingDownload, "the first look waits: the file may be on its way")
        for _ in 0..<3 { clockA.advance(by: 30) }
        expect(folder.whole && folder.manifest?.deviceID == "studio" && !syncA.awaitingDownload,
               "the Mac whose manifest names it writes its whole bundle again")
        clockB.advance(by: 90)
        expect(b.document.items.contains { $0.id == tab.id }, "and the other Mac receives it")

        // The writer is away: the other Mac puts it right itself, after waiting longer than for a mix.
        syncA.disable()
        try? FileManager.default.removeItem(at: folder.url(SettingsSync.sidebarName))
        let before = clockB.now
        let tabB = b.createTab(url: "https://example.com/opened-on-the-other-mac")
        while !folder.whole && clockB.now.timeIntervalSince(before) < 1200 { clockB.advance(by: 30) }
        let waited = clockB.now.timeIntervalSince(before)
        expect(folder.whole && folder.manifest?.deviceID == "macbook" && waited >= 600,
               "the other Mac writes its bundle after ten minutes (\(waited) s)")
        expect(folder.sidebarHas(tabB.id), "with its own changes in it")
        syncB.disable()
    }

    // promise: #378
    /// A Mac that turns sync on against another Mac's mix has not been asked yet which sidebar to
    /// keep, so it never writes over the mix: written over, its bundle would replace the other
    /// Mac's sidebar with no question. It waits for the writer, then asks as usual.
    @MainActor
    private static func syncLeavesAMixToItsWriterOnANewMac() {
        let folder = SyncFolder()
        try? FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.root) }
        let clockA = ManualScheduler(), clockC = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), c = SidebarStore(clock: clockC)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder.root) == .synced, "the first Mac syncs through a folder")

        // A mix the first Mac has not seen yet (asleep): a valid settings.json from another write.
        var other = AppSettings()
        other.httpsOnly = !a.settings.httpsOnly
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(other).write(to: folder.url(SettingsSync.settingsName))
        let mixed = folder.data(SettingsSync.settingsName)

        let syncC = SettingsSyncService(store: c, clock: clockC, device: "Mini", deviceID: "mini")
        expect(syncC.enable(folder: folder.root) == .downloading, "the new Mac waits on the mix")
        for _ in 0..<40 { clockC.advance(by: 30) }
        expect(folder.manifest?.deviceID == "studio" && folder.data(SettingsSync.settingsName) == mixed && syncC.pendingChoice == nil,
               "twenty minutes on, the new Mac has still not written over the first Mac's bundle")

        for _ in 0..<3 { clockA.advance(by: 30) }
        expect(folder.whole && folder.manifest?.deviceID == "studio", "the first Mac puts it right when it is back")
        clockC.advance(by: 30)
        expect(syncC.pendingChoice?.device == "Studio", "and the new Mac asks which sidebar to keep, as when sync is turned on")
        syncC.useLocal()
        syncA.disable(); syncC.disable()
    }

    // MARK: Easels in the sync bundle

    /// Two Macs syncing through one folder, each with its own easel folder: the services in this
    /// process share one data folder, so each gets its own `easels:`.
    @MainActor
    private final class EaselMacs {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-easels-\(UUID().uuidString)", isDirectory: true)
        let root: URL, bundle: URL, easelsA: URL, easelsB: URL
        let clockA = ManualScheduler(), clockB: ManualScheduler
        let a: SidebarStore, b: SidebarStore
        let syncA: SettingsSyncService, syncB: SettingsSyncService

        /// Both Macs synced: the first turns sync on with `easels` saved, the second uses its sidebar.
        /// `olderSecond`: the second took that bundle on a Cra without easel sync, then updated.
        init(_ easels: [(Easel, [String: Data])] = [], olderSecond: Bool = false) {
            root = dir.appendingPathComponent("sync", isDirectory: true)
            bundle = root.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
            easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true)
            easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
            clockB = ManualScheduler(now: clockA.now)
            a = SidebarStore(clock: clockA)
            b = SidebarStore(clock: clockB)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for (easel, pictures) in easels { StoreTests.saveEasel(easel, pictures: pictures, in: easelsA) }
            syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio", easels: easelsA)
            syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook", easels: easelsB)
            syncA.runPictures = StoreTests.picturesInPlace
            syncB.runPictures = StoreTests.picturesInPlace
            StoreTests.expect(syncA.enable(folder: root) == .synced, "the first Mac syncs through a folder")
            let written = manifest
            if olderSecond, var unknown = written {
                unknown.easels = nil
                write(unknown)
            }
            guard case .bundleFound = syncB.enable(folder: root) else { StoreTests.expect(false, "the second Mac is asked once"); return }
            syncB.useRemote()
            if olderSecond, let written { write(written) }
        }

        var manifest: SyncManifest? {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return (try? Data(contentsOf: bundle.appendingPathComponent(SettingsSync.manifestName))).flatMap { try? decoder.decode(SyncManifest.self, from: $0) }
        }

        func write(_ manifest: SyncManifest) {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
            try? encoder.encode(manifest).write(to: bundle.appendingPathComponent(SettingsSync.manifestName))
        }

        /// A change on the first Mac, then a look on each.
        func syncAToB() {
            clockA.advance(by: 10); syncA.poll()
            clockB.advance(by: 10); syncB.poll()
        }

        func done() {
            syncA.disable(); syncB.disable()
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Runs a picture task where it is handed over: a look is done when `poll()` returns.
    @MainActor
    private static func picturesInPlace(_ work: SettingsSyncService.PictureWork,
                                        _ done: @escaping @MainActor @Sendable (SettingsSyncService.PictureWork.Result) -> Void) {
        done(work.run())
    }

    /// What Export… or Import… answers when its picture tasks run in place; nil when it hasn't answered.
    @MainActor
    private static func answer(_ start: (@escaping @MainActor (String?) -> Void) -> Void) -> String?? {
        var said: String?? = nil
        start { said = .some($0) }
        return said
    }

    /// Picture tasks handed over and not run yet: a test runs them when it chooses, as the thread they go to would.
    @MainActor
    private final class HeldPictures {
        var tasks: [() -> Void] = []

        func hold(_ sync: SettingsSyncService) {
            sync.runPictures = { [unowned self] work, done in tasks.append { done(work.run()) } }
        }

        func runAll() {
            let run = tasks
            tasks = []
            for task in run { task() }
        }
    }

    /// Saves an easel the way the canvas does: its JSON, and its pictures in the folder of its id.
    private static func saveEasel(_ easel: Easel, pictures: [String: Data] = [:], in folder: URL) {
        let pictureFolder = folder.appendingPathComponent(easel.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        for (name, data) in pictures { try? data.write(to: pictureFolder.appendingPathComponent(name)) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(easel).write(to: folder.appendingPathComponent(easel.id.uuidString + ".json"), options: .atomic)
    }

    private static func loadEasel(_ id: UUID, in folder: URL) -> Easel? {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: folder.appendingPathComponent(id.uuidString + ".json"))).flatMap { try? decoder.decode(Easel.self, from: $0) }
    }

    /// An easel with one picture card, and that picture's bytes by name.
    private static func pictured(_ title: String) -> (Easel, [String: Data]) {
        let name = UUID().uuidString + ".png"
        let card = Easel.Item(kind: .image(file: name), frame: .init(x: 120, y: 160, width: 200, height: 100))
        return (Easel(title: title, items: [card]), [name: Data("the picture \(name)".utf8)])
    }

    // promise: #829
    /// Arc Search's "Pin to Space:": a phone's `phone-pins-<device>.json` beside the bundle. The Mac that looks first pins
    /// the page at the end of the Space's pinned tabs (or in its folder), archives the tab the phone unpinned, and lists
    /// both in its manifest; the other Mac gets the tab with the bundle and carries out nothing twice; a pin unpinned on
    /// the Mac never comes back while the phone's file still holds it.
    @MainActor
    private static func syncCarriesOutPinsFromThePhone() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = SidebarStore(clock: clockA), b = SidebarStore(clock: clockB)
        let space = a.orderedSpaces[0]
        let old = a.createTab(url: "https://old.example/", in: space.id, pinned: true, select: false)
        let reading = a.createFolder(named: "Reading", in: space.pinnedContainerID)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "the second Mac finds it") }
        syncB.useRemote()
        expect(a.isPinned(old.id) && b.isPinned(old.id), "both Macs have the pinned tab")

        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let pin = PhonePins.Request.pin(url: "https://phone.example/later", title: "Later", spaceID: space.id, at: clockA.now)
        let filed = PhonePins.Request.pin(url: "https://phone.example/filed", title: "Filed", spaceID: space.id, folderID: reading.id,
                                          at: clockA.now.addingTimeInterval(1))
        let unpin = PhonePins.Request.unpin(tabID: old.id, at: clockA.now.addingTimeInterval(2))
        let phone = PhonePins(requests: [pin, filed, unpin])
        try? encoder.encode(phone).write(to: bundle.appendingPathComponent(PhonePins.fileName(device: "PHONE-1")))
        // A second phone's file iCloud hasn't brought down, and a name that isn't a phone's: neither is read.
        try? Data("{}".utf8).write(to: bundle.appendingPathComponent(".phone-pins-PHONE-2.json.icloud"))
        try? encoder.encode(PhonePins(requests: [.pin(url: "https://no.example/", title: "No", spaceID: space.id, at: clockA.now)]))
            .write(to: bundle.appendingPathComponent("phone-pins-../x.json".replacingOccurrences(of: "/", with: "_")))

        clockA.advance(by: 10)
        syncA.poll()
        let pinned = a.children(of: space.pinnedContainerID).map(\.id)
        expect(pinned.last == pin.id && a.item(pin.id)?.tab?.url == "https://phone.example/later" && a.item(pin.id)?.tab?.savedTitle == "Later",
               "the phone's pin is the last pinned tab, with the request's id (\(pinned))")
        expect(a.children(of: reading.id).map(\.id) == [filed.id], "a pin to a folder lands in it")
        expect(a.item(old.id) == nil && a.archive.first?.id == old.id && a.archive.first?.wasPinned == true,
               "the tab the phone unpinned is archived")
        expect(!a.allTabs().contains { $0.tab?.url == "https://no.example/" }, "only a phone's own file name is read")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let manifestURL = bundle.appendingPathComponent(SettingsSync.manifestName)
        let listed = (try? Data(contentsOf: manifestURL)).flatMap { try? decoder.decode(SyncManifest.self, from: $0) }?.phonePinsHandled ?? [:]
        expect(Set(listed.keys) == [pin.id, filed.id, unpin.id], "the manifest lists what was handled, for the phone to drop")
        expect(a.integrityProblems().isEmpty, "the sidebar is sound")

        clockB.advance(by: 20)
        syncB.poll()
        expect(b.children(of: space.pinnedContainerID).map(\.id) == pinned && b.children(of: reading.id).map(\.id) == [filed.id],
               "the second Mac gets the pins with the bundle, once")
        expect(b.item(old.id) == nil, "and the unpin")
        let manifest = try? Data(contentsOf: manifestURL)
        syncB.poll()
        expect((try? Data(contentsOf: manifestURL)) == manifest, "nothing is carried out twice: a look writes nothing new")

        // Unpinned on the Mac while the phone's file still holds the request: it stays unpinned on both.
        clockA.advance(by: 30)
        a.archiveTab(pin.id, reason: .manual)
        syncA.poll()
        clockB.advance(by: 40)
        syncB.poll()
        syncA.poll()
        expect(a.item(pin.id) == nil && b.item(pin.id) == nil, "a request handled once never pins again")

        // A Mac relaunched remembers what it handled, and so does one that turned sync off and on again. (The two Macs
        // share one sync.json here: the second stops first, and the first's waiting save is written before the relaunch.)
        syncB.disable()
        syncA.flushSaves()
        let again = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        again.start()
        clockA.advance(by: 50)
        again.poll()
        expect(a.item(pin.id) == nil, "and so after a relaunch")
        again.disable()
        expect(again.enable(folder: folder) == .synced || again.pendingChoice != nil, "sync on again")
        again.useLocal()
        again.poll()
        expect(a.item(pin.id) == nil, "and after Stop Syncing and syncing again")
        again.disable()
        syncA.disable()
    }

    /// Send Tabs to Your Mac (u/VonkOne, Reddit 14 Dec 2026): a tab left on the phone lands at the top of the Space's
    /// Today as the phone's tab, follows the page the phone leaves it on next, and stops following once browsed on the
    /// Mac; a request this Mac handled is never carried out again.
    @MainActor
    private static func syncPutsTabsLeftOnThePhoneInToday() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let space = store.orderedSpaces[0]
        let mine = store.createTab(url: "https://mac.example/", in: space.id, pinned: false, select: false)
        // The Today it lands on: this Mac's tab and any tab an earlier test in this process left in the shared data
        // folder, which a store made here loads. One left there failed `== [tab, mine]` with CI's message (14-15 Dec).
        let today = store.children(of: space.todayContainerID).map(\.id)
        let sync = SettingsSyncService(store: store, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "the Mac writes its bundle")
        let bundle = folder.appendingPathComponent(SettingsSync.folderName)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let file = bundle.appendingPathComponent(PhonePins.fileName(device: "PHONE-1"))
        let tab = UUID()
        let left = PhonePins.Request.today(tabID: tab, url: "https://phone.example/a", title: "A", spaceID: space.id, at: clock.now)
        try? encoder.encode(PhonePins(requests: [left])).write(to: file)

        clock.advance(by: 10)
        sync.poll()
        expect(today.contains(mine.id) && store.children(of: space.todayContainerID).map(\.id) == [tab] + today,
               "the phone's tab is on top of Today")
        expect(store.item(tab)?.tab?.url == "https://phone.example/a" && store.item(tab)?.tab?.savedTitle == "A", "with its page and title")

        let next = PhonePins.Request.update(tabID: tab, url: "https://phone.example/b", title: "B", fromURL: "https://phone.example/a",
                                            at: clock.now)
        try? encoder.encode(PhonePins(requests: [left, next])).write(to: file)
        clock.advance(by: 10)
        sync.poll()
        expect(store.item(tab)?.tab?.url == "https://phone.example/b" && store.item(tab)?.tab?.savedTitle == "B", "it follows the phone's page")
        expect(store.children(of: space.todayContainerID).count == today.count + 1, "added once")

        store.updateTab(tab, url: "https://mac.example/elsewhere", title: "Elsewhere")
        let again = PhonePins.Request.update(tabID: tab, url: "https://phone.example/c", title: "C", fromURL: "https://phone.example/b",
                                             at: clock.now)
        try? encoder.encode(PhonePins(requests: [left, next, again])).write(to: file)
        clock.advance(by: 10)
        sync.poll()
        expect(store.item(tab)?.tab?.url == "https://mac.example/elsewhere", "browsed on the Mac: left alone")

        store.archiveTab(tab, reason: .manual)
        clock.advance(by: 10)
        sync.poll()
        expect(store.item(tab) == nil, "closed on the Mac, it stays closed while the phone's file still holds it")
        expect(store.integrityProblems().isEmpty, "the sidebar is sound")
        sync.disable()
    }

    @MainActor
    private static func syncEasels() {
        syncCarriesAnEaselAndItsPicture()
        syncMergesEaselEditsFromBothMacs()
        syncDeletesAnEaselDeletedOnTheOtherMac()
        syncPrunesADeletedEaselFromTheBundle()
        syncLeavesEaselsAloneForAnOlderCrasBundle()
        syncHoldsABundleWhileAnEaselArrives()
        importNeverDeletesAnEasel()
        syncNeverTouchesABadEaselPath()
        syncWritesSoonAfterAnEaselChange()
        syncLooksWithoutReadingAnIdleEasel()
        syncChangesAnOpenEaselOnItsCanvas()
        syncKeepsTheEaselsOfTheMacThatUpdatedFirst()
        syncTakesTheRealEaselOverABlankCopy()
        importKeepsARealEaselOverABlankCopy()
        syncPutsBackAnEaselFileGoneFromTheFolder()
        syncNeverSendsAnUnreadableEaselAsDeleted()
        syncSaysWhenAnEaselCannotBeSaved()
        syncKeepsTheEaselsOfTheMacThatUpdatedFirstAfterTheOtherWroteOnAnOlderCra()
        syncNeverSendsAnUnreadableEaselAsDeletedAfterARelaunch()
        syncHoldsItsBundleWhileAnUnreadableEaselHasNoCopyToSend()
        useThatSidebarThatFailsAsksAgainOnlyForANewBundle()
        syncNeverFollowsALinkedEaselsFolder()
        syncWritesNoPictureThroughALinkedEaselFolder()
        syncNeverCopiesInALinkedPicture()
        syncNeverSendsAnEaselFolderItCannotListAsEmpty()
        syncSaysWhenItCannotListTheEaselFolder()
        syncWritesWithNoEaselFolder()
        syncClosesAnOpenEaselDeletedThereAfterAFailedTry()
        syncCopiesAPictureTheOtherMacGotBack()
        syncRewritesADamagedPictureInTheFolder()
        syncTakesNoBundleWhileItCannotListTheEaselFolder()
        syncStartsNoPictureTaskAgainForAPictureItCannotRead()
        flushWritesASaveThatWaitsOutItsDelay()
        easelFolderWatcherReportsASave()
        syncTakesAnEaselRewrittenBetweenItsLookAndItsApplyAtTheNextLook()
        syncWritesNoEaselBeforeItsPicturesAreInTheFolder()
        syncAppliesNothingBeforeThePicturesItLacksAreCopied()
        syncStartsNoSecondPictureTaskWhileOneRuns()
        syncAppliesNothingWhenAPictureCopyFails()
        syncLooksWithoutReadingAPictureOnTheMainThread()
        syncTakesABundleWrittenWhileItsPicturesCopy()
        syncWritesNoPictureThroughAFolderLinkedWhileTheTaskWaits()
        syncSendsAPictureOnceItCanBeReadAgain()
        exportCopiesItsPicturesOffTheMainThread()
        importCopiesThePicturesItLacksOffTheMainThread()
        settingsTurnsExportBackOnOnceItAnswers()
        exportKeepsThePicturesOfAnEaselDeletedWhileItCopies()
        exportKeepsAnEaselDeletedBeforeItsPictureCopied()
        exportKeepsTheFileOfAnEaselRowDeletedWhileItCopies()
        bundleWriteFollowsNoLinkSwappedInOnceItMayWrite()
        bundleDirectoryWritesThroughNoLinkAtAnyLevel()
        exportNamesAPictureItCouldNotWrite()
        syncSendsAPictureOnceTheBundleTakesItAgain()
        syncWritesThroughACraLinkTheUserMade()
        syncWritesThroughACraLinkSetUpOnAnOlderCra()
        syncPrunesATempFileAWriteLeftBehind()
        syncRemovesProviderConflictCopies()
        syncReadsNoPictureThroughALinkSwappedInWhileTheTaskWaits()
        syncReadsNoFIFOSwappedInWhileTheTaskWaits()
        syncReadsNoFIFONamedAsAnEaselFile()
        bundleReadWaitsOnNoFIFOSwappedInAfterItsCheck()
        bundleReadFollowsNoLinkSwappedInAfterItsCheck()
        exportWritesTheSidebarOfTheEaselsItListed()
        useThatSidebarHashesAPictureOffTheMainThread()
        importNamesAPictureGoneBeforeItApplies()
    }

    // MARK: Picture work off the main thread (#4)

    /// The other Mac writes its easels before its manifest, so a look can find a whole bundle and the apply a moment later
    /// an easel file the next manifest names (seen with two copies of Cra on one folder, PR #894 review). That is the
    /// bundle still being written: no fault and no "could not be saved" in Settings, and the next look applies it.
    @MainActor
    private static func syncTakesAnEaselRewrittenBetweenItsLookAndItsApplyAtTheNextLook() {
        let macs = EaselMacs()
        defer { macs.done() }
        let id = UUID()
        saveEasel(Easel(id: id, title: "First"), in: macs.easelsA)
        macs.syncAToB()
        expect(loadEasel(id, in: macs.easelsB)?.title == "First", "the second Mac has the easel")
        // The first Mac writes a second bundle; the second Mac looks at it, and before it applies it the first Mac
        // writes its third, easel file first.
        saveEasel(Easel(id: id, title: "Second"), in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        macs.syncB.lookedAtBundle = {
            saveEasel(Easel(id: id, title: "Third"), in: macs.easelsA)
            macs.clockA.advance(by: 10); macs.syncA.poll()
        }
        macs.clockB.advance(by: 10); macs.syncB.poll()
        macs.syncB.lookedAtBundle = {}
        expect(macs.syncB.error == nil, "a bundle still being written is no error in Settings: \(macs.syncB.error ?? "")")
        // The next look finds the third bundle whole and applies it.
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(loadEasel(id, in: macs.easelsB)?.title == "Third", "the next look applies the easel")
        expect(macs.syncB.error == nil, "and Settings shows no error")
    }

    /// A write copies its pictures on a picture task: the easels, the files and the manifest wait for it.
    @MainActor
    private static func syncWritesNoEaselBeforeItsPicturesAreInTheFolder() {
        let macs = EaselMacs()
        defer { macs.done() }
        let held = HeldPictures()
        held.hold(macs.syncA)
        let (easel, pictures) = pictured("Its picture copied first")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        expect(!held.tasks.isEmpty && macs.manifest?.easels?["Easels/\(easel.id.uuidString).json"] == nil,
               "the bundle doesn't name the easel while its picture is being copied")
        held.runAll()
        expect(macs.manifest?.easels?["Easels/\(easel.id.uuidString)/\(pictures.keys.first!)"] != nil,
               "once the copy is done, the write names the easel and its picture")
    }

    /// An apply copies the pictures this Mac lacks on a picture task: the easels and the sidebar wait for it.
    @MainActor
    private static func syncAppliesNothingBeforeThePicturesItLacksAreCopied() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Copied in first")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        let tab = macs.a.createTab(url: "https://example.com/beside-the-easel")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let held = HeldPictures()
        held.hold(macs.syncB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        // The look hashes the folder's picture first; the apply then copies it.
        held.runAll()
        expect(!held.tasks.isEmpty && !macs.b.document.items.contains { $0.id == tab.id } && loadEasel(easel.id, in: macs.easelsB) == nil,
               "neither the sidebar nor the easel is applied while the picture is being copied")
        held.runAll()
        expect(macs.b.document.items.contains { $0.id == tab.id } && loadEasel(easel.id, in: macs.easelsB) == easel,
               "once it is here, both are")
    }

    @MainActor
    private static func syncStartsNoSecondPictureTaskWhileOneRuns() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Being copied")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        let held = HeldPictures()
        held.hold(macs.syncA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        macs.syncA.poll()
        macs.clockA.advance(by: 30)
        expect(held.tasks.count == 1, "a look while a picture task runs waits for it (\(held.tasks.count) tasks)")
    }

    /// A picture copy that fails leaves the sidebar and the easels as they were, and Settings says why.
    @MainActor
    private static func syncAppliesNothingWhenAPictureCopyFails() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Its copy fails")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        let tab = macs.a.createTab(url: "https://example.com/beside-a-failed-copy")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let held = HeldPictures()
        held.hold(macs.syncB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        held.runAll()
        // Between the look and the copy, the folder's picture changes.
        try? Data("other bytes".utf8).write(to: macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(pictures.keys.first!)"))
        held.runAll()
        expect(!macs.b.document.items.contains { $0.id == tab.id } && loadEasel(easel.id, in: macs.easelsB) == nil && macs.syncB.error != nil,
               "nothing else is applied, and Settings says the easels couldn't be saved")
    }

    /// A look hashes a picture it hasn't seen on a picture task, not on the main thread.
    @MainActor
    private static func syncLooksWithoutReadingAPictureOnTheMainThread() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Hashed off the main thread")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let held = HeldPictures()
        held.hold(macs.syncB)
        let reads = macs.syncB.easelReads
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(held.tasks.count == 1 && macs.syncB.easelReads == reads + 1,
               "the look reads only the easel's JSON, and hands the picture to a task (\(macs.syncB.easelReads - reads) reads)")
    }

    /// Another Mac wrote while this one copied its pictures, and the write that followed went over that bundle unseen.
    @MainActor
    private static func syncTakesABundleWrittenWhileItsPicturesCopy() {
        let macs = EaselMacs()
        defer { macs.done() }
        let held = HeldPictures()
        held.hold(macs.syncA)
        let (easel, pictures) = pictured("Copied while the other Mac writes")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let tab = macs.b.createTab(url: "https://example.com/written-meanwhile")
        macs.clockB.advance(by: 10); macs.syncB.poll()
        held.runAll()
        expect(macs.a.document.items.contains { $0.id == tab.id }, "once its pictures are copied, the first Mac takes the bundle written meanwhile")
    }

    /// A peer put a link in place of an easel's picture folder while the picture task waited: the copy went through it.
    @MainActor
    private static func syncWritesNoPictureThroughAFolderLinkedWhileTheTaskWaits() {
        let macs = EaselMacs()
        defer { macs.done() }
        let outside = outsideFolder(in: macs)
        let held = HeldPictures()
        held.hold(macs.syncA)
        let (easel, pictures) = pictured("Relinked while its copy waits")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let pictureFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)")
        try? FileManager.default.createDirectory(at: pictureFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: pictureFolder, withDestinationURL: outside)
        held.runAll()
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: outside.path))?.sorted()
        expect(left == ["keep.txt", "sub", "sub/x.txt"], "the folder the link points at gets no picture (\(left ?? []))")
    }

    /// A picture this Mac couldn't read stayed out of the bundle once its permissions were fixed, which change
    /// neither its size nor its date.
    @MainActor
    private static func syncSendsAPictureOnceItCanBeReadAgain() {
        let macs = EaselMacs()
        let (easel, pictures) = pictured("Readable again")
        let name = pictures.keys.first!
        let picture = macs.easelsA.appendingPathComponent("\(easel.id.uuidString)/\(name)")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: picture.path)
            macs.done()
        }
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: picture.path)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: picture.path)
        macs.clockA.advance(by: 30)
        expect(macs.manifest?.easels?["\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(name)"] != nil,
               "the next look sends the picture it can read again")
    }

    /// Export… read, hashed and copied its pictures on the main thread, and Settings hung until they were done.
    @MainActor
    private static func exportCopiesItsPicturesOffTheMainThread() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-export-off-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easels = dir.appendingPathComponent("Easels", isDirectory: true)
        let (easel, pictures) = pictured("Exported off the main thread")
        saveEasel(easel, pictures: pictures, in: easels)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easels)
        let held = HeldPictures()
        held.hold(sync)
        sync.export(to: dir.appendingPathComponent("export", isDirectory: true)) { _ in }
        expect(held.tasks.count == 1, "Export… hands its picture copy to a task (\(held.tasks.count) tasks)")
    }

    /// What Export… leaves in its folder when the user deletes an easel, which has a row, while its picture copy waits;
    /// `exportedBefore`: the folder holds its pictures from an earlier Export…, and a second easel's picture is copied.
    @MainActor
    private static func exportAfterDeletingAnEaselWhileItsCopyWaits(exportedBefore: Bool)
        -> (easel: Easel, manifest: SyncManifest?, sidebar: String?, folder: URL, dir: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-export-deleted-\(UUID().uuidString)", isDirectory: true)
        let easels = dir.appendingPathComponent("Easels", isDirectory: true), exported = dir.appendingPathComponent("export", isDirectory: true)
        let (easel, pictures) = pictured("Deleted while Export… copies")
        saveEasel(easel, pictures: pictures, in: easels)
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        _ = store.createTab(url: easel.url)
        let sync = SettingsSyncService(store: store, clock: clock, device: "Studio", deviceID: "studio", easels: easels)
        if exportedBefore {
            sync.runPictures = picturesInPlace
            expect(answer { sync.export(to: exported, done: $0) } == .some(nil), "the first Export… writes the easel and its picture")
            let (other, otherPictures) = pictured("Copied by the second Export…")
            saveEasel(other, pictures: otherPictures, in: easels)
        }
        let held = HeldPictures()
        held.hold(sync)
        var said: String?? = nil
        sync.export(to: exported) { said = .some($0) }
        EaselFolder.remove(easel.id, in: easels)
        held.runAll()
        expect(said == .some(nil), "Export… answers that it exported (\(String(describing: said)))")
        let folder = exported.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let manifest = (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.manifestName)))
            .flatMap { try? decoder.decode(SyncManifest.self, from: $0) }
        let sidebar = (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.sidebarName))).map { String(decoding: $0, as: UTF8.self) }
        return (easel, manifest, sidebar, folder, dir)
    }

    /// Whether the export names the easel's JSON, and holds every file its manifest names.
    private static func exportHoldsTheEaselAndWhatItNames(_ easel: Easel, _ manifest: SyncManifest?, in folder: URL) -> Bool {
        guard let named = manifest?.easels else { return false }
        let held = named.keys.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        return held && named["\(SettingsSync.easelsName)/\(easel.id.uuidString).json"] != nil
    }

    /// An easel deleted while Export… copied another's picture kept its JSON in the export and lost the pictures an
    /// earlier Export… had put there (Greptile, PR #894).
    @MainActor
    private static func exportKeepsThePicturesOfAnEaselDeletedWhileItCopies() {
        let (easel, manifest, _, folder, dir) = exportAfterDeletingAnEaselWhileItsCopyWaits(exportedBefore: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        expect(exportHoldsTheEaselAndWhatItNames(easel, manifest, in: folder),
               "the export holds the deleted easel and every picture it names (\(manifest?.easels?.keys.sorted() ?? []))")
    }

    /// An easel deleted while Export… waited to copy its picture went into the export naming a picture it didn't hold.
    @MainActor
    private static func exportKeepsAnEaselDeletedBeforeItsPictureCopied() {
        let (easel, manifest, _, folder, dir) = exportAfterDeletingAnEaselWhileItsCopyWaits(exportedBefore: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        expect(exportHoldsTheEaselAndWhatItNames(easel, manifest, in: folder),
               "the export holds the deleted easel and every picture it names (\(manifest?.easels?.keys.sorted() ?? []))")
    }

    /// An easel deleted while Export… copied left its row in the exported sidebar without its file: Import of that export
    /// opened the row as a blank easel.
    @MainActor
    private static func exportKeepsTheFileOfAnEaselRowDeletedWhileItCopies() {
        let (easel, manifest, sidebar, _, dir) = exportAfterDeletingAnEaselWhileItsCopyWaits(exportedBefore: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let row = sidebar?.contains(easel.id.uuidString) == true
        let file = manifest?.easels?["\(SettingsSync.easelsName)/\(easel.id.uuidString).json"] != nil
        expect(row == file, "the export holds the deleted easel's row with its file, or neither (row: \(row), file: \(file))")
    }

    /// A peer swapped an easel's picture folder in the bundle for a link once the coordinator let the write go, after
    /// any check: the write followed the link out of the bundle.
    @MainActor
    private static func bundleWriteFollowsNoLinkSwappedInOnceItMayWrite() {
        let macs = EaselMacs()
        defer { macs.done() }
        let outside = outsideFolder(in: macs)
        let id = UUID().uuidString
        let pictureFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        try? SettingsSyncService.coordinatedWrite(Data("a picture".utf8), to: "\(SettingsSync.easelsName)/\(id)/p.png", in: macs.bundle) {
            try? FileManager.default.removeItem(at: pictureFolder)
            try? FileManager.default.createSymbolicLink(at: pictureFolder, withDestinationURL: outside)
        }
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: outside.path))?.sorted()
        expect(left == ["keep.txt", "sub", "sub/x.txt"], "the folder the link points at gets no picture (\(left ?? []))")
    }

    /// A peer's link in place of `Easels`, an easel's picture folder or the picture: a bundle write puts nothing outside
    /// the bundle, and replaces a linked picture rather than writing through it.
    @MainActor
    private static func bundleDirectoryWritesThroughNoLinkAtAnyLevel() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-bundle-links-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID().uuidString
        for (level, name) in [(1, "Easels"), (2, "the picture folder"), (3, "the picture")] {
            let root = dir.appendingPathComponent("\(level)", isDirectory: true)
            let outside = root.appendingPathComponent("outside", isDirectory: true), keep = outside.appendingPathComponent("keep.txt")
            try? FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try? Data("keep".utf8).write(to: keep)
            let folder = root.appendingPathComponent("sync/\(SettingsSync.folderName)", isDirectory: true)
            let path = "\(SettingsSync.easelsName)/\(id)/p.png"
            let parts = [folder] + (1...3).map { folder.appendingPathComponent(path.split(separator: "/").prefix($0).joined(separator: "/")) }
            try? FileManager.default.createDirectory(at: parts[level].deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(at: parts[level], withDestinationURL: level == 3 ? keep : outside)
            try? BundleDirectory.write(Data("a picture".utf8), to: path, in: folder)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: outside.path))?.sorted()
            let kept = (try? Data(contentsOf: keep)) == Data("keep".utf8)
            let replaced = level < 3 || (try? Data(contentsOf: parts[3])) == Data("a picture".utf8)
            expect(left == ["keep.txt"] && kept && replaced, "a link in place of \(name) takes no write out of the bundle (\(left ?? []))")
        }
    }

    /// A picture Export… couldn't write left its easel out of the export, and Export… said it had exported.
    @MainActor
    private static func exportNamesAPictureItCouldNotWrite() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-export-unwritable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easels = dir.appendingPathComponent("Easels", isDirectory: true), exported = dir.appendingPathComponent("export", isDirectory: true)
        let (easel, pictures) = pictured("Its picture can't be exported")
        saveEasel(easel, pictures: pictures, in: easels)
        // A file where the easel's picture folder goes: the picture can't be written.
        let inTheWay = exported.appendingPathComponent("\(SettingsSync.folderName)/\(SettingsSync.easelsName)/\(easel.id.uuidString)")
        try? FileManager.default.createDirectory(at: inTheWay.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("in the way".utf8).write(to: inTheWay)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easels)
        sync.runPictures = picturesInPlace
        let said = answer { sync.export(to: exported, done: $0) }
        expect(said??.contains(pictures.keys.first!) == true, "Export… names the picture it couldn't write (\(String(describing: said)))")
    }

    /// A picture sync couldn't write into the bundle stayed out of every later bundle, with no error, until a relaunch.
    @MainActor
    private static func syncSendsAPictureOnceTheBundleTakesItAgain() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Sent once the way is clear")
        let inTheWay = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)")
        try? FileManager.default.createDirectory(at: inTheWay.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("in the way".utf8).write(to: inTheWay)
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let said = macs.syncA.error
        try? FileManager.default.removeItem(at: inTheWay)
        macs.clockA.advance(by: 30)
        let sent = macs.manifest?.easels?["\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(pictures.keys.first!)"] != nil
        expect(said != nil && sent, "sync says it couldn't write the picture, and sends it at the next look (\(said ?? "no error"), sent: \(sent))")
    }

    /// Whether sync, set up by `setUp` with the folder `<dir>/Sync` whose `Cra` links to `target`, writes its bundle into `target`.
    @MainActor
    private static func syncWritesIntoTheLinkedFolder(_ target: String, setUp: (SettingsSyncService, _ picked: URL) -> Void) -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-linked-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent(target, isDirectory: true), picked = dir.appendingPathComponent("Sync", isDirectory: true)
        try? FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: picked.appendingPathComponent(SettingsSync.folderName), withDestinationURL: real)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio",
                                       easels: dir.appendingPathComponent("Easels", isDirectory: true))
        sync.runPictures = picturesInPlace
        defer { sync.disable() }
        setUp(sync, picked)
        return FileManager.default.fileExists(atPath: real.appendingPathComponent(SettingsSync.manifestName).path)
    }

    /// The user picked a folder whose `Cra` links to a folder named otherwise, or picked that link itself: every bundle
    /// write failed, or went to a new `Cra` inside the target.
    @MainActor
    private static func syncWritesThroughACraLinkTheUserMade() {
        let throughFolder = syncWritesIntoTheLinkedFolder("Dropbox/Settings") { sync, picked in _ = sync.enable(folder: picked) }
        let throughLink = syncWritesIntoTheLinkedFolder("Dropbox/Settings") { sync, picked in
            _ = sync.enable(folder: picked.appendingPathComponent(SettingsSync.folderName))
        }
        expect(throughFolder && throughLink, "sync writes into the folder the Cra link points at (picked its folder: \(throughFolder), the link: \(throughLink))")
    }

    /// Sync set up on v0.1.58 with a folder whose `Cra` is a link: after the update, every bundle write failed.
    @MainActor
    private static func syncWritesThroughACraLinkSetUpOnAnOlderCra() {
        let written = syncWritesIntoTheLinkedFolder("Dropbox/\(SettingsSync.folderName)") { sync, picked in
            sync.disable()
            // sync.json as v0.1.58 saved it: the picked folder, links unresolved.
            let json = #"{"devices":[],"location":{"folder":{"_0":"\#(picked.path)"}}}"#
            try? Data(json.utf8).write(to: AppPaths.file("sync.json"))
            let clock = ManualScheduler()
            let relaunched = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio",
                                                 easels: picked.deletingLastPathComponent().appendingPathComponent("Easels", isDirectory: true))
            relaunched.runPictures = picturesInPlace
            relaunched.poll()
            relaunched.disable()
        }
        expect(written, "sync set up on an older Cra writes into the folder its Cra link points at")
    }

    /// Temp files a bundle write left at the bundle's root and in an easel's picture folder, when Cra stopped before
    /// their rename, go at the next write.
    @MainActor
    private static func syncPrunesATempFileAWriteLeftBehind() {
        let (easel, pictures) = pictured("A write stopped beside it")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let left = [macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)/.\(pictures.keys.first!).\(UUID().uuidString).tmp"),
                    macs.bundle.appendingPathComponent(".\(SettingsSync.manifestName).\(UUID().uuidString).tmp")]
        for file in left { try? Data("half a file".utf8).write(to: file) }
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let kept = left.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
        expect(kept.isEmpty, "the next write removes the temp files left behind (\(kept))")
    }

    // promise: #1562
    /// Two macOS users of one Mac on a OneDrive folder (Discord #help, 11 Dec): OneDrive kept every write that crossed the
    /// other's as `sidebar-<computer>-<n>.json` and the folder filled with them. The next write removes the providers'
    /// copies of the bundle's four files, and leaves the iPhone's pin file, the easels and a file of the user's.
    @MainActor
    private static func syncRemovesProviderConflictCopies() {
        let macs = EaselMacs()
        defer { macs.done() }
        let copies = ["sidebar-hector's mbp.json", "sidebar-hector's mbp-44.json", "manifest-hector's mbp-34.json",
                      "settings-hector's mbp.json", "sidebar (Studio's conflicted copy 2026-12-11).json", "keybindings 2.json",
                      "manifest.sync-conflict-20261211-184200-ABCDEFG.json"]
        let kept = ["phone-pins-iPhone.json", "notes.json"]
        for name in copies + kept { try? Data("{}".utf8).write(to: macs.bundle.appendingPathComponent(name)) }
        let folder = macs.bundle.appendingPathComponent("sidebar 3.json", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tab = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: macs.bundle.path)) ?? [])
        expect(names.isDisjoint(with: copies), "the next write removes the providers' conflict copies (\(names.intersection(copies).sorted()))")
        expect(names.isSuperset(of: kept + ["sidebar 3.json"] + [SettingsSync.manifestName] + SettingsSync.fileNames),
               "and leaves the bundle, the iPhone's pins, a file of the user's and a folder (\(names.sorted()))")
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(macs.b.item(tab.id)?.tab?.url == "https://example.com/a-change-to-write", "the other Mac still applies the bundle")
    }

    /// Settings turns Export… and Import… off while one runs, and back on once it answers.
    @MainActor
    private static func settingsTurnsExportBackOnOnceItAnswers() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-export-answers-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easels = dir.appendingPathComponent("Easels", isDirectory: true)
        let (easel, pictures) = pictured("Exported while Settings waits")
        saveEasel(easel, pictures: pictures, in: easels)
        let clock = ManualScheduler()
        let sync = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easels)
        let held = HeldPictures()
        held.hold(sync)
        var said: String?? = nil
        sync.export(to: dir.appendingPathComponent("export", isDirectory: true)) { said = .some($0) }
        let waiting = sync.transferring && said == nil
        held.runAll()
        expect(waiting && !sync.transferring && said == .some(nil), "Export… stays off until it answers that it exported")
    }

    /// Import… hashed the bundle's pictures and copied the ones this Mac lacks on the main thread.
    @MainActor
    private static func importCopiesThePicturesItLacksOffTheMainThread() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-off-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let exported = dir.appendingPathComponent("export", isDirectory: true)
        let (easel, pictures) = pictured("Imported off the main thread")
        saveEasel(easel, pictures: pictures, in: easelsA)
        let clock = ManualScheduler()
        let syncA = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easelsA)
        syncA.runPictures = picturesInPlace
        syncA.export(to: exported) { _ in }
        let syncB = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "MacBook", deviceID: "macbook", easels: easelsB)
        let held = HeldPictures()
        held.hold(syncB)
        syncB.importBundle(from: exported) { _ in }
        expect(held.tasks.count == 1, "Import… hands its picture reads to a task (\(held.tasks.count) tasks)")
    }

    /// How many files the second Mac's picture task reads when `swap` replaces the folder's picture while the task waits.
    @MainActor
    private static func readsAfterSwappingThePicture(_ swap: (_ picture: URL, _ bytes: Data, _ dir: URL) -> Void) -> Int {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Swapped while its task waits")
        let (name, bytes) = pictures.first!
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let held = HeldPictures()
        held.hold(macs.syncB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        let reads = macs.syncB.easelReads
        let inFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(name)")
        try? FileManager.default.removeItem(at: inFolder)
        swap(inFolder, bytes, macs.dir)
        held.runAll()
        return macs.syncB.easelReads - reads
    }

    /// A peer swapped a bundle picture for a link to a file elsewhere while the picture task waited: the task read through it.
    @MainActor
    private static func syncReadsNoPictureThroughALinkSwappedInWhileTheTaskWaits() {
        let reads = readsAfterSwappingThePicture { picture, bytes, dir in
            let elsewhere = dir.appendingPathComponent("elsewhere.png")
            try? bytes.write(to: elsewhere)
            try? FileManager.default.createSymbolicLink(at: picture, withDestinationURL: elsewhere)
        }
        expect(reads == 0, "the task reads nothing through the link (\(reads) reads)")
    }

    /// A FIFO in place of a bundle picture is never read: the read would wait for a writer for ever.
    @MainActor
    private static func syncReadsNoFIFOSwappedInWhileTheTaskWaits() {
        let reads = readsAfterSwappingThePicture { picture, _, _ in _ = mkfifo(picture.path, 0o644) }
        expect(reads == 0, "the task leaves the FIFO alone (\(reads) reads)")
    }

    /// A peer's FIFO named as an easel file in the bundle: opening it on the main thread waited for a writer for ever.
    /// The test holds it open for writing, so a read tried returns and is counted rather than hanging the suite.
    @MainActor
    private static func syncReadsNoFIFONamedAsAnEaselFile() {
        let easel = Easel(title: "Its file turned into a FIFO")
        let macs = EaselMacs([(easel, [:])])
        defer { macs.done() }
        let file = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString).json")
        try? FileManager.default.removeItem(at: file)
        _ = mkfifo(file.path, 0o644)
        let writer = open(file.path, O_RDWR)
        defer { close(writer) }
        let reads = macs.syncB.easelReads
        macs.clockB.advance(by: 30)
        expect(macs.syncB.easelReads == reads, "the look leaves the FIFO alone (\(macs.syncB.easelReads - reads) reads)")
    }

    /// A peer swapped an easel file for a FIFO after its check: the file coordinator opened it before the read and waited
    /// for a writer for ever, on the main thread. A read that waits stops the suite here.
    @MainActor
    private static func bundleReadWaitsOnNoFIFOSwappedInAfterItsCheck() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-bundle-fifo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = "\(SettingsSync.easelsName)/\(UUID().uuidString).json", file = dir.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("an easel".utf8).write(to: file)
        let read = SettingsSyncService.coordinatedRead(path, in: dir) {
            try? FileManager.default.removeItem(at: file)
            _ = mkfifo(file.path, 0o644)
        }
        expect(read == nil, "the read takes nothing from the FIFO")
    }

    /// A peer swapped an easel's picture folder in the bundle for a link after the read's check: the read took a file
    /// from outside the bundle.
    @MainActor
    private static func bundleReadFollowsNoLinkSwappedInAfterItsCheck() {
        let macs = EaselMacs()
        defer { macs.done() }
        let outside = outsideFolder(in: macs)
        try? Data("outside".utf8).write(to: outside.appendingPathComponent("p.png"))
        let id = UUID().uuidString
        let pictureFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        try? Data("a picture".utf8).write(to: pictureFolder.appendingPathComponent("p.png"))
        let read = SettingsSyncService.coordinatedRead("\(SettingsSync.easelsName)/\(id)/p.png", in: macs.bundle) {
            try? FileManager.default.removeItem(at: pictureFolder)
            try? FileManager.default.createSymbolicLink(at: pictureFolder, withDestinationURL: outside)
        }
        expect(read == nil, "the read takes nothing through the link (\(read.map { String(decoding: $0, as: UTF8.self) } ?? "nothing"))")
    }

    /// An easel made while Export… copied a picture went into the exported sidebar without its file: Import of that
    /// export opened its row as a blank easel (Greptile, PR #894).
    @MainActor
    private static func exportWritesTheSidebarOfTheEaselsItListed() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-export-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easels = dir.appendingPathComponent("Easels", isDirectory: true), exported = dir.appendingPathComponent("export", isDirectory: true)
        let (easel, pictures) = pictured("Exported while another is made")
        saveEasel(easel, pictures: pictures, in: easels)
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let sync = SettingsSyncService(store: store, clock: clock, device: "Studio", deviceID: "studio", easels: easels)
        let held = HeldPictures()
        held.hold(sync)
        var said: String?? = nil
        sync.export(to: exported) { said = .some($0) }
        let made = Easel(title: "Made while Export… copies")
        saveEasel(made, in: easels)
        _ = store.createTab(url: made.url)
        held.runAll()
        let folder = exported.appendingPathComponent(SettingsSync.folderName, isDirectory: true)
        let sidebar = (try? Data(contentsOf: folder.appendingPathComponent(SettingsSync.sidebarName))).map { String(decoding: $0, as: UTF8.self) }
        let inSidebar = sidebar?.contains(made.id.uuidString) == true
        let file = FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(SettingsSync.easelsName)/\(made.id.uuidString).json").path)
        expect(said == .some(nil) && inSidebar == file, "the export holds the new easel's row with its file, or neither (row: \(inSidebar), file: \(file))")
    }

    /// Use That Sidebar hashed a picture that changed since the question on the main thread.
    @MainActor
    private static func useThatSidebarHashesAPictureOffTheMainThread() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-use-remote-off-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let root = dir.appendingPathComponent("sync", isDirectory: true)
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let (easel, pictures) = pictured("Hashed again after the question")
        saveEasel(easel, pictures: pictures, in: easelsA)
        let syncA = SettingsSyncService(store: SidebarStore(clock: clockA), clock: clockA, device: "Studio", deviceID: "studio", easels: easelsA)
        let syncB = SettingsSyncService(store: SidebarStore(clock: clockB), clock: clockB, device: "MacBook", deviceID: "macbook", easels: easelsB)
        syncA.runPictures = picturesInPlace
        let held = HeldPictures()
        held.hold(syncB)
        defer { syncA.disable(); syncB.disable() }
        expect(syncA.enable(folder: root) == .synced, "the first Mac syncs through a folder")
        _ = syncB.enable(folder: root)
        held.runAll()
        expect(syncB.pendingChoice != nil, "the second Mac is asked once its look hashed the picture")
        // The picture's date moves after the question: its hash is unknown again.
        let inFolder = root.appendingPathComponent("\(SettingsSync.folderName)/\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(pictures.keys.first!)")
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: inFolder.path)
        let reads = syncB.easelReads
        syncB.useRemote()
        expect(syncB.easelReads == reads && held.tasks.count == 1,
               "Use That Sidebar hands the picture to a task (\(syncB.easelReads - reads) reads, \(held.tasks.count) tasks)")
    }

    /// A picture Import copied went from this Mac before the import applied, and Settings said only "The file doesn't exist."
    @MainActor
    private static func importNamesAPictureGoneBeforeItApplies() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-gone-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let exported = dir.appendingPathComponent("export", isDirectory: true)
        let (easel, pictures) = pictured("Its picture goes during the import")
        let name = pictures.keys.first!
        saveEasel(easel, pictures: pictures, in: easelsA)
        let clock = ManualScheduler()
        let syncA = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easelsA)
        syncA.runPictures = picturesInPlace
        _ = answer { syncA.export(to: exported, done: $0) }
        let syncB = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "MacBook", deviceID: "macbook", easels: easelsB)
        // Each task's copy is gone again by the time its answer reaches the main thread.
        syncB.runPictures = { work, done in
            let result = work.run()
            try? FileManager.default.removeItem(at: easelsB.appendingPathComponent("\(easel.id.uuidString)/\(name)"))
            done(result)
        }
        let said = answer { syncB.importBundle(from: exported, done: $0) }
        expect(said??.contains(name) == true, "Import… names the picture that went (\(String(describing: said)))")
    }

    /// A test that reads a saved file next (a relaunch) flushes the save instead of sleeping past its delay.
    @MainActor
    private static func flushWritesASaveThatWaitsOutItsDelay() {
        let file = JSONStore<[String]>("flush-\(UUID().uuidString).json")
        defer { for url in [file.url, file.url.appendingPathExtension("bak")] { try? FileManager.default.removeItem(at: url) } }
        file.save(["waiting"])
        file.flush()
        expect((try? Data(contentsOf: file.url)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } == ["waiting"],
               "a flushed save is on disk when flush returns")
    }

    /// An easel folder, unlisted since (a later date, as after a relaunch) and no longer listable.
    private static func makeEaselFolderUnlistable(_ folder: URL) {
        let fm = FileManager.default
        try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceReferenceDate: 0)], ofItemAtPath: folder.path)
        try? fm.setAttributes([.posixPermissions: 0o311], ofItemAtPath: folder.path)
    }

    /// The easel folder couldn't be listed after a relaunch, and the bundle went up with no easels: the other
    /// Mac deleted every one.
    @MainActor
    private static func syncNeverSendsAnEaselFolderItCannotListAsEmpty() {
        let (easel, pictures) = pictured("In a folder this Mac can't list")
        let macs = EaselMacs([(easel, pictures)])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macs.easelsA.path)
            macs.done()
        }
        makeEaselFolderUnlistable(macs.easelsA)
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.syncAToB()
        expect(loadEasel(easel.id, in: macs.easelsB) == easel, "the other Mac keeps the easel")
    }

    @MainActor
    private static func syncSaysWhenItCannotListTheEaselFolder() {
        let macs = EaselMacs([pictured("In a folder this Mac can't list")])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macs.easelsA.path)
            macs.done()
        }
        makeEaselFolderUnlistable(macs.easelsA)
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        expect(macs.syncA.error?.contains(SettingsSync.easelsName) == true, "Settings says this Mac can't read its Easels folder")
    }

    /// A bundle applied while this Mac's easel folder couldn't be listed skipped the other Mac's edits, and was
    /// remembered: the next write sent the old copies back as the newer ones.
    @MainActor
    private static func syncTakesNoBundleWhileItCannotListTheEaselFolder() {
        let (easel, pictures) = pictured("Edited while the other folder can't be listed")
        let macs = EaselMacs([(easel, pictures)])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macs.easelsB.path)
            macs.done()
        }
        var renamed = easel
        renamed.title = "Renamed on the first Mac"
        saveEasel(renamed, in: macs.easelsA)
        makeEaselFolderUnlistable(macs.easelsB)
        macs.syncAToB()
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macs.easelsB.path)
        macs.clockB.advance(by: 30)
        expect(loadEasel(easel.id, in: macs.easelsB)?.title == renamed.title, "once the folder lists again, the second Mac takes the edit")
    }

    /// A picture this Mac hashed that turns unreadable at the same size and date (its permissions changed) started
    /// picture tasks without end, and no look ran meanwhile.
    @MainActor
    private static func syncStartsNoPictureTaskAgainForAPictureItCannotRead() {
        let (easel, pictures) = pictured("Unreadable at the same size and date")
        let macs = EaselMacs([(easel, pictures)])
        let name = pictures.keys.first!
        let picture = macs.easelsA.appendingPathComponent("\(easel.id.uuidString)/\(name)")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: picture.path)
            macs.done()
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: picture.path)
        try? FileManager.default.removeItem(at: macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(name)"))
        let held = HeldPictures()
        held.hold(macs.syncA)
        // The writing Mac finds the picture gone from its bundle and writes it again after a minute.
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        for _ in 0..<4 { macs.clockA.advance(by: 30) }
        held.runAll()
        expect(held.tasks.isEmpty, "the task that couldn't read the picture is not handed over again (\(held.tasks.count) waiting)")
    }

    /// No easel made yet, so no folder: that is no easels, and the bundle still goes up.
    @MainActor
    private static func syncWritesWithNoEaselFolder() {
        let macs = EaselMacs()
        defer { macs.done() }
        try? FileManager.default.removeItem(at: macs.easelsA)
        let tab = macs.a.createTab(url: "https://example.com/written-without-an-easel-folder")
        macs.syncAToB()
        expect(macs.b.document.items.contains { $0.id == tab.id }, "the other Mac takes the bundle")
    }

    /// The other Mac deleted an easel open here, and a later easel failed to save: the try that followed
    /// found the easel already gone and never closed its windows.
    @MainActor
    private static func syncClosesAnOpenEaselDeletedThereAfterAFailedTry() {
        let open = Easel(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, title: "Open here, deleted there")
        let macs = EaselMacs([(open, [:])])
        defer { macs.done() }
        var canvas: Easel? = open
        macs.syncB.changeOpenEasel = { id, change in
            guard id == open.id, let here = canvas else { return false }
            canvas = change(here)
            if canvas == nil { EaselFolder.remove(id, in: macs.easelsB) }
            return true
        }
        var removed: Set<UUID> = []
        macs.syncB.easelsChanged = { removed.formUnion($0) }
        // An easel sorted after it that the second Mac can't save: a folder has its file's name.
        let blocked = Easel(id: UUID(uuidString: "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF")!, title: "Can't be saved")
        try? FileManager.default.createDirectory(at: macs.easelsB.appendingPathComponent(blocked.id.uuidString + ".json/taken"),
                                                 withIntermediateDirectories: true)
        EaselFolder.remove(open.id, in: macs.easelsA)
        saveEasel(blocked, in: macs.easelsA)
        macs.syncAToB()
        EaselFolder.remove(blocked.id, in: macs.easelsB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(removed.contains(open.id), "the try after the failed one still closes the deleted easel's windows")
    }

    /// The first Mac lacked a picture, then got it back without its easel changing: the second never copied it.
    @MainActor
    private static func syncCopiesAPictureTheOtherMacGotBack() {
        let (easel, pictures) = pictured("Its picture back")
        let macs = EaselMacs([(easel, [:])])
        defer { macs.done() }
        let (name, bytes) = pictures.first!
        try? bytes.write(to: macs.easelsA.appendingPathComponent("\(easel.id.uuidString)/\(name)"))
        // The same easel saved again, as its canvas does.
        saveEasel(easel, in: macs.easelsA)
        macs.syncAToB()
        expect((try? Data(contentsOf: macs.easelsB.appendingPathComponent("\(easel.id.uuidString)/\(name)"))) == bytes,
               "the second Mac copies the picture the first one got back")
    }

    /// A damaged copy of a picture in the sync folder was kept by every later write, so no Mac could take the bundle.
    @MainActor
    private static func syncRewritesADamagedPictureInTheFolder() {
        let (easel, pictures) = pictured("Its picture damaged in the folder")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let (name, bytes) = pictures.first!
        let inFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)/\(name)")
        try? Data("half a pic".utf8).write(to: inFolder)
        // The writing Mac finds its bundle damaged and writes it again after a minute.
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        for _ in 0..<4 { macs.clockA.advance(by: 30) }
        expect((try? Data(contentsOf: inFolder)) == bytes, "the write puts the picture's own bytes back")
    }

    /// Sync carried an easel's sidebar row but not the easel: on the other Mac it opened empty.
    @MainActor
    private static func syncCarriesAnEaselAndItsPicture() {
        let (easel, pictures) = pictured("Moodboard")
        var lacking = Easel(title: "Names a picture this Mac lacks")
        lacking.items = [Easel.Item(kind: .image(file: "gone.png"), frame: .init(x: 0, y: 0, width: 10, height: 10))]
        let macs = EaselMacs([(easel, pictures), (lacking, [:])])
        defer { macs.done() }
        let (name, bytes) = pictures.first!
        expect(loadEasel(easel.id, in: macs.easelsB) == easel, "an easel made on the first Mac is on the second")
        expect((try? Data(contentsOf: macs.easelsB.appendingPathComponent(easel.id.uuidString).appendingPathComponent(name))) == bytes,
               "with the picture its card shows")
        expect(Set(macs.manifest.map { Array($0.files.keys) } ?? []) == Set(SettingsSync.fileNames), "the manifest's files stay the three an older Cra reads")
        expect(macs.manifest?.easels?["Easels/\(lacking.id.uuidString)/gone.png"] == nil && loadEasel(lacking.id, in: macs.easelsB) == lacking,
               "a picture the writing Mac lacks is left out of the manifest, and its easel arrives without waiting for it")
    }

    @MainActor
    private static func syncMergesEaselEditsFromBothMacs() {
        let (easel, pictures) = pictured("Plans")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        // The first Mac renames it and writes; the second adds a card before its next look.
        var onA = easel
        onA.title = "Plans, renamed"
        saveEasel(onA, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        var onB = easel
        onB.items.append(Easel.Item(kind: .rectangle, frame: .init(x: 400, y: 400, width: 50, height: 50)))
        saveEasel(onB, in: macs.easelsB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        let merged = loadEasel(easel.id, in: macs.easelsB)
        expect(merged?.title == "Plans, renamed" && merged?.items.map(\.id) == onB.items.map(\.id),
               "the second Mac takes the first's title and keeps its own card")
        macs.clockA.advance(by: 10); macs.syncA.poll()
        expect(merged != nil && loadEasel(easel.id, in: macs.easelsA) == merged, "and the first Mac takes the merge")
    }

    @MainActor
    private static func syncDeletesAnEaselDeletedOnTheOtherMac() {
        let (easel, pictures) = pictured("Doomed")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        var removed: Set<UUID> = []
        macs.syncB.easelsChanged = { removed = $0 }
        EaselFolder.remove(easel.id, in: macs.easelsA)
        macs.syncAToB()
        let fm = FileManager.default
        expect(!fm.fileExists(atPath: macs.easelsB.appendingPathComponent(easel.id.uuidString + ".json").path)
               && !fm.fileExists(atPath: macs.easelsB.appendingPathComponent(easel.id.uuidString).path),
               "an easel deleted in Library on the first Mac is gone from the second, pictures and all")
        expect(removed == [easel.id], "and the app hears which easel went, to close its tabs")
    }

    @MainActor
    private static func syncPrunesADeletedEaselFromTheBundle() {
        let (easel, pictures) = pictured("Pruned")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        EaselFolder.remove(easel.id, in: macs.easelsA)
        macs.clockA.advance(by: 10); macs.syncA.poll()
        let easels = macs.bundle.appendingPathComponent(SettingsSync.easelsName)
        expect(!FileManager.default.fileExists(atPath: easels.appendingPathComponent(easel.id.uuidString + ".json").path)
               && !FileManager.default.fileExists(atPath: easels.appendingPathComponent(easel.id.uuidString).path),
               "the next bundle leaves a deleted easel's file and pictures out of the sync folder")
    }

    /// An older Cra writes a manifest without `easels`: its easels are unknown, not deleted.
    @MainActor
    private static func syncLeavesEaselsAloneForAnOlderCrasBundle() {
        let (easel, pictures) = pictured("Kept")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let file = macs.easelsB.appendingPathComponent(easel.id.uuidString + ".json")
        let before = try? Data(contentsOf: file)
        guard var old = macs.manifest else { return expect(false, "the first Mac wrote a manifest") }
        old.easels = nil
        old.device = "Old"; old.deviceID = "old"; old.id = UUID()
        old.writtenAt = macs.clockB.now.addingTimeInterval(5)
        macs.write(old)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(macs.syncB.otherDevices.contains("Old"), "the older Cra's bundle is applied")
        expect(before != nil && (try? Data(contentsOf: file)) == before, "and leaves this Mac's easels as they were")
        expect(macs.manifest?.easels?["Easels/\(easel.id.uuidString).json"] != nil, "this Mac's next bundle puts its easels back")
    }

    /// A bundle applies whole: a sidebar row `easel://<id>` never arrives before its easel.
    @MainActor
    private static func syncHoldsABundleWhileAnEaselArrives() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Arriving")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        let tab = macs.a.createTab(url: easel.url, title: easel.title)
        let picture = pictures.keys.first!
        macs.syncB.downloadStatus = { $0.lastPathComponent == picture ? .notDownloaded : nil }
        macs.syncAToB()
        expect(!macs.b.document.items.contains { $0.id == tab.id } && loadEasel(easel.id, in: macs.easelsB) == nil,
               "while a picture is still downloading, neither the easel nor the sidebar is applied")
        macs.syncB.downloadStatus = { _ in nil }
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(macs.b.document.items.contains { $0.id == tab.id } && loadEasel(easel.id, in: macs.easelsB) == easel,
               "once it has arrived, both are")
    }

    /// Import… adds and overwrites easels, and removes none: the export may come from a Mac that never had them.
    @MainActor
    private static func importNeverDeletesAnEasel() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-easels-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let exported = dir.appendingPathComponent("export", isDirectory: true)
        let clock = ManualScheduler()
        let (easel, pictures) = pictured("Exported")
        saveEasel(easel, pictures: pictures, in: easelsA)
        let syncA = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easelsA)
        syncA.runPictures = picturesInPlace
        expect(answer { syncA.export(to: exported, done: $0) } == .some(nil), "the first Mac exports")
        let onlyHere = Easel(title: "Only on this Mac")
        saveEasel(onlyHere, in: easelsB)
        var older = easel
        older.title = "An older copy"
        saveEasel(older, in: easelsB)
        let syncB = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "MacBook", deviceID: "macbook", easels: easelsB)
        syncB.runPictures = picturesInPlace
        expect(answer { syncB.importBundle(from: exported, done: $0) } == .some(nil), "the second Mac imports it")
        expect(loadEasel(easel.id, in: easelsB) == easel, "Import… takes the exported easel over this Mac's copy")
        expect(loadEasel(onlyHere.id, in: easelsB) == onlyHere, "and keeps an easel the export lacks")
        let bak = (try? Data(contentsOf: easelsB.appendingPathComponent(easel.id.uuidString + ".json.bak")))
            .flatMap { try? JSONDecoder().decode(Easel.self, from: $0) }
        expect(bak == older, "and keeps the copy it replaced as .bak, as a save does")
    }

    /// The Mac that updated Cra second took the first Mac's bundle on a Cra without easel sync. Its first look
    /// wrote a bundle without them, and the first Mac read that as every easel deleted.
    @MainActor
    private static func syncKeepsTheEaselsOfTheMacThatUpdatedFirst() {
        let (easel, pictures) = pictured("Made on the Mac updated first")
        let macs = EaselMacs([(easel, pictures)], olderSecond: true)
        defer { macs.done() }
        macs.clockB.advance(by: 10); macs.syncB.poll()
        macs.clockA.advance(by: 20); macs.syncA.poll()
        expect(loadEasel(easel.id, in: macs.easelsA) == easel, "the first Mac keeps its easel when the second updates")
    }

    /// An older Cra that opens a synced `easel://` row saves a blank easel under its id. After the update,
    /// the other Mac's real easel replaces it, never the other way round.
    @MainActor
    private static func syncTakesTheRealEaselOverABlankCopy() {
        let (easel, pictures) = pictured("The real one")
        let macs = EaselMacs([(easel, pictures)], olderSecond: true)
        defer { macs.done() }
        saveEasel(Easel(id: easel.id), in: macs.easelsB)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        macs.syncAToB()
        expect(loadEasel(easel.id, in: macs.easelsB) == easel, "the second Mac's blank copy gives way to the real easel")
    }

    /// With no history to merge against (Import, Use That Sidebar, a bundle an older Cra wrote last), a blank
    /// copy of an easel never replaces the real one here.
    @MainActor
    private static func importKeepsARealEaselOverABlankCopy() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-import-blank-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let exported = dir.appendingPathComponent("export", isDirectory: true)
        let clock = ManualScheduler()
        let (easel, pictures) = pictured("Real on this Mac")
        saveEasel(Easel(id: easel.id), in: easelsA)
        saveEasel(easel, pictures: pictures, in: easelsB)
        let syncA = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "Studio", deviceID: "studio", easels: easelsA)
        syncA.runPictures = picturesInPlace
        expect(answer { syncA.export(to: exported, done: $0) } == .some(nil), "the first Mac exports its blank copy")
        let syncB = SettingsSyncService(store: SidebarStore(clock: clock), clock: clock, device: "MacBook", deviceID: "macbook", easels: easelsB)
        syncB.runPictures = picturesInPlace
        _ = answer { syncB.importBundle(from: exported, done: $0) }
        expect(loadEasel(easel.id, in: easelsB) == easel, "Import… leaves the real easel in place of the blank copy")
    }

    /// A file the writer's own manifest names goes from the folder after it looked: it writes it again after a minute.
    @MainActor
    private static func syncPutsBackAnEaselFileGoneFromTheFolder() {
        let (easel, pictures) = pictured("Gone from the folder")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        macs.clockA.advance(by: 1); macs.syncA.poll()
        let file = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString).json")
        try? FileManager.default.removeItem(at: file)
        for _ in 0..<4 { macs.clockA.advance(by: 30) }
        expect(FileManager.default.fileExists(atPath: file.path), "the writing Mac puts the easel's file back")
    }

    /// An easel file this Mac can't read at the moment (a save landing mid-read, or bytes it can't decode) is
    /// not left out of the bundle: the other Mac would delete it.
    @MainActor
    private static func syncNeverSendsAnUnreadableEaselAsDeleted() {
        let (easel, pictures) = pictured("Read mid-save")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        try? Data("{ half a save".utf8).write(to: macs.easelsA.appendingPathComponent(easel.id.uuidString + ".json"), options: .atomic)
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.syncAToB()
        expect(loadEasel(easel.id, in: macs.easelsB) == easel, "the other Mac keeps the easel")
    }

    /// The second Mac, still on an older Cra, took the first Mac's bundle and wrote one of its own while the first
    /// slept, then updated. Its bundle names no parent it had easels for, so the first Mac deletes nothing.
    @MainActor
    private static func syncKeepsTheEaselsOfTheMacThatUpdatedFirstAfterTheOtherWroteOnAnOlderCra() {
        let (easel, pictures) = pictured("Made on the Mac updated first")
        let macs = EaselMacs([(easel, pictures)], olderSecond: true)
        defer { macs.done() }
        guard var older = macs.manifest, let first = older.id else { return expect(false, "the first Mac wrote a manifest") }
        older.easels = nil
        older.device = "MacBook"; older.deviceID = "macbook"; older.id = UUID(); older.parentIDs = [first]
        older.writtenAt = older.writtenAt.addingTimeInterval(5)
        macs.write(older)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        macs.clockA.advance(by: 20); macs.syncA.poll()
        expect(loadEasel(easel.id, in: macs.easelsA) == easel, "the first Mac keeps its easel")
    }

    /// An easel file this Mac can't decode at launch still goes up as the copy the folder has, which the
    /// other Mac's base has too: it is never sent as deleted.
    @MainActor
    private static func syncNeverSendsAnUnreadableEaselAsDeletedAfterARelaunch() {
        let (easel, pictures) = pictured("Undecodable after a relaunch")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let relaunched = relaunchWithAnUnreadableEasel(easel, macs)
        defer { relaunched.disable() }
        macs.clockB.advance(by: 30); macs.syncB.poll()
        expect(loadEasel(easel.id, in: macs.easelsB) == easel, "the other Mac keeps the easel")
    }

    /// No copy to send in its place: the Mac writes nothing and Settings names the file.
    @MainActor
    private static func syncHoldsItsBundleWhileAnUnreadableEaselHasNoCopyToSend() {
        let (easel, pictures) = pictured("Undecodable, and gone from the folder")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let relaunched = relaunchWithAnUnreadableEasel(easel, macs, keepFolderCopy: false)
        defer { relaunched.disable() }
        macs.clockA.advance(by: 90)
        expect(relaunched.error?.contains(easel.id.uuidString + ".json") == true, "Settings names the easel file it can't read")
        expect(macs.manifest?.deviceID == "studio" && macs.manifest?.easels?["Easels/\(easel.id.uuidString).json"] != nil,
               "and the folder's bundle still names the easel")
    }

    // MARK: Links a peer plants in a shared sync folder

    /// A folder outside the sync folder, with a file and a subfolder in it, that a peer's link points at.
    private static func outsideFolder(in macs: EaselMacs) -> URL {
        let outside = macs.dir.appendingPathComponent("outside", isDirectory: true)
        try? FileManager.default.createDirectory(at: outside.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try? Data("keep".utf8).write(to: outside.appendingPathComponent("keep.txt"))
        try? Data("x".utf8).write(to: outside.appendingPathComponent("sub/x.txt"))
        return outside
    }

    /// A peer replaces the bundle's `Easels` with a link to a folder elsewhere: writes and prune never reach it.
    @MainActor
    private static func syncNeverFollowsALinkedEaselsFolder() {
        let macs = EaselMacs([pictured("Synced")])
        defer { macs.done() }
        let outside = outsideFolder(in: macs)
        let easels = macs.bundle.appendingPathComponent(SettingsSync.easelsName)
        try? FileManager.default.removeItem(at: easels)
        try? FileManager.default.createSymbolicLink(at: easels, withDestinationURL: outside)
        // The folder now lacks what the manifest names: the writing Mac writes its bundle again after a minute.
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.clockA.advance(by: 120)
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: outside.path))?.sorted()
        expect(left == ["keep.txt", "sub", "sub/x.txt"], "the folder the link points at keeps its files and gets none (\(left ?? []))")
    }

    /// A peer replaces an easel's picture folder in the bundle with a link: no picture is written through it.
    @MainActor
    private static func syncWritesNoPictureThroughALinkedEaselFolder() {
        let (easel, pictures) = pictured("Its pictures relinked")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        let outside = outsideFolder(in: macs)
        let pictureFolder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(easel.id.uuidString)")
        try? FileManager.default.removeItem(at: pictureFolder)
        try? FileManager.default.createSymbolicLink(at: pictureFolder, withDestinationURL: outside)
        // The folder now lacks what the manifest names: the writing Mac writes its bundle again after a minute.
        _ = macs.a.createTab(url: "https://example.com/a-change-to-write")
        macs.clockA.advance(by: 120)
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: outside.path))?.sorted()
        expect(left == ["keep.txt", "sub", "sub/x.txt"], "the folder the link points at gets no picture and loses nothing (\(left ?? []))")
    }

    /// A peer's bundle names a picture that is a link to a file elsewhere on this Mac, with that file's hash:
    /// it is never read through the link and copied in.
    @MainActor
    private static func syncNeverCopiesInALinkedPicture() {
        let macs = EaselMacs()
        defer { macs.done() }
        let secret = macs.dir.appendingPathComponent("secret.txt")
        let secretBytes = Data("a file of this Mac's".utf8)
        try? secretBytes.write(to: secret)
        let hash = { (data: Data) in SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let name = UUID().uuidString + ".png"
        let planted = Easel(title: "Planted", items: [Easel.Item(kind: .image(file: name), frame: .init(x: 0, y: 0, width: 10, height: 10))])
        let json = (try? JSONEncoder().encode(planted)) ?? Data()
        let folder = macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(planted.id.uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? json.write(to: macs.bundle.appendingPathComponent("\(SettingsSync.easelsName)/\(planted.id.uuidString).json"))
        try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(name), withDestinationURL: secret)
        guard var m = macs.manifest else { return expect(false, "the first Mac wrote a manifest") }
        m.easels?["\(SettingsSync.easelsName)/\(planted.id.uuidString).json"] = hash(json)
        m.easels?["\(SettingsSync.easelsName)/\(planted.id.uuidString)/\(name)"] = hash(secretBytes)
        m.device = "Mini"; m.deviceID = "mini"; m.id = UUID()
        m.writtenAt = macs.clockB.now.addingTimeInterval(5)
        macs.write(m)
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(!FileManager.default.fileExists(atPath: macs.easelsB.appendingPathComponent("\(planted.id.uuidString)/\(name)").path),
               "the file the link points at is not copied into this Mac's easels")
    }

    /// Use That Sidebar that fails on an easel says so once: the question comes back only for a new bundle.
    @MainActor
    private static func useThatSidebarThatFailsAsksAgainOnlyForANewBundle() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-choice-\(UUID().uuidString)", isDirectory: true)
        let easelsA = dir.appendingPathComponent("a/Easels", isDirectory: true), easelsB = dir.appendingPathComponent("b/Easels", isDirectory: true)
        let root = dir.appendingPathComponent("sync", isDirectory: true)
        try? FileManager.default.createDirectory(at: easelsB, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: easelsB.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: easelsB.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let (easel, pictures) = pictured("Can't be saved on the second Mac")
        saveEasel(easel, pictures: pictures, in: easelsA)
        let a = SidebarStore(clock: clockA)
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio", easels: easelsA)
        let syncB = SettingsSyncService(store: SidebarStore(clock: clockB), clock: clockB, device: "MacBook", deviceID: "macbook", easels: easelsB)
        syncA.runPictures = picturesInPlace
        syncB.runPictures = picturesInPlace
        defer { syncA.disable(); syncB.disable() }
        expect(syncA.enable(folder: root) == .synced, "the first Mac syncs through a folder")
        guard case .bundleFound = syncB.enable(folder: root) else { return expect(false, "the second Mac is asked once") }
        syncB.useRemote()
        clockB.advance(by: 30)
        expect(syncB.pendingChoice == nil && syncB.error != nil, "a failed Use That Sidebar shows its error and doesn't ask again")
        clockA.advance(by: 10)
        _ = a.createTab(url: "https://example.com/a-later-bundle")
        syncA.poll()
        clockB.advance(by: 30)
        expect(syncB.pendingChoice != nil, "a later bundle from the other Mac asks again")
    }

    /// The first Mac relaunched with `easel`'s file undecodable, after a few writes so each Mac's history and
    /// sync.json are on disk, and one look.
    @MainActor
    private static func relaunchWithAnUnreadableEasel(_ easel: Easel, _ macs: EaselMacs, keepFolderCopy: Bool = true) -> SettingsSyncService {
        _ = macs.a.createTab(url: "https://example.com/one"); macs.syncAToB()
        macs.syncB.flushSaves()
        _ = macs.a.createTab(url: "https://example.com/two"); macs.clockA.advance(by: 10); macs.syncA.poll()
        macs.syncA.flushSaves()
        try? Data("{ not an easel".utf8).write(to: macs.easelsA.appendingPathComponent(easel.id.uuidString + ".json"), options: .atomic)
        if !keepFolderCopy { try? FileManager.default.removeItem(at: macs.bundle.appendingPathComponent("Easels/\(easel.id.uuidString).json")) }
        // Quit: the first Mac's service stops, and its sync.json and history stay as it saved them.
        let saved = ["sync.json", "sync-history.json"].map { (AppPaths.file($0), try? Data(contentsOf: AppPaths.file($0))) }
        macs.syncA.disable()
        for (url, data) in saved { try? data?.write(to: url) }
        let relaunched = SettingsSyncService(store: macs.a, clock: macs.clockA, device: "Studio", deviceID: "studio", easels: macs.easelsA)
        relaunched.runPictures = picturesInPlace
        relaunched.start()
        _ = macs.a.createTab(url: "https://example.com/three")
        macs.clockA.advance(by: 30)
        return relaunched
    }

    /// An easel this Mac can't save leaves the bundle untaken, and Settings says why rather than showing sync as fine.
    @MainActor
    private static func syncSaysWhenAnEaselCannotBeSaved() {
        let macs = EaselMacs()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macs.easelsB.path)
            macs.done()
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: macs.easelsB.path)
        let (easel, pictures) = pictured("Can't be saved")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.syncAToB()
        expect(macs.syncB.error != nil, "sync on the second Mac reports the easel it couldn't save")
        let exported = macs.dir.appendingPathComponent("export", isDirectory: true)
        expect(answer { macs.syncA.export(to: exported, done: $0) } == .some(nil), "the first Mac exports")
        expect(answer { macs.syncB.importBundle(from: exported, done: $0) }??.isEmpty == false, "Import… reports the easels it couldn't save")
    }

    /// A manifest path that names no easel file or picture is never read or written, here or in the folder.
    @MainActor
    private static func syncNeverTouchesABadEaselPath() {
        let macs = EaselMacs([pictured("Safe")])
        defer { macs.done() }
        let planted = Data("not an easel".utf8)
        let target = macs.bundle.appendingPathComponent("escape.json")
        try? planted.write(to: target)
        guard var bad = macs.manifest else { return expect(false, "the first Mac wrote a manifest") }
        bad.easels?["Easels/../escape.json"] = SHA256.hash(data: planted).map { String(format: "%02x", $0) }.joined()
        bad.device = "Mini"; bad.deviceID = "mini"; bad.id = UUID()
        bad.writtenAt = macs.clockB.now.addingTimeInterval(5)
        macs.write(bad)
        let reads = macs.syncB.easelReads
        macs.clockB.advance(by: 10); macs.syncB.poll()
        expect(!macs.syncB.otherDevices.contains("Mini"), "a manifest naming a path outside the easels is not applied")
        expect(macs.syncB.easelReads == reads, "and the path is never read")
        expect(!FileManager.default.fileExists(atPath: macs.easelsB.deletingLastPathComponent().appendingPathComponent("escape.json").path),
               "nothing is written outside this Mac's easel folder")
        for _ in 0..<25 { macs.clockB.advance(by: 30) }
        expect(macs.manifest?.deviceID == "macbook" && macs.manifest?.easels?.keys.allSatisfy { SettingsSync.easelPath($0) != nil } == true,
               "the Mac puts the folder right with a bundle naming easel paths only")
        expect((try? Data(contentsOf: target)) == planted, "and leaves the file the bad path named as it was")
    }

    /// An easel saved here goes up a few seconds later, like a sidebar change: no easel code calls sync. The
    /// watcher on the easel folder reports the save (`easelFolderWatcherReportsASave`).
    @MainActor
    private static func syncWritesSoonAfterAnEaselChange() {
        let macs = EaselMacs()
        defer { macs.done() }
        let (easel, pictures) = pictured("Made after sync was on")
        saveEasel(easel, pictures: pictures, in: macs.easelsA)
        macs.syncA.changedHere()
        macs.clockA.advance(by: SettingsSync.writeSoonDelay)
        expect(macs.manifest?.easels?["Easels/\(easel.id.uuidString).json"] != nil, "an easel saved here goes up 3 s later, before the next look")
    }

    /// The watcher sync puts on the easel folder reports a save in it. It waits on the kernel's event, not on the
    /// app's clock; the bound only ends a run in which the event never comes.
    @MainActor
    private static func easelFolderWatcherReportsASave() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-easel-watch-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reported = DispatchSemaphore(value: 0)
        let watcher = SettingsSyncService.watch(folder, on: DispatchQueue(label: "easel-watch-test")) { reported.signal() }
        defer { watcher?.cancel() }
        saveEasel(Easel(title: "Saved while watched"), in: folder)
        expect(reported.wait(timeout: .now() + 30) == .success, "a save in the easel folder is reported")
    }

    /// An idle look reads, hashes and decodes no easel or picture, on the Mac that wrote and on the one that applied.
    @MainActor
    private static func syncLooksWithoutReadingAnIdleEasel() {
        let macs = EaselMacs([pictured("One"), pictured("Two")])
        defer { macs.done() }
        macs.syncA.poll(); macs.syncB.poll()
        let (readsA, decodesA) = (macs.syncA.easelReads, macs.syncA.easelDecodes)
        let (readsB, decodesB) = (macs.syncB.easelReads, macs.syncB.easelDecodes)
        for _ in 0..<3 { macs.clockA.advance(by: 30); macs.clockB.advance(by: 30) }
        expect(macs.syncA.easelReads == readsA && macs.syncA.easelDecodes == decodesA,
               "an idle look on the writing Mac reads no easel (\(macs.syncA.easelReads - readsA) reads, \(macs.syncA.easelDecodes - decodesA) decodes)")
        expect(macs.syncB.easelReads == readsB && macs.syncB.easelDecodes == decodesB,
               "nor on the Mac that applied it (\(macs.syncB.easelReads - readsB) reads, \(macs.syncB.easelDecodes - decodesB) decodes)")
    }

    /// An easel open in a tab is up to 0.4 s ahead of its file: the change goes onto its canvas, which saves it.
    @MainActor
    private static func syncChangesAnOpenEaselOnItsCanvas() {
        let (easel, pictures) = pictured("Open in a tab")
        let macs = EaselMacs([(easel, pictures)])
        defer { macs.done() }
        var canvas = easel
        macs.syncB.changeOpenEasel = { id, change in
            guard id == easel.id else { return false }
            if let changed = change(canvas) { canvas = changed }
            return true
        }
        var onA = easel
        onA.title = "Renamed on the other Mac"
        saveEasel(onA, in: macs.easelsA)
        let file = macs.easelsB.appendingPathComponent(easel.id.uuidString + ".json")
        let before = try? Data(contentsOf: file)
        macs.syncAToB()
        expect(canvas.title == "Renamed on the other Mac", "an easel open in a tab takes the change on its canvas")
        expect(before != nil && (try? Data(contentsOf: file)) == before, "and sync writes no file for it: the canvas saves it")
    }

    @MainActor
    private static func syncKeepsTheSelectedTodayTabInPlace() {
        let macs = EaselMacs()
        defer { macs.done() }
        let shared = macs.a.createTab(url: "https://example.com/shared")
        macs.syncAToB()
        macs.clockA.advance(by: 15)
        macs.clockB.advance(by: 10)
        let active = macs.a.createTab(url: "https://example.com/active", index: 0)
        let other = macs.b.createTab(url: "https://example.com/other", index: 1)
        macs.syncB.poll()
        // A delayed bundle whose parents have all aged out of the first Mac's history.
        guard var manifest = macs.manifest else { return expect(false, "the second Mac wrote a bundle") }
        manifest.parentIDs = [UUID()]
        macs.write(manifest)
        macs.syncA.poll()
        macs.syncB.poll()
        expect(macs.a.selectedTabID == active.id, "sync keeps the current tab selected")
        for store in [macs.a, macs.b] {
            expect(store.item(store.focusedSpace.todayContainerID)?.children == [active.id, shared.id, other.id],
                   "the active tab stays at the top of Today on both Macs after the round trip")
        }
    }

    // promise: #921
    /// The dead tab reported on X (27 Nov 2026): two tabs made into a split on one Mac while the other
    /// Mac looked at them. The merge gave each tab the other Mac's parent, Today, and kept the split with
    /// no panes: a row with only a close button that did nothing, synced to every Mac.
    @MainActor
    private static func syncKeepsASplitMadeWhileTheOtherMacLooked() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clockA = ManualScheduler(), clockB = ManualScheduler(now: clockA.now)
        let a = AppComposition(clock: clockA).store
        let first = a.createTab(url: "https://codepen.io/vscode", title: "VS Code Extension – CodePen")
        let second = a.createTab(url: "https://codepen.io/mcp", title: "MCP – CodePen")
        let syncA = SettingsSyncService(store: a, clock: clockA, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "split sync: the first Mac writes its bundle")
        let b = SidebarStore(clock: clockB)
        let syncB = SettingsSyncService(store: b, clock: clockB, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound = syncB.enable(folder: folder) else { return expect(false, "split sync: the second Mac finds the bundle") }
        syncB.useRemote()
        expect(b.item(first.id) != nil && b.item(second.id) != nil, "split sync: both Macs have both tabs")

        // The second Mac looks at both tabs and writes; the first, not having looked yet, splits them.
        clockB.advance(by: 10)
        b.selectTab(first.id)
        b.selectTab(second.id)
        syncB.poll()
        clockA.advance(by: 20)
        guard let split = a.createSplit(with: [first.id, second.id]) else { return expect(false, "split sync: the split is made") }
        syncA.poll()
        syncB.poll()
        for (mac, store) in [("first", a), ("second", b)] {
            expect(store.item(split.id)?.children == [first.id, second.id],
                   "split sync: the split keeps both its panes on the \(mac) Mac, got \(store.item(split.id)?.children.count ?? -1)")
            expect(store.item(first.id)?.parentID == split.id && store.item(second.id)?.parentID == split.id,
                   "split sync: both tabs are in the split on the \(mac) Mac")
            expect(store.document.items.allSatisfy { !$0.isSplit || $0.children.count >= 2 }, "split sync: no split without panes on the \(mac) Mac")
            expect(store.integrityProblems().isEmpty, "split sync: the \(mac) Mac's sidebar is sound: \(store.integrityProblems())")
        }
        syncA.disable()
        syncB.disable()
    }

    // promise: #921
    /// A split with no panes, or one, as a Cra before the fix synced to every Mac: it goes when the
    /// sidebar loads or a bundle is applied, its pane in its place, so the row that could not be closed
    /// is gone.
    @MainActor
    private static func thinSplitsGoOnLoad() {
        let source = AppComposition(clock: ManualScheduler()).store
        _ = source.createTab(url: "https://codepen.io/before", title: "Before")
        let lone = source.createTab(url: "https://codepen.io/lone", title: "Lone")
        _ = source.createTab(url: "https://codepen.io/after", title: "After")
        let today = source.focusedSpace.todayContainerID
        let listed = source.item(today)?.children ?? []
        var doc = source.document
        var empty = SidebarItem.split(parent: today)
        var single = SidebarItem.split(parent: today)
        single.children = [lone.id]
        empty.children = []
        doc.items = doc.items.map { it in
            var it = it
            if it.id == lone.id { it.parentID = single.id }
            // Where the lone tab was, its split, and an empty one after it.
            if it.id == today { it.children = it.children.flatMap { $0 == lone.id ? [single.id, empty.id] : [$0] } }
            return it
        } + [empty, single]

        let synced = SidebarStore(clock: ManualScheduler())
        synced.replace(document: doc)
        expect(synced.item(empty.id) == nil && synced.item(single.id) == nil, "thin splits: an applied bundle's splits without two panes go")
        expect(synced.item(today)?.children == listed, "thin splits: the lone pane takes its split's place")
        expect(synced.item(lone.id)?.parentID == today && synced.integrityProblems().isEmpty, "thin splits: the sidebar is sound after a bundle: \(synced.integrityProblems())")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(doc).write(to: AppPaths.file("sidebar.json"))
        let launched = SidebarStore(clock: ManualScheduler())
        expect(launched.item(empty.id) == nil && launched.item(single.id) == nil, "thin splits: a saved sidebar's splits without two panes go at launch")
        expect(launched.item(today)?.children == listed, "thin splits: at launch the lone pane takes its split's place")
        expect(launched.integrityProblems().isEmpty, "thin splits: the sidebar is sound after a launch")
    }

    /// A Blank Window is one Mac's window: its sidebar never goes to the other Mac, and a bundle
    /// from the other Mac leaves this one's Blank Windows and their tabs alone.
    @MainActor
    private static func syncLeavesBlankWindowsOnTheirMac() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-blank-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let blankA = a.addBlankWindow(frame: nil).id
        _ = a.createTab(url: "https://example.com/studio-blank", window: blankA)
        let syncA = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(syncA.enable(folder: folder) == .synced, "the first Mac writes its bundle")

        let b = SidebarStore(clock: clock)
        let blankB = b.addBlankWindow(frame: nil).id
        let ownB = b.focusedSpaceID(window: blankB)
        let tabB = b.createTab(url: "https://example.com/macbook-blank", window: blankB)
        let syncB = SettingsSyncService(store: b, clock: clock, device: "MacBook", deviceID: "macbook")
        guard case .bundleFound(let found) = syncB.enable(folder: folder) else { return expect(false, "the second Mac finds the bundle") }
        expect(found.spaces == a.orderedSpaces.count && found.tabs == a.document.items.filter(\.isTab).count - 1,
               "the question counts only the first Mac's spaces and their tabs")
        syncB.useRemote()
        expect(b.orderedSpaces.map(\.id) == a.orderedSpaces.map(\.id), "the other Mac's Blank Window is no space here")
        expect(!b.document.items.contains { $0.tab?.url == "https://example.com/studio-blank" }, "nor are its tabs")
        expect(b.isBlank(window: blankB) && b.space(ownB) != nil && b.spaceID(ofItem: tabB.id) == ownB,
               "this Mac's Blank Window keeps its sidebar and its tab")
        expect(b.integrityProblems().isEmpty, "the sidebar stays sound")
        syncA.disable(); syncB.disable()
    }

    // promise: #220
    /// Arc's Blank Window (⌃⌘N): a sidebar of its own in the normal profile, in no space list,
    /// saved and restored with the window, and gone with its tabs when the window closes.
    @MainActor
    private static func blankWindows() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Blank Home", emoji: "🏠").id
        let main = store.activeWindowID
        let spaceTab = store.createTab(url: "https://example.com/space-tab", in: home, window: main)
        let blank = store.addBlankWindow(frame: nil).id
        let own = store.focusedSpaceID(window: blank)
        expect(store.isBlank(window: blank) && store.isStandalone(window: blank) && !store.window(blank).isIncognito,
               "a Blank Window is neither a normal window nor incognito")
        expect(store.space(own)?.title == "This Window" && !store.orderedSpaces.contains { $0.id == own }
               && store.pagedSpaces(window: blank).map(\.id) == [own], "its sidebar, This Window, is in no space list")
        let tab = store.createTab(url: "https://example.com/blank-tab", window: blank)
        expect(store.spaceID(ofItem: tab.id) == own && !store.isIncognito(item: tab.id) && store.profilePath(item: tab.id) == nil,
               "a tab opened there is the window's own, in the Default profile")
        expect(store.profileTabs(window: blank).map(\.id) == [tab.id] && !store.profileTabs(window: main).contains { $0.id == tab.id },
               "its command bar offers only its tabs, and other windows' never offer them")
        store.selectTab(spaceTab.id, window: blank)
        store.focusSpace(home, window: blank)
        expect(store.selectedTabID(window: blank) == tab.id && store.focusedSpaceID(window: blank) == own,
               "a space's tab doesn't open in it, and it doesn't switch to a space")
        let blankSpace = store.space(own)!
        store.moveItem(tab.id, to: blankSpace.pinnedContainerID, index: 0)
        store.addToFavorites(tab.id)
        expect(store.item(tab.id)?.parentID == blankSpace.todayContainerID, "nothing goes into favorites or pinned there")
        store.activeWindowID = blank
        expect(store.lastNormalWindowID == main, "links from other apps keep going to the normal window")
        store.activeWindowID = main

        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.isBlank(window: blank) && reloaded.selectedTabID(window: blank) == tab.id
               && !reloaded.orderedSpaces.contains { $0.id == own }, "a relaunch brings it back with its tabs, still out of the space list")
        expect(reloaded.integrityProblems().isEmpty, "the reloaded sidebar is sound")

        let archived = store.archive.count
        store.removeWindow(blank)
        expect(store.item(tab.id) == nil && store.space(own) == nil && store.archive.count == archived,
               "closing it takes its tabs, as in Arc (nothing goes to the Archive)")
        expect(store.item(spaceTab.id) != nil && store.integrityProblems().isEmpty, "and leaves the spaces as they were")
        store.saveAll()
    }

    // promise: #220
    /// A Blank Window's space whose window is missing from windows.json goes at launch rather
    /// than turning into a space of the sidebar.
    @MainActor
    private static func blankWindowWithoutItsWindow() {
        let store = AppComposition(clock: ManualScheduler()).store
        let blank = store.addBlankWindow(frame: nil).id
        let own = store.focusedSpaceID(window: blank)
        let tab = store.createTab(url: "https://example.com/orphan-blank", window: blank)
        store.prefs.windows.removeAll { $0.id == blank }
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.space(own) == nil && reloaded.item(tab.id) == nil && !reloaded.spaceOrder.contains(own),
               "an orphaned Blank Window space goes with its tabs")
        expect(reloaded.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #2589
    /// "Show Favorites in dragged-out windows": the window lists the Favorites of the space its tab came from, a click opens
    /// one as a tab of that window, and closing it leaves them where they live.
    @MainActor
    private static func draggedOutWindowShowsFavorites() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sharedBefore = store.settings.sharedFavorites
        defer {
            store.setFavoritesShared(sharedBefore)
            store.settings.favoritesInDraggedOutWindows = false
            store.saveAll()
        }
        store.setFavoritesShared(false)
        store.settings.favoritesInDraggedOutWindows = false
        let home = store.createSpace(title: "Favorites Home", emoji: "🏠").id
        let main = store.activeWindowID
        let mail = store.createTab(url: "https://mail.example/", in: home, window: main)
        store.addToFavorites(mail.id, in: home)
        let torn = store.createTab(url: "https://example.com/torn-with-favorites", in: home, window: main)
        store.selectTab(mail.id, window: main)
        let blank = store.addBlankWindow(frame: nil).id
        let own = store.focusedSpaceID(window: blank)
        store.moveToBlankWindow(torn.id, window: blank)
        func shown(_ window: UUID) -> [UUID] {
            store.children(of: store.shownFavoritesID(of: store.space(store.focusedSpaceID(window: window))!)).map(\.id)
        }
        expect(shown(blank).isEmpty && !store.openDraggedOutFavorite(mail.id, window: blank), "off, a dragged-out window has no Favorites (Arc)")

        store.settings.favoritesInDraggedOutWindows = true
        expect(shown(blank) == [mail.id], "on, it shows its space's Favorites, a window already open too")
        let plain = store.addBlankWindow(frame: nil).id
        expect(shown(plain).isEmpty, "a Blank Window from its shortcut stays empty")
        store.removeWindow(plain)
        expect(!store.openDraggedOutFavorite(mail.id, window: main), "the main window opens the Favorite itself")

        expect(store.openDraggedOutFavorite(mail.id, window: blank), "a click opens it there")
        let copy = store.selectedTab(window: blank)
        expect(copy?.id != mail.id && copy?.tab?.url == "https://mail.example/" && copy.flatMap { store.spaceID(ofItem: $0.id) } == own,
               "as a tab of that window")
        expect(store.selectedTabID(window: main) == mail.id && store.isFavorite(mail.id), "the main window keeps the Favorite open")
        expect(store.showsDraggedOutFavorite(mail.id, window: blank), "its tile is lit")
        store.updateTab(copy!.id, url: "https://mail.example/inbox/7")
        store.selectTab(torn.id, window: blank)
        expect(!store.showsDraggedOutFavorite(mail.id, window: blank), "and not once another tab is open")
        let count = store.tabs(under: store.space(own)!.todayContainerID).count
        store.openDraggedOutFavorite(mail.id, window: blank)
        expect(store.selectedTabID(window: blank) == copy?.id && store.tabs(under: store.space(own)!.todayContainerID).count == count,
               "the next click goes back to that tab")

        // Dragged on from there, the new window has the same Favorites.
        let second = store.addBlankWindow(frame: nil).id
        store.moveToBlankWindow(torn.id, window: second)
        expect(shown(second) == [mail.id], "a tab dragged out of a dragged-out window takes the Favorites along")
        store.removeWindow(second)

        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.shownFavoritesID(of: reloaded.space(own)!) == reloaded.space(home)!.favoritesContainerID, "a relaunch keeps them")

        store.setFavoritesShared(true)
        expect(shown(blank).contains(mail.id), "with Favorites shared it shows its profile's")
        store.removeWindow(blank)
        expect(store.item(mail.id) != nil && store.isFavorite(mail.id) && store.item(copy!.id) == nil && store.integrityProblems().isEmpty,
               "closing the window takes its tabs and leaves the Favorites")
    }

    // promise: #219
    /// A tab dragged out of every window moves into a new Blank Window (Arc 1.172): it leaves its
    /// space, opens there, and the window it left shows no tab. "Move to…" sends it to a space.
    @MainActor
    private static func tornOffTabMovesToABlankWindow() {
        let store = AppComposition(clock: ManualScheduler()).store
        let home = store.createSpace(title: "Tear Home", emoji: "🏠").id
        let main = store.activeWindowID
        let stays = store.createTab(url: "https://example.com/stays", in: home, window: main)
        let torn = store.createTab(url: "https://example.com/torn", in: home, window: main)
        let pinned = store.createTab(url: "https://example.com/pinned", in: home, pinned: true, select: false, window: main)
        expect(store.selectedTabID(window: main) == torn.id, "the dragged tab is open")
        let blank = store.addBlankWindow(frame: nil).id
        let own = store.focusedSpaceID(window: blank)
        store.moveToBlankWindow(torn.id, window: blank)
        expect(store.spaceID(ofItem: torn.id) == own && store.selectedTabID(window: blank) == torn.id,
               "the tab moves into the new window and opens there")
        expect(!store.tabs(under: store.space(home)!.todayContainerID).contains { $0.id == torn.id }
               && store.selectedTabID(window: main) == nil, "it leaves its space, and its old window shows no tab")
        let second = store.addBlankWindow(frame: nil).id
        store.moveToBlankWindow(pinned.id, window: second)
        expect(store.spaceID(ofItem: pinned.id) == store.focusedSpaceID(window: second) && !store.isPinned(pinned.id),
               "a pinned tab tears off too, out of the pinned section")
        let folder = store.createFolder(named: "Stays put", in: store.space(home)!.pinnedContainerID, index: 0)
        store.moveToBlankWindow(folder.id, window: second)
        expect(store.spaceID(ofItem: folder.id) == home, "a folder doesn't")

        // Dropped on a Blank Window's sidebar from a window that has it open: it leaves that
        // window and opens in the Blank Window (Arc).
        store.selectTab(stays.id, window: main)
        store.moveItem(stays.id, to: store.space(store.focusedSpaceID(window: second))!.todayContainerID, index: 0)
        store.tookTab(stays.id, into: second)
        expect(store.selectedTabID(window: main) == nil && store.selectedTabID(window: second) == stays.id,
               "a tab dropped into a Blank Window from another window opens there and leaves the other window")

        // And back onto the normal window's list: it leaves the Blank Window and opens there.
        store.moveItem(stays.id, to: store.space(home)!.todayContainerID, index: 0)
        store.tookTab(stays.id, into: main)
        expect(store.selectedTabID(window: second) == nil && store.selectedTabID(window: main) == stays.id,
               "dragged back onto another window's sidebar, it moves into that window")
        // Two windows on one space both keep a tab open (#4): a drop within the space takes it from neither.
        let third = store.addWindow(spaceID: home, frame: nil).id
        store.selectTab(stays.id, window: third)
        store.tookTab(stays.id, into: third)
        expect(store.selectedTabID(window: main) == stays.id && store.selectedTabID(window: third) == stays.id,
               "a window on the same space keeps it open")
        store.removeWindow(third)

        // Arc 1.172's Move to…: the tabs go to the top of the space's Today, the window lets go of
        // the open one (AppDelegate opens it in the main window), and closing it leaves them there.
        let extra = store.createTab(url: "https://example.com/blank-second", window: blank)
        store.selectTab(torn.id, window: blank)
        let open = store.moveBlankWindowTabs(blank, toSpace: home)
        expect(open == torn.id && store.selectedTabID(window: blank) == nil
               && store.children(of: store.space(home)!.todayContainerID).prefix(2).map(\.id).sorted() == [torn.id, extra.id].sorted(),
               "Move to… puts the window's tabs at the top of the space and hands over its open tab")
        store.removeWindow(blank)
        expect(store.item(torn.id) != nil && store.item(extra.id) != nil && store.space(own) == nil,
               "and the Blank Window closing afterwards leaves them in the space")
        expect(store.item(stays.id) != nil && store.integrityProblems().isEmpty, "and the sidebar stays sound")
        store.removeWindow(second)
        store.saveAll()
    }

    // promise: #288
    /// A tab torn off a space on another profile keeps that profile (#288): in Arc the window it
    /// opens in stays with the space's profile and the page stays signed in. Cra put the Blank
    /// Window on Default, so BrowserManager closed the page and loaded it again signed out.
    @MainActor
    private static func tornOffTabKeepsItsProfile() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Torn Work")
        let sid = store.createSpace(title: "Work", emoji: "💼").id
        store.setProfile(work.id, forSpace: sid)
        let main = store.activeWindowID
        let torn = store.createTab(url: "https://example.com/signed-in", in: sid, window: main)
        let before = store.profilePath(item: torn.id)
        expect(before != nil, "the tab loads in the space's profile")

        let blank = store.addBlankWindow(frame: nil).id
        store.moveToBlankWindow(torn.id, window: blank)
        expect(store.spaceID(ofItem: torn.id) == store.focusedSpaceID(window: blank),
               "the torn-off tab is in the Blank Window")
        expect(store.profilePath(item: torn.id) == before,
               "and still in its space's profile, so its page isn't loaded again signed out")
        let next = store.createTab(url: "https://example.com/next", window: blank)
        expect(store.profilePath(item: next.id) == before, "a new tab in that window loads in the same profile")

        // From a space on Default it stays on Default.
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let plain = store.createTab(url: "https://example.com/plain", in: home, window: main)
        let second = store.addBlankWindow(frame: nil).id
        store.moveToBlankWindow(plain.id, window: second)
        expect(store.spaceID(ofItem: plain.id) == store.focusedSpaceID(window: second) && store.profilePath(item: plain.id) == nil,
               "a tab from a Default space stays on Default")
        store.removeWindow(blank)
        store.removeWindow(second)
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #257
    /// A page's "Open Link in Split View" (#257): the link opens in a new pane of the page's split, at its end since
    /// #1112 (Arc), as the open pane; a split of four panes takes no more.
    @MainActor
    private static func openLinkInSplit() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Link Split", emoji: "🔗").id
        let main = store.activeWindowID
        let today = store.space(sid)!.todayContainerID
        let list = store.createTab(url: "https://example.com/list", in: sid, window: main)
        let entry = store.openLinkInSplit("https://example.com/entry-1", from: list.id, window: main)
        let split = store.splitContaining(list.id)
        expect(entry != nil && split != nil && store.paneTabIDs(for: list.id) == [list.id, entry!.id],
               "from a lone tab the link opens in a split beside it, the page on the left")
        expect(store.item(entry!.id)?.tab?.url == "https://example.com/entry-1" && store.selectedTabID(window: main) == entry!.id,
               "the new pane loads the link and is the open one")
        expect(store.children(of: today).map(\.id) == [split!.id], "the split takes the tab's place in Today")

        let second = store.openLinkInSplit("https://example.com/entry-2", from: list.id, window: main)!
        expect(store.paneTabIDs(for: list.id) == [list.id, entry!.id, second.id],
               "from a pane of a split the link joins it at the end, as in Arc (#1112)")
        let third = store.openLinkInSplit("https://example.com/entry-3", from: entry!.id, window: main)!
        expect(store.paneTabIDs(for: list.id) == [list.id, entry!.id, second.id, third.id], "up to four panes")
        expect(store.openLinkInSplit("https://example.com/entry-4", from: list.id, window: main) == nil
               && store.paneTabIDs(for: list.id).count == 4 && store.selectedTabID(window: main) == third.id,
               "a fifth is refused and nothing changes (the window says Cannot Add New Pane)")

        let pinned = store.createTab(url: "https://example.com/pinned-list", in: sid, pinned: true, window: main)
        let fromPinned = store.openLinkInSplit("https://example.com/pinned-entry", from: pinned.id, window: main)!
        expect(store.isPinned(pinned.id) && store.splitContaining(pinned.id) == nil && store.splitContaining(fromPinned.id) != nil
               && !store.isPinned(fromPinned.id) && store.paneTabIDs(for: fromPinned.id).count == 2,
               "a pinned tab stays where it is: the split goes in Today with a copy of its page, as Add Split View does")
        expect(store.openLinkInSplit("https://example.com/x", from: UUID(), window: main) == nil, "no tab, no pane")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #1112
    /// Open Link in Split View (and ⌥-click) from the left pane of a split adds the link's pane at the end, as Arc does:
    /// Arc 1.175.0 measured 3 Dec 2026, a Blank Window with A | B, focus on A, A's link "Open Link in Split View" gave
    /// A | B | C. Cra put it right after A (A | C | B), so the order came out reversed against Arc (#1112, neoswallow).
    @MainActor
    private static func openLinkInSplitAddsAtTheEnd() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Link Split End", emoji: "🔗").id
        let main = store.activeWindowID
        let a = store.createTab(url: "https://example.com/a", in: sid, window: main)
        let b = store.openLinkInSplit("https://example.com/b", from: a.id, window: main)!
        expect(store.paneTabIDs(for: a.id) == [a.id, b.id], "from a lone tab the link opens beside it")
        let c = store.openLinkInSplit("https://example.com/c", from: a.id, window: main)!
        expect(store.paneTabIDs(for: a.id) == [a.id, b.id, c.id], "from the left pane the link goes at the end (Arc)")
        expect(store.selectedTabID(window: main) == c.id, "and is the open pane")
    }

    // promise: #498
    /// A split holds Arc's four panes on every path (#498): a tab let go on a full split's sidebar
    /// row stays where it was, and a pinned tab leaves no copy behind; a split with room still
    /// takes it.
    @MainActor
    private static func fullSplitTakesNoMorePanes() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Full Split", emoji: "🪟").id
        let main = store.activeWindowID
        let today = store.space(sid)!.todayContainerID
        let tabs = (1...4).map { store.createTab(url: "https://example.com/pane-\($0)", in: sid, window: main) }
        guard let split = store.createSplit(with: tabs.map(\.id)) else { return expect(false, "four tabs make a split") }
        let panes = store.children(of: split.id).map(\.id)
        expect(panes.count == SplitDropProposal.maximumPanes, "a split of four panes")

        let fifth = store.createTab(url: "https://example.com/fifth", in: sid, window: main)
        store.moveItem(fifth.id, to: split.id, index: nil)
        expect(store.children(of: split.id).map(\.id) == panes, "a fifth tab dropped on the split's row adds no pane")
        expect(store.item(fifth.id)?.parentID == today, "and stays in Today")

        let pinned = store.createTab(url: "https://example.com/pinned", in: sid, pinned: true, window: main)
        let count = store.children(of: split.id).count
        store.addToSplit(split.id, tabID: pinned.id, at: 0)
        expect(store.children(of: split.id).count == count && store.isPinned(pinned.id),
               "a pinned tab adds no copy of itself to a full split")

        store.archiveTab(panes[3], reason: .manual)
        store.moveItem(fifth.id, to: split.id, index: nil)
        expect(store.children(of: split.id).map(\.id) == Array(panes.prefix(3)) + [fifth.id], "with room again the split takes it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #922
    /// The pane that stands for a favorite in a split is the Today copy just made of it, not a tab that was opened while
    /// the favorite was open: both name the favorite as the tab before them, and the split chose the first of the two, so
    /// the open tab kept the focus.
    @MainActor
    private static func splitCopyIsTheOneJustMade() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Split Copy", emoji: "🪟").id
        let main = store.activeWindowID
        let favorite = store.createTab(url: "https://example.com/favorite", in: sid, pinned: true, window: main)
        store.selectTab(favorite.id, window: main)
        let open = store.createTab(url: "https://example.com/open", in: sid, window: main)
        guard let split = store.createSplit(with: [open.id, favorite.id], at: open.id) else { return expect(false, "the split is made") }
        let first = store.paneID(for: favorite.id, in: split)
        expect(first == split.children.last && first != open.id, "a new split: the favorite's copy, not the tab opened from it")
        expect(store.paneID(for: open.id, in: split) == open.id, "a Today tab is its own pane")

        store.addToSplit(split.id, tabID: favorite.id, at: 0)
        guard let grown = store.item(split.id) else { return expect(false, "the split stays") }
        expect(grown.children.count == 3 && store.paneID(for: favorite.id, in: grown) == grown.children.first,
               "a second copy of it, put first: the newest one")
    }

    // promise: #273
    /// Back on a tab a link opened (#273): once its page has nothing behind it, the tab closes to
    /// the archive and the tab the link was clicked in shows again, as in Arc. Pages it went on to
    /// come first, and a tab with nowhere to return to keeps Back off. The link is saved with the
    /// tab (Arc's referrerID), as its page history is, so it outlasts a relaunch and ⇧⌘T.
    @MainActor
    private static func backToReferrer() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Back", emoji: "↩️").id
        let main = store.activeWindowID
        let source = store.createTab(url: "https://example.com/list", in: sid, window: main)
        let other = store.createTab(url: "https://example.com/other", in: sid, window: main)
        store.selectTab(source.id, window: main)
        let link = store.createTab(url: "https://example.com/post", in: sid, window: main, referrer: source.id)
        expect(store.backStep(link.id, canGoBack: true) == .history, "a page with history goes back in it first")
        expect(store.backStep(link.id, canGoBack: false) == .close(returnTo: source.id),
               "on the page the link opened, Back is on and returns to the tab the link came from")
        expect(store.backStep(source.id, canGoBack: false) == .none && store.backStep(other.id, canGoBack: false) == .none,
               "a tab no link opened has nothing to go back to")
        store.closeToReferrer(link.id, referrer: source.id, window: main)
        expect(store.item(link.id) == nil && store.archive.first?.id == link.id && store.archive.first?.reason == .manual,
               "the tab goes to the archive, as ⌘W, so ⇧⌘T brings it back")
        expect(store.selectedTabID(window: main) == source.id, "and the tab the link came from is the one shown")

        // Its own tab gone: from a third tab, opened from the link's tab before it closed.
        let second = store.createTab(url: "https://example.com/post-2", in: sid, window: main, referrer: source.id)
        let third = store.createTab(url: "https://example.com/post-3", in: sid, window: main, referrer: second.id)
        store.archiveTab(second.id, reason: .manual)
        expect(store.backStep(third.id, canGoBack: false) == .none, "the tab it came from was closed: Back stays off")
        let restored = store.reopenLastArchived()
        expect(restored?.id == second.id && store.backStep(second.id, canGoBack: false) == .close(returnTo: source.id),
               "a tab ⇧⌘T brings back returns where it came from, as its history comes back with it")
        expect(store.backStep(third.id, canGoBack: false) == .close(returnTo: second.id), "and so does the tab opened from it")

        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.item(third.id)?.tab?.referrerID == second.id
               && reloaded.backStep(third.id, canGoBack: false) == .close(returnTo: second.id),
               "after a relaunch Back still returns to the tab the link came from (Arc saves referrerID)")

        let pinned = store.createTab(url: "https://example.com/pinned", in: sid, window: main, referrer: source.id)
        store.togglePinned(pinned.id)
        expect(store.isPinned(pinned.id) && store.backStep(pinned.id, canGoBack: false) == .none,
               "a link's tab once pinned stays: closing a pinned tab would reset its page")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// ⌘1…⌘9 go to sidebar items, not tabs (Arc: "Go to Sidebar Item N", X 17 Nov): a split
    /// favorite is one number and opens on the pane focused last, as a click on it does.
    @MainActor
    private static func numberedSidebarItems() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Numbers", emoji: "🔢").id
        let space = store.space(sid)!
        let x = store.createTab(url: "https://x.example/", in: sid, pinned: true, select: false, parent: space.favoritesContainerID, index: 0)
        let fb = store.createTab(url: "https://fb.example/", in: sid, pinned: true, select: false, parent: space.favoritesContainerID, index: 1)
        let tg = store.createTab(url: "https://tg.example/", in: sid, pinned: true, select: false, parent: space.favoritesContainerID, index: 2)
        let yt = store.createTab(url: "https://yt.example/", in: sid, pinned: true, select: false, parent: space.favoritesContainerID, index: 3)
        let favSplit = store.createSplit(with: [fb.id, tg.id], inPlace: true)!
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: space.todayContainerID, index: 0)
        let b = store.createTab(url: "https://b.example/", in: sid, select: false, parent: space.todayContainerID, index: 1)
        let c = store.createTab(url: "https://c.example/", in: sid, select: false, parent: space.todayContainerID, index: 2)
        _ = store.createSplit(with: [a.id, b.id])
        expect(store.children(of: space.favoritesContainerID).map(\.id) == [x.id, favSplit.id, yt.id], "set up: X, a split favorite, YouTube")
        expect(store.numberedTabs(in: sid) == [x.id, fb.id, yt.id, a.id, c.id], "a split takes one number, opening its first pane")
        store.selectTab(tg.id)
        expect(store.numberedTabs(in: sid) == [x.id, tg.id, yt.id, a.id, c.id], "and then the pane focused last")
    }

    @MainActor
    private static func collapsedShortcutTabs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.createSpace(title: "Shortcuts", emoji: "📁")
        let folder = store.createFolder(named: "Folder", in: space.pinnedContainerID, index: 0)
        let inside = store.createTab(url: "https://inside.example", in: space.id, parent: folder.id)
        let pinned = store.createTab(url: "https://pin.example", in: space.id, parent: space.pinnedContainerID, index: 1)
        let today = store.createTab(url: "https://today.example", in: space.id)
        store.setExpanded(folder.id, true)
        expect(store.numberedTabs(in: space.id) == [inside.id, pinned.id, today.id], "expanded folder contents take shortcut positions")
        store.setExpanded(folder.id, false)
        expect(store.numberedTabs(in: space.id) == [pinned.id, today.id], "shortcuts skip hidden folder contents")
        expect(!store.recentTabs(in: space.id, limit: 5).contains(inside.id), "Control-Tab skips a hidden recent tab")
        store.togglePinnedCollapsed(space.id)
        store.selectTab(pinned.id)
        store.selectTab(today.id)
        final class Flag: @unchecked Sendable { var changed = false }
        let hidden = Flag()
        let count = withObservationTracking {
            store.visibleTabCount(in: space.id, upTo: 2)
        } onChange: { hidden.changed = true }
        store.items.notify(inside.id)
        expect(count == 2 && !hidden.changed, "counting a peeked pin and Today must not read hidden folder tabs")
        let other = store.addWindow(spaceID: space.id, frame: nil)
        expect(store.listedPinnedItems(in: space, window: other.id).isEmpty, "the new window has no peeked pin")
        expect(!store.recentTabsInAllSpaces(limit: 20, window: other.id).contains(pinned.id), "the all-spaces switcher skips pins hidden in its window")
        store.moveItem(today.id, to: folder.id, index: 0)
        expect(store.numberedTabs(in: space.id) == [today.id, pinned.id], "distinct open and peeked pins follow their branches in sidebar order")
        store.moveItem(pinned.id, to: space.pinnedContainerID, index: 0)
        expect(store.numberedTabs(in: space.id) == [pinned.id, today.id], "reordering the peek before the folder reverses the shortcut order")
        store.unpinTab(pinned.id)
        expect(store.listedPinnedItems(in: space).map(\.id) == [today.id], "a moved peek no longer counts as a pinned row")
    }

    /// Arc's Today tab menu: "Archive Tabs Below" archives every Today row under the one clicked.
    @MainActor
    private static func archiveTabsBelow() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Below", emoji: "⬇️").id
        let today = store.space(sid)!.todayContainerID
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: today, index: 0)
        let b = store.createTab(url: "https://b.example/", in: sid, select: false, parent: today, index: 1)
        let c = store.createTab(url: "https://c.example/", in: sid, select: false, parent: today, index: 2)
        let d = store.createTab(url: "https://d.example/", in: sid, select: false, parent: today, index: 3)
        let split = store.createSplit(with: [c.id, d.id])!
        let pinned = store.createTab(url: "https://p.example/", in: sid, pinned: true, select: false)
        expect(store.children(of: today).map(\.id) == [a.id, b.id, split.id], "set up: two tabs and a split in Today")
        store.archiveTabsBelow(a.id)
        expect(store.children(of: today).map(\.id) == [a.id], "the tabs and the split below it are archived")
        expect(Set(store.archive.prefix(3).compactMap(\.item.tab?.url)) == ["https://b.example/", "https://c.example/", "https://d.example/"],
               "and land in the archive")
        store.archiveTabsBelow(pinned.id)
        expect(store.item(pinned.id) != nil, "a pinned tab archives nothing below it (Arc offers it on Today tabs only)")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    // promise: #600
    /// Arc 1.173.1's Today tab menu has two ⌥ rows: Archive Tabs Above (under Archive Tabs Below)
    /// archives every Today row over the one clicked, Archive Other Tabs (under Archive Tab) every
    /// Today row but it. Pinned tabs and favorites stay.
    @MainActor
    private static func archiveTabsAboveAndOthers() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Above", emoji: "⬆️").id
        let today = store.space(sid)!.todayContainerID
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: today, index: 0)
        let b = store.createTab(url: "https://b.example/", in: sid, select: false, parent: today, index: 1)
        let c = store.createTab(url: "https://c.example/", in: sid, select: false, parent: today, index: 2)
        let d = store.createTab(url: "https://d.example/", in: sid, select: false, parent: today, index: 3)
        let e = store.createTab(url: "https://e.example/", in: sid, select: false, parent: today, index: 4)
        let split = store.createSplit(with: [a.id, b.id])!
        let pinned = store.createTab(url: "https://p.example/", in: sid, pinned: true, select: false)
        expect(store.children(of: today).map(\.id) == [split.id, c.id, d.id, e.id], "set up: a split and three tabs in Today")
        expect(store.hasTodayTabs(above: c.id) && !store.hasTodayTabs(above: split.id), "the split counts as a row above c, and nothing is above the split")
        store.archiveTabsAbove(d.id)
        expect(store.children(of: today).map(\.id) == [d.id, e.id], "Archive Tabs Above archives the split and the tab over it")
        expect(!store.hasTodayTabs(above: d.id) && store.hasTodayTabs(below: d.id), "nothing is above it now, one tab is below")
        store.archiveOtherTabs(e.id)
        expect(store.children(of: today).map(\.id) == [e.id] && store.item(pinned.id) != nil,
               "Archive Other Tabs leaves only it in Today, and the pinned tab")
        store.archiveTabsAbove(pinned.id)
        store.archiveOtherTabs(pinned.id)
        expect(store.item(pinned.id) != nil && store.children(of: today).map(\.id) == [e.id], "a pinned tab archives nothing")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    // promise: #600
    /// Arc 1.173.1's split menu: Change Icon… gives the split an emoji or a glyph, Reset Name and
    /// Icon takes the name and the icon away, and Duplicate keeps both.
    @MainActor
    private static func splitIconAndReset() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Icons", emoji: "🧩").id
        let a = store.createTab(url: "https://a.example/", in: sid, select: false)
        let b = store.createTab(url: "https://b.example/", in: sid, select: false)
        guard let split = store.createSplit(with: [a.id, b.id]) else { return expect(false, "the split is made") }
        store.setSplitIcon(split.id, .emoji("😀"))
        expect(store.item(split.id)?.split?.icon == .emoji("😀") && store.item(split.id)?.title == nil, "the split takes an emoji")
        store.rename(split.id, to: "Work")
        guard let twin = store.duplicateSplit(split.id) else { return expect(false, "the split duplicates") }
        expect(twin.split?.icon == .emoji("😀") && twin.title == "Work", "its copy keeps the icon and the name")
        store.setSplitIcon(split.id, .symbol("star.fill"))
        expect(store.item(split.id)?.split?.icon == .symbol("star.fill"), "a glyph replaces the emoji")
        store.resetSplitNameAndIcon(split.id)
        expect(store.item(split.id)?.split?.icon == SpaceIcon.none && store.item(split.id)?.title == nil,
               "Reset Name and Icon takes both away")
        store.setSplitIcon(a.id, .emoji("🙃"))
        expect(store.item(a.id)?.split == nil, "a tab takes no split icon")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    /// An incognito window's pages all load in one off-the-record context, whatever profile its
    /// space would name, so the space takes no profile; and Export into Folder can't carry its
    /// tabs into a saved space (#413).
    // promise: #413
    @MainActor
    private static func incognitoSpaceKeepsItsContext() {
        let store = AppComposition(clock: ManualScheduler()).store
        let work = store.createProfile(name: "Work")
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let incognito = store.addIncognitoWindow(frame: nil)
        let sid = incognito.focusedSpaceID!
        let secret = store.createTab(url: "https://example.com/secret", window: incognito.id)
        store.setProfile(work.id, forSpace: sid)
        expect(store.space(sid)?.profileID == nil, "an incognito space takes no profile")
        expect(store.exportSpace(sid, intoFolderIn: home) == nil, "an incognito space doesn't export into a saved space")
        expect(store.isIncognito(item: secret.id) && store.spaceID(ofItem: secret.id) == sid, "its tab stays in the incognito window")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    /// A new window, normal, incognito or Blank, opens with the sidebar as it was last hidden or shown,
    /// in any window (Arc's sidebarViewPreferences.sidebarMode, #644). The windows already open keep theirs.
    // promise: #644
    @MainActor
    private static func newWindowsTakeTheLastSidebarChoice() {
        let store = AppComposition(clock: ManualScheduler()).store
        let first = store.prefs.windows[0].id
        expect(store.addIncognitoWindow(frame: nil).sidebarVisible, "with no choice made, a new window shows its sidebar")
        store.chooseSidebar(visible: false, window: first)
        expect(!store.window(first).sidebarVisible, "the window hides its sidebar")
        let incognito = store.addIncognitoWindow(frame: nil)
        let normal = store.addWindow(spaceID: store.focusedSpaceID(window: first), frame: nil)
        let blank = store.addBlankWindow(frame: nil)
        expect([incognito, normal, blank].allSatisfy { !$0.sidebarVisible }, "new windows open with the sidebar hidden too")
        store.chooseSidebar(visible: true, window: normal.id)
        expect(store.addIncognitoWindow(frame: nil).sidebarVisible, "the choice made last counts, in whichever window")
        expect(!store.window(first).sidebarVisible && !store.window(incognito.id).sidebarVisible, "open windows keep their own")
    }

    /// Arc's Clear on Today ("Clear unselected Today tabs"): the tab on screen and a tab playing
    /// sound stay; a split stays whole with them.
    // promise: #406
    @MainActor
    private static func clearTodayKeepsSelectedAndPlaying() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Clear", emoji: "🧹").id
        let today = store.space(sid)!.todayContainerID
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: today, index: 0)
        let video = store.createTab(url: "https://video.example/", in: sid, select: false, parent: today, index: 1)
        let c = store.createTab(url: "https://c.example/", in: sid, select: false, parent: today, index: 2)
        let d = store.createTab(url: "https://d.example/", in: sid, select: false, parent: today, index: 3)
        let split = store.createSplit(with: [c.id, d.id])!
        let shown = store.createTab(url: "https://shown.example/", in: sid, parent: today, index: 3)
        expect(store.selectedTabID == shown.id, "set up: the last tab is on screen")
        store.clearToday(sid, playing: [video.id])
        expect(store.children(of: today).map(\.id) == [video.id, shown.id],
               "Clear keeps the tab on screen and the one playing sound, and archives the rest")
        expect(store.item(split.id) == nil && store.item(a.id) == nil, "the split and the idle tab are archived")

        let e = store.createTab(url: "https://e.example/", in: sid, select: false, parent: today, index: 2)
        let f = store.createTab(url: "https://f.example/", in: sid, select: false, parent: today, index: 3)
        let paneSplit = store.createSplit(with: [e.id, f.id])!
        store.selectTab(f.id)
        store.clearToday(sid, playing: [])
        expect(store.children(of: today).map(\.id) == [paneSplit.id], "a split with the selected pane stays whole")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    @MainActor
    private static func clearTodayCanClearLastTabAndUndoEachPass() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Clear in two passes", emoji: "🧹").id
        let today = store.space(sid)!.todayContainerID
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: today, index: 0)
        let b = store.createTab(url: "https://b.example/", in: sid, parent: today, index: 1)
        let c = store.createTab(url: "https://c.example/", in: sid, select: false, parent: today, index: 2)
        func rows() -> [UUID] { store.children(of: today).map(\.id) }
        store.clearToday(sid, playing: [])
        expect(rows() == [b.id] && store.selectedTabID == b.id, "first Clear keeps the selected tab")
        expect(!store.todayHasClearable(sid, playing: [b.id]), "a playing last tab is still protected")
        let first = store.window().id
        let other = store.addWindow(spaceID: sid, frame: nil).id
        store.selectTab(b.id, window: other)
        expect(!store.todayHasClearable(sid, playing: [], windowID: first), "protect a selected tab shown in another window")
        store.selectTab(nil, window: other)
        expect(store.todayHasClearable(sid, playing: [], windowID: first), "second Clear is offered for the last selected tab")
        store.clearToday(sid, playing: [], windowID: first)
        expect(rows().isEmpty, "second Clear takes the last tab")
        store.reopenLastClosed(in: first, undo: true)
        expect(rows() == [b.id] && store.selectedTabID(window: first) == b.id, "first undo restores just the last tab")
        store.reopenLastClosed(in: first, undo: true)
        expect(rows() == [a.id, b.id, c.id] && store.selectedTabID(window: first) == b.id, "next undo restores the prior batch and order")
        store.clearToday(sid, playing: [], windowID: first)
        store.reopenLastClosed(in: first)
        expect(rows().count == 2, "Reopen Closed Tab still restores one tab")
        expect(store.integrityProblems().isEmpty, "the sidebar stays sound")
    }

    /// The Tabs menu's facts (#622) count tabs only up to what its rules need and stop at the first
    /// clearable Today row; each answer has to agree with the full lists they stand in for.
    // promise: #622
    @MainActor
    private static func tabsMenuCountsStopEarly() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Counts", emoji: "🔢").id
        let space = store.space(sid)!
        func agrees(_ label: String, playing: Set<UUID> = []) {
            let all = store.visibleTabs(in: sid).count
            for limit in 0...4 {
                expect(store.visibleTabCount(in: sid, upTo: limit) == min(all, limit), "\(label): \(limit) of \(all) tabs counted")
            }
            expect(store.todayHasClearable(sid, playing: playing) == !store.todayClearing(sid, playing: playing).isEmpty,
                   "\(label): Clear Today's answer is the full list's")
        }
        agrees("an empty space")
        let folder = store.createFolder(named: "Empty", in: space.todayContainerID, index: 0)
        agrees("a folder with no tabs")
        let pinned = store.createTab(url: "https://pinned.example/", in: sid, select: false, parent: folder.id, index: 0)
        agrees("one tab in a folder")
        let a = store.createTab(url: "https://a.example/", in: sid, select: false, parent: space.todayContainerID, index: 1)
        let b = store.createTab(url: "https://b.example/", in: sid, select: false, parent: space.todayContainerID, index: 2)
        let split = store.createSplit(with: [a.id, b.id])!
        agrees("a split after the folder")
        store.selectTab(b.id)
        agrees("the split's pane on screen")
        agrees("the folder's tab playing", playing: [pinned.id])
        let shown = store.createTab(url: "https://shown.example/", in: sid, parent: space.todayContainerID, index: 3)
        agrees("another tab on screen", playing: [pinned.id])
        expect(store.item(split.id) != nil && store.selectedTabID == shown.id, "set up: the split stays, the last tab is on screen")
        expect(store.visibleTabCount(in: UUID(), upTo: 2) == 0 && !store.todayHasClearable(UUID(), playing: []), "an unknown space has none")
    }

    /// Arc's Shortcuts list: Collapse All Folders / Expand All Folders, nested folders included.
    @MainActor
    private static func allFoldersExpanded() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Folders", emoji: "📁").id
        let pinned = store.space(sid)!.pinnedContainerID
        let outer = store.createFolder(named: "Outer", in: pinned)
        let inner = store.createFolder(named: "Inner", in: outer.id)
        let other = store.createSpace(title: "Other", emoji: "🗂️", focus: false).id
        let elsewhere = store.createFolder(named: "Elsewhere", in: store.space(other)!.pinnedContainerID)
        store.setExpanded(elsewhere.id, false)
        store.setAllFoldersExpanded(false, inSpace: sid)
        expect(!store.isExpanded(outer.id) && !store.isExpanded(inner.id), "every folder in the space closes, nested ones too")
        store.setAllFoldersExpanded(true, inSpace: sid)
        expect(store.isExpanded(outer.id) && store.isExpanded(inner.id), "and they all open again")
        expect(!store.isExpanded(elsewhere.id), "another space's folders stay as they were")
    }

    // promise: #1014
    /// With the pinned tabs collapsed into the space's name, a Today tab dropped on the name joins the pinned tabs, at
    /// the end, as Pin Tab puts it; picked tabs go in together, in their order, a split once. The section stays
    /// collapsed, and the open tab, pinned while open, isn't listed under the name until it comes on screen again
    /// (Arc 1.174.3, offline copy, 30 Nov 2026).
    @MainActor
    private static func dropOnCollapsedSpaceNamePins() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Pins", emoji: "📌").id
        let space = { store.space(sid)! }
        for p in ["p1", "p2"] { _ = store.createTab(url: "https://example.com/\(p)", in: sid, select: false, parent: space().pinnedContainerID) }
        let open = store.createTab(url: "https://example.com/open", in: sid, select: true).id
        let a = store.createTab(url: "https://example.com/a", in: sid, select: false).id
        let b = store.createTab(url: "https://example.com/b", in: sid, select: false).id
        let c = store.createTab(url: "https://example.com/c", in: sid, select: false).id
        store.togglePinnedCollapsed(sid)
        let pinnedIDs = { store.children(of: space().pinnedContainerID).map(\.id) }
        let pinned = pinnedIDs()

        store.pinDropped([open], in: sid)
        expect(pinnedIDs() == pinned + [open], "a Today tab dropped on the collapsed name is pinned last (#1014)")
        expect(store.isPinnedCollapsed(sid), "the pinned tabs stay collapsed")
        expect(store.listedPinnedItems(in: space()).isEmpty, "and the open tab, pinned while open, isn't listed under the name, as in Arc")
        let elsewhere = store.createTab(url: "https://example.com/elsewhere", in: sid, select: true).id
        store.selectTab(open)
        expect(store.listedPinnedItems(in: space()).map(\.id) == [open], "once it comes on screen again it is")
        store.selectTab(elsewhere)

        guard let split = store.createSplit(with: [b, c]) else { return expect(false, "a split of b and c") }
        store.pinDropped([a, b, c], in: sid)
        expect(pinnedIDs() == pinned + [open, a, split.id], "picked tabs pin together in order, a split once")
        expect(!store.children(of: space().todayContainerID).contains { [a, split.id].contains($0.id) }, "and leave Today")

        let other = store.createSpace(title: "Other", emoji: "🧭").id
        let stranger = store.createTab(url: "https://example.com/s", in: other, select: false).id
        store.pinDropped([stranger], in: sid)
        expect(store.spaceID(ofItem: stranger) == other && !store.isPinned(stranger), "another space's tab isn't taken")
    }

    // promise: #266
    /// Tabs let go on a folder's row go in at the top, in their order, and the folder stays as it
    /// was: Arc 1.172 (offline copy, real drag, 9 Nov 2026) saved a Today tab dropped on a closed
    /// folder as its first child and left the folder closed, the dropped tab, open, in sight under
    /// it. Cra added them at the bottom and opened the folder (#266).
    @MainActor
    private static func dropIntoFolderGoesOnTop() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Drops", emoji: "📁").id
        let folder = store.createFolder(named: "Links", in: store.space(sid)!.pinnedContainerID)
        let inside = ["a", "b", "c"].map { store.createTab(url: "https://example.com/\($0)", in: sid, select: false, parent: folder.id).id }
        store.setExpanded(folder.id, false)
        let open = store.createTab(url: "https://example.com/open", in: sid, select: true).id
        let y = store.createTab(url: "https://example.com/y", in: sid, select: false).id
        let z = store.createTab(url: "https://example.com/z", in: sid, select: false).id
        let children = { store.item(folder.id)?.children ?? [] }

        let before = children()
        expect(Set(before) == Set(inside), "the folder holds its three tabs")
        store.dropIntoFolder([open], folder: folder.id)
        expect(children() == [open] + before, "a tab dropped on a folder goes in first (#266)")
        expect(!store.isExpanded(folder.id), "a closed folder stays closed (#266)")
        expect(store.peekedTabs(in: folder.id).map(\.id) == [open], "and keeps the open tab it took in sight, as Arc does")

        store.dropIntoFolder([y, z], folder: folder.id)
        expect(children() == [y, z, open] + before, "several picked tabs go in first, in their order")
        expect(!store.isExpanded(folder.id) && store.peekedTabs(in: folder.id).map(\.id) == [open], "the folder still shows only the open tab")

        store.setExpanded(folder.id, true)
        let w = store.createTab(url: "https://example.com/w", in: sid, select: false).id
        store.dropIntoFolder([w], folder: folder.id)
        expect(children().first == w && store.isExpanded(folder.id), "an open folder takes it at the top and stays open")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Arc's Settings ▸ Advanced "When opening Arc, restore windows from previous session", off:
    /// launch keeps one window, the one in use last; a Blank Window's own space goes with it.
    @MainActor
    private static func oneWindowAtLaunch() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.focusedSpace.id
        let second = store.addWindow(spaceID: sid, frame: nil)
        let blank = store.addBlankWindow(frame: nil)
        let blankSpace = store.window(blank.id).focusedSpaceID!
        store.activeWindowID = second.id
        store.keepOnlyActiveWindow()
        expect(store.prefs.windows.map(\.id) == [second.id], "only the window in use last stays")
        expect(store.space(blankSpace) == nil, "the Blank Window's own space goes with it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    /// Arc's Reveal Tab in Sidebar (⌃Space): the folders around the tab open, and a collapsed
    /// pinned section opens when the tab is in it.
    @MainActor
    private static func revealInSidebar() {
        let store = AppComposition(clock: ManualScheduler()).store
        let sid = store.createSpace(title: "Reveal", emoji: "🔦").id
        let pinned = store.space(sid)!.pinnedContainerID
        let outer = store.createFolder(named: "Outer", in: pinned)
        let inner = store.createFolder(named: "Inner", in: outer.id)
        let tab = store.createTab(url: "https://deep.example/", in: sid, pinned: true, select: false, parent: inner.id)
        store.setAllFoldersExpanded(false, inSpace: sid)
        store.togglePinnedCollapsed(sid)
        store.revealInSidebar(tab.id)
        expect(store.isExpanded(outer.id) && store.isExpanded(inner.id), "both folders around the tab open")
        expect(!store.isPinnedCollapsed(sid), "and the collapsed pinned section opens")
        let today = store.createTab(url: "https://today.example/", in: sid, select: false)
        store.togglePinnedCollapsed(sid)
        store.revealInSidebar(today.id)
        expect(store.isPinnedCollapsed(sid), "a Today tab leaves the pinned section as it is")
    }

    // promise: #1576
    /// After a launch ⌃Tab lists only tabs shown in this session: the last session's tabs had no previews (Arc lists
    /// nothing until a tab is clicked). The tab on screen since launch counts once another is picked.
    @MainActor
    private static func recentTabsOnlyThisSession() {
        let earlierClock = ManualScheduler()
        let earlier = AppComposition(clock: earlierClock).store
        let sid = earlier.createSpace(title: "Last session", emoji: "🕰️").id
        let a = earlier.createTab(url: "https://example.com/a", in: sid)
        earlierClock.advance(by: 1)
        let b = earlier.createTab(url: "https://example.com/b", in: sid)
        earlierClock.advance(by: 1)
        let c = earlier.createTab(url: "https://example.com/c", in: sid)
        earlierClock.advance(by: 1)
        earlier.selectTab(a.id)
        expect(earlier.recentTabs(in: sid, limit: .max) == [a.id, c.id, b.id], "in that session ⌃Tab lists all three")
        earlier.saveAll()

        let clock = ManualScheduler()
        clock.advance(by: 30 * 86_400)
        let store = AppComposition(clock: clock).store
        expect(store.focusedSpaceID == sid && store.selectedTabID(in: sid) == a.id, "the relaunch shows the tab left on screen")
        expect(store.recentTabs(in: sid, limit: .max) == [a.id],
               "after the relaunch ⌃Tab lists the tab on screen, not the last session's others")
        clock.advance(by: 1)
        store.selectTab(b.id)
        expect(store.recentTabs(in: sid, limit: .max) == [b.id, a.id], "a tab picked now joins, and the one on screen before it stays")
        expect(!store.recentTabs(in: sid, limit: .max).contains(c.id), "the one not shown since stays out")
    }

    // promise: #1910
    /// Each window keeps its own recent tabs (Arc saves `itemLastActiveDates` per window in StorableWindows.json): a tab
    /// shown in another window since doesn't lead this window's ⌃Tab, so a tap doesn't take the other window's tab. A tab
    /// this window showed earlier counts from then; one it never showed stays out.
    @MainActor
    private static func recentTabsPerWindow() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let sid = store.focusedSpaceID
        let first = store.activeWindowID
        let a = store.createTab(url: "https://example.com/a", in: sid)
        clock.advance(by: 1)
        let b = store.createTab(url: "https://example.com/b", in: sid)
        clock.advance(by: 1)
        let c = store.createTab(url: "https://example.com/c", in: sid, select: false)
        let d = store.createTab(url: "https://example.com/d", in: sid, select: false)
        let other = store.addWindow(spaceID: sid, frame: nil).id
        clock.advance(by: 1)
        store.selectTab(c.id, window: other)
        clock.advance(by: 1)
        store.selectTab(a.id, window: other)
        clock.advance(by: 1)
        store.selectTab(d.id, window: other)
        expect(store.recentTabs(in: sid, limit: .max, window: other) == [d.id, a.id, c.id],
               "the second window lists the tabs it showed, newest first")
        expect(store.recentTabs(in: sid, limit: 2, window: first) == [b.id, a.id],
               "the first window's ⌃Tab still goes back to its own previous tab, not the other window's")
        expect(!store.recentTabs(in: sid, limit: .max, window: first).contains(c.id),
               "a tab only the other window showed stays out of the first window's list")
        store.removeWindow(other)
        expect(store.recentTabs(in: sid, limit: .max, window: first).contains(c.id),
               "once the other window closes, its tabs count by when they were last shown again")
    }

    // promise: #1576
    /// The tab on screen since launch, left by switching space (⌘2, a swipe, the space dots) rather than by picking
    /// another tab, was shown this session too: ⌃Tab, which lists every space's tabs, keeps it.
    @MainActor
    private static func recentTabsKeepTheLaunchTabLeftBySpace() {
        let earlierClock = ManualScheduler()
        let earlier = AppComposition(clock: earlierClock).store
        let first = earlier.createSpace(title: "First", emoji: "1️⃣").id
        let x = earlier.createTab(url: "https://example.com/x", in: first)
        earlierClock.advance(by: 1)
        let second = earlier.createSpace(title: "Second", emoji: "2️⃣").id
        let y = earlier.createTab(url: "https://example.com/y", in: second)
        earlierClock.advance(by: 1)
        earlier.focusSpace(first)
        earlier.selectTab(x.id)
        earlier.saveAll()

        let clock = ManualScheduler()
        clock.advance(by: 30 * 86_400)
        let store = AppComposition(clock: clock).store
        expect(store.focusedSpaceID == first && store.selectedTabID(in: first) == x.id, "the relaunch shows the tab left on screen")
        clock.advance(by: 1)
        store.focusSpace(second)
        expect(store.recentTabsInAllSpaces(limit: .max).contains(x.id),
               "after ⌘2 ⌃Tab still lists the tab that was on screen since launch")
        clock.advance(by: 1)
        store.focusSpace(first)
        expect(store.recentTabsInAllSpaces(limit: .max).contains(y.id), "and the other space's tab shown since, once left the same way")
    }

    /// Arc's ⌃Tab after a ⌘-click: the tab the link opened in the background is next after the
    /// current one, so a tap goes to it and the next tap comes back.
    @MainActor
    private static func recentTabsTakeBackgroundTabs() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let sid = store.createSpace(title: "Recent", emoji: "⏱️").id
        let older = store.createTab(url: "https://example.com/older", in: sid)
        clock.advance(by: 1)
        let source = store.createTab(url: "https://example.com/source", in: sid)
        clock.advance(by: 1)
        let link = store.createTab(url: "https://example.com/link", in: sid, select: false, referrer: source.id)
        expect(store.recentTabs(in: sid, limit: .max) == [source.id, link.id, older.id],
               "the background tab comes right after the current tab, before the one visited earlier")
        clock.advance(by: 1)
        store.selectTab(link.id)
        expect(store.recentTabs(in: sid, limit: .max) == [link.id, source.id, older.id], "on it, the next tab is the one it came from")
    }

    // promise: #2575
    /// Arc's ⌃Tab after Duplicate Tab (#2575): the copy is next after the current tab, so duplicate and ⌃Tab lands on it.
    /// It is still saved read and never visited, as Arc saves it (#600), so a relaunch doesn't list it.
    @MainActor
    private static func recentTabsTakeDuplicates() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let sid = store.createSpace(title: "Duplicates in ⌃Tab", emoji: "👯").id
        let older = store.createTab(url: "https://example.com/older", in: sid)
        clock.advance(by: 1)
        let source = store.createTab(url: "https://example.com/source", in: sid)
        clock.advance(by: 1)
        guard let copy = store.duplicateTab(source.id) else { return expect(false, "a tab duplicates") }
        expect(store.recentTabs(in: sid, limit: .max) == [source.id, copy.id, older.id],
               "the copy comes right after the current tab, before the one visited earlier")
        expect(copy.tab?.timeLastActiveAt == nil && !copy.isUnread, "and is still saved read and never visited")
        clock.advance(by: 1)
        store.selectTab(copy.id)
        expect(store.recentTabs(in: sid, limit: .max) == [copy.id, source.id, older.id], "on it, the next tab is the one it was copied from")
        clock.advance(by: 1)
        store.selectTab(older.id)
        expect(store.recentTabs(in: sid, limit: .max) == [older.id, copy.id, source.id], "after that it counts by when it was shown")

        let left = store.createTab(url: "https://example.com/left", in: sid)
        let right = store.createTab(url: "https://example.com/right", in: sid)
        guard let split = store.createSplit(with: [left.id, right.id]) else { return expect(false, "the split is made") }
        store.selectTab(right.id)
        clock.advance(by: 1)
        guard let twin = store.duplicateSplit(split.id) else { return expect(false, "a split duplicates") }
        let cards = store.recentCards(in: sid, limit: .max)
        expect(cards.map(\.id).prefix(2) == [split.id, twin.id] && cards[1].opens == twin.split?.focusTabID,
               "a split's copy is one card, next after the split, and opens on the copy of its focused pane")

        store.archiveTab(copy.id, reason: .manual)
        expect(!store.recentTabs(in: sid, limit: .max).contains(copy.id), "a closed copy leaves it")
        expect(store.integrityProblems().isEmpty, "and the sidebar stays sound")
    }

    // promise: #554
    /// ⌃Tab with a split (#554): the split is one card with its panes in order, not a card per
    /// pane, and picking it goes back to the pane used last.
    @MainActor
    private static func recentCardsKeepSplitsWhole() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let sid = store.createSpace(title: "Splits", emoji: "🪟").id
        let left = store.createTab(url: "https://example.com/left", in: sid)
        clock.advance(by: 1)
        let right = store.createTab(url: "https://example.com/right", in: sid)
        clock.advance(by: 1)
        guard let split = store.createSplit(with: [left.id, right.id]) else { return expect(false, "two tabs make a split") }
        clock.advance(by: 1)
        store.selectTab(right.id)
        clock.advance(by: 1)
        let solo = store.createTab(url: "https://example.com/solo", in: sid)
        clock.advance(by: 1)
        store.selectTab(solo.id)
        let cards = store.recentCards(in: sid, limit: .max)
        expect(cards.map(\.id) == [solo.id, split.id], "the split is one card after the tab on screen")
        expect(cards.last?.panes == [left.id, right.id] && cards.last?.isSplit == true, "holding both panes in pane order")
        expect(store.recentTabs(in: sid, limit: .max) == [solo.id, right.id], "a tap goes to the pane used last")
        clock.advance(by: 1)
        store.selectTab(right.id)
        expect(store.recentCards(in: sid, limit: .max).map(\.id) == [split.id, solo.id], "on the split, the next card is the tab it came from")
    }

    /// Every store in this process loads what earlier tests' stores saved to the one data folder, with
    /// their clocks' times, and some ran hours ahead. A test that ranks tabs it didn't make (⌃⌥Tab lists
    /// every space) moves its clock past all of them first, so its own tabs are the newest.
    @MainActor
    private static func startAfterLoadedTabs(_ store: SidebarStore, _ clock: ManualScheduler) {
        guard let latest = store.document.items.compactMap({ $0.tab?.timeLastActiveAt }).max(), latest >= clock.now else { return }
        clock.advance(by: latest.timeIntervalSince(clock.now) + 1)
    }

    /// ⌃⌥Tab (#467): every space's recent tabs, the window's own first. Picking another space's tab
    /// goes to that space, and the next tap comes back to the tab it left.
    ///
    /// It lists every space, so it also sees the ones the store loaded from what earlier tests saved,
    /// some on clocks hours ahead of this one. Whether that save had landed was a race that failed this
    /// test under load (20 of 24 parallel runs, 18 Nov 2026); a newer tab is now always on disk.
    @MainActor
    private static func recentTabsInAllSpacesGoBack() {
        let earlierClock = ManualScheduler()
        let earlier = AppComposition(clock: earlierClock).store
        let leftover = earlier.createTab(url: "https://example.com/leftover", in: earlier.focusedSpaceID)
        earlierClock.advance(by: 3600)
        earlier.selectTab(leftover.id)
        earlier.saveAll()

        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        expect(store.item(leftover.id)?.tab?.timeLastActiveAt.map { $0 > clock.now } == true,
               "the store loaded a tab last active after this test's clock starts")
        startAfterLoadedTabs(store, clock)
        let work = store.createSpace(title: "Work", emoji: "💼").id
        let workTab = store.createTab(url: "https://example.com/work", in: work)
        clock.advance(by: 1)
        let home = store.createSpace(title: "Home", emoji: "🏠").id
        let homeOld = store.createTab(url: "https://example.com/home-old", in: home)
        clock.advance(by: 1)
        let homeTab = store.createTab(url: "https://example.com/home", in: home)
        clock.advance(by: 1)
        store.selectTab(homeTab.id)
        expect(store.recentTabs(in: home, limit: .max) == [homeTab.id, homeOld.id], "⌃Tab stays in the space")
        let all = store.recentTabsInAllSpaces(limit: .max)
        expect(all.prefix(3) == [homeTab.id, homeOld.id, workTab.id][...], "⌃⌥Tab lists the other space's tabs too")
        clock.advance(by: 1)
        store.selectTab(workTab.id)
        expect(store.focusedSpaceID == work, "picking another space's tab goes to its space")
        expect(store.recentTabsInAllSpaces(limit: 2) == [workTab.id, homeTab.id], "and the next tap comes back")
        store.archiveTab(leftover.id, reason: .manual)
        store.saveAll()
    }

    // promise: crash-zen-favicon-size
    /// Zen's favicons come from Firefox's favicons.sqlite, where the widest icon is often an SVG,
    /// and an SVG can say it is any size. Drawn at that size it ran a 0.1.43 import out of memory
    /// (two crash reports in tiffRepresentation under ZenImporter.plan); each icon is written small.
    private static func zenFaviconSize() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="3000" height="2000"><rect width="3000" height="2000" fill="orange"/></svg>"#
        guard let huge = NSImage(data: Data(svg.utf8)) else { return expect(false, "an SVG favicon loads") }
        let png = ZenImporter.faviconPNG(huge).flatMap(NSBitmapImageRep.init(data:))
        expect(png != nil, "a huge SVG favicon is written")
        expect((png?.pixelsWide ?? .max) <= 64 && (png?.pixelsHigh ?? .max) <= 64, "at favicon size, not the size the SVG declares")
        expect(png.map { $0.pixelsWide > $0.pixelsHigh } == true, "keeping its shape")

        let small = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        let smallPNG = ZenImporter.faviconPNG(small).flatMap(NSBitmapImageRep.init(data:))
        expect(smallPNG?.pixelsWide == 16, "a 16 px favicon stays 16 px")
    }

    // promise: #868
    /// Air Traffic Control's `rerouteTab` moves a newly opened non-pinned Today tab to the target
    /// space and follows it while keeping the originating space's prior tab (`DSA Sheet`) selected,
    /// and refuses to move pinned/favorite tabs or target standalone/missing spaces (#868).
    @MainActor
    private static func rerouteTabKeepsOriginSelection() {
        let store = AppComposition(clock: ManualScheduler()).store
        let pro = store.orderedSpaces[0].id
        let personal = store.createSpace(title: "Personal", emoji: "👤").id
        let sheet = store.createTab(url: "https://docs.google.com/sheet", in: pro, pinned: true, select: true)
        let redirected = store.createTab(url: "https://www.scaler.com/problems/1", in: pro, select: true)
        expect(store.selectedTabID(in: pro) == redirected.id, "newly opened foreground tab is selected in Pro")
        store.rerouteTab(redirected.id, toSpace: personal, window: nil)
        expect(store.spaceID(ofItem: redirected.id) == personal && store.focusedSpaceID == personal
               && store.selectedTabID(in: personal) == redirected.id,
               "rerouteTab moves the Today tab to Personal and switches focus there")
        expect(store.selectedTabID(in: pro) == sheet.id,
               "originating space Pro still has DSA Sheet selected instead of going blank")

        store.rerouteTab(sheet.id, toSpace: personal, window: nil)
        expect(store.spaceID(ofItem: sheet.id) == pro, "rerouteTab never moves a pinned tab")
        let blank = store.addBlankWindow(frame: nil).focusedSpaceID!
        store.rerouteTab(redirected.id, toSpace: blank, window: nil)
        expect(store.spaceID(ofItem: redirected.id) == personal, "rerouteTab never targets a standalone space")
    }

    // promise: #2492
    /// Chromium only offers a saved password for the kind of sign-in it was saved with, so the import brings that over,
    /// passwords staged before it did (no scheme in the file) get it from their realm, and ones already imported as a
    /// form's are repaired once. A form's password, and one Cra saved itself, stay as they are.
    private static func importedSignInBoxPasswordsKeepTheirKind() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-login-kind-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let key = ChromiumCrypto.key(fromSecret: "mock_password")
        let secret = ChromiumCrypto.encrypt(Data("secret".utf8), key: key).map { String(format: "%02x", $0) }.joined()
        let schema = """
            CREATE TABLE logins (origin_url VARCHAR NOT NULL, action_url VARCHAR, username_element VARCHAR, username_value VARCHAR,
              password_element VARCHAR, password_value BLOB, submit_element VARCHAR, signon_realm VARCHAR NOT NULL,
              date_created INTEGER NOT NULL, blacklisted_by_user INTEGER NOT NULL, scheme INTEGER NOT NULL,
              UNIQUE (origin_url, username_element, username_value, password_element, signon_realm));
            """
        func row(_ realm: String, _ user: String, _ scheme: Int) -> String {
            "INSERT INTO logins VALUES ('https://router.example/', '', '', '\(user)', '', X'\(secret)', '', '\(realm)', 1, 0, \(scheme));"
        }
        func schemes(_ dir: URL) -> [String: Int64] {
            var db: OpaquePointer?
            sqlite3_open_v2(dir.appendingPathComponent("Login Data").path, &db, SQLITE_OPEN_READONLY, nil)
            defer { sqlite3_close(db) }
            return Dictionary(uniqueKeysWithValues: SQLite.rows(db, "SELECT username_value, scheme FROM logins").compactMap { r in
                (r["username_value"] as? String).flatMap { u in (r["scheme"] as? Int64).map { (u, $0) } }
            })
        }
        func folder(_ name: String, _ rows: String) throws -> URL {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            writeSQLite(dir.appendingPathComponent("Login Data"), schema + rows)
            return dir
        }

        // Read from the other browser, then written into Cra's profile.
        let source = try folder("source", row("https://router.example/Admin", "basic", 1) + row("https://router.example/Files", "digest", 2)
                                + row("https://router.example/", "form", 0))
        let snapshot = SQLiteSnapshot(copying: source.appendingPathComponent("Login Data"))
        var logins = snapshot.map { ChromiumImporter.readLogins($0, key: key) } ?? []
        expect(logins.count == 3, "the three passwords are read")
        // Staged by a Cra from before #2492: the file has no scheme.
        let staged = try JSONDecoder().decode(ImportedLogin.self, from: Data("""
            {"originURL":"https://router.example/","actionURL":"","usernameElement":"","username":"staged","passwordElement":"",
             "password":"","signonRealm":"https://router.example/Admin","created":1}
            """.utf8))
        logins.append(staged)
        let target = try folder("target", "")
        expect(CredentialImport.insertLogins(logins.map { ($0, Data("v10".utf8)) }, into: target.appendingPathComponent("Login Data")), "the import is written")
        expect(schemes(target) == ["basic": 1, "digest": 2, "form": 0, "staged": 1], "each password is saved for its own kind of sign-in: \(schemes(target))")

        // Imported by an earlier Cra: every one a form's.
        let old = try folder("old", row("https://router.example/Admin", "basic", 0) + row("https://router.example/", "form", 0)
                             + row("https://router.example/Files", "own", 2))
        CredentialImport.repairImportedLogins(profileDir: old)
        expect(schemes(old) == ["basic": 1, "form": 0, "own": 2], "the sign-in box's password is repaired, the others stay: \(schemes(old))")
        let marker = old.appendingPathComponent(CredentialImport.loginsRepairedMarker)
        expect(fm.fileExists(atPath: marker.path), "and the next launch doesn't look again")
        // The repair can only guess Basic; importing again puts a Digest one right and changes nothing else.
        let guessed = try folder("guessed", row("https://router.example/Files", "digest", 1) + row("https://router.example/", "form", 0))
        expect(CredentialImport.insertLogins(logins.filter { $0.username != "staged" && $0.username != "basic" }.map { ($0, Data("v10".utf8)) },
                                             into: guessed.appendingPathComponent("Login Data")), "imported again")
        expect(schemes(guessed) == ["digest": 2, "form": 0], "importing again corrects the kind: \(schemes(guessed))")
        // A profile without passwords yet gets no marker and no database.
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        CredentialImport.repairImportedLogins(profileDir: empty)
        let made = try fm.contentsOfDirectory(atPath: empty.path)
        expect(made.isEmpty, "nothing is made in a profile without passwords")
    }

    // promise: #2492
    /// Firefox's exported passwords name the sign-in box a password belongs to in httpRealm; Safari's have no such column.
    private static func passwordFilesNameSignInBoxes() {
        let logins = PasswordCSV.logins(in: """
            "url","username","password","httpRealm","formActionOrigin","guid"
            "https://router.example:8443","ada","secret","Admin area","","{1}"
            "https://example.com","ada","secret","","https://example.com","{2}"
            "https://short.example","ada","secret"
            """)
        expect(logins.map(\.signonRealm) == ["https://router.example:8443/Admin area", "https://example.com/", "https://short.example/"],
               "the realm Chromium looks a sign-in box's password up by: \(logins.map(\.signonRealm))")
        expect(logins.map(\.originURL) == ["https://router.example:8443/", "https://example.com/", "https://short.example/"], "the site stays the origin")
        expect(logins.map { SavedLoginScheme.forImport(source: $0.scheme, realm: $0.signonRealm) } == [1, 0, 0], "only the first is a sign-in box's")
    }

    private static func tableInserterMatchesSchemaAndFinalizesCleanly() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-table-inserter-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let dbURL = dir.appendingPathComponent("Test.sqlite")
        var db: OpaquePointer?
        expect(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, "create test db")
        let schema = """
            CREATE TABLE cookies (
                host_key TEXT NOT NULL,
                name TEXT NOT NULL,
                req_int INTEGER NOT NULL,
                req_blob BLOB NOT NULL,
                req_text TEXT NOT NULL,
                def_int INTEGER NOT NULL DEFAULT 42,
                UNIQUE(host_key, name)
            );
            """
        expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK, "create cookies table")

        // Unknown columns dropped, missing NOT NULL columns filled with 0 / Data() / "",
        // columns with DEFAULT keep their schema default, varying key sets reuse/cache cleanly.
        let inserter = CredentialImport.TableInserter(db: db, table: "cookies", orIgnore: true)
        expect(inserter.insert(["host_key": "a.test", "name": "c1", "unknown_future_col": "ignored"]), "insert row 1 with unknown col")
        expect(inserter.insert(["host_key": "b.test", "name": "c2", "req_int": Int64(7), "req_blob": Data([1, 2]), "req_text": "hi", "def_int": Int64(9)]),
               "insert row 2 with explicit values")
        // Duplicate with orIgnore: true is skipped without aborting the batch.
        expect(inserter.insert(["host_key": "a.test", "name": "c1", "req_int": Int64(99)]), "duplicate skipped with orIgnore")
        expect(inserter.insert(["host_key": "c.test", "name": "c3"]), "row after duplicate still inserted")
        inserter.finish()

        let rows = SQLite.rows(db, "SELECT host_key, name, req_int, req_blob, req_text, def_int FROM cookies ORDER BY host_key")
        expect(rows.count == 3, "three distinct rows inserted: \(rows.count)")
        expect((rows[0]["host_key"] as? String) == "a.test"
               && (rows[0]["req_int"] as? Int64) == 0
               && (rows[0]["req_blob"] as? Data) == Data()
               && (rows[0]["req_text"] as? String) == ""
               && (rows[0]["def_int"] as? Int64) == 42, "missing NOT NULL cols defaulted and DEFAULT preserved")
        expect((rows[1]["host_key"] as? String) == "b.test"
               && (rows[1]["req_int"] as? Int64) == 7
               && (rows[1]["req_blob"] as? Data) == Data([1, 2])
               && (rows[1]["req_text"] as? String) == "hi"
               && (rows[1]["def_int"] as? Int64) == 9, "explicit values preserved")
        expect((rows[2]["host_key"] as? String) == "c.test", "batch continued after ignored duplicate")

        // orIgnore: false fails on constraint violation and rolls back cleanly.
        expect(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK, "begin strict tx")
        do {
            let strict = CredentialImport.TableInserter(db: db, table: "cookies", orIgnore: false)
            let firstOK = strict.insert(["host_key": "d.test", "name": "c4"])
            let dupOK = strict.insert(["host_key": "a.test", "name": "c1"])
            strict.finish()
            expect(firstOK && !dupOK, "orIgnore: false rejects duplicate")
        }
        expect(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK, "rollback after constraint failure")
        let afterRollback = SQLite.rows(db, "SELECT host_key FROM cookies WHERE host_key = 'd.test'")
        expect(afterRollback.isEmpty, "rolled-back row is not persisted")

        // deinit also finalizes statements even without explicit finish().
        do {
            let scoped = CredentialImport.TableInserter(db: db, table: "cookies", orIgnore: true)
            expect(scoped.insert(["host_key": "e.test", "name": "c5"]), "scoped insert")
        }

        expect(sqlite3_close(db) == SQLITE_OK, "sqlite3_close returns SQLITE_OK (no leaked prepared statements)")
    }

    private static func repairImportedCookiesMarkerSkipsSubsequentScans() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-cookie-repair-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("Cookies")
        var db: OpaquePointer?
        expect(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, "create test Cookies db")
        let schema = """
            CREATE TABLE cookies (
                host_key TEXT NOT NULL, name TEXT NOT NULL, path TEXT NOT NULL,
                top_frame_site_key TEXT NOT NULL, source_scheme INTEGER NOT NULL,
                source_port INTEGER NOT NULL, has_cross_site_ancestor INTEGER NOT NULL
            );
            INSERT INTO cookies VALUES ('.example.test', 'sid', '/', '', 2, 443, 0);
            """
        expect(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK, "seed broken cookie row")
        sqlite3_close(db)

        CredentialImport.repairImportedCookies(profileDir: dir)
        let marker = dir.appendingPathComponent(CredentialImport.cookiesRepairedMarker)
        expect(fm.fileExists(atPath: marker.path), "marker written after repairing Cookies")

        var checkDB: OpaquePointer?
        expect(sqlite3_open_v2(dbURL.path, &checkDB, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, "reopen Cookies db")
        let remainingBroken = SQLite.rows(checkDB, "SELECT 1 FROM cookies WHERE has_cross_site_ancestor = 0").count
        expect(remainingBroken == 0, "broken cookie row was repaired")
        // Insert another broken row while marker is present: repairImportedCookies must skip scanning.
        expect(sqlite3_exec(checkDB, "INSERT INTO cookies VALUES ('.example.test', 'sid2', '/', '', 2, 443, 0);", nil, nil, nil) == SQLITE_OK, "seed second row")
        sqlite3_close(checkDB)

        CredentialImport.repairImportedCookies(profileDir: dir)
        var skipDB: OpaquePointer?
        expect(sqlite3_open_v2(dbURL.path, &skipDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, "reopen after marker skip")
        let untouched = SQLite.rows(skipDB, "SELECT 1 FROM cookies WHERE name = 'sid2' AND has_cross_site_ancestor = 0").count
        sqlite3_close(skipDB)
        expect(untouched == 1, "marker skips SQLite scan on subsequent launches")

        // A new cookie import takes the marker away, so repair runs again.
        CredentialImport.cookiesImported(profileDir: dir)
        expect(!fm.fileExists(atPath: marker.path), "a cookie import takes the marker away")
        CredentialImport.repairImportedCookies(profileDir: dir)
        var rerunDB: OpaquePointer?
        expect(sqlite3_open_v2(dbURL.path, &rerunDB, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, "reopen after marker removal")
        let repaired = SQLite.rows(rerunDB, "SELECT 1 FROM cookies WHERE has_cross_site_ancestor = 0").count
        sqlite3_close(rerunDB)
        expect(repaired == 0 && fm.fileExists(atPath: marker.path), "removing marker allows repair to run and recreate marker")

        // A table with nothing to repair is marked too, so the next launch doesn't scan it.
        let clean = fm.temporaryDirectory.appendingPathComponent("cra-cookie-clean-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: clean) }
        try fm.createDirectory(at: clean, withIntermediateDirectories: true)
        var cleanDB: OpaquePointer?
        expect(sqlite3_open_v2(clean.appendingPathComponent("Cookies").path, &cleanDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
               "create clean Cookies db")
        expect(sqlite3_exec(cleanDB, schema + "UPDATE cookies SET has_cross_site_ancestor = 1;", nil, nil, nil) == SQLITE_OK, "seed clean row")
        sqlite3_close(cleanDB)
        CredentialImport.repairImportedCookies(profileDir: clean)
        expect(fm.fileExists(atPath: clean.appendingPathComponent(CredentialImport.cookiesRepairedMarker).path),
               "marker written for a Cookies table with nothing to repair")
    }

    @MainActor
    private static func trimHistoryBatchesDownToTarget() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        for i in 0..<SidebarStore.historyCap {
            clock.advance(by: 1)
            store.recordVisit(url: "https://example.test/page/\(i)", title: "Page \(i)", profile: nil)
        }
        expect(store.history.count == SidebarStore.historyCap, "history reaches cap cleanly (\(store.history.count))")
        clock.advance(by: 1)
        store.recordVisit(url: "https://example.test/page/overflow", title: "Overflow", profile: nil)
        expect(store.history.count == SidebarStore.historyTrimTarget,
               "crossing cap trims in one batch to \(SidebarStore.historyTrimTarget) (\(store.history.count))")
        expect(store.history["https://example.test/page/0"] == nil, "oldest entries are evicted")
        expect(store.history["https://example.test/page/overflow"] != nil, "newest entry is retained")
        for i in 0..<100 {
            clock.advance(by: 1)
            store.recordVisit(url: "https://example.test/after/\(i)", title: "After \(i)", profile: nil)
        }
        expect(store.history.count == SidebarStore.historyTrimTarget + 100,
               "subsequent navigations do not re-trim until cap is exceeded again (\(store.history.count))")
    }

    @MainActor
    private static func tabCountAndHasTabsMatchStore() {
        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.orderedSpaces[0]
        let emptyFolder = store.createFolder(named: "Empty", in: space.pinnedContainerID)
        expect(store.tabCount(under: emptyFolder.id) == 0 && !store.hasTabs(under: emptyFolder.id),
               "empty folder reports 0 tabs and hasTabs false")

        let outer = store.createFolder(named: "Outer", in: space.pinnedContainerID)
        let inner = store.createFolder(named: "Inner", in: outer.id)
        let t1 = store.createTab(url: "https://example.com/1", title: "One", in: space.id, pinned: true, select: false)
        let t2 = store.createTab(url: "https://example.com/2", title: "Two", in: space.id, pinned: true, select: false)
        let t3 = store.createTab(url: "https://example.com/3", title: "Three", in: space.id, pinned: true, select: false)
        store.moveItem(t1.id, to: outer.id, index: 0)
        store.moveItem(t2.id, to: inner.id, index: 0)
        store.moveItem(t3.id, to: inner.id, index: 1)
        let split = store.createSplit(with: [t2.id, t3.id])
        expect(split != nil, "split created inside nested folder")

        for id in [emptyFolder.id, outer.id, inner.id, space.pinnedContainerID, space.todayContainerID] {
            let expected = store.tabs(under: id).count
            expect(store.tabCount(under: id) == expected, "tabCount(under:) matches tabs(under:).count (\(expected))")
            expect(store.hasTabs(under: id) == (expected > 0), "hasTabs(under:) matches !tabs(under:).isEmpty")
        }
    }

    private static func supersededSavesReleaseTheirSnapshots() {
        final class Snapshot: Codable {
            var version = 0
        }
        let store = JSONStore<Snapshot>("release-\(UUID().uuidString).json")
        defer { store.remove(); waitForPersistenceWrites() }

        weak var first: Snapshot?
        weak var last: Snapshot?
        do {
            let a = Snapshot(), b = Snapshot()
            first = a
            last = b
            b.version = 2
            store.save(a, delay: 60)
            store.save(delay: 60) { b }
        }
        expect(first == nil, "replacing a scheduled save releases the old snapshot immediately")
        store.flush()
        expect(last == nil, "flushing a lazy save releases its captured snapshot")
        expect(store.load(or: { Snapshot() }).version == 2, "the last snapshot still reaches disk")

        var owner: Snapshot? = Snapshot()
        store.save(delay: 60) { [weak owner] in owner }
        owner = nil
        store.flush()
        expect(store.load(or: { Snapshot() }).version == 2, "a discarded owner leaves the last good file alone")
    }

    /// `saveWithin`: changes that keep coming join the wait the first one started, and never put the write off.
    private static func savesWithinAWindowJoinTheFirst() {
        let store = JSONStore<[Int]>("within-\(UUID().uuidString).json")
        defer { store.remove(); waitForPersistenceWrites() }
        var value = 0, made = 0
        func change(_ window: TimeInterval) {
            value += 1
            store.saveWithin(window) { made += 1; return [value] }
        }
        change(0.2)
        let end = Date().addingTimeInterval(0.35)
        // A plain save would start its delay over at each of these and still be waiting.
        while Date() < end { change(0.2); RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        waitForPersistenceWrites()
        expect(made >= 1, "changes that keep coming don't put the write off")
        expect(made <= 3, "and share one write per window (\(made) for \(value) changes)")
        store.flush()
        expect(store.load(or: { [] }) == [value], "the last change reaches the disk")

        // What was due sooner keeps its time, with the newer value.
        store.save([-1], delay: 0.05)
        store.saveWithin(60) { [-2] }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        waitForPersistenceWrites()
        expect(store.load(or: { [] }) == [-2], "a save already due soon isn't put off to the window's end")
    }

    /// The same bytes again are no write: no new file, no .bak swap. A file changed by anyone else is written over.
    private static func unchangedSavesLeaveTheFileAlone() {
        let store = JSONStore<[String]>("same-\(UUID().uuidString).json")
        defer { store.remove(); waitForPersistenceWrites() }
        func inode() -> UInt64 { var s = stat(); return lstat(store.url.path, &s) == 0 ? s.st_ino : 0 }
        let bak = store.url.appendingPathExtension("bak")
        expect(store.saveNow(["a"]) && store.saveNow(["b"]), "two versions saved")
        let kept = inode(), before = try? Data(contentsOf: bak)
        expect(store.saveNow(["b"]), "an unchanged save says it is saved")
        expect(inode() == kept, "and leaves the file as it is")
        expect((try? Data(contentsOf: bak)) == before, "the .bak still holds the version before it")

        try? Data("[\"else\"]".utf8).write(to: store.url, options: .atomic)
        expect(store.saveNow(["b"]) && store.load(or: { [] }) == ["b"], "a file someone else changed is written again")
        try? FileManager.default.removeItem(at: store.url)
        expect(store.saveNow(["b"]) && store.load(or: { [] }) == ["b"], "so is one that is gone")
    }

    /// Each page visited rewrote history.json, 1.5 MB with its 5,000 pages, once browsing paused for 5 s. It is written
    /// once per window now, and quitting still writes everything.
    @MainActor
    private static func browsingWritesHistoryOncePerWindow() {
        expect(SidebarStore.historySaveWindow == 30 && SidebarStore.rankingSaveWindow == 10, "the windows")
        let store = AppComposition(clock: ManualScheduler()).store
        store.saveAll()
        for i in 0..<20 { store.recordVisit(url: "https://window.example/\(i)", title: "Page \(i)", profile: nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        waitForPersistenceWrites()
        func saved() -> Int {
            JSONStore<[HistoryEntry]>("history.json").load(or: { [] }).filter { $0.url.hasPrefix("https://window.example/") }.count
        }
        expect(saved() == 0, "visited pages wait for the window's end")
        store.saveAll()
        expect(saved() == 20, "quitting writes every page visited (\(saved()))")
    }

    private static let archiveNames = ["archive.json", "archive.json.bak", "archive.json.corrupt", "archive-recent.json", "archive-recent.json.bak"]

    @MainActor
    private static func withoutArchiveFiles(_ body: @MainActor () -> Void) {
        func clear() {
            waitForPersistenceWrites()
            for name in archiveNames { try? FileManager.default.removeItem(at: AppPaths.file(name)) }
        }
        clear()
        defer { clear() }
        body()
    }

    /// The names of the archive's files on disk, and what a launch now would find in them.
    @MainActor
    private static func savedArchive() -> (names: Set<String>, urls: [String]) {
        waitForPersistenceWrites()
        let names = Set(archiveNames.filter { FileManager.default.fileExists(atPath: AppPaths.file($0).path) && !$0.hasSuffix(".bak") })
        return (names, ArchiveFile().load().archive.compactMap(\.item.tab?.url))
    }

    /// Every tab closed rewrote the whole archive, megabytes once it holds thousands. The entries put in front go to
    /// archive-recent.json, and every launch sees both as one archive.
    @MainActor
    private static func closedTabsDoNotRewriteTheArchive() {
        withoutArchiveFiles {
            let store = AppComposition(clock: ManualScheduler()).store
            @MainActor func close(_ name: String, in store: SidebarStore) {
                store.archiveTab(store.createTab(url: "https://closed.example/\(name)", select: false).id, reason: .manual)
                store.flushSaves()
            }
            close("1", in: store)
            expect(savedArchive().names == ["archive.json"], "the first archive is written whole")
            let whole = try? Data(contentsOf: AppPaths.file("archive.json"))
            for name in ["2", "3"] { close(name, in: store) }
            let urls = ["3", "2", "1"].map { "https://closed.example/\($0)" }
            expect(savedArchive().names == ["archive.json", "archive-recent.json"], "a closed tab goes beside it (\(savedArchive().names))")
            expect((try? Data(contentsOf: AppPaths.file("archive.json"))) == whole, "archive.json isn't written again")
            expect(savedArchive().urls == urls, "each tab is there once, newest first (\(savedArchive().urls))")

            // Cra ended without quitting, and is launched again.
            let next = AppComposition(clock: ManualScheduler()).store
            expect(next.archive.compactMap(\.item.tab?.url) == urls, "a launch after a crash has them all")
            close("4", in: next)
            expect((try? Data(contentsOf: AppPaths.file("archive.json"))) == whole, "still not written again")
            expect(savedArchive().urls == ["https://closed.example/4"] + urls, "with the one closed since (\(savedArchive().urls))")
            next.saveAll()
            expect(savedArchive().names == ["archive.json"], "quitting folds the small file in")
            expect(savedArchive().urls == ["https://closed.example/4"] + urls, "with nothing lost or doubled (\(savedArchive().urls))")

            for n in 0...ArchiveRecent.foldsPast { next.archiveTab(next.createTab(url: "https://closed.example/many-\(n)", select: false).id, reason: .manual) }
            next.flushSaves()
            expect(savedArchive().names == ["archive.json"], "many at once are written whole")
            close("last", in: next)
            expect(savedArchive().names.contains("archive-recent.json") && savedArchive().urls.count == ArchiveRecent.foldsPast + 6
                   && Set(savedArchive().urls).count == savedArchive().urls.count, "and the count starts over (\(savedArchive().urls.count))")
        }
    }

    /// The archive loads behind the first window (#2408), from both of its files: with nothing closed meanwhile the next
    /// closed tab still goes beside archive.json, and one closed while it loads is kept with everything on disk.
    @MainActor
    private static func theArchiveLoadedBehindTheWindowKeepsBothFiles() {
        withoutArchiveFiles {
            @MainActor func close(_ name: String, in store: SidebarStore) {
                store.archiveTab(store.createTab(url: "https://behind.example/\(name)", select: false).id, reason: .manual)
            }
            func urls(_ names: [String]) -> [String] { names.map { "https://behind.example/\($0)" } }
            let store = AppComposition(clock: ManualScheduler()).store
            for name in ["1", "2"] { close(name, in: store); store.flushSaves() }
            expect(savedArchive().names == ["archive.json", "archive-recent.json"], "one tab in each file")
            let whole = try? Data(contentsOf: AppPaths.file("archive.json"))

            let quiet = SidebarStore(clock: ManualScheduler(), deferSecondaryLoad: true)
            quiet.waitForSecondaryLoad()
            expect(quiet.archive.compactMap(\.item.tab?.url) == urls(["2", "1"]), "both files are read")
            close("3", in: quiet)
            quiet.flushSaves()
            expect((try? Data(contentsOf: AppPaths.file("archive.json"))) == whole, "a tab closed after it doesn't rewrite the archive")
            expect(savedArchive().urls == urls(["3", "2", "1"]), "and is saved (\(savedArchive().urls))")

            let gate = DispatchSemaphore(value: 0)
            let busy = SidebarStore(clock: ManualScheduler(), deferSecondaryLoad: true, secondaryLoadBarrier: { gate.wait() })
            close("4", in: busy)
            expect(busy.archive.count == 1 && savedArchive().urls.count == 3, "closed while it loads, nothing on disk is touched")
            for _ in 0..<4 { gate.signal() }
            busy.flushSaves()
            expect(Set(savedArchive().urls) == Set(urls(["4", "3", "2", "1"])) && savedArchive().urls.count == 4,
                   "it is saved with everything that was there (\(savedArchive().urls))")
            close("5", in: busy)
            busy.flushSaves()
            let relaunched = SidebarStore(clock: ManualScheduler(), deferSecondaryLoad: true)
            relaunched.waitForSecondaryLoad()
            expect(Set(relaunched.archive.compactMap(\.item.tab?.url)) == Set(urls(["5", "4", "3", "2", "1"])) && relaunched.archive.count == 5,
                   "and the next launch has them all (\(relaunched.archive.compactMap(\.item.tab?.url)))")
        }
    }

    /// A restored, removed or cleared entry is gone from both files, also when Cra ends before the small one is deleted.
    @MainActor
    private static func whatLeavesTheArchiveStaysOut() {
        withoutArchiveFiles {
            let store = AppComposition(clock: ManualScheduler()).store
            @MainActor func close(_ name: String) {
                store.archiveTab(store.createTab(url: "https://leaves.example/\(name)", select: false).id, reason: .manual)
                store.flushSaves()
            }
            @MainActor func id(_ name: String) -> UUID? { store.archive.first { $0.item.tab?.url == "https://leaves.example/\(name)" }?.id }
            for name in ["1", "2", "3", "4"] { close(name) }
            let small = try? Data(contentsOf: AppPaths.file("archive-recent.json"))
            if let gone = id("4") { store.removeFromArchive(gone) }
            store.flushSaves()
            expect(savedArchive().names == ["archive.json"], "a removed entry writes the whole archive (\(savedArchive().names))")
            expect(savedArchive().urls == ["3", "2", "1"].map { "https://leaves.example/\($0)" }, "without it")
            try? small?.write(to: AppPaths.file("archive-recent.json"))
            expect(savedArchive().urls.count == 3, "a small file left behind belongs to another archive.json (\(savedArchive().urls))")

            close("5")
            if let back = id("3") { store.restoreArchived(back) }
            store.flushSaves()
            expect(savedArchive().urls == ["5", "2", "1"].map { "https://leaves.example/\($0)" }, "a restored tab leaves it (\(savedArchive().urls))")
            close("6")
            store.clearHistory(.allTime)
            let left = archiveNames.filter { !$0.hasSuffix(".bak") }
                .compactMap { try? String(contentsOf: AppPaths.file($0), encoding: .utf8) }.joined()
            expect(!left.contains("leaves.example") && savedArchive().urls.isEmpty, "cleared history leaves nothing in either file")
            expect(!FileManager.default.fileExists(atPath: AppPaths.file("archive-recent.json.bak").path), "nor in the small one's backup")
        }
    }

    @MainActor
    private static func aDamagedArchiveKeepsWhatWasClosedLast() {
        withoutArchiveFiles {
            let store = AppComposition(clock: ManualScheduler()).store
            for name in ["1", "2"] {
                store.archiveTab(store.createTab(url: "https://damaged.example/\(name)", select: false).id, reason: .manual)
                store.flushSaves()
            }
            waitForPersistenceWrites()
            try? Data("not an archive".utf8).write(to: AppPaths.file("archive.json"))
            expect(savedArchive().urls == ["https://damaged.example/2"], "what the small file holds is kept (\(savedArchive().urls))")
            expect(savedArchive().urls == ["https://damaged.example/2"], "at the launch after that too (\(savedArchive().urls))")
        }
    }

    @MainActor
    private static func archiveLoadReadsWholeFileOnce() {
        withoutArchiveFiles {
            let store = AppComposition(clock: ManualScheduler()).store
            for name in ["1", "2"] {
                store.archiveTab(store.createTab(url: "https://single-read.example/\(name)", select: false).id, reason: .manual)
                store.flushSaves()
            }
            waitForPersistenceWrites()
            let wholeURL = AppPaths.file("archive.json")
            let recentURL = AppPaths.file("archive-recent.json")
            let corruptURL = wholeURL.appendingPathExtension("corrupt")
            let originalWhole = try! Data(contentsOf: wholeURL)
            let originalRecent = try! Data(contentsOf: recentURL)

            // Overwriting archive.json right after the first read exposes any second disk read.
            var reads = 0
            let single = ArchiveFile().load { url in
                reads += 1
                let data = try Data(contentsOf: url)
                try Data("[]".utf8).write(to: url, options: .atomic)
                return data
            }
            expect(reads == 1, "ArchiveFile.load reads archive.json once (\(reads))")
            expect(single.archive.compactMap(\.item.tab?.url) == ["https://single-read.example/2", "https://single-read.example/1"],
                   "both checksum and decode use the single read (\(single.archive.compactMap(\.item.tab?.url)))")
            expect(single.recentCount == 1, "matching archive-recent.json joins on that checksum (\(single.recentCount))")

            // Restore archive.json and verify incremental + unchanged whole saves after load.
            try! originalWhole.write(to: wholeURL, options: .atomic)
            try! originalRecent.write(to: recentURL, options: .atomic)
            let file = ArchiveFile()
            reads = 0
            let loaded = file.load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && loaded.recentCount == 1, "restored load reads once with matching recent")
            func inode(_ url: URL) -> UInt64 { var s = stat(); return lstat(url.path, &s) == 0 ? s.st_ino : 0 }
            let wholeInode = inode(wholeURL)
            file.save(delay: 60) { (loaded.archive, 1) }
            file.flush()
            expect(inode(wholeURL) == wholeInode, "incremental save after load keeps archive.json untouched")

            file.saveNow([])
            let savedInode = inode(wholeURL)
            Perf.attach(nil)
            var savedFiles: [String] = []
            Perf.attach { fact in
                if case .count(.fileSaved, let key, _, _) = fact { savedFiles.append(key) }
            }
            defer { Perf.attach(nil) }
            file.saveNow([])
            expect(inode(wholeURL) == savedInode && savedFiles.isEmpty,
                   "unchanged saveNow skips rewriting archive.json (\(savedFiles))")

            // Mismatched archive-recent.json base checksum is ignored.
            try! originalWhole.write(to: wholeURL, options: .atomic)
            try! originalRecent.write(to: recentURL, options: .atomic)
            reads = 0
            let matching = ArchiveFile().load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && matching.recentCount == 1 && matching.archive.count == 2,
                   "restored archive.json and recent.json match cleanly")

            file.saveNow(loaded.archive)
            try! originalRecent.write(to: recentURL, options: .atomic)
            reads = 0
            let mismatched = ArchiveFile().load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && mismatched.recentCount == 0 && mismatched.archive.count == 2,
                   "mismatched recent base checksum is ignored (\(mismatched.recentCount), \(mismatched.archive.count))")

            // Missing archive.json returns empty without quarantining.
            try? FileManager.default.removeItem(at: wholeURL)
            try? FileManager.default.removeItem(at: corruptURL)
            reads = 0
            let missing = ArchiveFile().load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && missing.archive.isEmpty && missing.recentCount == 0,
                   "missing archive.json returns empty (\(missing.archive.count), \(missing.recentCount))")
            expect(!FileManager.default.fileExists(atPath: corruptURL.path), "missing file does not create .corrupt")

            // Empty archive.json quarantines to .corrupt and rescues archive-recent.json.
            try! Data().write(to: wholeURL, options: .atomic)
            reads = 0
            let empty = ArchiveFile().load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && empty.archive.compactMap(\.item.tab?.url) == ["https://single-read.example/2"] && empty.recentCount == 0,
                   "empty archive.json rescues recent entries (\(empty.archive.compactMap(\.item.tab?.url)))")
            expect(FileManager.default.fileExists(atPath: corruptURL.path) && (try? Data(contentsOf: corruptURL)) == Data(),
                   "empty archive.json is set aside as .corrupt")

            // Corrupt archive.json when .corrupt already exists still rescues recent entries.
            try! Data("corrupt again".utf8).write(to: wholeURL, options: .atomic)
            try! originalRecent.write(to: recentURL, options: .atomic)
            reads = 0
            let repeatCorrupt = ArchiveFile().load { url in
                reads += 1
                return try Data(contentsOf: url)
            }
            expect(reads == 1 && repeatCorrupt.archive.compactMap(\.item.tab?.url) == ["https://single-read.example/2"] && repeatCorrupt.recentCount == 0,
                   "corrupt archive.json still rescues recent even when .corrupt already exists")
        }
    }

    /// A tab browsed on and then a tab switch wrote and uploaded the whole bundle 3 s later, about once a minute in use.
    /// Pages settle first; anything the user did still goes up after 3 s (#598), the pages with it. The check after 3 s
    /// compares values: the sidebar is encoded only for a write.
    @MainActor
    private static func syncLetsBrowsingSettle() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-settle-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualScheduler()
        let a = SidebarStore(clock: clock)
        let first = a.createTab(url: "https://example.com/one").id
        let second = a.createTab(url: "https://example.com/two").id
        let sync = SettingsSyncService(store: a, clock: clock, device: "Studio", deviceID: "studio")
        expect(sync.enable(folder: folder) == .synced, "sync is on, with this Mac's bundle written")
        sync.appBecame(active: false)  // the 30-second look out of the way
        let writes = sync.bundleWrites, encodes = sync.localEncodes

        clock.advance(by: 5)
        a.selectTab(first)
        a.selectTab(second)
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(sync.localEncodes == encodes, "a tab switch encodes nothing (\(sync.localEncodes - encodes))")

        a.updateTab(second, url: "https://example.com/two/next", title: "Next")
        a.selectTab(first)
        clock.advance(by: SettingsSync.writeSoonDelay + 1)
        expect(sync.bundleWrites == writes, "a page browsed on doesn't write the bundle at the next tab switch")
        expect(sync.localEncodes == encodes, "nor encodes it (\(sync.localEncodes - encodes))")
        a.updateTab(second, url: "https://example.com/two/last", title: "Last")
        clock.advance(by: SettingsSync.pagesSettleDelay)
        expect(sync.bundleWrites == writes + 1, "it goes up once the pages have settled, in one write (\(sync.bundleWrites - writes))")
        expect(sync.localEncodes == encodes + 1, "encoded once, for the write (\(sync.localEncodes - encodes))")
        let sidebar = folder.appendingPathComponent(SettingsSync.folderName).appendingPathComponent(SettingsSync.sidebarName)
        expect(String(decoding: (try? Data(contentsOf: sidebar)) ?? Data(), as: UTF8.self).contains("two\\/last"), "with the last page in it")

        a.updateTab(second, url: "https://example.com/two/more", title: "More")
        a.rename(first, to: "Named here")
        clock.advance(by: SettingsSync.writeSoonDelay)
        expect(sync.bundleWrites == writes + 2, "what the user did goes up after 3 s, the pages with it")
        sync.disable()
    }

    private static func lazyJSONStoreEvaluatesOnlyWhenTimerFires() {
        let name = "lazy-test-\(UUID().uuidString).json"
        let store = JSONStore<[String]>(name)
        defer { store.remove(); waitForPersistenceWrites() }
        var evaluations = 0
        store.save(delay: 0.25) {
            evaluations += 1
            return ["first"]
        }
        store.save(delay: 0.25) {
            evaluations += 1
            return ["second"]
        }
        store.save(delay: 0.05) {
            evaluations += 1
            return ["third"]
        }
        expect(evaluations == 0, "cancelled and pending lazy saves do not evaluate eagerly (\(evaluations))")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        waitForPersistenceWrites()
        expect(evaluations == 1, "only the final timer fire evaluates the snapshot closure (\(evaluations))")
        expect(store.load(or: { [] }) == ["third"], "the final lazy snapshot is written to disk")

        // A pending lazy save cancelled by saveNow never evaluates its closure.
        store.save(delay: 1.0) {
            evaluations += 1
            return ["cancelled"]
        }
        store.saveNow(["immediate"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        expect(evaluations == 1, "saveNow cancels the pending lazy closure without evaluating it (\(evaluations))")
        expect(store.load(or: { [] }) == ["immediate"], "saveNow writes the immediate value")

        // flush() evaluates a pending lazy closure once and writes synchronously.
        store.save(delay: 5.0) {
            evaluations += 1
            return ["flushed"]
        }
        expect(evaluations == 1, "not yet evaluated before flush")
        store.flush()
        expect(evaluations == 2, "flush evaluates the pending lazy closure once (\(evaluations))")
        expect(store.load(or: { [] }) == ["flushed"], "flush writes the snapshot synchronously")
    }

    @MainActor
    private static func saveAllWritesAllSixStoresUnconditionally() {
        let initial = AppComposition(clock: ManualScheduler()).store
        initial.saveAll()
        Perf.attach(nil) // drain early buffer from prior tests in this shard
        var savedFiles: [String] = []
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact { savedFiles.append(key) }
        }
        defer { Perf.attach(nil) }

        let reloaded = AppComposition(clock: ManualScheduler()).store
        reloaded.saveAll()
        let expected: Set<String> = [
            "sidebar.json", "archive.json", "windows.json",
            "settings.json", "history.json", "commandbar.json",
        ]
        expect(Set(savedFiles) == expected, "saveAll writes all six stores unconditionally at quit (\(savedFiles))")
    }

    private static func jsonStoreCompactOutputAndReplaceEISDIR() {
        let fm = FileManager.default
        let name = "compact-test-\(UUID().uuidString).json"
        let store = JSONStore<[String: Int]>(name, prettyPrinted: false)
        defer { store.remove(); waitForPersistenceWrites() }
        expect(store.saveNow(["a": 1, "b": 2]), "compact save succeeds")
        let firstData = try! Data(contentsOf: store.url)
        let firstText = String(decoding: firstData, as: UTF8.self)
        expect(!firstText.contains("\n"), "compact JSON omits newlines (\(firstText))")

        expect(store.saveNow(["a": 10, "b": 20]), "second compact save succeeds")
        let bakURL = store.url.appendingPathExtension("bak")
        expect(try! Data(contentsOf: bakURL) == firstData, "previous version is kept in .bak")

        let dirURL = fm.temporaryDirectory.appendingPathComponent("cra-eisdir-\(UUID().uuidString)", isDirectory: true)
        let dirBak = dirURL.appendingPathExtension("bak")
        defer {
            try? fm.removeItem(at: dirURL)
            try? fm.removeItem(at: dirBak)
        }
        try! fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        var threwEISDIR = false
        do {
            try JSONStore<[String: Int]>.replace(dirURL, with: Data("{}".utf8))
        } catch let error as POSIXError where error.code == .EISDIR {
            threwEISDIR = true
        } catch {
            expect(false, "replace on directory threw unexpected error: \(error)")
        }
        expect(threwEISDIR, "replace throws POSIXError.EISDIR when target is a directory")
        var isDir: ObjCBool = false
        expect(fm.fileExists(atPath: dirURL.path, isDirectory: &isDir) && isDir.boolValue, "directory target stays intact")
        expect(!fm.fileExists(atPath: dirBak.path), "directory target is not moved to .bak")
    }

    @MainActor
    private static func incognitoTabUpdatesAndSwitchesSkipSaves() {
        let store = AppComposition(clock: ManualScheduler()).store
        let incognito = store.addIncognitoWindow(frame: nil)
        let sid = incognito.focusedSpaceID!
        let tab1 = store.createTab(url: "https://example.com/one", window: incognito.id)
        let tab2 = store.createTab(url: "https://example.com/two", window: incognito.id)
        store.flushSaves()
        waitForPersistenceWrites()

        Perf.attach(nil)
        var savedFiles: [String] = []
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact { savedFiles.append(key) }
        }
        defer { Perf.attach(nil) }

        store.updateTab(tab1.id, url: "https://example.com/one-next", title: "Private One")
        store.setFaviconKey(tab1.id, "private.example")
        store.selectTab(tab2.id, in: sid, window: incognito.id)
        store.savePrefsIfChanged()
        store.flushSaves()
        waitForPersistenceWrites()
        expect(savedFiles.isEmpty, "incognito tab updates and switches skip disk writes (\(savedFiles))")
    }

    private static func jsonStoreReplaceStoppedAfterBackupKeepsOldFile() {
        let fm = FileManager.default
        let name = "replace-backup-test-\(UUID().uuidString).json"
        let store = JSONStore<[String: String]>(name, prettyPrinted: false)
        let bakURL = store.url.appendingPathExtension("bak")
        defer { store.remove(); waitForPersistenceWrites() }

        let oldDoc = ["version": "old"]
        expect(store.saveNow(oldDoc), "initial save succeeds")
        let oldData = try! Data(contentsOf: store.url)

        let dir = store.url.deletingLastPathComponent()
        var sawOldFileAtTarget = false
        var sawOldFileAtBak = false
        var threw = false
        do {
            try JSONStore<[String: String]>.replace(store.url, with: Data("{\"version\":\"new\"}".utf8)) {
                sawOldFileAtTarget = (try? Data(contentsOf: store.url)) == oldData
                sawOldFileAtBak = (try? Data(contentsOf: bakURL)) == oldData
                throw POSIXError(.ECANCELED)
            }
        } catch let error as POSIXError where error.code == .ECANCELED {
            threw = true
        } catch {
            expect(false, "replace threw unexpected error: \(error)")
        }

        expect(threw, "afterBackup error aborts replace before final rename")
        expect(sawOldFileAtTarget, "url still holds the complete old document after .bak is written")
        expect(sawOldFileAtBak, ".bak holds the complete old document before final rename")
        expect(store.load(or: { [:] }) == oldDoc, "load still returns old document after aborted replace")
        expect((try? Data(contentsOf: bakURL)) == oldData, ".bak keeps old document after aborted replace")
        let leftovers = (try? fm.contentsOfDirectory(atPath: dir.path))?.filter {
            $0.hasPrefix(".\(name).tmp-") || $0.hasPrefix(".\(name).bak.tmp-")
        } ?? []
        expect(leftovers.isEmpty, "temp files are cleaned up after aborted replace (\(leftovers))")
    }

    private static func jsonStoreShortBurstCollapsesAndLongDelayKeepsEarlierDeadline() {
        let name = "burst-deadline-\(UUID().uuidString).json"
        let store = JSONStore<[Int]>(name)
        defer { store.remove(); waitForPersistenceWrites() }

        Perf.attach(nil)
        var writes = 0
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact, key == name { writes += 1 }
        }
        defer { Perf.attach(nil) }

        // Waits for the writes instead of a fixed time: GitHub's Macs can stand still for a few tenths of a second.
        func spin(untilWrites count: Int) {
            let end = Date().addingTimeInterval(8)
            while writes < count, Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                waitForPersistenceWrites()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            waitForPersistenceWrites()
        }

        // A burst of short saves, longer than the delay, restarts the delay each time and collapses into a single disk write.
        for i in 1...12 {
            store.save([i], delay: 1)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        spin(untilWrites: 1)
        expect(writes == 1 && store.load(or: { [] }) == [12],
               "a burst of short saves collapses into one write (\(writes) writes, \(store.load(or: { [] })))")

        // A longer delay requested while a short save is waiting keeps the earlier short deadline.
        store.save([10], delay: 0.5)
        store.save([11], delay: 60)
        spin(untilWrites: 2)
        expect(writes == 2 && store.load(or: { [] }) == [11],
               "a longer delay keeps the earlier short deadline with the newer value (\(writes) writes)")

        // Eager saveWithin keeps its window deadline and never pushes a waiting long save forward.
        let beforeWindow = writes
        store.saveWithin(0.2, [20])
        let end = Date().addingTimeInterval(0.32)
        var n = 20
        while Date() < end {
            n += 1
            store.saveWithin(0.2, [n])
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        waitForPersistenceWrites()
        expect(writes > beforeWindow && writes <= beforeWindow + 2,
               "eager saveWithin fires within its window without deferring forever (\(writes - beforeWindow) writes)")

        // flushAsync persists waiting eager and lazy saves off the caller's thread.
        store.save([99], delay: 60)
        store.flushAsync()
        waitForPersistenceWrites()
        expect(store.load(or: { [] }) == [99], "flushAsync persists a waiting eager save")

        store.save(delay: 60) { [100] }
        store.flushAsync()
        waitForPersistenceWrites()
        expect(store.load(or: { [] }) == [100], "flushAsync persists a waiting lazy save")
    }

    @MainActor
    private static func launchWithUnchangedSettingsAndWindowsSkipsWrites() {
        let initial = AppComposition(clock: ManualScheduler()).store
        initial.saveAll()
        waitForPersistenceWrites()

        Perf.attach(nil)
        var savedFiles: [String] = []
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact { savedFiles.append(key) }
        }
        defer { Perf.attach(nil) }

        let reloaded = AppComposition(clock: ManualScheduler()).store
        reloaded.flushSaves()
        waitForPersistenceWrites()
        expect(!savedFiles.contains("settings.json") && !savedFiles.contains("windows.json"),
               "unchanged settings.json and windows.json are not rewritten on launch (\(savedFiles))")
    }

    @MainActor
    private static func selectTabDelaysSidebarAndCommandBarButKeepsWindowsShort() {
        let clock = ManualScheduler()
        let store = AppComposition(clock: clock).store
        let space = store.orderedSpaces[0].id
        let t1 = store.createTab(url: "https://alpha.example/one", in: space, select: false)
        let t2 = store.createTab(url: "https://beta.example/two", in: space, select: true)
        store.saveAll()
        waitForPersistenceWrites()

        Perf.attach(nil)
        var savedFiles: [String] = []
        Perf.attach { fact in
            if case .count(.fileSaved, let key, _, _) = fact { savedFiles.append(key) }
        }
        defer { Perf.attach(nil) }

        clock.advance(by: 5)
        store.selectTab(t1.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        waitForPersistenceWrites()
        expect(savedFiles.contains("windows.json"), "windows.json keeps the short 0.4 s debounce (\(savedFiles))")
        expect(!savedFiles.contains("sidebar.json") && !savedFiles.contains("commandbar.json"),
               "selectTab delays sidebar.json and commandbar.json metadata writes (\(savedFiles))")

        // Also exercise ArchiveFile.flushAsync via flushSavesAsync.
        store.archiveTab(t2.id, reason: .manual)
        store.flushSavesAsync()
        waitForPersistenceWrites()
        expect(savedFiles.contains("sidebar.json") && savedFiles.contains("commandbar.json"),
               "flushSavesAsync writes delayed sidebar.json and commandbar.json (\(savedFiles))")
        let reloaded = AppComposition(clock: ManualScheduler()).store
        expect(reloaded.selectedTabID(window: nil) == t1.id, "reloaded store preserves active tab selection")
    }

    /// History and the archive are read behind the first window: until then their sites' icons look unused, and a
    /// clean-up would take them (PR #2410).
    @MainActor
    private static func iconsInUseWaitForHistoryAndTheArchive() {
        let clock = ManualScheduler()
        let seed = SidebarStore(clock: clock)
        let tab = seed.createTab(url: "https://icon-archived.example/a", title: "Archived", in: seed.focusedSpaceID, select: false)
        seed.archiveTab(tab.id, reason: .manual)
        seed.recordVisit(url: "https://icon-visited.example/b", title: "Visited", profile: nil)
        seed.saveAll()
        waitForPersistenceWrites()

        let gate = DispatchSemaphore(value: 0)
        let store = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { gate.wait() })
        expect(store.faviconReferences() == nil, "no list of icons in use while history and the archive load")
        for _ in 0..<4 { gate.signal() }
        store.waitForSecondaryLoad()
        let keys = store.faviconReferences().map(SidebarStore.faviconKeys) ?? []
        expect(keys.contains("icon-archived.example") && keys.contains("icon-visited.example"), "then with theirs in it")
    }

    @MainActor
    private static func referencedFaviconKeysIncludesHistoryAndPinnedSavedURLOnPrune() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-store-prune-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let store = AppComposition(clock: ManualScheduler()).store
        let space = store.orderedSpaces[0]
        let pinned = store.createTab(url: "https://pinned-home.example/app", title: "Home", in: space.id, pinned: true, select: false)
        store.updateTab(pinned.id, url: "https://navigated-away.example/article", title: "Away")
        let open = store.createTab(url: "https://open-tab.example/page", title: "Open", in: space.id, select: false)
        let folder = store.createFolder(named: "Docs", in: space.pinnedContainerID)
        store.setGroupIcon("custom-folder-icon", for: folder.id)
        let toArchive = store.createTab(url: "https://archived-site.example/doc", title: "Archived", in: space.id, select: false)
        store.archiveTab(toArchive.id, reason: .manual)
        store.recordVisit(url: "https://docs.daily.example/spreadsheets/d/1", title: "Sheet", profile: nil)
        store.recordVisit(url: "https://portal.daily.example:8443/app/home", title: "Portal", profile: nil)
        _ = open

        guard let refs = store.faviconReferences() else { return expect(false, "nothing is left to load") }
        let keys = SidebarStore.faviconKeys(refs)
        expect(keys.contains("pinned-home.example/app") && keys.contains("pinned-home.example"),
               "pinned tab navigated away still protects its savedURL favicon keys")
        expect(keys.contains("navigated-away.example"), "pinned tab current URL key is included")
        expect(keys.contains("open-tab.example") && keys.contains("archived-site.example") && keys.contains("custom-folder-icon"),
               "open, archived, and custom folder icon keys are included")
        expect(keys.contains("docs.daily.example/spreadsheets") && keys.contains("docs.daily.example")
               && keys.contains("portal.daily.example:8443") && keys.contains("portal.daily.example"),
               "history section, port, and host keys are included")

        let now = Date()
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in NSColor.systemBlue.setFill(); r.fill(); return true }
        let pngData = ZenImporter.faviconPNG(img) ?? Data()
        func writeAged(_ key: String) -> URL {
            let url = dir.appendingPathComponent(FaviconCache.fileName(key))
            try? pngData.write(to: url)
            try? fm.setAttributes([.modificationDate: now.addingTimeInterval(-90 * 24 * 3600)], ofItemAtPath: url.path)
            return url
        }

        let pinnedSavedSection = writeAged("pinned-home.example/app")
        let pinnedSavedHost = writeAged("pinned-home.example")
        let historySection = writeAged("docs.daily.example/spreadsheets")
        let historyHost = writeAged("docs.daily.example")
        let orphan = writeAged("never-referenced.example")

        FaviconCache.pruneDisk(keepingKeys: keys, maxUnreferenced: 0, maxAge: 30 * 24 * 3600, now: now, folder: dir)
        FaviconCache.waitForWrites()

        expect(fm.fileExists(atPath: pinnedSavedSection.path) && fm.fileExists(atPath: pinnedSavedHost.path),
               "pinned tab navigated away keeps its savedURL favicon on disk after prune")
        expect(fm.fileExists(atPath: historySection.path) && fm.fileExists(atPath: historyHost.path),
               "history favicons survive disk prune")
        expect(!fm.fileExists(atPath: orphan.path), "unreferenced old favicon is pruned")
    }

    @MainActor
    private static func deferredSecondaryLoadMergesPreHydrationMutations() {
        let clock = ManualScheduler()
        let seed = SidebarStore(clock: clock)
        let space = seed.focusedSpaceID
        let t1 = seed.createTab(url: "https://archived.example/one", title: "Archived One", in: space, select: false)
        let t2 = seed.createTab(url: "https://archived.example/two", title: "Archived Two", in: space, select: false)
        let liveTab = seed.createTab(url: "https://live.example/tab", title: "Live Tab", in: space, select: true)
        seed.archiveTab(t1.id, reason: .manual)
        clock.advance(by: 5)
        seed.archiveTab(t2.id, reason: .manual)
        seed.recordVisit(url: "https://old.example/1", title: "Old One", profile: nil)
        seed.recordVisit(url: "https://old.example/1", title: "Old One", profile: nil)
        seed.recordVisit(url: "https://old.example/2", title: "Old Two", profile: nil)
        seed.recordQuerySelection(query: "old", url: "https://old.example/1")
        seed.recordCommandUse("newTab")
        seed.recordCommandUse("newTab")
        seed.recordCommandUse("newTab")
        expect(seed.saveQuickAction(alias: "docs", url: "https://docs.example") == nil, "quick action seeds cleanly")
        seed.saveAll()
        waitForPersistenceWrites()

        let gate = DispatchSemaphore(value: 0)
        clock.advance(by: 10)
        let reloaded = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { gate.wait() })
        expect(!reloaded.isSecondaryLoaded, "deferred store returns before secondary files finish decoding")
        expect(reloaded.item(liveTab.id) != nil, "sidebar.json is already loaded synchronously")
        expect(reloaded.archive.isEmpty && reloaded.history.isEmpty, "secondary stores start empty before hydration")

        var waiterFired = false
        reloaded.whenSecondaryLoaded { waiterFired = true }
        expect(!waiterFired, "whenSecondaryLoaded waits until hydration completes")

        // Mutate archive, history and ranking before disk hydration finishes.
        reloaded.archiveTab(liveTab.id, reason: .manual)
        reloaded.removeFromArchive(t2.id)
        reloaded.recordVisit(url: "https://old.example/1", title: "Old One Updated", profile: nil)
        reloaded.recordVisit(url: "https://fresh.example/new", title: "Fresh", profile: nil)
        reloaded.deleteHistoryPage("https://old.example/2", profile: nil)
        reloaded.recordQuerySelection(query: "new", url: "https://fresh.example/new")
        reloaded.recordCommandUse("newTab")

        for _ in 0..<4 { gate.signal() }
        reloaded.waitForSecondaryLoad()

        expect(reloaded.isSecondaryLoaded && waiterFired, "hydration finishes and notifies waiters")
        let archiveIDs = Set(reloaded.archive.map(\.id))
        expect(archiveIDs == [liveTab.id, t1.id], "pre-hydration archive add and remove merge with disk (\(archiveIDs))")
        expect(reloaded.history["https://old.example/1"]?.visitCount == 3, "existing history visit counts merge")
        expect(reloaded.history["https://old.example/1"]?.title == "Old One Updated", "newer pre-hydration title wins")
        expect(reloaded.history["https://fresh.example/new"]?.visitCount == 1, "new pre-hydration visit survives hydration")
        expect(reloaded.history["https://old.example/2"] == nil, "pre-hydration history deletion removes disk entry")
        expect(reloaded.ranking.queriesToSelected["old"] == "https://old.example/1", "disk query ranking survives")
        expect(reloaded.ranking.queriesToSelected["new"] == "https://fresh.example/new", "pre-hydration query ranking survives")
        expect(reloaded.ranking.commandUsage["newTab"] == 4, "command usage counts merge cleanly")
        expect(reloaded.quickActions.url(for: "docs") == "https://docs.example", "quick actions hydrate cleanly")

        reloaded.flushSaves()
        waitForPersistenceWrites()
        let verified = SidebarStore(clock: clock)
        expect(Set(verified.archive.map(\.id)) == [liveTab.id, t1.id], "merged archive persists without truncating disk")
        expect(verified.history["https://old.example/1"]?.visitCount == 3, "merged history persists cleanly")
        expect(verified.history["https://old.example/2"] == nil, "deleted history stays deleted on disk")
        expect(verified.ranking.commandUsage["newTab"] == 4, "merged ranking persists cleanly")
    }

    @MainActor
    private static func deferredSecondaryLoadPreservesPreHydrationClearsAndMutations() {
        let clock = ManualScheduler()
        func seedDisk() -> (t1: UUID, t2: UUID) {
            let seed = SidebarStore(clock: clock)
            let space = seed.focusedSpaceID
            let t1 = seed.createTab(url: "https://clear.example/1", title: "Clear One", in: space, select: false)
            let t2 = seed.createTab(url: "https://clear.example/2", title: "Clear Two", in: space, select: false)
            seed.archiveTab(t1.id, reason: .manual)
            clock.advance(by: 5)
            seed.archiveTab(t2.id, reason: .manual)
            seed.recordVisit(url: "https://clear-hist.example/1", title: "Hist One", profile: nil)
            seed.recordVisit(url: "https://clear-hist.example/2", title: "Hist Two", profile: nil)
            seed.recordQuerySelection(query: "clr", url: "https://clear-hist.example/1")
            seed.recordCommandUse("closeTab")
            seed.removeQuickAction("gh")
            expect(seed.saveQuickAction(alias: "gh", url: "https://github.com") == nil, "quick action seeded")
            seed.saveAll()
            waitForPersistenceWrites()
            return (t1.id, t2.id)
        }

        // 1. clearArchive before deferred hydration finishes stays cleared after hydration completes.
        _ = seedDisk()
        let clearArchiveGate = DispatchSemaphore(value: 0)
        let storeA = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { clearArchiveGate.wait() })
        expect(!storeA.isSecondaryLoaded, "storeA starts unhydrated")
        storeA.clearArchive()
        for _ in 0..<4 { clearArchiveGate.signal() }
        storeA.waitForSecondaryLoad()
        expect(storeA.archive.isEmpty, "clearArchive before hydration stays cleared after hydration")
        storeA.flushSaves()
        waitForPersistenceWrites()
        let reloadA = SidebarStore(clock: clock)
        expect(reloadA.archive.isEmpty, "clearArchive before hydration persists empty archive")

        // 2. clearHistory(.allTime) before deferred hydration finishes clears archive, history and ranking.
        _ = seedDisk()
        let clearHistoryGate = DispatchSemaphore(value: 0)
        let storeB = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { clearHistoryGate.wait() })
        storeB.clearHistory(.allTime)
        for _ in 0..<4 { clearHistoryGate.signal() }
        storeB.waitForSecondaryLoad()
        expect(storeB.archive.isEmpty, "clearHistory before hydration clears archive")
        expect(storeB.history.isEmpty, "clearHistory before hydration clears history")
        expect(storeB.ranking.queriesToSelected.isEmpty, "clearHistory before hydration clears query ranking")
        let reloadB = SidebarStore(clock: clock)
        expect(reloadB.archive.isEmpty && reloadB.history.isEmpty && reloadB.ranking.queriesToSelected.isEmpty,
               "clearHistory before hydration persists cleared files")

        // 3. Pre-hydration adoptHistory, takeSyncedArchive, reopenLastArchived, quickActions and saveAll.
        _ = seedDisk()
        let syncGate = DispatchSemaphore(value: 0)
        let storeC = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { syncGate.wait() })
        let syncedItem = ArchivedItem(archivedAt: clock.now, reason: .manual, sourceSpaceID: storeC.focusedSpaceID,
                                      wasPinned: false, item: SidebarItem.tab("https://synced.example/", title: "Synced", parent: nil))
        storeC.takeSyncedArchive([syncedItem])
        for _ in 0..<4 { syncGate.signal() }
        storeC.adoptHistory([HistoryEntry(url: "https://adopted.example/", title: "Adopted", lastVisit: clock.now, visitCount: 2)])
        storeC.waitForSecondaryLoad()
        expect(storeC.archive.map(\.id) == [syncedItem.id], "pre-hydration takeSyncedArchive wins over disk archive")
        expect(storeC.history["https://adopted.example/"]?.visitCount == 2, "pre-hydration adoptHistory survives hydration")
        expect(storeC.history["https://clear-hist.example/1"] != nil, "disk history merges alongside adopted history")

        let seeded2 = seedDisk()
        let opsGate = DispatchSemaphore(value: 0)
        let storeD = SidebarStore(clock: clock, deferSecondaryLoad: true, secondaryLoadBarrier: { opsGate.wait() })
        for _ in 0..<4 { opsGate.signal() }
        let reopened = storeD.reopenLastArchived()
        expect(reopened?.id == seeded2.t2, "reopenLastArchived waits for hydration and restores latest archived tab")
        expect(storeD.saveQuickAction(alias: "docs2", url: "https://docs2.example") == nil, "saveQuickAction works after hydration")
        storeD.removeQuickAction("docs2")
        expect(storeD.quickActions.url(for: "docs2") == nil, "removeQuickAction removes entry")
        expect(storeD.quickActions.url(for: "gh") == "https://github.com", "disk quick action survives")
    }

    @MainActor
    private static func safeStoragePrepareDefersKeychainLookup() {
        let fm = FileManager.default
        let cacheDir = AppPaths.chromiumCache
        let marker = cacheDir.appendingPathComponent(SafeStorage.service)
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? fm.removeItem(at: marker)
        defer {
            try? fm.removeItem(at: marker)
            SafeStorage.prepare(profileIsFree: false)
        }

        // Without marker: uses mock keychain and provides mock key.
        SafeStorage.prepare(profileIsFree: false)
        expect(!SafeStorage.usesKeychain, "without marker, SafeStorage uses mock keychain")
        expect(SafeStorage.key == ChromiumCrypto.key(fromSecret: "mock_password"), "mock keychain returns mock key")

        // With marker: sets usesKeychain without reading Keychain during prepare.
        expect(fm.createFile(atPath: marker.path, contents: Data()), "marker file created")
        SafeStorage.prepare(profileIsFree: false)
        expect(SafeStorage.usesKeychain, "with marker, SafeStorage marks usesKeychain synchronously")
    }

    @MainActor
    private static func launchAutoArchiveTabsKeptForPageHistoryPrune() {
        let clock = ManualScheduler()
        let seed = SidebarStore(clock: clock)
        let tabs = (0..<(PageHistory.reopenable + 5)).map {
            seed.createTab(url: "https://launch-prune.example/\($0)", title: "Tab \($0)", in: seed.focusedSpaceID, select: false).id
        }
        seed.saveAll()
        waitForPersistenceWrites()

        clock.advance(by: 13 * 3600)
        let store = SidebarStore(clock: clock, deferSecondaryLoad: true)
        let archived = store.runAutoArchive()
        store.waitForSecondaryLoad()
        expect(archived == tabs.count && Set(store.allTabs().map(\.id)).isDisjoint(with: tabs), "all auto-archived at launch (\(archived))")
        expect(Set(tabs).isSubset(of: store.pageHistoriesKept), "each keeps its Back list, past the \(PageHistory.reopenable) latest closed")
        let opened = store.createTab(url: "https://launch-prune.example/new", select: false).id
        expect(store.pageHistoriesKept.contains(opened) && !store.pageHistoriesKept.contains(UUID()), "so does a tab opened since")
    }

    /// An import that comes while history.json and commandbar.json still load behind the window (#2408) finds them read.
    @MainActor
    private static func anImportWaitsForTheFilesBehindTheWindow() {
        let clock = ManualScheduler()
        let seed = SidebarStore(clock: clock)
        for _ in 0..<3 { seed.recordVisit(url: "https://import-behind.example/", title: "Mine", profile: nil) }
        seed.recordQuerySelection(query: "imp", url: "https://import-behind.example/")
        seed.saveAll()
        waitForPersistenceWrites()

        let store = SidebarStore(clock: clock, deferSecondaryLoad: true)
        expect(!store.isSecondaryLoaded, "still loading")
        store.adoptHistory([HistoryEntry(url: "https://import-behind.example/", title: "Mine", lastVisit: clock.now, visitCount: 5)])
        store.waitForSecondaryLoad()
        expect(store.history["https://import-behind.example/"]?.visitCount == 5, "an imported entry takes the place of the one on disk")

        let other = SidebarStore(clock: clock, deferSecondaryLoad: true)
        let picks = other.adoptCommandBarPicks([.init(query: "imp", url: "https://elsewhere.example/", selectedAt: nil, kind: .page)])
        other.waitForSecondaryLoad()
        expect(picks == 0 && other.ranking.queriesToSelected["imp"] == "https://import-behind.example/", "Cra's own pick stays")
    }

    /// What a move to a space on another profile would ask about (#2320, item 02): each page that would load anew, a
    /// folder's too, and nothing for one that is there already or keeps its container.
    // promise: #2320
    @MainActor
    private static func movingToAnotherProfileIsAskedAbout() {
        let store = SidebarStore(clock: ManualScheduler())
        let home = store.focusedSpace.id
        let same = store.createSpace(title: "Same", emoji: "").id
        let other = store.createSpace(title: "Other", emoji: "").id
        store.setProfile(store.createProfile(name: "Other account").id, forSpace: other)
        let tab = store.createTab(url: "https://move.example/a", in: home, select: false).id
        let second = store.createTab(url: "https://move.example/b", in: home, select: false).id
        expect(store.profileMove([tab], toSpace: same) == nil, "a space on the same profile isn't asked about")
        expect(store.profileMove([tab], toSpace: other) == ProfileMove(space: "Other", several: false), "one on another profile is")
        expect(store.profileMove([tab, second], toSpace: other)?.several == true, "picked tabs are asked about together")
        store.focusSpace(home)
        let folder = store.createFolder(with: [tab, second]).id
        expect(store.profileMove([folder], toSpace: other)?.several == true, "so is a folder with its tabs")
        store.moveTab(second, toSpace: other)
        expect(store.profileMove([second], toSpace: other) == nil, "a tab that is there already isn't")
        expect(store.profileMove([second], toSpace: home) == ProfileMove(space: store.space(home)!.title, several: false), "the way back is")
        let empty = store.createFolder(with: []).id
        expect(store.profileMove([empty], toSpace: other) == nil, "an empty folder has no page to lose")
    }

    /// The Library's Restore with a space Air Traffic Control names (#2320): the tab is in Today there, a pinned one too. A
    /// space that is gone, or the one it was closed in, puts it back as before.
    // promise: #2320
    @MainActor
    private static func restoredTabGoesToTheSpaceItsRouteNames() {
        let store = SidebarStore(clock: ManualScheduler())
        let home = store.focusedSpace.id
        let work = store.createSpace(title: "Work", emoji: "").id
        store.focusSpace(home)
        func closed(_ name: String, pinned: Bool = false) -> UUID {
            let id = store.createTab(url: "https://route.example/\(name)", in: home, select: false).id
            if pinned { store.pinTab(id) }
            store.archiveTab(id, reason: .manual)
            return id
        }
        func at(_ id: UUID) -> String {
            "\(store.spaceID(ofItem: id) == work ? "work" : "home") \(store.isPinned(id) ? "pinned" : "today")"
        }
        let today = closed("today"), pinned = closed("pinned", pinned: true), again = closed("again", pinned: true), gone = closed("gone")
        store.restoreArchived(today, select: false, into: work)
        store.restoreArchived(pinned, select: false, into: work)
        store.restoreArchived(again, select: false, into: home)
        store.restoreArchived(gone, select: false, into: UUID())
        expect(at(today) == "work today", "the route's space takes the tab, not the one it was closed in")
        expect(at(pinned) == "work today", "a pinned tab comes to Today there: it was never pinned in that space")
        expect(at(again) == "home pinned", "a route to the space it was closed in puts it back pinned")
        expect(at(gone) == "home today", "a route to a space that is gone counts for nothing")
        expect(store.archive.allSatisfy { ![today, pinned, again, gone].contains($0.id) }, "none stays archived")
        expect(store.focusedSpaceID == home, "the window stays in its space")
    }

    /// Empty tab groups tracked by ItemTable are pruned across spaces without scanning Today lists;
    /// closing or moving the last tab out, bulk archiving, repair, and reload keep tracking accurate,
    /// while an empty tab group outside Today's children is left untouched.
    @MainActor
    private static func emptyTabGroupsPrunedByTrackedIDs() {
        let store = AppComposition(clock: ManualScheduler()).store
        let s1 = store.createSpace(title: "Prune 1", emoji: "1️⃣").id
        let s2 = store.createSpace(title: "Prune 2", emoji: "2️⃣").id
        guard let today1 = store.space(s1)?.todayContainerID,
              let today2 = store.space(s2)?.todayContainerID else {
            return expect(false, "set up: two spaces")
        }

        // 0-group case across multiple spaces.
        store.createTab(url: "https://loose1.example", in: s1, select: false)
        store.createTab(url: "https://loose2.example", in: s2, select: false)
        expect(store.items.emptyTabGroupIDs.isEmpty, "no empty tab groups initially")

        // Create two tab groups in s1 and one in s2.
        let g1Tab = store.createTab(url: "https://g1.example", in: s1, select: false)
        let g2Tab = store.createTab(url: "https://g2.example", in: s1, select: false)
        let g3Tab = store.createTab(url: "https://g3.example", in: s2, select: false)
        let g4Tab = store.createTab(url: "https://g4.example", in: s2, select: false)
        func makeGroup(_ title: String, in today: UUID, with tabs: [UUID]) -> UUID {
            var g = SidebarItem.tabGroup(title, parent: today)
            g.children = tabs
            store.items[g.id] = g
            for id in tabs { store.items[id]?.parentID = g.id }
            store.items[today]?.children.removeAll { tabs.contains($0) }
            store.items[today]?.children.insert(g.id, at: 0)
            return g.id
        }
        let g1 = makeGroup("CloseLast", in: today1, with: [g1Tab.id])
        let g2 = makeGroup("MoveLast", in: today1, with: [g2Tab.id])
        let g3 = makeGroup("BulkArchive", in: today2, with: [g3Tab.id])
        let g4 = makeGroup("KeepMe", in: today2, with: [g4Tab.id])
        expect(store.items.emptyTabGroupIDs.isEmpty, "non-empty tab groups are not tracked as empty")

        // Closing the last tab prunes its group.
        store.archiveTab(g1Tab.id, reason: .manual)
        expect(store.item(g1) == nil && store.items[today1]?.children.contains(g1) == false,
               "closing the last tab prunes its tab group")
        expect(store.items.emptyTabGroupIDs.isEmpty, "pruned group leaves emptyTabGroupIDs")

        // Moving the last tab out prunes its group.
        store.moveItem(g2Tab.id, to: today1, index: 0)
        expect(store.item(g2) == nil && store.items[today1]?.children.contains(g2) == false,
               "moving the last tab out prunes its tab group")

        // Bulk archiveTabs prunes emptied groups while keeping non-empty groups intact.
        store.archiveTabs([g3Tab.id], reason: .manual)
        expect(store.item(g3) == nil && store.items[today2]?.children.contains(g3) == false,
               "bulk archive prunes emptied tab group")
        expect(store.item(g4) != nil && store.item(g4)?.children == [g4Tab.id],
               "non-empty tab group in the same space stays")

        // Direct empty tab group inserted before repair is tracked and pruned on next touch.
        let orphanID = UUID()
        let orphan = SidebarItem(id: orphanID, parentID: nil, title: "OrphanEmpty", children: [],
                                 isUnread: false, createdAt: store.clock.now, data: .folder, tabGroup: true)
        store.items[orphanID] = orphan
        expect(store.items.emptyTabGroupIDs.contains(orphanID), "orphan empty group is tracked")
        // Not listed in any Today container, so touching must leave it untouched.
        // A new tab tidies the tree (touch()); a page's title doesn't.
        store.createTab(url: "https://touch1.example", in: s1, select: false)
        expect(store.item(orphanID) != nil, "empty tab group outside Today is left untouched by pruneEmptyGroups")
        // Remove orphan cleanly so later tests see a clean store.
        store.items[orphanID] = nil
        expect(store.items.emptyTabGroupIDs.isEmpty, "removing orphan clears emptyTabGroupIDs")

        // Save, reload, and repair keep tracking accurate.
        var emptyInToday = SidebarItem.tabGroup("AfterReload", parent: today2)
        emptyInToday.children = []
        store.items[emptyInToday.id] = emptyInToday
        store.items[today2]?.children.append(emptyInToday.id)
        store.saveAll()
        let reloaded = AppComposition(clock: ManualScheduler()).store
        reloaded.repair()
        expect(reloaded.items.emptyTabGroupIDs.contains(emptyInToday.id),
               "reload + repair keeps empty tab group tracked")
        reloaded.createTab(url: "https://touch2.example", in: s2, select: false)
        expect(reloaded.item(emptyInToday.id) == nil, "touch after reload+repair prunes empty tab group")
        expect(reloaded.items.emptyTabGroupIDs.isEmpty, "emptyTabGroupIDs is empty after pruning")
    }

    // promise: #2658
    private static func appPathsHonorsExplicitUserDataDir() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cra-app-paths-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let resolvedSupport = DataFolderPath.resolved(support)

        let defaultCache = AppPaths.resolveChromiumCache(arguments: ["Cra"], supportDir: resolvedSupport)
        expect(defaultCache == resolvedSupport.appendingPathComponent("Chromium", isDirectory: true),
               "without --user-data-dir, AppPaths.chromiumCache stays inside supportDir/Chromium")

        let external = root.appendingPathComponent("pw-profile", isDirectory: true)
        // What the headless check reads before anything is made (HeadlessLaunch.refusal): the same folder, not created.
        let looked = AppPaths.readOnlyChromiumFolder(arguments: ["Cra", "--headless=new", "--user-data-dir=" + external.path])
        expect(looked.standardizedFileURL.path == external.standardizedFileURL.path, "the headless check looks at --user-data-dir's own folder")
        expect(!FileManager.default.fileExists(atPath: external.path), "looking at it makes no folder")
        expect(AppPaths.readOnlyChromiumFolder(arguments: ["Cra"]).lastPathComponent == "Chromium",
               "without --user-data-dir the headless check looks at the data folder's Chromium")
        let resolvedExternal = AppPaths.resolveChromiumCache(
            arguments: ["Cra", "--headless=new", "--user-data-dir=" + external.path],
            supportDir: resolvedSupport)
        expect(FileManager.default.fileExists(atPath: resolvedExternal.path),
               "explicit --user-data-dir is created before resolving symlinks")
        expect(resolvedExternal == DataFolderPath.resolved(external),
               "explicit --user-data-dir resolves directly to <dir>, not <dir>/Chromium")
        expect(AppPaths.readOnlyChromiumFolder(arguments: ["Cra", "--user-data-dir=" + external.path]).path == resolvedExternal.path,
               "the headless check and Chromium name the same folder")
        expect(resolvedExternal.lastPathComponent == "pw-profile",
               "explicit --user-data-dir keeps its own leaf directory name")

        let ignored = AppPaths.resolveChromiumCache(
            arguments: ["Cra", "--", "--user-data-dir=" + external.path],
            supportDir: resolvedSupport)
        expect(ignored == resolvedSupport.appendingPathComponent("Chromium", isDirectory: true),
               "--user-data-dir after -- falls back to supportDir/Chromium")
    }

    /// A store with a space "Private" in front, a tab selected in it, and "Open" beside it.
    @MainActor
    private static func storeWithPrivateSpace() -> (store: SidebarStore, clock: ManualScheduler, secret: UUID, open: UUID, tab: UUID) {
        let clock = ManualScheduler()
        let store = SidebarStore(clock: clock)
        let open = store.createSpace(title: "Open", emoji: "").id
        let secret = store.createSpace(title: "Private", emoji: "").id
        store.focusSpace(secret)
        let tab = store.createTab(url: "https://private.example/a", in: secret, select: true).id
        return (store, clock, secret, open, tab)
    }

    // promise: #929
    /// A locked space (Discussion #929) gives none of its tabs to the page, the switcher, the command bar or agents, and gives
    /// back the tab that was open when it opens.
    @MainActor
    private static func lockedSpaceHidesItsTabs() {
        let (store, _, secret, open, tab) = storeWithPrivateSpace()
        let other = store.createTab(url: "https://open.example/", in: open, select: false).id
        var told: [Set<UUID>] = []
        store.onLocksChanged = { told.append($0) }
        expect(store.lockState(space: secret) == .off && store.selectedTabID(in: secret) == tab, "a space starts without a lock")
        store.setLocked(true, forSpace: secret)
        expect(store.lockState(space: secret) == .locked, "Lock Space locks it at once")
        expect(told == [[secret]], "the windows are told as it locks")
        expect(store.selectedTabID(in: secret) == nil, "no page is its selected one")
        expect(store.visibleTabs(in: secret).isEmpty && store.pickableRows(in: secret).isEmpty, "its rows list nowhere")
        expect(store.mcpTab(tab) == nil, "agents don't reach its tab")
        expect(store.mcpTab(other) != nil && !store.isLocked(item: other), "another space's tab isn't touched")
        expect(store.item(tab) != nil, "the tab itself is kept")
        store.unlock(space: secret)
        expect(store.lockState(space: secret) == .open && store.selectedTabID(in: secret) == tab, "unlocked, the same tab is open again")
        expect(store.mcpTab(tab) != nil, "and agents reach it again")
        store.lock(space: secret)
        expect(store.isLocked(item: tab), "Lock Space Now hides it again")
        store.setLocked(false, forSpace: secret)
        expect(store.lockState(space: secret) == .off && store.selectedTabID(in: secret) == tab, "Remove Space Lock gives everything back")
        store.setLocked(true, forSpace: open)
        store.setLocked(true, forSpace: open)
        expect(told.count == 5, "locking a locked space again says nothing")
    }

    // promise: #929
    /// Remove Space Lock on another Mac opens the space here too: the windows are told, so its Little Windows come back and its
    /// pages play again (#929). A sync that changes no lock tells nothing.
    @MainActor
    private static func aLockTakenOffOnAnotherMacTellsTheWindows() {
        let (store, _, secret, _, tab) = storeWithPrivateSpace()
        store.setLocked(true, forSpace: secret)
        var told: [Set<UUID>] = []
        store.onLocksChanged = { told.append($0) }
        var synced = store.document
        store.replace(document: synced)
        expect(told.isEmpty && store.isLocked(item: tab), "a sync that changes no lock tells nothing")
        for i in synced.spaces.indices where synced.spaces[i].id == secret { synced.spaces[i].locked = false }
        store.replace(document: synced)
        expect(told == [[]] && !store.isLocked(item: tab), "the windows are told that a space opened")
        for i in synced.spaces.indices where synced.spaces[i].id == secret { synced.spaces[i].locked = true }
        store.replace(document: synced)
        expect(told == [[], [secret]] && store.isLocked(item: tab), "and that one locked")
    }

    // promise: #929
    /// What was closed in a locked space stays out of the Library, ⇧⌘T and Clear Archive until it opens (#929).
    @MainActor
    private static func lockedSpaceKeepsClosedTabsHidden() {
        let (store, _, secret, open, tab) = storeWithPrivateSpace()
        store.archiveTab(tab, reason: .manual)
        let visible = store.createTab(url: "https://open.example/closed", in: open, select: false).id
        store.archiveTab(visible, reason: .manual)
        store.archiveLittleWindowPage(url: "https://private.example/little", title: "Little", profile: nil, origin: secret)
        store.archiveLittleWindowPage(url: "https://open.example/little", title: "Little", profile: nil, origin: open)
        func shown() -> [String] { store.shownArchive.compactMap { $0.item.tab?.url }.filter { $0.contains("private.example") } }
        // The Little Window was closed before the space had a lock: only what closes from then on is known to be the space's.
        expect(shown().count == 2, "with no lock the Library lists them all")
        store.setLocked(true, forSpace: secret)
        store.unlock(space: secret)
        store.archiveLittleWindowPage(url: "https://private.example/later", title: "Little", profile: nil, origin: secret)
        store.lock(space: secret)
        expect(shown() == ["https://private.example/little"], "locked, its closed tab and its Little Window's page are gone from it")
        store.focusSpace(open)
        for _ in 0..<4 { _ = store.reopenLastArchived() }
        expect(store.item(tab) == nil, "⇧⌘T in another space doesn't bring its tab back")
        store.clearArchive()
        expect(store.archive.contains { $0.id == tab }, "Clear Archive leaves what it doesn't show")
        store.unlock(space: secret)
        expect(shown().contains("https://private.example/a"), "unlocked, the Library lists it again")
    }

    // promise: #929
    /// Fifteen minutes in another space or app, or the Mac asleep, lock it; in front it stays open (#929).
    @MainActor
    private static func lockedSpaceLocksAgain() {
        let (store, clock, secret, open, _) = storeWithPrivateSpace()
        store.setLocked(true, forSpace: secret)
        store.unlock(space: secret)
        clock.advance(by: 3 * 3600)
        expect(!store.isLocked(space: secret), "in front it stays open however long")
        store.focusSpace(open)
        clock.advance(by: 14 * 60)
        store.focusSpace(secret)
        clock.advance(by: 20 * 60)
        expect(!store.isLocked(space: secret), "back within fifteen minutes, it stays open")
        store.focusSpace(open)
        clock.advance(by: 15 * 60 + 1)
        expect(store.isLocked(space: secret), "fifteen minutes in another space lock it")
        store.focusSpace(secret)
        store.unlock(space: secret)
        store.appInUse = false
        clock.advance(by: 15 * 60 + 1)
        expect(store.isLocked(space: secret), "so do fifteen in another app")
        store.appInUse = true
        store.unlock(space: secret)
        store.lockAllSpaces()
        expect(store.isLocked(space: secret), "the Mac's sleep locks it in front too")
    }

    // promise: #929
    /// The lock is in the saved file, a relaunch starts locked, and Remove Space Lock works then (#929).
    @MainActor
    private static func spaceLockIsKept() {
        let (store, _, secret, open, tab) = storeWithPrivateSpace()
        store.setLocked(true, forSpace: secret)
        store.unlock(space: secret)
        store.saveAll()
        let again = AppComposition(clock: ManualScheduler()).store
        expect(again.isLocked(space: secret) && again.selectedTabID(in: secret) == nil, "unlocked at quit, it is locked at launch")
        expect(again.lockState(space: open) == .off, "the other space has no lock")
        again.setLocked(false, forSpace: secret)
        expect(again.lockState(space: secret) == .off && again.item(tab) != nil, "the lock comes off after a restart, the tab still there")
        again.saveAll()
        expect(AppComposition(clock: ManualScheduler()).store.lockState(space: secret) == .off, "and stays off")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
