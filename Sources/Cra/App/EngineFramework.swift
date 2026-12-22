import Foundation

/// The engine's framework in Cra.app/Contents/Frameworks: Chrome's own with Cra's branding ("Cra Framework",
/// docs/chromium-engine.md).
enum EngineFramework {
    static let name = "Cra Framework"

    /// The framework bundle.
    static var bundleURL: URL? {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("\(name).framework"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The framework's binary.
    static var binaryURL: URL? {
        bundleURL?.appendingPathComponent(name)
    }
}
