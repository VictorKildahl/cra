import CoreFoundation
import CoreGraphics
import Foundation

/// Decisions for `page_screenshot`: argument validation, capture-clip and scale planning, CDP
/// parameter building, binary header parsing, and response payloads.
///
/// By default, inline viewport captures stay capped at 1280 CSS pixels so vision models can read them
/// quickly and `page_click`/`page_hover`/`page_scroll`/`page_upload`/`page_drag` x/y coordinates keep a single predictable scale.
/// Full-page and element captures are refused past a pixel ceiling (16,384 px per edge, 16 MP total)
/// so Chromium's Skia/Metal backing surface cannot OOM on extreme pages, come back inline under the
/// same 1280-pixel cap by default, and never overwrite the tab's viewport coordinate scale. Opt-in
/// `nativeResolution` captures unscaled backing pixels (defaulting to PNG, subject to the same
/// 16,384 px / 16 MP pixel cap and 750 KB inline base64 payload limit). Nothing is written to disk:
/// an agent gets the image in the reply, as for a viewport capture.
public enum MCPScreenshot {
    public enum Format: String, Equatable, Sendable {
        case jpeg
        case png

        public var mimeType: String {
            switch self {
            case .jpeg: "image/jpeg"
            case .png: "image/png"
            }
        }
    }

    public enum Target: Equatable, Sendable {
        case viewport
        case fullPage
        case ref(String)
        case selector(String)
    }

    public struct Options: Equatable, Sendable {
        public let target: Target
        public let format: Format
        public let nativeResolution: Bool
        public let saveToFile: Bool

        public init(target: Target = .viewport, format: Format = .jpeg, nativeResolution: Bool = false, saveToFile: Bool = false) {
            self.target = target
            self.format = format
            self.nativeResolution = nativeResolution
            self.saveToFile = saveToFile
        }

        /// Only viewport screenshots map image pixels back to viewport CSS pixels for
        /// `page_click`, `page_hover`, `page_scroll`, `page_upload` and `page_drag`.
        public var isInlineViewport: Bool { target == .viewport }

        /// True whenever any option beyond the default viewport JPEG is requested.
        public var isExtended: Bool { target != .viewport || format != .jpeg || nativeResolution || saveToFile }

        /// Only a clipped capture (the full page, an element) scales by the page's device pixel ratio. The
        /// viewport capture never clips, so it doesn't ask the page for it: reading it needs
        /// `Page.getFrameTree`, which a WebKit tab (Spotify, Netflix: ProtectedMediaSites) doesn't answer,
        /// and a plain `page_screenshot` there failed once #1158 asked every time.
        public var needsDevicePixelRatio: Bool { target != .viewport }
    }

    public struct Plan: Equatable, Sendable {
        public let clipX: Double
        public let clipY: Double
        public let clipWidth: Double
        public let clipHeight: Double
        public let cdpScale: Double
        public let imageScale: Double
        public let expectedWidth: Int
        public let expectedHeight: Int
        public let captureBeyondViewport: Bool
        public let updatesScreenshotScale: Bool

        public init(clipX: Double, clipY: Double, clipWidth: Double, clipHeight: Double,
                    cdpScale: Double, imageScale: Double, expectedWidth: Int, expectedHeight: Int,
                    captureBeyondViewport: Bool, updatesScreenshotScale: Bool) {
            self.clipX = clipX
            self.clipY = clipY
            self.clipWidth = clipWidth
            self.clipHeight = clipHeight
            self.cdpScale = cdpScale
            self.imageScale = imageScale
            self.expectedWidth = expectedWidth
            self.expectedHeight = expectedHeight
            self.captureBeyondViewport = captureBeyondViewport
            self.updatesScreenshotScale = updatesScreenshotScale
        }
    }

    public struct PlanError: Error, Equatable, Sendable {
        public let message: String

        public init(message: String) {
            self.message = message
        }
    }

