import AppKit
import CraEngine
import ImageIO

/// Bounded CDP calls shared by page inspection and native input. No DevTools port is opened.
@MainActor
final class MCPCDP {
    struct Failure: LocalizedError {
        let message: String
        /// Set when the call failed because a JavaScript dialog opened (or was open).
        var dialog: [String: Any]? = nil
        var code: MCPError.Code = .failed
        var setting: String? = nil
        var errorDescription: String? { message }
    }
    let browser: CraBrowser
    let canContinue: () -> Bool
    /// Back-reference to the owning `MCPPage` so isolated worlds persist across CLI calls instead of
    /// paying `Page.createIsolatedWorld` on every command.
    weak var page: MCPPage?
    /// Where the page's site notes are for the agent (MCPNotesLocation): the tab's profile decides, given by MCPServer;
    /// nil for a clean tab, which has none (#1362).
    var notesPlace: (String) -> MCPNotesLocation? = { _ in .shared }
    init(_ browser: CraBrowser, page: MCPPage? = nil, canContinue: @escaping () -> Bool) {
        self.browser = browser; self.page = page; self.canContinue = canContinue
    }
    func check() throws {
        guard !Task.isCancelled, canContinue() else { throw Failure(message: "Operation cancelled: tab, connection or server changed.", code: .pageUnavailable) }
    }
    func call(_ method: String, _ params: [String: Any] = [:], timeout: Double = 2, cleanup: Bool = false) async throws -> [String: Any] {
        if !cleanup { try check() }
        // An open JavaScript dialog blocks the renderer: fail now rather than after the timeout.
        let passesDialog = MCPProtocol.passesOpenDialog(method, cleanup: cleanup)
        if !passesDialog, let dialog = MCPPage.dialog(of: browser) {
            throw Failure(message: MCPPage.dialogMessage(dialog), dialog: dialog, code: .tabBusy)
        }
        let data = try JSONSerialization.data(withJSONObject: params)
        let result: [String: Any] = try await withCheckedThrowingContinuation { continuation in
            let reply = Reply(continuation)
            if !passesDialog {
                let browser = browser
                let token = MCPPage.onDialog(browser) { [weak reply] in
                    let dialog = MCPPage.dialog(of: browser) ?? [:]
                    reply?.finish(.failure(Failure(message: MCPPage.dialogMessage(dialog), dialog: dialog, code: .tabBusy)))
                }
                reply.onFinish = { MCPPage.removeDialogWaiter(browser, token) }
            }
            reply.timer = Task { @MainActor in
                do {
                    try await Task.sleep(for: .seconds(timeout))
                    reply.finish(.failure(Failure(message: "Chromium did not acknowledge \(method). Outcome may be unknown; inspect before repeating an action.", code: .timedOut)))
                } catch {}
            }
            let browser = browser
            // One capture at a time on a page: the tab's thumbnail inside a full-page one left the page small (#1180).
            let send: (String, @escaping @Sendable (String?, String?) -> Void) -> Void = method == "Page.captureScreenshot"
                ? { browser.captureScreenshot(params: $0, completion: $1) }
                : { browser.sendDevToolsMethod(method, params: $0, completion: $1) }
            send(String(decoding: data, as: UTF8.self)) { value, error in
                Task { @MainActor in
                    if let error { reply.finish(.failure(Failure(message: error))); return }
                    guard let data = value?.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                        reply.finish(.failure(Failure(message: "Invalid Chromium response."))); return
                    }
                    if reply.continuation == nil {
                        self.discardResource(method, result: object)
                        return
                    }
                    if let exception = object["exceptionDetails"] as? [String: Any] {
                        let detail = exception["exception"] as? [String: Any]
                        reply.finish(.failure(Failure(message: detail?["description"] as? String ?? "Page inspection failed.")))
                    } else { reply.finish(.success(object)) }
                }
            }
        }
        if !cleanup {
            do { try check() }
            catch { discardResource(method, result: result); throw error }
        }
        return result
    }
    /// Closes a Chromium `IO` stream handle. `MCPProtocol.passesOpenDialog` does not exempt
    /// `IO.close`, so when a JavaScript dialog is open, send it directly to avoid leaking the stream.
    func closeStream(_ handle: String) async throws {
        if MCPPage.dialog(of: browser) != nil {
            discardStream(handle)
            return
        }
        _ = try await call("IO.close", ["handle": handle], cleanup: true)
    }
    /// A timed-out or cancelled print can still create a Chromium stream later.
    /// Release that orphan even though no caller remains to consume the response.
    private func discardResource(_ method: String, result: [String: Any]) {
        guard method == "Page.printToPDF", let stream = result["stream"] as? String else { return }
        discardStream(stream)
    }
    private func discardStream(_ handle: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["handle": handle]) else { return }
        browser.sendDevToolsMethod("IO.close", params: String(decoding: data, as: UTF8.self)) { _, _ in }
    }
    private var localWorldCache = MCPIsolatedWorldCache()
    private var worldCache: MCPIsolatedWorldCache {
        get { page?.worldCache ?? localWorldCache }
        set {
            localWorldCache = newValue
            page?.worldCache = newValue
        }
    }
    func frameTree() async throws -> (frame: [String: Any], tree: [String: Any]) {
        let response = try await call("Page.getFrameTree")
        guard let tree = response["frameTree"] as? [String: Any], var frame = tree["frame"] as? [String: Any] else {
            throw Failure(message: "Main document unavailable.", code: .pageUnavailable)
        }
        // CDP splits the fragment from Frame.url. Preserve it for reads and same-document waits.
        if let fragment = frame["urlFragment"] as? String, let url = frame["url"] as? String {
            frame["url"] = url + fragment
        }
        return (frame, tree)
    }
    func frame() async throws -> [String: Any] {
        try await frameTree().frame
    }
    func context(for existingFrame: [String: Any]? = nil) async throws -> Int {
        let frame: [String: Any]
        if let existingFrame { frame = existingFrame }
        else { frame = try await self.frame() }
        let frameID = frame["id"] as? String ?? ""
        let loaderID = frame["loaderId"] as? String ?? ""
        if !frameID.isEmpty, !loaderID.isEmpty,
           let cached = worldCache.contextID(frameID: frameID, loaderID: loaderID) {
            return cached
        }
        let world = try await call("Page.createIsolatedWorld", ["frameId": frameID, "worldName": "cra-mcp-input"])
        guard let context = world["executionContextId"] as? Int else { throw Failure(message: "Inspection context unavailable.", code: .pageUnavailable) }
        if !frameID.isEmpty, !loaderID.isEmpty {
            worldCache.store(frameID: frameID, loaderID: loaderID, contextID: context)
        }
        return context
    }
    func inspect(_ expression: String, frame existingFrame: [String: Any]? = nil) async throws -> Any {
        let usedCache = worldCache.current != nil
        let context = try await self.context(for: existingFrame)
        do {
            let response = try await call("Runtime.evaluate", ["expression": expression, "contextId": context, "returnByValue": true, "timeout": 1000])
            guard let result = response["result"] as? [String: Any], let value = result["value"] else {
                throw Failure(message: "Inspection returned no value.", code: .pageUnavailable)
            }
            return value
        } catch let failure as Failure where usedCache && failure.dialog == nil &&
            worldCache.invalidateIfStaleContextError(failure.message) {
            let freshContext = try await self.context(for: existingFrame)
            let response = try await call("Runtime.evaluate", ["expression": expression, "contextId": freshContext, "returnByValue": true, "timeout": 1000])
            guard let result = response["result"] as? [String: Any], let value = result["value"] else {
                throw Failure(message: "Inspection returned no value.", code: .pageUnavailable)
            }
            return value
        }
    }
    /// Evaluates `expression` directly in the page's already-cached isolated world without a leading
    /// `Page.getFrameTree` round-trip, returning `(value, loaderID)` on hit or nil on cache miss / stale context.
    func inspectCached(_ expression: String) async throws -> (value: Any, loaderID: String)? {
        guard let cached = worldCache.current else { return nil }
        do {
            let response = try await call("Runtime.evaluate", ["expression": expression, "contextId": cached.contextID, "returnByValue": true, "timeout": 1000])
            guard let result = response["result"] as? [String: Any], let value = result["value"] else {
                throw Failure(message: "Inspection returned no value.", code: .pageUnavailable)
            }
            return (value, cached.loaderID)
        } catch let failure as Failure where failure.dialog == nil &&
            worldCache.invalidateIfStaleContextError(failure.message) {
            return nil
        }
    }
    static func content(_ value: Any) throws -> [String: Any] {
        MCPProtocol.content(String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]), as: UTF8.self))
    }
    @MainActor
    private final class Reply {
        var continuation: CheckedContinuation<[String: Any], Error>?
        var timer: Task<Void, Never>?
        var onFinish: (() -> Void)?
        init(_ continuation: CheckedContinuation<[String: Any], Error>) { self.continuation = continuation }
        func finish(_ result: Result<[String: Any], Error>) {
            guard let continuation else { return }
            self.continuation = nil; timer?.cancel(); timer = nil
            onFinish?(); onFinish = nil
            continuation.resume(with: result)
        }
    }
}

@MainActor
final class MCPPage {
    let browser: CraBrowser
    let tabID: UUID?
    var references = MCPReferences()
    private var snapshotHistory = MCPSnapshotHistory()
    var fields = MCPFieldReadback()
    var pendingNavigation = MCPPendingNavigation()
    /// Cached isolated inspection world (`cra-mcp-input`) shared across tool calls on this page.
    /// Cleared on main-frame navigation, context destruction, and detach.
    var worldCache = MCPIsolatedWorldCache()
    private var attached = false
    private var capturingConsole = false
    private var console = MCPConsoleLog()
    private var inspectingStyles = false
    private var styleDOMEnabled = false
    private var styleCSSEnabled = false
    private var styleSheets: [String: MCPStyles.StyleSheetMeta] = [:]
    private var networkLog = MCPNetworkLog()
    private var networkRequestURLs = MCPRequestURLMap()
    private var mockLifecycle = MCPMockLifecycle()
    var allowsScriptsProvider: () -> Bool = { false }
    var headerOwnersProvider: () -> Set<UUID> = { [] }
    /// Image pixels per CSS pixel of the last inline viewport page_screenshot; x/y arguments use the same pixels.
    var screenshotScale = 1.0
    /// The size a windowless page lays out at (tab_open width/height, page_viewport), nil for its 1280x800.
    var viewport: MCPViewport?
    /// The emulated colour scheme of a windowless page (tab_open / page_viewport colorScheme), nil to follow the browser.
    var colorScheme: MCPViewport.ColorScheme?
    /// Soft-protection signal for reclamation: active mocks/Fetch interception, network capture, or console capture.
    var isObserving: Bool {
        !mockLifecycle.store.rules.isEmpty || mockLifecycle.fetchEnabled || mockLifecycle.fetchMayBeEnabled
            || networkLog.isCapturing || capturingConsole
    }

    init(_ browser: CraBrowser, tabID: UUID? = nil) {
        self.browser = browser
        self.tabID = tabID
    }

    /// Lays the page out at `viewport` (MCPViewport), or clears the override when nil.
    func applyViewport(cdp: MCPCDP? = nil) async throws {
        try await applyViewport(viewport, cdp: cdp)
    }

    func applyViewport(_ target: MCPViewport?, cdp: MCPCDP? = nil) async throws {
        let params = target?.deviceMetrics
        let method = params == nil ? "Emulation.clearDeviceMetricsOverride" : "Emulation.setDeviceMetricsOverride"
        try await applyEmulation(method, params: params ?? [:], errorPrefix: "The page's size could not be set", cdp: cdp)
    }

    /// Emulates `prefers-color-scheme` on the page, or clears the override when `colorScheme` is nil.
    func applyColorScheme(cdp: MCPCDP? = nil) async throws {
        try await applyColorScheme(colorScheme, cdp: cdp)
    }

    func applyColorScheme(_ scheme: MCPViewport.ColorScheme?, cdp: MCPCDP? = nil) async throws {
        try await applyEmulation("Emulation.setEmulatedMedia", params: MCPViewport.emulatedMedia(scheme),
                                 errorPrefix: "The page's color scheme could not be set", cdp: cdp)
    }

    private func applyEmulation(_ method: String, params: [String: Any], errorPrefix: String, cdp: MCPCDP?) async throws {
        guard !browser.isClosed else { return }
        if let cdp {
            do {
                _ = try await cdp.call(method, params)
            } catch let failure as MCPCDP.Failure where failure.dialog != nil {
                throw failure
            } catch {
                try cdp.check()
                throw MCPCDP.Failure(message: "\(errorPrefix): \(error.localizedDescription)")
            }
            return
        }
        let data = try JSONSerialization.data(withJSONObject: params)
        let error: String? = await withCheckedContinuation { continuation in
            browser.sendDevToolsMethod(method, params: String(decoding: data, as: UTF8.self)) { _, error in
                continuation.resume(returning: error)
            }
        }
        if let error { throw MCPCDP.Failure(message: "\(errorPrefix): \(error)") }
    }

    // MARK: Events, dialogs and focus

    /// JavaScript dialogs open in pages an MCP client works in, by browser. While one is open the
    /// page's renderer waits for it, so every other DevTools call would hang until it closes.
    private static var dialogs: [ObjectIdentifier: [String: Any]] = [:]
    private static var dialogWaiters: [ObjectIdentifier: [UUID: () -> Void]] = [:]

    static func dialog(of browser: CraBrowser) -> [String: Any]? { dialogs[ObjectIdentifier(browser)] }

    private static var blockerStore = MCPBlockerStore<ObjectIdentifier>()
    static func blocker(of browser: CraBrowser) -> MCPBlocker? { blockerStore.current(for: ObjectIdentifier(browser)) }
    @discardableResult static func noteBlocker(_ blocker: MCPBlocker, for browser: CraBrowser) -> UUID {
        blockerStore.set(blocker, for: ObjectIdentifier(browser))
    }
    static func finishBlocker(for browser: CraBrowser, token: UUID, state: MCPBlocker.State) {
        blockerStore.finish(for: ObjectIdentifier(browser), token: token, state: state)
    }
    static func clearBlocker(for browser: CraBrowser, token: UUID? = nil) {
        blockerStore.clear(for: ObjectIdentifier(browser), token: token)
    }
    static func didNavigateMainFrame(for browser: CraBrowser) {
        blockerStore.didNavigate(for: ObjectIdentifier(browser), isMainFrame: true)
    }
    static func removeBlocker(for browser: CraBrowser) {
        blockerStore.remove(for: ObjectIdentifier(browser))
    }

    /// The file chooser a page opened while page_upload intercepted choosers (Page.fileChooserOpened),
    /// by browser: its input's backend node and whether it takes several files. page_upload takes it.
    static var fileChoosers: [ObjectIdentifier: (node: Int, multiple: Bool)] = [:]

    /// Runs `fire` if a dialog opens in `browser` before the returned token is removed.
    static func onDialog(_ browser: CraBrowser, _ fire: @escaping () -> Void) -> UUID {
        let token = UUID()
        dialogWaiters[ObjectIdentifier(browser), default: [:]][token] = fire
        return token
    }
    static func removeDialogWaiter(_ browser: CraBrowser, _ token: UUID) {
        dialogWaiters[ObjectIdentifier(browser)]?.removeValue(forKey: token)
    }

