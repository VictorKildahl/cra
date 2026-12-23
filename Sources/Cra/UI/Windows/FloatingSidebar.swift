import AppKit

/// The panel keeps its backdrop wiring independent of the window's paged view.
@MainActor
protocol FloatingSidebarTint: AnyObject {
    var tintCoverage: String { get }
    func finishMaterialHandoff(to spaceID: UUID)
}

/// Arc's floating sidebar: with the sidebar hidden, touching the window's left
/// edge slides the sidebar in over the page; it leaves when the pointer does.
/// With the sidebar on the right (#464) all of it happens at the right edge instead.
///
/// Pages are separate Chromium child windows stacked above the shell, so a
/// sidebar drawn inside the shell would be covered and the shell never sees the
/// pointer over a page. The sidebar therefore moves into its own child panel
/// (above the page windows) while it floats. The pointer is sampled across
/// windows to decide when the sidebar comes and goes.
@MainActor
final class FloatingSidebarController {
    unowned let shell: ShellView
    unowned let window: NSWindow
    /// Whether the anchored sidebar is hidden right now (floating only makes sense then).
    var sidebarHidden: () -> Bool = { false }
    /// Nothing may send the sidebar away on its own (requestAutomaticHide): a folder's preview beside it
    /// still belongs to it, or the window has no tab (SidebarPresentation.mayRetract, GitHub #483).
    var staysShown: () -> Bool = { false }
    /// The window has no tab and holds the sidebar open (`SidebarPresentation.heldOpen`): a sheet leaves it out (#1977).
    var heldOpen: () -> Bool = { false }
    /// Capture (⇧⌘2) is up over this window's page: the pointer at the edge leaves the sidebar in (#1583).
    var capturing: () -> Bool = { false }
    /// Settings ▸ General ▸ "Floating sidebar outline" (#1277): whether the panel draws its edge line at all.
    var outline: () -> Bool = { true }
    /// Out whatever the pointer does, for a scenario on screen (cra://debug?floatingSidebar=hold), where
    /// the real pointer is somewhere else and the poll would send the sidebar away.
    var heldOut = false
    var palette: () -> SpacePalette
    var tintTransmission: (SpacePalette) -> Double = { _ in 1 }
    /// Whether the browser window is in macOS full screen; the tests stand one in.
    lazy var windowFullScreen: () -> Bool = { [unowned self] in self.window.styleMask.contains(.fullScreen) }
    /// The browser window's corner radius (macOS's, larger than Arc's); the tests stand one in.
    lazy var windowCornerRadius: () -> CGFloat = { [unowned self] in LittleWindow.cornerRadius(of: self.window) }
    /// Called after the panel is attached so the overlay panel can be re-ordered above it.
    var didAttachPanel: (() -> Void)?

