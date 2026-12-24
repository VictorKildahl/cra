import AppKit
import CraEngine
import SwiftUI

/// Arc's hover tips for small controls (ArcTooltip, PresentationBehavior.onMouseIdle).
/// Measured on Arc 1.170's sidebar row buttons (27 Oct 2026, 1x screen recordings): the tip
/// shows once the pointer has rested ~1.6 s, at once when moving from another tip, pops in
/// without a fade, fades out in ~60 ms, and hangs off the bottom-trailing corner of a 16 pt
/// box around the glyph. Clicking the control dismisses it.
@MainActor
final class ArcTooltipController {
    static let shared = ArcTooltipController()

    static let idleDelay: TimeInterval = 1.6
    /// Moving onto another control this soon after a tip closed shows its tip right away.
    static let warmWindow: TimeInterval = 0.5

    private var panel: LittleTooltipPanel?
    private weak var shownFor: (any ArcTooltipTarget)?
    private weak var pendingFor: (any ArcTooltipTarget)?
    private var timer: Timer?
    private var lastHiddenAt = Date.distantPast
    private var clickMonitor: Any?
    private var flagsMonitor: Any?
    /// Anchors under the pointer; a row and its close button both track it, and the
    /// innermost (smallest) one owns the tip (Arc: TooltipController.enteredViewStack).
    private var hovered: [WeakAnchor] = []

    private struct WeakAnchor { weak var view: (any ArcTooltipTarget)? }

    /// Whose tip waits for the pointer to come back, its shortcut typed (#2154).
    private var visit = TooltipVisit()

    /// Set while a list scrolls under the pointer: no tip shows or starts waiting, and the
    /// next one waits for the pointer to rest the full delay.
    var paused = false { didSet { if paused { dismiss() } } }

    /// The tones of the space a window is in (AppDelegate). Arc paints every tip in a browser
    /// window from that space's palette, whichever control or space icon it belongs to; windows
    /// without a space (Little Windows) get nil and Little Arc's navy.
    var tones: (NSWindow) -> TooltipTones? = { _ in nil }

