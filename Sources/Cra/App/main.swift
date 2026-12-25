import AppKit
import CraEngine

/// Tells the shown tooltip of each key press before anything takes it (#2154). During a custom full-screen entry, delivers
/// typing to the new bar's field editor before AppKit can discard it on the way to the key window (#1318).
@objc(CraBrowserApplication)
final class CraBrowserApplication: CraApplication {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown { ArcTooltipController.shared.keyDown(event) }
        // The bar drawn in its browser window (#1927) has the keys there: the event is the browser window's.
        if event.type == .keyDown, isActive,
           let panel = event.overlayOrWindow as? CommandBarPanel, panel.isKeyWindow,
           let host = panel.parent?.windowController as? MainWindowController,
           host.acceptsEarlyTyping, host.openCommandPanel === panel,
           event.modifierFlags.isDisjoint(with: [.command, .control, .function]), event.characters?.isEmpty == false,
           let editor = panel.firstResponder as? NSTextView, editor.isFieldEditor {
            if let window = panel.hostWindow { window.sendEvent(event) } else { panel.sendEvent(event) }
            return
        }
        super.sendEvent(event)
    }
}

// Bare `Cra --help` / `Cra -h` prints usage and exits before reserving descriptors, launching AppKit, or replacing a running copy.
if let usage = AppLaunchHelp.response(for: CommandLine.arguments) {
    _ = MCPConnection.write(Data(usage.utf8), to: STDOUT_FILENO)
    exit(0)
}

// A web app's launcher that started this Cra names the data folder its app belongs to (#2072): a copy of Cra on a folder
// of its own comes back on that folder, not on the default one, before anything reads the data folder.
if let folder = WebAppLaunch.dataFolder(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment,
                                        defaultFolder: AppPaths.defaultSupportDir.path)
    ?? HeadlessLaunch.dataFolder(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment,
                                 defaultFolder: AppPaths.defaultSupportDir.path) {
    setenv("CRA_DATA_DIR", folder, 1)
}
if CommandLine.arguments.dropFirst().first == ChromiumFilterLists.origin { ChromiumFilterLists.watch() }
// Chromium's DevTools pipe (extension buttons' popups) can only use descriptors 3 and 4: hold them before AppKit
// or anything else opens a file, and let go just before Chromium starts (#752).
let pipeDescriptorsAtLaunch = DevToolsPipeDescriptors.reserve()
// Scenario launch-opens-files: a thread that opens and closes files until Chromium is up, as icons read in the
// background do (crash-launch-pipe-race).
if ProcessInfo.processInfo.environment["CRA_TEST_LAUNCH_FILES"] == "1" {
    Thread.detachNewThread {
        let end = Date().addingTimeInterval(10)
        while Date() < end {
            let fds = (0..<4).map { _ in open("/etc/hosts", O_RDONLY) }
            usleep(200)
            for fd in fds where fd >= 0 { close(fd) }
        }
    }
}

// A staged update run once before it is installed, so macOS has checked the new bundle by the
// time the user starts it (UpdatePrewarm). Nothing else of Cra runs; the exit status says whether
// macOS let this copy load Cra Framework (crash-update-relaunch-library-denied).
if ProcessInfo.processInfo.environment[UpdatePrewarm.environmentKey] == "1" { exit(StagedUpdateFiles.prewarmStatus()) }

switch MCPCommandLine.bridgeLaunch(arguments: CommandLine.arguments) {
case .connect(let path, let replOnly):
    MCPConnection.bridge(path: path, replOnly: replOnly)
case .usage(let message):
    _ = MCPConnection.write(Data((message + "\n").utf8), to: STDERR_FILENO)
    exit(MCPCommandLine.Exit.usage.rawValue)
case .notBridge:
    break
}
// The agent tools from a shell, one command per connection (MCPCommandLine), on the browser's own socket.
if CommandLine.arguments.count >= 2, CommandLine.arguments[1] == "--cli" {
    MCPConnection.command(Array(CommandLine.arguments.dropFirst(2)),
                          path: AppPaths.file("mcp.sock").path,
                          readOnlyPath: { AppPaths.readOnlyFile("mcp.sock").path })
}

// `Cra 'ext+container:…'` from a shell (#1716): handed to Cra through macOS, as `open` would, before anything of Cra starts.
ContainerLinkOpen.handOverFromCommandLine(Array(CommandLine.arguments.dropFirst()))

