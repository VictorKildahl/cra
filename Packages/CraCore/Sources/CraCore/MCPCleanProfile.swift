import Foundation

/// tab_open windowless=true clean=true: a page in a Chromium profile made for its connection and empty, with none of
/// the user's cookies, storage, history, saved passwords or extensions, as a test run on a fresh browser starts. A
/// connection's clean pages share its profile, so a sign-in in one is seen by the next, and nothing uses it once the
/// connection ends. Chromium keeps a loaded profile's files open until it quits, so the folders go at the next launch,
/// before Chromium starts (ProfileCleanup), the way a deleted profile's folder does.
public enum MCPCleanProfile {
    /// The start of every clean profile's folder name in the Chromium folder. Profiles the user makes are
    /// "Profile <n>", so a folder with this name is always an agent's.
    public static let prefix = "Agent Clean "

    /// The folder of the connection `owner`'s clean profile.
    public static func folderName(connection owner: UUID) -> String { prefix + owner.uuidString }

    /// Whether `name` (a folder in the Chromium folder) is a clean profile's.
    public static func isFolder(_ name: String) -> Bool {
        name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
    }

    /// The folders of `names` (the Chromium folder's contents) to remove at launch: every clean profile's.
    public static func leftovers(in names: [String]) -> [String] {
        names.filter(isFolder).sorted()
    }
}
