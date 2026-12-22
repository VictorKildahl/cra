import AppKit

/// A split's pane dragged by its bar. The pane lifts out as the dark card a tab dragged from the sidebar has, its place
/// shows empty, and the window lays the split out as it would be with the pane let go there (CraCore SplitPaneMove).
/// The store changes only when it is let go; Escape, or letting go away from the panes, puts it back.
@MainActor
final class PaneMoveDrag {
    weak var owner: MainWindowController?
    private var move: SplitPaneMove?
    private var splitID: UUID?
    private var card: NSImageView?
    private var escapeMonitor: Any?
    /// Escape ended the move while the button is still down: the rest of the drag does nothing.
    private var cancelled = false
    /// The panes on screen are being rearranged by a move, or are landing from one: they slide.
    private(set) var rearranges = false

    init(owner: MainWindowController) { self.owner = owner }

    var isActive: Bool { move != nil }

    /// `split` as the window should show it: with the dragged pane where it would land.
    func preview(of split: SidebarItem?) -> SidebarItem? {
        guard let move else { return split }
        guard var shown = split, shown.id == splitID, shown.children == move.children, let data = shown.split else {
            // Another tab opened, or the split changed under the drag (a pane closed): the move is off.
            finish()
            cancelled = true
            return split
        }
        guard let result = move.result(from: data) else { return split }
        shown.children = result.children
        shown.data = .split(result.data)
        return shown
    }

    /// A new drag. One whose bar went with its pane never said it ended.
    func begin() {
        cancel()
        cancelled = false
    }

    func move(_ id: UUID, toScreen screen: NSPoint) {
        guard !cancelled, let owner, let shell = owner.shell, let window = owner.window else { return }
        let inWindow = window.convertPoint(fromScreen: screen)
        let point = shell.contentContainer.convert(inWindow, from: nil)
        if move == nil {
            guard let split = owner.store.splitContaining(id), let data = split.split,
                  let begun = SplitPaneMove(pane: id, children: split.children, data: data, frames: shell.dropBaseFrames, area: shell.paneMoveArea,
                                            stacking: owner.store.settings.splitStacks, grid: shell.showsGrid, start: point) else { return }
            move = begun
            splitID = split.id
            shell.liftPane(id)
            showCard(for: id, in: shell, at: shell.convert(inWindow, from: nil))
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53, let self, self.isActive else { return event }
                self.cancel()
                return nil
            }
        }
        place(card, at: shell.convert(inWindow, from: nil))
        guard move?.move(to: point) == true else { return }
        CraLog.note("pane move: \(describe())")
        // As the room a dragged tab opens says it, with Links ▸ "Stack panes in a split" on.
        shell.dropRegion.label = owner.store.settings.splitStacks
            ? splitID.flatMap { owner.store.item($0)?.split }.flatMap { move?.label(from: $0) } : nil
        show()
    }

    /// The pane was let go: it lands where it shows.
    func end() {
        defer { cancelled = false }
        guard let move, let owner, let splitID else { return }
        if let data = owner.store.item(splitID)?.split, let result = move.result(from: data) {
            owner.store.rearrangeSplit(splitID, children: result.children, layout: result.data)
            CraLog.note("pane move: landed \(describe())")
        }
        finish()
        show()
    }

    /// Escape: the panes slide back to where they were.
    func cancel() {
        guard isActive else { return }
        CraLog.note("pane move: cancelled")
        cancelled = true
        finish()
        show()
    }

    private func show() {
        rearranges = true
        owner?.refresh()
        rearranges = false
    }

    private func finish() {
        move = nil
        splitID = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        owner?.shell?.liftPane(nil)
        dropCard()
    }

    // MARK: The card under the pointer

    private func showCard(for id: UUID, in shell: ShellView, at point: NSPoint) {
        guard let owner else { return }
        let item = owner.store.item(id)
        let view = NSImageView(image: PageSplitDrop.card(title: item?.displayTitle ?? "", icon: item?.tab.flatMap { owner.app.favicons.image(for: $0.url) }))
        view.frame.size = PageSplitDrop.cardSize
        view.wantsLayer = true
        view.layer?.zPosition = 100
        view.unregisterDraggedTypes()
        shell.addSubview(view)
        card = view
        place(view, at: point)
        animate(view, from: 1.25, 0, to: 1, 1)
    }

    private func place(_ view: NSView?, at point: NSPoint) {
        guard let view else { return }
        view.setFrameOrigin(NSPoint(x: point.x - view.frame.width / 2, y: point.y - view.frame.height / 2))
    }

    private func dropCard() {
        guard let view = card else { return }
        card = nil
        animate(view, from: 1, 1, to: 0.9, 0)
        view.layer?.opacity = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { view.removeFromSuperview() }
    }

    /// Scales about the card's middle (a view's layer is anchored at its corner) as it fades.
    private func animate(_ view: NSView, from: CGFloat, _ fromAlpha: Float, to: CGFloat, _ toAlpha: Float) {
        guard let layer = view.layer, !ReduceMotion.isOn else { return }
        func scaled(_ s: CGFloat) -> CATransform3D {
            CATransform3DScale(CATransform3DMakeTranslation(view.frame.width * (1 - s) / 2, view.frame.height * (1 - s) / 2, 0), s, s, 1)
        }
        let scale = CABasicAnimation(keyPath: "transform"), fade = CABasicAnimation(keyPath: "opacity")
        scale.fromValue = scaled(from)
        scale.toValue = scaled(to)
        fade.fromValue = fromAlpha
        fade.toValue = toAlpha
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = SplitPaneLayout.Constants.paneCardDuration
        group.timingFunction = SplitPaneLayout.Constants.dropSlotTiming
        layer.add(group, forKey: "lift")
    }

    // MARK: Testing

    /// `cra://debug?paneDrag` turns it on: a person's own drag never writes what its pages' addresses hold to the log.
    var debugNamesPanes = false

    /// "home", "place n=right", "stack under n=right", "line after n=right", "flip first": the pages by their query,
    /// each "-" outside a test.
    private func describe() -> String {
        func name(_ id: UUID) -> String {
            guard debugNamesPanes else { return "-" }
            return owner?.store.item(id)?.tab.flatMap { URL(string: $0.url)?.query } ?? "-"
        }
        return switch move?.target {
        case .home, nil: "home"
        case .place(let p): "place \(name(p))"
        case .stack(let p, let after): "stack \(after ? "under" : "over") \(name(p))"
        case .line(let p, let after): "line \(after ? "after" : "before") \(name(p))"
        case .flip(let first): "flip \(first ? "first" : "last")"
        }
    }
}
