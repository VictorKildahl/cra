import AppKit
import CraEngine
import Foundation

/// Every Page.captureScreenshot Cra sends goes through here, one at a time on each page (CraCore's PageCaptureQueue).
/// Two at once on one page left it drawn small in its corner: the second kept the first's emulated size as the page's
/// own and put it back last (GitHub #1180). `scripts/lint.py` (page-capture-one-at-a-time) keeps the others out.
@MainActor
enum PageCaptures {
    static let queue = PageCaptureQueue<Page>()
    static let committed = NSHashTable<CraBrowser>.weakObjects()
    /// How long a capture Chromium never answers holds the next one back.
    static let limit: TimeInterval = 60
    /// App-configured hooks so harnesses compiling PageCapture.swift don't pull in WebKit/LittleWindow/EmbeddedPages.
    static var resolveHostView: (@MainActor (CraBrowser) -> NSView?) = { $0.containerView }
    static var isExternalWebView: (@MainActor (CraBrowser) -> Bool) = { _ in false }
    static var isWindowParked: (@MainActor (NSWindow) -> Bool) = { _ in false }

    /// A page's place in the queue: an object of its own, which the queue holds while a capture runs. Keyed by the
    /// page's address, a page closed with a capture unanswered handed its place to the next page made where it lay,
    /// which then captured nothing (no thumbnail, no toolbar colour) until the time limit.
    final class Page: Hashable {
        static func == (a: Page, b: Page) -> Bool { a === b }
        func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    }
    nonisolated(unsafe) private static var pageKey: UInt8 = 0
    nonisolated(unsafe) private static var freezeKey: UInt8 = 0