    private init() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            self?.dismiss()
            return e
        }
        // Modifier keys keep the tip up (Arc: allowedModifierKeys) and press their caps; ⌥ swaps in the option text.
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            if let self, let v = self.shownFor {
                if v.optionText != nil, self.label?.keys.fired != true { self.show(for: v) }
                self.label?.keys.hold(modifiers: e.modifierFlags.rawValue)
            }
            return e
        }
        // Keys let go in another app (⌘⇥) send Cra no event.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.label?.keys.hold(modifiers: 0) }
        }
    }

    private var label: ArcTooltipLabel? { panel?.contentView as? ArcTooltipLabel }

    /// Every key press, from CraBrowserApplication: a key monitor misses the ⌘ keys CraApplication hands straight to a
    /// page that has the keyboard, and those another monitor of Cra's runs first.
    func keyDown(_ event: NSEvent) {
        if !typedShortcut(event) { dismiss() }
    }

    /// Whether `event` is the shown tip's shortcut (#2154): every cap goes down, then the tip leaves until the pointer
    /// comes back to its control. The key repeating while the tip leaves changes nothing.
    private func typedShortcut(_ event: NSEvent) -> Bool {
        guard let view = shownFor, let label, let press = Shortcut.press(event) else { return false }
        let leaving = label.keys.fired
        guard label.keys.press(press, typable: KeyboardLayoutCharacters.types) else { return false }
        guard !leaving else { return true }
        visit.shortcutTyped(over: ObjectIdentifier(view))
        cancelPending()
        let tip = panel
        timer = Timer.scheduledTimer(withTimeInterval: TooltipKeys.firedStay, repeats: false) { [weak self, weak tip] _ in
            MainActor.assumeIsolated {
                guard let self, let tip, self.panel === tip else { return }
                self.hide(fade: TooltipKeys.firedFade)
                self.lastHiddenAt = .distantPast
            }
        }
        return true
    }

    func mouseMoved(in view: any ArcTooltipTarget) {
        if !hovered.contains(where: { $0.view === view }) { hovered.append(WeakAnchor(view: view)) }
        let mouse = NSEvent.mouseLocation
        hovered.removeAll { a in
            guard let v = a.view, v.hostWindow != nil else { return true }
            return !Self.ownsTip(v, at: mouse)
        }
        visit.pointer(on: hovered.compactMap { $0.view.map { ObjectIdentifier($0) } })
        guard let target = hovered.compactMap(\.view).min(by: { $0.screenFrame.width * $0.screenFrame.height < $1.screenFrame.width * $1.screenFrame.height }),
              !target.text.isEmpty else {
            if shownFor != nil { hide() }
            cancelPending()
            return
        }
        if shownFor === target || paused { return }
        guard visit.mayShow(ObjectIdentifier(target)) else {
            cancelPending()
            hide()
            return
        }
        startTip(for: target)
    }

    private func startTip(for view: any ArcTooltipTarget) {
        if view.alwaysWaits {
            // A tab's tip waits whatever was up before it: the last tab's goes as the pointer leaves it (#944).
            if panel != nil { hide() }
        } else if panel != nil || Date().timeIntervalSince(lastHiddenAt) < Self.warmWindow {
            show(for: view)
            return
        }
        // On mouse idle: every move restarts the wait.
        pendingFor = view
        timer?.invalidate()
        let activeWhenWaitBegan = NSApp.isActive
        timer = Timer.scheduledTimer(withTimeInterval: view.idleDelay, repeats: false) { [weak self, weak view] _ in
            Task { @MainActor in
                guard let self, let view, self.pendingFor === view, !self.paused else { return }
                // Checked again as the wait ends, as Arc does (#1732): its control went from under a resting pointer
                // without an exit (#527), another app's window came over it (a capture tool's), or Cra lost the focus.
                let mouse = NSEvent.mouseLocation
                guard TooltipGate.mayShow(pointerOnControl: Self.ownsTip(view, at: mouse),
                                          ownWindowFrontmost: Self.craWindowFrontmost(at: mouse),
                                          activeWhenWaitBegan: activeWhenWaitBegan, activeNow: NSApp.isActive) else {
                    self.cancelPending()
                    return
                }
                self.show(for: view)
            }
        }
    }

    /// Whether the frontmost window under a screen point is one of Cra's, not another app's (#1732). With none found
    /// there is nothing over Cra's.
    static func craWindowFrontmost(at mouse: NSPoint) -> Bool {
        let number = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0)
        return number <= 0 || NSApp.window(withWindowNumber: number) != nil
    }

    /// Where the pointer is on `view`: its frame on screen, for an AppKit control only the part of
    /// it that can be on screen. A tracking area covers a visible rect that its superviews don't cut
    /// (`NSView.shownRect`): another space's tab beside the sidebar, under the page, had its name
    /// come up by a pointer resting on the page (#527).
    static func pointerArea(of view: any ArcTooltipTarget) -> NSRect {
        guard let v = view as? NSView, let w = v.window else { return view.screenFrame }
        return view.screenFrame.intersection(w.convertToScreen(v.convert(v.shownRect, to: nil)))
    }

    /// Whether the pointer is on `view`'s control and not on a view of its window drawn over it: Library's
    /// downloads over the tab list showed the names of the tabs under them (#770). An anchor takes no clicks:
    /// the control it fills is what the pointer is on.
    static func isUncovered(_ view: any ArcTooltipTarget, at mouse: NSPoint) -> Bool {
        guard let v = view as? NSView else { return true }
        return ((v is ArcTooltipAnchorView ? v.superview : nil) ?? v).isUncovered(atScreenPoint: mouse)
    }

    /// A pointer at `mouse` is in `view`'s area and on it, not on something over it: its tip may show.
    static func ownsTip(_ view: any ArcTooltipTarget, at mouse: NSPoint) -> Bool {
        if let anchor = view as? ArcTooltipAnchorView, !anchor.allowsPresentation() { return false }
        return pointerArea(of: view).contains(mouse) && isUncovered(view, at: mouse)
    }

    /// Withdraw this anchor's pending and displayed tip, without affecting other windows.
    func withdraw(_ view: any ArcTooltipTarget) {
        hovered.removeAll { $0.view === view || $0.view == nil }
        visit.pointerLeft(ObjectIdentifier(view))
        if pendingFor === view { cancelPending() }
        if shownFor === view {
            removePanel()
            lastHiddenAt = .distantPast
        }
    }

    func mouseExited(_ view: any ArcTooltipTarget) {
        hovered.removeAll { $0.view === view || $0.view == nil }
        visit.pointerLeft(ObjectIdentifier(view))
        if pendingFor === view { cancelPending() }
        if shownFor === view { hide() }
        // Leaving a close button for the rest of its row hands the tip back to the row.
        if let outer = hovered.last?.view, outer.hostWindow != nil { mouseMoved(in: outer) }
    }

    /// A click or key press: the next tip waits for the pointer to rest again, so a row that
    /// slides under the pointer after the click doesn't pop its tip.
    func dismiss() {
        cancelPending()
        hide()
        lastHiddenAt = .distantPast
    }

    private func cancelPending() {
        timer?.invalidate()
        timer = nil
        pendingFor = nil
    }

    /// Testing: whether a tip is on screen.
    var debugShown: Bool { panel != nil }
    /// The tones of the tip on screen, for scenarios: light or dark by its fill, little for Little Arc's (#1100).
    var debugTones: String {
        guard panel != nil else { return "none" }
        guard let t = shownTones else { return "little" }
        return 0.2126 * t.fill.r + 0.7152 * t.fill.g + 0.0722 * t.fill.b > 0.5 ? "light" : "dark"
    }
    private var shownTones: TooltipTones?
    /// Testing: the shown tip's pointed corner (#944), "none" for a tip with every corner round.
    var debugPointing: String { (panel?.contentView as? ArcTooltipLabel)?.pointing.map { "\($0)" } ?? "none" }
    /// Testing: where the shown tip is on the screen.
    var debugFrame: NSRect { panel?.frame ?? .zero }
    /// Testing: whether the pointed outline covers the shown tip (ArcTooltipLabel.debugOutline).
    var debugOutline: String { (panel?.contentView as? ArcTooltipLabel)?.debugOutline ?? "none" }

    /// Testing: what the shown tip reads (#944), "none" without one.
    var debugText: String { (panel?.contentView as? ArcTooltipLabel)?.debugText ?? "none" }

    /// Testing: `target`'s own tip, without a pointer, and its size once shown.
    /// The tip of a target that follows the pointer hangs from the middle of the target, as when the pointer rests
    /// there, not from wherever the Mac's own pointer is: off the test window's screen, that put the tip above it,
    /// pointed at its bottom (#1119's scenario).
    func debugShow(for target: any ArcTooltipTarget) -> NSSize {
        debugPointer = NSPoint(x: target.screenFrame.midX, y: target.screenFrame.midY)
        defer { debugPointer = nil }
        show(for: target)
        return panel?.frame.size ?? .zero
    }

    /// Testing: the pointer a tip shown by `debugShow(for:)` hangs from.
    private var debugPointer: NSPoint?

    /// Testing: the shown tip's caps with the pressed ones in brackets, "[⇧] ⌘ C" ("none" without a tip), and whether
    /// the pointer resting on the last `debugShow(_:in:at:)` tip's control may bring it (#2154).
    var debugKeys: String {
        let caps = label.map { l in zip(l.keys.caps, l.debugSunkCaps).map { $1 ? "[\($0)]" : $0 }.joined(separator: " ") } ?? "none"
        return "caps=\(caps) returns=\(debugAnchor.map { visit.mayShow(ObjectIdentifier($0)) ? "1" : "0" } ?? "-")"
    }
    /// Testing: what the caps' last change moved (#2154).
    var debugSink: String { label?.debugSink ?? "none" }
    private weak var debugAnchor: ArcTooltipAnchorView?
    /// Testing: the pointer leaves that control.
    func debugLeave() { if let debugAnchor { mouseExited(debugAnchor) } }

    /// Testing: the tip for `help` over a rect of `view`, without a pointer.
    func debugShow(_ help: String, in view: NSView, at rect: NSRect) {
        let a = ArcTooltipAnchorView(frame: rect)
        debugAnchor = a
        (a.text, a.keys) = TooltipShortcut.split(help)
        view.addSubview(a)
        show(for: a)
    }

    /// Testing: the tip of the n-th space icon (1-based, left to right) in the dock under `view`,
    /// or with 0 the Library button's.
    func debugShowSpaceTip(_ n: Int, in view: NSView) {
        func all<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] { v.subviews.flatMap { ($0 as? T).map { [$0] } ?? all($0, t) } }
        if n == 0, let library = all(view, LibraryButtonView.self).first,
           let tip = all(library, ArcTooltipAnchorView.self).first(where: { $0.placement == .trailing }) {
            show(for: tip)
            return
        }
        let cells = all(view, SpaceCellView.self).filter { $0.window != nil }.sorted { $0.screenFrame.minX < $1.screenFrame.minX }
        guard n >= 1, n <= cells.count else { return }
        show(for: cells[n - 1])
    }

    private func show(for view: any ArcTooltipTarget) {
        cancelPending()
        guard let window = view.hostWindow, !view.text.isEmpty else { return }
        if let anchor = view as? ArcTooltipAnchorView, !anchor.allowsPresentation() { return }
        removePanel()
        guard window.takesHoverPanels, !Self.blockedBySheet(window) else { return }
        let p = LittleTooltipPanel()
        let option = NSEvent.modifierFlags.contains(.option) ? view.optionText : nil
        let spaceTones = tones(window)
        shownTones = spaceTones
        let colors = spaceTones.map(ArcTooltipLabel.Colors.init) ?? .little
        let label = ArcTooltipLabel(text: option ?? view.text, keys: option == nil ? view.keys : [],
                                    subtitle: option == nil ? view.subtitle : nil, badge: option == nil ? view.badge : nil,
                                    colors: colors, wrapsFullTitle: view.wrapsFullTitle)
        // Keys held for another app aren't this tip's, and Cra isn't told when they're let go.
        if NSApp.isActive { label.keys.hold(modifiers: NSEvent.modifierFlags.rawValue) }
        let size = label.frame.size
        p.contentView = label
        // Buttons: off the bottom-trailing corner of a 16 pt box around the glyph.
        // Rows: Arc's .cursor anchor, 13 pt right of and 14 pt below the pointer.
        // Space icons: centred, its bottom 19.75 pt above the icon's centre. The Library button:
        // 19.5 pt right of its centre, centred on it (Arc 1.171, 2x, 3 Nov 2026).
        let r = view.screenFrame
        let mouse = debugPointer ?? NSEvent.mouseLocation
        var origin: NSPoint
        switch view.placement {
        case .above: origin = NSPoint(x: r.midX - size.width / 2, y: r.midY + 19.75)
        case .trailing: origin = NSPoint(x: r.midX + 19.5, y: r.midY - size.height / 2)
        case .corner:
            let anchor = view.followsCursor ? NSPoint(x: mouse.x + 13, y: mouse.y - 14) : NSPoint(x: r.midX + 8, y: r.midY - 7)
            origin = NSPoint(x: anchor.x, y: anchor.y - size.height)
        case .siteTile: origin = SiteControlTip.tile(r, size: size)
        case .siteBadge: origin = SiteControlTip.badge(r, size: size)
        }
        let hung = origin
        var above = false
        if let screen = window.screen?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
            if origin.y < screen.minY + 4 { origin.y = (view.followsCursor ? mouse.y : r.midY) + 7; above = true }
        }
        if view.placement == .corner {
            label.pointing = TooltipCorner.pointed(followsPointer: view.followsCursor, above: above, pushedSideways: origin.x != hung.x)
        }
        // Pushed along by the screen's edge, its corner no longer lies on what it names.
        if origin == hung {
            if view.placement == .siteTile { label.pointing = .bottomLeading }
            if view.placement == .siteBadge { label.pointing = .topLeading }
        }
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        // Through Objective-C, which can catch: a remote view (ViewBridge) in the window's group threw while AppKit
        // ordered a tip in on a macOS 27.0 beta, past blockedBySheet, and quit Cra (crash-tooltip-attach-exception,
        // 0.1.59). No tip that time; the next hover tries again.
        armAttachThrow(p)
        let thrown = craAttachChildWindow(window, p, ordered: .above)
        disarmAttachThrow()
        if let thrown {
            window.removeChildWindow(p)
            p.orderOut(nil)
            CraLog.note("tooltip: AppKit threw showing it: \(thrown)")
            return
        }
        panel = p
        shownFor = view
        view.onShow?()
    }

    /// Whether a sheet that `window` isn't part of is open on it or a window it is docked in. Such
    /// a window takes no input, and adding a tip to its group orders the sheet again: a Save
    /// panel's remote view threw from that on macOS 27.0 and quit Cra (0.1.45 crash report).
    private static func blockedBySheet(_ window: NSWindow) -> Bool {
        var chain: [NSWindow] = []
        var next: NSWindow? = window
        while let w = next {
            chain.append(w)
            next = w.parent ?? w.sheetParent
        }
        return chain.contains { w in
            guard let sheet = w.attachedSheet else { return false }
            return !chain.contains { $0 === sheet }
        }
    }

    private func hide(fade: TimeInterval = 0.06) {
        guard let p = panel else { return }
        panel = nil
        shownFor = nil
        lastHiddenAt = Date()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fade
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.parent?.removeChildWindow(p)
            p.orderOut(nil)
        })
    }

    /// `cra://debug?tooltipAttachThrows=<n>`: the next `n` tips throw while AppKit orders them in, as a macOS 27.0
    /// beta's remote view did (crash-tooltip-attach-exception): from an observer of the notification AppKit posts
    /// inside `addChildWindow(_:ordered:)` before the window shows, as PictureInPictureChrome's hook does.
    private var attachThrows = 0
    private var attachThrowObserver: NSObjectProtocol?
    func debugAttachThrows(_ count: Int) { attachThrows = max(count, 0) }

    private func armAttachThrow(_ tip: NSWindow) {
        guard attachThrows > 0 else { return }
        attachThrows -= 1
        attachThrowObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("_NSWindowWillBecomeVisible"),
                                                                     object: tip, queue: nil) { _ in
            NSException(name: .internalInconsistencyException, reason: "tooltipAttachThrows: a view threw as its window showed",
                        userInfo: nil).raise()
        }
    }

    private func disarmAttachThrow() {
        attachThrowObserver.map(NotificationCenter.default.removeObserver)
        attachThrowObserver = nil
    }

    private func removePanel() {
        guard let p = panel else { return }
        panel = nil
        shownFor = nil
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
    }
}

