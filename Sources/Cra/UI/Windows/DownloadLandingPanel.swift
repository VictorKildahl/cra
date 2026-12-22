import AppKit
import QuartzCore

/// The Library button a download lands on while the sidebar is hidden (CraCore DownloadLandingButton, #2320). A panel
/// over the page's corner, so the page keeps its width and its layout.
@MainActor
final class DownloadLandingPanel {
    private weak var window: NSWindow?
    let panel: NSPanel
    private let button: DownloadLandingButtonView
    private let onRight: Bool
    private var leaving: DispatchWorkItem?
    private var resize: NSObjectProtocol?
    private(set) var badged = false
    /// cra://debug?downloadLandingHold=1: the button stays until 0, for a readout or a picture on a slow Mac.
    static var debugHeld = false
    var onClose: (() -> Void)?

    /// Where the thrown glyph stops, in screen points.
    let badgeCentre: NSPoint

    /// `page` is the page's frame in screen points.
    init(over window: NSWindow, page: NSRect, sidebarOnRight: Bool, press: @escaping () -> Void) {
        self.window = window
        onRight = sidebarOnRight
        let place = DownloadLandingButton.frame(onPage: page, sidebarOnRight: sidebarOnRight)
        badgeCentre = DownloadLandingButton.badgeCentre(on: place, sidebarOnRight: sidebarOnRight)
        // From the page's edge, which cuts the button off as it slides in, to past the badge and the shadow.
        let reach = DownloadLandingButton.inset + place.width + 16
        let frame = NSRect(x: sidebarOnRight ? page.maxX - reach : page.minX, y: page.minY, width: reach, height: reach)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        button = DownloadLandingButtonView(frame: place.offsetBy(dx: -frame.minX, dy: -frame.minY), press: press)
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        content.addSubview(button)
        panel.contentView = content
        button.placeBadge(at: NSPoint(x: badgeCentre.x - place.minX, y: badgeCentre.y - place.minY))
        window.addChildWindow(panel, ordered: .above)
        slide(in: true)
        // A child window keeps its place from the window's corner, which a resize moves.
        resize = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    /// The glyph is on the button after `delay`; the button leaves a moment later.
    func land(after delay: TimeInterval) {
        leaving?.cancel()
        let landed = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.badged = true
                self.button.showBadge()
                CraLog.note("Download landing: \(self.readout)")
                self.leave(after: DownloadLandingButton.stays)
            }
        }
        leaving = landed
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: landed)
    }

    private func leave(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Under the pointer it waits: someone is about to click it.
                if self.button.hovering || Self.debugHeld { self.leave(after: 0.5); return }
                self.slide(in: false)
            }
        }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func slide(in coming: Bool) {
        if !coming {
            // Let go of first: a download from here on gets a button of its own.
            let closed = onClose
            onClose = nil
            closed?()
        }
        guard !ReduceMotion.isOn, let layer = button.layer else {
            if !coming { close() }
            return
        }
        let away = (DownloadLandingButton.inset + DownloadLandingButton.size + 16) * (onRight ? 1 : -1)
        let x = CABasicAnimation(keyPath: "transform.translation.x")
        (x.fromValue, x.toValue) = coming ? (away, 0) : (0, away)
        x.duration = DownloadLandingButton.slide
        x.timingFunction = CAMediaTimingFunction(name: coming ? .easeOut : .easeIn)
        x.fillMode = .forwards
        x.isRemovedOnCompletion = coming
        CATransaction.begin()
        if !coming { CATransaction.setCompletionBlock { MainActor.assumeIsolated { self.close() } } }
        layer.add(x, forKey: "slide")
        CATransaction.commit()
    }

    func close() {
        leaving?.cancel()
        leaving = nil
        if let resize { NotificationCenter.default.removeObserver(resize) }
        resize = nil
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
        let closed = onClose
        onClose = nil
        closed?()
    }

    func press() { button.press() }

    /// For cra://debug?downloadLanding: the button from the window's left and bottom, and what's on it.
    var readout: String {
        guard let window else { return "none" }
        let b = panel.convertToScreen(button.convert(button.bounds, to: nil))
        return "button \(Int(b.width)) wide at \(Int(b.minX - window.frame.minX)),\(Int(b.minY - window.frame.minY)) \(badged ? "with the download on it\(button.clipsBadge ? ", cut off" : "")" : "waiting")"
    }
}

private final class DownloadLandingButtonView: NSView {
    private let glyph = LibraryGlyphView()
    /// The rounded fill on a layer of its own: AppKit clips a view whose layer has round corners, and the badge hangs over.
    private let fill = CALayer()
    private let badge = CALayer()
    /// For cra://debug?downloadLanding: the badge is cut off at the button's edge.
    var clipsBadge: Bool { layer?.masksToBounds == true || clipsToBounds }
    let press: () -> Void
    private(set) var hovering = false

    init(frame: NSRect, press: @escaping () -> Void) {
        self.press = press
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        fill.frame = bounds
        fill.backgroundColor = NSColor(DownloadLandingButton.fill).cgColor
        fill.cornerRadius = DownloadLandingButton.corner
        fill.cornerCurve = .continuous
        fill.shadowOpacity = 0.25
        fill.shadowRadius = 6
        fill.shadowOffset = .zero
        layer?.addSublayer(fill)
        glyph.wantsLayer = true
        glyph.dark = true
        glyph.setPressed(true, animated: false)
        glyph.frame = bounds
        addSubview(glyph)
        badge.bounds = CGRect(x: 0, y: 0, width: DownloadLandingButton.badge, height: DownloadLandingButton.badge)
        badge.contents = DownloadFlight.disc(DownloadLandingButton.badge, ring: 1.5, arrow: 0.48, weight: .bold)
        badge.contentsGravity = .resizeAspect
        badge.isHidden = true
        layer?.addSublayer(badge)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(TooltipShortcut.split(L10n.tr("View Library (⇧⌘L)")).0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func placeBadge(at centre: NSPoint) { badge.position = centre }

    func showBadge() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badge.contentsScale = window?.backingScaleFactor ?? 2
        badge.isHidden = false
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
