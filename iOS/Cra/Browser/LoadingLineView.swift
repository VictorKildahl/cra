import CraCore
import UIKit

/// The thin glowing line along the bottom bar's top edge while the page on screen loads, as in Arc Search
/// (`MobileLoadingBar`): a gradient from a purple tail to a blue head in two glows of the same colours, a wide faint
/// one and a tight bright one.
final class LoadingLineView: UIView {
    private(set) var line = MobileLoadingBar()
    private let glow = UIView()
    private let gradient = CAGradientLayer()
    private let wideGlow = Glow(radius: MobileLoadingBar.glowRadius, band: MobileLoadingBar.glowCore,
                                opacity: MobileLoadingBar.glowOpacity)
    private let tightGlow = Glow(radius: MobileLoadingBar.tightGlowRadius, band: MobileLoadingBar.thickness,
                                 opacity: MobileLoadingBar.tightGlowOpacity)
    /// The view's height: the line in its middle, the glow spilling past it, unclipped.
    static let height: CGFloat = 40
    /// The mask that fades the finished line out from left to right: clear behind its soft edge, opaque ahead of it.
    private let sweep = CAGradientLayer()
    /// The line's colours from its tail to its head.
    fileprivate static let colours = [0x9b4dff, 0x7d5cff, 0x5b70ff, 0x3b82ff].map { Palette.rgb($0).cgColor }
    /// Bumped by every change, so a finish whose fade an earlier load started can't hide a newer one.
    private var generation = 0
    /// When the line's last growth reaches its width on screen.
    private var grownAt: CFTimeInterval = 0
    /// The run to the full width under way (`runToFull`), played a frame at a time on its own curve.
    private var finishLink: CADisplayLink?
    private var finishRun: (from: CGFloat, startedAt: CFTimeInterval)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for glow in [wideGlow, tightGlow] { self.glow.layer.addSublayer(glow.halo) }
        Self.paint(gradient)
        gradient.cornerRadius = MobileLoadingBar.thickness / 2
        glow.layer.addSublayer(gradient)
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

    /// Purple at the tail to blue at the head, in the line and in its glows.
    fileprivate static func paint(_ layer: CAGradientLayer) {
        layer.colors = colours
        layer.locations = [0, 0.35, 0.7, 1]
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = sweepFrame
        CATransaction.commit()
        // A finishing line already runs the full width, its run a frame at a time along the bar as it is. A loading one
        // keeps the width its growth set, unless the bar's width changed under it, as the phone turned: then it takes
        // its progress's share of the new width at once.
        if line.phase == .loading, abs(glow.frame.width - line.width(in: bounds.width)) > 0.5 {
            stopMoving(keepingFadeIn: true)
            place()
        } else if line.phase != .loading, finishLink == nil {
            place()
        }
        trace()
    }

