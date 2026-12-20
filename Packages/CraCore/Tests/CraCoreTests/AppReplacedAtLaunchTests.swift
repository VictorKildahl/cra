import Foundation
import Testing
@testable import CraCore

@Suite struct AppReplacedAtLaunchTests {
    /// Cra.app replaced while Cra starts: the engine's files are gone, so Cra waits for the new copy and opens it,
    /// rather than letting Chrome stop on its checks (crash report from 1.0.1).
    @Test(.bug(id: "crash-app-replaced-at-launch"))
    func anEngineGoneAtLaunchWaitsForTheNewCopyAndOpensIt() {
        #expect(AppReplacedAtLaunch.atLaunch(engineWhole: true, reopened: false) == .start)
        #expect(AppReplacedAtLaunch.atLaunch(engineWhole: false, reopened: false) == .wait)
        #expect(AppReplacedAtLaunch.whileWaiting(installedWhole: false, waited: 0) == .wait)
        #expect(AppReplacedAtLaunch.whileWaiting(installedWhole: false, waited: 29.9) == .wait)
        #expect(AppReplacedAtLaunch.whileWaiting(installedWhole: true, waited: 2) == .reopen)
        // An app that never comes back: Cra quits without starting Chrome.
        #expect(AppReplacedAtLaunch.whileWaiting(installedWhole: false, waited: AppReplacedAtLaunch.patience) == .quit)
    }

    /// The copy Cra opened finds its engine gone again: it quits, so two copies never open each other in turn.
    @Test(.bug(id: "crash-app-replaced-at-launch"))
    func aReopenedCopyNeverOpensAnother() {
        #expect(AppReplacedAtLaunch.atLaunch(engineWhole: false, reopened: true) == .quit)
        #expect(AppReplacedAtLaunch.atLaunch(engineWhole: true, reopened: true) == .start)
    }

    /// Chrome's versioned folder for the running engine, and the one Current names for the copy that replaces it.
    @Test(.bug(id: "crash-app-replaced-at-launch"))
    func theFileLookedAtIsICUsDataInTheVersionedFolder() {
        let frameworks = "/Applications/Cra.app/Contents/Frameworks"
        #expect(AppReplacedAtLaunch.engineData(frameworks: frameworks, framework: "Cra Framework", version: "159.0.8154.108")
                == "/Applications/Cra.app/Contents/Frameworks/Cra Framework.framework/Versions/159.0.8154.108/Resources/icudtl.dat")
        #expect(AppReplacedAtLaunch.engineData(frameworks: frameworks, framework: "Cra Framework", version: nil)
                == "/Applications/Cra.app/Contents/Frameworks/Cra Framework.framework/Versions/Current/Resources/icudtl.dat")
    }
}
