import AppKit

/// A sidebar tab, or a page's link, dragged over a window's panes makes a split where it is let
/// go (SplitDropProposal decides where): Arc's drag-to-split for tabs, and Cra's for links
/// (GitHub #419, Arc takes no link there). While the drag offers a split the window shows the
/// drop region and the drag image is Arc's dark card with the tab's icon and title.
@MainActor
final class PageSplitDrop: PageDropTarget {
    weak var owner: MainWindowController?

    enum Payload: Equatable {
        case tab(UUID)
        case link(SidebarLinkDrop.Tab)

        var isLink: Bool { if case .link = self { true } else { false } }
    }

    private var current: SplitDropProposal.Target?
    /// The drag is a link over a window with no page, which opens it in a new tab there (#1296).
    private var opensNewTab = false
    /// The dragged tab the press switched to, while the window shows the tab from before the
    /// press in its place (Arc does: the split is made with the page you were on).
    private var swapped: (dragged: UUID, shown: UUID)?
    private var exitPending = 0
    /// The drag image before Cra's card replaced it, given back when the drag leaves.
    private var savedImages: [Int: [NSDraggingImageComponent]] = [:]
    private var savedFrames: [Int: NSRect] = [:]
    /// The drag whose images those are (NSDraggingInfo.draggingSequenceNumber).
    private var cardDrag: Int?

    init(owner: MainWindowController) { self.owner = owner }

    static func payload(on pb: NSPasteboard) -> Payload? {
        if let data = pb.data(forType: .craSidebarItem), let item = try? JSONDecoder().decode(SidebarDragItem.self, from: data) {
            return .tab(item.id)
        }
        return SpaceListView.link(on: pb).map(Payload.link)
    }

    // MARK: PageDropTarget

    func pageDragUpdated(_ info: NSDraggingInfo) -> NSDragOperation? {
        exitPending += 1
        guard let owner, let shell = owner.shell, let payload = Self.payload(on: info.draggingPasteboard) else { return clear(info) }
        let store = owner.store
        let point = shell.contentContainer.convert(info.draggingLocation, from: nil)
        let layout = shell.dropLayout
        if SplitDropProposal.opensLinkInNewTab(at: point, ids: layout.ids, area: layout.area, link: payload.isLink) {
            opensNewTab = true
            return .copy
        }
        opensNewTab = false
        // The press switched to the dragged tab: where the drag offers a split, Arc shows the
        // tab from before the press again and splits with it.
        var swapTo: (dragged: UUID, shown: UUID)?
        if case .tab(let id) = payload {
            guard store.item(id)?.isTab == true else { return clear(info) }
            if swapped == nil, shell.dropLayout.ids.contains(id) {
                guard let before = owner.sidebarUI.tabBeforePress, before != id, store.item(before)?.isTab == true,
                      !store.paneTabIDs(for: before).contains(id), shell.dropLayout.ids == [id] else { return clear(info) }
                swapTo = (id, before)
            }
        }
        guard let proposal = SplitDropProposal.propose(at: point, ids: layout.ids, frames: shell.dropBaseFrames, orientation: layout.orientation,
                                                       area: layout.area, region: layout.frames[ShellView.dropRegionID], current: current,
                                                       sidebarSide: owner.sidebarDocked, sidebarOn: shell.sidebarSide, link: payload.isLink,
                                                       paneLimit: store.splitPaneLimit, stacking: Self.stacking(store: store, shell: shell),
                                                       lines: shell.shownStackLines) else { return clear(info) }
        if let swapTo {
            swapped = swapTo
            store.selectTab(swapTo.shown, window: owner.windowID)
            owner.refresh()
            // The panes changed under the drag; the next update proposes against them, unless
            // they are one page as before.
            guard owner.shell.dropLayout.ids.count == 1 else { showCard(info, for: payload); return .move }
        }
        show(proposal)
        showCard(info, for: payload)
        if case .tab = payload { return .move }
        return .copy
    }