/// What a tip belongs to: an AppKit control's anchor view, or a SwiftUI view's hover.
@MainActor
protocol ArcTooltipTarget: AnyObject {
    var text: String { get }
    var keys: [String] { get }
    var followsCursor: Bool { get }
    var subtitle: String? { get }
    var optionText: String? { get }
    var onShow: (() -> Void)? { get }
    var screenFrame: NSRect { get }
    var hostWindow: NSWindow? { get }
    /// A profile pill after the text (Arc's space icons).
    var badge: String? { get }
    /// How long the pointer rests before the tip shows.
    var idleDelay: TimeInterval { get }
    /// Waits its delay even when another tip was just up (Arc's tab tips, #944); other controls' tips show at once then.
    var alwaysWaits: Bool { get }
    var placement: ArcTooltipPlacement { get }
    /// Lets help that carries several sentences display all its lines.
    var wrapsFullTitle: Bool { get }
}

extension ArcTooltipTarget {
    var wrapsFullTitle: Bool { false }
    var badge: String? { nil }
    var idleDelay: TimeInterval { ArcTooltipController.idleDelay }
    var alwaysWaits: Bool { false }
    var placement: ArcTooltipPlacement { .corner }
}

/// Where a control's tip goes (Arc: ArcTooltipConfiguration.preferredAnchor).
enum ArcTooltipPlacement {
    /// Off the bottom-trailing corner, or by the pointer for `followsCursor`.
    case corner
    /// Centred above (the dock's space icons).
    case above
    /// Beside it, centred (the dock's Library button).
    case trailing
    /// Up and to the right from the top right corner of an extension's tile in the Site Control Center, and down and to
    /// the right from its pin badge, each from a square corner (SiteControlTip, #1815).
    case siteTile
    case siteBadge
}