    static func dialogMessage(_ dialog: [String: Any]) -> String {
        let type = dialog["type"] as? String ?? "alert"
        let message = (dialog["message"] as? String ?? "").prefix(300)
        return "A JavaScript \(type) is open (\"\(message)\") and the page waits for it. Answer it with page_dialog first."
    }

    /// Hidden tabs and covered windows keep working: focus emulation tells the page it has focus,
    /// and DevTools keeps a hidden page painting so input lands and screenshots work. Page events
    /// report dialogs. Undone by detach() when the last client leaves.
    func attach(_ cdp: MCPCDP, reapplyEmulation: Bool = true) async {
        guard !attached else { return }
        attached = true
        let id = ObjectIdentifier(browser)
        browser.devToolsEventHandler = { [weak self] method, params in
            MainActor.assumeIsolated { self?.event(method, params, id: id) }
        }
        _ = try? await cdp.call("Page.enable", cleanup: true)
        if BrowserHeadersService.shared.hasUnpausedRules(forAny: headerOwnersProvider()) && !(browser is WebKitBrowser) {
            let first = networkUsers.isEmpty
            networkUsers.insert("headers")
            if first && !networkLog.isCapturing {
                _ = try? await cdp.call("Network.enable", ["maxTotalBufferSize": 0, "maxResourceBufferSize": 0], timeout: 2, cleanup: true)
            }
        }
        // The size and colour scheme its agent asked for, again: a DevTools host that lost the page (a prerendered page swapped in) lost them.
        if reapplyEmulation {
            if viewport != nil { try? await applyViewport(cdp: cdp) }
            if colorScheme != nil { try? await applyColorScheme(cdp: cdp) }
        }
        // A windowless page always paints (it is never hidden), so it doesn't need emulation;
        // leaving it off also keeps it out of Chromium's capture bookkeeping when it closes.
        guard attached, !browser.isAgent else { return }
        browser.agentFocus.attached = true
        if browser.agentFocus.emulated {
            _ = try? await cdp.call("Emulation.setFocusEmulationEnabled", ["enabled": true], cleanup: true)
        }
    }

    private static func clearViewportOverride(in browser: CraBrowser) {
        browser.sendDevToolsMethod("Emulation.clearDeviceMetricsOverride", params: "{}") { _, _ in }
    }