    private(set) var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            refreshPointerTracking()
            if !isShown { didHide?() }
        }
    }
    /// It went back (or is going): a ⌃Space reveal is over (#1094).
    var didHide: (() -> Void)?
    /// A completed hide must not take the panel away from a newer reveal or anchor.
    private var transitionGeneration: UInt64 = 0
    private var panel: FloatingSidebarPanel?
    /// The panel the sidebar slides out in, for a scenario's clicks (cra://debug?clickAt=…&target=floating).
    var panelWindow: NSWindow? { panel }
    /// The sidebar's shadow, in a panel of its own under the sidebar's that lets clicks through. The
    /// sidebar panel's window shadow drew a hard outline round it; Arc has only the soft shadow (#293).
    private var shadowPanel: NSPanel?
    private let shadowView = NSView()
    private let shadowCutout = CAShapeLayer()
    /// The window's rounded outline, one per panel: a child window isn't clipped by its parent (#341).
    private let panelClip = CALayer()
    private let shadowClip = CALayer()
    /// The pointer's wait in the reveal strip (#293).
    private var dwell = FloatingSidebarRevealDwell()
    /// Where the pointer rested when the sidebar went away without it moving (#635): the strip brings
    /// nothing out until the pointer moves from there (FloatingSidebarStillPointer).
    private(set) var stillPointer: CGPoint?
    /// The pointer's way out past the window's left edge, and its wait there (#350).
    private var offEdge = FloatingSidebarOffEdge()
    /// The clock the wait runs on; the tests stand one in.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The strip's wait (`FloatingSidebarGeometry.revealWait`): Arc's, or none when the setting says so (#1229).
    var revealWait: () -> TimeInterval = { FloatingSidebarGeometry.revealDwell }
    /// The mouse buttons held now (a held button keeps the sidebar out, as for a drag). Tests set it: the real one is
    /// whatever another app or test on the Mac is pressing.
    var pressedMouseButtons: () -> Int = { NSEvent.pressedMouseButtons }
    /// Cra is the app in front (or this window has the keys, as it comes forward); the tests stand one in.
    lazy var craInFront: () -> Bool = { [unowned self] in NSApp.isActive || self.window.isKeyWindow }
    /// The sidebar's rounded body; it slides inside the panel (see `panelFrame`).
    private let slider = NSView()
    private let blur = NSVisualEffectView()
    private let lift = NSView()
    private let opaqueCover = NSView()
    /// The docked sidebar's ground under a one-colour space or a dark gradient on macOS Dark (#1304).
    private let ground = FloatingSidebarGround()
    private let makeBackground: () -> NSView
    private var gradientHost: NSView?
    private(set) var trafficLights: FloatingTrafficLights?
    /// The floating sidebar's right edge drags its width, like the anchored sidebar's handle.
    private let resizeHandle = ResizeHandleView()

    enum Metrics {
        /// Arc's hide, fitted the same way: 0.1 s on (0.14, 0, 0.53, 1), a soft start.
        static let hideDuration: TimeInterval = 0.102
        static let hideCurve: (Float, Float, Float, Float) = (0.14, 0, 0.53, 1)
        /// Arc's floating sidebar shadow (2x still, #293): a tight band, ~7 % darker for 4–5 pt past the
        /// edge, ~1.5 % at 6 pt, nothing from ~8 pt, the same on every side. Fitted as a shadow of the
        /// sidebar grown by 5 pt with a 1.5 pt Gaussian edge (shadowRadius 3).
        static let shadowRadius: CGFloat = 3
        static let shadowSpread: CGFloat = 5
        static let shadowOpacity: Float = 0.07
        /// How long the first frames of a reveal take to reach the screen (#293, 120 fps: ~25 ms).
        static let firstFrameDelay: CFTimeInterval = 0.025
        /// Room round the sidebar for its shadow in the shadow panel.
        static let shadowPad: CGFloat = 16
        /// Inside the sidebar's edge: the panel ends there, so the strip cannot straddle it.
        static let resizeHandleWidth: CGFloat = 6
    }

    init(shell: ShellView, window: NSWindow, palette: @escaping () -> SpacePalette, makeBackground: @escaping () -> NSView) {
        self.shell = shell
        self.window = window
        self.palette = palette
        self.makeBackground = makeBackground
        // macOS 27 rounds a window's corner more by a rounded screen corner: a sidebar that is out follows it (#2275).
        shell.onWindowCornersChange = { [weak self] in
            guard let self, self.panel != nil else { return }
            self.placeShadow()
        }
    }

    deinit {
        poll?.invalidate()
        dwellEnd?.invalidate()
        backgroundMonitors.forEach(NSEvent.removeMonitor)
        activation.forEach(NotificationCenter.default.removeObserver)
        panelMoves.forEach(NotificationCenter.default.removeObserver)
        displayOptions.map(NotificationCenter.default.removeObserver)
        sheetObservers.forEach(NotificationCenter.default.removeObserver)
    }

    private var poll: Timer?
    /// One look at the pointer when the strip's wait is over (#1229).
    private var dwellEnd: Timer?
    private var dwellEndDue: TimeInterval?
    /// Tests: when the look at the wait's end is due, and its timer's tolerance (#1229).
    var debugDwellEnd: (fire: Date, tolerance: TimeInterval)? { dwellEnd.map { ($0.fireDate, $0.tolerance) } }
    private var backgroundMonitors: [Any] = []
    private var activation: [NSObjectProtocol] = []
    /// Either panel moved or resized while on the window: the shadow and the window's outline follow (#550).
    private var panelMoves: [NSObjectProtocol] = []

    private func followMoves(of p: NSWindow) {
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            panelMoves.append(NotificationCenter.default.addObserver(forName: name, object: p, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.panelMoved() }
            })
        }
    }

    private func panelMoved() {
        // While it docks the shadow stays put and fades; staging places it before the panels attach.
        guard dock == nil, let p = panel, attached(p) else { return }
        clipToWindow()
        placeShadow()
    }
    /// Reduce transparency changes the panel's lift (GitHub #156).
    private var displayOptions: NSObjectProtocol?

    /// Chromium's child windows cover the shell, so its tracking areas miss some moves: the app's mouse events
    /// (a local monitor, and a global one for the pointer over other apps' windows) bring each move instead. A
    /// timer looks 30 times a second only while the pointer waits at the edge, where a resting pointer sends
    /// nothing. In front, activation and window moves check a still pointer; a slow timer catches missed events.
    /// A continuous 30 Hz timer was most of the run loop's background wake-ups (#136), and in front, with the
    /// sidebar hidden, most of the browser process's wake-ups (#1068).
    func install() {
        guard activation.isEmpty else { return }
        let center = NotificationCenter.default
        activation = [(NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false)].map { name, on in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.appActive = on
                    self?.refreshPointerTracking()
                    if on { self?.checkRestingPointer() } else { self?.resignedActive() }
                }
            }
        }
        activation.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPointerTracking() }
        })
        appActive = NSApp.isActive
        refreshPointerTracking()
        displayOptions = NotificationCenter.default.addObserver(
            forName: ReduceTransparency.changed, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBackdrop() }
        }
        // A sheet on the window dims the sidebar and holds its clicks, as Arc's in-window sidebar is (#1519).
        sheetObservers = [(NSWindow.willBeginSheetNotification, true), (NSWindow.didEndSheetNotification, false)].map { name, up in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sheetUp = up
                    if up { self?.sheetBegan = CACurrentMediaTime() }
                    self?.refreshSheetCover(animated: true)
                    guard up else { return }
                    // One of Cra's dialogs says at once where it was asked from; any other sheet is read once hung.
                    if let asked = SheetBeginning.askedFromSidebar {
                        self?.sheetCameUp(askedFromSidebar: asked)
                    } else {
                        DispatchQueue.main.async { self?.sheetCameUp(askedFromSidebar: nil) }
                    }
                }
            }
        }
    }

    private var sheetObservers: [NSObjectProtocol] = []

    /// A sheet is coming up on the window: one not asked from the sidebar, such as ⌘Q's, sends the floating sidebar away
    /// as Arc's goes, and the scrim covers the window (#1841). A dialog of Cra's says where it was asked from as it starts
    /// to slide in, so the sidebar goes then: on the run loop's next turn it waited out the whole slide (ikoshura).
    private func sheetCameUp(askedFromSidebar known: Bool?) {
        guard sheetUp, isShown else { return }
        let askedFromSidebar = known ?? (window.attachedSheet as? SidebarAskedSheet)?.askedFromSidebar ?? false
        guard FloatingSidebarUnderSheet.hidesSidebar(askedFromSidebar: askedFromSidebar, heldOpen: heldOpen()) else {
            CraLog.note("floating sidebar sheet: stays asked=\(askedFromSidebar ? 1 : 0) held=\(heldOpen() ? 1 : 0)")
            return
        }
        CraLog.note(String(format: "floating sidebar sheet: away after=%.0fms", (CACurrentMediaTime() - sheetBegan) * 1000))
        hide(animated: true)
    }
    /// When the last sheet began to come up, for the scenario's readout of how long the sidebar waited (#1841).
    private var sheetBegan: CFTimeInterval = 0
    /// A sheet hangs on the browser window: from its willBegin to its didEnd (#1519).
    private(set) var sheetUp = false
    /// Over the sidebar while a sheet is up: macOS's dim, and it takes the clicks (#1519).
    private let sheetCover = SheetCoverView()

    /// Lays the cover over the sidebar, or takes it away, for the sheet and the sidebar as they are now.
    private func refreshSheetCover(animated: Bool) {
        let covers = FloatingSidebarUnderSheet.covers(sheetOpen: sheetUp, sidebarDetached: shell.sidebarDetached)
        if covers {
            let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let dim = FloatingSidebarUnderSheet.dim(dark: dark)
            sheetCover.layer?.backgroundColor = NSColor(white: dim.white, alpha: dim.alpha).cgColor
            if sheetCover.superview !== slider || slider.subviews.last !== sheetCover {
                sheetCover.frame = slider.bounds
                slider.addSubview(sheetCover, positioned: .above, relativeTo: nil)
            }
        }
        guard covers != sheetCover.covering else { return }
        sheetCover.covering = covers
        dimEdge(animated: animated)
        if covers { sheetCover.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? FloatingSidebarUnderSheet.fade : 0
            sheetCover.animator().alphaValue = covers ? 1 : 0
        }
    }

    /// The outline's white: the panel layer's border draws over the cover, so under a sheet it takes the grey white turns
    /// to under the dim, as the rest of the sidebar does (#1841, ikoshura).
    private var edgeWhite: Double {
        guard sheetCover.covering else { return 1 }
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return FloatingSidebarUnderSheet.dimmedEdgeWhite(dark: dark)
    }

    /// Moves the outline to its white or its dimmed grey, keeping its alpha, alongside the cover's fade.
    private func dimEdge(animated: Bool) {
        guard let layer = slider.layer, let current = layer.borderColor else { return }
        let target = NSColor(white: edgeWhite, alpha: current.alpha).cgColor
        if animated {
            let fade = CABasicAnimation(keyPath: "borderColor")
            fade.fromValue = layer.presentation()?.borderColor ?? current
            fade.toValue = target
            fade.duration = FloatingSidebarUnderSheet.fade
            layer.add(fade, forKey: "sheetEdge")
            for arc in edgeArcs { arc.add(fade, forKey: "sheetEdge") }
        }
        layer.borderColor = target
        for arc in edgeArcs { arc.borderColor = target }
    }

    /// For a scenario: the cover as it stands and what a click at the sidebar's middle reaches (#1519).
    var sheetCoverReadout: String {
        let alpha = sheetCover.covering ? (sheetCover.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? 0) : 0
        var hit = "none"
        if let panel, let body = self.content(of: panel) {
            let middle = slider.convert(NSPoint(x: slider.bounds.midX, y: slider.bounds.midY), to: body.superview)
            hit = body.hitTest(middle).map { $0 === sheetCover ? "cover" : "sidebar" } ?? "none"
        }
        // The outline's grey: white while nothing covers the sidebar, dimmed with it under a sheet (#1841).
        let edge = slider.layer?.borderColor?.components?.first ?? 1
        return "cover=\(sheetCover.covering ? "on" : "off") alpha=\(String(format: "%.2f", alpha)) hit=\(hit) "
            + "edge=\(String(format: "%.2f", edge))"
    }

    /// Whether Cra is the active app, as the activation notifications last said.
    private var appActive = false

    private func refreshPointerTracking() {
        guard !activation.isEmpty else { return }
        let needsPointer = isShown || sidebarHidden()
        let seen = window.occlusionState.contains(.visible) || pointerOverWindow != nil || debugRestingPointer != nil
        // Covered, minimised, on another Space or hidden, every sample is dropped (`pointerMoved`), and with the global
        // monitor each move of the mouse in another app woke Cra for one. The occlusion observer puts them back.
        setPointerMonitoring(needsPointer && seen)
        if !seen, staged || waitingAtEdge { cancelEdgeWait() }
        // Keep the old beat for dismissals (a menu's hold can expire without a move) or a missing monitor.
        let backstop = isShown || backgroundMonitors.count < 2 ? 0.25 : Self.backstopPoll
        let watch = appActive && seen
        setPolling(needsPointer && (watch || waitingAtEdge), every: waitingAtEdge ? Self.edgePoll : backstop)
    }

    static let edgePoll: TimeInterval = 1.0 / 30
    static let backstopPoll: TimeInterval = 0.5

    /// A window can come forward or move under the pointer without a mouse event.
    private func checkRestingPointer() {
        guard appActive, !isShown, poll != nil else { return }
        pointerMoved()
    }

    private func setPointerMonitoring(_ on: Bool) {
        if !on {
            backgroundMonitors.forEach(NSEvent.removeMonitor)
            backgroundMonitors.removeAll()
            return
        }
        guard backgroundMonitors.isEmpty else { return }
        // Inactive windows can still get mouse events, such as releases from a drag.
        // The global monitor sees only events sent to other apps.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp, .rightMouseUp, .otherMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) {
            backgroundMonitors.append(monitor)
        }
        // Cra's own drags too (a selection pulled to the edge), which the 30 Hz timer used to see in front.
        let local = mask.union([.leftMouseDragged, .rightMouseDragged, .otherMouseDragged])
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: local, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) {
            backgroundMonitors.append(monitor)
        }
    }

    private func setPolling(_ on: Bool, every interval: TimeInterval) {
        guard on != (poll != nil) || (on && poll?.timeInterval != interval) else { return }
        poll?.invalidate()
        poll = nil
        guard on else { return }
        // Fired on the main run loop, so no hop to the main actor: one wake-up per tick, not two.
        poll = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        // The slow beat only catches what the events missed: macOS may join it with other wake-ups.
        poll?.tolerance = interval > Self.edgePoll ? interval / 4 : min(0.01, interval / 4)
    }

    /// Whether the timer is sampling the pointer.
    var isPolling: Bool { poll != nil }
    /// The timer's beat, nil while it is off.
    var pollInterval: TimeInterval? { poll?.timeInterval }
    /// Whether mouse events bring the pointer's moves.
    var isMonitoringPointer: Bool { !backgroundMonitors.isEmpty }

    /// The anchored sidebar was shown or hidden, or a page entered or left full screen.
    func sidebarVisibilityChanged() {
        if waitingAtEdge && !sidebarHidden() { cancelEdgeWait() }
        refreshPointerTracking()
    }

    /// One look at the pointer now, moved or not: a ⌃Space reveal's hold has run out, and a still pointer over the
    /// page sends no event to look at (#1094).
    func lookAtPointer() { pointerMoved() }

    private func pointerMoved() {
        let onScreen = pointerOverWindow != nil || debugRestingPointer != nil || (window.isOnActiveSpace && window.occlusionState.contains(.visible))
        guard window.isVisible, !NSApp.isHidden, onScreen else {
            if staged || waitingAtEdge { cancelEdgeWait() }
            return
        }
        let screenPoint = mouseLocation
        pointerSample(at: shell.convert(window.convertPoint(fromScreen: screenPoint), from: nil),
                      isOverWindow: pointerHitsWindow(at: screenPoint), coveredBy: coverName(at: screenPoint))
    }

    /// Whether the pointer at a screen point is over this window; the tests stand one in for a window off every screen.
    var pointerOverWindow: ((CGPoint) -> Bool)?

    /// The window server's topmost window at a screen point below a window number (0: all of them); the tests stand in
    /// a stack of their own.
    var windowNumberAt: (CGPoint, Int) -> Int = { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: $1) }
    /// Whether a window number is the Dock's bar; the tests stand one in.
    var isDockBar: (Int) -> Bool = FloatingSidebarController.isDockBar
    /// Another app's window by its number: its owner, its layer, and whether the Dock owns it; the tests stand one in.
    var windowLayer: (Int) -> (owner: String, layer: Int, dock: Bool)? = FloatingSidebarController.windowLayer

    private func pointerHitsWindow(at screenPoint: CGPoint) -> Bool {
        if let pointerOverWindow { return pointerOverWindow(screenPoint) }
        return owns(NSApp.window(withWindowNumber: coverNumber(at: screenPoint)))
    }

    /// The window that decides at a screen point. AppKit accounts for windows of other apps and panels that let clicks
    /// through. The Dock's bar is seen through (#1528): with the Dock hidden on the sidebar's side, the push to the edge
    /// brings it up over the strip, and Arc's sidebar comes out under it. Cra's own windows stop the walk before the
    /// window server is asked about them.
    /// In full screen, another app's window on the floating layer or above lets the edge under it decide too (#2001).
    private func coverNumber(at screenPoint: CGPoint) -> Int {
        let fullScreen = windowFullScreen()
        return FloatingSidebarCover.cover(top: windowNumberAt(screenPoint, 0),
                                          below: { [windowNumberAt] in windowNumberAt(screenPoint, $0) },
                                          seesThrough: { [isDockBar, windowLayer] n in
            guard NSApp.window(withWindowNumber: n) == nil else { return false }
            if isDockBar(n) { return true }
            guard fullScreen, let w = windowLayer(n) else { return false }
            return FloatingSidebarCover.seesThroughInFullScreen(ownedByDock: w.dock, layer: w.layer)
        })
    }

    /// What covers the edge at a screen point, for the log (#2001): one of Cra's own windows by its kind, another app's
    /// by its owner and layer (neither needs screen recording permission; no window titles).
    private func coverName(at screenPoint: CGPoint) -> String {
        if pointerOverWindow != nil { return "a test's window" }
        let number = coverNumber(at: screenPoint)
        if let w = NSApp.window(withWindowNumber: number) {
            return "Cra's \(type(of: w)) (level \(w.level.rawValue)\(w.parent == nil ? ", no parent" : ""))"
        }
        guard let w = windowLayer(number) else { return number > 0 ? "window \(number), owner unknown" : "no window" }
        return "\(w.owner) (layer \(w.layer))"
    }

    private static var cachedDockPID: (pid: pid_t?, at: TimeInterval) = (nil, -.infinity)

    /// Whether a window is the Dock's bar: the Dock's, on the Dock's layer. Its owner and layer need no screen
    /// recording permission.
    static func isDockBar(_ number: Int) -> Bool {
        guard let w = windowLayer(number) else { return false }
        return FloatingSidebarCover.seesThrough(ownedByDock: w.dock, layer: w.layer)
    }

    /// A window's owner, layer and whether the Dock owns it, from the window server: none of it needs screen recording
    /// permission, and no window titles.
    static func windowLayer(_ number: Int) -> (owner: String, layer: Int, dock: Bool)? {
        guard number > 0,
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let layer = info[kCGWindowLayer as String] as? Int else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if now - cachedDockPID.at > 30 {
            cachedDockPID = (NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier, now)
        }
        return (info[kCGWindowOwnerName as String] as? String ?? "another app", layer, pid == cachedDockPID.pid)
    }

    /// One look at the pointer, in the shell's coordinates: the poll's, wherever the pointer is on
    /// screen (the tests stand one in).
    func pointerSample(at p: CGPoint, isOverWindow: @autoclosure () -> Bool = true,
                       coveredBy: @autoclosure () -> String = "another window") {
        guard isShown || sidebarHidden() else { return }
        if !isShown, pointerStillThere(p) { noteEdge(at: p, .waitsForMove); return }
        if !isShown, !pointerMayReveal() { noteEdge(at: p, .busy); return }
        if !isShown {
            let t = now()
            let focused = isKey
            let geometric = FloatingSidebarGeometry.shouldReveal(at: p, in: shell.bounds, edgeToEdge: shell.fillsWindow, side: side,
                                                                 pageMargin: shell.pageMargin)
            let inside = shell.bounds.contains(p)
            let over = geometric && inside ? isOverWindow() : true
            let inStrip = geometric && (inside ? over : focused)
            noteEdge(at: p, geometric && !over ? .covered(by: coveredBy()) : nil, inStrip: geometric)
            // The key window also reveals when the pointer is thrown past its edge (#350).
            let off: FloatingSidebarOffEdge.Step
            if focused {
                off = offEdge.sample(p, in: shell.bounds, sidebarWidth: shell.sidebarWidth, side: side, at: t)
            } else {
                offEdge.reset()
                off = .away
            }
            dwell.wait = revealWait()
            let stripOver = dwell.sample(inStrip: inStrip, at: t)
            wait(atEdge: inStrip || off != .away, over: stripOver || off == .reveal,
                 why: stripOver ? "the edge strip" : "past the window's edge", at: p)
        } else {
            let buttons = pressedMouseButtons()
            if FloatingSidebarGeometry.shouldHide(at: p, in: shell.bounds, sidebarWidth: shell.sidebarWidth,
                                                  pressedMouseButtons: buttons, edgeToEdge: shell.fillsWindow,
                                                  side: side, pageMargin: shell.pageMargin)
                || (buttons == 0 && !isKey && !isOverWindow()) {
                requestAutomaticHide()
            }
        }
    }

    /// Why the pushes to the edge bring nothing out, once a push (#2001).
    private var edgeNote = FloatingSidebarEdgeNote()
    /// The last reason said (the tests read it).
    private(set) var lastEdgeNote: String?

    private func noteEdge(at p: CGPoint, _ block: FloatingSidebarEdgeNote.Block?, inStrip: Bool? = nil) {
        let strip = inStrip ?? FloatingSidebarGeometry.shouldReveal(at: p, in: shell.bounds, edgeToEdge: shell.fillsWindow,
                                                                    side: side, pageMargin: shell.pageMargin)
        if let said = edgeNote.sample(inStrip: strip, block: block) {
            lastEdgeNote = said.text
            CraLog.note("floating sidebar stays in at the edge: \(said.text), pointer at \(Int(p.x)),\(Int(p.y))")
        }
    }

    /// The sidebar would go on its own: the pointer moved away (the poll, or the shell's own tracking) or
    /// another app came to the front. It goes unless something keeps it out. The sidebar button and the
    /// window's own actions call `hide` and don't ask.
    func requestAutomaticHide() {
        guard isShown, panel?.keepsSidebarForSpaceMenu(at: now()) != true, !staysShown(), !heldOut else { return }
        hide(animated: true)
    }

    /// When Cra stops being the active app, a sidebar held open by the
    /// pointer beside the window goes now, as in Arc 1.172.2 (11 Nov 2026, #350: out with
    /// the pointer 100 pt left of the window, another app activated, back in 85 ms later). Over the
    /// window it stays as it did.
    func resignedActive(pointerAt p: CGPoint) {
        guard !shell.bounds.contains(p) else { return }
        requestAutomaticHide()
    }

    private func resignedActive() {
        resignedActive(pointerAt: shell.convert(window.convertPoint(fromScreen: mouseLocation), from: nil))
    }

    /// The shell saw the pointer move in the strip: a sample toward the same wait as the poll's, so a
    /// moving pointer can't skip it (#293).
    func edgeHovered() {
        guard !isShown, sidebarHidden(), isKey, !pointerStillThere(pointerInShell), pointerMayReveal() else { return }
        edgeSample(inStrip: true)
    }

    /// Whether the pointer may bring the sidebar out now; while it may not, a wait at the edge starts over (#1583).
    private func pointerMayReveal() -> Bool {
        if FloatingSidebarGeometry.pointerMayReveal(capturing: capturing(), sheetOpen: sheetUp) { return true }
        cancelEdgeWait()
        return false
    }

    /// The sidebar went away with no move of the pointer (a swipe out of the Library, ⇧⌘L or Esc out of a
    /// Library a hidden sidebar opened; #635): the strip under a resting pointer waits for it to move.
    func waitForPointerToMove(from p: CGPoint? = nil) {
        stillPointer = p ?? pointerInShell
        cancelEdgeWait()
    }

    private func cancelEdgeWait() {
        waitingAtEdge = false
        dwell.reset()
        offEdge.reset()
        if staged { unstage() }
    }

    /// Scenarios (#635): as if the pointer had moved since.
    func debugPointerMoved() { stillPointer = nil }

    /// Whether the pointer is still where it rested when the sidebar went away (and the strip waits).
    private func pointerStillThere(_ p: CGPoint) -> Bool {
        guard let still = stillPointer else { return false }
        if FloatingSidebarStillPointer.moved(from: still, to: p) { stillPointer = nil; return false }
        return true
    }

    private var pointerInShell: CGPoint { shell.convert(window.convertPoint(fromScreen: mouseLocation), from: nil) }

    /// Scenarios (`cra://debug?floatingSidebar=restPointer`, #635): the pointer, in screen points, rests where it was then,
    /// whatever the Mac's own mouse does, so a hand on it during a run doesn't stand in for the move a scenario means.
    var debugRestingPointer: CGPoint?

    /// The pointer arrives in the edge strip and rests there, as a hand that pushes it to the edge (#1229): one look
    /// now, as its last move would bring, then nothing but the timer. The window counts as uncovered there, whatever
    /// other app is in front during a scenario (the tests cover a covered edge, #82). Returns whether the window
    /// server put this window under that point.
    @discardableResult
    func debugRestAtEdge() -> Bool {
        let b = shell.bounds
        let p = CGPoint(x: side == .left ? b.minX + 2 : b.maxX - 2, y: b.midY)
        let screenPoint = window.convertPoint(toScreen: shell.convert(p, to: nil))
        pointerOverWindow = nil
        let uncovered = pointerHitsWindow(at: screenPoint)
        pointerOverWindow = { _ in true }
        debugRestingPointer = screenPoint
        pointerMoved()
        return uncovered
    }
    /// Where the pointer is, in screen points: the Mac's, or the one a scenario rests (`debugRestingPointer`).
    private var mouseLocation: CGPoint { debugRestingPointer ?? NSEvent.mouseLocation }
    /// Where the pointer is for the sidebar's decisions (a ⌃Space reveal's hold, #1094).
    var pointer: CGPoint { mouseLocation }

    /// The shell saw the pointer leave the sidebar over the window itself, where no page window takes
    /// the pointer (an empty window, GitHub #483).
    func edgeLeft() { requestAutomaticHide() }

    /// Docking a floating sidebar in place, on the window's own slide as its clock
    /// (ShellView.animateSidebar's `alongside` and `completion`): the panel grows from where the sidebar
    /// floats to the docked place while its corners square and its shadow fades, and `finishDock` hands
    /// the sidebar back to the window, where it then looks the same. Swapped out in one frame instead, the
    /// panel's body, corners and shadow went at once and the sidebar jumped by the floating margin.
    private var dock: (from: NSRect, to: NSRect, corner: CGFloat, generation: UInt64)?
    /// In the window: the window's lights stood in the floating sidebar's corner when docking began; they go home with it.
    private var dockLightsShift: CGSize?

    func beginDock() -> Bool {
        guard isShown, let p = panel, attached(p) else { return false }
        isShown = false
        staged = false
        waitingAtEdge = false
        revealRoom = 0
        dwell.reset()
        offEdge.reset()
        transitionGeneration &+= 1
        dockLightsShift = (window as? FloatingLightsWindow)?.floatingLightsShift
        let dockedInShell = shell.frames(sidebarVisible: true, floating: false, fullscreen: shell.contentFullscreen,
                                         width: shell.sidebarWidth).sidebar
        let docked = window.convertToScreen(shell.convert(dockedInShell, to: nil))
        let current = p.convertToScreen(slider.frame)
        // One panel holds both places, so each frame only moves the sidebar inside it.
        let room = current.union(docked).intersection(window.frame)
        let from = current.offsetBy(dx: -room.minX, dy: -room.minY)
        // Set first: the shadow stays where it is while it fades, not re-placed by the panel's resize.
        dock = (from, docked.offsetBy(dx: -room.minX, dy: -room.minY), cornerRadius, transitionGeneration)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stopSlide()
        p.setFrame(room, display: false)
        clipToWindow()
        slider.frame = from
        CATransaction.commit()
        return true
    }

    func dockProgress(_ progress: Double) {
        guard let d = dock, d.generation == transitionGeneration else { return }
        let k = CGFloat(min(max(progress, 0), 1))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * k }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = NSRect(x: mix(d.from.minX, d.to.minX), y: mix(d.from.minY, d.to.minY),
                              width: mix(d.from.width, d.to.width), height: mix(d.from.height, d.to.height))
        roundSlider(d.corner * (1 - k), radii: nil)
        CATransaction.commit()
        shadowPanel?.alphaValue = 1 - k
        if let s = dockLightsShift, let w = window as? FloatingLightsWindow {
            w.floatingLightsShift = k >= 1 ? nil : CGSize(width: s.width * (1 - k), height: s.height * (1 - k))
        }
    }

    /// Whether it handed the sidebar back docked: false when another transition took it over meanwhile.
    @discardableResult
    func finishDock() -> Bool {
        guard let d = dock else { return false }
        dock = nil
        // In the window: docked, the lights are the window's own again, in their own spot.
        if dockLightsShift != nil, !isShown { (window as? FloatingLightsWindow)?.floatingLightsShift = nil }
        dockLightsShift = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        roundSlider(cornerRadius, radii: cornerRadii)
        CATransaction.commit()
        shadowPanel?.alphaValue = 1
        // Hidden or shown again while it docked: that transition owns the sidebar now.
        guard d.generation == transitionGeneration else { return false }
        detachPanels()
        reattach(floating: false)
        return true
    }

    /// The Library rides under the floating sidebar as it backs away. Leave room for the shadow
    /// to clear the edge before the panels are detached.
    func retreatForLibrary(reveal: CGFloat, libraryWidth: CGFloat) {
        guard isShown, panel != nil, dock == nil else { return }
        var f = slideFrame(shown: true)
        let hideTravel = abs(f.minX - slideFrame(shown: false).minX) + Metrics.shadowPad
        let distance = LibrarySwipe.floatingRetreat(reveal: reveal, library: libraryWidth, hideTravel: hideTravel)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stopSlide()
        f.origin.x += side == .right ? distance : -distance
        slider.frame = f
        CATransaction.commit()
        placeShadow()
        // The window's own lights, the card's stand-ins in the window, are the Library's while it comes in: the Library
        // swipe places them in its rail (#1323). Back to the card when the swipe goes back.
        // The card keeps its own copies meanwhile, as each panel had its own set (#1323).
        if usesWindowLights, let lights = trafficLights {
            let library = reveal > 0 && !windowFullScreen()
            if lights.isHidden == library { lights.isHidden = !library }
            if library { (window as? FloatingLightsWindow)?.floatingLightsShift = nil; return }
        }
        showWindowLights(true, back: distance)
    }

    /// How far it has gone back, for a scenario.
    var retreatReadout: Int {
        guard isShown, panel != nil else { return 0 }
        return Int(abs(slideFrame(shown: true).minX - slider.frame.minX).rounded())
    }

    /// An empty window's hidden sidebar is held open (SidebarPresentation.heldOpen, GitHub #483): it comes
    /// out straight to its floating place, without the edge reveal's spring, as Arc's does when the window
    /// has no tab. The hover reveal is `show`.
    func showInPlace() {
        guard !isShown, sidebarHidden() else { return }
        if !shell.sidebarDetached { stage() }
        isShown = true
        staged = false
        waitingAtEdge = false
        dwell.reset()
        offEdge.reset()
        transitionGeneration &+= 1
        panel?.ignoresMouseEvents = false
        showWindowLights(true)
        setRevealRoom(0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Back out of a hide still sliding (a tab opened, then the window was empty again): its slide
        // would keep drawing from where it was and snap back.
        stopSlide()
        slider.frame = slideFrame(shown: true)
        CATransaction.commit()
        placeShadow()
        // Out at once, so the base only covers the capture's first frame (#1608, #1689).
        ground.holdBase()
        ground.releaseBase()
    }

    /// One look at the pointer while the sidebar is in. Arriving in the strip stages the sidebar (in its
    /// panel, tucked out of sight), so the costly part of a reveal happens during the wait: done at the
    /// reveal, it held the first frame back ~90 ms. Leaving before the wait is over puts it back.
    func edgeSample(inStrip: Bool) {
        // The wait runs from the sample, not from after the staging: that takes ~90 ms on the main thread.
        dwell.wait = revealWait()
        wait(atEdge: inStrip, over: dwell.sample(inStrip: inStrip, at: now()), why: "the edge strip", at: pointerInShell)
    }

    /// The pointer is at the edge (in the strip, or thrown past it) or not, and its wait is over or not.
    private func wait(atEdge: Bool, over: Bool, why: String, at p: CGPoint) {
        guard !isShown else { return }
        waitingAtEdge = atEdge && !over
        if atEdge, !shell.sidebarDetached { stage() }
        if !atEdge, staged { unstage() }
        if over {
            // How long the strip's wait took, for cra.log: 0.1 s and a hair, not the timer's next look (#1229).
            let waited = dwell.since.map { ", waited \(Int(((now() - $0) * 1000).rounded())) ms" } ?? ""
            show(why: "\(why), pointer at \(Int(p.x)),\(Int(p.y))\(waited)")
        }
        lookWhenTheWaitEnds()
    }

    /// The strip's wait ends between two of the timer's looks, up to ~43 ms before the next with its tolerance, and a
    /// pointer resting in the strip sends nothing in between: look once when it ends, as Arc reacts (#1229).
    private func lookWhenTheWaitEnds() {
        guard !activation.isEmpty, waitingAtEdge, let due = dwell.due else {
            dwellEnd?.invalidate()
            dwellEnd = nil
            return
        }
        if let dwellEnd, dwellEnd.isValid, dwellEndDue == due { return }
        dwellEnd?.invalidate()
        // A millisecond over, as the timer's clock and `now` aren't the same clock.
        let t = Timer(timeInterval: max(0, due - now()) + 0.001, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dwellEnd = nil
                self?.pointerMoved()
            }
        }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        dwellEnd = t
        dwellEndDue = due
    }

    /// Whether the sidebar waits in its panel, tucked away, for the pointer's wait to end.
    private(set) var staged = false

    /// The pointer is at the edge and its wait isn't over. In the background the timer runs only then, so a
    /// pointer that comes to rest still finishes its wait, staged or not: back at the edge while a hide
    /// still slides, the panel is still out and nothing stages (#936 review).
    private var waitingAtEdge = false {
        didSet {
            if waitingAtEdge != oldValue { refreshPointerTracking() }
            if !waitingAtEdge, dwellEnd != nil { lookWhenTheWaitEnds() }
        }
    }

    /// The app's key window (nil while Cra is inactive); the tests stand one in.
    var keyWindow: () -> NSWindow? = { NSApp.isActive ? NSApp.keyWindow : nil }

    /// A Chromium page, DevTools or floating panel can take keys or receive pointer events
    /// on the browser window's behalf.
    private func owns(_ child: NSWindow?) -> Bool {
        var w = child
        while let c = w, c !== window { w = c.parent }
        return w != nil
    }

    var isKey: Bool { owns(keyWindow()) }

    private var side: SidebarSide { shell.sidebarSide }

    /// The sidebar's floating frame on screen, from the shell's layout.
    private var targetFrame: NSRect {
        let f = shell.frames(sidebarVisible: false, floating: true, fullscreen: false, width: shell.sidebarWidth).sidebar
        return window.convertToScreen(shell.convert(f, to: nil))
    }

    /// Its corner radius, from the shell's layout too: Arc's 12 pt, or the page card's own where it stands on
    /// the card's edge (a narrow page margin), or less over a card whose corners it would cut inside
    /// (FloatingSidebarGeometry.cornerRadius).
    private var cornerRadius: CGFloat {
        shell.frames(sidebarVisible: false, floating: true, fullscreen: false, width: shell.sidebarWidth).sidebarCorner
    }

    /// Its corners one by one where the window's differ (macOS 27, a window by a rounded screen corner, #2275): the one
    /// resting in a rounder window corner stays concentric with it, as the page card's does (#1819). nil where every corner
    /// is `cornerRadius`, as on every window up to macOS 26.
    private var cornerRadii: WindowCorners? {
        let f = shell.frames(sidebarVisible: false, floating: true, fullscreen: false, width: shell.sidebarWidth)
        return shell.sidebarRadii(for: f.sidebar, uniform: f.sidebarCorner)
    }

    /// Rounds the sidebar: `radii` corner by corner (LayerCorners, as the page card), else `radius` on all four as before.
    private func roundSlider(_ radius: CGFloat, radii: WindowCorners?) {
        guard let layer = slider.layer else { return }
        if radii == nil, !LayerCorners.hasMask(layer) {
            layer.cornerRadius = radius
        } else {
            LayerCorners.apply(layer, radii: radii ?? WindowCorners(uniform: Double(radius)), flipped: slider.isFlipped)
        }
        shownRadii = radii
        syncEdgeArcs()
        syncBackdropCorners()
    }

    /// The blur and the ground's capture are backdrops, which the sidebar's per-corner mask doesn't clip (only its corner
    /// radius, the least of them): at a rounder corner they showed a second, tighter corner under it (#2275). Each gets
    /// the corners itself: the blur as its mask image, the capture as its own mask.
    private func syncBackdropCorners() {
        let r = shownRadii.flatMap { Set([$0.topLeft, $0.topRight, $0.bottomLeft, $0.bottomRight]).count > 1 ? $0 : nil }
        if blurMaskRadii != r {
            blurMaskRadii = r
            blur.maskImage = r.map { Self.cornersMaskImage($0, curve: slider.layer?.cornerCurve ?? .continuous) }
        }
        ground.cornerRadii = r
    }
    private var blurMaskRadii: WindowCorners?

    /// A resizable mask image with `radii`'s corners in `curve` (NSVisualEffectView.maskImage), drawn by Core Animation
    /// as the sidebar's corners are, so the two curves match. `render(in:)` ignores `maskedCorners` (each of the corner
    /// layers LayerCorners masks with came out rounded all round, leaving the middle clear), so each corner is a layer
    /// rounded alike all round, drawn only in its own quarter.
    static func cornersMaskImage(_ radii: WindowCorners, curve: CALayerCornerCurve) -> NSImage {
        let most = CGFloat([radii.topLeft, radii.topRight, radii.bottomLeft, radii.bottomRight].max() ?? 0)
        // A continuous corner's curve meets the edges about 1.53 radii from the corner.
        let cap = ceil(most * 1.53) + 1, side = cap * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // y up: the bottom corners are at minY. Each quarter reaches 1 pt past the middle, so no seam shows.
            let qw = rect.width / 2 + 1, qh = rect.height / 2 + 1
            for (r, maxX, maxY) in [(radii.bottomLeft, false, false), (radii.bottomRight, true, false),
                                    (radii.topLeft, false, true), (radii.topRight, true, true)] {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: maxX ? rect.maxX - qw : rect.minX, y: maxY ? rect.maxY - qh : rect.minY, width: qw, height: qh))
                let shape = CALayer()
                shape.frame = rect
                shape.backgroundColor = NSColor.black.cgColor
                shape.cornerCurve = curve
                shape.cornerRadius = CGFloat(r)
                shape.render(in: ctx)
                ctx.restoreGState()
            }
            return true
        }
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }
    /// The corners the sidebar was last rounded by one by one, nil for one radius.
    private var shownRadii: WindowCorners?
    /// The outline round each corner rounder than the layer's own (`syncEdgeArcs`).
    private var edgeArcs: [CALayer] = []

    /// The outline (Arc's edge, #1219) is the layer's border, drawn at the layer's one radius, the least of its corners;
    /// a rounder corner's mask cuts it away there, out to where that corner's curve meets the edges. In each such corner a
    /// border of its own, rounded only there and with the same curve, shows only over that stretch, so the line runs on
    /// round it. Its colour and width are the layer's, so the outline's setting and its dimming under a sheet hold.
    private func syncEdgeArcs() {
        guard let layer = slider.layer else { return }
        let width = layer.borderWidth, least = layer.cornerRadius
        let rounder: [(CACornerMask, CGFloat)] = shownRadii.map { r in
            let flipped = slider.isFlipped
            return [(flipped ? .layerMinXMinYCorner : .layerMinXMaxYCorner, r.topLeft),
                    (flipped ? .layerMaxXMinYCorner : .layerMaxXMaxYCorner, r.topRight),
                    (flipped ? .layerMinXMaxYCorner : .layerMinXMinYCorner, r.bottomLeft),
                    (flipped ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner, r.bottomRight)]
                .map { ($0.0, CGFloat($0.1)) }.filter { $0.1 > least }
        } ?? []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while edgeArcs.count > (width > 0 ? rounder.count : 0) { edgeArcs.removeLast().removeFromSuperlayer() }
        if width > 0 {
            for (i, (corner, radius)) in rounder.enumerated() {
                if i == edgeArcs.count {
                    let arc = CALayer()
                    arc.zPosition = 10_000
                    arc.mask = CALayer()
                    arc.mask?.backgroundColor = NSColor.black.cgColor
                    edgeArcs.append(arc)
                }
                let arc = edgeArcs[i]
                if arc.superlayer !== layer { layer.addSublayer(arc) }
                arc.frame = layer.bounds
                arc.cornerCurve = layer.cornerCurve
                arc.maskedCorners = corner
                arc.cornerRadius = radius
                arc.borderWidth = width
                arc.borderColor = layer.borderColor
                // A continuous corner's curve meets the edges about 1.53 radii from the corner.
                let b = layer.bounds, side = min(radius * 1.53 + 1, b.width / 2, b.height / 2)
                let maxX = corner.contains(.layerMaxXMinYCorner) || corner.contains(.layerMaxXMaxYCorner)
                let maxY = corner.contains(.layerMinXMaxYCorner) || corner.contains(.layerMaxXMaxYCorner)
                arc.mask?.frame = CGRect(x: maxX ? b.width - side : 0, y: maxY ? b.height - side : 0, width: side, height: side)
            }
        }
        CATransaction.commit()
    }
    /// cra://debug?floatingSidebar=corners: " corners=<tl>,<tr>,<bl>,<br> arcs=<n>" where they differ, else nothing.
    private var cornersByOneReadout: String {
        guard let r = shownRadii else { return "" }
        return " corners=" + [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight].map { String(format: "%.0f", $0) }.joined(separator: ",")
            + " arcs=\(edgeArcs.filter { $0.superlayer != nil }.count)"
            + " backdrops=" + (blur.maskImage != nil && ground.captureRounded ? "rounded" : "square")
    }

    /// The panel reaches from the window's left edge to the sidebar's right edge, so the
    /// sidebar slides in from the window edge and is clipped there (Arc draws it inside
    /// its window), instead of sliding across whatever lies left of the window. Its
    /// corners are cut to the window's rounded ones too (`clipToWindow`). On the right it reaches
    /// from the sidebar's left edge to the window's right one (#464).
    private var panelFrame: NSRect {
        let t = targetFrame, w = window.frame
        let f = side == .right
            ? NSRect(x: t.minX - revealRoom, y: t.minY, width: w.maxX - t.minX + revealRoom, height: t.height)
            : NSRect(x: w.minX, y: t.minY, width: t.maxX - w.minX + revealRoom, height: t.height)
        return f.intersection(w)
    }

    /// Room past the sidebar's resting edge (right of it, left on the right) while the reveal's spring runs: it swings ~4 pt past
    /// (Arc: 274 for 270). A panel that ended at the resting edge cut the sidebar off there while its
    /// shadow swung on (#350). Only for the spring: the panel takes clicks, and this strip is the page's.
    private var revealRoom: CGFloat = 0

    /// The sidebar inside the panel: in place, or tucked out past the window edge.
    private func slideFrame(shown: Bool) -> NSRect {
        // Where the panel is now: a hide drops the reveal's room without resizing it.
        let t = targetFrame, p = panel.map { attached($0) ? $0.frame : panelFrame } ?? panelFrame
        let tucked = side == .right ? p.width : -t.width
        return NSRect(x: shown ? t.minX - p.minX : tucked, y: 0, width: t.width, height: t.height)
    }

    /// The shadow panel: the sidebar panel with room for the shadow right, above and below. It
    /// starts at the window's edge too, so the shadow is clipped there with the sidebar.
    /// Never past the window's frame: what would reach past it is cut off by the window's outline
    /// anyway, and a panel that reached above a window zoomed to the screen lay under the menu bar,
    /// where macOS backs the menu bar over any window beneath it. That hid the browser window's own
    /// shadow and dark outline along its top edge for as long as the sidebar was out (#350).
    private var shadowPanelFrame: NSRect {
        let f = panelFrame, pad = Metrics.shadowPad
        return NSRect(x: side == .right ? f.minX - pad : f.minX, y: f.minY - pad, width: f.width + pad, height: f.height + 2 * pad)
            .intersection(window.frame)
    }

    /// Each panel is clipped to the window's rounded outline. A child window is not clipped by its
    /// parent, so the panels' straight cut at the window's edge left the sidebar sliding in (and its
    /// shadow) square past the window's rounded corners; Arc draws it inside its window, which
    /// clips it there (#341).
    private func clipToWindow() {
        let radius = windowFullScreen() ? 0 : windowCornerRadius()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncHosts()
        for (p, clip) in [(panel as NSPanel?, panelClip), (shadowPanel, shadowClip)] {
            guard let p, let layer = content(of: p)?.layer else { continue }
            clip.backgroundColor = NSColor.black.cgColor
            clip.cornerRadius = radius
            clip.cornerCurve = .continuous
            clip.frame = window.frame.offsetBy(dx: -p.frame.minX, dy: -p.frame.minY)
            if layer.mask !== clip { layer.mask = clip }
        }
        CATransaction.commit()
    }

    private func makeShadowPanel() -> NSPanel {
        let p = FloatingSidebarShadowPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600),
                                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isMovable = false
        p.hidesOnDeactivate = false
        let content = NSView(frame: p.contentRect(forFrameRect: p.frame))
        content.wantsLayer = true
        p.contentView = content
        shadowView.wantsLayer = true
        content.addSubview(shadowView)
        shadowCutout.fillRule = .evenOdd
        followMoves(of: p)
        adoptContent(of: p)
        return p
    }

    /// The shadow follows the sidebar's frame, inside the shadow panel: from where both panels really
    /// are, so a panel moved by anyone but the controller still has the shadow under the sidebar (#550).
    private func placeShadow() {
        syncHosts()
        let s = slider.frame, pad = Metrics.shadowPad
        let sidebarOrigin = panel?.frame.origin ?? panelFrame.origin
        let shadowOrigin = shadowPanel?.frame.origin ?? shadowPanelFrame.origin
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowView.frame = s.offsetBy(dx: sidebarOrigin.x - shadowOrigin.x, dy: sidebarOrigin.y - shadowOrigin.y)
        if let l = shadowView.layer {
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = Metrics.shadowOpacity
            l.shadowRadius = Metrics.shadowRadius
            l.shadowOffset = .zero
            // Only the shadow outside the sidebar: the translucent sidebar must not blur its own shadow.
            l.mask = shadowCutout
        }
        // The sidebar's corners as the shell has them now, and the shadow's round them.
        let corner = cornerRadius, radii = cornerRadii
        roundSlider(corner, radii: radii)
        let each = radii ?? WindowCorners(uniform: Double(corner))
        let body = LayerCorners.path(shadowView.bounds, radii: each, flipped: shadowView.isFlipped)
        let spread = Metrics.shadowSpread
        shadowView.layer?.shadowPath = LayerCorners.path(shadowView.bounds.insetBy(dx: -spread, dy: -spread),
                                                        radii: each.map { $0 + Double(spread) }, flipped: shadowView.isFlipped)
        let room = shadowView.bounds.insetBy(dx: -pad * 2, dy: -pad * 2)
        let cut = CGMutablePath()
        cut.addRect(room)
        cut.addPath(body)
        shadowCutout.frame = shadowView.bounds
        shadowCutout.path = cut
        CATransaction.commit()
    }

    private static let slideKey = "slide"


    /// What slides: the sidebar, its shadow and, drawn in the window, the window's own lights in its top row.
    private var slidingLayers: [CALayer] {
        let lights = usesWindowLights
            ? [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { window.standardWindowButton($0)?.layer } : []
        return ([slider.layer, shadowView.layer] + lights).compactMap { $0 }
    }

    private func stopSlide() {
        for l in slidingLayers { l.removeAnimation(forKey: Self.slideKey) }
    }

    /// Slides the sidebar (and its shadow) in or out from wherever it is on screen now: Arc's spring
    /// in, its eased hide out (#293).
    /// `entering`: the sidebar comes out from tucked away; the spring starts from there a beat late,
    /// because its first frames reach the screen ~2–3 frames after the animation is added, and those
    /// frames of the spring were lost (it appeared 25–40 % out, Arc's first frame is at 1 %).
    private func slide(shown: Bool, entering: Bool = false, completion: @escaping () -> Void) {
        guard let layer = slider.layer else { completion(); return }
        let from = entering ? layer.position.x : (layer.presentation()?.position.x ?? layer.position.x)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = slideFrame(shown: shown)
        CATransaction.commit()
        placeShadow()
        // Its lights go where it goes, and the same animation takes them there.
        showWindowLights(true, back: shown ? 0 : abs(slideFrame(shown: true).minX - slideFrame(shown: false).minX))
        let animation: CABasicAnimation
        if shown {
            // Arc's reveal (CraCore's FloatingSidebarSpring): lands in ~0.115 s, swings ~4 pt past, settles by ~0.25 s.
            let arc = FloatingSidebarSpring.reveal(travel: Double(shell.sidebarWidth + FloatingSidebarGeometry.margin))
            let spring = CASpringAnimation()
            spring.mass = 1
            spring.stiffness = CGFloat(arc.stiffness)
            spring.damping = CGFloat(arc.damping)
            spring.initialVelocity = CGFloat(arc.initialVelocity)
            spring.duration = spring.settlingDuration
            if entering {
                spring.beginTime = CACurrentMediaTime() + Metrics.firstFrameDelay
                spring.fillMode = .backwards
            }
            animation = spring
        } else {
            animation = CABasicAnimation()
            animation.duration = Metrics.hideDuration
            let c = Metrics.hideCurve
            animation.timingFunction = CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
        }
        animation.keyPath = "position.x"
        animation.isAdditive = true
        animation.fromValue = from - layer.position.x
        animation.toValue = 0
        CATransaction.begin()
        let lag = startLightsReadout(shown: shown)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { lag?.end(); completion() } }
        stopSlide()
        // In full screen the lights are the system's, not in the sidebar's row.
        let lightsRide = (window as? FloatingLightsWindow)?.floatingLightsShift != nil
        for l in lightsRide ? slidingLayers : [layer, shadowView.layer].compactMap({ $0 }) { l.add(animation, forKey: Self.slideKey) }
        CATransaction.commit()
    }

    /// Only a scripted Cra (scenarios, CRA_COMMAND_FILE) samples the slide.
    private static let samplesSlide = ProcessInfo.processInfo.environment["CRA_COMMAND_FILE"] != nil

    /// For the floating-sidebar-lights-slide scenario: the most the window's close button, while it shows, is off its spot
    /// in the sliding sidebar's top row, as drawn.
    @MainActor private final class LightsReadout {
        private var timer: Timer?
        private var most: CGFloat = 0, frames = 0
        private let label: String
        init(label: String, off: @escaping () -> CGFloat?) {
            self.label = label
            let timer = Timer(timeInterval: 1.0 / 240, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let by = off() else { return }
                    self.most = max(self.most, abs(by))
                    self.frames += 1
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        func end() {
            timer?.invalidate()
            timer = nil
            CraLog.note("floating sidebar slide \(label): lights off its top row by \(Int(most.rounded())) pt over \(frames) frames")
        }
    }

    private func startLightsReadout(shown: Bool) -> LightsReadout? {
        guard Self.samplesSlide, usesWindowLights else { return nil }
        return LightsReadout(label: shown ? "out" : "in") { [weak self] in
            guard let self, let close = self.window.standardWindowButton(.closeButton), !close.isHidden else { return nil }
            func drawnX(_ v: NSView) -> CGFloat? {
                guard let w = v.window, let l = v.layer else { return nil }
                return w.convertToScreen(v.convert(v.bounds, to: nil)).minX + (l.presentation() ?? l).position.x - l.position.x
            }
            guard let button = drawnX(close), let sidebar = drawnX(self.slider) else { return nil }
            return button - sidebar - CGFloat(TrafficLightLayout.leading)
        }
    }

    /// Other apps' normal windows over `window`, as the window server has them (LittleWindowRaise.othersOver). Harnesses
    /// replace it.
    static var othersOver: (NSWindow) -> Int = { LittleWindowRaise.othersOver($0.windowNumber, in: CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []) }

    /// Both panels on the window, the shadow's under the sidebar's.
    private func attachPanels(_ p: NSPanel, _ s: NSPanel) {
        if Self.inWindow { attachHosts(p, s); return }
        if s.parent !== window { window.addChildWindow(s, ordered: .above) }
        if p.parent !== window { window.addChildWindow(p, ordered: .above) }
        // A window behind another (its sidebar out on hover, #936) keeps its place: a child window ordered to the front
        // takes its window with it, so it came forward before any click (#1081). The window in use orders them to the
        // front as before, where an extension's popup hangs from them, unless another app's window is over it, as a press
        // on Picture in Picture leaves it (#1909).
        if LittleWindowRaise.sidebarPanelsToFront(windowInUse: window.isKeyWindow || window.isMainWindow,
                                                  othersOver: Self.othersOver(window)) {
            s.orderFront(nil)
        } else {
            s.order(.above, relativeTo: window.windowNumber)
        }
        p.order(.above, relativeTo: s.windowNumber)
        trafficLights?.adopt()
        (p as? FloatingSidebarPanel)?.refreshLights()
    }

    /// The shadow's panel and the sidebar's, bottom first, while they are on the window.
    var attachedPanels: [NSWindow] {
        // In the window (CRA_FLAGS=sidebar=window) there are none: ordered in, the empty panels caught every click over the sidebar.
        guard !Self.inWindow, let panel, attached(panel) else { return [] }
        return [shadowPanel, panel].compactMap { $0 }
    }

    private func detachPanels() {
        liftOverPictureInPicture(false)
        if Self.inWindow { detachHosts() }
        for w in [panel, shadowPanel].compactMap({ $0 }) {
            window.removeChildWindow(w)
            w.orderOut(nil)
        }
        // A hidden or redocked panel won't receive the release that settles its Space blend.
        resetGroundSwipe()
    }

    /// The level the panels had before a video coming back from the system's Picture in Picture lifted them (#1844).
    private var levelBeforeLift: NSWindow.Level?
    private var liftResignObserver: NSObjectProtocol?

    /// A video on Safari's engine is coming back from the system's Picture in Picture window (`returning`), or has
    /// come back: the panels go over that window for the moment it grows into the page, then back to their level
    /// (PictureInPictureReturn, #1844). Cra going to the back ends it at once.
    func liftOverPictureInPicture(_ returning: Bool) {
        let normal = levelBeforeLift ?? panel?.level ?? .normal
        let level = NSWindow.Level(rawValue: PictureInPictureReturn.sidebarLevel(
            returning: returning && panel?.parent === window, sidebarOut: isShown,
            appActive: craInFront(), normal: normal.rawValue))
        let lifted = level != normal
        guard lifted != (levelBeforeLift != nil) else { return }
        levelBeforeLift = lifted ? normal : nil
        for w in [shadowPanel, panel].compactMap({ $0 }) { w.level = level }
        if lifted {
            liftResignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.liftOverPictureInPicture(false) }
            }
            CraLog.note("floating sidebar: over Picture in Picture while the video comes back (level \(level.rawValue))")
        } else {
            liftResignObserver.map(NotificationCenter.default.removeObserver)
            liftResignObserver = nil
            CraLog.note("floating sidebar: back to level \(level.rawValue)")
        }
    }

    /// The panel's collection behaviour for its role in full screen (TrafficLightLayout.floatingPanelRole, #1175).
    static func collection(_ behavior: NSWindow.CollectionBehavior, role: TrafficLightLayout.PanelFullScreenRole) -> NSWindow.CollectionBehavior {
        var b = behavior
        switch role {
        case .primary: b.remove(.fullScreenAuxiliary); b.insert(.fullScreenPrimary)
        case .auxiliary: b.remove(.fullScreenPrimary); b.insert(.fullScreenAuxiliary)
        }
        return b
    }

    private func makePanel() -> FloatingSidebarPanel {
        let p = FloatingSidebarPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 600),
                                     styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.titlebarSeparatorStyle = .none
        p.collectionBehavior.insert(.fullScreenPrimary)
        p.isOpaque = false
        p.backgroundColor = .clear
        // A window shadow outlines the panel's shape with a hard rim; the shadow panel draws Arc's.
        p.hasShadow = false
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        let content = NSView(frame: p.contentRect(forFrameRect: p.frame))
        content.wantsLayer = true
        p.contentView = content
        // Square, as the browser window's outline clips it (clipToWindow). A titled panel is cut to macOS's own window
        // radius, 16 pt on macOS 26, and where the panel ends at the sidebar's edge that cut off the sidebar's 12 pt
        // corners there, with the outline Arc draws in them (ikoshura on #1219).
        ChromiumWindowCorners.setSquare(true, for: p)
        slider.wantsLayer = true
        slider.layer?.cornerCurve = .continuous
        roundSlider(cornerRadius, radii: cornerRadii)
        slider.layer?.masksToBounds = true
        content.addSubview(slider)
        blur.blendingMode = Self.inWindow ? .withinWindow : .behindWindow
        blur.state = .active
        blur.autoresizingMask = [.width, .height]
        slider.addSubview(blur)
        lift.wantsLayer = true
        lift.autoresizingMask = [.width, .height]
        slider.addSubview(lift)
        opaqueCover.wantsLayer = true
        opaqueCover.autoresizingMask = [.width, .height]
        slider.addSubview(opaqueCover)
        ground.autoresizingMask = [.width, .height]
        slider.addSubview(ground)
        let g = makeBackground()
        g.autoresizingMask = [.width, .height]
        slider.addSubview(g)
        gradientHost = g
        let lights = FloatingTrafficLights(panel: p, browserWindow: window)
        lights.willAct = { [weak self] in self?.hide(animated: false) }
        trafficLights = lights
        resizeHandle.autoresizingMask = [.minXMargin, .height]
        // The shell's handle owns the width and saves it; the panel follows.
        resizeHandle.onDrag = { [weak self] dx in
            guard let self else { return }
            shell.resizeHandle.onDrag?(dx)
            reposition()
        }
        resizeHandle.onBegin = { [weak self] in self?.shell.resizeHandle.onBegin?() }
        resizeHandle.onResize = { [weak self] translation, speed in
            guard let self, let resize = shell.resizeHandle.onResize else { return }
            resize(translation, speed)
            reposition()
        }
        resizeHandle.onEnd = { [weak self] in self?.shell.resizeHandle.onEnd?() }
        resizeHandle.onDoubleClick = { [weak self] in
            guard let self else { return }
            shell.resizeHandle.onDoubleClick?()
            reposition()
        }
        followMoves(of: p)
        adoptContent(of: p)
        return p
    }

    /// The panel's material under the translucent sidebar (#366), which the glass player in it stands on too (#1114).
    static func useGlassMaterial(_ view: NSVisualEffectView, dark: Bool) {
        view.material = .hudWindow
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    /// The white the panel lays over that material under the translucent sidebar.
    static func glassLift(dark: Bool) -> Double {
        SidebarGlass.floatingLift(dark: dark, reduceTransparency: ReduceTransparency.shared.isOn, lift: CraTuning.shared.liftActive)
    }

    private struct GroundSwipe {
        var base: SpacePalette
        var calibrated: SpacePalette
        var amount: Float
    }
    private var groundSwipe: GroundSwipe?
    private var shadeSwipe: SidebarBackdrop?
    private var uncalibratedSwipe = false
    // Keep the already-live light material behind the moving tint. The opaque
    // endpoint covers it without replacing the native blur with a pale fill.
    private var lightSwipeMaterial: SpacePalette?
    private var groundSettle: DispatchWorkItem?
    private var restingBackdropRefresh: DispatchWorkItem?
    private var groundHandoffPending = false
    private var landingPalette: SpacePalette?
    private var coverFade: CALayer?
    private static let groundSettleKey = "spaceGround"

    /// The calibrated dark ground and the panel material used to trade places only after the
    /// Space committed, though the gradient on top already followed the fingers.
    func followSpaceGround(from: SpacePalette, to: SpacePalette, progress: Double,
                           tracking: Bool, settling: Bool, velocity: Double) {
        guard isShown else { return }
        if tracking {
            groundHandoffPending = false
            landingPalette = nil
            restingBackdropRefresh?.cancel()
            restingBackdropRefresh = nil
            coverFade?.removeFromSuperlayer()
            coverFade = nil
            if progress > 0 {
                let a = renderedGround(from), b = renderedGround(to)
                if a == nil, b == nil, !from.glass, !to.glass, !ReduceTransparency.shared.isOn {
                    let fromLight = usesNativeLightBacking(from), toLight = usesNativeLightBacking(to)
                    if fromLight && toLight {
                        // Only the tint changes. Inserting a flat cover here made
                        // the page's material return a second time after the swipe.
                        if groundSwipe != nil || shadeSwipe != nil || lightSwipeMaterial != nil || uncalibratedSwipe {
                            finishGroundSwipe(using: from)
                        }
                        return
                    }
                    if from.vibrant != to.vibrant, fromLight || toLight {
                        if groundSwipe != nil || shadeSwipe != nil { resetGroundSwipe() }
                        lightSwipeMaterial = fromLight ? from : to
                        uncalibratedSwipe = false
                        refreshBackdrop()
                        return
                    }
                }
                lightSwipeMaterial = nil
                if let a, let b, a.source == b.source {
                    groundSettle?.cancel()
                    groundSettle = nil
                    ground.layer?.removeAnimation(forKey: Self.groundSettleKey)
                    ground.cancelShadeAnimation()
                    groundSwipe = nil
                    // A second live material changes what the first captures, even when
                    // the blend is still at its first frame. Keep one capture in the panel.
                    // The more opaque tint shows less of its ground. Weight the
                    // two grounds by the portion actually visible beneath each tint.
                    let wa = (1 - progress) * tintTransmission(from), wb = progress * tintTransmission(to)
                    let weight = wa + wb > 0 ? wb / (wa + wb) : progress
                    func blend(_ x: Double, _ y: Double) -> Double { x + (y - x) * weight }
                    let lift = blend(a.liftTop, b.liftTop)
                    let live = blend((1 - a.dim) * (1 - a.liftTop), (1 - b.dim) * (1 - b.liftTop))
                    let dim = lift < 1 ? min(1, max(0, 1 - live / (1 - lift))) : 1
                    uncalibratedSwipe = false
                    shadeSwipe = .init(source: a.source, dim: dim, liftTop: lift, liftBottom: lift)
                    refreshBackdrop()
                    return
                }
                if (a == nil) != (b == nil) {
                    let base = a == nil ? from : to
                    groundSettle?.cancel()
                    groundSettle = nil
                    ground.layer?.removeAnimation(forKey: Self.groundSettleKey)
                    ground.cancelShadeAnimation()
                    shadeSwipe = nil
                    uncalibratedSwipe = false
                    // An opaque tint has no second material to blend with. Its alpha
                    // already fades under the fingers, exposing the calibrated ground
                    // below it. Mount that ground before the colour becomes translucent.
                    let amount: Float = base.vibrant ? Float(a == nil ? progress : 1 - progress) : 1
                    groundSwipe = GroundSwipe(base: base, calibrated: a == nil ? to : from, amount: amount)
                    refreshBackdrop()
                    return
                }
            }
            if groundSwipe != nil || shadeSwipe != nil { finishGroundSwipe() }
            if lightSwipeMaterial != nil {
                lightSwipeMaterial = nil
                refreshBackdrop()
            }
            // Even two uncalibrated themes can reveal the page while their tints slide past each other.
            if uncalibratedSwipe != (progress > 0) {
                uncalibratedSwipe = progress > 0
                refreshBackdrop()
            }
            return
        }
        guard settling, groundSettle == nil else { return }
        if uncalibratedSwipe || lightSwipeMaterial != nil {
            // The tint is still moving after the fingers lift. Keep the opaque
            // backing until the tint settles, even when returning to the same Space.
            if restingBackdropRefresh == nil { refreshAfterGroundSettles(velocity: velocity) }
            return
        }
        if let shade = shadeSwipe {
            shadeSwipe = nil
            refreshBackdrop(using: from)
            ground.settleShade(from: shade, velocity: velocity)
            groundHandoffPending = true
            return
        }
        guard var mix = groundSwipe, let layer = ground.layer else { return }
        let target: Float = renderedGround(from) == nil ? 0 : 1
        let start = mix.amount
        if start == target {
            finishGroundSwipe(using: from)
            groundHandoffPending = true
            return
        }
        let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
        spring.initialVelocity = velocity
        spring.duration = spring.settlingDuration
        if mix.base.vibrant {
            mix.amount = target
            groundSwipe = mix
            spring.keyPath = "opacity"
            spring.fromValue = start
            spring.toValue = target
            refreshBackdrop()
            layer.add(spring, forKey: Self.groundSettleKey)
        }
        // On the way to an opaque theme the tint is still partly translucent
        // during the settle. Retire the ground only once the tint covers it.
        groundHandoffPending = true
        landingPalette = from
        let done = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let awaitingHandoff = self.groundHandoffPending
            self.finishGroundSwipe(using: self.landingPalette)
            self.groundHandoffPending = awaitingHandoff
        }
        groundSettle = done
        DispatchQueue.main.asyncAfter(deadline: .now() + spring.settlingDuration, execute: done)
    }

    /// Uncalibrated themes still need their opacity cover until the tint settles.
    /// Captured grounds use the content handoff, rather than a second material selection on a timer.
    private func refreshAfterGroundSettles(velocity: Double) {
        restingBackdropRefresh?.cancel()
        let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
        spring.initialVelocity = velocity
        let finish = DispatchWorkItem { [weak self] in
            guard let self, self.isShown else { return }
            self.restingBackdropRefresh = nil
            let heldColor = self.uncalibratedSwipe && !self.opaqueCover.isHidden
                ? self.opaqueCover.layer?.backgroundColor : nil
            self.uncalibratedSwipe = false
            self.lightSwipeMaterial = nil
            self.refreshBackdrop()
            if let heldColor, self.opaqueCover.isHidden, !self.blur.isHidden,
               !ReduceTransparency.shared.isOn, !self.palette().glass {
                self.fadeHeldCover(heldColor)
            }
        }
        restingBackdropRefresh = finish
        DispatchQueue.main.asyncAfter(deadline: .now() + spring.settlingDuration, execute: finish)
    }

    /// How many times the held cover has started fading out: the test reads this instead of catching the 0.15 s
    /// animation in flight, which a loaded machine had already finished (#1404).
    private(set) var coverFadesStarted = 0

    private func fadeHeldCover(_ colour: CGColor) {
        guard let parent = slider.layer, let tint = gradientHost?.layer,
              tint.superlayer === parent else { return }
        coverFade?.removeFromSuperlayer()
        let fade = CALayer()
        fade.frame = slider.bounds
        fade.backgroundColor = colour
        fade.opacity = 0
        coverFade = fade
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0
        animation.duration = 0.15
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak fade] in
            MainActor.assumeIsolated {
                guard let self, let fade, self.coverFade === fade else { return }
                self.coverFade = nil
                fade.removeFromSuperlayer()
            }
        }
        parent.insertSublayer(fade, below: tint)
        fade.add(animation, forKey: "spaceCoverFade")
        coverFadesStarted += 1
        CATransaction.commit()
    }

    private func finishGroundSwipe(using palette: SpacePalette? = nil) {
        resetGroundSwipe()
        refreshBackdrop(using: palette)
    }

    private func resetGroundSwipe() {
        groundHandoffPending = false
        landingPalette = nil
        coverFade?.removeFromSuperlayer()
        coverFade = nil
        restingBackdropRefresh?.cancel()
        restingBackdropRefresh = nil
        groundSettle?.cancel()
        groundSettle = nil
        groundSwipe = nil
        shadeSwipe = nil
        uncalibratedSwipe = false
        lightSwipeMaterial = nil
        ground.layer?.removeAnimation(forKey: Self.groundSettleKey)
        ground.cancelShadeAnimation()
    }

    private func usesNativeLightBacking(_ pal: SpacePalette) -> Bool {
        pal.vibrant && !pal.glass
            && !SidebarBackdrop.floatingMaterialDark(paletteDark: pal.isDark, overMaterial: pal.solid,
                                                     lightMaterial: pal.lightMaterial)
    }

    private func calibratedGround(_ pal: SpacePalette) -> SidebarBackdrop? {
        // A one-colour space or a dark gradient on macOS Dark lies on the docked sidebar's ground (#1304).
        SidebarBackdrop.floatingGround(
            solid: pal.solid, glass: pal.glass, active: shell.windowActive, reduceTransparency: ReduceTransparency.shared.isOn,
            lightMaterial: pal.lightMaterial, darkGradient: pal.darkGradient, oneColour: pal.oneColour, macOSDark: pal.macOSDark
        ).flatMap { ground.canDraw($0) ? $0 : nil }
    }

    private func renderedGround(_ pal: SpacePalette) -> SidebarBackdrop? {
        if let calibrated = calibratedGround(pal) { return calibrated }
        // The native dark floating material stays active and adds a 15% white
        // lift. Use its measured response on the same capture as the calibrated
        // ground, but only where macOS Dark can switch between those two paths.
        guard pal.vibrant, pal.macOSDark, !pal.glass, !ReduceTransparency.shared.isOn,
              shell.windowActive,
              SidebarBackdrop.floatingMaterialDark(paletteDark: pal.isDark, overMaterial: pal.solid,
                                                    lightMaterial: pal.lightMaterial) else { return nil }
        let darkNative = SidebarBackdrop(source: .blur, dim: 0.804, liftTop: 0.287, liftBottom: 0.287)
        return ground.canDraw(darkNative) ? darkNative : nil
    }

    /// The space's colours behind the sidebar; the window calls it when the theme changes.
    func refreshBackdrop() {
        refreshBackdrop(using: nil)
    }

    private func refreshBackdrop(using selectedPalette: SpacePalette?) {
        guard panel != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let pal = selectedPalette ?? palette()
        let t = CraTuning.shared
        for v in [blur, lift, opaqueCover, ground, gradientHost as NSView?].compactMap({ $0 }) {
            if v.frame != slider.bounds { v.frame = slider.bounds }
        }
        let reduce = ReduceTransparency.shared.isOn
        let mixedGround = groundSwipe.flatMap { renderedGround($0.calibrated) }
        let mix = mixedGround == nil ? nil : groundSwipe
        let preparedLight = !pal.glass && !reduce ? lightSwipeMaterial : nil
        let material = preparedLight ?? mix?.base ?? pal
        let docked = shadeSwipe ?? mixedGround ?? (preparedLight == nil ? renderedGround(pal) : nil)
        let dark = SidebarBackdrop.floatingMaterialDark(paletteDark: material.isDark, overMaterial: material.solid, lightMaterial: material.lightMaterial)
        let glassOverPage = material.glass && !reduce
        let amount = glassOverPage ? Self.glassLift(dark: dark)
            : SidebarBackdrop.floatingLift(dark: dark, reduceTransparency: reduce, lift: t.liftActive)
        let groundsMix = mix != nil || uncalibratedSwipe
        // A non-vibrant tint doesn't have a live material to blend with: its alpha exposes
        // the whole captured ground, just as on direct opening. Never add a second opaque
        // sibling beneath that capture or swap it out at release (#1404, macOS 26).
        let drawsFullGround = docked != nil && (mix == nil || mix?.base.vibrant == false)
        let showCover = !drawsFullGround && !glassOverPage && (!material.vibrant || groundsMix || (material.glass && reduce))
        let showMaterial = !drawsFullGround && !showCover && (material.vibrant || glassOverPage)
        ground.draw(docked)
        ground.layer?.opacity = mix?.amount ?? 1
        if opaqueCover.isHidden == showCover { opaqueCover.isHidden = !showCover }
        if glassOverPage || reduce {
            coverFade?.removeFromSuperlayer()
            coverFade = nil
        }
        // Keep the fill from the last drag frame while the tint finds its destination.
        if showCover && !(uncalibratedSwipe && restingBackdropRefresh != nil) {
            let fill = SidebarBackdrop.floatingCover(dark: dark, glass: false, reduced: reduce, lift: amount)
            opaqueCover.layer?.backgroundColor = NSColor(white: fill.white, alpha: fill.alpha).cgColor
        }
        if blur.isHidden == showMaterial { blur.isHidden = !showMaterial }
        if lift.isHidden == showMaterial { lift.isHidden = !showMaterial }
        if glassOverPage {
            Self.useGlassMaterial(blur, dark: dark)
        } else {
            let effect: NSVisualEffectView.Material = dark ? .underWindowBackground : t.material
            if blur.material != effect { blur.material = effect }
            let appearance = NSAppearance(named: t.darkBlur ? .darkAqua : .aqua)
            if blur.appearance?.name != appearance?.name { blur.appearance = appearance }
        }
        lift.layer?.backgroundColor = NSColor(white: 1, alpha: amount).cgColor
        // Arc's outline just inside the dark panel's edge (#1219). A layer's border draws over its sublayers, so it
        // stays on top of the material, the lift and the theme, and follows the rounded corners.
        let edgeDark = SidebarBackdrop.floatingMaterialDark(paletteDark: pal.isDark, overMaterial: pal.solid, lightMaterial: pal.lightMaterial)
        let edge = SidebarBackdrop.floatingEdgeAlpha(dark: edgeDark, enabled: outline())
        slider.layer?.borderWidth = edge > 0 ? SidebarBackdrop.floatingEdgeWidth : 0
        slider.layer?.borderColor = NSColor(white: edgeWhite, alpha: edge).cgColor
        syncEdgeArcs()
        let line = "\(dark ? "dark" : "light") material, lift \(String(format: "%.2f", amount)), "
            + "text \(pal.isDark ? "light" : "dark"), docked=\(docked == nil ? 0 : 1)"
            + ", mix=\(groundsMix ? 1 : 0), vibrant=\(material.vibrant ? 1 : 0)"
            + ", backing=\(showCover ? "cover" : showMaterial ? "native" : "ground-only"), edge \(outlineReadout)"
            + (docked.map { ", ground \($0.logLine(active: shell.windowActive, reduceTransparency: reduce))" } ?? "")
        if line != loggedBackdrop {
            loggedBackdrop = line
            CraLog.note("floating sidebar backdrop: " + line)
        }
    }

    /// The panel's actual backing layer, including while the paged theme is under the fingers.
    var backdropOpacityReadout: String { isShown ? coverReadout : "no visible cover" }

    private var coverReadout: String {
        let alpha = opaqueCover.isHidden ? 0 : opaqueCover.layer?.backgroundColor?.alpha ?? 0
        let pageBlur = !blur.isHidden && blur.material == .hudWindow && palette().glass && !ReduceTransparency.shared.isOn
        return "cover \(String(format: "%.2f", alpha)), page blur \(pageBlur ? "on" : "off")"
    }

    /// The line the panel's layer draws at its edge, read back from the layer (#1219): "none", or its width and
    /// white's alpha, e.g. "1@0.30".
    var outlineReadout: String {
        guard let l = slider.layer, l.borderWidth > 0, let c = l.borderColor else { return "none" }
        return "\(Int(l.borderWidth))@\(String(format: "%.2f", c.alpha))"
    }
    /// cra://debug?floatingSidebar=corners (#1219): "panel=<pt> sidebar=<pt> edge=<w@alpha|none>", the radius macOS cuts the
    /// panel's window to, as its frame view reports it, the sidebar's own corner radius, and the outline it draws.
    var cornersReadout: String {
        guard let p = panel, let frameView = p.contentView?.superview else { return "no panel" }
        typealias RadiusIMP = @convention(c) (AnyObject, Selector) -> CGFloat
        let sel = NSSelectorFromString("_cornerRadius")
        let panelRadius = class_getInstanceMethod(type(of: frameView), sel).map {
            unsafeBitCast(method_getImplementation($0), to: RadiusIMP.self)(frameView, sel)
        }
        return "panel=\(panelRadius.map { String(format: "%.0f", $0) } ?? "unknown") sidebar="
            + String(format: "%.0f", slider.layer?.cornerRadius ?? 0) + " edge=\(outlineReadout)" + cornersByOneReadout
    }
    /// cra://debug?floatingSidebarColour=<label> (#1304): what the window server shows a quarter of the way up the panel,
    /// over the bottom of the list (an empty patch in a short space), "RRGGBB", with the ground drawn under the colour.
    func finishMaterialHandoff(to spaceID: UUID) {
        if lightSwipeMaterial != nil, restingBackdropRefresh != nil {
            let landed = palette()
            if usesNativeLightBacking(landed) {
                // The live material is already the destination's. Don't wait for
                // the tint's old timer to reselect the same backing after the tab swap.
                restingBackdropRefresh?.cancel()
                restingBackdropRefresh = nil
                lightSwipeMaterial = nil
                refreshBackdrop(using: landed)
            }
        }
        if groundSettle != nil {
            // Leave the running blend alone. Another Space can take over before it ends,
            // so retire it against the most recent content actually handed off.
            landingPalette = palette()
            groundHandoffPending = false
        } else if groundHandoffPending {
            groundHandoffPending = false
            refreshBackdrop()
        }
        (gradientHost as? FloatingSidebarTint)?.finishMaterialHandoff(to: spaceID)
    }

    var tintCoverageReadout: String { (gradientHost as? FloatingSidebarTint)?.tintCoverage ?? "none" }

    private func makeColourProbe() -> NSView {
        let at = NSView(frame: NSRect(x: 0, y: slider.bounds.height * 0.25 - 1, width: slider.bounds.width, height: 2))
        slider.addSubview(at)
        return at
    }

    var colourReadout: String {
        let at = makeColourProbe()
        defer { at.removeFromSuperview() }
        let ground = self.ground.drawn.map { "\($0.source.rawValue) \(String(format: "%.0f", 255 * $0.liftTop))" } ?? "material"
        return "\(WindowColourProbe.colour(at: at) ?? "none") ground=\(ground)"
    }

    /// cra://debug?floatingSidebarCapture (#2276): what the calibrated ground's capture blurs, "within" the browser window
    /// (the page under the sidebar) or "behind" it, and whether that ground is drawn now.
    var groundCaptureReadout: String { ground.captureLine }

    /// Whether the ground's opaque base is under its capture now, and whether the panel has settled (#1689).
    var groundBaseReadout: String { "base=\(ground.baseReadout) settled=\(ground.baseSettled ? 1 : 0)" }

    /// How long into the last reveal the base under the ground's capture was gone, its fade included (#1689).
    var groundBaseTimingReadout: String {
        guard let after = ground.baseGoneAfter else { return "still on" }
        return String(format: "gone %.2f s into the reveal", after)
    }

    var spaceGroundReadout: String {
        groundSwipe != nil || shadeSwipe != nil || groundSettle != nil ? "mixing" : "resting"
    }

    private var colourReference: String?

    func captureColourReference() {
        let at = makeColourProbe()
        defer { at.removeFromSuperview() }
        colourReference = WindowColourProbe.colour(at: at)
        CraLog.note("floating sidebar colour reference: \(colourReference ?? "none")")
    }

    func recordColour(_ label: String, seconds: Double, verifyTransition: Bool = false) {
        let at = makeColourProbe()
        let reference = colourReference
        WindowColourProbe.recordRuns(seconds: seconds, view: { at }) { runs in
            at.removeFromSuperview()
            let samples = runs.map { "\($0.colour)x\($0.count)" }.joined(separator: " ")
            CraLog.note("floating sidebar colour frames \(label): \(samples.isEmpty ? "none" : samples)")
            guard verifyTransition else { return }
            let distance = WindowColourProbe.channelDistance
            let count = runs.reduce(0) { $0 + $1.count }
            let jump = zip(runs, runs.dropFirst()).map { distance($0.colour, $1.colour) }.max() ?? 0
            let movement = runs.first.flatMap { first in runs.last.map { distance(first.colour, $0.colour) } } ?? 0
            // Compare against a separately shown destination on this Mac, not an absolute screenshot colour.
            let finalError = reference.flatMap { target in runs.last.map { distance(target, $0.colour) } } ?? 255
            let changed = runs.count >= 4 && movement >= 14
            // A skipped display sample can span several steps. A flash or a one-frame handoff still exceeds this.
            let smooth = count >= 24 && jump <= 19
            let settled = (runs.last?.count ?? 0) >= 8 && finalError <= 10
            CraLog.note("floating sidebar transition \(label): \(changed && smooth && settled ? "pass" : "fail")"
                + " (samples=\(count) jump=\(jump) movement=\(movement) destinationError=\(finalError))")
        }
    }
    /// The last backdrop cra.log heard of (#1144).
    private var loggedBackdrop = ""

    /// `why`, for cra.log: what brought it out (#679 asks what brought it back after a swipe out of the
    /// Library on a reporter's Mac, where no test made it come back).
    /// `then`: once it is out (at once when it already is), e.g. to hang a popover from it (#995); not when it can't come out.
    func show(why: String = "asked", then: (() -> Void)? = nil) {
        if isShown, sidebarHidden() { then?(); return }
        guard !isShown, sidebarHidden() else { return }
        CraLog.note("floating sidebar out: \(why)")
        // Not staged by the pointer's wait (a scripted or remote reveal): stage now, a beat before the
        // spring, because the panel reaches the screen a few frames after it is ordered in.
        let fresh = !shell.sidebarDetached
        if fresh { stage() }
        // From tucked away (not back from a hide in flight): the spring starts a beat late, see slide.
        let tucked = fresh || staged
        if !tucked {
            // A reveal can reverse a hide before detachPanels clears the old blend.
            resetGroundSwipe()
            refreshBackdrop()
        }
        isShown = true
        staged = false
        waitingAtEdge = false
        dwell.reset()
        offEdge.reset()
        transitionGeneration &+= 1
        panel?.ignoresMouseEvents = false
        showWindowLights(true)
        // The ground's capture may not have drawn yet: its base covers the page for the reveal's first frames (#1608), and
        // goes while the panel still slides, which comes in tinted by the page as Arc's does (#1689).
        ground.holdBase()
        ground.releaseBase()
        // Staged with it already; back from a hide in flight it is set here.
        setRevealRoom(ceil(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: shell.sidebarWidth)) + 2)
        let generation = transitionGeneration
        slide(shown: true, entering: tucked) { [weak self] in
            guard let self, self.transitionGeneration == generation, self.isShown else { return }
            self.setRevealRoom(0)
            // Its buttons slid in under a resting pointer (#1546).
            PointerHover.sweep(window: self.window)
            then?()
        }
    }

    private func setRevealRoom(_ room: CGFloat) {
        guard room != revealRoom else { return }
        revealRoom = room
        guard let p = panel, attached(p) else { return }
        p.setFrame(panelFrame, display: false)
        shadowPanel?.setFrame(shadowPanelFrame, display: false)
        clipToWindow()
        // On the right the room is on the panel's leading side, so the sidebar's place in it moves.
        guard side == .right, slider.layer?.animation(forKey: Self.slideKey) == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = slideFrame(shown: isShown)
        CATransaction.commit()
        placeShadow()
    }

    /// The sidebar into its panels, tucked out past the window's edge and drawn, the panels on the
    /// window but letting clicks through until it comes out.
    private func stage() {
        guard !shell.sidebarDetached else { return }
        staged = true
        transitionGeneration &+= 1
        let p = panel ?? makePanel()
        panel = p
        let s = shadowPanel ?? makeShadowPanel()
        shadowPanel = s
        // Room for the reveal's swing from the start, so nothing is resized as the spring begins.
        revealRoom = ceil(FloatingSidebarGeometry.revealOvershoot(sidebarWidth: shell.sidebarWidth)) + 2
        p.setFrame(panelFrame, display: false)
        s.setFrame(shadowPanelFrame, display: false)
        clipToWindow()
        p.ignoresMouseEvents = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = slideFrame(shown: false)
        CATransaction.commit()
        placeShadow()
        refreshBackdrop()
        let host = shell.sidebarHost
        host.removeFromSuperview()
        host.frame = slider.bounds
        host.autoresizingMask = [.width, .height]
        host.layer?.cornerRadius = 0
        slider.addSubview(host)
        // The window's own traffic lights hide with the sidebar; these stand in at the
        // same spot in the sidebar's top row. Full screen has none: Arc's floating sidebar there
        // starts with the toggle, as the docked one does (#315).
        // A full-screen-capable panel is what gives its green button the full-screen arrows (#1107), but one ordered
        // in over a window in full screen left that window unable to leave it: the green button, ⌃⌘F and the menu
        // did nothing after the sidebar had been out once (#1175). There its buttons are hidden, so it only rides along.
        p.collectionBehavior = Self.collection(p.collectionBehavior, role: TrafficLightLayout.floatingPanelRole(windowFullScreen: windowFullScreen()))
        if let lights = trafficLights {
            lights.adopt()
            lights.align(in: slider.bounds)
            lights.isHidden = windowFullScreen() || usesWindowLights
            slider.addSubview(lights, positioned: .above, relativeTo: host)
        }
        // The resize edge is the one beside the page: the right one, or the left on the right (#464).
        let w = Metrics.resizeHandleWidth
        resizeHandle.side = side
        resizeHandle.autoresizingMask = side == .right ? [.maxXMargin, .height] : [.minXMargin, .height]
        resizeHandle.frame = NSRect(x: side == .right ? 0 : slider.bounds.width - w, y: 0, width: w, height: slider.bounds.height)
        resizeHandle.isHidden = !shell.sidebarResizable
        slider.addSubview(resizeHandle, positioned: .above, relativeTo: nil)
        shell.sidebarDetached = true
        // A sheet already up when the sidebar comes out covers it from the start (#1519).
        refreshSheetCover(animated: false)
        shell.floatingSidebar = true
        attachPanels(p, s)
        // Ordering a titled panel can bring it onto the active screen. Keep it with its parent,
        // including a browser window that sits beyond that screen.
        if p.frame != panelFrame { p.setFrame(panelFrame, display: false) }
        didAttachPanel?()
        // Draw the sidebar in its new window now, so a spring that follows starts after that work and
        // not under it: at 120 fps its first ~50 ms never reached the screen (#293).
        p.displayIfNeeded()
        s.displayIfNeeded()
        CATransaction.flush()
    }

    /// The pointer left the strip before the wait was over: the sidebar goes home unseen.
    private func unstage() {
        guard staged, !isShown else { return }
        staged = false
        transitionGeneration &+= 1
        detachPanels()
        reattach(floating: false)
    }

    func hide(animated: Bool) {
        // A synchronous hide also finishes a hide already in flight (for example,
        // before a traffic-light action). Repeated animated exits do not restart it.
        guard isShown || (!animated && shell.sidebarDetached), panel != nil else { return }
        if isShown { CraLog.note("floating sidebar in\(animated ? "" : " at once")") }
        revealRoom = 0
        isShown = false
        staged = false
        waitingAtEdge = false
        dwell.reset()
        offEdge.reset()
        transitionGeneration &+= 1
        let generation = transitionGeneration
        let finish = { [weak self] in
            guard let self, self.transitionGeneration == generation, !self.isShown else { return }
            self.stopSlide()
            self.showWindowLights(false)
            self.detachPanels()
            self.reattach(floating: false)
            // Its buttons slid out from under a resting pointer (#1546).
            PointerHover.sweep(window: self.window)
        }
        guard animated else { finish(); return }
        slide(shown: false) { finish() }
    }

    /// The sidebar is about to be anchored (⌘S while floating): put it back in the
    /// shell at its floating frame so the anchoring animation starts from there.
    func prepareForAnchoring() {
        transitionGeneration &+= 1
        // During the hide animation isShown is already false, but the view still
        // belongs to the panel and must come home before the anchoring animation.
        guard shell.sidebarDetached, panel != nil else { return }
        showWindowLights(false)
        revealRoom = 0
        isShown = false
        staged = false
        waitingAtEdge = false
        dwell.reset()
        offEdge.reset()
        stopSlide()
        detachPanels()
        reattach(floating: true)
    }

    private func reattach(floating: Bool) {
        let host = shell.sidebarHost
        host.removeFromSuperview()
        host.autoresizingMask = []
        shell.addSubview(host, positioned: .below, relativeTo: shell.resizeHandle)
        shell.sidebarDetached = false
        refreshSheetCover(animated: false)
        shell.floatingSidebar = floating
        shell.needsLayout = true
        shell.layoutSubtreeIfNeeded()
    }

    /// For `cra://debug?windowState`: the window edge the floating sidebar comes out at and how far in
    /// it rests, e.g. `right 5` (#464); `none` while it is in.
    var edgeReadout: String {
        guard isShown, let p = panel, attached(p) else { return "none" }
        let w = window.frame, f = p.frame
        let s = (slider.window ?? p).convertToScreen(slider.convert(slider.bounds, to: nil))
        if abs(f.minX - w.minX) < 0.5 { return "left \(Int((s.minX - w.minX).rounded()))" }
        if abs(f.maxX - w.maxX) < 0.5 { return "right \(Int((w.maxX - s.maxX).rounded()))" }
        return "none"
    }

    /// cra://debug?floatingSidebar=retitle (#1306): AppKit lays the panel's title bar out again while the sidebar is out,
    /// as it does when a screen recording starts, taking the buttons back into it. Its full-screen role, there and back.
    func debugRetitle() {
        guard let p = panel else { return }
        let was = p.collectionBehavior
        let other: TrafficLightLayout.PanelFullScreenRole = TrafficLightLayout.floatingPanelRole(windowFullScreen: windowFullScreen()) == .primary ? .auxiliary : .primary
        p.collectionBehavior = Self.collection(was, role: other)
        p.collectionBehavior = was
    }

    /// Whether the panel's buttons draw in colour while the sidebar is out (#1321): `yes` or `no`, `-` while it isn't out.
    var lightsColourReadout: String {
        guard isShown, let p = panel else { return "-" }
        // In the window, the window's own buttons while they stand in for the panel's (windowLightsStandIn).
        if windowLightsStandIn { return WindowLights.drawActive(window) ? "yes" : "no" }
        return WindowLights.drawActive(p) && p.keyAppearance() ? "yes" : "no"
    }

    /// The panel's own buttons while the sidebar is out (#1205): each "hidden" or its alpha, "+" while it is still in
    /// the sidebar's row and "!" once AppKit took it back into the panel's title bar; then the close button's centre
    /// from the sidebar's top left, in points. "none" while the sidebar isn't out.
    /// With the sidebar drawn in the window (usesWindowLights) the window's own buttons stand in for the panel's while they
    /// are in its row (FloatingLightsWindow.floatingLightsShift): those are read, "+" while each is inside the sidebar.
    var lightsReadout: String {
        guard isShown, let p = panel, let lights = trafficLights else { return "none" }
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let s = (slider.window ?? p).convertToScreen(slider.convert(slider.bounds, to: nil))
        let standIn = windowLightsStandIn
        let buttons = types.compactMap { standIn ? window.standardWindowButton($0) : p.standardWindowButton($0) }
        func onScreen(_ b: NSButton) -> CGRect? { b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } }
        let states = buttons.map { b in
            let inRow = standIn ? onScreen(b).map { s.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false : b.superview === lights
            return (b.isHiddenOrHasHiddenAncestor ? "hidden" : String(format: "%.1f", b.alphaValue)) + (inRow ? "+" : "!")
        }
        guard let close = buttons.first, let c = onScreen(close) else { return states.joined(separator: ",") }
        return states.joined(separator: ",") + String(format: "@%.0f,%.0f", c.midX - s.minX, s.maxY - c.midY)
    }

    /// The browser window's own close button seen from the sidebar that is out (#1205): its centre from the sidebar's
    /// top left in points, the window that holds it (full screen moves it into a title bar window of its own) and
    /// whether that window is on screen. "none" while the sidebar isn't out.
    var windowLightsReadout: String {
        guard isShown, let p = panel, let close = window.standardWindowButton(.closeButton), let holder = close.window else { return "none" }
        let c = holder.convertToScreen(close.convert(close.bounds, to: nil))
        let s = (slider.window ?? p).convertToScreen(slider.convert(slider.bounds, to: nil))
        return String(format: "%.0f,%.0f/%@/%@", c.midX - s.minX, s.maxY - c.midY, String(describing: type(of: holder)),
                      holder.isVisible && holder.occlusionState.contains(.visible) ? "shown" : "unseen")
    }

    /// For `cra://debug?windowState`: where the shadow's body lies against the sidebar on screen, its left,
    /// bottom, right and top edges' distance from the sidebar's (`0,0,0,0` under it), then how far below the
    /// window's top the sidebar rests and its corner radius, e.g. `0,0,0,0 top 5 r12` (#550); `-` while it is in.
    var shadowReadout: String {
        guard isShown, let p = panel, attached(p), let s = shadowPanel else { return "-" }
        // Through each view's own window: with the sidebar drawn in the browser window, that is the window, not the panel.
        let body = (slider.window ?? p).convertToScreen(slider.convert(slider.bounds, to: nil))
        let cast = (shadowView.window ?? s).convertToScreen(shadowView.convert(shadowView.bounds, to: nil))
        let d = [cast.minX - body.minX, cast.minY - body.minY, cast.maxX - body.maxX, cast.maxY - body.maxY]
        return d.map { String(format: "%g", ($0 * 2).rounded() / 2) }.joined(separator: ",")
            + String(format: " top %g r%g", ((window.frame.maxY - body.maxY) * 2).rounded() / 2, slider.layer?.cornerRadius ?? 0)
    }

    /// Window moved or resized while floating.
    /// The window went into full screen or came out with the sidebar staged or out. Staging set the panel's buttons,
    /// its full-screen role and its place for the window as it was then. A new window from one in full screen opens
    /// empty with its sidebar held out (#483) and, since 0.1.68, goes into full screen a moment later (#1289), so its
    /// buttons showed on the toggle in full screen, and on macOS 27 the sidebar stayed where the window had been, in the
    /// middle of the screen (GitHub #1318).
    func windowFullScreenChanged() {
        guard let p = panel, attached(p) else { return }
        let full = windowFullScreen()
        let role = Self.collection(p.collectionBehavior, role: TrafficLightLayout.floatingPanelRole(windowFullScreen: full))
        if p.collectionBehavior != role { p.collectionBehavior = role }
        if let lights = trafficLights, lights.isHidden != (full || usesWindowLights) {
            lights.isHidden = full || usesWindowLights
            CraLog.note("floating sidebar: buttons \(full ? "hidden for full screen" : "back for the window")")
        }
        // In the window its lights are the window's own: back to the system's in full screen, into its row again after.
        showWindowLights(isShown)
        p.setFrame(panelFrame, display: true)
        shadowPanel?.setFrame(shadowPanelFrame, display: true)
        clipToWindow()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = slideFrame(shown: isShown)
        CATransaction.commit()
        placeShadow()
    }

    func reposition() {
        guard isShown else { checkRestingPointer(); return }
        guard let p = panel else { return }
        p.setFrame(panelFrame, display: true)
        shadowPanel?.setFrame(shadowPanelFrame, display: true)
        clipToWindow()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slider.frame = slideFrame(shown: true)
        CATransaction.commit()
        placeShadow()
    }
}

