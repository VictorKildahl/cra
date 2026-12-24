import AppKit
import CraEngine

/// Reads a page's toolbar colour off its pixels (ToolbarSample: the top-right corner, as Arc does, #629).
///
/// The engine copies just those pixels from the frame on screen (#2230). Where it can't (an older engine, a Safari
/// page, a copy that came back empty), they come from a screenshot of the whole page, without a `clip`: a clipped Page.captureScreenshot makes Chromium emulate the clip on the live page,
/// which flashes it (BrowserManager.captureSnapshot). Without one it copies the frame on screen;
/// only the few pixels of the patch are then cropped and converted to sRGB, off the main thread.
@MainActor
enum ToolbarSampler {
    /// Chromium's classic scroll bar, the capture's right edge while "Show scroll bars" is Always.
    static var scrollbarWidth: Double {
        NSScroller.preferredScrollerStyle == .legacy ? Double(NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)) : 0
    }

    /// `completion` gets "#RRGGBB" on the main thread, or nil when nothing could be read (no page, an Easel, a failed
    /// capture, a page that went on loading), so its caller can read again. `background` is the page's own background
    /// as the engine reported it ("" or nil before it has one). A reading of only the canvas a page shows before its
    /// first frame is taken again a few times (ToolbarSample.readsOnlyTheCanvas): a white page under dark websites
    /// read black.
    static func sample(_ browser: CraBrowser, background: @escaping @MainActor () -> String? = { nil }, attempt: Int = 0,
                       completion: @escaping @MainActor (String?) -> Void) {
        let scrollbar = scrollbarWidth, canvas = canvasHex
        let finish: @MainActor ((hex: String, painted: Bool)?) -> Void = { [weak browser] read in
            guard let read else { completion(nil); return }
            // A reading of the canvas colour says whether the frame was painted and what came of it (#1704).
            if read.hex.caseInsensitiveCompare(canvas) == .orderedSame {
                CraLog.note("toolbar reading is the canvas colour: painted=\(read.painted ? 1 : 0) attempt=\(attempt)")
            }
            guard attempt < ToolbarSample.canvasRetries,
                  ToolbarSample.readsOnlyTheCanvas(reading: read.hex, canvas: canvas, background: background(), painted: read.painted) else {
                completion(read.hex)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + ToolbarSample.canvasRetryDelay) {
                MainActor.assumeIsolated {
                    // A page that has gone on to load something else is read again by the caller.
                    guard let browser, !browser.showsPageLoading else { completion(nil); return }
                    sample(browser, background: background, attempt: attempt + 1, completion: completion)
                }
            }
        }
        let checkOverview = background().map { $0.isEmpty || $0.caseInsensitiveCompare(canvas) != .orderedSame } ?? true
        copied(from: browser, scrollbarWidth: scrollbar, canvas: canvas, checkOverview: checkOverview) { [weak browser] read in
            if let read { finish(read); return }
            guard let browser else { completion(nil); return }
            screenshot(of: browser, scrollbarWidth: scrollbar, canvas: canvas, completion: finish)
        }
    }

    /// The reading from the engine's own copy of the corner, and of the whole page made small when the corner is the
    /// canvas colour and `checkOverview` is true (skipped when the page already reported its background equals the
    /// canvas). Nil when the engine had nothing to copy.
    static func copied(from browser: CraBrowser, scrollbarWidth: Double, canvas: String, checkOverview: Bool = true,
                       completion: @escaping @MainActor ((hex: String, painted: Bool)?) -> Void) {
        let page = browser.copyablePictureSize
        guard let corner = PagePicture.toolbarCorner(page: page, scrollbarWidth: scrollbarWidth) else { completion(nil); return }
        let overview = checkOverview ? PagePicture.overview(page: page) : nil
        if browser.canSampleToolbarDirectly {
            browser.sampleToolbar(corner: corner, overview: overview, canvasHex: canvas, completion: completion)
            return
        }
        browser.copyPicture(corner) { [weak browser] image in
            guard let image, let hex = ToolbarSample.hex(rgba: rgba(image, width: image.width, height: image.height)) else { completion(nil); return }
            guard hex.caseInsensitiveCompare(canvas) == .orderedSame else { completion((hex, true)); return }
            guard let overview else { completion((hex, false)); return }
            guard let browser else { completion(nil); return }
            browser.copyPicture(overview) { image in
                completion(image.map { (hex, !ToolbarSample.onlyCanvas(rgba: rgba($0, width: $0.width, height: $0.height), canvas: canvas)) })
            }
        }
    }

    /// The reading from a screenshot of the whole page, read off the main thread.
    static func screenshot(of browser: CraBrowser, scrollbarWidth: Double, canvas: String,
                           completion: @escaping @MainActor ((hex: String, painted: Bool)?) -> Void) {
        let scale = Double(browser.containerView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        browser.captureScreenshot(params: #"{"format":"png","optimizeForSpeed":true}"#) { shot, _ in
            guard let shot else { MainActor.assumeIsolated { completion(nil) }; return }
            DispatchQueue.global(qos: .utility).async {
                let read = (try? JSONSerialization.jsonObject(with: Data(shot.utf8)) as? [String: Any])
                    .flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) }
                    .flatMap { decode(png: $0, scale: scale, scrollbarWidth: scrollbarWidth, canvas: canvas) }
                DispatchQueue.main.async { MainActor.assumeIsolated { completion(read) } }
            }
        }
    }

    /// The canvas a page shows before its first frame (CraBrowser.pageCanvasColor) as "#RRGGBB"; the toolbar's
    /// stand-in while a new tab loads on dark websites (#1024).
    static var canvasHex: String {
        guard let c = CraBrowser.pageCanvasColor.usingColorSpace(.sRGB) else { return "" }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// The corner's colour, and whether the capture holds anything besides the canvas (ToolbarSample.onlyCanvas, #1704),
    /// read from a 160 × 100 grid of the capture's own pixels (nearest-neighbour: no blending, so a blank frame's copy is
    /// exactly the canvas, edges included). Skips the full-frame grid when the corner is not the canvas colour.
    nonisolated static func decode(png: Data, scale: Double, scrollbarWidth: Double, canvas: String) -> (hex: String, painted: Bool)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              let hex = corner(of: image, scale: scale, scrollbarWidth: scrollbarWidth) else { return nil }
        guard hex.caseInsensitiveCompare(canvas) == .orderedSame else { return (hex, true) }
        let pixels = rgba(image, width: 160, height: 100, blended: false)
        return (hex, !pixels.isEmpty && !ToolbarSample.onlyCanvas(rgba: pixels, canvas: canvas))
    }

    nonisolated private static func corner(of image: CGImage, scale: Double, scrollbarWidth: Double) -> String? {
        guard let p = ToolbarSample.patch(imageWidth: image.width, imageHeight: image.height, scale: scale, scrollbarWidth: scrollbarWidth),
              let crop = image.cropping(to: CGRect(x: p.x, y: p.y, width: p.width, height: p.height)) else { return nil }
        return ToolbarSample.hex(rgba: rgba(crop, width: p.width, height: p.height))
    }

    /// `image` drawn `width` × `height` as 8-bit sRGB pixels; none when it can't be drawn.
    nonisolated private static func rgba(_ image: CGImage, width: Int, height: Int, blended: Bool = true) -> [UInt8] {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = ctx.data else { return [] }
        if !blended { ctx.interpolationQuality = .none }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }
}