/// Tracks the pointer over an AppKit control without taking its clicks.
final class ArcTooltipAnchorView: NSView, ArcTooltipTarget {
    var wrapsFullTitle = false
    /// For scenarios (#1172): how many anchors have left their window, each one ending its tip's wait.
    static var debugDetaches = 0
    var text = ""
    var allowsPresentation: () -> Bool = { true }

    func withdrawTip() { MainActor.assumeIsolated { ArcTooltipController.shared.withdraw(self) } }
    var keys: [String] = []
    var followsCursor = false
    /// A second, dimmer line (Arc's SidebarCellTooltipView subtitle, e.g. "Double-click to rename").
    var subtitle: String?
    /// Shown instead while ⌥ is held (the split close button un-splits on ⌥-click).
    var optionText: String?
    /// How long the pointer rests before the tip shows, when it isn't the usual wait: the (i) on
    /// Arc's Create a Space page shows its tip as the pointer arrives.
    var delay: TimeInterval?
    var idleDelay: TimeInterval { delay ?? ArcTooltipController.idleDelay }
    var onShow: (() -> Void)?
    var placement = ArcTooltipPlacement.corner

    var screenFrame: NSRect { window?.convertToScreen(convert(bounds, to: nil)) ?? .zero }
    var hostWindow: NSWindow? { window }

