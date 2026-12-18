/// What the Command Bar does with a change to its field (GitHub #1803). An input method (Japanese, Chinese, Korean…)
/// composes text before it is confirmed: marked, underlined, still changing with each key. Arc lists for that text as
/// it goes ("花束さわ" with "さわ" still marked lists for all of it); Cra listed only once Return confirmed it, because
/// AppKit tells a text field nothing while text is marked.
public enum CommandBarComposing {
    public struct Change: Equatable, Sendable {
        /// List for the field's whole text, the marked part included.
        public var lists: Bool
        /// Complete the address inline (its selected suffix would replace the marked text and end the composition).
        public var completes: Bool
        /// Count it as a typing step for ⌘Z, and as what is typed for the next change (deleting, completion, a keyword's
        /// space). While composing these wait for the confirmed text, so ⌘Z takes back the word, not each syllable.
        public var settles: Bool
    }

    /// A change to the field, with text still marked (`composing`) or not; `deleting` when it took text away.
    public static func change(composing: Bool, deleting: Bool) -> Change {
        composing ? Change(lists: true, completes: false, settles: false)
                  : Change(lists: true, completes: !deleting, settles: true)
    }
}
