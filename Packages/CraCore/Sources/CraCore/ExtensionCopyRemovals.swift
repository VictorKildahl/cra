import Foundation

/// Remove in chrome://extensions for an extension Cra loads from a folder in Extensions/ (an import
/// from Arc, Dia or Chrome, or Add Unpacked Extension…). Chromium loads those with --load-extension
/// (location 8, COMMAND_LINE). Uninstalling clears the profile's settings entry but leaves the
/// folder on disk. A reload, a switch or a Web Store install over the copy keeps a populated entry.
public struct ExtensionCopyRemovals: Sendable {
    /// Location 8 in Chromium's extensions.settings: --load-extension.
    public static let commandLineLocation = 8

    /// The ID Chromium gave each copy it loaded this session, by "<profile>/<folder>".
    private var loaded: [String: String] = [:]

    public init() {}

    /// Reads one profile's live extensions.settings for the copy Extensions/<folder> at `copyPath`,
    /// whose ID by Cra's reckoning is `extensionID`. True once, when the profile had loaded the
    /// copy this session and its entry is now missing or empty.
    public mutating func wasRemoved(folder: String, copyPath: String, extensionID: String, profile: String,
                                    settings: [String: Any]) -> Bool {
        let key = "\(profile)/\(folder)"
        if let id = Self.loadedID(copyPath: copyPath, extensionID: extensionID, settings: settings) {
            loaded[key] = id
            return false
        }
        guard let id = loaded[key],
              settings[id] == nil || (settings[id] as? [String: Any])?.isEmpty == true else { return false }
        loaded[key] = nil
        return true
    }

    /// The ID of the profile's --load-extension install of the copy: its own ID, or the entry
    /// whose path is the copy's (Chromium names a keyless copy after its real path).
    static func loadedID(copyPath: String, extensionID: String, settings: [String: Any]) -> String? {
        func isCommandLine(_ value: Any?) -> Bool { ((value as? [String: Any])?["location"] as? Int) == commandLineLocation }
        if isCommandLine(settings[extensionID]) { return extensionID }
        let copy = normalized(copyPath)
        return settings.first { _, value in
            guard isCommandLine(value), let path = (value as? [String: Any])?["path"] as? String, path.hasPrefix("/") else { return false }
            return normalized(path) == copy
        }?.key
    }

    private static func normalized(_ path: String) -> String {
        var p = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}