    public struct ImageSize: Equatable, Sendable {
        public let width: Int
        public let height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    /// Page.captureScreenshot's parameters for inline viewport JPEGs (#1180): no clip, nothing beyond
    /// the viewport, so Chromium never resizes the live page's view. A near-lossless JPEG, a tenth of a
    /// Retina PNG's bytes over the DevTools pipe; Cra scales it and encodes the reply at `quality`.
    public static let request: [String: Any] = ["format": "jpeg", "quality": 92, "captureBeyondViewport": false, "optimizeForSpeed": true]

    /// The reply's JPEG quality, as before (75).
    public static let quality = 0.75

    /// The longest side of an inline image, in pixels.
    public static let longestSide = 1280.0

    /// Image pixels per CSS pixel for a viewport of `width` × `height` CSS pixels: 1 up to the budget.
    public static func scale(width: Double, height: Double) -> Double { min(1, longestSide / max(width, height)) }

    /// The inline viewport image's size in pixels.
    public static func size(width: Double, height: Double) -> CGSize {
        let s = scale(width: width, height: height)
        return CGSize(width: (width * s).rounded(), height: (height * s).rounded())
    }

    /// Longest edge of inline screenshots, matching Cra's original viewport cap so inline responses
    /// stay compact and fast to inspect.
    public static let inlineMaxEdge: Double = longestSide
    /// Maximum UTF-8 byte length of base64 image data returned inline over MCP stdio.
    public static let inlineBase64Limit = 750_000
    /// Maximum raw byte length of a screenshot written to disk via `saveToFile=true` (32 MiB).
    public static let exportMaxBytes = 32 * 1024 * 1024
    /// Maximum edge length (CSS pixels) of a full-page or element capture's area, staying within
    /// Chromium/Metal's 16,384 px texture limit.
    public static let exportMaxEdge: Double = 16_384
    /// Maximum area (16 MP) of a full-page or element capture so GPU readback cannot OOM.
    public static let exportMaxPixels: Double = 16_777_216
    /// Maximum edge length (backing pixels) for a native-resolution capture.
    public static let nativeMaxEdge: Double = exportMaxEdge
    /// Maximum area (16 MP, backing pixels) for a native-resolution capture.
    public static let nativeMaxPixels: Double = exportMaxPixels
    /// JPEG encoding quality passed to Chromium's `Page.captureScreenshot`.
    public static let jpegQuality = 75

    /// Why a `page_screenshot` call's arguments are refused, or nil when they are valid.
    public static func problem(arguments: [String: Any]) -> String? {
        var fullPage = false
        if let value = arguments["fullPage"] {
            guard let flag = boolFlag(value) else { return "fullPage must be true or false." }
            fullPage = flag
        }
        if let value = arguments["nativeResolution"] {
            guard boolFlag(value) != nil else { return "nativeResolution must be true or false." }
        }
        if let value = arguments["saveToFile"] {
            guard boolFlag(value) != nil else { return "saveToFile must be true or false." }
        }
        if let value = arguments["format"] {
            guard let raw = value as? String, Format(rawValue: raw) != nil else {
                return "format must be one of jpeg, png."
            }
        }
        let hasRef = arguments["ref"] != nil
        let hasSelector = arguments["selector"] != nil
        if hasRef && hasSelector {
            return "Give one target: ref or selector."
        }
        if fullPage && (hasRef || hasSelector) {
            return "fullPage cannot be combined with ref or selector."
        }
        if let value = arguments["ref"] {
            guard let ref = value as? String else { return "ref must be a string." }
            if ref.isEmpty || ref.count > 100 { return "ref is not one page_snapshot returned." }
        }
        if let value = arguments["selector"] {
            guard let selector = value as? String else { return "selector must be a string." }
            if selector.isEmpty || selector.utf8.count > 2048 { return "selector must be 1–2048 bytes." }
        }
        return nil
    }

