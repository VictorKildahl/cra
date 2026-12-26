import AppKit
import CraEngine

/// What the hover controls do; set by BrowserManager for the tab whose video is out.
struct PictureInPictureActions {
    var backToTab: () -> Void
    var togglePlayback: () -> Void
    var skip: (Double) -> Void = { _ in }
    /// Go to this many seconds from the video's start (the scrubber).
    var seek: (Double) -> Void = { _ in }
    var close: () -> Void
    /// Arc's Minimize: out of Picture in Picture with the video playing on in its tab, which
    /// stays where it is; the sidebar player then has it (#434).
    var minimize: () -> Void = {}
    /// The page's subtitle lines, once they differ from the ones given (nil: no answer).
    var captions: (String, @escaping (String?) -> Void) -> Void = { _, _ in }
}

/// Arc's Picture in Picture window, reproduced over Chromium's.
///
/// Chromium renders the popped-out video in its own floating NSWindow and
/// draws Chrome's hover controls (title bar, ±10 s, scrubber…) inside it.
/// Cra keeps Chromium's window for the pixels and reshapes it the way Arc's
/// looks: a shadowed 16:9 window with 6 pt continuous corners, first shown in
/// the top-right corner, remembered where the user leaves it (measured on Arc
/// 1.168, see docs/arc-reverse-engineering.md). A transparent child window
/// over it keeps the pointer away from Chrome's controls and draws Arc's
/// instead on hover: back-to-tab, the page's address and close at the top,
/// play/pause with ±15 s skips in the middle (Arc's tooltips: "closes the pip window",
/// "returns to the original tab", "Skip back/ahead 15 seconds"). The overlay
/// also owns dragging and aspect-locked edge resizing.
@MainActor
final class PictureInPictureChrome {
    static let shared = PictureInPictureChrome()

    var actions: PictureInPictureActions?
    var isPlaying = false {
        didSet { for o in overlays.values { o.controls.isPlaying = isPlaying } }
    }
    /// Where the video is and how long it is, in seconds, for the scrubber (0 long: no scrubber).
    var time: (position: Double, duration: Double) = (0, 0) {
        didSet { for o in overlays.values { o.controls.setTime(position: time.position, duration: time.duration) } }
    }
    /// The subtitles the video's page shows (PictureInPictureCaptions), drawn over the window.
    var captions = "" {
        didSet { for o in overlays.values { o.captions.text = captions } }
    }
    /// The page's host, centred in the top bar (Arc's; Chrome's own strip stays hidden, #246).
    var address = "" {
        didSet { for o in overlays.values { o.controls.address = address } }
    }

    static let cornerRadius = PictureInPictureLayout.cornerRadius
    static let edgeMargin = PictureInPictureLayout.edgeMargin
    private static let frameKey = "CraPictureInPictureFrame"
    /// The display the frame was left on and that display's frame then (#316).
    private static let displayKey = "CraPictureInPictureDisplay"
    private static let displayFrameKey = "CraPictureInPictureDisplayFrame"

    /// The pinch helper runs while there is one. Not from videoEntered to videoLeft: a closed tab's video never says it
    /// left (BrowserManager.unload has let go of the page by then), and only its window's end is heard (#2400).
    private var overlays: [ObjectIdentifier: PictureInPictureOverlay] = [:] {
        didSet { if overlays.isEmpty { PictureInPicturePinchHelper.shared.stop() } else { PictureInPicturePinchHelper.shared.start() } }
    }

    // MARK: In front for the window (#741)

    /// An explicit press can bring Cra forward for PiP playback keys (PictureInPictureFront),
    /// leaving its browser windows where they were. A pinch never changes app focus.
    private var front = PictureInPictureFront()
    /// A click or a key in another of Cra's windows while it is in front for the window: the user is using Cra.
    private var frontUseMonitor: Any?

    /// Cra is in front for the window only: a browser window that took the keyboard meanwhile (AppKit gives it back as
    /// Cra comes forward) isn't in use, and an automatic Picture in Picture's video stays out.
    var isInFrontForWindow: Bool { front.inFrontForWindow }

    /// The window accessibility clients get as Cra's focused window instead of AppKit's, if any: Chromium's Picture in
    /// Picture window while Cra comes forward for it (PictureInPictureFront.reportsWindowAsFocused). It answers
    /// AXSystemFloatingWindow (PictureInPictureAccessibility), which AeroSpace leaves alone.
    var focusedWindowForAccessibility: NSWindow? {
        guard front.reportsWindowAsFocused else { return nil }
        return overlays.values.lazy.compactMap(\.parent).first
    }

    /// The other windows' part as Cra comes forward for the window, set by AppDelegate (scripts/test-pip-overlay.sh
    /// has none): called just before the activation, it returns what to call as the activation lands, `last` on the
    /// final call.
    var windowsComingForward: (() -> (_ last: Bool) -> Void)?

    /// Cra's windows may take the keyboard again, set by AppDelegate too: the user goes into Cra (Back to Tab, a click in
    /// another of its windows) while it still comes forward for the window, or Cra went behind.
    var windowsTakeKeysAgain: (() -> Void)?

    /// Another Space has come on screen, with a video out: the browser windows look whether they are back (#2394).
    var spaceChanged: (() -> Void)?

    /// Whether activating for this click risks taking the user off the current desktop (#1275).
    var desktopActivationBlocked: ((_ leftButton: Bool) -> Bool)?

    /// Cra came forward another way than a press on the window (⌘⇥, the Dock), with a video out and a browser window on
    /// another Space: whether that window comes forward too (PictureInPictureFront, #1280).
    func raisesBrowserWindowComingForward(videoOut: Bool, pointerDown: Bool, craWindowOnScreen: Bool, browserWindowElsewhere: Bool) -> Bool {
        front.raisesBrowserWindowComingForward(videoOut: videoOut, pointerDown: pointerDown, craWindowOnScreen: craWindowOnScreen,
                                               browserWindowElsewhere: browserWindowElsewhere)
    }

