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

    /// Whether a download opens the save panel: every one while the profile asks, and a download the page's menu
    /// asks a place for (Save Image As…, Save Link As…, an extension's saveAs: true; Chromium's prompt disposition)
    /// always, as in Chrome and Arc (#2321).
    public func asksWhereToSave(saveAs: Bool) -> Bool { askWhereToSave || saveAs }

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

    /// A name with folders, as an extension's chrome.downloads.download gives "a file path relative to the Downloads
    /// directory" (#1982): the folders, each cleaned as a file's name is, and the file's name. Empty, "." and ".." parts
    /// are dropped, so the path never leaves the folder it is saved in.
    public static func relativeParts(_ suggested: String) -> (folders: [String], name: String) {
        var parts = suggested.split(separator: "/", omittingEmptySubsequences: true).map(String.init).filter { $0 != "." && $0 != ".." }
        if suggested.hasSuffix("/") || parts.isEmpty { parts.append("") }
        let name = parts.removeLast()
        return (parts.map(sanitized), name)
    }

    /// Where a name with folders is saved in `folder`: below it in those folders, the file's name unique in the last
    /// (`unique`). The folders may not exist yet: the caller makes them.
    public static func unique(relative suggested: String, in folder: URL, exists: (String) -> Bool) -> URL {
        let (folders, name) = relativeParts(suggested)
        let dir = folders.reduce(folder) { $0.appendingPathComponent($1, isDirectory: true) }
        return unique(name, in: dir, exists: exists)
    }
}