    /// Parses validated `page_screenshot` arguments into typed options, or nil if invalid.
    public static func parse(_ arguments: [String: Any]) -> Options? {
        guard problem(arguments: arguments) == nil else { return nil }
        let nativeResolution = boolFlag(arguments["nativeResolution"]) ?? false
        let saveToFile = boolFlag(arguments["saveToFile"]) ?? false
        let format = (arguments["format"] as? String).flatMap(Format.init(rawValue:)) ?? (nativeResolution ? .png : .jpeg)
        let target: Target
        if boolFlag(arguments["fullPage"]) == true {
            target = .fullPage
        } else if let ref = arguments["ref"] as? String {
            target = .ref(ref)
        } else if let selector = arguments["selector"] as? String {
            target = .selector(selector)
        } else {
            target = .viewport
        }
        return Options(target: target, format: format, nativeResolution: nativeResolution, saveToFile: saveToFile)
    }

    /// Returns the element's viewport-space crop rectangle when its entire `DOM.getBoxModel` border quad
    /// fits inside the current visual viewport, allowing Cra to crop an unclipped viewport capture in Swift
    /// without sending CDP `clip` to Chromium (#1180). Returns nil when the element extends beyond the viewport.
    public static func viewportCrop(quad: [Double], viewportSize: CGSize) -> CGRect? {
        guard viewportSize.width.isFinite, viewportSize.height.isFinite,
              viewportSize.width > 0, viewportSize.height > 0,
              quad.count == 8, quad.allSatisfy(\.isFinite) else { return nil }
        let xs = [quad[0], quad[2], quad[4], quad[6]]
        let ys = [quad[1], quad[3], quad[5], quad[7]]
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let tolerance = 0.5
        guard minX >= -tolerance, minY >= -tolerance,
              maxX <= viewportSize.width + tolerance, maxY <= viewportSize.height + tolerance else { return nil }
        let clampedMinX = max(0, minX)
        let clampedMinY = max(0, minY)
        let clampedMaxX = min(viewportSize.width, maxX)
        let clampedMaxY = min(viewportSize.height, maxY)
        let width = clampedMaxX - clampedMinX
        let height = clampedMaxY - clampedMinY
        guard width > 0, height > 0 else { return nil }
        return CGRect(x: clampedMinX, y: clampedMinY, width: width, height: height)
    }