/// The sidebar's panels rest where the controller puts them, inside the browser window. AppKit's
/// constraint keeps a window clear of the menu bar: it moves a panel 5 pt in from the screen's bottom and
/// 10 pt shorter than the screen (the sidebar's in full screen) down 5 pt, and leaves the full-height
/// shadow panel. On macOS 27.2 the full-screen sidebar rested 10 pt from the top with its shadow 5 pt
/// above it, and the page showed between them as a halo (#550); 26.7 never asks for the constraint.
class FloatingSidebarPanelBase: NSPanel {
    /// With the sidebar in the browser window, the view that carries this panel's content there.
    var inWindowHost: FloatingSidebarInWindowHost?
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Carries the sidebar's shadow under the sidebar's panel, letting clicks through.
final class FloatingSidebarShadowPanel: FloatingSidebarPanelBase {}

final class FloatingSidebarPanel: FloatingSidebarPanelBase {
    // AppKit may stop tracking before delivering the selected row action. The editor
    // takes over from this brief hold when it appears; cancellation otherwise expires.
    private static let spaceMenuHandoffDelay: TimeInterval = 0.18

    private weak var trackingSpaceMenu: NSMenu?
    private var spaceMenuHandoffUntil: TimeInterval = 0

    func keepsSidebarForSpaceMenu(at time: TimeInterval) -> Bool {
        trackingSpaceMenu != nil || time < spaceMenuHandoffUntil
    }

