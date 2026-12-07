import AppKit
import CraCEF
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Window with Arc's taller title row: the traffic lights sit 24pt from the top.
/// They always show in colour, like Dia (Arc mutes them to grey discs until hovered).
final class CraWindow: NSWindow {
    /// While Cra comes forward for a press on Picture in Picture's window (#741), a browser window takes neither the
    /// keyboard nor main: the window's overlay has the keyboard, and the browser windows stay behind the app in use
    /// (PictureInPictureChrome.pressed).
    static var stayBehindWhileComingForward = false
    override var canBecomeKey: Bool { !Self.stayBehindWhileComingForward && super.canBecomeKey }
    override var canBecomeMain: Bool { !Self.stayBehindWhileComingForward && super.canBecomeMain }

    /// AppKit's private per-button hook: the window buttons keep their colours
    /// while the window or the app is inactive (macOS 14 and 15). Nothing else about the window's
    /// inactive look changes.
    @objc(_hasActiveAppearanceForStandardWindowButton:)
    func hasActiveAppearance(forStandardWindowButton type: UInt) -> Bool { true }

    private static let activeLook = NSSelectorFromString("_hasActiveAppearanceIgnoringKeyFocus")
    private typealias Answer = @convention(c) (AnyObject, Selector) -> Bool

    /// Set while ActiveAppearanceProbe reads AppKit's own answer, which the sidebar's inactive look follows (#156).
    static var answeringProbe = false

    /// macOS 26's glass buttons ignore the per-button hook and draw grey unless the window has its active
    /// appearance (#1107), so there the window answers yes to everything but the probe. Cra's own materials
    /// take their state from the probe, not from this. macOS 14 and 15 keep AppKit's answer.
    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    func hasActiveAppearanceIgnoringKeyFocus() -> Bool {
        if #available(macOS 26, *), !Self.answeringProbe { return true }
        guard let real = class_getInstanceMethod(NSWindow.self, Self.activeLook) else { return false }
        return unsafeBitCast(method_getImplementation(real), to: Answer.self)(self, Self.activeLook)
    }