    /// For AppKit controls: an anchor filling `control`.
    static func attach(to control: NSView, help: String) -> ArcTooltipAnchorView {
        let a = ArcTooltipAnchorView(frame: control.bounds)
        a.autoresizingMask = [.width, .height]
        (a.text, a.keys) = TooltipShortcut.split(help)
        control.addSubview(a)
        return a
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        // activeAlways: the key window is usually a Chromium page window, not the sidebar's.
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
        // Rebuilt under the pointer (its control moved): no mouseEntered comes, so only this gets the mouseExited.
        // Its bounds too: a view's visible rect can reach past them (Clear's, #1748).
        if let w = window, case let p = convert(w.mouseLocationOutsideOfEventStream, from: nil), bounds.contains(p), visibleRect.contains(p) {
            options.insert(.assumeInside)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { MainActor.assumeIsolated { ArcTooltipController.shared.mouseMoved(in: self) } }
    override func mouseMoved(with event: NSEvent) { MainActor.assumeIsolated { ArcTooltipController.shared.mouseMoved(in: self) } }
    override func mouseExited(with event: NSEvent) { MainActor.assumeIsolated { ArcTooltipController.shared.mouseExited(self) } }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        // Row buttons vanish when the row loses hover; their tip goes with them.
        if newWindow == nil, window != nil {
            Self.debugDetaches += 1
            MainActor.assumeIsolated { ArcTooltipController.shared.mouseExited(self) }
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

/// A SwiftUI view's tip, fed by its hover. No AppKit view per tip: the sidebar has hundreds of
/// rows and buttons across its spaces, and an anchor view in each one had SwiftUI move every
/// one of them, AppKit redo their tracking areas and rebuild its key view loop on every frame
/// of a space swipe or sidebar scroll.
@MainActor
private final class ArcTooltipSource: ArcTooltipTarget {
    var text = ""
    var keys: [String] = []
    var followsCursor = false
    var subtitle: String?
    var optionText: String?
    var onShow: (() -> Void)?
    var size = CGSize.zero
    /// The view's frame on screen, worked out from the last hover: the pointer's screen
    /// position and its position in the view.
    private(set) var screenFrame = NSRect.zero
    private(set) weak var hostWindow: NSWindow?

    /// Called on every pointer move. The window under the pointer is a window server query,
    /// so it is looked up once per visit (`entered`), not per move.
    func hovered(at local: CGPoint, entered: Bool) {
        let mouse = NSEvent.mouseLocation
        // SwiftUI's local y grows downwards, the screen's upwards.
        screenFrame = NSRect(x: mouse.x - local.x, y: mouse.y + local.y - size.height, width: size.width, height: size.height)
        if entered || hostWindow == nil {
            hostWindow = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0))
        }
    }

    /// Between the pointer arriving and leaving.
    var isHovered = false
}

private struct ArcTooltipModifier: ViewModifier {
    let text: String
    let keys: [String]
    let followsCursor: Bool
    let subtitle: String?
    let optionText: String?
    let onShow: (() -> Void)?
    @State private var source = ArcTooltipSource()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { source.size = $0 }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    source.text = text
                    source.keys = keys
                    source.followsCursor = followsCursor
                    source.subtitle = subtitle
                    source.optionText = optionText
                    source.onShow = onShow
                    source.hovered(at: location, entered: !source.isHovered)
                    source.isHovered = true
                    ArcTooltipController.shared.mouseMoved(in: source)
                case .ended:
                    source.isHovered = false
                    ArcTooltipController.shared.mouseExited(source)
                }
            }
            // Row buttons vanish when the row loses hover; their tip goes with them.
            .onDisappear { ArcTooltipController.shared.mouseExited(source) }
    }
}

