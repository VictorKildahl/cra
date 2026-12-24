import AppKit

/// The blurred capture of what is behind the window: the layer NSVisualEffectView's hudWindow material draws, built by hand so
/// the sidebar can put its own dim and lift over it. Every setting AppKit gives its own layer is given here as well
/// (Tests/BehindWindowCaptureTests compares the two on the macOS it runs on).
enum BehindWindowCapture {
    /// Core Animation's gaussian blur (the filter NSVisualEffectView uses), built
    /// through its private class; nil when the runtime does not provide it.
    static func makeBlur(radius: Double) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel), let filter = cls.perform(sel, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return nil }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        return filter
    }

    /// The hudWindow material's capture, as AppKit builds it (probe dump, 5 Nov 2026): an eighth-scale
    /// capture under SDR normalize, a 30 pt blur and saturate 1.6. Cra's own full-scale 40 pt blur was
    /// blurrier and greyer than Arc's over a colourful backdrop, and 64 times the pixels for the window
    /// server to rebuild whenever the capture comes back (the dropout out of Stage Manager, GitHub #156).
    /// Over the plain white and black backdrops the dim and lift were fitted on, it draws the same.
    static let scale = 0.125
    static func makeFilters() -> [NSObject] {
        guard let blur = makeBlur(radius: 30) else { return [] }
        let tint = makeTintFilters()
        return tint.count == 2 ? [tint[0], blur, tint[1]] : [blur]
    }

    /// The hudWindow material's filters on its desktop tint: SDR normalize, saturate 1.6 (its dark look, used in Light too:
    /// the light one saturates by 1.9).
    static func makeTintFilters() -> [NSObject] {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return [] }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel) else { return [] }
        let make = { (type: String) in cls.perform(sel, with: type)?.takeUnretainedValue() as? NSObject }
        guard let normalize = make("sdrNormalize"), let saturate = make("colorSaturate") else { return [] }
        saturate.setValue(1.6, forKey: "inputAmount")
        return [normalize, saturate]
    }

    /// nil without CABackdropLayer or CAFilter.
    static func makeLayer() -> CALayer? {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              case let filters = makeFilters(), !filters.isEmpty else { return nil }
        let b = cls.init()
        b.filters = filters
        b.setValue(scale, forKey: "scale")
        b.setValue(true, forKey: "windowServerAware")
        b.setValue("NSCGSWindowBehindWindowCaptureBackdropGroup", forKey: "groupName")
        // AppKit's own values; a bare layer has the opposite, and lighting up a tab's × then showed a patch about five tabs high,
        // as far as a 30 pt blur reaches around that redraw (#2459). Screenshots and recordings don't show it.
        b.setValue(false, forKey: "allowsGroupBlending")
        if b.responds(to: NSSelectorFromString("setGroupNamespace:")) { b.setValue("hostingNamespacedContext", forKey: "groupNamespace") }
        // While the window server rebuilds the capture (activation, a Space switch) the
        // layer showed the stale, unblurred backdrop: the window behind, sharp (GitHub
        // #83). NSVisualEffectView's own layer allows a substitute colour for that time.
        if b.responds(to: NSSelectorFromString("setAllowsSubstituteColor:")) { b.setValue(true, forKey: "allowsSubstituteColor") }
        return b
    }
}
