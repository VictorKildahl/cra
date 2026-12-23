import AppKit
import CraCore
import SwiftUI

/// Selected tab glow above the list (#2102). The list draws only inside its scroll view, so the first tab's glow ended
/// at the space's name. This view stands right above the list, behind the name, and casts the same glow from the same
/// place as the open row; it shows only what lies above the list's edge, and the two meet there. Clicks pass through it.
final class GlowSpillView: NSView {
    private struct State: Equatable {
        var fill: CGRect
        var corner: CGFloat
        var look: SelectedTabLook
        var strength: Double
        var width: CGFloat
    }

    private(set) weak var row: NSView?
    private let glow = CALayer()
    private var state: State?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        isHidden = true
        glow.actions = ["position": NSNull(), "bounds": NSNull(), "shadowOpacity": NSNull(), "shadowPath": NSNull(),
                        "shadowOffset": NSNull(), "shadowColor": NSNull(), "shadowRadius": NSNull()]
        layer?.addSublayer(glow)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Casts `row`'s glow. `fill` is the row's fill in the list, whose top edge is 0 and which is `width` wide.
    func show(_ row: NSView, fill: CGRect, corner: CGFloat, look: SelectedTabLook, strength: Double, width: CGFloat) {
        self.row = row
        let new = State(fill: fill, corner: corner, look: look, strength: strength, width: width)
        guard new != state || isHidden else { return }
        state = new
        let height = CGFloat(look.reach).rounded(.up) + 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = NSRect(x: 0, y: -height, width: width, height: height)
        isHidden = strength <= 0
        glow.frame = fill.offsetBy(dx: 0, dy: height)
        glow.shadowPath = Path(roundedRect: glow.bounds, cornerRadius: corner, style: .continuous).cgPath
        glow.shadowColor = NSColor(ArcThemeData.Color(look.glow.rgb, 1)).cgColor
        glow.shadowRadius = look.glowRadius
        glow.shadowOffset = CGSize(width: 0, height: look.glowDrop)
        glow.shadowOpacity = Float(look.glow.alpha * strength)
        CATransaction.commit()
    }

    /// The row lost the selection or left the list. A row that no longer owns the glow changes nothing.
    func hide(for row: NSView) {
        guard self.row === row else { return }
        self.row = nil
        state = nil
        isHidden = true
        glow.removeAllAnimations()
    }

    /// Where the glow's middle shows now, for the row's next move.
    var shownPosition: CGPoint { (glow.presentation() ?? glow).position }

    /// The row slides from another place in the list: the glow goes with it, on the row's own curve.
    func slide(from: CGPoint, duration: Double, timing: CAMediaTimingFunction) {
        guard !isHidden, from != glow.position else { return }
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: from)
        move.duration = duration
        move.timingFunction = timing
        glow.add(move, forKey: "row")
    }

    /// The open row's fill glides in from the tab that was open (SelectionGlide): the same animation moves the glow.
    func glide(_ animation: CAAnimation) {
        guard !isHidden else { return }
        glow.add(animation, forKey: "glide")
    }

    func stopGlide() { glow.removeAnimation(forKey: "glide") }

    /// cra://debug?rowGlowFade: the glow's strength above the list's edge, read from the layer; nil when none falls there.
    func debugStrength(for row: NSView) -> Double? {
        guard self.row === row, !isHidden, let state, state.look.glow.alpha > 0, glow.shadowOpacity > 0,
              glow.frame.minY - CGFloat(state.look.reach) < bounds.maxY else { return nil }
        return Double(glow.shadowOpacity) / state.look.glow.alpha
    }
}
