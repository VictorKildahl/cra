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

/// How wide an icon picker is. Arc's is 272 pt, with eight 31 pt columns. It has Emoji | Icon | Image and the trash
/// button over its grid, a folder's has Inside Folder | Replace Folder under it, and where a translation of either needs
/// more room than that, the picker grows to fit it and shows as many more columns as the new width holds.
public enum IconPickerWidth {
    public static let arc: Double = 272
    public static let column: Double = 31
    static let arcColumns = 8

    /// `footer` is the width of the control under the picker and `header` that of the tabs with the trash button, each
    /// with 12 pt on both sides.
    public static func fitting(header: Double = 0, footer: Double = 0) -> Double {
        let needed = max(header, footer) + 24
        return needed <= arc ? arc : max(needed, arc + column)
    }

    /// The width of the tabs over the grid, each as wide as its word (`labels`, in the selected tab's semibold): Arc's
    /// `standard` while they fit in it.
    public static func tabs(labels: [Double], standard: Double) -> Double {
        max(standard, labels.reduce(0) { $0 + $1.rounded(.up) + 17 })
    }

    public static func columns(in width: Double) -> Int {
        arcColumns + max(0, Int((width - arc) / column))
    }
}
