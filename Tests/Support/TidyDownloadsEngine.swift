import Foundation

// Engine boundaries needed by production download history/destination code; no Chromium runs.
public enum CraDownloadControl: Int { case pause, resume, cancel }
public final class CraEngineRuntime: NSObject {
    @objc public static func setDownloadDestinationHandler(_ handler: @escaping (String?, String, @escaping (String?) -> Void) -> Void) {}
    @objc public static func setSaveAsDownloadDestinationHandler(_ handler: @escaping (String?, String, Bool, @escaping (String?) -> Void) -> Void) {}
    public static func controlDownload(_ id: UInt32, action: CraDownloadControl) -> Bool { false }
}
