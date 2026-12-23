import AppKit
import QuartzCore

/// Arc's download animation (DownloadsUI.DownloadToLibrary: a window over the browser
/// window, a "projectile" icon with g, vx0, vy0, apex and apexTime, and a "bin" at the
/// Library button). Measured on Arc 1.170 at 60 fps, 27 Oct 2026:
/// - the glyph launches from the pointer as the download starts, rises 90 pt to its apex,
///   then falls under g ≈ 2630 pt/s² at a constant horizontal speed onto the Library
///   button (about 1.1 s for a launch from the top of a 1084 pt window);
/// - it is a navy disc with a light ring and a down arrow, 32 pt at launch, 48 pt at the
///   apex, shrinking linearly to 10 pt on arrival; it fades in over the climb, and the
///   arrow turns from ↘ to ↓ during the first half of the flight;
/// - a faint blue glow surrounds it;
/// - it falls on past the button and out of the window's bottom edge (#1747). Its path is CraCore's DownloadFlightPath.
@MainActor
enum DownloadFlight {
    private static let maxDiameter: CGFloat = 48
    private static var flights: [NSPanel] = []

    /// Returns the flight duration so a button can take over as the glyph arrives.
    @discardableResult
    static func launch(over window: NSWindow, from: NSPoint, to: NSPoint,
                       destination: DownloadFlightPath.Destination = .library) -> TimeInterval {
        let frame = window.frame
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        let view = FlippedView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        panel.contentView = view
        window.addChildWindow(panel, ordered: .above)

        // Top-left coordinates inside the panel, like Arc's window-sized view.
        func local(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y) }
        let path = DownloadFlightPath(start: local(from), end: local(to), destination: destination)
        let total = path.gone(below: frame.height)

        let icon = CALayer()
        icon.bounds = CGRect(x: 0, y: 0, width: maxDiameter, height: maxDiameter)
        icon.contents = glyph
        icon.contentsScale = window.backingScaleFactor
        icon.shadowColor = NSColor(red: 0.1, green: 0.42, blue: 0.85, alpha: 1).cgColor
        icon.shadowOpacity = 0.55
        icon.shadowRadius = 9
        icon.shadowOffset = .zero
        icon.opacity = 0
        view.layer?.addSublayer(icon)

        let samples = 66
        var positions: [NSValue] = [], transforms: [NSValue] = [], opacities: [NSNumber] = [], times: [NSNumber] = []
        for i in 0...samples {
            let p = CGFloat(i) / CGFloat(samples)
            let at = p * total
            positions.append(NSValue(point: path.point(at: at)))
            let d = path.diameter(at: at)
            let turn = min(1, at / path.landing / 0.5)
            let angle = -(1 - turn * turn * (3 - 2 * turn)) * (.pi / 4)  // ↘ (45°) eased to ↓
            var t = CATransform3DMakeScale(d / maxDiameter, d / maxDiameter, 1)
            t = CATransform3DRotate(t, angle, 0, 0, 1)
            transforms.append(NSValue(caTransform3D: t))
            opacities.append(NSNumber(value: Double(path.opacity(at: at))))
            times.append(NSNumber(value: Double(p)))
        }
        func track(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = values
            a.keyTimes = times
            a.calculationMode = .linear
            return a
        }
        let group = CAAnimationGroup()
        group.animations = [track("position", positions), track("transform", transforms), track("opacity", opacities)]
        group.duration = total
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false

        flights.append(panel)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                window.removeChildWindow(panel)
                panel.orderOut(nil)
                flights.removeAll { $0 === panel }
            }
        }
        icon.add(group, forKey: "flight")
        CATransaction.commit()
        return total
    }

    /// Only delay a newly inserted button. Further downloads land on the existing progress ring.
    static func land(on layer: CALayer, after duration: TimeInterval) {
        let arrival = layer.convertTime(CACurrentMediaTime(), from: nil) + duration
        if layer.animation(forKey: "downloadReveal") != nil {
            layer.removeAnimation(forKey: "downloadReveal")
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = DownloadFlightPath.handoff
            fade.beginTime = arrival - fade.duration
            fade.fillMode = .backwards
            layer.add(fade, forKey: "downloadArrival")
        }
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [1, 1.15, 1].map { NSValue(caTransform3D: layer.scaledAboutCentre($0)) }
        pulse.beginTime = arrival - 0.06
        pulse.duration = DownloadTuck.bounceDuration
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        layer.add(pulse, forKey: "downloadLanding")
    }

    /// The glyph at its largest: navy disc, light ring, down arrow.
    private static let glyph = disc(maxDiameter, ring: 2.5, arrow: 0.42, weight: .semibold)

    /// The same disc at another size, `arrow` its glyph's part of the diameter.
    static func disc(_ d: CGFloat, ring: CGFloat, arrow part: CGFloat, weight: NSFont.Weight) -> NSImage {
        NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            let disc = NSBezierPath(ovalIn: rect.insetBy(dx: ring / 2, dy: ring / 2))
            NSColor(red: 4 / 255, green: 7 / 255, blue: 42 / 255, alpha: 1).setFill()
            disc.fill()
            NSColor(red: 239 / 255, green: 239 / 255, blue: 1, alpha: 1).setStroke()
            disc.lineWidth = ring
            disc.stroke()
            let config = NSImage.SymbolConfiguration(pointSize: d * part, weight: weight)
                .applying(.init(paletteColors: [NSColor(red: 239 / 255, green: 239 / 255, blue: 1, alpha: 1)]))
            if let arrow = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let s = arrow.size
                arrow.draw(in: NSRect(x: (d - s.width) / 2, y: (d - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
    }
}
