import AppKit

@main
enum FloatingSidebarTests {
    private static var checks = 0

    /// A video on Safari's engine coming back from the system's Picture in Picture window (utility level) comes back
    /// under the floating sidebar: its panels go above that window meanwhile, then back (#1844).
    // promise: #1844
    @MainActor
    private static func liftsOverPictureInPicture(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        let panels = window.childWindows ?? []
        let normal = panel.level
        sidebar.craInFront = { true }
        sidebar.liftOverPictureInPicture(true)
        expect(panels.allSatisfy { $0.level.rawValue > PictureInPictureReturn.systemWindowLevel },
               "the sidebar and its shadow go over the system's Picture in Picture window while the video comes back")
        sidebar.liftOverPictureInPicture(true)
        sidebar.liftOverPictureInPicture(false)
        expect(panels.allSatisfy { $0.level == normal }, "and back to their level once it is home, however often asked")
        sidebar.liftOverPictureInPicture(true)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        expect(panel.level == normal, "another app coming forward ends it at once")
        sidebar.craInFront = { false }
        sidebar.liftOverPictureInPicture(true)
        expect(panel.level == normal, "with another app in front the sidebar never goes over its windows")
        sidebar.craInFront = { true }
    }

    @MainActor
    static func main() {
        geometry()
        revealsOverAFullscreenPage()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // The ground is for macOS with transparency on (SidebarBackdrop.floatingGround), and the harness reads the
        // Mac's own Reduce transparency: on GitHub's macOS runner it is on, so the check failed there on every run
        // (8 Dec 2026) while passing here. Run it with the switch off, as the readout's scenario does, then hand
        // the switch back to the Mac.
        ReduceTransparency.shared.force(false)
        groundFollowsTheWindow()
        groundKeepsItsBlurWhileTheGroupResolves()
        groundCapturesThePageUnderTheSidebar()
        groundIsOpaqueUnderItsCapture()
        groundBaseLeavesOnceOut()
        opaqueCoverSurvivesPaletteChanges()
        nativeLightMaterialSurvivesSpaceSwipe()
        equivalentLightMaterialsDoNotNeedACover()
        backdropReconcilesAfterPageHandoff()
        sharedGroundFollowsAndSettles()
        mixedGroundFinishesAndCancels()
        hiddenSidebarForgetsTheSwipe()
        tintHandoffAndColourProbe()
        colourProbeAtAPoint()
        fullScreenTitleBarBacking()
        scenarioPointerStandsForAnActiveUser()
        coveredWindowStopsPolling()
        ReduceTransparency.shared.force(nil)
        // CRA_FLAGS=sidebar=window (scripts/test-floating-sidebar.sh's second run): the sidebar drawn in the browser window.
        if FloatingSidebarController.inWindow {
            drawnInTheWindow()
            followsARounderWindowCorner()
            lightsStandInOnTheRight()
            lightsSlideWithTheSidebar(.left)
            lightsSlideWithTheSidebar(.right)
            print("Floating sidebar in the window: \(checks) checks passed")
            return
        }
        let window = ButtonWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = shell
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        // No mouse button held, whatever the Mac's real mouse is doing: another test's drag made the hide checks fail.
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        // Do not install the pointer timer or post input events. The real controller
        // and AppKit animation completions run with an offscreen disposable panel.
        sidebar.show()
        expect(sidebar.isShown && shell.sidebarDetached, "show attaches the sidebar to its panel")
        let panel = window.childWindows!.first { $0 is FloatingSidebarPanel }!
        spaceMenuHoldsTheFloatingSidebar(window: window, sidebar: sidebar, panel: panel as! FloatingSidebarPanel)
        windowButtonGroup(panel: panel, window: window, sidebar: sidebar)
        lightsFollowTheBrowserWindow(panel: panel, window: window)
        buttonsOutliveTheirWindow()
        arcsReveal(window: window, sidebar: sidebar, panel: panel)
        clicksFocusTheWindow(panel: panel, window: window)
        clicksFocusTheWindowFromSettings(panel: panel, window: window)
        liftsOverPictureInPicture(window: window, sidebar: sidebar, panel: panel)

        sidebar.hide(animated: true)
        expect(!sidebar.isShown && shell.sidebarDetached, "animated hide remains in flight before completion")
        sidebar.show()
        // The panel keeps its room for the reveal's swing until the slide's completion, which a busy machine delivers after
        // the layers have stopped (CI, 21 Dec 2026): the widths below are read without that room.
        drainAnimations(until: { abs(panel.frame.width - (shell.sidebarWidth + FloatingSidebarGeometry.margin)) < 0.5 })
        expect(sidebar.isShown && shell.sidebarDetached && panel.parent === window && panel.isVisible,
               "an old hide completion must not remove a newly revealed panel")
        expect(shell.sidebarHost.window === panel, "the revealed sidebar retains its native panel owner")

        // The floating sidebar's edge drags the width through the shell's handle.
        var saved: CGFloat?
        shell.resizeHandle.onDrag = { shell.sidebarWidth += $0 }
        shell.resizeHandle.onEnd = { saved = shell.sidebarWidth }
        let edge = shell.sidebarHost.superview?.subviews.compactMap { $0 as? ResizeHandleView }.first
        expect(edge.map { !$0.isHidden && abs($0.frame.maxX - shell.sidebarHost.frame.maxX) < 0.5 } == true,
               "the floating sidebar has a resize strip on its right edge")
        // The strip's top reaches the hidden title bar's band, where AppKit (macOS 27) zooms the window for a double click
        // on a view that doesn't mark itself out by this name, as NSControl does: the double click is the strip's (#1671).
        let opaque = NSSelectorFromString("_opaqueRectForWindowMoveWhenInTitlebar")
        expect(edge.map { e in
            typealias Rect = @convention(c) (AnyObject, Selector) -> NSRect
            return e.responds(to: opaque) && unsafeBitCast(e.method(for: opaque), to: Rect.self)(e, opaque) == e.bounds
        } == true, "the resize strip keeps a double click from the title bar's zoom (#1671)")
        let panelWidth = panel.frame.width
        edge?.onDrag?(40)
        edge?.onEnd?()
        expect(shell.sidebarWidth == 368 && saved == 368, "dragging the floating edge resizes and saves the width")
        expect(panel.frame.width == panelWidth + 40 && shell.sidebarHost.frame.width == 368
               && abs(edge!.frame.maxX - shell.sidebarHost.frame.maxX) < 0.5,
               "the panel, sidebar and strip follow the new width")
        edge?.onDrag?(-40)
        // A whole drag from the floating edge reaches the shell's handle too (#287: Arc's resize
        // works from the start width and the pointer's speed).
        var began = false, got: (CGFloat, CGFloat)?
        shell.resizeHandle.onBegin = { began = true }
        shell.resizeHandle.onResize = { t, v in got = (t, v); shell.sidebarWidth = 328 + t }
        edge?.onBegin?()
        edge?.onResize?(20, 15)
        expect(began && got.map { $0 == 20 && $1 == 15 } == true && shell.sidebarHost.frame.width == 348,
               "the floating edge hands the drag's start, translation and speed to the shell")
        // Double-click restores Arc's default (228 pt snap) width through the shell (#819).
        var reset = false
        shell.resizeHandle.onDoubleClick = {
            reset = true
            shell.sidebarWidth = 228
        }
        shell.sidebarWidth = 400
        edge?.onDoubleClick?()
        let resetPanelWidth = panel.frame.width
        expect(reset && shell.sidebarWidth == 228 && shell.sidebarHost.frame.width == 228
               && abs(edge!.frame.maxX - shell.sidebarHost.frame.maxX) < 0.5,
               "double-clicking the floating edge resets width through the shell")
        expect(abs(resetPanelWidth - (228 + FloatingSidebarGeometry.margin)) < 0.5,
               "the floating panel follows the reset width")
        shell.resizeHandle.onResize?(0, 0)
        shell.resizeHandle.onBegin = nil
        shell.resizeHandle.onResize = nil
        shell.resizeHandle.onDrag = nil
        shell.resizeHandle.onEnd = nil
        shell.resizeHandle.onDoubleClick = nil

        // Multiple animation completions can be queued; only the latest show owns it.
        sidebar.hide(animated: true)
        sidebar.show()
        sidebar.hide(animated: true)
        sidebar.show()
        drainAnimations()
        expect(sidebar.isShown && shell.sidebarDetached && panel.parent === window && panel.isVisible,
               "rapid edge re-entry leaves the latest reveal visible")

        sidebar.hide(animated: true)
        sidebar.prepareForAnchoring()
        expect(!sidebar.isShown && !shell.sidebarDetached && shell.sidebarHost.superview === shell,
               "anchoring during hide immediately brings the sidebar home")
        expect(shell.floatingSidebar && panel.parent == nil && !panel.isVisible,
               "anchoring preserves the floating start frame while removing its panel")
        drainAnimations()
        expect(shell.floatingSidebar && shell.sidebarHost.superview === shell,
               "a stale hide completion must not overwrite the anchoring start state")

        sidebar.show()
        sidebar.hide(animated: true)
        sidebar.hide(animated: false)
        expect(!shell.sidebarDetached && panel.parent == nil && !panel.isVisible,
               "a synchronous hide finishes an in-flight animated hide immediately")
        drainAnimations()
        expect(!sidebar.isShown && !shell.sidebarDetached && !panel.hasShadow,
               "late show and hide completions cannot revive a hidden panel or shadow")

        sidebar.show()
        sidebar.hide(animated: true)
        drainAnimations()
        expect(!sidebar.isShown && !shell.sidebarDetached && !shell.floatingSidebar,
               "an uninterrupted hide still reattaches the sidebar normally")

        recognizesTheKeyWindow(window: window, sidebar: sidebar, panel: panel)
        pointerPastTheLeftEdge(window: window, sidebar: sidebar)
        theRevealSwingsPastItsEdge(window: window, sidebar: sidebar, panel: panel)
        thePanelsStayInsideTheWindow(window: window, sidebar: sidebar, panel: panel)
        noStandInLightsInFullScreen(sidebar: sidebar, panel: panel)
        staysInsideTheWindowsCorners(window: window, sidebar: sidebar, panel: panel)
        theShadowStaysUnderTheSidebar(window: window, sidebar: sidebar, panel: panel)
        anEmptyWindowKeepsItOut(window: window, sidebar: sidebar)
        heldOpenComesOutInPlace(window: window, sidebar: sidebar, panel: panel)
        dockingFromHeldOpenHasOneOwner(window: window, sidebar: sidebar, panel: panel)
        dockingARevealedSidebarCanBeSuperseded(window: window, sidebar: sidebar, panel: panel)
        comesOutOnTheRight(window: window, sidebar: sidebar, shell: shell)
        restsOnTheCardsEdgeAtANarrowMargin(window: window, sidebar: sidebar, shell: shell)
        aStillPointerWaitsToMove(window: window, sidebar: sidebar)
        captureKeepsTheSidebarIn(window: window, sidebar: sidebar)
        aPointerInsideTheSidebarBringsNothingOut(window: window, sidebar: sidebar)

        // #136: the background timer runs only during an edge dwell.
        sidebar.keyWindow = { nil }
        sidebar.install()
        expect(!sidebar.isPolling, "an inactive app installs no pointer timer")
        aSheetSendsTheSidebarAway(window: window, sidebar: sidebar)
        anExposedEdgeRevealsWithoutFocus(sidebar: sidebar)
        theDocksBarDoesNotCoverTheEdge(window: window, sidebar: sidebar)
        anEdgeTriggerDoesNotCoverTheEdgeInFullScreen(window: window, sidebar: sidebar)
        theLogSaysWhyTheEdgeBringsNothingOut(window: window, sidebar: sidebar)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        expect(sidebar.isPolling, "becoming active starts the pointer timer")
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        expect(!sidebar.isPolling, "leaving the app stops it")
        aWindowMovesUnderAStillPointer(window: window, sidebar: sidebar)
        theWaitEndsOnTime(window: window, sidebar: sidebar)

        // With the sidebar anchored there is nothing to float: no timer, so an idle Cra in front
        // doesn't wake 30 times a second for it.
        var hidden = false
        sidebar.sidebarHidden = { hidden }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        expect(!sidebar.isPolling, "an anchored sidebar installs no pointer timer")
        hidden = true
        sidebar.sidebarVisibilityChanged()
        expect(sidebar.isPolling, "hiding the sidebar starts the pointer timer")
        sidebar.pointerSample(at: CGPoint(x: sidebar.shell.bounds.minX + 2, y: sidebar.shell.bounds.midY))
        expect(sidebar.debugDwellEnd != nil, "the strip is waiting for the pointer")
        hidden = false
        sidebar.sidebarVisibilityChanged()
        expect(!sidebar.isPolling && sidebar.debugDwellEnd == nil && !sidebar.staged, "anchoring cancels the edge wait")
        inFrontEventsBringTheMoves(window: window, sidebar: sidebar, hide: { hidden = $0 })
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        window.close()
        print("Floating sidebar: \(checks) checks passed")
    }

    // promise: #1765
    /// A scenario's pointer (cra://debug?hoverPointer=) stands for someone using Cra: a view whose hover needs Cra active
    /// (the Home Page's rows, the Library's grids) hovers under it in a test copy behind other apps, and stops once the
    /// real pointer is back while Cra isn't active. The harness app is never active.
    @MainActor
    private static func scenarioPointerStandsForAnActiveUser() {
        final class Row: NSView, PointerHovering {
            var on = false
            var pointerHovered: Bool { on }
            var pointerHoverNeedsActiveApp: Bool { true }
            func pointerHoverChecked(_ inside: Bool) { on = inside }
        }
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 200, height: 100), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let row = Row(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView = row
        window.orderFront(nil)
        defer { PointerHover.useRealPointer(); window.close() }
        expect(!NSApp.isActive, "the harness app is in the background, as a scenario's test copy")
        PointerHover.pointer = { _ in NSPoint(x: 50, y: 50) }
        row.recheckPointer()
        expect(PointerHover.scenarioPointer && row.on, "a scenario's pointer on a view that needs Cra active hovers it")
        PointerHover.useRealPointer()
        row.recheckPointer()
        expect(!PointerHover.scenarioPointer && !row.on, "the real pointer back, Cra in the background, it doesn't")
    }

    /// The native menu lives outside the panel's hit region. It owns the sidebar during
    /// tracking, then briefly hands off to the selected action before pointer rules resume.
    @MainActor
    private static func spaceMenuHoldsTheFloatingSidebar(window: NSWindow, sidebar: FloatingSidebarController,
                                                         panel: FloatingSidebarPanel) {
        let menu = NSMenu(title: "Space")
        let unrelated = NSMenu(title: "Unrelated")
        let pointerOnPage = CGPoint(x: window.frame.width - 80, y: window.frame.height / 2)
        let originalClock = sidebar.now
        var time: TimeInterval = 100
        sidebar.now = { time }
        defer {
            sidebar.now = originalClock
            sidebar.show()
            drainAnimations()
        }

        panel.spaceMenuWillOpen(menu)
        sidebar.pointerSample(at: pointerOnPage)
        expect(sidebar.isShown, "a Space menu keeps the floating sidebar out when the pointer leaves the panel")

        panel.spaceMenuDidClose(unrelated, at: time)
        time += 1
        sidebar.pointerSample(at: pointerOnPage)
        expect(sidebar.isShown, "another menu closing cannot cancel Space menu tracking")

        panel.spaceMenuDidClose(menu, at: time)
        time += 0.10
        sidebar.pointerSample(at: pointerOnPage)
        expect(sidebar.isShown, "the menu action still has time to open its editor after native tracking ends")

        time += 0.10
        sidebar.pointerSample(at: pointerOnPage)
        expect(!sidebar.isShown, "a cancelled Space menu releases the sidebar after the handoff")
        drainAnimations()
        expect(!panel.isVisible, "the sidebar panel actually retracts after the handoff")
    }

