import AppKit
import ImageIO

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var openedURLs: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        openedURLs.append(contentsOf: urls)
    }
}

/// App policies tested without browser windows or Chromium.
@main
enum PolicyTests {
    private static var checks = 0

    @MainActor
    static func main() throws {
        extensionLaunch()
        extensionLaunchOnWebKitPage()
        extensionLaunchWithoutATab()
        devToolsToggle()
        sidebarWheel()
        sidebarPenPan()
        sidebarShiftWheel()
        pageContextMenuFocus()
        featureFlags()
        try mediaFolderScan()
        try mediaFolderWatch()
        copyWebAddress()
        try libraryFileCopy()
        liveScheduler()
        try webHandoff()
        try defaultBrowserPicker()
        try openWithPDF()
        try iPhoneDefaultBrowser()
        try iPhoneWebContentLoadsHTTP()
        try hardenedRuntimeAsChrome()
        print("Policies: \(checks) checks passed")
    }

    // promise: #746
    private static func sidebarWheel() {
        func event(_ unit: CGScrollEventUnit, x: Int32, y: Int32 = 0, phase: NSEvent.Phase = [],
                   momentum: Int64 = 0) -> NSEvent {
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return NSEvent(cgEvent: wheel)!
        }

        var wheel = WheelSpaceSwitch()
        // Smoothing divides a side-wheel flick into small, phase-less pixel events.
        let flick = event(.pixel, x: -5)
        let steps = (0..<3).compactMap { frame in
            flick.sidebarWheelLines.map { wheel.step(dx: $0, inverted: false, at: 1 + Double(frame) * 0.01) }
        }
        expect(steps == [0, 0, 1], "a smoothed sideways flick accumulates in lines and switches one space")
        expect(event(.line, x: 2).sidebarWheelLines == 2, "a line wheel keeps its distance and direction")
        expect(event(.pixel, x: 0, y: 5).sidebarWheelLines == nil, "vertical smoothing scrolls the list")
        expect(event(.pixel, x: 5, phase: .changed).sidebarWheelLines == nil, "the trackpad swipe owns its phases")
        expect(event(.pixel, x: 5, momentum: 1).sidebarWheelLines == nil, "momentum cannot start a wheel switch")
    }

    // promise: #1083
    /// A Wacom pen's Pan/Scroll: line-unit wheel events with a gesture phase page over the sidebar like a wheel,
    /// as they did up to 0.1.59; pixel events with a phase stay the trackpad swipe's.
    private static func sidebarPenPan() {
        func event(_ unit: CGScrollEventUnit, _ x: Int32, _ y: Int32, _ phase: NSEvent.Phase, _ momentum: Int64) -> NSEvent {
            let wheel = CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            return NSEvent(cgEvent: wheel)!
        }
        expect(event(.line, -3, 0, .began, 0).sidebarWheelLines == -3, "a pen pan's first event pages")
        expect(event(.line, 2, 0, .changed, 0).sidebarWheelLines == 2, "a pen pan's sideways drag pages")
        expect(event(.line, 0, 3, .changed, 0).sidebarWheelLines == nil, "a pen pan's vertical drag scrolls the list")
        expect(event(.pixel, 5, 0, .began, 0).sidebarWheelLines == nil, "a trackpad swipe keeps its phases")
    }

    // promise: #925
    private static func sidebarShiftWheel() {
        // Recent macOS versions turn a synthetic Shift wheel sideways before delivery.
        // Model the line event reported on macOS 15, where the vertical delta was left intact.
        final class VerticalWheel: NSEvent {
            var shift = false
            override var hasPreciseScrollingDeltas: Bool { false }
            override var scrollingDeltaX: CGFloat { 0 }
            override var scrollingDeltaY: CGFloat { -2 }
            override var modifierFlags: NSEvent.ModifierFlags { shift ? .shift : [] }
            override var phase: NSEvent.Phase { [] }
            override var momentumPhase: NSEvent.Phase { [] }
        }
        let wheel = VerticalWheel()
        expect(wheel.sidebarWheelLines == nil, "a plain vertical wheel scrolls the list")
        wheel.shift = true
        expect(wheel.sidebarWheelLines == -2, "Shift pages even when the wheel stays vertical")
    }

    @MainActor
    private static func webHandoff() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        expect((info?["NSUserActivityTypes"] as? [String])?.contains(NSUserActivityTypeBrowsingWeb) == true,
               "macOS can offer Cra for web Handoff")

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let receiver = AppDelegate()
        let delegate: NSApplicationDelegate = receiver
        let web = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        let other = NSUserActivity(activityType: "com.example.other")
        expect(delegate.application?(app, willContinueUserActivityWithType: web.activityType) == true, "accept a web Handoff")
        expect(delegate.application?(app, willContinueUserActivityWithType: other.activityType) == false, "decline unrelated activities")

