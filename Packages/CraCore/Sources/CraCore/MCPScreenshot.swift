import CoreGraphics

/// MCP's page_screenshot (#1180). Chromium takes a clipped or scaled capture by resizing the page's view to the image and
/// emulating its scale until the capture returns, so one that never returned (a stuck tab, a timeout, a navigation)
/// left the page drawn small in the top-left corner, and every capture shrank the page on screen while it ran. Cra asks
/// for the viewport as it is, at the display's pixels, and scales the picture to the budget itself.
public enum MCPScreenshot {
    /// Page.captureScreenshot's parameters: no clip, nothing beyond the viewport. A near-lossless JPEG, a tenth of a
    /// Retina PNG's bytes over the DevTools pipe; Cra scales it and encodes the reply at `quality`.
    public static let request: [String: Any] = ["format": "jpeg", "quality": 92, "captureBeyondViewport": false, "optimizeForSpeed": true]

    /// The reply's JPEG quality, as before (75).
    public static let quality = 0.75

    /// The longest side of the image, in pixels.
    public static let longestSide = 1280.0

    /// Image pixels per CSS pixel for a viewport of `width` × `height` CSS pixels: 1 up to the budget.
    public static func scale(width: Double, height: Double) -> Double { min(1, longestSide / max(width, height)) }

    /// The image's size in pixels.
    public static func size(width: Double, height: Double) -> CGSize {
        let s = scale(width: width, height: height)
        return CGSize(width: (width * s).rounded(), height: (height * s).rounded())
    }
}