    /// The drag left: the page under it may take it at once, and the shell's own view may take
    /// it in the same pass, so the region waits a turn of the run loop before it goes.
    func pageDragExited() {
        if current != nil { CraLog.note("splitDrop: exited") }
        exitPending += 1
        let mark = exitPending
        DispatchQueue.main.async { [weak self] in
            guard let self, self.exitPending == mark else { return }
            _ = self.clear(nil)
        }
    }

    func pageDragPerform(_ info: NSDraggingInfo) -> Bool {
        CraLog.note("splitDrop: perform \(current.map(Self.describe) ?? "nothing")")
        defer { savedImages = [:]; savedFrames = [:]; cardDrag = nil; opensNewTab = false }
        if opensNewTab, let owner, case .link(let link)? = Self.payload(on: info.draggingPasteboard) {
            Self.openInNewTab(link, store: owner.store, window: owner.windowID)
            owner.refresh()
            // From another app, the window comes forward with its new tab, as Arc's does (#1332).
            if !NSApp.isActive, LinkDropActivation.bringsCraForward(.emptyWindow, craIsActive: false) {
                CraLog.note("splitDrop: a link from another app on a window with no page brings Cra forward")
                owner.showWindow(nil)
                if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            }
            return true
        }
        guard let owner, let target = current, let payload = Self.payload(on: info.draggingPasteboard) else { return false }
        let layout = owner.shell.dropLayout
        let orientation = owner.shell.splitOrientation
        swapped = nil
        current = nil
        owner.shell.setDropPreview(nil, animated: false)
        owner.shell.dropReplaceID = nil
        // A tab of another space, on another profile, loads its page anew here: asked first, as a move to a space is.
        let space = owner.store.focusedSpaceID(window: owner.windowID)
        if case .tab(let id) = payload, owner.store.profileMove([id], toSpace: space) != nil {
            ProfileMoveDialog.ask([id], toSpace: space, in: owner.store, over: owner.window) { [weak owner] in
                guard let owner else { return }
                _ = Self.drop(payload, at: target, panes: layout.ids, splitOrientation: orientation, store: owner.store, window: owner.windowID)
                owner.refresh()
            }
            return true
        }
        guard Self.drop(payload, at: target, panes: layout.ids, splitOrientation: orientation, store: owner.store, window: owner.windowID) != nil else { return false }
        owner.refresh()
        return true
    }

    // MARK: Dropping

    /// Links ▸ "Stack panes in a split" is on and the panes aren't a grid: a pane's top and bottom stack.
    static func stacking(store: SidebarStore, shell: ShellView) -> Bool {
        store.settings.splitStacks && !shell.showsGrid
    }