extension View {
    /// Arc-style tooltip. A trailing shortcut in parentheses, "Close Tab (⌘W)", becomes key caps.
    /// `followsCursor` places it by the pointer (Arc's sidebar rows and tiles) instead of the control.
    func arcTooltip(_ help: String, followsCursor: Bool = false, subtitle: String? = nil,
                    optionHelp: String? = nil, onShow: (() -> Void)? = nil) -> some View {
        let (text, keys) = TooltipShortcut.split(help)
        return modifier(ArcTooltipModifier(text: text, keys: keys, followsCursor: followsCursor, subtitle: subtitle,
                                           optionText: optionHelp, onShow: onShow))
    }
}

/// The tip itself: 28 pt capsule in the window's space tones with a one-pixel ring of white at
/// 10 %, 12 pt medium text, then 19 pt key caps 6 pt on, 3 pt apart and 10 pt from the end: a face
/// inset 1 pt on the sides and top and 2.5 pt at the bottom, over the darker edge (Arc 1.171, 2x
/// captures of "View Library ⇧⌘L" and the space icons; Little Arc's larger tip is LittleTooltip).
/// A cap whose key is held sinks onto its edge (TooltipKeys.face, #2154).
/// A space icon's tip adds its profile in a pill between the text and the caps.
final class ArcTooltipLabel: NSView {
    static let maxTextWidth: CGFloat = 280
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let cap: CGFloat = 19
    private static let capGap: CGFloat = 3
    private static let textToCaps: CGFloat = 6
    private static let capsTrailing: CGFloat = 10

    struct Colors {
        var fill, title, cap, capGlyph, capEdge: NSColor

        init(fill: NSColor, title: NSColor, cap: NSColor, capGlyph: NSColor, capEdge: NSColor) {
            (self.fill, self.title, self.cap, self.capGlyph, self.capEdge) = (fill, title, cap, capGlyph, capEdge)
        }

        init(_ t: TooltipTones) {
            self.init(fill: NSColor(t.fill), title: NSColor(t.title), cap: NSColor(t.badge), capGlyph: NSColor(t.ink),
                      capEdge: NSColor(t.badge.mixed(with: t.ink, 0.5)))
        }

        /// Little Arc's tip, whatever space is focused.
        static let little = Colors(fill: NSColor(LittlePalette.tooltip), title: NSColor(LittlePalette.tooltipText),
                                   cap: NSColor(LittlePalette.tooltipCap), capGlyph: NSColor(LittlePalette.tooltipCapGlyph),
                                   capEdge: NSColor(red: 119 / 255, green: 122 / 255, blue: 211 / 255, alpha: 1))
    }

    static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    private let title = NSTextField(wrappingLabelWithString: "")
    private let sub = NSTextField.sidebarLabel(size: 11)
    /// What it reads, for scenarios: the title, then " / " and the subtitle when it has one.
    var debugText: String { title.stringValue + (sub.superview == nil ? "" : " / " + sub.stringValue) }
    private var caps: [NSView] = []
    private var faces: [(face: NSView, glyph: NSView)] = []
    /// The caps' keys, and which are held.
    var keys: TooltipKeys { didSet { if keys.down != oldValue.down { sinkFaces() } } }
    /// Testing: what the caps' last change moved, "bounds position", or "none" when they jumped.
    private(set) var debugSink = "none"
    /// Testing: which caps are drawn down.
    var debugSunkCaps: [Bool] { faces.map { $0.face.frame.minY < TooltipKeys.face(side: Self.cap, down: false).minY } }
    private var pill: ProfilePill?
    private let multiline: Bool

