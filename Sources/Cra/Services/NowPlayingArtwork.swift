import AppKit
import CraEngine
import ImageIO
import Observation

/// The sidebar player's artwork (Discussion #761): the picture a page's media session names, loaded through
/// that page's own network session (DevTools' Network.loadNetworkResource, read back as a stream), so it goes
/// where the page's own requests go: no cookies sent, the page's proxy and profile. A `data:` picture is decoded
/// here. A WebKit page has no DevTools session: its picture is fetched as its icon is, with no cookies (#2045,
/// NowPlayingArtworkRoute). The last 24 are kept.
@MainActor @Observable
final class NowPlayingArtwork {
    static let shared = NowPlayingArtwork()

    /// The artwork is drawn 48 pt wide, so a Retina display wants about this many pixels.
    nonisolated static let pixels = 112
    private static let limit = 24
    nonisolated private static let maxBytes = NowPlayingArtworkRoute.maxBytes

    struct Picture {
        let image: NSImage?
        let palette: CGImage
    }

    private(set) var pictures: [String: Picture] = [:]
    @ObservationIgnored private var order: [String] = []
    /// An island requesting an in-flight compact cover also needs its thumbnail.
    @ObservationIgnored private var loading: [String: Bool] = [:]
    @ObservationIgnored private var failed: Set<String> = []

    func picture(_ url: String?) -> Picture? { url.flatMap { pictures[$0] } }

    /// cra://debug's readout: "WxH" of the loaded picture, "loading", "failed" or "none".
    func debugState(_ url: String?) -> String {
        guard let url else { return "none" }
        if let image = pictures[url]?.image { return "\(Int(image.size.width))x\(Int(image.size.height))" }
        return loading[url] != nil ? "loading" : failed.contains(url) ? "failed" : "none"
    }

    func load(_ url: String, through browser: CraBrowser, paletteOnly: Bool = false) {
        if let picture = pictures[url], paletteOnly || picture.image != nil { return }
        if loading[url] != nil {
            if !paletteOnly { loading[url] = true }
            return
        }
        guard !failed.contains(url), loading.count < Self.limit else { return }
        let webKit = browser as? WebKitBrowser
        let route = NowPlayingArtworkRoute.route(for: url, pageHasDevTools: webKit == nil)
        guard route != .none else { return noteFailed(url) }
        loading[url] = !paletteOnly
        Task { @MainActor [weak browser, weak webKit] in
            var data: Data?
            if route == .direct, let webKit, let address = URL(string: url) {
                data = await webKit.fetchArtwork(address)
            } else if route == .pageNetwork, let browser {
                data = await Self.fetch(url, through: browser)
            }
            let decoded = await decoder.decode(data, inline: route == .decode ? url : nil)
            let wantsImage = loading.removeValue(forKey: url) == true
            guard let decoded else {
                noteFailed(url)
                return
            }
            // Results are keyed by the requested URL. A card which has since changed
            // tracks looks up only its new URL, even when the old fetch finishes last.
            let image = wantsImage ? NSImage(cgImage: decoded.thumbnail, size: .zero) : nil
            pictures[url] = Picture(image: image, palette: decoded.palette)
            order.removeAll { $0 == url }
            order.append(url)
            while order.count > Self.limit { pictures[order.removeFirst()] = nil }
        }
    }

    /// Not asked for again while it's remembered. A page's data: picture is its own address, megabytes of it, and a day of
    /// music brings many.
    private func noteFailed(_ url: String) {
        if failed.count >= 50 { failed.removeAll() }
        failed.insert(url)
    }

    private let decoder = Decoder()

    /// Serialize ImageIO work outside the main actor. Some formats still need to
    /// decompress the original to make a thumbnail, so bound source pixels too.
    private actor Decoder {
        func decode(_ data: Data?, inline: String?) -> (thumbnail: CGImage, palette: CGImage)? {
            guard let bytes = data ?? inline.flatMap(NowPlayingArtwork.decodeDataURL), bytes.count <= maxBytes,
                  let thumbnail = thumbnail(bytes),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.interpolationQuality = .high
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 2, height: 2))
            guard let palette = context.makeImage() else { return nil }
            return (thumbnail, palette)
        }

        private func thumbnail(_ bytes: Data) -> CGImage? {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetType(source) != nil else { return drawCover(bytes) }
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
                  width <= (4096 * 4096) / height else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: min(pixels, max(width, height))
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }

        /// AppKit also understands vector covers (SVG) that ImageIO cannot identify.
        /// Draw directly into the thumbnail on this actor. Only the small CGImage leaves it.
        private func drawCover(_ bytes: Data) -> CGImage? {
            guard let image = NSImage(data: bytes), image.isValid else { return nil }
            let size = image.size
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
            let scale = min(1, CGFloat(pixels) / max(size.width, size.height))
            let width = max(1, Int((size.width * scale).rounded()))
            let height = max(1, Int((size.height * scale).rounded()))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }
    }

    // MARK: Loading

    nonisolated private static func decodeDataURL(_ url: String) -> Data? {
        guard url.count <= maxBytes * 2, let comma = url.firstIndex(of: ",") else { return nil }
        let header = url[..<comma], body = String(url[url.index(after: comma)...])
        return header.hasSuffix(";base64") ? Data(base64Encoded: body) : body.removingPercentEncoding.map { Data($0.utf8) }
    }

    private static func call(_ browser: CraBrowser, _ method: String, _ params: [String: Any]) async -> [String: Any]? {
        let json = (try? JSONSerialization.data(withJSONObject: params)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return await withCheckedContinuation { (done: CheckedContinuation<[String: Any]?, Never>) in
            browser.sendDevToolsMethod(method, params: json) { result, error in
                let object = error == nil ? result?.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } : nil
                done.resume(returning: object)
            }
        }
    }

    private static func fetch(_ url: String, through browser: CraBrowser) async -> Data? {
        guard let tree = await call(browser, "Page.getFrameTree", [:]),
              let frame = ((tree["frameTree"] as? [String: Any])?["frame"] as? [String: Any])?["id"] as? String,
              let answer = await call(browser, "Network.loadNetworkResource",
                                      ["frameId": frame, "url": url, "options": ["disableCache": false, "includeCredentials": false]]),
              let resource = answer["resource"] as? [String: Any], resource["success"] as? Bool == true,
              let stream = resource["stream"] as? String else { return nil }
        var data = Data(), complete = false
        while data.count <= maxBytes {
            guard let chunk = await call(browser, "IO.read", ["handle": stream, "size": 65536]), let text = chunk["data"] as? String,
                  let bytes = chunk["base64Encoded"] as? Bool == true ? Data(base64Encoded: text) : Data(text.utf8) else { break }
            data.append(bytes)
            if chunk["eof"] as? Bool == true {
                complete = true
                break
            }
        }
        _ = await call(browser, "IO.close", ["handle": stream])
        return complete ? data : nil
    }
}
