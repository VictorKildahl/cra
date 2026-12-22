import AppKit
import CraEngine

/// Chrome's external protocol dialog for a page in either engine: a link, target=_blank link or
/// window.open to another app's address (AppLinks) opens no tab. "Open Spotify?" comes up over
/// the page that asked, and macOS opens the app, as in Arc (GitHub #207: Spotify's "Open in
/// Desktop app" left a blank spotify: tab). A Chromium page's same-tab links keep Chrome's own
/// dialog (CraEngine's OnProtocolExecution).
@MainActor
enum AppLinkPrompt {
    /// The app macOS opens `target` with. Scenarios make Cra that app for a scheme (`debugSchemesOwnedByCra`).
    private static func application(toOpen target: URL) -> URL? {
        if let scheme = target.scheme?.lowercased(), debugSchemesOwnedByCra.contains(scheme) { return Bundle.main.bundleURL }
        if let scheme = target.scheme?.lowercased(), debugSchemesOpenedByApp.contains(scheme) { return debugApp }
        return NSWorkspace.shared.urlForApplication(toOpen: target)
    }

    /// Whether `app` is Cra (this copy, or another one macOS would hand the link to): AppLinks.handsBackToCra.
    private static func isCra(_ app: URL) -> Bool {
        AppLinks.handsBackToCra(handlerBundleID: Bundle(url: app)?.bundleIdentifier, handlerPath: app.standardizedFileURL.path,
                                ownBundleID: Bundle.main.bundleIdentifier, ownPath: Bundle.main.bundleURL.standardizedFileURL.path)
    }

    /// `cra://debug?appLinkOwnedByCra=<scheme>` (#821): Cra stands as the Mac's app for the scheme, as when it was made
    /// the mail app, without touching the Mac's real choice. Handing such an address to macOS comes back as a link from
    /// another app, as macOS sends it, at most five times so a copy without the fix can't freeze for good.
    static var debugSchemesOwnedByCra: Set<String> = []
    private static var debugHandedBack = 0

    /// `cra://debug?appLinkOpenedByApp=<scheme>`: another app stands as the Mac's app for the scheme, so a scenario sees
    /// the address handed over (and the tab it took there close) without a real app on the Mac. Nothing reaches macOS.
    static var debugSchemesOpenedByApp: Set<String> = []
    private static let debugApp = URL(fileURLWithPath: "/Applications/Scenario App.app")

