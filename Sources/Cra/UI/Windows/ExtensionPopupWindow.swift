import AppKit
import CraEngine

/// Arc's BrowserExtensionWindow: an extension's popup in a small titled window under the
/// toolbar (close button only, transparent title bar) that can be dragged away, after
/// which Arc keeps its place (`userHasMovedWindow`, `.browserExtensionWindowAutosaveFrame`).
///
/// Cra keeps Chrome's own popup (its page stays a real extension popup: activeTab, the
/// tab it fills into) and puts a frame window around it. Chrome's bubble becomes the
/// frame's child, so it moves with it. The frame never becomes key: Chrome closes a popup
/// as soon as it loses focus, and a click on the title bar would otherwise take it.
@MainActor
final class ExtensionPopupWindow: NSWindow {
    /// Chrome's bubble draws a transparent margin around the page.
    static let bubbleInset: CGFloat = 7
    /// Arc's 34 pt, taller than AppKit's (#944).
    static let titleBarHeight = ExtensionPopupFrame.titleBarHeight
    /// Where the user dragged a popup to, relative to its anchor, kept across updates. (Cra ≤ 0.1.17 kept an
    /// absolute screen point under "extensionPopupWindowTopLeft"; that one is dropped. 0.1.52 kept it under
    /// "extensionPopupWindowDragOffset" and dropped older ones; that key is moved back.)
    private static let savedOffsetKey = "extensionPopupWindowOffset"
    private static let interimKey = "extensionPopupWindowDragOffset"
    /// A test instance (CRA_DATA_DIR) keeps it in a file in its own data folder, as Picture in Picture's
    /// placement: test copies share the app's defaults, so a run read the place the user dragged popups to
    /// (and a test's drag moved the user's popups).
    private static let testFile = ProcessInfo.processInfo.environment["CRA_DATA_DIR"]
        .map { URL(fileURLWithPath: $0).appendingPathComponent("extension-popup-offset.txt") }

    /// Posted when Cra told a Chrome window it gained or lost focus (ChromiumPageFocus): Chrome then orders that
    /// window's children, and takes a popup's bubble back from its frame (#786).
    static let chromeFocusMayHaveChanged = Notification.Name("craChromeFocusMayHaveChanged")
    /// Posted when a popup shows or goes: the window under it draws inactive while it has the keys (#2130). Chrome
    /// gives its bubble the keys before Cra frames it, so the key change alone came before the popup counted.
    static let shownChanged = Notification.Name("craExtensionPopupShownChanged")

    /// How popups show: Arc's titled window, or a popover attached to the button (Settings ▸ Extensions ▸ Popups,
    /// #1379). Read when a popup opens; the app points it at its settings.
    static var style: () -> ExtensionPopupStyle = { .window }
    /// Called once a popup has finished closing, with the window it hung from and why it closed, so a Peek still in
    /// front on that window can take keyboard focus back (#2304).
    static var onDismiss: ((NSWindow?, ExtensionPopupFocus.CloseCause) -> Void)?
    /// Whether either a native Chrome popup or Cra's fallback page window is currently open.
    static var isAnyShown: Bool { current?.bubble != nil || ExtensionPageWindow.shown != nil }

    private static var current: ExtensionPopupWindow?
    /// When the mouse-down that closed the last popup happened (event time), if one did.
    private static var closingClick: TimeInterval?

    private weak var bubble: NSWindow?
    /// The window this popup hung from (`parent` before `dismiss` detaches it, #2304).
    private weak var hostWindow: NSWindow?
    /// The point (screen) the popup hangs from: its top right under its button, or its top left at the window's corner
    /// when no button opened it (`edge`, ExtensionPopupCorner, #1703).
    private var anchor = NSPoint.zero
    private var edge = ExtensionPopupCorner.Edge.topRight
    /// The extension whose popup this is, when Cra knows it (#1654).
    private var extensionID: String?
    /// The profile its action ran in, when Cra ran it: a shared extension has a popup per profile (#1430).
    private var profile: String?
    /// Where the user dragged the frame, from hanging right under the anchor.
    private var offset = NSPoint.zero
    /// The frame's top-left when a title-bar drag began, and the pointer then.
    private var dragStart = NSPoint.zero
    private var dragPointer = NSPoint.zero
    /// The pointer (screen) and whether the left button is down, as the hardware has them; a test stands in.
    static var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    static var leftButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    private var observers: [NSObjectProtocol] = []
    /// The Space-change observer, on the workspace's own notification center.
    private var workspaceObserver: NSObjectProtocol?
    private var clickMonitor: Any?
    private var placing = false
    /// A title-bar drag is under way (willMove is only posted for those, not when the main
    /// window carries this child along).
    private var dragging = false
    /// The title-bar drag is Cra's own (dragTitleBar), not one macOS runs.
    private var ownDrag = false
    /// The traffic lights Cra draws in place of AppKit's.
    private(set) var lights: [NSView] = []
    /// The mask on the layer Chrome draws the popup in, rounding the page's bottom corners.
    private let pageMask = CAShapeLayer()

    /// Arc's titled window, or a popover with an arrow at the button (#1379).
    private let style: ExtensionPopupStyle
    /// The popover's ground and arrow; nil for Arc's window.
    private let popoverBackground: ExtensionPopoverBackground?
    /// Where the popover's arrow points (screen), nil for Arc's window.
    private var popoverTip: NSPoint?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private init(style: ExtensionPopupStyle) {
        self.style = style
        popoverBackground = style == .popover ? ExtensionPopoverBackground() : nil
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                   styleMask: style == .popover ? [.borderless] : [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        if let popoverBackground {
            // A popover: no title bar or lights, its outline drawn by its background, and it stays where it opened.
            isReleasedWhenClosed = false
            animationBehavior = .none
            collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            isMovable = false
            contentView = popoverBackground
            return
        }
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        // The frame is never key, so AppKit would draw all three buttons inactive (grey).
        // Arc shows a live red close button next to two disabled ones: draw those, where and
        // as large as Arc has them in its taller title bar (#944), pinned to the top left.
        for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let button = standardWindowButton(kind), let superview = button.superview else { continue }
            let light = TrafficLight(close: kind == .closeButton) { [weak self] in self?.performClose(nil) }
            let centre = ExtensionPopupFrame.lightCentre(index)
            let side = ExtensionPopupFrame.lightDiameter + 2
            let fromTop = superview.convert(NSPoint(x: 0, y: superview.isFlipped ? 0 : superview.bounds.height), to: nil)
            let top = frame.height - fromTop.y   // the superview's top, down from the window's
            let y = superview.isFlipped ? centre.y - top - side / 2 : superview.bounds.height - (centre.y - top) - side / 2
            light.frame = NSRect(x: centre.x - side / 2 - superview.convert(NSPoint.zero, to: nil).x, y: y, width: side, height: side)
            light.autoresizingMask = superview.isFlipped ? [.maxXMargin, .maxYMargin] : [.maxXMargin, .minYMargin]
            superview.addSubview(light)
            lights.append(light)
            button.isHidden = true
        }
    }

    /// Wraps Chrome's popup `bubble`; `anchor` is the point (screen) it hangs from, its top right (`edge`; that edge stays
    /// there as Chrome resizes the page) or its top left at the window's corner, moved by the user's last drag.
    /// `asked`: how this popup shows, nil = as the setting says (#2434).
    static func present(_ bubble: NSWindow, anchor: NSPoint, edge: ExtensionPopupCorner.Edge = .topRight,
                        style asked: ExtensionPopupStyle? = nil, extensionID: String? = nil,
                        profile: String? = nil) {
        current?.dismiss(closingBubble: false, cause: .replaced)
        let w = ExtensionPopupWindow(style: asked ?? style())
        w.bubble = bubble
        w.anchor = anchor
        w.edge = edge
        w.extensionID = extensionID
        w.profile = profile
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "extensionPopupWindowTopLeft")
        if let interim = defaults.string(forKey: interimKey) {
            if defaults.string(forKey: savedOffsetKey) == nil { defaults.set(interim, forKey: savedOffsetKey) }
            defaults.removeObject(forKey: interimKey)
        }
        // A popover stays on its button: no drag to remember.
        w.offset = w.style == .window ? savedOffset ?? .zero : .zero
        w.appearance = bubble.parent?.effectiveAppearance ?? NSApp.effectiveAppearance
        if w.style == .window { w.backgroundColor = .windowBackgroundColor }
        current = w

