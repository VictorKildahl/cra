import AppKit
import CraCEF

/// The Picture in Picture overlay as the trackpad drives it: the real overlay window and view over
/// a stand-in for Chromium's window, handed events made the way the window server makes them (a
/// gesture CGEvent AppKit reads as a magnify, a continuous scroll with its phase) through the
/// window's own `sendEvent`, so AppKit routes them to the view as it routes a trackpad's
/// (`TestGesture`, which `cra://debug?pipPinch` uses too). No CEF: CraCEF and the rest of the
/// app are stubbed (Tests/PictureInPictureSupport).
@main
enum PictureInPictureOverlayTests {
    private static var checks = 0
    private typealias Phase = TestGesture.TrackpadPhase

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        aPinchOnItsOwnResizes()
        aPinchAfterRestingFingersResizes()
        aPinchTheAppIsHandedResizes()
        restingFingersThatDontPinchLeaveTheWindow()
        playbackKeysGoToTheVideo()
        hardwareArrowsSeek()
        aSwipeLetGoStaysAndAFlickGoesToACorner()
        anAttachThatThrowsIsTriedAgain()
        anAttachThatKeepsThrowingGivesChromiumItsWindowBack()
        aButtonEventIsQueuedForTheWindow()
        clicksAndKeysCanFollowTheFrontWindow()
        print("Picture in Picture overlay: \(checks) checks passed")
    }

    /// A pinch with no other event around it: the window grows in the video's shape and the size
    /// is kept for the next video (#534).
    @MainActor
    private static func aPinchOnItsOwnResizes() {
        let (target, overlay) = pip()
        let start = target.frame
        send(magnify(.began), to: overlay)
        for _ in 0..<3 { send(magnify(.changed, 0.1), to: overlay) }
        send(magnify(.ended), to: overlay)
        expect(target.frame.width == (start.width * 1.331).rounded(), "pinched open 1.331×: \(start.size) → \(target.frame.size)")
        expect(abs(target.frame.width / target.frame.height - 16.0 / 9) < 0.01, "kept 16:9: \(target.frame.size)")
        expect(remembered() == target.frame, "the size is kept for the next video")
        close(target, overlay)
    }

    // promise: #573
    /// A pinch as a trackpad can send it: two fingers touch down (a scroll that may begin, a magnify
    /// that may begin), the pinch, and only at the lift the scroll's cancel. 0.1.49 gave the window
    /// to a swipe at touch-down and the pinch never got it: the window kept its size. The old
    /// `cra://debug?pipPinch` called the pinch's code straight and never sent that scroll.
    @MainActor
    private static func aPinchAfterRestingFingersResizes() {
        let (target, overlay) = pip()
        let start = target.frame
        forget()
        send(scroll(.mayBegin), to: overlay)
        send(magnify(.mayBegin), to: overlay)
        send(magnify(.began), to: overlay)
        for _ in 0..<3 { send(magnify(.changed, 0.1), to: overlay) }
        expect(target.frame.width == (start.width * 1.331).rounded(), "follows the fingers while they pinch: \(start.size) → \(target.frame.size)")
        send(magnify(.ended), to: overlay)
        send(scroll(.cancelled), to: overlay)
        expect(target.frame.width == (start.width * 1.331).rounded(), "pinched open 1.331× after resting fingers: \(start.size) → \(target.frame.size)")
        expect(abs(target.frame.midX - start.midX) <= 1 && abs(target.frame.midY - start.midY) <= 1, "grew around its centre: \(start) → \(target.frame)")
        expect(remembered() == target.frame, "the pinched size is kept for the next video")
        // The debug hook's pinch, the same sequence: nothing was left holding the window.
        let open = target.frame
        TestGesture.pinch([-0.2], at: middle(of: overlay), in: overlay)
        expect(target.frame.width == (open.width * 0.8).rounded(), "cra://debug?pipPinch's pinch closes it: \(open.size) → \(target.frame.size)")
        close(target, overlay)
    }

    // promise: #573
    /// A pinch as the window server hands it to the app: the magnify events addressed to the
    /// overlay's window and sent through the app (`NSApp.sendEvent`), the fingers' scrolls to the
    /// view under them. In a probe the view's `magnify(with:)` never saw such events, the app's event
    /// monitors did; the overlay takes them there. This is the path `cra://debug?pipPinch` takes.
    @MainActor
    private static func aPinchTheAppIsHandedResizes() {
        let (target, overlay) = pip()
        let start = target.frame
        forget()
        TestGesture.pinch([0.1, 0.1, 0.1], at: middle(of: overlay), in: overlay)
        expect(target.frame.width == (start.width * 1.331).rounded(), "a pinch the app is handed opens it 1.331×: \(start.size) → \(target.frame.size)")
        expect(remembered() == target.frame, "and the size is kept")
        // A magnify addressed to another window is left to that window.
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        let opened = target.frame
        for phase in [Phase.began, .changed, .ended] {
            TestGesture.trackpadMagnify(phase, by: 0.5, at: .zero, to: other).map(NSApp.sendEvent)
        }
        expect(target.frame == opened, "another window's pinch leaves it: \(target.frame)")
        other.close()
        close(target, overlay)
    }

    /// Fingers that touch down and lift without pinching or moving leave the window where and as
    /// it was, and keep nothing.
    @MainActor
    private static func restingFingersThatDontPinchLeaveTheWindow() {
        let (target, overlay) = pip()
        let start = target.frame
        forget()
        send(scroll(.mayBegin), to: overlay)
        send(magnify(.mayBegin), to: overlay)
        send(magnify(.cancelled), to: overlay)
        send(scroll(.cancelled), to: overlay)
        expect(target.frame == start, "resting fingers leave the window: \(start) → \(target.frame)")
        expect(remembered() == nil, "and keep nothing")
        close(target, overlay)
    }

    // promise: #886
    /// Arc's playback keys in a selected Picture in Picture window: ← and → skip 15 s back and ahead, Space plays or
    /// pauses. With a modifier, or any other key, the key isn't the video's. A press with Cra in front only gives the
    /// overlay the keyboard: it doesn't start bringing Cra forward. The overlay never takes the keyboard on its own.
    @MainActor
    private static func playbackKeysGoToTheVideo() {
        let (target, overlay) = pip()
        var did: [String] = []
        PictureInPictureChrome.shared.actions = PictureInPictureActions(
            backToTab: { did.append("back") }, togglePlayback: { did.append("toggle") },
            skip: { did.append("skip \(Int($0))") }, close: { did.append("close") })
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: overlay.windowNumber,
                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        }
        expect(overlay.controls.handlePlaybackKey(key(123)), "← is the video's")
        expect(overlay.controls.handlePlaybackKey(key(124)), "→ is the video's")
        expect(overlay.controls.handlePlaybackKey(key(49)), "Space is the video's")
        expect(did == ["skip -15", "skip 15", "toggle"], "← skips back 15 s, → ahead 15 s, Space plays or pauses: \(did)")
        did = []
        expect(!overlay.controls.handlePlaybackKey(key(123, .command)), "⌘← isn't the video's")
        expect(!overlay.controls.handlePlaybackKey(key(49, .shift)), "⇧Space isn't the video's")
        expect(!overlay.controls.handlePlaybackKey(key(0)), "A isn't the video's")
        expect(did.isEmpty, "and none of them does anything to it: \(did)")
        expect(!overlay.canBecomeKey, "the overlay doesn't take the keyboard on its own: showing PiP leaves the page key")
        overlay.takePlaybackFocus()
        expect(overlay.canBecomeKey == overlay.isKeyWindow, "after a press it may stay key while it is, and no longer once it isn't")
        let chrome = PictureInPictureChrome.shared
        chrome.pressed(on: overlay, craActive: true)
        expect(!chrome.isInFrontForWindow, "a press with Cra in front doesn't start bringing Cra forward (#741)")
        chrome.actions = nil
        close(target, overlay)
    }

    // promise: #886
    /// macOS marks arrow keys with keypad and function flags even when no shortcut modifier is held.
    @MainActor
    private static func hardwareArrowsSeek() {
        let controls = PictureInPictureControlsView(frame: .zero)
        let chrome = PictureInPictureChrome.shared
        var skips: [Double] = []
        chrome.actions = PictureInPictureActions(backToTab: {}, togglePlayback: {}, skip: { skips.append($0) }, close: {})
        defer { chrome.actions = nil }
        for code: CGKeyCode in [123, 124] {
            guard let key = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return expect(false, "a hardware arrow event") }
            key.flags = [.maskNumericPad, .maskSecondaryFn]
            guard let event = NSEvent(cgEvent: key) else { return expect(false, "AppKit reads the hardware arrow") }
            expect(controls.handlePlaybackKey(event), "a hardware arrow controls the video")
        }
        expect(skips == [-15, 15], "hardware arrows seek by 15 seconds in either direction")
    }

    /// Two fingers move the window; let go with them still, it rests where they left it, as Arc's
    /// does. Flicked (the trackpad's momentum begins as they lift), it flies into the corner it was
    /// heading for. Before #886 every lift threw it into a corner. (The window only moves on the
    /// display link, which isn't run here: the flight's target is where the lift sends it.)
    // promise: #886
    @MainActor
    private static func aSwipeLetGoStaysAndAFlickGoesToACorner() {
        let (target, overlay) = pip()
        forget()
        guard let view = overlay.contentView as? PictureInPictureOverlayView else { return expect(false, "the overlay's view") }
        let start = target.frame
        // The fingers rest on the window's middle: events at that point on screen, where the window follows them
        // from (`PictureInPictureThrow`'s pointer, which keeps the window on screen), handed to its view. A point in
        // the window's own coordinates read as a screen position put the pointer near the Dock on a small screen,
        // and the swipe stopped there (CI, 30 Nov).
        let onScreen = overlay.convertPoint(toScreen: middle(of: overlay))
        func gesture(_ phase: Phase?, dx: Double = 0, dy: Double = 0, momentum: Int64 = 0) -> NSEvent? {
            TestGesture.trackpadScroll(phase, dx: dx, dy: dy, momentum: momentum, at: onScreen)
        }
        func hand(_ e: NSEvent?) {
            guard let e else { return expect(false, "AppKit reads the scroll") }
            view.scrollWheel(with: e)
        }
        // Synthesized scrolls aren't inverted from the device: the window goes against the deltas.
        func swipe() {
            guard let touch = gesture(.mayBegin), let at = touch.cgEvent?.location else { return expect(false, "AppKit reads the touch") }
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            expect(NSPoint(x: at.x, y: top - at.y) == onScreen, "the fingers rest on the middle of the PiP window: \(at)")
            hand(touch)
            hand(gesture(.began))
            for _ in 0..<5 { hand(gesture(.changed, dx: -30, dy: -20)) }
            hand(gesture(.ended))
        }
        swipe()
        expect(view.flightTarget == CGPoint(x: start.minX + 150, y: start.minY - 100),
               "let go, it rests where the fingers left it: \(start.origin) → \(String(describing: view.flightTarget))")
        swipe()
        // AppKit's sendEvent drops a made-up momentum scroll that no window-server gesture leads to;
        // a trackpad's reaches the view under the pointer, which is where it is handed here.
        guard let momentum = gesture(nil, dx: -30, dy: -20, momentum: 1) else { return expect(false, "AppKit reads the momentum") }
        expect(momentum.momentumPhase == .began, "the momentum begins: \(momentum.momentumPhase)")
        view.scrollWheel(with: momentum)
        let v = NSScreen.main?.visibleFrame ?? .zero
        expect(view.flightTarget == CGPoint(x: v.maxX - 10 - start.width, y: v.minY + 10),
               "flicked right and down, it flies into the bottom right corner: \(String(describing: view.flightTarget))")
        close(target, overlay)
    }

    // MARK: Helpers

    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// Chromium's window's stand-in, 448 × 252 in the middle of the main display's visible frame
    /// (pinches keep it inside), with the overlay as its child as the app lays it. AppKit hands a
    /// magnify only to a window that is ordered in, so both are, but fully transparent and
    /// click-through: nothing shows and the pointer goes past them.
    // promise: crash-pip-attach-exception
    /// AppKit can throw while it lays the overlay on Chromium's window, as a macOS 27.0 beta's remote view did and Cra
    /// quit. Caught, the attach is tried again a moment later, and the overlay goes on.
    @MainActor
    private static func anAttachThatThrowsIsTriedAgain() {
        let chrome = PictureInPictureChrome.shared
        let window = chromiumWindow()
        craAttachThrowsLeft = 2
        chrome.videoEntered()
        let overlay = window.childWindows?.first { $0 is PictureInPictureOverlay }
        expect(overlay != nil, "the overlay is on Chromium's window")
        expect(craAttachThrowsLeft == 1, "the first attach threw and Cra is still up: \(craAttachThrowsLeft) throws left")
        expect(chrome.isVideoWindow(window), "Cra keeps the window while it tries again")
        spin(until: 2) { craAttachThrowsLeft == 0 && chrome.readout().contains("overlay=1") }
        expect(craAttachThrowsLeft == 0, "tried again: both throws were used")
        expect(chrome.readout().contains("overlay=1"), "after two throws the overlay is on screen: \(chrome.readout())")
        expect(ChromiumPictureInPictureSeal.isSealed(window) && window.ignoresMouseEvents, "Chromium's window stays sealed under the overlay")
        chrome.videoLeft()
        window.close()
    }

    // promise: crash-pip-attach-exception
    /// If AppKit keeps throwing, Chromium gets its window back: without the overlay, a sealed window could be neither
    /// moved nor closed, so it takes the pointer and the key again, with Chrome's own controls.
    @MainActor
    private static func anAttachThatKeepsThrowingGivesChromiumItsWindowBack() {
        let chrome = PictureInPictureChrome.shared
        let window = chromiumWindow()
        craAttachThrowsLeft = 100
        chrome.videoEntered()
        expect(chrome.isVideoWindow(window), "Cra holds the window while it tries again")
        spin(until: 6) { !chrome.isVideoWindow(window) }
        expect(!chrome.isVideoWindow(window), "after eight throws Cra lets the window go")
        expect(window.childWindows?.contains { $0 is PictureInPictureOverlay } != true, "the overlay is off the window")
        expect(!ChromiumPictureInPictureSeal.isSealed(window), "unsealed")
        expect(!window.ignoresMouseEvents, "Chromium's window takes the pointer again")
        craAttachThrowsLeft = 0
        window.close()
    }

    /// A stand-in for Chromium's Picture in Picture window, as chromiumWindow() finds it. Its own class, so the seal's
    /// method swap stays on it.
    private final class ChromiumStandIn: NSWindow {}

    @MainActor
    private static func chromiumWindow() -> NSWindow {
        let v = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1728, height: 1084)
        let window = ChromiumStandIn(contentRect: NSRect(x: v.midX - 224, y: v.midY - 126, width: 448, height: 252),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Picture in Picture"
        window.level = .floating
        window.alphaValue = 0
        window.orderFrontRegardless()
        return window
    }

    @MainActor
    private static func spin(until seconds: TimeInterval, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    @MainActor
    private static func pip() -> (NSWindow, PictureInPictureOverlay) {
        let v = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1728, height: 1084)
        let frame = NSRect(x: (v.midX - 224).rounded(), y: (v.midY - 126).rounded(), width: 448, height: 252)
        let target = OffscreenWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        target.isReleasedWhenClosed = false
        target.level = .floating
        let overlay = PictureInPictureOverlay(over: target)
        for w in [target, overlay] as [NSWindow] {
            w.alphaValue = 0
            w.ignoresMouseEvents = true
        }
        target.orderFrontRegardless()
        target.addChildWindow(overlay, ordered: .above)
        overlay.orderFrontRegardless()
        expect(overlay.isVisible && overlay.alphaValue == 0 && target.alphaValue == 0, "ordered in, invisible")
        return (target, overlay)
    }

    @MainActor
    private static func close(_ target: NSWindow, _ overlay: NSWindow) {
        target.removeChildWindow(overlay)
        overlay.close()
        target.close()
    }

    /// The frame the overlay kept for the next video (`PictureInPictureChrome.remember`), in the
    /// test's data folder.
    private static func remembered() -> NSRect? {
        (NSDictionary(contentsOf: AppPaths.file("pip-placement.plist"))?["CraPictureInPictureFrame"] as? String).map(NSRectFromString)
    }

    /// `TestGesture.button`, which `cra://debug?pressRow` holds a sidebar row with: a press and its
    /// release, each queued for the window at the point, as the pointer's.
    @MainActor
    private static func aButtonEventIsQueuedForTheWindow() {
        // A plain window of its own: the stand-ins pip() orders in are made for the overlay's gestures. The point read
        // back isn't checked: with several displays this harness gets it in other coordinates (CI's one screen doesn't),
        // while the app's own windows route it right, as sidebar-drag-picked-tabs shows by pressing the right row.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let p = NSPoint(x: 100, y: 60)
        for (type, pressure) in [(NSEvent.EventType.leftMouseDown, Float(1)), (.leftMouseUp, 0)] {
            TestGesture.button(type, at: p, in: window)
            let e = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)
            expect(e?.type == type, "queued \(type.rawValue): got \(e.map { "\($0.type.rawValue)" } ?? "nothing")")
            expect(e?.windowNumber == window.windowNumber, "for the window: \(e?.windowNumber ?? -1) vs \(window.windowNumber)")
            expect(e?.pressure == pressure, "pressure \(pressure): \(e?.pressure ?? -1)")
            // The press is known as a test's, so #1015's rule never takes it for the click that brought Cra forward.
            expect(e.map(TestGesture.posted) == (type == .leftMouseDown), "posted here: \(e.map(TestGesture.posted) ?? false)")
        }
    }

    @MainActor
    private static func clicksAndKeysCanFollowTheFrontWindow() {
        let frame = NSRect(x: 0, y: 0, width: 200, height: 120)
        let browser = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let settings = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        for window in [browser, settings] {
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        defer { settings.close(); browser.close() }

        for followFront in [false, true] {
            if followFront { setenv("CRA_TEST_INPUT_WINDOW", "front", 1) } else { unsetenv("CRA_TEST_INPUT_WINDOW") }
            let expected = followFront ? settings : browser
            TestGesture.click(at: NSPoint(x: 20, y: 30), in: browser)
            TestGesture.key("f", keyCode: 3, modifiers: .command, in: browser)
            for mask: NSEvent.EventTypeMask in [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp] {
                let event = NSApp.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)
                expect(event?.windowNumber == expected.windowNumber, "scripted input goes to the requested window")
            }
        }
        unsetenv("CRA_TEST_INPUT_WINDOW")
    }

    private static func forget() {
        try? FileManager.default.removeItem(at: AppPaths.file("pip-placement.plist"))
    }

    @MainActor
    private static func middle(of overlay: NSWindow) -> NSPoint {
        NSPoint(x: overlay.frame.width / 2, y: overlay.frame.height / 2)
    }

    @MainActor private static var at = NSPoint.zero
    @MainActor private static func magnify(_ phase: Phase, _ m: Double = 0) -> NSEvent? { TestGesture.trackpadMagnify(phase, by: m, at: at) }
    @MainActor private static func scroll(_ phase: Phase) -> NSEvent? { TestGesture.trackpadScroll(phase, at: at) }

    /// The event through the overlay window's `sendEvent`, at the overlay's middle.
    @MainActor
    private static func send(_ make: @autoclosure () -> NSEvent?, to overlay: NSWindow) {
        at = middle(of: overlay)
        guard let e = make() else { return expect(false, "AppKit reads the event") }
        expect(e.type == .magnify || e.type == .scrollWheel, "a trackpad event to AppKit: type \(e.type.rawValue)")
        let hit = overlay.contentView?.superview?.hitTest(e.locationInWindow)
        expect(hit.map { $0.isDescendant(of: overlay.contentView!) } == true, "the event lands on the overlay: \(e.locationInWindow)")
        overlay.sendEvent(e)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        guard condition else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}
