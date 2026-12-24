import AppKit

/// Scripted sidebar scrolls for background test instances (cra://debug?scroll=…): the scroll view
/// under a point of the window moves a step every frame, as under a trackpad's momentum, while
/// the pointer and the front app stay put.
@MainActor
enum TestGesture {
    /// Screen scenarios can send clicks and keys to the window the user is working in.
    /// A test copy behind another app has a front window but no key window.
    /// A panel drawn in its browser window (InWindowPanel, #1927) takes its events through that window, at the same place
    /// on screen; any other window takes them itself.
    static func routed(_ window: NSWindow, _ point: NSPoint = .zero) -> (window: NSWindow, point: NSPoint) {
        guard let p = window as? InWindowPanel, p.hosted, let host = p.hostWindow else { return (window, point) }
        return (host, NSPoint(x: p.frame.minX + point.x - host.frame.minX, y: p.frame.minY + point.y - host.frame.minY))
    }

    private static func inputWindow(_ window: NSWindow) -> NSWindow {
        let window = routed(window).window
        guard ProcessInfo.processInfo.environment["CRA_TEST_INPUT_WINDOW"] == "front" else { return window }
        return NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeKey } ?? window
    }

    static func scroll(by dy: CGFloat, steps: Int, at point: NSPoint, in window: NSWindow, interval: TimeInterval = 1.0 / 120) {
        guard let root = window.contentView?.superview,
              let sv = root.hitTest(point)?.enclosingScrollView else { NSLog("Cra TestGesture: no scroll view"); return }
        for i in 1...max(1, steps) {
            DispatchQueue.main.asyncAfter(deadline: .now() + interval * Double(i)) {
                let clip = sv.contentView
                var origin = clip.bounds.origin
                origin.y += dy * (sv.documentView?.isFlipped ?? true ? 1 : -1)
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
                sv.reflectScrolledClipView(clip)
            }
        }
    }

    /// A click at a point of the window, through the app's event queue: AppKit routes it as it
    /// routes the pointer's (the window's sendEvent, first-click rules, hit testing), so a test
    /// sees what a real click there does, while the pointer and the front app stay put.
    /// `modifiers`: keys held through the click (an Option-click on a link, #298). `right`: the
    /// right button (Back's history menu, #416).
    /// `gap`: seconds between a multi-click's presses, still counted as one double-click (#1087: a slower pair).
    static func click(at point: NSPoint, in window: NSWindow, clicks: Int = 1, modifiers: NSEvent.ModifierFlags = [],
                      right: Bool = false, gap: TimeInterval = 0) {
        let (window, point) = routed(window, point)
        let target = inputWindow(window)
        // clickAt measures from the top left, even when the front window is a different height.
        let location = NSPoint(x: point.x, y: point.y + (target.frame.height - window.frame.height))
        let (down, up): (NSEvent.EventType, NSEvent.EventType) = right ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
        // A double-click is two presses, the second with clickCount 2, as AppKit counts them.
        func press(_ count: Int) {
            for (type, pressure) in [(down, Float(1)), (up, 0)] {
                guard let e = NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: count,
                                                 pressure: pressure) else { return }
                post(e)
            }
        }
        for count in 1...max(clicks, 1) {
            if gap > 0, count > 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(count - 1)) { press(count) }
            } else {
                press(count)
            }
        }
    }

    /// The times of the presses posted here (the last few), so a click a test made is never taken for the one that
    /// brought Cra forward: AppKit activates a background copy on the posted press, after its timestamp, which #1015's
    /// rule reads as a click from behind another app, and the sidebar row ignored it (every scenario's plain click on a
    /// row since 010a5712b).
    private static var postedPresses: [TimeInterval] = []

    /// Whether `event` is a press posted here, not the pointer's.
    /// Within a microsecond: the queue hands the event back on the window server's nanosecond clock.
    static func posted(_ event: NSEvent) -> Bool { postedPresses.contains { abs($0 - event.timestamp) < 1e-6 } }

    static func post(_ e: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type) {
            postedPresses.append(e.timestamp)
            if postedPresses.count > 16 { postedPresses.removeFirst() }
        }
        NSApp.postEvent(e, atStart: false)
    }

    /// One left-button event at a point of the window, through the app's event queue: a press held
    /// (`.leftMouseDown`) or let go (`.leftMouseUp`), as the pointer's.
    static func button(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        let (window, point) = routed(window, point)
        guard let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                         pressure: type == .leftMouseDown ? 1 : 0) else { return }
        post(e)
    }

    /// A left-button press at a point of the window, moved by `delta` in `steps` drags and released
    /// there, through the app's event queue as `click`'s are: the view under the press gets the
    /// drags, as the pointer's would (a drag on the sidebar's empty space, #547).
    static func drag(from point: NSPoint, by delta: NSPoint, steps: Int = 4, in window: NSWindow) {
        let (window, point) = routed(window, point)
        let steps = max(steps, 1)
        var events: [(NSEvent.EventType, NSPoint, Float)] = [(.leftMouseDown, point, 1)]
        for i in 1...steps {
            let f = CGFloat(i) / CGFloat(steps)
            events.append((.leftMouseDragged, NSPoint(x: point.x + delta.x * f, y: point.y + delta.y * f), 1))
        }
        events.append((.leftMouseUp, NSPoint(x: point.x + delta.x, y: point.y + delta.y), 0))
        for (type, at, pressure) in events {
            guard let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                             pressure: pressure) else { return }
            post(e)
        }
    }

    /// A middle click (button 2) at a point of the window, through the app's event queue: the window's
    /// event monitors and the view under it get it as they get the mouse's.
    static func middleClick(at point: NSPoint, in window: NSWindow) {
        let (window, point) = routed(window, point)
        for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
            guard let cg = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .otherMouseDown ? 1 : 0)?.cgEvent else { continue }
            cg.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            guard let e = NSEvent(cgEvent: cg) else { continue }
            // Where the event goes once it is a CGEvent and back: Nightly's runner opened no link with it while this Mac
            // does (split-middle-click-pane), so the readout says which window and point AppKit routes it to.
            if type == .otherMouseDown {
                let target = NSApp.window(withWindowNumber: e.windowNumber)
                let hit = target?.contentView?.superview?.hitTest(e.locationInWindow).map { String(describing: Swift.type(of: $0)) } ?? "nothing"
                CraLog.note("middle click event: window \(e.windowNumber) (asked \(window.windowNumber)) at \(Int(e.locationInWindow.x)),\(Int(e.locationInWindow.y)) (asked \(Int(point.x)),\(Int(point.y))) button \(e.buttonNumber), hits \(hit); screen point \(Int(cg.location.x)),\(Int(cg.location.y))")
            }
            post(e)
        }
    }

    /// An other-button release at a point of the window, as the window's event monitors see it
    /// (its button number is AppKit's, not the one a test means).
    static func otherMouseUp(at point: NSPoint, in window: NSWindow) -> NSEvent? {
        NSEvent.mouseEvent(with: .otherMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
    }

    /// A key press through the app's event queue, routed as the keyboard's are (key equivalents,
    /// the page, then Cra's own keys), with the characters a layout gives: the test picks the
    /// layout's characters while the menu bar's key equivalents follow the selected one.
    /// Modifier keys now held (empty: all let go), as the flagsChanged event a key press or release
    /// posts, through the app's event queue so local monitors see it (#689).
    static func flags(_ modifiers: NSEvent.ModifierFlags, in window: NSWindow) {
        guard let e = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: modifiers,
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                       keyCode: 56) else { return }
        NSApp.postEvent(e, atStart: false)
    }

    /// A modifier key let go or pressed: the flagsChanged event the window server sends then, through the app's
    /// event queue (its local monitors see it), with `flags` the modifiers still down.
    static func flagsChanged(_ flags: CGEventFlags) {
        guard let cg = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: flags.contains(.maskCommand)) else { return }
        cg.type = .flagsChanged
        cg.flags = flags
        guard let e = NSEvent(cgEvent: cg) else { return }
        NSApp.postEvent(e, atStart: false)
    }

    /// `fromKeyboard`: the event says the keyboard typed it (source process 0, as the window server's are), not that
    /// an app posted it, as a mouse driver does (#714). Otherwise it carries Cra's own process.
    static func asTyped(_ e: NSEvent, fromKeyboard: Bool) -> NSEvent {
        guard fromKeyboard, let c = e.cgEvent?.copy() else { return e }
        c.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        return NSEvent(cgEvent: c) ?? e
    }

    static func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, in window: NSWindow, fromKeyboard: Bool = false) {
        let target = inputWindow(window)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: target.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { return }
            NSApp.postEvent(asTyped(e, fromKeyboard: fromKeyboard), atStart: false)
        }
    }

    /// A key press handed to a page's view as CraApplication.sendEvent forwards one to the page that has
    /// the keyboard, for a background test copy, whose windows are never key: the bridge's key check before
    /// the page, the page's own handlers and the one after see it as they see a typed one (who gets a shortcut, #374).
    /// The page's view is found under `roots` (Chromium's own window when Chrome hosts the page), else
    /// it is `window`'s first responder (an embedded page that has the keyboard).
    /// `throughQueue`: posted into the application's event queue, as a typed key comes, its key monitors first (#1955).
    /// `throughApp`: through the application's sendEvent:, its key monitors first, as a typed key comes in to
    /// a page in Cra's own window (⌘Z's undo close is decided there, #1010).
    /// `label`: logs "page key <label>: page|window", whether the page's view had the key down or the window kept it. A view
    /// with a text field focused asks macOS's text input about a key first, which beeps at a command it doesn't know.
    static func pageKey(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, in roots: [NSView], window: NSWindow?,
                        fromKeyboard: Bool = false, throughApp: Bool = false, throughQueue: Bool = false, label: String? = nil,
                        pressedAgo: Double = 0) {
        func isPage(_ v: NSView) -> Bool { NSStringFromClass(type(of: v)) == "RenderWidgetHostViewCocoa" }
        func pageView(_ v: NSView) -> NSView? { isPage(v) ? v : v.subviews.lazy.compactMap(pageView).first }
        let focused = (window?.firstResponder as? NSView).flatMap { isPage($0) ? $0 : nil }
        guard let view = roots.lazy.compactMap(pageView).first ?? focused, let target = view.window else {
            NSLog("Cra TestGesture: no page view")
            return
        }
        target.makeFirstResponder(view)
        let watch = label.flatMap { _ in KeyDownWatch(view) }
        defer {
            if let label { CraLog.note("page key \(label): \(watch.map { $0.stop() ? "page" : "window" } ?? "not watched")") }
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime - pressedAgo,
                                           windowNumber: target.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { return }
            // `throughQueue`: into the app's event queue, as a typed key comes, so the app's key monitors see it on the way (#1955).
            if throughQueue { NSApp.postEvent(asTyped(e, fromKeyboard: fromKeyboard), atStart: false) }
            else if throughApp { NSApp.sendEvent(asTyped(e, fromKeyboard: fromKeyboard)) } else { target.sendEvent(asTyped(e, fromKeyboard: fromKeyboard)) }
        }
    }

    /// Whether a view's `keyDown:` runs between its making and `stop()`, which puts the view's own method back.
    @MainActor
    private final class KeyDownWatch {
        private let method: Method
        private let original: IMP
        private var heard = false

        init?(_ view: NSView) {
            let selector = #selector(NSResponder.keyDown(with:))
            guard let method = class_getInstanceMethod(type(of: view), selector) else { return nil }
            self.method = method
            original = method_getImplementation(method)
            typealias KeyDown = @convention(c) (NSView, Selector, NSEvent) -> Void
            let run = unsafeBitCast(original, to: KeyDown.self)
            let block: @convention(block) (NSView, NSEvent) -> Void = { [weak self] view, event in
                MainActor.assumeIsolated { self?.heard = true }
                run(view, selector, event)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }

        func stop() -> Bool {
            let block = method_setImplementation(method, original)
            imp_removeBlock(block)
            return heard
        }
    }

    /// A trackpad gesture's phase, as the window server numbers it (CGGesturePhase, CGScrollPhase).
    enum TrackpadPhase: Int64 {
        case began = 1, changed = 2, ended = 4, cancelled = 8, mayBegin = 128
    }

    /// A trackpad pinch on a window, its events made the way the window server makes them and
    /// routed as a trackpad's were in a probe (19 Nov 2026): the scrolls of the fingers to the view
    /// under `point` (the window's `sendEvent`), the magnify events addressed to the window through
    /// the app (`NSApp.sendEvent`, its event monitors first). The order is one a trackpad can send:
    /// two fingers touch down (a scroll and a magnify that may begin), then one magnify per step of
    /// `steps` (0.1 is 10 % apart) between its beginning and its end, and only as the fingers lift
    /// is the touch-down's scroll cancelled (#573). AppKit hands events only to a window that is
    /// ordered in.
    static func pinch(_ steps: [CGFloat], at point: NSPoint, in window: NSWindow) {
        // Events carrying a window number start in screen coordinates; AppKit converts
        // their location back into that window. The unaddressed scroll stays window-local.
        let screenPoint = window.convertPoint(toScreen: point)
        let magnify = { (phase: TrackpadPhase, m: Double) in
            if let e = trackpadMagnify(phase, by: m, at: screenPoint, to: window) { NSApp.sendEvent(e) }
        }
        trackpadScroll(.mayBegin, at: point).map(window.sendEvent)
        magnify(.mayBegin, 0)
        magnify(.began, 0)
        for m in steps { magnify(.changed, Double(m)) }
        magnify(.ended, 0)
        trackpadScroll(.cancelled, at: point).map(window.sendEvent)
    }

    /// A trackpad magnify at a point of a window: a gesture event (type 29) of the zoom kind
    /// (IOHIDEventType 8), which AppKit reads as `.magnify`. Made here it has no window, and AppKit
    /// keeps its location as is, so it is placed where `point` is in the window's coordinates.
    /// `to`: addressed to that window as the window server addresses it (the event's window).
    static func trackpadMagnify(_ phase: TrackpadPhase, by magnification: Double = 0, at point: NSPoint, to window: NSWindow? = nil) -> NSEvent? {
        guard let e = CGEvent(source: nil), let gesture = CGEventType(rawValue: 29) else { return nil }
        e.type = gesture
        e.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)                    // the gesture's kind: zoom
        e.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase.rawValue)       // its phase
        e.setDoubleValueField(CGEventField(rawValue: 113)!, value: magnification)         // its magnification
        if let window { e.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(window.windowNumber)) }   // its window
        return event(e, at: point)
    }

    /// Two fingers on the trackpad: a continuous scroll, by `dx, dy` points (none: they rest). With
    /// `momentum` (CGMomentumScrollPhase: 1 begins, 2 goes on, 3 ends) it is the scroll the trackpad
    /// sends on after a flick, which has no phase of its own.
    static func trackpadScroll(_ phase: TrackpadPhase?, dx: Double = 0, dy: Double = 0, momentum: Int64 = 0, at point: NSPoint) -> NSEvent? {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return nil }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase?.rawValue ?? 0)
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        e.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        return event(e, at: point)
    }

    private static func event(_ e: CGEvent, at point: NSPoint) -> NSEvent? {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        e.location = CGPoint(x: point.x, y: top - point.y)
        return NSEvent(cgEvent: e)
    }

    /// Opens the menu a click (or a right-click) at a point of the window would open, without
    /// the pointer: the hit view gets the mouse-down, or the nearest view with a menu(for:)
    /// pops its menu. The menu tracks until Esc or a pick, so tests read it through AX.
    static func openMenu(at point: NSPoint, in window: NSWindow, right: Bool) {
        guard let root = window.contentView?.superview, let hit = root.hitTest(point) else { NSLog("Cra TestGesture: nothing at the point"); return }
        guard let event = NSEvent.mouseEvent(with: right ? .rightMouseDown : .leftMouseDown, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        // After this command returns: the menu's tracking loop would hold it.
        DispatchQueue.main.async {
            guard right else {
                // Buttons act on the mouse-up; the ⌄'s menu has already closed by then.
                hit.mouseDown(with: event)
                if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) {
                    hit.mouseUp(with: up)
                }
                return
            }
            guard let (menu, view) = contextMenu(for: event, from: hit) else { NSLog("Cra TestGesture: no menu at the point"); return }
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }

    /// The menu a right-click at a point gets, not shown: nothing on the screen and no tracking loop.
    static func contextMenu(at point: NSPoint, in window: NSWindow) -> NSMenu? {
        guard let root = window.contentView?.superview, let hit = root.hitTest(point),
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        return contextMenu(for: event, from: hit)?.menu
    }

    private static func contextMenu(for event: NSEvent, from hit: NSView) -> (menu: NSMenu, view: NSView)? {
        var view: NSView? = hit
        while let v = view {
            if let menu = v.menu(for: event) { return (menu, v) }
            view = v.superview
        }
        return nil
    }
}