    func spaceMenuWillOpen(_ menu: NSMenu) {
        trackingSpaceMenu = menu
        spaceMenuHandoffUntil = 0
    }

    func spaceMenuDidClose(_ menu: NSMenu, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard trackingSpaceMenu === menu else { return }
        trackingSpaceMenu = nil
        spaceMenuHandoffUntil = time + Self.spaceMenuHandoffDelay
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc with the panel key (after any click in the sidebar) is the browser window's, as it is with the sidebar docked
    /// (#1938): NSPanel's own cancelOperation: closes the panel by its close button, which is the browser window's
    /// (FloatingTrafficLights), so Esc on the ••• or the site control center closed the whole window. macOS 27 sends
    /// the window's Esc to keyDown: and no longer turns it into cancelOperation: (CraWindow), so both come here.
    override func cancelOperation(_ sender: Any?) {
        if let parent { parent.cancelOperation(sender) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock).isEmpty {
            cancelOperation(nil)
            return
        }
        super.keyDown(with: event)
    }

    /// The panel carries the browser window's traffic lights (FloatingTrafficLights), so they answer for that window, as
    /// Apple's apps draw it: in colour while it is the window in use and grey while it isn't, whether or not the sidebar
    /// has the keyboard. They were grey until an empty click in the sidebar made the panel key and turned them red
    /// (GitHub #1321). macOS 26's glass buttons ask this, macOS 14 and 15's the per-button hook below.
    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    func lightsActive() -> Bool { WindowLights.appKitAnswer(self) || parent.map(WindowLights.drawActive) == true }

    @objc(_hasActiveAppearanceForStandardWindowButton:)
    func lightsActive(forStandardWindowButton type: UInt) -> Bool { lightsActive() }

    /// On screen the glass buttons of a window that isn't key also go by its key appearance, so the panel has it while
    /// its browser window is in use: the sidebar looks part of the window in use, as it is.
    @objc(hasKeyAppearance)
    func keyAppearance() -> Bool { WindowLights.appKitKeyAppearance(self) || parent.map(WindowLights.drawActive) == true }

    /// A press in the sidebar while Cra is in the background brings its browser window into use, as Arc's does
    /// (FloatingSidebarClick, #1491): the panel doesn't activate the app, so clicks there left the window unfocused.
    /// Before the click is handled, so a context menu or a popover it opens comes up in an app in use. Harnesses
    /// replace both hooks.
    static var focusBrowserWindow: (NSWindow) -> Void = { browser in
        NSApp.activate(ignoringOtherApps: true)
        browser.makeKeyAndOrderFront(nil)
    }
    static var craIsActive: () -> Bool = { NSApp.isActive }
    /// The window with the keyboard: Settings' takes it from the browser window, and a press in the sidebar brings the
    /// browser window back into use (FloatingSidebarClick.browserInUse, #1978).
    static var keyWindow: () -> NSWindow? = { NSApp.keyWindow }
    /// Whether Cra was in use when the last press reached the panel, before that press brought it forward: a row's
    /// click from behind goes by it (PageFirstClick.floatingSidebarClick, #1070), not by an activation already on
    /// its way.
    private(set) var craWasActiveAtPress = true

    override func sendEvent(_ event: NSEvent) {
        let press = [NSEvent.EventType.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
        if press { craWasActiveAtPress = Self.craIsActive() }
        if press, let browser = parent,
           FloatingSidebarClick.focusesBrowserWindow(isMouseDown: true, craIsActive: craWasActiveAtPress,
                                                     onTrafficLights: onTrafficLights(event),
                                                     browserInUse: FloatingSidebarClick.browserInUse(keyWindowRoot: Self.keyWindow().map(Self.root),
                                                                                                     browser: browser)) {
            Self.focusBrowserWindow(browser)
        }
        super.sendEvent(event)
    }

    /// A window's top parent: the browser window for its sidebar's panel, a Peek or a menu hanging from them.
    private static func root(_ window: NSWindow) -> NSWindow {
        var w = window
        while let parent = w.parent { w = parent }
        return w
    }

    private func onTrafficLights(_ event: NSEvent) -> Bool {
        guard let frame = contentView?.superview else { return false }
        var v = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
        while let view = v {
            if view is FloatingTrafficLights { return true }
            v = view.superview
        }
        return false
    }

    private static let keyStateChanged = NSSelectorFromString("_windowChangedKeyState")
    private var watchers: [NSObjectProtocol] = []

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // AppKit redraws a window's buttons when that window's own state changes, not its browser window's: the lights
        // kept the look they had as the sidebar first came out, grey, until the panel itself took the keyboard. They
        // draw again, after AppKit's own update, whenever a window or the app goes in or out of use.
        let center = NotificationCenter.default
        let names: [Notification.Name] = [NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
                                          NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                                          NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification]
        watchers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshLights() } }
            }
        }
    }

    deinit { watchers.forEach(NotificationCenter.default.removeObserver) }

    /// The buttons ask the panel again (lightsActive) and draw with its answer.
    func refreshLights() {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = standardWindowButton(type) else { continue }
            if button.responds(to: Self.keyStateChanged) { button.perform(Self.keyStateChanged) }
            button.needsDisplay = true
        }
    }
}

