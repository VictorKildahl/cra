import Foundation

/// Ready-made Chromium testing environments offered by the emulation editor. A preset is only a
/// convenient way to fill the persisted explicit overrides; the raw configuration, not a preset
/// identity, is what survives and applies. The desktop user agents are Chromium desktop testing
/// identities, not claims that Chromium has become Safari, Firefox or another engine.
public enum ProfileEmulationPreset: String, CaseIterable, Equatable, Sendable {
    case windowsDesktop
    case macOSDesktop
    case linuxDesktop
    case androidMobile
    case phoneSizedViewport

    // Chromium's frozen user-agent version is the major version of the engine this contribution
    // was written against (159). Users can edit the filled string before saving.
    private static let chromiumUserAgentVersion = "159.0.0.0"
    private static let webKit = "AppleWebKit/537.36 (KHTML, like Gecko)"

    public var title: String {
        switch self {
        case .windowsDesktop: return "Windows Desktop"
        case .macOSDesktop: return "macOS Desktop"
        case .linuxDesktop: return "Linux Desktop"
        case .androidMobile: return "Android Mobile"
        case .phoneSizedViewport: return "iPhone-sized Viewport"
        }
    }

    public func configuration() throws -> ProfileEmulationConfiguration {
        let version = Self.chromiumUserAgentVersion
        switch self {
        case .windowsDesktop:
            return try ProfileEmulationConfiguration(
                userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) \(Self.webKit) Chrome/\(version) Safari/537.36",
                viewportWidth: 1280, viewportHeight: 800, deviceScaleFactor: 1, mobile: false
            )
        case .macOSDesktop:
            return try ProfileEmulationConfiguration(
                userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) \(Self.webKit) Chrome/\(version) Safari/537.36",
                viewportWidth: 1280, viewportHeight: 800, deviceScaleFactor: 1, mobile: false
            )
        case .linuxDesktop:
            return try ProfileEmulationConfiguration(
                userAgent: "Mozilla/5.0 (X11; Linux x86_64) \(Self.webKit) Chrome/\(version) Safari/537.36",
                viewportWidth: 1280, viewportHeight: 800, deviceScaleFactor: 1, mobile: false
            )
        case .androidMobile:
            return try ProfileEmulationConfiguration(
                userAgent: "Mozilla/5.0 (Linux; Android 14; Pixel 8) \(Self.webKit) Chrome/\(version) Mobile Safari/537.36",
                viewportWidth: 393, viewportHeight: 873, deviceScaleFactor: 2.75, mobile: true,
                touchEnabled: true, maxTouchPoints: 5
            )
        case .phoneSizedViewport:
            // A viewport/touch preset only: Cra must not claim an iPhone's WebKit engine while it
            // is still Chromium. The user can separately enter an iOS user agent if a test needs one.
            return try ProfileEmulationConfiguration(
                viewportWidth: 390, viewportHeight: 844, deviceScaleFactor: 3, mobile: true,
                touchEnabled: true, maxTouchPoints: 5
            )
        }
    }
}