    /// At a page margin narrower than Arc's 5 pt (Ideas #366) the sidebar rests on the page card's edge, with
    /// the corner radius the shell gives it, and its shadow's round follows. It rested 5 pt in with 12 pt
    /// corners whatever the margin: a strip of the page showed between the window's rim and the sidebar, and
    /// a wedge of it in each corner.
    @MainActor
    private static func restsOnTheCardsEdgeAtANarrowMargin(window: NSWindow, sidebar: FloatingSidebarController, shell: ShellView) {
        func out(margin: Double) -> (left: CGFloat, top: CGFloat, bottom: CGFloat, corner: CGFloat) {
            shell.pageMargin = margin
            sidebar.show()
            drainAnimations()
            let panel = window.childWindows!.first { $0 is FloatingSidebarPanel }!
            let slider = shell_slider(panel)!, w = window.frame
            let body = panel.convertToScreen(slider.convert(slider.bounds, to: nil))
            return (body.minX - w.minX, w.maxY - body.maxY, body.minY - w.minY, slider.layer!.cornerRadius)
        }
        let narrow = out(margin: 4)
        expect(abs(narrow.left - 4) < 0.5 && abs(narrow.top - 4) < 0.5 && abs(narrow.bottom - 4) < 0.5,
               "at a 4 pt page margin the floating sidebar rests 4 pt in, on the card's edge: no strip of the page beside it (\(narrow))")
        expect(sidebar.edgeReadout == "left 4" && sidebar.shadowReadout == "0,0,0,0 top 4 r12",
               "the readout says so, and the shadow lies under it (\(sidebar.edgeReadout) \(sidebar.shadowReadout))")
        sidebar.hide(animated: false)
        // At 5 pt the card's corners are 11 pt (a 16 pt window corner less the margin) and the sidebar stands on them.
        let five = out(margin: 5)
        expect(abs(five.left - 5) < 0.5 && five.corner == 11,
               "its corners are the card's where it stands on the card's edge, not 12 pt cut inside them (\(five))")
        expect(sidebar.shadowReadout == "0,0,0,0 top 5 r11", "the readout says so (\(sidebar.shadowReadout))")
        sidebar.hide(animated: false)
        // At 1 pt the card's corners are 15 pt, rounder than Arc's 12: a 12 pt corner reached past them into the
        // rim and past the window's own outline, which cut it off.
        let one = out(margin: 1)
        expect(abs(one.left - 1) < 0.5 && one.corner == 15,
               "on the card's edge its corners are the card's also where those are rounder than 12 pt (\(one))")
        expect(sidebar.shadowReadout == "0,0,0,0 top 1 r15", "the readout says so (\(sidebar.shadowReadout))")
        sidebar.hide(animated: false)
        let arc = out(margin: PageMargin.arc)
        expect(abs(arc.left - 5) < 0.5 && abs(arc.top - 5) < 0.5 && arc.corner == 12, "at Arc's 10 pt it rests Arc's 5 pt in with Arc's 12 pt corners (\(arc))")
        sidebar.hide(animated: false)
    }

    // promise: #2275
    /// On macOS 27 a window by a rounded screen corner rounds that corner more, and the sidebar resting in it rounds with
    /// it (the shell's sidebarRadii, CraCore FloatingSidebarGeometry.corners): its corner there, the outline round it in
    /// one arc, and its backdrops (blur, ground), which its per-corner mask doesn't clip, each masked themselves. A window
    /// with one radius again leaves nothing cut corner by corner.
    @MainActor
    private static func followsARounderWindowCorner() {
        let window = LightsWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 700),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = shell
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        defer { sidebar.hide(animated: false); window.close() }
        sidebar.show()
        drainAnimations()
        guard let panel = sidebar.panelWindow, let slider = shell_slider(panel) else {
            expect(false, "the sidebar comes out in the window")
            return
        }
        expect(!sidebar.cornersReadout.contains("corners="), "one radius: nothing per corner (\(sidebar.cornersReadout))")
        // Arc's outline on, as a dark space has it, so the rounder corner gets its arc.
        slider.layer?.borderWidth = 1
        slider.layer?.borderColor = NSColor(white: 1, alpha: 0.3).cgColor
        shell.standInRadii = WindowCorners(topLeft: 12, topRight: 12, bottomLeft: 36, bottomRight: 12)
        shell.onWindowCornersChange?()
        window.contentView?.layoutSubtreeIfNeeded()
        expect(sidebar.cornersReadout.hasSuffix(" corners=12,12,36,12 arcs=1 backdrops=rounded"),
               "its bottom-left corner rounds with the window's, its outline runs round it, its backdrops are masked too (\(sidebar.cornersReadout))")
        expect(slider.layer?.cornerRadius == 12 && LayerCorners.hasMask(slider.layer!), "12 pt everywhere else, the rounder one by its mask")

        // The blur's mask image: clear in a rounded corner's tip, solid in the middle, at any size it stretches to.
        let mask = FloatingSidebarController.cornersMaskImage(WindowCorners(topLeft: 12, topRight: 12, bottomLeft: 36, bottomRight: 12), curve: .continuous)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        mask.draw(in: NSRect(x: 0, y: 0, width: 200, height: 400))
        NSGraphicsContext.restoreGraphicsState()
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        // Bitmap rows run top down: the bottom-left tip is at row 399.
        expect(alpha(100, 200) > 0.9 && alpha(3, 396) < 0.1 && alpha(3, 3) > 0.3 && alpha(4, 392) < 0.5,
               "the mask is solid but in the rounder bottom-left corner, cut 36 pt round (\(alpha(100, 200)) \(alpha(3, 396)) \(alpha(3, 3)) \(alpha(4, 392)))")

