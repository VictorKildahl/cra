import AppKit
import CraEngine


// Keep persisted popup geometry in the harness’s temporary data directory.
enum AppPaths {
    static func file(_ name: String) -> URL {
        guard let directory = ProcessInfo.processInfo.environment["CRA_POPUP_TEST_DATA_DIR"] else {
            fatalError("Popup window tests require CRA_POPUP_TEST_DATA_DIR")
        }
        return URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
    }
}

@main
enum ExtensionPopupWindowTests {
    private static var checks = 0

    @MainActor
    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let bubble = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 314, height: 214),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        bubble.isReleasedWhenClosed = false
        ExtensionPopupWindow.present(bubble, anchor: NSPoint(x: -10000, y: -10000))
        guard let window = bubble.parent as? ExtensionPopupWindow else { fatalError("Popup frame missing") }
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        expect(!window.canBecomeKey && !window.canBecomeMain, "the popup frame must not take Chrome's focus")
        expect(window.isMovable, "the rest of the titlebar remains draggable")
        let titleBarBottom = window.frame.maxY - ExtensionPopupFrame.titleBarHeight
        expect(window.frame.maxY - (window.frame.minY + window.contentLayoutRect.maxY) <= ExtensionPopupFrame.titleBarHeight,
               "Arc's title bar is at least as tall as AppKit's")
        expect(bubble.frame.maxY - ExtensionPopupWindow.bubbleInset == titleBarBottom,
               "the page starts right under Arc's 34 pt title bar, with no gap (#944)")

        for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let button = window.standardWindowButton(kind), let titlebar = button.superview,
                  window.lights.count == 3, window.lights[index].superview === titlebar
            else { fatalError("Custom traffic light missing for \(kind)") }
            let light = window.lights[index]
            let mid = light.convert(NSPoint(x: light.bounds.midX, y: light.bounds.midY), to: nil)
            expect(NSPoint(x: mid.x, y: window.frame.height - mid.y) == ExtensionPopupFrame.lightCentre(index)
                   && light.frame.width == ExtensionPopupFrame.lightDiameter + 2,
                   "light \(index) sits where Arc's does, as large (#944)")
            expect(button.isHidden && !light.isHidden, "the custom light replaces its native button")
            expect(light.window === window, "the custom light belongs to the popup frame")
            let center = NSPoint(x: light.bounds.midX, y: light.bounds.midY)
            expect(titlebar.hitTest(light.convert(center, to: titlebar.superview)) === light, "the custom light owns its hit region")
            expect(!light.mouseDownCanMoveWindow, "a traffic light must not start a titlebar drag")
            expect(light.acceptsFirstMouse(for: nil), "the traffic light accepts clicks while its frame is not key")
            let onScreen = window.convertToScreen(light.convert(light.bounds, to: nil))
            expect(!NSIntersectsRect(bubble.frame, onScreen), "Chrome's child bubble leaves the entire traffic light clickable")

            let outside = NSPoint(x: light.bounds.maxX + 10, y: light.bounds.maxY + 10)
            light.mouseDown(with: event(.leftMouseDown, at: center, in: light))
            light.mouseUp(with: event(.leftMouseUp, at: outside, in: light))
            expect(bubble.parent === window && window.isVisible, "releasing outside a light does not dismiss the popup")
            if kind != .closeButton {
                light.mouseDown(with: event(.leftMouseDown, at: center, in: light))
                light.mouseUp(with: event(.leftMouseUp, at: center, in: light))
                expect(bubble.parent === window && window.isVisible, "disabled lights do not dismiss the popup")
            }
        }

        let close = window.standardWindowButton(.closeButton)!
        let light = window.lights[0]
        expect(light.superview === close.superview, "the close light is in the title bar")
        let lowerEdge = NSPoint(x: light.bounds.midX, y: light.isFlipped ? light.bounds.maxY - 1.5 : light.bounds.minY + 1.5)
        bubble.orderFront(nil)
        expect(bubble.isVisible, "the stand-in Chrome bubble is visible before dismissal")
        window.sendEvent(event(.leftMouseDown, at: lowerEdge, in: light))
        expect(window.isVisible && bubble.parent === window, "mouse down alone does not close the popup")
        window.sendEvent(event(.leftMouseUp, at: lowerEdge, in: light))
        expect(!window.isVisible && bubble.parent == nil, "releasing the close light dismisses and detaches the popup")
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        expect(!bubble.isVisible, "dismissal closes the visible Chrome bubble asynchronously")

        // Its clicks are the test's own, so the Mac's real button stays out of it: held at that moment (someone at the
        // Mac, another test's pointer), its title-bar click became a drag that waited for a release forever.
        ExtensionPopupWindow.leftButtonDown = { false }
        closesOnAClickElsewhere()
        knowsWhoseItIsAndClosesForItsAction()
        ExtensionPopupWindow.leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }
        await staysOpenForItsDevTools()
        await staysOpenForASheetOnIt()
        await staysOpenForASheetOnASheetOnIt()
        // Before the drag tests: they dequeue events themselves, after which an await never resumes in this harness.
        try! fallbackPopupLifecycle()
        await reportsDismissalHostAndCause()
        await fallbackPopupReportsDismissalOwnerAndCause()
        await takesItsBubbleBackFromChrome()
        popoverPageLiesBesideItsMaterial()
        escClosesItsPageWindowWhenThePageLeavesIt()
        hangsUnderItsButtonUntilDragged()
        hangsFromTheWindowCornerWithoutAButton()
        keepsItsPageInTheFrameWhenChromeMovesItMidDrag()
        dragsItsTitleBarWithThePageItself()
        keepsADragWithARealMouse()
        showsAsAPopoverWhenAttachedToItsIcon()
        opensAsArcsWindowWithNoIconToPointAt()
        print("Extension popup window: \(checks) checks passed")
    }

    @MainActor
    private static func event(_ type: NSEvent.EventType, at point: NSPoint, in view: NSView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 1,
                           windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 0)!
    }

    // promise: #531
    /// A press in a window of Cra's that doesn't become key for it (the floating sidebar's panel takes
    /// focus only when a click needs it) closes the popup too. Chrome closes it only when it loses focus,
    /// so the popup stayed up over the sidebar. Presses in the popup itself keep it.
    @MainActor
    private static func closesOnAClickElsewhere() {
        let sidebar = NSPanel(contentRect: NSRect(x: -12000, y: -10000, width: 260, height: 600),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        sidebar.becomesKeyOnlyIfNeeded = true
        sidebar.isReleasedWhenClosed = false
        sidebar.orderFront(nil)
        defer { sidebar.orderOut(nil) }

        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        expect(ExtensionPopupWindow.shownAnchor == anchor, "the popup on screen says where it hangs from")
        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: page))
        expect(frame.isVisible && page.parent === frame, "a click in the popup's own page keeps it open")
        let titleBar = NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6)
        NSApp.sendEvent(click(at: titleBar, in: frame))
        expect(frame.isVisible && page.parent === frame, "a click on the popup's title bar keeps it open")
        // A window the popup's page opened (a <select>'s list, a permission bubble).
        let child = NSWindow(contentRect: NSRect(x: -9900, y: -9900, width: 120, height: 80),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        page.addChildWindow(child, ordered: .above)
        NSApp.sendEvent(click(at: NSPoint(x: 10, y: 10), in: child))
        expect(frame.isVisible && page.parent === frame, "a click in a window the popup opened keeps it open")
        page.removeChildWindow(child)
        child.orderOut(nil)

        NSApp.sendEvent(click(at: NSPoint(x: 120, y: 300), in: sidebar))
        expect(!frame.isVisible && page.parent == nil, "a click in the floating sidebar's panel closes the popup")
        expect(ExtensionPopupWindow.closed(by: click(at: NSPoint(x: 120, y: 300), in: sidebar)),
               "that click is the one that closed it, so it does nothing else (GitHub #87)")
        expect(ExtensionPopupWindow.shownAnchor == nil, "no popup hangs anywhere once it closed")

        // A right-click there closes it as well (Chrome closes a popup on any press outside it).
        let (second, secondFrame) = presentPopup(anchor: anchor)
        NSApp.sendEvent(click(at: NSPoint(x: 120, y: 300), in: sidebar, type: .rightMouseDown, timestamp: 3))
        expect(!secondFrame.isVisible && second.parent == nil, "a right-click in the sidebar closes the popup")
        expect(!ExtensionPopupWindow.closed(by: click(at: NSPoint(x: 120, y: 300), in: sidebar, timestamp: 3)),
               "a right-click isn't taken for the left click that closed it")

        // The closed popups' watches are gone: the next popup stays up for a click in its own page.
        let (third, thirdFrame) = presentPopup(anchor: anchor)
        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: third))
        expect(thirdFrame.isVisible && third.parent === thirdFrame, "an earlier popup's watch doesn't close a later one")
        thirdFrame.performClose(nil)
        expect(ExtensionPopupWindow.shownAnchor == nil, "the close button ends it too")
    }

    // promise: #701
    /// Inspect in a popup's menu opens Chromium's own DevTools window ("DevTools - chrome-extension://…"), which
    /// takes focus: the popup stays open while it's inspected, as in Chrome, and clicks in DevTools keep it. Cra
    /// closed it as for any other window, so Inspect did nothing. Another window taking focus still closes it.
    @MainActor
    private static func staysOpenForItsDevTools() async {
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        // The observer leaves the first moments alone (the click that opened the popup can still be making its window key).
        try? await Task.sleep(nanoseconds: 400_000_000)
        let devtools = NSWindow(contentRect: NSRect(x: -11000, y: -10000, width: 600, height: 400),
                                styleMask: [.titled], backing: .buffered, defer: false)
        devtools.title = "DevTools - chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/popup.html"
        devtools.isReleasedWhenClosed = false
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: devtools)
        expect(frame.isVisible && page.parent === frame, "the popup's DevTools taking focus keep it open")
        NSApp.sendEvent(click(at: NSPoint(x: 100, y: 100), in: devtools))
        expect(frame.isVisible && page.parent === frame, "a click in its DevTools keeps it open")
        let other = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 300, height: 200),
                             styleMask: [.titled], backing: .buffered, defer: false)
        other.title = "Cra"
        other.isReleasedWhenClosed = false
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: other)
        expect(!frame.isVisible && page.parent == nil, "another of Cra's windows taking focus closes it")
    }

    /// "Sign in with a passkey" in a password manager's popup: Chrome presents macOS's passkey sheet on the page's own
    /// window, which for a popup is its bubble. A sheet is no child window, so it taking focus closed the popup, and
    /// the sheet and sign-in with it (0.1.69). The popup stays while a sheet on it takes focus or a click, as in Arc;
    /// another window taking focus still closes it.
    @MainActor
    private static func staysOpenForASheetOnIt() async {
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        // The observer leaves the first moments alone (the click that opened the popup can still be making its window key).
        try? await Task.sleep(nanoseconds: 400_000_000)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 160),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        page.beginSheet(sheet, completionHandler: nil)
        expect(sheet.sheetParent === page && sheet.parent == nil, "the stand-in passkey sheet hangs on the bubble as a sheet")
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: sheet)
        expect(frame.isVisible && page.parent === frame, "a sheet on the popup taking focus keeps it open")
        NSApp.sendEvent(click(at: NSPoint(x: 40, y: 40), in: sheet))
        expect(frame.isVisible && page.parent === frame, "a click in a sheet on the popup keeps it open")
        page.endSheet(sheet)
        let other = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 300, height: 200),
                             styleMask: [.titled], backing: .buffered, defer: false)
        other.title = "Cra"
        other.isReleasedWhenClosed = false
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: other)
        expect(!frame.isVisible && page.parent == nil, "another of Cra's windows taking focus closes it")
    }

    /// #1498, from Cra 1.0.0's log: macOS's passkey prompt is a sheet on a sheet. An AppKit window hangs on the bubble
    /// and took the keys (kept), then the prompt itself (NSWindow.ViewBridge.rendezvous) hung on that window and took
    /// them 0.3 s later, and closed the popup: one look up found no popup. The popup stays for both; a sheet on a sheet
    /// on some other window still closes it.
    // promise: #1498
    @MainActor
    private static func staysOpenForASheetOnASheetOnIt() async {
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        try? await Task.sleep(nanoseconds: 400_000_000)
        func sheetWindow() -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 160),
                             styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            return w
        }
        let holder = sheetWindow(), prompt = sheetWindow()
        page.beginSheet(holder, completionHandler: nil)
        holder.beginSheet(prompt, completionHandler: nil)
        expect(prompt.sheetParent === holder && holder.sheetParent === page && prompt.parent == nil,
               "the stand-in passkey prompt hangs on a sheet on the bubble")
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: holder)
        expect(frame.isVisible && page.parent === frame, "the sheet on the popup taking focus keeps it open")
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: prompt)
        expect(frame.isVisible && page.parent === frame, "a sheet on a sheet on the popup taking focus keeps it open")
        NSApp.sendEvent(click(at: NSPoint(x: 40, y: 40), in: prompt))
        expect(frame.isVisible && page.parent === frame, "a click in a sheet on a sheet on the popup keeps it open")
        holder.endSheet(prompt)
        page.endSheet(holder)

        let elsewhere = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 300, height: 200),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        elsewhere.isReleasedWhenClosed = false
        let otherHolder = sheetWindow(), otherPrompt = sheetWindow()
        elsewhere.beginSheet(otherHolder, completionHandler: nil)
        otherHolder.beginSheet(otherPrompt, completionHandler: nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: otherPrompt)
        expect(!frame.isVisible && page.parent == nil, "a sheet on a sheet on another window taking focus closes it")
        otherHolder.endSheet(otherPrompt)
        elsewhere.endSheet(otherHolder)
    }

    /// #1703: a popup no button opened (its shortcut, its command bar row) hangs from its top left at the window's corner,
    /// as Arc's does, and a page that widens grows to the right, away from the corner; under a button it still hangs from
    /// its top right. A place the user dragged popups to counts for both.
    // promise: #1703
    @MainActor
    private static func hangsFromTheWindowCornerWithoutAButton() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "extensionPopupWindowOffset")
        defer { defaults.removeObject(forKey: "extensionPopupWindowOffset") }
        // On screen: the frame is kept inside the visible screen.
        guard let screen = NSScreen.main?.visibleFrame else { fatalError("No screen") }
        let corner = NSPoint(x: screen.minX + 100, y: screen.maxY - 50)
        func atCorner() -> (page: NSWindow, frame: ExtensionPopupWindow) {
            let page = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 314, height: 214),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            page.isReleasedWhenClosed = false
            ExtensionPopupWindow.present(page, anchor: corner, edge: .topLeft)
            guard let frame = page.parent as? ExtensionPopupWindow else { fatalError("Popup frame missing") }
            page.orderFront(nil)
            return (page, frame)
        }

        let (page, frame) = atCorner()
        expect(ExtensionPopupWindow.shownEdge == .topLeft && ExtensionPopupWindow.shownAnchor == corner,
               "the popup on screen says it hangs from the window's corner")
        expect(frame.frame.minX == corner.x && frame.frame.maxY == corner.y, "its top left is on the window's corner")
        let narrow = frame.frame.width
        // Chrome widens the page once it has loaded (Bitwarden): the frame grows to the right, its left edge stays.
        page.setFrame(NSRect(x: page.frame.minX, y: page.frame.minY, width: page.frame.width + 200, height: page.frame.height), display: false)
        expect(frame.frame.minX == corner.x && frame.frame.width > narrow, "a wider page grows the frame to the right")
        frame.performClose(nil)

        let underButton = NSPoint(x: corner.x + 600, y: corner.y)
        let (button, buttonFrame) = presentPopup(anchor: underButton)
        expect(ExtensionPopupWindow.shownEdge == .topRight && buttonFrame.frame.maxX == underButton.x,
               "under a button the popup's right edge stays on the button")
        buttonFrame.performClose(nil)
        _ = button

        defaults.set("{107, -14}", forKey: "extensionPopupWindowOffset")
        let (moved, movedFrame) = atCorner()
        expect(movedFrame.frame.minX == corner.x + 107 && movedFrame.frame.maxY == corner.y - 14,
               "a popup at the corner opens as far from it as the user last dragged one")
        movedFrame.performClose(nil)
        _ = moved
    }

    // promise: #634
    /// A popup hangs right under its button (the sidebar's sliders) unless the user dragged one away, and that
    /// place is kept across updates (Victor, 20 Nov). On 0.1.51 a move after the drop that was no drag (the
    /// frame carried along with its window) replaced it, so a popup opened from the sidebar in full screen
    /// could sit out on the page.
    @MainActor
    private static func hangsUnderItsButtonUntilDragged() {
        let defaults = UserDefaults.standard
        for key in ["extensionPopupWindowOffset", "extensionPopupWindowDragOffset"] { defaults.removeObject(forKey: key) }
        defer { for key in ["extensionPopupWindowOffset", "extensionPopupWindowDragOffset"] { defaults.removeObject(forKey: key) } }
        let anchor = NSPoint(x: -9800, y: -9700)
        func hangsUnder(_ why: String) {
            let topLeft = ExtensionPopupWindow.placement(anchor: anchor, width: 300)
            expect(topLeft == NSPoint(x: anchor.x - 300, y: anchor.y), why)
        }

        // A place dragged to on 0.1.51 stays where the user left it after the update.
        defaults.set("{107, -14}", forKey: "extensionPopupWindowOffset")
        let (first, firstFrame) = presentPopup(anchor: anchor)
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == NSPoint(x: anchor.x - 300 + 107, y: anchor.y - 14),
               "a place the user dragged popups to on an earlier Cra is kept after the update")
        firstFrame.performClose(nil)
        _ = first
        // One saved under the key 0.1.52 used (01a099af) comes back too, unless there is an older one.
        defaults.removeObject(forKey: "extensionPopupWindowOffset")
        defaults.set("{-20, 30}", forKey: "extensionPopupWindowDragOffset")
        let (second, secondFrame) = presentPopup(anchor: anchor)
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == NSPoint(x: anchor.x - 320, y: anchor.y + 30)
               && defaults.string(forKey: "extensionPopupWindowDragOffset") == nil,
               "a place saved under the interim key is moved back to the kept one")
        secondFrame.performClose(nil)
        _ = second
        defaults.removeObject(forKey: "extensionPopupWindowOffset")

        let (page, frame) = presentPopup(anchor: anchor)
        hangsUnder("with no place saved, the popup hangs under its button")

        // The frame carried along with its window: AppKit posts willMove and didMove, with no press on the frame.
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        frame.setFrameOrigin(NSPoint(x: frame.frame.minX + 107, y: frame.frame.minY - 14))
        hangsUnder("a move that isn't a drag of the popup's title bar is not where the user wants popups")

        // A press on the title bar that never dragged, then the frame carried along: no drag either.
        let titleBar = NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6)
        makeCurrent(.leftMouseDown, at: titleBar, in: frame)
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        frame.setFrameOrigin(NSPoint(x: frame.frame.minX + 200, y: frame.frame.minY))
        hangsUnder("a move after a press that never dragged is not where the user wants popups")

        // A real title-bar drag, as AppKit delivers one (measured on a test copy): willMove on the first
        // leftMouseDragged, then one didMove on the leftMouseUp, on the frame. That place is kept, as in Arc.
        let start = frame.frame.origin
        makeCurrent(.leftMouseDragged, at: titleBar, in: frame)
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        makeCurrent(.leftMouseUp, at: titleBar, in: frame)
        let dropped = NSPoint(x: start.x + 120, y: start.y - 40), size = frame.frame.size
        frame.setFrameOrigin(dropped)
        let kept = ExtensionPopupWindow.placement(anchor: anchor, width: 300)
        // The top-left a 300 pt popup takes: moved by the same offset from hanging under the anchor.
        let wanted = NSPoint(x: anchor.x - 300 + (dropped.x - (anchor.x - size.width)), y: dropped.y + size.height)
        expect(kept == wanted, "a drag of the popup's title bar is where later popups hang")

        // After the drop the frame is carried along with its window: the place the user chose stays.
        frame.setFrameOrigin(NSPoint(x: frame.frame.minX + 300, y: frame.frame.minY + 50))
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == kept,
               "a move after the drag ended doesn't replace where the user dropped it")
        frame.performClose(nil)
        _ = page
    }

    // promise: #664
    /// A drag of the title bar with a real mouse or trackpad stays where it was dropped. Measured on a test copy
    /// with events posted as the hardware's are (HID source, click state, deltas): willMove on the first
    /// leftMouseDragged, then a didMove for every step of the drag with an appKitDefined event current and the
    /// button held, while Chrome's bubble moving with the frame asks for a layout. On 0.1.52 (01a099af) the
    /// first of those ended the drag, the bubble's move put the frame back under its button, and it flashed
    /// back there on release (the same drag on a test copy: 1210,94 before and after). cliclick's drags,
    /// which #634 was checked with, give one didMove on the leftMouseUp instead. A carried move (the pointer
    /// still) stays no drag (#634).
    @MainActor
    private static func keepsADragWithARealMouse() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "extensionPopupWindowOffset")
        defer { defaults.removeObject(forKey: "extensionPopupWindowOffset") }
        var pointer = NSPoint(x: -9900, y: -9690), held = false
        ExtensionPopupWindow.pointer = { pointer }
        ExtensionPopupWindow.leftButtonDown = { held }
        defer {
            ExtensionPopupWindow.pointer = { NSEvent.mouseLocation }
            ExtensionPopupWindow.leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }
        }
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        let titleBar = NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6)
        let start = frame.frame.origin, size = frame.frame.size

        // The press and the first drag, then AppKit moves the frame with the pointer; the bubble comes along.
        held = true
        makeCurrent(.leftMouseDragged, at: titleBar, in: frame)
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        makeCurrentAppKitDefined(in: frame)
        for step in 1...4 {
            let d = NSPoint(x: CGFloat(step) * -40, y: CGFloat(step) * -20)
            pointer = NSPoint(x: -9900 + d.x, y: -9690 + d.y)
            frame.setFrameOrigin(NSPoint(x: start.x + d.x, y: start.y + d.y))
            page.setFrameOrigin(NSPoint(x: page.frame.minX - 40, y: page.frame.minY - 20))
            expect(frame.frame.origin == NSPoint(x: start.x + d.x, y: start.y + d.y),
                   "the frame stays with the pointer while the title bar is dragged (step \(step))")
        }
        // The release: the button comes up, the current event still AppKit's own, and the bubble moves once more.
        held = false
        page.setFrameOrigin(NSPoint(x: page.frame.minX, y: page.frame.minY))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: page)
        // (Its frame is then placed by that offset, kept on a screen: this one is far off any.)
        let dropped = NSPoint(x: start.x - 160, y: start.y - 80)
        let wanted = NSPoint(x: anchor.x - 300 + (dropped.x - (anchor.x - size.width)), y: dropped.y + size.height)
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == wanted, "later popups hang where it was dropped")

        // Afterwards the frame carried along with its window (the pointer still) doesn't replace that place.
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        frame.setFrameOrigin(NSPoint(x: frame.frame.minX + 300, y: frame.frame.minY + 50))
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == wanted, "a carried move after the drop changes nothing")
        frame.performClose(nil)
    }

    // promise: #786
    /// Chrome moves its bubble back under its hidden toolbar button whenever the popup page resizes (and may on its own
    /// window's other changes). In the middle of a drag the frame kept moving with the pointer but left the bubble where
    /// Chrome put it until the drop: the page trailed behind its frame and a click there missed (MotasR, 0.1.57). While
    /// the title bar is dragged, a bubble Chrome moved goes straight back into the frame, the frame staying put.
    @MainActor
    private static func keepsItsPageInTheFrameWhenChromeMovesItMidDrag() {
        // Keep the drag inside the visible screen. With an offscreen anchor the frame opens at
        // the bottom-left limit, where AppKit can constrain a synthetic window move.
        guard let screen = NSScreen.main?.visibleFrame else { fatalError("Popup drag needs a display") }
        let anchor = NSPoint(x: screen.maxX - 24, y: screen.maxY - 24)
        let pointerStart = NSPoint(x: anchor.x - 150, y: anchor.y - 6)
        let chromeOrigin = NSPoint(x: screen.minX + 8, y: screen.minY + 8)
        var pointer = pointerStart, held = false
        ExtensionPopupWindow.pointer = { pointer }
        ExtensionPopupWindow.leftButtonDown = { held }
        defer {
            ExtensionPopupWindow.pointer = { NSEvent.mouseLocation }
            ExtensionPopupWindow.leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }
            UserDefaults.standard.removeObject(forKey: "extensionPopupWindowOffset")
        }
        let (page, frame) = presentPopup(anchor: anchor)
        let inFrame = NSPoint(x: page.frame.minX - frame.frame.minX, y: page.frame.maxY - frame.frame.maxY)
        func offset() -> NSPoint { NSPoint(x: page.frame.minX - frame.frame.minX, y: page.frame.maxY - frame.frame.maxY) }
        let titleBar = NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6)
        held = true
        makeCurrent(.leftMouseDragged, at: titleBar, in: frame)
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        makeCurrentAppKitDefined(in: frame)
        let start = frame.frame.origin
        for step in 1...3 {
            let d = NSPoint(x: CGFloat(step) * -40, y: CGFloat(step) * -20)
            pointer = NSPoint(x: pointerStart.x + d.x, y: pointerStart.y + d.y)
            frame.setFrameOrigin(NSPoint(x: start.x + d.x, y: start.y + d.y))
            // Chrome re-anchors its bubble where its own hidden button is.
            page.setFrameOrigin(chromeOrigin)
            expect(offset() == inFrame, "the page stays in its frame while Chrome moves it mid-drag (step \(step): \(NSStringFromPoint(offset())), was \(NSStringFromPoint(inFrame)))")
            expect(frame.frame.origin == NSPoint(x: start.x + d.x, y: start.y + d.y), "the frame stays with the pointer (step \(step))")
        }
        // Chrome takes the bubble onto its own window without moving it, and the frame moves on: the page goes with it,
        // in place, not at the offset it was left at (MotasR's recording: it trailed until the drop, then lined up).
        let chrome = NSWindow(contentRect: NSRect(x: -11000, y: -11000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        chrome.isReleasedWhenClosed = false
        chrome.orderFront(nil)
        defer { chrome.orderOut(nil) }
        for step in 4...5 {
            page.parent?.removeChildWindow(page)
            chrome.addChildWindow(page, ordered: .above)
            let d = NSPoint(x: CGFloat(step) * -40, y: CGFloat(step) * -20)
            pointer = NSPoint(x: pointerStart.x + d.x, y: pointerStart.y + d.y)
            frame.setFrameOrigin(NSPoint(x: start.x + d.x, y: start.y + d.y))
            expect(page.parent === frame, "the frame takes its bubble back as it moves (step \(step))")
            expect(offset() == inFrame, "the page moves with its frame though Chrome took it mid-drag (step \(step): \(NSStringFromPoint(offset())), was \(NSStringFromPoint(inFrame)))")
        }
        // Chrome resizes it too (the page grew): the page's top stays under the title bar.
        page.setFrame(NSRect(origin: chromeOrigin, size: NSSize(width: page.frame.width, height: page.frame.height + 40)), display: false)
        expect(offset() == inFrame, "a page that grows mid-drag stays under the title bar (\(NSStringFromPoint(offset())))")
        held = false
        makeCurrent(.leftMouseUp, at: titleBar, in: frame)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: frame)
        frame.performClose(nil)
    }

    // promise: #786
    /// Cra drags the frame by its title bar itself and moves the page with it in the same step: on macOS 27.2 the page
    /// trailed behind the frame in a drag macOS ran, and the click after missed (MotasR, 0.1.58; not on macOS 26). Each
    /// step of the drag finds the page in its frame, also when Chrome took the bubble in between; the frame follows the
    /// pointer, and the drop is where later popups hang.
    @MainActor
    private static func dragsItsTitleBarWithThePageItself() {
        var pointer = NSPoint(x: -9900, y: -9690), held = false
        let saved = ExtensionPopupWindow.nextDragEvent
        ExtensionPopupWindow.pointer = { pointer }
        ExtensionPopupWindow.leftButtonDown = { held }
        defer {
            ExtensionPopupWindow.pointer = { NSEvent.mouseLocation }
            ExtensionPopupWindow.leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }
            ExtensionPopupWindow.nextDragEvent = saved
            UserDefaults.standard.removeObject(forKey: "extensionPopupWindowOffset")
        }
        let chrome = NSWindow(contentRect: NSRect(x: -11000, y: -11000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        chrome.isReleasedWhenClosed = false
        chrome.orderFront(nil)
        defer { chrome.orderOut(nil) }
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        func offset() -> NSPoint { NSPoint(x: page.frame.minX - frame.frame.minX, y: page.frame.maxY - frame.frame.maxY) }
        let inFrame = offset(), start = frame.frame.origin, size = frame.frame.size
        let titleBar = NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6)
        let moves = [NSPoint(x: -40, y: -20), NSPoint(x: -80, y: -40), NSPoint(x: -150, y: -10), NSPoint(x: -160, y: -80)]
        var step = 0, checked = 0
        ExtensionPopupWindow.nextDragEvent = { window in
            if step > 0 {
                let d = moves[step - 1]
                expect(frame.frame.origin == NSPoint(x: start.x + d.x, y: start.y + d.y),
                       "the frame follows the pointer (step \(step): \(NSStringFromPoint(frame.frame.origin)))")
                expect(page.parent === frame && offset() == inFrame,
                       "the page is in its frame at every step (step \(step): \(NSStringFromPoint(offset())), was \(NSStringFromPoint(inFrame)))")
                checked += 1
            }
            guard step < moves.count else { return nil }
            // Chrome takes its bubble back in the middle of the drag.
            if step == 2 { page.parent?.removeChildWindow(page); chrome.addChildWindow(page, ordered: .above) }
            let d = moves[step]
            step += 1
            pointer = NSPoint(x: -9900 + d.x, y: -9690 + d.y)
            let last = step == moves.count
            if last { held = false }
            return NSEvent.mouseEvent(with: last ? .leftMouseUp : .leftMouseDragged, location: titleBar, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 0, clickCount: 1, pressure: last ? 0 : 1)
        }
        held = true
        frame.sendEvent(click(at: titleBar, in: frame, timestamp: ProcessInfo.processInfo.systemUptime))
        expect(checked == moves.count - 1, "every step of the drag was checked (\(checked) of \(moves.count - 1))")
        let dropped = NSPoint(x: start.x - 160, y: start.y - 80)
        expect(frame.frame.origin == dropped, "the frame is where the pointer let go (\(NSStringFromPoint(frame.frame.origin)))")
        expect(page.parent === frame && offset() == inFrame, "the page is in its frame after the drop (\(NSStringFromPoint(offset())))")
        let wanted = NSPoint(x: anchor.x - 300 + (dropped.x - (anchor.x - size.width)), y: dropped.y + size.height)
        expect(ExtensionPopupWindow.placement(anchor: anchor, width: 300) == wanted, "later popups hang where it was dropped")
        frame.performClose(nil)
    }

    // promise: #786
    /// Chrome puts its bubble back on its own hidden window whenever that window's focus, visibility or Space changes
    /// (NativeWidgetNSWindowBridge::OrderChildren adds every child whose parent isn't it). Left there, the bubble no
    /// longer moved with the frame: dragging the popup left its page behind, or let it trail, and a page left outside
    /// its frame missed clicks. The frame takes it back as soon as Chrome may have taken it, and at the latest when
    /// its title bar is pressed; a drag that went on without it ends with the page back in the frame.
    @MainActor
    private static func takesItsBubbleBackFromChrome() async {
        var pointer = NSPoint(x: -9900, y: -9690), held = false
        ExtensionPopupWindow.pointer = { pointer }
        ExtensionPopupWindow.leftButtonDown = { held }
        defer {
            ExtensionPopupWindow.pointer = { NSEvent.mouseLocation }
            ExtensionPopupWindow.leftButtonDown = { NSEvent.pressedMouseButtons & 1 != 0 }
            UserDefaults.standard.removeObject(forKey: "extensionPopupWindowOffset")
        }
        let chrome = NSWindow(contentRect: NSRect(x: -11000, y: -11000, width: 400, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        chrome.isReleasedWhenClosed = false
        chrome.orderFront(nil)
        defer { chrome.orderOut(nil) }
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        let inFrame = NSPoint(x: page.frame.minX - frame.frame.minX, y: page.frame.minY - frame.frame.minY)
        func stolen() { page.parent?.removeChildWindow(page); chrome.addChildWindow(page, ordered: .above) }

        // A page takes focus (ChromiumPageFocus tells Chrome's window delegate, and Chrome orders its children).
        stolen()
        NotificationCenter.default.post(name: ExtensionPopupWindow.chromeFocusMayHaveChanged, object: nil)
        try? await Task.sleep(nanoseconds: 50_000_000)
        expect(page.parent === frame, "the frame takes its bubble back after Chrome's window changed focus")

        // Taken again without a word: a press on the title bar takes it back before the drag starts.
        stolen()
        NSApp.sendEvent(click(at: NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6), in: frame))
        expect(page.parent === frame, "a press on the title bar takes the bubble back before AppKit moves the frame")

        // Taken in the middle of a drag: the frame moves on alone, and the drop puts the page back in it.
        held = true
        makeCurrent(.leftMouseDragged, at: NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6), in: frame)
        NotificationCenter.default.post(name: NSWindow.willMoveNotification, object: frame)
        expect(page.parent === frame, "the drag starts with the bubble in the frame")
        stolen()
        let start = frame.frame.origin
        pointer = NSPoint(x: -9900 - 120, y: -9690 - 60)
        frame.setFrameOrigin(NSPoint(x: start.x - 120, y: start.y - 60))
        held = false
        makeCurrent(.leftMouseUp, at: NSPoint(x: frame.frame.width / 2, y: frame.frame.height - 6), in: frame)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: frame)
        expect(page.parent === frame, "the drop takes the bubble back")
        let now = NSPoint(x: page.frame.minX - frame.frame.minX, y: page.frame.minY - frame.frame.minY)
        expect(now == inFrame, "the drop puts the page back in its frame (\(NSStringFromPoint(now)), was \(NSStringFromPoint(inFrame)))")
        frame.performClose(nil)
    }

    /// Makes an appKitDefined event in `window` NSApp.currentEvent, as it is while AppKit moves a dragged window.
    @MainActor
    private static func makeCurrentAppKitDefined(in window: NSWindow) {
        let event = NSEvent.otherEvent(with: .appKitDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0)!
        NSApp.postEvent(event, atStart: true)
        _ = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true)
        expect(NSApp.currentEvent?.type == .appKitDefined, "AppKit's own event is current")
    }

    /// Makes a mouse event of `type` in `window`, timed now, NSApp.currentEvent (as AppKit's own are when it
    /// posts willMove and didMove).
    @MainActor
    private static func makeCurrent(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        NSApp.postEvent(event, atStart: true)
        let current = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true)
        expect(current?.type == type && NSApp.currentEvent?.window === window, "the \(type) is on the popup's frame")
    }

    // promise: #1379
    /// Settings ▸ Extensions ▸ Popups ▸ "Attach popups to their icon" (#1379): the popup is a popover, with no title
    /// bar, lights or drag, its arrow's tip under the middle of its 32 pt button, and Chrome's page filling the body
    /// under the arrow. A place the user dragged Arc's window to doesn't move it. Off again, it is Arc's window.
    @MainActor
    private static func showsAsAPopoverWhenAttachedToItsIcon() {
        let defaults = UserDefaults.standard
        defaults.set("{107, -14}", forKey: "extensionPopupWindowOffset")
        defer { defaults.removeObject(forKey: "extensionPopupWindowOffset") }
        ExtensionPopupWindow.style = { .popover }
        let anchor = NSPoint(x: -9800, y: -9700)
        let (page, frame) = presentPopup(anchor: anchor)
        expect(!frame.styleMask.contains(.titled) && !frame.isMovable && frame.lights.isEmpty,
               "a popover has no title bar, lights or drag (#1379)")
        expect(frame.contentView is ExtensionPopoverBackground && !frame.isOpaque && frame.hasShadow,
               "a popover draws its own outline and arrow, with a shadow (#1379)")
        expect(ExtensionPopupWindow.shownTip == NSPoint(x: anchor.x - 16, y: anchor.y),
               "the arrow points at the middle of the button, not where Arc's window was dragged (#1379)")
        let inset = ExtensionPopupWindow.bubbleInset
        let pageOnScreen = page.frame.insetBy(dx: inset, dy: inset)
        let f = frame.frame
        expect(pageOnScreen.minX == f.minX && pageOnScreen.maxX == f.maxX && pageOnScreen.minY == f.minY
               && pageOnScreen.maxY == f.maxY - ExtensionPopover.arrowHeight,
               "Chrome's page fills the popover's body under the arrow (#1379)")
        frame.performClose(nil)
        ExtensionPopupWindow.style = { .window }
        let (_, window) = presentPopup(anchor: anchor)
        expect(window.styleMask.contains(.titled) && window.isMovable && window.lights.count == 3
               && ExtensionPopupWindow.shownTip == nil, "switched off, the popup is Arc's titled window again (#1379)")
        window.performClose(nil)
    }

    /// #1654: the popup on screen names its extension, so its action run again closes it, and keys pressed in it reach Cra.
    @MainActor
    private static func knowsWhoseItIsAndClosesForItsAction() {
        let page = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 314, height: 214),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        page.isReleasedWhenClosed = false
        ExtensionPopupWindow.present(page, anchor: NSPoint(x: -9000, y: -9000), extensionID: "toggle-ext", profile: "Profile 2")
        guard let frame = page.parent as? ExtensionPopupWindow else { fatalError("Popup frame missing") }
        page.orderFront(nil)
        expect(ExtensionPopupWindow.shownExtensionID == "toggle-ext", "the popup on screen names its extension (#1654)")
        expect(ExtensionPopupWindow.shownProfile == "Profile 2", "and the profile its action ran in (#1430)")
        expect(ExtensionPopupWindow.isPopup(page) && ExtensionPopupWindow.isPopup(frame),
               "a key pressed in the popup's page or frame is the popup's (#1654)")
        expect(!ExtensionPopupWindow.isPopup(nil) && !ExtensionPopupWindow.isPopup(NSWindow()),
               "another window isn't the popup's")
        ExtensionPopupWindow.closeShown()
        expect(!frame.isVisible && ExtensionPopupWindow.shownExtensionID == nil && !ExtensionPopupWindow.isPopup(page)
               && ExtensionPopupWindow.shownProfile == nil,
               "running its action again closes the popup, and none is shown after (#1654)")
        ExtensionPopupWindow.closeShown()
    }

    // promise: #2304
    /// Closing a popup reports the window it hung from and why it closed, so a Peek still over that window can take
    /// keyboard focus back (#2304) without stealing focus from another window or a replacement popup.
    @MainActor
    private static func reportsDismissalHostAndCause() async {
        func flush() async {
            for _ in 0..<2 {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async { cont.resume() }
                }
            }
        }
        // Drain any queued dismissals from earlier tests before observing.
        await flush()
        var events: [(host: NSWindow?, cause: ExtensionPopupFocus.CloseCause)] = []
        ExtensionPopupWindow.onDismiss = { host, cause in events.append((host, cause)) }
        defer { ExtensionPopupWindow.onDismiss = nil }

        let browser = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 800, height: 600),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        browser.isReleasedWhenClosed = false
        let peek = NSWindow(contentRect: NSRect(x: -11900, y: -9900, width: 600, height: 500),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        peek.isReleasedWhenClosed = false
        let other = NSWindow(contentRect: NSRect(x: -11000, y: -10000, width: 400, height: 300),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        browser.orderFront(nil)
        browser.addChildWindow(peek, ordered: .above)
        peek.orderFront(nil)
        other.orderFront(nil)
        defer { browser.removeChildWindow(peek); peek.orderOut(nil); browser.orderOut(nil); other.orderOut(nil) }

        func show(under parent: NSWindow) -> NSWindow {
            let page = NSWindow(contentRect: NSRect(x: -11800, y: -9800, width: 240, height: 180),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            page.isReleasedWhenClosed = false
            parent.addChildWindow(page, ordered: .above)
            ExtensionPopupWindow.present(page, anchor: NSPoint(x: -11500, y: -9500))
            page.orderFront(nil)
            return page
        }

        // 1. Chrome closes its own bubble (Escape / window.close()).
        let chromeClosed = show(under: browser)
        expect(ExtensionPopupWindow.isAnyShown, "a presented popup counts as shown (#2304)")
        chromeClosed.close()
        await flush()
        expect(!ExtensionPopupWindow.isAnyShown, "closing the bubble clears isAnyShown (#2304)")
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .chrome,
               "Chrome closing its bubble reports .chrome on the host window (#2304)")

        // 2. Cra closes the popup explicitly (⌘W / toggle).
        events.removeAll()
        _ = show(under: peek)
        ExtensionPopupWindow.closeShown()
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .command,
               "closing via command reports .command on the host window (#2304)")

        // 3. Outside press on the Peek or its browser window: same root window.
        events.removeAll()
        _ = show(under: browser)
        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: peek, timestamp: 10))
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .outsidePress(inHostWindow: true),
               "a press on the Peek over the host window reports outsidePress(inHostWindow: true) (#2304)")

        // 4. Outside press on an unrelated window: different root window.
        events.removeAll()
        _ = show(under: browser)
        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: other, timestamp: 11))
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .outsidePress(inHostWindow: false),
               "a press on another window reports outsidePress(inHostWindow: false) (#2304)")

        // 5. Replacing an open popup with another popup reports .replaced.
        events.removeAll()
        _ = show(under: browser)
        let second = show(under: browser)
        await flush()
        expect(events.count == 1 && events[0].cause == .replaced,
               "replacing a popup reports .replaced (#2304)")
        second.close()
        await flush()
    }

    // promise: #2304
    /// Closing a fallback ExtensionPageWindow reports its owner and close cause on Esc, window.close(), toggle,
    /// outside click and replacement (#2304). Runs after `fallbackPopupLifecycle` so its layout cache fixture stays clean.
    @MainActor
    private static func fallbackPopupReportsDismissalOwnerAndCause() async {
        func flush() async {
            for _ in 0..<2 {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    DispatchQueue.main.async { cont.resume() }
                }
            }
        }
        await flush()
        var events: [(host: NSWindow?, cause: ExtensionPopupFocus.CloseCause)] = []
        ExtensionPopupWindow.onDismiss = { host, cause in events.append((host, cause)) }
        defer { ExtensionPopupWindow.onDismiss = nil }

        let app = AppDelegate()
        let browser = NSWindow(contentRect: NSRect(x: -12000, y: -10000, width: 800, height: 600),
                               styleMask: [.borderless], backing: .buffered, defer: false)
        browser.isReleasedWhenClosed = false
        browser.orderFront(nil)
        defer { ExtensionPageWindow.dismiss(owner: browser); browser.orderOut(nil) }

        let trigger = NSRect(x: 100, y: 100, width: 32, height: 26)
        func openFallback() -> (ExtensionPageWindow, CraBrowser) {
            var captured: CraBrowser?
            CraBrowser.extensionPageCreated = { captured = $0 }
            defer { CraBrowser.extensionPageCreated = nil }
            ExtensionPageWindow.open(url: "chrome-extension://abcdef12/popup.html", anchor: NSPoint(x: -11500, y: -9500),
                                     app: app, owner: browser, profilePath: "test",
                                     triggerFrame: browser.convertToScreen(trigger))
            guard let popup = browser.childWindows?.first(where: { $0 is ExtensionPageWindow }) as? ExtensionPageWindow,
                  let page = captured else { fatalError("Fallback popup missing") }
            return (popup, page)
        }

        events.removeAll()
        let (escPopup, escPage) = openFallback()
        expect(ExtensionPopupWindow.isAnyShown, "a fallback ExtensionPageWindow counts as shown (#2304)")
        let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: escPopup.windowNumber, context: nil, characters: "\u{1B}",
                                   charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        _ = escPopup.browser(escPage, handleUnhandledKeyEvent: esc)
        await flush()
        expect(!ExtensionPopupWindow.isAnyShown, "closing the fallback popup clears isAnyShown (#2304)")
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .chrome,
               "Esc on the fallback popup reports .chrome on its owner (#2304)")

        events.removeAll()
        let (selfPopup, selfPage) = openFallback()
        selfPopup.browserDidClose(selfPage)
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .chrome,
               "window.close() on the fallback popup reports .chrome on its owner (#2304)")

        events.removeAll()
        _ = openFallback()
        expect(ExtensionPageWindow.closeIfShowing(id: "abcdef12", owner: browser), "closeIfShowing closes the matching fallback popup (#2304)")
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .command,
               "toggling the fallback popup closed reports .command on its owner (#2304)")

        events.removeAll()
        _ = openFallback()
        NSApp.sendEvent(click(at: NSPoint(x: trigger.midX, y: trigger.midY), in: browser, timestamp: 12))
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .command,
               "clicking the fallback popup's trigger button reports .command (#2304)")

        events.removeAll()
        _ = openFallback()
        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: browser, timestamp: 13))
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .outsidePress(inHostWindow: false),
               "clicking elsewhere in the owner passes through and reports outsidePress(inHostWindow: false) (#2304)")

        events.removeAll()
        _ = openFallback()
        ExtensionPageWindow.dismiss(owner: browser)
        await flush()
        expect(events.count == 1 && events[0].host === browser && events[0].cause == .replaced,
               "dismissing the fallback popup reports .replaced on its owner (#2304)")
    }

    /// A stand-in for Chrome's bubble, framed under `anchor`.
    @MainActor
    private static func presentPopup(anchor: NSPoint) -> (page: NSWindow, frame: ExtensionPopupWindow) {
        let page = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 314, height: 214),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        page.isReleasedWhenClosed = false
        ExtensionPopupWindow.present(page, anchor: anchor)
        guard let frame = page.parent as? ExtensionPopupWindow else { fatalError("Popup frame missing") }
        page.orderFront(nil)
        return (page, frame)
    }

    /// A mouse-down in `window` at a point of its content; `closed(by:)` matches clicks by their timestamp.
    @MainActor
    private static func click(at point: NSPoint, in window: NSWindow, type: NSEvent.EventType = .leftMouseDown,
                              timestamp: TimeInterval = 2) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: timestamp,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }


    // promise: #1787
    /// "Attach popups to their icon" with no tab open: the popup's page shows in Cra's own window, a popover. The page lay
    /// inside the popover's material (an NSVisualEffectView), which blended into it, a light grey wash over a dark
    /// popup (#1787). It lies beside the material now, above it, and rounds its own corners as the body did.
    @MainActor
    private static func popoverPageLiesBesideItsMaterial() {
        ExtensionPopupWindow.style = { .popover }
        defer { ExtensionPopupWindow.style = { .window } }
        let app = AppDelegate()
        let owner = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 240, height: 180),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.orderFront(nil)
        defer { ExtensionPageWindow.dismiss(owner: owner); owner.orderOut(nil) }
        ExtensionPageWindow.open(url: "chrome-extension://popover/popup.html", anchor: NSPoint(x: -8800, y: -8850), app: app,
                                 owner: owner, profilePath: "test")
        guard let popup = owner.childWindows?.first(where: { $0 is ExtensionPageWindow }) as? ExtensionPageWindow,
              let root = popup.contentView else { fatalError("The popover page window should open") }
        expect(!(root is NSVisualEffectView) && root.subviews.first is ExtensionPopoverBackground,
               "the material is the popover's first layer, under the page (#1787)")
        expect(popup.debugPageLayering == "page beside the material, corners=\(Int(ExtensionPopover.cornerRadius))",
               "the page lies beside the material and rounds its own corners (#1787)")
    }

    // promise: #2434
    /// "Attach popups to their icon" with no icon to point at (the toolbar hidden, no button pressed): the popup is Arc's
    /// titled window, its top left at the window's corner, and grows to the right. So is the window for the popup's page
    /// with no tab open.
    @MainActor
    private static func opensAsArcsWindowWithNoIconToPointAt() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "extensionPopupWindowOffset")
        ExtensionPopupWindow.style = { .popover }
        defer { ExtensionPopupWindow.style = { .window } }
        guard let screen = NSScreen.main?.visibleFrame else { fatalError("No screen") }
        let corner = NSPoint(x: screen.minX + 100, y: screen.maxY - 50)
        let page = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 314, height: 214),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        page.isReleasedWhenClosed = false
        ExtensionPopupWindow.present(page, anchor: corner, edge: .topLeft, style: .window)
        guard let frame = page.parent as? ExtensionPopupWindow else { fatalError("Popup frame missing") }
        expect(frame.styleMask.contains(.titled) && frame.isMovable && ExtensionPopupWindow.shownTip == nil,
               "with no icon the popup is Arc's titled window, with no arrow (#2434)")
        expect(frame.frame.minX == corner.x && frame.frame.maxY == corner.y, "its top left is on the window's corner (#2434)")
        frame.performClose(nil)

        let app = AppDelegate()
        let owner = NSWindow(contentRect: NSRect(x: screen.minX + 60, y: screen.minY + 100, width: 240, height: 180),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.orderFront(nil)
        defer { ExtensionPageWindow.dismiss(owner: owner); owner.orderOut(nil) }
        ExtensionPageWindow.open(url: "chrome-extension://corner/popup.html", anchor: corner, edge: .topLeft, style: .window,
                                 app: app, owner: owner, profilePath: "test")
        guard let own = owner.childWindows?.first(where: { $0 is ExtensionPageWindow }) as? ExtensionPageWindow else {
            fatalError("The page window should open")
        }
        expect(own.styleMask.contains(.titled) && own.popoverTip == nil && own.frame.minX == corner.x && own.frame.maxY == corner.y,
               "Cra's own window for the popup's page opens at the same corner, with no arrow (#2434)")
    }

    /// Esc in an extension's popup page in Cra's own window (a WebKit page's popup): the page gets it first, and one the
    /// page leaves alone closes the popup, as Chrome's popup does (ExtensionViewHost::HandleKeyboardEvent) and Arc's. The
    /// window closed only on ⌘W, so 1Password's popup on hbomax.com stayed open on Esc.
    @MainActor
    private static func escClosesItsPageWindowWhenThePageLeavesIt() {
        let app = AppDelegate()
        let owner = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 240, height: 180),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.orderFront(nil)
        defer { ExtensionPageWindow.dismiss(owner: owner); owner.orderOut(nil) }
        var captured: CraBrowser?
        CraBrowser.extensionPageCreated = { captured = $0 }
        defer { CraBrowser.extensionPageCreated = nil }
        ExtensionPageWindow.open(url: "chrome-extension://keys/popup.html", anchor: NSPoint(x: -8800, y: -8850), app: app,
                                 owner: owner, profilePath: "test")
        guard let popup = owner.childWindows?.first(where: { $0 is ExtensionPageWindow }) as? ExtensionPageWindow,
              let page = captured else { fatalError("The page window should open") }
        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: popup.windowNumber,
                             context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                             keyCode: code)!
        }
        let esc = key("\u{1B}", 53)
        expect(!popup.browser(page, handleKeyEvent: esc) && popup.parent === owner,
               "Esc goes to the page first: a page that takes it keeps the popup open")
        expect(!popup.browser(page, handleUnhandledKeyEvent: key("\r", 36)) && popup.parent === owner,
               "another key the page left alone leaves the popup open")
        expect(!popup.browser(page, handleUnhandledKeyEvent: key("\u{1B}", 53, .shift)) && popup.parent === owner,
               "⇧⎋ is another key and leaves the popup open")
        expect(popup.browser(page, handleUnhandledKeyEvent: esc) && popup.parent == nil && !popup.isVisible && page.closeRequested,
               "an Esc the page left alone closes the popup")
        expect(CraLog.notes.contains("extension page window closed by Esc"), "its close is logged")
    }

    // Drive the real fallback window with the same replies Chromium supplies, but no live extension.
    @MainActor
    private static func fallbackPopupLifecycle() throws {
        struct Key: Hashable, Codable { var url: String; var profilePath: String? }
        struct Layout: Codable { var size: NSSize; var signature: String; var startup: Set<String>; var storedAt: Date }
        let cache = AppPaths.file("extension-popup-layouts.json")
        let fixture = Dictionary(uniqueKeysWithValues: (0..<33).map { index in
            (Key(url: "chrome-extension://fixture/\(index).html", profilePath: "test"),
             Layout(size: NSSize(width: 350, height: 280), signature: "fixture", startup: [],
                    storedAt: Date(timeIntervalSinceNow: index == 32 ? -8 * 86400 : -Double(32 - index))))
        })
        try JSONEncoder().encode(fixture).write(to: cache)
        let app = AppDelegate()
        let visible = NSScreen.main!.visibleFrame
        let owner = NSWindow(contentRect: NSRect(x: visible.midX - 100, y: visible.midY - 30, width: 240, height: 180),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false
        owner.orderFront(nil)
        defer { ExtensionPageWindow.dismiss(owner: owner); owner.orderOut(nil) }
        let button = NSRect(x: 160, y: 145, width: 32, height: 26)
        let anchor = owner.convertPoint(toScreen: NSPoint(x: button.maxX, y: button.minY))
        let url = "chrome-extension://fallback/popup.html"
        let profile = "test"
        let method = "Runtime.evaluate"

        func open(firstFrame: Bool = true, profilePath: String = "test") -> (ExtensionPageWindow, CraBrowser) {
            var captured: CraBrowser?
            CraBrowser.extensionPageCreated = { captured = $0 }
            defer { CraBrowser.extensionPageCreated = nil }
            ExtensionPageWindow.open(url: url, anchor: anchor, app: app, owner: owner, profilePath: profilePath,
                                     triggerFrame: owner.convertToScreen(button), showOnFirstFrame: firstFrame)
            guard let popup = owner.childWindows?.first(where: { $0 is ExtensionPageWindow }) as? ExtensionPageWindow,
                  let captured else { fatalError("The fallback page should belong to the originating window") }
            expect(popup.parent === owner && captured.profilePath == profilePath, "fallback keeps its window and profile")
            expect(popup.alphaValue == 0, "fallback waits for real content before revealing")
            return (popup, captured)
        }

        func sample(_ popup: ExtensionPageWindow, _ browser: CraBrowser, width: Int = 340, height: Int,
                    signature: String?, startup: String?) throws {
            popup.browser(browser, didFinishLoadingURL: url, title: "", statusCode: 200)
            expect(browser.hasPending(method), "popup asks Chromium for its layout")
            browser.replies.removeAll()
            let value: [Any] = [width, height, signature as Any? ?? NSNull(), startup as Any? ?? NSNull()]
            let data = try JSONSerialization.data(withJSONObject: ["result": ["value": value]])
            popup.receiveMeasurement(String(decoding: data, as: UTF8.self))
        }

        // A wide popup keeps Chrome's 800 x 600 ceiling, as Chrome's popup over a tab does, and fits the display.
        let (wide, wideBrowser) = open(profilePath: "wide-profile")
        let requestedWidth = 1_000
        let requestedHeight = 750
        let expectedWidth = min(800, floor(visible.width - 8))
        let expectedHeight = min(600, floor(visible.height - 4 - ExtensionPopupFrame.titleBarHeight))
        try sample(wide, wideBrowser, width: requestedWidth, height: requestedHeight, signature: "wide", startup: "wide")
        expect(wide.frame.width == expectedWidth && wide.frame.height == expectedHeight + ExtensionPopupFrame.titleBarHeight,
               "a wide extension is held to Chrome's 800x600 and the display (\(wide.frame.size))")
        try sample(wide, wideBrowser, width: 10_000, height: 10_000, signature: "oversized", startup: "oversized")
        Thread.sleep(forTimeInterval: 0.06)
        try sample(wide, wideBrowser, width: 10_000, height: 10_000, signature: "oversized", startup: "oversized")
        let boundsDeadline = Date(timeIntervalSinceNow: 1)
        while wide.frame.width != expectedWidth && Date() < boundsDeadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        expect(visible.contains(wide.frame) && wide.frame.width == expectedWidth
               && wide.frame.height == expectedHeight + ExtensionPopupFrame.titleBarHeight,
               "late content can grow but stays within 800x600 and on the display (\(wide.frame.size))")
        wide.close()

        let (cold, coldBrowser) = open()
        try sample(cold, coldBrowser, height: 190, signature: nil, startup: nil)
        expect(cold.alphaValue == 0, "an unsettled first measurement does not flash on screen")
        try sample(cold, coldBrowser, height: 190, signature: "early", startup: "small")
        expect(cold.alphaValue == 1 && cold.frame.height == 190 + ExtensionPopupFrame.titleBarHeight,
               "an empty-window popup shows its first real content without waiting for late controls")
        let anchored = NSPoint(x: cold.frame.maxX, y: cold.frame.maxY)
        let contentSize = CGFloat(258) + ExtensionPopupFrame.titleBarHeight
        try sample(cold, coldBrowser, height: 258, signature: "stable", startup: "full")
        Thread.sleep(forTimeInterval: 0.06)
        try sample(cold, coldBrowser, height: 258, signature: "stable", startup: "full")
        let resizeDeadline = Date(timeIntervalSinceNow: 1)
        while cold.frame.height != contentSize && Date() < resizeDeadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        expect(cold.frame.height == contentSize, "the late controls reach their full size")
        expect(NSPoint(x: cold.frame.maxX, y: cold.frame.maxY) == anchored, "resizing preserves the anchor")
        Thread.sleep(forTimeInterval: 0.61)
        try sample(cold, coldBrowser, height: 258, signature: "stable", startup: "full")
        let stored = try JSONDecoder().decode([Key: Layout].self, from: Data(contentsOf: cache))
        let learned = stored[Key(url: url, profilePath: profile)]
        expect(learned?.size.height == 258 && learned?.startup.contains("small") == true,
               "the settled size and startup layout are remembered")
        expect(stored.count == 32 && stored[Key(url: "chrome-extension://fixture/32.html", profilePath: profile)] == nil
               && stored[Key(url: "chrome-extension://fixture/0.html", profilePath: profile)] == nil,
               "persisted geometry expires and evicts the oldest entry at its limit")

        NSApp.sendEvent(click(at: NSPoint(x: 20, y: 20), in: cold))
        expect(cold.parent === owner, "a click inside its own page frame does not dismiss the popup")
        NSApp.sendEvent(click(at: NSPoint(x: button.midX, y: button.midY), in: owner))
        expect(cold.parent == nil && coldBrowser.closeRequested, "a repeat click on the button closes the fallback")
        expect(CraLog.notes.contains("extension page window toggled closed at its button"),
               "the repeated click is consumed rather than reopening the popup")

        let (warm, warmBrowser) = open()
        try sample(warm, warmBrowser, height: 190, signature: "early", startup: "small")
        expect(warm.alphaValue == 1 && warm.frame.height == contentSize, "a known startup layout opens in the learned frame")
        try sample(warm, warmBrowser, height: 190, signature: "early", startup: "small")
        expect(warm.frame.height == contentSize, "a brief incomplete sample cannot shrink the known frame")
        try sample(warm, warmBrowser, height: 258, signature: "stable", startup: "full")
        NSApp.sendEvent(click(at: NSPoint(x: 40, y: 40), in: owner))
        expect(warm.parent == nil && warmBrowser.closeRequested, "a different owner control dismisses the popup")
        expect(CraLog.notes.contains("extension page window closed by an outside click"), "the outside press is passed through")

        let (match, matchBrowser) = open()
        try sample(match, matchBrowser, height: 258, signature: "stable", startup: "full")
        expect(match.alphaValue == 1 && match.frame.height == contentSize, "an exact known layout is revealed immediately")
        expect(!ExtensionPageWindow.closeIfShowing(id: "other", owner: owner), "a different button cannot toggle this popup")
        expect(ExtensionPageWindow.closeIfShowing(id: "fallback", owner: owner) && match.parent == nil,
               "the owning extension button also closes through the direct command")

        let (other, otherBrowser) = open(firstFrame: false, profilePath: "other-profile")
        try sample(other, otherBrowser, height: 190, signature: "early", startup: "small")
        expect(other.alphaValue == 0, "the native fallback waits for stability and does not reuse another profile's layout")
        Thread.sleep(forTimeInterval: 0.28)
        try sample(other, otherBrowser, height: 190, signature: "early", startup: "small")
        expect(other.alphaValue == 1 && other.frame.height != contentSize, "a stable new profile opens at its own size")
        try sample(other, otherBrowser, height: 230, signature: "resized", startup: nil)
        Thread.sleep(forTimeInterval: 0.18)
        try sample(other, otherBrowser, height: 230, signature: "resized", startup: nil)
        expect(other.frame.height == 230 + ExtensionPopupFrame.titleBarHeight, "an already visible ordinary popup can follow a stable resize")
        otherBrowser.finishClose()
        expect(other.parent == nil, "the extension can close its own popup")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        checks += 1
    }
}

@MainActor
final class AppDelegate {
    let store = PopupTestStore()
    let main = PopupTestMainWindow()
    func useNormalWindow() {}
    func handleReservedKey(_ event: NSEvent) -> Bool { false }
    func handleUnhandledKey(_ event: NSEvent) -> Bool { false }
}

final class PopupTestStore {
    func createTab(url: String, select: Bool) {}
}

final class PopupTestMainWindow {
    func showWindow(_ sender: Any?) {}
    func browserManager(download: CraDownloadInfo) {}
}

enum HitchMonitor {
    static func mark(_ message: String) {}
}

/// cra.log, kept for the checks.
enum CraLog {
    static var notes: [String] = []
    static func note(_ s: String) { notes.append(s) }
}

enum ChromiumWindowCorners {
    static func setSquare(_ square: Bool, for window: NSWindow) {}
}

enum ChromiumChildHover {
    static func setDocked(_ docked: Bool, for window: NSWindow) {}
}

extension CraBrowser {
    convenience init(frame: NSRect, url: String, delegate: CraBrowserDelegate) {
        self.init(frame: frame, url: url, delegate: delegate, incognito: false, profilePath: nil)
    }
}
