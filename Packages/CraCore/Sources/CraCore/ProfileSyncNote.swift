import Foundation

/// The line under the name in Create a new Profile (#1453, reported on Discord). Arc's says profiles are not synced
/// between computers, and with Sync off that holds for Cra too. With Sync on (SettingsSync), sidebar.json takes the
/// profile and the spaces on it to the other Macs, while what the profile keeps in Chromium (logins, history,
/// passwords, extensions) never leaves this Mac, so the line says that instead.
public enum ProfileSyncNote {
    /// The line in three runs, the middle one bold, as Arc sets "not synced".
    public static func runs(syncOn: Bool) -> (lead: String, bold: String, tail: String) {
        syncOn ? (L10n.tr("Profiles "), L10n.tr("sync"), L10n.tr(" to your other Macs, not their logins or history."))
               : (L10n.tr("Profiles are "), L10n.tr("not synced"), L10n.tr(" between computers."))
    }
}