    init(text: String, keys: [String], subtitle: String? = nil, badge: String? = nil, colors: Colors = .little, wrapsFullTitle: Bool = false) {
        let wraps = Self.width(of: text) > Self.maxTextWidth
        multiline = wraps || subtitle != nil
        self.keys = TooltipKeys(caps: keys)
        super.init(frame: .zero)
        wantsLayer = true
        // Two or more lines get a rounded rectangle (Cra's choice; Arc's multi-line tip wasn't observed).
        layer?.backgroundColor = colors.fill.cgColor
        layer?.borderColor = colors.fill.blended(withFraction: 0.1, of: .white)?.cgColor
        layer?.cornerRadius = multiline ? 10 : 14
        title.font = Self.font
        title.textColor = colors.title
        title.stringValue = text
        // Long titles wrap at a fixed width (ArcTooltipConfiguration.maxWidth; Arc's value is unknown).
        title.maximumNumberOfLines = wraps ? (wrapsFullTitle ? 0 : 3) : 1
        title.lineBreakMode = wraps ? .byWordWrapping : .byClipping
        title.cell?.truncatesLastVisibleLine = !wrapsFullTitle
        addSubview(title)
        if let subtitle {
            sub.stringValue = subtitle
            sub.textColor = colors.title.withAlphaComponent(0.6)
            addSubview(sub)
        }
        if let badge, !multiline {
            let p = ProfilePill(name: badge, fill: colors.cap, ink: colors.capGlyph)
            pill = p
            addSubview(p)
        }
        for k in keys {
            let edge = NSView()
            edge.wantsLayer = true
            edge.layer?.backgroundColor = colors.capEdge.cgColor
            edge.layer?.cornerRadius = 4.5
            edge.layer?.cornerCurve = .continuous
            let face = NSView()
            face.wantsLayer = true
            face.layer?.backgroundColor = colors.cap.cgColor
            face.layer?.cornerRadius = 3.5
            face.layer?.cornerCurve = .continuous
            edge.addSubview(face)
            let glyph = NSTextField.sidebarLabel(size: 10, weight: .bold)
            glyph.stringValue = k
            glyph.textColor = colors.capGlyph
            glyph.alignment = .center
            face.addSubview(glyph)
            faces.append((face, glyph))
            caps.append(edge)
            addSubview(edge)
        }
        layoutFaces()
        layoutContent()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The caps go down and up in `TooltipKeys.sink`; at once before the tip is on screen (keys held as it opens) and with
    /// Reduce Motion.
    private func sinkFaces() {
        if window == nil || ReduceMotion.isOn {
            // The last move may still be on them.
            for f in faces { f.face.layer?.removeAllAnimations(); f.glyph.layer?.removeAllAnimations() }
            layoutFaces()
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = TooltipKeys.sink
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                layoutFaces()
            }
        }
        let moved = Set(faces.flatMap { $0.face.layer?.movingKeyPaths ?? [] }.map { String($0.prefix { $0 != "." }) })
        debugSink = moved.isEmpty ? "none" : moved.sorted().joined(separator: " ")
    }

    private func layoutFaces() {
        for (view, down) in zip(faces, keys.down) {
            let r = TooltipKeys.face(side: Self.cap, down: down)
            view.face.frame = r
            view.glyph.frame = NSRect(x: -SidebarText.inset, y: (r.height - 13) / 2, width: r.width + 2 * SidebarText.inset, height: 13)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layer?.borderWidth = pointing == nil ? 1 / (window?.backingScaleFactor ?? 2) : 0
        applyPointing()
    }

    /// The panel sizes the tip after its outline is cut (contentView = takes the panel's first 120 x 28 pt, the
    /// pointed corner is set, then the panel takes the tip's size): the outline follows every resize, or a wider tip
    /// loses its end and a wrapped one its top lines.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if pointing != nil { applyPointing() }
    }

    /// The corner on what the tip names: nearly square, the others round, as Arc's are (giladgd's screenshots of a tab's
    /// tip, #944, 4 pt at 1x, and of a button's, #1769). CraCore TooltipCorner says which.
    typealias Pointing = TooltipCorner
    static let pointedRadius: CGFloat = 4
    var pointing: Pointing? { didSet { applyPointing() } }
    private let edge = CAShapeLayer()

    /// Testing: "fits" when the pointed outline covers the whole tip, else the outline's size against the tip's
    /// ("none" with every corner round).
    var debugOutline: String {
        guard pointing != nil, let box = (layer?.mask as? CAShapeLayer)?.path?.boundingBox else { return "none" }
        let off = [box.minX - bounds.minX, box.minY - bounds.minY, box.maxX - bounds.maxX, box.maxY - bounds.maxY]
        if off.allSatisfy({ abs($0) < 0.5 }) { return "fits" }
        return "\(Int(box.width))x\(Int(box.height)) of \(Int(bounds.width))x\(Int(bounds.height))"
    }

    private func applyPointing() {
        guard let layer else { return }
        guard let pointing else {
            layer.mask = nil
            edge.removeFromSuperlayer()
            return
        }
        let path = Self.outline(bounds, radius: layer.cornerRadius, pointed: pointing)
        let mask = CAShapeLayer()
        mask.path = path
        layer.mask = mask
        layer.borderWidth = 0
        edge.path = path
        edge.fillColor = nil
        edge.strokeColor = layer.borderColor
        // Half the stroke falls outside the mask: twice the hairline leaves one.
        edge.lineWidth = 2 / (window?.backingScaleFactor ?? 2)
        if edge.superlayer == nil { layer.addSublayer(edge) }
    }