        // Above the page (and the main window), below the popup.
        let host = bubble.parent?.parent ?? bubble.parent
        w.hostWindow = host
        bubble.parent?.removeChildWindow(bubble)
        bubble.hasShadow = false
        w.layout()
        host?.addChildWindow(w, ordered: .above)
        w.orderFront(nil)
        w.addChildWindow(bubble, ordered: .above)
        HitchMonitor.mark("extension framed window=\(w.windowNumber) bubble=\(bubble.windowNumber) anchor=\(NSStringFromPoint(anchor)) frame=\(NSStringFromRect(w.frame))")

        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            w.observers.append(NotificationCenter.default.addObserver(forName: name, object: bubble, queue: .main) { [weak w] _ in
                MainActor.assumeIsolated { w?.layout() }
            })
        }
        w.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: bubble, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated {
                // #1498: Chrome closed its own bubble. Which window had the keys then, for a report from a signed build.
                if let w, w.bubble != nil {
                    CraLog.note("extension popup closed by Chrome: active=\(NSApp.isActive ? 1 : 0) key=\(NSApp.keyWindow.map(w.describe) ?? "none")")
                }
                w?.dismiss(closingBubble: false, cause: .chrome)
            }
        })
        // Chrome closes its popup when the popup loses focus, but only once it had focus: shown
        // while the page's own window wasn't key (the button is in Cra's sidebar, or Cra was in
        // the background) it never closed. Give it focus, and close it when another Cra window
        // takes focus. Chromium deliberately keeps extension popups open when another
        // app becomes active, so users can read their contents while working elsewhere.
        bubble.makeKey()
        NotificationCenter.default.post(name: shownChanged, object: nil)
        let shownAt = Date()
        w.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak w] note in
            MainActor.assumeIsolated {
                // The click that opened the popup can still be making its window key.
                // The popup's own DevTools (Inspect in its menu) leave it open, as in Chrome (#701), and so does its
                // page's alert, a sheet on the popup (crash-extension-popup-alert).
                guard let w, w.bubble != nil, let key = note.object as? NSWindow else { return }
                let focus = w.focus(key)
                if ExtensionPopupFocus.keepsPopup(for: focus) {
                    // #1498: what kept it, when it's a window other than the popup's own.
                    if !focus.isPopup, !focus.isChildOfPopup { CraLog.note("extension popup kept for: \(w.describe(key))") }
                    return
                }
                guard Date().timeIntervalSince(shownAt) > 0.3 else { return }
                // #1498: which window took the keys and closed it, for a report from a signed build.
                CraLog.note("extension popup closed by focus: \(w.describe(key))")
                let inHost = key === w.hostWindow || key === w.rootHostWindow
                w.dismiss(closingBubble: true, cause: .focusMoved(inHostWindow: inHost))
            }
        })
        // A click in a Cra window that doesn't take focus for it (the floating sidebar's panel becomes key
        // only when a click needs it) never reached the observer above: the popup stayed up (#531).
        // A press that closes it goes no further, as in Arc (#2130).
        w.clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak w] event in
            MainActor.assumeIsolated { w?.mouseDown(elsewhere: event) == true ? nil : event }
        }
        // Chrome takes its bubble back onto its own window whenever that window's focus, visibility or Space changes
        // (NativeWidgetNSWindowBridge::OrderChildren re-adds every child whose parent isn't it), and the bubble then
        // stops moving with the frame (#786). Take it back once Chrome is done.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didChangeOcclusionStateNotification, Self.chromeFocusMayHaveChanged] {
            w.observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak w] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { w?.keepBubble() } }
            })
        }
        w.workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                             object: nil, queue: .main) { [weak w] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { w?.keepBubble() } }
        }
        w.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willMoveNotification, object: w, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated {
                // Whatever moves the frame carries the bubble only while it is the frame's child.
                w?.keepBubble()
                // Only the user's drag of this frame's title bar (AppKit says willMove on its first
                // leftMouseDragged) starts one: not a move of the frame for any other reason (#634).
                guard let w, w.isUserGesture(NSApp.currentEvent, [.leftMouseDown, .leftMouseDragged]) else { return }
                w.dragging = true
                w.dragStart = NSPoint(x: w.frame.minX, y: w.frame.maxY)
                w.dragPointer = Self.pointer()
            }
        })
        w.observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: w, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated { w?.userMoved() }
        })
    }

    /// Chrome's bubble back in this frame if Chrome took it onto its own window (#786): there it no longer moved
    /// with the frame, so a drag left the page behind or let it trail, and a page outside its frame missed clicks.
    private var bubbleTakenBack = 0
    private func keepBubble() {
        guard let bubble, Self.current === self, isVisible, bubble.parent !== self else { return }
        bubble.parent?.removeChildWindow(bubble)
        addChildWindow(bubble, ordered: .above)
        bubbleTakenBack += 1
        HitchMonitor.mark("extension popup: bubble taken back from Chrome's window (\(bubbleTakenBack))")
    }

    /// The press that may start a title-bar drag. Cra drags the frame itself (#786): in a drag macOS runs, the page
    /// (Chrome's bubble, a child window) moved with the frame only as far as macOS carries child windows, and on macOS
    /// 27.2 it trailed behind the frame and missed the click after (MotasR, 0.1.56 to 0.1.58), though not on 26.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { keepBubble() }
        if event.type == .leftMouseDown, event.clickCount == 1, Self.leftButtonDown(), pressesTitleBar(event) {
            dragTitleBar()
            return
        }
        super.sendEvent(event)
    }

    /// The events of a title-bar drag after its press, as AppKit's own tracking takes them; a test stands in.
    static var nextDragEvent: (NSWindow) -> NSEvent? = { window in
        window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true)
    }

    /// A press on the frame's title bar that drags it, not on a traffic light.
    private func pressesTitleBar(_ event: NSEvent) -> Bool {
        guard event.window === self, isMovable else { return false }
        let titleHeight = max(Self.titleBarHeight, frame.height - contentLayoutRect.maxY)
        guard event.locationInWindow.y >= frame.height - titleHeight else { return false }
        guard let root = contentView?.superview else { return true }
        var hit = root.hitTest(root.convert(event.locationInWindow, from: nil))
        while let view = hit {
            if view is TrafficLight { return false }
            hit = view.superview
        }
        return true
    }

    /// Moves the frame with the pointer until the button comes up, and the page with it in the same step: taken back
    /// from Chrome if Chrome took it, and put under the title bar. The drop is where later popups hang (#634).
    private func dragTitleBar() {
        let startPointer = Self.pointer(), startOrigin = frame.origin
        dragging = true
        ownDrag = true
        dragStart = NSPoint(x: frame.minX, y: frame.maxY)
        dragPointer = startPointer
        defer { ownDrag = false; dragging = false }
        while let event = Self.nextDragEvent(self) {
            let p = Self.pointer()
            var target = NSRect(origin: NSPoint(x: startOrigin.x + p.x - startPointer.x, y: startOrigin.y + p.y - startPointer.y),
                                size: frame.size)
            // As a drag macOS runs keeps the title bar below the menu bar.
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) { target = constrainFrameRect(target, to: screen) }
            keepBubble()
            // One screen update for both windows, so no frame shows the frame moved and the page not yet.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                if frame.origin != target.origin { setFrameOrigin(target.origin) }
                pinBubbleInFrame()
            }
            if event.type == .leftMouseUp { break }
        }
        keepDrop()
    }

    /// Sizes the frame to the popup page and puts the bubble in it (Chrome re-anchors the
    /// bubble to its hidden toolbar whenever the page resizes).
    private func layout() {
        guard let bubble, !placing else { return }
        keepBubble()
        if style == .popover { return layoutPopover(bubble) }
        // Cra's own drag places the frame until its drop, the button already up on its last step (#786).
        if ownDrag {
            pinBubbleInFrame()
            return
        }
        // While the title bar is dragged AppKit carries the bubble along; afterwards the
        // frame stays where it was dropped.
        if dragging {
            // Through the drop too: the frame's own didMove comes on the leftMouseUp, maybe after the bubble's.
            // The frame stays where the pointer has it, but a bubble Chrome moved (it re-anchors it whenever the page
            // resizes) goes straight back under its title bar: left where Chrome put it, the page trailed behind its
            // frame until the drop and missed clicks (#786, 0.1.57).
            if Self.leftButtonDown() || isUserGesture(NSApp.currentEvent, [.leftMouseDragged, .leftMouseUp]) {
                pinBubbleInFrame()
                return
            }
            // The button is up: where the pointer took the frame is where the user dropped it (#664).
            if followsPointer() { keepDrop() }
            dragging = false
        }
        placing = true
        defer { placing = false }
        let inset = Self.bubbleInset
        // The page starts right under AppKit's title bar, which is taller than 28 pt on
        // macOS 26 (32 pt). With 28 Chrome's window, which takes clicks in its transparent
        // margin too, covered the bottom of the close button.
        let titleHeight = max(Self.titleBarHeight, frame.height - contentLayoutRect.maxY)
        // Where the page is in Chrome's bubble, measured (the engine's margin isn't 7 pt all round, as CEF's was),
        // and the frame around it: the page 1 pt inside the frame's sides and bottom, so the window's
        // border shows, and its bottom corners rounded as the frame's are (#701).
        let page = pageRectInBubble ?? NSRect(x: inset, y: inset, width: bubble.frame.width - 2 * inset, height: bubble.frame.height - 2 * inset)
        let border = ExtensionPopupFrame.border
        let size = NSSize(width: page.width + 2 * border, height: page.height + border + titleHeight)
        // Right edge on a button's anchor whatever width the page reports (Bitwarden grows after it loads); left edge on
        // the window's corner.
        var topLeft = ExtensionPopupCorner.topLeft(anchor: anchor, edge: edge, width: size.width, offset: offset)
        if let screen = (Self.screen(at: anchor) ?? bubble.screen ?? NSScreen.main)?.visibleFrame {
            topLeft.x = min(max(topLeft.x, screen.minX + 4), screen.maxX - size.width - 4)
            topLeft.y = min(max(topLeft.y, screen.minY + size.height + 4), screen.maxY)
        }
        let frame = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        if self.frame != frame { setFrame(frame, display: true) }
        let origin = NSPoint(x: frame.minX + border - page.minX, y: frame.minY + border - page.minY)
        if bubble.frame.origin != origin { bubble.setFrameOrigin(origin) }
        roundPageCorners()
    }

    /// The popover around the page, its arrow at the button (#1379): the page fills its body, which grows as Chrome
    /// resizes the page, centred under the arrow.
    private func layoutPopover(_ bubble: NSWindow) {
        placing = true
        defer { placing = false }
        let inset = Self.bubbleInset
        let page = pageRectInBubble ?? NSRect(x: inset, y: inset, width: bubble.frame.width - 2 * inset, height: bubble.frame.height - 2 * inset)
        let visible = (Self.screen(at: anchor) ?? bubble.screen ?? NSScreen.main)?.visibleFrame
        let l = ExtensionPopover.layout(page: page.size, anchor: anchor, visible: visible)
        if frame != l.frame { setFrame(l.frame, display: true) }
        popoverBackground?.arrowX = l.arrowX
        popoverTip = l.tip
        invalidateShadow()
        let origin = NSPoint(x: l.frame.minX + l.body.minX - page.minX, y: l.frame.minY + l.body.minY - page.minY)
        if bubble.frame.origin != origin { bubble.setFrameOrigin(origin) }
        roundPageCorners()
    }

    /// The bubble back under the frame's title bar, the frame where it is (in a drag the pointer has it).
    private func pinBubbleInFrame() {
        guard let bubble, !placing, style == .window else { return }
        placing = true
        defer { placing = false }
        let inset = Self.bubbleInset
        let titleHeight = max(Self.titleBarHeight, frame.height - contentLayoutRect.maxY)
        let page = pageRectInBubble ?? NSRect(x: inset, y: inset, width: bubble.frame.width - 2 * inset, height: bubble.frame.height - 2 * inset)
        let border = ExtensionPopupFrame.border
        let origin = NSPoint(x: frame.minX + border - page.minX, y: frame.maxY - titleHeight - page.maxY)
        if bubble.frame.origin != origin { bubble.setFrameOrigin(origin) }
    }

    /// The popup page's view (Chromium's RenderWidgetHostViewCocoa) in Chrome's bubble.
    private var pageView: NSView? {
        guard let root = bubble?.contentView else { return nil }
        func find(_ v: NSView) -> NSView? {
            if NSStringFromClass(type(of: v)) == "RenderWidgetHostViewCocoa" { return v }
            return v.subviews.lazy.compactMap(find).first
        }
        return find(root)
    }

    /// The page's rect in the bubble window, nil until Chrome has made its view.
    private var pageRectInBubble: NSRect? {
        guard let page = pageView, page.bounds.width > 0, page.bounds.height > 0 else { return nil }
        return page.convert(page.bounds, to: nil)
    }

    /// The page's bottom corners follow the frame's, which macOS rounds (16 pt on macOS 26): Chrome's
    /// square page covered them (#701). Chrome draws the page in its compositor's layer (a
    /// ViewsCompositorSuperview in the bubble), not in RenderWidgetHostViewCocoa, which only takes input: the
    /// 0.1.55 mask on that view's layer cut nothing on screen (giladgd, #944). The mask goes on the compositor's.
    private func roundPageCorners() {
        guard let view = compositorView, let layer = view.layer, let rectInBubble = pageRectInBubble else { return }
        let inView = view.convert(rectInBubble, from: nil)
        let rect = view.convertToLayer(inView)
        let radius: CGFloat
        let path: CGPath
        if style == .popover {
            // All four corners, as the popover's body has them.
            radius = min(ExtensionPopover.cornerRadius, rect.width / 2, rect.height / 2)
            path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        } else {
            radius = ExtensionPopupFrame.pageCornerRadius(windowRadius: windowCornerRadius)
            let bottomInLayer = view.convertToLayer(NSPoint(x: inView.midX, y: view.isFlipped ? inView.maxY : inView.minY))
            path = ExtensionPopupFrame.pageOutline(rect, radius: radius, bottomAtMinY: abs(bottomInLayer.y - rect.minY) < 0.5)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageMask.frame = layer.bounds
        pageMask.path = path
        if layer.mask !== pageMask { layer.mask = pageMask }
        CATransaction.commit()
        pageMaskRadius = radius
    }

    private var pageMaskRadius: CGFloat?

    /// The view Chrome's compositor draws the bubble's contents in.
    private var compositorView: NSView? {
        bubble?.contentView?.subviews.first { NSStringFromClass(type(of: $0)).hasSuffix("ViewsCompositorSuperview") }
    }

    /// The radius macOS gives this titled window's corners; macOS 26's 16 pt if it doesn't say.
    private var windowCornerRadius: CGFloat {
        let key = "_cornerRadius"
        guard responds(to: NSSelectorFromString(key)), let r = value(forKey: key) as? CGFloat, r > 0 else { return 16 }
        return r
    }

    private func userMoved() {
        guard dragging, !ownDrag, !placing, bubble != nil else { return }
        // Chrome may have taken the bubble mid-drag, leaving it behind while the frame went on: take it back now and
        // put it under the title bar, or it follows at the offset it was left at until the drop (#786, 0.1.57).
        if bubble?.parent !== self, Self.leftButtonDown() { keepBubble() }
        if Self.leftButtonDown() { pinBubbleInFrame() }
        // A title-bar drag ends in one didMove, on its leftMouseUp. Until 0.1.51 `dragging` stayed set
        // until the next layout, and a move after that (the window carrying the frame along, into full
        // screen or across a display) became the offset every later popup hung by, away from its
        // button (#634). Only a move inside the gesture counts, and the gesture ends with the button.
        // A drag with a real mouse or trackpad runs in the window server: AppKit's current event stays the
        // leftMouseDown, so 0.1.52 took every one for a carried move and snapped the popup back (#664).
        // The frame went with the pointer, then, and a carried move doesn't move the pointer.
        let event = NSApp.currentEvent
        let gesture = isUserGesture(event, [.leftMouseDragged, .leftMouseUp])
        let held = Self.leftButtonDown()
        guard gesture || followsPointer() else {
            if !held { dragging = false }
            return
        }
        if event?.type == .leftMouseUp || (!gesture && !held) { dragging = false }
        keepDrop()
        // The drop: a bubble Chrome took during the drag stayed where it was; it goes back into the frame (#786).
        if !dragging, bubble?.parent !== self { layout() }
    }

    /// The frame moved by as much as the pointer since the drag began.
    private func followsPointer() -> Bool {
        let p = Self.pointer()
        let frameMove = NSPoint(x: frame.minX - dragStart.x, y: frame.maxY - dragStart.y)
        return hypot(frameMove.x - (p.x - dragPointer.x), frameMove.y - (p.y - dragPointer.y)) < 3
    }

    /// Where the frame is now becomes where popups hang, unless it barely moved.
    private func keepDrop() {
        let moved = NSPoint(x: frame.minX, y: frame.maxY)
        // A click on the title bar that barely moved it is not a new place.
        guard hypot(moved.x - dragStart.x, moved.y - dragStart.y) > 4 else { return }
        offset = ExtensionPopupCorner.offset(dropped: moved, anchor: anchor, edge: edge, width: frame.width)
        Self.savedOffset = offset
    }

    /// `event` is the user's, on this frame, of one of `types`, and current (not the last one AppKit kept).
    private func isUserGesture(_ event: NSEvent?, _ types: Set<NSEvent.EventType>) -> Bool {
        guard let event, types.contains(event.type), event.window === self else { return false }
        return ProcessInfo.processInfo.systemUptime - event.timestamp < 1
    }

    /// Top-left of a popup window `width` wide: hanging from `anchor` (top-right), moved by
    /// where the user last dragged one to. The drag is kept relative to the anchor, so the
    /// popup follows its button when the browser window moves or changes screen (GitHub #8:
    /// an absolute screen point made it open in "random" places).
    static func placement(anchor: NSPoint, edge: ExtensionPopupCorner.Edge = .topRight, width: CGFloat) -> NSPoint {
        ExtensionPopupCorner.topLeft(anchor: anchor, edge: edge, width: width, offset: savedOffset ?? .zero)
    }

    /// The display the anchor (the button) is on. Chrome's bubble starts out by its hidden
    /// toolbar, which can be on another display than the browser window.
    static func screen(at anchor: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(anchor) }
    }

    private static var savedOffset: NSPoint? {
        get {
            let s = testFile.map { try? String(contentsOf: $0, encoding: .utf8) } ?? UserDefaults.standard.string(forKey: savedOffsetKey)
            return s.map(NSPointFromString)
        }
        set {
            let s = newValue.map(NSStringFromPoint)
            guard let testFile else { return UserDefaults.standard.set(s, forKey: savedOffsetKey) }
            if let s { try? s.write(to: testFile, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: testFile) }
        }
    }

    override func performClose(_ sender: Any?) { dismiss(closingBubble: true, cause: .command) }
    override func close() { dismiss(closingBubble: true, cause: .command) }

    /// The top-level window owning `window` in its parent chain (e.g. the browser window above a Peek panel or
    /// floating sidebar panel, #2304).
    private static func rootWindow(of window: NSWindow?) -> NSWindow? {
        var current = window, depth = 0
        while let w = current, depth < 8 {
            depth += 1
            guard let parent = w.parent, parent !== w else { return w }
            current = parent
        }
        return current
    }

    private var rootHostWindow: NSWindow? { Self.rootWindow(of: hostWindow ?? parent) }

    /// `event` is the mouse-down that took focus from a popup, closing it. AppKit makes the
    /// clicked window key before it asks the view whether it takes that click.
    static func closed(by event: NSEvent?) -> Bool {
        guard let event, event.type == .leftMouseDown, let closingClick else { return false }
        return event.timestamp == closingClick
    }

    /// A press in one of Cra's windows other than this popup (its frame, Chrome's bubble or a window the
    /// bubble opened): it closes the popup, as a click that takes the popup's focus does.
    /// Whether the press only closed the popup (ExtensionPopupFocus.pressOnlyCloses, #2130): then it goes no further, as
    /// in Arc, where the press on the window behind its popup takes the keys back and does nothing else. Cra passed it
    /// on, so a press on a tab's row closed the popup and opened that tab.
    private func mouseDown(elsewhere event: NSEvent) -> Bool {
        guard bubble != nil, let target = event.window else { return false }
        let focus = focus(target)
        guard !ExtensionPopupFocus.keepsPopup(for: focus) else { return false }
        if event.type == .leftMouseDown { Self.closingClick = event.timestamp }
        let onlyCloses = ExtensionPopupFocus.pressOnlyCloses(in: focus, modalDialogUp: NSApp.modalWindow != nil)
        let inHost = rootHostWindow != nil && Self.rootWindow(of: target) === rootHostWindow
        dismiss(closingBubble: true, cause: .outsidePress(inHostWindow: inHost))
        guard onlyCloses else { return false }
        Self.swallowRest(of: event)
        // The window pressed takes the keys back on the press, as Arc's does. The floating sidebar's panel takes them only
        // when a click needs it (#531), so its window does.
        let window = (target as? NSPanel)?.becomesKeyOnlyIfNeeded == true ? (target.parent ?? target) : target
        if window.canBecomeKey { window.makeKey() }
        CraLog.note("extension popup closed by a press, which went no further")
        return true
    }

    /// Eats the drags and the release of a press that only closed the popup: no view had its press, and a release on
    /// its own (a tab's row acts on it) would still act.
    private static var restMonitor: Any?
    private static func swallowRest(of press: NSEvent) {
        let (drag, up): (NSEvent.EventTypeMask, NSEvent.EventType) = switch press.type {
        case .rightMouseDown: (.rightMouseDragged, .rightMouseUp)
        case .otherMouseDown: (.otherMouseDragged, .otherMouseUp)
        default: (.leftMouseDragged, .leftMouseUp)
        }
        if let restMonitor { NSEvent.removeMonitor(restMonitor) }
        restMonitor = NSEvent.addLocalMonitorForEvents(matching: drag.union(NSEvent.EventTypeMask(type: up))) { event in
            MainActor.assumeIsolated {
                if event.type == up, let monitor = Self.restMonitor {
                    NSEvent.removeMonitor(monitor)
                    Self.restMonitor = nil
                }
            }
            return nil
        }
    }

    /// Whether the popup on screen hangs from `window` and has the keys: the window then draws inactive, as Arc's does
    /// under its popup (SidebarBackdrop.windowActive, #2130).
    static func holdsKeys(over window: NSWindow) -> Bool {
        guard let popup = current, popup.bubble != nil, let key = NSApp.keyWindow, key === popup || key === popup.bubble else { return false }
        // The frame hangs from the window Chrome drew the bubble on, which may be one of the browser window's own children.
        var up = popup.parent
        while let w = up, w !== window { up = w.parent }
        return up === window
    }

    /// How `window` stands to this popup, for ExtensionPopupFocus: the popup (this frame or Chrome's bubble), a child
    /// window of the bubble, a sheet on it or on a sheet on it (macOS's passkey prompt for the popup's page), or the
    /// app-modal dialog in front (the page's alert, confirm or prompt).
    private func focus(_ window: NSWindow) -> ExtensionPopupFocus.Window {
        let onPopup = { (other: NSWindow?) in other != nil && (other === self.bubble || other === self) }
        let sheetChain = ExtensionPopupFocus.sheetChain(from: window, sheetParent: { $0.sheetParent })
        return .init(isPopup: onPopup(window), isChildOfPopup: onPopup(window.parent),
                     isModalDialog: NSApp.modalWindow === window, isSheetOnPopup: sheetChain.contains { onPopup($0) },
                     isSheetOnPopupsWindow: parent != nil && sheetChain.contains { $0 === parent },
                     classBundle: Self.classBundle(window), title: window.title)
    }

    private static func classBundle(_ window: NSWindow) -> String { Bundle(for: type(of: window)).bundleIdentifier ?? "" }

    /// #1498: a window as it stands to the popup, for the log: its class and that class's bundle, its parent and the
    /// window it is a sheet on (popup, frame, browser or a class), its style mask, and whether it's the app-modal one.
    /// No title: it can be a page's.
    func describe(_ window: NSWindow) -> String {
        let name = { (other: NSWindow?) -> String in
            guard let other else { return "-" }
            if other === self.bubble { return "popup" }
            if other === self { return "frame" }
            if other === self.parent { return "browser" }
            return NSStringFromClass(type(of: other))
        }
        return "class=\(NSStringFromClass(type(of: window))) bundle=\(Self.classBundle(window)) parent=\(name(window.parent)) "
            + "sheetParent=\(name(window.sheetParent)) style=\(window.styleMask.rawValue) modal=\(NSApp.modalWindow === window ? 1 : 0)"
    }

    /// Where the popover on screen points its arrow (screen), nil while none is (#1379).
    static var shownTip: NSPoint? { current?.popoverTip }
    /// The point (screen) the popup on screen hangs from, nil while none is.
    static var shownAnchor: NSPoint? { current.map { $0.anchor } }
    /// Which corner of the popup on screen holds its anchor (#1703).
    static var shownEdge: ExtensionPopupCorner.Edge? { current.map { $0.edge } }
    /// The extension whose popup is on screen, nil while none is or Cra doesn't know whose it is (#1654).
    static var shownExtensionID: String? { current?.bubble != nil ? current?.extensionID : nil }
    /// The profile the popup on screen was run in, nil while none is or Cra didn't run it (its shortcut, openPopup) (#1430).
    static var shownProfile: String? { current?.bubble != nil ? current?.profile : nil }
    /// Closes the popup on screen, as a click elsewhere does (#1654: its extension's action run again).
    static func closeShown() { if let w = current, w.bubble != nil { w.performClose(nil) } }
    /// Whether `window` is the popup's (Chrome's bubble or Cra's frame), which has the keyboard while it is up.
    static func isPopup(_ window: NSWindow?) -> Bool {
        guard let window, let w = current, w.bubble != nil else { return false }
        return window === w || window === w.bubble
    }
    /// Close Tab or Close Window (⌘W, ⇧⌘W, or what they are bound to) pressed in an extension's popup closes the popup,
    /// as Arc's BrowserExtensionWindowController.closeCurrentItem: does. It closed the tab behind it (#727): Chrome's
    /// bubble has the keyboard. `window` is the window the key went to. False when it isn't a popup's.
    static func closes(forCloseCommandIn window: NSWindow?) -> Bool {
        guard let window else { return false }
        if let w = current, let bubble = w.bubble, window === bubble || window === w {
            w.performClose(nil)
            return true
        }
        // The page window that stands in for a popup, or Chrome's window for its page inside it.
        if let page = ExtensionPageWindow.shown, window === page || window.parent === page {
            page.performClose(nil)
            return true
        }
        return false
    }

    /// The window that has the keyboard while a popup is up (Chrome's bubble, or the page window that stands in for
    /// a popup), for a scenario's keys (#727).
    static var keyboardWindow: NSWindow? { current?.bubble ?? ExtensionPageWindow.shown }
    /// The frame (screen) of the popup on screen, nil while none is.
    static var shownFrame: NSRect? { current?.frame }

    /// The popup page's own view (Chromium's RenderWidgetHostViewCocoa) in the bubble, screen rect.
    var pageFrameOnScreen: NSRect? {
        guard let bubble, let rect = pageRectInBubble else { return nil }
        return bubble.convertToScreen(rect)
    }

    /// Scenarios (#701): where the page sits against the frame, in points: its left, right and bottom
    /// edges from the frame's (positive: inside it), the title bar's height and the bubble's margin.
    static var debugGeometry: String {
        guard let w = current, let bubble = w.bubble else { return "closed" }
        guard let page = w.pageFrameOnScreen else { return "no page" }
        let f = w.frame
        if w.style == .popover, let tip = w.popoverTip, let arrowX = w.popoverBackground?.arrowX {
            // #1379: the arrow's tip on the anchor's button, the page filling the body under the arrow.
            return "popover tip=\(Int((f.minX + arrowX - tip.x).rounded())),\(Int((f.maxY - tip.y).rounded())) "
                + "left=\(Int((page.minX - f.minX).rounded())) right=\(Int((f.maxX - page.maxX).rounded())) "
                + "bottom=\(Int((page.minY - f.minY).rounded())) top=\(Int((f.maxY - ExtensionPopover.arrowHeight - page.maxY).rounded())) "
                + "corners=\(w.compositorView?.layer?.mask === w.pageMask ? w.pageMaskRadius.map { "\(Int($0))" } ?? "-" : "-") "
                + "lights=\(w.lights.count) movable=\(w.isMovable ? 1 : 0)"
        }
        return "left=\(Int((page.minX - f.minX).rounded())) right=\(Int((f.maxX - page.maxX).rounded())) "
            + "bottom=\(Int((page.minY - f.minY).rounded())) top=\(Int((f.maxY - page.maxY).rounded())) "
            + "margin=\(Int((page.minX - bubble.frame.minX).rounded())) page=\(Int(page.width))x\(Int(page.height)) "
            + "corners=\(w.compositorView?.layer?.mask === w.pageMask ? w.pageMaskRadius.map { "\(Int($0))" } ?? "-" : "-") in Chrome's compositor "
            + "lights=\(w.lights.map { let c = w.lightCentreInWindow($0); return "\(Int(c.x.rounded())),\(Int(c.y.rounded()))" }.joined(separator: " ")) "
            + "d=\(w.lights.first.map { "\(Int($0.frame.width) - 2)" } ?? "-")"
    }

    /// A light's centre from the window's top left.
    private func lightCentreInWindow(_ light: NSView) -> NSPoint {
        let c = light.convert(NSPoint(x: light.bounds.midX, y: light.bounds.midY), to: nil)
        return NSPoint(x: c.x, y: frame.height - c.y)
    }

    private func dismiss(closingBubble: Bool, cause: ExtensionPopupFocus.CloseCause) {
        // Not under the page's alert, confirm or prompt: closing the popup there closes its page while the dialog
        // goes, and Chrome focuses that page on its way out (crash-extension-popup-alert). It closes once answered.
        if closingBubble, bubble != nil, !ExtensionPopupFocus.closes(whileModalDialogUp: NSApp.modalWindow != nil) { return }
        if let e = NSApp.currentEvent, e.type == .leftMouseDown { Self.closingClick = e.timestamp }
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        let dismissedHost = hostWindow ?? parent
        let hadBubble = bubble != nil
        if let bubble {
            removeChildWindow(bubble)
            // Not right away: the key change that got here can come from inside Chrome ordering
            // its bubble out (it hides a popup before closing it), and closing the NSWindow under
            // that trips a CHECK in Chrome (crash 29 Oct, right after wake). A bubble Chrome has
            // hidden or closed meanwhile is Chrome's to finish.
            if closingBubble {
                DispatchQueue.main.async { [weak bubble, weak dismissedHost] in
                    if let bubble, bubble.isVisible {
                        bubble.close()
                        // Run on the turn after bubble.close() so Chromium's own popup-teardown tasks finish first.
                        DispatchQueue.main.async { [weak dismissedHost] in
                            Self.onDismiss?(dismissedHost, cause)
                        }
                    } else {
                        Self.onDismiss?(dismissedHost, cause)
                    }
                }
            }
        }
        bubble = nil
        hostWindow = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
        if Self.current === self { Self.current = nil }
        NotificationCenter.default.post(name: Self.shownChanged, object: nil)
        if hadBubble, !closingBubble {
            DispatchQueue.main.async { [weak dismissedHost] in
                Self.onDismiss?(dismissedHost, cause)
            }
        }
    }
}