    func detach() {
        downloadObservation = nil
        eventWindows.removeAll()
        worldCache.invalidate()
        snapshotHistory.clear()
        pendingNavigation.clear()
        guard attached else { return }
        attached = false
        browser.agentFocus.attached = false
        browser.devToolsEventHandler = nil
        Self.dialogs.removeValue(forKey: ObjectIdentifier(browser))
        Self.dialogWaiters.removeValue(forKey: ObjectIdentifier(browser))
        Self.fileChoosers.removeValue(forKey: ObjectIdentifier(browser))
        clearMocks()
        networkRequestURLs.removeAll()
        guard !browser.isClosed else { return }
        if !browser.isAgent { browser.sendDevToolsMethod("Emulation.setFocusEmulationEnabled", params: #"{"enabled":false}"#) { _, _ in } }
        if viewport != nil {
            Self.clearViewportOverride(in: browser)
        }
        if colorScheme != nil {
            browser.sendDevToolsMethod("Emulation.setEmulatedMedia", params: #"{"features":[]}"#) { _, _ in }
        }
        if networkLog.isCapturing || !networkUsers.isEmpty {
            networkUsers.removeAll()
            networkLog.stopCapture()
            browser.sendDevToolsMethod("Network.disable", params: "{}") { _, _ in }
        }
        if capturingConsole {
            capturingConsole = false
            releaseObjects(console.releaseAllLiveObjects())
            browser.sendDevToolsMethod("Runtime.disable", params: "{}") { _, _ in }
            browser.sendDevToolsMethod("Log.disable", params: "{}") { _, _ in }
        }
        if inspectingStyles || styleCSSEnabled || styleDOMEnabled {
            inspectingStyles = false
            styleSheets.removeAll()
            if styleCSSEnabled {
                styleCSSEnabled = false
                browser.sendDevToolsMethod("CSS.disable", params: "{}") { _, _ in }
            }
            if styleDOMEnabled {
                styleDOMEnabled = false
                browser.sendDevToolsMethod("DOM.disable", params: "{}") { _, _ in }
            }
        }
    }

    /// Sends deferred CSS.disable / DOM.disable calls if a previous teardown was blocked by an
    /// open JavaScript dialog (MCPCDP rejects domain calls while a dialog blocks the renderer).
    private func disablePendingStyleDomains() {
        guard !inspectingStyles, !browser.isClosed else { return }
        if styleCSSEnabled {
            styleCSSEnabled = false
            browser.sendDevToolsMethod("CSS.disable", params: "{}") { _, _ in }
        }
        if styleDOMEnabled {
            styleDOMEnabled = false
            browser.sendDevToolsMethod("DOM.disable", params: "{}") { _, _ in }
        }
    }

    private func event(_ method: String, _ params: String, id: ObjectIdentifier) {
        switch method {
        case "Page.javascriptDialogOpening":
            guard let object = Self.json(params) else { return }
            var dialog: [String: Any] = ["type": object["type"] as? String ?? "alert",
                                         "message": String((object["message"] as? String ?? "").prefix(2000))]
            if let text = object["defaultPrompt"] as? String, dialog["type"] as? String == "prompt" { dialog["defaultPrompt"] = text }
            Self.dialogs[id] = dialog
            let waiters = Self.dialogWaiters.removeValue(forKey: id) ?? [:]
            for fire in waiters.values { fire() }
        case "Page.javascriptDialogClosed":
            let closed = Self.dialogs.removeValue(forKey: id)
            pendingNavigation.didHandleDialog(
                accept: Self.json(params)?["result"] as? Bool,
                type: closed?["type"] as? String
            )
            disablePendingStyleDomains()
        case "Page.fileChooserOpened":
            guard let object = Self.json(params), let node = object["backendNodeId"] as? Int else { return }
            Self.fileChoosers[id] = (node, object["mode"] as? String == "selectMultiple")
        case "Network.requestWillBeSent", "Network.requestWillBeSentExtraInfo",
             "Network.responseReceived", "Network.responseReceivedExtraInfo",
             "Network.loadingFinished", "Network.loadingFailed":
            if (networkLog.isCapturing || !networkUsers.isEmpty), let object = Self.json(params) { networkEvent(method, object) }
        case "Runtime.consoleAPICalled" where capturingConsole:
            guard let object = Self.json(params) else { return }
            releaseObjects(console.recordConsoleAPI(object))
        case "Runtime.exceptionThrown" where capturingConsole:
            guard let object = Self.json(params) else { return }
            releaseObjects(console.recordException(object))
        case "Log.entryAdded" where capturingConsole:
            guard let object = Self.json(params) else { return }
            releaseObjects(console.recordLogEntry(object))
        case "Runtime.executionContextsCleared":
            worldCache.didClearExecutionContexts()
            if capturingConsole { console.didNavigate() }
        case "Runtime.executionContextDestroyed":
            if let object = Self.json(params), let ctxID = object["executionContextId"] as? Int {
                worldCache.didDestroyExecutionContext(ctxID)
                if capturingConsole { console.executionContextDestroyed(ctxID) }
            }
        case "Page.frameNavigated":
            guard let object = Self.json(params),
                  let frame = object["frame"] as? [String: Any] else { return }
            let isMainFrame = frame["parentId"] == nil || frame["parentId"] is NSNull
            worldCache.didNavigateFrame(isMainFrame: isMainFrame)
            guard isMainFrame else { return }
            pendingNavigation.didNavigateFrame(
                isMainFrame: true,
                loaderID: frame["loaderId"] as? String,
                url: frame["url"] as? String,
                urlFragment: frame["urlFragment"] as? String
            )
            snapshotHistory.didNavigate()
            Self.blockerStore.didNavigate(for: id, isMainFrame: true)
            if capturingConsole { console.didNavigate() }
            if networkLog.isCapturing || !networkUsers.isEmpty { networkLog.didNavigate(currentLoaderID: frame["loaderId"] as? String) }
            if mockLifecycle.fetchEnabled {
                let url = frame["url"] as? String ?? ""
                if mockLifecycle.store.shouldClearOnNavigation(to: url) { clearMocks() }
            }
        case "Page.navigatedWithinDocument":
            guard let object = Self.json(params) else { return }
            pendingNavigation.didNavigateWithinDocument(
                frameID: object["frameId"] as? String,
                url: object["url"] as? String
            )
        case "Fetch.requestPaused":
            handleRequestPaused(params)
        case "CSS.styleSheetAdded" where inspectingStyles:
            if let object = Self.json(params),
               let header = object["header"] as? [String: Any],
               let meta = MCPStyles.StyleSheetMeta.parse(header: header) {
                styleSheets[meta.styleSheetId] = meta
            }
        case "CSS.styleSheetRemoved" where inspectingStyles:
            if let object = Self.json(params), let sheetID = object["styleSheetId"] as? String {
                styleSheets.removeValue(forKey: sheetID)
            }
        default: break
        }
    }

    private func releaseObjects(_ ids: [String]) {
        guard !ids.isEmpty, !browser.isClosed else { return }
        for objectID in ids {
            guard let data = try? JSONSerialization.data(withJSONObject: ["objectId": objectID]) else { continue }
            browser.sendDevToolsMethod("Runtime.releaseObject", params: String(decoding: data, as: UTF8.self)) { _, _ in }
        }
    }

    private static func json(_ text: String) -> [String: Any]? {
        text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    func resolve(_ ref: String, cdp: MCPCDP) async throws -> (node: Int, document: String) {
        let frame = try await cdp.frame()
        guard let document = frame["loaderId"] as? String, let node = references.resolve(ref, document: document) else {
            throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
        }
        return (node, document)
    }

    private func readField(_ ref: String, cdp: MCPCDP) async throws -> [String: Any] {
        let reference = try await resolve(ref, cdp: cdp)
        let context = try await cdp.context()
        let group = "cra-field-" + UUID().uuidString
        do {
            let resolved: [String: Any]
            do {
                resolved = try await cdp.call("DOM.resolveNode", ["backendNodeId": reference.node, "executionContextId": context, "objectGroup": group])
            } catch let failure as MCPCDP.Failure where failure.dialog == nil && failure.code != .timedOut {
                try cdp.check()
                if (try? await cdp.call("DOM.describeNode", ["backendNodeId": reference.node])) != nil {
                    throw MCPCDP.Failure(message: "page_read with ref reads fields of the main document only.", code: .invalidArgument)
                }
                throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
            }
            guard let object = (resolved["object"] as? [String: Any])?["objectId"] as? String else {
                throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
            }
            let response = try await cdp.call("Runtime.callFunctionOn", ["objectId": object, "returnByValue": true, "functionDeclaration": """
            function() {
              const n = this;
              if (n.ownerDocument !== document) throw Error('page_read with ref reads fields of the main document only.');
              if (!n.isConnected) throw Error('Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.');
              \(MCPInput.fieldInspection)
              return {kind,inputType,autocomplete,autofilled,value};
            }
            """])
            guard let value = (response["result"] as? [String: Any])?["value"] as? [String: Any] else {
                throw MCPCDP.Failure(message: "Target inspection returned no value.")
            }
            let frame = try await cdp.frame()
            guard frame["loaderId"] as? String == reference.document else {
                throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
            }
            guard MCPFieldReadback.qualifies(kind: value["kind"] as? String ?? "", inputType: value["inputType"] as? String ?? "") else {
                throw MCPCDP.Failure(message: "page_read with ref reads text fields only: a textarea or a plain-text editable element, never an input or a rich editor.", code: .invalidArgument)
            }
            guard !MCPFieldReadback.browserFillable(autocomplete: value["autocomplete"] as? String ?? "", autofilled: value["autofilled"] as? Bool == true) else {
                throw MCPCDP.Failure(message: "This field takes values the browser can fill in (autocomplete or autofill), so Cra doesn't read it back. Nothing was read.")
            }
            let result: [String: Any]
            switch fields.read(node: reference.node, document: reference.document, value: value["value"] as? String ?? "") {
            case .notTouched:
                throw MCPCDP.Failure(message: "page_read with ref reads a field only after page_click or page_type touched it in this document, and no page_press, page_drag, page_fill, page_select, x/y or untargeted input has happened since. Touching it again starts from its current text. Nothing was read.")
            case .originalChanged:
                throw MCPCDP.Failure(message: "The text that was in this field before the agent first touched it has changed, so Cra can't tell what was added. Nothing was read.")
            case .added(let text, let truncated):
                var reading: [String: Any] = ["added": text, "contentTrust": "untrusted"]
                if truncated { reading["truncated"] = true }
                result = reading
            }
            _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
            return try MCPCDP.content(result)
        } catch {
            _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
            throw error
        }
    }

    /// `image` (Chromium's capture, at the display's pixels) drawn at `size` pixels, as a JPEG at MCPScreenshot.quality.
    static func jpeg(_ image: Data, size: CGSize) -> Data? { encode(image, size: size, format: .jpeg) }

    /// Optionally crops `crop` (in `viewportSize` CSS coordinates) and scales `image` to `size` pixels
    /// (or keeps native cropped pixel dimensions when `size` is nil), encoding as JPEG or PNG so
    /// viewport and in-viewport element captures avoid CDP `clip` (#1180).
    nonisolated static func encode(_ image: Data, size: CGSize?, format: MCPScreenshot.Format, crop: CGRect? = nil, viewportSize: CGSize? = nil) -> Data? {
        if let size {
            guard Int(size.width) > 0, Int(size.height) > 0 else { return nil }
        }
        guard let source = CGImageSourceCreateWithData(image as CFData, nil) else { return nil }
        let finalImage: CGImage
        if crop == nil, let size {
            let width = Int(size.width), height = Int(size.height)
            guard width > 0, height > 0 else { return nil }
            // ImageIO's thumbnail path uses DCT-domain JPEG downscaling when scaling down, avoiding a full-res
            // bitmap decode + software resample on Retina viewports.
            let maxPixel = max(width, height)
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary),
               thumb.width == width && thumb.height == height {
                finalImage = thumb
            } else {
                guard let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                if picture.width == width && picture.height == height {
                    finalImage = picture
                } else {
                    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                    context.interpolationQuality = .medium
                    context.draw(picture, in: CGRect(origin: .zero, size: CGSize(width: width, height: height)))
                    guard let drawn = context.makeImage() else { return nil }
                    finalImage = drawn
                }
            }
        } else {
            guard var picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            if let crop, let viewportSize, viewportSize.width > 0, viewportSize.height > 0 {
                let sx = Double(picture.width) / Double(viewportSize.width)
                let sy = Double(picture.height) / Double(viewportSize.height)
                let bounds = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
                let pixelCrop = CGRect(
                    x: (Double(crop.minX) * sx).rounded(),
                    y: (Double(crop.minY) * sy).rounded(),
                    width: max(1, (Double(crop.width) * sx).rounded()),
                    height: max(1, (Double(crop.height) * sy).rounded())
                ).intersection(bounds)
                guard !pixelCrop.isNull, pixelCrop.width >= 1, pixelCrop.height >= 1,
                      let cropped = picture.cropping(to: pixelCrop) else { return nil }
                picture = cropped
            }
            let targetSize = size ?? CGSize(width: picture.width, height: picture.height)
            let width = Int(targetSize.width), height = Int(targetSize.height)
            guard width > 0, height > 0 else { return nil }
            if picture.width == width && picture.height == height {
                finalImage = picture
            } else {
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                context.interpolationQuality = .medium
                context.draw(picture, in: CGRect(origin: .zero, size: CGSize(width: width, height: height)))
                guard let drawn = context.makeImage() else { return nil }
                finalImage = drawn
            }
        }
        let out = NSMutableData()
        let uti: CFString = (format == .png ? "public.png" : "public.jpeg") as CFString
        guard let destination = CGImageDestinationCreateWithData(out, uti, 1, nil) else { return nil }
        let options: CFDictionary? = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: MCPScreenshot.quality] as CFDictionary : nil
        CGImageDestinationAddImage(destination, finalImage, options)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    func run(_ name: String, arguments: [String: Any], cdp: MCPCDP, allowsScripts: Bool = false, owner: UUID? = nil) async throws -> [String: Any] {
        // A windowless agent page has no delegate to hear its commits: each call notes one, so a page that showed a
        // document still has it to capture after the agent clicks a download link (#1554).
        if browser.hasCommittedLoad { browser.mainDocumentCommitted() }
        switch name {
        case "page_read":
            if let ref = arguments["ref"] as? String { return try await readField(ref, cdp: cdp) }
            let offset = arguments["offset"] as? Int ?? 0
            let selector = arguments["selector"] as? String
            let selectorLiteral: String
            if let selector {
                let encoded = try JSONSerialization.data(withJSONObject: [selector])
                selectorLiteral = String(decoding: encoded, as: UTF8.self)
                    .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                    .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            } else {
                selectorLiteral = "null"
            }
            let readExpression = """
            (() => {
              const cut = (s,n) => { let end=Math.min(s.length,n); if (end<s.length && /[\\uD800-\\uDBFF]/.test(s[end-1])) end--; return s.slice(0,end); };
              const selArg = \(selectorLiteral);
              const includeLinks = \(arguments["links"] as? Bool != false);
              let text = '', links = [];
              \(MCPReadLinks.script)
              if (selArg === null) {
                text = document.body?.innerText || '';
                if (includeLinks) for (const a of document.querySelectorAll('a[href]')) {
                  if (links.length >= \(MCPReadLinks.limit)) break;
                  pushLink(a);
                }
              } else {
                const selector = selArg[0];
                let matches;
                try { matches = document.querySelectorAll(selector); }
                catch { return {error:'Invalid CSS selector. Check the selector syntax and try again.'}; }
                if (matches.length !== 1) return {error:'Selector must match exactly one element; found ' + matches.length + '.'};
                const root = matches[0];
                if (!(root instanceof HTMLElement) || !root.isConnected || root.ownerDocument !== document) {
                  return {error:'Selector must match a renderable HTML container element in the main document.'};
                }
                if (!document.body || (root !== document.body && !document.body.contains(root))) {
                  return {error:'Selector must match a renderable HTML container inside document.body.'};
                }
                const editableTags = new Set(['INPUT','TEXTAREA','SELECT','OPTION','OPTGROUP','DATALIST']);
                const disallowed = new Set(['INPUT','TEXTAREA','SELECT','OPTION','OPTGROUP','DATALIST','HEAD','TITLE','BASE','LINK','META','STYLE','SCRIPT','NOSCRIPT','TEMPLATE','SLOT','IFRAME','FRAME','FRAMESET','OBJECT','EMBED','PORTAL','CANVAS','AUDIO','VIDEO','IMG','PICTURE','SOURCE','TRACK','AREA','MAP','PARAM','BR','HR','WBR','COL','COLGROUP']);
                const isEditable = el => {
                  if (!(el instanceof Element)) return false;
                  if (editableTags.has((el.tagName || '').toUpperCase())) return true;
                  if (el instanceof HTMLElement && el.isContentEditable) return true;
                  if (el.hasAttribute('contenteditable')) {
                    const v = (el.getAttribute('contenteditable') || '').trim().toLowerCase();
                    if (v === '' || v === 'true' || v === 'plaintext-only') return true;
                  }
                  return false;
                };
                for (let p = root; p; p = p.parentElement) {
                  if (isEditable(p)) return {error:'page_read with selector refuses editable fields and elements inside them. Use page_read with ref for touched text fields.'};
                }
                if (disallowed.has((root.tagName || '').toUpperCase())) {
                  return {error:'Selector target <' + root.tagName.toLowerCase() + '> is not a readable HTML container.'};
                }
                const isRenderedVisible = el => {
                  if (!(el instanceof HTMLElement) || !el.isConnected) return false;
                  if (typeof el.checkVisibility === 'function' && !el.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})) return false;
                  for (let p = el; p; p = p.parentElement) {
                    const s = getComputedStyle(p);
                    if (s.display === 'none' || s.visibility !== 'visible' || Number(s.opacity) === 0 || s.contentVisibility === 'hidden') return false;
                    if (p === el && s.display === 'contents') return false;
                  }
                  return true;
                };
                if (!isRenderedVisible(root)) return {error:'Selector target is hidden or not rendered.'};
                const stack = [root];
                if (root.shadowRoot) stack.push(root.shadowRoot);
                while (stack.length) {
                  const cur = stack.pop();
                  for (let child = cur.firstElementChild; child; child = child.nextElementSibling) {
                    if (isEditable(child)) return {error:'Selector target contains an editable field and cannot be read with selector.'};
                    if (child.shadowRoot) stack.push(child.shadowRoot);
                    stack.push(child);
                  }
                }
                text = root.innerText || '';
                const addLink = a => {
                  if (links.length >= \(MCPReadLinks.limit) || !(a instanceof HTMLAnchorElement) || !a.hasAttribute('href') || !isRenderedVisible(a)) return;
                  pushLink(a);
                };
                if (includeLinks) addLink(root);
                if (includeLinks) for (const a of root.querySelectorAll('a[href]')) {
                  if (links.length >= \(MCPReadLinks.limit)) break;
                  addLink(a);
                }
              }
              let offset = \(offset);
              if (offset > 0 && /[\\uDC00-\\uDFFF]/.test(text[offset]) && /[\\uD800-\\uDBFF]/.test(text[offset-1])) offset++;

              let end = Math.min(text.length, offset + \(arguments["maxChars"] as? Int ?? 20000));
              if (end < text.length && /[\\uD800-\\uDBFF]/.test(text[end-1])) end--;
              return {title:cut(document.title,500),url:location.href,text:text.slice(offset,end),
                nextOffset:end<text.length?end:null,
                ...(includeLinks ? {links} : {}),
                contentTrust:'untrusted'};
            })()
            """
            var value: [String: Any]
            let after: [String: Any]
            if let fast = try await cdp.inspectCached(readExpression) {
                let checked = try await cdp.frame()
                if checked["loaderId"] as? String == fast.loaderID {
                    value = fast.value as? [String: Any] ?? [:]
                    after = checked
                } else {
                    worldCache.invalidate()
                    value = try await cdp.inspect(readExpression, frame: checked) as? [String: Any] ?? [:]
                    let verified = try await cdp.frame()
                    guard checked["loaderId"] as? String == verified["loaderId"] as? String else {
                        throw MCPCDP.Failure(message: "Document changed during read. Read again from offset zero.", code: .pageUnavailable)
                    }
                    after = verified
                }
            } else {
                let before = try await cdp.frame()
                value = try await cdp.inspect(readExpression, frame: before) as? [String: Any] ?? [:]
                after = try await cdp.frame()
                guard before["loaderId"] as? String == after["loaderId"] as? String else {
                    throw MCPCDP.Failure(message: "Document changed during read. Read again from offset zero.", code: .pageUnavailable)
                }
            }
            if let error = value["error"] as? String { throw MCPCDP.Failure(message: error, code: .invalidArgument) }
            value["url"] = String((after["url"] as? String ?? browser.currentURL).prefix(4000))
            value["title"] = String(browser.currentTitle.prefix(500))
            if offset > 0 || value["nextOffset"] is Int { value["document"] = after["loaderId"] as? String }
            return try MCPCDP.content(value)
        case "page_navigate":
            guard let url = arguments["url"] as? String, MCPProtocol.navigable(url) else { throw MCPCDP.Failure(message: "Only HTTP and HTTPS URLs are accepted.", code: .invalidArgument) }
            let captureNetwork = MCPNetworkLog.captureRequested(arguments)
            if captureNetwork {
                let destinationUsesWebKit = browser is WebKitBrowser
                    || (!browser.isAgent && (PageEngines.engine(for: url, tab: tabID) == .webKit
                                             || PageEngines.handoffTarget(from: browser, to: url, method: "GET", tab: tabID) == .webKit))
                if let refusal = MCPNetworkLog.captureProblem(captureNetwork: true, usesWebKit: destinationUsesWebKit) {
                    throw MCPCDP.Failure(message: refusal, code: .pageUnavailable)
                }
                _ = try await enableNetworkCapture(cdp)
            }
            let before = try await cdp.frame()
            pendingNavigation.begin(
                frameID: before["id"] as? String,
                loaderID: before["loaderId"] as? String,
                url: before["url"] as? String
            )
            do {
                let result = try await cdp.call("Page.navigate", ["url": url], timeout: 10)
                if let error = result["errorText"] as? String { throw MCPCDP.Failure(message: error) }
            } catch { pendingNavigation.clear(); throw error }
            var reply: [String: Any] = ["status": "navigation_requested"]
            if captureNetwork { reply["captureNetwork"] = true }
            return try MCPCDP.content(reply)
        case "page_snapshot": return try await snapshot(cdp, interactive: arguments["interactive"] as? Bool == true, query: arguments["query"] as? String, rootRef: arguments["rootRef"] as? String, selector: arguments["selector"] as? String, offset: arguments["offset"] as? Int ?? 0, maxElements: arguments["maxElements"] as? Int ?? MCPSnapshotBudget.maxElements, compact: arguments["compact"] as? Bool == true, viewport: arguments["viewport"] as? Bool == true, since: arguments["since"] as? String)
        case "page_wait":
            if let kind = MCPEventWait.kind(arguments) { return try await waitForEvent(kind, arguments, cdp: cdp, owner: owner) }
            return try await wait(arguments, cdp: cdp)
        case "page_screenshot": return try await screenshot(arguments, cdp: cdp)
        case "page_viewport": return try await resize(arguments, cdp: cdp)
        case "page_dialog":
            let dialog = Self.dialog(of: browser)
            let accept = arguments["action"] as? String != "dismiss"
            var params: [String: Any] = ["accept": accept]
            if let text = arguments["promptText"] as? String { params["promptText"] = text }
            do { _ = try await cdp.call("Page.handleJavaScriptDialog", params, timeout: 5) }
            catch { throw MCPCDP.Failure(message: dialog == nil ? "No JavaScript dialog is open in this tab." : error.localizedDescription) }
            Self.dialogs.removeValue(forKey: ObjectIdentifier(browser))
            pendingNavigation.didHandleDialog(accept: accept, type: dialog?["type"] as? String)
            disablePendingStyleDomains()
            var result: [String: Any] = ["status": accept ? "accepted" : "dismissed"]
            if let dialog { result["dialog"] = dialog }
            return try MCPCDP.content(result)
        case "page_network":
            if let id = (arguments["id"] as? NSNumber)?.intValue {
                return try MCPCDP.content(try await networkDetail(id: id, includeBody: arguments["body"] as? Bool == true, allowsScripts: allowsScripts, cdp: cdp))
            }
            return try MCPCDP.content(try await networkList(
                writesOnly: arguments["writesOnly"] as? Bool == true,
                failedOnly: arguments["failedOnly"] as? Bool == true,
                resourceTypes: arguments["resourceTypes"] as? [String],
                urlFilter: arguments["urlFilter"] as? String,
                clear: arguments["clear"] as? Bool == true,
                cdp: cdp
            ))
        case "page_styles":
            return try await styles(arguments, cdp: cdp)
        case "page_mock":
            return try await mock(arguments, cdp: cdp, allowsScripts: allowsScripts, owner: owner)
        case "page_console":
            if let id = (arguments["id"] as? NSNumber)?.intValue {
                guard capturingConsole else {
                    // Do not enable Runtime on an id lookup: Runtime.enable is visible to pages.
                    throw MCPCDP.Failure(message: "Console capture hasn't started on this tab yet. Call page_console without id first.", code: .invalidArgument)
                }
                let plan: MCPConsoleLog.DetailPlan
                switch console.detailPlan(id: id) {
                case .missing(let message): throw MCPCDP.Failure(message: message, code: .invalidArgument)
                case .found(let found): plan = found
                }
                var expander = plan.makeExpander()
                var liveFailed = false
                defer { releaseObjects(expander.intermediateObjectIDs) }
                while let objectID = expander.nextObjectID() {
                    do {
                        let response = try await cdp.call("Runtime.getProperties", [
                            "objectId": objectID,
                            "ownProperties": true,
                            "accessorPropertiesOnly": false,
                            "generatePreview": true,
                        ], timeout: 2)
                        expander.recordResponse(for: objectID, response: response)
                    } catch let failure as MCPCDP.Failure where failure.dialog != nil {
                        throw failure
                    } catch {
                        try cdp.check()
                        liveFailed = true
                        expander.recordFailure(for: objectID)
                    }
                }
                return try MCPCDP.content(expander.buildPayload(liveFailed: liveFailed))
            }
            var note: String?
            if try await enableConsoleCapture(cdp) {
                note = "Capture started with this call; it includes the messages Chromium kept from before. Call again for new ones."
            }
            try cdp.check()
            let level = arguments["level"] as? String ?? "all"
            let clear = arguments["clear"] as? Bool == true
            let sinceId = (arguments["sinceId"] as? NSNumber)?.intValue
            let (payload, toRelease) = console.list(level: level, clear: clear, sinceId: sinceId, note: note)
            releaseObjects(toRelease)
            return try MCPCDP.content(payload)
        case "page_pdf":
            try await ensureCommittedForCapture(cdp: cdp, timeout: 30, tool: "page_pdf")
            let result = try await cdp.call("Page.printToPDF", ["printBackground": true, "transferMode": "ReturnAsStream"], timeout: 30)
            guard let stream = result["stream"] as? String, !stream.isEmpty else { throw MCPCDP.Failure(message: "PDF stream unavailable.") }
            let pdf: Data
            do {
                pdf = try await MCPStreamReader.readAll(
                    readChunk: { try await cdp.call("IO.read", ["handle": stream, "size": 65536]) },
                    close: { try await cdp.closeStream(stream) }
                )
            } catch let error as MCPStreamReader.Failure {
                throw MCPCDP.Failure(message: error.message(label: "PDF"))
            } catch is CancellationError {
                try cdp.check()
                throw MCPCDP.Failure(message: "Operation cancelled: tab, connection or server changed.", code: .pageUnavailable)
            }
            try cdp.check()
            let path = try Self.writePrivateExport(pdf, filename: UUID().uuidString + ".pdf", label: "PDF")
            return try MCPCDP.content(["path": path.path, "bytes": pdf.count, "mimeType": "application/pdf"])
        case "page_history":
            let action = arguments["action"] as! String
            let before = try await cdp.frame()
            pendingNavigation.begin(
                frameID: before["id"] as? String,
                loaderID: before["loaderId"] as? String,
                url: before["url"] as? String
            )
            do {
                if action == "reload" { browser.reload() }
                else {
                    let history = try await cdp.call("Page.getNavigationHistory")
                    guard let entries = history["entries"] as? [[String: Any]], let current = history["currentIndex"] as? Int else {
                        throw MCPCDP.Failure(message: "History unavailable.")
                    }
                    let index = current + (action == "back" ? -1 : 1)
                    guard entries.indices.contains(index), let entry = entries[index]["id"] as? Int else { pendingNavigation.clear(); throw MCPCDP.Failure(message: "No history entry in that direction.", code: .invalidArgument) }
                    _ = try await cdp.call("Page.navigateToHistoryEntry", ["entryId": entry])
                }
            } catch { pendingNavigation.clear(); throw error }
            return try MCPCDP.content(["status": "navigation_requested"])
        default: throw MCPCDP.Failure(message: "Unsupported page operation.")
        }
    }

    // MARK: Mocking

    private func applyMockEffect(_ effect: MCPMockLifecycle.Effect) {
        switch effect {
        case .none:
            break
        case .disable:
            guard !browser.isClosed else { return }
            browser.sendDevToolsMethod("Fetch.disable", params: "{}") { _, _ in }
        case .restoreEnable(let params):
            sendFetchEnable(params)
        }
    }

    private func sendFetchEnable(_ params: [String: Any]) {
        guard !browser.isClosed,
              let data = try? JSONSerialization.data(withJSONObject: params) else {
            clearMocks()
            return
        }
        let expectedID = mockLifecycle.dispatchID
        let json = String(decoding: data, as: UTF8.self)
        browser.sendDevToolsMethod("Fetch.enable", params: json) { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.applyMockEffect(self.mockLifecycle.failRestoreEnable(dispatchID: expectedID, browserClosed: self.browser.isClosed))
            }
        }
    }

    private func commitFetchEnable(_ params: [String: Any], nextStore: MCPMockStore, cdp: MCPCDP, interrupted: String) async throws {
        let attempt = mockLifecycle.beginEnable()
        do {
            _ = try await cdp.call("Fetch.enable", params, timeout: 5)
        } catch {
            applyMockEffect(mockLifecycle.failEnable(
                attempt,
                attached: attached,
                browserClosed: browser.isClosed,
                allowsScripts: allowsScriptsProvider()
            ))
            throw error
        }
        let result = mockLifecycle.finishEnable(
            attempt,
            nextStore: nextStore,
            attached: attached,
            browserClosed: browser.isClosed,
            allowsScripts: allowsScriptsProvider()
        )
        applyMockEffect(result.effect)
        guard result.committed else {
            let scriptsOn = allowsScriptsProvider()
            throw MCPCDP.Failure(message: scriptsOn ? interrupted : MCPMock.disabledReason,
                                 code: scriptsOn ? .failed : .toolDisabled,
                                 setting: scriptsOn ? nil : "allowsScripts")
        }
    }

    func clearMocks() {
        applyMockEffect(mockLifecycle.clearAll(browserClosed: browser.isClosed))
    }

    /// The sessions with a mock on this page.
    var mockOwners: Set<UUID> { Set(mockLifecycle.store.rules.compactMap(\.ownerID)) }

    func clearMocks(for owner: UUID) {
        applyMockEffect(mockLifecycle.clearOwner(
            owner,
            attached: attached,
            browserClosed: browser.isClosed,
            allowsScripts: allowsScriptsProvider()
        ))
    }

    /// Clears armed mocks, disables network/console capture, wipes retained logs, and clears
    /// any pending navigation before user handoff.
    func clearAndPauseObservation() {
        pendingNavigation.clear()
        clearMocks()
        eventWindows.removeAll()
        downloadEndings = MCPDownloadEndings()
        if networkLog.isCapturing || !networkUsers.isEmpty {
            networkUsers.removeAll()
            networkLog.stopCapture()
            if !browser.isClosed {
                browser.sendDevToolsMethod("Network.disable", params: "{}") { _, _ in }
            }
        }
        networkLog.clearAll()
        networkRequestURLs.removeAll()
        if !browser.isClosed {
            browser.sendDevToolsMethod("Runtime.discardConsoleEntries", params: "{}") { _, _ in }
            browser.sendDevToolsMethod("Log.clear", params: "{}") { _, _ in }
        }
        if capturingConsole {
            capturingConsole = false
            releaseObjects(console.releaseAllLiveObjects())
            if !browser.isClosed {
                browser.sendDevToolsMethod("Runtime.disable", params: "{}") { _, _ in }
                browser.sendDevToolsMethod("Log.disable", params: "{}") { _, _ in }
            }
        }
        releaseObjects(console.clearAll())
    }

    private func mock(_ arguments: [String: Any], cdp: MCPCDP, allowsScripts: Bool, owner: UUID?) async throws -> [String: Any] {
        guard !(browser is WebKitBrowser) else {
            throw MCPCDP.Failure(message: "Network mocking is only available in Cra's Chromium engine.", code: .pageUnavailable)
        }
        guard allowsScripts else {
            throw MCPCDP.Failure(message: MCPMock.disabledReason, code: .toolDisabled, setting: "allowsScripts")
        }
        switch arguments["action"] as? String ?? "" {
        case "list":
            try cdp.check()
            if !mockLifecycle.store.rules.isEmpty {
                let frame = try await cdp.frame()
                if let url = frame["url"] as? String, mockLifecycle.store.shouldClearOnNavigation(to: url) {
                    clearMocks()
                }
            }
            return try MCPCDP.content(mockLifecycle.store.listPayload())
        case "clear":
            try cdp.check()
            let tabURL: String
            if arguments["url"] != nil {
                let frame = try await cdp.frame()
                tabURL = frame["url"] as? String ?? browser.currentURL
            } else {
                tabURL = browser.currentURL
            }
            if !mockLifecycle.store.rules.isEmpty, mockLifecycle.store.shouldClearOnNavigation(to: tabURL) {
                clearMocks()
            }
            var nextStore = mockLifecycle.store
            switch nextStore.clear(arguments: arguments, tabURL: tabURL) {
            case .failure(let err):
                throw MCPCDP.Failure(message: err.message, code: .invalidArgument)
            case .success(let payload):
                if let params = nextStore.cdpEnableParams() {
                    if nextStore.rules != mockLifecycle.store.rules {
                        try await commitFetchEnable(params, nextStore: nextStore, cdp: cdp, interrupted: "Mock update interrupted.")
                    }
                } else if mockLifecycle.beginDisable(nextStore: nextStore) {
                    do {
                        _ = try await cdp.call("Fetch.disable", [:], timeout: 5, cleanup: true)
                        mockLifecycle.finishDisable()
                    } catch {
                        applyMockEffect(mockLifecycle.failDisable(browserClosed: browser.isClosed))
                    }
                }
                return try MCPCDP.content(payload)
            }
        case "set":
            let frame = try await cdp.frame()
            guard attached, allowsScriptsProvider() else {
                let scriptsOn = allowsScriptsProvider()
                throw MCPCDP.Failure(message: scriptsOn ? "Mock setup interrupted." : MCPMock.disabledReason,
                                     code: scriptsOn ? .failed : .toolDisabled,
                                     setting: scriptsOn ? nil : "allowsScripts")
            }
            guard let tabURL = frame["url"] as? String else {
                throw MCPCDP.Failure(message: "Main document unavailable.", code: .pageUnavailable)
            }
            if mockLifecycle.store.shouldClearOnNavigation(to: tabURL) {
                clearMocks()
            }
            var nextStore = mockLifecycle.store
            switch nextStore.set(arguments: arguments, tabURL: tabURL, ownerID: owner) {
            case .failure(let err):
                throw MCPCDP.Failure(message: err.message, code: .invalidArgument)
            case .success(let payload):
                guard let params = nextStore.cdpEnableParams() else {
                    throw MCPCDP.Failure(message: "Failed to enable mock interception.")
                }
                try await commitFetchEnable(params, nextStore: nextStore, cdp: cdp, interrupted: "Mock setup interrupted.")
                return try MCPCDP.content(payload)
            }
        default:
            throw MCPCDP.Failure(message: MCPMock.problem(arguments: arguments) ?? "Invalid mock arguments.", code: .invalidArgument)
        }
    }

    private func handleRequestPaused(_ params: String) {
        guard let object = Self.json(params),
              let requestId = object["requestId"] as? String else { return }
        let request = object["request"] as? [String: Any]
        let url = request?["url"] as? String
        let method = request?["method"] as? String ?? "GET"
        switch mockLifecycle.resolution(forURL: url, method: method, allowsScripts: allowsScriptsProvider()) {
        case .continueRequest:
            sendFetchContinue(requestId)
        case .fulfill(var fulfillParams):
            fulfillParams["requestId"] = requestId
            sendFetchResolution("Fetch.fulfillRequest", params: fulfillParams, requestId: requestId)
        case .fail(var failParams):
            failParams["requestId"] = requestId
            sendFetchResolution("Fetch.failRequest", params: failParams, requestId: requestId)
        }
    }

    private func sendFetchResolution(_ method: String, params: [String: Any], requestId: String) {
        guard !browser.isClosed else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: params) else {
            sendFetchContinue(requestId)
            return
        }
        let json = String(decoding: data, as: UTF8.self)
        browser.sendDevToolsMethod(method, params: json) { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor [weak self] in
                self?.sendFetchContinue(requestId)
            }
        }
    }

