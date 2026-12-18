import CoreFoundation
import Foundation

/// Pure decisions and payload helpers for visually freezing an on-screen page while Chromium runs a
/// beyond-viewport `Page.captureScreenshot` (#1834).
///
/// Chromium's `PageHandler::CaptureScreenshot` with `captureBeyondViewport: true` calls
/// `SetDeviceEmulationParams` + `SetSize` on `RenderWidgetHostViewCocoa`, resizing the live view to the
/// clipped dimensions (for example `166x640` in the top-left corner) and exposing the pane's canvas
/// behind it until the capture completes. Showing a viewport snapshot above the host view during the
/// capture keeps hidden/windowless tabs untouched while preventing any visible corner shrink or flash.
public enum PageCaptureFreeze {
    public struct HostVisibility: Equatable, Sendable {
        public let capturesBeyondViewport: Bool
        public let isCreated: Bool
        public let isClosed: Bool
        public let isAgent: Bool
        public let isWebKit: Bool
        public let hasViewWindow: Bool
        public let isWindowVisible: Bool
        public let isWindowMiniaturized: Bool
        public let windowAlpha: Double
        public let isParkedPeek: Bool
        public let isHiddenInHierarchy: Bool
        public let viewWidth: Double
        public let viewHeight: Double

        public init(
            capturesBeyondViewport: Bool,
            isCreated: Bool,
            isClosed: Bool,
            isAgent: Bool,
            isWebKit: Bool,
            hasViewWindow: Bool,
            isWindowVisible: Bool,
            isWindowMiniaturized: Bool,
            windowAlpha: Double,
            isParkedPeek: Bool,
            isHiddenInHierarchy: Bool,
            viewWidth: Double,
            viewHeight: Double
        ) {
            self.capturesBeyondViewport = capturesBeyondViewport
            self.isCreated = isCreated
            self.isClosed = isClosed
            self.isAgent = isAgent
            self.isWebKit = isWebKit
            self.hasViewWindow = hasViewWindow
            self.isWindowVisible = isWindowVisible
            self.isWindowMiniaturized = isWindowMiniaturized
            self.windowAlpha = windowAlpha
            self.isParkedPeek = isParkedPeek
            self.isHiddenInHierarchy = isHiddenInHierarchy
            self.viewWidth = viewWidth
            self.viewHeight = viewHeight
        }
    }

    /// Unclipped lossless viewport snapshot captured before a beyond-viewport capture resizes the view.
    public static let preCaptureParams = #"{"format":"png","captureBeyondViewport":false,"optimizeForSpeed":true}"#

    /// Minimal unclipped capture issued after a clipped capture completes so the freeze overlay stays up
    /// until Viz commits the restored full-size compositor frame.
    public static let restoreBarrierParams = #"{"format":"jpeg","quality":10,"captureBeyondViewport":false,"optimizeForSpeed":true}"#

    /// Safety bounds so a slow or hung pre-capture/barrier never blocks a capture or traps the overlay.
    public static let preCaptureTimeout: TimeInterval = 2.0
    public static let restoreBarrierTimeout: TimeInterval = 0.5
    public static let maxFreezeDuration: TimeInterval = 35.0

    /// Returns true only when `Page.captureScreenshot` params request `captureBeyondViewport: true`.
    public static func capturesBeyondViewport(paramsJSON: String) -> Bool {
        guard let data = paramsJSON.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let value = object["captureBeyondViewport"] as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID() else {
            return false
        }
        return value.boolValue
    }

    /// Decides whether Cra should mount an on-screen visual freeze overlay for this capture.
    /// Deliberately ignores `NSWindow.occlusionState` so secondary-display occlusion quirks and
    /// background window-capture scenarios never leave an on-screen pane unguarded.
    public static func shouldFreeze(_ visibility: HostVisibility) -> Bool {
        visibility.capturesBeyondViewport
            && visibility.isCreated
            && !visibility.isClosed
            && !visibility.isAgent
            && !visibility.isWebKit
            && visibility.hasViewWindow
            && visibility.isWindowVisible
            && !visibility.isWindowMiniaturized
            && visibility.windowAlpha.isFinite && visibility.windowAlpha > 0
            && !visibility.isParkedPeek
            && !visibility.isHiddenInHierarchy
            && visibility.viewWidth.isFinite && visibility.viewWidth > 0
            && visibility.viewHeight.isFinite && visibility.viewHeight > 0
    }

    /// Resolves the layer `contentsScale` matching the decoded image pixels to the host view's point width.
    public static func layerScale(pixelWidth: Int, viewWidth: Double, backingScale: Double) -> Double {
        if pixelWidth > 0, viewWidth.isFinite, viewWidth > 0 {
            let derived = Double(pixelWidth) / viewWidth
            if derived.isFinite, derived > 0 { return derived }
        }
        return backingScale.isFinite && backingScale > 0 ? backingScale : 1
    }

    /// Extracts raw image bytes from a CDP `Page.captureScreenshot` JSON response `{"data": "<base64>"}`.
    public static func decodeImageData(fromJSON json: String?) -> Data? {
        guard let json,
              let raw = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let base64 = object["data"] as? String,
              !base64.isEmpty else {
            return nil
        }
        return Data(base64Encoded: base64)
    }
}
