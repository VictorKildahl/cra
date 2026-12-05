import Foundation

/// Settings ▸ General ▸ Address bar ▸ "Show suggestions under the toolbar’s address" (Cra's own, not in Arc: Zen's and
/// Chrome's address bar, asked on X by @NandiyaLive, Victor 5 Dec 2026). Off by default: Arc opens the centred command
/// bar from the toolbar's address on an ordinary site, and drops the suggestions under the bar only on the developer bar
/// (DeveloperBarPanel). On, ⌘L and a click on the toolbar's address do that on every bar: the address is edited where it
/// is drawn, and the command bar's suggestions drop across the page card under it, in the developer panel's layout with
/// the field row as tall as the bar.
public enum ToolbarAddressPanel {
    /// Whether the command bar editing the open tab's address (`editingURL`: ⌘L, a click on the address) opens over the
    /// focused card's toolbar, on screen (`barShown`), instead of centred.
    public static func opens(editingURL: Bool, barShown: Bool, developer: Bool, enabled: Bool) -> Bool {
        DeveloperBarPanel.opens(editingURL: editingURL, barIsDeveloper: developer || enabled, barShown: barShown)
    }

    /// The panel's height with `rows` suggestions under a bar `barHeight` tall: the developer panel's, its field row the bar's.
    public static func height(rows: Int, barHeight: Double) -> Double {
        DeveloperBarPanel.height(rows: rows) - DeveloperBarPanel.inputHeight + barHeight
    }
}