        shell.standInRadii = nil
        shell.onWindowCornersChange?()
        window.contentView?.layoutSubtreeIfNeeded()
        expect(!sidebar.cornersReadout.contains("corners=") && !LayerCorners.hasMask(slider.layer!),
               "back to one radius, nothing is cut corner by corner (\(sidebar.cornersReadout))")
        slider.layer?.borderWidth = 0
    }

    /// GitHub #464: with the sidebar on the right, its panel stands on the window's right edge, the
    /// sidebar rests Arc's 5 pt in from it, and its resize strip is the edge beside the page, its left.
    // promise: #635
    /// A swipe out of the Library (or ⇧⌘L / Esc out of one a hidden sidebar opened) hides the sidebar with
    /// the pointer resting where it was, in the edge strip in the report: the strip's wait brought the
    /// floating sidebar straight back out over the page. As in Arc, it waits for the pointer to move.
    @MainActor
    private static func aStillPointerWaitsToMove(window: NSWindow, sidebar: FloatingSidebarController) {
        var clock: TimeInterval = 900
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.hide(animated: false)
        let edge = CGPoint(x: 4, y: sidebar.shell.bounds.midY)
        func sample(_ p: CGPoint, at t: TimeInterval) {
            clock = t
            sidebar.pointerSample(at: p)
        }
        sidebar.waitForPointerToMove(from: edge)
        for t in [900.0, 900.2, 900.5, 901.5] { sample(edge, at: t) }
        expect(!sidebar.isShown && !sidebar.staged, "a pointer resting in the strip as the sidebar goes brings nothing out")
        sample(CGPoint(x: edge.x + 0.4, y: edge.y), at: 902)
        expect(!sidebar.isShown && sidebar.stillPointer != nil, "less than a point is the same place")
        sample(CGPoint(x: edge.x, y: edge.y + 3), at: 903)
        sample(CGPoint(x: edge.x, y: edge.y + 3), at: 903.2)
        expect(sidebar.isShown && sidebar.stillPointer == nil, "moved inside the strip, it comes out after the usual wait")
        sidebar.hide(animated: false)
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #1583
    /// The reporter's steps: the sidebar hidden, ⇧⌘2's Capture up, a selection dragged to the window's edge. The sidebar
    /// stays in while the capture is up (it would cover what is being taken), and the edge brings it out again after.
    @MainActor
    private static func captureKeepsTheSidebarIn(window: NSWindow, sidebar: FloatingSidebarController) {
        var clock: TimeInterval = 1900
        var capturing = true
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.capturing = { capturing }
        sidebar.hide(animated: false)
        let edge = CGPoint(x: 3, y: sidebar.shell.bounds.midY)
        func sample(_ p: CGPoint, at t: TimeInterval) {
            clock = t
            sidebar.pointerSample(at: p)
        }
        sample(CGPoint(x: 400, y: edge.y), at: 1900)
        for (i, y) in [edge.y, edge.y + 5, edge.y + 10, edge.y + 15].enumerated() { sample(CGPoint(x: edge.x, y: y), at: 1901 + Double(i) * 0.3) }
        sidebar.edgeHovered()
        expect(!sidebar.isShown && !sidebar.staged, "the pointer at the edge leaves the sidebar in while Capture is up")
        capturing = false
        sample(CGPoint(x: edge.x, y: edge.y + 20), at: 1903)
        sample(CGPoint(x: edge.x, y: edge.y + 20), at: 1903.3)
        expect(sidebar.isShown, "once the capture is done the edge brings it out again")
        sidebar.hide(animated: false)
        sidebar.capturing = { false }
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #1841
    /// The reporter's steps: the floating sidebar out, then ⌘Q. Arc's slides away under Quit's sheet, the scrim covers
    /// the window, and the edge brings nothing out until the sheet is answered. A question asked from the sidebar itself
    /// (Delete Live Folder) keeps it out under the dim, as #1519 locked.
    @MainActor
    private static func aSheetSendsTheSidebarAway(window: NSWindow, sidebar: FloatingSidebarController) {
        final class Sheet: NSPanel, SidebarAskedSheet { var askedFromSidebar = false }
        func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        func makeSheet(fromSidebar: Bool) -> Sheet {
            let sheet = Sheet(contentRect: NSRect(x: 0, y: 0, width: 260, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
            sheet.isReleasedWhenClosed = false
            sheet.askedFromSidebar = fromSidebar
            return sheet
        }
        var clock: TimeInterval = 2900
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        let edge = CGPoint(x: 3, y: sidebar.shell.bounds.midY)
        func sample(_ p: CGPoint, at t: TimeInterval) {
            clock = t
            sidebar.pointerSample(at: p)
        }
        sidebar.show()
        drainAnimations()
        let quit = makeSheet(fromSidebar: false)
        window.beginSheet(quit)
        spin()
        drainAnimations()
        expect(sidebar.sheetUp && !sidebar.isShown, "Quit's sheet sends the floating sidebar away")
        sample(CGPoint(x: 400, y: edge.y), at: 2900)
        for (i, y) in [edge.y, edge.y + 5, edge.y + 10, edge.y + 15].enumerated() { sample(CGPoint(x: edge.x, y: y), at: 2901 + Double(i) * 0.3) }
        sidebar.edgeHovered()
        expect(!sidebar.isShown && !sidebar.staged, "the edge brings nothing out while the sheet is up")
        window.endSheet(quit)
        spin()
        expect(!sidebar.sheetUp, "answered")
        sample(CGPoint(x: edge.x, y: edge.y + 20), at: 2903)
        sample(CGPoint(x: edge.x, y: edge.y + 20), at: 2903.3)
        expect(sidebar.isShown, "once the sheet is answered the edge brings it out again")
        let delete = makeSheet(fromSidebar: true)
        window.beginSheet(delete)
        spin()
        expect(sidebar.sheetUp && sidebar.isShown, "a question asked from the sidebar keeps it out under the dim (#1519)")
        window.endSheet(delete)
        spin()
        sidebar.hide(animated: false)
        sidebar.keyWindow = { nil }
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #679
    /// The reporter's steps: the floating sidebar out, the pointer moved in over it (not left at the
    /// screen's edge), into the Library and out with two fingers. The sidebar goes with the pointer
    /// resting over where it was; only the edge strip (or a throw past the window's edge) brings it out
    /// again, and cra.log now says what did, with the pointer's place, so a report can show it.
    @MainActor
    private static func aPointerInsideTheSidebarBringsNothingOut(window: NSWindow, sidebar: FloatingSidebarController) {
        var clock: TimeInterval = 950
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.hide(animated: false)
        CraLog.notes = []
        let inside = CGPoint(x: 150, y: sidebar.shell.bounds.midY)
        func sample(_ p: CGPoint, at t: TimeInterval) {
            clock = t
            sidebar.pointerSample(at: p)
        }
        sidebar.waitForPointerToMove(from: inside)
        for t in [950.0, 950.3, 951.0, 952.0] { sample(inside, at: t) }
        expect(!sidebar.isShown, "the pointer resting over where the sidebar was brings nothing out")
        for (i, x) in [150.0, 120, 90, 60, 30].enumerated() { sample(CGPoint(x: x, y: inside.y), at: 953 + Double(i) * 0.1) }
        expect(!sidebar.isShown && !CraLog.notes.contains { $0.hasPrefix("floating sidebar out") },
               "moving over the page, short of the edge strip, brings nothing out either")
        let edge = CGPoint(x: 3, y: inside.y)
        sample(edge, at: 954)
        sample(edge, at: 954.3)
        expect(sidebar.isShown, "the edge strip brings it out after its wait")
        expect(CraLog.notes.contains { $0.hasPrefix("floating sidebar out: the edge strip, pointer at 3,") },
               "cra.log says the strip brought it out, and where the pointer was: \(CraLog.notes)")
        sidebar.hide(animated: true)
        expect(CraLog.notes.last == "floating sidebar in", "and that it went in")
        drainAnimations()
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #464
    // promise: #1631
    @MainActor
    private static func comesOutOnTheRight(window: NSWindow, sidebar: FloatingSidebarController, shell: ShellView) {
        shell.sidebarSide = .right
        sidebar.show()
        drainAnimations()
        let panel = window.childWindows!.first { $0 is FloatingSidebarPanel }!
        let w = window.frame
        let body = panel.convertToScreen(shell.sidebarHost.convert(shell.sidebarHost.bounds, to: nil))
        expect(abs(panel.frame.maxX - w.maxX) < 0.5 && panel.frame.minX > w.midX, "on the right the panel stands on the window's right edge")
        expect(abs(w.maxX - body.maxX - FloatingSidebarGeometry.margin) < 0.5, "and the sidebar rests 5 pt in from it")
        expect(sidebar.edgeReadout == "right 5", "the readout says so (\(sidebar.edgeReadout))")
        let edge = shell.sidebarHost.superview?.subviews.compactMap { $0 as? ResizeHandleView }.first
        expect(edge.map { abs($0.frame.minX - shell.sidebarHost.frame.minX) < 0.5 && $0.side == .right } == true,
               "its resize strip is its left edge, and a drag leftward widens it")
        // #1631 (nematatu): the panel's left edge moves with every step of a right-hand drag, so the pointer's x in the
        // panel shifted under it, and the edge followed at about half the pointer's pace and jittered.
        if let strip = edge {
            let start = shell.sidebarWidth
            shell.resizeHandle.onResize = { t, _ in shell.sidebarWidth = start + t }
            var time: TimeInterval = 10
            func press(_ type: NSEvent.EventType, atScreenX x: CGFloat) -> NSEvent {
                time += 0.016
                return NSEvent.mouseEvent(with: type, location: NSPoint(x: x - panel.frame.minX, y: panel.frame.height / 2),
                                          modifierFlags: [], timestamp: time, windowNumber: panel.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let x0 = panel.convertToScreen(strip.convert(strip.bounds, to: nil)).midX
            strip.mouseDown(with: press(.leftMouseDown, atScreenX: x0))
            for step in 1...4 { strip.mouseDragged(with: press(.leftMouseDragged, atScreenX: x0 - 10 * CGFloat(step))) }
            strip.mouseUp(with: press(.leftMouseUp, atScreenX: x0 - 40))
            expect(abs(shell.sidebarWidth - (start + 40)) < 0.5,
                   "a 40 pt drag leftward on the right-hand edge widens it 40 pt, the panel moving under the pointer (#1631, got \(shell.sidebarWidth - start))")
            shell.resizeHandle.onResize = nil
            shell.sidebarWidth = start
        }
        sidebar.hide(animated: true)
        drainAnimations()
        expect(!sidebar.isShown && !shell.sidebarDetached, "it goes home from the right as from the left")
        shell.sidebarSide = .left
    }

    /// The key window may be one of the browser window's children (the page, DevTools or the panel).
    // promise: #82
    @MainActor
    private static func recognizesTheKeyWindow(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        let page = NSWindow(contentRect: NSRect(x: -9990, y: -9990, width: 1380, height: 860),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        page.isReleasedWhenClosed = false
        window.addChildWindow(page, ordered: .above)
        let front = NSWindow(contentRect: window.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        front.isReleasedWhenClosed = false
        var key: NSWindow? = window
        sidebar.keyWindow = { key }
        expect(sidebar.isKey, "the browser window can be key directly")
        let bounds = sidebar.shell.bounds
        sidebar.pointerSample(at: CGPoint(x: bounds.minX + 2, y: bounds.midY), isOverWindow: false)
        expect(!sidebar.staged, "a covered edge cannot stage even when the browser window is key")
        key = page
        expect(sidebar.isKey, "its page being key counts as the window")
        sidebar.show()
        key = panel
        expect(sidebar.isKey, "its floating panel being key counts as the window")
        sidebar.hide(animated: false)
        key = front
        expect(!sidebar.isKey, "another window being key does not count as the browser window")
        key = nil
        expect(!sidebar.isKey, "Cra has no key window while inactive")
        window.removeChildWindow(page)
        page.close()
        front.close()
    }

    @MainActor
    private static func aWindowMovesUnderAStillPointer(window: NSWindow, sidebar: FloatingSidebarController) {
        let origin = window.frame.origin
        let edge = CGPoint(x: 2, y: sidebar.shell.bounds.midY)
        let wasVisible = window.isVisible
        if !wasVisible { window.orderBack(nil) }
        sidebar.debugRestingPointer = window.convertPoint(toScreen: sidebar.shell.convert(edge, to: nil))
        sidebar.pointerOverWindow = { _ in true }
        sidebar.now = { 1000 }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        expect(sidebar.staged && sidebar.debugDwellEnd != nil, "activation finds a pointer already at the edge")

        window.setFrameOrigin(CGPoint(x: origin.x - 500, y: origin.y))
        sidebar.reposition()
        expect(!sidebar.staged && sidebar.debugDwellEnd == nil, "moving the strip away cancels the wait")
        expect(sidebar.isMonitoringPointer && (sidebar.pollInterval ?? 0) >= 0.5, "at rest the backstop looks at most twice a second")
        window.setFrameOrigin(origin)
        sidebar.reposition()
        expect(sidebar.staged && sidebar.pollInterval == FloatingSidebarController.edgePoll, "moving the strip back starts the usual wait")
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        expect(sidebar.isPolling, "a background wait can still finish")
        sidebar.capturing = { true }
        sidebar.lookAtPointer()
        expect(!sidebar.isPolling && sidebar.debugDwellEnd == nil && !sidebar.staged, "interrupting the wait leaves no background timer")
        sidebar.capturing = { false }
        sidebar.pointerOverWindow = nil
        sidebar.debugRestingPointer = nil
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
        if !wasVisible { window.orderOut(nil) }
    }

    // promise: #1068
    /// In front with the sidebar hidden, mouse events bring the pointer's moves and the timer is a slow backstop: it
    /// looked 30 times a second, most of an idle Cra's wake-ups. At the edge it looks at its full beat.
    @MainActor
    private static func inFrontEventsBringTheMoves(window: NSWindow, sidebar: FloatingSidebarController, hide: (Bool) -> Void) {
        let bounds = sidebar.shell.bounds
        sidebar.shell.sidebarSide = .left
        sidebar.pointerOverWindow = { _ in true }
        hide(true)
        sidebar.sidebarVisibilityChanged()
        expect(sidebar.isMonitoringPointer, "in front, mouse events bring the moves")
        expect(sidebar.pollInterval == FloatingSidebarController.backstopPoll && FloatingSidebarController.backstopPoll >= 0.25,
               "away from the edge the timer is a backstop: \(String(describing: sidebar.pollInterval))")
        sidebar.pointerSample(at: CGPoint(x: bounds.minX + 2, y: bounds.midY))
        expect(!sidebar.isShown && sidebar.pollInterval == FloatingSidebarController.edgePoll,
               "waiting at the edge the timer looks at its full beat: \(String(describing: sidebar.pollInterval))")
        sidebar.pointerSample(at: CGPoint(x: bounds.midX, y: bounds.midY))
        expect(sidebar.pollInterval == FloatingSidebarController.backstopPoll, "back from the edge it slows again")
        hide(false)
        sidebar.sidebarVisibilityChanged()
        expect(!sidebar.isPolling && !sidebar.isMonitoringPointer, "an anchored sidebar watches nothing")
        sidebar.pointerOverWindow = nil
    }

    // promise: #1229
    /// The edge's wait ends on time: in front, the sidebar comes out 0.1 s after the pointer reached the strip and
    /// rested there, not at the 30 Hz timer's next look after that, which came up to ~43 ms late with its tolerance.
    /// The reporter measured Cra ~0.13 s behind Arc from the edge to the first move on the same Mac.
    @MainActor
    private static func theWaitEndsOnTime(window: NSWindow, sidebar: FloatingSidebarController) {
        let bounds = sidebar.shell.bounds
        let edge = CGPoint(x: bounds.minX + 2, y: bounds.midY), middle = CGPoint(x: bounds.midX, y: bounds.midY)
        let onScreen = { (p: CGPoint) in window.convertPoint(toScreen: sidebar.shell.convert(p, to: nil)) }
        sidebar.shell.sidebarSide = .left
        sidebar.pointerOverWindow = { _ in true }
        // This harness has no Dock icon, so macOS treats it as a background app and lets its timers fire late.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "timing")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        expect(sidebar.isPolling, "in front the timer looks at the pointer")
        var late: [TimeInterval] = [], behind: [TimeInterval] = []
        for run in 0..<16 {
            sidebar.debugRestingPointer = onScreen(middle)
            sidebar.pointerSample(at: middle)
            // Each run starts at a different point of the timer's beat.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.011 * Double(run + 1)))
            sidebar.debugRestingPointer = onScreen(edge)
            let start = ProcessInfo.processInfo.systemUptime, startDate = Date()
            sidebar.pointerSample(at: edge)
            let arrived = Date()
            expect(!sidebar.isShown, "arriving at the edge starts the wait")
            // What the timing below measures, without its noise: one look, due when the wait ends, with no tolerance
            // (bracketed by the clock before and after the arrival, which a stalled CI runner can hold up).
            let look = sidebar.debugDwellEnd, dwell = FloatingSidebarGeometry.revealDwell
            expect(look.map { $0.tolerance == 0 && $0.fire >= startDate.addingTimeInterval(dwell - 0.002)
                              && $0.fire <= arrived.addingTimeInterval(dwell + 0.005) } == true,
                   "arriving at the edge schedules a look when the wait ends: \(String(describing: look)), arrived \(arrived)")
            // A timer of its own for the same moment, with no tolerance: what this run loop gives any timer due then. A
            // stalled run loop holds both up alike; the timer's next look would come up to ~43 ms after it.
            let reference = NSMutableArray()
            let referenceTimer = Timer(fire: startDate.addingTimeInterval(dwell), interval: 0, repeats: false) { _ in
                reference.add(ProcessInfo.processInfo.systemUptime)
            }
            referenceTimer.tolerance = 0
            RunLoop.main.add(referenceTimer, forMode: .common)
            var shown: TimeInterval?
            while shown == nil || reference.count == 0, ProcessInfo.processInfo.systemUptime - start < 0.5 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.0005))
                if shown == nil, sidebar.isShown { shown = ProcessInfo.processInfo.systemUptime }
            }
            referenceTimer.invalidate()
            let shownAt = shown ?? ProcessInfo.processInfo.systemUptime
            late.append(shownAt - start - dwell)
            behind.append(shownAt - ((reference.firstObject as? TimeInterval) ?? shownAt))
            sidebar.hide(animated: false)
        }
        if ProcessInfo.processInfo.environment["CRA_SIDEBAR_TIMING"] != nil { print("reveal late by \(late), behind by \(behind)") }
        expect(late.allSatisfy { $0 >= 0 }, "the wait is never cut short: \(late)")
        // The timer's next look comes ~20 ms after the wait in the middle run (half its beat, plus its tolerance); the
        // look at the wait's end comes with the timer due then. Measured against that timer, not the clock: CI's coverage
        // run held every timer ~50 ms (a median of 49 ms late, 6 Dec 2026), and a clock can't tell that from a late look.
        // The median of sixteen: eight runs at the timer's beat came out early a quarter of the time without the look.
        let median = behind.sorted()[behind.count / 2]
        expect(median < 0.010, "the sidebar comes out when the wait ends, not at the timer's next look: \(behind) behind a timer due then, \(late) late")
        sidebar.debugRestingPointer = nil
        sidebar.pointerOverWindow = nil
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    }

    // promise: #2001
    /// In one reporter's full screen the edge never brought the hidden sidebar out, and their diagnostics said nothing
    /// about it. A push that brings nothing out now says why once: a window over the strip, a pointer that waits to move.
    @MainActor
    private static func theLogSaysWhyTheEdgeBringsNothingOut(window: NSWindow, sidebar: FloatingSidebarController) {
        let bounds = sidebar.shell.bounds
        var clock: TimeInterval = 7000
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.shell.sidebarSide = .left
        sidebar.hide(animated: false)
        let edge = CGPoint(x: bounds.minX + 2, y: bounds.midY), middle = CGPoint(x: bounds.midX, y: bounds.midY)
        var covered = true
        func sample(_ p: CGPoint) {
            clock += 0.3
            sidebar.pointerSample(at: p, isOverWindow: !covered, coveredBy: "Some App (layer 3)")
        }
        sample(middle)
        sample(edge)
        expect(!sidebar.isShown && !sidebar.staged, "a covered edge brings nothing out (#82)")
        expect(sidebar.lastEdgeNote == "covered by Some App (layer 3)", "the log names what covers the edge")
        sample(middle)
        covered = false
        sidebar.waitForPointerToMove(from: edge)
        sample(edge)
        expect(!sidebar.isShown, "a pointer resting where the sidebar went brings nothing out (#635)")
        expect(sidebar.lastEdgeNote == "waits for the pointer to move", "the log says the edge waits for the pointer to move")
        sample(CGPoint(x: edge.x, y: edge.y + 3))
        sample(CGPoint(x: edge.x, y: edge.y + 3))
        expect(sidebar.isShown, "moved, it comes out")
        sidebar.hide(animated: false)
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #2001
    /// The reporter's Mac: OpenShelf keeps a 12 pt window on the floating layer along the screen's left edge. In full
    /// screen it lay over the strip, so the edge never brought the sidebar out there, while Arc's came out under it. In
    /// a window the strip is away from the screen's edge, and another app's window over it still covers it (#82).
    @MainActor
    private static func anEdgeTriggerDoesNotCoverTheEdgeInFullScreen(window: NSWindow, sidebar: FloatingSidebarController) {
        let bounds = sidebar.shell.bounds
        var clock: TimeInterval = 8000
        var fullScreen = true
        sidebar.now = { clock }
        sidebar.shell.sidebarSide = .left
        sidebar.windowFullScreen = { fullScreen }
        let edge = window.convertPoint(toScreen: sidebar.shell.convert(CGPoint(x: bounds.minX + 2, y: bounds.midY), to: nil))
        let shelf = 900_011, normal = 900_012
        var stack: [Int] = []
        sidebar.windowNumberAt = { point, below in
            guard point == edge else { return 0 }
            guard below != 0 else { return stack.first ?? 0 }
            return stack.firstIndex(of: below).flatMap { $0 + 1 < stack.count ? stack[$0 + 1] : 0 } ?? 0
        }
        sidebar.isDockBar = { _ in false }
        sidebar.windowLayer = { $0 == shelf ? (owner: "OpenShelf", layer: 3, dock: false) : $0 == normal ? (owner: "Finder", layer: 0, dock: false) : nil }
        sidebar.pointerOverWindow = nil
        sidebar.debugRestingPointer = edge
        let wasVisible = window.isVisible
        if !wasVisible { window.orderBack(nil) }
        func look(_ windows: [Int]) -> Bool {
            stack = windows
            sidebar.lookAtPointer()
            let waiting = sidebar.staged
            stack = []
            sidebar.debugRestingPointer = window.convertPoint(toScreen: sidebar.shell.convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
            sidebar.lookAtPointer()
            sidebar.debugRestingPointer = edge
            clock += 1
            return waiting
        }
        expect(look([shelf, window.windowNumber]), "in full screen another app's edge trigger leaves the edge to Cra's window")
        expect(!look([normal, window.windowNumber]), "in full screen another app's normal window still covers it")
        fullScreen = false
        expect(!look([shelf, window.windowNumber]), "in a window another app's floating window over the strip still covers it (#82)")
        sidebar.windowFullScreen = { [unowned window] in window.styleMask.contains(.fullScreen) }
        sidebar.isDockBar = FloatingSidebarController.isDockBar
        sidebar.windowLayer = FloatingSidebarController.windowLayer
        sidebar.windowNumberAt = { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: $1) }
        sidebar.debugRestingPointer = nil
        if !wasVisible { window.orderOut(nil) }
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #1528
    /// With the Dock hidden on the sidebar's side, pushing the pointer to the screen's edge brings the Dock up over the
    /// strip. Arc's sidebar still comes out, under the Dock; Cra's saw the Dock's window under the pointer, counted the
    /// edge as covered (#82) and waited until the Dock went away. The Dock's bar is seen through; what lies under it
    /// decides, so another app's window there still covers the edge, and so does Mission Control.
    @MainActor
    private static func theDocksBarDoesNotCoverTheEdge(window: NSWindow, sidebar: FloatingSidebarController) {
        let bounds = sidebar.shell.bounds
        var clock: TimeInterval = 5000
        sidebar.now = { clock }
        sidebar.shell.sidebarSide = .left
        let edge = window.convertPoint(toScreen: sidebar.shell.convert(CGPoint(x: bounds.minX + 2, y: bounds.midY), to: nil))
        let dockBar = 900_001, missionControl = 900_002, other = 900_003
        var stack: [Int] = []
        sidebar.windowNumberAt = { point, below in
            guard point == edge else { return 0 }
            guard below != 0 else { return stack.first ?? 0 }
            return stack.firstIndex(of: below).flatMap { $0 + 1 < stack.count ? stack[$0 + 1] : 0 } ?? 0
        }
        sidebar.isDockBar = { $0 == dockBar }
        sidebar.pointerOverWindow = nil
        sidebar.debugRestingPointer = edge
        let wasVisible = window.isVisible
        if !wasVisible { window.orderBack(nil) }
        func look(_ windows: [Int]) -> Bool {
            stack = windows
            sidebar.lookAtPointer()
            let waiting = sidebar.staged
            stack = []
            sidebar.debugRestingPointer = window.convertPoint(toScreen: sidebar.shell.convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
            sidebar.lookAtPointer()
            sidebar.debugRestingPointer = edge
            clock += 1
            return waiting
        }
        expect(look([window.windowNumber]), "an uncovered edge starts the wait")
        expect(look([dockBar, window.windowNumber]), "the Dock's bar over the edge starts the wait, as Arc's sidebar comes out under it")
        expect(!look([dockBar, other, window.windowNumber]), "another app's window under the Dock still covers the edge (#82)")
        expect(!look([missionControl, window.windowNumber]), "the Dock's other windows (Mission Control) still cover the edge")
        expect(!look([other, window.windowNumber]), "another app's window covers the edge (#82)")
        // The real look: the browser window is no Dock's bar, nor is a window number that names no window.
        expect(window.windowNumber > 0 && !FloatingSidebarController.isDockBar(window.windowNumber), "Cra's own window is not the Dock's bar")
        expect(!FloatingSidebarController.isDockBar(0), "no window is not the Dock's bar")
        sidebar.isDockBar = FloatingSidebarController.isDockBar
        sidebar.windowNumberAt = { NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: $1) }
        sidebar.debugRestingPointer = nil
        if !wasVisible { window.orderOut(nil) }
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #82
    @MainActor
    private static func anExposedEdgeRevealsWithoutFocus(sidebar: FloatingSidebarController) {
        let bounds = sidebar.shell.bounds
        var clock: TimeInterval = 1000
        sidebar.now = { clock }
        for side in [SidebarSide.left, .right] {
            sidebar.shell.sidebarSide = side
            let edge = CGPoint(x: side == .left ? bounds.minX + 2 : bounds.maxX - 2, y: bounds.midY)
            let outside = CGPoint(x: side == .left ? bounds.minX - 2 : bounds.maxX + 2, y: bounds.midY)
            sidebar.pointerSample(at: outside, isOverWindow: false)
            expect(!sidebar.staged && !sidebar.isPolling, "an inactive window waits for an inside edge")
            sidebar.pointerSample(at: edge, isOverWindow: false)
            expect(!sidebar.staged && !sidebar.isPolling, "a covered edge cannot start a reveal behind another window (#82)")

            sidebar.pointerSample(at: edge, isOverWindow: true)
            expect(sidebar.staged && sidebar.isPolling && !sidebar.isShown, "an exposed edge starts the wait without focus")
            clock += 0.05
            sidebar.pointerSample(at: edge, isOverWindow: false)
            expect(!sidebar.staged && !sidebar.isPolling, "covering the edge cancels the wait and stops the timer")

            sidebar.pointerSample(at: edge, isOverWindow: true)
            clock += 0.05
            sidebar.pointerSample(at: edge, isOverWindow: true)
            expect(!sidebar.isShown, "returning to an exposed edge starts a new wait")
            clock += FloatingSidebarGeometry.revealDwell
            sidebar.pointerSample(at: edge, isOverWindow: true)
            expect(sidebar.isShown && !sidebar.isPolling, "the background sidebar reveals after the dwell and stops polling")
            sidebar.pointerSample(at: CGPoint(x: bounds.midX, y: bounds.midY), isOverWindow: true)
            expect(!sidebar.isShown, "moving toward the middle of the page retracts the background sidebar")
            sidebar.hide(animated: false)
        }
        // Back at the edge while the background hide still slides: the panel is still out, so nothing stages, but the
        // wait runs and a pointer that comes to rest there still brings the sidebar out (#936 review).
        sidebar.shell.sidebarSide = .left
        let edge = CGPoint(x: bounds.minX + 2, y: bounds.midY)
        sidebar.show()
        sidebar.hide(animated: true)
        expect(sidebar.shell.sidebarDetached && !sidebar.isPolling, "the background hide is in flight")
        sidebar.pointerSample(at: edge, isOverWindow: true)
        expect(sidebar.isPolling, "a wait started during the hide keeps the timer running")
        // The timer's next look, with the pointer resting at the edge.
        clock += 0.05 + FloatingSidebarGeometry.revealDwell
        sidebar.pointerSample(at: edge, isOverWindow: true)
        expect(sidebar.isShown && !sidebar.isPolling, "the resting pointer brings it out once its wait is over")
        sidebar.hide(animated: false)
        drainAnimations()
        sidebar.pointerSample(at: CGPoint(x: bounds.midX, y: bounds.midY), isOverWindow: true)
        expect(!sidebar.isPolling, "away from the edge the timer stops")
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #24
    /// Where the pointer reveals and hides the floating sidebar; edge to edge, with no margin, only
    /// Arc's 5 pt strip over the page reveals it (#24).
    private static func geometry() {
        // Nonzero bounds also check that both paths use shell-local geometry.
        let bounds = CGRect(x: 20, y: 10, width: 1400, height: 880)
        expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 20, y: 100), in: bounds), "left edge reveals")
        expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 30, y: 100), in: bounds), "the whole 10 pt margin reveals")
        expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 30.1, y: 100), in: bounds), "page content does not reveal")
        expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 16, y: 100), in: bounds), "just outside the window reveals, as in Arc")
        expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 15.9, y: 100), in: bounds), "further outside does not reveal")
        expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 22, y: 9.9), in: bounds), "above the window does not reveal")
        expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 22, y: 890.1), in: bounds), "below the window does not reveal")
        // Edge to edge (GitHub #24) there is no margin; only Arc's 5 pt strip over the page reveals.
        expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 25, y: 100), in: bounds, edgeToEdge: true), "edge to edge: 5 pt reveals")
        expect(!FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 25.1, y: 100), in: bounds, edgeToEdge: true), "edge to edge: the page past 5 pt does not reveal")
        expect(FloatingSidebarGeometry.shouldReveal(at: CGPoint(x: 16, y: 100), in: bounds, edgeToEdge: true), "edge to edge: just outside the window still reveals")
        expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 24, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0, edgeToEdge: true),
               "edge to edge: the reveal strip does not hide what it revealed")
        expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 17, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0),
               "the outside reveal strip does not hide what it revealed")
        expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 429, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0),
               "panel margin and leave slack are included in the retention boundary")
        expect(FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 429.1, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0),
               "leaving the shared retention boundary hides after release")
        // Beside the window, left of it, the sidebar stays out since #350; above, below and further left it goes.
        expect(FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 22, y: 9.9), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0)
               && FloatingSidebarGeometry.shouldHide(at: CGPoint(x: -300.1, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: 0),
               "leaving the window hides after release")
        for button in [1, 2, 4] {
            expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 429.1, y: 100), in: bounds, sidebarWidth: 328, pressedMouseButtons: button),
                   "button mask \(button) preserves the sidebar beyond the leave slack during a gesture")
            expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 22, y: 9.9), in: bounds, sidebarWidth: 328, pressedMouseButtons: button),
                   "button mask \(button) preserves the sidebar outside the moving window during a gesture")
        }
    }

    // promise: #350
    /// GitHub #350: a pointer thrown past the window's left edge brings the hidden sidebar out, and it
    /// stays out while the pointer is beside the window, as in Arc 1.172.2 (the reporter's recording,
    /// and Arc driven at 120 fps, 11 Nov 2026). Cra revealed only in a 14 pt strip at the edge, so a
    /// hand that overshot a window standing clear of the screen's edge got nothing.
    @MainActor
    private static func pointerPastTheLeftEdge(window: NSWindow, sidebar: FloatingSidebarController) {
        // Arc's zone for a 264 pt sidebar: out at 250 pt left of the window, not at 270; a sidebar
        // that is out leaves at 252-257. The strip's own 4 pt outside the window are not part of it.
        let bounds = CGRect(x: 20, y: 10, width: 1400, height: 880)
        func off(_ x: CGFloat, _ y: CGFloat = 100) -> Bool {
            FloatingSidebarGeometry.isOffLeftEdge(CGPoint(x: x, y: y), in: bounds, sidebarWidth: 264)
        }
        expect(off(15.9) && off(-80) && off(-230), "beside the window, left of it, is off the edge")
        expect(off(-236) && !off(-236.1), "as far out as the sidebar is wide, less its margin (256 pt for 264)")
        expect(!off(16) && !off(20) && !off(300), "the strip and the window are not")
        expect(!off(-80, 9.9) && !off(-80, 890.1), "nor is anything above or below the window")
        expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: -80, y: 100), in: bounds, sidebarWidth: 264, pressedMouseButtons: 0),
               "a sidebar that is out stays out with the pointer beside the window")
        expect(FloatingSidebarGeometry.shouldHide(at: CGPoint(x: -236.1, y: 100), in: bounds, sidebarWidth: 264, pressedMouseButtons: 0),
               "further left than that it goes")
        expect(FloatingSidebarGeometry.shouldHide(at: CGPoint(x: -80, y: 890.1), in: bounds, sidebarWidth: 264, pressedMouseButtons: 0),
               "above the window it goes")

        // The poll's samples, in the shell's coordinates (328 pt sidebar: 320 pt of room).
        let shell = sidebar.shell
        var clock: TimeInterval = 500
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.hide(animated: false)
        let mid = shell.bounds.midY
        func sample(_ x: CGFloat, _ y: CGFloat, at t: TimeInterval) {
            clock = t
            sidebar.pointerSample(at: CGPoint(x: x, y: y))
        }
        // A throw from the page to 100 pt outside the window, then at rest.
        sample(300, mid, at: 500)
        expect(!sidebar.isShown && !sidebar.staged, "the pointer over the page leaves the sidebar in")
        sample(-100, mid, at: 500.033)
        expect(!sidebar.isShown && sidebar.staged, "past the left edge the wait starts, as it does in the strip")
        sample(-100, mid, at: 500.1)
        expect(!sidebar.isShown, "it waits for the pointer to rest out there")
        sample(-100, mid, at: 500.133)
        expect(sidebar.isShown, "then the sidebar comes out with the pointer 100 pt outside the window")
        sample(-100, mid + 150, at: 501)
        expect(sidebar.isShown, "and stays out while the pointer is beside the window")
        sample(120, mid, at: 501.1)
        expect(sidebar.isShown, "coming back in over the sidebar keeps it")
        sample(-100, mid, at: 501.2)
        // A held button keeps it out (a drag); this check used to read the Mac's real mouse, so another test's drag
        // running at the same time made the next one fail.
        sidebar.pressedMouseButtons = { 1 }
        sample(-100, shell.bounds.maxY + 30, at: 501.25)
        expect(sidebar.isShown, "while a button is held it stays out")
        sidebar.pressedMouseButtons = { 0 }
        sample(-100, shell.bounds.maxY + 30, at: 501.3)
        expect(!sidebar.isShown, "above the window's top it goes, as in Arc")
        sidebar.hide(animated: false)
        // Arc: a pointer that arrives beside the window from outside brings nothing out.
        for (i, t) in [502.0, 502.2, 502.5].enumerated() { sample(-100 - CGFloat(i), mid, at: t) }
        expect(!sidebar.isShown && !sidebar.staged, "coming back down beside the window brings nothing out")
        sample(-400, mid, at: 503)
        for (i, t) in [503.1, 503.3, 503.6].enumerated() { sample(-60 - CGFloat(i), mid, at: t) }
        expect(!sidebar.isShown && !sidebar.staged, "nor does a pointer that comes from further left")
        // Still moving out there: Arc starts ~70 ms later than for a pointer at rest.
        sample(300, mid, at: 510)
        for (i, t) in [510.033, 510.067, 510.1, 510.133, 510.167].enumerated() { sample(-20 - 15 * CGFloat(i), mid, at: t) }
        expect(!sidebar.isShown && sidebar.staged, "a pointer that keeps moving waits longer than one at rest")
        sample(-100, mid, at: 510.2)
        expect(sidebar.isShown, "and brings it out 0.15 s after it left the window")
        sidebar.hide(animated: false)
        // Out 40 pt and straight back over the page: nothing (Arc, out and in within 30 ms).
        sample(300, mid, at: 520)
        sample(-40, mid, at: 520.02)
        expect(sidebar.staged, "out past the edge")
        sample(60, mid, at: 520.05)
        sample(60, mid, at: 520.3)
        expect(!sidebar.isShown && !sidebar.staged, "a pointer that is back over the page before the wait ends shows nothing")
        // A slow exit goes through the strip; the wait carries on outside.
        sample(300, mid, at: 530)
        sample(4, mid, at: 530.03)
        sample(-10, mid, at: 530.06)
        expect(sidebar.staged && !sidebar.isShown, "through the strip and out: still waiting")
        sample(-10, mid, at: 530.15)
        expect(sidebar.isShown, "at rest 10 pt outside the window it comes out")
        sample(700, mid, at: 531)
        expect(!sidebar.isShown, "on to the page sends it away")
        sidebar.hide(animated: false)
        // Another app comes to the front with the pointer beside the window: the sidebar goes (Arc: 85 ms
        // later). Cra's poll stops then, so nothing else would send it away.
        sample(300, mid, at: 535)
        for t in [535.03, 535.2] { sample(-100, mid, at: t) }
        expect(sidebar.isShown, "out, the pointer beside the window")
        sidebar.resignedActive(pointerAt: CGPoint(x: -100, y: mid))
        expect(!sidebar.isShown, "Cra no longer the active app: it goes")
        sidebar.hide(animated: false)
        sidebar.show()
        sidebar.resignedActive(pointerAt: CGPoint(x: 120, y: mid))
        expect(sidebar.isShown, "with the pointer over the window it stays, as before")
        sidebar.hide(animated: false)
        // Only the key window's sidebar comes out when the pointer is thrown past the edge.
        sidebar.keyWindow = { nil }
        sample(300, mid, at: 540)
        for t in [540.03, 540.2, 540.4] { sample(-100, mid, at: t) }
        expect(!sidebar.isShown && !sidebar.staged, "a window that isn't key brings nothing out")
        sidebar.keyWindow = { window }
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
    }

    // promise: #350
    /// GitHub #350, seen by Victor in the fixed build: the reveal's spring swings past the sidebar's
    /// resting place (Arc 1.172.2: 274 for 270). Cra's panel ended at the resting edge, so the
    /// sidebar's right side was cut off there while its shadow swung on, and its left side, resting 8 pt
    /// in, uncovered 2-3 pt of the page. The panel has room for the swing while the spring runs, and
    /// the sidebar rests 5 pt in, as Arc's does.
    @MainActor
    private static func theRevealSwingsPastItsEdge(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        let shell = sidebar.shell
        sidebar.hide(animated: false)
        sidebar.show()
        let resting = shell.sidebarHost.superview!.frame.maxX
        expect(shell.sidebarHost.superview!.frame.minX == 5, "the floating sidebar rests 5 pt inside the window, as in Arc")
        expect(panel.frame.width >= resting + FloatingSidebarGeometry.revealOvershoot(sidebarWidth: shell.sidebarWidth),
               "while the spring runs the panel reaches past the sidebar's resting edge, so the swing isn't cut off")
        drainAnimations()
        expect(sidebar.isShown && panel.frame.width == resting, "once it has settled the panel ends at the sidebar's edge again")
        // A hide that interrupts the spring leaves nothing behind for the next reveal.
        sidebar.hide(animated: false)
        sidebar.show()
        sidebar.hide(animated: true)
        drainAnimations()
        sidebar.show()
        drainAnimations()
        expect(sidebar.isShown && panel.frame.width == resting, "a reveal after an interrupted one settles the same way")
        sidebar.hide(animated: false)
    }

    // promise: #350
    /// GitHub #350, seen by Victor with the window zoomed to the screen: as the hidden sidebar came out,
    /// the window's shadow and its dark outline went away along its whole top edge, and came back when
    /// the sidebar left. The click-through panel that carries the sidebar's shadow reached 11 pt above
    /// the window (8 before the sidebar moved 3 pt out), under the menu bar, and macOS gives the menu
    /// bar its frosted backing over any window that lies under it, which covers the shadow behind it.
    /// What reaches past the window is cut off by the window's outline anyway (#341).
    @MainActor
    private static func thePanelsStayInsideTheWindow(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        sidebar.hide(animated: false)
        sidebar.show()
        let shadow = window.childWindows!.first { $0 !== panel && $0.ignoresMouseEvents }!
        for (name, p) in [("sidebar", panel), ("shadow", shadow)] {
            expect(window.frame.contains(p.frame), "the \(name) panel stays inside the window's frame while the sidebar comes out")
        }
        drainAnimations()
        for (name, p) in [("sidebar", panel), ("shadow", shadow)] {
            expect(window.frame.contains(p.frame), "the \(name) panel stays inside the window's frame at rest")
        }
        let slider = shell_slider(panel)!, carrier = shadow.contentView!.subviews.first!
        let body = panel.convertToScreen(slider.convert(slider.bounds, to: nil))
        let cast = shadow.convertToScreen(carrier.convert(carrier.bounds, to: nil))
        expect(abs(body.minX - cast.minX) < 0.01 && abs(body.minY - cast.minY) < 0.01 && body.size == cast.size,
               "the shadow still sits under the sidebar")
        expect(shadow.frame.maxX > panel.frame.maxX && shadow.frame.maxX <= window.frame.maxX,
               "with room for it beside the sidebar, inside the window")
        // A window barely wider than its sidebar: neither panel passes its right edge.
        let wide = sidebar.shell.sidebarWidth
        sidebar.hide(animated: false)
        sidebar.shell.sidebarWidth = window.frame.width - 6
        sidebar.show()
        expect(window.frame.contains(panel.frame) && window.frame.contains(shadow.frame), "nor in a window as narrow as its sidebar")
        sidebar.hide(animated: false)
        sidebar.shell.sidebarWidth = wide
    }

    // promise: #315
    /// GitHub #315: the hidden sidebar comes out at the left edge over a page in full screen (a video),
    /// as in Arc 1.172.1 (offline copy, 10 Nov 2026: the floating sidebar over a full-screen element).
    /// A sidebar shown beside the page is out of sight while the page is full screen, so it may come
    /// out then too (inferred, not measured).
    private static func revealsOverAFullscreenPage() {
        expect(FloatingSidebarGeometry.mayReveal(sidebarShown: false, pageFullscreen: true),
               "the hidden sidebar comes out over a page in full screen")
        expect(FloatingSidebarGeometry.mayReveal(sidebarShown: true, pageFullscreen: true),
               "a shown sidebar, out of sight under the page's full screen, comes out too")
        expect(FloatingSidebarGeometry.mayReveal(sidebarShown: false, pageFullscreen: false),
               "the hidden sidebar comes out in a window")
        expect(!FloatingSidebarGeometry.mayReveal(sidebarShown: true, pageFullscreen: false),
               "a sidebar beside the page doesn't float")
    }

    // promise: #293
    /// GitHub #293: the hidden sidebar is less jumpy, as in Arc 1.172.1 (120 fps, 9 Nov 2026). The pointer
    /// waits 0.1 s in the strip before it comes out, so brushing the edge doesn't flash it; it stays out
    /// until 81 pt past its width; it springs in and eases out on Arc's curves; and its shadow is a soft
    /// one under it, not the hard outline a window shadow drew round the panel.
    @MainActor
    private static func arcsReveal(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        var dwell = FloatingSidebarRevealDwell()
        expect(!dwell.sample(inStrip: true, at: 10.0), "arriving at the edge doesn't reveal at once")
        expect(!dwell.sample(inStrip: true, at: 10.06), "nor 60 ms later")
        expect(!dwell.sample(inStrip: false, at: 10.08), "leaving the strip doesn't reveal")
        expect(!dwell.sample(inStrip: true, at: 10.12), "coming back starts the wait over")
        expect(!dwell.sample(inStrip: true, at: 10.206), "a brush Arc ignored (86 ms) doesn't reveal")
        expect(!dwell.sample(inStrip: true, at: 10.219), "nor anything shorter than Arc's wait")
        expect(dwell.sample(inStrip: true, at: 10.22), "0.1 s in the strip reveals")
        dwell.reset()
        expect(!dwell.sample(inStrip: true, at: 11), "after a reveal the next one waits again")

        let bounds = CGRect(x: 0, y: 0, width: 1728, height: 950)
        expect(!FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 344, y: 300), in: bounds, sidebarWidth: 264, pressedMouseButtons: 0),
               "a 264 pt sidebar stays out with the pointer at x 344, as in Arc")
        expect(FloatingSidebarGeometry.shouldHide(at: CGPoint(x: 346, y: 300), in: bounds, sidebarWidth: 264, pressedMouseButtons: 0),
               "and goes at x 346, where Arc's went")

        expect(!panel.hasShadow, "the sidebar's panel draws no window shadow (its rim outlined the sidebar)")
        let shadow = window.childWindows!.first { $0 !== panel && $0.ignoresMouseEvents }
        expect(shadow != nil, "a click-through panel carries the sidebar's shadow")
        let order = window.childWindows!
        let shell = sidebar.shell
        expect(shadow.map { s in order.firstIndex { $0 === s }! < order.firstIndex { $0 === panel }! } == true,
               "the shadow sits under the sidebar")
        let layer = shadow?.contentView?.subviews.first?.layer
        expect(layer.map { $0.shadowOpacity > 0 && $0.shadowPath != nil && $0.mask != nil } == true,
               "the shadow is a soft layer shadow with the sidebar cut out of it")
        let slider = shell_slider(panel)
        let spring = slider?.layer?.animation(forKey: "slide") as? CASpringAnimation
        // Arc's spring, refitted on 11 Nov (#350): the 9 Nov one (759, 46.3, 23.3) swung 2 % past, Arc's 1.5 %.
        let arc = FloatingSidebarSpring.reveal(travel: Double(sidebar.shell.sidebarWidth + FloatingSidebarGeometry.margin))
        expect(spring.map { $0.stiffness == CGFloat(arc.stiffness) && $0.damping == CGFloat(arc.damping)
                   && $0.initialVelocity == CGFloat(arc.initialVelocity) && $0.isAdditive } == true,
               "the reveal is Arc's spring")
        expect(arc.stiffness == 1134 && arc.initialVelocity == 9.1 && arc.damping > 54 && arc.damping < 58,
               "Arc's stiffness and start, damped a little more for a sidebar wider than Arc's 264 pt")
        sidebar.hide(animated: true)
        let ease = slider?.layer?.animation(forKey: "slide")
        expect(ease.map { !($0 is CASpringAnimation) && abs($0.duration - 0.102) < 0.001 } == true, "the hide is Arc's 0.1 s ease")
        expect(shadow?.parent === window, "the shadow leaves with the sidebar, not before it")
        drainAnimations()
        expect(shadow?.parent == nil && shadow?.isVisible == false, "and is gone once the sidebar is")
        // The shell's own mouse-moved path waits too: it used to call show() at once, which is how the
        // edge still flashed with the poll's wait in place.
        var clock: TimeInterval = 100
        sidebar.now = { clock }
        sidebar.keyWindow = { window }
        sidebar.hide(animated: false)
        sidebar.edgeHovered()
        expect(!sidebar.isShown, "a move into the strip doesn't reveal at once")
        expect(sidebar.staged && shell.sidebarDetached && panel.parent === window && panel.ignoresMouseEvents,
               "it stages the sidebar in its panel during the wait, out of sight and letting clicks through")
        clock = 100.05
        sidebar.edgeSample(inStrip: false)
        expect(!sidebar.staged && !shell.sidebarDetached && panel.parent == nil && shell.sidebarHost.superview === shell,
               "leaving the strip before the wait is over puts the sidebar back")
        clock = 100.1
        sidebar.edgeHovered()
        clock = 100.18
        sidebar.edgeHovered()
        expect(!sidebar.isShown, "coming back waits again: 80 ms is not enough")
        clock = 100.2
        sidebar.edgeHovered()
        expect(sidebar.isShown && !sidebar.staged && !panel.ignoresMouseEvents, "it reveals once the pointer has waited 0.1 s")
        sidebar.now = { ProcessInfo.processInfo.systemUptime }
        drainAnimations()
        expect(sidebar.isShown && shadow?.parent === window, "the shadow comes back with the sidebar")
    }

    /// A browser window whose lights the in-window sidebar moves into its row (CraWindow's floatingLightsShift).
    private final class LightsWindow: NSWindow, FloatingLightsWindow {
        var floatingLightsShift: CGSize?
    }

    /// The views and layers under `view` that blur what is behind the window: in a sidebar drawn in the browser window
    /// that is the desktop, and the sidebar takes the wallpaper's colour (#2276).
    @MainActor
    private static func desktopBlurs(in view: NSView) -> [String] {
        var found: [String] = []
        func layers(_ layer: CALayer, of owner: NSView) {
            if NSStringFromClass(type(of: layer)) == "CABackdropLayer", (layer.value(forKey: "windowServerAware") as? Bool) == true {
                found.append("a capture in \(type(of: owner))")
            }
            for l in layer.sublayers ?? [] where !(l.delegate is NSView) { layers(l, of: owner) }
        }
        func views(_ v: NSView) {
            // A material's own layers are AppKit's: its blending mode says what it blurs.
            if let material = v as? NSVisualEffectView {
                if material.blendingMode == .behindWindow { found.append("\(type(of: material))") }
            } else if let layer = v.layer { layers(layer, of: v) }
            for s in v.subviews { views(s) }
        }
        views(view)
        return found
    }

    // promise: #2276
    @MainActor
    private static func nothingInItBlursTheDesktop(_ host: NSView) {
        let found = desktopBlurs(in: host)
        expect(found.isEmpty, "nothing in it blurs what is behind the browser window, the desktop (#2276): \(found)")
    }

    /// With CRA_FLAGS=sidebar=window (#1927) the sidebar's panels are never ordered in: each one's content is a view above
    /// the page in the browser window, following the panel's frame, so no window of the sidebar's can join a Space. The
    /// window's own lights stand in for the panel's copies in its top row, except in full screen.
    @MainActor
    private static func drawnInTheWindow() {
        let window = LightsWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        let page = NSView(frame: shell.bounds)
        shell.addSubview(page)
        window.contentView = shell
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        var full = false
        sidebar.windowFullScreen = { full }
        sidebar.show()
        drainAnimations()
        expect(sidebar.isShown && shell.sidebarDetached, "show brings the sidebar out")
        guard let panel = sidebar.panelWindow, let host = (panel as? FloatingSidebarPanelBase)?.inWindowHost else {
            expect(false, "the sidebar's panel hands its content to a host in the window")
            return
        }
        expect(panel.parent == nil && !panel.isVisible && (window.childWindows ?? []).isEmpty,
               "its panels are never ordered in or made child windows, so they can't join a Space")
        expect(sidebar.attachedPanels.isEmpty, "and none counts as on the window")
        expect(host.superview === shell && shell.subviews.last === host, "the sidebar's host is in the window, above the page")
        expect(shell.subviews.filter { $0 is FloatingSidebarInWindowHost }.count == 2, "with its shadow's under it")
        expect(sidebar.contentRoot === host.subviews.first && shell.sidebarHost.window === window,
               "the sidebar's content is drawn in the browser window")
        expect(shell.sidebarHost.floatingSidebarPanel === panel && shell.sidebarHost.sheetWindow === panel,
               "a view in it still knows its floating panel, so its sheets are asked from the sidebar (#1519)")
        nothingInItBlursTheDesktop(host)
        let expected = shell.convert(window.convertFromScreen(panel.frame), from: nil)
        expect(abs(host.frame.minX - expected.minX) < 0.5 && abs(host.frame.width - expected.width) < 0.5
               && abs(host.frame.height - expected.height) < 0.5, "the host lies where its panel's frame is")
        panel.ignoresMouseEvents = true
        expect(host.hitTest(NSPoint(x: host.frame.midX, y: host.frame.midY)) == nil,
               "while its panel takes no clicks, a click over the sidebar's room reaches the page")
        panel.ignoresMouseEvents = false
        let row = host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: shell)
        expect(host.hitTest(row).map { $0 !== host && $0 !== host.subviews.first } == true,
               "while it takes them, a click on the sidebar goes to the sidebar's own view, not the host")

        expect(window.floatingLightsShift != nil && sidebar.windowLightsStandIn,
               "the window's own lights move into the sidebar's top row while it is out")
        full = true
        sidebar.windowFullScreenChanged()
        expect(window.floatingLightsShift == nil && !sidebar.windowLightsStandIn,
               "in full screen they go back to the system's place: the sidebar out there has no buttons (#1318)")
        full = false
        sidebar.windowFullScreenChanged()
        expect(window.floatingLightsShift != nil && sidebar.windowLightsStandIn, "and into its row again once out of full screen")

        sidebar.hide(animated: false)
        drainAnimations()
        expect(!sidebar.isShown && host.superview == nil && window.floatingLightsShift == nil,
               "hidden, its host leaves the window and the lights go back to the window's corner")
        expect(!sidebar.windowLightsStandIn, "and no readout takes them for the sidebar's")
        sidebar.show()
        drainAnimations()
        expect(sidebar.isShown && host.superview === shell && !panel.isVisible, "out again, it is back in the window, never in its panel")
        sidebar.hide(animated: false)
        drainAnimations()
        window.close()
    }

    /// The sidebar on the right (#464), drawn in the window: the window's own lights stand in there as they do on the
    /// left, so each shows its icon under the pointer. They kept the panel's copies, which never see it: only the green
    /// one, which tracks the pointer itself, did.
    @MainActor
    private static func lightsStandInOnTheRight() {
        let window = LightsWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        shell.sidebarSide = .right
        window.contentView = shell
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        var full = false
        sidebar.windowFullScreen = { full }
        sidebar.show()
        drainAnimations()
        let rest = FloatingSidebarGeometry.rest(pageMargin: shell.pageMargin, fillsWindow: shell.fillsWindow)
        // Docked on the right the lights are already over there (trafficLightsOffset): out, they are only the margin off.
        expect(sidebar.windowLightsStandIn && window.floatingLightsShift == CGSize(width: -rest, height: rest),
               "on the right the window's own lights move into the sidebar's top row too")
        sidebar.retreatForLibrary(reveal: 0.5, libraryWidth: 417)
        let back = CGFloat(sidebar.retreatReadout)
        // The Library swipe puts the window's own in its rail (#1323), so the card goes out by the right edge with its
        // own copies, as it did in a panel of its own.
        expect(back > 0 && window.floatingLightsShift == nil && sidebar.trafficLights?.isHidden == false,
               "as the Library comes in they are its, and the card backs away with its own copies")
        sidebar.retreatForLibrary(reveal: 0, libraryWidth: 417)
        expect(window.floatingLightsShift == CGSize(width: -rest, height: rest) && sidebar.trafficLights?.isHidden == true,
               "and the swipe going back gives them back to the card")
        full = true
        sidebar.windowFullScreenChanged()
        expect(window.floatingLightsShift == nil, "in full screen they are the system's there too")
        full = false
        sidebar.windowFullScreenChanged()
        sidebar.hide(animated: false)
        drainAnimations()
        expect(window.floatingLightsShift == nil, "hidden, they go back to the window's")
        window.close()
    }

    /// Out and in, the window's lights ride the sidebar's own slide, as the panel's copies of them did. They were at their
    /// spot over the page before the sidebar got there, and gone as soon as it started back.
    @MainActor
    private static func lightsSlideWithTheSidebar(_ side: SidebarSide) {
        let window = LightsWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        shell.sidebarSide = side
        shell.wantsLayer = true
        window.contentView = shell
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        // They have layers only once the window has laid itself out.
        var lights: [CALayer] { [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0)?.layer } }
        func slides(like body: CALayer?) -> Bool {
            guard lights.count == 3, let own = body?.animation(forKey: "slide") as? CABasicAnimation, let from = own.fromValue as? CGFloat else { return false }
            return lights.allSatisfy {
                guard let a = $0.animation(forKey: "slide") as? CABasicAnimation else { return false }
                return a.keyPath == "position.x" && a.isAdditive && a.fromValue as? CGFloat == from && type(of: a) == type(of: own)
                    && a.duration == own.duration && a.beginTime == own.beginTime
            }
        }
        sidebar.show()
        guard let panel = sidebar.panelWindow, let slider = shell_slider(panel) else { fatalError("missing sidebar") }
        let rest = window.floatingLightsShift?.width ?? 0
        expect(slides(like: slider.layer), "on the \(side.rawValue) the window's lights come out on the sidebar's own spring")
        drainAnimations()
        let shown = slider.frame.minX
        sidebar.hide(animated: true)
        let out = slider.frame.minX - shown
        expect(abs(out) > 300 && window.floatingLightsShift.map { abs($0.width - rest - out) < 0.5 } == true && slides(like: slider.layer),
               "on the \(side.rawValue) they leave with it, past the window's edge")
        sidebar.show()
        expect(window.floatingLightsShift?.width == rest && slides(like: slider.layer), "out again from halfway, they turn round with it")
        drainAnimations()
        sidebar.hide(animated: true)
        drainAnimations()
        expect(window.floatingLightsShift == nil && lights.allSatisfy { $0.animation(forKey: "slide") == nil },
               "once it is in they are the window's again, and still")
        window.close()
    }

    @MainActor private static func coveredWindowStopsPolling() {
        let window = ButtonWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        let shell = ShellView(frame: .zero)
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { SpacePalette() }, makeBackground: { NSView() })
        sidebar.sidebarHidden = { true }
        sidebar.install()
        let center = NotificationCenter.default
        center.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        expect(sidebar.isPolling, "a visible window checks for a resting pointer")
        window.covered = true
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        expect(!sidebar.isPolling, "a covered window stops polling")
        window.covered = false
        center.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        expect(sidebar.isPolling, "uncovering the window restarts polling without a mouse move")
    }

    private final class ButtonWindow: NSWindow {
        var covered = false
        override var occlusionState: NSWindow.OcclusionState { covered ? [] : [.visible] }
        var pressed: NSWindow.ButtonType?
        override func performClose(_ sender: Any?) { pressed = .closeButton }
        override func performMiniaturize(_ sender: Any?) { pressed = .miniaturizeButton }
        override func toggleFullScreen(_ sender: Any?) { pressed = .zoomButton }
        /// Stands in for AppKit's answer: whether the browser window has its active look (key or main in the active app).
        var activeLook = false
        @objc(_hasActiveAppearanceIgnoringKeyFocus)
        func hasActiveAppearanceIgnoringKeyFocus() -> Bool { activeLook }
    }

    /// What a window's traffic lights ask it before drawing in colour: macOS 26's glass buttons ask
    /// _hasActiveAppearanceIgnoringKeyFocus and, on screen in a window that isn't key, hasKeyAppearance; macOS 14 and
    /// 15's ask _hasActiveAppearanceForStandardWindowButton:.
    @MainActor
    private static func lightsInColour(_ window: NSWindow) -> Bool {
        let glass = NSSelectorFromString("_hasActiveAppearanceIgnoringKeyFocus")
        let key = NSSelectorFromString("hasKeyAppearance")
        let perButton = NSSelectorFromString("_hasActiveAppearanceForStandardWindowButton:")
        if #available(macOS 26, *), window.responds(to: glass) {
            typealias Ask = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(window.method(for: glass), to: Ask.self)(window, glass)
                && unsafeBitCast(window.method(for: key), to: Ask.self)(window, key)
        }
        guard window.responds(to: perButton) else { return false }
        typealias AskButton = @convention(c) (AnyObject, Selector, UInt) -> Bool
        return unsafeBitCast(window.method(for: perButton), to: AskButton.self)(window, perButton, 0)
    }

    // promise: #1321
    /// Apple's apps keep a window's traffic lights in colour while it is the window in use and grey while it isn't
    /// (Victor, 7 Dec 2026: not Arc's grey-until-hover). The floating sidebar carries the browser window's lights, so
    /// they follow the browser window, not whether the sidebar's panel has the keyboard: they stayed grey until an empty
    /// click in the sidebar made the panel key and turned them red.
    @MainActor
    private static func lightsFollowTheBrowserWindow(panel: NSWindow, window: ButtonWindow) {
        window.activeLook = true
        expect(!panel.isKeyWindow && lightsInColour(panel),
               "the floating sidebar's lights are in colour while the browser window is in use, whoever has the keyboard")
        window.activeLook = false
        expect(!lightsInColour(panel), "and grey while the browser window isn't")
    }

    /// The window buttons the floating sidebar carries can outlive the window they act on. Holding it unowned, a press
    /// on the red button then quit Cra (swift_abortRetainUnowned in FloatingTrafficLights.closeWindow, a 0.1.63 crash
    /// report). Now the press does nothing.
    // promise: crash-floating-lights-window-gone
    @MainActor
    private static func buttonsOutliveTheirWindow() {
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 300, height: 300),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        var lights: FloatingTrafficLights?
        weak var gone: NSWindow?
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 100, height: 100),
                                  styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            gone = window
            lights = FloatingTrafficLights(panel: panel, browserWindow: window)
        }
        expect(gone == nil, "the window the buttons act on is gone")
        var acted = 0
        lights?.willAct = { acted += 1 }
        let close = lights?.subviews.compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("closeWindow") }
        expect(close != nil, "the group has its red button")
        if let close, let action = close.action { NSApp.sendAction(action, to: close.target, from: close) }
        expect(acted == 1, "the red button of a gone window is pressed and does nothing")
    }

    // promise: #1107
    /// AppKit gives the window's own buttons their shared hover state and chooses the green
    /// button's arrows when the window supports full screen. Detached copies showed only a plus.
    @MainActor
    private static func windowButtonGroup(panel: NSWindow, window: ButtonWindow, sidebar: FloatingSidebarController) {
        guard let slider = shell_slider(panel) else { fatalError("missing sidebar") }
        panel.layoutIfNeeded()
        guard let close = panel.standardWindowButton(.closeButton) else { fatalError("missing native close button") }
        let frame = close.convert(close.bounds, to: slider)
        expect(frame.minX == TrafficLightLayout.leading && frame.midY == slider.bounds.maxY - CraMetrics.titleRowCenter,
               "the lights line up with the docked sidebar after the window lays out its title bar")
        expect(!panel.styleMask.contains(.resizable), "only the sidebar's resize handle changes its width")
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let button = panel.standardWindowButton(type)
            expect(button?.isDescendant(of: slider) == true,
                   "the sidebar slides with the native window button for \(type)")
            button?.performClick(nil)
            expect(window.pressed == type && !sidebar.isShown, "clicking \(type) hides the sidebar and acts on the browser")
            sidebar.show()
        }
        expect(panel.collectionBehavior.contains(.fullScreenPrimary),
               "the green button shows the full-screen arrows on hover")
    }

    // promise: #315
    /// GitHub #315: in full screen Arc's floating sidebar has no traffic lights (Arc 1.172.1, offline
    /// copy, 10 Nov 2026: the toggle 20 pt into the panel, as in the docked full-screen sidebar); in a
    /// window it draws them where the hidden window's lights were.
    @MainActor
    private static func noStandInLightsInFullScreen(sidebar: FloatingSidebarController, panel: NSWindow) {
        func lightsShown() -> Bool {
            shell_slider(panel)?.subviews.contains { $0 is FloatingTrafficLights && !$0.isHidden } == true
        }
        sidebar.show()
        expect(lightsShown(), "a windowed floating sidebar draws stand-in lights")
        sidebar.hide(animated: false)
        sidebar.windowFullScreen = { true }
        sidebar.show()
        expect(!lightsShown(), "a full-screen floating sidebar has no lights")
        sidebar.hide(animated: false)
        sidebar.windowFullScreen = { false }
    }

    // promise: #341
    /// GitHub #341: a child panel isn't clipped by the window it floats over, so the sidebar sliding
    /// in from the window's edge (and its shadow) drew square corners past the window's rounded ones.
    /// Arc draws its sidebar inside its window, so the window's corners clip it the whole way in.
    @MainActor
    private static func staysInsideTheWindowsCorners(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        sidebar.windowCornerRadius = { 26 }
        sidebar.show()
        let shadow = window.childWindows!.first { $0 !== panel && $0.ignoresMouseEvents }!
        for (name, p) in [("sidebar", panel), ("shadow", shadow)] {
            let mask = p.contentView?.layer?.mask
            let inPanel = window.frame.offsetBy(dx: -p.frame.minX, dy: -p.frame.minY)
            expect(mask.map { $0.frame == inPanel && $0.cornerRadius == 26 && $0.cornerCurve == .continuous } == true,
                   "the \(name) panel is clipped to the window's rounded outline")
            // The panel's top-left pixel sits on the window's left edge, just below its top: inside the
            // window's frame, but outside its rounded corner.
            let corner = NSPoint(x: 0.5, y: p.frame.height - 0.5)
            expect(mask.map { !shows(corner, through: $0) && shows(NSPoint(x: 0.5, y: p.frame.height / 2), through: $0) } == true,
                   "the \(name) panel draws nothing past the window's corner, and still draws along its edge")
        }
        sidebar.hide(animated: false)
        sidebar.windowFullScreen = { true }
        sidebar.show()
        expect(panel.contentView?.layer?.mask?.cornerRadius == 0, "full screen has square corners, so nothing is cut off there")
        sidebar.hide(animated: false)
        sidebar.windowFullScreen = { false }
    }

    // promise: #550
    /// GitHub #550 (macOS 27.2, full screen): a translucent halo round the floating sidebar's top, the page's
    /// colour. AppKit's constraint keeps a window clear of the menu bar: it moves a borderless panel 5 pt in
    /// from the screen's bottom and 10 pt shorter than it (the sidebar's panel in full screen) down 5 pt,
    /// while the shadow's full-height panel stays. The shadow then sat 5 pt above the sidebar and the page
    /// showed between them. Both panels stay where they are put, and the shadow follows the sidebar's
    /// panel wherever it is.
    @MainActor
    private static func theShadowStaysUnderTheSidebar(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        sidebar.hide(animated: false)
        sidebar.show()
        drainAnimations()
        let shadow = window.childWindows!.first { $0 !== panel && $0.ignoresMouseEvents }!
        if let screen = NSScreen.screens.first {
            let s = screen.frame
            let fullScreenSidebar = NSRect(x: s.minX, y: s.minY + 5, width: 305, height: s.height - 10)
            for (name, p) in [("sidebar", panel), ("shadow", shadow)] {
                for r in [fullScreenSidebar, s, NSRect(x: s.minX, y: s.maxY - 300, width: 305, height: 600)] {
                    expect(p.constrainFrameRect(r, to: screen) == r, "the \(name) panel stays where it is put, clear of the menu bar or not: \(r)")
                }
            }
        }
        let slider = shell_slider(panel)!, carrier = shadow.contentView!.subviews.first!
        func under() -> Bool {
            let body = panel.convertToScreen(slider.convert(slider.bounds, to: nil))
            let cast = shadow.convertToScreen(carrier.convert(carrier.bounds, to: nil))
            return abs(body.minX - cast.minX) < 0.01 && abs(body.minY - cast.minY) < 0.01 && body.size == cast.size
        }
        expect(under(), "out, the shadow lies under the sidebar")
        panel.setFrame(panel.frame.offsetBy(dx: 0, dy: -5), display: false)
        expect(under(), "the sidebar's panel moved 5 pt down by someone else: the shadow follows it")
        shadow.setFrame(shadow.frame.offsetBy(dx: 0, dy: 5).insetBy(dx: 0, dy: 2), display: false)
        expect(under(), "the shadow's panel moved or resized: the shadow still lies under the sidebar")
        sidebar.reposition()
        expect(under(), "and after the window puts both panels back")
        sidebar.hide(animated: false)
    }

    // promise: #483
    /// GitHub #483: in a window with no tab the floating sidebar went in whenever the pointer left it, so
    /// the next tab meant bringing it out again; Arc keeps it out. The poll, the shell's own tracking and
    /// another app coming to the front all ask the window's SidebarPresentation; an explicit hide doesn't,
    /// and with a tab it goes as it always did.
    @MainActor
    private static func anEmptyWindowKeepsItOut(window: NSWindow, sidebar: FloatingSidebarController) {
        var hasSelectedTab = false
        sidebar.staysShown = { !SidebarPresentation(sidebarVisible: false, hasSelectedTab: hasSelectedTab).mayRetract }
        sidebar.keyWindow = { window }
        let mid = sidebar.shell.bounds.midY
        sidebar.hide(animated: false)
        sidebar.show()
        sidebar.pointerSample(at: CGPoint(x: 700, y: mid))
        expect(sidebar.isShown, "with no tab, the pointer moving off over the window leaves the sidebar out")
        sidebar.edgeLeft()
        expect(sidebar.isShown, "with no tab, the shell's own tracking leaves it out too")
        sidebar.resignedActive(pointerAt: CGPoint(x: -400, y: mid))
        expect(sidebar.isShown, "with no tab, another app coming to the front leaves it out")
        sidebar.hide(animated: false)
        expect(!sidebar.isShown, "an explicit hide still sends it away")
        hasSelectedTab = true
        sidebar.show()
        sidebar.edgeLeft()
        expect(!sidebar.isShown, "with a tab, the shell's tracking sends it in as before")
        sidebar.hide(animated: false)
        sidebar.show()
        sidebar.pointerSample(at: CGPoint(x: 700, y: mid))
        expect(!sidebar.isShown, "with a tab, so does the poll")
        sidebar.hide(animated: false)
        sidebar.staysShown = { false }
    }

    // promise: #483
    /// GitHub #483: an empty window's hidden sidebar comes out by itself, at once rather than with the edge
    /// reveal's spring, and sits in its panel the way the shell expects of a floating sidebar.
    @MainActor
    private static func heldOpenComesOutInPlace(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        sidebar.hide(animated: false)
        sidebar.showInPlace()
        expect(sidebar.isShown && sidebar.shell.sidebarDetached && sidebar.shell.floatingSidebar,
               "held open, the sidebar is out in its panel at once")
        expect(shell_slider(panel)?.layer?.animation(forKey: "slide") == nil, "without the edge reveal's spring")
        expect(panel.parent === window && panel.isVisible, "its panel rides on the browser window")
        sidebar.showInPlace()
        expect(sidebar.isShown, "asking again while it is out changes nothing")
        // A tab opens and the sidebar starts to go, then the window is empty again before it has gone.
        sidebar.hide(animated: true)
        sidebar.showInPlace()
        let shadow = window.childWindows?.first { $0 !== panel && $0.ignoresMouseEvents }?.contentView?.subviews.first?.layer
        expect(shell_slider(panel)?.layer?.animation(forKey: "slide") == nil && shadow?.animation(forKey: "slide") == nil,
               "held open again mid-hide, the hide's slide stops at once")
        drainAnimations()
        expect(sidebar.isShown && sidebar.shell.sidebarDetached && sidebar.shell.floatingSidebar && panel.parent === window,
               "and it stays out, floating, in its panel on the browser window")
        sidebar.hide(animated: false)
        expect(!sidebar.isShown && !sidebar.shell.floatingSidebar, "an explicit hide still puts it away")
    }

    // promise: #483
    /// GitHub #483: the sidebar button docks a held-open sidebar in place. Its panel grows to the docked
    /// place while its corners square and its shadow fades, driven frame by frame by the window's own
    /// slide, and only at the end is the sidebar handed back to the window, once.
    @MainActor
    private static func dockingFromHeldOpenHasOneOwner(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        let slider = shell_slider(panel)!
        sidebar.hide(animated: false)
        expect(!sidebar.beginDock(), "a sidebar that isn't out has nothing to dock in place")
        sidebar.showInPlace()
        let shadowPanel = window.childWindows!.first { $0 !== panel && $0.ignoresMouseEvents }!
        expect(sidebar.beginDock(), "a held-open sidebar docks in place")
        expect(!sidebar.isShown && sidebar.shell.sidebarDetached && panel.parent === window,
               "while it docks the sidebar stays in its panel, no longer out")
        sidebar.dockProgress(0.5)
        expect(slider.layer!.cornerRadius > 0 && slider.layer!.cornerRadius < 12 && abs(shadowPanel.alphaValue - 0.5) < 0.01,
               "halfway, its corners are half square and its shadow half gone")
        sidebar.dockProgress(1)
        expect(sidebar.finishDock(), "the dock hands the sidebar back once")
        expect(!sidebar.shell.sidebarDetached && !sidebar.shell.floatingSidebar && panel.parent == nil && !panel.isVisible,
               "at the end the window has the sidebar back, docked, and the panel is gone")
        expect(slider.layer!.cornerRadius == 12 && shadowPanel.alphaValue == 1,
               "the panel is ready for the next reveal: round corners, its shadow back")
        expect(!sidebar.finishDock(), "finishing the same dock twice has no second owner")
        expect(!sidebar.shell.sidebarDetached && sidebar.shell.sidebarHost.superview === sidebar.shell,
               "finishing twice changes nothing")
    }

    // promise: #483
    /// A hover-revealed sidebar uses the same dock, and a newer reveal owns the panel if it arrives
    /// before that dock finishes.
    @MainActor
    private static func dockingARevealedSidebarCanBeSuperseded(window: NSWindow, sidebar: FloatingSidebarController, panel: NSWindow) {
        sidebar.hide(animated: false)
        sidebar.show()
        drainAnimations()
        expect(sidebar.beginDock(), "a hover-revealed sidebar docks in place too")
        sidebar.show()
        expect(!sidebar.finishDock(), "a newer reveal supersedes the dock")
        drainAnimations()
        expect(sidebar.isShown && sidebar.shell.sidebarDetached && panel.parent === window && panel.isVisible,
               "the newer reveal keeps the sidebar in its panel")
        sidebar.hide(animated: false)
    }

    /// Whether a mask layer with a rounded rect (circular corners, as near as matters) lets a point through.
    private static func shows(_ p: NSPoint, through mask: CALayer) -> Bool {
        let f = mask.frame, r = mask.cornerRadius
        guard f.contains(p) else { return false }
        let cx = min(max(p.x, f.minX + r), f.maxX - r), cy = min(max(p.y, f.minY + r), f.maxY - r)
        return hypot(p.x - cx, p.y - cy) <= r
    }

    /// The view that slides inside the sidebar panel.
    @MainActor
    private static func shell_slider(_ panel: NSWindow) -> NSView? {
        // With the sidebar drawn in the browser window (FloatingSidebarController.inWindow), its content is in the host.
        let content = (panel as? FloatingSidebarPanelBase)?.inWindowHost?.subviews.first ?? panel.contentView
        return content?.subviews.first
    }

    /// Lets the slide and spring play out: 0.6 s, then on a loaded machine (CI's runner, where Core Animation ran late and a
    /// check read the panel mid-slide, 7 Dec 2026) as long as any window's layers still animate, up to 5 s more, and a turn
    /// of the run loop for the completion that follows. `until` is for a check that reads what a completion leaves behind:
    /// it can come after the layers stop, so the wait goes on until that holds, within the same 5 s.
    private static func drainAnimations(until done: () -> Bool = { true }) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        func animating(_ layer: CALayer?) -> Bool {
            guard let layer else { return false }
            return !(layer.animationKeys() ?? []).isEmpty || (layer.sublayers ?? []).contains { animating($0) }
        }
        let deadline = Date(timeIntervalSinceNow: 5)
        var waited = false
        while NSApp.windows.contains(where: { animating($0.contentView?.superview?.layer ?? $0.contentView?.layer) }), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            waited = true
        }
        if waited { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        while !done(), Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }

    // promise: #1461
    /// The ground's capture shares the window's backdrop group. When the window's blur changed shape as a swipe settled
    /// (4 strips around a page card to 1), the window server re-resolved the group and the ground drew AppKit's flat
    /// substitute grey meanwhile: on a busy Mac the floating sidebar went from 3E3B3A to 636261 for seconds. Its capture
    /// keeps the blur instead (the window's own capture, ShellView's, still swaps the colour in while it isn't live, #83).
    @MainActor
    static func groundKeepsItsBlurWhileTheGroupResolves() {
        let ground = FloatingSidebarGround(frame: NSRect(x: 0, y: 0, width: 300, height: 800))
        expect(ground.substitutesWhileResolving == false,
               "the floating sidebar's ground keeps its blur while the group resolves (\(String(describing: ground.substitutesWhileResolving)))")
    }

    // promise: #2276
    /// Drawn in the browser window (#1927, the default since 20 Dec 2026), the floating sidebar's calibrated ground (a
    /// one-colour space, a dark gradient on macOS Dark) still captured what is behind its window, which from inside the
    /// browser window is the desktop: the sidebar took the wallpaper's colour instead of the page's. There it captures
    /// what the browser window draws under the sidebar, the page, as the command bar's material does (#2286); in a panel
    /// of its own the browser window is behind it, so behind-window captures the page there.
    @MainActor
    static func groundCapturesThePageUnderTheSidebar() {
        let ground = FloatingSidebarGround(frame: NSRect(x: 0, y: 0, width: 300, height: 800))
        let want = FloatingSidebarController.inWindow ? "within" : "behind"
        expect(ground.captureReadout == want,
               "the floating sidebar's ground captures \(want) its window (\(FloatingSidebarController.inWindow ? "drawn in the browser window" : "a panel")): \(ground.captureReadout)")
        expect(ground.captureLine == "capture=\(want) drawn=0", "the capture readout before the ground draws: \(ground.captureLine)")
        ground.draw(SidebarBackdrop(source: .blur, dim: 0.804, liftTop: 0.137, liftBottom: 0.137))
        expect(ground.captureLine == "capture=\(want) drawn=1", "the capture readout once the ground draws: \(ground.captureLine)")
    }

    /// PR #1608: with Translucent sidebar off, a floating sidebar shown again could reach the screen before its capture
    /// drew a frame (the capture has no substitute colour, #1461), and the page's text showed through it sharp until the
    /// blur resolved. The ground keeps an opaque dark base under a live capture, which the capture draws over unchanged;
    /// the flat inactive look and a hidden ground have none.
    @MainActor
    static func groundIsOpaqueUnderItsCapture() {
        let ground = FloatingSidebarGround(frame: NSRect(x: 0, y: 0, width: 300, height: 800))
        func backdrop(active: Bool) -> SidebarBackdrop? {
            SidebarBackdrop.floatingGround(solid: true, glass: false, active: active, reduceTransparency: false,
                                           lightMaterial: false, darkGradient: false, oneColour: true, macOSDark: true)
        }
        guard let live = backdrop(active: true), live.source == .blur else {
            expect(false, "an active macOS Dark ground draws the blur (\(String(describing: backdrop(active: true))))")
            return
        }
        ground.draw(live)
        let base = ground.layer?.backgroundColor
        expect(base?.alpha == 1, "a live ground has an opaque base under its capture (\(String(describing: base)))")
        if let flat = backdrop(active: false), flat.source != .blur {
            ground.draw(flat)
            expect(ground.layer?.backgroundColor == nil, "the flat inactive ground has no base")
            ground.draw(live)
        }
        ground.draw(nil)
        expect(ground.layer?.backgroundColor == nil, "a hidden ground has no base")
    }

    /// GitHub #1689: Arc's floating sidebar is faintly tinted by the page behind it. Kept under the live capture once
    /// the panel was out, #1608's base hid the capture, and Cra's panel was flat grey over any page. The base goes once
    /// the panel is out, stays gone when the ground is drawn again (a theme change), and comes back at the next reveal.
    // promise: #1689
    @MainActor
    static func groundBaseLeavesOnceOut() {
        let ground = FloatingSidebarGround(frame: NSRect(x: 0, y: 0, width: 300, height: 800))
        guard let live = SidebarBackdrop.floatingGround(solid: true, glass: false, active: true, reduceTransparency: false,
                                                        lightMaterial: false, darkGradient: false, oneColour: true,
                                                        macOSDark: true), live.source == .blur else {
            expect(false, "an active macOS Dark ground draws the blur")
            return
        }
        ground.holdBase()
        ground.draw(live)
        expect(ground.baseReadout == 1, "the base is under the capture while the panel comes out")
        ground.settleBase(fade: 0)
        expect(ground.baseReadout == 0 && ground.baseSettled, "the base is gone once the panel is out (\(ground.baseReadout))")
        var darker = live
        darker.dim = min(1, live.dim + 0.1)
        ground.draw(darker)
        expect(ground.baseReadout == 0, "drawn again while out, the ground keeps the capture uncovered")
        ground.holdBase()
        expect(ground.baseReadout == 1, "the next reveal puts the base back")
        ground.draw(nil)
        expect(ground.baseReadout == 0, "a hidden ground has no base")
    }

    /// GitHub #1491: a click in the floating sidebar of a window in the background brings that window into use, as
    /// in Arc; the panel doesn't activate the app, and clicks there left it unfocused. Right-clicks too (a context
    /// menu), not the traffic lights, not once Cra is in use.
    // promise: #1491
    @MainActor
    private static func clicksFocusTheWindow(panel: NSWindow, window: NSWindow) {
        var focused: [NSWindow] = [], active = false
        let savedFocus = FloatingSidebarPanel.focusBrowserWindow, savedActive = FloatingSidebarPanel.craIsActive
        FloatingSidebarPanel.focusBrowserWindow = { focused.append($0) }
        FloatingSidebarPanel.craIsActive = { active }
        defer { FloatingSidebarPanel.focusBrowserWindow = savedFocus; FloatingSidebarPanel.craIsActive = savedActive }
        func press(_ type: NSEvent.EventType, at p: NSPoint) {
            let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            panel.sendEvent(e)
        }
        let middle = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        press(.leftMouseDown, at: middle)
        press(.leftMouseUp, at: middle)
        expect(focused.count == 1 && focused.first === window, "a click in the background sidebar focuses its browser window (#1491)")
        expect((panel as? FloatingSidebarPanel)?.craWasActiveAtPress == false,
               "the press remembers Cra was behind, for a row's click from behind (#1070)")
        press(.rightMouseDown, at: middle)
        press(.rightMouseUp, at: middle)
        expect(focused.count == 2, "a right-click (its context menu) focuses the window too (#1491)")
        press(.mouseMoved, at: middle)
        expect(focused.count == 2, "moving over the sidebar doesn't (#1491)")
        if let close = panel.standardWindowButton(.closeButton), let frame = close.superview {
            let p = frame.convert(NSPoint(x: close.frame.midX, y: close.frame.midY), to: nil)
            let frameView = panel.contentView!.superview!
            var v = frameView.hitTest(frameView.convert(p, from: nil))
            while let x = v, !(x is FloatingTrafficLights) { v = x.superview }
            expect(v != nil, "the close button sits in the floating traffic lights")
        }
        active = true
        press(.leftMouseDown, at: middle)
        press(.leftMouseUp, at: middle)
        expect(focused.count == 2, "a click once Cra is in use leaves the windows as they are (#1491)")
        expect((panel as? FloatingSidebarPanel)?.craWasActiveAtPress == true, "and remembers Cra was in use")
    }

    /// GitHub #1978: with Cra in use and Settings holding the keyboard, a click in the floating sidebar's empty space
    /// brings its browser window back into use, as in Arc; the window stayed grey and the sidebar opaque. A click while
    /// the browser window, its sidebar or a window hanging from them has the keyboard leaves it.
    // promise: #1978
    @MainActor
    private static func clicksFocusTheWindowFromSettings(panel: NSWindow, window: NSWindow) {
        var focused: [NSWindow] = []
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        var key: NSWindow? = settings
        let savedFocus = FloatingSidebarPanel.focusBrowserWindow, savedActive = FloatingSidebarPanel.craIsActive
        let savedKey = FloatingSidebarPanel.keyWindow
        FloatingSidebarPanel.focusBrowserWindow = { focused.append($0) }
        FloatingSidebarPanel.craIsActive = { true }
        FloatingSidebarPanel.keyWindow = { key }
        defer {
            FloatingSidebarPanel.focusBrowserWindow = savedFocus; FloatingSidebarPanel.craIsActive = savedActive
            FloatingSidebarPanel.keyWindow = savedKey
        }
        func click() {
            let middle = NSPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: middle, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        }
        click()
        expect(focused.count == 1 && focused.first === window, "a click in the sidebar while Settings has the keyboard focuses its browser window (#1978)")
        key = panel
        click()
        expect(focused.count == 1, "the sidebar itself having the keyboard counts as the window in use (#1978)")
        key = window
        click()
        expect(focused.count == 1, "and so does the browser window (#1978)")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
        checks += 1
    }
}