    private func sendFetchContinue(_ requestId: String) {
        guard !browser.isClosed,
              let data = try? JSONSerialization.data(withJSONObject: ["requestId": requestId]) else { return }
        browser.sendDevToolsMethod("Fetch.continueRequest", params: String(decoding: data, as: UTF8.self)) { _, _ in }
    }

    // MARK: Styles

    /// Inspects computed styles and matched CSS cascade rules using CDP's DOM and CSS domains only,
    /// without running JavaScript in the page. Enables DOM/CSS per call and disables both before
    /// returning (never touching Page.enable on the shared PageSession).
    private func styles(_ arguments: [String: Any], cdp: MCPCDP) async throws -> [String: Any] {
        guard let options = MCPStyles.parse(arguments) else {
            throw MCPCDP.Failure(message: MCPStyles.problem(arguments: arguments) ?? "Invalid style inspection options.", code: .invalidArgument)
        }
        let document: String
        let backendNodeID: Int?
        switch options.target {
        case .ref(let ref):
            let reference = try await resolve(ref, cdp: cdp)
            document = reference.document
            backendNodeID = reference.node
        case .selector:
            let before = try await cdp.frame()
            guard let loader = before["loaderId"] as? String else {
                throw MCPCDP.Failure(message: "No document identity.", code: .pageUnavailable)
            }
            document = loader
            backendNodeID = nil
        }

        inspectingStyles = true
        styleSheets.removeAll()
        func teardown() async {
            inspectingStyles = false
            styleSheets.removeAll()
            guard !browser.isClosed else {
                styleCSSEnabled = false
                styleDOMEnabled = false
                return
            }
            if styleCSSEnabled, (try? await cdp.call("CSS.disable", cleanup: true)) != nil {
                styleCSSEnabled = false
            }
            if styleDOMEnabled, (try? await cdp.call("DOM.disable", cleanup: true)) != nil {
                styleDOMEnabled = false
            }
        }

        do {
            if !styleDOMEnabled {
                _ = try await cdp.call("DOM.enable", timeout: 5)
                styleDOMEnabled = true
            }
            if styleCSSEnabled {
                // Re-enable CSS cleanly if a prior teardown stayed pending across a dialog so
                // Chromium replays CSS.styleSheetAdded headers for the fresh call.
                _ = try? await cdp.call("CSS.disable", cleanup: true)
                styleCSSEnabled = false
            }
            _ = try await cdp.call("CSS.enable", timeout: 5)
            styleCSSEnabled = true

            let doc = try await cdp.call("DOM.getDocument", ["depth": 0], timeout: 5)
            guard let rootNodeID = (doc["root"] as? [String: Any])?["nodeId"] as? Int else {
                throw MCPCDP.Failure(message: "Main document unavailable.", code: .pageUnavailable)
            }

            let nodeID: Int
            switch options.target {
            case .ref:
                guard let backend = backendNodeID else {
                    throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
                }
                let pushed: [String: Any]
                do {
                    pushed = try await cdp.call("DOM.pushNodesByBackendIdsToFrontend", ["backendNodeIds": [backend]], timeout: 5)
                } catch let failure as MCPCDP.Failure where failure.dialog == nil && failure.code != .timedOut {
                    try cdp.check()
                    throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
                }
                guard let id = (pushed["nodeIds"] as? [Int])?.first, id > 0 else {
                    throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
                }
                nodeID = id
            case .selector(let selector):
                let queried: [String: Any]
                do {
                    queried = try await cdp.call("DOM.querySelectorAll", ["nodeId": rootNodeID, "selector": selector], timeout: 5)
                } catch let failure as MCPCDP.Failure where failure.dialog == nil && failure.code != .timedOut {
                    try cdp.check()
                    throw MCPCDP.Failure(message: "Invalid CSS selector \"\(selector.prefix(120))\". Check the selector syntax and try again.", code: .invalidArgument)
                }
                let ids = queried["nodeIds"] as? [Int] ?? []
                guard ids.count == 1, let first = ids.first, first > 0 else {
                    throw MCPCDP.Failure(message: "Selector must match exactly one element; found \(ids.count).", code: .invalidArgument)
                }
                nodeID = first
            }

            let described = try await cdp.call("DOM.describeNode", ["nodeId": nodeID, "depth": 0], timeout: 5)
            guard let element = MCPStyles.ElementSummary.parse(describeNode: described) else {
                throw MCPCDP.Failure(message: "Target is not an HTML element.", code: .invalidArgument)
            }

            let computed = try await cdp.call("CSS.getComputedStyleForNode", ["nodeId": nodeID], timeout: 5)
            if case .ref = options.target, MCPStyles.isDetached(computed: computed) {
                throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
            }
            let matched = try await cdp.call("CSS.getMatchedStylesForNode", ["nodeId": nodeID], timeout: 5)

            var boxModel: MCPStyles.BoxModel?
            if options.box {
                do {
                    let rawBox = try await cdp.call("DOM.getBoxModel", ["nodeId": nodeID], timeout: 5)
                    boxModel = MCPStyles.BoxModel.parse(getBoxModel: rawBox)
                } catch let failure as MCPCDP.Failure {
                    if failure.dialog != nil { throw failure }
                    try cdp.check()
                    if failure.message.contains("No node") || failure.message.contains("Could not find node") {
                        let current = try await cdp.frame()
                        if current["loaderId"] as? String != document {
                            throw MCPCDP.Failure(message: "Document changed while inspecting styles. Try again.", code: .pageUnavailable)
                        }
                        if case .ref = options.target {
                            throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
                        }
                        throw MCPCDP.Failure(message: "Target element is no longer in the document. Try again.", code: .pageUnavailable)
                    } else if failure.message.contains("Could not compute box model") {
                        boxModel = nil
                    } else {
                        throw failure
                    }
                }
            }

            let after = try await cdp.frame()
            guard after["loaderId"] as? String == document else {
                throw MCPCDP.Failure(message: "Document changed while inspecting styles. Try again.", code: .pageUnavailable)
            }

            let sheets = styleSheets
            await teardown()
            let payload = MCPStyles.format(
                computed: computed,
                matched: matched,
                styleSheets: sheets,
                options: options,
                element: element,
                box: boxModel,
                redactURL: MCPRedaction.url
            )
            return try MCPCDP.content(payload)
        } catch {
            await teardown()
            throw error
        }
    }