    static func page(of browser: CraBrowser) -> Page {
        if let page = objc_getAssociatedObject(browser, &pageKey) as? Page { return page }
        let page = Page()
        objc_setAssociatedObject(browser, &pageKey, page, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return page
    }

    static func freezeOverlay(of browser: CraBrowser) -> PageCaptureFreezeOverlay {
        if let overlay = objc_getAssociatedObject(browser, &freezeKey) as? PageCaptureFreezeOverlay { return overlay }
        let overlay = PageCaptureFreezeOverlay()
        objc_setAssociatedObject(browser, &freezeKey, overlay, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return overlay
    }

    static func clearFreeze(in superview: NSView) {
        PageCaptureFreezeOverlay.clearViews(in: superview)
    }
}

extension CraBrowser {
    /// Whether this web view has committed at least one document during its lifetime (kept across later
    /// aborted navigations such as download links clicked on an already-painted page).
    @MainActor
    var hasCommittedDocument: Bool {
        hasCommittedLoad || PageCaptures.committed.contains(self)
    }

    @MainActor
    var isCaptureFrozen: Bool {
        PageCaptures.freezeOverlay(of: self).isShowing
    }

    @MainActor
    func mainDocumentCommitted() {
        PageCaptures.committed.add(self)
    }

    @MainActor
    func endCaptureFreeze() {
        PageCaptures.freezeOverlay(of: self).cancelAll()
    }

    @MainActor
    private func captureRejection() -> String? {
        if hasCommittedLoad { mainDocumentCommitted() }
        return PageCaptureReadiness.explicitProblem(
            isCreated: isCreated,
            isClosed: isClosed,
            hasCommittedLoad: hasCommittedLoad,
            hasCommittedDocument: hasCommittedDocument
        ).map(PageCaptureReadiness.message(for:))
    }

    @MainActor
    private func freezeVisibility(paramsJSON: String, hostView: NSView?) -> PageCaptureFreeze.HostVisibility {
        let window = hostView?.window
        return PageCaptureFreeze.HostVisibility(
            capturesBeyondViewport: PageCaptureFreeze.capturesBeyondViewport(paramsJSON: paramsJSON),
            isCreated: isCreated,
            isClosed: isClosed,
            isAgent: isAgent,
            isWebKit: PageCaptures.isExternalWebView(self),
            hasViewWindow: window != nil,
            isWindowVisible: window?.isVisible == true,
            isWindowMiniaturized: window?.isMiniaturized == true,
            windowAlpha: Double(window?.alphaValue ?? 0),
            isParkedPeek: window.map { PageCaptures.isWindowParked($0) } ?? false,
            isHiddenInHierarchy: hostView?.isHiddenOrHasHiddenAncestor ?? true,
            viewWidth: Double(hostView?.bounds.width ?? 0),
            viewHeight: Double(hostView?.bounds.height ?? 0)
        )
    }

    /// Re-syncs the embedded `WebContentsViewCocoa` bounds if the user resized the window while
    /// Chromium's `PageHandler::CaptureScreenshot` had `RenderWidgetHostViewCocoa` overridden.
    @MainActor
    private func fitRestoredPageBoundsIfNeeded() {
        guard hostWindow == nil else { return }
        for subview in containerView.subviews where NSStringFromClass(type(of: subview)) == "WebContentsViewCocoa" {
            if subview.frame != containerView.bounds { subview.frame = containerView.bounds }
        }
    }

    /// Page.captureScreenshot with `params`, once the page's earlier captures have been answered. Callable from any
    /// thread (MCP's calls run off the main one); the queue lives on the main thread.
    func captureScreenshot(params: String, completion: @escaping (String?, String?) -> Void) {
        let enqueue = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { completion(nil, "The page is gone."); return }
                if let message = self.captureRejection() { completion(nil, message); return }
                let page = PageCaptures.page(of: self)
                PageCaptures.queue.run(page) { [weak self] done in
                    guard let self else { done(); completion(nil, "The page is gone."); return }
                    if let message = self.captureRejection() { done(); completion(nil, message); return }
                    let initialHost = PageCaptures.resolveHostView(self)
                    let shouldFreeze = PageCaptureFreeze.shouldFreeze(self.freezeVisibility(paramsJSON: params, hostView: initialHost))
                    let freeze = PageCaptures.freezeOverlay(of: self)
                    let token = shouldFreeze ? freeze.beginSession() : nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + PageCaptures.limit) {
                        if let token { freeze.end(token: token) }
                        done()
                    }
                    guard shouldFreeze, let token else {
                        self.sendMainCapture(params: params, freeze: freeze, token: token, done: done, completion: completion)
                        return
                    }
                    self.capturePreSnapshotThenClipped(params: params, freeze: freeze, token: token, done: done, completion: completion)
                }
            }
        }
        if Thread.isMainThread { enqueue() } else { DispatchQueue.main.async(execute: enqueue) }
    }

    /// The size in points of the page's picture on screen; zero when there is none to copy, and on engines before
    /// 159.0.8154.113-14, which can't (GitHub #2230).
    @MainActor
    var copyablePictureSize: CGSize {
        responds(to: #selector(getter: CraBrowser.pictureSize)) ? pictureSize : .zero
    }

    /// Part of the page's picture as it is on screen now, without a screenshot (#2230): the page draws nothing for it and
    /// nothing is encoded. It waits for the page's captures all the same, since a clipped one has the live page at
    /// another size while it runs. Nil when there was nothing to copy: the caller takes a screenshot then.
    @MainActor
    func copyPicture(_ copy: PagePicture.Copy, completion: @escaping @MainActor (CGImage?) -> Void) {
        PageCaptures.queue.run(PageCaptures.page(of: self)) { [weak self] done in
            guard let self, self.copyablePictureSize != .zero else { done(); completion(nil); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + PageCaptures.limit) { done() }
            self.copyPicture(in: copy.rect, pixels: copy.pixels) { image in
                MainActor.assumeIsolated {
                    done()
                    completion(image)
                }
            }
        }
    }

    /// Whether the engine can read the toolbar's colour itself (engine 159.0.8154.113-23 and later).
    @MainActor
    var canSampleToolbarDirectly: Bool {
        responds(to: #selector(CraBrowser.sampleToolbar(in:overview:overviewPixels:canvasHex:completion:)))
    }

    /// Reads the toolbar colour directly in C++ from the compositor's SkBitmap without creating an NSBitmapImageRep,
    /// CGImage, or CGContext, serialized with the page's other captures (#1180). Nil when there was nothing to read.
    @MainActor
    func sampleToolbar(corner: PagePicture.Copy, overview: PagePicture.Copy?, canvasHex: String,
                       completion: @escaping @MainActor ((hex: String, painted: Bool)?) -> Void) {
        PageCaptures.queue.run(PageCaptures.page(of: self)) { [weak self] done in
            guard let self, self.copyablePictureSize != .zero, self.canSampleToolbarDirectly else {
                done()
                completion(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + PageCaptures.limit) { done() }
            self.sampleToolbar(in: corner.rect, overview: overview?.rect ?? .zero,
                               overviewPixels: overview?.pixels ?? .zero, canvasHex: canvasHex) { hex, painted in
                MainActor.assumeIsolated {
                    done()
                    completion(hex.map { ($0, painted) })
                }
            }
        }
    }

    @MainActor
    private func timedScreenshot(
        params: String,
        timeout: TimeInterval,
        handler: @escaping @MainActor (String?, String?, Bool) -> Void
    ) {
        var finished = false
        let timeoutWork = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard !finished else { return }
                finished = true
                handler(nil, nil, true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        sendDevToolsMethod("Page.captureScreenshot", params: params) { value, error in
            let finish = {
                MainActor.assumeIsolated {
                    guard !finished else { return }
                    finished = true
                    timeoutWork.cancel()
                    handler(value, error, false)
                }
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
    }

    @MainActor
    private func capturePreSnapshotThenClipped(
        params: String,
        freeze: PageCaptureFreezeOverlay,
        token: UUID,
        done: @escaping @MainActor () -> Void,
        completion: @escaping (String?, String?) -> Void
    ) {
        timedScreenshot(params: PageCaptureFreeze.preCaptureParams, timeout: PageCaptureFreeze.preCaptureTimeout) { [weak self] value, error, timedOut in
            guard let self else { freeze.end(token: token); done(); completion(nil, "The page is gone."); return }
            if self.isClosed { freeze.end(token: token); done(); completion(nil, "The page is closed."); return }
            guard !timedOut, error == nil, freeze.isActive(token) else {
                self.sendMainCapture(params: params, freeze: freeze, token: token, done: done, completion: completion)
                return
            }
            PageCaptureFreezeOverlay.decodeImage(fromJSON: value) { [weak self] image in
                guard let self else { freeze.end(token: token); done(); completion(nil, "The page is gone."); return }
                if self.isClosed { freeze.end(token: token); done(); completion(nil, "The page is closed."); return }
                if let image,
                   freeze.isActive(token),
                   let host = PageCaptures.resolveHostView(self),
                   PageCaptureFreeze.shouldFreeze(self.freezeVisibility(paramsJSON: params, hostView: host)) {
                    freeze.show(image: image, over: host, token: token)
                }
                self.sendMainCapture(params: params, freeze: freeze, token: token, done: done, completion: completion)
            }
        }
    }

    @MainActor
    private func sendMainCapture(
        params: String,
        freeze: PageCaptureFreezeOverlay,
        token: UUID?,
        done: @escaping @MainActor () -> Void,
        completion: @escaping (String?, String?) -> Void
    ) {
        if let message = captureRejection() {
            if let token { freeze.end(token: token) }
            done()
            completion(nil, message)
            return
        }
        sendDevToolsMethod("Page.captureScreenshot", params: params) { [weak self] value, error in
            let finish = {
                MainActor.assumeIsolated {
                    completion(value, error)
                    guard let self else {
                        if let token { freeze.end(token: token) }
                        done()
                        return
                    }
                    self.fitRestoredPageBoundsIfNeeded()
                    guard let token, freeze.isShowing(token), error == nil, !self.isClosed else {
                        if let token { freeze.end(token: token) }
                        done()
                        return
                    }
                    self.waitForRestoreBarrier(freeze: freeze, token: token, done: done)
                }
            }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.async(execute: finish) }
        }
    }

    @MainActor
    private func waitForRestoreBarrier(freeze: PageCaptureFreezeOverlay, token: UUID, done: @escaping @MainActor () -> Void) {
        timedScreenshot(params: PageCaptureFreeze.restoreBarrierParams, timeout: PageCaptureFreeze.restoreBarrierTimeout) { _, _, _ in
            freeze.end(token: token)
            done()
        }
    }
}