/// The panel's native button group travels with the sidebar and acts on the browser window.
/// AppKit tracks hover and Option across all three when the buttons belong to the panel (#1107).
final class FloatingTrafficLights: NSView {
    /// Weak: the buttons can outlive the window they act on, and a press then does nothing. Unowned, that press
    /// quit Cra (crash-floating-lights-window-gone, 0.1.63).
    private weak var browserWindow: NSWindow?
    /// Runs before a button acts (the sidebar gets out of the way first).
    var willAct: () -> Void = {}

    private var buttonFrame = NSRect.zero
    /// Each button with its place in the group and its action, to put it back when AppKit takes it (`adopt`).
    private var places: [(button: NSButton, origin: NSPoint, action: Selector)] = []

    init(panel: NSPanel, browserWindow: NSWindow) {
        self.browserWindow = browserWindow
        super.init(frame: .zero)
        let controls: [(NSWindow.ButtonType, Selector)] = [
            (.closeButton, #selector(closeWindow)), (.miniaturizeButton, #selector(minimizeWindow)),
            (.zoomButton, #selector(zoomWindow))
        ]
        let buttons: [(button: NSButton, action: Selector)] = controls.compactMap { type, action in
            panel.standardWindowButton(type).map { ($0, action) }
        }
        // AppKit lays these buttons out again when the panel changes size. Keep their native
        // coordinates and position the group by its bounds, including the title bar's inset.
        let group = buttons.reduce(NSRect.null) { $0.union($1.button.frame) }
        if !group.isNull {
            buttonFrame = group
            setFrameSize(NSSize(width: group.maxX, height: group.maxY))
        }
        for (button, action) in buttons {
            addSubview(button)
            button.target = self
            button.action = action
            places.append((button, button.frame.origin, action))
        }
        autoresizingMask = [.maxXMargin, .minYMargin]
    }

    /// Puts back into the sidebar's row any button AppKit took into the panel's own title bar. A change to the panel's
    /// collection behaviour (its full-screen role, #1175) makes AppKit lay its title bar out again with the buttons in
    /// it: there they showed over the sidebar's top row in full screen, where this row is hidden (GitHub #1205), and at
    /// AppKit's place instead of this row's in a window after that. Each acts on the browser window again, as AppKit's
    /// title bar may have pointed it back at the panel.
    func adopt() {
        for (button, origin, action) in places where button.superview !== self {
            addSubview(button)
            button.setFrameOrigin(origin)
            button.target = self
            button.action = action
        }
    }

    /// AppKit lays the panel's title bar out again whenever something asks it to, not only when the sidebar comes out:
    /// a screen recording starting does (CleanShot X, macOS's screencapture -v), and the buttons then showed at the title
    /// bar's place, up and left of this row, until the sidebar came out again (GitHub #1306). A button leaving this row
    /// comes back once AppKit is done, on the next turn. Not while this row goes itself: NSView takes its buttons out as
    /// it is freed, and a weak reference to it then stops Cra.
    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        guard !freeing, !adoptQueued, window != nil, places.contains(where: { $0.button === subview }) else { return }
        adoptQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.adoptQueued = false
            self.adopt()
        }
    }

