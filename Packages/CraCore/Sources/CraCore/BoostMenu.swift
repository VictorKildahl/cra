import Foundation

/// The Boost editor's title menu, which of its actions Arc offers (#2320, item 28). A Boost New Boost just made
/// offers only Shuffle until its first edit: closed untouched it goes anyway (`Boost.droppingUntouched`, #1857),
/// so there is nothing to rename, reset or delete. Reset all Edits is there while the Boost differs from a new
/// one, and turns off again once it is reset.
public enum BoostMenu {
    public struct Actions: Equatable, Sendable {
        public var rename: Bool
        public var reset: Bool
        public var delete: Bool

        public init(rename: Bool, reset: Bool, delete: Bool) {
            self.rename = rename
            self.reset = reset
            self.delete = delete
        }
    }

    /// `isNew`: the editor is on the Boost New Boost made, which closing it untouched drops.
    public static func actions(for boost: Boost, isNew: Bool) -> Actions {
        let untouched = boost.isUntouched
        let kept = !(isNew && untouched)
        return Actions(rename: kept, reset: !untouched, delete: kept)
    }
}
