import Foundation

/// A group's header on Open folders on cards is Dia's (Dia 1.58): the folder's or group's icon, the name in semibold and a
/// chevron right after it. Off, it is Arc's: a folder's glyph and medium name, and a Tidy Tabs group's grey name.
extension TabGroupCards {
    /// The sidebar's groups: a folder, a ⌘-click group (a folder Settings ▸ Links ▸ "Group links you ⌘-click" made), a
    /// live folder, and a Tidy Tabs group.
    public enum Group: Equatable, Sendable {
        case folder, linkGroup, liveFolder, tidyTabs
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
        /// The ✕ under the pointer that closes the group's tabs: Arc's on a Tidy Tabs group, Dia's on a ⌘-click group.
        public var close: Bool
        /// Arc's three dots in the glyph of a closed folder that keeps a tab in sight (FolderPeek). Dia's closed group is
        /// a plain row: the tab listed under it is enough.
        public var peekDots: Bool
        /// Dia's box around a closed group under the pointer: the open group's card, one row tall. A closed group with a
        /// color draws it at rest too (`showsBox`).
        public var boxOnHover: Bool

        public init(icon: Bool, semibold: Bool, chevron: Chevron?, countOnHover: Bool, createFolder: Bool, close: Bool,
                    peekDots: Bool, boxOnHover: Bool) {
            self.icon = icon; self.semibold = semibold; self.chevron = chevron
            self.countOnHover = countOnHover; self.createFolder = createFolder; self.close = close
            self.peekDots = peekDots; self.boxOnHover = boxOnHover
        }

        /// Whether the header's row draws Dia's box in the group's color (GroupColor.drawn): a closed group under the
        /// pointer, and at rest a closed group with a color on a card (`onCard`, inside an open group), as Dia 1.59 drew 8
        /// closed groups in a neutral one. On no card a closed group draws none at rest, colored or not: Dia 1.60 shows
        /// only its colored icon and name there, and one with a loaded tab in sight lies on a card with it instead
        /// (`SidebarFolderCards.opens`, GitHub #2055). A closed neutral group draws none at rest. An open group's row
        /// draws none, as its card is the box, and with cards off no row draws one.
        public func showsBox(color: GroupColor, hovered: Bool, onCard: Bool) -> Bool {
            boxOnHover && (hovered || (onCard && color != .neutral))
        }
    }

    /// A group's header. On cards every group's is Dia's: the icon, the name in semibold, a chevron after it and no tab
    /// count. A Tidy Tabs header keeps Arc's Create Folder and ✕ under the pointer: its menu has no other way to make a
    /// folder of it. A closed group is a plain row, with no dots in its icon, and the pointer gives it a box, which a
    /// group with a color draws at rest too (`Header.showsBox`).
    /// A ⌘-click group is a folder whose header has the ✕ too, on cards and off, as Dia's group header has (Discussion
    /// #1104): one click closes the links it gathered, where a folder's menu would take Delete Folder. The ✕ takes the
    /// place of a closed folder's tab count. On cards a group a person made below the line (`belowLine`, in Today) shows
    /// the ✕ too, as every group of Dia's there does; a pinned one shows none, as in Dia, and goes by Delete in its menu.
    public static func header(_ group: Group, expanded: Bool, cards: Bool, belowLine: Bool = false) -> Header {
        if cards {
            let close = group == .tidyTabs || group == .linkGroup || (group == .folder && belowLine)
            return Header(icon: true, semibold: true, chevron: expanded ? .open : .closed, countOnHover: false,
                          createFolder: group == .tidyTabs, close: close, peekDots: false, boxOnHover: !expanded)
        }
        switch group {
        case .folder:
            return Header(icon: true, semibold: false, chevron: nil, countOnHover: true, createFolder: false, close: false,
                          peekDots: true, boxOnHover: false)
        case .linkGroup:
            return Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: true,
                          peekDots: true, boxOnHover: false)
        case .liveFolder:
            return Header(icon: true, semibold: false, chevron: nil, countOnHover: false, createFolder: false, close: false,
                          peekDots: true, boxOnHover: false)
        case .tidyTabs:
            return Header(icon: false, semibold: true, chevron: nil, countOnHover: false, createFolder: true, close: true,
                          peekDots: false, boxOnHover: false)
        }
    }

    /// Arc's − on a closed folder's row under the pointer, "Close This Folder" (#1493, Arc 1.177.0 measured 10 Dec 2026,
    /// Discussion #1337): it shows while the folder keeps tabs in sight under it (FolderPeek, `inSight`), in the place a
    /// tab's own − takes, and a click closes those tabs as each one's − would; they stay in the folder and the folder
    /// stays closed. An open folder, or a closed one with nothing in sight, has none and shows its tab count. A ⌘-click
    /// group and a Tidy Tabs group have their ✕ (`Header.close`), a live folder its refresh button, and Dia's header on
    /// cards neither.
    public static func closesTabsInSight(_ group: Group, expanded: Bool, cards: Bool, inSight: Bool) -> Bool {
        group == .folder && !cards && !expanded && inSight
    }

    /// Whether a closed group's preview (Arc's FolderPreview) ends in Dia's + row, which opens a new tab at the group's
    /// end. A live folder fills itself from its service, so a tab of the person's has no place in it.
    public static func previewAddsTab(_ group: Group, cards: Bool) -> Bool {
        cards && group != .liveFolder
    }
}