    private var adoptQueued = false
    private var freeing = false

    deinit { freeing = true }

    required init?(coder: NSCoder) { fatalError() }

    func align(in sidebar: NSRect) {
        setFrameOrigin(NSPoint(x: TrafficLightLayout.leading - buttonFrame.minX,
                               y: sidebar.maxY - CraMetrics.titleRowCenter - buttonFrame.midY))
    }

    /// Scenarios (#1175): the green button pressed, as a click on it does.
    func debugPressZoom() { zoomWindow() }

    @objc private func closeWindow() { willAct(); browserWindow?.performClose(nil) }
    @objc private func minimizeWindow() { willAct(); browserWindow?.performMiniaturize(nil) }
    /// The green button's click: full screen, or zoom with ⌥ held.
    @objc private func zoomWindow() {
        willAct()
        guard let browserWindow else { return }
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true { browserWindow.zoom(nil) } else { browserWindow.toggleFullScreen(nil) }
    }
}

/// The dim over the floating sidebar while a sheet hangs on its window (#1519): it takes every click, scroll and
/// hover the sidebar's rows would, as AppKit's sheet dim does for the window under it.
final class SheetCoverView: NSView {
    var covering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        alphaValue = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        covering && frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override func menu(for event: NSEvent) -> NSMenu? { nil }
}

