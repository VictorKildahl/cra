import AppKit
import CraCore
import ImageIO
import UniformTypeIdentifiers

/// A picture the user chose as a space's icon (not in Arc). The file is read once, scaled down to
/// a 96 px square (about 7× the dock's 13 pt, so it stays sharp on a Retina screen and in the
/// Spaces page's larger tile) and kept as PNG bytes in `Space.iconImage`, so the icon travels
/// with sidebar.json and its sync and never depends on the original file again.
@MainActor
enum SpaceIconImage {
    static let pixels = 96
    /// What the open panel and the drop target take: PNG and SVG first, any other picture too.
    static let contentTypes: [UTType] = [.png, .svg, .jpeg, .heic, .image]

    private static let cache = NSCache<NSData, NSImage>()
    private static let normalizedCache = NSCache<NSData, NSImage>()
    private static let duotoneCache = NSCache<DuotoneKey, NSImage>()
    private static let normalizedSymbolCache = NSCache<NSString, NSImage>()
    private final class EmojiMetricsBox: NSObject {
        let value: SpaceIconSize.ContentMetrics
        init(_ value: SpaceIconSize.ContentMetrics) { self.value = value }
    }

    private static let emojiMetricsCache = NSCache<NSString, EmojiMetricsBox>()

    private final class DuotoneKey: NSObject {
        let data: Data
        let rgba: UInt32
        let dark: Bool
        let normalized: Bool

        init(data: Data, rgba: UInt32, dark: Bool, normalized: Bool) {
            self.data = data
            self.rgba = rgba
            self.dark = dark
            self.normalized = normalized
        }

        override var hash: Int {
            var h = Hasher()
            h.combine(data)
            h.combine(rgba)
            h.combine(dark)
            h.combine(normalized)
            return h.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let o = object as? DuotoneKey else { return false }
            return rgba == o.rgba && dark == o.dark && normalized == o.normalized && data == o.data
        }
    }

    /// PNG bytes for the picture at `url`, fitted inside a transparent square, or nil when the file
    /// isn't a picture AppKit can read. An SVG is drawn at the target size, so it stays crisp.
    static func normalized(from url: URL) -> Data? {
        guard let source = NSImage(contentsOf: url), source.size.width > 0, source.size.height > 0 else { return nil }
        return normalized(source)
    }

