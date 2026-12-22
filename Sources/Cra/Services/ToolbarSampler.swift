import AppKit
import CraEngine

/// Reads a page's toolbar colour off its pixels (ToolbarSample: the top-right corner, as Arc does, #629).
///
/// No `clip`: a clipped Page.captureScreenshot makes Chromium emulate the clip on the live page,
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
        let scale = Double(browser.containerView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        let scrollbar = scrollbarWidth, canvas = canvasHex
        browser.captureScreenshot(params: #"{"format":"png","optimizeForSpeed":true}"#) { [weak browser] shot, _ in
            guard let shot else { MainActor.assumeIsolated { completion(nil) }; return }
            DispatchQueue.global(qos: .utility).async {
                let read = (try? JSONSerialization.jsonObject(with: Data(shot.utf8)) as? [String: Any])
                    .flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) }
                    .flatMap { decode(png: $0, scale: scale, scrollbarWidth: scrollbar, canvas: canvas) }
                guard let read else { DispatchQueue.main.async { MainActor.assumeIsolated { completion(nil) } }; return }
                let hex = read.hex
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // A reading of the canvas colour says whether the frame was painted and what came of it (#1704).
                        if hex.caseInsensitiveCompare(canvas) == .orderedSame {
                            CraLog.note("toolbar reading is the canvas colour: painted=\(read.painted ? 1 : 0) attempt=\(attempt)")
                        }
                        guard attempt < ToolbarSample.canvasRetries,
                              ToolbarSample.readsOnlyTheCanvas(reading: hex, canvas: canvas, background: background(), painted: read.painted) else {
                            completion(hex)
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
                }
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
        let w = 160, h = 100
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = ctx.data else { return (hex, false) }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let rgba = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        return (hex, !ToolbarSample.onlyCanvas(rgba: rgba, canvas: canvas))
    }

    nonisolated private static func corner(of image: CGImage, scale: Double, scrollbarWidth: Double) -> String? {
        guard let p = ToolbarSample.patch(imageWidth: image.width, imageHeight: image.height, scale: scale, scrollbarWidth: scrollbarWidth),
              let crop = image.cropping(to: CGRect(x: p.x, y: p.y, width: p.width, height: p.height)),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: p.width, height: p.height, bitsPerComponent: 8, bytesPerRow: p.width * 4,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = ctx.data else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: p.width, height: p.height))
        let rgba = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: p.width * p.height * 4))
        return ToolbarSample.hex(rgba: rgba)
    }
}
