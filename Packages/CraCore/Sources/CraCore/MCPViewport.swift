import Foundation

/// The size and colour scheme a windowless page lays out with: tab_open windowless=true with width, height and
/// colorScheme, then page_viewport. A windowless page is 1280×800 at the browser's appearance unless its agent asks
/// otherwise, so a layout at a phone's width (390, 280) or in light/dark mode needs the page emulated through DevTools
/// (Emulation.setDeviceMetricsOverride, Emulation.setEmulatedMedia), as Arc's Capture in Portrait Mode lays a page out
/// at an iPhone's width. Settings stay across navigations until page_viewport reset=true or the page closes. Only
/// windowless pages take them: a sidebar tab follows its window and the browser's appearance.
public struct MCPViewport: Equatable, Sendable {
    /// Emulated `prefers-color-scheme` values; `"no-preference"` clears the override back to the browser's appearance.
    public enum ColorScheme: String, CaseIterable, Sendable {
        case light, dark
    }

    /// Valid `colorScheme` values accepted by `tab_open` and `page_viewport`.
    public static let colorSchemes = ["light", "dark", "no-preference"]

    /// Widths and heights an agent may ask for, in CSS pixels: below the narrowest phone a layout is tested at, up to
    /// a 4K display.
    public static let sizeRange = 100...4096
    /// Device pixel ratios an agent may ask for: a plain display (1) to the densest phone (4).
    public static let scaleRange = 1.0...4.0
    /// A windowless page's size until an agent asks for another (CraBrowser's agent page is made at 1280×800).
    public static let standard = MCPViewport(width: 1280, height: 800)
    /// The arguments that name a viewport, on tab_open and page_viewport.
    public static let keys = ["width", "height", "deviceScaleFactor", "mobile"]

    public var width: Int
    public var height: Int
    public var deviceScaleFactor: Double
    /// Lays the page out as a phone does: the page's meta viewport counts, and scrollbars overlay the page.
    public var mobile: Bool

    public init(width: Int, height: Int, deviceScaleFactor: Double = 1, mobile: Bool = false) {
        self.width = width
        self.height = height
        self.deviceScaleFactor = deviceScaleFactor
        self.mobile = mobile
    }

    /// The viewport `arguments` ask for (already checked against the tool's schema), keeping what `current` has for the
    /// ones they leave out, so page_viewport mobile=true keeps the page's width. nil when they name none.
    public static func requested(_ arguments: [String: Any], current: MCPViewport?) -> MCPViewport? {
        guard keys.contains(where: { arguments[$0] != nil }) else { return nil }
        var viewport = current ?? standard
        if let width = arguments["width"] as? NSNumber { viewport.width = width.intValue }
        if let height = arguments["height"] as? NSNumber { viewport.height = height.intValue }
        if let scale = arguments["deviceScaleFactor"] as? NSNumber { viewport.deviceScaleFactor = scale.doubleValue }
        if let mobile = arguments["mobile"] as? Bool { viewport.mobile = mobile }
        return viewport
    }

    /// The colour scheme `arguments` ask for (already checked against the tool's schema): nil keeps `current`,
    /// `"no-preference"` clears back to nil, `"light"` gives `.light`, and `"dark"` gives `.dark`.
    public static func colorScheme(_ arguments: [String: Any], current: ColorScheme?) -> ColorScheme? {
        guard let raw = arguments["colorScheme"] as? String else { return current }
        if raw == "no-preference" { return nil }
        return ColorScheme(rawValue: raw) ?? current
    }

    /// Emulation.setEmulatedMedia's parameters for `scheme` (empty features clears the override).
    public static func emulatedMedia(_ scheme: ColorScheme?) -> [String: Any] {
        scheme.map { ["features": [["name": "prefers-color-scheme", "value": $0.rawValue]]] }
            ?? ["features": [] as [[String: String]]]
    }

    /// Emulation.setDeviceMetricsOverride's parameters. The screen is the viewport's size too, so a page that reads
    /// screen.width (as some phone layouts do) sees the same device.
    public var deviceMetrics: [String: Any] {
        ["width": width, "height": height, "deviceScaleFactor": deviceScaleFactor, "mobile": mobile,
         "screenWidth": width, "screenHeight": height]
    }

    /// What tab_open and page_viewport report.
    public var summary: [String: Any] {
        ["width": width, "height": height, "deviceScaleFactor": deviceScaleFactor, "mobile": mobile]
    }

    /// What page_viewport reports for the active viewport, colour scheme, and layout metrics.
    public static func result(viewport: MCPViewport?, colorScheme: ColorScheme?, layout: [String: Any]) -> [String: Any] {
        var result = (viewport ?? standard).summary
        result["layoutWidth"] = (layout["clientWidth"] as? NSNumber)?.intValue
        result["layoutHeight"] = (layout["clientHeight"] as? NSNumber)?.intValue
        result["emulated"] = viewport != nil || colorScheme != nil
        if let colorScheme { result["colorScheme"] = colorScheme.rawValue }
        return result
    }

    /// Why tab_open's or page_viewport's viewport or colour-scheme arguments are refused, nil when they're fine. The
    /// ranges and enum values themselves are in the tools' schemas.
    public static func problem(name: String, arguments: [String: Any]) -> String? {
        let hasViewport = keys.contains { arguments[$0] != nil }
        let hasColorScheme = arguments["colorScheme"] != nil
        if name == "tab_open" {
            let windowless = arguments["windowless"] as? Bool == true
            if !windowless {
                if hasViewport && hasColorScheme {
                    return "width, height, deviceScaleFactor, mobile and colorScheme need windowless=true: a sidebar tab follows its window and the browser's appearance."
                }
                if hasViewport {
                    return "width, height, deviceScaleFactor and mobile need windowless=true: a sidebar tab is the size of its window."
                }
                if hasColorScheme {
                    return "colorScheme needs windowless=true: a sidebar tab follows the browser's appearance."
                }
            }
            if arguments["clean"] as? Bool == true {
                if !windowless { return "clean=true needs windowless=true." }
                if arguments["space"] != nil { return "clean=true opens in a fresh profile of its own, so space doesn't apply." }
            }
        }
        if name == "page_viewport" {
            let names = hasViewport || hasColorScheme
            if arguments["reset"] as? Bool == true, names {
                return "reset=true goes back to 1280x800 and the browser's color scheme: give it alone, without width, height, deviceScaleFactor, mobile or colorScheme."
            }
            if !names && arguments["reset"] as? Bool != true {
                return "page_viewport needs width, height, deviceScaleFactor, mobile or colorScheme, or reset=true."
            }
        }
        return nil
    }
}
