import CraCore
import Foundation
import Testing

/// The installed sites' apps run on their own, as Safari's web apps do (#2334, Victor's choice): quitting Cra leaves an
/// open app running, Cra stays with no Dock icon until the last app closes, and an app opened on its own starts Cra
/// without a Dock icon.
struct WebAppsAloneTests {

    /// The quits a person gives Cra keep an open app running; without an app open they quit as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func aQuitWithAnAppOpenStaysForTheApps() {
        for source: MenuBarMode.QuitSource in [.appMenu, .dock, .agentsDone] {
            #expect(MenuBarMode.outcome(enabled: false, source: source, appsOpen: true) == .stayForApps)
            #expect(MenuBarMode.outcome(enabled: false, source: source, appsOpen: false) == .quit)
        }
    }

    /// A logout, a script, the updater, a newer copy of Cra and the menu bar item's Quit still quit, apps and all; and
    /// once the apps have closed, the quit Cra stayed for goes through.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func logoutUpdatesAndTheMenuBarItemStillQuit() {
        for source: MenuBarMode.QuitSource in [.appleEvent, .relaunch, .menuBarItem, .appsClosed] {
            #expect(MenuBarMode.outcome(enabled: false, source: source, appsOpen: true) == .quit)
            #expect(MenuBarMode.outcome(enabled: true, source: source, appsOpen: true) == .quit)
        }
    }

    /// "Keep Cra in the menu bar" keeps Cra running anyway: ⌘Q stays in the menu bar, apps open or not (#231).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func theMenuBarSettingStillWinsForCommandQ() {
        #expect(MenuBarMode.outcome(enabled: true, source: .appMenu, appsOpen: true) == .stayInMenuBar)
        #expect(MenuBarMode.outcome(enabled: true, source: .appMenu, appsOpen: false) == .stayInMenuBar)
        // The Dock's Quit wasn't Cra's own Quit for the menu bar, and isn't now: with an app open it stays for it.
        #expect(MenuBarMode.outcome(enabled: true, source: .dock, appsOpen: false) == .quit)
        #expect(MenuBarMode.outcome(enabled: true, source: .dock, appsOpen: true) == .stayForApps)
    }

    /// The Dock's Quit is told apart from the other quit Apple Events by who sent it and by its missing reason.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func theDocksQuitIsToldApart() {
        #expect(MenuBarMode.appleEventSource(senderBundleID: "com.apple.dock", hasQuitReason: false) == .dock)
        // A logout or shutdown (the Dock can pass one on, with its reason) and anyone else's quit.
        #expect(MenuBarMode.appleEventSource(senderBundleID: "com.apple.dock", hasQuitReason: true) == .appleEvent)
        #expect(MenuBarMode.appleEventSource(senderBundleID: "com.apple.loginwindow", hasQuitReason: true) == .appleEvent)
        #expect(MenuBarMode.appleEventSource(senderBundleID: "dk.kildahl.cra", hasQuitReason: false) == .appleEvent)
        #expect(MenuBarMode.appleEventSource(senderBundleID: "com.apple.ScriptEditor2", hasQuitReason: false) == .appleEvent)
        #expect(MenuBarMode.appleEventSource(senderBundleID: nil, hasQuitReason: false) == .appleEvent)
    }

    /// The Dock's Quit asks nothing, as before; only a running download stops it to ask, and the same for the quit
    /// that follows the last app closing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func theNewQuitsAskOnlyAboutDownloads() {
        for source: MenuBarMode.QuitSource in [.dock, .appsClosed] {
            #expect(QuitPrompt.on(source: source, downloadsRunning: false, warnBeforeQuitting: true) == QuitPrompt.none)
            #expect(QuitPrompt.on(source: source, downloadsRunning: true, warnBeforeQuitting: true) == .downloadsInProgress)
        }
    }

    /// Cra quits once the last app closes only when it was there for the apps alone.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func craQuitsWhenTheLastAppItStayedForCloses() {
        #expect(MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: true, heldBackForApp: false, windowsOpen: false))
        #expect(MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: false, heldBackForApp: true, windowsOpen: false))
        // Another app still open.
        #expect(!MenuBarMode.quitsWhenAppsClose(appsOpen: 1, stayingForApps: true, heldBackForApp: false, windowsOpen: false))
        // Cra in use (its browser windows up), in the menu bar by choice, or a window of its own on screen.
        #expect(!MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: false, heldBackForApp: false, windowsOpen: false))
        #expect(!MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: true, heldBackForApp: false, windowsOpen: true))
        #expect(!MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: false, heldBackForApp: true, windowsOpen: true))
    }

    /// An app opened on its own starts Cra with no Dock icon; every other start has one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func anAppsLauncherStartsCraWithoutADockIcon() {
        #expect(!MenuBarMode.showsInDockAtLaunch(startedByAppLauncher: true))
        #expect(MenuBarMode.showsInDockAtLaunch(startedByAppLauncher: false))
        #expect(!MenuBarMode.showsInDockAtLaunch(startedByAppLauncher: WebAppLaunch.startedByLauncher(arguments: WebAppLaunchTests.launcherArguments)))
    }

    /// The apps' launchers are told by their bundle identifiers, Chrome's `<browser>.app.<app id>`.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func theAppsLaunchersAreToldByBundleIdentifier() {
        let cra = "dk.kildahl.cra"
        #expect(WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.app.mdpkiolbdkhdjpekfbkbmhigcaggjagi", craBundleID: cra))
        #expect(WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.app.Profile-1-mdpkiolbdkhdjpekfbkbmhigcaggjagi", craBundleID: cra))
        #expect(!WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra", craBundleID: cra))
        #expect(!WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.app.", craBundleID: cra))
        #expect(!WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.helper", craBundleID: cra))
        // Chrome's own apps, and another copy of Cra's (a test copy under its own identifier).
        #expect(!WebAppLaunch.isAppLauncher(bundleID: "com.google.Chrome.app.mdpkiolbdkhdjpekfbkbmhigcaggjagi", craBundleID: cra))
        #expect(!WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.test.app.abc", craBundleID: cra))
        #expect(!WebAppLaunch.isAppLauncher(bundleID: nil, craBundleID: cra))
    }

    /// A launcher belongs to the data folder its Info.plist names: another Cra under the same identifier on its own
    /// folder (a test copy) doesn't count this one's apps, nor this one its.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func aLauncherCountsOnlyForItsOwnDataFolder() {
        let cra = "dk.kildahl.cra", id = "dk.kildahl.cra.app.Default-mdpkiolbdkhdjpekfbkbmhigcaggjagi"
        let chromium = "/Users/me/Library/Application Support/Cra/Chromium"
        let own = chromium + "/Default/Web Applications/_crx_mdpkiolbdkhdjpekfbkbmhigcaggjagi"
        #expect(WebAppLaunch.userDataFolder(ofLauncherAppFolder: own) == chromium)
        #expect(WebAppLaunch.isAppLauncher(bundleID: id, craBundleID: cra, launcherAppFolder: own, chromiumFolder: chromium))
        #expect(WebAppLaunch.isAppLauncher(bundleID: id, craBundleID: cra, launcherAppFolder: own, chromiumFolder: chromium + "/"))
        let copy = "/tmp/cra-copy/Chromium/Default/Web Applications/_crx_mdpkiolbdkhdjpekfbkbmhigcaggjagi"
        #expect(!WebAppLaunch.isAppLauncher(bundleID: id, craBundleID: cra, launcherAppFolder: copy, chromiumFolder: chromium))
        // A launcher that names no folder counts by its identifier alone.
        #expect(WebAppLaunch.isAppLauncher(bundleID: id, craBundleID: cra, launcherAppFolder: nil, chromiumFolder: chromium))
    }

    /// A Cra an app's launcher started, with "Keep Cra in the menu bar" on, stays in the menu bar once the app closes; one
    /// the person quit from the Dock goes all the same.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func theMenuBarSettingKeepsACraAnAppStarted() {
        #expect(!MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: false, heldBackForApp: true, windowsOpen: false, keepInMenuBar: true))
        #expect(MenuBarMode.quitsWhenAppsClose(appsOpen: 0, stayingForApps: true, heldBackForApp: false, windowsOpen: false, keepInMenuBar: true))
    }

    /// A launcher Chrome runs in the background to post a site's notification is no open app: Cra would wait for it hidden.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func aLauncherWithNoDockIconIsNoOpenApp() {
        #expect(WebAppLaunch.isOpenApp(hasDockIcon: true))
        #expect(!WebAppLaunch.isOpenApp(hasDockIcon: false))
    }

    /// ⌘Q that leaves Cra running for an app asks as a quit does: Warn before quitting, and an incognito window's running
    /// download, which ends with its session. The other downloads go on. A hidden Cra an agent opened never asks.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func aQuitThatStaysForAnAppAsksFirst() {
        #expect(QuitPrompt.beforeStayingForApps(source: .appMenu, incognitoDownloadsRunning: false, warnBeforeQuitting: true) == .confirmQuit)
        #expect(QuitPrompt.beforeStayingForApps(source: .appMenu, incognitoDownloadsRunning: false, warnBeforeQuitting: false) == QuitPrompt.none)
        #expect(QuitPrompt.beforeStayingForApps(source: .dock, incognitoDownloadsRunning: false, warnBeforeQuitting: true) == QuitPrompt.none)
        #expect(QuitPrompt.beforeStayingForApps(source: .appMenu, incognitoDownloadsRunning: true, warnBeforeQuitting: false) == .downloadsInProgress)
        #expect(QuitPrompt.beforeStayingForApps(source: .dock, incognitoDownloadsRunning: true, warnBeforeQuitting: false) == .downloadsInProgress)
        #expect(QuitPrompt.beforeStayingForApps(source: .agentsDone, incognitoDownloadsRunning: true, warnBeforeQuitting: true) == QuitPrompt.none)
    }

    /// A hidden Cra with no Dock icon that macOS unhides (as it finishes launching, Show All in another app) keeps its
    /// browser windows back; with an icon, the person clicked it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func unhidingWithNoDockIconShowsNoBrowser() {
        #expect(!WebAppLaunch.unhidingShowsBrowser(hasDockIcon: false))
        #expect(WebAppLaunch.unhidingShowsBrowser(hasDockIcon: true))
    }

    /// The one file Cra reads to tell its own apps from another Cra's is the launcher's Info.plist, and only in an
    /// Applications folder: in a folder macOS protects that read would ask "Cra would like to access files in your
    /// Documents folder". A launcher moved there is counted without being read.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2334")) func launchersAreReadOnlyInApplicationsFolders() {
        for path in ["/Users/me/Applications/Cra Apps.localized/Fixture App.app", "/Applications/Fixture App.app",
                     "/private/tmp/home/Applications/Cra Apps.localized/Fixture App.app"] {
            #expect(WebAppLaunch.readsInfo(ofLauncherAt: path), "\(path)")
        }
        for path in ["/Users/me/Desktop/Fixture App.app", "/Users/me/Documents/Fixture App.app", "/Users/me/Downloads/Fixture App.app",
                     "/Users/me/Documents/Applications/Fixture App.app", "/Volumes/Disk/Applications/Fixture App.app",
                     "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Applications/Fixture App.app",
                     "/Users/me/Applications/../Desktop/Fixture App.app", "/Users/me/Fixture App.app", ""] {
            #expect(!WebAppLaunch.readsInfo(ofLauncherAt: path), "\(path)")
        }
        #expect(WebAppLaunch.isAppLauncher(bundleID: "dk.kildahl.cra.app.abc", craBundleID: "dk.kildahl.cra", launcherAppFolder: nil,
                                           chromiumFolder: "/Users/me/Library/Application Support/Cra/Chromium"))
    }
}