/// A title-bar button as AppKit draws it in an active window: red close (× on hover) or a
/// disabled grey circle.
private final class TrafficLight: NSView {
    private let isClose: Bool
    private let action: () -> Void
    private var hovered = false { didSet { needsDisplay = true } }

    init(close: Bool, action: @escaping () -> Void) {
        isClose = close
        self.action = action
        super.init(frame: .zero)
        if close { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let d = min(bounds.width, bounds.height) - 2
        let circle = NSRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        let path = NSBezierPath(ovalIn: circle)
        if isClose {
            NSColor(srgbRed: 1, green: 0.373, blue: 0.341, alpha: 1).setFill()
            path.fill()
            NSColor(srgbRed: 0.886, green: 0.267, blue: 0.239, alpha: 1).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            if hovered {
                let x = NSBezierPath()
                let r = d * 0.2
                x.move(to: NSPoint(x: circle.midX - r, y: circle.midY - r)); x.line(to: NSPoint(x: circle.midX + r, y: circle.midY + r))
                x.move(to: NSPoint(x: circle.midX - r, y: circle.midY + r)); x.line(to: NSPoint(x: circle.midX + r, y: circle.midY - r))
                x.lineWidth = 1.2
                x.lineCapStyle = .round
                NSColor(srgbRed: 0.3, green: 0, blue: 0, alpha: 0.8).setStroke()
                x.stroke()
            }
        } else {
            (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.13)).setFill()
            path.fill()
        }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard isClose, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        action()
    }
}

