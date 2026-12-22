import Foundation

/// The line under the name in Create a new Profile (#1453, reported on Discord). Arc's says profiles are not synced
/// between computers, and with Sync off that holds for Cra too. With Sync on (SettingsSync), sidebar.json takes the
/// profile and the spaces on it to the other Macs, while what the profile keeps in Chromium (logins, history,
/// passwords, extensions) never leaves this Mac, so the line says that instead.
public enum ProfileSyncNote {
    /// The line as one translated sentence with `L10nSlots.at(0)` where `bold` sits, as Arc sets "not synced".
    public static func text(syncOn: Bool) -> (sentence: String, bold: String) {
        syncOn ? (L10n.tr("Profiles \(L10nSlots.at(0)) to your other Macs, not their logins or history."), L10n.tr("sync"))
               : (L10n.tr("Profiles are \(L10nSlots.at(0)) between computers."), L10n.tr("not synced"))
    }

    /// Plain text with `*bold*` markers, for logging and scenarios (#1453).
    public static func plain(syncOn: Bool) -> String {
        let note = text(syncOn: syncOn)
        return L10nSlots.parts(note.sentence).map {
            switch $0 {
            case .text(let words): words
            case .slot: "*\(note.bold)*"
            }
        }.joined()
    }
}
