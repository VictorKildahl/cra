/// The big key caps shown over an action in Settings ▸ Shortcuts: `["⌘", "☺"]` with no action chosen,
/// two dimmed blank caps for an action with no shortcut, or every key of its primary chord — including
/// all five of a hyper-key shortcut (`⌃⌥⇧⌘C`, #2348).
public struct ShortcutDetailCaps: Equatable, Sendable {
    public let glyphs: [String]
    public let dimmed: Bool

    /// `held`: the modifiers held while a shortcut is recorded (ShortcutRecording), which the keys then show; none, no key.
    public init(selected: Bool, chord: KeyChord?, held: [String]? = nil) {
        if let held {
            glyphs = held
            dimmed = false
        } else if !selected {
            glyphs = ["⌘", "☺"]
            dimmed = false
        } else if let chord {
            glyphs = chord.caps
            dimmed = false
        } else {
            glyphs = ["", ""]
            dimmed = true
        }
    }
}
