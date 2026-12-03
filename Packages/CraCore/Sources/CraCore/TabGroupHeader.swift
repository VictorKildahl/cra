import Foundation

/// A group's header on Open folders on cards is Dia's (Dia 1.58): the folder's or group's icon, the name in semibold and a
/// chevron right after it. Off, it is Arc's: a folder's glyph and medium name, and a Tidy Tabs group's grey name.
extension TabGroupCards {
    /// The sidebar's groups: a folder (a ⌘-click group is one too), a live folder, and a Tidy Tabs group.
    public enum Group: Equatable, Sendable {
        case folder, liveFolder, tidyTabs
    }

    /// What a group's header row shows and offers.
    public struct Header: Equatable, Sendable {
        public enum Chevron: Equatable, Sendable {
            case open, closed
        }

        /// An icon before the name: a folder's glyph, a live folder's mark, and on cards a Tidy Tabs group's folder
        /// glyph (#1093). Arc's Tidy Tabs name has none.
        public var icon: Bool
        /// The name in semibold at the tabs' text size. Arc's folder name is medium, and Arc's Tidy Tabs name is
        /// semibold at 13 pt in the space header's tone.
        public var semibold: Bool
        /// Dia's chevron right after the name, ⌄ open and › closed. Arc has none.
        public var chevron: Chevron?
        /// Arc's tab count at the end of a closed folder under the pointer.
        public var countOnHover: Bool
        /// Arc's Create Folder button on a Tidy Tabs header under the pointer.
        public var createFolder: Bool
        /// The ✕ under the pointer that closes the group's tabs.
        public var close: Bool

        public init(icon: Bool, semibold: Bool, chevron: Chevron?, countOnHover: Bool, createFolder: Bool, close: Bool) {
            self.icon = icon; self.semibold = semibold; self.chevron = chevron
            self.countOnHover = countOnHover; self.createFolder = createFolder; self.close = close
        }
    }

    /// A group's header. On cards every group's is Dia's: the icon, the name in semibold, a chevron after it and no tab
    /// count. A Tidy Tabs header keeps Arc's Create Folder and ✕ under the pointer: its menu has no other way to make a
    /// folder of it.
    public static func header(_ group: Group, expanded: Bool, cards: Bool) -> Header {
        if cards {
            return Header(icon: true, semibold: true, chevron: expanded ? .open : .closed, countOnHover: false,
                          createFolder: group == .tidyTabs, close: group == .tidyTabs)
        }
        switch group {
        case .folder: return Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false)
        case .liveFolder: return Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: false)
        case .tidyTabs: return Header(icon: false, semibold: true, chevron: nil, countOnHover: false, createFolder: true, close: true)
        }
    }
}