    /// Gives `target` to the app macOS has for it.
    private static func handOver(_ target: URL, original: String) {
        if let scheme = target.scheme?.lowercased(), debugSchemesOwnedByCra.contains(scheme) {
            debugHandedBack += 1
            CraLog.note("macOS hands \(scheme): back to Cra (\(debugHandedBack))")
            guard debugHandedBack <= 5 else { return }
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.openExternalURL(target.absoluteString) }
            return
        }
        if let scheme = target.scheme?.lowercased(), debugSchemesOpenedByApp.contains(scheme) {
            CraLog.note("macOS opens \(scheme): in Scenario App")
            return
        }
        #if DEBUG
        // cra.log is exported with diagnostics. Compare the handoff without recording paths or tokens.
        let sent = target.absoluteString
        let change = sent == original ? "unchanged" :
            (sent == original.replacingOccurrences(of: "|", with: "%7C") ? "pipes escaped" : "other changes")
        CraLog.note("app link to macOS: \(change)")
        #endif
        NSWorkspace.shared.open(target)
    }

    /// Chromium's new tabs and windows (CraEngine's OnBeforePopup) and a page's own navigation to
    /// another app (the engine's HandleExternalProtocol) come here first. The page's own redirect
    /// gets Chrome's flood guard, as WebKit pages do: asked once per page load. Slack's
    /// "Launching…" page after a browser sign-in has no button to click, so it was dropped (#560).
    static func install() {
        CraEngineRuntime.setAppLinkHandler { browser, url, userGesture in
            MainActor.assumeIsolated {
                handle(url, from: browser, userGesture: userGesture || mayAskWithoutClick(url, from: browser))
            }
        }
    }

    /// An address typed in a command bar and sent with Return (#604): another app's opens it here and
    /// needs no tab; the caller loads a page, searches an address no app opens, and drops a refused one.
    static func openTyped(_ url: String) -> AppLinks.Typed {
        let target = SerializedURL.parse(url)
        let app = target.flatMap { application(toOpen: $0) }
        let typed = AppLinks.typed(url, hasApp: app != nil, appIsCra: app.map(isCra) ?? false)
        let scheme = url.prefix { $0 != ":" }.lowercased() + ":"
        switch typed {
        case .load: break
        case .openApp:
            let name = app.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "?"
            CraLog.note("command bar opens \(name) for \(scheme)")
            if let target { handOver(target, original: url) }
        case .search: CraLog.note("command bar: no app opens \(scheme)\(app.map(isCra) == true ? " but Cra" : ""), searched")
        case .refuse: CraLog.note("command bar can't open \(scheme) (refused)")
        }
        return typed
    }

    /// A Chromium page committed in its main frame (a new page or a reload; its tab's or Little
    /// Window's delegate says so): its own redirect may ask once again.
    static func pageLoaded(_ browser: CraBrowser) {
        redirectGuards.object(forKey: browser)?.value.pageLoaded()
    }

    /// Only another app's address or mail spends the page's one go (#684); a refused scheme doesn't, and a
    /// boost still needs a click.
    private static func mayAskWithoutClick(_ url: String, from browser: CraBrowser) -> Bool {
        guard AppLinks.mayGoWithoutClick(url), !BoostInstall.isBoostLink(url), !EaselShare.isEaselLink(url) else { return false }
        return redirectGuard(for: browser).value.mayAsk(userGesture: false)
    }

    /// Each Chromium page's `AppLinks.RedirectGuard`, gone with its page.
    private static let redirectGuards = NSMapTable<CraBrowser, GuardBox>.weakToStrongObjects()
    private final class GuardBox { var value = AppLinks.RedirectGuard() }
    private static func redirectGuard(for browser: CraBrowser) -> GuardBox {
        if let box = redirectGuards.object(forKey: browser) { return box }
        let box = GuardBox()
        redirectGuards.setObject(box, forKey: browser)
        return box
    }

    /// A page nobody sees or clicks (an agent's windowless tab, an Instant Links prefetch, a page watch) hands no
    /// link to macOS: no app opens behind the user's back, and the agent hears the scheme (#1659). An easel's live
    /// card is windowless too, but the clicks reaching it are the user's own, so its links go on as a tab's do.
    private static func nobodyClicks(_ browser: CraBrowser) -> Bool {
        browser.isAgent && !EaselLivePage.isLive(browser)
    }

    /// Whether `url` is another app's. Then it is dealt with here (asked about, opened or
    /// refused) and must not load or open a tab. Without a click (`userGesture`) nothing opens.
    @discardableResult
    static func handle(_ url: String, from browser: CraBrowser, userGesture: Bool) -> Bool {
        // The gallery's Open in Cra, clicked in Cra itself: no "Open Cra?" first, straight to the
        // question about the boost. Without a click nothing is asked.
        if BoostInstall.isBoostLink(url) {
            let page = browser.isIncognito ? "(incognito)" : CraLog.host(browser.currentURL)
            if nobodyClicks(browser) {
                let blockedScheme = AppLinks.agentBlockedScheme(for: url) ?? "cra:"
                CraLog.note("agent page \(page) blocked boost link \(blockedScheme)")
                MCPPage.noteBlocker(MCPBlocker(kind: .externalApp, state: .blocked, scheme: blockedScheme), for: browser)
            } else if userGesture { BoostInstall.offer(url, over: browser.containerView.window, from: page) }
            else { CraLog.note("page \(page) can't offer a boost (no click)") }
            return true
        }
        // An easel's Open in Cra, the same way: only on a click, asked about first.
        if EaselShare.isEaselLink(url) {
            let page = browser.isIncognito ? "(incognito)" : CraLog.host(browser.currentURL)
            if nobodyClicks(browser) {
                let blockedScheme = AppLinks.agentBlockedScheme(for: url) ?? "cra:"
                CraLog.note("agent page \(page) blocked easel link \(blockedScheme)")
                MCPPage.noteBlocker(MCPBlocker(kind: .externalApp, state: .blocked, scheme: blockedScheme), for: browser)
            } else if userGesture { EaselShare.offer(url, over: browser.containerView.window, from: page) }
            else { CraLog.note("page \(page) can't offer an easel (no click)") }
            return true
        }
        let kind = AppLinks.kind(of: url)
        if kind == .page { return false }
        if nobodyClicks(browser) {
            let page = browser.isIncognito ? "(incognito)" : CraLog.host(browser.currentURL)
            let blockedScheme = AppLinks.agentBlockedScheme(for: url) ?? MCPBlocker.sanitizeScheme(url)
            CraLog.note("agent page \(page) blocked external app link \(blockedScheme ?? "unknown:")")
            MCPPage.noteBlocker(MCPBlocker(kind: .externalApp, state: .blocked, scheme: blockedScheme), for: browser)
            return true
        }
        let page = browser.isIncognito ? "(incognito)" : CraLog.host(browser.currentURL)
        let scheme = url.prefix { $0 != ":" }.lowercased() + ":"
        guard kind != .refused, userGesture, let target = SerializedURL.parse(url) else {
            CraLog.note("page \(page) can't open \(scheme) \(kind == .refused ? "(refused)" : "(no click)")")
            return true
        }
        // No app for it: nothing happens, as in Chrome.
        guard let app = application(toOpen: target) else {
            CraLog.note("page \(page) wants \(scheme), no app opens it")
            closeIfBlank(browser, scheme: scheme, appOpens: false)
            return true
        }
        // Cra is the Mac's app for it (made the mail app): macOS would hand it straight back, to a Little Window
        // that hands it over again, without end (#821). Nothing opens, as in Chrome.
        if isCra(app) {
            CraLog.note("page \(page) wants \(scheme), Cra is the app for it: not handed back to itself")
            closeIfBlank(browser, scheme: scheme, appOpens: false)
            return true
        }
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        // What the engine knows about the origin that started it, while it asks (#785): Chrome's dialog names that
        // origin, and an origin the user always allowed opens the app without asking. An older engine says nothing.
        let context = (CraEngineRuntime.self as AnyObject).responds(to: NSSelectorFromString("appLinkInitiatingOrigin"))
        let origin = context ? CraEngineRuntime.appLinkInitiatingOrigin() : nil
        let rememberable = context && CraEngineRuntime.appLinkOriginIsRememberable()
        if kind == .asksFirst, context, CraEngineRuntime.appLinkAllowedWithoutAsking() {
            CraLog.note("page \(page) opens \(name) for \(scheme): always allowed")
            handOver(target, original: url)
            closeIfBlank(browser, scheme: scheme)
            return true
        }
        if kind == .opens {
            CraLog.note("page \(page) opens \(name) for \(scheme)")
            handOver(target, original: url)
            closeIfBlank(browser, scheme: scheme)
            return true
        }
        // One question at a time: a page asking again while it is up gets nothing.
        guard let window = browser.containerView.window, window.attachedSheet == nil else {
            CraLog.note("page \(page) asks for \(name) again, already asking")
            return true
        }
        let ask = AppLinks.ask(app: name, initiator: origin, rememberable: rememberable, pageHost: URL(string: browser.currentURL)?.host)
        CraLog.note("page \(page) asks to open \(name) for \(scheme)" + (ask.alwaysAllow == nil ? "" : ", always allow offered for \(origin ?? "?")"))
        let alert = AppDialog(title: ask.title, message: ask.message, actions: [DialogAction(L10n.tr("Open \(name)")), .cancel],
                              suppressionTitle: ask.alwaysAllow)
        let blockerScheme = AppLinks.agentBlockedScheme(for: url) ?? MCPBlocker.sanitizeScheme(url)
        let blockerOrigin = browser.isIncognito ? nil : origin.map(AppLinks.displayOrigin)
        let blockerToken = MCPPage.noteBlocker(
            MCPBlocker(kind: .externalApp, state: .waiting, scheme: blockerScheme, origin: blockerOrigin),
            for: browser
        )
        alert.present(over: window) { [weak browser] response in
            guard let browser else { return }
            guard response == .alertFirstButtonReturn else {
                MCPPage.finishBlocker(for: browser, token: blockerToken, state: .cancelled)
                return
            }
            MCPPage.clearBlocker(for: browser, token: blockerToken)
            // "Always allow": kept in the page's profile as Chrome keeps it, so this origin opens the app from now on.
            if alert.isSuppressed, let origin, browser.responds(to: #selector(CraBrowser.allowAppLink(scheme:fromOrigin:))) {
                browser.allowAppLink(scheme: String(scheme.dropLast()), fromOrigin: origin)
                CraLog.note("page \(page) always allows \(scheme) for its origin")
            }
            handOver(target, original: url)
            closeIfBlank(browser, scheme: scheme)
        }
        return true
    }

    /// A new tab or window that never showed a page and was only sent to the app's address goes, as Chrome
    /// closes it (AppLinks.closesRequester, #684), also one whose first web address was sent on to the app before
    /// it showed anything (#1221). It closes itself, as a finished sign-in pop-up does, so its tab or Little Window
    /// goes the way window.close() takes it. When nothing opened the address (`appOpens` false), a tab opened on a web
    /// address stays: Slack's "Open <workspace>" sent its new tab to slack:// and, with no Slack app, the tab vanished.
    private static func closeIfBlank(_ browser: CraBrowser, scheme: String, appOpens: Bool = true) {
        func closes(_ opened: Bool) -> Bool {
            AppLinks.closesRequester(currentURL: browser.currentURL, canGoBack: browser.canGoBack, committedLoad: browser.hasCommittedLoad,
                                     navigationStarts: browser.navigationStarts, appOpens: opened)
        }
        guard closes(appOpens) else {
            if !appOpens, closes(true) { CraLog.note("new page stays: nothing opened \(scheme)") }
            return
        }
        CraLog.note("blank page closes: it only took \(scheme) to an app")
        browser.executeJavaScript("window.close()")
    }
}
