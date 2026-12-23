import CraCore
import QuartzCore

/// The mask over the sidebar's space pages (DownloadsTrayMask). It is the only thing that keeps the
/// other spaces' columns, side by side on the pager's strip, from showing past the column, so its size
/// follows the column at once and only the downloads list's fade eases. Eased with the fade, a column
/// narrowing from the Library's 417 pt to the tab list's width left the next space's column showing past
/// its edge for the ease's 0.13 s: at the screen's edge after a swipe out of a Library a hidden sidebar
/// had opened, where the hidden column's right neighbour lies (#679).
enum PagerMask {
    /// The mask at `frame`, with the downloads list's fade at `locations` and `colors`; `opening` picks
    /// the list's ease (0.18 s opening, 0.13 s closing, once the list's rows have gone: #1747).
    static func place(_ mask: CAGradientLayer, frame: CGRect, locations: [NSNumber], colors: [CGColor], opening: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = frame
        ease(mask, "locations", to: locations as NSArray, opening: opening)
        ease(mask, "colors", to: colors as NSArray, opening: opening)
        CATransaction.commit()
    }

    /// The list's ease, shared with the player and the banner under it. Closing waits for the rows, holding what shows.
    static func fade(_ keyPath: String, from: Any?, to: Any?, on layer: CALayer, opening: Bool) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = opening ? 0.18 : 0.13
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + DownloadsTrayMotion.shadeDelay(opening: opening)
        a.fillMode = .backwards
        return a
    }

    /// Only a change eases: the column lays out again and again while a fade runs.
    private static func ease(_ mask: CAGradientLayer, _ key: String, to value: NSArray, opening: Bool) {
        if let now = mask.value(forKey: key) as? NSArray, now.isEqual(to: value as! [Any]) { return }
        let from = mask.presentation()?.value(forKey: key) ?? mask.value(forKey: key)
        mask.setValue(value, forKey: key)
        mask.add(fade(key, from: from, to: value, on: mask, opening: opening), forKey: key)
    }

    /// Whether the mask's size or place is still easing toward the column's: while it narrows, the next
    /// space's column shows past the column's edge.
    static func trails(_ mask: CALayer) -> Bool {
        ["bounds", "position", "bounds.size", "frame"].contains { mask.animation(forKey: $0) != nil }
    }
}