    /// Another page comes on screen: its load is picked up as it stands, without a transition.
    func pickUp(isLoading: Bool, progress: Double) {
        line = MobileLoadingBar(isLoading: isLoading, progress: progress)
        generation += 1
        stopMoving(keepingFadeIn: false)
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
            // A new load: from nothing at the left edge, growing to its progress.
            runs = 0
            stopMoving(keepingFadeIn: false)
            stopSweep()
            UIView.performWithoutAnimation { place(width: 0) }
            grow()
            UIView.animate(withDuration: MobileLoadingBar.appear, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) { self.glow.alpha = 1 }
        case .loading where line.width(in: bounds.width) >= bounds.width:
            // WebKit often reports all its progress just before the load ends: the line runs to the full width now,
            // as it does when the load ends.
            runToFull()
        case .loading:
            grow()
        case .finishing:
            // The line may already be running to the full width: it fades only once that run, or this one, is over,
            // and has held the full width a moment.
            runToFull()
            let grown = max(0, grownAt - CACurrentMediaTime())
            DispatchQueue.main.asyncAfter(deadline: .now() + grown + MobileLoadingBar.fadeDelay) { [weak self] in
                guard let self, ticket == generation else { return }
                sweepOut(ticket)
            }
        case .hidden:
            break
        }
        trace()
    }

    /// Grows the line to the page's progress, easing out.
    private func grow() {
        grownAt = CACurrentMediaTime() + MobileLoadingBar.grow
        UIView.animate(withDuration: MobileLoadingBar.grow, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) { self.place() }
    }

    /// Runs the line to the full width on its own curve (`MobileLoadingBar.finishShare`), which eases in and then
    /// settles, a frame at a time from where the line is on screen. A run under way carries on: the update that ends a
    /// load often comes just after the one that started the run, and starting again would ease in again mid-run.
    private func runToFull() {
        guard finishLink == nil, glow.frame.width < bounds.width else { return }
        let from = glow.layer.presentation()?.frame.width ?? glow.frame.width
        stopMoving(keepingFadeIn: true)
        let now = CACurrentMediaTime()
        runs += 1
        grownAt = now + MobileLoadingBar.finishDuration
        finishRun = (from, now)
        let link = CADisplayLink(target: self, selector: #selector(finishStep(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        finishLink = link
    }

    @objc private func finishStep(_ link: CADisplayLink) {
        guard let run = finishRun else { return stopFinishRun() }
        let time = link.targetTimestamp - run.startedAt
        let share = CGFloat(MobileLoadingBar.finishShare(after: time))
        place(width: run.from + (bounds.width - run.from) * share, duration: 0)
        if time >= MobileLoadingBar.finishDuration { stopFinishRun() }
    }

    private func stopFinishRun() {
        finishLink?.invalidate()
        finishLink = nil
        finishRun = nil
    }

    /// Stops the line where it is: its growth, its run to the full width and its glows' with them, and, unless
    /// `keepingFadeIn`, its fade in or out too.
    private func stopMoving(keepingFadeIn: Bool) {
        stopFinishRun()
        func stop(_ layer: CALayer) {
            for key in layer.animationKeys() ?? [] where !(keepingFadeIn && key == "opacity") {
                layer.removeAnimation(forKey: key)
            }
            layer.sublayers?.forEach(stop)
            layer.mask.map(stop)
        }
        stop(glow.layer)
    }

    /// The fade's mask: the view's width, and tall enough for the glow above and below it.
    private var sweepFrame: CGRect { bounds.insetBy(dx: 0, dy: -Glow.reach) }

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

    /// Sizes the line for its state, or to `width` on its way there. Inside an animation block the width animates,
    /// its layers easing out over `duration`, the block's when not given.
    private func place(width: CGFloat? = nil, duration: Double? = nil) {
        let width = width ?? line.width(in: bounds.width)
        glow.frame = CGRect(x: 0, y: (bounds.height - MobileLoadingBar.thickness) / 2, width: width,
                            height: MobileLoadingBar.thickness)
        // The layers' frames follow the view's animation only when told to.
        let duration = duration ?? UIView.inheritedAnimationDuration
        CATransaction.begin()
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        gradient.frame = glow.bounds
        wideGlow.place(along: glow.bounds)
        tightGlow.place(along: glow.bounds)
        CATransaction.commit()
    }

    /// For `-CraTraceLoadingLine`: how far the line shown has been from the page menu's top edge shown, at most, on any
    /// frame while the menu was up, opening and closing (`BrowserViewController.watchMenuEdge`); 0 when it kept to it.
    var drift: CGFloat = 0 { didSet { trace() } }
    /// For `-CraTraceLoadingLine`: how many runs to the full width the last load started; one, unless an update during
    /// the run started it again from where it was.
    private var runs = 0

    /// For `-CraTraceLoadingLine`: the line's state and width, its drift when it had any, its runs when a load had
    /// more than one, and `stale` when a loading line is laid out at another width than its progress gives along the
    /// bar as it is now.
    private func trace() {
        guard isAccessibilityElement else { return }
        let drifted = drift > 0.5 ? " drift \(Int(drift.rounded()))" : ""
        let restarted = runs > 1 ? " runs \(runs)" : ""
        let stale = line.phase == .loading && abs(glow.frame.width - line.width(in: bounds.width)) > 0.5 ? " stale" : ""
        accessibilityValue = "\(line.phase) \(Int(line.width(in: bounds.width).rounded()))" + drifted + restarted + stale
    }
}

/// One of the line's glows: its gradient, seen through the soft shadow of a band along the line. The band itself sits
/// far off the mask and its shadow is offset back, so only the blur shows.
private struct Glow {
    let halo = CAGradientLayer()
    private let mask = CALayer()
    private let band = CALayer()
    private let bandHeight: CGFloat

    /// How far a glow reaches past the line on every side, room for its blur.
    static let reach: CGFloat = 80
    /// How far off the mask the band sits.
    private static let away: CGFloat = 2000

    init(radius: CGFloat, band height: CGFloat, opacity: Double) {
        bandHeight = height
        LoadingLineView.paint(halo)
        band.backgroundColor = UIColor.black.cgColor
        band.cornerRadius = height / 2
        band.shadowColor = UIColor.black.cgColor
        band.shadowOpacity = 1
        band.shadowRadius = radius
        band.shadowOffset = CGSize(width: 0, height: Self.away)
        mask.addSublayer(band)
        halo.mask = mask
        halo.opacity = Float(opacity)
    }

    /// Round the line at `line`: its gradient spans past the line's ends, its colours pinned to the line's own.
    func place(along line: CGRect) {
        let reach = Self.reach
        halo.frame = line.insetBy(dx: -reach, dy: -reach)
        let span = max(halo.bounds.width, 1)
        halo.startPoint = CGPoint(x: reach / span, y: 0.5)
        halo.endPoint = CGPoint(x: (reach + line.width) / span, y: 0.5)
        mask.frame = halo.bounds
        band.frame = CGRect(x: reach, y: (halo.bounds.height - bandHeight) / 2 - Self.away, width: line.width,
                            height: bandHeight)
    }
}
