import Foundation

/// Arc's per-profile "Download location" (Settings ▸ Profiles, `DownloadLocationView`): a folder,
/// or ask where to save each file (`arc.promptForDownload`). GitHub #190.
public struct DownloadLocation: Codable, Equatable, Sendable {
    /// The folder downloads go to; nil is the user's Downloads folder.
    public var folder: String?
    /// Show a save panel for each download, starting in `folder`.
    public var askWhereToSave: Bool
    /// Where the save panel last saved a download (#1091): the next panel opens there, as
    /// Chrome's and Arc's do, so downloads for one project land together. Absent in the file
    /// until a panel saves something.
    public var lastSaveFolder: String?

    public init(folder: String? = nil, askWhereToSave: Bool = false) {
        self.folder = folder
        self.askWhereToSave = askWhereToSave
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder).flatMap { $0.hasPrefix("/") ? $0 : nil }
        askWhereToSave = try c.decodeIfPresent(Bool.self, forKey: .askWhereToSave) ?? false
        lastSaveFolder = try c.decodeIfPresent(String.self, forKey: .lastSaveFolder).flatMap { $0.hasPrefix("/") ? $0 : nil }
    }

    /// The key AppSettings.downloadLocations files a profile under (nil is Default).
    public static func key(profileID: UUID?) -> String { profileID?.uuidString ?? "Default" }

    /// The folder to use: the chosen one, or `downloads` when none is chosen or it's gone.
    public func folderURL(downloads: URL, exists: (String) -> Bool) -> URL {
        guard let folder, exists(folder) else { return downloads }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }

    /// The folder the save panel opens in: the last one it saved to while that still exists,
    /// otherwise `folderURL`.
    public func savePanelFolder(downloads: URL, exists: (String) -> Bool) -> URL {
        if let lastSaveFolder, exists(lastSaveFolder) { return URL(fileURLWithPath: lastSaveFolder, isDirectory: true) }
        return folderURL(downloads: downloads, exists: exists)
    }
}

/// The Downloads folder a profile without a folder of its own saves to: the user's, or the one a test run names in
/// CRA_TEST_DOWNLOADS_DIR (scripts/scenario.sh sets it to its data folder's home/Downloads), so a test copy's downloads
/// never land in the real ~/Downloads of whoever runs the tests.
public enum DownloadsFolder {
    public static let environmentKey = "CRA_TEST_DOWNLOADS_DIR"

    public static func url(environment: [String: String], system: URL) -> URL {
        guard let path = environment[environmentKey], path.hasPrefix("/") else { return system }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// This process's: the user's Downloads folder unless the environment names a test run's.
    public static var current: URL {
        url(environment: ProcessInfo.processInfo.environment,
            system: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
    }
}

/// The file a download is saved as: only a name inside `folder` (no path, no "." or "..",
/// not hidden), " (n)" before the extension while the name is taken.
public enum DownloadFileName {
    public static func sanitized(_ suggested: String) -> String {
        var name = suggested.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        return name.trimmingCharacters(in: .whitespaces).isEmpty ? "download" : name
    }

    public static func unique(_ suggested: String, in folder: URL, exists: (String) -> Bool) -> URL {
        let name = sanitized(suggested)
        var dest = folder.appendingPathComponent(name)
        let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
        var n = 1
        while exists(dest.path) {
            dest = folder.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return dest
    }
}
