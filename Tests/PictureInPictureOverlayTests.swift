import AppKit
import CraEngine

/// The Picture in Picture overlay as the trackpad drives it: the real overlay window and view over
/// a stand-in for Chromium's window, handed events made the way the window server makes them (a
/// gesture CGEvent AppKit reads as a magnify, a continuous scroll with its phase) through the
/// window's own `sendEvent`, so AppKit routes them to the view as it routes a trackpad's
/// (`TestGesture`, which `cra://debug?pipPinch` uses too). No Chromium: CraEngine and the rest of the
/// app are stubbed (Tests/PictureInPictureSupport).
@main
enum PictureInPictureOverlayTests {
    private static var checks = 0
    private typealias Phase = TestGesture.TrackpadPhase

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        videoFillsTheRoundedClipWithoutScalingControls()
        centreHighlightsFollowThePointerOnlyOutsidePinch()
        pinchAddressCanBelongToAnOverlayTooltip()
        aPinchOnItsOwnResizes()
        aPinchAfterRestingFingersResizes()
        aPinchTheAppIsHandedResizes()
        aPinchTheHelperPassesOnResizes()
        aBackgroundPinchStaysWithTheVideoThatItStartedOn()
        pinchKeepsThePointUnderThePointer()
        for step in [1.0 / 60, 1.0 / 120] {
            aPinchSettlesInBothDirections(frameStep: step)
            aDockedPinchMovesAndReturnsToTheSameCorner(frameStep: step)
        }
        interruptingACornerReturnKeepsTheCorner()
        liftingAfterHoldingStillDoesNotBounce()
        aCancelledPinchDoesNotBounce()
        cancellingAnOverflowReturnsInside()
        restingFingersThatDontPinchLeaveTheWindow()
        playbackKeysGoToTheVideo()
        hardwareArrowsSeek()
        backToTabGivesTheKeysBackFirst()
        aSwipeLetGoStaysAndAFlickGoesToACorner()
        aPointerMoveEndsASwipeWhoseLiftWasLost()
        draggedPastTheEdgeItTucksAwayAndAPressBringsItBack()
        withTheSettingOffItGoesToACorner()
        twoFingersPastTheEdgeTuckItAway()
        theCursorGoesByWhereThePointerIs()
        chromiumsWindowIsOutOfTheWindowCycle()
        anAttachThatThrowsIsTriedAgain()
        anAttachThatKeepsThrowingGivesChromiumItsWindowBack()
        thePinchHelperEndsWithTheWindow()
        aButtonEventIsQueuedForTheWindow()
        clicksAndKeysCanFollowTheFrontWindow()
        subtitlesFollowTheVideoThatReplacedAnother()
        aPageThatDoesNotAnswerIsAskedAgain()
        subtitlesSitInTheWindowClearOfTheControls()
        print("Picture in Picture overlay: \(checks) checks passed")
    }

    @MainActor
    private static func videoFillsTheRoundedClipWithoutScalingControls() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        let initialFrame = target.frame
        for size in [NSSize(width: 350, height: 197), NSSize(width: 630, height: 353),
                     NSSize(width: 200, height: 355)] {
            target.setContentSize(size)
            let frame = target.frame
            PictureInPictureChrome.cropVideoSurface(in: target)
            guard let view = target.contentView, let layer = view.layer else {
                fatalError("PiP must have a video layer")
            }
            let scale = layer.sublayerTransform.m11
            expect(layer.masksToBounds && layer.cornerRadius == 6 && layer.cornerCurve == .continuous,
                   "the video itself is clipped to the rounded frame")
            expect(scale == layer.sublayerTransform.m22 && scale > 1 && scale < 1.045,
                   "the crop is centered, small and aspect preserving")
            for axis in [view.bounds.width, view.bounds.height] {
                expect((axis - 4) * scale >= axis, "a 2 pt Chromium gutter is cropped on either side")
            }
            expect(target.frame == frame, "changing the crop does not move or resize PiP")
            expect(overlay.controls.layer?.sublayerTransform.m11 == 1, "the hover controls aren't zoomed")
        }
        target.setFrame(initialFrame, display: false)
    }

    @MainActor
    private static func centreHighlightsFollowThePointerOnlyOutsidePinch() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        target.setContentSize(NSSize(width: 640, height: 360))
        overlay.setFrame(target.frame, display: false)
        let controls = overlay.controls
        let simulatedPointer = NSPoint(x: 100, y: 100)
        controls.pointerLocationOnScreen = { simulatedPointer }
        controls.needsLayout = true
        controls.layoutSubtreeIfNeeded()
        func centrePoints() -> [NSPoint] {
            controls.subviews.compactMap { view in
                guard let button = view as? PictureInPictureButton, !button.isHidden,
                      !button.managesOwnHover else { return nil }
                return controls.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
            }
        }
        let points = centrePoints()
        controls.debugShow()
        expect(controls.playbackControlsVisible, "controls are visible before pinching")
        expect(points.count == 3, "all centre controls are visible")
        for point in points {
            controls.refreshCentreHover(atWindowPoint: point)
            expect(controls.centreHoverCount == 1, "normal hovering shows only the disc under the pointer")
        }
        send(magnify(.began), to: overlay)
        expect(controls.centreHoverCount == 0, "starting a pinch immediately clears the old highlight")
        expect(!controls.playbackControlsVisible && controls.layer?.opacity == 0,
               "pinching hides the buttons, scrubber and dimmer together")
        send(magnify(.changed, 0.06), to: overlay)
        for point in centrePoints() {
            controls.pointerMoved(atWindowPoint: point, onScreen: simulatedPointer)
            expect(controls.centreHoverCount == 0 && !controls.playbackControlsVisible,
                   "pointer events during pinch cannot show or highlight the controls")
        }
        send(magnify(.ended), to: overlay)
        waitForPinch(on: overlay)
        controls.refreshCentreHover(atWindowPoint: .zero)
        expect(controls.centreHoverCount == 0, "no highlight remains away from the buttons after zoom")
        if let point = centrePoints().first {
            let resting = simulatedPointer
            controls.pointerMoved(atWindowPoint: point, onScreen: resting)
            expect(!controls.playbackControlsVisible, "resize events from a stationary pointer keep PiP clean")
            controls.pointerMoved(atWindowPoint: point, onScreen: NSPoint(x: resting.x + 3, y: resting.y))
            expect(controls.playbackControlsVisible && controls.centreHoverCount == 1,
                   "a fresh pointer move after settling restores ordinary hover")
        }
        send(magnify(.began), to: overlay)
        send(magnify(.cancelled), to: overlay)
        if let point = centrePoints().first {
            let resting = simulatedPointer
            controls.pointerMoved(atWindowPoint: point, onScreen: NSPoint(x: resting.x + 3, y: resting.y))
            expect(controls.playbackControlsVisible && controls.centreHoverCount == 1,
                   "cancelling does not leave subsequent pointer moves disabled")
        }
    }

    @MainActor
    private static func pinchAddressCanBelongToAnOverlayTooltip() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        let controls = overlay.controls
        controls.debugShow()
        let tips = controls.subviews.flatMap(\.subviews).compactMap { $0 as? ArcTooltipAnchorView }
        expect(tips.count == 6 && tips.allSatisfy { $0.allowsPresentation() },
               "normal PiP hover can show tooltips")
        let tip = NSPanel(contentRect: target.frame.insetBy(dx: 20, dy: 20),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tip.ignoresMouseEvents = true
        overlay.addChildWindow(tip, ordered: .above)
        let middle = NSPoint(x: target.frame.midX, y: target.frame.midY)
        let outside = NSPoint(x: target.frame.maxX + 5, y: target.frame.midY)
        expect(PictureInPictureOverlayView.ownsMagnifyAddress(tip, overlay: overlay, target: target, at: middle),
               "a click-through tooltip belonging to this PiP does not block a pinch")
        expect(!PictureInPictureOverlayView.ownsMagnifyAddress(tip, overlay: overlay, target: target, at: outside),
               "don't pick up a gesture outside the video just because a tip extends there")
        overlay.removeChildWindow(tip)
        tip.orderOut(nil)
        expect(!PictureInPictureOverlayView.ownsMagnifyAddress(tip, overlay: overlay, target: target, at: middle),
               "an unrelated window cannot take the PiP gesture")
        send(magnify(.began), to: overlay)
        expect(tips.allSatisfy { !$0.allowsPresentation() && $0.withdrawals > 0 },
               "starting a pinch cancels existing and delayed tooltips")
        send(magnify(.cancelled), to: overlay)
        expect(tips.allSatisfy { !$0.allowsPresentation() },
               "tooltips cannot appear again while the controls are hidden")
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
        waitForPinch(on: overlay)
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
        spin(until: 0.6) { target.frame.width == (start.width * 1.331).rounded() }
        expect(target.frame.width == (start.width * 1.331).rounded(), "follows the fingers while they pinch: \(start.size) → \(target.frame.size)")
        send(magnify(.ended), to: overlay)
        send(scroll(.cancelled), to: overlay)
        waitForPinch(on: overlay)
        expect(target.frame.width == (start.width * 1.331).rounded(), "pinched open 1.331× after resting fingers: \(start.size) → \(target.frame.size)")
        expect(abs(target.frame.midX - start.midX) <= 1 && abs(target.frame.midY - start.midY) <= 1, "grew around its centre: \(start) → \(target.frame)")
        expect(remembered() == target.frame, "the pinched size is kept for the next video")
        // The debug hook's pinch, the same sequence: nothing was left holding the window.
        let open = target.frame
        pinchUsingLogicalDeltas([-0.2], at: middle(of: overlay), in: overlay)
        waitForPinch(on: overlay)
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
        pinchUsingLogicalDeltas([0.1, 0.1, 0.1], at: middle(of: overlay), in: overlay)
        waitForPinch(on: overlay)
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

    // promise: #2400
    /// With another app in front macOS sends the pinch to Cra's helper, which passes it on step by step.
    @MainActor
    private static func aPinchTheHelperPassesOnResizes() {
        let (target, overlay) = pip()
        let view = overlay.contentView as! PictureInPictureOverlayView
        let start = target.frame
        let onVideo = NSPoint(x: start.midX, y: start.midY), elsewhere = NSPoint(x: start.maxX + 30, y: start.midY)
        // Begun beside the window and moved onto it: not the window's.
        view.helperMagnified(.began, 0, at: elsewhere)
        view.helperMagnified(.changed, 0.3, at: onVideo)
        view.helperMagnified(.ended, 0, at: onVideo)
        waitForPinch(on: overlay)
        expect(target.frame == start, "a pinch begun beside the window leaves it: \(target.frame)")
        // Begun before the helper was in front: its first step here is a change.
        view.helperMagnified(.changed, 0.1, at: onVideo)
        view.helperMagnified(.changed, 0.1, at: onVideo)
        view.helperMagnified(.ended, 0, at: onVideo)
        waitForPinch(on: overlay)
        let open = target.frame
        expect(open.width > start.width, "fingers apart open it: \(start.size) → \(open.size)")
        view.helperMagnified(.began, 0, at: onVideo)
        view.helperMagnified(.changed, -0.1, at: onVideo)
        view.helperMagnified(.ended, 0, at: onVideo)
        waitForPinch(on: overlay)
        expect(target.frame.width < open.width, "together close it: \(open.size) → \(target.frame.size)")
        close(target, overlay)
    }

    @MainActor
    private static func aBackgroundPinchStaysWithTheVideoThatItStartedOn() {
        let (target, overlay) = pip()
        let view = overlay.contentView as! PictureInPictureOverlayView
        let start = target.frame
        let onVideo = NSPoint(x: start.midX, y: start.midY)
        let elsewhere = NSPoint(x: start.maxX + 30, y: start.midY)
        expect(!NSApp.isActive, "background test never brings the browser to the front")

        @discardableResult
        func deliver(_ phase: Phase, _ amount: Double, _ point: NSPoint, visible: Bool = true) -> Bool {
            view.routeMagnify(magnify(phase, amount)!, at: point, hitTest: { _, _, _ in visible })
        }

        // A gesture elsewhere, or over an app covering the video, must not resize PiP.
        deliver(.began, 0, elsewhere)
        deliver(.changed, 0.3, onVideo)
        deliver(.ended, 0, onVideo)
        deliver(.began, 0, onVideo, visible: false)
        deliver(.changed, 0.3, onVideo)
        deliver(.ended, 0, onVideo)
        waitForPinch(on: overlay)
        expect(target.frame == start, "unrelated magnifies leave the video untouched")

        deliver(.began, 0, onVideo)
        deliver(.changed, 0.25, onVideo)
        deliver(.ended, 0, elsewhere)
        waitForPinch(on: overlay)
        expect(target.frame.width == (start.width * 1.25).rounded(), "background pinch grows the video")
        deliver(.began, 0, onVideo)
        deliver(.changed, -0.2, onVideo)
        deliver(.ended, 0, elsewhere)
        waitForPinch(on: overlay)
        expect(target.frame.width == start.width, "background pinch can shrink again without a stuck gesture")
        // A gesture whose lift was delivered to the old Space must not capture
        // an unrelated pinch or prevent a new one on the visible video.
        deliver(.began, 0, onVideo)
        deliver(.changed, 0.1, onVideo)
        view.spaceChanged()
        waitForPinch(on: overlay)
        let afterSwitch = target.frame.width
        deliver(.changed, 0.4, elsewhere)
        deliver(.ended, 0, elsewhere)
        expect(target.frame.width == afterSwitch, "old Space gesture cannot continue after the switch")
        deliver(.began, 0, onVideo)
        deliver(.changed, 0.1, onVideo)
        deliver(.ended, 0, elsewhere)
        waitForPinch(on: overlay)
        expect(target.frame.width == (afterSwitch * 1.1).rounded(), "pinch works after the Space switch")
        // A new desktop may deliver the changed phase without the preceding
        // began phase. Recover only over the visible video, not after a
        // confirmed begin on another window or over an occluded PiP.
        view.spaceChanged()
        let settled = target.frame
        let beforeRecovery = settled.width
        let outsideResizedVideo = NSPoint(x: settled.maxX + 30, y: settled.midY)
        let insideResizedVideo = NSPoint(x: settled.midX, y: settled.midY)
        expect(!deliver(.began, 0, outsideResizedVideo), "a begin outside PiP is not routed")
        expect(!deliver(.changed, 0.2, insideResizedVideo), "a gesture that began outside stays outside PiP")
        deliver(.ended, 0, insideResizedVideo)
        expect(!deliver(.changed, 0.2, insideResizedVideo, visible: false), "a partial gesture under a covering window is not routed")
        expect(!deliver(.changed, 0.2, insideResizedVideo), "do not steal a partial gesture after the cover goes away")
        deliver(.ended, 0, insideResizedVideo)
        expect(!view.hasPinchMotion && target.frame.width == beforeRecovery, "a partial gesture outside or covered does not resize")
        deliver(.changed, -0.1, insideResizedVideo)
        deliver(.ended, 0, outsideResizedVideo)
        waitForPinch(on: overlay)
        expect(target.frame.width == (beforeRecovery * 0.9).rounded(), "first changed phase can resize visible PiP after desktop switch")
        expect(!NSApp.isActive && !overlay.isKeyWindow, "pinch leaves the foreground and keyboard alone")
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
        let (secondTarget, secondOverlay) = pip()
        chrome.desktopActivationBlocked = { _ in true }
        chrome.pressed(on: secondOverlay, craActive: false, leftButton: false)
        expect(!secondOverlay.isKeyWindow, "right click does not give the video focus across a desktop")
        chrome.pressed(on: secondOverlay, craActive: false)
        expect(!chrome.isInFrontForWindow, "clicking PiP on another desktop never activates the browser (#1275)")
        expect(secondOverlay.styleMask.contains(.nonactivatingPanel), "gesture focus stays on a non-activating panel")
        expect(secondOverlay.firstResponder === secondOverlay.contentView, "a click on another desktop assigns the PiP gesture responder")
        chrome.desktopActivationBlocked = nil
        close(secondTarget, secondOverlay)
        chrome.actions = nil
        close(target, overlay)
    }

    // promise: #2585
    /// Back to Tab while Cra still comes forward for a press on the window: its own windows may take the keyboard before
    /// the tab's window is asked to.
    @MainActor
    private static func backToTabGivesTheKeysBackFirst() {
        let chrome = PictureInPictureChrome.shared
        var did: [String] = []
        let (target, overlay) = pip()
        chrome.actions = PictureInPictureActions(backToTab: { did.append("back") }, togglePlayback: {}, skip: { _ in }, close: {})
        chrome.windowsComingForward = { did.append("held"); return { _ in } }
        chrome.windowsTakeKeysAgain = { did.append("keys") }
        chrome.pressed(on: overlay, craActive: false)
        expect(did == ["held"], "the press holds Cra's windows back (#741): \(did)")
        chrome.backToTab()
        expect(did == ["held", "keys", "back"], "Back to Tab lets them have the keyboard first: \(did)")
        expect(!chrome.isInFrontForWindow, "and Cra is in front for good")
        chrome.windowsComingForward = nil
        chrome.windowsTakeKeysAgain = nil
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

    /// Two fingers move the window; let go with them still (a slow swipe, or a fast one held before the lift), it rests
    /// where they left it, as Arc's does. Flicked, it flies into the corner it was heading for, in all four directions,
    /// also when no momentum event comes (or momentum is the only release signal). Before #886 every lift threw it into
    /// a corner. (The window only moves on the display link, which isn't run here: the flight's target is where the
    /// lift sends it.)
    // promise: #886
    @MainActor
    private static func aSwipeLetGoStaysAndAFlickGoesToACorner() {
        enum Release { case slow, held, flick, momentum }
        let moveTimes = (1...5).map { 0.008 + Double($0) * 0.01 }
        let liftTime = 0.063
        let flickStep = 27.0

        func checkSwipe(_ stepX: Double, _ stepY: Double, _ release: Release = .flick, corner pinned: PictureInPictureThrow.Corner? = nil,
                        crossingTo second: NSScreen? = nil) {
            let (target, overlay) = pip()
            defer { close(target, overlay) }
            guard let view = overlay.contentView as? PictureInPictureOverlayView,
                  let screen = target.screen ?? NSScreen.main else { return expect(false, "swipe fixture") }
            let start = target.frame
            let point = overlay.convertPoint(toScreen: middle(of: overlay))
            let base = ProcessInfo.processInfo.systemUptime - 1
            let pointer = CGVector(dx: point.x - start.minX, dy: point.y - start.minY)
            var swipe = PictureInPictureThrow(frame: start, at: base, pointer: pointer, displays: NSScreen.screens.map(\.visibleFrame))
            func hand(_ phase: Phase?, at t: Double, dx: Double = 0, dy: Double = 0, momentum: Int64 = 0) {
                guard let cg = TestGesture.trackpadScroll(phase, dx: dx, dy: dy, momentum: momentum, at: point)?.cgEvent else {
                    return expect(false, "AppKit reads a scroll")
                }
                cg.timestamp = UInt64((base + t) * 1_000_000_000)
                guard let e = NSEvent(cgEvent: cg) else { return expect(false, "AppKit reads timed scroll") }
                if phase == .changed { _ = swipe.move(dx: -dx, dy: dy, at: e.timestamp) }
                view.scrollWheel(with: e)
            }
            hand(.mayBegin, at: 0)
            hand(.began, at: 0.008)
            for time in moveTimes { hand(.changed, at: time, dx: stepX, dy: stepY) }
            if release == .momentum { hand(nil, at: liftTime, dx: stepX, dy: stepY, momentum: 1) }
            else { hand(.ended, at: release == .held ? 0.19 : liftTime) }

            let aim = swipe.frame
            let goal: CGRect
            switch release {
            case .slow, .held:
                goal = PictureInPictureThrow.rest(aim, size: start.size, visible: screen.visibleFrame, margin: 10)
            case .flick, .momentum:
                guard let speed = swipe.releaseVelocity(at: base + liftTime) else { return expect(false, "fast flick at lift") }
                let centre = PictureInPictureThrow.restingCentre(of: aim, velocity: speed)
                let destination = NSScreen.screens.first { $0.frame.contains(centre) } ?? screen
                let display = PictureInPictureChrome.display(destination)
                let corner = PictureInPictureThrow.corner(for: aim, velocity: speed, in: display.visible)
                let size = PictureInPictureLayout.size(start.size, movedFrom: PictureInPictureChrome.display(screen), onto: display)
                goal = PictureInPictureLayout.frame(in: corner, size: size, on: display)
                // A flick that stays on its display still goes to the exact corner the release asks for.
                if destination == screen, let pinned { expect(corner == pinned, "the flick goes to the \(pinned) corner, not \(corner)") }
                if let expectedScreen = second {
                    expect(screen != expectedScreen && destination == expectedScreen, "the flick projects onto the second display")
                } else {
                    // For the axis-aligned and diagonal flicks below, check the direction independently.
                    // A vertical flick can land on either side of a display, and vice versa.
                    if stepX != 0 { expect((corner == .topLeft || corner == .bottomLeft) == (stepX > 0), "horizontal direction") }
                    if stepY != 0 { expect((corner == .topRight || corner == .topLeft) == (stepY > 0), "vertical direction") }
                }
            }
            expect(view.flightTarget == goal.origin && target.frame.size == goal.size,
                   "swipe (\(stepX),\(stepY)) \(release) aims at \(goal), got \(String(describing: view.flightTarget)) at \(target.frame.size)")
        }

        checkSwipe(-3, -2, .slow)
        checkSwipe(-26, -18, .held)
        checkSwipe(0, flickStep, corner: .topRight)
        checkSwipe(0, -flickStep, corner: .bottomRight)
        checkSwipe(flickStep, 0, corner: .topLeft)
        checkSwipe(-flickStep, 0, .momentum, corner: .topRight)
        checkSwipe(24, -23, corner: .bottomLeft)

        // Measure the distance per step with the same samples and lift time, so the gesture
        // reaches a small, faraway display.
        guard let source = NSScreen.main, let other = NSScreen.screens.first(where: { $0.frame != source.frame }) else { return }
        var reference = PictureInPictureThrow(frame: .zero, at: 0)
        for time in moveTimes { _ = reference.move(dx: flickStep, dy: 0, at: time) }
        guard let velocity = reference.releaseVelocity(at: liftTime) else { return expect(false, "reference flick at lift") }
        let travel = PictureInPictureThrow.restingCentre(of: reference.frame, velocity: velocity).x / flickStep
        // Aim halfway from the centre to the far edges. Between two small screens a
        // centre-to-centre swipe can be too slow to count as a flick.
        let inset = other.frame.insetBy(dx: other.frame.width / 4, dy: other.frame.height / 4)
        let aimX = source.visibleFrame.midX < inset.midX ? inset.maxX : inset.minX
        let aimY = source.visibleFrame.midY < inset.midY ? inset.maxY : inset.minY
        let crossingX = (source.visibleFrame.midX - aimX) / travel
        let crossingY = (aimY - source.visibleFrame.midY) / travel
        checkSwipe(crossingX.rounded(), crossingY.rounded(), crossingTo: other)
    }

    /// The setting on: let go well past the right edge, the window flies until only its strip is in sight, without its hover
    /// controls; swipes and pinches leave it there, the next video doesn't open there, and a click on the strip or
    /// VoiceOver's press sends it back where it was at its size.
    // promise: #2680
    @MainActor
    private static func draggedPastTheEdgeItTucksAwayAndAPressBringsItBack() {
        PictureInPictureChrome.shared.tucksAway = { true }
        defer { PictureInPictureChrome.shared.tucksAway = { false } }
        for voiceOver in [false, true] {
            let (target, overlay) = pip()
            defer { close(target, overlay) }
            guard let view = overlay.contentView as? PictureInPictureOverlayView,
                  let screen = NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX }) else { return expect(false, "tuck fixture") }
            target.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 224, y: screen.visibleFrame.midY - 126))
            let start = target.frame
            target.setFrameOrigin(NSPoint(x: screen.frame.maxX - 200, y: start.minY))
            view.dropped(from: start)
            let away = NSPoint(x: screen.visibleFrame.maxX - 24, y: start.minY)
            expect(view.flightTarget == away, "it flies to its strip, not \(String(describing: view.flightTarget))")
            expect(overlay.controls.isHidden && overlay.captions.isHidden && !overlay.strip.isHidden, "only the strip shows")
            expect(overlay.strip.frame == NSRect(x: 0, y: 0, width: 24, height: start.height), "the strip lies on the part in sight")

            // A press catches it: it lands, and what opens next opens where it comes back to.
            target.setFrameOrigin(away)
            forget()
            send(magnify(.began), to: overlay)
            send(magnify(.changed, 0.3), to: overlay)
            send(magnify(.ended), to: overlay)
            send(scroll(.began), to: overlay)
            send(scroll(.changed), to: overlay)
            send(scroll(.ended), to: overlay)
            expect(view.flightTarget == away && target.frame.size == start.size, "a pinch or a swipe leaves it there")
            if voiceOver {
                expect(overlay.strip.accessibilityPerformPress(), "VoiceOver can press the strip")
            } else {
                click(view, in: overlay) {
                    // The press landed it. The displays "changed", as macOS can say on every refresh.
                    view.dropped()
                    expect(view.flightTarget == nil && view.tuck != nil, "a window at its edge isn't sent there again")
                }
                expect(remembered() == start, "the next video opens where this one was, not \(String(describing: remembered()))")
            }
            expect(view.flightTarget == start.origin && target.frame.size == start.size, "it goes back where it was")
            expect(!overlay.controls.isHidden && !overlay.captions.isHidden && overlay.strip.isHidden, "with its controls")
            // The second click of a double click on the strip is not one on the video, which goes back to the tab.
            var backToTab = 0
            PictureInPictureChrome.shared.actions = PictureInPictureActions(backToTab: { backToTab += 1 }, togglePlayback: {}, close: {})
            click(view, in: overlay, count: 2)
            expect(backToTab == 0 && view.flightTarget == start.origin, "a double click on the strip only brings it back")
        }
        forget()
    }

    /// Two fingers past the edge tuck the window away as the mouse does, held still before the lift or not, and it comes back
    /// where they took it from. With the setting off it stays on screen.
    // promise: #2680
    @MainActor
    private static func twoFingersPastTheEdgeTuckItAway() {
        defer { PictureInPictureChrome.shared.tucksAway = { false } }
        for (on, held) in [(true, true), (true, false), (false, true), (false, false)] {
            PictureInPictureChrome.shared.tucksAway = { on }
            let (target, overlay) = pip()
            defer { close(target, overlay) }
            guard let view = overlay.contentView as? PictureInPictureOverlayView,
                  let screen = NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX }) else { return expect(false, "two-finger tuck fixture") }
            let v = screen.visibleFrame
            target.setFrameOrigin(NSPoint(x: v.maxX - 10 - target.frame.width, y: v.midY - 126))
            let start = target.frame, point = overlay.convertPoint(toScreen: middle(of: overlay))
            let base = ProcessInfo.processInfo.systemUptime - 1
            func hand(_ phase: Phase, at t: Double, dx: Double = 0) {
                guard let cg = TestGesture.trackpadScroll(phase, dx: dx, dy: 0, at: point)?.cgEvent else { return expect(false, "AppKit reads a scroll") }
                cg.timestamp = UInt64((base + t) * 1_000_000_000)
                guard let e = NSEvent(cgEvent: cg) else { return expect(false, "AppKit reads a timed scroll") }
                view.scrollWheel(with: e)
            }
            hand(.began, at: 0)
            for step in 1...5 { hand(.changed, at: Double(step) * 0.01, dx: -36) }
            hand(.ended, at: held ? 0.3 : 0.055)
            let what = "setting \(on ? "on" : "off"), \(held ? "held" : "still moving")"
            if on {
                expect(view.tuck?.side == .right && view.flightTarget == NSPoint(x: v.maxX - 24, y: start.minY),
                       "\(what): to its strip, not \(String(describing: view.flightTarget))")
                expect(!overlay.strip.isHidden, "\(what): the strip shows")
                view.bringBack()
                expect(view.flightTarget == start.origin, "\(what): back where the fingers took it from")
            } else {
                expect(view.tuck == nil && view.flightTarget?.x == start.minX, "\(what): it stays on screen")
            }
        }
        forget()
    }

    /// Arc's way, the default (#332).
    // promise: #2680
    @MainActor
    private static func withTheSettingOffItGoesToACorner() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        guard let view = overlay.contentView as? PictureInPictureOverlayView,
              let screen = NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX }) else { return expect(false, "corner fixture") }
        let start = target.frame
        target.setFrameOrigin(NSPoint(x: screen.frame.maxX - 200, y: screen.visibleFrame.midY))
        view.dropped(from: start)
        expect(view.tuck == nil && view.flightTarget?.x == screen.visibleFrame.maxX - 10 - target.frame.width, "10 pt in from the edge")
        expect(!overlay.controls.isHidden && overlay.strip.isHidden, "with its controls")
    }

    @MainActor
    private static func click(_ view: PictureInPictureOverlayView, in overlay: NSWindow, count: Int = 1, held: () -> Void = {}) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: 12, y: 60), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) else {
                return expect(false, "AppKit makes a click")
            }
            if type == .leftMouseDown { view.mouseDown(with: e); held() } else { view.mouseUp(with: e) }
        }
    }

    /// Reproduce the interruption: a real overlay starts following the scroll, but the
    /// scrolling view never receives the fingers' lift. The next input is ordinary mouse motion.
    @MainActor
    private static func aPointerMoveEndsASwipeWhoseLiftWasLost() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        guard let view = overlay.contentView as? PictureInPictureOverlayView,
              let original = CGEvent(source: nil)?.location else { return expect(false, "pointer recovery fixture") }
        defer {
            _ = CGWarpMouseCursorPosition(original)
            _ = CGAssociateMouseAndMouseCursorPosition(1)
        }
        let start = target.frame
        let point = overlay.convertPoint(toScreen: middle(of: overlay))
        for (phase, dx) in [(Phase.mayBegin, 0.0), (.changed, -60.0)] {
            if let e = TestGesture.trackpadScroll(phase, dx: dx, at: point) { view.scrollWheel(with: e) }
        }
        spin(until: 0.6) { target.frame.minX > start.minX + 5 }
        expect(target.frame.minX > start.minX + 5, "an unfinished swipe moves the window before losing its lift")
        expect(view.flightTarget == nil, "the swipe has not been released yet")
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        guard let cg = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                               mouseCursorPosition: CGPoint(x: point.x + 80, y: top - point.y), mouseButton: .left) else {
            return expect(false, "ordinary pointer movement event")
        }
        cg.setIntegerValueField(.mouseEventDeltaX, value: 20)
        guard let move = NSEvent(cgEvent: cg) else { return expect(false, "AppKit reads ordinary motion") }
        NSApp.sendEvent(move)
        expect(view.flightTarget != nil, "ordinary pointer motion recovers an interrupted PiP swipe")
    }

    // promise: #1883
    /// A cursor update can reach the window with a point in another window's coordinates (after a click on it, as the
    /// pointer left for Cra's window), and read as the window's own it put a resize cursor where there was no edge. The
    /// cursor goes by where the pointer is: the resize one on the window's edge, the arrow off the window.
    @MainActor
    private static func theCursorGoesByWhereThePointerIs() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        guard let view = overlay.contentView as? PictureInPictureOverlayView,
              let original = CGEvent(source: nil)?.location else { return expect(false, "cursor fixture") }
        defer {
            _ = CGWarpMouseCursorPosition(original)
            _ = CGAssociateMouseAndMouseCursorPosition(1)
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        func pointer(at p: NSPoint) {
            _ = CGWarpMouseCursorPosition(CGPoint(x: p.x, y: top - p.y))
            spin(until: 0.3) { abs(NSEvent.mouseLocation.x - p.x) < 1 && abs(NSEvent.mouseLocation.y - p.y) < 1 }
        }
        func update(saying p: NSPoint) {
            guard let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0,
                                             windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 0,
                                             pressure: 0) else { return expect(false, "a cursor update event") }
            view.cursorUpdate(with: e)
        }
        let edge = NSPoint(x: overlay.frame.midX, y: overlay.frame.minY + PictureInPictureGesture.grip / 2)
        pointer(at: edge)
        update(saying: middle(of: overlay))
        expect(NSCursor.current !== NSCursor.arrow, "the pointer on the bottom edge gets a resize cursor, whatever point the event says")
        pointer(at: NSPoint(x: overlay.frame.midX, y: overlay.frame.minY - 120))
        update(saying: overlay.convertPoint(fromScreen: edge))
        expect(NSCursor.current === NSCursor.arrow, "the pointer off the window gets the arrow, though the event's point is on the edge")
    }

    // MARK: Helpers

    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// Chromium's window's stand-in, 448 × 252 in the middle of the main display's visible frame
    /// (pinches keep it inside), with the overlay as its child as the app lays it. AppKit hands a
    /// magnify only to a window that is ordered in, so both are, but fully transparent and
    /// click-through: nothing shows and the pointer goes past them.
    // promise: #2530
    /// ⌘` never picks the video's window. Chromium marks it as part of the window cycle, and macOS goes by that mark
    /// even with Cra's "ignores the cycle" beside it, so Chromium's has to go. The overlay copies the window's.
    @MainActor
    private static func chromiumsWindowIsOutOfTheWindowCycle() {
        let chrome = PictureInPictureChrome.shared
        let window = chromiumWindow()
        window.collectionBehavior.insert(.participatesInCycle)
        chrome.videoEntered()
        let overlay = window.childWindows?.first { $0 is PictureInPictureOverlay }
        expect(overlay != nil, "the overlay is on Chromium's window")
        for w in [window, overlay].compactMap({ $0 }) {
            expect(w.collectionBehavior.contains(.ignoresCycle), "out of the window cycle: \(type(of: w))")
            expect(!w.collectionBehavior.contains(.participatesInCycle), "Chromium's own mark is gone: \(type(of: w))")
        }
        expect(chrome.readout().contains("cycle=0"), "the readout says so: \(chrome.readout())")
        chrome.videoLeft()
        window.close()
    }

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

    // promise: #2400
    /// Closing the video's tab closes its window without the video ever saying it left: the pinch helper ends all the
    /// same. The helper here is a script in its place, which notes its start and the end of its input.
    @MainActor
    private static func thePinchHelperEndsWithTheWindow() {
        let files = FileManager.default
        let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CraPinchHelper.app/Contents/MacOS")
        let up = dir.appendingPathComponent("up").path, down = dir.appendingPathComponent("down").path
        let script = "#!/bin/sh\n: > '\(up)'\ncat > /dev/null\n: > '\(down)'\n"
        guard (try? files.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              files.createFile(atPath: dir.appendingPathComponent("CraPinchHelper").path, contents: Data(script.utf8),
                               attributes: [.posixPermissions: 0o755]) else { return expect(false, "the stand-in helper") }
        defer { try? files.removeItem(at: Bundle.main.bundleURL.appendingPathComponent("Contents")) }
        let window = chromiumWindow()
        PictureInPictureChrome.shared.videoEntered()
        spin(until: 30) { files.fileExists(atPath: up) }
        expect(files.fileExists(atPath: up) && !files.fileExists(atPath: down), "the helper runs with a video's window up")
        window.close()   // and no videoLeft()
        spin(until: 30) { files.fileExists(atPath: down) }
        expect(files.fileExists(atPath: down), "and ends as the window closes")
    }

    /// A video of another tab replaces the one that is out: its subtitles show, also when the first video's leaving is
    /// heard after the second one's entering, and an answer the first page still owed changes nothing (Discussion #2485).
    @MainActor
    private static func subtitlesFollowTheVideoThatReplacedAnother() {
        let chrome = PictureInPictureChrome.shared
        var asked: [String: (String?) -> Void] = [:]
        func enter(_ page: String) {
            chrome.actions = PictureInPictureActions(backToTab: {}, togglePlayback: {}, skip: { _ in }, close: {},
                                                     captions: { _, answer in asked[page] = answer })
            chrome.videoEntered()
        }
        enter("first")
        asked["first"]?(#"["From the first",""]"#)
        expect(chrome.captions == "From the first", "the video's line shows: \(chrome.captions)")
        let owed = asked["first"]
        enter("second")
        expect(chrome.captions.isEmpty, "the next video starts without the last one's line")
        chrome.videoLeft()   // the first one's
        asked["second"]?(#"["From the second",""]"#)
        expect(chrome.captions == "From the second", "the video that is out keeps its subtitles: \(chrome.captions)")
        owed?(#"["Late",""]"#)
        expect(chrome.captions == "From the second", "a late answer of the first page's changes nothing: \(chrome.captions)")
        chrome.actions = nil
    }

    /// No answer (the page is between documents) isn't the end: the same question goes out again a second later.
    @MainActor
    private static func aPageThatDoesNotAnswerIsAskedAgain() {
        let chrome = PictureInPictureChrome.shared
        var asked: [String] = []
        var answer: (String?) -> Void = { _ in }
        chrome.actions = PictureInPictureActions(backToTab: {}, togglePlayback: {}, skip: { _ in }, close: {},
                                                 captions: { last, reply in asked.append(last); answer = reply })
        chrome.videoEntered()
        let said = #"["Before",""]"#
        answer(said)
        answer(nil)
        expect(asked == ["", said], "not at once: \(asked)")
        let end = Date().addingTimeInterval(5)
        while asked.count < 3, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        expect(asked == ["", said, said], "asked again for what follows the last line: \(asked)")
        expect(chrome.captions == "Before", "the line stays meanwhile")
        chrome.actions = nil
    }

    /// The lines are centred near the bottom, wrap inside the window, go up as the controls show, and take no click.
    @MainActor
    private static func subtitlesSitInTheWindowClearOfTheControls() {
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        target.setContentSize(NSSize(width: 480, height: 270))
        overlay.setFrame(target.frame, display: false)
        let captions = overlay.captions
        guard let box = captions.subviews.first else { fatalError("the lines have a box") }
        expect(captions.readout == "none" && box.isHidden, "no lines, no box")
        captions.text = "Short"
        expect(captions.readout == "Short" && !box.isHidden, "a line shows: \(captions.readout)")
        expect(abs(box.frame.midX - captions.bounds.midX) <= 1, "centred: \(box.frame) in \(captions.bounds)")
        let short = box.frame
        captions.text = "A line of someone who talks on and on, much longer than the window is wide, so it has to wrap\nAnd another"
        expect(captions.readout.hasSuffix(" / And another"), "both lines: \(captions.readout)")
        expect(box.frame.height > short.height * 2 && box.frame.minY == short.minY, "it grows upwards: \(box.frame)")
        expect(captions.bounds.contains(box.frame), "inside the window: \(box.frame)")
        overlay.controls.debugShow()
        captions.layoutSubtreeIfNeeded()
        expect(box.frame.minY > short.minY, "the controls lift it: \(box.frame.minY)")
        expect(captions.hitTest(NSPoint(x: box.frame.midX, y: box.frame.midY)) == nil, "a click goes through to the controls")
        captions.text = ""
        expect(captions.readout == "none", "the last line goes")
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

    @MainActor
    private static func waitForPinch(on overlay: PictureInPictureOverlay) {
        guard let view = overlay.contentView as? PictureInPictureOverlayView else {
            return expect(false, "PiP overlay has a gesture view")
        }
        // Do not sample the next gesture against a spring that still has frames to go
        // when the hosted runner is busy. A spring that never ends also fails here.
        spin(until: 3) { !view.hasPinchMotion }
        expect(!view.hasPinchMotion, "the previous pinch finished settling")
    }

    @MainActor
    private static func useManualPinchFrames(on overlay: PictureInPictureOverlay) -> PictureInPictureOverlayView {
        guard let view = overlay.contentView as? PictureInPictureOverlayView else {
            fatalError("PiP overlay has no gesture view")
        }
        view.drivesPinchFramesManually = true
        return view
    }

    /// Drive the same tick used by the display link, but sample at known times.
    @MainActor
    private static func advancePinch(_ view: PictureInPictureOverlayView, for duration: TimeInterval,
                                     step: TimeInterval, sample: () -> Void) {
        for _ in 0..<Int((duration / step).rounded(.up)) {
            view.advancePinchFrame(by: step)
            sample()
        }
    }

    @MainActor
    private static func aPinchSettlesInBothDirections(frameStep: TimeInterval) {
        for delta: CGFloat in [0.24, -0.22] {
            let (target, overlay) = pip()
            let view = useManualPinchFrames(on: overlay)
            let start = target.frame, width = (start.width * (1 + delta)).rounded()
            forget()
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            send(magnify(.began), to: overlay)
            send(magnify(.changed, delta), to: overlay)
            var travelled = Set<CGFloat>()
            advancePinch(view, for: 0.07, step: frameStep) {
                if target.frame.width != start.width, target.frame.width != width { travelled.insert(target.frame.width) }
                expect(overlay.frame == target.frame && overlay.controls.bounds.size == target.frame.size && overlay.controls.dimmerFrame == overlay.controls.bounds,
                       "video and dimmer reach every frame together")
            }
            expect(reduceMotion || travelled.count >= 2, "the window eases while the fingers are still down")
            send(magnify(.ended), to: overlay)
            var overshoot: CGFloat = 0
            advancePinch(view, for: 0.55, step: frameStep) {
                let shown = target.frame
                overshoot = max(overshoot, (shown.width - width) * (delta > 0 ? 1 : -1))
                expect(abs(shown.midX - start.midX) <= 1, "the centre is unchanged during the settle")
                expect(overlay.frame == shown && overlay.controls.dimmerFrame == overlay.controls.bounds,
                       "video and dimmer finish the pinch together")
            }
            expect(!view.hasPinchMotion, "pinch has settled")
            expect(overshoot <= 5, "a small settle, not a second resize")
            expect(target.frame.width == width && remembered() == target.frame, "the original logical size settles and is saved")
            close(target, overlay)
        }
    }

    @MainActor
    private static func pinchKeepsThePointUnderThePointer() {
        let (target, overlay) = pip()
        let start = target.frame
        let point = NSPoint(x: start.width * 0.83, y: start.height * 0.59)
        let aim = NSPoint(x: start.minX + point.x, y: start.minY + point.y)
        pinchUsingLogicalDeltas([0.24, 0.14], at: point, in: overlay)
        waitForPinch(on: overlay)
        let grown = target.frame
        expect(grown.width > start.width && abs(grown.minX + 0.83 * grown.width - aim.x) <= 1
               && abs(grown.minY + 0.59 * grown.height - aim.y) <= 1,
               "an off-centre pinch keeps the video point beneath the pointer: \(start) → \(grown)")
        expect(overlay.frame == grown && overlay.controls.dimmerFrame == overlay.controls.bounds, "dimmer follows the pointer-centred resize too")
        close(target, overlay)
    }

    @MainActor
    private static func aDockedPinchMovesAndReturnsToTheSameCorner(frameStep: TimeInterval) {
        let v = NSScreen.main!.visibleFrame
        let margin: CGFloat = 10
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for right in [false, true] {
            for top in [false, true] {
                for delta in [0.46, -0.36] {
                    let (target, overlay) = pip()
                    let view = useManualPinchFrames(on: overlay)
                    let w: CGFloat = 448, h: CGFloat = 252
                    let x = right ? v.maxX - margin - w : v.minX + margin
                    let y = top ? v.maxY - margin - h : v.minY + margin
                    target.setFrameOrigin(NSPoint(x: x, y: y))
                    let final = (w * (1 + delta)).rounded()
                    var drift: CGFloat = 0, overshoot: CGFloat = 0
                    var crossedSide = false, crossedVertical = false
                    var positionMovedAfterWidthSettled = false
                    var previous = target.frame
                    pinchUsingLogicalDeltas([delta], at: middle(of: overlay), in: overlay)
                    advancePinch(view, for: 0.65, step: frameStep) {
                        let f = target.frame
                        let dx = right ? v.maxX - f.maxX : f.minX - v.minX
                        let dy = top ? v.maxY - f.maxY : f.minY - v.minY
                        drift = max(drift, abs(dx - margin), abs(dy - margin))
                        crossedSide = crossedSide || dx < -2
                        crossedVertical = crossedVertical || dy < -2
                        let spill = NSRect(x: v.minX - PictureInPicturePinch.trackpadSideSpill, y: v.minY - PictureInPicturePinch.trackpadVerticalSpill,
                                           width: v.width + 2 * PictureInPicturePinch.trackpadSideSpill,
                                           height: v.height + 2 * PictureInPicturePinch.trackpadVerticalSpill)
                        expect(spill.contains(f), "edge travel stays bounded until the frame returns")
                        if f.width == final && previous.width == final && f.origin != previous.origin {
                            positionMovedAfterWidthSettled = true
                        }
                        previous = f
                        overshoot = max(overshoot, (f.width - final) * (delta > 0 ? 1 : -1))
                    }
                    if !reduceMotion {
                        expect(drift >= (delta < 0 ? 12 : 4), "the frame itself moves during the pinch: \(drift) pt")
                        if delta < 0 {
                            expect(positionMovedAfterWidthSettled, "the frame returns after its width has settled")
                        } else {
                            expect(crossedSide, "the live window can momentarily cross a side edge")
                            expect(crossedVertical, "the live window can momentarily cross its top or bottom work-area edge")
                        }
                    }
                    let f = target.frame
                    expect(!view.hasPinchMotion, "docked pinch has settled")
                    let endX = right ? v.maxX - f.maxX : f.minX - v.minX
                    let endY = top ? v.maxY - f.maxY : f.minY - v.minY
                    expect(abs(endX - margin) <= 1 && abs(endY - margin) <= 1, "the frame returns to the original corner")
                    expect(overshoot <= 5, "docked pinch rebounds no more than 5 pt: \(overshoot) pt")
                    expect(reduceMotion || overshoot > 0, "docked pinch has one restrained rebound: \(overshoot) pt")
                    expect(target.frame.width == final, "docked pinch settles at the requested width")
                    close(target, overlay)
                }
            }
        }
    }

    @MainActor
    private static func interruptingACornerReturnKeepsTheCorner() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let v = NSScreen.main!.visibleFrame
        let (target, overlay) = pip()
        let view = useManualPinchFrames(on: overlay)
        let margin: CGFloat = 10
        target.setFrameOrigin(NSPoint(x: v.maxX - margin - target.frame.width,
                                       y: v.maxY - margin - target.frame.height))
        pinchUsingLogicalDeltas([-0.34], at: middle(of: overlay), in: overlay)
        // By hand, not 0.12 s of the clock: on a busy Mac that could be before the return, or after it.
        advancePinch(view, for: 0.12, step: 1.0 / 60) {}
        let duringReturn = target.frame
        expect(v.maxX - duringReturn.maxX > margin + 6, "the return is in progress")
        pinchUsingLogicalDeltas([0.14], at: middle(of: overlay), in: overlay)
        expect(target.frame == duringReturn, "a second pinch takes over without a jump")
        advancePinch(view, for: 0.65, step: 1.0 / 60) {}
        expect(!view.hasPinchMotion, "the second pinch has settled")
        expect(abs(target.frame.maxX - (v.maxX - margin)) <= 1 &&
               abs(target.frame.maxY - (v.maxY - margin)) <= 1, "the second pinch returns to the original corner")
        close(target, overlay)
    }

    @MainActor
    private static func liftingAfterHoldingStillDoesNotBounce() {
        let (target, overlay) = pip()
        send(magnify(.began), to: overlay)
        send(magnify(.changed, 0.21), to: overlay)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rest = target.frame
        send(magnify(.ended), to: overlay)
        spin(until: 0.22) { target.frame != rest }
        expect(target.frame == rest && remembered() == rest, "lifting still fingers must not invent a bounce")
        close(target, overlay)
    }

    @MainActor
    private static func aCancelledPinchDoesNotBounce() {
        let (target, overlay) = pip()
        send(magnify(.began), to: overlay)
        send(magnify(.changed, 0.25), to: overlay)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        let rest = target.frame
        send(magnify(.cancelled), to: overlay)
        spin(until: 0.24) { target.frame != rest }
        expect(target.frame == rest && remembered() == rest, "a cancelled pinch stays where it stopped")
        close(target, overlay)
    }

    @MainActor
    private static func cancellingAnOverflowReturnsInside() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let visible = NSScreen.main!.visibleFrame
        let (target, overlay) = pip()
        defer { close(target, overlay) }
        target.setFrame(CGRect(x: visible.minX + 10, y: visible.minY + 10, width: 448, height: 252), display: false)
        overlay.setFrame(target.frame, display: false)
        send(magnify(.began), to: overlay)
        send(magnify(.changed, 0.46), to: overlay)
        spin(until: 0.3) { target.frame.minY < visible.minY - 2 }
        expect(target.frame.minY < visible.minY - 2, "the native window crosses the bottom while the fingers are down")
        send(magnify(.cancelled), to: overlay)
        waitForPinch(on: overlay)
        expect(visible.contains(target.frame) && remembered() == target.frame,
               "cancelling returns inside before saving the frame")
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
    private static func rawMagnification(for logical: Double) -> Double {
        pow(1 + logical, 1 / Double(PictureInPicturePinch.trackpadGain)) - 1
    }
    @MainActor private static func magnify(_ phase: Phase, _ m: Double = 0) -> NSEvent? {
        TestGesture.trackpadMagnify(phase, by: rawMagnification(for: m), at: at)
    }
    @MainActor private static func pinchUsingLogicalDeltas(_ deltas: [CGFloat], at point: NSPoint, in overlay: NSWindow) {
        TestGesture.pinch(deltas.map { CGFloat(rawMagnification(for: Double($0))) }, at: point, in: overlay)
    }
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