    static func normalized(_ source: NSImage) -> Data? {
        let side = CGFloat(pixels)
        let scale = min(side / source.size.width, side / source.size.height)
        let w = (source.size.width * scale).rounded(), h = (source.size.height * scale).rounded()
        guard w >= 1, h >= 1,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        source.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h),
                    from: .zero, operation: .sourceOver, fraction: 1)
        return rep.representation(using: .png, properties: [:])
    }

    /// How `data` is drawn when `open` is whether its space is the one shown: one-colour pictures always render as a
    /// `.template`; multicolour pictures show `.ownColors` when open and `.duotone` when closed (SpaceIconTint.style).
    static func tintStyle(for data: Data, open: Bool) -> SpaceIconTint.Style {
        SpaceIconTint.style(open: open, isOneColor: isOneColorCached(data))
    }

    /// Packed sRGB RGBA for cache invalidation when a theme's ink changes.
    static func inkRGBA(_ color: NSColor) -> UInt32 {
        let s = color.usingColorSpace(.sRGB) ?? color
        let r = UInt32(min(255, max(0, (s.redComponent * 255).rounded())))
        let g = UInt32(min(255, max(0, (s.greenComponent * 255).rounded())))
        let b = UInt32(min(255, max(0, (s.blueComponent * 255).rounded())))
        let a = UInt32(min(255, max(0, (s.alphaComponent * 255).rounded())))
        return (r << 24) | (g << 16) | (b << 8) | a
    }

    /// Draws `data` in its own colours, as a template (one-colour, open or closed) or as a cached two-shade duotone
    /// (multicolour when closed) in `ink` for `dark` appearance.
    static func picture(_ data: Data, points: CGFloat, open: Bool, ink: NSColor, dark: Bool,
                        normalized: Bool = false) -> NSImage? {
        switch tintStyle(for: data, open: open) {
        case .ownColors:
            return image(data, points: points, template: false, normalized: normalized)
        case .template:
            return image(data, points: points, template: true, normalized: normalized)
        case .duotone:
            return duotoneImage(data, points: points, ink: ink, dark: dark, normalized: normalized)
        }
    }

    /// For NSMenu items whose appearance resolves at draw time (closed look): templates for one-colour pictures,
    /// appearance-aware duotone for multicolour pictures.
    static func menuPicture(_ data: Data, points: CGFloat) -> NSImage? {
        guard tintStyle(for: data, open: false) == .duotone else {
            return image(data, points: points, template: true)
        }
        return NSImage(size: NSSize(width: points, height: points), flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            guard let drawn = duotoneImage(data, points: points, ink: .labelColor, dark: dark, normalized: false) else { return false }
            drawn.draw(in: rect)
            return true
        }
    }

    private static func duotoneImage(_ data: Data, points: CGFloat, ink: NSColor, dark: Bool, normalized: Bool) -> NSImage? {
        let packed = inkRGBA(ink)
        let key = DuotoneKey(data: data, rgba: packed, dark: dark, normalized: normalized)
        let base: NSImage
        if let hit = duotoneCache.object(forKey: key) {
            base = hit
        } else {
            guard let source = image(data, points: CGFloat(pixels), template: false, normalized: normalized),
                  let baked = bakeDuotone(source, packedRGBA: packed, dark: dark) else { return nil }
            duotoneCache.setObject(baked, forKey: key)
            base = baked
        }
        guard let copy = base.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: points, height: points)
        copy.isTemplate = false
        return copy
    }

    private static func bakeDuotone(_ source: NSImage, packedRGBA: UInt32, dark: Bool) -> NSImage? {
        let side = pixels
        let sideF = CGFloat(side)
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            ctx.interpolationQuality = .high
            source.draw(in: NSRect(x: 0, y: 0, width: sideF, height: sideF),
                        from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard drawn else { return nil }
        let ink = (r: UInt8((packedRGBA >> 24) & 0xFF), g: UInt8((packedRGBA >> 16) & 0xFF),
                   b: UInt8((packedRGBA >> 8) & 0xFF), a: UInt8(packedRGBA & 0xFF))
        var mapped = SpaceIconTint.duotoneRGBA(rgba: rgba, ink: ink, dark: dark)
        let cg: CGImage? = mapped.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        guard let cg else { return nil }
        let out = NSImage(cgImage: cg, size: NSSize(width: sideF, height: sideF))
        out.isTemplate = false
        return out
    }

    /// The icon at `points` square: in full colour, or a template the caller tints (`template`, SpaceIconTint).
    /// When `normalized` is true (Settings ▸ Design ▸ Sidebar ▸ Normalize space icon sizes), transparent padding is
    /// trimmed and perceptually dense shapes are optically scaled (SpaceIconSize), cached per picture.
    static func image(_ data: Data, points: CGFloat, template: Bool = false, normalized: Bool = false) -> NSImage? {
        let key = data as NSData
        let base: NSImage
        if normalized {
            if let hit = normalizedCache.object(forKey: key) {
                base = hit
            } else {
                guard let raw = cachedRawImage(data) else { return nil }
                let fitted = opticallyNormalized(raw) ?? raw
                normalizedCache.setObject(fitted, forKey: key)
                base = fitted
            }
        } else {
            guard let raw = cachedRawImage(data) else { return nil }
            base = raw
        }
        guard let copy = base.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: points, height: points)
        copy.isTemplate = template
        return copy
    }

    private static func cachedRawImage(_ data: Data) -> NSImage? {
        let key = data as NSData
        if let hit = cache.object(forKey: key) { return hit }
        guard isStoredPicture(data), let made = NSImage(data: data) else { return nil }
        cache.setObject(made, forKey: key)
        return made
    }

    /// An SF Symbol or Ionicon optically trimmed and scaled into a `points × points` template image (cached per
    /// symbol and weight) so sparse symbols and dense shapes match emojis and pictures in visual weight.
    static func normalizedSymbol(_ name: String, points: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        let key = "\(name)|\(weight.rawValue)" as NSString
        let base: NSImage
        if let hit = normalizedSymbolCache.object(forKey: key) {
            base = hit
        } else {
            let source = IoniconSpaceGlyph.image(forSymbol: name, pointSize: 32)
                ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 32, weight: weight))
            guard let source else { return nil }
            let fitted = opticallyNormalized(source) ?? source
            fitted.isTemplate = true
            normalizedSymbolCache.setObject(fitted, forKey: key)
            base = fitted
        }
        guard let copy = base.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: points, height: points)
        copy.isTemplate = true
        return copy
    }

    /// Font point size for an emoji so its rendered optical extent matches `target` under SpaceIconSize, measured
    /// once per unique emoji and cached.
    static func normalizedEmojiFontSize(for emoji: String, target: CGFloat) -> CGFloat {
        guard !emoji.isEmpty else { return target }
        let sampleFont: CGFloat = 32
        let metrics: SpaceIconSize.ContentMetrics?
        if let hit = emojiMetricsCache.object(forKey: emoji as NSString) {
            metrics = hit.value
        } else {
            let canvas = 64
            var rgba = [UInt8](repeating: 0, count: canvas * canvas * 4)
            let drawn = rgba.withUnsafeMutableBytes { buf -> Bool in
                guard let ctx = CGContext(data: buf.baseAddress, width: canvas, height: canvas, bitsPerComponent: 8,
                                          bytesPerRow: canvas * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                let attr = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: sampleFont)])
                let sz = attr.size()
                attr.draw(at: NSPoint(x: (CGFloat(canvas) - sz.width) / 2, y: (CGFloat(canvas) - sz.height) / 2))
                NSGraphicsContext.restoreGraphicsState()
                return true
            }
            metrics = drawn ? SpaceIconSize.contentMetrics(rgba: rgba, width: canvas, height: canvas) : nil
            if let metrics { emojiMetricsCache.setObject(EmojiMetricsBox(metrics), forKey: emoji as NSString) }
        }
        guard let metrics else { return target }
        return SpaceIconSize.emojiFontSize(target: target, sampleFontSize: sampleFont, metrics: metrics)
    }

    /// Rasterizes `source` into a `pixels × pixels` bitmap, trims transparent margins and scales by
    /// `SpaceIconSize.opticalScale(fillRatio:)` so all icons share one visual weight.
    private static func opticallyNormalized(_ source: NSImage) -> NSImage? {
        let side = pixels
        let sideF = CGFloat(side)
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let cgImage: CGImage? = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            ctx.interpolationQuality = .high
            let src = source.size
            guard src.width > 0, src.height > 0 else { NSGraphicsContext.restoreGraphicsState(); return nil }
            let fit = min(sideF / src.width, sideF / src.height)
            let w = src.width * fit, h = src.height * fit
            source.draw(in: NSRect(x: (sideF - w) / 2, y: (sideF - h) / 2, width: w, height: h),
                        from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            return ctx.makeImage()
        }
        guard let cgImage,
              let metrics = SpaceIconSize.contentMetrics(rgba: rgba, width: side, height: side),
              let cropped = cgImage.cropping(to: metrics.bounds) else { return nil }
        let dest = SpaceIconSize.fittedRect(contentSize: metrics.bounds.size, inCanvas: sideF, fillRatio: metrics.fillRatio)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: sideF, height: sideF)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let outCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = outCtx
        outCtx.cgContext.interpolationQuality = .high
        outCtx.cgContext.draw(cropped, in: dest)
        let result = NSImage(size: NSSize(width: sideF, height: sideF))
        result.addRepresentation(rep)
        return result
    }

    /// Crossfades `view`'s next drawing, as the dock fades its icons (SidebarHoverTiming.spaceDock), when only a picture's
    /// ink changes (SpaceIconTint.crossfades). Call it as the new image is set.
    static func fadeTint(of view: NSView, from old: SpaceIconTint.Drawn?, to new: SpaceIconTint.Drawn?) {
        guard SpaceIconTint.crossfades(from: old, to: new), view.window != nil, !ReduceMotion.isOn else { return }
        view.wantsLayer = true
        let fade = CATransition()
        fade.type = .fade
        fade.duration = SidebarHoverTiming.spaceDock
        let c = SidebarHoverTiming.spaceDockCurve
        fade.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
        view.layer?.add(fade, forKey: "pictureTint")
    }

    private static let oneColour = NSCache<NSData, NSNumber>()

    /// Whether a picture is of one colour (SpaceIconTint), cached per picture so dock refreshes don't re-decode.
    private static func isOneColorCached(_ data: Data) -> Bool {
        let key = data as NSData
        if let hit = oneColour.object(forKey: key) { return hit.boolValue }
        let one = isOneColor(data)
        oneColour.setObject(NSNumber(value: one), forKey: key)
        return one
    }

    /// Whether the stored picture is of one colour (SpaceIconTint). Callers ask `isOneColorCached`, which remembers.
    private static func isOneColor(_ data: Data) -> Bool {
        guard isStoredPicture(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return false }
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn && SpaceIconTint.isOneColor(rgba: pixels)
    }

    /// Whether `data` is what `normalized` stores: a PNG no bigger than a few times its square. The
    /// bytes come from sidebar.json, which another Mac's sync or a hand edit can fill, so anything
    /// else (a PDF, an SVG, a huge bitmap) is never handed to a decoder.
    static func isStoredPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return w > 0 && h > 0 && w <= 4 * pixels && h <= 4 * pixels
    }

    /// A space's icon image: its picture, else its symbol (a template the caller tints). `points` is
    /// the symbol's size; a picture fills its square, so it is drawn a quarter larger, about what an
    /// emoji of that size covers. `open`: the space is the one shown (multicolour pictures show full colour when open
    /// and a duotone in `ink` when closed; one-colour pictures always render as a template).
    /// When `normalized` is true, both pictures and symbols are optically fitted to `points` (SpaceIconSize).
    static func glyph(for space: Space, points: CGFloat, weight: NSFont.Weight = .medium, open: Bool = false,
                      ink: NSColor? = nil, dark: Bool = false, normalized: Bool = false) -> NSImage? {
        if let data = space.iconImage, !data.isEmpty {
            let side = normalized ? points : (points * 1.25).rounded()
            if let ink {
                return picture(data, points: side, open: open, ink: ink, dark: dark, normalized: normalized)
            }
            return image(data, points: side, template: tintStyle(for: data, open: open) == .template, normalized: normalized)
        }
        if normalized {
            return space.symbol.flatMap { normalizedSymbol($0, points: points, weight: weight) }
        }
        return space.symbol.flatMap { SidebarSymbols.spaceImage($0, size: points, weight: weight) }
    }

    /// Choose Image…: a sheet-less open panel; `completion` gets the bytes, or nothing on cancel.
    static func choose(completion: @escaping (Data) -> Void, onFailure: (() -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a PNG or SVG for this space's icon"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = normalized(from: url) {
            completion(data)
        } else {
            onFailure?()
            NSSound.beep()
        }
    }
}