extension FloatingSidebarTests {
    // promise: #1404
    @MainActor
    static func opaqueCoverSurvivesPaletteChanges() {
        let window = ButtonWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = shell
        var palette = SpacePalette(vibrant: true, isDark: true, solid: true, oneColour: true, macOSDark: true)
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { palette }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        sidebar.show()
        let opaque = "cover 1.00, page blur off"
        let darkGround = palette
        let lightGround = SpacePalette(vibrant: true)
        let resting = "cover 0.00, page blur off"
        expect(sidebar.backdropOpacityReadout == resting, "at rest the calibrated ground has no extra backing")
        for (from, to) in [(darkGround, lightGround), (lightGround, darkGround)] {
            palette = from
            sidebar.followSpaceGround(from: from, to: to, progress: 0.5, tracking: true, settling: false, velocity: 0)
            expect(sidebar.backdropOpacityReadout == opaque, "the cover is opaque when the calibrated ground is mixed")
            palette = darkGround
            sidebar.followSpaceGround(from: darkGround, to: darkGround, progress: 0, tracking: true, settling: false, velocity: 0)
            expect(sidebar.backdropOpacityReadout == resting, "the calibrated ground is alone after the swipe ends")
        }
        let darkMaterial = SpacePalette(vibrant: true, isDark: true)
        let flatTint = SpacePalette()
        palette = darkMaterial
        sidebar.refreshBackdrop()
        expect(sidebar.backdropOpacityReadout == resting, "a vibrant dark palette without a calibrated ground keeps its native material at rest")
        let blur = sidebar.panelWindow.flatMap { FloatingSidebarTests.shell_slider($0) }?
            .subviews.compactMap { $0 as? NSVisualEffectView }.first
        expect(blur?.isHidden == false && blur?.material == .underWindowBackground, "the native dark material draws instead of a flat cover")
        for (from, to) in [(darkMaterial, flatTint), (flatTint, darkMaterial)] {
            palette = from
            sidebar.followSpaceGround(from: from, to: to, progress: 0.5, tracking: true, settling: false, velocity: 0)
            expect(sidebar.backdropOpacityReadout == opaque, "two uncalibrated grounds still have an opaque cover while swiping")
            palette = darkMaterial
            let fadesBefore = sidebar.coverFadesStarted
            sidebar.followSpaceGround(from: darkMaterial, to: darkMaterial, progress: 0, tracking: false, settling: true, velocity: 0)
            expect(sidebar.backdropOpacityReadout == opaque, "the cover survives release until the tint has settled")
            let deadline = Date(timeIntervalSinceNow: 2)
            while sidebar.backdropOpacityReadout != resting, Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
            }
            expect(sidebar.backdropOpacityReadout == resting, "the native dark material returns after the settle")
            expect(sidebar.coverFadesStarted > fadesBefore,
                   "the outgoing opaque backing fades instead of disappearing in one frame")
        }
        palette = flatTint
        sidebar.refreshBackdrop()
        expect(sidebar.backdropOpacityReadout == opaque, "the non-vibrant palette still needs the opaque cover at rest")
        palette = lightGround
        sidebar.refreshBackdrop()
        expect(sidebar.backdropOpacityReadout == resting, "the vibrant light palette keeps its native material at rest")
        palette.glass = true
        sidebar.refreshBackdrop()
        expect(sidebar.backdropOpacityReadout.hasPrefix("cover 0.") && sidebar.backdropOpacityReadout.hasSuffix("page blur on"),
               "glass explicitly lets the page through")
        ReduceTransparency.shared.force(true)
        sidebar.refreshBackdrop()
        expect(sidebar.backdropOpacityReadout == opaque, "Reduce Transparency restores the opaque cover")
        ReduceTransparency.shared.force(false)
        sidebar.hide(animated: false)
        expect(sidebar.backdropOpacityReadout == "no visible cover", "a hidden sidebar does not report a cover")
        window.close()
    }

    // promise: #1420
    @MainActor
    private static func nativeLightMaterialSurvivesSpaceSwipe() {
        let f = SwipeFixture()
        defer { f.close() }
        let light = SpacePalette(vibrant: true, solid: true, lightMaterial: true, macOSDark: true)
        let opaque = f.opaque
        let live = "cover 0.00, page blur off"
        let flat = "cover 1.00, page blur off"
        f.palette = light
        f.sidebar.refreshBackdrop()
        expect(f.sidebar.backdropOpacityReadout == live, "a Light theme starts with the native backing")
        f.track(light, opaque, at: 0.08)
        expect(f.sidebar.backdropOpacityReadout == live, "departing a Light theme never shows a replacement floor on the first frame")
        f.track(light, light, at: 0)
        expect(f.sidebar.backdropOpacityReadout == live, "cancelling the swipe restores the original native material")
        f.track(light, opaque, at: 0.6)
        f.land(on: opaque)
        expect(f.sidebar.backdropOpacityReadout == live, "the native material remains behind a tint still settling to opaque")
        f.sidebar.finishMaterialHandoff(to: UUID())
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.85))
        expect(f.sidebar.backdropOpacityReadout == flat, "an opaque destination returns to its resting backing")
        f.track(opaque, light, at: 0.5)
        expect(f.sidebar.backdropOpacityReadout == live, "the incoming native material is staged behind the opaque preview")
        f.land(on: light)
        f.sidebar.finishMaterialHandoff(to: UUID())
        expect(f.sidebar.backdropOpacityReadout == live, "landing on Light does not swap the prepared native material")
    }

    // promise: #1420
    @MainActor
    private static func equivalentLightMaterialsDoNotNeedACover() {
        let f = SwipeFixture()
        defer { f.close() }
        // A Space can have dark ink rules yet use the same light material as
        // its neighbour via the editor's appearance. Match the backing, not the ink.
        let a = SpacePalette(vibrant: true, solid: true, lightMaterial: true, macOSDark: true)
        let b = SpacePalette(vibrant: true, isDark: true, solid: true, lightMaterial: true, macOSDark: true)
        let native = "cover 0.00, page blur off"
        for (start, end) in [(a, b), (b, a)] {
            f.palette = start
            f.sidebar.refreshBackdrop()
            for progress in [0.02, 0.5, 0.95] {
                f.track(start, end, at: progress)
                expect(f.sidebar.backdropOpacityReadout == native, "one live light material stays on during the swipe")
            }
            f.land(on: end)
            expect(f.sidebar.backdropOpacityReadout == native, "the release does not add a timed cover")
            f.sidebar.finishMaterialHandoff(to: UUID())
            expect(f.sidebar.backdropOpacityReadout == native, "there is no second backing change when the page arrives")
        }
        f.track(b, a, at: 0.5)
        f.track(b, b, at: 0)
        expect(f.sidebar.backdropOpacityReadout == native, "reversing a swipe leaves the same material in place")
        ReduceTransparency.shared.force(true)
        f.track(a, b, at: 0.5)
        expect(f.sidebar.backdropOpacityReadout.hasPrefix("cover 1.00"), "the accessibility setting keeps the opaque floor")
        ReduceTransparency.shared.force(false)
    }

    // promise: #1304
    /// #1304: a one-colour space on macOS Dark lies on the docked sidebar's ground in the floating panel, flat while the
    /// window is inactive and through the capture while it is active, instead of the panel's material under 15 % white.
    /// Other themes keep the material.
    @MainActor
    static func groundFollowsTheWindow() {
        let window = ButtonWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = shell
        var palette = SpacePalette(vibrant: true, isDark: true, solid: true, oneColour: true, macOSDark: true)
        let sidebar = FloatingSidebarController(shell: shell, window: window, palette: { palette }, makeBackground: { NSView() })
        sidebar.pressedMouseButtons = { 0 }
        sidebar.sidebarHidden = { true }
        sidebar.show()
        func last() -> String { CraLog.notes.last { $0.hasPrefix("floating sidebar backdrop:") } ?? "none" }
        shell.windowActive = false
        sidebar.refreshBackdrop()
        expect(last().hasSuffix("ground flat, inactive, dim 1.00"), "inactive, the panel lies on the docked flat ground (\(last()))")
        expect(sidebar.colourReadout.hasSuffix("ground=flat 26"), "the readout names the flat 25.5 grey (\(sidebar.colourReadout))")
        shell.windowActive = true
        sidebar.refreshBackdrop()
        expect(last().hasSuffix("ground blur, active, dim 0.60"), "active, it blurs through the docked material (\(last()))")
        palette.macOSDark = false
        sidebar.refreshBackdrop()
        expect(!last().contains("ground"), "on macOS Light it keeps the panel's material (\(last()))")
        expect(sidebar.colourReadout.hasSuffix("ground=material"), "and the readout says so (\(sidebar.colourReadout))")
        sidebar.hide(animated: false)
        window.close()
    }
}

