import CraCore
import UIKit

extension UIView {
    /// Animates with one of the springs fitted to Arc Search (`MobileMotion`), optionally
    /// carrying a velocity into it: the components are fractions of the whole distance a second.
    /// Returns the animator, for a caller that ends it early (`finishAnimation(at:)`).
    @discardableResult
    static func animate(spring: MobileMotion.Spring, initialVelocity: CGVector = .zero,
                        animations: @escaping () -> Void, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
        let timing = UISpringTimingParameters(mass: 1, stiffness: spring.stiffness, damping: spring.damping,
                                              initialVelocity: initialVelocity)
        let animator = UIViewPropertyAnimator(duration: 0, timingParameters: timing)
        animator.isInterruptible = true
        animator.addAnimations(animations)
        if let completion { animator.addCompletion { _ in completion() } }
        animator.startAnimation()
        return animator
    }

    /// Animates with one of `MobileMotion`'s springs after `delay`: the views take their new values at once and hold
    /// their old look until the spring sets off, so a layout pass meanwhile cannot jump them there early.
    static func animate(spring: MobileMotion.Spring, delay: TimeInterval, animations: @escaping () -> Void) {
        animate(springDuration: spring.response, bounce: max(0, 1 - spring.dampingRatio), initialSpringVelocity: 0,
                delay: delay, options: [.allowUserInteraction], animations: animations)
    }
}

extension UIView.AnimationOptions {
    /// The keyboard's own curve (7), which its notifications hand out and nothing else names.
    static let keyboardCurve = UIView.AnimationOptions(rawValue: 7 << 16)
}

extension UIView {
    /// Puts the view at `pose` (`MobileTabStackFlight.Pose`): its size and centre, then its lean.
    /// A frame set through a rotation would be the rotated bounding box, so it is never set.
    func setPose(_ pose: MobileTabStackFlight.Pose) {
        transform = .identity
        bounds = CGRect(origin: .zero, size: pose.frame.size)
        center = CGPoint(x: pose.frame.midX, y: pose.frame.midY)
        transform = CGAffineTransform(rotationAngle: pose.angle)
    }

    /// Plays a flick's landing worked out ahead (`MobileMotion.FlickLanding.frames`) on the
    /// render server, so it stays smooth while the app is busy showing the page that arrives.
    /// The view is laid out at its full size and drawn smaller; `corner` is how round it looks at
    /// the start, squaring off as it grows. The view is left where it lands, so taking the
    /// animation off (`flickLandingKey`) leaves nothing to jump.
    func playLanding(_ frames: [MobileMotion.FlickLanding.Frame], every step: Double, corner: CGFloat,
                     completion: @escaping () -> Void) {
        guard let last = frames.last, frames.count > 1 else { return completion() }
        let duration = Double(frames.count - 1) * step
        let times = frames.indices.map { NSNumber(value: Double($0) / Double(frames.count - 1)) }
        func keyframes(_ path: String, _ values: [Any]) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: path)
            animation.values = values
            animation.keyTimes = times
            animation.calculationMode = .linear
            return animation
        }
        func turned(_ frame: MobileMotion.FlickLanding.Frame) -> CATransform3D {
            CATransform3DMakeAffineTransform(CGAffineTransform(rotationAngle: frame.angle).scaledBy(x: frame.scale, y: frame.scale))
        }
        let group = CAAnimationGroup()
        group.animations = [
            keyframes("position", frames.map { NSValue(cgPoint: $0.center) }),
            keyframes("transform", frames.map { NSValue(caTransform3D: turned($0)) }),
            keyframes("cornerRadius", frames.map { corner * (1 - $0.grown) / max($0.scale, 0.01) }),
        ]
        group.duration = duration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(completion)
        center = last.center
        transform = .identity
        layer.cornerRadius = 0
        layer.add(group, forKey: Self.flickLandingKey)
        CATransaction.commit()
    }

    static let flickLandingKey = "flick-landing"
}

extension UIView {
    /// Fades the view out, eased in, from wherever its fade is, while the views around it keep
    /// taking touches: a tab's picture leaving its live page (`MobileTabCarousel.pictureFade`).
    func fadeOut(over duration: TimeInterval, completion: @escaping () -> Void) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn, .allowUserInteraction, .beginFromCurrentState]) {
            self.alpha = 0
        } completion: { _ in
            completion()
        }
    }
}
