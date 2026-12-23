import AppKit

/// The badge on the Library button's download bin while downloads run (#272), after Arc's
/// DownloadProgressBadge (BaseHomeComponents). Its fields: progress, a ring with its own opacity,
/// an icon by name and size, a completion mark that scales and fades in, and an overall scale and
/// opacity. Its size and colours are Arc 1.175's (CraCore's DownloadBin, #1172): a pale disc under a
/// ring in Arc's blue, standing in for the file while the download runs. Its timings are Cra's.
@MainActor
final class DownloadProgressBadgeView: NSView {
    static let size: CGFloat = DownloadBin.badgeSize
    /// This badge's diameter: the bin's, or the larger one a running row shows on Library ▸ Downloads.
    let side: CGFloat
    private let disc = CAShapeLayer()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let arrow = CALayer()
    private let check = CALayer()
    private var shown: Double?
    private var hideWork: DispatchWorkItem?

    init(side: CGFloat = DownloadProgressBadgeView.size) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        guard let layer else { return }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        disc.path = CGPath(ellipseIn: bounds, transform: nil)
        // The ring starts at 12 o'clock and runs clockwise (the layer is flipped: y down).
        let ringPath = CGMutablePath()
        ringPath.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: side / 2 - DownloadBin.ringWidth / 2,
                        startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        for l in [track, ring] {
            l.path = ringPath
            l.fillColor = nil
            l.lineWidth = DownloadBin.ringWidth
            l.lineCap = .round
        }
        ring.strokeEnd = 0
        for l in [arrow, check] {
            l.frame = bounds.insetBy(dx: side / 4, dy: side / 4)
            l.contentsGravity = .resizeAspect
        }
        check.opacity = 0
        for l in [disc, track, ring, arrow, check] { layer.addSublayer(l) }
        layer.opacity = 0
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel(L10n.tr("Downloads"))
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func paint() {
        // Arc's blue on its pale disc, on a light sidebar and on the Library's dark page alike.
        func color(_ c: RGB) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
        let ink = color(DownloadBin.ink)
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.fillColor = color(DownloadBin.disc).cgColor
        disc.shadowColor = NSColor.black.cgColor
        disc.shadowOpacity = 0.18
        disc.shadowRadius = 1.5
        disc.shadowOffset = CGSize(width: 0, height: 0.5)
        track.strokeColor = ink.withAlphaComponent(DownloadBin.trackOpacity).cgColor
        ring.strokeColor = ink.cgColor
        arrow.contents = Self.symbol("arrow.down", size: side * 0.45, ink: ink, scale: scale)
        check.contents = Self.symbol("checkmark", size: side * 0.45, ink: ink, scale: scale)
        for l in [arrow, check] { l.contentsScale = scale }
        CATransaction.commit()
    }

    private static func symbol(_ name: String, size: CGFloat, ink: NSColor, scale: CGFloat) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [ink]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }

    /// `progress` of the downloads still running, nil once none is; `finished` when the last one
    /// ended with a file. Arc's badge goes either way, with no check (DownloadBin.marksFinish, #1747).
    /// A row's badge (#1172): drawn at `progress` at once, without the bin's entrance, as the list redraws its rows.
    func set(progress: Double) {
        guard let layer else { return }
        hideWork?.cancel()
        hideWork = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [ring, track, arrow] { l.opacity = 1 }
        check.opacity = 0
        ring.strokeEnd = min(max(progress, 0), 1)
        layer.opacity = 1
        CATransaction.commit()
        shown = progress
    }

    /// For `cra://debug?downloadBadge=…` (#1747): whether the finished check shows.
    var showsCheck: Bool { check.opacity > 0 && (layer?.opacity ?? 0) > 0 }

    func show(progress: Double?, finished: Bool) {
        guard let layer else { return }
        let reduce = ReduceMotion.isOn
        if let progress {
            hideWork?.cancel()
            hideWork = nil
            CATransaction.begin()
            CATransaction.setAnimationDuration(reduce ? 0 : 0.2)
            if shown == nil {
                // In: whole at once, as the bin it stands on falls and fades in with it (DownloadLanding, #1747).
                CATransaction.setDisableActions(true)
                ring.opacity = 1
                track.opacity = 1
                arrow.opacity = 1
                check.opacity = 0
                check.transform = CATransform3DIdentity
                layer.opacity = 1
                CATransaction.setDisableActions(false)
            }
            ring.strokeEnd = progress
            CATransaction.commit()
            shown = progress
            return
        }
        guard shown != nil else { return }
        shown = nil
        // Arc's badge just goes as the file lands, with no check (#1747).
        guard DownloadBin.marksFinish(finished: finished) else { fadeOut(after: 0); return }
        // Done: the ring fills and fades, the arrow gives way to a check that scales in.
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduce ? 0 : 0.2)
        ring.strokeEnd = 1
        ring.opacity = 0
        track.opacity = 0
        arrow.opacity = 0
        check.opacity = 1
        CATransaction.commit()
        if !reduce { pop(check, from: 0.4) }
        fadeOut(after: 1.2)
    }

    private func pop(_ l: CALayer, from scale: CGFloat) {
        let a = CASpringAnimation(keyPath: "transform.scale")
        a.fromValue = scale
        a.toValue = 1
        a.damping = 14
        a.stiffness = 260
        a.duration = a.settlingDuration
        l.add(a, forKey: "pop")
    }

    private func fadeOut(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.shown == nil, let layer = self.layer else { return }
                CATransaction.begin()
                CATransaction.setAnimationDuration(ReduceMotion.isOn ? 0 : 0.2)
                layer.opacity = 0
                CATransaction.commit()
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