    /// A press on `overlay` (its video or its controls), before the press does what it does. With Cra in front the
    /// press only gives the overlay the keyboard, for the playback keys (#886).
    func pressed(on overlay: PictureInPictureOverlay, craActive: Bool? = nil, leftButton: Bool = true) {
        let blocked = desktopActivationBlocked?(leftButton) ?? false
        switch front.pressed(craActive: craActive ?? NSApp.isActive, browserWindowElsewhere: blocked) {
        case .none:
            overlay.takePlaybackFocus()
            return
        case .stayBehind:
            CraLog.note("pip: a press on the window leaves Cra behind: a browser window is on another Space (#1275)")
            // Give the non-activating panel a gesture responder after an explicit click.
            // Unlike bringing Cra forward, this does not ask macOS to bring the browser
            // window from its other desktop. Nothing happens on hover or on a right-click.
            if leftButton {
                overlay.takePlaybackFocus()
                CraLog.note("pip: desktop PiP panel key=\(overlay.isKeyWindow) root=\(overlay.firstResponder === overlay.contentView)")
            }
            return
        case .comeForward:
            break
        }
        CraLog.note("pip: a press on the window brings Cra forward (#741)")
        // The overlay is made key only after the activation: a panel made key before made AppKit count Cra as active
        // while the window server didn't, and the activation did nothing.
        let landed = windowsComingForward?()
        guard !HitchMonitor.background else {
            landed?(true)
            return front.craLeft()
        }
        NSApp.activate(ignoringOtherApps: true)
        for delay in [0.15, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak overlay] in
                if let overlay, NSApp.isActive, PictureInPictureChrome.shared.isInFrontForWindow, !overlay.isKeyWindow { overlay.takePlaybackFocus() }
                if delay == 0.4 { PictureInPictureChrome.shared.front.landed() }
                landed?(delay == 0.4)
            }
        }
        if frontUseMonitor == nil {
            frontUseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
                MainActor.assumeIsolated {
                    let chrome = PictureInPictureChrome.shared
                    if event.window.map(chrome.isVideoWindow) != true {
                        chrome.endFront { $0.craUsed() }
                    }
                }
                return event
            }
        }
    }

    /// The pinch helper took the keyboard from `overlay` for a pinch and gave the front back: the playback keys are the
    /// video's again (#886), with Cra still behind (#2400).
    func takeKeysBack(_ overlay: PictureInPictureOverlay) {
        guard !PictureInPicturePinchHelper.craInFront else { return }
        overlay.takePlaybackFocus()
    }

    /// Back to the video's tab (a double click, or the Back to Tab button): the user is going into Cra, so the window
    /// stops being the focused one before the tab's window takes the keys, and a window manager follows them there.
    func backToTab() {
        endFront { $0.craUsed() }
        actions?.backToTab()
    }

    /// Cra is no longer in front for the window only: the user is using it, or it went behind.
    private func endFront(_ change: (inout PictureInPictureFront) -> Void) {
        guard front.inFrontForWindow else { return }
        change(&front)
        // Now, not once the activation has landed: Back to Tab came sooner, and Cra was in front with no key window (#2585).
        windowsTakeKeysAgain?()
        frontUseMonitor.map(NSEvent.removeMonitor)
        frontUseMonitor = nil
    }


    /// Whether a window dragged past the left or right edge tucks away there (`AppSettings.pictureInPictureTucksAway`).
    var tucksAway: () -> Bool = { false }

    private var observers: [ObjectIdentifier: [NSObjectProtocol]] = [:]
    private var appObservers: [NSObjectProtocol] = []

    private init() {}

    /// A video entered Picture in Picture; Chromium's window exists or is about to.
    func videoEntered() {
        captions = ""
        captionsWatch &+= 1
        adopt(attempt: 0)
        watchCaptions(after: "", watch: captionsWatch)
    }

    /// The video left; Chromium closes its window, the overlay follows it. The subtitles' question ends by itself, as
    /// `actions.captions` asks only a page whose video is out: another tab's video may be in already.
    func videoLeft() { prune() }

    private var captionsWatch: UInt = 0

    /// One question at a time, answered when the page's lines change, until another video or none is out.
    private func watchCaptions(after last: String, watch: UInt) {
        guard watch == captionsWatch else { return }
        actions?.captions(last) { [weak self] said in
            guard let self, watch == self.captionsWatch else { return }
            guard let said else {
                // No answer: the page is between documents.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.watchCaptions(after: last, watch: watch) }
                return
            }
            self.captions = PictureInPictureCaptions.line(from: said)
            self.watchCaptions(after: said, watch: watch)
        }
    }

    private func adopt(attempt: Int) {
        guard let window = chromiumWindow() else {
            if attempt < 40 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.adopt(attempt: attempt + 1) }
            }
            return
        }
        style(window)
        let overlay = PictureInPictureOverlay(over: window)
        overlays[ObjectIdentifier(window)] = overlay
        overlay.controls.isPlaying = isPlaying
        overlay.controls.address = address
        overlay.controls.setTime(position: time.position, duration: time.duration)
        overlay.captions.text = captions
        attach(overlay, to: window, failures: 0)
        let center = NotificationCenter.default
        let id = ObjectIdentifier(window)
        observers[id].map { $0.forEach(center.removeObserver) }   // Chromium shows the same window again for the next video
        observers[id] = [
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.prune() }
            },
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak overlay, weak window] _ in
                Task { @MainActor in
                    guard let overlay, let window else { return }
                    PictureInPictureChrome.cropVideoSurface(in: window)
                    if overlay.frame != window.frame { overlay.setFrame(window.frame, display: false) }
                    let view = overlay.contentView as? PictureInPictureOverlayView
                    if view?.undoChromiumCap() == true { return }
                    PictureInPictureChrome.keepFromKey(window)
                    if let view, view.tuck != nil { return view.sizeChanged() }
                    if view?.hasPinchMotion != true { PictureInPictureChrome.shared.remember(window.frame) }
                }
            },
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak window] _ in
                Task { @MainActor in if let window { PictureInPictureChrome.shared.tookKey(window) } }
            },
        ]
        watchApp()
    }

    /// The overlay goes on as the window's child. AppKit can throw while it orders the two in, as a macOS 27.0 beta's
    /// remote view did and Cra quit (crash-pip-attach-exception): caught, it's tried again, and if AppKit keeps
    /// throwing (PictureInPictureAttach) Chromium gets its window back with its own controls.
    private func attach(_ overlay: PictureInPictureOverlay, to window: NSWindow, failures: Int) {
        // Closed, or Chromium showed the window again for another video, while this waited.
        guard overlays[ObjectIdentifier(window)] === overlay, failures == 0 || window.isVisible else { return }
        armAttachThrow(overlay)
        guard let thrown = craAttachChildWindow(window, overlay, ordered: .above) else {
            // The size style() gave the window is Cra's, for when Chromium cuts it down later.
            (overlay.contentView as? PictureInPictureOverlayView)?.undoChromiumCap()
            return
        }
        let failures = failures + 1
        switch PictureInPictureAttach.afterFailure(failures) {
        case .retry(let after):
            CraLog.note("pip: AppKit threw laying the overlay on (\(failures)): \(thrown)")
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self, weak overlay, weak window] in
                guard let self, let overlay, let window else { return }
                self.attach(overlay, to: window, failures: failures)
            }
        case .giveBack:
            CraLog.note("pip: AppKit threw laying the overlay on \(failures) times; Chromium's window keeps its own controls: \(thrown)")
            giveBack(window, from: overlay)
        }
    }

    /// Chromium's window as it was before Cra's overlay: it takes the pointer and the key, so its own controls work.
    private func giveBack(_ window: NSWindow, from overlay: PictureInPictureOverlay) {
        let id = ObjectIdentifier(window)
        window.removeChildWindow(overlay)
        overlay.orderOut(nil)
        overlays[id] = nil
        observers.removeValue(forKey: id)?.forEach(NotificationCenter.default.removeObserver)
        ChromiumPictureInPictureSeal.unseal(window)
        if let layer = window.contentView?.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = CATransform3DIdentity
            CATransaction.commit()
        }
        window.ignoresMouseEvents = false
        if window.responds(to: NSSelectorFromString("setPreventKeyWindow:")) {
            window.setValue(false, forKey: "preventKeyWindow")
        }
        window.collectionBehavior = window.collectionBehavior.subtracting(.ignoresCycle).union(.participatesInCycle)
    }

    /// Only the overlay takes the pointer, and Chromium's window is never key: a key PiP window
    /// shows Chrome's own controls (title, ±10 s, scrubber) on every mouse move, under Arc's (#262).
    /// Chromium's window keeps a 4 pt resize band outside its frame that the overlay doesn't cover;
    /// a drag there resized it natively and made it key. `preventKeyWindow` is Chromium's own
    /// switch (NativeWidgetMacNSWindow), and Chromium writes it too: a window it orders in on
    /// another Space gets NO back once the Space changes (`orderFrontKeepWindowKeyState`). So this
    /// runs again whenever that can have happened, not once.
    static func keepFromKey(_ window: NSWindow) {
        window.ignoresMouseEvents = true
        if window.responds(to: NSSelectorFromString("setPreventKeyWindow:")) {
            window.setValue(true, forKey: "preventKeyWindow")
        }
        // A window that never takes the keyboard has no place in ⌘`'s cycle: on macOS 27 ⌘` from the browser window
        // picked it, it refused the keys and Settings never came forward (#1051).
        // Chromium's own `.participatesInCycle` goes too: with both, macOS still picks the window, and ⌘` stuck on one
        // browser window with a video playing over it (#2530).
        let behavior = window.collectionBehavior.subtracting(.participatesInCycle).union(.ignoresCycle)
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
        // Chromium's view tracks the pointer over a floating window whatever is in front of it
        // (an always-active tracking area, crbug.com/1214013), and `ignoresMouseEvents` doesn't
        // take the area away. Its mouse-entered and -moved events fade Chrome's own controls in,
        // and on hover they showed behind Arc's (#535, macOS 27.3; on macOS 26 AppKit passes the
        // window the events but not that area). Without the area that view can't hear the
        // pointer at all. Chromium only adds it again when the window's level changes or its view
        // moves to another window; in between, the seal (#460) drops what still reaches the window.
        for area in hoverTracking(window) { area.view.removeTrackingArea(area.area) }
    }

    /// Chromium's tracking areas in its PiP window that hear the pointer come, move and go.
    private static func hoverTracking(_ window: NSWindow) -> [(view: NSView, area: NSTrackingArea)] {
        guard let content = window.contentView else { return [] }
        var found: [(view: NSView, area: NSTrackingArea)] = []
        var views = [content]
        while let view = views.popLast() {
            views += view.subviews
            found += view.trackingAreas.filter { PictureInPictureLayout.hearsPointer(trackingOptions: $0.options.rawValue) }.map { (view, $0) }
        }
        return found
    }

    /// Whether Chromium's view has the pointer over it by its own account (BaseView's `_mouseInside`,
    /// which its mouse-entered and -moved handlers set): 1 or 0, -1 when Chromium has no such field.
    private static func chromiumHearsPointer(_ window: NSWindow) -> Int {
        guard let view = window.contentView else { return -1 }
        var cls: AnyClass? = type(of: view)
        while let c = cls {
            if let ivar = class_getInstanceVariable(c, "_mouseInside") {
                return Unmanaged.passUnretained(view).toOpaque().load(fromByteOffset: ivar_getOffset(ivar), as: UInt8.self) == 0 ? 0 : 1
            }
            cls = class_getSuperclass(c)
        }
        return -1
    }

    private static func preventsKey(_ window: NSWindow) -> Bool {
        window.responds(to: NSSelectorFromString("preventKeyWindow")) && (window.value(forKey: "preventKeyWindow") as? Bool) == true
    }

    /// The moments Chromium's window can have been given the key back: Cra coming forward (AppKit
    /// picks a key window then) and a Space change (Chromium clears `preventKeyWindow` in its own
    /// observer of it, queued on the main queue like this one, so this goes after it).
    private func watchApp() {
        guard appObservers.isEmpty else { return }
        let reassert: @Sendable (Notification) -> Void = { _ in
            Task { @MainActor in PictureInPictureChrome.shared.reassert() }
        }
        let center = NotificationCenter.default
        appObservers = [
            center.addObserver(forName: NSApplication.willBecomeActiveNotification, object: nil, queue: .main, using: reassert),
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: reassert),
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in PictureInPictureChrome.shared.endFront { $0.craLeft() } }
            },
            // On a Space change AppKit can leave the end of a gesture on the old desktop.
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    let chrome = PictureInPictureChrome.shared
                    chrome.spaceChanged?()
                    chrome.reassert()
                    for overlay in chrome.overlays.values {
                        (overlay.contentView as? PictureInPictureOverlayView)?.spaceChanged()
                    }
                }
            },
            // A display was unplugged, added or resized: the window goes back onto one display.
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in PictureInPictureChrome.shared.settle() }
            },
        ]
    }

    /// A browser window closes while a video's window is up: the next one takes the keys (KeysAfterClose), once the
    /// closed one has given them up.
    func handKeysOn(from closing: NSWindow) {
        guard windowUp else { return }
        DispatchQueue.main.async { [weak closing] in
            let windows = NSApp.orderedWindows
            let next = KeysAfterClose.next(windows.map { w in
                KeysAfterClose.Window(isVideo: self.isVideoWindow(w), isClosing: w === closing, onScreenHere: w.isVisible && w.isOnActiveSpace,
                                      takesKeys: w.canBecomeKey, isPanel: w.parent != nil || !w.canBecomeMain)
            }, appActive: NSApp.isActive, someWindowHasKeys: NSApp.keyWindow != nil)
            if let next { windows[next].makeKeyAndOrderFront(nil) }
        }
    }

    /// Every window rests on one display again, inside its limits (`PictureInPictureLayout.rest`).
    private func settle() {
        for o in overlays.values { (o.contentView as? PictureInPictureOverlayView)?.dropped() }
    }

    private func reassert() {
        for overlay in overlays.values {
            guard let window = overlay.parent else { continue }
            Self.keepFromKey(window)
            Self.cropVideoSurface(in: window)
        }
    }

    /// Chromium's window became key anyway: its controls are fading in. Say how, so a report can
    /// tell, and give the key to a Cra window (or to the app before Cra) so they go again.
    private func tookKey(_ window: NSWindow) {
        let prevented = Self.preventsKey(window)
        Self.keepFromKey(window)
        let other = NSApp.orderedWindows.first { $0 !== window && !($0 is PictureInPictureOverlay) && $0.isVisible && $0.canBecomeKey }
        CraLog.note("pip: Chromium's window became key (preventKeyWindow \(prevented ? 1 : 0), Cra \(NSApp.isActive ? "active" : "inactive")); key to \(other.map { NSStringFromClass(type(of: $0)) } ?? "the app before Cra")")
        if let other { other.makeKey() } else if NSApp.isActive { NSApp.deactivate() }
    }

    /// Whether `window` is the video's Picture in Picture window that Cra dresses as Arc's (not a
    /// Document Picture in Picture one, #702).
    func isVideoWindow(_ window: NSWindow) -> Bool {
        overlays[ObjectIdentifier(window)] != nil || window is PictureInPictureOverlay
    }

    /// Whether a press gave the video's window the keyboard, and it still has it (#2394).
    var hasKeys: Bool { overlays.values.contains(where: \.isKeyWindow) }

    /// Whether a video's Picture in Picture window is on screen (#2210).
    var windowUp: Bool { overlays.values.contains { $0.parent?.isVisible == true } || chromiumWindow() != nil }

    /// `cra://debug?pip=<label>`: Chromium's PiP window as Cra keeps it, and the centre controls'
    /// size for its width (#262).
    func readout() -> String {
        let shown = overlays.values.compactMap { o in o.parent.map { (o, $0) } }
        guard !shown.isEmpty else { return "windows=0" }
        return "windows=\(shown.count) " + shown.map { o, w in
            "key=\(w.isKeyWindow ? 1 : 0) appKey=\(NSApp.keyWindow === w ? 1 : 0) mouse=\(w.ignoresMouseEvents ? 0 : 1) preventKey=\(Self.preventsKey(w) ? 1 : 0) chrome=\(Self.chromeButtonsShown(in: w)) hover=\(Self.hoverTracking(w).count) heard=\(Self.chromiumHearsPointer(w)) width=\(Int(w.frame.width)) share=\(Self.share(of: w)) \(o.controls.readout) frame=\(Int(w.frame.minX)),\(Int(w.frame.minY)),\(Int(w.frame.width)),\(Int(w.frame.height)) onScreen=\(PictureInPictureLayout.landing(afterDropping: w.frame, displays: NSScreen.screens.map(Self.display)) == nil ? 1 : 0) tucked=\((o.contentView as? PictureInPictureOverlayView)?.tuck?.side.rawValue ?? "-") overlay=\(o.isVisible ? 1 : 0) videoCrop=\((w.contentView?.layer?.sublayerTransform.m11 ?? 1) > 1 ? 1 : 0) cycle=\(w.collectionBehavior.intersection([.ignoresCycle, .participatesInCycle]) == .ignoresCycle ? 0 : 1)"
        }.joined(separator: " | ")
    }

    /// How many of Chrome's own PiP buttons (Back to Tab, ±10 s, play/pause, close…) show in its
    /// window: Chromium's accessibility tree leaves out the controls while they are hidden (#460).
    static func chromeButtonsShown(in window: NSWindow) -> Int {
        func count(_ element: Any, depth: Int) -> Int {
            guard depth < 40, let node = element as? NSAccessibilityProtocol else { return 0 }
            var n = node.accessibilityRole() == .button && !node.isAccessibilityHidden() ? 1 : 0
            for child in node.accessibilityChildren() ?? [] { n += count(child, depth: depth + 1) }
            return n
        }
        return window.contentView.map { count($0, depth: 0) } ?? 0
    }

    /// `cra://debug?pipPoke=key|focus`: Chromium's window handed what makes Chrome show its own
    /// controls (VideoOverlayWindowViews: a key, or the window becoming key), the way a stray event
    /// would reach it (#460).
    func debugPoke(_ what: String) {
        for o in overlays.values {
            guard let w = o.parent else { continue }
            if what == "focus" {
                w.setValue(false, forKey: "preventKeyWindow")
                w.makeKey()
            } else if let e = NSEvent.keyEvent(with: .keyDown, location: NSPoint(x: w.frame.width / 2, y: w.frame.height / 2), modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                               characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0) {
                w.sendEvent(e)
            }
        }
    }

    /// `cra://debug?pipDrop=left|right|top|bottom`: the window moved half past that edge of the
    /// outermost display on that side and let go there, as a mouse drag does (#332). The outermost,
    /// so the window is past the edge of the screen whatever displays the Mac has; past an edge
    /// another display sits behind, it would be across two displays instead.
    func debugDrop(_ edge: String) {
        let screens = NSScreen.screens.map(\.frame)
        for o in overlays.values {
            guard let w = o.parent, let view = o.contentView as? PictureInPictureOverlayView else { continue }
            let outer: NSRect? = switch edge {
            case "left": screens.min { $0.minX < $1.minX }
            case "top": screens.max { $0.maxY < $1.maxY }
            case "bottom": screens.min { $0.minY < $1.minY }
            default: screens.max { $0.maxX < $1.maxX }
            }
            guard let screen = outer else { continue }
            // Inside that display along the edge, half past it across.
            var origin = NSPoint(x: min(max(w.frame.minX, screen.minX), screen.maxX - w.frame.width),
                                 y: min(max(w.frame.minY, screen.minY), screen.maxY - w.frame.height))
            switch edge {
            case "left": origin.x = screen.minX - w.frame.width / 2
            case "top": origin.y = screen.maxY - w.frame.height / 2
            case "bottom": origin.y = screen.minY - w.frame.height / 2
            default: origin.x = screen.maxX - w.frame.width / 2
            }
            let start = w.frame
            w.setFrameOrigin(origin)
            view.dropped(from: start)
        }
    }

    /// `cra://debug?pipSize=<share>`: the window resized to that share of its display's visible
    /// width (inside the limits and the visible frame), as a finished resize leaves it.
    func debugSize(_ share: CGFloat) {
        guard share.isFinite, share > 0 else { return }
        for o in overlays.values {
            guard let w = o.parent, let view = o.contentView as? PictureInPictureOverlayView else { continue }
            let visible = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
            view.resized(toWidth: (visible.width * share).rounded())
        }
    }

    /// Place the isolated scenario's video in a known corner before pinching.
    func debugPinchCorner(_ corner: PictureInPictureThrow.Corner) {
        guard ProcessInfo.processInfo.environment["CRA_PIP_TRACE_EDGE"] == "1" else { return }
        for overlay in overlays.values {
            guard let window = overlay.parent, let screen = window.screen ?? NSScreen.main else { continue }
            let frame = PictureInPictureLayout.frame(in: corner, size: window.frame.size, on: Self.display(screen))
            window.setFrame(frame, display: true)
            CraLog.note("pip test corner: \(corner.rawValue)")
        }
    }

    /// `cra://debug?pipPinch=<m>[,<m>…]`: a trackpad pinch on the window's middle, one magnify
    /// event per value (0.1 is 10 % apart), routed by AppKit with the trackpad's touch-down and
    /// lift around it (`TestGesture.pinch`, #534). Until 0.1.50 this called the pinch's code
    /// straight, so it passed while a real pinch did nothing (#573).
    func debugPinch(_ steps: [CGFloat]) {
        for o in overlays.values {
            TestGesture.pinch(steps, at: NSPoint(x: o.frame.width / 2, y: o.frame.height / 2), in: o)
        }
    }

    /// The window's width as a share of its display's visible width, two decimals.
    private static func share(of w: NSWindow) -> String {
        guard let visible = (w.screen ?? NSScreen.main)?.visibleFrame, visible.width > 0 else { return "-" }
        return String(format: "%.2f", w.frame.width / visible.width)
    }

    /// `cra://debug?pipButton=back|minimize|close`: that hover button clicked.
    func debugPress(_ name: String) {
        for o in overlays.values { o.controls.debugPress(name) }
    }

    /// `cra://debug?pipPointer=readd|enter|move`: what Chromium's own code and the window server can
    /// do to its window (#535). `readd`: Chromium's view puts its tracking area back, as it does on a
    /// level change; `enter`/`move`: the pointer comes onto the window's middle, as AppKit hands
    /// those events to every window under it, to the view's tracking areas when it has any.
    func debugPointer(_ what: String) {
        for o in overlays.values {
            guard let w = o.parent, let view = w.contentView else { continue }
            if what == "readd" {
                let update = NSSelectorFromString("updateCursorTrackingArea")
                if view.responds(to: update) { view.perform(update) }
                continue
            }
            let at = NSPoint(x: w.frame.width / 2, y: w.frame.height / 2)
            let areas = Self.hoverTracking(w).map(\.area)
            for area in areas.isEmpty ? [nil] : areas.map(Optional.some) {
                let number = area.map { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
                let event = what == "move"
                    ? NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
                    : NSEvent.enterExitEvent(with: .mouseEntered, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: number,
                                             userData: area.map { Unmanaged.passUnretained($0).toOpaque() })
                if let event { NSApp.postEvent(event, atStart: false) }
            }
        }
    }

    /// `cra://debug?pipCaptions=1`: the subtitle lines on the window.
    func captionsReadout() -> String {
        overlays.values.first?.captions.readout ?? "no window"
    }

    /// `cra://debug?pipShow=1`: the hover controls shown as the pointer shows them, and kept up.
    func debugShow() {
        for o in overlays.values { o.controls.debugShow() }
    }

    /// `cra://debug?pipSeek=<0…1>`: the scrubber pressed that far along and let go.
    func debugSeek(_ fraction: Double) {
        for o in overlays.values { o.controls.debugScrub(CGFloat(fraction)) }
    }

    /// `cra://debug?pipPoint=1`: where scenario.sh's `click pip` presses, in the window's lower left quarter (clear of
    /// the buttons), top-left screen points.
    func debugPoint() -> String {
        guard let o = overlays.values.first, let top = NSScreen.screens.first?.frame.maxY else { return "none" }
        return "\(Int(o.frame.minX + o.frame.width / 4)) \(Int(top - o.frame.minY - o.frame.height / 4))"
    }

    /// `cra://debug?pipClick=<n>`: the overlay pressed and let go in its lower left quarter (clear
    /// of the buttons) as the last click of `n` quick ones, the way AppKit sends a double click. With `&behind=1` the press
    /// is taken as one with Cra behind another app: a test copy on a Mac in use can count itself active for AppKit
    /// while another app is in front (#1411).
    func debugClick(_ count: Int, behind: Bool = false) {
        for o in overlays.values {
            guard let view = o.contentView as? PictureInPictureOverlayView else { continue }
            let at = NSPoint(x: o.frame.width / 4, y: o.frame.height / 4)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: o.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { continue }
                // As a real click does on its way through the overlay (`PictureInPictureOverlay.sendEvent`, #741).
                if type == .leftMouseDown { pressed(on: o, craActive: behind ? false : nil); view.mouseDown(with: e) } else { view.mouseUp(with: e) }
            }
        }
    }

    /// `cra://debug?pipTouch=<fingers>`: that many fingers on the window, as the trackpad's touches reach it (#2400).
    func debugTouch(_ fingers: Int) {
        for o in overlays.values { (o.contentView as? PictureInPictureOverlayView)?.touched(fingers: fingers) }
    }

    /// `cra://debug?pipKeys=<label>`: whether the window has the keyboard, and the pinch helper runs (#2400).
    func keysReadout() -> String {
        "window=\(overlays.values.contains { $0.isKeyWindow } ? 1 : 0) cra=\(PictureInPicturePinchHelper.craInFront ? 1 : 0) helper=\(PictureInPicturePinchHelper.shared.isRunning ? 1 : 0)"
    }

    /// `cra://debug?pipKey=space|force`: Chromium's window asked to become key the ways Chromium's
    /// own code can leave it open to that. `space`: `preventKeyWindow` back to NO by a Space change,
    /// as NativeWidgetMacNSWindow does after `orderFrontKeepWindowKeyState`; `force`: cleared and
    /// made key at once, standing in for a path not known yet.
    /// `cra://debug?pipAttachThrows=<n>`: the next `n` overlays throw while AppKit orders them on screen, as a
    /// macOS 27.0 beta's remote view did (crash-pip-attach-exception): from an observer of the notification AppKit
    /// posts inside `addChildWindow(_:ordered:)` before the window shows.
    private var attachThrows = 0
    func debugAttachThrows(_ count: Int) { attachThrows = max(count, 0) }

    private var attachThrowObserver: NSObjectProtocol?

    private func armAttachThrow(_ overlay: NSWindow) {
        disarmAttachThrow()
        guard attachThrows > 0 else { return }
        attachThrows -= 1
        // Posted on the main thread, inside the attach.
        attachThrowObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("_NSWindowWillBecomeVisible"),
                                                                     object: overlay, queue: nil) { _ in
            MainActor.assumeIsolated { PictureInPictureChrome.shared.disarmAttachThrow() }
            NSException(name: .internalInconsistencyException, reason: "pipAttachThrows: a view threw as its window showed",
                        userInfo: nil).raise()
        }
    }

    private func disarmAttachThrow() {
        attachThrowObserver.map(NotificationCenter.default.removeObserver)
        attachThrowObserver = nil
    }

    func debugTakeKey(_ how: String) {
        for o in overlays.values {
            guard let w = o.parent else { continue }
            w.setValue(false, forKey: "preventKeyWindow")
            if how == "space" {
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    w.makeKeyAndOrderFront(nil)
                }
            } else {
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Chromium's PiP widget: a floating NativeWidgetMac window titled
    /// "Picture in Picture", not one of ours.
    private func chromiumWindow() -> NSWindow? {
        NSApp.windows.first { w in
            guard w.isVisible, w.level == .floating, overlays[ObjectIdentifier(w)] == nil, !(w is PictureInPictureOverlay) else { return false }
            let cls = NSStringFromClass(type(of: w))
            return cls.hasPrefix("NativeWidgetMac") || w.title == "Picture in Picture"
        }
    }

    private func style(_ window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.titleVisibility = .hidden
        Self.keepFromKey(window)
        // Whatever still reaches it is dropped, and it never becomes key: either shows Chrome's own
        // controls under Arc's (#460).
        ChromiumPictureInPictureSeal.seal(window)
        // Over another app's full-screen Space too, like Arc's (#206). The overlay copies this below.
        CraEngineRuntime.floatOverFullScreenSpaces(window)
        let aspect = window.frame.width / max(window.frame.height, 1)
        window.setFrame(initialFrame(aspect: aspect, screen: window.screen ?? NSScreen.main), display: true)
        Self.cropVideoSurface(in: window)
        window.invalidateShadow()
        // Chrome's own title strip (favicon, host, top scrim) stays hidden because CraEngine starts
        // Chromium with every video PiP trusted (VideoPipForceTrustedForMediaPlaybackForTesting,
        // #246); without that it stayed until a click reached this window, which never happens.
    }

    /// Chromium rounds the video surface to device pixels independently of the window. Slightly
    /// overscan just the compositor under the rounded clip so the exposed gutters don't show.
    /// The child window with buttons, the frame and the gesture hit areas aren't scaled.
    static func cropVideoSurface(in window: NSWindow) {
        guard let view = window.contentView else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let shortSide = min(view.bounds.width, view.bounds.height)
        guard shortSide.isFinite, shortSide > 0 else { return }
        // Three points per edge on the shorter axis, capped on unusually tiny surfaces.
        let scale = 1 + min(6 / shortSide, 0.045)
        var transform = CATransform3DMakeScale(scale, scale, 1)
        // Sublayers transform about the parent's anchor, which may not be centered.
        transform.m41 = (1 - scale) * (0.5 - layer.anchorPoint.x) * view.bounds.width
        transform.m42 = (1 - scale) * (0.5 - layer.anchorPoint.y) * view.bounds.height
        guard !CATransform3DEqualToTransform(layer.sublayerTransform, transform)
             || !layer.masksToBounds || layer.cornerRadius != cornerRadius || layer.cornerCurve != .continuous else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        CATransaction.commit()
    }

    /// Last frame the user left the window at, on the display it was left on (#316), else Arc's
    /// default on `screen` (PictureInPictureLayout).
    func initialFrame(aspect: CGFloat, screen: NSScreen?) -> NSRect {
        let current = screen.map(Self.display) ?? .init(id: nil, frame: NSRect(x: 0, y: 0, width: 1728, height: 1117),
                                                         visible: NSRect(x: 0, y: 0, width: 1728, height: 1084))
        let saved = Self.saved()
        let remembered = saved[Self.frameKey].map(NSRectFromString).map {
            PictureInPictureLayout.Placement(frame: $0, display: saved[Self.displayKey],
                                             displayFrame: saved[Self.displayFrameKey].map(NSRectFromString))
        }
        let displays = NSScreen.screens.map(Self.display)
        let frame = PictureInPictureLayout.initialFrame(aspect: aspect, displays: displays, current: current, remembered: remembered)
        let on = displays.firstIndex { $0.frame.intersects(frame) }.map { "display \($0 + 1)/\(displays.count)" } ?? "no display"
        CraLog.note("pip: opens at \(Int(frame.width))×\(Int(frame.height)) on \(on)\(remembered == nil ? "" : " (remembered)")")
        return frame
    }

    func remember(_ frame: NSRect) {
        var values = [Self.frameKey: NSStringFromRect(frame)]
        // The display most of the window is on, as AppKit's `screen` picks it.
        let screen = NSScreen.screens.max { PictureInPictureChrome.overlap($0.frame, frame) < PictureInPictureChrome.overlap($1.frame, frame) }
        if let screen, let id = Self.display(screen).id {
            values[Self.displayKey] = id
            values[Self.displayFrameKey] = NSStringFromRect(screen.frame)
        }
        Self.save(values)
    }

    /// A test instance (CRA_DATA_DIR) keeps the placement in a file in its own data folder, not in
    /// the app's defaults: a test run moved the window the user had left somewhere, and where the
    /// user left it decided how a test went.
    private static let testFile = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] == nil ? nil : AppPaths.file("pip-placement.plist")
    private static let keys = [frameKey, displayKey, displayFrameKey]

    private static func saved() -> [String: String] {
        if let testFile { return (NSDictionary(contentsOf: testFile) as? [String: String]) ?? [:] }
        return Dictionary(uniqueKeysWithValues: keys.compactMap { k in UserDefaults.standard.string(forKey: k).map { (k, $0) } })
    }

    private static func save(_ values: [String: String]) {
        if let testFile { (values as NSDictionary).write(to: testFile, atomically: true); return }
        for k in keys {
            if let v = values[k] { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }

    /// A display by its UUID, which stays the same across launches, reconnects and rearranging.
    static func display(_ screen: NSScreen) -> PictureInPictureLayout.Display {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let id = number.flatMap { CGDisplayCreateUUIDFromDisplayID($0)?.takeRetainedValue() }
            .flatMap { CFUUIDCreateString(nil, $0) as String? }
        return .init(id: id, frame: screen.frame, visible: screen.visibleFrame)
    }

    private func prune() {
        for (id, overlay) in overlays where overlay.parent == nil || overlay.parent?.isVisible != true {
            overlay.parent?.removeChildWindow(overlay)
            overlay.orderOut(nil)
            overlays[id] = nil
            observers.removeValue(forKey: id)?.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

/// Transparent window over Chromium's PiP window: swallows the pointer so
/// Chrome's controls never show, and turns drags into moves and edge drags
/// into aspect-locked resizes of the window underneath.
///
/// A non-activating panel stays on Chromium's full-screen Space (#206).
/// The user can give the overlay the keyboard without focusing Chromium's window.
final class PictureInPictureOverlay: NSPanel {
    init(over target: NSWindow) {
        super.init(contentRect: target.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = target.level
        ignoresMouseEvents = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = target.collectionBehavior
        let root = PictureInPictureOverlayView(frame: NSRect(origin: .zero, size: target.frame.size))
        root.autoresizesSubviews = true
        controls.frame = root.bounds
        controls.autoresizingMask = [.width, .height]
        root.addSubview(controls)
        captions.frame = root.bounds
        captions.autoresizingMask = [.width, .height]
        root.addSubview(captions)
        controls.onShownChange = { [weak captions] in captions?.controlsShown = $0 }
        root.addSubview(strip)
        strip.isHidden = true
        strip.onPress = { [weak root] in root?.bringBack() }
        contentView = root
        acceptsMouseMovedEvents = true
    }

    /// Over the strip of a window tucked away at the screen's edge (#2680).
    let strip = PictureInPictureStripView(frame: .zero)

    /// Tucked away (`side`) only the strip shows, with none of the controls or the subtitles.
    func showStrip(_ side: PictureInPictureTuck.Side?) {
        controls.isHidden = side != nil
        captions.isHidden = side != nil
        strip.isHidden = side == nil
        if let side { strip.show(side, in: frame.size) }
    }

    let controls = PictureInPictureControlsView(frame: .zero)
    let captions = PictureInPictureCaptionsView(frame: .zero)

    /// Showing PiP leaves the page key. Only an explicit press selects the overlay for playback.
    private var takingPlaybackFocus = false
    override var canBecomeKey: Bool { takingPlaybackFocus || isKeyWindow }

    func takePlaybackFocus() {
        takingPlaybackFocus = true
        defer { takingPlaybackFocus = false }
        if let contentView { makeFirstResponder(contentView) }
        makeKey()
    }

    /// A press anywhere on the window, its controls too, brings Cra forward first (#741).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            PictureInPictureChrome.shared.pressed(on: self, leftButton: event.type == .leftMouseDown)
        }
        if event.type == .keyDown, isKeyWindow, controls.handlePlaybackKey(event) { return }
        super.sendEvent(event)
    }
    override var canBecomeMain: Bool { false }

}

final class PictureInPictureOverlayView: NSView {
    private typealias Edge = PictureInPictureGesture.Edge
    private var gesture: PictureInPictureGesture?
    private var requested: NSRect?
    /// The display the window was on when the press or the swipe began, and its size then, for a
    /// move to another display. The size is the press's: on the way Chromium may cut the window
    /// down, and Cra fits it to the display it is crossing (`undoChromiumCap`).
    private var pressedOn: PictureInPictureLayout.Display?
    private var pressedSize: NSSize?
    /// The size Cra last gave the window or let it keep, and Chromium's cap on it then
    /// (`undoChromiumCap`).
    private var given: NSSize?
    private var cap: NSSize?

    /// The window is tucked away past the screen's edge, or on its way there (#2680).
    private(set) var tuck: PictureInPictureTuck? {
        didSet { if tuck != oldValue { (window as? PictureInPictureOverlay)?.showStrip(tuck?.side) } }
    }
    /// Flying back from there: a double click on the strip isn't one on the video, which would send it to its tab.
    private var comingBack = false

    private var target: NSWindow? { window?.parent }

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The cursor follows the same edge zones as a press. Cursor rects don't do: AppKit applies
    // them to a key window, and this one never becomes key, so corners came and went (#134).
    // While the pointer is over the window Cra may set it from the background as well, so the
    // resize cursor shows with another app in front, as it does over any window's edge.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private func updateCursor(_ event: NSEvent) {
        guard gesture == nil, let window else { return }
        guard tuck == nil else { return NSCursor.pointingHand.set() }
        // Where the pointer is now, from the screen: an event can reach this view in another window's coordinates (a
        // cursor update or a move after a click on the window), and that point read as this window's put a resize
        // cursor where there was no edge (#1883).
        let edge = PictureInPictureGesture.edge(at: convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil), in: bounds.size)
        (edge == .none ? NSCursor.arrow : Self.cursor(edge)).set()
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseEntered(with event: NSEvent) {
        BackgroundCursor.allow(true)
        updateCursor(event)
    }
    override func mouseExited(with event: NSEvent) {
        guard gesture == nil else { return }
        NSCursor.arrow.set()
        BackgroundCursor.allow(false)
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            restorePinchWindowLevels()
            BackgroundCursor.allow(false)
            stopLink()
            swipe = nil
            flight = nil
            pinch = nil
            pinchMotion = nil
            syncPinchControls()
            fingers.reset()
            releasePointer()
            magnifyMonitor.map(NSEvent.removeMonitor)
            backgroundMagnifyMonitor.map(NSEvent.removeMonitor)
            touchMonitor.map(NSEvent.removeMonitor)
            touchMonitor = nil
            magnifyMonitor = nil
            backgroundMagnifyMonitor = nil
            magnifyOwnership = .idle
            helperPinch = .idle
            recoverMagnifyAfterSpaceChange = false
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, magnifyMonitor == nil else { return }
        // A trackpad's magnify comes to this window, but AppKit doesn't always hand it on to the
        // view: in a probe (19 Nov 2026), magnify events the window server addressed to a panel
        // that can't become key, the pointer in its middle, reached the app's event monitors and
        // never the view's `magnify(with:)`, while the scrolls of the same fingers did; a 0.1.49
        // PiP didn't resize under them either (#573). So the overlay takes them where AppKit sends
        // events on, before that dispatch.
        magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            let taken = MainActor.assumeIsolated {
                guard let self, let window = self.window else { return false }
                let screenPoint = Self.screenLocation(of: event)
                if let addressed = event.window, let target = self.target,
                   Self.ownsMagnifyAddress(addressed, overlay: window, target: target, at: screenPoint) {
                    // The addressed window is authoritative, even if its transparent
                    // panel does not show up in the first WindowServer hit.
                    return self.routeMagnify(event, at: screenPoint, addressed: true)
                }
                // A Space change can retarget the gesture to Cra's main window.
                // Claim it only when the visible PiP is actually under the pointer.
                return self.routeMagnify(event, at: screenPoint)
            }
            return taken ? nil : event
        }
        // With another app in front macOS sends this window the fingers, and none of the pinch they make (#2400).
        allowedTouchTypes = .indirect
        let helper = PictureInPicturePinchHelper.shared
        helper.magnified = { [weak self] in self?.helperMagnified($0, $1, at: $2) }
        helper.returned = { [weak self] in (self?.window as? PictureInPictureOverlay).map(PictureInPictureChrome.shared.takeKeysBack) }
        touchMonitor = NSEvent.addLocalMonitorForEvents(matching: .gesture) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window, event.window === window || event.window === self.target else { return }
                self.touched(fingers: event.allTouches().filter { !$0.phase.isDisjoint(with: .touching) }.count)
            }
            return event
        }
        // Observe magnify only while PiP exists. A global monitor sees only copies
        // of events sent to other apps, and cannot intercept those apps' gestures.
        backgroundMagnifyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .magnify) { [weak self] event in
            MainActor.assumeIsolated {
                // AppKit only delivers magnify while it is a gesture, not a cursor motion.
                // A global NSEvent has no window-relative location we can trust, and its
                // reconstructed CGEvent may refer to another Space. Sample the live pointer.
                _ = self?.routeMagnify(event, at: NSEvent.mouseLocation, fromBackground: true)
            }
        }
    }

    func spaceChanged() {
        magnifyOwnership = .idle
        recoverMagnifyAfterSpaceChange = true
        tentativeSwipeCorner = nil
        CraLog.note("pip: desktop changed; awaiting magnify")
        if pinch != nil || swipe != nil {
            fingers.reset()
            dropSwipe()
            endPinch()
        }
    }

    private enum MagnifyOwnership { case idle, owns, elsewhere }
    private var magnifyOwnership: MagnifyOwnership = .idle
    private var recoverMagnifyAfterSpaceChange = false
    private var lastSpaceMagnifyLog: TimeInterval = -.infinity

    @discardableResult
    func routeMagnify(_ event: NSEvent, at point: NSPoint,
                      hitTest: ((NSWindow, NSWindow, NSPoint) -> Bool)? = nil,
                      addressed: Bool = false, fromBackground: Bool = false) -> Bool {
        guard let window, let target, window.isVisible, target.isVisible else {
            if magnifyOwnership == .owns { spaceChanged() }
            return false
        }
        let phase = Self.phase(event)
        if phase == .mayBegin || tuck != nil { return false }
        let tryRecover = phase == .changed && magnifyOwnership == .idle && (addressed || recoverMagnifyAfterSpaceChange)
        if phase == .began || phase == .none || tryRecover {
            let onVideo = target.frame.contains(point)
            let accepted = gesture == nil && (addressed || (onVideo && (hitTest ?? Self.topmostForMagnify)(window, target, point)))
            magnifyOwnership = accepted ? .owns : .elsewhere
            // Keep a gesture that began elsewhere out of the PiP until it ends, even
            // if the first phase we saw was `.changed` after switching desktops.
            // Revealing the video or crossing into it mid-gesture isn't a new start.
            if recoverMagnifyAfterSpaceChange, (addressed || onVideo), event.timestamp - lastSpaceMagnifyLog > 0.6 {
                lastSpaceMagnifyLog = event.timestamp
                let route = fromBackground ? "background" : (addressed ? "addressed" : "local")
                CraLog.note("pip: desktop magnify route=\(route) phase=\(phase) accepted=\(accepted)")
            }
        }
        let owns = magnifyOwnership == .owns
        if owns { handleMagnify(event, screenPoint: point) }
        if phase == .ended || phase == .cancelled || phase == .none { magnifyOwnership = .idle }
        return owns
    }

    /// Arc-style tips are separate click-through child windows. A pinch addressed
    /// to such a child belongs to its PiP only over the video, not beyond its bounds.
    static func ownsMagnifyAddress(_ addressed: NSWindow, overlay: NSWindow, target: NSWindow, at point: NSPoint) -> Bool {
        addressed === overlay || addressed === target
            || (target.frame.contains(point) && addressed.parent === overlay && addressed.ignoresMouseEvents)
    }

    private static func topmostForMagnify(_ window: NSWindow, _ target: NSWindow, _ point: NSPoint) -> Bool {
        // The panel is attached to the video. Its AppKit Space flag isn't the
        // source of truth when the video is visible on a different desktop.
        let overlayID = window.windowNumber, targetID = target.windowNumber
        let clickThroughChildren = (window.childWindows ?? []).filter(\.ignoresMouseEvents).map(\.windowNumber)
        let hit = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        if hit == overlayID || hit == targetID || clickThroughChildren.contains(hit) { return true }
        // The video itself ignores mouse input and the panel can be transparent
        // at the pointer. Use the actual front-to-back on-screen stack there.
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let screenPoint = CGPoint(x: point.x, y: top - point.y)
        for item in windows {
            guard let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.contains(screenPoint) else { continue }
            let id = (item[kCGWindowNumber as String] as? NSNumber)?.intValue
            if id == overlayID || id == targetID || id.map(clickThroughChildren.contains) == true { return true }
            if id == hit { return false }
            // Don't treat a transparent, click-through system overlay as a cover.
            if (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 0 { continue }
        }
        return false
    }

    /// The resize cursor for an edge or corner; AppKit has diagonal ones from macOS 15.
    private static func cursor(_ edge: Edge) -> NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition = switch edge {
            case .left: .left
            case .right: .right
            case .top: .top
            case .bottom: .bottom
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight, .none: .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        return edge == .top || edge == .bottom ? .resizeUpDown : .resizeLeftRight
    }

    override func mouseDown(with event: NSEvent) {
        guard let target else {
            CraLog.note("pip: overlay has no parent window")
            return
        }
        guard !comingBack else { return }
        finishPinchMotion()
        tentativeSwipeCorner = nil
        land()
        swipe = nil
        fingers.reset()
        pressedOn = Self.display(holding: target.frame)
        pressedSize = target.frame.size
        releasePointer()
        stopLink()
        gesture = PictureInPictureGesture(mouse: Self.screenLocation(of: event), frame: target.frame, resizes: tuck == nil)
    }

    private func resizeLimits(for target: NSWindow, from start: NSRect) -> (visible: NSRect, min: NSSize, max: NSSize) {
        let screen = target.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? target.frame
        let limits = PictureInPictureLayout.sizeLimits(aspect: start.width / max(start.height, 1),
                                                       screen: screen?.frame ?? visible, visible: visible)
        let minimum = NSSize(width: max(target.contentMinSize.width, limits.min.width), height: max(target.contentMinSize.height, limits.min.height))
        return (visible, minimum, limits.max)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let target, var g = gesture else { return }
        // The button was let go without a mouse-up reaching this window.
        if NSEvent.pressedMouseButtons & 1 == 0 { finish(event); return }
        // The limits (#246): 224 × 126 for a 16:9 video at least, as in Arc, and the display's
        // visible frame at most. Chromium's own maximum (80 % of the work area, `contentMaxSize`)
        // only binds its native resize, which this window never gets.
        let limits = resizeLimits(for: target, from: g.startFrame)
        // Up to the display's edges, not past them.
        let room = g.room(in: limits.visible)
        let maxSize = NSSize(width: min(limits.max.width, room.width), height: min(limits.max.height, room.height))
        let wasDragging = g.isDragging
        let frame = g.frame(mouse: Self.screenLocation(of: event), minSize: limits.min, maxSize: maxSize)
        gesture = g
        guard let frame else { return }
        if !wasDragging { CraLog.note(g.edge == .none ? "pip: move" : "pip: resize \(g.edge) from \(Self.size(g.startFrame))") }
        if g.edge == .none {
            target.setFrameOrigin(frame.origin)
        } else {
            // Cursor rects only describe the pointer before the press; keep the resize cursor
            // for the whole drag, also when the pointer runs ahead of the edge.
            Self.cursor(g.edge).set()
            requested = frame
            give(frame, to: target)
        }
    }

    override func mouseUp(with event: NSEvent) { finish(event) }

    private func finish(_ event: NSEvent) {
        guard let target, let g = gesture else { return }
        gesture = nil
        if !g.isDragging || g.edge != .none { pressedOn = nil }   // only a move can change display
        if let window, !window.frame.contains(NSEvent.mouseLocation) {
            // Let go outside the window: its exit came during the drag.
            NSCursor.arrow.set()
            BackgroundCursor.allow(false)
        } else {
            updateCursor(event)
        }
        guard g.isDragging else {
            if tuck != nil { return bringBack() }
            // A double click on the video goes back to its tab, as in Arc.
            if event.type == .leftMouseUp, g.returnsToTab(clickCount: event.clickCount) {
                CraLog.note("pip: double click, back to tab")
                PictureInPictureChrome.shared.backToTab()
            }
            return
        }
        if g.edge != .none {
            // Chromium owns the window's bounds; say so if it kept another size than the one asked.
            let asked = requested.map { $0.size == target.frame.size ? "" : " (asked \(Self.size($0)))" } ?? ""
            CraLog.note("pip: resized \(g.edge) \(Self.size(g.startFrame)) → \(Self.size(target.frame))\(asked)")
            requested = nil
            PictureInPictureChrome.shared.remember(target.frame)
        } else {
            dropped(from: g.startFrame, pointer: Self.screenLocation(of: event))
        }
    }

    /// The mouse let the moved window go (or the displays changed). It comes to rest on one
    /// display (`PictureInPictureLayout.rest`): partly past the screen's edge, it flies into the
    /// nearest corner on the swipe's spring, as Arc's does (#332); across two displays, it slides
    /// onto the one most of it is on; on another display than it came from, it takes the same
    /// share of that display's width. Where it lands is kept for the next video; otherwise the
    /// spot it was let go at is.
    /// With `start`, the frame the drag began at, and the setting on, one dragged well past the left or right edge tucks
    /// away there instead (`PictureInPictureTuck`, #2680).
    func dropped(from start: NSRect? = nil, pointer: NSPoint? = nil) {
        guard let target else { return }
        undoChromiumCap(settling: false)
        if tucksOrComesBack(from: start, pointer: pointer) { return }
        let from = pressedOn, f = target.frame
        // Moved from another display: the share of the width is taken of the size at the press.
        let letGo = from.flatMap { _ in pressedSize }.map { NSRect(x: f.midX - $0.width / 2, y: f.midY - $0.height / 2, width: $0.width, height: $0.height) } ?? f
        pressedOn = nil
        pressedSize = nil
        // Back on the display it came from, it has its size from the press again.
        guard let rest = PictureInPictureLayout.rest(afterDropping: letGo, from: from, displays: NSScreen.screens.map(PictureInPictureChrome.display))
                ?? (letGo.size != f.size ? .init(frame: letGo, corner: nil) : nil) else {
            return PictureInPictureChrome.shared.remember(target.frame)
        }
        if let corner = rest.corner {
            CraLog.note("pip: dropped past the edge, to \(corner.rawValue)")
        } else {
            CraLog.note("pip: onto one display, \(Self.size(target.frame)) → \(Self.size(rest.frame))")
        }
        if rest.frame.size != target.frame.size {
            // The new size first, around the window's centre; then it flies to its place.
            let f = target.frame
            give(NSRect(x: f.midX - rest.frame.width / 2, y: f.midY - rest.frame.height / 2, width: rest.frame.width, height: rest.frame.height), to: target)
        }
        flight = PictureInPictureFlight(from: target.frame.origin, velocity: .zero, to: rest.frame.origin)
        startLink()
    }

    /// Whether the window goes to, stays at or comes back from the screen's edge. One already there also stays within
    /// reach with the setting turned off meanwhile, until it's brought back.
    private func tucksOrComesBack(from start: NSRect?, pointer: NSPoint?) -> Bool {
        guard let target else { return false }
        let displays = NSScreen.screens.map(PictureInPictureChrome.display)
        if let away = tuck {
            switch start == nil ? away.settled(size: target.frame.size, displays: displays)
                : away.dropped(at: target.frame, pointer: pointer, displays: displays) {
            // macOS can say the displays changed on every refresh for seconds on end: it's there, or on its way, already.
            case .tucked(let t) where t == away && start == nil && target.frame.size == t.frame.size && (flight != nil || target.frame == t.frame): break
            case .tucked(let t): tuckAway(t)
            case .back(let frame): comeBack(to: frame)
            case .free:
                tuck = nil
                return false
            }
            return true
        }
        guard let start, PictureInPictureChrome.shared.tucksAway(),
              let t = PictureInPictureTuck(dropping: target.frame, start: start, from: pressedOn, pointer: pointer, displays: displays) else { return false }
        tuckAway(t)
        return true
    }

    private func tuckAway(_ t: PictureInPictureTuck) {
        CraLog.note("pip: tucked away past the \(t.side.rawValue) edge")
        tuck = t
        fly(to: t.frame)
    }

    /// A click on the strip, or VoiceOver's press of it: the window comes back where it was.
    func bringBack() {
        guard let t = tuck else { return }
        comeBack(to: t.home)
    }

    private func comeBack(to frame: NSRect) {
        CraLog.note("pip: back from the edge")
        tuck = nil
        fly(to: frame)
        comingBack = true
    }

    private func fly(to frame: NSRect) {
        guard let target else { return }
        pressedOn = nil
        pressedSize = nil
        if frame.size != target.frame.size {
            let f = target.frame
            give(NSRect(x: f.midX - frame.width / 2, y: f.midY - frame.height / 2, width: frame.width, height: frame.height), to: target)
        }
        flight = PictureInPictureFlight(from: target.frame.origin, velocity: .zero, to: frame.origin)
        startLink()
    }

    /// Chromium gave the window another size while it's tucked away (the video's shape changed): the strip stays as wide.
    func sizeChanged() {
        guard let target, let tuck, gesture == nil, target.frame.size != tuck.frame.size else { return }
        dropped()
    }

    /// Sets the window's frame and remembers its size as the one Cra gave it.
    private func give(_ frame: NSRect, to target: NSWindow) {
        given = frame.size
        cap = target.contentMaxSize
        target.setFrame(frame, display: true)
    }

    /// The window resized to `width` inside the limits of its display, its top-left kept where the
    /// display's visible frame has room, then kept for the next video (`cra://debug?pipSize`).
    func resized(toWidth width: CGFloat) {
        guard let target, let screen = target.screen ?? NSScreen.main else { return }
        finishPinchMotion()
        let f = target.frame, v = screen.visibleFrame
        let display = PictureInPictureChrome.display(screen)
        let size = PictureInPictureLayout.size(NSSize(width: width, height: width * f.height / max(f.width, 1)), movedFrom: nil, onto: display)
        let x = max(min(f.minX, v.maxX - size.width), v.minX), top = min(max(f.maxY, v.minY + size.height), v.maxY)
        give(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), to: target)
        CraLog.note("pip: resized to \(Self.size(target.frame))")
        PictureInPictureChrome.shared.remember(target.frame)
    }

    /// Chromium resized the window. When that was Chromium cutting it down to its own cap (80 % of
    /// the work area, which Cra's limits go past), the size Cra gave it comes back, in the video's
    /// shape (`PictureInPictureLayout.undoingChromiumCap`), and outside a gesture the window comes
    /// to rest on its display again. Returns whether it put the size back.
    @discardableResult
    func undoChromiumCap(settling: Bool = true) -> Bool {
        guard let target else { return false }
        let now = target.frame.size, chromiumCap = target.contentMaxSize
        defer { cap = chromiumCap }
        guard let was = given, now != was else {
            if given == nil { given = now }
            return false
        }
        guard let screen = target.screen ?? NSScreen.main,
              let size = PictureInPictureLayout.undoingChromiumCap(was: was, now: now, cap: chromiumCap, capChanged: cap != chromiumCap,
                                                                    on: PictureInPictureChrome.display(screen)) else {
            given = now   // Chromium's own size stands
            return false
        }
        CraLog.note("pip: Chromium cut \(Self.size(NSRect(origin: .zero, size: was))) to \(Self.size(target.frame)), back to \(Int(size.width))×\(Int(size.height))")
        // Chromium cut it from the bottom right; it grows back there.
        let f = target.frame
        give(NSRect(x: f.minX, y: f.maxY - size.height, width: size.width, height: size.height), to: target)
        if settling, gesture == nil, swipe == nil, pinch == nil, pinchMotion == nil, flight == nil { dropped() }
        return true
    }

    private static func display(holding frame: NSRect) -> PictureInPictureLayout.Display? {
        PictureInPictureLayout.display(holding: frame, in: NSScreen.screens.map(PictureInPictureChrome.display))
    }

    /// Where on the screen the event happened. The window moves and resizes under the pointer, so
    /// not its window location, and not `NSEvent.mouseLocation`, which is wherever the pointer is
    /// by the time the event is handled.
    private static func screenLocation(of event: NSEvent) -> NSPoint {
        guard let p = event.cgEvent?.location, let primary = NSScreen.screens.first else { return NSEvent.mouseLocation }
        return NSPoint(x: p.x, y: primary.frame.maxY - p.y)
    }

    private static func size(_ r: NSRect) -> String { "\(Int(r.width))×\(Int(r.height))" }

    // The pointer never reaches Chromium (its own controls stay hidden); the
    // controls subview shows Arc's on hover.
    override func mouseMoved(with event: NSEvent) {
        if gesture != nil { finish(event) } else { updateCursor(event) }   // a move means no button is down: the mouse-up got lost
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}

    // MARK: Pinch to resize (Arc, #534)

    private var pinch: PictureInPicturePinch?
    var hasPinchMotion: Bool { pinch != nil || pinchMotion != nil }

    /// The fingers set an aim; one continuous spring follows it through lift and reversals.
    /// Size and the return to a corner are separate so the window can still move
    /// when its size has almost stopped. Neither changes the video's contents.
    private struct PinchMotion {
        var guide: PictureInPicturePinch
        var rest: NSRect
        var width: CGFloat
        var cornerDocked: Bool
        var velocity: CGFloat = 0
        var returning = false
        var cornerPull: CGFloat { pull }
        private var pull: CGFloat = 1
        private var pullVelocity: CGFloat = 0

        init(guide: PictureInPicturePinch, rest: NSRect, width: CGFloat, cornerDocked: Bool) {
            self.guide = guide
            self.rest = rest
            self.width = width
            self.cornerDocked = cornerDocked
        }

        // Integrate an analytic damped spring instead of clipping the rebound or
        // starting a timed ease at release. The trajectory stays continuous as
        // the fingers change direction and is independent of display refresh rate.
        private static func step(_ x: CGFloat, _ v: CGFloat, damping d: CGFloat,
                                 frequency w: CGFloat, dt t: CFTimeInterval) -> (CGFloat, CGFloat) {
            let b = (v + d * x) / w
            let a = exp(-d * t), c = cos(w * t), s = sin(w * t)
            let p = x * c + b * s
            return (a * p, a * (-d * p + w * (-x * s + b * c)))
        }

        mutating func step(_ dt: CFTimeInterval) {
            let t = max(0, dt)
            // The softer response spreads braking over more frames, without giving
            // the window a bigger rebound. Keep the current velocity at lift and
            // reversals; the same spring follows the fingers and settles afterward.
            let size = Self.step(width - rest.width, velocity,
                                 damping: cornerDocked ? 19.5 : 25,
                                 frequency: cornerDocked ? 15.2 : 12.7, dt: t)
            width = rest.width + size.0
            velocity = size.1
            if returning {
                // Let the corner travel ease to a stop on its own, rather than snapping
                // back when the size is nearly settled. The positional rebound is subtle.
                (pull, pullVelocity) = Self.step(pull, pullVelocity, damping: 13.5, frequency: 9, dt: t)
            }
        }

        var widthSettled: Bool { abs(width - rest.width) < 0.35 && abs(velocity) < 12 }
        var edgesSettled: Bool { returning && abs(pull) < 0.009 && abs(pullVelocity) < 0.4 }
    }

    private var pinchMotion: PinchMotion?
    /// Takes the trackpad's magnify events addressed to this window (`viewDidMoveToWindow`).
    private var magnifyMonitor: Any?
    private var backgroundMagnifyMonitor: Any?
    /// Which of the two-finger gestures has the window (`PictureInPictureFingers`).
    private var fingers = PictureInPictureFingers()

    /// Two fingers pinching on the trackpad resize the window, as Arc's do: apart larger, together
    /// smaller, in the video's shape, inside the limits of an edge resize
    /// (`PictureInPicturePinch`). Not while a press has it, or a swipe that has moved it. Fingers
    /// resting on the trackpad before the pinch (a scroll that may begin) don't keep it from the
    /// pinch: in 0.1.49 they did, and a real pinch did nothing (#573).
    override func magnify(with event: NSEvent) { handleMagnify(event) }

    private func syncPinchControls() {
        (window as? PictureInPictureOverlay)?.controls.setPinchControlsSuppressed(pinch != nil || pinchMotion != nil)
    }

    private func handleMagnify(_ event: NSEvent, screenPoint: NSPoint? = nil) {
        guard let target else { return }
        // Non-key panels can report a sentinel in locationInWindow even for a
        // gesture addressed to them. The underlying event still has its screen position.
        let point = screenPoint ?? (event.windowNumber != 0 ? Self.screenLocation(of: event)
            : NSPoint(x: target.frame.minX + event.locationInWindow.x, y: target.frame.minY + event.locationInWindow.y))
        handleMagnify(event.phase, event.magnification, at: point)
    }

    /// A step of a pinch macOS sent the helper in front in Cra's place (#2400). One that began off the video isn't the
    /// window's. It can have begun before the helper was in front: then its first step here is a later one.
    func helperMagnified(_ phase: NSEvent.Phase, _ magnification: CGFloat, at point: NSPoint) {
        guard let target else { return }
        let goesOn = phase == .changed || phase == .stationary
        if phase == .began || (goesOn && helperPinch == .idle) { helperPinch = target.frame.contains(point) ? .owns : .elsewhere }
        if helperPinch == .owns { handleMagnify(phase, magnification, at: point) }
        if phase == .ended || phase == .cancelled { helperPinch = .idle }
    }

    /// Fingers on the trackpad over the window: with another app in front, the pinch they may make is the helper's.
    func touched(fingers: Int) {
        guard let window, tuck == nil else { return }
        let helper = PictureInPicturePinchHelper.shared
        if PictureInPicturePinchTurn.takes(fingers: fingers, craInFront: PictureInPicturePinchHelper.craInFront,
                                           clicked: window.isKeyWindow, helperInFront: helper.inFront) { helper.touched(window.frame) }
    }

    private var helperPinch: MagnifyOwnership = .idle
    private var touchMonitor: Any?

    private func handleMagnify(_ phase: NSEvent.Phase, _ magnification: CGFloat, at point: NSPoint) {
        guard gesture == nil, tuck == nil else { return }
        defer { syncPinchControls() }
        switch fingers.magnify(Self.phase(phase), swipeMoved: swipe?.hasMoved ?? false) {
        case .startPinch(let fromSwipe):
            if fromSwipe { dropSwipe() }
            endPinch(animated: false)   // one whose end never came
            beginPinch(at: point)
            pinched(by: magnification, at: point)
        case .pinch:
            pinched(by: magnification, at: point)
        case .endPinch:
            endPinch(animated: phase != .cancelled, recoverOutside: phase == .cancelled)
        case .pinchOnce(let fromSwipe):
            if fromSwipe { dropSwipe() }
            beginPinch(at: point); pinched(by: magnification, at: point); endPinch()
        case .ignore, .startSwipe, .swipe, .endSwipe:
            break
        }
    }

    private static func phase(_ event: NSEvent) -> PictureInPictureFingers.Phase { phase(event.phase) }

    private static func phase(_ phase: NSEvent.Phase) -> PictureInPictureFingers.Phase {
        switch phase {
        case .mayBegin: .mayBegin
        case .began: .began
        case .changed, .stationary: .changed
        case .ended: .ended
        case .cancelled: .cancelled
        default: .none
        }
    }

    /// Resting fingers had the window for a swipe that never moved it; the pinch takes it over,
    /// and nothing is thrown.
    private func dropSwipe() {
        guard swipe != nil else { return }
        swipe = nil
        releasePointer()
        pressedOn = nil
        pressedSize = nil
        if flight == nil { stopLink() }
    }

    private var tentativeSwipeCorner: NSRect?

    private func returningCorner(for target: NSWindow) -> NSRect? {
        guard let motion = pinchMotion, motion.cornerDocked, motion.returning else { return nil }
        let limits = resizeLimits(for: target, from: motion.guide.startFrame)
        return motion.guide.frame(atWidth: target.frame.width, minSize: limits.min,
                                  maxSize: limits.max, visible: limits.visible)
    }

    private func beginPinch(at point: NSPoint) {
        guard gesture == nil, let target else { return }
        let frame = target.frame
        let cornerReference = returningCorner(for: target) ?? tentativeSwipeCorner
        tentativeSwipeCorner = nil
        finishPinchMotion()
        land()
        let p = NSPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        let anchor = CGPoint(x: p.x / max(frame.width, 1),
                             y: p.y / max(frame.height, 1))
        pinch = PictureInPicturePinch(frame: frame, anchor: anchor, cornerReference: cornerReference, tracksElasticEdges: true)
        pressedOn = nil
    }

    private func pinched(by magnification: CGFloat, at point: NSPoint) {
        guard let target else { return }
        if pinch == nil { beginPinch(at: point) }
        guard var p = pinch else { return }
        let limits = resizeLimits(for: target, from: p.startFrame)
        let rest = p.magnify(by: magnification, minSize: limits.min, maxSize: limits.max, visible: limits.visible)
        if p.scale != 1, pinch?.scale == 1 { CraLog.note("pip: pinch from \(Self.size(p.startFrame))") }
        pinch = p
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if target.frame != rest { givePinchFrame(rest, to: target) }
        } else if var motion = pinchMotion {
            guard motion.rest != rest else { return }
            motion.guide = p
            motion.rest = rest
            pinchMotion = motion
            startLink()
        } else if target.frame != rest {
            pinchMotion = PinchMotion(guide: p, rest: rest, width: target.frame.width,
                                      cornerDocked: p.isCornerDocked(in: limits.visible))
            startLink()
        }
    }

    private func endPinch(animated: Bool = true, recoverOutside: Bool = false) {
        guard let p = pinch else { return }
        pinch = nil
        guard let target else { return finishPinchMotion() }
        if !animated {
            let limits = resizeLimits(for: target, from: p.startFrame)
            if recoverOutside, !limits.visible.contains(target.frame), var motion = pinchMotion {
                // A cancelled gesture normally keeps the currently shown size. If
                // temporarily outside, use the same return spring without saving that frame.
                motion.rest = p.frame(atWidth: target.frame.width, minSize: limits.min,
                                      maxSize: limits.max, visible: limits.visible)
                motion.width = target.frame.width
                motion.velocity = 0
                motion.returning = true
                pinchMotion = motion
                startLink()
            } else {
                finishPinchMotion()
            }
        } else if var motion = pinchMotion {
            motion.returning = true
            pinchMotion = motion
            startLink()
        }
        let rest = pinchMotion?.rest ?? target.frame
        if rest != p.startFrame { CraLog.note("pip: pinched \(Self.size(p.startFrame)) → \(Self.size(rest))") }
        if pinchMotion == nil { PictureInPictureChrome.shared.remember(rest) }
        syncPinchControls()
    }

    /// A new gesture catches the size actually on screen. No jump to the old gesture's aim.
    private func finishPinchMotion() {
        restorePinchWindowLevels()
        guard pinchMotion != nil else { return }
        pinchMotion = nil
        syncPinchControls()
        if flight == nil, swipe == nil { stopLink() }
        if pinch == nil, let target { PictureInPictureChrome.shared.remember(target.frame) }
    }

    private func tickPinchMotion(_ target: NSWindow, elapsed dt: CFTimeInterval) {
        guard var motion = pinchMotion else { return }
        motion.step(dt)
        let p = motion.guide
        let limits = resizeLimits(for: target, from: p.startFrame)
        let shownWidth = motion.width
        let frame = p.frame(atWidth: shownWidth, minSize: limits.min, maxSize: limits.max,
                            visible: limits.visible, cornerPull: motion.cornerPull)
        if motion.widthSettled && motion.returning && (motion.edgesSettled || (!motion.cornerDocked && frame == motion.rest)) {
            if target.frame != motion.rest { givePinchFrame(motion.rest, to: target) }
            finishPinchMotion()
            return
        }
        pinchMotion = motion
        if frame != target.frame { givePinchFrame(frame, to: target) }
        if motion.widthSettled && !motion.returning { stopLink() }
    }

    /// Put the video, overlay mask and controls into the same frame before either redraws.
    /// The resize notification normally updates the overlay on a later main-actor turn; that
    /// leaves an uncovered bright band in the video during fast changes.
    private static let traceElasticEdges = ProcessInfo.processInfo.environment["CRA_PIP_TRACE_EDGE"] == "1"
    private var ordinaryPinchLevels: (video: NSWindow.Level, overlay: NSWindow.Level)?

    private func restorePinchWindowLevels(target: NSWindow? = nil, overlay: NSWindow? = nil) {
        guard let levels = ordinaryPinchLevels else { return }
        ordinaryPinchLevels = nil
        (target ?? self.target)?.level = levels.video
        (overlay ?? window)?.level = levels.overlay
    }

    private func givePinchFrame(_ frame: NSRect, to target: NSWindow) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        given = frame.size
        cap = target.contentMaxSize
        let screen = target.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? target.frame
        let outside = !visible.contains(frame)
        // The menu bar composites above floating windows. Only the small stretch
        // into its band needs a higher level; normal PiP and other screens don't.
        let inMenuBand = frame.maxY > visible.maxY && (screen?.frame.maxY ?? visible.maxY) > visible.maxY
        if let overlay = window, inMenuBand {
            if ordinaryPinchLevels == nil { ordinaryPinchLevels = (target.level, overlay.level) }
            let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
            if target.level.rawValue < level.rawValue { target.level = level }
            if overlay.level.rawValue < level.rawValue { overlay.level = level }
        } else {
            restorePinchWindowLevels(target: target)
        }
        if outside {
            ChromiumPictureInPictureSeal.setElasticFrame(frame, on: target)
        } else {
            target.setFrame(frame, display: false)
        }
        if Self.traceElasticEdges, let screen {
            let actual = target.frame, v = screen.visibleFrame
            let top = Int(max(0, actual.maxY - v.maxY).rounded())
            let bottom = Int(max(0, v.minY - actual.minY).rounded())
            let right = Int(max(0, actual.maxX - v.maxX).rounded())
            let left = Int(max(0, v.minX - actual.minX).rounded())
            let l = target.level.rawValue
            CraLog.note("pip edge trace: top=\(top) bottom=\(bottom) left=\(left) right=\(right) level=\(l) exact=\(actual == frame)")
        }
        PictureInPictureChrome.cropVideoSurface(in: target)
        if let overlay = window as? PictureInPictureOverlay {
            if overlay.frame != target.frame { overlay.setFrame(target.frame, display: false) }
            overlay.controls.frame = bounds
            overlay.controls.needsLayout = true
            overlay.controls.layoutSubtreeIfNeeded()
        }
        target.displayIfNeeded()
        window?.displayIfNeeded()
    }

    // MARK: Swipe: rest where let go, or thrown into a corner (Arc)

    private var swipe: PictureInPictureThrow?
    private var flight: PictureInPictureFlight?
    /// Runs while the fingers are on the window and while it flies: the window moves once per
    /// screen refresh, never straight from a scroll event.
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    /// The pointer is hidden, riding along with the window under the fingers.
    private var carrying = false
    /// Watch for the fingers' lift reaching another window (`watchForLift`).
    private var liftMonitors: [Any] = []
    /// Where the window is flying to, if it is (scripts/test-pip-overlay.sh).
    var flightTarget: CGPoint? { flight?.target }
    /// Two fingers on the trackpad (or a Magic Mouse) move the window with them. Let go with the
    /// fingers still, it stays where they left it; flicked, it flies on into the corner of the
    /// screen it was heading for, as Arc's does (#886). With the setting on, let go well past the left or right edge it
    /// tucks away there, as from the mouse (#2680). A wheel without phases (a plain mouse)
    /// moves nothing. The recent finger speed decides where to land at lift; native
    /// momentum is useful only as a fallback signal if the lift itself was lost.
    override func scrollWheel(with event: NSEvent) {
        if !event.momentumPhase.isEmpty {
            if event.momentumPhase == .began, let target, let moved = swipe?.lastMoveTime,
               event.timestamp >= moved, event.timestamp - moved <= 0.055 {
                finishSwipe(target, at: event.timestamp, allowThrow: true)
            }
            return
        }
        guard gesture == nil, tuck == nil, let target, event.hasPreciseScrollingDeltas else { return }
        let t = event.timestamp
        // While a pinch has the window its scrolls go nowhere, the touch-down's late end included.
        switch fingers.scroll(Self.phase(event)) {
        case .startSwipe:
            endPinch(animated: false)   // one whose end never came
            beginSwipe(target, event)
        case .swipe:
            if swipe == nil { beginSwipe(target, event) }
            // The window goes where the fingers go: with natural scrolling the deltas already
            // follow them, without it they're the other way round.
            let toFingers: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            _ = swipe?.move(dx: toFingers * event.scrollingDeltaX, dy: -toFingers * event.scrollingDeltaY, at: t)
            if swipe?.hasMoved == true { tentativeSwipeCorner = nil }
        case .endSwipe:
            finishSwipe(target, at: event.timestamp, allowThrow: event.phase == .ended)
        case .ignore, .startPinch, .pinch, .endPinch, .pinchOnce:
            break
        }
    }

    /// The fingers touched down on the window. The window will go only as far as the pointer,
    /// riding along at its spot in it, can follow: inside the displays' visible frames, off the
    /// menu bar and the Dock (`PictureInPictureThrow`, #516).
    private func beginSwipe(_ target: NSWindow, _ event: NSEvent) {
        // Trackpads can announce a possible scroll before the next magnify. Preserve the
        // old corner until those fingers actually move the window or lift.
        if swipe == nil { tentativeSwipeCorner = returningCorner(for: target) }
        finishPinchMotion()
        land()
        releasePointer()
        let f = target.frame, at = Self.screenLocation(of: event)
        swipe = PictureInPictureThrow(frame: f, at: event.timestamp, pointer: CGVector(dx: at.x - f.minX, dy: at.y - f.minY),
                                      displays: NSScreen.screens.map(\.visibleFrame))
        pressedOn = Self.display(holding: f)
        pressedSize = f.size
        watchForLift()
        startLink()
    }

    private func finishSwipe(_ target: NSWindow, at time: Double, allowThrow: Bool, interrupted: Bool = false) {
        tentativeSwipeCorner = nil
        guard let s = swipe else { return }
        swipe = nil
        fingers.reset()
        releasePointer()
        guard s.hasMoved else { pressedOn = nil; return stopLink() }
        let speed = allowThrow ? s.releaseVelocity(at: time) : nil
        if allowThrow, !interrupted, PictureInPictureChrome.shared.tucksAway(),
           let t = PictureInPictureTuck(lifting: s, velocity: speed, from: pressedOn, displays: NSScreen.screens.map(PictureInPictureChrome.display)) {
            tuckAway(t)
        } else if let speed {
            throwWindow(target, aim: s.frame, velocity: speed)
        } else {
            // When the lift went missing, stop at the current visible frame instead of
            // pulling the video toward an older aim that never appeared on screen.
            settle(target, aim: interrupted ? target.frame : s.frame)
        }
    }

    /// The fingers let go: the window comes to rest where they left it, inside the screen, as Arc's
    /// does (#886). A flick's momentum, straight after, throws it into a corner instead (`scrollWheel`).
    private func settle(_ target: NSWindow, aim: NSRect) {
        let from = pressedOn
        pressedOn = nil
        let centre = NSPoint(x: aim.midX, y: aim.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) ?? target.screen ?? NSScreen.main else { return stopLink() }
        let display = PictureInPictureChrome.display(screen)
        let size = PictureInPictureLayout.size(aim.size, movedFrom: from, onto: display)
        let end = PictureInPictureThrow.rest(aim, size: size, visible: display.visible, margin: PictureInPictureLayout.edgeMargin)
        CraLog.note("pip: swipe let go at \(Int(end.minX)),\(Int(end.minY))")
        if size != target.frame.size {
            let f = target.frame
            give(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height), to: target)
        }
        flight = PictureInPictureFlight(from: target.frame.origin, velocity: .zero, to: end.origin)
        startLink()
    }

    /// The lift can reach another window, or be lost entirely (e.g. while Mission Control
    /// takes over input). A real pointer move or click ends the stale swipe in the latter case.
    /// The cursor warps we use to follow the video do not themselves generate mouse events.
    private func watchForLift() {
        guard liftMonitors.isEmpty else { return }
        let observed: (NSEvent) -> Void = { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, let target = self.target, self.swipe != nil else { return }
                if e.type == .scrollWheel {
                    guard e.window !== self.window else { return }
                    if e.momentumPhase == .began, let moved = self.swipe?.lastMoveTime,
                       e.timestamp >= moved, e.timestamp - moved <= 0.055 {
                        self.finishSwipe(target, at: e.timestamp, allowThrow: true)
                    } else if e.momentumPhase.isEmpty && (e.phase == .ended || e.phase == .cancelled) {
                        CraLog.note("pip: swipe lifted over another window")
                        self.finishSwipe(target, at: e.timestamp, allowThrow: e.phase == .ended)
                    }
                } else {
                    guard self.carrying,
                          e.type != .mouseMoved || e.deltaX != 0 || e.deltaY != 0 else { return }
                    CraLog.note("pip: recovered pointer after interrupted swipe")
                    self.finishSwipe(target, at: e.timestamp, allowThrow: true, interrupted: true)
                }
            }
        }
        let mask: NSEvent.EventTypeMask = [.scrollWheel, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in
            observed(e)
            return e
        }) { liftMonitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: observed) { liftMonitors.append(m) }
    }

    /// The fingers lifted with the window shown at its own frame and aimed at `aim` (where the
    /// fingers had it): it flies on from where it is shown, at their speed, so the hand-off is seamless.
    private func throwWindow(_ target: NSWindow, aim: NSRect, velocity: CGVector) {
        let from = pressedOn
        pressedOn = nil
        let rest = PictureInPictureThrow.restingCentre(of: aim, velocity: velocity)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(rest) }) ?? target.screen ?? NSScreen.main else { return stopLink() }
        let display = PictureInPictureChrome.display(screen)
        let corner = PictureInPictureThrow.corner(for: aim, velocity: velocity, in: display.visible)
        // On another display it takes the same share of its width, as a mouse drag there does;
        // `aim` has the size the swipe began with, whatever Chromium cut it to on the way.
        let size = PictureInPictureLayout.size(aim.size, movedFrom: from, onto: display)
        let end = PictureInPictureLayout.frame(in: corner, size: size, on: display)
        CraLog.note("pip: swipe to \(corner.rawValue) at \(Int(hypot(velocity.dx, velocity.dy))) pt/s")
        if size != target.frame.size {
            let f = target.frame
            give(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height), to: target)
        }
        let origin = target.frame.origin
        // At an edge, the fingers may still be fast even though the window is already
        // close to its destination. Keep that speed from carrying it past the corner.
        func approach(_ speed: CGFloat, _ distance: CGFloat) -> CGFloat {
            guard speed * distance > 0 else { return 0 }
            return min(abs(speed), abs(distance) * 13) * (distance < 0 ? -1 : 1)
        }
        let entry = CGVector(dx: approach(velocity.dx, end.minX - origin.x),
                             dy: approach(velocity.dy, end.minY - origin.y))
        flight = PictureInPictureFlight(from: origin, velocity: entry, to: end.origin)
        startLink()
    }

    /// Scroll events go to the window under the pointer, so once the window slid out from under
    /// it the fingers moved whatever was behind instead. As in Arc, the pointer hides when the
    /// window starts to move and rides along at its spot in the window (`pointer`, from the
    /// window's origin) until the fingers lift.
    private func carryPointer(to origin: CGPoint, at pointer: CGVector) {
        if !carrying {
            carrying = true
            NSCursor.hide()
        }
        guard let primary = NSScreen.screens.first else { return }
        CGWarpMouseCursorPosition(CGPoint(x: origin.x + pointer.dx, y: primary.frame.maxY - (origin.y + pointer.dy)))
        // A warp holds the pointer's own moves back for a quarter of a second; this lifts the hold.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// The swipe is over: the pointer shows again and the lift is no longer watched for.
    private func releasePointer() {
        liftMonitors.forEach { NSEvent.removeMonitor($0) }
        liftMonitors = []
        guard carrying else { return }
        carrying = false
        NSCursor.unhide()
    }

    #if CRA_PIP_OVERLAY_HARNESS
    // Exercise the real frame updates without depending on WindowServer delivery.
    var drivesPinchFramesManually = false

    func advancePinchFrame(by elapsed: CFTimeInterval) {
        guard let target else { return }
        tickPinchMotion(target, elapsed: elapsed)
    }
    #endif

    private func startLink() {
        #if CRA_PIP_OVERLAY_HARNESS
        if drivesPinchFramesManually { return }
        #endif
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = 0
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = lastTick == 0 ? link.targetTimestamp - link.timestamp : link.timestamp - lastTick
        lastTick = link.timestamp
        guard let target else {
            releasePointer()
            return stopLink()
        }
        if pinchMotion != nil {
            tickPinchMotion(target, elapsed: dt)
            return
        }
        if let s = swipe {
            let origin = s.origin(at: link.timestamp)
            let previous = target.frame.origin
            guard origin != previous else { return }
            target.setFrameOrigin(origin)
            let shown = target.frame.origin
            // An AppKit or Chromium boundary can clamp the requested origin. Keep the
            // pointer over the actual video, and do not hide it for a move that did not occur.
            if shown != previous, let pointer = s.pointer { carryPointer(to: shown, at: pointer) }
            return
        }
        guard var f = flight else { return stopLink() }
        target.setFrameOrigin(f.step(max(dt, 1.0 / 240)))
        flight = f
        if f.isSettled { land() }
    }

    /// Ends a flight where the window is (a new swipe or press catches it mid-air) and keeps the
    /// spot for the next video.
    private func land() {
        guard flight != nil else { return }
        flight = nil
        comingBack = false
        if swipe == nil { stopLink() }
        // The next video opens where this one comes back to, never tucked away.
        if let target { PictureInPictureChrome.shared.remember(tuck?.home ?? target.frame) }
    }
}

/// Lets Cra set the cursor while another app is in front. macOS only takes the frontmost app's
/// cursor, so without this the Picture in Picture window, which floats over every app, shows no
/// resize cursor unless Cra is active. On only while the pointer is over that window. Private
/// WindowServer API (`CGSSetConnectionProperty`, "SetsCursorInBackground"); a no-op if it's gone.
@MainActor
enum BackgroundCursor {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
    private static let calls: (MainConnection, SetProperty)? = {
        let any = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let main = dlsym(any, "CGSMainConnectionID"), let set = dlsym(any, "CGSSetConnectionProperty") else { return nil }
        return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(set, to: SetProperty.self))
    }()
    private static var isAllowed = false

    static func allow(_ on: Bool) {
        guard on != isAllowed, let calls else { return }
        isAllowed = on
        let cid = calls.0()
        _ = calls.1(cid, cid, "SetsCursorInBackground" as CFString, (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }
}