    /// Whether the window's traffic lights draw in colour (cra://debug?windowButtons): what macOS 26's glass buttons ask
    /// the window, and on macOS 14 and 15 the per-button hook those buttons read, while the window itself still
    /// answers AppKit's inactive look there.
    static func buttonsDrawActive(_ window: NSWindow) -> Bool {
        guard #available(macOS 26, *) else {
            return (window as? CraWindow)?.hasActiveAppearance(forStandardWindowButton: 0) ?? false
        }
        guard window.responds(to: activeLook), let imp = window.method(for: activeLook) else { return false }
        return unsafeBitCast(imp, to: Answer.self)(window, activeLook)
    }

    /// Esc that nothing in the window used comes here: AppKit sends cancelOperation: up from the first responder, and
    /// a rename, an Easel canvas or the Library's own views take it before the window (a field with no use for it
    /// passes it on, and keeps it: LibraryEscape). With the Spaces page's search field hidden the window itself has
    /// the keys, and Esc reached nothing that knew the Library.
    override func cancelOperation(_ sender: Any?) {
        if (windowController as? MainWindowController)?.escapeLeavesLibrary(NSApp.currentEvent, from: "nothing in the window used it") == true { return }
        super.cancelOperation(sender)
    }

    /// The real title bar is hidden under the content, so double-clicks on the
    /// header strip never reach AppKit's zoom handling. The SwiftUI header rows
    /// call this on a double-click of their empty parts; it performs the system
    /// "double-click a window's title bar" action from System Settings.
    func performTitleDoubleClickAction() {
        guard !styleMask.contains(.fullScreen) else { return }
        switch TitleBarDoubleClick(setting: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
        case .nothing: break
        case .minimize: miniaturize(nil)
        case .zoom: zoom(nil)
        }
    }

    /// The strip above the content card (the window's inset margin) stands in for the
    /// title bar there. It reaches 4 pt into the toolbar card, above its buttons, so a
    /// press just past the card's edge still counts. Movable-by-background only drags,
    /// and the toolbar takes a click as "edit URL", so the strip's presses are handled
    /// here: a double-click runs the title bar action, anything else drags the window.
    /// Edge to edge there is no margin, so only the 4 pt reaching into the toolbar (or the page) is left.
    /// The margin is the one Settings ▸ Pages ▸ Margin sets (Ideas #366, PageMargin.titleStrip).
    private var titleStripHeight: CGFloat {
        guard let shell = contentView as? ShellView else { return CGFloat(PageMargin.titleStrip(margin: PageMargin.arc, edgeToEdge: false)) }
        return CGFloat(PageMargin.titleStrip(margin: shell.pageMargin, edgeToEdge: shell.edgeToEdge))
    }

    /// Full screen is the system's to place (#308): no drag moves the window inside its Space,
    /// whether AppKit's own (title bar, background) or one of ours (`performDrag` from the title
    /// strip, the toolbar and the sidebar's top). Arc's full-screen window stays put the same way.
    /// The flags the sidebar sets while the pointer is over a draggable row stay as they were and
    /// apply again once the window leaves full screen.
    override var isMovable: Bool {
        get { super.isMovable && !styleMask.contains(.fullScreen) }
        set { super.isMovable = newValue }
    }

    override var isMovableByWindowBackground: Bool {
        get { super.isMovableByWindowBackground && !styleMask.contains(.fullScreen) }
        set { super.isMovableByWindowBackground = newValue }
    }

    override func performDrag(with event: NSEvent) {
        guard isMovable else { return }
        super.performDrag(with: event)
    }

    /// AppKit's screen-layout manager adjusts a window's frame on a move that takes it to another
    /// display (`_setFrameAfterMove:`, the server's report of a move, calls this): to the frame the
    /// window last had on that display, or, with none saved, to a proportional place on it. Meant
    /// for a display coming or going, it runs on a drag's moves and on its release as well, for a
    /// window an NSWindowController owns (a plain window is left alone), so the window jumped away
    /// from the pointer at each crossing, or at the release, and the offsets added up (three
    /// displays at 1x, 2x and 1x, 16 Nov 2026). Chromium's NativeWidgetMacNSWindow skips the same
    /// two callbacks while its move loop drags a tab across displays. Here the adjustment is skipped
    /// for every move the server reports, drags and their release; a display change, which comes
    /// another way, still gets AppKit's own adjustment.
    ///
    /// At a display crossing that adjustment is also what records the moved frame in AppKit. Skipped,
    /// AppKit kept the frame from before the crossing while the window was on the other display, and
    /// every menu opened away from the window: a `<select>`'s popup sat a display's width from its
    /// control (21 Nov 2026). So the frame the server reports is recorded here instead, where the
    /// window already is.
    @objc(_setFrameAfterMove:)
    func setFrameAfterMove(_ frameRect: NSRect) {
        guard let method = class_getInstanceMethod(NSWindow.self, Self.frameAfterMoveSelector) else { return }
        inFrameAfterMove = true
        skippedAdjustment = false
        typealias After = @convention(c) (NSWindow, Selector, NSRect) -> Void
        unsafeBitCast(method_getImplementation(method), to: After.self)(self, Self.frameAfterMoveSelector, frameRect)
        inFrameAfterMove = false
        if skippedAdjustment, frame != frameRect { setFrame(frameRect, display: false) }
    }

    @objc(_setFrame:fromAdjustmentToScreen:anchorIfNeeded:animate:)
    func setFrame(_ frameRect: NSRect, fromAdjustmentToScreen screen: NSScreen?, anchorIfNeeded anchor: UnsafePointer<CGPoint>?, animate: Bool) {
        if inFrameAfterMove {
            skippedAdjustment = true
            return
        }
        guard let method = class_getInstanceMethod(NSWindow.self, Self.frameAdjustmentSelector) else { return }
        typealias Adjust = @convention(c) (NSWindow, Selector, NSRect, NSScreen?, UnsafePointer<CGPoint>?, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Adjust.self)(self, Self.frameAdjustmentSelector, frameRect, screen, anchor, animate)
    }

    private var inFrameAfterMove = false
    private var skippedAdjustment = false
    private static let frameAfterMoveSelector = NSSelectorFromString("_setFrameAfterMove:")
    private static let frameAdjustmentSelector = NSSelectorFromString("_setFrame:fromAdjustmentToScreen:anchorIfNeeded:animate:")

    /// `cra://debug?frameAfterMove=1`: the report the window server sends after a drag, for a move
    /// onto another display, and whether AppKit's frame is the reported frame afterwards. A menu,
    /// a `<select>`'s popup or a tooltip opens where AppKit thinks the window is.
    func frameAfterMoveReadout() -> String {
        guard let here = screen, let there = NSScreen.screens.first(where: { $0 != here }) else {
            return "frame after move: one display"
        }
        let moved = NSRect(origin: NSPoint(x: there.visibleFrame.minX + 40, y: there.visibleFrame.maxY - 40 - frame.height), size: frame.size)
        setFrameAfterMove(moved)
        let result = frame == moved ? "recorded" : "stale \(NSStringFromRect(frame)) for \(NSStringFromRect(moved))"
        return "frame after move: \(result)"
    }

    /// `cra://debug?stripDoubleClick=<label>`: in window coordinates, a point half a point below the window's top edge,
    /// where AppKit takes a press to resize the window, and one in the strip above the card that this window takes
    /// (6 pt down, or less with a narrower strip), both at the first spot from 60 % of the way across that the strip has.
    func debugTitleStripPoints() -> (edge: NSPoint, strip: NSPoint)? {
        guard let content = contentView else { return nil }
        let top = content.bounds.height
        let y = top - min(6, titleStripHeight - 1)
        let x = stride(from: content.bounds.width * 0.6, to: content.bounds.width - 20, by: 4).first { x in
            isTitleStrip(content.hitTest(NSPoint(x: x, y: y)))
        }
        guard let x else { return nil }
        return (content.convert(NSPoint(x: x, y: top - 0.5), to: nil), content.convert(NSPoint(x: x, y: y), to: nil))
    }

    /// For the windowState readout: `own` when this class answers the adjustment and AppKit still
    /// has both callbacks, `appkit` when AppKit's run, `none` when AppKit no longer has them.
    static var frameAdjustment: String {
        let selectors = [frameAfterMoveSelector, frameAdjustmentSelector]
        guard selectors.allSatisfy(NSWindow.instancesRespond(to:)) else { return "none" }
        let own = selectors.allSatisfy { class_getMethodImplementation(CraWindow.self, $0) != class_getMethodImplementation(NSWindow.self, $0) }
        return own ? "own" : "appkit"
    }

    /// The press the strip above the card took, whose drags and release stay with it (TitleStripPress).
    private var stripPress = TitleStripPress()

    override func sendEvent(_ event: NSEvent) {
        // A press the strip takes keeps its drags and its release from the views under it. AppKit sends a release to the
        // view that had the last press AppKit saw: after a click on the window's top edge, its own title bar, which ran a
        // double click's zoom a second time and the window went straight back (TitleStripPress).
        let stripTakesPress = event.type == .leftMouseDown && stripTakes(event)
        switch event.type {
        case .leftMouseDown: _ = stripPress.keeps(.press(takenByStrip: stripTakesPress))
        case .leftMouseDragged: if stripPress.keeps(.drag) { return }
        case .leftMouseUp: if stripPress.keeps(.release) { return }
        default: break
        }
        // ⌘. while an agent's pill is up here: Take Over (AgentPill). Here, because a key for the
        // page goes from Chrome's application straight to this window: no local key monitor
        // sees it, and the page would make it Escape before the menu's Stop Loading.
        if event.type == .keyDown, AgentPill.isTakeOverKey(event),
           (windowController as? MainWindowController)?.takeOverFromAgent() == true { return }
        // Esc or a click outside a sidebar ⌃Space slid out sends it back (#1094); a click goes on to what it hit.
        if [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           (windowController as? MainWindowController)?.endKeyRevealIfAsked(by: event) == true { return }
        if stripTakesPress {
            if event.clickCount == 2 { performTitleDoubleClickAction() } else { performDrag(with: event) }
            return
        }
        // A press on the page beside the open Library that leaves it, with its drags and release, before AppKit hands
        // them to the page (Settings ▸ Tabs ▸ "Click beside the Library closes it").
        if (windowController as? MainWindowController)?.keepsClickBesideLibrary(event) == true { return }
        super.sendEvent(event)
    }

    /// Whether a left press belongs to the strip above the card (with the 4 pt of the toolbar card it reaches into).
    private func stripTakes(_ event: NSEvent) -> Bool {
        guard WindowDragRegion.allows(event, in: self), let content = contentView,
              event.locationInWindow.y >= content.bounds.height - titleStripHeight else { return false }
        return isTitleStrip(content.hitTest(content.convert(event.locationInWindow, from: nil)))
    }

    /// The sidebar, web content and native controls handle their own presses. Content
    /// fullscreen also leaves no title strip to drag.
    private func isTitleStrip(_ view: NSView?) -> Bool {
        var v = view
        while let current = v {
            if current is SidebarView || current is NSControl || current is NSTextView
                || NSStringFromClass(type(of: current)) == "WebContentsViewCocoa" { return false }
            if let shell = current as? ShellView, shell.contentFullscreen { return false }
            v = current.superview
        }
        return view != nil
    }

    /// Arc hides the traffic lights with the sidebar; the floating sidebar carries its
    /// own set (FloatingSidebarController). Full screen keeps them in the revealed title bar.
    var trafficLightsHidden = false {
        didSet { if trafficLightsHidden != oldValue { updateTrafficLights(animated: isVisible) } }
    }
    private var appliedTrafficLightsHidden = false

    struct DockedLibraryControls: Equatable {
        var offset: CGFloat
        var opacity: CGFloat
    }

    var dockedLibraryControls: DockedLibraryControls? {
        didSet {
            guard dockedLibraryControls != oldValue else { return }
            positionTrafficLights()
            guard !styleMask.contains(.fullScreen), !leavingFullScreen else { return }
            let opacity = dockedLibraryControls?.opacity ?? (appliedTrafficLightsHidden ? 0 : 1)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = standardWindowButton(type) else { continue }
                // At zero, use AppKit's hidden state, not alpha zero: ⌘M still
                // needs its native minimize button to have nonzero alpha.
                button.alphaValue = opacity > 0 ? opacity : 1
                button.isHidden = opacity == 0
            }
        }
    }

    /// Entering or leaving full screen changes whether the lights show (#308), so they are
    /// recomputed then rather than waiting for a layout pass to reach `layoutIfNeeded`.
    func fullScreenChanged() {
        leavingFullScreen = false
        updateTrafficLights(animated: false, fullScreenChanged: true)
    }

    /// AppKit announced the way out of full screen: with the sidebar hidden the lights go now, not once it has ended (#1175).
    func fullScreenWillExit() {
        leavingFullScreen = true
        updateTrafficLights(animated: false)
    }
    private var leavingFullScreen = false

    /// Scenarios (#1177): the window's lights shown again as it leaves full screen, as AppKit does on macOS 27 when it
    /// puts the title bar back into the window (cra://debug?fullScreenExitShowsLights=1).
    static var exitShowsLightsForTests = false
    func showLightsAsAppKitDoes() {
        guard Self.exitShowsLightsForTests else { return }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(type)?.isHidden = false }
    }

    private func updateTrafficLights(animated: Bool, fullScreenChanged: Bool = false) {
        let hide = TrafficLightLayout.windowButtonsHidden(sidebarHidden: trafficLightsHidden, fullScreen: styleMask.contains(.fullScreen),
                                                          leavingFullScreen: leavingFullScreen)
        // The end of a way into or out of full screen sets them again: AppKit can show them as it puts the title bar
        // back, and hidden as the exit started they stayed over the toolbar in the window (#1177).
        guard TrafficLightLayout.setsWindowButtons(hidden: hide, applied: appliedTrafficLightsHidden,
                                                   fullScreenChanged: fullScreenChanged) else { return }
        appliedTrafficLightsHidden = hide
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        // Hidden buttons rest at alpha 1: AppKit refuses to miniaturize a window whose
        // minimize button has alpha 0 (⌘M and the floating sidebar's yellow button did nothing).
        guard animated, !(hide && buttons.allSatisfy(\.isHidden)) else {
            for b in buttons { b.alphaValue = 1; b.isHidden = hide }
            parkTrafficLights(hide)
            // Already parked, they may still be where AppKit put them back (#1177).
            if fullScreenChanged { positionTrafficLights() }
            return
        }
        if !hide {
            parkTrafficLights(false)
            for b in buttons where b.isHidden { b.alphaValue = 0; b.isHidden = false }
        }
        // Same timing as the sidebar's slide (ShellView.animateSidebar).
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.085
            for b in buttons { b.animator().alphaValue = hide ? 0 : 1 }
        } completionHandler: { [weak self] in
            guard let self, self.appliedTrafficLightsHidden == hide else { return }
            for b in buttons { b.isHidden = hide; b.alphaValue = 1 }
            if hide { self.parkTrafficLights(true) }
        }
    }

    /// Hidden lights also wait outside the window, `parkedShift` left of their spot and spaced as they
    /// were. With the sidebar hidden the toolbar's toggle and ← sit where they were, and on macOS 27.2
    /// a click on ← there did nothing or zoomed the window (GitHub #449; on 26 the toolbar gets it).
    /// Out of the window, hidden buttons can't take a press on any macOS.
    private var trafficLightsParked = false
    private static let parkedShift: CGFloat = 1000

    private func parkTrafficLights(_ parked: Bool) {
        guard parked != trafficLightsParked else { return }
        trafficLightsParked = parked
        positionTrafficLights()
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        positionTrafficLights()
        updateTrafficLights(animated: false)
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        positionTrafficLights()
    }

    /// Also from the shell's layout while the sidebar is on the right, where the lights go with it.
    func positionTrafficLights() {
        // Full screen is the system's to place, except lights still out of the window (#449).
        let fullScreen = styleMask.contains(.fullScreen)
        // The system's spacing between the buttons stays (20 pt on macOS 15, 23 on 26, #445).
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        // In the sidebar's top row, wherever the sidebar docks (#464). Parked lights wait left of the
        // window whatever the side (#449: 1000 pt left of a right-hand sidebar's would still be inside),
        // and full screen's come back to the system's left-hand spot.
        // The docked Library fade can hide buttons while their row is still inside the
        // window. Park those buttons as well so AppKit cannot intercept a click (#449).
        let parked = fullScreen || leavingFullScreen
            ? trafficLightsParked
            : dockedLibraryControls.map { $0.opacity == 0 } ?? trafficLightsParked
        let offset = parked || fullScreen ? 0
            : Double(dockedLibraryControls?.offset ?? (contentView as? ShellView)?.trafficLightsOffset ?? 0)
        let xs = TrafficLightLayout.originsX(system: buttons.map { Double($0.frame.minX) }, leading: TrafficLightLayout.leading + offset)
        for (b, x) in zip(buttons, xs) {
            guard let sv = b.superview else { continue }
            if fullScreen, trafficLightsParked || b.frame.minX > -Self.parkedShift / 2 { continue }
            let x = CGFloat(x) - (parked ? Self.parkedShift : 0)
            let y = sv.bounds.height - CraMetrics.titleRowCenter - b.frame.height / 2
            let target = NSPoint(x: x, y: y)
            if abs(b.frame.origin.x - target.x) > 0.5 || abs(b.frame.origin.y - target.y) > 0.5 {
                b.setFrameOrigin(target)
            }
        }
    }
}

/// A sidebar swipe's detent tick (performSwipeHaptic). It counts for scenarios, as `SidebarReorderTick` does (#942).
@MainActor
enum SidebarSwipeTick {
    static var count = 0
}