extension FloatingSidebarTests {
    /// The offscreen panel uses the real controller and its actual backing layers. Only the palette and
    /// the capture source are supplied by the harness, not the blend or the hide animation.
    @MainActor
    private final class SwipeFixture {
        let solid = SpacePalette(vibrant: true, isDark: true, solid: true, oneColour: true, macOSDark: true)
        let dark = SpacePalette(vibrant: true, isDark: true, macOSDark: true)
        let light = SpacePalette(vibrant: true, lightMaterial: true, macOSDark: true)
        let opaque = SpacePalette()
        var palette: SpacePalette
        let window: ButtonWindow
        let shell: ShellView
        let tint = TintProbe(frame: .zero)
        lazy var sidebar = FloatingSidebarController(shell: shell, window: window, palette: { [unowned self] in palette },
                                                     makeBackground: { [unowned self] in tint })

        init() {
            palette = solid
            window = ButtonWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 880),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            shell = ShellView(frame: NSRect(origin: .zero, size: window.frame.size))
            window.isReleasedWhenClosed = false
            window.contentView = shell
            sidebar.pressedMouseButtons = { 0 }
            sidebar.sidebarHidden = { true }
            sidebar.show()
        }

        var ground: FloatingSidebarGround {
            let slider = sidebar.panelWindow.flatMap { FloatingSidebarTests.shell_slider($0) }
            return slider!.subviews.compactMap { $0 as? FloatingSidebarGround }.first!
        }

