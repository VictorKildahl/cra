import CraCore
import Foundation
import Testing

/// Running a staged update once before it is installed, so its first launch skips macOS's check.
struct UpdatePrewarmTests {
    let id = "dk.kildahl.cra"
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func copy(_ path: String, _ version: String?, id: String? = "dk.kildahl.cra", at offset: TimeInterval = 0) -> UpdatePrewarm.Candidate {
        .init(path: path, version: version, bundleID: id, modified: t0.addingTimeInterval(offset))
    }

    @Test func picksTheStagedCopyOfThisUpdate() {
        let picked = UpdatePrewarm.pick([copy("/a/Cra.app", "0.1.40"), copy("/b/Cra.app", "0.1.42")], version: "0.1.42", bundleID: id)
        #expect(picked?.path == "/b/Cra.app")
    }

    @Test func newestWhenSparkleLeftSeveral() {
        let picked = UpdatePrewarm.pick([copy("/old/Cra.app", "0.1.42", at: 0), copy("/new/Cra.app", "0.1.42", at: 60)],
                                        version: "0.1.42", bundleID: id)
        #expect(picked?.path == "/new/Cra.app")
    }

    @Test func neverAnotherAppOrAnUnreadableCopy() {
        // Another app's bundle in the folder, or one whose Info.plist couldn't be read, never runs.
        #expect(UpdatePrewarm.pick([copy("/x/Other.app", "0.1.42", id: "com.example.other"), copy("/y/Cra.app", nil)],
                                   version: "0.1.42", bundleID: id) == nil)
        #expect(UpdatePrewarm.pick([], version: "0.1.42", bundleID: id) == nil)
    }

    @Test(.bug(id: "crash-update-relaunch-library-denied"))
    func helpersRunToo() {
        // Each helper app is its own program, checked on its first start; frameworks are not run.
        // They are in the framework's Helpers folder, beside Chrome's tools, which aren't run.
        let entries = ["Cra Helper (Aperitif Renderer).app", "Cra Helper (GPU).app", "Cra Helper.app",
                       "app_mode_loader", "chrome_crashpad_handler", "web_app_shortcut_copier"]
        let helpers = "Contents/Frameworks/Cra Framework.framework/Versions/Current/Helpers"
        #expect(UpdatePrewarm.helpersFolder == helpers)
        #expect(UpdatePrewarm.helperExecutables(helpersEntries: entries) == [
            "\(helpers)/Cra Helper (Aperitif Renderer).app/Contents/MacOS/Cra Helper (Aperitif Renderer)",
            "\(helpers)/Cra Helper (GPU).app/Contents/MacOS/Cra Helper (GPU)",
            "\(helpers)/Cra Helper.app/Contents/MacOS/Cra Helper",
        ])
        // Started without it, a helper would start a browser.
        #expect(UpdatePrewarm.helperArguments == ["--version"])
    }

    @Test func runsAtOnceThenEveryTwentyMinutes() {
        #expect(UpdatePrewarm.isDue(lastRun: nil, now: t0))
        #expect(!UpdatePrewarm.isDue(lastRun: t0, now: t0.addingTimeInterval(19 * 60)))
        #expect(UpdatePrewarm.isDue(lastRun: t0, now: t0.addingTimeInterval(20 * 60)))
    }

    @Test(.bug(id: "crash-update-relaunch-library-denied")) func aRefusedFrameworkIsNotWarm() {
        // The main program links Cra Framework weakly: a run whose framework macOS refused used to exit 0.
        #expect(UpdatePrewarm.outcome(exited: true, status: 0) == .warm)
        #expect(UpdatePrewarm.outcome(exited: true, status: UpdatePrewarm.frameworkRefusedStatus) == .refused)
        #expect(UpdatePrewarm.outcome(exited: false, status: 15) == .stopped)
        #expect(UpdatePrewarm.outcome(exited: true, status: 1) == .failed)
    }

    @Test(.bug(id: "crash-update-relaunch-library-denied")) func onlyAWarmRunKeepsTheStagedFiles() {
        // What macOS decided about the staged files goes to /Applications with them when Sparkle installs.
        #expect(!UpdatePrewarm.renewsFiles(after: .warm))
        #expect(UpdatePrewarm.renewsFiles(after: .refused))
        #expect(UpdatePrewarm.renewsFiles(after: .stopped))
        #expect(UpdatePrewarm.renewsFiles(after: .failed))
    }
}