// MARK: - The floating sidebar inside the browser window (CRA_FLAGS=sidebar=window)

/// Off unless CRA_FLAGS=sidebar=window (FeatureFlags, #1927). Pages have lived in the browser window's own view tree since
/// EmbeddedPages (0.1.17), so the sidebar can float over them there, as Arc's does, instead of in two child panels. With it
/// on, each panel's content moves into a view on top of the window's content and follows the panel's frame; the panels are
/// never ordered in, so they never join a Space. Everything else (pointer, slide, shadow, ground) runs as before.
extension FloatingSidebarController {
    static let inWindow = FeatureFlags.current.sidebar == .window

    private func host(of p: NSWindow?) -> FloatingSidebarInWindowHost? { (p as? FloatingSidebarPanelBase)?.inWindowHost }

    /// The panel's content view, wherever it is hosted.
    fileprivate func content(of p: NSWindow) -> NSView? {
        guard Self.inWindow else { return p.contentView }
        return host(of: p)?.subviews.first
    }

    /// Whether the panel is on the browser window: its child window, or its content in the window.
    fileprivate func attached(_ p: NSWindow) -> Bool {
        guard Self.inWindow else { return p.parent === window }
        guard let h = host(of: p) else { return false }
        return h.superview != nil && h.window === window
    }

