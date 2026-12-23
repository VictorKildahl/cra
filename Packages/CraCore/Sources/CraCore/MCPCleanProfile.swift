import Foundation

/// tab_open windowless=true clean=true: a page in a Chromium profile made for its connection and empty, with none of
/// the user's cookies, storage, history, saved passwords or extensions, as a test run on a fresh browser starts. A
/// connection's clean pages share its profile, so a sign-in in one is seen by the next, and it goes when the connection
/// ends (#2273). It is an off-the-record profile the engine makes on one empty profile of Cra's own, never on the user's:
/// an off-the-record profile reads the saved passwords, site settings and incognito extensions of the one it is made on.
/// Chromium keeps that empty profile's folder open until it quits, so it goes at the next launch, before Chromium
/// starts (ProfileCleanup), the way a deleted profile's folder does.
public enum MCPCleanProfile {
    /// The start of every clean profile's folder name in the Chromium folder. Profiles the user makes are
    /// "Profile <n>", so a folder with this name is always an agent's.
    public static let prefix = "Agent Clean "

    /// The empty profile's folder, under every connection's clean profile: AgentCleanBaseDir in the engine's bridge.mm.
    public static let baseFolder = prefix + "00000000-0000-0000-0000-000000000000"

    /// The name of the connection `owner`'s clean profile: the engine's key for it, which is no folder on disk.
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
