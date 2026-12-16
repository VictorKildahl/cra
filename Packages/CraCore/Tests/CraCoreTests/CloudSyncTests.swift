import CraCore
import Foundation
import Testing

/// Sync through CloudKit records (#1670): the bundle Settings ▸ Sync writes, kept in step with a zone in the person's own
/// iCloud private database instead of the iCloud Drive Documents container an MDM profile can turn off.
struct CloudSyncTests {
    /// Stands in for SHA-256 (CraCore has no CryptoKit): FNV-1a, 16 hex digits.
    private static func hash(_ data: Data) -> String {
        String(format: "%016llx", data.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 })
    }

    private static let when = Date(timeIntervalSince1970: 1_800_000_000)
    private static let easelID = UUID(uuidString: "6F1C2D8E-0B5A-4C1F-9E77-1A2B3C4D5E6F")!

    private static func manifest(files: [String: Data], easels: [String: Data] = [:]) -> SyncManifest {
        SyncManifest(device: "Mac", deviceID: "dev-a", writtenAt: when, files: files.mapValues(hash),
                     id: UUID(), parentIDs: [], easels: easels.isEmpty ? nil : easels.mapValues(hash))
    }

    private static func encoded(_ m: SyncManifest) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = .sortedKeys
        return try e.encode(m)
    }

    // MARK: The switch: Settings ▸ Sync ▸ Sync through CloudKit

    /// GitHub #1670: CloudKit sync ships behind a per-Mac switch, off by default (Victor, 16 Dec 2026): before, only
    /// CRA_SYNC_CLOUDKIT=1 turned it on, which no one using a release sets. The switch or that variable turns it on, and
    /// neither does in a build not signed for CloudKit, where CKContainer traps.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func cloudKitWhenTheSwitchOrTheEnvironmentAsksInABuildSignedForIt() {
        let cases: [(setting: Bool, environment: [String: String], signed: Bool, uses: Bool, canChange: Bool)] = [
            (false, [:], true, false, true),
            (true, [:], true, true, true),
            (false, ["CRA_SYNC_CLOUDKIT": "1"], true, true, false),
            (true, ["CRA_SYNC_CLOUDKIT": "1"], true, true, false),
            (false, ["CRA_SYNC_CLOUDKIT": "0"], true, false, true),
            (true, [:], false, false, false),
            (false, ["CRA_SYNC_CLOUDKIT": "1"], false, false, false),
            (false, [:], false, false, false),
        ]
        for c in cases {
            let s = CloudKitSwitch(setting: c.setting, environment: c.environment, signed: c.signed)
            #expect(s.usesCloudKit == c.uses, "setting \(c.setting) env \(c.environment) signed \(c.signed)")
            #expect(s.canChange == c.canChange, "setting \(c.setting) env \(c.environment) signed \(c.signed)")
        }
        #expect(CloudKitSwitch.environmentKey == "CRA_SYNC_CLOUDKIT")
        #expect(!SyncState().throughCloudKit, "off by default: a new sync.json has no key")
    }

    /// GitHub #1670: in a build not signed for CloudKit the switch can't turn on, and its line says so; a copy the
    /// environment holds on says that. A switch that works needs no line beyond what it does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func theSwitchSaysWhyItCantBeFlipped() {
        #expect(CloudKitSwitch(setting: false, forced: false, signed: false).note == CloudKitSwitch.unsignedLine)
        #expect(CloudKitSwitch(setting: true, forced: false, signed: false).note == CloudKitSwitch.unsignedLine,
                "on in sync.json but unsigned: still off, and why")
        #expect(CloudKitSwitch.unsignedLine.contains("isn't signed for CloudKit"))
        #expect(CloudKitSwitch(setting: false, forced: true, signed: true).note?.contains("CRA_SYNC_CLOUDKIT=1") == true)
        #expect(CloudKitSwitch(setting: false, forced: false, signed: true).note == nil)
        #expect(CloudKitSwitch(setting: true, forced: false, signed: true).note == nil)
    }

    /// GitHub #1670: with iCloud Drive off, "Sync with iCloud" can't turn on through the Documents container, and its line
    /// sent people to turn iCloud Drive on, which a managed Mac can't. With Sync through CloudKit there to turn on, the line
    /// points at it; where that switch can't help (unsigned, or already on) the line is as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func withICloudDriveOffTheLinePointsAtTheSwitch() {
        let before = ICloudSyncUnavailable.reason(hasIdentity: false)
        let line = CloudKitSwitch(setting: false, forced: false, signed: true).unavailableLine(hasIdentity: false)
        #expect(line.hasPrefix(before) && line.contains("Sync through CloudKit") && line.contains("iCloud Drive off"))
        #expect(CloudKitSwitch(setting: false, forced: false, signed: false).unavailableLine(hasIdentity: false) == before,
                "unsigned: the switch can't help")
        #expect(CloudKitSwitch(setting: true, forced: false, signed: true).unavailableLine(hasIdentity: false) == before)
        #expect(CloudKitSwitch(setting: false, forced: false, signed: true).unavailableLine(hasIdentity: true)
                == ICloudSyncUnavailable.reason(hasIdentity: true), "iCloud Drive on: it isn't what stops sync")
        // The line names the switch by the title Settings shows (the index is read from the pane).
        let entry = SettingsIndex.entries.first { $0.title == "Sync through CloudKit" }
        #expect(entry?.tab == .sync && entry?.section == "Sync")
        #expect(entry?.detail.contains("iCloud Drive off") == true, "the switch says what it does")
        #expect(SettingsSearch.results(for: "cloudkit").first?.title == "Sync through CloudKit", "Settings search finds it")
    }

    // MARK: Availability: the fix for #1670

    /// GitHub #1670: a managed Mac whose profile turns iCloud Drive off (allowCloudDocumentSync) gives Cra no ubiquity
    /// identity, so "Sync with iCloud" couldn't turn on. CloudKit doesn't need iCloud Drive: with the account there,
    /// sync goes through CloudKit whatever iCloud Drive says.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func cloudKitSyncsWithICloudDriveOff() {
        let choice = CloudSyncAvailability.choose(cloudKit: true, account: .available, hasDriveIdentity: false)
        #expect(choice == .cloudKit)
        #expect(choice.reason == nil, "the switch turns on, with no line under it")
    }

    /// GitHub #1670: CloudKit's account check can hang. Cra waits 10 s for it; no answer counts as "couldn't say", which
    /// says why under the switch and asks again on the next poll, as an iCloud that can't be reached does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func anAccountCheckWithNoAnswerIsAskedAgain() {
        #expect(CloudSyncAvailability.Account.deadline == 10)
        #expect(CloudSyncAvailability.Account.couldNotDetermine.asksAgain, "no answer in time: ask on the next poll")
        #expect(CloudSyncAvailability.Account.temporarilyUnavailable.asksAgain)
        #expect(!CloudSyncAvailability.Account.available.asksAgain)
        #expect(!CloudSyncAvailability.Account.noAccount.asksAgain && !CloudSyncAvailability.Account.restricted.asksAgain,
                "signing in or lifting a restriction changes the account, and CloudKit says so")
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .couldNotDetermine, hasDriveIdentity: false).reason?
            .contains("tries again by itself") == true, "the line says it isn't stuck")
    }

    @Test func aBuildWithoutCloudKitKeepsTheDocumentsContainer() {
        #expect(CloudSyncAvailability.choose(cloudKit: false, account: .available, hasDriveIdentity: true) == .documents)
        #expect(CloudSyncAvailability.choose(cloudKit: false, account: .couldNotDetermine, hasDriveIdentity: false)
                == .unavailable(ICloudSyncUnavailable.reason(hasIdentity: false)))
        #expect(CloudSyncAvailability.choose(cloudKit: false, account: .available, hasDriveIdentity: false).reason
                == "Sign in to iCloud and turn on iCloud Drive in System Settings to sync this way.")
    }

    @Test func cloudKitWithoutAnAccountSaysWhatToDo() {
        // CloudKit asks for the account only, so the line doesn't name iCloud Drive.
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .noAccount, hasDriveIdentity: false).reason
                == "Sign in to iCloud in System Settings to sync this way.")
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .restricted, hasDriveIdentity: false).reason
                == "iCloud is restricted on this Mac, by its administrator or Screen Time.")
        // An account CloudKit can't reach for now doesn't fall back to the Documents container: the two never mix.
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .temporarilyUnavailable, hasDriveIdentity: true).reason
                == "iCloud can't be reached right now. Cra tries again by itself.")
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .couldNotDetermine, hasDriveIdentity: true).reason
                == "iCloud can't be reached right now. Cra tries again by itself.")
    }

    // MARK: Record names

    // MARK: Route: which folder "Sync with iCloud" keeps the bundle in

    /// GitHub #1670: with CloudKit, the service keeps its bundle in the mirror folder whether iCloud Drive is on or off,
    /// and copies each whole bundle into the Documents container only while iCloud Drive is on: the iPhone and older Cra
    /// read only there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func cloudKitKeepsTheBundleInTheMirrorAndCopiesItForTheIPhoneWhenItCan() {
        #expect(CloudSyncRoute.choose(.cloudKit, hasDriveIdentity: false) == CloudSyncRoute(folder: .mirror, copiesToDocuments: false))
        #expect(CloudSyncRoute.choose(.cloudKit, hasDriveIdentity: true) == CloudSyncRoute(folder: .mirror, copiesToDocuments: true))
    }

    /// GitHub #1670: the iPhone writes its "Pin to Space:" requests (PhonePins) only into the Documents container, so a
    /// Mac on CloudKit that keeps a copy there reads them there as well as in its mirror. Before, it read only the mirror,
    /// which the zone never fills with a phone's file, and the phone's pins never reached it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aMacOnCloudKitReadsThePhonesPinsInTheDocumentsContainer() {
        #expect(CloudSyncRoute(folder: .mirror, copiesToDocuments: true).phonePinsFolders == [.mirror, .documents])
        #expect(CloudSyncRoute(folder: .mirror, copiesToDocuments: false).phonePinsFolders == [.mirror])
        #expect(CloudSyncRoute(folder: .documents, copiesToDocuments: false).phonePinsFolders == [.documents])
        #expect(CloudSyncRoute(folder: nil, copiesToDocuments: false).phonePinsFolders == [])
    }

    // MARK: A test zone (CRA_SYNC_CLOUDKIT_ZONE): two test copies on one Mac and Apple ID

    /// GitHub #1670: trying CloudKit sync with two copies of Cra on Victor's own Mac and Apple ID must not touch his real
    /// sync. `CRA_SYNC_CLOUDKIT_ZONE` names another zone, with its own subscription; only a plain name counts, and never
    /// CraSync itself, so a typo can't make a test copy delete or write the real zone as a "test" one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aTestZoneIsReadFromTheEnvironmentAndOnlyAPlainNameCounts() {
        let test = CloudSyncZone.from(environment: [CloudSyncZone.environmentKey: "CraSyncTest"]).zone!
        #expect(test.name == "CraSyncTest" && test.isTest)
        #expect(test.subscriptionID == "cra-sync-changes-CraSyncTest", "the test zone's subscription is its own")
        #expect(CloudSyncZone.from(environment: [:]) == .standard)
        #expect(CloudSyncZone.Setting.standard.zone == .standard && CloudSyncZone.Setting.standard.readout == "CraSync")
        #expect(CloudSyncZone.standard.name == CloudSync.zoneName && !CloudSyncZone.standard.isTest)
        #expect(CloudSyncZone.standard.subscriptionID == CloudSync.subscriptionID)
        #expect(CloudSyncZone.test("a-b_C9")?.name == "a-b_C9")
        #expect(CloudSyncZone.test(String(repeating: "z", count: 64)) != nil)
        for ignored in ["", "CraSync", "crasync", "CRASYNC", "Cra Sync", "Cra/Sync", "_defaultZone", "Crå", "zone.test",
                        String(repeating: "z", count: 65), "CraSyncTest\n"] {
            #expect(CloudSyncZone.test(ignored) == nil, "\(ignored) is no test zone")
        }
    }

    /// GitHub #1670: a CRA_SYNC_CLOUDKIT_ZONE that isn't a test zone's name ("CraSync Test", CraSync itself in any case)
    /// doesn't fall back to CraSync, the zone Victor's released Cra syncs through: that copy doesn't sync at all. The
    /// switch's line says why, the readout says `zone=invalid`, and there is no zone to sync through.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func anInvalidTestZoneNeverFallsBackToCraSync() {
        for value in ["", "CraSync", "crasync", "CRASYNC", "CraSync Test", "Cra/Sync", "_defaultZone", "Crå", "zone.test",
                      String(repeating: "z", count: 65), "CraSyncTest\n"] {
            let setting = CloudSyncZone.from(environment: [CloudSyncZone.environmentKey: value])
            #expect(setting == .invalid(value), "\(value) is invalid, not CraSync")
            #expect(setting.zone == nil && setting.readout == "invalid")
            for cloudKit in [true, false] {
                #expect(setting.blocks(cloudKit: cloudKit) == CloudSyncZone.invalidLine(value))
                for drive in [true, false] {
                    #expect(CloudSyncAvailability.choose(cloudKit: cloudKit, account: .available, hasDriveIdentity: drive, zone: setting)
                            == .unavailable(CloudSyncZone.invalidLine(value)), "sync can't turn on, through CloudKit or the Documents container")
                }
            }
        }
        #expect(CloudSyncZone.invalidLine("CraSync Test").contains("CRA_SYNC_CLOUDKIT_ZONE=\"CraSync Test\""), "the line names what was set")
        #expect(CloudSyncZone.Setting.standard.blocks(cloudKit: false) == nil && CloudSyncZone.Setting.standard.blocks(cloudKit: true) == nil)
    }

    /// GitHub #1670: a copy on a test zone never copies its bundle to, or takes one from, the iCloud Documents container,
    /// whatever iCloud Drive is: that is the folder a released Cra on the same Apple ID syncs through. And a copy that names
    /// a test zone but runs without CloudKit can't turn "Sync with iCloud" on, rather than sync through that container.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aTestZoneNeverReachesTheDocumentsContainer() {
        #expect(CloudSyncRoute.choose(.cloudKit, hasDriveIdentity: true, testZone: true) == CloudSyncRoute(folder: .mirror, copiesToDocuments: false))
        #expect(CloudSyncRoute.choose(.cloudKit, hasDriveIdentity: false, testZone: true) == CloudSyncRoute(folder: .mirror, copiesToDocuments: false))
        #expect(CloudSyncRoute.choose(.cloudKit, hasDriveIdentity: true, testZone: true).phonePinsFolders == [.mirror])
        let test = CloudSyncZone.Setting.test(CloudSyncZone.test("CraSyncTest")!)
        #expect(CloudSyncAvailability.choose(cloudKit: true, account: .available, hasDriveIdentity: true, zone: test) == .cloudKit)
        #expect(CloudSyncAvailability.choose(cloudKit: false, account: .available, hasDriveIdentity: true, zone: test)
                == .unavailable(CloudSyncZone.withoutCloudKit))
        #expect(CloudSyncAvailability.choose(cloudKit: false, account: .available, hasDriveIdentity: true) == .documents)
    }

    /// GitHub #1670: deleting the test zone forgets everything cloud-sync.json held of it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func deletingTheTestZoneForgetsItInTheStateFile() {
        var state = CloudSyncState()
        state.apply(changed: [CloudSyncRecord(name: CloudSync.manifestRecordName, kind: .manifest, path: SettingsSync.manifestName, hash: "m")],
                    tags: [CloudSync.manifestRecordName: "t"], deleted: [], token: Data([1]))
        state.synced = "m"
        state.subscribed = true
        state.upToDateAt = Self.when
        state.forgetDeletedTestZone()
        #expect(state == CloudSyncState())
    }

    @Test func withoutCloudKitTheRouteIsTheDocumentsContainerOrNone() {
        #expect(CloudSyncRoute.choose(.documents, hasDriveIdentity: true) == CloudSyncRoute(folder: .documents, copiesToDocuments: false))
        #expect(CloudSyncRoute.choose(.unavailable("x"), hasDriveIdentity: true) == CloudSyncRoute(folder: nil, copiesToDocuments: false))
    }

    /// The line under "Sync with iCloud": with CloudKit it says iCloud Drive doesn't matter; without, today's line.
    @Test func theSwitchSaysWhatItDoes() {
        let cloudKit = CloudSyncAvailability.cloudKit.switchDetail
        let documents = CloudSyncAvailability.documents.switchDetail
        #expect(cloudKit.contains("iCloud Drive on or off"))
        #expect(documents == "Your spaces, pinned tabs, favorites, easels, settings and shortcuts stay the same on every Mac signed in to this iCloud account.")
        #expect(CloudSyncAvailability.unavailable("Sign in.").switchDetail == "Sign in.")
    }

    /// Push only wakes Cra for CloudKit, and only in a build signed with aps-environment: registering without it fails,
    /// and the 30-second poll does the job then.
    /// GitHub #1670: CKContainer traps in a build signed without CloudKit for Cra's container, and CRA_SYNC_CLOUDKIT=1
    /// alone made one. The transport is made only when the signature carries both entitlements.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func cloudKitOnlyWhenSignedForTheContainer() {
        let container = [CloudSync.containerID]
        #expect(CloudSync.signedForCloudKit(containers: container, services: ["CloudKit", "CloudDocuments"]))
        #expect(CloudSync.signedForCloudKit(containers: container, services: ["*"]), "a profile's wildcard covers CloudKit")
        #expect(!CloudSync.signedForCloudKit(containers: [], services: []), "an unsigned build or one signed without iCloud")
        #expect(!CloudSync.signedForCloudKit(containers: container, services: ["CloudDocuments"]),
                "iCloud Documents alone (a profile without CloudKit) is not enough")
        #expect(!CloudSync.signedForCloudKit(containers: ["iCloud.dk.kildahl.other"], services: ["CloudKit"]),
                "CloudKit for another container is not Cra's")
        #expect(!CloudSync.signedForCloudKit(containers: container, services: ["cloudkit"]), "the service name is exact")
    }

    /// GitHub #1670: requestRateLimited, serviceUnavailable and zoneBusy come with how long to wait. Rounds kept running
    /// on the 30-second poll, on pushes and after writes, each refused again. They wait as long as CloudKit asks.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aRateLimitHoldsRoundsForAsLongAsCloudKitAsks() {
        var pause = CloudSyncPause()
        #expect(pause.allows(Self.when), "no limit: rounds run")
        #expect(pause.limited(retryAfter: 120, at: Self.when) == 120)
        #expect(!pause.allows(Self.when.addingTimeInterval(30)), "the poll's next round waits")
        #expect(!pause.allows(Self.when.addingTimeInterval(119.9)))
        #expect(pause.allows(Self.when.addingTimeInterval(120)), "and runs once the wait is over")
        pause.reset()
        #expect(pause.until == nil && pause.strikes == 0 && pause.allows(Self.when))
    }

    /// GitHub #1670: a full iCloud, an account CloudKit doesn't take and a rate limit stopped sync with no word: the
    /// round's failure went only to the log. Each says why under the switch, in plain words; a blip says nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aStoppedSyncSaysWhy() {
        #expect(CloudSyncFailure.storageFull.line?.hasPrefix("Your iCloud storage is full, so Sync with iCloud can't save.") == true)
        #expect(CloudSyncFailure.notSignedIn.line?.contains("signed in to iCloud in System Settings") == true)
        #expect(CloudSyncFailure.rateLimited.line?.contains("tries again") == true)
        #expect(CloudSyncFailure.transient.line == nil, "the network coming and going isn't worth a red line")
        let lines = [CloudSyncFailure.storageFull, .notSignedIn, .rateLimited].compactMap(\.line)
        #expect(Set(lines).count == 3, "each says its own thing")
        #expect(lines.allSatisfy { !$0.contains("CKError") && !$0.contains("quota") && !$0.contains("rate") },
                "in plain words, not CloudKit's")
    }

    /// GitHub #1670: CloudKit refuses one request of more than 400 saves and deletes (limitExceeded), and the first upload
    /// of a bundle with many easels and pictures passed that: every round failed for ever. New records go first, in
    /// chunks of at most 400; what another Mac reads changes in one atomic save after them.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aFirstUploadOfMoreThan400RecordsGoesInChunks() throws {
        let pictures = (0..<850).map { String(format: "Easels/E/p%03d.png", $0) }
        let save = ["settings.json", "sidebar.json"] + pictures + [CloudSync.manifestRecordName]
        let batches = try #require(CloudSync.saveBatches(save: save, known: [], delete: [], listed: []))
        #expect(batches.fresh.map(\.count) == [400, 400, 52], "the new records, 400 at a time")
        #expect(batches.fresh.flatMap { $0 } == Array(save.dropLast()), "every file once, in order")
        #expect(batches.save == [CloudSync.manifestRecordName], "the manifest last, alone in the final atomic save")
        #expect(batches.delete.isEmpty && batches.orphans.isEmpty)
        let all = batches.fresh + [batches.save + batches.delete] + batches.orphans
        #expect(all.allSatisfy { $0.count <= CloudSync.maxItemsPerSave }, "no request over CloudKit's limit")
    }

    @Test func anUploadThatFitsIsOneAtomicSaveAsBefore() throws {
        let save = ["sidebar.json", "new.json", CloudSync.manifestRecordName]
        let batches = try #require(CloudSync.saveBatches(save: save, known: ["sidebar.json"], delete: ["gone.json"],
                                                         listed: [], limit: 4))
        #expect(batches == CloudSyncSaveBatches(save: save, delete: ["gone.json"]),
                "under the limit nothing is split, deletes and new records included")
    }

    @Test func recordsSavedOverAnotherVersionStayInTheFinalSave() throws {
        let save = ["a", "b", "c", "d", "e", CloudSync.manifestRecordName]
        let batches = try #require(CloudSync.saveBatches(save: save, known: ["a", "b", CloudSync.manifestRecordName],
                                                         delete: ["x", "y", "z"], listed: ["x"], limit: 4))
        #expect(batches.fresh == [["c", "d", "e"]], "only records the zone never held go early")
        #expect(batches.save == ["a", "b", CloudSync.manifestRecordName], "what another Mac reads changes with the manifest")
        #expect(batches.delete == ["x"], "a record the zone's manifest lists goes with the manifest that drops it")
        #expect(batches.orphans == [["y", "z"]], "records no manifest lists go after, in chunks of their own")
    }

    @Test func aFinalSaveOverTheLimitSendsNothing() {
        let save = ["a", "b", "c", "d", CloudSync.manifestRecordName]
        #expect(CloudSync.saveBatches(save: save, known: Set(save), delete: [], listed: [], limit: 4) == nil,
                "five records saved over others can't be split without another Mac reading half of them")
        #expect(CloudSync.saveBatches(save: ["a", "b", CloudSync.manifestRecordName], known: Set(save), delete: ["x", "y"],
                                      listed: ["x", "y"], limit: 4) == nil, "deletes another Mac reads count too")
        #expect(CloudSyncFailure.tooMuchAtOnce.line?.contains("can't send it") == true, "and the line under the switch says so")
    }

    /// GitHub #1670: with CloudKit, Settings ▸ Sync said "Synced" when the service wrote its bundle into the mirror, on
    /// this Mac, before anything reached iCloud. It's "Synced" only when the mirror, the zone and what this Mac last
    /// moved agree; until then it says what's on the way.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func syncedOnlyWhenEveryChangeIsInICloud() {
        #expect(CloudSyncProgress.of(mirror: "m2", zone: "m1", synced: "m1") == .sending, "written here, not sent yet")
        #expect(CloudSyncProgress.of(mirror: "m1", zone: nil, synced: nil) == .sending, "the first Mac, before its first upload")
        #expect(CloudSyncProgress.of(mirror: "m1", zone: "m2", synced: "m1") == .receiving, "another Mac's bundle not taken yet")
        #expect(CloudSyncProgress.of(mirror: "m1", zone: "m2", synced: nil) == .receiving)
        #expect(CloudSyncProgress.of(mirror: "m2", zone: "m2", synced: "m2") == .upToDate)
        #expect(CloudSyncProgress.of(mirror: "m2", zone: "m2", synced: "m1") == .upToDate, "both sides hold the same bundle")
        #expect(CloudSyncProgress.of(mirror: nil, zone: nil, synced: nil) == .empty)
        #expect(CloudSyncProgress.sending.line == "Sending to iCloud…")
        #expect(CloudSyncProgress.receiving.line == "Getting changes from iCloud…")
        #expect(CloudSyncProgress.upToDate.line == nil, "in step, the line says when")
    }

    /// GitHub #1670: Settings ▸ Sync ▸ Details…, with CloudKit: what the rounds did, in words for the sheet and its Copy
    /// Report, and as one-word fields for `cra://debug?sync=`.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func theDetailsSayWhatTheRoundsDid() {
        var details = CloudSyncDetails()
        let date: (Date) -> String = { "t\(Int($0.timeIntervalSince1970))" }
        #expect(details.rows(date: date).map(\.value)
                == ["Never", "Never", "None yet", "0 records", "0 records", "0 records", "None", "Not checked yet",
                    "Off: Cra checks every 30 seconds"], "before any round")
        details.lastAttempt = Self.when.addingTimeInterval(30)
        details.lastSuccess = Self.when
        details.lastRound = .failed
        details.sent = 1
        details.received = 12
        details.waiting = 3
        details.lastFailure = .storageFull
        details.account = .available
        details.push = true
        let rows = details.rows(date: date)
        #expect(rows.map(\.label) == ["Last attempt", "Last success", "Last round", "Sent in the last round",
                                      "Received in the last round", "Waiting to send", "Last error", "iCloud account", "Push"])
        #expect(rows.map(\.value) == ["t1800000030", "t1800000000", "Failed", "1 record", "12 records", "3 records",
                                      CloudSyncFailure.storageFull.line!, "Signed in", "On: changes from other Macs arrive right away"])
        let report = details.report(date: date)
        #expect(report.hasPrefix("Cra: Sync with iCloud (CloudKit)\nLast attempt: t1800000030\n") && report.hasSuffix("\n"))
        #expect(report.split(separator: "\n").count == rows.count + 1, "one line a row, under a title")
        #expect(details.readout == "lastAttempt=1800000030 lastSuccess=1800000000 lastRound=failed sent=1 received=12 waiting=3 "
                + "lastError=storageFull account=available push=true")
        #expect(CloudSyncDetails().readout.hasPrefix("lastAttempt=- lastSuccess=- lastRound=- sent=0"), "before any round")
        #expect(CloudSyncFailure.transient.detail.contains("couldn't be reached") && CloudSyncFailure.onThisMac.line == nil,
                "a failure with no line under the switch still says something here")
    }

    @Test func waitingRecordsCountsWhatTheNextUploadSends() throws {
        let sidebar = Data("s".utf8), settings = Data("t".utf8), keys = Data("k".utf8)
        let m = try Self.encoded(Self.manifest(files: ["sidebar.json": sidebar, "settings.json": settings, "keybindings.json": keys]))
        let local = CloudSyncSide(manifest: m, files: ["sidebar.json": Self.hash(sidebar), "settings.json": Self.hash(settings),
                                                       "keybindings.json": Self.hash(keys)])
        #expect(CloudSync.waitingRecords(local: local, remote: CloudSyncSide(), remoteManifest: nil, synced: nil, hash: Self.hash) == 4,
                "a first upload: three files and the manifest")
        let remote = CloudSyncSide(files: ["sidebar.json": "old", "settings.json": Self.hash(settings), "keybindings.json": Self.hash(keys),
                                           "Easels/gone.json": "x"])
        #expect(CloudSync.waitingRecords(local: local, remote: remote, remoteManifest: "z", synced: "z", hash: Self.hash) == 3,
                "one changed, one deleted, and the manifest")
        #expect(CloudSync.waitingRecords(local: local, remote: remote, remoteManifest: Self.hash(m), synced: Self.hash(m), hash: Self.hash) == 0,
                "in step: nothing")
        #expect(CloudSync.waitingRecords(local: local, remote: remote, remoteManifest: "newer", synced: "z", hash: Self.hash) == 0,
                "the zone moved on: the next round downloads first")
    }

    @Test func fetchEverythingAgainKeepsWhatThisMacMoved() {
        var state = CloudSyncState()
        state.apply(changed: [CloudSyncRecord(kind: .file, path: "sidebar.json", hash: "h", hashing: Self.hash)], tags: [:], deleted: [],
                    token: Data([1]))
        state.synced = "m"
        state.subscribed = true
        state.documentsSynced = "d"
        state.refetch()
        #expect(state.changeToken == nil && state.records.isEmpty, "every record is fetched again")
        #expect(state.synced == "m" && state.subscribed && state.documentsSynced == "d", "nothing already sent goes again")
    }

    @Test func aRateLimitWithoutARetryAfterDoublesTheWait() {
        var pause = CloudSyncPause()
        #expect(pause.limited(retryAfter: nil, at: Self.when) == CloudSyncPause.firstWait)
        #expect(pause.limited(retryAfter: nil, at: Self.when) == CloudSyncPause.firstWait * 2)
        #expect(pause.limited(retryAfter: nil, at: Self.when) == CloudSyncPause.firstWait * 4)
        for _ in 0..<40 { pause.limited(retryAfter: nil, at: Self.when) }
        #expect(pause.until == Self.when.addingTimeInterval(CloudSyncPause.longestWait), "never longer than an hour")
        pause.reset()
        #expect(pause.limited(retryAfter: nil, at: Self.when) == CloudSyncPause.firstWait, "a round that went through starts over")
        #expect(pause.limited(retryAfter: 86_400, at: Self.when) == CloudSyncPause.longestWait, "a day's retry-after waits an hour")
        #expect(pause.limited(retryAfter: 0, at: Self.when) == 1, "a zero retry-after still waits a second")
        #expect(pause.limited(retryAfter: .nan, at: Self.when) > 0, "a broken one waits as if none was given")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aMacBuildIsSignedForPushByTheMacsOwnKey() {
        // scripts/build.sh signs the Mac app with com.apple.developer.aps-environment; "aps-environment" is the iPhone's
        // key. Asking for the iPhone's found nothing on a Mac signed for push, so pushes never registered (16 Dec, two
        // signed copies on real CloudKit said push=false).
        let signedByBuild: (String) -> Bool = { $0 == "com.apple.developer.aps-environment" }
        #expect(CloudSync.signedForPush(signedByBuild))
        #expect(!CloudSync.signedForPush { $0 == "aps-environment" }, "the iPhone's key isn't the Mac's")
        #expect(!CloudSync.signedForPush { _ in false })
    }

    @Test func pushOnlyWithCloudKitAndTheEntitlement() {
        #expect(CloudSync.registersForPush(.cloudKit, hasPushEntitlement: true))
        #expect(!CloudSync.registersForPush(.cloudKit, hasPushEntitlement: false))
        #expect(!CloudSync.registersForPush(.documents, hasPushEntitlement: true))
        #expect(!CloudSync.registersForPush(.unavailable("x"), hasPushEntitlement: true))
    }

    /// The zone's subscription is made once, after the first round, and again when the zone was deleted.
    @Test func theSubscriptionIsMadeOnceAndAgainForANewZone() {
        var state = CloudSyncState()
        #expect(!state.subscribed)
        state.subscribed = true
        #expect(state.subscribed)
        state.forgetZone()
        #expect(!state.subscribed, "a deleted zone takes its subscription with it")
    }

    @Test func recordNamesAreStableAndCloudKitSafe() {
        let easel = "Easels/\(Self.easelID.uuidString)/Photo 1.png"
        let names = ["sidebar.json", "settings.json", "keybindings.json", "Easels/\(Self.easelID.uuidString).json", easel]
            .map { CloudSync.recordName(path: $0, hash: Self.hash) }
        #expect(Set(names).count == names.count, "one record per path")
        #expect(names == ["sidebar.json", "settings.json", "keybindings.json", "Easels/\(Self.easelID.uuidString).json", easel]
            .map { CloudSync.recordName(path: $0, hash: Self.hash) }, "the same path names the same record on every Mac")
        for name in names {
            #expect(name.utf8.count <= 255 && !name.hasPrefix("_") && name.allSatisfy { $0.isASCII }, "\(name)")
            #expect(name != CloudSync.manifestRecordName)
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aRecordNameDoesntSayWhichFileItHolds() {
        // A record's name is the one part of it CloudKit can't encrypt: an easel picture's file name stays out of it.
        let picture = "Easels/\(Self.easelID.uuidString)/Bank statement.png"
        for path in ["sidebar.json", "Easels/\(Self.easelID.uuidString).json", picture] {
            let name = CloudSync.recordName(path: path, hash: Self.hash)
            #expect(name == "file-" + Self.hash(Data(path.utf8)), "\(name)")
            #expect(!name.contains("Bank") && !name.contains("sidebar") && !name.contains(Self.easelID.uuidString))
        }
    }

    @Test func aPathCloudKitCantNameGetsItsHash() {
        let long = "Easels/\(Self.easelID.uuidString)/" + String(repeating: "å", count: 200) + ".png"
        let name = CloudSync.recordName(path: long, hash: Self.hash)
        #expect(name.utf8.count <= 255 && name.allSatisfy { $0.isASCII })
        #expect(name == CloudSync.recordName(path: long, hash: Self.hash))
        #expect(name != CloudSync.recordName(path: long + "x", hash: Self.hash))
        // Not ASCII but short: still one name per path, and ASCII.
        let accented = CloudSync.recordName(path: "Easels/\(Self.easelID.uuidString)/Café.png", hash: Self.hash)
        #expect(accented.allSatisfy { $0.isASCII })
        #expect(accented != CloudSync.recordName(path: "Easels/\(Self.easelID.uuidString)/Cafe.png", hash: Self.hash))
    }

    // MARK: Bundle ⇄ records

    @Test func aBundleBecomesOneRecordPerFileAndTheManifest() throws {
        let sidebar = Data("{\"items\":[]}".utf8)
        let picture = Data([0x89, 0x50, 0x4E, 0x47])
        let easelFile = "Easels/\(Self.easelID.uuidString).json"
        let easelPicture = "Easels/\(Self.easelID.uuidString)/Photo.png"
        let m = Self.manifest(files: ["sidebar.json": sidebar], easels: [easelFile: Data("{}".utf8), easelPicture: picture])
        let manifestData = try Self.encoded(m)
        let local = CloudSyncSide(manifest: manifestData, files: ["sidebar.json": Self.hash(sidebar), easelFile: Self.hash(Data("{}".utf8)),
                                                                   easelPicture: Self.hash(picture)])
        let records = CloudSync.records(for: local, hash: Self.hash)
        #expect(records.map(\.path).sorted() == ["Easels/\(Self.easelID.uuidString)/Photo.png", easelFile, "manifest.json", "sidebar.json"].sorted())
        #expect(records.last?.kind == .manifest, "the manifest goes last")
        #expect(records.last?.name == CloudSync.manifestRecordName)
        #expect(records.first { $0.path == "sidebar.json" }?.hash == Self.hash(sidebar))
        #expect(records.allSatisfy { $0.name == ($0.kind == .manifest ? CloudSync.manifestRecordName
                                                                          : CloudSync.recordName(path: $0.path, hash: Self.hash)) })
    }

    @Test func onlyBundleFilesTravel() {
        #expect(CloudSync.isBundlePath("sidebar.json"))
        #expect(CloudSync.isBundlePath("Easels/\(Self.easelID.uuidString).json"))
        #expect(CloudSync.isBundlePath("Easels/\(Self.easelID.uuidString)/Photo.png"))
        #expect(!CloudSync.isBundlePath("manifest.json"), "the manifest is a record of its own")
        #expect(!CloudSync.isBundlePath("sidebar 2.json"), "a conflict copy stays on the Mac")
        #expect(!CloudSync.isBundlePath(".sidebar.json.icloud"))
        #expect(!CloudSync.isBundlePath("../sidebar.json"))
        #expect(!CloudSync.isBundlePath("Easels/not-an-id.json"))
    }

    // MARK: Plans

    @Test func anUploadSendsWhatChangedAndTheManifest() throws {
        let a = Data("a".utf8), b = Data("b".utf8)
        let m = Self.manifest(files: ["sidebar.json": b, "settings.json": a])
        let local = CloudSyncSide(manifest: try Self.encoded(m), files: ["sidebar.json": Self.hash(b), "settings.json": Self.hash(a)])
        let remote = CloudSyncSide(manifest: Data("old".utf8), files: ["sidebar.json": Self.hash(a), "settings.json": Self.hash(a),
                                                                       "keybindings.json": Self.hash(a)])
        let plan = try #require(CloudSync.uploadPlan(local: local, remote: remote, hash: Self.hash))
        #expect(plan.save == ["sidebar.json"])
        #expect(plan.delete == ["keybindings.json"], "a file the new manifest no longer lists goes")
        #expect(plan.manifest)
    }

    @Test func aHalfWrittenBundleIsNeverUploaded() throws {
        let a = Data("a".utf8)
        let m = Self.manifest(files: ["sidebar.json": a, "settings.json": a])
        // settings.json not written yet (or written with other bytes): the manifest promises what isn't there.
        let local = CloudSyncSide(manifest: try Self.encoded(m), files: ["sidebar.json": Self.hash(a)])
        #expect(CloudSync.uploadPlan(local: local, remote: CloudSyncSide(), hash: Self.hash) == nil)
        let wrong = CloudSyncSide(manifest: try Self.encoded(m), files: ["sidebar.json": Self.hash(a), "settings.json": "other"])
        #expect(CloudSync.uploadPlan(local: wrong, remote: CloudSyncSide(), hash: Self.hash) == nil)
        #expect(CloudSync.uploadPlan(local: CloudSyncSide(manifest: Data("not json".utf8)), remote: CloudSyncSide(), hash: Self.hash) == nil)
    }

    @Test func aDownloadWritesTheManifestLastAndLeavesConflictCopies() throws {
        let a = Data("a".utf8), b = Data("b".utf8)
        let m = Self.manifest(files: ["sidebar.json": b, "settings.json": a])
        let remote = CloudSyncSide(manifest: try Self.encoded(m), files: ["sidebar.json": Self.hash(b), "settings.json": Self.hash(a)])
        let local = CloudSyncSide(manifest: Data("mine".utf8), files: ["sidebar.json": Self.hash(a), "settings.json": Self.hash(a),
                                                                       "keybindings.json": Self.hash(a)])
        let plan = try #require(CloudSync.downloadPlan(remote: remote, local: local, hash: Self.hash))
        #expect(plan.write == ["sidebar.json"])
        #expect(plan.remove == ["keybindings.json"])
        #expect(plan.manifest)
    }

    @Test func aRemoteBundleStillArrivingIsNotDownloaded() throws {
        let a = Data("a".utf8)
        let m = Self.manifest(files: ["sidebar.json": a, "settings.json": a])
        // CloudKit saved the records atomically, but a fetch can page between them.
        let remote = CloudSyncSide(manifest: try Self.encoded(m), files: ["sidebar.json": Self.hash(a)])
        #expect(CloudSync.downloadPlan(remote: remote, local: CloudSyncSide(), hash: Self.hash) == nil)
        #expect(CloudSync.downloadPlan(remote: CloudSyncSide(), local: CloudSyncSide(), hash: Self.hash) == nil, "an empty zone")
    }

    // MARK: Order

    @Test func aRemoteChangeIsDownloadedBeforeAnythingIsUploaded() {
        // Both sides changed: download first. The service merges it (SidebarMerge) and writes a new bundle, which goes up next.
        #expect(CloudSync.nextStep(local: "L2", remote: "R2", synced: "S") == .download)
        #expect(CloudSync.nextStep(local: "S", remote: "R2", synced: "S") == .download)
        #expect(CloudSync.nextStep(local: "L2", remote: "S", synced: "S") == .upload)
        #expect(CloudSync.nextStep(local: "S", remote: "S", synced: "S") == .idle)
        // What was just downloaded is not sent back (no echo).
        #expect(CloudSync.nextStep(local: "R2", remote: "R2", synced: "R2") == .idle)
    }

    @Test func theFirstSyncUploadsOrDownloadsWhatIsThere() {
        #expect(CloudSync.nextStep(local: "L", remote: nil, synced: nil) == .upload, "an empty zone gets this Mac's bundle")
        #expect(CloudSync.nextStep(local: nil, remote: "R", synced: nil) == .download)
        // Both have one and this Mac never synced: download, and the service's merge decides (as with the Documents container).
        #expect(CloudSync.nextStep(local: "L", remote: "R", synced: nil) == .download)
        #expect(CloudSync.nextStep(local: nil, remote: nil, synced: nil) == .idle)
        // The zone was emptied (iCloud data deleted): this Mac sends its bundle again.
        #expect(CloudSync.nextStep(local: "L", remote: nil, synced: "L") == .upload)
    }

    // MARK: Change tracking

    @Test func fetchedChangesUpdateTheRemoteIndex() throws {
        let sidebar = CloudSync.recordName(path: "sidebar.json", hash: Self.hash)
        var state = CloudSyncState()
        state.apply(changed: [CloudSyncRecord(kind: .file, path: "sidebar.json", hash: "h1", hashing: Self.hash),
                              CloudSyncRecord(kind: .manifest, path: SettingsSync.manifestName, hash: "m1", hashing: Self.hash)],
                    tags: [CloudSync.manifestRecordName: "t1", sidebar: "s1"], deleted: [], token: Data([1]))
        #expect(state.remoteFiles == ["sidebar.json": "h1"])
        #expect(state.remoteManifest == "m1")
        #expect(state.manifestTag == "t1" && state.tag(for: sidebar) == "s1")
        #expect(state.changeToken == Data([1]))
        state.apply(changed: [CloudSyncRecord(kind: .file, path: "settings.json", hash: "h2", hashing: Self.hash)],
                    deleted: [sidebar], token: Data([2]))
        #expect(state.remoteFiles == ["settings.json": "h2"])
        #expect(state.manifestTag == "t1", "a page without the manifest keeps its tag")
        state.apply(changed: [], deleted: [CloudSync.manifestRecordName], token: nil)
        #expect(state.remoteManifest == nil && state.manifestTag == nil)
        #expect(state.changeToken == Data([2]), "an upload's result doesn't move the change token")
        state.forgetZone()
        #expect(state.records.isEmpty && state.changeToken == nil)
    }

    @Test func theSyncStateFileRoundTrips() throws {
        var state = CloudSyncState()
        state.apply(changed: [CloudSyncRecord(kind: .file, path: "sidebar.json", hash: "h1", hashing: Self.hash)],
                    tags: ["sidebar.json": "t"], deleted: [], token: Data([9]))
        state.synced = "m"
        state.upToDateAt = Self.when
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(CloudSyncState.self, from: data) == state)
        // A newer Cra's file: unknown keys are ignored, nothing is lost that this one uses.
        let newer = Data(#"{"records":{"a":{"path":"a","hash":"b"}},"synced":"s","future":1}"#.utf8)
        let read = try JSONDecoder().decode(CloudSyncState.self, from: newer)
        #expect(read.remoteFiles == ["a": "b"] && read.synced == "s" && read.changeToken == nil)
    }

    // MARK: Older Cra on the Documents container (option A)

    /// Victor (15 Dec 2026, option A): a Mac on CloudKit also reads the Documents container while it keeps a copy there,
    /// so a Mac still on an older Cra, which syncs only through that container, keeps syncing both ways. Without it the
    /// older Mac's changes reached nobody on CloudKit and the copy wrote over them.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func anOlderCrasBundleInTheDocumentsContainerIsTakenIntoTheMirror() {
        // The Documents copy was this Mac's ("D"); an older Cra wrote "O" over it, whole.
        #expect(CloudSync.documentsStep(mirror: "D", documents: "O", documentsWhole: true, documentsSynced: "D",
                                        zone: "D", synced: "D", mirrorUnlooked: false) == .take)
        // Even when this Mac has a newer bundle of its own waiting to go up: the service merges, as with a zone download.
        #expect(CloudSync.documentsStep(mirror: "L", documents: "O", documentsWhole: true, documentsSynced: "D",
                                        zone: "D", synced: "D", mirrorUnlooked: false) == .take)
        #expect(CloudSync.documentsSynced(after: .take, mirror: "L", documents: "O", previous: "D") == "O",
                "what was taken isn't taken again")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func theCopyNeverWritesOverABundleNotYetTaken() {
        // The older Cra's bundle is still arriving (iCloud downloading, or the older Cra still writing): wait, don't copy.
        #expect(CloudSync.documentsStep(mirror: "L", documents: "O", documentsWhole: false, documentsSynced: "D",
                                        zone: "D", synced: "D", mirrorUnlooked: false) == .wait)
        // The round just downloaded another Mac's bundle into the mirror: the service looks at that first, so the
        // older Cra's bundle waits for the next round rather than replacing it unseen.
        #expect(CloudSync.documentsStep(mirror: "Z", documents: "O", documentsWhole: true, documentsSynced: "D",
                                        zone: "Z", synced: "Z", mirrorUnlooked: true) == .wait)
        #expect(CloudSync.documentsSynced(after: .wait, mirror: "Z", documents: "O", previous: "D") == "D")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func whatThisMacHasIsCopiedForTheIPhoneAndOlderCra() {
        #expect(CloudSync.documentsStep(mirror: "L", documents: "D", documentsWhole: true, documentsSynced: "D",
                                        zone: "D", synced: "D", mirrorUnlooked: false) == .copy)
        #expect(CloudSync.documentsStep(mirror: "L", documents: nil, documentsWhole: false, documentsSynced: nil,
                                        zone: nil, synced: nil, mirrorUnlooked: false) == .copy, "an empty container gets the bundle")
        #expect(CloudSync.documentsSynced(after: .copy, mirror: "L", documents: "D", previous: "D") == "L")
        // In step: nothing to do, and the bundle there counts as seen.
        #expect(CloudSync.documentsStep(mirror: "L", documents: "L", documentsWhole: true, documentsSynced: "D",
                                        zone: "L", synced: "L", mirrorUnlooked: false) == .idle)
        #expect(CloudSync.documentsSynced(after: .idle, mirror: "L", documents: "L", previous: "D") == "L")
        #expect(CloudSync.documentsStep(mirror: nil, documents: nil, documentsWhole: false, documentsSynced: nil,
                                        zone: nil, synced: nil, mirrorUnlooked: false) == .idle)
    }

    /// Another Mac on CloudKit copied the zone's bundle there too: it comes through the zone, not the Documents container,
    /// so the same bundle never reaches the service twice.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func aCopyByAnotherCloudKitMacIsLeftToTheZone() {
        // This Mac hasn't downloaded "Z" yet: wait for the zone round, and don't copy over it meanwhile.
        #expect(CloudSync.documentsStep(mirror: "L", documents: "Z", documentsWhole: true, documentsSynced: "D",
                                        zone: "Z", synced: "D", mirrorUnlooked: false) == .wait)
        // It has, and has written a merged bundle since: that one is copied over it.
        #expect(CloudSync.documentsStep(mirror: "M", documents: "Z", documentsWhole: true, documentsSynced: "D",
                                        zone: "Z", synced: "Z", mirrorUnlooked: false) == .copy)
    }

    /// GitHub #1670: Sync through CloudKit turned on while Sync with iCloud ran on the Documents container left this Mac's
    /// own last bundle there, which no copy had marked seen. The next round took it into the mirror as an older Cra's, the
    /// service found its own write there and wrote nothing over it, and the round after sent that old bundle up to the
    /// zone over the newer one. A bundle this Mac wrote is seen: written over once the mirror is looked at, never taken.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func thisMacsOwnBundleInTheDocumentsContainerIsNeverTaken() {
        #expect(CloudSync.documentsStep(mirror: "L", documents: "A", documentsWhole: true, documentsSynced: nil,
                                        zone: "L", synced: "L", mirrorUnlooked: false, documentsOwn: true) == .copy)
        #expect(CloudSync.documentsStep(mirror: "L", documents: "A", documentsWhole: true, documentsSynced: nil,
                                        zone: "L", synced: "L", mirrorUnlooked: false) == .take, "another Mac's would be")
        // The round that just fetched the zone's bundle (the question about it still to come): left alone until then.
        #expect(CloudSync.documentsStep(mirror: "Z", documents: "A", documentsWhole: true, documentsSynced: nil,
                                        zone: "Z", synced: "Z", mirrorUnlooked: true, documentsOwn: true) == .wait)
        #expect(CloudSync.documentsStep(mirror: nil, documents: "A", documentsWhole: true, documentsSynced: nil,
                                        zone: nil, synced: nil, mirrorUnlooked: false, documentsOwn: true) == .wait)
        let m = Self.manifest(files: ["sidebar.json": Data("s".utf8)])
        #expect(CloudSync.writtenBy(try! Self.encoded(m)) == "dev-a")
        #expect(CloudSync.writtenBy(Data("not json".utf8)) == nil)
    }

    @Test func theDocumentsDownloadsAskForEveryListedFile() throws {
        let m = Self.manifest(files: ["sidebar.json": Data("s".utf8), "settings.json": Data("t".utf8)],
                              easels: ["Easels/\(Self.easelID.uuidString).json": Data("e".utf8)])
        #expect(CloudSync.listedPaths(try Self.encoded(m)) == ["Easels/\(Self.easelID.uuidString).json", "settings.json", "sidebar.json"])
        #expect(CloudSync.listedPaths(Data("not json".utf8)).isEmpty)
    }

    @Test func theDocumentsCopysStateIsKept() throws {
        var state = CloudSyncState()
        state.documentsSynced = "d"
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(CloudSyncState.self, from: data).documentsSynced == "d")
        // A file from before option A has none: the first look treats the container's bundle as not seen.
        #expect(try JSONDecoder().decode(CloudSyncState.self, from: Data(#"{"records":{}}"#.utf8)).documentsSynced == nil)
    }
}
