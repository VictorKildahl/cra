import Foundation

public enum CraDownloadControl: Int { case pause, resume, cancel }

public enum CraCEFRuntime {
    public nonisolated(unsafe) static var answer: (String) -> (Int, String, String, String) = { (0, $0, "", "") }
    public static func setDownloadDestinationHandler(_ handler: @escaping (String?, String, @escaping (String?) -> Void) -> Void) {}
    public static func controlDownload(_ id: UInt32, action: CraDownloadControl) -> Bool { false }
    public static func fetchPluginURL(_ url: String, headers: [String: String]?, profilePath: String?,
                                      completion: @escaping (Int, String, String, String) -> Void) {
        let (status, finalURL, mime, body) = answer(url)
        DispatchQueue.main.async { completion(status, finalURL, mime, body) }
    }
}

public final class CraBrowser {
    public var isCreated = true
    public var hasCommittedLoad = true
    public var isLoading = false

    public init(agentURL: String, profilePath: String?) {}
    public func setAudioMuted(_ muted: Bool) {}
    public func close() {}
    public func sendDevToolsMethod(_ method: String, params: String, completion: @escaping (String?, Error?) -> Void) {
        let payload = #"{"result":{"value":"{\"blocked\":false,\"links\":[\"https://example.test/one\",\"https://example.test/two\"]}"}}"#
        completion(payload, nil)
    }
}
