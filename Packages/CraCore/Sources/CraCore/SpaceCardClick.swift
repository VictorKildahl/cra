import Foundation

/// What a click on a Library ▸ Spaces card's icon or name does. Arc 1.176 (Toni, 30 Nov 2026): the pointer on the
/// icon brings a dashed square and the tip "Edit Space icon", and a click there opens Change Space Icon…; one click on
/// the name selects it for a rename in place. Elsewhere the click is the card's own (its lists and buttons).
public enum SpaceCardClick: Equatable, Sendable {
    case editIcon
    case rename

    public static func action(inIconBox: Bool, onName: Bool) -> SpaceCardClick? {
        inIconBox ? .editIcon : onName ? .rename : nil
    }
}