    /// Puts the tab or link in the window's split at `target` (a new split with the page shown
    /// when there is one page) and opens it; a replaced pane goes back to the sidebar, right after
    /// the split. Returns the new pane, nil when nothing changed.
    @discardableResult
    static func drop(_ payload: Payload, at target: SplitDropProposal.Target, panes: [UUID], splitOrientation: SplitOrientation,
                     store: SidebarStore, window: UUID?) -> UUID? {
        guard let anchor = panes.first else { return nil }
        let insert: SplitDropProposal.Insert
        var replaced: UUID?
        var stackWith: SplitDropProposal.Stack?
        // The split's stacks (Links ▸ "Stack panes in a split"), and the sizes a first stack starts from. They are kept
        // in step with the panes with the setting off too, so turning it on again shows each pane where it was.
        let before = store.splitContaining(anchor)?.split
        let shownStacks = before?.stacks.map { $0.pruned(to: panes) }.flatMap { $0.isStacked ? $0 : nil }
        switch target {
        case .insert(let i):
            guard panes.count < store.splitPaneLimit else { return nil }
            insert = i
        case .replace(let index):
            guard panes.indices.contains(index), panes.count > 1 else { return nil }
            insert = .init(index: index, orientation: splitOrientation)
            replaced = panes[index]
        case .stack(let s):
            guard panes.count < store.splitPaneLimit, panes.count > 1, panes.indices.contains(s.index) else { return nil }
            insert = .init(index: s.index + (s.after ? 1 : 0), orientation: splitOrientation)
            stackWith = s
        }
        let index = min(max(0, insert.index), panes.count)
        let pane: UUID
        switch payload {
        case .tab(let id):
            guard !panes.contains(id), store.item(id)?.isTab == true else { return nil }
            if let split = store.splitContaining(anchor) {
                // A full split takes the tab only in a pane's place (#419): it refused, and the pane the
                // tab had once opened (paneID's activeTabBeforeCreationID) was taken for the new one and
                // replaced, so the split lost a pane. Only a pane that wasn't there before is the drop's.
                let before = Set(split.children)
                store.addToSplit(split.id, tabID: id, at: index, replacing: replaced)
                guard let s = store.splitContaining(anchor), let p = store.paneID(for: id, in: s), !before.contains(p) else { return nil }
                pane = p
            } else {
                var order = panes
                order.insert(id, at: index)
                guard let s = store.createSplit(with: order, at: anchor), let p = store.paneID(for: id, in: s) else { return nil }
                pane = p
            }
        case .link(let link):
            let ref = index < panes.count ? panes[index] : panes[panes.count - 1]
            guard let tab = store.addEmptyPane(nextTo: ref, placement: index >= panes.count ? .afterAnchor : .beforeAnchor, url: link.url, title: link.title, window: window) else { return nil }
            pane = tab.id
        }
        guard let split = store.splitContaining(pane) else { return nil }
        let others = (store.item(split.id)?.children ?? []).filter { $0 != pane }
        var factors = SplitPaneLayout.normalizedFactors(ids: others, stored: split.split?.widthFactors ?? [:])
        if let replaced {
            store.separateFromSplit(replaced)
            // The page takes the replaced pane's share.
            factors[pane] = factors.removeValue(forKey: replaced)
            store.setSplitWidthFactors(split.id, factors.mapValues(Double.init))
        } else {
            if split.split?.orientation != insert.orientation { store.flipSplitOrientation(split.id) }
            // The others keep their proportions and make room, as the region showed.
            let shares = SplitDropProposal.panes(others.map { SplitPaneLayout.Pane(id: $0, factor: factors[$0] ?? 0) }, inserting: pane, at: insert)
            store.setSplitWidthFactors(split.id, Dictionary(uniqueKeysWithValues: shares.map { ($0.id, Double($0.factor)) }))
        }
        if let s = stackWith {
            // In the pane's stack, which shares its place with it; a split without stacks gets one line per pane first.
            let base = shownStacks ?? SplitStacks.lines(of: panes, widthFactors: before?.widthFactors ?? [:])
            store.setSplitStacks(split.id, base.stacking(pane, with: panes[s.index], after: s.after))
        } else if let shownStacks {
            // A stacked split keeps its stacks: a replaced pane's place, or a line of its own beside the others.
            store.setSplitStacks(split.id, replaced.map { shownStacks.replacing($0, with: pane) }
                ?? shownStacks.insertingLine(pane, at: shownStacks.line(startingAt: insert.index)))
        }
        store.selectTab(pane, window: window)
        return pane
    }

    /// A link let go on a window with no page: a new tab in that window's space, open (Arc, #1296).
    @discardableResult
    static func openInNewTab(_ link: SidebarLinkDrop.Tab, store: SidebarStore, window: UUID?) -> SidebarItem {
        CraLog.note("splitDrop: new tab for a link on a window with no page")
        return store.createTab(url: link.url, title: link.title, select: true, window: window, fresh: true)
    }