    /// The sidebar's content as drawn: the panel's content view, or with the sidebar in the window, what its host holds.
    var contentRoot: NSView? { Self.inWindow ? host(of: panel)?.subviews.first : panel?.contentView }

    /// A new panel's content goes into a host view for the window.
    fileprivate func adoptContent(of p: NSWindow) {
        guard Self.inWindow, let base = p as? FloatingSidebarPanelBase, let content = p.contentView else { return }
        let h = FloatingSidebarInWindowHost(panel: p)
        p.contentView = NSView(frame: content.frame)
        h.frame = content.frame
        content.frame = h.bounds
        content.autoresizingMask = [.width, .height]
        h.addSubview(content)
        base.inWindowHost = h
    }

    fileprivate func attachHosts(_ p: NSPanel, _ s: NSPanel) {
        guard let cv = window.contentView else { return }
        for w in [s, p] {
            guard let h = host(of: w) else { continue }
            // On top of the window's content, under the overlays drawn there (InWindowPanel: the ⌘T bar, the find bar, a
            // folder's preview), which take the clicks over it as their windows did.
            let overlay = cv.subviews.first { $0 is InWindowPanelHost }
            if h.superview !== cv || cv.subviews.last(where: { !($0 is InWindowPanelHost) }) !== h {
                if let overlay { cv.addSubview(h, positioned: .below, relativeTo: overlay) } else { cv.addSubview(h, positioned: .above, relativeTo: nil) }
            }
        }
        syncHosts()
        trafficLights?.adopt()
        CraLog.note("floating sidebar: in the window")
    }

    /// In the window the panel's copies of the traffic lights never see the pointer, so only the green one (which tracks
    /// it itself, for macOS's tiling menu) showed its icon on hover. The window's own lights stand in, in the sidebar's top
    /// row: macOS tracks those as usual.
    fileprivate var usesWindowLights: Bool { Self.inWindow }

    /// For the readouts: the window's own lights are the sidebar's now, out in its top row, not at the window's corner.
    var windowLightsStandIn: Bool {
        isShown && usesWindowLights && !windowFullScreen() && (window as? FloatingLightsWindow)?.floatingLightsShift != nil
    }

    /// `back`: how far a Library swipe has pushed the card back (retreat), which takes its lights with it as the panel took
    /// its own.
    fileprivate func showWindowLights(_ out: Bool, back: CGFloat = 0) {
        guard usesWindowLights, let craWindow = window as? FloatingLightsWindow else { return }
        guard out, !windowFullScreen() else { craWindow.floatingLightsShift = nil; return }
        let t = targetFrame, w = window.frame
        // From the docked spot, which on the right is already over there (CraWindow.positionTrafficLights).
        let across = TrafficLightLayout.floatingShift(sidebarX: t.minX - w.minX, dockedX: shell.trafficLightsOffset, retreat: back, side: side)
        craWindow.floatingLightsShift = CGSize(width: across, height: w.maxY - t.maxY)
    }

    fileprivate func detachHosts() {
        for w in [panel as NSWindow?, shadowPanel] { host(of: w)?.removeFromSuperview() }
    }

    /// Each host where its panel's frame is, in the window's content.
    fileprivate func syncHosts() {
        guard Self.inWindow, let cv = window.contentView else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for w in [shadowPanel as NSWindow?, panel].compactMap({ $0 }) {
            guard let h = host(of: w), h.superview === cv else { continue }
            let f = cv.convert(window.convertFromScreen(w.frame), from: nil)
            if h.frame != f { h.frame = f }
        }
        CATransaction.commit()
    }
}

/// A floating sidebar panel's content, in the browser window (CRA_FLAGS=sidebar=window). Clicks reach it only while its panel takes them,
/// and never its empty room beside the sidebar.
final class FloatingSidebarInWindowHost: NSView {
    weak var panel: NSWindow?

    init(panel: NSWindow) {
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        layer?.zPosition = 900
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let panel, !panel.ignoresMouseEvents else { return nil }
        let hit = super.hitTest(point)
        return hit === self || hit === subviews.first ? nil : hit
    }

    /// A scroll the sidebar didn't use stops here, as it stopped at the panel. The lists send a sideways gesture on up
    /// (SidebarListScrollView) for the space swipe, which the window's monitor reads before any view does, and AppKit hands
    /// what reaches the window's content to the view under it: the page, whose history swipe went back or forward with
    /// the space switch, and whose content scrolled under the sidebar (#2277).
    override func scrollWheel(with event: NSEvent) {}
}

extension NSView {
    /// The window a sheet asked from this view goes over: the floating sidebar's panel when the view is in it, which hands
    /// the sheet to its browser window as asked from the sidebar (#1519), else the view's window.
    var sheetWindow: NSWindow? { floatingSidebarPanel ?? window }

    /// The floating sidebar's panel this view is in: its window, or with the sidebar in the browser window
    /// (FloatingSidebarController.inWindow), the panel the host around it stands for. `window is FloatingSidebarPanel` alone
    /// took an in-window sidebar for the docked one: its rows' look, its hover controls, the space menu keeping it out.
    var floatingSidebarPanel: FloatingSidebarPanel? {
        if let p = window as? FloatingSidebarPanel { return p }
        var v = superview
        while let s = v {
            if let host = s as? FloatingSidebarInWindowHost { return host.panel as? FloatingSidebarPanel }
            v = s.superview
        }
        return nil
    }
}

/// A window whose lights the floating sidebar can shift into its card's top row (CraWindow). A protocol, so this file
/// builds without CraWindow in its harness.
@MainActor protocol FloatingLightsWindow: AnyObject {
    var floatingLightsShift: CGSize? { get set }
}
