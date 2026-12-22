import AppKit
import CraEngine
import ObjectiveC

/// Chromium's window-modal dialogs (an extension's install prompt, the prompt to remove one) get
/// no parent in Cra, so Chromium shows them free-standing: against the screen, unmovable, with
/// macOS's title bar over the prompt's title (CraCore `ChromiumDialog`, GitHub #349). Cra shows
/// each over its browser window where a sheet hangs, without the title bar, and keeps it there as
/// a child window, above the pages. Chromium still owns it: its buttons, keys and closing.
///
/// Chromium orders such a dialog in with makeKeyAndOrderFront: while Cra is active and below the
/// main window while it isn't, and AppKit posts nothing for either, so the dialog is caught where
/// both pass: -orderWindow:relativeTo: on Chromium's window class. It is framed before it shows.
@MainActor
enum ChromiumDialogs {
    /// The browser window a new dialog goes over.
    private static var owner: () -> NSWindow? = { nil }
    /// The page in use in one of Cra's windows, on screen: where a toolbar bubble goes.
    private static var page: (NSWindow) -> NSRect? = { _ in nil }
    private static var bubbleBrowser: (NSWindow, NSWindow) -> CraBrowser? = { _, _ in nil }
    private static let bubbleTracker = MCPBubbleBlockerTracker<CraBrowser> { browser, token in
        MCPPage.clearBlocker(for: browser, token: token)
    }
    private static let framed = NSHashTable<NSWindow>.weakObjects()
    private static var patched = false
    /// How many placements answering a window's move ran inside each other, at most, since the last readout
    /// (cra://debug?chromiumDialogBubble).
    /// A placement moves the window, and the move asks for a placement again: only the outer one places it. A window
    /// that was a dialog over Cra's window and then a toolbar bubble on the page was sent back and forth between the
    /// two places, each move answering the other's, until Cra ran out of stack (crash-chromium-dialog-bubble-ping-pong,
    /// 0.1.71). The last placement of an outside move wins.
    private static var placingDepth = 0
    private static var deepestPlacing = 0

    static func start(owner: @escaping () -> NSWindow?, page: @escaping (NSWindow) -> NSRect?, browser: @escaping (NSWindow, NSWindow) -> CraBrowser? = { _, _ in nil }) {
        self.owner = owner
        self.page = page
        self.bubbleBrowser = browser
        patch()
    }

    /// The dialogs over `window`, last among its children so they stay above its pages.
    static func dialogs(over window: NSWindow) -> [NSWindow] {
        framed.allObjects.filter { $0.parent === window && $0.isVisible }
    }