    /// The tip's outline in its layer (y up): `radius` at every corner but the pointed one.
    static func outline(_ r: CGRect, radius: CGFloat, pointed: Pointing) -> CGPath {
        let tl = pointed == .topLeading ? pointedRadius : radius
        let bl = pointed == .bottomLeading ? pointedRadius : radius
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + tl, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.minY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: bl)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: tl)
        p.closeSubpath()
        return p
    }

    private var titleSize: NSSize {
        let w = min(Self.maxTextWidth, ceil(Self.width(of: title.stringValue)))
        let h = title.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w + 2 * SidebarText.inset, height: 1000)).height ?? 15
        return NSSize(width: w, height: ceil(h))
    }

    /// Lays the label out and sizes the view to fit (SwiftUI's .fixedSize()).
    private func layoutContent() {
        let ts = titleSize
        let subSize = sub.superview == nil ? .zero : NSSize(width: ceil(sub.attributedStringValue.size().width), height: 14)
        let textW = max(ts.width, subSize.width)
        let textH = ts.height + (sub.superview == nil ? 0 : 1 + subSize.height)
        let keysW = caps.isEmpty ? 0 : CGFloat(caps.count) * Self.cap + CGFloat(caps.count - 1) * Self.capGap
        let pillW = pill.map { ProfilePill.gap + $0.frame.width } ?? 0
        let contentH = max(textH, caps.isEmpty ? 0 : Self.cap)
        let h = max(28, contentH + (multiline ? 12 : 0))
        let trailing: CGFloat = !caps.isEmpty ? Self.capsTrailing : pill != nil ? ProfilePill.trailing : 10
        let w = 10 + textW + pillW + (caps.isEmpty ? 0 : Self.textToCaps + keysW) + trailing
        setFrameSize(NSSize(width: ceil(w), height: ceil(h)))
        // VStack(spacing: 1), centred.
        let top = (h + textH) / 2
        title.frame = NSRect(x: 10 - SidebarText.inset, y: top - ts.height, width: ts.width + 2 * SidebarText.inset, height: ts.height)
        sub.frame = NSRect(x: 10 - SidebarText.inset, y: top - ts.height - 1 - subSize.height, width: subSize.width + 2 * SidebarText.inset, height: subSize.height)
        var x = 10 + textW
        if let pill {
            pill.setFrameOrigin(NSPoint(x: x + ProfilePill.gap, y: (h - pill.frame.height) / 2))
            x += pillW
        }
        x += Self.textToCaps
        for c in caps {
            c.frame = NSRect(x: x, y: (h - Self.cap) / 2, width: Self.cap, height: Self.cap)
            x += Self.cap + Self.capGap
        }
    }
}

/// The profile in a space icon's tip (Arc's tooltip on SidebarDock items): a pill of the caps'
/// colour holding a smiley avatar and the profile's name, both in the caps' glyph colour. The
/// smiley is the same for every profile: it marks the pill as a
/// profile, it isn't the profile's icon. Arc 1.171, 2x captures of "Personal [Default] ⌃1" and
/// "Work [Work] ⌃2" (3 Nov 2026): pill 22 pt tall, 6 pt from the space's name and from the caps,
/// avatar 6 pt in, then the name in 11 pt medium (a size smaller than the tip's text) 3 pt on and
/// 6 pt from the pill's end. A Default-profile space says "Default".
final class ProfilePill: NSView {
    static let height: CGFloat = 22
    static let avatar: CGFloat = 14
    /// From the space's name to the pill.
    static let gap: CGFloat = 6
    /// From the pill to the tip's end when no caps follow (the pill's inset from the capsule).
    static let trailing: CGFloat = 3
    private static let leading: CGFloat = 6
    private static let nameGap: CGFloat = 3
    private static let nameTrailing: CGFloat = 6
    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)

    init(name: String, fill: NSColor, ink: NSColor) {
        let font = Self.font
        let label = NSTextField.sidebarLabel(size: font.pointSize)
        label.font = font
        label.stringValue = name
        label.textColor = ink
        label.lineBreakMode = .byClipping
        let textW = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        let w = Self.leading + Self.avatar + Self.nameGap + textW + Self.nameTrailing
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: Self.height))
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        layer?.cornerRadius = Self.height / 2
        let face = ProfileAvatarView(frame: NSRect(x: Self.leading, y: (Self.height - Self.avatar) / 2, width: Self.avatar, height: Self.avatar))
        face.ink = ink
        addSubview(face)
        let th = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: Self.leading + Self.avatar + Self.nameGap - SidebarText.inset, y: (Self.height - th) / 2,
                             width: textW + 2 * SidebarText.inset, height: th)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Arc's 14 pt profile smiley (ARC_ProfilesUI "archie", a template image): a disc of the ink at
/// 10 %, two upright eyes and a smile at full ink. Redrawn from the image's 2x pixels.
final class ProfileAvatarView: NSView {
    var ink = NSColor.black { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    /// The profile face on its own, for the Create a Space form.
    static func faceImage(side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            // Without the disc, the features can use more of the icon's frame.
            drawFace(in: rect.insetBy(dx: -side / 8, dy: -side / 8), ink: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        ink.withAlphaComponent(26 / 255).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        Self.drawFace(in: bounds, ink: ink)
    }

    private static func drawFace(in rect: NSRect, ink: NSColor) {
        let k = rect.width / 14
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        ink.setFill()
        for x in [4.5, 8.0] {
            let eye = NSRect(origin: at(x, 3), size: NSSize(width: 1.5 * k, height: 4 * k))
            NSBezierPath(roundedRect: eye, xRadius: 0.75 * k, yRadius: 0.75 * k).fill()
        }
        // Fitted to the image's alpha at 1x and 2x (RMS 1.7/255): a quadratic, control point (7, 11.2).
        let smile = NSBezierPath()
        smile.move(to: at(4.1, 9.6))
        smile.curve(to: at(9.9, 9.6), controlPoint1: at(6.03, 10.67), controlPoint2: at(7.97, 10.67))
        smile.lineWidth = 1.35 * k
        smile.lineCapStyle = .round
        ink.setStroke()
        smile.stroke()
    }
}
