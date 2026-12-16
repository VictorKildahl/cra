import AppKit
import CraCEF
import ObjectiveC

/// PageHostStrip's AppKit side (CraCore has the rule, GitHub #346). On the engine each profile has
/// one window of Chrome's that holds its pages: never seen (alpha 0, left out of capture), but on
/// screen as a child of the Cra window in use, so Chrome's bubbles anchored to it show. The bridge
/// lays it over that whole window. Screenshot apps that list windows through ScreenCaptureKit see
/// no alpha and no sharing state, so it was the window they took anywhere over Cra, captured
/// blank. Here it shrinks to a 1 pt strip near the Cra window's top left, each time it or that window changes size,
/// clear of the window's resize edges: on the top row it took the top edge's resize cursor (#1711).
/// CEF builds keep their page windows: there a page's own window is laid over its card.
/// It also moves to another Cra window off screen (PageHostMove, #1343), so the move brings no window forward.
@MainActor
enum PageHostWindows {
    private static var observers: [NSObjectProtocol] = []
    private typealias AttachIMP = @convention(c) (NSWindow, Selector, NSWindow?, Int) -> Void

    static func install() {
        guard EngineFramework.isChromiumEngine, observers.isEmpty else { return }
        patchJoining()
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { changed(window) }
            })
        }
        for w in NSApp.windows where CraCEFRuntime.isPageWindow(w) { fit(w) }
    }

    /// The window moved or resized: a page host itself (the bridge just laid it over a Cra window),
    /// or a Cra window with one riding on it.
    private static func changed(_ window: NSWindow) {
        if CraCEFRuntime.isPageWindow(window) {
            fit(window)
        } else {
            for child in window.childWindows ?? [] where CraCEFRuntime.isPageWindow(child) { fit(child) }
        }
    }

    /// The bridge moves the page host to the window whose page is in use by removing it from the old window and adding it
    /// to the new one (PageHost::FollowWindow). Between the two it is still on screen where the old window left it, and
    /// joining the new window from there put that window's group behind the old one (#1343): it goes off screen first,
    /// and addChildWindow orders it back in above its new window. Chained on whatever addChildWindow is by now
    /// (DockedWindowAccessibility patches it too).
    private static func patchJoining() {
        let sel = #selector(NSWindow.addChildWindow(_:ordered:))
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: AttachIMP.self)
        let block: @convention(block) (NSWindow, NSWindow?, Int) -> Void = { parent, child, place in
            if let child, PageHostMove.ordersOutBeforeJoining(isPageHost: CraCEFRuntime.isPageWindow(child),
                                                              hasParent: child.parent != nil, onScreen: child.isVisible) {
                CraLog.note("page host window \(child.windowNumber) joins window \(parent.windowNumber) from off screen")
                child.orderOut(nil)
            }
            original(parent, sel, child, place)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// `cra://debug?pageHostEdges=<label>` (#1711): each page host strip riding on a Cra window, how far its top, left
    /// and right lie inside that window's, and whether it leaves the window's resize edges free:
    /// "page host edges <label>: top=8 left=8 right=8 free=1" (one such part per strip, joined by "; "), or "none".
    static func edgesReadout(_ label: String) -> String {
        let parts = NSApp.windows.compactMap { host -> String? in
            guard CraCEFRuntime.isPageWindow(host), host.isVisible, let window = host.parent else { return nil }
            let s = host.frame, w = window.frame
            let free = PageHostStrip.leavesResizeEdgesFree(s, in: w) ? 1 : 0
            return "top=\(Int(w.maxY - s.maxY)) left=\(Int(s.minX - w.minX)) right=\(Int(w.maxX - s.maxX)) free=\(free)"
        }
        return "page host edges \(label): \(parts.isEmpty ? "none" : parts.joined(separator: "; "))"
    }

    private static func fit(_ host: NSWindow) {
        let target = PageHostStrip.frame(over: host.parent?.frame ?? host.frame)
        guard host.frame != target, !target.isEmpty else { return }
        if host.frame.height > PageHostStrip.height {
            CraLog.note("page host window \(host.windowNumber): \(Int(host.frame.width))x\(Int(host.frame.height)) → strip \(Int(target.width))x\(Int(target.height)) near its window's top left")
        }
        host.setFrame(target, display: false)
    }
}