/// An extension's popup page when there is no page for Chrome's real popup to attach to
/// (no tab open, or no DevTools pipe): the same frame as ExtensionPopupWindow around a
/// Cra browser on the popup URL, sized the way Chrome sizes popups (the page's own size,
/// 25×25 to 800×600, and within the screen), following it as it changes and closing when it loses focus.
@MainActor
final class ExtensionPageWindow: NSWindow, NSWindowDelegate, @preconcurrency CraBrowserDelegate {
    private struct LayoutKey: Hashable, Codable {
        var url: String
        var profilePath: String?
    }
    private struct SavedLayout: Codable {
        var size: NSSize
        var signature: String
        var startup: Set<String>
        var storedAt: Date
    }
    private static var savedLayouts: [LayoutKey: SavedLayout] = {
        guard let data = try? Data(contentsOf: AppPaths.file("extension-popup-layouts.json")),
              data.count < 64_000,
              let layouts = try? JSONDecoder().decode([LayoutKey: SavedLayout].self, from: data) else { return [:] }
        return layouts.filter { Date().timeIntervalSince($0.value.storedAt) < 7 * 86400 }
    }()
    private static func recentLayout(_ key: LayoutKey) -> SavedLayout? {
        guard let layout = savedLayouts[key], Date().timeIntervalSince(layout.storedAt) < 7 * 86400 else { return nil }
        return layout
    }
    private static func save(_ layout: SavedLayout, for key: LayoutKey) {
        if savedLayouts.count >= 32, savedLayouts[key] == nil,
           let oldest = savedLayouts.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            savedLayouts.removeValue(forKey: oldest)
        }
        savedLayouts[key] = layout
        // Bounded geometry, in this browser profile's own local storage, not page contents.
        if let data = try? JSONEncoder().encode(savedLayouts) {
            try? data.write(to: AppPaths.file("extension-popup-layouts.json"), options: .atomic)
        }
    }

    private static var current: ExtensionPageWindow?
    static var shown: ExtensionPageWindow? { current?.isVisible == true ? current : nil }
    nonisolated static let minSize = NSSize(width: 25, height: 25)
    /// Chrome's limit for an extension popup's page, which Chrome's own popup over a tab keeps too: the same
    /// extension opens at the same size with or without a tab.
    nonisolated static let maxSize = NSSize(width: 800, height: 600)

    private unowned let app: AppDelegate
    private weak var owner: NSWindow?
    private let extensionID: String?
    private let profilePath: String?
    private let triggerInOwner: NSRect?
    private let triggerWindowNumber: Int?
    private let showOnFirstFrame: Bool
    private var firstFrameSettlingUntil: TimeInterval?
    private var resizeMotion: Timer?
    private var layoutKey: LayoutKey?
    private var warmLayout: SavedLayout?
    private var measuredSignature: String?
    private var startupMeasurements = Set<String>()
    private var holdKnownFrameUntil: TimeInterval?
    private var pointerMonitor: Any?
    private var revealTimeout: DispatchWorkItem?
    private var browser: CraBrowser?
    /// Arc's titled window, or a popover with an arrow at the button (#1379).
    private let style: ExtensionPopupStyle
    private let popoverBackground: ExtensionPopoverBackground?
    /// The point the popup hangs from (screen): the right edge of its button, under the bar.
    private let anchor: NSPoint
    /// Where the popover points its arrow (screen), nil for Arc's window.
    private(set) var popoverTip: NSPoint?
    /// The frame's top corner that stays (screen): the right one under a button, so the page grows to the left; the left
    /// one at the browser window's corner (`edge`, ExtensionPopupCorner, #2434).
    private var held: NSPoint
    private let edge: ExtensionPopupCorner.Edge
    private var pageSize: NSSize?
    private var measureTimer: Timer?
    private var closing = false
    private var measuring = false
    private var candidate: (size: NSSize, since: TimeInterval)?
    private var revealed = false

    // Geometry only, no labels, URLs, input values or other page content.
    private static let layoutFingerprint = """
        (() => {
          const nodes = [...document.querySelectorAll('header, main, form, img, input, button, [role], body > *')]
            .filter(e => e.getBoundingClientRect().width > 0).slice(0, 20);
          if (!nodes.length) return null;
          return JSON.stringify([innerWidth, innerHeight, scrollX, scrollY,
            ...nodes.map(e => {
              const r = e.getBoundingClientRect();
              return [e.tagName, ...[r.x, r.y, r.width, r.height, e.scrollTop, e.scrollLeft].map(Math.round)];
            })]);
        })()
        """

    /// Measure height at the width we can actually give the page, not at the old viewport's width.
    private static func measureScript(maxWidth: Int) -> String {
        """
        (() => { const d = document.documentElement, b = document.body; if (!b || document.readyState !== 'complete') return null;
          const old = d.style.getPropertyValue('width'), priority = d.style.getPropertyPriority('width');
          let w, h;
          try {
            d.style.setProperty('width', 'max-content', 'important');
            w = Math.ceil(d.getBoundingClientRect().width);
            d.style.setProperty('width', Math.min(Math.max(25, w), \(maxWidth)) + 'px', 'important');
            h = Math.ceil(Math.max(b.getBoundingClientRect().bottom + parseFloat(getComputedStyle(b).marginBottom || '0'),
                                  b.scrollHeight));
          } finally {
            if (old) d.style.setProperty('width', old, priority);
            else d.style.removeProperty('width');
          }
          const moving = document.getAnimations().some(a => a.playState === 'running' &&
                Number.isFinite(a.effect?.getComputedTiming().endTime));
          const tags = [...b.querySelectorAll('header, main, form, img, input, button, [role], body > *')]
            .filter(e => e.getBoundingClientRect().width > 0).slice(0, 20).map(e => e.tagName);
          return [w, h, moving ? null : \(layoutFingerprint),
            tags.length && !moving ? JSON.stringify([w, h, ...tags]) : null]; })()
        """
    }

    static func closeIfShowing(id: String, owner: NSWindow) -> Bool {
        guard let w = current, w.owner === owner, w.extensionID == id, !w.closing else { return false }
        CraLog.note("extension page window toggled closed")
        w.close(cause: .command)
        return true
    }

    static func dismiss(owner: NSWindow) {
        guard let w = current, w.owner === owner else { return }
        w.close(cause: .replaced)
    }

    /// `edge`: which corner of the window `anchor` holds, its top left when no button opened it; `style`: how it shows,
    /// nil = as the setting says (#2434).
    static func open(url: String, anchor: NSPoint, edge: ExtensionPopupCorner.Edge = .topRight, style: ExtensionPopupStyle? = nil,
                     app: AppDelegate, owner: NSWindow, profilePath: String? = nil,
                     triggerFrame: NSRect? = nil, showOnFirstFrame: Bool = false) {
        current?.close(cause: .replaced)
        let w = ExtensionPageWindow(url: url, anchor: anchor, edge: edge, style: style, app: app, owner: owner, profilePath: profilePath,
                                    triggerFrame: triggerFrame, showOnFirstFrame: showOnFirstFrame)
        current = w
    }

    private init(url: String, anchor: NSPoint, edge: ExtensionPopupCorner.Edge, style asked: ExtensionPopupStyle?,
                 app: AppDelegate, owner: NSWindow, profilePath: String?,
                 triggerFrame: NSRect?, showOnFirstFrame: Bool) {
        self.app = app
        self.owner = owner
        self.extensionID = URL(string: url)?.host
        self.profilePath = profilePath
        self.triggerInOwner = triggerFrame.map { owner.convertFromScreen($0) }
        self.triggerWindowNumber = triggerFrame == nil ? nil : NSApp.currentEvent?.windowNumber
        self.showOnFirstFrame = showOnFirstFrame
        self.anchor = anchor
        self.edge = edge
        style = asked ?? ExtensionPopupWindow.style()
        popoverBackground = style == .popover ? ExtensionPopoverBackground() : nil
        let start = Self.recentLayout(LayoutKey(url: url, profilePath: profilePath))?.size ?? NSSize(width: 360, height: 240)
        let tl = ExtensionPopupWindow.placement(anchor: anchor, edge: edge, width: start.width)
        held = NSPoint(x: edge == .topRight ? tl.x + start.width : tl.x, y: tl.y)
        super.init(contentRect: NSRect(origin: .zero, size: start),
                   styleMask: style == .popover ? [.borderless] : [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        if let popoverBackground {
            // A popover (#1379): no title bar, its outline drawn by its background, and it stays where it opened.
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            isMovable = false
            // The page lies beside the popover's material, not in it: inside the NSVisualEffectView it was blended with
            // the material, which washed it out to a light grey (#1787: a popup on the blank home page, where this window
            // shows a Chromium page; Chrome's own popup over a tab is a window of its own above the material).
            let root = NSView(frame: .zero)
            popoverBackground.autoresizingMask = [.width, .height]
            root.addSubview(popoverBackground)
            contentView = root
            popoverBackground.frame = root.bounds
        } else {
            titlebarAppearsTransparent = true
            titleVisibility = .hidden
            titlebarSeparatorStyle = .none
            standardWindowButton(.miniaturizeButton)?.isEnabled = false
            standardWindowButton(.zoomButton)?.isEnabled = false
        }
        delegate = self
        alphaValue = 0   // shown once the page has a size
        place(start, display: false)
        // The popup takes keyboard focus, but still belongs to the window behind it.
        // Set the parent before the Chromium host or the popup can take the keys.
        owner.addChildWindow(self, ordered: .above)

        loadPage(url)
        makeKeyAndOrderFront(nil)
        // On the Chromium engine the page has no window of its own (hostWindow is nil, so attach never runs): its view
        // is in this window and takes the keys here, as a tab's does in the browser window (focusEmbeddedPage). Without
        // it, Return and Esc reached no page and macOS beeped (1Password's popup on a WebKit page). setFocused leaves
        // Chrome's active tab alone for this page, which is no tab, and a page not made yet takes the keys once it is.
        if browser?.hostWindow == nil { browser?.setFocused(true) }
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleOwnerPress(event) == true ? nil : event
            }
        }
    }

    private func handleOwnerPress(_ event: NSEvent) -> Bool {
        guard !closing, let owner, let target = event.window else { return false }
        var ancestor: NSWindow? = target
        while let window = ancestor, window !== owner {
            if window === self { return false } // Clicks in the popup and its page must still reach them.
            ancestor = window.parent
        }
        guard ancestor === owner || target.windowNumber == triggerWindowNumber else { return false }
        let point = owner.convertPoint(fromScreen: target.convertPoint(toScreen: event.locationInWindow))
        let sameButton = !event.modifierFlags.contains(.control) && triggerInOwner?.contains(point) == true
        // Handle the down before AppKit moves focus. The same button must not receive the
        // press and reopen the popup on release. A different control still receives its click, so we do not return
        // focus to a Peek behind the popup when passing that click through.
        CraLog.note(sameButton ? "extension page window toggled closed at its button" : "extension page window closed by an outside click")
        close(cause: sameButton ? .command : .outsidePress(inHostWindow: false))
        return sameButton
    }

    private func loadPage(_ url: String) {
        let key = LayoutKey(url: url, profilePath: profilePath)
        layoutKey = key
        warmLayout = Self.recentLayout(key).flatMap { fittedPageSize($0.size) == $0.size ? $0 : nil }
        measuredSignature = nil
        startupMeasurements.removeAll()
        holdKnownFrameUntil = nil
        // The popup is not a browser tab. Keep the extension's own origin and same profile.
        let b = CraBrowser(frame: pageRect, extensionSidePanelURL: url, delegate: self, profilePath: profilePath)
        browser = b
        let v = b.containerView
        v.frame = pageRect
        v.autoresizingMask = [.width, .height]
        if style == .popover {
            // Beside the material now, so its mask no longer rounds the page: the page rounds itself, as the body (#1787).
            v.wantsLayer = true
            v.layer?.cornerRadius = ExtensionPopover.cornerRadius
            v.layer?.cornerCurve = .continuous
            v.layer?.masksToBounds = true
        }
        contentView?.addSubview(v)
        if let host = b.hostWindow { attach(host) }
        // Match the native popup's first-ready-frame behavior when a verified layout
        // is already available. Poll more frequently only until this window is drawn.
        pollSize(every: warmLayout == nil ? 0.04 : 1.0 / 60.0)
        measure()
        revealTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in self?.reveal() }
        revealTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: timeout)
    }

    /// Scenario readout (#1787): whether the popover's page lies in its material (blended with it, washed out) or beside
    /// it, and the page's corner radius.
    var debugPageLayering: String {
        guard let v = browser?.containerView else { return "no page" }
        var inMaterial = false
        var up = v.superview
        while let view = up { if view is NSVisualEffectView { inMaterial = true }; up = view.superview }
        return "page \(inMaterial ? "in" : "beside") the material, corners=\(Int(v.layer?.cornerRadius ?? 0))"
    }

    /// A borderless popover still takes the keyboard, as the titled window does: its page has it.
    override var canBecomeKey: Bool { true }

    /// The area under the title bar (or the popover's arrow), in window coordinates.
    private var pageRect: NSRect {
        let top = style == .popover ? ExtensionPopover.arrowHeight : ExtensionPopupWindow.titleBarHeight
        return NSRect(x: 0, y: 0, width: frame.width, height: max(0, frame.height - top))
    }

    /// Chrome's 800x600, and within the display: keep the attached popover below its arrow;
    /// the titled window can move up to remain fully on screen.
    private var pageLimit: NSSize {
        guard let visible = (ExtensionPopupWindow.screen(at: anchor) ?? screen ?? NSScreen.main)?.visibleFrame else { return Self.maxSize }
        let margin = ExtensionPopover.screenMargin
        let chrome = style == .popover ? ExtensionPopover.arrowHeight : ExtensionPopupWindow.titleBarHeight
        let top = style == .popover ? min(anchor.y, visible.maxY) : visible.maxY
        return NSSize(width: min(Self.maxSize.width, max(Self.minSize.width, floor(visible.width - 2 * margin))),
                      height: min(Self.maxSize.height, max(Self.minSize.height, floor(top - visible.minY - margin - chrome))))
    }

    private func fittedPageSize(_ size: NSSize) -> NSSize {
        let limit = pageLimit
        return NSSize(width: max(Self.minSize.width, min(size.width, limit.width)),
                      height: max(Self.minSize.height, min(size.height, limit.height)))
    }

    /// The window around a page of `page` size: Arc's hanging from its corner (`edge`), or the popover on its button.
    private func place(_ size: NSSize, display: Bool) {
        let page = fittedPageSize(size)
        guard style == .popover else { return setFrame(frame(for: page), display: display) }
        let visible = (ExtensionPopupWindow.screen(at: anchor) ?? screen ?? NSScreen.main)?.visibleFrame
        let l = ExtensionPopover.layout(page: page, anchor: anchor, visible: visible)
        setFrame(l.frame, display: display)
        popoverBackground?.arrowX = l.arrowX
        popoverTip = l.tip
        invalidateShadow()
    }

    private func frame(for page: NSSize) -> NSRect {
        let h = page.height + ExtensionPopupWindow.titleBarHeight
        var tl = ExtensionPopupCorner.topLeft(anchor: held, edge: edge, width: page.width, offset: .zero)
        if let screen = (ExtensionPopupWindow.screen(at: held) ?? screen ?? NSScreen.main)?.visibleFrame {
            tl.x = min(max(tl.x, screen.minX + 4), screen.maxX - page.width - 4)
            tl.y = min(max(tl.y, screen.minY + h + 4), screen.maxY)
        }
        return NSRect(x: tl.x, y: tl.y - h, width: page.width, height: h)
    }

    private func pollSize(every interval: TimeInterval) {
        measureTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.measure() }
        }
        measureTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func measure() {
        guard let b = browser, !closing, !measuring, resizeMotion == nil else { return }
        measuring = true
        let script = Self.measureScript(maxWidth: Int(pageLimit.width))
        let params = String(decoding: (try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true])) ?? Data(), as: UTF8.self)
        b.sendDevToolsMethod("Runtime.evaluate", params: params) { [weak self] result, _ in
            DispatchQueue.main.async { self?.receiveMeasurement(result) }
        }
    }

    /// The sample returned by Chromium's layout probe.
    func receiveMeasurement(_ result: String?) {
        measuring = false
        guard let result, let object = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let value = (object["result"] as? [String: Any])?["value"] as? [Any], value.count == 4,
              let width = value[0] as? Double, let height = value[1] as? Double,
              width.isFinite, height.isFinite, width > 0, height > 0 else { return }
        let size = fittedPageSize(NSSize(width: width, height: height))
        observe(size, signature: value[2] as? String, startup: value[3] as? String)
    }

    private func observe(_ size: NSSize, signature: String?, startup: String?) {
        guard !closing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        measuredSignature = signature
        if let deadline = holdKnownFrameUntil {
            // The late controls may fill the space we already reserved, but must not
            // shrink and then regrow the frame. A genuinely different layout can
            // still resize later after the ordinary stability check.
            if size == pageSize || now >= deadline { holdKnownFrameUntil = nil }
            else { return }
        }
        if !revealed, let signature, let warmLayout,
           warmLayout.size == size, warmLayout.signature == signature {
            candidate = (size, now)
            CraLog.note("extension popup reused stable layout")
            reveal(remember: true)
            return
        }
        if !revealed, let startup {
            if let warmLayout, warmLayout.startup.contains(startup), warmLayout.size.width == size.width,
               (warmLayout.size.height - 110...warmLayout.size.height).contains(size.height) {
                candidate = (warmLayout.size, now)
                holdKnownFrameUntil = now + 0.65
                CraLog.note("extension popup revealed in its learned frame")
                reveal()
                return
            }
            if startupMeasurements.count < 8 { startupMeasurements.insert(startup) }
        }
        if !revealed, showOnFirstFrame, warmLayout == nil, signature != nil {
            // Like the native toolbar popup, draw the first real page frame. If late
            // controls change the size, move the bottom edge smoothly, never the anchor.
            candidate = (size, now)
            firstFrameSettlingUntil = now + 0.60
            CraLog.note("extension popup presents first content frame")
            reveal()
            return
        }
        if let deadline = firstFrameSettlingUntil {
            if let startup, startupMeasurements.count < 8 { startupMeasurements.insert(startup) }
            if let sample = candidate, sample.size == size {
                if now - sample.since >= 0.04, pageSize != size { apply(size, animated: true) }
                if now >= deadline, resizeMotion == nil, pageSize == size, let signature {
                    remember(size, signature: signature)
                    firstFrameSettlingUntil = nil
                    pollSize(every: 0.25)
                }
            } else {
                candidate = (size, now)
            }
            return
        }
        if let candidate, candidate.size == size {
            guard now - candidate.since >= (revealed ? 0.16 : 0.26) else { return }
            if revealed { apply(size) } else { reveal(remember: true) }
            return
        }
        candidate = (size, now)
        if !revealed {
            place(size, display: false)
            positionHost()
        }
    }

    private func reveal(remember: Bool = false) {
        guard !revealed, !closing else { return }
        revealTimeout?.cancel()
        revealTimeout = nil
        if let candidate {
            apply(candidate.size)
            if remember, let signature = measuredSignature { self.remember(candidate.size, signature: signature) }
        }
        revealed = true
        CraLog.note("extension page window revealed: \(Int(pageRect.width))x\(Int(pageRect.height))")
        positionHost()
        alphaValue = 1
        browser?.hostWindow?.alphaValue = 1
        pollSize(every: firstFrameSettlingUntil == nil ? 0.25 : 0.04)
    }

    private func remember(_ size: NSSize, signature: String) {
        guard let key = layoutKey else { return }
        let prior = warmLayout.flatMap { $0.size == size ? $0.startup : nil } ?? []
        let known = Set(startupMeasurements.union(prior).sorted().prefix(8))
        Self.save(SavedLayout(size: size, signature: signature, startup: known, storedAt: Date()), for: key)
    }

    private func apply(_ size: NSSize, animated: Bool = false) {
        guard pageSize != size else { return }
        pageSize = size
        CraLog.note("extension page window: \(Int(size.width))x\(Int(size.height))")
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            place(size, display: true)
            positionHost()
            return
        }
        let start = pageRect.size
        let startTime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.closing else { timer.invalidate(); return }
                let t = min(1, (ProcessInfo.processInfo.systemUptime - startTime) / 0.10)
                let ease = t * t * (3 - 2 * t)
                let next = NSSize(width: start.width + (size.width - start.width) * ease,
                                  height: start.height + (size.height - start.height) * ease)
                self.place(next, display: true)
                self.positionHost()
                if t >= 1 { timer.invalidate(); self.resizeMotion = nil }
            }
        }
        resizeMotion = timer
        RunLoop.main.add(timer, forMode: .common)
        CraLog.note("extension popup animates late content size")
    }

    private func attach(_ host: NSWindow) {
        guard host.parent !== self else { return }
        // As MainWindowController does for tabs: borderless (a titled window keeps a title
        // bar strip above the page), the bottom corners following the frame's.
        host.styleMask.remove([.titled, .resizable])
        host.styleMask.insert(.fullSizeContentView)
        ChromiumWindowCorners.setSquare(true, for: host)
        ChromiumChildHover.setDocked(true, for: host)
        host.titlebarAppearsTransparent = true
        host.titleVisibility = .hidden
        host.isMovable = false
        host.hasShadow = false
        host.isOpaque = false
        host.backgroundColor = .clear
        if let cv = host.contentView {
            cv.isHidden = false
            cv.wantsLayer = true
            cv.layer?.cornerRadius = style == .popover ? ExtensionPopover.cornerRadius : 12
            cv.layer?.cornerCurve = .continuous
            // A popover's page has all four corners round, as its body; Arc's window's meets the title bar at the top.
            cv.layer?.maskedCorners = style == .popover ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                : cv.isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            cv.layer?.masksToBounds = true
        }
        host.alphaValue = revealed ? 1 : 0
        addChildWindow(host, ordered: .above)
        positionHost()
        host.orderFront(nil)
        host.makeKey()
        browser?.setFocused(true)
    }

    private func positionHost() {
        guard let host = browser?.hostWindow, host.parent === self else { return }
        let onScreen = convertToScreen(pageRect)
        if host.frame != onScreen { host.setFrame(onScreen, display: true) }
        // Chrome leaves its content view where the title bar used to end (22 pt down).
        let full = NSRect(origin: .zero, size: onScreen.size)
        if let cv = host.contentView, cv.frame != full { cv.frame = full }
    }

    // MARK: Window

    func windowDidMove(_ notification: Notification) {
        guard style == .window else { return }
        held = NSPoint(x: edge == .topRight ? frame.maxX : frame.minX, y: frame.maxY)
    }

    /// Like a popup: clicking anywhere else closes it (the page's own window is a child,
    /// so focus moving into it is not "elsewhere").
    func windowDidResignKey(_ notification: Notification) { closeIfFocusLeft() }

    private func closeIfFocusLeft() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing else { return }
            let key = NSApp.keyWindow
            if key === self || (key != nil && key === self.browser?.hostWindow) { return }
            let inHost = key === self.owner || (self.owner?.parent != nil && key === self.owner?.parent)
            self.close(cause: .focusMoved(inHostWindow: inHost))
        }
    }

    override func close() {
        close(cause: .command)
    }

    private func close(cause: ExtensionPopupFocus.CloseCause) {
        guard !closing else { return }
        closing = true
        let dismissedOwner = owner
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor); self.pointerMonitor = nil }
        revealTimeout?.cancel()
        measureTimer?.invalidate()
        resizeMotion?.invalidate()
        if let host = browser?.hostWindow { removeChildWindow(host); host.orderOut(nil) }
        browser?.close()
        browser = nil
        parent?.removeChildWindow(self)
        super.close()
        if Self.current === self { Self.current = nil }
        DispatchQueue.main.async { [weak dismissedOwner] in
            ExtensionPopupWindow.onDismiss?(dismissedOwner, cause)
        }
    }

    // MARK: CraBrowserDelegate

    func browser(_ browser: CraBrowser, didChangeTitle title: String) {}
    func browser(_ browser: CraBrowser, didChangeURL url: String) {}
    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {}
    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) {}
    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) { measure() }
    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {}
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {}
    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        app.useNormalWindow()
        app.store.createTab(url: url, select: !background)
    }
    /// Links the popup opens (Chrome opens them as tabs): a Cra tab.
    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        app.useNormalWindow()
        app.store.createTab(url: url, select: !background)
        app.main.showWindow(nil)
        return nil
    }
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {}
    func browserDidCloseDevTools(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) { attach(window) }
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {}
    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {}
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" { close(cause: .command); return true }
        return app.handleReservedKey(event)
    }
    /// Esc that the page left alone closes the popup, as Chrome's does (ExtensionViewHost::HandleKeyboardEvent) and Arc's:
    /// a page that takes Esc itself (preventDefault, to empty its search field) keeps it open, as in Chrome.
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            CraLog.note("extension page window closed by Esc")
            close(cause: .chrome)
            return true
        }
        return app.handleUnhandledKey(event)
    }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) { app.main.browserManager(download: download) }
    func browser(_ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt, completion: @escaping (Bool) -> Void) { completion(false) }
    func browserDidReceiveFocus(_ browser: CraBrowser) {}
    func browserDidClose(_ browser: CraBrowser) {
        // window.close() from the popup page (Bitwarden's, once it has filled a login).
        CraLog.note("extension page window: its page closed it")
        browser.containerView.removeFromSuperview()
        if !closing, browser === self.browser { close(cause: .chrome) }
    }
}

/// A popover's ground (#1379): the system's popover material, cut to the body and the arrow pointing at the button.
@MainActor
final class ExtensionPopoverBackground: NSVisualEffectView {
    /// The middle of the arrow's base, from the left edge.
    var arrowX: CGFloat = 0 { didSet { if arrowX != oldValue { updateMask() } } }

    init() {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMask()
    }

    private func updateMask() {
        let size = bounds.size, arrowX = arrowX
        guard size.width > 0, size.height > 0 else { return }
        maskImage = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(cgPath: ExtensionPopover.outline(size: size, arrowX: arrowX)).fill()
            return true
        }
        window?.invalidateShadow()
    }
}
