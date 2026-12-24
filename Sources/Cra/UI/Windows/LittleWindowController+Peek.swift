import AppKit
import CraEngine
import SwiftUI

/// Peek: the window over its parent, and swiping it away (#944).
/// Split from LittleWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension LittleWindowController {
    // MARK: Peek

    /// The click catcher, the Peek and its buttons, in their order above the parent's other children.
    /// None with the Peek in the browser window: they are never ordered in (PeekInWindow.swift).
    var peekWindows: [NSWindow] { isParked || PeekInWindowHost.isOn ? [] : [dim, window, controls].compactMap { $0 } }

    /// Arc's Peek: the card grows out of the link clicked in `tabID`'s page (without one, from the
    /// whole area right of the sidebar) to its own frame, its buttons riding its corner, while the
    /// page behind fades to 28 % (GitHub #204). The motion is PeekTransition's pictures on Core
    /// Animation; the real card and buttons wait at their places, invisible, and take over when it
    /// lands.
    /// `reopenedAt`: ⇧⌘T brought it back with the pointer there (screen coordinates): it grows from the pointer and
    /// closes back into it, not from a link (#944).
    func showAsPeek(fromTab tabID: UUID?, reopenedAt pointer: NSPoint? = nil) {
        guard !isParked, !closingPeek, let window, let parent = peekParent, let pw = parent.window else { return }
        // The pointer fallback can answer synchronously, before the panels are ready.
        parent.peekSource(fromTab: tabID, reopenedAt: pointer) { [weak self] source in
            DispatchQueue.main.async { self?.startPeek(from: source) }
        }
        // The backdrop can start while Chromium finds the link and prepares its first frame.
        parent.showPeekVeil(for: peekID)
        let dim = PeekDimPanel(covering: parent.peekDismissArea(), of: pw,
                               onClick: { [weak self] in self?.attemptPeekClose(.background) },
                               onScroll: { [weak self] in self?.peekScrolled($0) })
        self.dim = dim
        (window as? LittleWindow)?.onCardChange = { [weak self] in self?.syncPeekShadow(); self?.syncPermissionCard() }
        hostPeekPanel(dim, in: pw)
        hostPeekPanel(window, in: pw)
        syncBarFocusWatch()
        attachPeekPanel(dim, to: pw)
        if !PeekInWindowHost.isOn { dim.orderFront(nil) }
        // Arc's Peek of an easel (Library ▸ Easels, 8 Nov 2026): no toolbar, the canvas on #0B0B0B,
        // and only ✕ and ⤢ beside it.
        let easel = browser as? EaselBrowser
        easel?.usePeekLook()
        // The card's page under its own bar, or under one that floats (#493), or under none with the
        // address in the sidebar (#648).
        syncPeekBar()
        syncFloatingBar()
        var buttons: [PeekControlsPanel.Button] = [
            .init(control: .close, symbol: "xmark", help: L10n.tr("Close (⌘W)")) { [weak self] in self?.attemptPeekClose(.closeButton) },
            .init(control: .expand, symbol: "arrow.up.left.and.arrow.down.right", help: L10n.tr("Expand (⌘O)")) { [weak self] in
                self?.expandPeek(commandClick: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            },
        ]
        if easel == nil, !fromLibrary {
            buttons.append(.init(control: .addToSplit, symbol: "square.split.2x1", help: L10n.tr("Add To Split")) { [weak self] in self?.promoteToSplit() })
        }
        let controls = PeekControlsPanel(buttons: buttons)
        self.controls = controls
        hostPeekPanel(controls, in: pw)
        controls.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
        controls.alphaValue = 0
        window.alphaValue = 0
        window.setFrame(parent.peekFrame(), display: false)
        shell.layoutSubtreeIfNeeded()
        attachPeekPanel(window, to: pw)
        attachPeekPanel(controls, to: pw)
        parent.peekWindowsAttached()
        pw.makeMain()
        if !PeekInWindowHost.isOn { controls.orderFront(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        openingPeek = true
        // The sidebar's address field takes the Peek's page (#648).
        parent.syncPeekAddress()
        // Hidden, not transparent: Chromium sets its page window's alpha back to 1 as it shows it.
        for w in pageWindows { w.contentView?.isHidden = true }
        if hasPage || isPopupHost { focusPage() } else { openCommandBar() }
    }

    private func startPeek(from source: PeekSource?) {
        guard let parent = peekParent, let pw = parent.window, let window, let controls, openingPeek, !isParked, !closingPeek else { return }
        peekSource = source
        let t = PeekTransition(over: pw, card: pw.convertFromScreen(window.frame), cardImage: PeekTransition.picture(of: shell),
                               column: pw.convertFromScreen(controls.frame), columnImage: controls.content.flatMap { PeekTransition.picture(of: $0) },
                               source: source?.rect ?? pw.convertFromScreen(parent.peekArea()))
        transition = t
        if let browser, browser.hasCommittedDocument, !browser.showsPageLoading { refreshOpeningPeek() }
        landPeek(t)
    }

    /// The card's shadow where the card is while it shows, none while it doesn't (#2005): its pictures carry their own
    /// as it opens, closes or follows a swipe, while the card itself waits unseen.
    func syncPeekShadow() {
        guard let window, let dim else { return }
        dim.castShadow(of: window.alphaValue > 0 ? window.frame : nil)
    }

    func refreshOpeningPeek() {
        guard let browser, let transition, !closingPeek else { return }
        browser.captureScreenshot(params: PeekLayout.screenshotParams) { [weak self, weak transition] result, _ in
            guard let page = PeekSource.image(fromScreenshot: result) else { return }
            DispatchQueue.main.async {
                guard let self, let transition, self.transition === transition, self.openingPeek, !self.isParked, !self.closingPeek,
                      let image = PeekTransition.picture(of: self.shell, page: page, pageRect: self.shell.page.frame) else { return }
                transition.updateOpeningCard(image)
            }
        }
    }

    func landPeek(_ t: PeekTransition) {
        t.open { [weak self, weak t] in
            guard let self, let window = self.window, self.transition === t, !self.isParked, !self.closingPeek else { return }
            CraLog.note("peek lands")
            self.openingPeek = false
            window.alphaValue = 1
            for w in self.pageWindows { w.contentView?.isHidden = false }
            self.controls?.alphaValue = 1
            // The real card is on screen a frame later; the picture goes after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                t?.remove()
                if self.transition === t { self.transition = nil }
            }
        }
    }

    /// Another tab came on screen in the window (#242): Arc keeps a Peek per tab
    /// (`modalByWindowContent`), so it waits out of sight, its page as it was, until its tab is
    /// back (PeekPresence). The page behind comes back at once, as the tab switch is.
    func parkPeek() {
        guard isPeek, !isParked, !closingPeek, let window, let parent = peekParent else { return }
        isParked = true
        browser?.endCaptureFreeze()
        closeCapture()
        openingPeek = false
        transition?.remove()
        transition = nil
        endSwipe()
        tooltipTimer?.invalidate(); hideTooltip()
        closePopup()
        closeExtensions()
        commandBar.close()
        finder.close()
        // The card goes see-through, and the preview's panel with it would not.
        madeLinkPreview?.show("")
        for w in [dim, controls].compactMap({ $0 }) {
            detachPeekPanel(w)
            if !PeekInWindowHost.isOn { w.orderOut(nil) }
        }
        parent.takeKeysBack(from: (window as? LittleWindow)?.host)
        // The card and its page window stay ordered in, invisible and letting clicks through to the
        // tab under them: ordered out and back, Chromium scrolled the page to the top, and the
        // reporter comes back for the next link where they left it. The page hidden, not
        // transparent: Chromium sets its window's alpha back.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        (window as? LittleWindow)?.isParked = true
        // A page in the card itself has no window to hide, and see-through it kept drawing: hidden, it stops, as a
        // background tab's does. The area around it, not its own view, which ⌘H hides and shows (appHiddenChanged).
        shell.page.isHidden = true
        for w in pageWindows {
            w.contentView?.isHidden = true
            w.ignoresMouseEvents = true
        }
        parent.parkPeekVeil(for: peekID)
        // The keyboard goes back to the window (also in the background, where actions follow the key window).
        if let pw = parent.window { if NSApp.isActive { pw.makeKeyAndOrderFront(nil) } else { pw.makeKey() } }
        parent.currentBrowser?.setFocused(true)
    }

    /// Its tab is on screen again: the Peek is back where it was, over the page faded behind it.
    func unparkPeek() {
        guard isParked, let window, let parent = peekParent, let pw = parent.window else { return }
        isParked = false
        // Before the card is seen: a permission card waiting for that points at the page.
        shell.page.isHidden = false
        // Parked while it was still opening: it lands now, without the motion.
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        (window as? LittleWindow)?.isParked = false
        for w in pageWindows {
            w.contentView?.isHidden = false
            w.alphaValue = 1
            w.ignoresMouseEvents = false
        }
        controls?.alphaValue = 1
        // The click catcher under the card, the buttons over it, all above the window's other children.
        if !PeekInWindowHost.isOn { window.parent?.removeChildWindow(window) }
        for w in [dim, window, controls].compactMap({ $0 }) {
            attachPeekPanel(w, to: pw)
            if !PeekInWindowHost.isOn { w.orderFront(nil) }
        }
        parent.peekWindowsAttached()
        repositionPeek()
        rejoinPage()
        if NSApp.isActive { window.makeKeyAndOrderFront(nil) }
        if hasPage || isPopupHost { focusPage() }
        parent.showPeekVeil(for: peekID, animated: false)
        parent.syncPeekAddress()
    }

    /// The tab the Peek waits on is gone (#242): the Peek goes with it, unseen and not offered
    /// back by ⇧⌘T, which reopens the tab.
    func dropPeek() {
        guard isPeek, let window, !closingPeek else { return }
        closingPeek = true
        closeCapture()
        transition?.remove()
        transition = nil
        guard windowShouldClose(window) else { return }
        window.close()
    }

    func repositionPeek() {
        guard let window, let parent = peekParent, let pw = parent.window, !closingPeek else { return }
        dim?.reposition(covering: parent.peekDismissArea(), of: pw)
        window.setFrame(parent.peekFrame(), display: true)
        controls?.place(parent.peekButtonFrames(), theme: parent.focusedSpace.theme)
    }

    /// Arc closes a Peek the way it opened, backwards: into the link it came from, where the page
    /// has it now (out to the whole area, fading, without one), as the page behind comes back. A
    /// picture of the card with its page (Chromium's own screenshot, waited for at most 80 ms)
    /// takes over from the real one. Expand and Add To Split don't animate.
    func closePeekAnimated(then finish: @escaping () -> Void) {
        guard let window, let parent = peekParent, let pw = parent.window else { finish(); return }
        let neverShown = openingPeek && transition == nil
        closingPeek = true
        // The card's picture takes over and fades, and the preview's panel above it would stay, as would the address bar.
        madeLinkPreview?.show("")
        commandBarGoesWithWindow()
        closeCapture()
        let swiped: PeekTransition?
        if case .following(let t) = swipeLook {
            swiped = t
        } else {
            swiped = nil
            transition?.remove()
        }
        let swipeAnswer = swipeCloseAnswer
        endSwipe()
        transition = swiped
        // Closed while it was still finding its link: it goes without having been seen.
        parent.hidePeekVeil(for: peekID)
        if neverShown { finish(); return }
        var started = false
        var shot: CGImage??
        // A tracked swipe has already started looking up its link. The stored position is the
        // fallback if that lookup is still pending when the fingers lift.
        var linkNow: PeekLayout.SourceAnswer? = peekSource.map { $0.fromLink ? swipeAnswer : .found($0.rect) } ?? .gone
        let start: (CGImage?) -> Void = { [weak self] page in
            guard let self, !started else { return }
            started = true
            self.closingPicture = swiped?.pagePicture ?? page
            let card = pw.convertFromScreen(window.frame)
            let pageRect = self.shell.page.frame
            // Into the link where the page has it now; where it was when Chromium is late or its
            // script fails; out to the whole area, fading, only when it's gone (#682).
            let area = pw.convertFromScreen(parent.peekArea())
            let back = PeekLayout.closeTarget(linkNow ?? .noAnswer, stored: self.peekSource?.rect ?? area, area: area)
            let how: String = switch linkNow ?? .noAnswer {
            case _ where self.peekSource == nil: "out to the area (it opened from there)"
            case _ where self.peekSource?.fromLink == false: "back into the place it grew from"
            case .found: "into the link where it is now"
            case .noAnswer: "into the link where it was (no answer)"
            case .gone: "out to the area (the link is gone)"
            }
            let t = swiped ?? PeekTransition(over: pw, card: card,
                                            cardImage: PeekTransition.picture(of: self.shell, page: page, pageRect: pageRect),
                                            column: self.controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                            columnImage: self.controls?.content.flatMap { PeekTransition.picture(of: $0) },
                                            source: card)
            self.transition = t
            let runs = t.close(to: back) {
                finish()
                t.remove()
            }
            // How long the motion runs: Arc's 0.16 s, or eased on from where a swipe left the card (#1757).
            CraLog.note("peek closes \(how)\(swiped == nil ? "" : " from the swipe") in \(String(format: "%.2f", runs)) s")
            if swiped == nil {
                DispatchQueue.main.async { self.showRealCard(false) }
            }
        }
        let ready: (Bool) -> Void = { timedOut in
            guard !started, timedOut || (shot != nil && linkNow != nil) else { return }
            start(shot ?? nil)
        }
        if swiped != nil { start(nil); return }
        if let source = peekSource, source.fromLink {
            parent.peekSourceAgain(source) { answer in
                if linkNow == nil { linkNow = answer }
                ready(false)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { ready(true) }
        guard let b = browser, hasPage,
              PageCaptureReadiness.explicitProblem(isCreated: b.isCreated, isClosed: b.isClosed,
                                                   hasCommittedLoad: b.hasCommittedLoad,
                                                   hasCommittedDocument: b.hasCommittedDocument) == nil else {
            shot = .some(nil); ready(false); return
        }
        b.captureScreenshot(params: PeekLayout.screenshotParams) { result, _ in
            let image = PeekSource.image(fromScreenshot: result)
            DispatchQueue.main.async {
                if shot == nil { shot = .some(image) }
                ready(false)
            }
        }
    }

    // MARK: Swipe to dismiss (#944)

    /// Two fingers on the page around the card (PeekDimPanel). Arc tracks the swipe as AppKit's swipe tracking
    /// does, so only with System Settings' "Swipe between pages" on two fingers, as Chromium's history swipe.
    private func peekScrolled(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return }
        peekSwipe(event.phase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, inverted: event.isDirectionInvertedFromDevice,
                  at: debugSwipeClock ?? event.timestamp)
    }

    private func peekSwipe(_ phase: NSEvent.Phase, dx: CGFloat, dy: CGFloat, inverted: Bool, at time: TimeInterval) {
        guard isPeek, !closingPeek, !openingPeek, !isParked else { return }
        if case .settling = swipeLook { return }
        switch phase {
        case .mayBegin:
            swipe.begin()
        case .began:
            swipe.begin()
            if swipe.move(dx: dx, dy: dy, inverted: inverted, at: time) { followSwipe() }
        case .changed:
            if swipe.move(dx: dx, dy: dy, inverted: inverted, at: time) { followSwipe() }
            // Arc taps the trackpad as a swipe moving right crosses the line past which letting go closes it (#1826).
            if swipe.crossedClose {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                CraLog.note("peek swipe haptic at \(String(format: "%.0f", swipe.travelX)) pt")
            }
        case .ended, .cancelled:
            let speed = swipe.speed(at: time), travel = swipe.travelX
            guard let outcome = swipe.end(at: time, cancelled: phase == .cancelled) else { return }
            CraLog.note("peek swipe let go at \(String(format: "%.0f", travel)) pt \(String(format: "%+.0f", speed)) pt/s tug=\(String(format: "%.1f", swipe.tug)): \(outcome == .close ? "closes" : "settles back")")
            switch outcome {
            case .close:
                attemptPeekClose(.swipe)
                // A Peek on a call asks first (#425): the card goes back meanwhile.
                if !closingPeek { settleSwipe(from: swipe.tug) }
            case .settle:
                settleSwipe(from: swipe.tug)
            }
        default:
            break
        }
    }

    /// The card's picture where the fingers have it. The first move makes the picture (the page's own
    /// screenshot, as a close does, at most 80 ms): it takes over from the real card, which can't scale.
    private func followSwipe() {
        switch swipeLook {
        case .following(let t):
            t.follow(swipeMoment(swipe.tug))
        case .picturing, .settling:
            break
        case .none:
            makeSwipePicture()
        }
    }

    /// The card and its buttons at `progress`, in the browser window's coordinates.
    private func swipeMoment(_ tug: CGFloat) -> PeekLayout.Moment {
        guard let window, let pw = peekParent?.window else { return .init(frame: .zero, sourceOpacity: 0, buttonsOpacity: 1) }
        return PeekSwipe.moment(card: pw.convertFromScreen(window.frame), column: controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                tug: tug)
    }

    private func makeSwipePicture() {
        guard let window, let parent = peekParent, let pw = parent.window else { return }
        let request = UUID()
        swipeLook = .picturing(request)
        swipeCloseAnswer = nil
        // The card's picture follows the fingers, and the preview's panel would stay where the card was.
        madeLinkPreview?.show("")
        if let source = peekSource, source.fromLink {
            parent.peekSourceAgain(source) { [weak self] answer in
                guard let self, !self.closingPeek else { return }
                if case .picturing(let pending) = self.swipeLook, pending == request { self.swipeCloseAnswer = answer }
                if case .following(let picture) = self.swipeLook, picture.swipeRequest == request {
                    self.swipeCloseAnswer = answer
                }
            }
        }
        var made = false
        let make: (CGImage?) -> Void = { [weak self] page in
            guard let self, !made else { return }
            made = true
            guard case .picturing(let pending) = self.swipeLook, pending == request,
                  !self.closingPeek, !self.isParked else { return }
            // Let go before the picture was ready, and not closing: nothing to show.
            guard self.swipe.state == .tracking else { self.swipeLook = .none; return }
            let card = pw.convertFromScreen(window.frame)
            let t = PeekTransition(over: pw, card: card,
                                   cardImage: PeekTransition.picture(of: self.shell, page: page, pageRect: self.shell.page.frame),
                                   column: self.controls.map { pw.convertFromScreen($0.frame) } ?? .zero,
                                   columnImage: self.controls?.content.flatMap { PeekTransition.picture(of: $0) },
                                   source: card)
            t.pagePicture = page
            t.swipeRequest = request
            self.transition = t
            // Put the picture over the real card at the same coordinates before either moves.
            t.follow(self.swipeMoment(0))
            DispatchQueue.main.asyncAfter(deadline: .now() + PeekTransition.lead) { [weak self, weak t] in
                guard let self, let t, self.transition === t,
                      case .picturing(let pending) = self.swipeLook, pending == request else { return }
                self.showRealCard(false)
                self.swipeLook = .following(t)
                t.follow(self.swipeMoment(self.swipe.tug))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { make(nil) }
        guard let b = browser, hasPage,
              PageCaptureReadiness.explicitProblem(isCreated: b.isCreated, isClosed: b.isClosed,
                                                   hasCommittedLoad: b.hasCommittedLoad,
                                                   hasCommittedDocument: b.hasCommittedDocument) == nil else {
            make(nil); return
        }
        b.captureScreenshot(params: PeekLayout.screenshotParams) { result, _ in
            let image = PeekSource.image(fromScreenshot: result)
            DispatchQueue.main.async { make(image) }
        }
    }

    /// The real card, its page and its buttons, shown or left invisible under a swipe's picture.
    private func showRealCard(_ shown: Bool) {
        let alpha: CGFloat = shown ? 1 : 0
        window?.alphaValue = alpha
        for w in pageWindows { w.alphaValue = alpha }
        controls?.alphaValue = alpha
    }

    /// Back to its place from `tug` (Arc's 0.19 s ease-out), then the real card takes over again.
    private func settleSwipe(from tug: CGFloat) {
        guard case .following(let t) = swipeLook else {
            if case .picturing = swipeLook { transition?.remove(); transition = nil }
            endSwipe()
            return
        }
        swipeLook = .settling
        t.settle(from: tug) { [weak self, weak t] in
            guard let self, case .settling = self.swipeLook else { return }
            self.showRealCard(true)
            self.swipeLook = .none
            // The real card is on screen a frame later; the picture goes after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                t?.remove()
                if self.transition === t { self.transition = nil }
            }
        }
    }

    /// The swipe is over however it went (the Peek parked or closed under it).
    private func endSwipe() {
        swipe = PeekSwipe()
        swipeLook = .none
        swipeCloseAnswer = nil
    }

    /// `cra://debug?peekSwipe=…`: a two-finger swipe over the page around the card, `points` sideways in 10 pt
    /// steps, made of the scroll events a trackpad sends and handed to the click catcher as the window server
    /// hands them (#944). `begin`: the fingers touch first; `lift`: they let go at the end.
    /// `speed` points a second for the steps, and `rest` seconds still before the fingers lift: the events carry
    /// those times (debugSwipeClock), as a trackpad's would.
    func debugSwipe(_ label: String, fingersRight: Bool, points: CGFloat, begin: Bool, lift: Bool, speed: CGFloat = 600, rest: Double = 0) {
        guard let dim else { CraLog.note("peek swipe \(label): no Peek"); return }
        let at = NSPoint(x: dim.frame.minX + 30, y: dim.frame.midY)
        func event(_ phase: CGScrollPhase, dx: CGFloat) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(dx), wheel3: 0) else { return nil }
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: Double(dx))
            cg.location = CGPoint(x: at.x, y: (NSScreen.screens.first?.frame.height ?? 0) - at.y)
            return NSEvent(cgEvent: cg)
        }
        // The fingers' direction: the deltas follow the device's scroll direction setting.
        let inverted = event(.began, dx: 0)?.isDirectionInvertedFromDevice ?? true
        let step: CGFloat = 10 * (fingersRight == inverted ? 1 : -1)
        let events = (begin ? [event(.began, dx: 0)] : []) + (0..<Int(points / 10)).map { _ in event(.changed, dx: step) }
            + (lift ? [event(.ended, dx: 0)] : [])
        // Never behind an earlier command's last step; real events go back to their own times after.
        var clock = max(debugSwipeLast, ProcessInfo.processInfo.systemUptime)
        let stepTime = Double(10 / max(speed, 1))
        for e in events.compactMap({ $0 }) {
            if e.phase == .changed { clock += stepTime } else if e.phase == .ended { clock += rest }
            debugSwipeClock = clock
            dim.scroll(e)
        }
        debugSwipeClock = nil
        debugSwipeLast = clock
        CraLog.note("peek swipe \(label): \(swipeReadout()) pages=\(NSEvent.isSwipeTrackingFromScrollEventsEnabled ? 1 : 0)")
    }

    /// The swipe as it is: whether the card follows the fingers, how far, and where the picture has the card and
    /// its buttons against their places (scale, centre and column moves in points, y up).
    func swipeReadout() -> String {
        let look: String
        switch swipeLook {
        case .none: look = "none"
        case .picturing: look = "picturing"
        case .settling: look = "settling"
        case .following(let t):
            if let m = t.swipeMoment, let window, let pw = peekParent?.window {
                let card = pw.convertFromScreen(window.frame)
                let column = controls.map { pw.convertFromScreen($0.frame) } ?? .zero
                look = String(format: "following scale=%.3f dx=%+.1f dy=%+.1f column=%+.1f,%+.1f", m.frame.width / max(card.width, 1),
                              m.frame.midX - card.midX, m.frame.midY - card.midY,
                              (m.column ?? column).minX - column.minX, (m.column ?? column).maxY - column.maxY)
            } else {
                look = "following"
            }
        }
        return "state=\(swipe.state) travel=\(String(format: "%.0f", swipe.travelX)) tug=\(String(format: "%.1f", swipe.tug)) look=\(look) card=\(window.map { $0.alphaValue > 0 ? "shown" : "hidden" } ?? "-") open=\(closingPeek ? 0 : 1)"
    }

    func endPeek() {
        guard isPeek, let dim else { return }
        self.dim = nil
        finder.close()
        transition?.remove()
        transition = nil
        detachPeekPanel(dim)
        if !PeekInWindowHost.isOn { dim.orderOut(nil) }
        if let controls {
            detachPeekPanel(controls)
            if !PeekInWindowHost.isOn { controls.orderOut(nil) }
            self.controls = nil
        }
        if let window {
            if !promoted { peekParent?.takeKeysBack(from: (window as? LittleWindow)?.host) }
            detachPeekPanel(window)
        }
        peekParent?.endPeekVeil(for: peekID)
        if expandsIntoTab { peekParent?.popExpandedPage() }
        // On its way out however it goes: Expand, Add to Split, the page's window.close() end it here, in
        // windowWillClose, with its window still visible. Unmarked, it stayed the Peek in front, and the
        // sidebar's address field kept its page for every tab after (#706). The flag syncs the field.
        if closingPeek { peekParent?.syncPeekAddress() } else { closingPeek = true }
        if !promoted, let pw = peekParent?.window, NSApp.isActive { pw.makeKeyAndOrderFront(nil) }
    }

    /// The Expand button: the page becomes a new tab, or with ⌘ held and Settings ▸ Links ▸ "⌘-click
    /// Expand opens in the tab" on, loads in the tab the Peek came from (PeekExpand, GitHub #380).
    func expandPeek(commandClick: Bool) {
        expandsIntoTab = true
        let source = peekSourceTab.flatMap { store.item($0) != nil ? $0 : nil }
        switch PeekExpand.target(commandClick: commandClick, hasSourceTab: source != nil, settings: store.settings) {
        case .newTab: promote(to: nil)
        case .sourceTab: if let source { loadInSourceTab(source) }
        }
    }

    /// The tab under the Peek navigates to the peeked page and the Peek goes, without its closing
    /// motion (Expand's own way out). The tab's history stays, so Back returns to where it was.
    private func loadInSourceTab(_ tabID: UUID) {
        guard hasPage, let parent = peekParent, let window else { return }
        let url = currentURL
        promoted = true  // the page lives on in the tab: not a closed Peek to reopen
        guard windowShouldClose(window) else { return }
        window.close()
        parent.loadPeekPage(url, inTab: tabID)
    }

    /// A link ⌥- or ⌥⇧⌘-clicked in the Peek: the Peek closes, and the tab under it and the link open in Split View, the
    /// link focused, as in Arc 1.178 (WindowLinkClick, #1771). A split at its pane limit says so and opens the link in a
    /// tab behind instead (SplitPaneLimit.link), as an Option-click in it does.
    func closeIntoSplit(_ url: String) {
        guard let parent = peekParent,
              let source = peekSourceTab.flatMap({ store.item($0) != nil ? $0 : nil }) ?? parent.selectedTabID else { return }
        closeWindow()
        parent.browserManagerOpenLinkInSplit(url, fromTab: source)
    }

    /// Add To Split: the peeked page becomes a tab and joins the tab under the Peek as a split
    /// pane, live as it is (Arc's openInSplit).
    func promoteToSplit() {
        guard let b = browser, hasPage, let parent = peekParent, let source = parent.selectedTabID else { return }
        guard parent.canAddPane(to: source) else {
            parent.showToast(L10n.tr("Cannot Add New Pane"))
            return
        }
        closePopup()
        commandBar.close()
        let sid = store.spaceID(ofItem: source) ?? parent.focusedSpaceID
        // Arc leaves a pinned tab where it is: the split is a new one at the top of Today, a copy
        // of the pinned tab's page beside the peeked one.
        var partner = source
        if store.isPinned(source), store.splitContaining(source) == nil, let page = store.item(source)?.tab {
            partner = store.createTab(url: page.url, title: page.savedTitle, in: sid, select: false, window: parent.windowID,
                                      container: page.containerID).id
        }
        let tab = store.createTab(url: b.currentURL, title: b.currentTitle, in: sid, select: false, window: parent.windowID,
                                  container: state.containerID)
        if let favicon, let key = FaviconKey.key(for: b.currentURL) { app.favicons.store(favicon, forKey: key, persist: !isIncognito) }
        movePage(b, to: tab.id, in: parent)
        parent.joinSplit(tab.id, with: partner)
    }
}