    /// A readout for scenarios: every window-modal Chromium dialog showing, framed or not, with
    /// whether it is on its screen, over a Cra window and clear of the title bar.
    static func readout() -> String {
        let dialogs = NSApp.windows.filter {
            $0.isVisible && NSStringFromClass(type(of: $0)) == ChromiumDialog.windowClass
                && $0.styleMask.rawValue == ChromiumDialog.windowModalStyle
        }
        guard !dialogs.isEmpty else { return "Chromium dialogs: none" }
        return "Chromium dialogs: " + dialogs.map { w in
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.contains(w.frame) }
            let titleBarHidden = w.titlebarAppearsTransparent && w.titleVisibility == .hidden
            return "frame=\(NSStringFromRect(w.frame)) over=\(w.parent.map { NSStringFromRect($0.frame) } ?? "none")"
                + " onScreen=\(onScreen) titleBarHidden=\(titleBarHidden)"
        }.joined(separator: "; ")
    }

    /// For scenarios: presses the button with that title in the Chromium dialog showing, the way
    /// VoiceOver does (its accessibility press), so no pointer or key goes anywhere (#484).
    static func press(_ title: String) -> String {
        for w in NSApp.windows where w.isVisible && NSStringFromClass(type(of: w)) == ChromiumDialog.windowClass
            && w.styleMask.rawValue == ChromiumDialog.windowModalStyle {
            if let button = button(title, in: w.contentView, depth: 0) {
                button.accessibilityPerformPress()
                return "Chromium dialog pressed \(title)"
            }
        }
        return "Chromium dialog press \(title): no such button"
    }

    /// For scenarios: the dialog showing moved to `origin`, as Chromium moves it.
    static func move(to origin: NSPoint) -> String {
        guard let w = framed.allObjects.first(where: \.isVisible) else { return "Chromium dialog move: none showing" }
        w.setFrameOrigin(origin)
        return "Chromium dialog moved to \(Int(origin.x)),\(Int(origin.y))"
    }

    /// For cra://debug?chromiumDialogBubble=1 (crash-chromium-dialog-bubble-ping-pong): one of Chromium's windows that
    /// showed as a dialog over Cra's window, then as a toolbar bubble on the page (no title bar, a title, a child of the
    /// page's window), then moved, as Chromium moves one. In 0.1.71 crash reports the two placements sent such a window
    /// back and forth, each move answering the other's, until Cra ran out of stack.
    /// "Chromium dialog bubble: depth=<n> framed=<0|1> bubble=<0|1>", n being how many placements ran inside each other.
    static func debugDialogTurnsBubble(done: @escaping (String) -> Void) {
        guard let cls = NSClassFromString(ChromiumDialog.windowClass) as? NSWindow.Type, let owner = owner() else {
            return done("Chromium dialog bubble: no window")
        }
        let w = cls.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 160), styleMask: [.titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                defer { w.orderOut(nil); w.parent?.removeChildWindow(w) }
                guard let host = NSApp.windows.first(where: { $0.parent === owner && $0.isVisible && CraEngineRuntime.isPageWindow($0) }) else {
                    return done("Chromium dialog bubble: no page window")
                }
                let wasFramed = framed.contains(w)
                w.parent?.removeChildWindow(w)
                w.styleMask = [.borderless]
                w.title = "Bubble"
                deepestPlacing = 0
                host.addChildWindow(w, ordered: .above)
                w.orderFront(nil)
                w.setFrameOrigin(NSPoint(x: w.frame.minX + 12, y: w.frame.minY))
                done("Chromium dialog bubble: depth=\(deepestPlacing) framed=\(wasFramed ? 1 : 0) bubble=\(w.parent === host ? 1 : 0)")
            }
        }
    }

    private static func button(_ title: String, in element: Any?, depth: Int) -> NSAccessibilityProtocol? {
        guard depth < 40, let e = element as? NSAccessibilityProtocol else { return nil }
        if e.accessibilityRole() == .button, e.accessibilityTitle() == title || e.accessibilityLabel() == title { return e }
        for child in e.accessibilityChildren() ?? [] {
            if let found = button(title, in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func willOrderIn(_ w: NSWindow) {
        guard !framed.contains(w),
              ChromiumDialog.isParentless(className: NSStringFromClass(type(of: w)), styleMask: w.styleMask.rawValue,
                                          isSheet: w.isSheet, hasParent: w.parent != nil),
              let owner = owner(), owner.isVisible, owner !== w else { return }
        framed.add(w)
        // Chromium lays its content out from the window's top (full-size content view): without
        // the bar's fill and title it shows all of it, as a sheet does.
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            w.standardWindowButton(button)?.isHidden = true
        }
        place(w, over: owner)
        // The install prompt grows when it shows a field: it stays centred under the bar. Chromium also moves the
        // dialog on its own after it shows (on Nightly's runner, with Cra's window on the display below the main one,
        // to x 0 at the main display's top, off every screen): it goes back over its window. Nobody else moves it.
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard placingDepth == 0, let w = note.object as? NSWindow, let parent = w.parent else { return }
                    placingDepth += 1
                    defer { placingDepth -= 1 }
                    deepestPlacing = max(deepestPlacing, placingDepth)
                    place(w, over: parent)
                }
            }
        }
        // Attached once Chromium's own ordering is done: addChildWindow orders it again.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard w.isVisible, w.parent == nil, owner.isVisible else { return }
                owner.addChildWindow(w, ordered: .above)
                CraLog.note("Chromium dialog \(w.windowNumber) shown over window \(owner.windowNumber) at \(NSStringFromRect(w.frame))")
            }
        }
    }

    private static func place(_ w: NSWindow, over owner: NSWindow) {
        let screen = (owner.screen ?? w.screen ?? NSScreen.main)?.visibleFrame ?? owner.frame
        let titleBar = owner.frame.height - owner.contentLayoutRect.maxY
        let frame = ChromiumDialog.frame(size: w.frame.size, over: owner.frame, titleBarHeight: titleBar, screen: screen)
        if w.frame != frame { w.setFrame(frame, display: true) }
    }

    /// Chrome's device chooser and "Save password?" hang from its toolbar in the Browser window that holds Cra's pages,
    /// which nobody sees: they came up where that toolbar would be, the chooser off to the left over the page's own
    /// buttons (#1513). They go where Arc puts the chooser, centred on the page in use at its top, and stay there
    /// when Chrome resizes them (a device turns up) or moves them.
    private static func placeBubble(_ w: NSWindow) {
        let host = w.parent
        guard ChromeToolbarBubble.isOne(className: NSStringFromClass(type(of: w)), styleMask: w.styleMask.rawValue, title: w.title,
                                        parentIsPageHost: host.map { CraEngineRuntime.isPageWindow($0) } ?? false,
                                        alpha: Double(w.alphaValue)),
              let craWindow = host?.parent, let pageRect = page(craWindow) else { return }
        let screen = (craWindow.screen ?? w.screen ?? NSScreen.main)?.visibleFrame ?? craWindow.frame
        let frame = ChromeToolbarBubble.frame(size: w.frame.size, page: pageRect, screen: screen)
        if w.frame != frame { w.setFrame(frame, display: true) }
        let windowID = ObjectIdentifier(w)
        if !bubbleTracker.isTracking(windowID: windowID),
           let host, let targetBrowser = bubbleBrowser(host, craWindow) {
            let token = MCPPage.noteBlocker(MCPBlocker(kind: .bubble, state: .waiting, detail: "toolbar_bubble"), for: targetBrowser)
            bubbleTracker.track(windowID: windowID, owner: targetBrowser, token: token,
                                closeNotificationName: NSWindow.willCloseNotification, closeObject: w)
        }
        let newlyAttached = bubbleTracker.attachObservers(
            windowID: windowID,
            closeNotificationName: NSWindow.willCloseNotification,
            closeObject: w
        ) {
            [NSWindow.didResizeNotification, NSWindow.didMoveNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { note in
                    MainActor.assumeIsolated {
                        guard placingDepth == 0, let w = note.object as? NSWindow, w.isVisible else { return }
                        placingDepth += 1
                        defer { placingDepth -= 1 }
                        deepestPlacing = max(deepestPlacing, placingDepth)
                        placeBubble(w)
                    }
                }
            }
        }
        if newlyAttached {
            // Not its title: it names the site, and the window may be incognito.
            CraLog.note("Chrome bubble placed on the page at \(NSStringFromRect(frame))")
        }
    }

    private typealias OrderIMP = @convention(c) (AnyObject, Selector, Int, Int) -> Void

    private static func patch() {
        guard !patched, let cls = NSClassFromString(ChromiumDialog.windowClass) else { return }
        patched = true
        let sel = #selector(NSWindow.order(_:relativeTo:))
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: OrderIMP.self)
        let block: @convention(block) (AnyObject, Int, Int) -> Void = { obj, mode, other in
            if mode == NSWindow.OrderingMode.out.rawValue, let outWindow = obj as? NSWindow {
                MainActor.assumeIsolated {
                    bubbleTracker.release(windowID: ObjectIdentifier(outWindow))
                }
            }
            let w = mode != NSWindow.OrderingMode.out.rawValue ? obj as? NSWindow : nil
            if let w { MainActor.assumeIsolated { willOrderIn(w) } }
            original(obj, sel, mode, other)
            // A bubble's parent is only set as it orders in.
            if let w { MainActor.assumeIsolated { placeBubble(w) } }
        }
        let imp = imp_implementationWithBlock(block)
        // Add on Chromium's class when it only inherits the method, else replace its own.
        if !class_addMethod(cls, sel, imp, types) { method_setImplementation(method, imp) }
    }
}
