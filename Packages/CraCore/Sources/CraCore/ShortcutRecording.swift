import Foundation

/// A shortcut being recorded in Settings ▸ Shortcuts, as Arc does it (#2156, giladgd's recording): a click on a row's key
/// chip starts it, and the big keys follow the modifiers held until the key that makes the shortcut.
public struct ShortcutRecording: Equatable, Sendable {
    /// The action the keys are for.
    public let action: String
    /// The modifiers held now, nil while none has been pressed yet: the big keys still show the shortcut as it is. Once one
    /// was pressed and let go there are none, as in Arc.
    public private(set) var held: [String]?

    public init(action: String) { self.action = action }

    /// The modifier keys changed (NSEvent's flags).
    public mutating func hold(_ modifiers: UInt) {
        let caps = KeyChord.modifierCaps(modifiers)
        // Caps Lock and fn alone are no part of a shortcut.
        if held == nil, caps.isEmpty { return }
        held = caps
    }
}

/// Which actions share a shortcut: Arc marks each of them in Settings ▸ Shortcuts' list, and pointing at one's keys says
/// who else has them.
public struct ShortcutConflicts: Equatable, Sendable {
    private struct Owner: Equatable, Sendable { var id: String; var name: String }
    private var owners: [KeyChord: [Owner]] = [:]

    public init(_ actions: [(id: String, name: String, shortcuts: [KeyChord])]) {
        for a in actions { for s in a.shortcuts { owners[s, default: []].append(Owner(id: a.id, name: a.name)) } }
    }

    /// The first of the action's shortcuts another action has too, and that action's name.
    public func conflict(of id: String, shortcuts: [KeyChord]) -> (shortcut: KeyChord, name: String)? {
        for s in shortcuts { if let other = owners[s]?.first(where: { $0.id != id }) { return (s, other.name) } }
        return nil
    }
}