        func track(_ from: SpacePalette, _ to: SpacePalette, at progress: Double) {
            sidebar.followSpaceGround(from: from, to: to, progress: progress, tracking: true, settling: false, velocity: 0)
        }

        func land(on palette: SpacePalette) {
            self.palette = palette
            sidebar.followSpaceGround(from: palette, to: palette, progress: 0, tracking: false, settling: true, velocity: 0)
        }

        func close() {
            sidebar.hide(animated: false)
            window.close()
        }
    }

    private final class TintProbe: NSView, FloatingSidebarTint {
        let tintCoverage = "fixture"
        var handedOff: UUID?
        func finishMaterialHandoff(to spaceID: UUID) { handedOff = spaceID }
    }

    // promise: #1404
    @MainActor
    private static func backdropReconcilesAfterPageHandoff() {
        let f = SwipeFixture()
        defer { f.close() }
        // The synthetic destination uses the calibrated ground with no vibrant material.
        var directPalette = f.solid
        directPalette.vibrant = false
        f.palette = directPalette
        f.sidebar.refreshBackdrop()
        let direct = f.ground.drawn
        // Model the colour/material being updated by the destination after the release, not while tracking.
        f.palette = f.opaque
        f.sidebar.refreshBackdrop()
        f.track(f.opaque, f.dark, at: 0.6)
        expect(f.ground.layer?.opacity == 1 && f.sidebar.backdropOpacityReadout == "cover 0.00, page blur off",
               "a full-strength capture stays on the same backing tree as direct opening, without a second cover beneath it")
        f.land(on: f.dark)
        expect(f.ground.drawn != direct, "the release initially uses the pre-handoff shade")
        f.palette = directPalette
        f.sidebar.finishMaterialHandoff(to: UUID())
        expect(f.ground.drawn == direct && f.sidebar.backdropOpacityReadout == "cover 0.00, page blur off",
               "the real page handoff selects the same ground as opening the destination directly")

        // A late timer must not make a second material selection after the page handoff.
        // Model the transient vibrant/ground selection from the macOS 26 review.
        let landed = f.ground.drawn
        f.palette = f.dark
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.25))
        expect(f.ground.drawn == landed && f.sidebar.backdropOpacityReadout == "cover 0.00, page blur off",
               "the old gesture cannot replace the resting ground after handing off the page")
    }

    // promise: #1420
    @MainActor
    private static func sharedGroundFollowsAndSettles() {
        let f = SwipeFixture()
        defer { f.close() }
        let start = f.ground.drawn!
        expect(start == .solidActiveDarkOneColour, "a solid dark Space starts on its calibrated ground")
        f.sidebar.tintTransmission = { $0.solid ? 0.25 : 0.75 }
        f.track(f.solid, f.dark, at: 0.5)
        let held = f.ground.drawn!
        expect(f.sidebar.spaceGroundReadout == "mixing" && held.source == start.source,
               "two dark backgrounds keep one capture under the fingers")
        expect(abs(held.liftTop - (0.25 * start.liftTop + 0.75 * 0.287)) < 0.001,
               "the more opaque tint contributes less to the visible shade")
        f.land(on: f.dark)
        let arrived = f.ground.drawn!
        expect(f.sidebar.spaceGroundReadout == "resting" && abs(arrived.dim - 0.804) < 0.001
               && abs(arrived.liftTop - 0.287) < 0.001, "release restores the selected Space's native dark shade")
        expect(f.ground.layer!.sublayers!.filter { !($0.animationKeys() ?? []).isEmpty }.count == 2,
               "the darkening and white lift both settle without replacing the capture")
        f.track(f.dark, f.solid, at: 0.3)
        f.track(f.dark, f.dark, at: 0)
        expect(f.sidebar.spaceGroundReadout == "resting" && f.ground.drawn == arrived,
               "pulling the gesture back to zero drops its shade immediately")
    }

    // promise: #1420
    @MainActor
    private static func mixedGroundFinishesAndCancels() {
        let f = SwipeFixture()
        defer { f.close() }
        let resting = f.ground.drawn!
        f.track(f.solid, f.light, at: 0.4)
        expect(f.ground.drawn == resting && abs(f.ground.layer!.opacity - 0.6) < 0.001,
               "the outgoing calibrated ground recedes as an uncalibrated theme comes in")
        f.land(on: f.light)
        expect(f.sidebar.spaceGroundReadout == "mixing" && f.ground.layer!.opacity == 0
               && f.ground.layer!.animationKeys()?.contains("spaceGround") == true,
               "release starts the final fade to the incoming native material")
        let deadline = Date(timeIntervalSinceNow: 3)
        while f.sidebar.spaceGroundReadout == "mixing", Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
        }
        expect(f.sidebar.spaceGroundReadout == "resting" && f.ground.drawn == nil && f.ground.layer!.opacity == 1,
               "settle retires the captured ground and resets its layer for the next Space")

        f.track(f.light, f.solid, at: 0.25)
        expect(f.ground.drawn == resting && abs(f.ground.layer!.opacity - 0.25) < 0.001,
               "the calibrated ground installs early in the reverse direction")
        f.land(on: f.solid)
        f.sidebar.hide(animated: false)
        f.sidebar.show()
        expect(f.sidebar.spaceGroundReadout == "resting" && f.ground.drawn == resting && f.ground.layer!.opacity == 1,
               "a pending settle cannot keep running after an old panel hides")
        drainAnimations()
        expect(f.ground.drawn == resting, "the retired spring cannot alter the newly revealed Space")

        f.track(f.solid, f.opaque, at: 0.5)
        expect(f.sidebar.spaceGroundReadout == "mixing" && f.ground.layer!.opacity == 1,
               "the ground stays under a non-vibrant tint until that tint finishes covering it")
        f.land(on: f.solid)
        expect(f.sidebar.spaceGroundReadout == "resting" && f.ground.drawn == resting,
               "cancelling an already calibrated blend does not start a pointless fade")
    }

    // promise: #1420
    @MainActor
    private static func hiddenSidebarForgetsTheSwipe() {
        let f = SwipeFixture()
        defer { f.close() }
        let original = f.ground.drawn!
        for reopenDuringHide in [false, true] {
            f.track(f.solid, f.dark, at: 0.5)
            expect(f.sidebar.spaceGroundReadout == "mixing" && f.ground.drawn != original,
                   "the sidebar really holds a different mid-swipe shade")
            f.sidebar.hide(animated: true)
            if !reopenDuringHide { drainAnimations() }
            expect(f.shell.sidebarDetached == reopenDuringHide,
                   "exercise both a detached panel and a reveal that reverses a hide in flight")
            f.land(on: f.solid)
            f.sidebar.show()
            expect(f.sidebar.spaceGroundReadout == "resting" && f.ground.drawn == original,
                   "both ways of reopening discard the old Space blend and restore the selected Space's model")
            drainAnimations()
            expect(f.sidebar.isShown && f.ground.drawn == original, "the old hide cannot affect the new reveal")
        }
    }

    // promise: #1420
    @MainActor
    private static func tintHandoffAndColourProbe() {
        let f = SwipeFixture()
        defer { f.close() }
        let spaceID = UUID()
        expect(f.sidebar.tintCoverageReadout == f.tint.tintCoverage, "the floating controller exposes the hosted tint's coverage")
        f.sidebar.finishMaterialHandoff(to: spaceID)
        expect(f.tint.handedOff == spaceID, "the page's handoff reaches the floating tint for the same Space")
        expect(WindowColourProbe.channelDistance("39546E", "36586F") == 4, "a gradual tint step is small")
        expect(WindowColourProbe.channelDistance("365870", "60798F") == 42, "a visible jump is not averaged away")
        expect(WindowColourProbe.channelDistance("none", "60798F") == 255, "a missing sample cannot look like a colour match")
        f.sidebar.captureColourReference()
        f.sidebar.recordColour("static-fixture", seconds: 0.25, verifyTransition: true)
        let line = "floating sidebar transition static-fixture: "
        let deadline = Date(timeIntervalSinceNow: 3)
        while !CraLog.notes.contains(where: { $0.hasPrefix(line) }), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
        }
        expect(CraLog.notes.contains(where: { $0.hasPrefix(line + "fail") }),
               "a stationary or unavailable window sample must never pass as a crossfade")

        // #1651's bar readout: a window's own middle pixel with its alpha, and what the screen shows there. Off every
        // display, so nothing appears while the harness runs.
        let probe = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 40, height: 40), styleMask: .borderless,
                             backing: .buffered, defer: false)
        probe.isReleasedWhenClosed = false
        probe.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        probe.orderFrontRegardless()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        let own = WindowColourProbe.ownPixel(probe)
        // Red through the display's profile (F14B2D here, as the scenario's red page reads), opaque.
        expect(own == nil || own!.range(of: "^(F[0-9A-F]|E[0-9A-F])[0-4][0-9A-F][0-4][0-9A-F]FF$", options: .regularExpression) != nil,
               "a window's own pixel is its opaque red fill, alpha included (got \(own ?? "nil"))")
        let shown = WindowColourProbe.shownPixel(middleOf: probe)
        expect(shown == nil || shown?.count == 6, "the screen's pixel there is RRGGBB (got \(shown ?? "nil"))")
        let points = WindowColourProbe.fivePoints(in: probe.contentView!, inset: 6)
        expect(points.count == 5 && WindowColourProbe.colours(in: probe.contentView!, at: []) == nil,
               "fivePoints produces five samples and empty points returns nil")
        let multi = WindowColourProbe.colours(in: probe.contentView!, at: points)
        expect(multi == nil || (multi?.count == 5 && multi?.allSatisfy {
            $0.range(of: "^(F[0-9A-F]|E[0-9A-F])[0-4][0-9A-F][0-4][0-9A-F]$", options: .regularExpression) != nil
        } == true),
               "multi-point probe reads the window's true colour even off screen (got \(multi?.joined(separator: ",") ?? "nil"))")
        probe.orderOut(nil)
    }

    // promise: #2332
    @MainActor
    private static func colourProbeAtAPoint() {
        let probe = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 40, height: 40), styleMask: .borderless,
                             backing: .buffered, defer: false)
        probe.isReleasedWhenClosed = false
        probe.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        probe.orderFrontRegardless()
        // A page's menu is sampled where it is, that many points from the view's top left, not at the centre.
        final class Flipped: NSView { override var isFlipped: Bool { true } }
        let size = NSRect(x: 0, y: 0, width: 40, height: 40), menu = NSPoint(x: 6, y: 4)
        expect(WindowColourProbe.point(menu, in: NSView(frame: size)) == NSPoint(x: 6, y: 36)
               && WindowColourProbe.point(menu, in: Flipped(frame: size)) == menu,
               "a point from the top left is the same place in a flipped view and one that isn't")
        let patch = NSView(frame: NSRect(x: 0, y: 28, width: 14, height: 12))
        patch.wantsLayer = true
        patch.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor
        probe.contentView!.addSubview(patch)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        var runs: [String: String] = [:]
        WindowColourProbe.record(seconds: 0.1, at: menu, view: { probe.contentView }) { runs["menu"] = $0 }
        WindowColourProbe.record(seconds: 0.1, view: { probe.contentView }) { runs["centre"] = $0 }
        let sampled = Date(timeIntervalSinceNow: 3)
        while runs.count < 2, Date() < sampled { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025)) }
        // "none" where the window server gives no picture, as on a Mac without a session.
        expect(runs["menu"] == "none" || runs["menu"]?.range(of: "^[0-4][0-9A-F][0-4][0-9A-F][EF][0-9A-F]x", options: .regularExpression) != nil,
               "a sample at a point reads the blue patch there (got \(runs["menu"] ?? "nil"))")
        expect(runs["centre"] == "none" || runs["centre"]?.range(of: "^[EF][0-9A-F][0-4][0-9A-F][0-4][0-9A-F]x", options: .regularExpression) != nil,
               "without a point it reads the red centre (got \(runs["centre"] ?? "nil"))")
        probe.orderOut(nil)
    }

    // promise: #1651
    @MainActor
    private static func fullScreenTitleBarBacking() {
        // #1651 on macOS 27: Cra's own opaque backing in the bar behind the lights, right on macOS's fill (the bar's
        // bottom view), in the fill's colour for the bar's appearance; gone again when the bar is clear.
        let titled = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 400, height: 200),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        titled.isReleasedWhenClosed = false
        titled.appearance = NSAppearance(named: .darkAqua)
        expect(FullScreenTitleBarBacking.readout(titled) == "none", "no backing before it's asked for")
        FullScreenTitleBarBacking.update(titled, backed: true)
        let backing = FullScreenTitleBarBacking.backing(in: titled)
        let bar = titled.standardWindowButton(.closeButton)?.superview
        expect(FullScreenTitleBarBacking.readout(titled) == "opaque", "the backing is opaque, fills the bar, on macOS's fill")
        if let backing, let bar, let index = bar.subviews.firstIndex(of: backing) {
            let fill = bar.subviews.first { !($0 === backing) }
            expect(fill.map { !($0 is NSControl) } ?? true, "macOS's fill is the bar's bottom view, not a control")
            expect(index == (fill.flatMap { bar.subviews.firstIndex(of: $0) }.map { $0 + 1 } ?? 0), "right on macOS's fill")
            expect(bar.subviews[(index + 1)...].contains { $0 === titled.standardWindowButton(.closeButton) },
                   "the lights stay over the backing")
            expect(backing.hitTest(NSPoint(x: 5, y: 5)) == nil, "a click on the bar goes past the backing")
            expect(backing.mouseDownCanMoveWindow, "the bar still drags the window")
            expect(backing.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
                    .map { $0.redComponent < 0.3 && $0.alphaComponent == 1 } == true, "dark bar: macOS's dark fill, opaque")
            titled.appearance = NSAppearance(named: .aqua)
            expect(backing.layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
                    .map { $0.redComponent > 0.9 && $0.alphaComponent == 1 } == true, "light bar: the colour follows the appearance")
        } else {
            expect(false, "the backing is in the bar's view, with the lights")
        }
        FullScreenTitleBarBacking.update(titled, backed: true)
        expect(FullScreenTitleBarBacking.backing(in: titled) === backing, "asked again: the same backing, not a second one")
        expect(bar?.subviews.filter { $0.identifier == FullScreenTitleBarBacking.identifier }.count == 1, "one backing")
        if let backing, let bar, let fill = bar.subviews.first(where: { !($0 === backing) }) {
            // Something of macOS's moved over it (the bar rebuilt): it goes back onto the fill.
            bar.addSubview(backing, positioned: .above, relativeTo: bar.subviews.last)
            expect(FullScreenTitleBarBacking.readout(titled) == "clear", "a backing off the fill reads so")
            FullScreenTitleBarBacking.update(titled, backed: true)
            expect(bar.subviews.firstIndex(where: { $0 === FullScreenTitleBarBacking.backing(in: titled) })
                   == bar.subviews.firstIndex(of: fill).map { $0 + 1 }, "put back right on macOS's fill")
        }
        FullScreenTitleBarBacking.update(titled, backed: false)
        expect(FullScreenTitleBarBacking.readout(titled) == "none", "a clear bar has no backing")
        titled.close()
    }
}

