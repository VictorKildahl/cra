import Foundation

/// The Dock's `persistent-apps` list (com.apple.dock), as Cra reads it to tell whether the Dock keeps Cra (Settings ▸
/// System ▸ About's Dock row). Cra only reads the list: adding itself meant rewriting the Dock's preferences and
/// restarting the Dock, which on macOS 26 could leave a Mac with no Dock, wallpaper or ⌘Tab (#1962). The Dock's own
/// Options ▸ Keep in Dock is how Cra stays in it, as with every app.
public enum DockTiles {
    /// What Settings says while the Dock doesn't keep Cra.
    public static let keepInDockHint = "To keep Cra in the Dock, Control-click its icon there and choose Options ▸ Keep in Dock."

    public static func bundleID(of tile: [String: Any]) -> String? {
        (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    public static func contains(bundleID id: String, in apps: [[String: Any]]) -> Bool {
        !id.isEmpty && apps.contains { bundleID(of: $0) == id }
    }
}
