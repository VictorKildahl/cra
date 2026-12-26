# Sync through CloudKit

Settings ▸ General ▸ Sync's "Sync with iCloud" goes through Cra's iCloud Documents container
(`iCloud.dk.kildahl.cra`). That container is iCloud Drive: a Mac whose MDM profile turns iCloud
Drive off (`allowCloudDocumentSync`) gives Cra no ubiquity identity, and the switch can't turn on
([#1670](https://github.com/crabrowser/cra/issues/1670)). Arc synced through CloudKit records
(`iCloud.net.arc.sidebar`, CloudKit only), which such a profile leaves on. This page is the plan for
moving Cra's sync to CloudKit records, and what the branch `issue-1670-cloudkit-sync` holds of it. For now it is a
switch, Settings ▸ Sync ▸ **Sync through CloudKit**, per Mac and off by default ("The switch", "Rollout").

## Design: a mirror folder

The sync service (`Services/SettingsSyncService.swift`) already does everything hard against a
folder: it writes a whole bundle (`sidebar.json`, `settings.json`, `keybindings.json`, `Easels/…`,
then `manifest.json` last), reads another Mac's, merges the sidebar three ways (SidebarMerge, on the
manifest's `parentIDs`), keeps conflict copies, carries easels and the iPhone's pin requests. None of
that changes. CloudKit gets a folder of its own to sync with:

- **The mirror** is `<data folder>/CloudSync/Cra`. The service treats it as its bundle folder, the
  way it treats `<iCloud container>/Documents/Cra` today.
- **CloudSyncMirror** (`Services/CloudSyncMirror.swift`) keeps the mirror and the zone in step, one
  whole bundle at a time. Each round fetches what changed in the zone, then either downloads a newer
  bundle into the mirror (files first, manifest last) or uploads the mirror's bundle (every record in
  one atomic save). Never both in one round.
- **CloudSyncTransport** (`Services/CloudSyncTransport.swift`) is all it knows of CloudKit:
  `fetchChanges(since:)` and an atomic `save(_:tags:delete:)`. `CloudKitSyncTransport` is the real
  one; `InMemoryCloudSyncTransport` stands in for it in tests, with one server shared by two Macs.
- **The rules** are in CraCore (`CloudSync.swift`), pure and tested: record names, which paths
  travel, the whole-bundle check, the upload and download plans, the order, the sync state, and
  which way the switch goes (`CloudSyncAvailability`).

## Records

Container `iCloud.dk.kildahl.cra` (the same identifier as the Documents container), private
database, custom zone `CraSync`. A custom zone gives atomic saves and change tokens.

| Record type | Record name | Fields |
|---|---|---|
| `BundleFile` | `file-<SHA-256 hex of the bundle path>`: a record's name is the one part CloudKit doesn't encrypt, so it says nothing of the file (an easel picture's name stays in `path`) | `path` (encrypted string), `hash` (encrypted string: SHA-256 hex, as the manifest lists it), `payload` (asset) |
| `Manifest` | `manifest` | the same, for `manifest.json` |

`path` and `hash` are in the record's `encryptedValues`: encrypted with a key only the person's devices hold, as
CloudKit encrypts an asset's bytes, so Apple's servers see neither a picture's name nor a hash. The record name is not
encrypted (CloudKit can't): for an easel picture it still carries the easel's UUID and the picture's file name.

Only paths `CloudSync.isBundlePath` accepts travel: the three files and the easels' files. Conflict
copies (`sidebar 2.json`), iCloud placeholders and anything else in the folder stay on the Mac, and a
download never writes a path outside them, whatever a record says.

A subscription (`CKRecordZoneSubscription`, id `cra-sync-changes`, silent push) wakes Cra when
another Mac saves. Without push the round runs on the service's poll.

## Order and conflicts

`CloudSync.nextStep` decides from three manifest hashes: the mirror's, the zone's, and the one this
Mac last uploaded or downloaded (`synced`).

1. **The zone changed: download first**, even when the mirror changed too. The service then merges
   the other Mac's bundle with its own, exactly as when iCloud Drive delivers another Mac's bundle
   over this one's, and writes a merged bundle. That one goes up in the next round. No Mac writes
   over a bundle it hasn't seen.
2. **Only the mirror changed: upload.** Changed files, deleted files and the manifest go in one
   atomic save, each record saved over the version this Mac last fetched (`savePolicy`
   `.ifServerRecordUnchanged`, with the record's archived system fields kept as its tag in
   `cloud-sync.json`).
   CloudKit takes at most 400 saves and deletes in one request (`limitExceeded`), and the first upload of a bundle with
   many easels and pictures can pass that. Then `CloudSync.saveBatches` sends the records the zone never held first, in
   non-atomic chunks of at most 400 (a record no manifest lists changes nothing another Mac reads), then everything
   that overwrites or deletes what the zone's manifest lists, with the manifest, in the one atomic save. Records no
   manifest lists (left by a round that failed after its chunks) are deleted after it. A final save of more than 400
   is not sent; the line under the switch says so.
3. **Another Mac saved in between:** CloudKit refuses the whole save (`serverRecordChanged`), nothing
   of this Mac's is saved, and the round fetches and downloads instead. Rule 1 takes over.
4. **No echo:** a bundle just downloaded has `synced` equal to the zone's manifest, so it isn't sent
   back. A Mac's own save comes back in its next fetch with the same hashes and changes nothing.
5. **Half a bundle never moves.** A manifest whose listed files aren't all there with those hashes
   (the service is still writing, a fetch stopped between pages, a damaged asset) is neither
   uploaded nor downloaded; the next round looks again.
6. **An expired change token** makes the Mac fetch every record again. **A deleted zone** (the
   person deleted Cra's data in System Settings ▸ iCloud) makes it forget the zone and send its own
   bundle again.

`cloud-sync.json`, beside the mirror, holds the change token, every record's path, hash and tag,
and `synced`. Unknown keys are ignored, so a newer Cra's file reads.

## The switch: Sync through CloudKit

Settings ▸ Sync, under "Sync with iCloud": **Sync through CloudKit**, with the line "Syncs even with iCloud Drive off.
While iCloud Drive is on, your other Macs and iPhone keep syncing with this Mac either way." (Victor, 16 Dec 2026: the
next release ships it off by default; the reporter of #1670 turns it on.)

- **Per Mac:** `cloudKit` in `sync.json` (CraCore's `SyncState`, moved there from the service for its fixtures), not
  `settings.json`, which syncs. Saved only while on (`"cloudKit": true`); an older Cra reading the file ignores the key,
  and a file without it is off (`Fixtures/Model/sync.json`, `sync-legacy.json`). Turning "Sync with iCloud" off keeps it.
- **The decision** (`CloudKitSwitch`, CraCore): CloudKit when the switch is on or `CRA_SYNC_CLOUDKIT=1` (kept for test
  copies), and the build is signed for CloudKit (`CloudSync.signedForCloudKit`). In a build that isn't, the switch is
  greyed out with "This build of Cra isn't signed for CloudKit, so it can't sync this way. The signed release can.", and
  nothing makes a CKContainer: the app hands the service a factory (`offerCloudKit(signed:make:)`) that runs only when the
  decision says CloudKit. With `CRA_SYNC_CLOUDKIT=1` it's on and greyed out, with a line that says why.
- **With it off and iCloud Drive off**, "Sync with iCloud" can't turn on, and its line (`CloudKitSwitch.unavailableLine`)
  adds "Or turn on Sync through CloudKit below, which works with iCloud Drive off."
- **Flipped while sync runs**, it takes effect at once, no restart (`SettingsSyncService.setThroughCloudKit`):
  - **On**, with "Sync with iCloud" on the Documents container: the mirror is made, the account checked, and sync turns
    on again through the zone as turning it on does today: a round first, then the question about another Mac's bundle
    there (or this Mac's bundle goes up into an empty zone). With "Sync with iCloud" off, the switch only makes it
    possible to turn on (with iCloud Drive off too).
  - **Off**, with iCloud Drive on: back on the Documents container. Option A kept this Mac's copy there, so the look finds
    its own bundle and nothing is asked; what changes next goes there, nothing more to the zone. With iCloud Drive off
    there's nowhere to go: "Sync with iCloud" goes off, and its line says why and points at the switch. Also off when the
    question about the zone's bundle was still open, or the first round hadn't ended.
  - A round still running when the switch goes off finds its mirror gone (`cloud` is another object) and changes nothing
    when it ends; an account check about the old mirror is dropped the same way.

## Which way "Sync with iCloud" goes

`CloudSyncAvailability.choose(cloudKit:account:hasDriveIdentity:)`, once the switch said CloudKit:

- A build that syncs through CloudKit uses it whenever the iCloud account is there, **with iCloud
  Drive on or off** (the fix for #1670). With no account, a restricted one or CloudKit out of reach,
  the switch stays off with a line that says why. It never falls back to the Documents container,
  so two Macs never sync through different stores.
- A build without CloudKit keeps the Documents container and today's lines.

## What stays on the Mac

The Chromium profile (logins, passwords, cookies, history, extensions' data), Little Arc and
everything else outside the bundle. The bundle is what sync carries today, nothing more.

## Privacy

Records go only to the person's own iCloud private database, which only their Apple ID can read.
Cra has no server, sees no record, and needs no account of its own: CONTRIBUTING.md's "nothing
leaves the Mac" holds as it does for the Documents container and for a Dropbox folder. CloudKit's
private database counts toward the person's own iCloud storage. Push is a silent wake-up with no
content.

## Moving over

- **The first round** on a Mac uploads its bundle into an empty zone, or downloads the zone's when
  another Mac was first. When both have one and this Mac never synced, it downloads and the merge
  decides, as with the Documents container today.
- **The iPhone** reads the Mac's sidebar from the Documents container and from the zone ("The iPhone", below). An
  iPhone app from before that reads only the Documents container, so a Mac on CloudKit keeps writing its bundle there
  while iCloud Drive is on.
- **Older Cra** on another Mac keeps syncing through the Documents container. A Mac on CloudKit with
  iCloud Drive on keeps that container in step both ways until older Cras are gone (option A, Victor,
  15 Dec 2026): it copies its bundle there, and takes a bundle an older Cra wrote there into the mirror,
  where the service merges it and sends the result up to the zone. Below, "The Documents container".

## The iPhone

The phone reads the zone too ([#2814](https://github.com/crabrowser/cra/issues/2814)), so a Mac with iCloud Drive off
shows its Spaces there. The rules are `MobileCloudSidebar` (CraCore), the CloudKit calls `iOS/Cra/Spaces/
CloudSidebarZone.swift`, the kept copy `SidebarBundle.swift`, and `CloudSidebar.swift` ties them to the app.

- **It reads by record name**, with no change token: the manifest first, and `sidebar.json` and `settings.json` only
  when the manifest is a new one. Easels and their pictures are never fetched. A sidebar whose hash isn't the one the
  manifest lists is read again, up to three times, and otherwise left for the next look.
- **It keeps them** in `<data folder>/CloudSync/Cra`, laid out as the Mac's bundle, so `SyncedSidebar` reads that folder
  and the Documents container alike and shows the one with the newer `writtenAt`. With the zone empty or gone, or no
  iCloud account, the kept copy goes; offline it stays.
- **When:** as the Spaces sheet opens (the kept copy shows at once, a newer one replaces it), and as the tab row comes
  up, at most once a minute. No push.
- **Its pins** (`phone-pins-<device>.json`, PhonePins) go up as a `BundleFile` record of their own, the one record a phone
  writes, and into the Documents container when there is one. A Mac's round puts the record beside the mirror's bundle
  (`CloudSyncMirror.pull`), and the service carries the requests out as it does the container's, once each. No
  manifest lists the record, so no Mac's upload deletes it, and a Cra from before this skips it: a pin then waits for that
  Mac's update (30 days, `PhonePins.lifetime`).
- **Signing:** `iOS/Support/Cra.entitlements` claims CloudKit and the Production environment, which the Macs' releases
  use. A copy whose profile doesn't grant CloudKit, and the Simulator, never make a CKContainer
  (`MobileCloudSidebar.signedForCloudKit`). `-CraCloudZone <folder>` stands in for the zone in a UI test.

## How it is wired

- **The route** (`CloudSyncRoute`, CraCore): with CloudKit, "Sync with iCloud" keeps its bundle in the mirror, with
  iCloud Drive on or off. The location in `sync.json` stays `iCloud`, so the file's format doesn't change and an older
  Cra reads it. With iCloud Drive on (`copiesToDocuments`), the Documents container is kept in step for the iPhone and
  older Cra, which read only there.
- **The Documents container** (`CloudSync.documentsStep`, CraCore): after each round, from manifest hashes. A bundle
  there that is neither this Mac's last copy (`documentsSynced` in `cloud-sync.json`) nor the mirror's was written by
  someone else. If the zone holds it, another Mac on CloudKit copied it and it comes through the zone (wait, and don't
  copy over it until this Mac has downloaded it). A bundle this Mac wrote there itself (its manifest's `deviceID`,
  `CloudSync.writtenBy`: its last write before the switch went on) is seen, and copied over once the mirror has been
  looked at, never taken: taken, the service found its own old bundle in the mirror, wrote nothing over it, and the round
  after sent it up over the newer one. Otherwise an older Cra wrote it: once whole, it's **taken** into the
  mirror, files first and manifest last (`CloudSyncMirror.takeBundle`), and the service looks right away and merges it as
  it merges a zone download; what it writes goes up next round and is copied back. Otherwise the mirror's whole bundle is
  **copied** there. Nothing is taken in a round that downloaded from the zone (the service looks at that first) or while
  the switch is turning on (the zone's bundle is asked about first), and a container bundle this Mac hasn't seen is
  never written over. A file iCloud hasn't downloaded yet is asked for (`startDownloadingUbiquitousItem`) and the next
  round looks again.
- **The service** (`SettingsSyncService`, the CloudKit extension at its end): `useCloudKit(_:)` before `start()`;
  `refreshCloudAccount()` at launch and on `CKAccountChanged` asks CloudKit about the account and turns the switch on
  or off by `CloudSyncAvailability`. `accountStatus()` can hang: no answer within 10 s (`Account.deadline`, on the
  service's clock) counts as `couldNotDetermine`, and that or `temporarilyUnavailable` asks again a poll later
  (`Account.asksAgain`), waiting on the check still out rather than asking a second time. Turning the switch on runs a round first, so another Mac's bundle is in the mirror
  before the service looks, and the question about it comes as with the Documents container.
- **Rounds** run on the service's 30-second poll, after a look that left an unsent bundle in the mirror
  (`hasUnsentBundle`), after Use That Sidebar or Replace It, and on a push. One at a time; a look waits for the round.
  A round that downloaded is looked at right away (merged, applied or asked about); what that look writes goes up next.
- **Rate limits** (`CloudSyncPause`, CraCore): `requestRateLimited`, `serviceUnavailable` and `zoneBusy` come with
  `retryAfterSeconds`. No round runs until then, whatever asks for one (poll, push, write), and one runs when the wait is
  over. Without a retry-after the wait starts at 30 s and doubles; never more than an hour.
- **Why it stopped** (`CloudSyncFailure`, CraCore): a full iCloud (`quotaExceeded`), an account CloudKit doesn't take
  (`notAuthenticated`), a rate limit and an upload too big for one atomic save put a plain line in Settings ▸ Sync's red status (`error`) until a round goes
  through. Network blips say nothing; the next round gets past them.
- **Push** (`CloudSync.registersForPush`): only with CloudKit and only in a build signed with `aps-environment`. Then
  `NSApp.registerForRemoteNotifications()`, and `application(_:didReceiveRemoteNotification:)` runs a round. Without it
  the poll does the job. The zone's subscription is made after the first round, once (`cloud-sync.json` `subscribed`),
  and again after the zone was deleted.
- **Settings ▸ Sync:** the same "Sync with iCloud" switch, and Sync through CloudKit under it. Its line comes from `CloudSyncAvailability.switchDetail`: with CloudKit it says
  iCloud Drive can be on or off, without an account it says what to do. The status says "Synced <time>" only for a round
  that left nothing to send or get (`CloudSyncProgress`, its time kept as `upToDateAt` in `cloud-sync.json`); while the
  mirror holds a bundle the zone hasn't had it says "Sending to iCloud…", and "Getting changes from iCloud…" the other way.
- **Settings ▸ Sync ▸ Details…** (with CloudKit only, `CloudSyncDetailsSheet`, model `CloudSyncDetails` in CraCore): last
  attempt, last success, what the last round did, records sent and received in it, records waiting to send
  (`CloudSync.waitingRecords`), the last error in plain words (`CloudSyncFailure.detail`), the iCloud account and push.
  **Copy Report** copies those lines as plain text (no file's contents, no path on the Mac). **Fetch Everything Again**
  drops the change token and the record index (`CloudSyncState.refetch`, keeping `synced`), so the next round reads the
  whole zone again: for a download that never became whole.
- **`cra://debug?sync=`** adds `zone=` (the zone this copy uses: CraSync, a test zone, or `invalid`; also without CloudKit when `CRA_SYNC_CLOUDKIT_ZONE` is set), `cloudKit=`, `round=` (what the last round did, or why it failed), `copiesToDocuments=`,
  `progress=`, and the Details fields as one word each (`lastAttempt= lastSuccess=` in seconds since 1970, `lastRound=
  sent= received= waiting= lastError= account= push=`). Where the switch is on or could be: `cloudKitSwitch=on|off
  signedForCloudKit= throughCloudKit=`.

## On the branch

- `Packages/CraCore/Sources/CraCore/CloudSync.swift` and `Tests/CraCoreTests/CloudSyncTests.swift`:
  the rules above.
- `Sources/Cra/Services/CloudSyncTransport.swift`: the protocol and the in-memory server.
- `Sources/Cra/Services/CloudSyncMirror.swift`: the rounds, the subscription and the copy to the Documents container.
- `Sources/Cra/Services/CloudKitSyncTransport.swift`: the real transport. Made only when the switch (or
  `CRA_SYNC_CLOUDKIT=1`) asks for it, and never in a build whose signature doesn't list `iCloud.dk.kildahl.cra`
  in `icloud-container-identifiers` and `CloudKit` (or `*`) in `icloud-services` (`CloudSync.signedForCloudKit`,
  `isEnabled`): `CKContainer` traps in such a build, so nothing makes one there. It compiles without the entitlement.
- `Sources/Cra/Services/SettingsSyncService.swift`, `Sources/Cra/App/AppDelegate.swift`,
  `Sources/Cra/UI/Settings/SyncSection.swift`: the wiring above.
- `scripts/test-cloud-sync.sh`: `Tests/CloudSyncMirrorTests.swift` (two Macs through the in-memory server, both
  changing, a save another Mac beat, half bundles, paged fetches, an expired token, a deleted zone, a deleted easel, a
  damaged record) and `Tests/CloudSyncServiceTests.swift` (the service on a manual clock: a Mac with iCloud Drive off
  turns sync on, a second Mac is asked about its bundle and gets the Documents copy, changes go both ways by push and by
  poll, a signed-out account saves nothing and resumes; an older Cra on the Documents container gets the CloudKit Macs'
  changes through the copy, and theirs reach them through the take, with no bundle going back and forth after; the
  switch turned on and off while sync runs, with iCloud Drive on and off, across a relaunch and in an unsigned build).
- `scripts/test-entitlements.sh`: the release check below on stand-in apps and profiles.
- `scripts/build.sh` claims `icloud-services` CloudKit beside CloudDocuments when the profile allows
  it (the current Developer ID profile does: `icloud-services = *`), and `aps-environment` when the
  profile carries it (it does since 16 Dec 2026).

## Trying it on one Mac

Two copies of Cra on Victor's own Mac and Apple ID can sync with each other through CloudKit without touching his real
sync, which his released Cra keeps in the zone `CraSync` and the Documents container.

- **`CRA_SYNC_CLOUDKIT_ZONE=<name>`** (`CloudSyncZone`, CraCore) names another zone, with its own subscription
  (`cra-sync-changes-<name>`). Only 1 to 64 of `A-Z a-z 0-9 _ -`, not starting with `_`, and never `CraSync` in any case.
  Anything else (`CraSync Test`, `CraSync`, an empty value) is **invalid**, never a fall back to `CraSync`: that copy
  makes no CloudKit transport, "Sync with iCloud" can't turn on (`CloudSyncZone.invalidLine` says why, under the switch
  and in the launch log's `sync: zone=invalid` line), and `cra://debug?sync=` says `zone=invalid`
  (`CloudSyncZone.Setting`, CraCore).
- **A test zone never touches the Documents container.** With it, `copiesToDocuments` is false whatever iCloud Drive is
  (`CloudSyncRoute.choose(_:hasDriveIdentity:testZone:)`): nothing is copied there and nothing is taken from there, so a
  test bundle never reaches the folder the released Cra syncs from. A copy that names a test zone but has CloudKit off
  (no `CRA_SYNC_CLOUDKIT=1`, or a signature without the entitlement) can't turn "Sync with iCloud" on at all
  (`CloudSyncZone.withoutCloudKit`), rather than sync through that container.
- **`cra://debug?sync=deleteTestZone`** deletes the test zone and its subscription through the transport
  (`CloudSyncTransport.deleteZone()`) and forgets it in `cloud-sync.json` (`CloudSyncState.forgetDeletedTestZone`). It
  logs `sync deleteTestZone: deleted zone=<name> syncOn=<bool>`, or `refused: zone=CraSync is not a test zone` on a copy
  without the switch (`refused: zone=invalid` with an invalid one): it never deletes `CraSync`.

Steps:

1. Two copies of Cra signed with the Developer ID profile, which grants CloudKit (`scripts/build.sh` with the signing
   environment). Keep the bundle id `dk.kildahl.cra`: the profile and the container are for
   it. A Developer ID build uses the Production environment, so the record types must be deployed there first (Apple
   portal, step 4).
2. Launch each from a shell (`<copy>.app/Contents/MacOS/Cra`) with its own data folder outside `~/Documents` (https
   fails from a data folder there): `CRA_SYNC_CLOUDKIT=1 CRA_SYNC_CLOUDKIT_ZONE=CraSyncTest
   CRA_DATA_DIR=/private/tmp/cra-sync-a CRA_SYNC_DEVICE=Test-A` for one, the same with `cra-sync-b` and `Test-B` for the
   other (`CRA_SYNC_DEVICE` tells the two apart: they share the Mac's name and hardware). Without `CRA_SYNC_CLOUDKIT=1`,
   turn on Settings ▸ Sync ▸ Sync through CloudKit in each instead.
3. `cra://debug?sync=check` in each: the log line must say `zone=CraSyncTest` and `copiesToDocuments=false`. Then turn
   on Settings ▸ Sync ▸ Sync with iCloud in both.
4. When done: turn sync off in both, then `cra://debug?sync=deleteTestZone` in one (the other's next round would make the
   zone again while its sync is on), and delete the two data folders.

## Rollout

1. **Next release: opt in.** Sync through CloudKit ships off by default. The reporter of #1670 (iCloud Drive off by
   MDM) turns it on and checks that his Macs sync; anyone else can too. Macs without it keep the Documents container, and
   a Mac with it and iCloud Drive on keeps that container in step (option A), so nobody's sync splits.
2. **A later release: the default.** CloudKit for every Mac, the switch gone, and the Documents path removed: the
   service's container code, `CloudSyncAvailability.documents`, and once older Cras are gone the take (option A).
3. **The iPhone reads the zone:** done (#2814, "The iPhone" above). The Documents copy can go once iPhone apps from
   before it are gone.

## Left to do

1. Done 16 Dec 2026: the Apple portal steps below (CloudKit and Push Notifications on the App ID, the profile with
   `icloud-services` `*` and `aps-environment`, installed locally and in the `MACOS_PROVISIONING_PROFILE` secret, the record
   types deployed to Production), and two Developer ID copies synced through real CloudKit ("Trying it on one Mac").
2. The reporter's check with the switch on (Rollout 1): two Macs on one Apple ID, one with iCloud Drive off, then a
   managed Mac.
3. Older Cra: done as option A above. An older Cra's changes reach the CloudKit Macs only through a Mac on CloudKit
   with iCloud Drive on; with every Mac's iCloud Drive off there is no container to meet in. Drop the take once older
   Cras are gone (and the copy once the iPhone reads the zone).
4. Drop the Documents copy once iPhone apps from before #2814 are gone (Rollout 3).
5. Rollout 2: CloudKit the default, the switch and the Documents path gone. `CRA_SYNC_CLOUDKIT` can go with the switch.

**The release check.** Every signed release (`CRA_RELEASE=1` with a signing identity), since any Mac can turn Sync
through CloudKit on: `scripts/build.sh` refuses a profile that doesn't grant CloudKit (`icloud-services` `*` or listing
`CloudKit`) and `aps-environment` (`scripts/check-cloudkit-profile.sh`), or no profile at all, and after signing reads
`codesign -d --entitlements :-` for both; `scripts/check-entitlements.sh`, which `scripts/release.sh` runs on the signed
app, checks the embedded profile and that the app claims CloudKit, `iCloud.dk.kildahl.cra` in
`icloud-container-identifiers` and `aps-environment` (`CloudSync.signedForCloudKit`'s test). Without them the switch would
ship greyed out for everyone. `CRA_SKIP_ENTITLEMENTS="<why>"` skips both, as it skips the rest of the entitlement check;
an ad-hoc run of the pipeline (no identity) isn't checked. `scripts/test-entitlements.sh` covers both on stand-in apps and
profiles.

## Apple portal (Victor)

On developer.apple.com, as the Account Holder:

1. **Identifiers → `dk.kildahl.cra` → Capabilities:** iCloud stays on with **Include CloudKit
   support** and container `iCloud.dk.kildahl.cra` (done 9 Nov 2026, docs/release.md). Tick
   **Push Notifications** (no certificate needed for CloudKit's silent pushes). Save.
2. **Profiles → the Developer ID profile for `dk.kildahl.cra` → Edit → Save**, download it, and
   check it carries both: `security cms -D -i Cra.provisionprofile | grep -A2 -E
   'icloud-services|aps-environment'` (`icloud-services` `*` or a list with `CloudKit`;
   `aps-environment` `production`). `security cms -D -i Cra.provisionprofile -o /tmp/p.plist &&
   scripts/check-cloudkit-profile.sh /tmp/p.plist` says the same, as a release with CloudKit on will.
3. **Replace the `MACOS_PROVISIONING_PROFILE` secret** (`base64 -i Cra.provisionprofile | pbcopy`).
4. **CloudKit Console** (icloud.developer.apple.com) → `iCloud.dk.kildahl.cra` → Development:
   add the record types `BundleFile` and `Manifest`, each with `path` and `hash` as **Encrypted String** fields (the
   Console's "Encrypted" type; a plain String field of the same name won't take an encrypted value) and `payload`
   (Asset), or let a development-signed build save once and they appear. No index is
   needed: the zone is read by change token. Then **Deploy Schema Changes** to Production. Developer
   ID builds use Production (`icloud-container-environment`), which saves only deployed types.
5. For the iPhone: nothing. Its profiles grant `icloud-services` `*` already, and it asks for no push.