// Lightweight dependencies for compiling the production controller without Chromium.
// They provide layout/theme data only; lifecycle and animation code is not copied.
/// cra.log, kept for the checks.
enum CraLog {
    static var notes: [String] = []
    static func note(_ s: String) { notes.append(s) }
}

struct SpacePalette {
    var vibrant = false
    var isDark = false
    var glass = false
    var solid = false
    var lightMaterial = false
    var darkGradient = false
    var oneColour = false
    var macOSDark = false
}

enum LittleWindow {
    static func cornerRadius(of window: NSWindow) -> CGFloat { 16 }
}

enum CraMetrics {
    static let contentInset: CGFloat = 10
    static let titleRowCenter: CGFloat = 24
}

final class CraTuning {
    static let shared = CraTuning()
    let material: NSVisualEffectView.Material = .sidebar
    let darkBlur = false
    let liftActive: CGFloat = 0.1
}

final class ShellView: NSView {
    /// A stand-in for the behind-window capture, so the floating ground can draw its active look (#1304).
    /// As ShellView's: a CABackdropLayer that allows the substitute colour (#83), so the ground's own choice shows (#1461).
    static func makeBehindWindowCapture() -> CALayer? {
        guard let backdrop = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return CALayer() }
        let b = backdrop.init()
        b.setValue(true, forKey: "allowsSubstituteColor")
        b.setValue(true, forKey: "windowServerAware")
        b.setValue("NSCGSWindowBehindWindowCaptureBackdropGroup", forKey: "groupName")
        return b
    }
    var windowActive = true
    let sidebarHost = NSView()
    let resizeHandle = ResizeHandleView()
    var sidebarWidth: CGFloat = 328
    var sidebarResizable = true
    var contentFullscreen = false
    var edgeToEdge = false
    /// The app's: edge to edge, or full screen with the sidebar hidden (#315).
    var fillsWindow: Bool { edgeToEdge }
    var pageMargin = PageMargin.arc
    var sidebarDetached = false
    var floatingSidebar = false
    var sidebarSide: SidebarSide = .left
    struct Frames {
        let sidebar: NSRect
        let sidebarCorner: CGFloat
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarHost.wantsLayer = true
        addSubview(sidebarHost)
        addSubview(resizeHandle)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// As ShellView's (#2275): the window's corners one by one, here always one radius, as on every macOS up to 26.
    var onWindowCornersChange: (() -> Void)?
    /// What a test stands in for macOS 27's: the sidebar's corners one by one (nil for one radius).
    var standInRadii: WindowCorners?
    func sidebarRadii(for rect: NSRect, uniform: CGFloat) -> WindowCorners? { standInRadii }

    /// As ShellView's: how far right of their left-hand spot the window's lights sit for a sidebar docked on the right.
    var trafficLightsOffset: CGFloat { sidebarSide == .right ? bounds.width - sidebarWidth : 0 }

    func frames(sidebarVisible: Bool, floating: Bool, fullscreen: Bool, width: CGFloat) -> Frames {
        let margin = FloatingSidebarGeometry.rest(pageMargin: pageMargin, fillsWindow: fillsWindow)
        let left = NSRect(x: margin, y: margin, width: width, height: bounds.height - 2 * margin)
        let inset = CGFloat(PageMargin.inset(margin: pageMargin, fillsWindow: fillsWindow))
        // The card's corners follow the window's 16 pt ones (LittleWindow below), as the app's shell has them.
        let card = fillsWindow ? 0 : CGFloat(PageMargin.cardRadius(margin: pageMargin, windowRadius: 16, base: 6))
        return Frames(sidebar: sidebarSide.place(left, in: bounds),
                      sidebarCorner: FloatingSidebarGeometry.cornerRadius(rest: margin, cardInset: inset, cardRadius: card))
    }
}