    /// The region for a new pane, or the ring on the pane a drop would replace.
    private func show(_ target: SplitDropProposal.Target) {
        guard target != current, let shell = owner?.shell else { return }
        current = target
        shell.dropRegion.label = Self.label(target, store: owner?.store, shell: shell)
        shell.setDropPreview(target)
        if case .replace(let index) = target {
            let ids = shell.dropLayout.ids
            shell.dropReplaceID = ids.indices.contains(index) ? ids[index] : nil
        } else {
            shell.dropReplaceID = nil
        }
    }

    /// What the region says: where the page goes, with Links ▸ "Stack panes in a split" on; nothing, as in Arc, off.
    static func label(_ target: SplitDropProposal.Target, store: SidebarStore?, shell: ShellView) -> String? {
        guard store?.settings.splitStacks == true else { return nil }
        return SplitDropProposal.label(for: target, panes: shell.dropLayout.ids.count, orientation: shell.splitOrientation)
    }

    static func describe(_ t: SplitDropProposal.Target) -> String {
        switch t {
        case .insert(let i): "\(i.orientation.rawValue) \(i.index)"
        case .replace(let i): "replace \(i)"
        case .stack(let s): "stack \(s.after ? "after" : "before") \(s.index)"
        }
    }

    // MARK: Testing

