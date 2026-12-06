import Foundation

/// What a folder's glyph shows, by Settings ▸ Tabs ▸ "More folder icons", Cra's own and off by default (Discussion #915).
/// With the switch on, Change Icon… offers emoji beside Arc's glyphs and the SF Symbols, and Inside Folder or Replace
/// Folder: the icon on the folder's front, as in Arc, or alone in the glyph's place, as Dia draws a group's icon. Off, a
/// folder looks as in Arc: an emoji, which Arc's picker never had, isn't drawn, and an icon sits inside the folder. Both
/// stay saved and show again when the switch is on.
public struct FolderIconLook: Equatable {
    /// The icon on or in place of the folder; nil for the plain folder.
    public var pick: FolderIconPick?
    /// The icon alone in the glyph's place, the folder not drawn.
    public var replacesFolder: Bool

    public init(pick: FolderIconPick?, replacesFolder: Bool) {
        self.pick = pick
        self.replacesFolder = replacesFolder
    }

    public static func drawn(_ folder: SidebarItem, enabled: Bool) -> FolderIconLook {
        let pick = folder.folderIconPick
        guard enabled else {
            if case .emoji? = pick { return FolderIconLook(pick: nil, replacesFolder: false) }
            return FolderIconLook(pick: pick, replacesFolder: false)
        }
        return FolderIconLook(pick: pick, replacesFolder: pick != nil && folder.folderIconReplaces == true)
    }
}
