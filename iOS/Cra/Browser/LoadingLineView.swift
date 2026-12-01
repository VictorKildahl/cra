import CraCore
import UIKit

/// The thin glowing line along the bottom bar's top edge while the page on screen loads (`MobileLoadingBar`, asked
/// for on 1 Dec 2026): a gradient from a purple tail to a blue head in a wide, faint glow of the same colours.
final class LoadingLineView: UIView {
    private(set) var line = MobileLoadingBar()
    private let glow = UIView()
    private let gradient = CAGradientLayer()
    /// The glow: the same gradient round the line, seen through the soft shadow of a band along it (`core`). The band
    /// itself sits far off the mask and its shadow is offset back, so only the blur shows.
    private let halo = CAGradientLayer()
    private let haloMask = CALayer()
    private let core = CALayer()
    /// A second glow stacked on it, tight: the same gradient through the 4 pt blur of a band the line's own size
    /// (`MobileLoadingBar.tightGlowRadius`).
    private let tightHalo = CAGradientLayer()
    private let tightMask = CALayer()
    private let tightCore = CALayer()
    /// How far the glow reaches past the line on every side, room for its blur.
    private static let reach: CGFloat = 80
    /// How far off the mask the band sits.
    private static let away: CGFloat = 2000
    /// The mask that fades the finished line out from left to right: clear behind its soft edge, opaque ahead of it.
    private let sweep = CAGradientLayer()
    /// The line's colours from its tail to its head.
    private static let colours = [0x9b4dff, 0x7d5cff, 0x5b70ff, 0x3b82ff].map { Palette.rgb($0).cgColor }
    /// Bumped by every change, so a finish whose fade an earlier load started can't hide a newer one.
    private var generation = 0
    /// When the line's last growth reaches its width on screen.
    private var grownAt: CFTimeInterval = 0
    /// Bumped by every growth of the line, so a run to the full width's second half can't undo a newer one; the
    /// update that ends a load doesn't bump it, as the run is often under way by then.
    private var growth = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        // Purple at the tail to blue at the head, in the line and in its glow (asked for on 1 Dec 2026: a 32 pt glow
        // of the line's own colours).
        for layer in [halo, tightHalo, gradient] {
            layer.colors = Self.colours
            layer.locations = [0, 0.35, 0.7, 1]
            layer.startPoint = CGPoint(x: 0, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 0.5)
            glow.layer.addSublayer(layer)
        }
        gradient.cornerRadius = MobileLoadingBar.thickness / 2
        core.backgroundColor = UIColor.black.cgColor
        core.cornerRadius = MobileLoadingBar.glowCore / 2
        core.shadowColor = UIColor.black.cgColor
        core.shadowOpacity = 1
        core.shadowRadius = MobileLoadingBar.glowRadius
        core.shadowOffset = CGSize(width: 0, height: Self.away)
        haloMask.addSublayer(core)
        halo.mask = haloMask
        halo.opacity = Float(MobileLoadingBar.glowOpacity)
        tightCore.backgroundColor = UIColor.black.cgColor
        tightCore.cornerRadius = MobileLoadingBar.thickness / 2
        tightCore.shadowColor = UIColor.black.cgColor
        tightCore.shadowOpacity = 1
        tightCore.shadowRadius = MobileLoadingBar.tightGlowRadius
        tightCore.shadowOffset = CGSize(width: 0, height: Self.away)
        tightMask.addSublayer(tightCore)
        tightHalo.mask = tightMask
        tightHalo.opacity = Float(MobileLoadingBar.tightGlowOpacity)
        glow.alpha = 0
        addSubview(glow)
        sweep.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        if LaunchOptions.value("CraTraceLoadingLine") == "YES" {
            isAccessibilityElement = true
            accessibilityIdentifier = "loading-line"
        }
        trace()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = sweepFrame
        CATransaction.commit()
        // A finishing line already runs the full width; the others keep theirs, which animations own.
        if line.phase != .loading { place() }
    }

    /// Another page comes on screen: its load is picked up as it stands, without a transition.
    func pickUp(isLoading: Bool, progress: Double) {
        line = MobileLoadingBar(isLoading: isLoading, progress: progress)
        generation += 1
        growth += 1
        glow.layer.removeAllAnimations()
        gradient.removeAllAnimations()
        halo.removeAllAnimations()
        tightHalo.removeAllAnimations()
        stopSweep()
        place()
        glow.alpha = line.phase == .loading ? 1 : 0
        trace()
    }

    /// The page on screen reports its load.
    func update(isLoading: Bool, progress: Double) {
        let was = line.phase
        guard line.update(isLoading: isLoading, progress: progress) else { return }
        generation += 1
        let ticket = generation
        switch line.phase {
        case .loading where was != .loading:
            // A new load: from nothing at the left edge, growing to its progress (asked for on 1 Dec 2026).
            growth += 1
            grownAt = CACurrentMediaTime() + MobileLoadingBar.grow
            glow.layer.removeAllAnimations()
            stopSweep()
            UIView.performWithoutAnimation { place(width: 0) }
            UIView.animate(withDuration: MobileLoadingBar.grow, delay: 0,
                           options: [.allowUserInteraction, .curveEaseOut]) { self.place() }
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.glow.alpha = 1
            }
        case .loading where line.width(in: bounds.width) >= bounds.width:
            // WebKit often reports all its progress just before the load ends: the line runs to the full width now,
            // as it does when the load ends.
            runToFull()
        case .loading:
            growth += 1
            grownAt = CACurrentMediaTime() + MobileLoadingBar.grow
            UIView.animate(withDuration: MobileLoadingBar.grow, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) { self.place() }
        case .finishing:
            // The line may already be running to the full width: it fades only once that run, or this one, is over,
            // and has held the full width a moment.
            let now = CACurrentMediaTime()
            if line.width(in: bounds.width) != glow.frame.width { runToFull() }
            let grown = max(0, grownAt - now)
            DispatchQueue.main.asyncAfter(deadline: .now() + grown + MobileLoadingBar.fadeDelay) { [weak self] in
                guard let self, ticket == generation else { return }
                sweepOut(ticket)
            }
        case .hidden:
            break
        }
        trace()
    }

    /// Runs the line to the full width: most of the way at once, then it settles across the last 30% of the width
    /// (asked for on 1 Dec 2026), a straight rush, then an ease-out that starts at the rush's speed, so there's no jolt.
    /// Drives the run to the full width (`runToFull`).
    private var finishLink: CADisplayLink?

    private func runToFull() {
        growth += 1
        let run = growth
        let full = bounds.width
        let from = glow.layer.presentation()?.frame.width ?? glow.frame.width
        // The growth under way stops where it is, the line's and its glow's alike; a fade in carries on.
        func stopGrowth(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] where key != "opacity" { layer.removeAnimation(forKey: key) }
            layer.sublayers?.forEach(stopGrowth)
        }
        stopGrowth(glow.layer)
        grownAt = CACurrentMediaTime() + MobileLoadingBar.finishDuration
        // Frame by frame on the run's own curve (`MobileLoadingBar.finishShare`): it eases in, then settles.
        finishLink?.invalidate()
        let startedAt = CACurrentMediaTime()
        let link: CADisplayLink = DisplayLinkTarget { [weak self] link in
            guard let self, run == growth else { link.invalidate(); return }
            let time = link.targetTimestamp - startedAt
            let share = CGFloat(MobileLoadingBar.finishShare(after: time))
            place(width: from + (full - from) * share, duration: 0)
            if time >= MobileLoadingBar.finishDuration { link.invalidate() }
        }.link
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        finishLink = link
    }

    /// The fade's mask: the view's width, and tall enough for the glow above and below it.
    private var sweepFrame: CGRect { bounds.insetBy(dx: 0, dy: -Self.reach) }

    /// Fades the finished line out from its left end to its right, the mask's soft edge sweeping across it, as the
    /// whole line fades with it.
    private func sweepOut(_ ticket: Int) {
        let edge = MobileLoadingBar.fadeEdge
        let shown: [NSNumber] = [NSNumber(value: -edge), 0], gone: [NSNumber] = [1, NSNumber(value: 1 + edge)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = sweepFrame
        sweep.locations = gone
        layer.mask = sweep
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, ticket == generation else { return }
            glow.alpha = 0
            stopSweep()
            line.faded()
            place()
            trace()
        }
        let fade = CABasicAnimation(keyPath: "locations")
        fade.fromValue = shown
        fade.toValue = gone
        fade.duration = MobileLoadingBar.fade
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.add(fade, forKey: "sweep")
        let dim = CABasicAnimation(keyPath: "opacity")
        dim.fromValue = glow.layer.opacity
        dim.toValue = 0
        dim.duration = MobileLoadingBar.fade
        dim.timingFunction = CAMediaTimingFunction(name: .easeIn)
        glow.layer.opacity = 0
        glow.layer.add(dim, forKey: "dim")
        CATransaction.commit()
    }

    /// Takes the fade's mask off, as a new load starts or the fade is over.
    private func stopSweep() {
        sweep.removeAllAnimations()
        layer.mask = nil
    }

    /// Sizes the line for its state, or to `width` on its way there; inside an animation block the width animates, the
    /// gradient along `curve` for `duration`, the block's when not given.
    private func place(width: CGFloat? = nil, curve: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut),
                       duration: Double? = nil) {
        let width = width ?? line.width(in: bounds.width)
        glow.frame = CGRect(x: 0, y: (bounds.height - MobileLoadingBar.thickness) / 2, width: width,
                            height: MobileLoadingBar.thickness)
        // The gradient's frame is a layer's: it follows the view's animation only when told to.
        let duration = duration ?? UIView.inheritedAnimationDuration
        CATransaction.begin()
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(curve)
        } else {
            CATransaction.setDisableActions(true)
        }
        gradient.frame = glow.bounds
        // The glow's gradient spans past the line's ends, its colours pinned to the line's own.
        let reach = Self.reach
        halo.frame = glow.bounds.insetBy(dx: -reach, dy: -reach)
        let span = max(halo.bounds.width, 1)
        halo.startPoint = CGPoint(x: reach / span, y: 0.5)
        halo.endPoint = CGPoint(x: (reach + width) / span, y: 0.5)
        haloMask.frame = halo.bounds
        let band = MobileLoadingBar.glowCore
        core.frame = CGRect(x: reach, y: (halo.bounds.height - band) / 2 - Self.away, width: width, height: band)
        tightHalo.frame = halo.frame
        tightHalo.startPoint = halo.startPoint
        tightHalo.endPoint = halo.endPoint
        tightMask.frame = tightHalo.bounds
        let thickness = MobileLoadingBar.thickness
        tightCore.frame = CGRect(x: reach, y: (tightHalo.bounds.height - thickness) / 2 - Self.away, width: width,
                                 height: thickness)
        CATransaction.commit()
    }

    /// For `-CraTraceLoadingLine`: how far the line has been from the edge it rides while a drawer moved, at most, as
    /// its page menu opened and closed (`BrowserViewController.carryMenu`); 0 when it kept to it.
    var drift: CGFloat = 0 { didSet { trace() } }

    /// For `-CraTraceLoadingLine`: the line's state and width, and its drift when it had any.
    private func trace() {
        guard isAccessibilityElement else { return }
        let drifted = drift > 0.5 ? " drift \(Int(drift.rounded()))" : ""
        accessibilityValue = "\(line.phase) \(Int(line.width(in: bounds.width).rounded()))" + drifted
    }
}

/// A display link calling a closure each frame, holding it rather than the view, which would keep the view alive.
private final class DisplayLinkTarget: NSObject {
    private let tick: (CADisplayLink) -> Void
    private(set) var link: CADisplayLink!

    init(_ tick: @escaping (CADisplayLink) -> Void) {
        self.tick = tick
        super.init()
        link = CADisplayLink(target: self, selector: #selector(step(_:)))
    }

    @objc private func step(_ link: CADisplayLink) { tick(link) }
}