        func resume(_ activity: NSUserActivity) -> Bool? {
            delegate.application?(app, continue: activity, restorationHandler: { _ in })
        }
        expect(resume(web) == false, "a missing webpage cannot be continued")
        web.webpageURL = URL(string: "https:/missing-host")
        expect(resume(web) == false, "a web address without a host is ignored")
        let urls = ["http://example.test/", "https://example.test/a%20b?q=1#part"].map { URL(string: $0)! }
        other.webpageURL = urls[0]
        expect(resume(other) == false, "a webpage on an unrelated activity is ignored")
        for url in urls {
            web.webpageURL = url
            expect(resume(web) == true, "continue a handed-off web page")
        }
        expect(receiver.openedURLs == urls, "only the accepted pages reach normal URL opening, once each and intact")
    }

    // promise: #452
    /// #452: System Settings ▸ Desktop & Dock ▸ Default web browser lists only the apps that open
    /// http and https links and both public.html and public.xhtml files (DesktopSettings.appex asks
    /// LSOpenWithMenuConstructor for that set). With public.html alone, Cra was missing from it.
    private static func defaultBrowserPicker() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let schemes = (info?["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        expect(schemes.contains("http") && schemes.contains("https"), "Cra opens http and https links")
        let types = (info?["CFBundleDocumentTypes"] as? [[String: Any]] ?? [])
            .filter { ($0["CFBundleTypeRole"] as? String) == "Viewer" }
            .flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        expect(types.contains("public.html"), "Cra views HTML files")
        expect(types.contains("public.xhtml"), "Cra views XHTML files, so the system's default browser picker lists it")
    }

    /// Finder's Open With lists Cra for a PDF, which opens in Chrome's PDF viewer, as a link from
    /// another app does. Cra is only an Alternate for it: Preview stays the PDF app a double-click opens.
    private static func openWithPDF() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let pdf = (info?["CFBundleDocumentTypes"] as? [[String: Any]] ?? [])
            .filter { ($0["LSItemContentTypes"] as? [String] ?? []).contains("com.adobe.pdf") }
        expect(pdf.count == 1, "Cra declares PDF documents once, so Open With lists it")
        expect(pdf.first?["CFBundleTypeRole"] as? String == "Viewer", "Cra only views PDFs")
        expect(pdf.first?["LSHandlerRank"] as? String == "Alternate", "Cra never takes over PDFs from Preview")
    }

    // promise: #1793
    /// #1793: 1.0.0 signed the app and every helper with CEF's cefclient set of hardened-runtime exceptions: JIT,
    /// unsigned executable memory, library validation off and DYLD environment variables, which let
    /// DYLD_INSERT_LIBRARIES load any library into Cra (r/browsers asked about it; Chrome, Crest and Ardia carry none
    /// of that). Signed as Chrome signs its own (chrome/installer/mac/signing/parts.py): no exception for the app, JIT
    /// for the Renderer and GPU helpers, library validation off for the plain helper alone, which loads the Widevine
    /// CDM Google signs (as Arc and Dia), and nothing for the Alerts helpers. scripts/check-hardened-runtime.sh holds a
    /// signed build to the same table.
    private static func hardenedRuntimeAsChrome() throws {
        func exceptions(_ path: String?) throws -> Set<String> {
            guard let path else { return [] }
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
            return Set(plist.filter { $0.key.hasPrefix("com.apple.security.cs.") && $0.value as? Bool == true }.map(\.key))
        }
        // The file scripts/build.sh signs a helper with, nil for none.
        func helperEntitlements(_ helper: String) throws -> String? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "scripts/helper-entitlements.sh")
            process.arguments = ["/Applications/Cra.app/Contents/Frameworks/Cra Framework.framework/Helpers/\(helper).app"]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let out = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let path = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? nil : path
        }
        let app = try exceptions("resources/Cra.entitlements")
        expect(app.isEmpty,
               "the app claims no hardened-runtime exception: no DYLD variables, unsigned memory, JIT or foreign libraries")
        let jit: Set = ["com.apple.security.cs.allow-jit"]
        let widevine: Set = ["com.apple.security.cs.disable-library-validation"]
        let helpers: [(String, Set<String>)] = [
            ("Cra Helper", widevine), ("Cra Helper (Aperitif)", widevine), ("Cra Helper (Plugin)", widevine),
            ("Cra Helper (Renderer)", jit), ("Cra Helper (GPU)", jit),
            ("Cra Helper (Aperitif Renderer)", jit), ("Cra Helper (Aperitif GPU)", jit),
            ("Cra Helper (Alerts)", []), ("Cra Helper (Aperitif Alerts)", []),
        ]
        for (helper, want) in helpers {
            let got = try exceptions(helperEntitlements(helper))
            expect(got == want, "\(helper) claims \(want.sorted()) as Chrome's does, not \(got.sorted())")
        }
    }

    // promise: #504 #536
    /// #504: iOS lists an app under Settings ▸ Apps ▸ Default Apps ▸ Browser App, and gives the
    /// app's own Settings page its "Default Browser App" row, only when the app is signed with
    /// Apple's managed `com.apple.developer.web-browser` entitlement (granted to the team 18 Nov
    /// 2026, request 2557T8YX24). Without it "Set Cra as Default Browser" led to a page with nothing
    /// to pick. Apple also asks for http and https in the Info.plist, and the entitlement rules out
    /// Universal Links (associated domains). #536: the same entitlement is what lets WebKit pass a
    /// site's passkey request to iOS; without it every passkey sign-in failed (PasskeyTests).
    private static func iPhoneDefaultBrowser() throws {
        let entitlementsData = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Cra.entitlements"))
        let entitlements = try PropertyListSerialization.propertyList(from: entitlementsData, format: nil) as? [String: Any]
        expect(entitlements?["com.apple.developer.web-browser"] as? Bool == true,
               "the iPhone app is signed as a web browser, so iOS lets people make it the default")
        expect(entitlements?["com.apple.developer.associated-domains"] == nil,
               "a default-browser app claims no Universal Links")
        let plist = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let schemes = (info?["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        expect(schemes.contains("http") && schemes.contains("https"), "the iPhone app opens http and https links")
    }

    // promise: #568
    /// #568: every http:// address opened as a blank white page on the iPhone. With no
    /// NSAppTransportSecurity entry iOS refuses plain-http loads in the web view too (error -1022).
    /// NSAllowsArbitraryLoadsInWebContent is Apple's key for browsers: it lets web views load http
    /// as Arc Search, Safari and Cra for Mac do, while the app's own requests stay under ATS. The
    /// broader NSAllowsArbitraryLoads would let those through as well, and iOS ignores the
    /// web-content key when it is set.
    private static func iPhoneWebContentLoadsHTTP() throws {
        let plist = try Data(contentsOf: URL(fileURLWithPath: "iOS/Support/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        let ats = info?["NSAppTransportSecurity"] as? [String: Any]
        expect(ats?["NSAllowsArbitraryLoadsInWebContent"] as? Bool == true, "the iPhone app's web views load http:// pages")
        expect(ats?["NSAllowsArbitraryLoads"] == nil, "the app's own requests stay https-only")
    }

    /// #41: a click never reaches an extension turned off in chrome://extensions (Chromium crashed
    /// on it). #22: nor one the page's profile doesn't have; that click does nothing.
    // promise: #22 #41
    private static func extensionLaunch() {
        typealias E = ExtensionLaunch.Extension
        let popup = E(id: "pop", popupPath: "popup.html", optionsPath: "options.html")
        let options = E(id: "opt", popupPath: nil, optionsPath: "settings.html")
        let bare = E(id: "bare")
        let off = E(id: "off", popupPath: "popup.html", enabled: false)
        let all = [popup, options, bare, off]
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: true) == .runAction, "with a page, Chrome runs the action")
        expect(ExtensionLaunch.decide("off", available: all, hasPage: true) == .nothing,
               "a click never reaches an extension turned off in chrome://extensions")
        expect(ExtensionLaunch.decide("off", available: all, hasPage: false) == .nothing, "not even without a page")
        expect(ExtensionLaunch.fallback(off) == .nothing, "nor when Chrome's action failed")
        expect(ExtensionLaunch.decide("gone", available: all, hasPage: true) == .nothing, "an extension of another profile does nothing")
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: false) == .popupWindow(url: "chrome-extension://pop/popup.html"),
               "no page: the popup page in its own window")
        expect(ExtensionLaunch.decide("opt", available: all, hasPage: false) == .openTab(url: "chrome-extension://opt/settings.html"),
               "no popup: the options page in a tab")
        expect(ExtensionLaunch.decide("bare", available: all, hasPage: false) == .openTab(url: "chrome://extensions/?id=bare"),
               "neither: Chrome's details page for it")
    }

    /// Discord #ideas 30 Nov (Macstein23): on a WebKit page (Safari's engine, docs/protected-media.md) Chrome can't
    /// run an action, but a popup still opens in a window of its own, so 1Password's can copy a login.
    private static func extensionLaunchOnWebKitPage() {
        typealias E = ExtensionLaunch.Extension
        let popup = E(id: "pop", popupPath: "popup.html", optionsPath: "options.html")
        let options = E(id: "opt", popupPath: nil, optionsPath: "settings.html")
        let off = E(id: "off", popupPath: "popup.html", enabled: false)
        let all = [popup, options, off]
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: true, onWebKitPage: true) == .popupWindow(url: "chrome-extension://pop/popup.html"),
               "WebKit page: the popup page in its own window, not Chrome's action")
        expect(ExtensionLaunch.decide("opt", available: all, hasPage: true, onWebKitPage: true) == .nothing,
               "WebKit page: an extension without a popup only acts on the page, so nothing opens")
        expect(ExtensionLaunch.decide("off", available: all, hasPage: true, onWebKitPage: true) == .nothing,
               "WebKit page: never an extension turned off")
        expect(ExtensionLaunch.runsOnWebKitPage(popup), "its button works on a WebKit page")
        expect(!ExtensionLaunch.runsOnWebKitPage(options), "without a popup its button dims there")
        expect(!ExtensionLaunch.runsOnWebKitPage(off), "and so does one turned off")
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: true) == .runAction, "a Chromium page still runs Chrome's action")
    }

    /// PR #1646 (golfettina): NordPass's popup asks for the active tab and closes at once in a window with none
    /// selected, so its button did nothing there. Without a tab its own page opens in a tab instead; with a tab,
    /// or in a private window, and for every other extension, nothing changes.
    private static func extensionLaunchWithoutATab() {
        typealias E = ExtensionLaunch.Extension
        let nordPass = E(id: "eiaeiblijfjekdanodkjadfinkhbfgcd", popupPath: "popup.html")
        let popup = E(id: "pop", popupPath: "popup.html")
        let all = [nordPass, popup]
        expect(ExtensionLaunch.decide(nordPass.id, available: all, hasPage: false, noTab: true)
               == .openTab(url: "chrome-extension://eiaeiblijfjekdanodkjadfinkhbfgcd/app.html"),
               "no tab: NordPass's own page in a tab, not its popup that closes itself")
        expect(ExtensionLaunch.decide(nordPass.id, available: all, hasPage: true, noTab: false) == .runAction,
               "with a tab NordPass runs Chrome's action")
        expect(ExtensionLaunch.decide(nordPass.id, available: all, hasPage: false, noTab: false)
               == .popupWindow(url: "chrome-extension://eiaeiblijfjekdanodkjadfinkhbfgcd/popup.html"),
               "a tab but no toolbar to hang from (or a private window): its popup in a window, as before")
        expect(ExtensionLaunch.decide("pop", available: all, hasPage: false, noTab: true) == .popupWindow(url: "chrome-extension://pop/popup.html"),
               "no tab: any other extension's popup still opens in a window of its own")
        let off = E(id: nordPass.id, popupPath: "popup.html", enabled: false)
        expect(ExtensionLaunch.decide(off.id, available: [off], hasPage: false, noTab: true) == .nothing,
               "never when NordPass is turned off")
    }

    // promise: #88 #138
    /// DevTools' toggle, and the developer bar's Console, Network and Inspect as Chrome runs them (#88).
    /// #138: the developer bar's Console and Network switch open DevTools to their panel and close
    /// them only when that panel already shows; a press while they open picks the panel.
    private static func devToolsToggle() {
        var t = DevToolsToggle()
        expect(t.toggle() == .show && t.state == .opening, "closed: a press opens")
        t.didOpen()
        expect(t.toggle() == .close && t.state == .closing(reopen: false), "open: a press closes")
        expect(t.toggle() == .none && t.state == .closing(reopen: true), "closing: a press is remembered, not sent")
        expect(t.toggle() == .none && t.state == .closing(reopen: false), "a third press takes it back")
        expect(t.didClose() == .none && t.state == .closed, "closed with nothing pending stays closed")
        _ = t.toggle()
        t.didOpen()
        _ = t.toggle()
        expect(t.show() == .none && t.state == .closing(reopen: true), "Inspect Element while closing waits for the close")
        expect(t.didClose() == .show && t.state == .opening, "and opens them once closed")
        t.didOpen()
        expect(t.show() == .show && t.state == .open, "Inspect Element on open DevTools moves them to the element")
        var external = DevToolsToggle()
        external.didOpen()
        expect(external.state == .open && external.toggle() == .close, "DevTools opened from Chromium's menu close on the next press")
        var userClosed = DevToolsToggle()
        _ = userClosed.toggle()
        userClosed.didOpen()
        expect(userClosed.didClose() == .none && userClosed.toggle() == .show, "closed from DevTools' own button: the next press opens")

        // The developer bar and ⌥⌘J/⌥⌘C (#88): Console and Network switch panels, close only their own (#138).
        var bar = DevToolsToggle()
        expect(bar.run(.console) == (.show, "console"), "Console on closed DevTools opens them on the Console")
        expect(bar.run(.network) == (.none, "network") && bar.state == .opening, "pressed while they open: they open on Network instead")
        bar.didOpen()
        bar.didShowPanel("console")
        expect(bar.run(.network) == (.frontend, "network") && bar.state == .open, "Network on the Console switches panel, DevTools stay open")
        expect(bar.run(.network) == (.close, nil) && bar.state == .closing(reopen: false),
               "pressed again before the frontend reports the switch: Network shows, so it closes")
        expect(bar.run(.network) == (.none, "network") && bar.state == .closing(reopen: true), "pressed while closing: reopened on Network")
        expect(bar.run(.console) == (.none, nil) && bar.state == .closing(reopen: false), "a second press takes the reopen back")
        expect(bar.run(.console) == (.none, "console"), "a third asks again, on the Console")
        expect(bar.didClose() == .show && bar.panel == nil, "once closed they reopen, the old panel forgotten")
        bar.didOpen()
        bar.didShowPanel("elements")
        expect(bar.run(.console) == (.frontend, "console"), "Console on Elements switches")
        bar.didShowPanel("console")
        expect(bar.run(.console) == (.close, nil), "Console on the Console closes")
        expect(bar.didClose() == .none && bar.state == .closed && bar.panel == nil, "and stays closed")
        bar.didShowPanel("network")
        expect(bar.panel == nil, "a report from a closed frontend is dropped")
        var unknown = DevToolsToggle()
        unknown.didOpen()
        expect(unknown.run(.console) == (.frontend, "console"), "a frontend that never said its panel: switch, never close")
        bar = DevToolsToggle()
        _ = bar.run(.console)
        bar.didOpen()
        expect(bar.run(.inspect) == (.show, "inspect") && bar.state == .open, "Inspect never closes: the picker on open DevTools")
        expect(bar.run(.toggle) == (.close, nil), "⌥⌘I closes")
        var plain = DevToolsToggle()
        expect(plain.run(.toggle) == (.show, nil), "⌥⌘I opens DevTools as they were")
    }

    /// The app's clock: work runs whether or not the caller keeps the handle, and only cancel()
    /// stops it. SharingService's first usage report, 30 s after launch, was dropped because its
    /// handle wasn't kept, so 0.1.38 sent no stats until six hours in.
    @MainActor
    private static func liveScheduler() {
        let clock = LiveScheduler()
        var dropped = false, kept = false, cancelled = false
        _ = clock.after(0.05) { dropped = true }
        let handle = clock.after(0.05) { kept = true }
        clock.after(0.05) { cancelled = true }.cancel()
        let until = Date().addingTimeInterval(2)
        while !(dropped && kept), Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(kept, "kept work runs")
        expect(dropped, "work whose handle was let go still runs")
        expect(!cancelled, "cancelled work doesn't run")
        _ = handle
    }

    private static func featureFlags() {
        expect(FeatureFlags(parsing: "").backdrop == .layer, "the calibrated backdrop layer is the default")
        expect(FeatureFlags(parsing: "backdrop=material").backdrop == .material, "CRA_FLAGS picks the material path")
        expect(FeatureFlags(parsing: "x=1&backdrop=material&y").backdrop == .material, "other keys around it are ignored")
        expect(FeatureFlags(parsing: "backdrop=glass").backdrop == .layer && FeatureFlags(parsing: "backdrop").backdrop == .layer,
               "an unknown value or a bare key keeps the default")
        expect(FeatureFlags(parsing: "backdrop=material").summary == "backdrop=material sidebarSlide=live sidebar=window", "the log line names the paths")
        // #613: ⌘S resizes the page as the sidebar slides, as Arc does; frozen keeps #317's page sized up front.
        expect(FeatureFlags(parsing: "").sidebarSlide == .live, "the sidebar's slide resizes the page live by default (Arc's)")
        expect(FeatureFlags(parsing: "sidebarSlide=frozen&backdrop=material").sidebarSlide == .frozen, "CRA_FLAGS picks the frozen slide")
        expect(FeatureFlags(parsing: "sidebarSlide=fast").sidebarSlide == .live, "an unknown slide keeps the default")
        // #1927: the floating sidebar and the overlays in the browser window, the default since Victor tried it (20 Dec 2026).
        expect(FeatureFlags(parsing: "").sidebar == .window, "the floating sidebar and the overlays are in the browser window by default")
        expect(FeatureFlags(parsing: "backdrop=material&sidebar=panels").sidebar == .panels, "CRA_FLAGS puts them in windows of their own")
        expect(FeatureFlags(parsing: "sidebar=1").sidebar == .window, "an unknown place keeps the window")
    }

    /// Library ▸ Media's walk of a folder (MediaFolderScan): a search finds a picture older than the newest 500, a
    /// hidden one makes room for the next, and only the top level's pictures and videos count. A search in a Downloads
    /// folder of thousands of pictures found only what was among its newest 500 (30 Nov 2026).
    private static func mediaFolderScan() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-media-scan-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("inner"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String, minutesAgo: Int) throws -> String {
            let url = dir.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - Double(minutesAgo) * 60)], ofItemAtPath: url.path)
            return url.path
        }
        for i in 0..<600 { _ = try file(String(format: "shot-%04d.png", i), minutesAgo: i) }
        _ = try file("old-receipt.png", minutesAgo: 10_000)
        _ = try file("notes.txt", minutesAgo: 0)
        _ = try file(".hidden.png", minutesAgo: 0)
        _ = try file("inner/deep.png", minutesAgo: 0)
        try fm.createDirectory(at: dir.appendingPathComponent("folder.png"), withIntermediateDirectories: true)
        var flagged = URL(fileURLWithPath: try file("flagged.png", minutesAgo: 0))
        var values = URLResourceValues(); values.isHidden = true
        try flagged.setResourceValues(values)
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("link.png").path, withDestinationPath: dir.appendingPathComponent("shot-0000.png").path)

        let all = MediaFolderScan.newest(in: [dir], query: "")
        expect(all.count == 500 && all.first?.path.hasSuffix("shot-0000.png") == true && all.last?.path.hasSuffix("shot-0499.png") == true,
               "the Media page holds the folder's newest 500 pictures, newest first")
        expect(!all.contains { $0.path.hasSuffix("deep.png") || $0.path.hasSuffix(".hidden.png") || $0.path.hasSuffix("folder.png") || $0.name == "flagged.png" || $0.name == "link.png" },
               "only the top level's visible files are read: no dot file, file flagged hidden, folder or link")
        // FileManager listed a folder by its real path (/var's files under /private/var); the hidden are remembered by
        // those paths. Read through a link to the folder, wherever the temporary folder is (Greptile on #1030: a
        // "/private/" prefix held only for a temporary folder under /var).
        let link = dir.deletingLastPathComponent().appendingPathComponent(dir.lastPathComponent + "-link")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: dir.path)
        defer { try? fm.removeItem(at: link) }
        let resolved = realpath(dir.path, nil)
        let real = resolved.map { String(cString: $0) + "/" } ?? "?"
        free(resolved)
        let viaLink = MediaFolderScan.newest(in: [link], query: "")
        expect(viaLink.count == 500 && viaLink.allSatisfy { $0.path.hasPrefix(real) } && all.allSatisfy { $0.path.hasPrefix(real) },
               "paths are the real ones, as FileManager gave them")
        expect(MediaFolderScan.newest(in: [dir], query: "receipt").map(\.name) == ["old-receipt.png"],
               "a search finds a picture older than the newest 500")
        expect(MediaFolderScan.newest(in: [dir], query: "shot-0599").count == 1, "a search finds the oldest shot")
        let hiding = MediaFolderScan.newest(in: [dir], query: "", hidden: [all[0].path])
        expect(hiding.count == 500 && hiding.last?.path.hasSuffix("shot-0500.png") == true && hiding.first?.path != all[0].path,
               "a hidden picture makes room for the next")
        expect(MediaFolderScan.newest(in: [dir, dir], query: "").count == 500 && Set(MediaFolderScan.newest(in: [dir, dir], query: "").map(\.path)).count == 500,
               "a folder ticked twice (Screenshots is the Desktop) lists each file once")
    }

    /// Library ▸ Media follows its folders (FolderWatch): a picture exported into one while the page is open is told, a
    /// burst once, and a folder the page no longer shows not at all (X DM, 22 Dec 2026).
    @MainActor
    private static func mediaFolderWatch() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cra-folder-watch-\(UUID().uuidString)")
        let one = root.appendingPathComponent("one"), two = root.appendingPathComponent("two")
        for dir in [one, two] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        let clock = ManualScheduler()
        var told = 0
        let watch = FolderWatch(scheduler: clock) { told += 1 }
        /// macOS tells the watch on the main queue, when it likes: run that until `done`.
        func soon(_ done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(20)
            while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return done()
        }
        expect(watch.watch([one.path, two.path, root.path + "/missing"]) && watch.watched == [one.path, two.path], "the folders that are there are watched")
        expect(!watch.watch([one.path, two.path]), "watching them again opens nothing new")
        for i in 0..<5 { try Data().write(to: one.appendingPathComponent("export-\(i).png")) }
        expect(soon { clock.pendingCount == 1 } && told == 0, "files exported into a folder are heard, and told once they settle")
        clock.advance(by: 1)
        expect(told == 1, "a burst is told once")
        watch.watch([one.path])
        expect(watch.watched == [one.path], "a folder no longer shown is let go of")
        try fm.removeItem(at: one)
        expect(soon { watch.watched.isEmpty } && clock.pendingCount == 1, "a folder deleted is heard and let go of")
        try fm.createDirectory(at: one, withIntermediateDirectories: true)
        expect(watch.watch([one.path]), "and watched again once it is back")
        watch.watch([])
        expect(clock.pendingCount == 0, "with no page on Media nothing waits to be told")
        expect(watch.watched.isEmpty, "no page on Media: nothing is watched")
    }

    private static func copyWebAddress() {
        let board = NSPasteboard(name: .init("cra.test.copy-url.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let address = "https://example.com/path%20name?utm_source=test&id=7#section"
        let clean = "https://example.com/path%20name?id=7#section"
        CopyURL.put(CleanURL.withoutTrackers(address), on: board)
        expect(board.pasteboardItems?.count == 1, "Copy URL pastes one item")
        expect(board.string(forType: .string) == clean, "a text editor gets the link without trackers")
        expect(board.string(forType: .URL) == clean, "a URL field gets the same link")
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL]
        expect(urls?.map(\.absoluteString) == [clean], "a receiver asking only for URLs gets that one URL")

        let list = CleanURL.links([address, clean])
        CopyURL.put(list, on: board)
        expect(board.string(forType: .string) == list && board.string(forType: .URL) == nil,
               "copying several links replaces the previous URL with plain text")
    }

    /// A file copied from the Library is one thing on the clipboard: the file, and for a picture the picture too. The
    /// downloads list copied the file alone, so an app that pastes only images pasted nothing, and Media copied the
    /// picture and the file as two things, which pasted twice (X DM, 22 Dec 2026).
    private static func libraryFileCopy() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-file-copy-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let board = NSPasteboard(name: .init("cra.test.file-copy.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        // 40 x 20 pixels at 144 dpi, as a screenshot on a 2x screen, 20 x 10 points; the photo's file says it lies on its side.
        func write(_ name: String, _ type: String, orientation: Int = 1) throws -> URL {
            let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let url = dir.appendingPathComponent(name)
            let out = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
            CGImageDestinationAddImage(out, ctx.makeImage()!, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144,
                                                               kCGImagePropertyOrientation: orientation] as [CFString: Any] as CFDictionary)
            guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
            return url
        }
        func files() -> [String] {
            (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.lastPathComponent)
        }
        func images() -> [NSImage] { board.readObjects(forClasses: [NSImage.self]) as? [NSImage] ?? [] }

        let shot = try write("Screenshot.png", "public.png")
        FileCopy.put(shot, on: board)
        expect(board.pasteboardItems?.count == 1, "a picture is one thing on the clipboard, not the picture and the file")
        expect(files() == ["Screenshot.png"], "it pastes as the file")
        expect(images().count == 1 && images().first?.size == NSSize(width: 20, height: 10), "and as the picture, at its size on screen")
        expect(board.data(forType: .png) == (try? Data(contentsOf: shot)), "a PNG is given as it is")
        expect(NSBitmapImageRep(data: board.data(forType: .tiff) ?? Data())?.pixelsWide == 40, "TIFF for the apps that ask for it")

        FileCopy.put(try write("photo.jpg", "public.jpeg", orientation: 6), on: board)
        let upright = NSBitmapImageRep(data: board.data(forType: .png) ?? Data())
        expect(upright?.pixelsWide == 20 && upright?.pixelsHigh == 40, "a photo taken sideways pastes upright")

        let trashed = try write("trashed.jpg", "public.jpeg")
        FileCopy.put(trashed, on: board)
        try fm.removeItem(at: trashed)
        expect(board.data(forType: .png) != nil, "a picture copied and then deleted still pastes")

        for name in ["report.pdf", "clip.mp4", "logo.svg", "broken.png"] {
            let url = dir.appendingPathComponent(name)
            try Data("Cra".utf8).write(to: url)
            FileCopy.put(url, on: board)
            expect(files() == [name] && board.pasteboardItems?.first?.types.contains(.tiff) == false, "\(name) is the file alone")
        }
    }

    // promise: #1979
    /// #1979: right-clicking a Little Window on another monitor while the main window is key left the main window's
    /// tab active in Chrome's shared TabStripModel, so Reload (`IDC_RELOAD`) reloaded the main window instead.
    /// `PageContextMenuFocus` must match right-clicks (and Control-clicks inside Cra) on a page view — including a
    /// non-key window or a split pane — while ignoring clicks on toolbars, docked DevTools, overlays and parked windows.
    @MainActor
    private static func pageContextMenuFocus() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        final class NonKeyWindow: NSWindow {
            override var canBecomeKey: Bool { false }
        }

        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 600),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = window.contentView!
        let toolbar = NSView(frame: NSRect(x: 0, y: 554, width: 800, height: 46))
        let webArea = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 554))
        let page1 = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 554))
        let render1 = NSView(frame: page1.bounds)
        page1.addSubview(render1)
        let devTools = NSView(frame: NSRect(x: 300, y: 0, width: 200, height: 554))
        let page2 = NSView(frame: NSRect(x: 500, y: 0, width: 300, height: 554))
        let render2 = NSView(frame: page2.bounds)
        page2.addSubview(render2)
        let floatingBar = NSView(frame: NSRect(x: 0, y: 510, width: 800, height: 44))
        webArea.addSubview(devTools)
        webArea.addSubview(page1)
        webArea.addSubview(page2)
        content.addSubview(toolbar)
        content.addSubview(webArea)
        content.addSubview(floatingBar, positioned: .above, relativeTo: webArea)
        let pages = [(id: "left", view: page1), (id: "right", view: page2)]

        func mouse(_ type: NSEvent.EventType, at point: NSPoint, in target: NSWindow = window,
                   modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 1,
                               windowNumber: target.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: 0)!
        }

        expect(PageContextMenuFocus.isContextMenuEvent(mouse(.rightMouseDown, at: NSPoint(x: 150, y: 200))),
               "rightMouseDown passes the hot-path context-menu event check")
        expect(PageContextMenuFocus.isContextMenuEvent(mouse(.leftMouseDown, at: NSPoint(x: 150, y: 200), modifiers: .control)),
               "Control-leftMouseDown passes the hot-path context-menu event check")
        expect(!PageContextMenuFocus.isContextMenuEvent(mouse(.leftMouseDown, at: NSPoint(x: 150, y: 200))),
               "plain leftMouseDown is skipped on the hot path")
        expect(!PageContextMenuFocus.isContextMenuEvent(mouse(.mouseMoved, at: NSPoint(x: 150, y: 200))),
               "mouseMoved is skipped on the hot path")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 150, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == "left",
               "right-click inside an inactive window's page matches that page (#1979)")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 650, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == "right",
               "right-click inside a second split pane matches that pane")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 150, y: 200)),
                                               in: window, broughtCraForward: true, pages: pages) == "left",
               "right-click from behind another app still matches the page")
        expect(PageContextMenuFocus.targetPage(for: mouse(.leftMouseDown, at: NSPoint(x: 150, y: 200), modifiers: .control),
                                               in: window, broughtCraForward: false, pages: pages) == "left",
               "Control-left-click inside Cra matches the page")
        expect(PageContextMenuFocus.targetPage(for: mouse(.leftMouseDown, at: NSPoint(x: 150, y: 200), modifiers: .control),
                                               in: window, broughtCraForward: true, pages: pages) == nil,
               "Control-left-click bringing Cra forward stays absorbed (#947)")
        expect(PageContextMenuFocus.targetPage(for: mouse(.leftMouseDown, at: NSPoint(x: 150, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "plain left-click is not a context-menu activation")
        expect(PageContextMenuFocus.targetPage(for: mouse(.otherMouseDown, at: NSPoint(x: 150, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "middle-click is not a context-menu activation")
        expect(PageContextMenuFocus.targetPage(for: mouse(.mouseMoved, at: NSPoint(x: 150, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "non-press mouse events are ignored")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 150, y: 575)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "right-click on the toolbar does not match a page")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 400, y: 200)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "right-click inside docked DevTools does not match the page")
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 150, y: 530)),
                                               in: window, broughtCraForward: false, pages: pages) == nil,
               "right-click on a floating overlay above the page does not match the page")

        let parked = NonKeyWindow(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 300),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        parked.isReleasedWhenClosed = false
        let parkedPage = NSView(frame: parked.contentView!.bounds)
        parked.contentView!.addSubview(parkedPage)
        expect(PageContextMenuFocus.targetPage(for: mouse(.rightMouseDown, at: NSPoint(x: 100, y: 100), in: parked),
                                               in: parked, broughtCraForward: false, pages: [(id: "peek", view: parkedPage)]) == nil,
               "a parked window that cannot become key does not activate")
        parked.close()
        window.close()
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
