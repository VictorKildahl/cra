import AppKit

/// `cra://debug?animations=<label>`: every layer in Cra's windows that has an animation attached, shown or not, with
/// the view that owns it, so an idle window that keeps the window server compositing says why (#1068: an idle,
/// visible Cra window cost about 5 W of GPU in WindowServer while Cra's own processes did nothing, the signature of
/// an animation that repeats forever). "none" when nothing animates. Debug only.
@MainActor
enum RunningAnimations {
    static func readout() -> String {
        var found: [String] = []
        for window in NSApp.windows {
            guard let root = window.contentView?.superview?.layer ?? window.contentView?.layer else { continue }
            walk(root, window: window, owner: "?", into: &found)
        }
        return found.isEmpty ? "none" : found.joined(separator: " | ")
    }

    /// `owner`: the nearest view up the tree, for a layer a view added itself (a loading pill's track).
    private static func walk(_ layer: CALayer, window: NSWindow, owner: String, into found: inout [String]) {
        let owner = (layer.delegate as? NSView).map { String(describing: type(of: $0)) } ?? owner
        if let keys = layer.animationKeys(), !keys.isEmpty {
            let shown = window.isVisible && !isHidden(layer) ? "shown" : "hidden"
            found.append("\(String(describing: type(of: window)))/\(owner) [\(keys.sorted().joined(separator: ","))] \(shown)")
        }
        for sub in layer.sublayers ?? [] { walk(sub, window: window, owner: owner, into: &found) }
    }

    /// Hidden itself or under a hidden or fully transparent layer, as drawn now (a pulse animates the opacity of a
    /// layer whose own value is 0).
    private static func isHidden(_ layer: CALayer) -> Bool {
        var l: CALayer? = layer
        while let c = l {
            if c.isHidden || (c.presentation() ?? c).opacity == 0 { return true }
            l = c.superlayer
        }
        return false
    }
}