    /// Converts an 8-value CDP quad (`[x1, y1, ..., x4, y4]`) plus scroll offset into a positive
    /// document-space axis-aligned clip rectangle, clamping negative origin coordinates to `0`.
    public static func clipRect(quad: [Double], offsetX: Double, offsetY: Double) -> CGRect? {
        guard quad.count == 8, offsetX.isFinite, offsetY.isFinite, quad.allSatisfy(\.isFinite) else {
            return nil
        }
        let xs = [quad[0], quad[2], quad[4], quad[6]]
        let ys = [quad[1], quad[3], quad[5], quad[7]]
        let rawMinX = xs.min()! + offsetX
        let rawMaxX = xs.max()! + offsetX
        let rawMinY = ys.min()! + offsetY
        let rawMaxY = ys.max()! + offsetY
        let minX = max(0, rawMinX)
        let minY = max(0, rawMinY)
        let width = rawMaxX - minX
        let height = rawMaxY - minY
        guard minX.isFinite, minY.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else {
            return nil
        }
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    /// Resolves the best-known display scale factor for pre-capture viewport sizing without
    /// requiring `Page.getFrameTree` (preserving WebKit DRM compatibility, #1158).
    public static func viewportScale(configured: Double?, windowBacking: Double?, screenBacking: Double?) -> Double {
        for candidate in [configured, windowBacking, screenBacking] {
            if let value = candidate, value.isFinite, value > 0 {
                return value
            }
        }
        return 1
    }

    private static func nativeLimitError(dimensions: String?) -> PlanError {
        let prefix = dimensions.map { "Screenshot resolution (\($0) px)" } ?? "Screenshot resolution"
        return PlanError(
            message: "\(prefix) exceeds Cra's \(Int(nativeMaxEdge)) px edge or 16 MP limit. Capture a smaller element with ref or selector, or omit nativeResolution."
        )
    }

    /// Validates native-resolution pixel dimensions against the 16,384 px edge and 16 MP area ceilings.
    public static func validateNativeSize(_ size: ImageSize) -> PlanError? {
        guard size.width > 0, size.height > 0 else {
            return PlanError(message: "Screenshot area is empty or invalid.")
        }
        let maxEdge = max(size.width, size.height)
        let area = Double(size.width) * Double(size.height)
        if maxEdge > Int(nativeMaxEdge) || !area.isFinite || area > nativeMaxPixels {
            return nativeLimitError(dimensions: "\(size.width)×\(size.height)")
        }
        return nil
    }

    /// Plans clip geometry, CDP scale, and coordinate-scale side effects for a target rectangle.
    ///
    /// CDP multiplies `clip.scale` by Chromium's device pixel ratio (`dpr`), so `cdpScale` divides
    /// the desired output `imageScale` by `safeDPR`. By default captures scale to `inlineMaxEdge`;
    /// when `options.nativeResolution` is true, `cdpScale` is `1.0` and `imageScale` is `safeDPR`
    /// (subject to `nativeMaxEdge` and `nativeMaxPixels`).
    public static func plan(rect: CGRect, dpr: Double, options: Options) -> Result<Plan, PlanError> {
        let clipX = Double(rect.origin.x)
        let clipY = Double(rect.origin.y)
        let clipWidth = Double(rect.size.width)
        let clipHeight = Double(rect.size.height)
        guard clipX.isFinite, clipY.isFinite, clipWidth.isFinite, clipHeight.isFinite,
              clipWidth > 0, clipHeight > 0 else {
            return .failure(PlanError(message: "Screenshot area is empty or invalid."))
        }

        let safeDPR = dpr.isFinite && dpr > 0 ? dpr : 1
        let maxEdge = max(clipWidth, clipHeight)
        let area = clipWidth * clipHeight

        if options.target != .viewport {
            if maxEdge > exportMaxEdge || !area.isFinite || area > exportMaxPixels {
                return .failure(PlanError(
                    message: "Screenshot area exceeds Cra's \(Int(exportMaxEdge)) px edge or 16 MP limit. Capture a smaller element with ref or selector."
                ))
            }
        }

        let captureBeyondViewport = options.target != .viewport
        let updatesScreenshotScale = options.target == .viewport

        if options.nativeResolution {
            let imageScale = safeDPR
            let scaledWidth = (clipWidth * imageScale).rounded()
            let scaledHeight = (clipHeight * imageScale).rounded()
            let scaledArea = scaledWidth * scaledHeight
            if !scaledWidth.isFinite || !scaledHeight.isFinite
                || scaledWidth > nativeMaxEdge || scaledHeight > nativeMaxEdge
                || !scaledArea.isFinite || scaledArea > nativeMaxPixels {
                let dimensions = scaledWidth.isFinite && scaledHeight.isFinite
                    && scaledWidth < Double(Int.max) && scaledHeight < Double(Int.max)
                    ? "\(max(1, Int(scaledWidth)))×\(max(1, Int(scaledHeight)))"
                    : nil
                return .failure(nativeLimitError(dimensions: dimensions))
            }
            let expectedWidth = max(1, Int(scaledWidth))
            let expectedHeight = max(1, Int(scaledHeight))
            return .success(Plan(
                clipX: clipX,
                clipY: clipY,
                clipWidth: clipWidth,
                clipHeight: clipHeight,
                cdpScale: 1.0,
                imageScale: imageScale,
                expectedWidth: expectedWidth,
                expectedHeight: expectedHeight,
                captureBeyondViewport: captureBeyondViewport,
                updatesScreenshotScale: updatesScreenshotScale
            ))
        }

        let imageScale = min(1, inlineMaxEdge / maxEdge)
        let cdpScale = imageScale / safeDPR
        let expectedWidth = max(1, Int((clipWidth * imageScale).rounded()))
        let expectedHeight = max(1, Int((clipHeight * imageScale).rounded()))

        return .success(Plan(
            clipX: clipX,
            clipY: clipY,
            clipWidth: clipWidth,
            clipHeight: clipHeight,
            cdpScale: cdpScale,
            imageScale: imageScale,
            expectedWidth: expectedWidth,
            expectedHeight: expectedHeight,
            captureBeyondViewport: captureBeyondViewport,
            updatesScreenshotScale: updatesScreenshotScale
        ))
    }

    /// Updates a viewport native-resolution plan with the captured image's actual backing pixel dimensions
    /// and effective `imageScale` (because viewport captures do not fetch `devicePixelRatio` pre-capture).
    public static func resolvedPlan(_ plan: Plan, actualSize: ImageSize, options: Options) -> Plan {
        guard options.nativeResolution, options.target == .viewport,
              actualSize.width > 0, actualSize.height > 0, plan.clipWidth > 0 else {
            return plan
        }
        let actualScale: Double
        if actualSize.width == Int(plan.clipWidth.rounded()) && actualSize.height == Int(plan.clipHeight.rounded()) {
            actualScale = 1.0
        } else {
            actualScale = Double(actualSize.width) / plan.clipWidth
        }
        return Plan(
            clipX: plan.clipX,
            clipY: plan.clipY,
            clipWidth: plan.clipWidth,
            clipHeight: plan.clipHeight,
            cdpScale: plan.cdpScale,
            imageScale: actualScale,
            expectedWidth: actualSize.width,
            expectedHeight: actualSize.height,
            captureBeyondViewport: plan.captureBeyondViewport,
            updatesScreenshotScale: plan.updatesScreenshotScale
        )
    }

    /// Refuses inline screenshot payloads that reach or exceed `inlineBase64Limit` (750,000 bytes),
    /// keeping the MCP JSON-RPC line safely below `MCPProtocol.messageLimit`.
    /// Skipped when `options.saveToFile` is true because the image is written privately to `mcp-exports`.
    public static func validatePayload(base64ByteCount: Int, options: Options) -> String? {
        guard !options.saveToFile else { return nil }
        guard base64ByteCount < inlineBase64Limit else {
            if options.nativeResolution {
                return options.format == .png
                    ? "Native screenshot exceeds the inline response limit. Use saveToFile=true, format=\"jpeg\", capture a smaller element with ref or selector, or omit nativeResolution."
                    : "Native screenshot exceeds the inline response limit. Use saveToFile=true, capture a smaller element with ref or selector, or omit nativeResolution."
            }
            return options.format == .png
                ? "Screenshot exceeds the inline response limit. Use format=\"jpeg\" or a smaller element."
                : "Screenshot exceeds the response limit. Capture a smaller element with ref or selector."
        }
        return nil
    }

    /// Validates raw image byte count before writing a `saveToFile=true` export to `mcp-exports`.
    public static func validateExportBytes(_ byteCount: Int) -> String? {
        guard byteCount > 0 else { return "Screenshot data unavailable." }
        guard byteCount <= exportMaxBytes else { return "Screenshot file exceeds the 32 MiB export limit." }
        return nil
    }

    /// Unique filename inside `mcp-exports` for a `saveToFile=true` screenshot.
    public static func exportFilename(format: Format, id: String = UUID().uuidString) -> String {
        let ext = format == .png ? "png" : "jpg"
        return "\(id).\(ext)"
    }

    /// JSON metadata payload returned when `saveToFile=true` writes the screenshot to a private file.
    public static func fileExportInfo(plan: Plan, options: Options, actualSize: ImageSize? = nil, path: String, bytes: Int) -> [String: Any] {
        var info = inlineInfo(plan: plan, options: options, actualSize: actualSize)
        info["path"] = path
        info["bytes"] = bytes
        info["format"] = options.format.rawValue
        return info
    }

    /// Builds unclipped `Page.captureScreenshot` parameters for viewport captures (#1180), keeping
    /// Chromium from resizing the live view while the capture runs.
    public static func viewportRequest(format: Format, rescaling: Bool) -> [String: Any] {
        switch format {
        case .jpeg:
            return rescaling ? request : ["format": "jpeg", "quality": jpegQuality, "captureBeyondViewport": false]
        case .png:
            return ["format": "png", "captureBeyondViewport": false]
        }
    }

    /// Builds clipped `Page.captureScreenshot` CDP parameters for full-page and element captures.
    /// `quality` is included only for JPEG because Chromium ignores it for PNG.
    public static func cdpParams(plan: Plan, format: Format) -> [String: Any] {
        var params: [String: Any] = [
            "format": format.rawValue,
            "captureBeyondViewport": plan.captureBeyondViewport,
            "clip": [
                "x": plan.clipX,
                "y": plan.clipY,
                "width": plan.clipWidth,
                "height": plan.clipHeight,
                "scale": plan.cdpScale,
            ],
        ]
        if format == .jpeg {
            params["quality"] = jpegQuality
        }
        return params
    }

    /// Validates encoded PNG or JPEG header bytes and extracts exact pixel dimensions without
    /// decoding the full image bitmap.
    public static func imageSize(of data: Data, format: Format) -> ImageSize? {
        data.withUnsafeBytes { raw in
            switch format {
            case .png:
                return pngSize(raw)
            case .jpeg:
                return jpegSize(raw)
            }
        }
    }

    /// Text metadata paired with an inline screenshot image block.
    public static func inlineInfo(plan: Plan, options: Options, actualSize: ImageSize? = nil) -> [String: Any] {
        let width = actualSize?.width ?? plan.expectedWidth
        let height = actualSize?.height ?? plan.expectedHeight
        let coordinates: String
        if options.isInlineViewport {
            coordinates = plan.imageScale == 1
                ? "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels (CSS pixels)."
                : "x/y for page_click, page_hover, page_scroll, page_upload and page_drag are these image pixels; Cra scales them by \(1 / plan.imageScale) to CSS pixels."
        } else {
            switch options.target {
            case .fullPage:
                coordinates = "Not for x/y input: this is a full-page screenshot. Take a viewport page_screenshot for page_click, page_hover, page_scroll, page_upload or page_drag x/y."
            case .ref, .selector, .viewport:
                coordinates = "Not for x/y input: this is an element screenshot. Take a viewport page_screenshot for page_click, page_hover, page_scroll, page_upload or page_drag x/y."
            }
        }
        return ["width": width, "height": height, "coordinates": coordinates]
    }

    private static func boolFlag(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func pngSize(_ bytes: UnsafeRawBufferPointer) -> ImageSize? {
        // 8-byte PNG signature + 4-byte IHDR length (13) + 4-byte "IHDR" + 4-byte width + 4-byte height.
        guard bytes.count >= 24 else { return nil }
        let magic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for i in 0..<8 where bytes[i] != magic[i] { return nil }
        let ihdrLength = readUInt32BE(bytes, at: 8)
        guard ihdrLength == 13 else { return nil }
        guard bytes[12] == 0x49, bytes[13] == 0x48, bytes[14] == 0x44, bytes[15] == 0x52 else { return nil }
        let width = readUInt32BE(bytes, at: 16)
        let height = readUInt32BE(bytes, at: 20)
        guard width > 0, height > 0, width <= 0x7FFF_FFFF, height <= 0x7FFF_FFFF else { return nil }
        return ImageSize(width: Int(width), height: Int(height))
    }

    private static func jpegSize(_ bytes: UnsafeRawBufferPointer) -> ImageSize? {
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var index = 2
        while index < bytes.count {
            guard bytes[index] == 0xFF else { return nil }
            while index < bytes.count && bytes[index] == 0xFF { index += 1 }
            guard index < bytes.count else { return nil }
            let marker = bytes[index]
            index += 1
            if marker == 0x00 { return nil }
            if marker == 0x01 || (0xD0...0xD8).contains(marker) { continue }
            if marker == 0xD9 || marker == 0xDA { return nil }
            guard index + 1 < bytes.count else { return nil }
            let length = (Int(bytes[index]) << 8) | Int(bytes[index + 1])
            guard length >= 2, index + length <= bytes.count else { return nil }
            if marker == 0xC0 || marker == 0xC1 || marker == 0xC2 {
                guard length >= 7 else { return nil }
                let height = (Int(bytes[index + 3]) << 8) | Int(bytes[index + 4])
                let width = (Int(bytes[index + 5]) << 8) | Int(bytes[index + 6])
                guard width > 0, height > 0 else { return nil }
                return ImageSize(width: width, height: height)
            }
            index += length
        }
        return nil
    }

    /// Snapshot of the visual viewport's scroll offset and size when an in-viewport element crop
    /// was measured, so Swift-cropped captures refuse stale coordinates if the page scrolls or resizes.
    public struct ViewportState: Equatable, Sendable {
        public let pageX: Double
        public let pageY: Double
        public let clientWidth: Double
        public let clientHeight: Double

        public init(pageX: Double, pageY: Double, clientWidth: Double, clientHeight: Double) {
            self.pageX = pageX
            self.pageY = pageY
            self.clientWidth = clientWidth
            self.clientHeight = clientHeight
        }

        public func matches(_ other: ViewportState, tolerance: Double = 0.5) -> Bool {
            abs(pageX - other.pageX) <= tolerance
                && abs(pageY - other.pageY) <= tolerance
                && abs(clientWidth - other.clientWidth) <= tolerance
                && abs(clientHeight - other.clientHeight) <= tolerance
        }
    }

    public static let documentChangedMessage = "Document changed during screenshot. Take a new screenshot."
    public static let viewportChangedMessage = "Page scrolled or resized during screenshot. Take a new screenshot."

    /// Guard a capture whose clip/crop rectangle was measured on a specific document (`loaderId`) and,
    /// for Swift-cropped viewport captures, a specific visual viewport scroll/size.
    /// Checking both before and after `capture` guarantees a mid-flight navigation, scroll or resize
    /// never returns mismatched pixels. `onCaptureFailure` runs if `capture` itself throws
    /// (e.g. timeout/cancellation) so clipped captures can restore Chromium's live view emulation (#1180).
    public static func captureGuarded<Output>(
        expectedDocument: String?,
        currentDocument: () async throws -> String?,
        expectedViewport: ViewportState? = nil,
        currentViewport: (() async throws -> ViewportState?)? = nil,
        capture: () async throws -> String,
        onCaptureFailure: (() async -> Void)? = nil,
        finish: (String) async throws -> Output
    ) async throws -> Output {
        func verify() async throws {
            if let expectedDocument {
                guard try await currentDocument() == expectedDocument else {
                    throw PlanError(message: documentChangedMessage)
                }
            }
            if let expectedViewport {
                guard let actual = try await currentViewport?(), expectedViewport.matches(actual) else {
                    throw PlanError(message: viewportChangedMessage)
                }
            }
        }
        try await verify()
        let data: String
        do {
            data = try await capture()
        } catch {
            await onCaptureFailure?()
            throw error
        }
        try await verify()
        return try await finish(data)
    }

    /// Whether Chromium's raw base64 screenshot can be returned without decoding/re-encoding:
    /// no crop is requested, pixel dimensions already match the target size, and for JPEG
    /// the raw base64 payload already fits inside `inlineBase64Limit`.
    public static func canPassThroughEncodedImage(
        hasCrop: Bool,
        actualSize: ImageSize,
        targetSize: ImageSize,
        format: Format,
        base64ByteCount: Int
    ) -> Bool {
        guard !hasCrop,
              actualSize.width > 0, actualSize.height > 0,
              actualSize == targetSize else {
            return false
        }
        return format == .png || base64ByteCount < inlineBase64Limit
    }

    private static func readUInt32BE(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
}