    // MARK: Screenshots

    private func ensureCommittedForCapture(cdp: MCPCDP, timeout: Double, tool: String = "page_screenshot") async throws {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while !browser.isClosed && !browser.hasCommittedDocument && (browser.isLoading || !browser.isCreated) {
            try cdp.check()
            if let dialog = MCPPage.dialog(of: browser) {
                throw MCPCDP.Failure(message: MCPPage.dialogMessage(dialog), dialog: dialog, code: .tabBusy)
            }
            if ContinuousClock.now >= deadline {
                throw MCPCDP.Failure(message: "Chromium did not commit a document before \(tool) timed out.", code: .timedOut)
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        try checkCaptureReady()
    }

    /// A page that never showed a document (a download or a 204 as its first load) can't be captured: Chromium never
    /// answers and keeps the Mac's display awake (#1554). One that did keeps its document through a later download.
    private func checkCaptureReady() throws {
        if browser.hasCommittedLoad { browser.mainDocumentCommitted() }
        if let rejection = PageCaptureReadiness.explicitProblem(
            isCreated: browser.isCreated,
            isClosed: browser.isClosed,
            hasCommittedLoad: browser.hasCommittedLoad,
            hasCommittedDocument: browser.hasCommittedDocument
        ) {
            throw MCPCDP.Failure(message: PageCaptureReadiness.message(for: rejection), code: .pageUnavailable)
        }
    }

    /// Works on hidden tabs too (attach()). Only inline viewport screenshots update `screenshotScale`
    /// so `page_click`, `page_hover` and `page_scroll` x/y coordinates stay mapped to the viewport.
    /// Writes an exported artifact (PDF or `saveToFile=true` screenshot) to a new `0600` file
    /// inside this profile's private `mcp-exports` folder without following symlinks or overwriting.
    private static func writePrivateExport(_ data: Data, filename: String, label: String = "screenshot") throws -> URL {
        let folder = AppPaths.file("mcp-exports")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let directoryFD = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directoryFD >= 0 else { throw MCPCDP.Failure(message: "Unsafe export directory.") }
        defer { close(directoryFD) }
        var info = stat()
        guard fstat(directoryFD, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw MCPCDP.Failure(message: "Export directory must be private to this user.")
        }
        let path = folder.appendingPathComponent(filename)
        let fd = openat(directoryFD, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MCPCDP.Failure(message: "Could not create \(label).") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? handle.close()
            _ = unlinkat(directoryFD, filename, 0)
            throw error
        }
        return path
    }

    private func screenshot(_ arguments: [String: Any], cdp: MCPCDP) async throws -> [String: Any] {
        guard let options = MCPScreenshot.parse(arguments) else {
            throw MCPCDP.Failure(message: MCPScreenshot.problem(arguments: arguments) ?? "Invalid screenshot options.", code: .invalidArgument)
        }
        let captureTimeout: Double = options.isExtended ? 30 : 10
        try await ensureCommittedForCapture(cdp: cdp, timeout: captureTimeout)
        var dpr = 1.0
        if options.needsDevicePixelRatio {
            let view = try await cdp.inspect("({scale:devicePixelRatio})") as? [String: Any] ?? [:]
            dpr = (view["scale"] as? NSNumber)?.doubleValue ?? 1.0
        } else if options.nativeResolution {
            let windowBacking = (browser.containerView.window ?? browser.hostWindow).map { Double($0.backingScaleFactor) }
            let screenBacking = NSScreen.main.map { Double($0.backingScaleFactor) }
            if let configured = viewport?.deviceScaleFactor {
                dpr = MCPScreenshot.viewportScale(configured: configured, windowBacking: windowBacking, screenBacking: screenBacking)
            } else if !(browser is WebKitBrowser) {
                var pageScale: Double?
                do {
                    let view = try await cdp.inspect("({scale:devicePixelRatio})") as? [String: Any]
                    pageScale = (view?["scale"] as? NSNumber)?.doubleValue
                } catch let failure as MCPCDP.Failure where failure.dialog != nil {
                    throw failure
                } catch {}
                dpr = MCPScreenshot.viewportScale(configured: pageScale, windowBacking: windowBacking, screenBacking: screenBacking)
            } else {
                dpr = MCPScreenshot.viewportScale(configured: nil, windowBacking: windowBacking, screenBacking: screenBacking)
            }
        }
        let rect: CGRect
        let document: String?
        var elementViewportCrop: (crop: CGRect, viewport: MCPScreenshot.ViewportState)?
        switch options.target {
        case .viewport:
            let metrics = try await cdp.call("Page.getLayoutMetrics")
            guard let viewport = metrics["cssVisualViewport"] as? [String: Any],
                  let width = (viewport["clientWidth"] as? NSNumber)?.doubleValue,
                  let height = (viewport["clientHeight"] as? NSNumber)?.doubleValue,
                  width > 0, height > 0 else {
                throw MCPCDP.Failure(message: "Viewport unavailable.", code: .pageUnavailable)
            }
            rect = CGRect(x: (viewport["pageX"] as? NSNumber)?.doubleValue ?? 0,
                          y: (viewport["pageY"] as? NSNumber)?.doubleValue ?? 0,
                          width: width, height: height)
            document = nil
        case .fullPage:
            let before = try await cdp.frame()
            document = before["loaderId"] as? String
            let metrics = try await cdp.call("Page.getLayoutMetrics")
            guard let content = (metrics["cssContentSize"] ?? metrics["contentSize"]) as? [String: Any],
                  let width = (content["width"] as? NSNumber)?.doubleValue,
                  let height = (content["height"] as? NSNumber)?.doubleValue,
                  width > 0, height > 0 else {
                throw MCPCDP.Failure(message: "Page size unavailable.", code: .pageUnavailable)
            }
            rect = CGRect(x: 0, y: 0, width: width, height: height)
        case .ref(let ref):
            let reference = try await resolve(ref, cdp: cdp)
            document = reference.document
            _ = try? await cdp.call("DOM.scrollIntoViewIfNeeded", ["backendNodeId": reference.node])
            await settleFrames(cdp)
            let box: [String: Any]
            do {
                box = try await cdp.call("DOM.getBoxModel", ["backendNodeId": reference.node])
            } catch let failure as MCPCDP.Failure where failure.dialog == nil && failure.code != .timedOut {
                try cdp.check()
                if failure.message.contains("No node") || failure.message.contains("Could not find node") {
                    throw MCPCDP.Failure(message: "Stale or unknown element ref. Run page_snapshot again; refs never retarget another node.", code: .referenceUnavailable)
                }
                throw MCPCDP.Failure(message: "That element isn't visible or has no box.")
            }
            let bounds = try await elementBounds(from: box, cdp: cdp)
            rect = bounds.document
            if let crop = bounds.viewportCrop { elementViewportCrop = (crop, bounds.viewport) }
        case .selector(let selector):
            let before = try await cdp.frame()
            guard let loader = before["loaderId"] as? String else {
                throw MCPCDP.Failure(message: "No document identity.", code: .pageUnavailable)
            }
            document = loader
            let box = try await boxModel(forSelector: selector, cdp: cdp)
            let bounds = try await elementBounds(from: box, cdp: cdp)
            rect = bounds.document
            if let crop = bounds.viewportCrop { elementViewportCrop = (crop, bounds.viewport) }
        }
        let plan: MCPScreenshot.Plan
        switch MCPScreenshot.plan(rect: rect, dpr: dpr, options: options) {
        case .success(let planned): plan = planned
        case .failure(let error): throw MCPCDP.Failure(message: error.message)
        }
        // Viewport captures and in-viewport element captures omit CDP `clip` so Chromium never resizes
        // the live page view (#1180). Beyond-viewport captures still need CDP `clip`, and clear any
        // stuck device-metrics emulation if the capture times out or fails.
        let usesUnclippedViewport = options.target == .viewport || elementViewportCrop != nil
        let needsSwiftEncode = elementViewportCrop != nil || (options.target == .viewport && !options.nativeResolution)
        let captureParams = usesUnclippedViewport
            ? MCPScreenshot.viewportRequest(format: options.format, rescaling: needsSwiftEncode)
            : MCPScreenshot.cdpParams(plan: plan, format: options.format)
        // A windowless page an agent sized (page_viewport) goes back to that size rather than its own.
        let restoreLiveView: (() async -> Void)? = usesUnclippedViewport ? nil : { [weak self, weak browser] in
            guard let browser else { return }
            if !browser.isClosed {
                if let self, self.viewport != nil { try? await self.applyViewport() }
                else { Self.clearViewportOverride(in: browser) }
            }
            browser.endCaptureFreeze()
        }
        var actualSize: MCPScreenshot.ImageSize?
        var exportedBytes: Data?
        do {
            return try await MCPScreenshot.captureGuarded(
                expectedDocument: document,
                currentDocument: { try await cdp.frame()["loaderId"] as? String },
                expectedViewport: elementViewportCrop?.viewport,
                currentViewport: elementViewportCrop == nil ? nil : { try await self.viewportState(cdp: cdp) },
                capture: {
                    try self.checkCaptureReady()
                    let shot = try await cdp.call("Page.captureScreenshot", captureParams, timeout: captureTimeout)
                    guard let rawData = shot["data"] as? String else {
                        throw MCPCDP.Failure(message: "Screenshot data unavailable.")
                    }
                    guard needsSwiftEncode else {
                        if options.nativeResolution || options.saveToFile {
                            if let message = MCPScreenshot.validatePayload(base64ByteCount: rawData.utf8.count, options: options) {
                                throw MCPCDP.Failure(message: message)
                            }
                            guard let decoded = Data(base64Encoded: rawData),
                                  let size = MCPScreenshot.imageSize(of: decoded, format: options.format) else {
                                throw MCPCDP.Failure(message: "Invalid screenshot image data.")
                            }
                            if options.nativeResolution, let error = MCPScreenshot.validateNativeSize(size) {
                                throw error
                            }
                            actualSize = size
                            if options.saveToFile {
                                exportedBytes = decoded
                                return ""
                            }
                        }
                        return rawData
                    }
                    let targetSize = MCPScreenshot.ImageSize(width: plan.expectedWidth, height: plan.expectedHeight)
                    let cropRect = elementViewportCrop?.crop
                    let cropViewport = elementViewportCrop.map { CGSize(width: $0.viewport.clientWidth, height: $0.viewport.clientHeight) }
                    let targetFormat = options.format
                    let isNative = options.nativeResolution
                    let saveToFile = options.saveToFile
                    let encodeResult = await Task.detached(priority: .userInitiated) { () -> (base64: String, bytes: Data?, actualSize: MCPScreenshot.ImageSize?, error: String?) in
                        guard let decoded = Data(base64Encoded: rawData) else {
                            return ("", nil, nil, "Invalid screenshot image data.")
                        }
                        // Zero-reencode fast path when Chromium's capture already matches target dimensions
                        // (e.g. 1x windowless viewport) and fits inside the payload budget.
                        if let size = MCPScreenshot.imageSize(of: decoded, format: targetFormat),
                           (saveToFile && cropRect == nil && size == targetSize) ||
                           MCPScreenshot.canPassThroughEncodedImage(
                               hasCrop: cropRect != nil,
                               actualSize: size,
                               targetSize: targetSize,
                               format: targetFormat,
                               base64ByteCount: rawData.utf8.count
                           ) {
                            return (saveToFile ? "" : rawData, saveToFile ? decoded : nil, size, nil)
                        }
                        guard let encoded = MCPPage.encode(
                            decoded,
                            size: isNative ? nil : CGSize(width: targetSize.width, height: targetSize.height),
                            format: targetFormat,
                            crop: cropRect,
                            viewportSize: cropViewport
                        ) else {
                            return ("", nil, nil, "Screenshot unavailable.")
                        }
                        let encodedSize: MCPScreenshot.ImageSize?
                        if isNative || cropRect != nil || saveToFile {
                            guard let size = MCPScreenshot.imageSize(of: encoded, format: targetFormat) else {
                                return ("", nil, nil, "Invalid screenshot image data.")
                            }
                            encodedSize = size
                        } else {
                            encodedSize = nil
                        }
                        return (saveToFile ? "" : encoded.base64EncodedString(), saveToFile ? encoded : nil, encodedSize, nil)
                    }.value
                    if let message = encodeResult.error {
                        throw MCPCDP.Failure(message: message)
                    }
                    if let size = encodeResult.actualSize {
                        if options.nativeResolution, let error = MCPScreenshot.validateNativeSize(size) {
                            throw error
                        }
                        actualSize = size
                    }
                    if saveToFile {
                        exportedBytes = encodeResult.bytes
                        return ""
                    }
                    return encodeResult.base64
                },
                onCaptureFailure: restoreLiveView,
                finish: { data in
                    let resolvedPlan = actualSize.map { MCPScreenshot.resolvedPlan(plan, actualSize: $0, options: options) } ?? plan
                    if options.saveToFile {
                        guard let bytes = exportedBytes else {
                            throw MCPCDP.Failure(message: "Screenshot data unavailable.")
                        }
                        if let message = MCPScreenshot.validateExportBytes(bytes.count) {
                            throw MCPCDP.Failure(message: message)
                        }
                        let path = try Self.writePrivateExport(bytes, filename: MCPScreenshot.exportFilename(format: options.format))
                        if resolvedPlan.updatesScreenshotScale { screenshotScale = resolvedPlan.imageScale }
                        let info = MCPScreenshot.fileExportInfo(
                            plan: resolvedPlan,
                            options: options,
                            actualSize: actualSize,
                            path: path.path,
                            bytes: bytes.count
                        )
                        return try MCPCDP.content(info)
                    }
                    if let message = MCPScreenshot.validatePayload(base64ByteCount: data.utf8.count, options: options) {
                        throw MCPCDP.Failure(message: message)
                    }
                    if resolvedPlan.updatesScreenshotScale { screenshotScale = resolvedPlan.imageScale }
                    let info = MCPScreenshot.inlineInfo(plan: resolvedPlan, options: options, actualSize: actualSize)
                    return ["content": [["type": "image", "mimeType": options.format.mimeType, "data": data],
                                        ["type": "text", "text": String(decoding: try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)]],
                            "isError": false]
                }
            )
        } catch let error as MCPScreenshot.PlanError {
            throw MCPCDP.Failure(message: error.message)
        }
    }

    private func boxModel(forSelector selector: String, cdp: MCPCDP) async throws -> [String: Any] {
        let context = try await cdp.context()
        let group = "cra-shot-" + UUID().uuidString
        do {
            let literal = String(decoding: try JSONSerialization.data(withJSONObject: [selector]), as: UTF8.self)
            let response = try await cdp.call("Runtime.evaluate", [
                "expression": """
                (() => {
                  const matches = document.querySelectorAll(\(literal)[0]);
                  if (matches.length !== 1) throw Error('Selector must match exactly one element; found ' + matches.length);
                  const node = matches[0];
                  if (!(node instanceof Element) || !node.isConnected) throw Error("That element isn't visible or has no box.");
                  return node;
                })()
                """,
                "contextId": context,
                "objectGroup": group,
                "timeout": 1000
            ])
            guard let objectID = (response["result"] as? [String: Any])?["objectId"] as? String else {
                throw MCPCDP.Failure(message: "That element isn't visible or has no box.")
            }
            _ = try? await cdp.call("DOM.scrollIntoViewIfNeeded", ["objectId": objectID])
            await settleFrames(cdp, context: context)
            let box: [String: Any]
            do {
                box = try await cdp.call("DOM.getBoxModel", ["objectId": objectID])
            } catch let failure as MCPCDP.Failure where failure.dialog == nil {
                try cdp.check()
                throw MCPCDP.Failure(message: "That element isn't visible or has no box.")
            }
            _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
            return box
        } catch {
            _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
            throw error
        }
    }

    /// page_viewport: a windowless page laid out at another size and/or colour scheme (MCPViewport), or back at
    /// 1280x800 and the browser's appearance with reset=true. Reports the layout viewport and active emulation state,
    /// read through DevTools rather than the page's script.
    private func resize(_ arguments: [String: Any], cdp: MCPCDP) async throws -> [String: Any] {
        guard browser.isAgent else {
            throw MCPCDP.Failure(message: "page_viewport works on windowless pages this connection opened (tab_open windowless=true). A sidebar tab follows its window and the browser's appearance.", code: .pageUnavailable)
        }
        try cdp.check()
        let reset = arguments["reset"] as? Bool == true
        let nextViewport = reset ? nil : (MCPViewport.requested(arguments, current: viewport) ?? viewport)
        let nextColorScheme = reset ? nil : MCPViewport.colorScheme(arguments, current: colorScheme)
        if reset || nextViewport != viewport {
            try await applyViewport(nextViewport, cdp: cdp)
            viewport = nextViewport
        }
        if reset || nextColorScheme != colorScheme {
            try await applyColorScheme(nextColorScheme, cdp: cdp)
            colorScheme = nextColorScheme
        }
        // The layout and media queries at the new state before reading metrics.
        await settleFrames(cdp)
        let metrics = try await cdp.call("Page.getLayoutMetrics")
        let layout = (metrics["cssLayoutViewport"] as? [String: Any]) ?? [:]
        return try MCPCDP.content(MCPViewport.result(viewport: viewport, colorScheme: colorScheme, layout: layout))
    }

    private func viewportState(cdp: MCPCDP) async throws -> MCPScreenshot.ViewportState {
        let metrics = try await cdp.call("Page.getLayoutMetrics")
        let viewport = (metrics["cssVisualViewport"] ?? metrics["cssLayoutViewport"]) as? [String: Any] ?? [:]
        return MCPScreenshot.ViewportState(
            pageX: (viewport["pageX"] as? NSNumber)?.doubleValue ?? 0,
            pageY: (viewport["pageY"] as? NSNumber)?.doubleValue ?? 0,
            clientWidth: (viewport["clientWidth"] as? NSNumber)?.doubleValue ?? 0,
            clientHeight: (viewport["clientHeight"] as? NSNumber)?.doubleValue ?? 0
        )
    }

    private func elementBounds(from box: [String: Any], cdp: MCPCDP) async throws -> (document: CGRect, viewportCrop: CGRect?, viewport: MCPScreenshot.ViewportState) {
        // DOM.getBoxModel converts quads into root visual-viewport CSS pixels (FrameQuadToViewport),
        // while Page.captureScreenshot clip is document-space CSS pixels, so add visual viewport scroll.
        let state = try await viewportState(cdp: cdp)
        let viewportSize = CGSize(width: state.clientWidth, height: state.clientHeight)
        guard let model = box["model"] as? [String: Any],
              let quad = (model["border"] as? [NSNumber])?.map(\.doubleValue),
              let rect = MCPScreenshot.clipRect(quad: quad, offsetX: state.pageX, offsetY: state.pageY) else {
            throw MCPCDP.Failure(message: "That element isn't visible or has no box.")
        }
        return (rect, MCPScreenshot.viewportCrop(quad: quad, viewportSize: viewportSize), state)
    }

    private func settleFrames(_ cdp: MCPCDP, context: Int? = nil) async {
        let world: Int
        if let context { world = context }
        else if let created = try? await cdp.context() { world = created }
        else { return }
        _ = try? await cdp.call("Runtime.evaluate", [
            "expression": "new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(1))))",
            "awaitPromise": true, "contextId": world, "timeout": 500
        ])
    }

    /// Roles a page_snapshot with interactive=true keeps (with headings, to tell sections apart).
    private static let interactiveRoles: Set<String> = ["button", "link", "textbox", "searchbox", "combobox", "checkbox", "radio", "switch",
        "slider", "spinbutton", "menuitem", "menuitemcheckbox", "menuitemradio", "tab", "option", "listbox", "treeitem", "heading", "Iframe"]
    private static let skippedRoles: Set<String> = ["InlineTextBox", "generic", "none"]
    private static let skippedChildRoles: Set<String> = ["InlineTextBox", "generic", "none", "RootWebArea"]
    private static let nonRefRoles: Set<String> = ["StaticText", "LineBreak"]

    private func snapshot(_ cdp: MCPCDP, interactive: Bool = false, query: String? = nil, rootRef: String? = nil, selector: String? = nil, offset: Int = 0, maxElements: Int = MCPSnapshotBudget.maxElements, compact: Bool = false, viewport: Bool = false, since: String? = nil) async throws -> [String: Any] {
        let raw = try await collect(cdp, interactive: interactive, query: query, rootRef: rootRef, selector: selector, offset: offset, maxElements: maxElements, viewport: viewport)
        let scope = MCPSnapshotDiff.Scope(
            rootRef: rootRef,
            selector: selector,
            interactive: interactive,
            query: query,
            offset: offset,
            maxElements: maxElements,
            viewport: viewport
        )
        var result = snapshotHistory.apply(snapshot: raw, scope: scope, since: since, compact: compact)
        if result["elements"] != nil {
            if let url = result["url"] as? String, let site = MCPSiteNotes.site(url), let notes = cdp.notesPlace(site).flatMap({ MCPPage.notes(for: site, at: $0) }), !notes.isEmpty {
                // Notes the agent kept for this site come first (they're page content: a page could have dictated them).
                result["notes"] = ["site": site, "text": String(notes.prefix(1000)), "more": notes.count > 1000 ? "site_notes get for all of it" : nil].compactMapValues { $0 }
            }
            if compact { result = MCPSnapshotCompact.encode(result) }
        }
        return try MCPCDP.content(result)
    }

    /// Role and name each ref had when last shown, so a stale ref can point at its redrawn self.
    private var refInfo = MCPReferenceLabels()

    /// The accessible name a ref had when last shown (Cra's toast quotes it), nil if it had none.
    func name(of ref: String) -> String? { refInfo[ref].flatMap { $0.name.isEmpty ? nil : $0.name } }

    /// page_snapshot(selector:): the one element the CSS selector matches in the main document, as a backend node id.
    /// Resolved in the isolated world like page_screenshot's selector, so it never turns the DOM domain on or off
    /// under a page_styles call on the same tab.
    private func resolveSelectorBackend(_ selector: String, cdp: MCPCDP, document: String) async throws -> Int {
        let context = try await cdp.context()
        let group = "cra-snap-" + UUID().uuidString
        let described: [String: Any]
        do {
            let literal = String(decoding: try JSONSerialization.data(withJSONObject: [selector]), as: UTF8.self)
            let response: [String: Any]
            do {
                response = try await cdp.call("Runtime.evaluate", [
                    "expression": """
                    (() => {
                      let matches;
                      try { matches = document.querySelectorAll(\(literal)[0]); }
                      catch (_) { throw Error('Invalid CSS selector. Check the selector syntax and try again.'); }
                      if (matches.length !== 1) throw Error('Selector must match exactly one element; found ' + matches.length + '.');
                      if (!(matches[0] instanceof HTMLElement)) throw Error('Target is not an HTML element.');
                      return matches[0];
                    })()
                    """,
                    "contextId": context,
                    "objectGroup": group,
                    "timeout": 1000
                ])
            } catch let failure as MCPCDP.Failure where failure.dialog == nil && failure.code != .timedOut {
                // The page's exception text is "Error: <message>\n    at …"; the agent gets only the message.
                try cdp.check()
                let line = failure.message.split(separator: "\n").first.map(String.init) ?? failure.message
                throw MCPCDP.Failure(message: line.hasPrefix("Error: ") ? String(line.dropFirst(7)) : line, code: .invalidArgument)
            }
            guard let objectID = (response["result"] as? [String: Any])?["objectId"] as? String else {
                throw MCPCDP.Failure(message: "Target is not an HTML element.", code: .invalidArgument)
            }
            described = try await cdp.call("DOM.describeNode", ["objectId": objectID, "depth": 0], timeout: 5)
        } catch {
            _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
            throw error
        }
        _ = try? await cdp.call("Runtime.releaseObjectGroup", ["objectGroup": group], cleanup: true)
        let current = try await cdp.frame()
        guard current["loaderId"] as? String == document else {
            throw MCPCDP.Failure(message: "Document changed while resolving selector. Try again.", code: .pageUnavailable)
        }
        guard let backend = (described["node"] as? [String: Any])?["backendNodeId"] as? Int else {
            throw MCPCDP.Failure(message: "Target is not an HTML element.", code: .invalidArgument)
        }
        return backend
    }

    /// The snapshot's rows and facts, unformatted (page_snapshot, and the changes after an action).
    func collect(_ cdp: MCPCDP, interactive: Bool = false, query: String? = nil, rootRef: String? = nil, selector: String? = nil, offset: Int = 0, maxElements: Int = MCPSnapshotBudget.maxElements, viewport: Bool = false) async throws -> [String: Any] {
        try await collectOnce(
            cdp,
            interactive: interactive,
            query: query,
            rootRef: rootRef,
            selector: selector,
            offset: offset,
            maxElements: maxElements,
            viewport: viewport,
            allowFrameTreeRetry: true
        )
    }

    private func collectOnce(_ cdp: MCPCDP, interactive: Bool, query: String?, rootRef: String?, selector: String?, offset: Int, maxElements: Int, viewport: Bool, allowFrameTreeRetry: Bool) async throws -> [String: Any] {
        let queryFilter = MCPSnapshotQuery(query)
        let (frame, rawFrameTree) = try await cdp.frameTree()
        guard let frameTree = MCPSnapshotFrameTree(frameTree: rawFrameTree) else {
            throw MCPCDP.Failure(message: "No document identity.", code: .pageUnavailable)
        }
        let document = frameTree.loaderID
        let rootBackend: Int?
        if let rootRef {
            guard let resolved = references.resolve(rootRef, document: document) else {
                throw MCPCDP.Failure(message: MCPSnapshotSubtree.staleRootRefMessage, code: .referenceUnavailable)
            }
            rootBackend = resolved
        } else if let selector {
            rootBackend = try await resolveSelectorBackend(selector, cdp: cdp, document: document)
        } else {
            rootBackend = nil
        }
        let mainFrameID = frameTree.mainFrameID
        let tree = try await cdp.call("Accessibility.getFullAXTree", ["frameId": mainFrameID], timeout: 10)
        var trees: [[[String: Any]]] = [tree["nodes"] as? [[String: Any]] ?? []]
        var treeFrameIDs: [String] = [mainFrameID]
        // Same-site iframes render in this page's process, so Page.getFrameTree already lists them
        // as childFrames and their refs work like any other. Cross-site OOPIFs are absent from
        // childFrames and show as a row to point at with page_screenshot and x/y without probing.
        var frameTrees: [Int: Int] = [:]  // iframe element (backend node) → index in trees
        var crossSite: Set<Int> = []
        var visitedParentFrameIDs: [String] = []
        func appendChildFrame(backend: Int, frameID: String) async {
            if let inner = try? await cdp.call("Accessibility.getFullAXTree", ["frameId": frameID], timeout: 5),
               let children = inner["nodes"] as? [[String: Any]], !children.isEmpty {
                frameTrees[backend] = trees.count
                trees.append(children)
                treeFrameIDs.append(frameID)
            } else { crossSite.insert(backend) }
        }
        // The tree list is already in breadth-first order. Walk it directly instead of
        // copying and shifting every remaining AX node each time one is consumed.
        var treeIndex = 0
        while treeIndex < trees.count && trees.count <= MCPSnapshotFrameTree.maxChildFrames {
            let nodes = trees[treeIndex]
            let currentFrameID = treeFrameIDs[treeIndex]
            treeIndex += 1
            visitedParentFrameIDs.append(currentFrameID)
            let candidates = MCPSnapshotFrameTree.iframeBackendNodeIDs(in: nodes)
            let remainingBudget = MCPSnapshotFrameTree.maxChildFrames - (trees.count - 1)
            switch frameTree.probePlan(forFrameID: currentFrameID, candidateCount: candidates.count, remainingFrameBudget: remainingBudget) {
            case .none:
                continue
            case .allCrossSite:
                crossSite.formUnion(candidates)
            case .resolveOwners(let localFrameIDs):
                var ownerToFrameID: [Int: String] = [:]
                for childFrameID in localFrameIDs {
                    if let owner = try? await cdp.call("DOM.getFrameOwner", ["frameId": childFrameID]),
                       let ownerBackend = owner["backendNodeId"] as? Int, ownerBackend > 0 {
                        ownerToFrameID[ownerBackend] = childFrameID
                    }
                }
                for backend in candidates {
                    if trees.count > MCPSnapshotFrameTree.maxChildFrames { break }
                    guard let frameID = ownerToFrameID[backend] else {
                        crossSite.insert(backend)
                        continue
                    }
                    await appendChildFrame(backend: backend, frameID: frameID)
                }
            case .describeCandidates(let localChildIDs):
                for backend in candidates {
                    if trees.count > MCPSnapshotFrameTree.maxChildFrames { break }
                    guard let described = try? await cdp.call("DOM.describeNode", ["backendNodeId": backend]),
                          let frameID = (described["node"] as? [String: Any])?["frameId"] as? String else { continue }
                    guard localChildIDs.contains(frameID) else {
                        crossSite.insert(backend)
                        continue
                    }
                    await appendChildFrame(backend: backend, frameID: frameID)
                }
            }
        }
        let viewportFilter: MCPSnapshotViewport?
        if viewport {
            async let metricsTask = cdp.call("Page.getLayoutMetrics", timeout: 5)
            async let domSnapshotTask = cdp.call("DOMSnapshot.captureSnapshot", MCPSnapshotViewport.captureParams, timeout: 10)
            let metrics = try await metricsTask
            let domSnapshot = try await domSnapshotTask
            guard let filter = MCPSnapshotViewport(domSnapshot: domSnapshot, layoutMetrics: metrics, rootFrameID: mainFrameID) else {
                throw MCPCDP.Failure(message: "Could not read viewport layout geometry for page_snapshot.", code: .pageUnavailable)
            }
            viewportFilter = filter
        } else {
            viewportFilter = nil
        }
        let (after, rawAfterFrameTree) = try await cdp.frameTree()
        guard after["loaderId"] as? String == document else { throw MCPCDP.Failure(message: "Document changed during snapshot. Take a new snapshot.", code: .pageUnavailable) }
        if allowFrameTreeRetry, !crossSite.isEmpty, trees.count <= MCPSnapshotFrameTree.maxChildFrames,
           let afterFrameTree = MCPSnapshotFrameTree(frameTree: rawAfterFrameTree),
           frameTree.hasNewLocalChildren(in: afterFrameTree, under: visitedParentFrameIDs) {
            return try await collectOnce(
                cdp,
                interactive: interactive,
                query: query,
                rootRef: rootRef,
                selector: selector,
                offset: offset,
                maxElements: maxElements,
                viewport: viewport,
                allowFrameTreeRetry: false
            )
        }
        var liveNodes = Set<Int>(minimumCapacity: trees.reduce(0) { $0 + $1.count })
        for nodes in trees {
            for node in nodes {
                if let backend = node["backendDOMNodeId"] as? Int { liveNodes.insert(backend) }
            }
        }
        references.retain(nodes: liveNodes, document: document)
        refInfo.refresh(document: document, references: references)
        let suppressedByTree = trees.map(MCPSnapshotSubtree.suppressedNodeIDs(in:))
        let subtreeScope: MCPSnapshotSubtree.Scope?
        if let rootBackend {
            let resolved = selector != nil
                ? MCPSnapshotSubtree.scopeForSelector(
                    rootBackendNodeID: rootBackend,
                    trees: trees,
                    frameTrees: frameTrees,
                    suppressedByTree: suppressedByTree
                )
                : MCPSnapshotSubtree.scope(
                    rootBackendNodeID: rootBackend,
                    trees: trees,
                    frameTrees: frameTrees,
                    suppressedByTree: suppressedByTree
                )
            guard let resolved else {
                throw MCPCDP.Failure(message: selector != nil ? MCPSnapshotSubtree.missingSelectorScopeMessage : MCPSnapshotSubtree.staleRootRefMessage,
                                     code: selector != nil ? .invalidArgument : .referenceUnavailable)
            }
            subtreeScope = resolved
        } else {
            subtreeScope = nil
        }
        var elements: [[String: Any]] = []
        var budget = MCPSnapshotBudget(offset: offset, maxElements: maxElements)
        func emit(_ index: Int, depth: Int, allowedNodeIDs: Set<String>? = nil) throws {
            let nodes = trees[index]
            let suppressed = suppressedByTree[index]
            let frameID = treeFrameIDs[index]
            for node in nodes where node["ignored"] as? Bool != true {
                if let allowedNodeIDs {
                    guard let id = node["nodeId"] as? String, allowedNodeIDs.contains(id) else { continue }
                }
                if let id = node["nodeId"] as? String, suppressed.contains(id) { continue }
                let role = (node["role"] as? [String: Any])?["value"] as? String ?? ""
                if (index > 0 ? Self.skippedChildRoles : Self.skippedRoles).contains(role) { continue }
                let name = (node["name"] as? [String: Any])?["value"] as? String ?? ""
                if MCPSnapshotFilter.shouldOmit(role: role, name: name) { continue }
                let backend = node["backendDOMNodeId"] as? Int
                let inViewport = viewportFilter.map { filter in
                    guard let backend else { return false }
                    return filter.contains(backendNodeID: backend, frameID: frameID)
                } ?? true
                let keep = inViewport
                    && (!interactive || Self.interactiveRoles.contains(role))
                    && queryFilter.matches(name: name, role: role)
                if keep {
                    if budget.cutoff != nil {
                        budget.recordOmitted(role: role)
                    } else if !budget.skip() {
                        let label = String(name.prefix(500))
                        var row: [String: Any] = ["role": role, "name": label]
                        if depth > 0 { row["frame"] = depth }
                        for property in node["properties"] as? [[String: Any]] ?? [] {
                            if let key = property["name"] as? String,
                               let rawValue = (property["value"] as? [String: Any])?["value"],
                               let normalized = MCPSnapshotProperties.normalizedValue(forProperty: key, rawValue: rawValue) {
                                row[key] = normalized
                            }
                        }
                        if !Self.nonRefRoles.contains(role), let backend, let ref = references.reference(node: backend, document: document) {
                            row["ref"] = ref
                            refInfo.record(ref, role: role, name: label)
                        }
                        if let backend, crossSite.contains(backend) { row["crossSite"] = "Content of another site: use page_screenshot and x/y." }
                        let rowBytes = MCPSnapshotBudget.estimatedJSONBytes(of: row)
                        if budget.accept(rowBytes: rowBytes, role: role) {
                            elements.append(row)
                        }
                    }
                }
                if let backend, let inner = frameTrees[backend],
                   viewportFilter == nil || viewportFilter?.frameHasVisibleArea(frameID: treeFrameIDs[inner]) == true {
                    try emit(inner, depth: depth + 1, allowedNodeIDs: nil)
                }
            }
        }
        if let subtreeScope {
            try emit(subtreeScope.treeIndex, depth: subtreeScope.depth, allowedNodeIDs: subtreeScope.allowedNodeIDs)
        } else {
            try emit(0, depth: 0)
        }

        let frameCount = subtreeScope.map {
            MCPSnapshotSubtree.descendantFrameCount(scope: $0, trees: trees, frameTrees: frameTrees, suppressedByTree: suppressedByTree)
        } ?? (trees.count - 1)
        var result: [String: Any] = ["url": frame["url"] ?? "", "elements": elements, "truncated": budget.cutoff != nil,
                                     "frames": frameCount, "contentTrust": "untrusted", "document": document]
        if let rootRef { result["rootRef"] = rootRef }
        if let reason = budget.cutoff { result["truncatedBy"] = reason.rawValue }
        if let nextOffset = budget.nextOffset { result["nextOffset"] = nextOffset }
        if let hint = budget.hint { result["hint"] = hint }
        if let totalMatched = budget.totalMatched { result["totalMatched"] = totalMatched }
        if let omittedRoles = budget.omittedRoles { result["omittedRoles"] = omittedRoles }
        return result
    }

    // MARK: Stale refs

    /// For a ref whose node is gone: the one element now on the page with the same role and name.
    func redrawn(_ ref: String, cdp: MCPCDP) async -> String? {
        guard let info = refInfo[ref], !info.name.isEmpty,
              let snapshot = try? await collect(cdp, interactive: false),
              snapshot["document"] as? String == info.document,
              let rows = snapshot["elements"] as? [[String: Any]] else { return nil }
        let same = rows.filter { $0["role"] as? String == info.role && $0["name"] as? String == info.name && $0["ref"] as? String != ref }
        return same.count == 1 ? same[0]["ref"] as? String : nil
    }

    // MARK: Changes after an action

    private var downloadObservation: MCPDownloadObservation?

    func beginDownloadObservation() {
        downloadObservation = MCPDownloadObservation()
    }

    func noteDownload(id: UInt32, state: MCPDownloadObservation.State, firstReport: Bool, browser sourceBrowser: CraBrowser) {
        guard sourceBrowser === browser else { return }
        downloadEndings.record(id: id, state: state, at: Date())
        guard downloadObservation != nil else { return }
        downloadObservation?.record(id: id, state: state, firstReport: firstReport)
    }

    func endDownloadObservation() {
        downloadObservation = nil
    }

    var observedDownload: Bool { downloadObservation?.observed == true }

    struct Before {
        let url: String
        let title: String
        let document: String
        let elements: [MCPChanges.Element]
        let truncated: Bool
        let network: Int
    }

    static func elements(_ rows: [[String: Any]]) -> [MCPChanges.Element] {
        rows.compactMap { row in
            guard let ref = row["ref"] as? String, let role = row["role"] as? String, role != "RootWebArea" else { return nil }
            let state = MCPSnapshotProperties.stateString(for: row)
            return MCPChanges.Element(ref: ref, role: role, name: row["name"] as? String ?? "", state: state)
        }
    }

    func before(_ cdp: MCPCDP) async -> Before? {
        guard let rows = try? await collect(cdp, interactive: true),
              let document = rows["document"] as? String, !document.isEmpty else { return nil }
        startNetwork("watch", cdp: cdp)
        return Before(url: rows["url"] as? String ?? "", title: browser.currentTitle, document: document,
                      elements: Self.elements(rows["elements"] as? [[String: Any]] ?? []),
                      truncated: rows["truncated"] as? Bool == true, network: networkLog.nextSequence)
    }

    /// What changed since `before`: waits (at most 1.5 s) for the requests the action started and
    /// for a new document to load, then compares the interactive elements.
    func changes(since before: Before, cdp: MCPCDP) async -> [String: Any] {
        defer { stopNetwork("watch") }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(1500))
        var unsettled = false
        var pollDelayMs = 20
        while true {
            let pending = networkLog.hasPending(after: before.network)
            let hasEvents = networkLog.hasEvents(after: before.network)
            let quietElapsed = clock.now - lastNetworkEvent
            let quietMs = Int(quietElapsed.components.seconds * 1000 + quietElapsed.components.attoseconds / 1_000_000_000_000_000)
            let quiet = MCPIsolatedWorldCache.isNetworkQuiet(hasEventsAfterBaseline: hasEvents, quietMilliseconds: quietMs)
            let ready: String
            if let fast = try? await cdp.inspectCached("document.readyState") {
                ready = fast.value as? String ?? "loading"
            } else {
                ready = (try? await cdp.inspect("document.readyState")) as? String ?? "loading"
            }
            if !pending, quiet, ready != "loading" { break }
            if clock.now >= deadline { unsettled = true; break }
            try? await Task.sleep(for: .milliseconds(pollDelayMs))
            pollDelayMs = min(50, pollDelayMs + 15)
        }
        var out: [String: Any] = [:]
        guard let rows = try? await collect(cdp, interactive: true),
              let document = rows["document"] as? String, !document.isEmpty else { return MCPChanges.unavailable(.after) }
        let url = rows["url"] as? String ?? ""
        if url != before.url { out["url"] = ["from": before.url, "to": url] }
        if browser.currentTitle != before.title { out["title"] = ["from": before.title, "to": browser.currentTitle] }
        let after = Self.elements(rows["elements"] as? [[String: Any]] ?? [])
        let afterTruncated = rows["truncated"] as? Bool == true
        if document != before.document {
            out["document"] = "new"
            out.merge(MCPChanges.diff(before: [], after: after, limit: 150, afterTruncated: afterTruncated)) { $1 }
        } else {
            out.merge(MCPChanges.diff(before: before.elements, after: after, beforeTruncated: before.truncated, afterTruncated: afterTruncated)) { $1 }
        }
        let writes = networkLog.writes(after: before.network)
        if !writes.isEmpty { out["network"] = writes }
        if unsettled { out["unsettled"] = "The page was still busy 1.5 s after the action; read it again to be sure." }
        if let site = MCPSiteNotes.site(url), url != before.url, MCPSiteNotes.site(before.url) != site,
           let notes = cdp.notesPlace(site).flatMap({ MCPPage.notes(for: site, at: $0) }), !notes.isEmpty { out["notes"] = String(notes.prefix(1000)) }
        return out
    }

    // MARK: Network

    private var networkUsers: Set<String> = []
    private var lastNetworkEvent = ContinuousClock.now

    /// The Network domain of Cra's own DevTools session (pages can't see it), on while a capture
    /// (page_network) or an action's watch needs it.
    func startNetwork(_ user: String, cdp: MCPCDP) {
        let first = networkUsers.isEmpty
        networkUsers.insert(user)
        if first && !networkLog.isCapturing {
            browser.sendDevToolsMethod("Network.enable", params: #"{"maxTotalBufferSize":0,"maxResourceBufferSize":0}"#) { _, _ in }
        }
    }

    func stopNetwork(_ user: String) {
        guard networkUsers.remove(user) != nil, networkUsers.isEmpty, !networkLog.isCapturing else { return }
        networkRequestURLs.removeAll()
        guard !browser.isClosed else { return }
        browser.sendDevToolsMethod("Network.disable", params: "{}") { _, _ in }
    }

    /// Arms full network capture (`Network.enable`) before navigation or on the first `page_network` call.
    /// Returns true when this call started capture, false when capture was already active.
    func enableNetworkCapture(_ cdp: MCPCDP) async throws -> Bool {
        if browser is WebKitBrowser {
            throw MCPCDP.Failure(message: MCPNetworkLog.webKitCaptureRefusal, code: .pageUnavailable)
        }
        guard networkLog.beginCapture() else { return false }
        networkUsers.insert("capture")
        do {
            _ = try await cdp.call("Network.enable", MCPNetworkLog.captureEnableParams, timeout: 5)
            return true
        } catch {
            networkLog.cancelCapture()
            networkUsers.remove("capture")
            throw error
        }
    }

    func syncHeaderNetworkWatch() {
        guard attached, !(browser is WebKitBrowser), !browser.isClosed else { return }
        if BrowserHeadersService.shared.hasUnpausedRules(forAny: headerOwnersProvider()) {
            let first = networkUsers.isEmpty
            networkUsers.insert("headers")
            if first && !networkLog.isCapturing {
                browser.sendDevToolsMethod("Network.enable", params: #"{"maxTotalBufferSize":0,"maxResourceBufferSize":0}"#) { _, _ in }
            }
        } else {
            stopNetwork("headers")
        }
    }

    private func networkEvent(_ method: String, _ object: [String: Any]) {
        guard let requestID = object["requestId"] as? String, !requestID.isEmpty else { return }
        lastNetworkEvent = .now
        if method == "Network.requestWillBeSent",
           let reqURL = (object["request"] as? [String: Any])?["url"] as? String {
            networkRequestURLs.set(reqURL, for: requestID)
        }
        let url = (object["request"] as? [String: Any])?["url"] as? String
            ?? (object["response"] as? [String: Any])?["url"] as? String
            ?? networkRequestURLs[requestID]
        let owners = headerOwnersProvider()
        let visible = (!owners.isEmpty && url != nil)
            ? BrowserHeadersService.shared.visibleHeaders(forURL: url!, owners: owners)
            : .empty
        // Recorded while capturing and while an action watches the network: a click's change
        // report reads its form posts from here (mcp_agent "a click reports its form post").
        networkLog.recordEvent(
            method: method,
            params: object,
            extraVisibleRequestHeaders: visible.request,
            extraVisibleResponseHeaders: visible.response
        )
        if !owners.isEmpty, BrowserHeadersService.shared.hasUnpausedRules(forAny: owners), let url {
            if method == "Network.requestWillBeSentExtraInfo",
               let headers = object["headers"] as? [String: Any] {
                BrowserHeadersService.shared.recordWireHeaders(
                    target: .request,
                    headers: headers,
                    url: url,
                    profilePath: browser.profilePath,
                    tabOwners: owners
                )
            } else if method == "Network.responseReceived",
                      let response = object["response"] as? [String: Any],
                      response["fromDiskCache"] as? Bool != true,
                      response["fromPrefetchCache"] as? Bool != true,
                      response["fromServiceWorker"] as? Bool != true,
                      let headers = response["headers"] as? [String: Any],
                      !headers.isEmpty {
                let status = (response["status"] as? Int) ?? (response["status"] as? NSNumber)?.intValue ?? 0
                if status != 0 && status != 304 {
                    BrowserHeadersService.shared.recordWireHeaders(
                        target: .response,
                        headers: headers,
                        url: url,
                        profilePath: browser.profilePath,
                        tabOwners: owners
                    )
                }
            }
        }
        if method == "Network.loadingFinished" || method == "Network.loadingFailed" {
            networkRequestURLs.removeValue(forKey: requestID)
        }
    }

    private func networkList(writesOnly: Bool, failedOnly: Bool, resourceTypes: [String]?, urlFilter: String?, clear: Bool, cdp: MCPCDP) async throws -> [String: Any] {
        let started = try await enableNetworkCapture(cdp)
        try cdp.check()
        guard networkLog.isCapturing else {
            throw MCPCDP.Failure(message: "Operation cancelled: tab, connection or server changed.", code: .pageUnavailable)
        }
        return networkLog.list(writesOnly: writesOnly, failedOnly: failedOnly, resourceTypes: resourceTypes, urlFilter: urlFilter, clear: clear,
                               note: MCPNetworkLog.listNote(startedOnThisCall: started))
    }

    private func networkDetail(id: Int, includeBody: Bool, allowsScripts: Bool, cdp: MCPCDP) async throws -> [String: Any] {
        guard networkLog.isCapturing else {
            throw MCPCDP.Failure(message: MCPNetworkLog.captureNotStartedMessage, code: .pageUnavailable)
        }
        let plan: MCPNetworkLog.DetailPlan
        switch networkLog.detailPlan(id: id) {
        case .missing(let message): throw MCPCDP.Failure(message: message, code: .invalidArgument)
        case .found(let found): plan = found
        }
        guard includeBody else {
            return plan.buildPayload(allowsScripts: allowsScripts, includeBody: false)
        }
        if let refusal = MCPNetworkLog.bodyRefusal(allowsScripts: allowsScripts) {
            throw MCPCDP.Failure(message: refusal, code: .toolDisabled, setting: "allowsScripts")
        }
        var fetchedPostData: String?
        var requestBodyFetchFailed = false
        if case .fetchFromCDP = plan.requestBodyPlan(allowsScripts: allowsScripts) {
            do {
                let response = try await cdp.call("Network.getRequestPostData", ["requestId": plan.requestID], timeout: 2)
                fetchedPostData = response["postData"] as? String
                if fetchedPostData == nil { requestBodyFetchFailed = true }
            } catch let failure as MCPCDP.Failure where failure.dialog != nil {
                throw failure
            } catch {
                try cdp.check()
                requestBodyFetchFailed = true
            }
        }
        var fetchedResponseBody: (body: String, base64Encoded: Bool)?
        var responseBodyFetchFailed = false
        if case .fetchFromCDP = plan.responseBodyPlan() {
            do {
                let response = try await cdp.call("Network.getResponseBody", ["requestId": plan.requestID], timeout: 2)
                if let body = response["body"] as? String {
                    fetchedResponseBody = (body, response["base64Encoded"] as? Bool == true)
                } else {
                    responseBodyFetchFailed = true
                }
            } catch let failure as MCPCDP.Failure where failure.dialog != nil {
                throw failure
            } catch {
                try cdp.check()
                responseBodyFetchFailed = true
            }
        }
        return plan.buildPayload(
            allowsScripts: allowsScripts,
            includeBody: true,
            fetchedRequestPostData: fetchedPostData,
            requestBodyFetchFailed: requestBodyFetchFailed,
            fetchedResponseBody: fetchedResponseBody,
            responseBodyFetchFailed: responseBodyFetchFailed
        )
    }

    // MARK: Site notes

    /// `<data>/Notes/<host[_port]>.md` for the shared notes and `<data>/Notes/<profile key>/<host[_port]>.md` for a
    /// profile's own (MCPNotesLocation, Discussion #1183), each folder 0700 and each file 0600. An older Cra lists only
    /// the shared files and leaves the profiles' folders alone.
    static var notesFolder: URL { AppPaths.file("Notes") }

    private static func folder(_ place: MCPNotesLocation) -> URL {
        place.folder.map { notesFolder.appendingPathComponent($0, isDirectory: true) } ?? notesFolder
    }

    /// A regular file or folder of this user, not a link that could lead elsewhere.
    private static func isOwn(_ url: URL, folder: Bool) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == (folder ? S_IFDIR : S_IFREG) && info.st_uid == getuid()
    }

    /// Where `site`'s notes are for an agent in `profile`: the profile's own file once it has one, else the shared one
    /// under All profiles (MCPNotesLocation); none for a tab in a clean profile at `profilePath` (#1362).
    static func notesLocation(for site: String, profilePath: String? = nil, profile: UUID?, limited: Bool) -> MCPNotesLocation? {
        let own = folder(.profile(MCPProfileAccess.key(profile)))
        return .forTab(profilePath: profilePath, profile: profile,
                       profileFileExists: isOwn(own, folder: true) && isOwn(own.appendingPathComponent(MCPSiteNotes.fileName(site)), folder: false),
                       limited: limited)
    }

    static func notes(for site: String, at place: MCPNotesLocation) -> String? {
        let folder = folder(place)
        let url = folder.appendingPathComponent(MCPSiteNotes.fileName(site))
        guard isOwn(folder, folder: true), isOwn(url, folder: false) else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func setNotes(_ text: String?, for site: String, at place: MCPNotesLocation) throws {
        let folder = folder(place)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard isOwn(notesFolder, folder: true), isOwn(folder, folder: true) else {
            throw MCPCDP.Failure(message: "The notes folder isn't a private folder of this user.")
        }
        let url = folder.appendingPathComponent(MCPSiteNotes.fileName(site))
        guard let text, !text.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        guard text.utf8.count <= MCPSiteNotes.limit else { throw MCPCDP.Failure(message: "Notes are at most 8 KB a site; nothing was written.", code: .invalidArgument) }
        try Data(text.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The sites with notes: under All profiles (`profiles` nil) the shared ones and every profile's own, otherwise only
    /// those of the profiles listed (keys).
    static func allNotes(profiles: [String]?) -> [[String: Any]] {
        let fm = FileManager.default
        let keys = profiles ?? ((try? fm.contentsOfDirectory(atPath: notesFolder.path)) ?? []).filter { !$0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted()
        let places = (profiles == nil ? [MCPNotesLocation.shared] : []) + keys.map(MCPNotesLocation.profile)
        return places.flatMap { place -> [[String: Any]] in
            let folder = folder(place)
            guard isOwn(folder, folder: true) else { return [] }
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
            return files.filter { $0.pathExtension == "md" && isOwn($0, folder: false) }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let site = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: ":")
                var row: [String: Any] = ["site": site, "bytes": values?.fileSize ?? 0,
                                          "modified": values?.contentModificationDate.map { ISO8601DateFormatter().string(from: $0) } ?? ""]
                if let key = place.folder { row["profile"] = key }
                return row
            }
        }
    }

    // MARK: Waiting for an event

    /// Since when events count, by agent: two agents on one tab each wait from their own last action.
    private var eventWindows: [UUID: MCPEventWait.Window] = [:]
    private var downloadEndings = MCPDownloadEndings()
    /// The page_download this windowless tab started last, as download_status answers it; nil for a sidebar tab.
    var latestTransfer: () -> (result: [String: Any], running: Bool)? = { nil }

    /// Events count from now for this agent: it opened the tab or is about to act on it.
    func startEventWindow(_ owner: UUID) {
        eventWindows[owner] = MCPEventWait.Window(since: Date())
    }

    /// Turns the console on for page_console and page_wait event=console. True when this call did.
    private func enableConsoleCapture(_ cdp: MCPCDP) async throws -> Bool {
        guard !capturingConsole else { return false }
        // Off until asked: Runtime.enable is visible to pages that look for automation.
        capturingConsole = true
        do {
            _ = try await cdp.call("Runtime.enable", timeout: 5)
        } catch {
            capturingConsole = false
            throw error
        }
        do {
            _ = try await cdp.call("Log.enable", timeout: 5)
        } catch let failure as MCPCDP.Failure where failure.dialog != nil {
            throw failure
        } catch {
            try cdp.check()
        }
        do {
            try await Task.sleep(for: .milliseconds(200))
        } catch is CancellationError {
            try cdp.check()
            throw MCPCDP.Failure(message: "Operation cancelled: tab, connection or server changed.", code: .pageUnavailable)
        }
        try cdp.check()
        if let dialog = Self.dialog(of: browser) {
            throw MCPCDP.Failure(message: Self.dialogMessage(dialog), dialog: dialog, code: .tabBusy)
        }
        guard capturingConsole else {
            throw MCPCDP.Failure(message: "Operation cancelled: tab, connection or server changed.", code: .pageUnavailable)
        }
        return true
    }

    /// page_wait event=…: looks only at what Cra already heard from the page, so waiting costs the page nothing.
    private func waitForEvent(_ kind: MCPEventWait.Kind, _ arguments: [String: Any], cdp: MCPCDP, owner: UUID?) async throws -> [String: Any] {
        let owner = owner ?? UUID()
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(MCPProtocol.clampedWaitTimeoutMs(arguments["timeoutMs"] as? Int)))
        if eventWindows[owner] == nil { startEventWindow(owner) }
        var captureStarted = false
        switch kind {
        case .console: captureStarted = try await enableConsoleCapture(cdp)
        case .response: captureStarted = try await enableNetworkCapture(cdp)
        case .download where browser.isAgent && latestTransfer() == nil:
            throw MCPCDP.Failure(message: "No page_download has started on this windowless tab.", code: .invalidArgument)
        case .dialog, .download, .closed: break
        }
        while true {
            if let found = event(kind, arguments, owner: owner) {
                var reply = found
                reply["status"] = "matched"
                reply["event"] = kind.rawValue
                return try MCPCDP.content(reply)
            }
            try cdp.check()
            // The page stands still behind a dialog, so what the agent waits for may never come: say so now.
            if kind != .dialog, let dialog = Self.dialog(of: browser) {
                throw MCPCDP.Failure(message: Self.dialogMessage(dialog), dialog: dialog, code: .tabBusy)
            }
            let remaining = ContinuousClock.now.duration(to: deadline)
            if remaining <= .zero { break }
            try await Task.sleep(for: min(remaining, .milliseconds(50)))
        }
        return MCPEventWait.timedOut(kind, captureStarted: captureStarted)
    }

    /// The event waited for, if it has come, which the agent is then not told about again.
    private func event(_ kind: MCPEventWait.Kind, _ arguments: [String: Any], owner: UUID) -> [String: Any]? {
        guard let window = eventWindows[owner] else { return nil }
        let match = arguments["match"] as? String
        switch kind {
        case .console:
            guard let found = console.first(in: window, level: arguments["level"] as? String ?? "all", match: match) else { return nil }
            eventWindows[owner]?.report(kind, id: found.id)
            return ["entry": found.entry, "contentTrust": "untrusted"]
        case .response:
            guard let found = networkLog.firstResponse(in: window, match: match) else { return nil }
            eventWindows[owner]?.report(kind, id: found.id)
            return ["response": found.entry, "contentTrust": "untrusted"]
        case .dialog:
            guard let dialog = Self.dialog(of: browser), MCPEventWait.matches(dialog: dialog, match: match) else { return nil }
            return ["dialog": dialog, "contentTrust": "untrusted"]
        case .download:
            if let transfer = latestTransfer() { return transfer.running ? nil : ["download": transfer.result] }
            guard let ending = downloadEndings.first(in: window) else { return nil }
            eventWindows[owner]?.report(kind, id: ending.id)
            return ["download": ["status": ending.status]]
        case .closed:
            return nil // MCPServer answers it: the page is gone by then.
        }
    }

    private func wait(_ arguments: [String: Any], cdp: MCPCDP) async throws -> [String: Any] {
        for key in ["text", "notText", "title", "url", "urlPrefix"] {
            if let value = arguments[key] as? String, value.isEmpty {
                throw MCPCDP.Failure(message: "\(key) must not be empty.", code: .invalidArgument)
            }
        }
        if arguments["url"] != nil && arguments["urlPrefix"] != nil {
            throw MCPCDP.Failure(message: "Give one URL condition: url or urlPrefix.", code: .invalidArgument)
        }
        // A failed/cancelled wait must not permanently fence subsequent inspection of this tab.
        defer { pendingNavigation.clear() }
        let literal = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        let expression = """
        (() => {
          const a = \(literal);
          if (document.readyState !== 'complete') return 'readyState';
          if (a.url && location.href !== a.url) return 'url';
          if (a.urlPrefix && !location.href.startsWith(a.urlPrefix)) return 'url';
          if (a.title && !(document.title || '').includes(a.title)) return 'title';
          if (a.text && !(document.body?.innerText || '').includes(a.text)) return 'text';
          if (a.notText && (document.body?.innerText || '').includes(a.notText)) return 'notText';
          if (!a.selector) return 'matched';
          function selectorMatches() {
            if (a.state === 'actionable') {
              const matches = document.querySelectorAll(a.selector);
              if (matches.length !== 1) return false;
              \(MCPInput.pointerChecks)
              const target = matches[0];
              return !disabled(target) && visible(target) && hitPoint(target)?.covered === false;
            }
            const n = document.querySelector(a.selector), state = a.state || 'visible';
            if (state === 'attached') return !!n;
            if (state === 'detached') return !n;
            let visible = !!n && !!n.getClientRects().length;
            for (let p = n; p && visible; p = p.parentElement) { const s=getComputedStyle(p); visible=s.visibility==='visible' && Number(s.opacity)!==0; }
            return state === 'hidden' ? !visible : visible;
          }
          return selectorMatches() ? 'matched' : 'selector';
        })()
        """
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(MCPProtocol.clampedWaitTimeoutMs(arguments["timeoutMs"] as? Int)))
        enum Unmet: String { case navigation, readyState, url, title, text, notText, selector, unavailable }
        var unmet = Unmet.navigation
        var pollDelayMs = 15
        while true {
            try cdp.check()
            do {
                let current = try await cdp.frame()
                let navigationReady = pendingNavigation.isReady(loaderID: current["loaderId"] as? String, url: current["url"] as? String)
                if navigationReady {
                    let observation = try await cdp.inspect(expression, frame: current) as? String
                    if observation == "matched" { return try MCPCDP.content(["status": "matched"]) }
                    unmet = observation.flatMap(Unmet.init(rawValue:)) ?? .unavailable
                } else {
                    unmet = .navigation
                }
            } catch {
                // Read-only observation may race a navigation; never retry a mutating command.
                let changing = ["Cannot find context", "Execution context was destroyed", "Cannot find default execution context", "Cannot find frame", "Main document unavailable"]
                guard changing.contains(where: error.localizedDescription.contains) else { throw error }
                // The previous observation may belong to a different document.
                unmet = .unavailable
            }
            let remaining = clock.now.duration(to: deadline)
            if remaining <= .zero { break }
            try await Task.sleep(for: min(remaining, .milliseconds(pollDelayMs)))
            pollDelayMs = min(100, pollDelayMs * 2)
        }
        return MCPEventWait.timedOut("Wait timed out; the requested page condition was not observed.", unmet: unmet.rawValue)
    }
}
