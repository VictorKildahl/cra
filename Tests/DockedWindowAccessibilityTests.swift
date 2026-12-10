import AppKit

/// Cra's page, DevTools, floating sidebar and overlays are child windows docked over the main
/// window. Window managers find "the window" through accessibility: Moves takes the element
/// under the pointer and walks AXParent up to the first AXWindow; others read the element's
/// AXWindow, the app's AXWindows or its focused window. Each of those found the docked child,
/// so the page or sidebar was dragged off Cra's window (#391). These checks ask the same
/// questions the accessibility server asks, on real windows.
@main
enum DockedWindowAccessibilityTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        DockedWindowAccessibility.install()

        // Borderless keeps the test off screen (AppKit pulls a titled window onto the display).
        let browser = window(NSWindow.self, style: [.borderless, .resizable])
        let page = window(NSWindow.self, style: [.borderless])
        let sidebar = window(NSPanel.self, style: [.borderless, .nonactivatingPanel])
        let deep = NSButton(title: "link", target: nil, action: nil)
        page.contentView!.addSubview(deep)
        browser.addChildWindow(page, ordered: .above)
        browser.addChildWindow(sidebar, ordered: .above)
        let bubble = window(NSPanel.self, style: [.borderless])
        page.addChildWindow(bubble, ordered: .above)

        movesFindsTheBrowserWindow(from: deep, browser: browser, page: page, sidebar: sidebar, bubble: bubble)
        dockedWindowsStayInTheTree(browser: browser, page: page, sidebar: sidebar, bubble: bubble)
        appListsOnlyTheBrowserWindow(browser: browser, page: page, sidebar: sidebar, bubble: bubble)
        movingADockedWindowMovesTheBrowser(browser: browser, page: page)
        detachedWindowIsAWindowAgain(browser: browser, page: page, deep: deep)
        attachingNoWindowIsHarmless(browser: browser)
        attachThatThrowsIsCaught(browser: browser)
        unseenWindowIsNoWindowManagersWindow()
        focusedWindowCanBePictureInPicture()

        print("Docked window accessibility: \(checks) checks passed")
    }

    // promise: #391
    @MainActor
    private static func movesFindsTheBrowserWindow(from deep: NSView, browser: NSWindow, page: NSWindow,
                                                   sidebar: NSWindow, bubble: NSWindow) {
        expect(movesPick(deep) === browser, "Moves' walk from an element in the page reaches the browser window")
        expect(movesPick(sidebar.contentView!) === browser, "Moves' walk from the floating sidebar reaches the browser window")
        expect(movesPick(bubble.contentView!) === browser, "a bubble on the page walks up through the page to the browser window")
        for docked in [page, sidebar, bubble] {
            expect(value(docked, .role) as? String == NSAccessibility.Role.group.rawValue,
                   "a docked \(type(of: docked)) is a group inside the browser window, not a window")
            expect(value(docked, .subrole) == nil, "a docked window keeps no window subrole")
            expect(value(docked, .window) as AnyObject? === browser, "a docked window's AXWindow is the browser window")
            expect(value(docked, .topLevelUIElement) as AnyObject? === browser,
                   "a docked window's AXTopLevelUIElement is the browser window")
        }
        // Views (and Chromium's web elements) name their own window as AXWindow; moving that
        // docked window moves the browser (movingADockedWindowMovesTheBrowser).
        let named = value(deep, .window) as AnyObject?
        expect(named === page || named === browser, "an element in the page names the page or the browser as its AXWindow")
        expect(value(browser, .role) as? String == NSAccessibility.Role.window.rawValue, "the browser window is still a window")
    }

    @MainActor
    private static func dockedWindowsStayInTheTree(browser: NSWindow, page: NSWindow, sidebar: NSWindow, bubble: NSWindow) {
        let children = (value(browser, .children) as? [AnyObject]) ?? []
        expect(children.contains { $0 === page } && children.contains { $0 === sidebar },
               "the browser window lists its docked windows as children (VoiceOver still reaches the page)")
        expect(children.filter { $0 === page }.count == 1, "each docked window is listed once")
        expect(((value(page, .children) as? [AnyObject]) ?? []).contains { $0 === bubble },
               "a docked page lists the bubble docked on it")
    }

    @MainActor
    private static func appListsOnlyTheBrowserWindow(browser: NSWindow, page: NSWindow, sidebar: NSWindow, bubble: NSWindow) {
        let windows = NSApp.accessibilityWindows() as? [AnyObject] ?? []
        expect(windows.contains { $0 === browser }, "AXWindows lists the browser window")
        expect(!windows.contains { $0 === page || $0 === sidebar || $0 === bubble },
               "AXWindows leaves docked windows out (Moves' keyboard moves take the first window)")
        expect(DockedWindowAccessibility.topLevel(page) === browser && DockedWindowAccessibility.topLevel(bubble) === browser,
               "the focused or main window a manager is handed is the browser window")
    }

    /// Tools that move whatever the hit element names as its AXWindow get the page window (Chromium
    /// answers that for web content); setting its position or size moves or sizes Cra's window.
    // promise: #391
    @MainActor
    private static func movingADockedWindowMovesTheBrowser(browser: NSWindow, page: NSWindow) {
        let offset = NSPoint(x: page.frame.minX - browser.frame.minX, y: page.frame.minY - browser.frame.minY)
        let before = browser.frame
        let browserPosition = (value(browser, .position) as! NSValue).pointValue
        let pagePosition = (value(page, .position) as! NSValue).pointValue
        page.accessibilitySetValue(NSValue(point: NSPoint(x: pagePosition.x + 30, y: pagePosition.y + 20)), forAttribute: .position)
        let moved = (value(browser, .position) as! NSValue).pointValue
        expect(moved.x == browserPosition.x + 30 && moved.y == browserPosition.y + 20,
               "moving the page by accessibility moves the browser window by as much")
        expect(page.frame.minX - browser.frame.minX == offset.x && page.frame.minY - browser.frame.minY == offset.y,
               "and the page stays docked where it was")
        let pageSize = (value(page, .size) as! NSValue).sizeValue
        let browserSize = browser.frame.size
        page.accessibilitySetValue(NSValue(size: NSSize(width: pageSize.width + 40, height: pageSize.height + 10)), forAttribute: .size)
        expect(browser.frame.width == browserSize.width + 40 && browser.frame.height == browserSize.height + 10,
               "resizing the page by accessibility resizes the browser window by as much")
        browser.setFrame(before, display: false)
    }

    @MainActor
    private static func detachedWindowIsAWindowAgain(browser: NSWindow, page: NSWindow, deep: NSView) {
        browser.removeChildWindow(page)
        expect(value(page, .role) as? String == NSAccessibility.Role.window.rawValue, "a window taken off its parent is a window again")
        expect(movesPick(deep) === page, "and Moves moves it on its own")
        expect(((value(browser, .children) as? [AnyObject]) ?? []).allSatisfy { $0 !== page },
               "the old parent no longer lists it")
        browser.addChildWindow(page, ordered: .above)
    }

    // promise: #391
    /// Safari's AutoFill list (SafariPlatformSupport's _updateWindowVisibility:inWindow:, loaded
    /// into every app through the PressAndHold input method) calls addChildWindow:ordered: with a
    /// nil window. The patched method took the child as non-optional and crashed on it.
    @MainActor
    private static func attachingNoWindowIsHarmless(browser: NSWindow) {
        typealias Attach = @convention(c) (NSWindow, Selector, NSWindow?, Int) -> Void
        let sel = #selector(NSWindow.addChildWindow(_:ordered:))
        let attach = unsafeBitCast(browser.method(for: sel), to: Attach.self)
        let before = browser.childWindows?.count ?? 0
        attach(browser, sel, nil, NSWindow.OrderingMode.above.rawValue)
        expect((browser.childWindows?.count ?? 0) == before, "attaching no window leaves the children as they were")
    }

    // promise: crash-child-window-attach-exception
    /// AppKit orders the parent's whole group again on every addChildWindow, and on macOS 27.0 a sheet's remote view
    /// threw there: the exception left the attach and Cra quit (the ⌘T bar's shadow going on, a 0.1.65 report). The
    /// patched addChildWindow catches it for every caller: the child is the parent's but not on screen, the next attach
    /// shows its window, and craAttachChildWindow still answers what was thrown.
    @MainActor
    private static func attachThatThrowsIsCaught(browser: NSWindow) {
        DockedWindowAccessibility.debugAttachThrows(1)
        let thrown = window(NSPanel.self, style: [.borderless])
        thrown.orderOut(nil)
        browser.addChildWindow(thrown, ordered: .above)
        expect(thrown.parent === browser, "a throwing attach still makes the child the parent's")
        expect(!thrown.isVisible, "a throwing attach leaves the child off screen")

        let next = window(NSPanel.self, style: [.borderless])
        next.orderOut(nil)
        browser.addChildWindow(next, ordered: .above)
        expect(next.parent === browser && next.isVisible, "the next attach shows its window")

        DockedWindowAccessibility.debugAttachThrows(1)
        let tip = window(NSPanel.self, style: [.borderless])
        tip.orderOut(nil)
        let answer = craAttachChildWindow(browser, tip, ordered: .above)
        expect(answer?.contains("attachThrows") == true, "craAttachChildWindow answers the throw the patch caught")
        expect(!tip.isVisible, "craAttachChildWindow doesn't order a child in after a caught throw")
        expect(craAttachChildWindow(browser, tip, ordered: .above) == nil && tip.isVisible, "attaching it again shows it")
        DockedWindowAccessibility.debugAttachThrows(0)
        for w in [thrown, next, tip] { browser.removeChildWindow(w); w.orderOut(nil) }
    }

    // promise: #1008
    /// Chrome's window for a page's DevTools stays on screen at alpha 0 once Cra has its frontend, on no parent. It
    /// answered as an AXDialog, so yabai took it for a window and set its opacity (normal_window_opacity 0.90) through
    /// the window server, and the empty Chrome window showed behind Cra's. A window Cra keeps unseen answers
    /// AXUnknown, which yabai leaves alone; one that only fades in, or is shown again, keeps AppKit's answer.
    @MainActor
    private static func unseenWindowIsNoWindowManagersWindow() {
        // Titled, as Chrome's window is (a borderless one already answers AXUnknown), and never ordered in: a titled
        // window would come onto the display.
        let devTools = unshown([.titled, .closable, .resizable])
        let appKit = value(devTools, .subrole) as? String
        expect(appKit == NSAccessibility.Subrole.dialog.rawValue, "AppKit answers AXDialog for it, as for Chrome's DevTools window")
        devTools.alphaValue = 0
        devTools.ignoresMouseEvents = true
        expect(value(devTools, .subrole) as? String == NSAccessibility.Subrole.unknown.rawValue,
               "a window kept unseen (alpha 0, no mouse) answers AXUnknown, which yabai doesn't take for a window")
        expect(devTools.accessibilitySubrole() == .unknown, "and its getter says the same")
        expect(value(devTools, .role) as? String == NSAccessibility.Role.window.rawValue, "it is still an AXWindow")

        let fading = unshown([.titled, .closable, .resizable])
        fading.alphaValue = 0
        expect(value(fading, .subrole) as? String == appKit, "a window fading in (alpha 0, takes the mouse) keeps its subrole")

        devTools.alphaValue = 1
        devTools.ignoresMouseEvents = false
        expect(value(devTools, .subrole) as? String == appKit, "shown again (Chrome's own DevTools window) it is a window again")
    }

    /// AeroSpace follows the focused window of the app that comes forward. A press on Picture in Picture's window brings
    /// Cra forward (#741) with its browser window still AppKit's focused one, on another workspace, and AeroSpace took
    /// the user there. While Cra is in front for that window only, the app names the override's window as focused, asked
    /// either way; with none, AppKit's answer holds.
    @MainActor
    private static func focusedWindowCanBePictureInPicture() {
        let pip = window(NSPanel.self, style: [.borderless, .nonactivatingPanel])
        let appKit = value(NSApp, .focusedWindow) as AnyObject?
        DockedWindowAccessibility.focusedWindowOverride = { pip }
        expect(value(NSApp, .focusedWindow) as AnyObject? === pip, "asked by name, the focused window is the override's")
        expect(NSApp.accessibilityFocusedWindow() as AnyObject? === pip, "and its getter says the same")
        expect(!(value(NSApp, .mainWindow) as AnyObject? === pip), "the main window stays AppKit's")
        DockedWindowAccessibility.focusedWindowOverride = { nil }
        expect(value(NSApp, .focusedWindow) as AnyObject? === appKit, "with no window from the override, AppKit's answer holds")
        DockedWindowAccessibility.focusedWindowOverride = nil
        pip.orderOut(nil)
    }

    @MainActor
    private static func unshown(_ style: NSWindow.StyleMask) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 400), styleMask: style,
                         backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        return w
    }

    // MARK: - The questions the accessibility server asks

    /// The element under the pointer, then AXParent until the first AXWindow: Moves'
    /// AccessibilityElement.findWindow.
    @MainActor
    private static func movesPick(_ start: AnyObject) -> AnyObject? {
        var element: AnyObject? = start
        var steps = 0
        while let e = element, steps < 50 {
            if value(e, .role) as? String == NSAccessibility.Role.window.rawValue { return e }
            element = value(e, .parent) as AnyObject?
            steps += 1
        }
        return nil
    }

    /// The accessibility server reads attributes through the attribute-name entry point, which
    /// AppKit answers from the element's accessibility getters.
    @MainActor
    private static func value(_ element: AnyObject, _ attribute: NSAccessibility.Attribute) -> Any? {
        guard let object = element as? NSObject else { return nil }
        let value = object.accessibilityAttributeValue(attribute)
        if let element = value as? NSObject, attribute == .parent || attribute == .window || attribute == .topLevelUIElement {
            return unignored(element)
        }
        return value
    }

    /// AXParent skips ignored elements (a view that is only layout), as the server does.
    @MainActor
    private static func unignored(_ element: NSObject) -> NSObject {
        var e = element
        while e.accessibilityIsIgnored(), let parent = e.accessibilityAttributeValue(.parent) as? NSObject { e = parent }
        return e
    }

    @MainActor
    private static func window<W: NSWindow>(_ type: W.Type, style: NSWindow.StyleMask) -> W {
        let w = W(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 400), styleMask: style,
                  backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFront(nil)
        return w
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}