// Headless only runs on a data folder of its own, never on the user's logins (HeadlessLaunch.refusal, #2658). Before
// anything is made in the folder.
if let refusal = HeadlessLaunch.refusal(headless: HeadlessLaunch.isHeadless(arguments: CommandLine.arguments),
                                        dataFolder: AppPaths.readOnlyFile("Chromium").deletingLastPathComponent(),
                                        chromiumFolder: AppPaths.readOnlyChromiumFolder(),
                                        defaultFolder: AppPaths.defaultSupportDir, keychainMarker: SafeStorage.markerName) {
    _ = MCPConnection.write(Data(refusal.message.utf8), to: STDERR_FILENO)
    exit(1)
}

MainActor.assumeIsolated {
    // Start-up phases count from here, before AppDelegate decodes the data folder's files.
    AutoFillHeuristics.install()
    Perf.launch()
    // Cra's own text in the Mac's language (#240), before the first menu or window is made.
    CraLocalization.installAtLaunch()
    // Order matters: the bridge's NSApplication (CraApplication) must exist before Chromium
    // initializes, and Chromium must be initialized before any browser is made.
    let app = CraBrowserApplication.shared
    // An installed site's app opened on its own runs with no Dock icon (#2334), and a headless Chromium launch stays
    // prohibited so it never appears in the Dock or steals focus. Set before AppKit finishes launching.
    let isHeadless = HeadlessLaunch.isHeadless(arguments: CommandLine.arguments)
    switch HeadlessLaunch.activationPolicyAtLaunch(headless: isHeadless,
                                                   startedByAppLauncher: WebAppLaunch.startedByLauncher(arguments: CommandLine.arguments)) {
    case .regular: break
    case .accessory: app.setActivationPolicy(.accessory)
    case .prohibited: app.setActivationPolicy(.prohibited)
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    // And stays Cra's: Chrome's AppController, made on first use, would take it (#2069).
    ChromeAppController.keepOut()
    Perf.phase("storeLoaded")

    if HeadlessLaunch.enablesDesktopServices(headless: isHeadless) {
        // The newest copy of Cra runs: an older install opens a newer one, and an older
        // Cra holding the profile quits rather than receiving this launch (NewestCopy).
        NewestCopy.openNewerInstalledCopy()
        NewestCopy.replaceOlderRunningCopy()

        // The icon picked in Settings, before the Dock first shows the running app.
        AppIconManager.shared.applyAtLaunch()
    }

    // Passwords and cookies staged by the import go into the profile while no
    // Chromium has it open: before initializing, and only when no other Cra runs.
    // The run loop has not started, so the list can still hold a Cra that just quit.
    let me = ProcessInfo.processInfo.processIdentifier
    // No other Cra runs at all: Cra's Keychain item and the performance recorder are the Mac's, not a folder's.
    let noOtherCra = !NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains(where: { $0.processIdentifier != me && kill($0.processIdentifier, 0) == 0 })
    // No other Cra has this data folder open (Chromium's profile lock in it): another Cra with a folder of its own,
    // such as a test copy while the installed Cra runs, leaves it to this one (DataFolderOwner, #299).
    let lock = AppPaths.chromiumCache.appendingPathComponent("SingletonLock").path
    let lockTarget = try? FileManager.default.destinationOfSymbolicLink(atPath: lock)
    var hostBytes = [CChar](repeating: 0, count: 256)
    let host = gethostname(&hostBytes, hostBytes.count) == 0 ? String(cString: hostBytes) : ""
    let profileIsFree = DataFolderOwner.isFree(lockTarget: lockTarget, host: host, me: me) { kill($0, 0) == 0 }
    CraLog.startSession(owner: profileIsFree)
    // Cookies and passwords move from the mock keychain to Cra's Keychain item first,
    // staged imports included, so everything below writes with the key Chromium reads.
    SafeStorage.prepare(profileIsFree: profileIsFree && noOtherCra && !isHeadless)
    if profileIsFree {
        let profile = AppPaths.chromiumCache.appendingPathComponent("Default", isDirectory: true)
        if CredentialImport.hasPending { CredentialImport.applyPending(root: AppPaths.chromiumCache) }
        CredentialImport.repairImportedCookies(profileDir: profile)
        for folder in ProfileCleanup.chromiumFolders {
            CredentialImport.repairImportedLogins(profileDir: AppPaths.chromiumCache.appendingPathComponent(folder, isDirectory: true))
        }
        // WebKit's data for a deleted profile goes with its Chromium folder (PageEngines).
        ProfileCleanup.removed = { name in
            MainActor.assumeIsolated {
                WebKitStores.removeProfile(folderName: name)
                BoostZoomStore.shared.removeProfile(folderName: name)
            }
        }
        ProfileCleanup.run()
        // Agents' empty profiles (tab_open clean=true) from an earlier run: Chromium held them open until it quit.
        ProfileCleanup.remove(MCPCleanProfile.leftovers(in: ProfileCleanup.chromiumFolders))
    }

    // Claude in Chrome pauses while only some profiles are open to agents (Discussion #1183).
    NativeMessagingHosts.setProfileAccess(MCPServer.shared.profileAccess)
    NativeMessagingHosts.link(into: AppPaths.chromiumCache)

    let extensions = ExtensionStore.loadList(profileIsFree: profileIsFree)
    var paths = extensions.paths
    var scopes = extensions.profiles
    if profileIsFree {
        do {
            paths.append(try ChromiumFilterLists.install())
            scopes = scopes.map { $0 + ",*" }
        } catch { CraLog.note("network filter setup failed: " + error.localizedDescription) }
    }
    CraEngineRuntime.setExtensionPaths(paths, profiles: scopes)
    if let p = extensions.profiles { CraLog.note("extension profiles: \(p)") }

    // Chromium's language follows macOS as in Chrome and Arc: it picks the voice for speech
    // without a lang (#167), Chromium's own pages and dialogs, and pages' default date format.
    let framework = EngineFramework.bundleURL
    let locale = ChromiumLocale.pick(available: framework.flatMap { Bundle(url: $0) }?.localizations ?? [],
                                     preferredLanguages: Locale.preferredLanguages)
    CraLog.note("chromium locale: \(locale ?? "en-US (default)") for \(Locale.preferredLanguages.prefix(3).joined(separator: ","))")
    // macOS's own parts of Cra (open and save panels, the menu items it adds) take the bundle's language: one of
    // Chromium's, which Info.plist declares as Arc's bundle does (#2077, bundle-language scenario).
    CraLog.note("bundle language: \(Bundle.main.preferredLocalizations.first ?? "-")")
    CraLog.note("cra language: \(L10n.language)\(L10n.catalog.rejected.isEmpty ? "" : ", \(L10n.catalog.rejected.count) translations left out")")
    let useChromeStyle = ProcessInfo.processInfo.environment["CRA_CHROME_STYLE"] == "1"
    // Given up last, right before the pipe is made (as runMessageLoop starts).
    let takesHolds = CraEngineRuntime.responds(to: #selector(CraEngineRuntime.takesHeldPipeDescriptors)) && CraEngineRuntime.takesHeldPipeDescriptors()
    let freed = DevToolsPipeDescriptors.handOver(engineTakesHolds: takesHolds)
    CraLog.note(DevToolsPipeDescriptors.logLine(found: pipeDescriptorsAtLaunch, freed: freed))
    // Cra.app replaced while this Cra started: the new copy opens instead of Chrome stopping on its files.
    ReplacedAtLaunch.check()
    // The everyday profile takes no --remote-debugging switch (ChromiumArguments). CRA_TEST_EVERYDAY_PROFILE=1 has a
    // scenario's folder count as that profile; nothing makes the everyday one count as another.
    let everydayProfile = HeadlessLaunch.isEverydayProfile(chromiumFolder: AppPaths.chromiumCache, defaultFolder: AppPaths.defaultSupportDir)
        || ProcessInfo.processInfo.environment["CRA_TEST_EVERYDAY_PROFILE"] == "1"
    let chromiumArguments = ChromiumArguments.forChromium(ProcessInfo.processInfo.arguments, everydayProfile: everydayProfile)
    if !chromiumArguments.leftOut.isEmpty {
        // Engine -28 and later.
        if CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setArguments(_:))) { CraEngineRuntime.setArguments(chromiumArguments.kept) }
        CraLog.note("launch: left out on the everyday profile: \(chromiumArguments.leftOut.joined(separator: " "))")
    }
    let started = CraEngineRuntime.initialize(withCachePath: AppPaths.chromiumCache.path,
                                           userAgentProduct: "",
                                           logPath: AppPaths.log.path,
                                           locale: locale,
                                           useChromeStyle: useChromeStyle,
                                           useMockKeychain: isHeadless || !SafeStorage.usesKeychain)
    // Chromium didn't start: another Cra is running and got our command line (just activate it), or it failed.
    @MainActor func didNotStart() -> Never {
        // Chromium reports a launch it handed over as a plain success (ChromeMain), so the folder's lock says it.
        let other = DataFolderOwner.other(lockTarget: try? FileManager.default.destinationOfSymbolicLink(atPath: lock),
                                          host: host, me: me) { kill($0, 0) == 0 }
        let notified = other != nil || CraEngineRuntime.anotherInstanceWasNotified()
        switch HeadlessLaunch.startupFailureAction(headless: isHeadless, anotherInstanceWasNotified: notified) {
        case .activateOtherInstanceAndExit:
            CraLog.note("launch: handed to the Cra on this data folder, pid \(other ?? 0)")
            CraLog.flush()
            other.flatMap { NSRunningApplication(processIdentifier: $0) }?.activate()
            exit(0)
        case .showModalAndExit:
            let alert = AppDialog(title: L10n.tr("Cra could not start Chromium"),
                                  message: L10n.tr("Chromium failed to initialize. See \(AppPaths.log.path)."))
            alert.runModal()
            exit(1)
        case .exitQuietly(let code):
            let message = notified
                ? "Cra headless: another instance already owns this profile (\(AppPaths.chromiumCache.path)).\n"
                : "Cra headless: Chromium failed to initialize. See \(AppPaths.log.path).\n"
            CraLog.note(message.trimmingCharacters(in: .newlines))
            CraLog.flush()
            _ = MCPConnection.write(Data(message.utf8), to: STDERR_FILENO)
            exit(code)
        }
    }
    if !started { didNotStart() }

    // Once Chromium is up, inside runMessageLoop.
    var ready = false
    CraEngineRuntime.whenReady {
        ready = true
        ChromiumFilterLists.finishStartupProfileInstall()
        ChromiumBluetoothCache.install()
        ChromiumHistorySwipe.install()
        ChromiumQuitCancel.install { delegate.quitWasCancelled() }

        // Only now: the "another Cra is running" and failed-start exits above leave no session marker.
        Perf.phase("chromiumStarted")
        let info = Bundle.main.infoDictionary
        // Spelled out with their types: as one interpolated expression this line took the compiler about a second, on
        // every build (main.swift's top-level code is type-checked whenever the module is).
        let shortVersion: String = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let bundleVersion: String = info?["CFBundleVersion"] as? String ?? "?"
        let recording: Bool = PerfSessionRules.recording(setting: delegate.store.settings.perfRecording,
                                                         environment: ProcessInfo.processInfo.environment)
        PerfRecorder.configure(owner: profileIsFree && noOtherCra && !isHeadless,
                               recording: recording,
                               config: .init(folder: AppPaths.file("Perf"), chromiumFolder: AppPaths.chromiumCache),
                               craVersion: "\(shortVersion) (\(bundleVersion))",
                               chromiumVersion: CraEngineRuntime.chromiumVersion(), onboarding: delegate.needsOnboarding)

        // Belt and braces: Chromium's run loop drives NSApplication and should call
        // applicationDidFinishLaunching, but bootstrapping is idempotent either way.
        DispatchQueue.main.async { delegate.bootstrapIfNeeded() }
        HitchMonitor.startIfRequested()
    }
    // Chromium features for this macOS (ChromiumStartFeatures): no occlusion checker on 27 (#848), macOS's share
    // picker from 15 (#1194), installed sites' notifications under their own icons (#2071),
    // extensions out of the background (#2499).
    let productVersion: String = {
        var size = 0
        guard sysctlbyname("kern.osproductversion", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osproductversion", &bytes, &size, nil, 0) == 0 else { return "" }
        return String(cString: bytes)
    }()
    let macOS = ChromiumStartFeatures.macOSMajor(environment: ProcessInfo.processInfo.environment,
                                                 actual: ChromiumStartFeatures.major(productVersion: productVersion)
                                                     ?? ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    // Page banners on UNUserNotificationCenter only where macOS can name the app: elsewhere it raises and Cra ends.
    let notificationsUsable = ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: Bundle.main.bundleIdentifier,
                                                                             bundlePath: Bundle.main.bundlePath)
    if !notificationsUsable { CraLog.note("Notifications: macOS can't read Cra's bundle identifier; page banners are off") }
    CraEngineRuntime.setEnabledFeatures(ChromiumStartFeatures.launch(macOSMajor: macOS, notificationCenterUsable: notificationsUsable))
    CraEngineRuntime.runMessageLoop()
    if !ready { didNotStart() }
    PerfRecorder.quit()
    // A log that ends without this line ended in a crash or a forced quit.
    CraLog.note("Cra quits")
    CraLog.flush()
    delegate.applicationWillShutdown()
    CraEngineRuntime.shutdown()
}
