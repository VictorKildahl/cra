import Foundation

/// The rows of the import window's preview of a space: every tab and folder in order, a folder's own under it while it
/// is open. The preview used to stop at 9 pinned items and 4 Today tabs with nothing to say there were more, and its
/// folders didn't open (@MadLadLol on X, 21 Dec 2026: "the preview for each space skips some tabs and isnt
/// scrollable/interactable").
public struct ImportPreviewRow<Item>: Identifiable {
    /// The list the row is in, then its place in it and in each folder down to it: stable while folders open and close.
    public let id: [Int]
    public let item: Item
    /// How many folders it is inside.
    public var depth: Int { id.count - 2 }
    public let isOpen: Bool
}

public enum ImportPreviewRows {
    /// `list` tells one list's rows from another's (pinned, Today). `children` is nil for an item that doesn't open.
    public static func rows<Item>(_ items: [Item], list: Int, open: Set<[Int]>, children: (Item) -> [Item]?) -> [ImportPreviewRow<Item>] {
        var out: [ImportPreviewRow<Item>] = []
        func add(_ items: [Item], under path: [Int]) {
            for (i, item) in items.enumerated() {
                let id = path + [i]
                let inside = children(item)
                let isOpen = inside != nil && open.contains(id)
                out.append(ImportPreviewRow(id: id, item: item, isOpen: isOpen))
                if isOpen, let inside { add(inside, under: id) }
            }
        }
        add(items, under: [list])
        return out
    }
}