    /// `cra://debug?dropSplit`: the tab whose address holds `text` (or, with `link`, a page's link
    /// to `text`) let go at a point of the panes, `x` and `y` as fractions from their top left.
    /// It goes through the live proposal, the drop region's layout and the drop itself, and logs
    /// each: the proposal, the region's share and side, then the split the window shows.
    func test(_ text: String, link: Bool, name: String?, x: Double, y: Double, hover: Bool = false) {
        guard let owner, let shell = owner.shell else { return }
        let store = owner.store
        let payload: Payload
        if link {
            let pb = NSPasteboard(name: .init("dk.kildahl.cra.test-drop-split"))
            defer { pb.releaseGlobally() }
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .URL)
            if let name { item.setString(name, forType: .urlName) }
            pb.writeObjects([item])
            guard let p = Self.payload(on: pb) else { CraLog.note("dropSplit: refused \(text)"); return }
            payload = p
        } else {
            let space = owner.focusedSpaceID
            guard let tab = store.allTabs().first(where: { $0.tab?.url.contains(text) == true && store.spaceID(ofItem: $0.id) == space }) else {
                CraLog.note("dropSplit: no tab with \(text)"); return
            }
            payload = .tab(tab.id)
        }
        let layout = shell.dropLayout
        let point = CGPoint(x: layout.area.minX + layout.area.width * x, y: layout.area.maxY - layout.area.height * y)
        if SplitDropProposal.opensLinkInNewTab(at: point, ids: layout.ids, area: layout.area, link: payload.isLink), case .link(let l) = payload {
            let tab = Self.openInNewTab(l, store: store, window: owner.windowID)
            owner.refresh()
            let shown = store.selectedTab(window: owner.windowID)?.tab?.url.split(separator: "?").last.map(String.init) ?? "none"
            let space = owner.focusedSpaceID
            let today = store.spaces[space].flatMap { store.item($0.todayContainerID)?.children.count } ?? 0
            CraLog.note("dropSplit: new tab \(tab.tab?.url.split(separator: "?").last.map(String.init) ?? "-") open=\(shown) today=\(today)")
            return
        }
        let onScreen: Bool = { if case .tab(let id) = payload { return layout.ids.contains(id) } else { return false } }()
        let proposal = onScreen ? nil : SplitDropProposal.propose(at: point, ids: layout.ids, frames: shell.dropBaseFrames, orientation: layout.orientation,
                                                                    area: layout.area, region: nil, current: nil, sidebarSide: owner.sidebarDocked, sidebarOn: shell.sidebarSide, link: payload.isLink,
                                                                    paneLimit: store.splitPaneLimit, stacking: Self.stacking(store: store, shell: shell),
                                                                    lines: shell.shownStackLines)
        guard let proposal else { CraLog.note("dropSplit: none"); return }
        if let label = Self.label(proposal, store: store, shell: shell) { CraLog.note("dropSplit: label \(label)") }
        if hover {
            // As a drag over the page shows it, through the live path: the room slides open, and slides shut as the
            // drag leaves. Halfway (0.1 s) the room is part open, as in Arc's recording (#1828).
            show(proposal)
            CraLog.note(String(format: "dropSplit: hover open slid=%.2f", shell.lastDropSlotMotion))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                let model = shell.dropRegion.frame.width, shown = shell.dropRegion.layer?.presentation()?.bounds.width ?? model
                CraLog.note(String(format: "dropSplit: hover halfway %.2f", model > 0 ? shown / model : 1))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.clear(nil)
                CraLog.note(String(format: "dropSplit: hover closed slid=%.2f", shell.lastDropSlotMotion))
            }
            return
        }
        shell.dropRegion.label = Self.label(proposal, store: store, shell: shell)
        switch proposal {
        case .insert(let insert):
            shell.setDropPreview(proposal, animated: false)
            shell.layoutSubtreeIfNeeded()
            if let r = shell.dropLayout.frames[ShellView.dropRegionID] {
                let area = layout.area
                let share = insert.orientation == .horizontal ? r.width / area.width : r.height / area.height
                let side = insert.orientation == .horizontal ? (r.minX <= area.minX ? "left" : r.maxX >= area.maxX ? "right" : "middle")
                                                             : (r.maxY >= area.maxY ? "top" : r.minY <= area.minY ? "bottom" : "middle")
                CraLog.note("dropSplit: proposed \(insert.orientation.rawValue) \(insert.index), region \(side) \(String(format: "%.2f", share))")
                CraLog.note("dropSplit: region label \(shell.dropRegion.labelReadout)")
            }
            shell.setDropPreview(nil, animated: false)
        case .replace(let index):
            let url = store.item(layout.ids[index])?.tab?.url.split(separator: "?").last.map(String.init) ?? "-"
            CraLog.note("dropSplit: proposed replace \(index) (\(url))")
        case .stack(let s):
            // The region shares the pane's place: "below 0.50" is the lower half of it.
            shell.setDropPreview(proposal, animated: false)
            shell.layoutSubtreeIfNeeded()
            let url = store.item(layout.ids[s.index])?.tab?.url.split(separator: "?").last.map(String.init) ?? "-"
            if let r = shell.dropLayout.frames[ShellView.dropRegionID], let f = shell.dropBaseFrames[layout.ids[s.index]] {
                let vertical = shell.splitOrientation == .horizontal
                let side = vertical ? (s.after ? "below" : "above") : (s.after ? "right of" : "left of")
                let share = vertical ? (r.height + shell.splitGap) / f.height : (r.width + shell.splitGap) / f.width
                CraLog.note("dropSplit: proposed stack \(side) \(s.index) (\(url)), region \(String(format: "%.2f", share))")
                CraLog.note("dropSplit: region label \(shell.dropRegion.labelReadout)")
            }
            shell.setDropPreview(nil, animated: false)
        }
        guard let pane = Self.drop(payload, at: proposal, panes: layout.ids, splitOrientation: shell.splitOrientation, store: store, window: owner.windowID),
              let split = store.splitContaining(pane) else { CraLog.note("dropSplit: refused"); return }
        owner.refresh()
        let urls = split.children.compactMap { store.item($0)?.tab?.url }.map { $0.split(separator: "?").last.map(String.init) ?? $0 }
        let focused = store.item(pane)?.tab?.url.split(separator: "?").last.map(String.init) ?? "-"
        let factors = SplitPaneLayout.normalizedFactors(ids: split.children, stored: store.item(split.id)?.split?.widthFactors ?? [:])
        let stacks = store.item(split.id)?.split?.stacks.map { st in
            " stacks=" + st.lines.map { $0.compactMap { store.item($0)?.tab?.url.split(separator: "?").last.map(String.init) }.joined(separator: "+") }.joined(separator: " | ")
        } ?? ""
        CraLog.note("dropSplit: split \(store.item(split.id)?.split?.orientation.rawValue ?? "-") \(urls.joined(separator: " | ")) open=\(focused) shares=\(split.children.map { String(format: "%.2f", factors[$0] ?? 0) }.joined(separator: " "))\(stacks)")
    }

    // MARK: Leaving

    /// Takes the region and the card away and shows the dragged tab again; nil, for the page.
    @discardableResult
    private func clear(_ info: NSDraggingInfo?) -> NSDragOperation? {
        opensNewTab = false
        guard let owner else { return nil }
        if current != nil {
            current = nil
            owner.shell.setDropPreview(nil)
            owner.shell.dropReplaceID = nil
        }
        if let s = swapped {
            swapped = nil
            if owner.store.item(s.dragged) != nil {
                owner.store.selectTab(s.dragged, window: owner.windowID)
                owner.refresh()
            }
        }
        if let info { restoreCard(info) }
        return nil
    }

    // MARK: The drag image

    /// Arc's SplitDragPreviewView over the panes: a dark card with the tab's icon and title
    /// (1.173.1, measured 216 × 238 pt, black at 90 %).
    static let cardSize = NSSize(width: 216, height: 238)

    private func showCard(_ info: NSDraggingInfo, for payload: Payload) {
        guard let owner else { return }
        if cardDrag != info.draggingSequenceNumber { savedImages = [:]; savedFrames = [:] }
        guard savedImages.isEmpty else { return }
        cardDrag = info.draggingSequenceNumber
        let title: String
        let icon: NSImage?
        switch payload {
        case .tab(let id):
            let item = owner.store.item(id)
            title = item?.displayTitle ?? ""
            icon = item?.tab.flatMap { owner.app.favicons.image(for: $0.url) }
        case .link(let link):
            title = link.title.isEmpty ? (URL(string: link.url)?.host ?? link.url) : link.title
            icon = owner.app.favicons.image(for: link.url)
        }
        let image = Self.card(title: title, icon: icon)
        info.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            self.savedImages[index] = item.imageComponents ?? []
            self.savedFrames[index] = item.draggingFrame
            let at = item.draggingFrame
            // Arc's 216 pt card at its size: an `.icon` image would be shrunk to 200 pt (#942).
            item.setDraggingFrame(NSRect(x: at.midX - Self.cardSize.width / 2, y: at.midY - Self.cardSize.height / 2,
                                         width: Self.cardSize.width, height: Self.cardSize.height), unscaled: image)
        }
    }

    private func restoreCard(_ info: NSDraggingInfo) {
        guard !savedImages.isEmpty else { return }
        let images = savedImages, frames = savedFrames
        savedImages = [:]
        savedFrames = [:]
        info.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { item, index, _ in
            guard let components = images[index], let frame = frames[index] else { return }
            item.draggingFrame = frame
            item.imageComponentsProvider = { components }
        }
    }

    static func card(title: String, icon: NSImage?) -> NSImage {
        NSImage(size: cardSize, flipped: false) { r in
            NSColor.black.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: r, xRadius: 22, yRadius: 22).fill()
            let iconSize: CGFloat = 16
            let iconRect = NSRect(x: r.midX - iconSize / 2, y: r.midY + 4, width: iconSize, height: iconSize)
            if let icon {
                icon.draw(in: iconRect)
            } else {
                NSColor.white.withAlphaComponent(0.25).setFill()
                NSBezierPath(roundedRect: iconRect, xRadius: 3, yRadius: 3).fill()
            }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                                        .foregroundColor: NSColor.white, .paragraphStyle: style]
            (title as NSString).draw(in: NSRect(x: 16, y: r.midY - 22, width: r.width - 32, height: 16), withAttributes: attrs)
            return true
        }
    }
}
