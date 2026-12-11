import AppKit

extension SpaceListView {
    /// Whether letting go of `drop` copies the dragged tab instead of moving it: ⌥ held, which leaves the drag copy
    /// and takes move away (Arc's ⌥-drag, SidebarOptionDrop, #1067).
    func copies(_ drop: SidebarListDrop, operations: NSDragOperation) -> Bool {
        SidebarOptionDrop.copies(allowsCopy: operations.contains(.copy), allowsMove: operations.contains(.move),
                                 draggedIsTab: store.item(drop.draggedID)?.isTab == true,
                                 picked: ui.group(for: drop.draggedID, in: store).count, place: place(of: drop))
    }

    /// Where letting go of `drop` puts the dragged row: a slot of a list, a folder, a split it makes or a split's row.
    func place(of drop: SidebarListDrop) -> SidebarOptionDrop.Place? {
        switch drop.target {
        case .insert?: .slot
        case .into(let target)?: store.item(target)?.isFolder == true ? .folder : .splitRow
        case .split?: .split
        case nil: nil
        }
    }

    /// `copying` (see `copies`): a new tab of the dragged tab's page goes where it's let go, and opens; the dragged
    /// tab stays where it was.
    func applyDrop(_ drop: SidebarListDrop, copying: Bool = false) {
        store.withPinningWindow(ui.windowID) {
            let id = drop.draggedID
            if copying {
                switch drop.target {
                case .insert(let parent, let index)?: store.copyTab(id, to: parent, index: index, window: ui.windowID)
                case .into(let folder)?: store.copyTab(id, to: folder, index: 0, window: ui.windowID)
                default: break
                }
                return
            }
            // A picked tab carries the other picks along, into a split as well (SplitDropPicks).
            let group = ui.group(for: id, in: store)
            switch drop.target {
            case .insert(let parent, let index)?:
                store.moveItems(group, to: parent, index: index)
            case .split(let tab, let leading)?:
                // Arc opens the tab a drag picks up, so the new split ends up open on its pane (#180).
                if store.combineIntoSplit(id, picks: group, onto: tab, leading: leading) != nil { store.selectTab(id, window: ui.windowID) }
            case .into(let target)?:
                if store.item(target)?.isFolder == true {
                    store.dropIntoFolder(group, folder: target)
                } else {
                    for t in group { store.moveItem(t, to: target, index: nil) }
                }
            case nil:
                break
            }
        }
        // Tabs that went into a split are no longer picked, as after Open in Split View (PicksAfterDrop).
        if PicksAfterDrop.end(at: place(of: drop)) { ui.clearPicks() }
    }
}
