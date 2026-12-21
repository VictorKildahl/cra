import Foundation

/// Arc 1.176.0's Rename Space… dialog, from the space menu on the sidebar's empty part (a 2x capture, 30 Nov
/// 2026): `Rename “<name>”` with no icon and no message, a field holding the name, all of it selected, then
/// Cancel with its ESC key and a blue Rename with its ↩ key. The header's own menu renames in place, as Arc
/// 1.171's did (docs/arc-reverse-engineering.md, "Space header ••• and the space menu").
public enum SpaceRenameDialog {
    public static func title(_ name: String) -> String { L10n.tr("Rename “\(name)”") }

    public static let actions = [DialogAction(L10n.tr("Rename")), .cancel]

    /// What Rename writes: the name trimmed and cut to a space's length, or nil when that leaves it empty or as
    /// it was, so nothing is saved.
    public static func newName(_ input: String, current: String) -> String? {
        let name = Space.limitedTitle(input.trimmingCharacters(in: .whitespacesAndNewlines))
        return name.isEmpty || name == current ? nil : name
    }
}
