import Foundation

/// When the first Safe Browsing list update after a launch goes out (Sources/CraEngine/CraSafeBrowsingUpdate.h, built
/// into Chrome's framework by safe-browsing-launch-update.patch). Every Cra shares one API key's daily quota.
@main
enum SafeBrowsingUpdateTests {
    private static var checks = 0
    private static let minute: Int64 = 60 * 1000
    private static let hour: Int64 = 60 * minute
    private static let now: Int64 = 1_797_000_000_000  // 9 Dec 2026, in milliseconds since 1970
    private static let launch: Int64 = 3 * minute  // Chrome's own wait after a launch: 1-5 minutes

    private static func expect(_ value: Bool, _ message: String) {
        checks += 1
        if !value { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    private static func delay(lastUpdate: Int64, listMissing: Bool = false) -> Int64 {
        CraSafeBrowsingFirstUpdateDelayMs(launch, now, lastUpdate, listMissing ? 1 : 0)
    }

    // promise: #1444
    /// A relaunch soon after an update doesn't update again: it waits until a day after the last one, so an install
    /// costs about one update a day however often Cra restarts (a quit, a crash, a Sparkle update).
    private static func aLaunchWithinADayWaitsForTheRestOfIt() {
        expect(delay(lastUpdate: now - hour) == 23 * hour, "updated an hour ago: next in 23 h, got \(delay(lastUpdate: now - hour) / minute) min")
        expect(delay(lastUpdate: now) == 24 * hour, "updated just now: next in 24 h")
        expect(delay(lastUpdate: now - 20 * hour) == 4 * hour, "updated 20 h ago: next in 4 h")
        // The last minutes of the day still get Chrome's own few minutes, never less.
        expect(delay(lastUpdate: now - 24 * hour + minute) == launch, "a minute of the day left: Chrome's 3 min")
    }

    // promise: #1444
    /// Lists a day old or older, or never updated, update a few minutes after launch, as in Chrome.
    private static func staleOrUnknownListsUpdateAtLaunch() {
        expect(delay(lastUpdate: now - 24 * hour) == launch, "a day old: Chrome's 3 min")
        expect(delay(lastUpdate: now - 30 * 24 * hour) == launch, "a month old: Chrome's 3 min")
        expect(delay(lastUpdate: 0) == launch, "never updated: Chrome's 3 min")
        expect(delay(lastUpdate: -5) == launch, "nonsense time: Chrome's 3 min")
    }

    // promise: #1444
    /// A last update in the future means the clock went back (or the time is wrong): it can't say the lists are
    /// fresh, so the launch updates rather than waiting up to a day or more.
    private static func aLastUpdateInTheFutureUpdatesAtLaunch() {
        expect(delay(lastUpdate: now + minute) == launch, "a minute ahead: Chrome's 3 min")
        expect(delay(lastUpdate: now + 48 * hour) == launch, "two days ahead: Chrome's 3 min, not three days")
    }

    // promise: #1444
    /// A list with nothing in it (reset after a bad checksum, or new and never updated) updates at launch however
    /// fresh the others are: the time of the last update says nothing about it.
    private static func aMissingListUpdatesAtLaunch() {
        expect(delay(lastUpdate: now - hour, listMissing: true) == launch, "updated an hour ago, a list missing: Chrome's 3 min")
        expect(delay(lastUpdate: now - hour, listMissing: false) == 23 * hour, "updated an hour ago, every list there: 23 h")
    }

    static func main() {
        aLaunchWithinADayWaitsForTheRestOfIt()
        staleOrUnknownListsUpdateAtLaunch()
        aLastUpdateInTheFutureUpdatesAtLaunch()
        aMissingListUpdatesAtLaunch()
        print("Safe Browsing launch update: \(checks) checks passed")
    }
}
