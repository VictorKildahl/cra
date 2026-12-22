import Foundation

// Engine boundaries needed by production download history/destination code; no Chromium runs.
public enum CraDownloadControl: Int { case pause, resume, cancel }
public final class CraEngineRuntime: NSObject {
    /// The handlers the app installed, so a test can ask them as Chromium would.
    nonisolated(unsafe) public static var destinationHandler: ((String?, String, @escaping (String?) -> Void) -> Void)?
    nonisolated(unsafe) public static var saveAsDestinationHandler: ((String?, String, Bool, @escaping (String?) -> Void) -> Void)?
    @objc public static func setDownloadDestinationHandler(_ handler: @escaping (String?, String, @escaping (String?) -> Void) -> Void) {
        destinationHandler = handler
    }
    @objc public static func setSaveAsDownloadDestinationHandler(_ handler: @escaping (String?, String, Bool, @escaping (String?) -> Void) -> Void) {
        saveAsDestinationHandler = handler
    }
    public static func controlDownload(_ id: UInt32, action: CraDownloadControl) -> Bool { false }
}
