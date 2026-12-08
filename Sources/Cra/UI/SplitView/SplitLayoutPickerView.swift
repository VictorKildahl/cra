import AppKit

/// The layout pictures at the top of a split pane's menu with Links ▸ "Stack panes in a split" on (not in Arc):
/// one row for the side-by-side layouts, one for the stacked ones (`SplitLayoutPreset`), the split's own marked.
/// A click puts the panes that way and closes the menu.
final class SplitLayoutPickerView: NSView {
    let presets: [SplitLayoutPreset]
    private let panes: Int
    let current: SplitLayoutPreset?
    private let choose: (SplitLayoutPreset) -> Void
    private var hovered: SplitLayoutPreset?
    private var cells: [(preset: SplitLayoutPreset, frame: NSRect)] = []

    static let cell = NSSize(width: 40, height: 28)
    static let spacing: CGFloat = 6
    static let inset = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)

    init(panes: Int, current: SplitLayoutPreset?, choose: @escaping (SplitLayoutPreset) -> Void) {
        self.panes = panes
        self.presets = SplitLayoutPreset.presets(panes: panes)
        self.current = current
        self.choose = choose
        let rows = [presets.filter { $0.orientation == .horizontal }, presets.filter { $0.orientation == .vertical }].filter { !$0.isEmpty }
        let columns = CGFloat(rows.map(\.count).max() ?? 0)
        let size = NSSize(width: Self.inset.left + Self.inset.right + columns * Self.cell.width + max(0, columns - 1) * Self.spacing,
                          height: Self.inset.top + Self.inset.bottom + CGFloat(rows.count) * Self.cell.height + CGFloat(max(0, rows.count - 1)) * Self.spacing)
        super.init(frame: NSRect(origin: .zero, size: size))
        for (r, row) in rows.enumerated() {
            for (c, preset) in row.enumerated() {
                let x = Self.inset.left + CGFloat(c) * (Self.cell.width + Self.spacing)
                let y = size.height - Self.inset.top - CGFloat(r + 1) * Self.cell.height - CGFloat(r) * Self.spacing
                cells.append((preset, NSRect(origin: NSPoint(x: x, y: y), size: Self.cell)))
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Layout")
        setAccessibilityChildren(cells.map { cell in
            let e = NSAccessibilityElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(cell.preset.title)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrameInParentSpace(cell.frame)
            e.setAccessibilitySelected(cell.preset == current)
            return e
        })
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The picker's row for the split menu of pane `id`, nil when there is none: the switch is off, or the pane isn't
    /// in a split.
    static func menuItem(store: SidebarStore, pane id: UUID, choose: @escaping (SplitLayoutPreset) -> Void) -> NSMenuItem? {
        guard store.settings.splitStacks, let split = store.splitContaining(id), split.children.count >= 2 else { return nil }
        let current = SplitLayoutPreset.current(ids: split.children, orientation: split.split?.orientation ?? .horizontal,
                                                stacks: split.split?.stacks)
        let item = NSMenuItem()
        item.view = SplitLayoutPickerView(panes: split.children.count, current: current, choose: choose)
        return item
    }

    /// A click on `preset`'s picture: the menu closes, then the panes move.
    func pick(_ preset: SplitLayoutPreset) {
        enclosingMenuItem?.menu?.cancelTracking()
        let choose = choose
        DispatchQueue.main.async { choose(preset) }
    }

    override var isFlipped: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    private func preset(at event: NSEvent) -> SplitLayoutPreset? {
        let p = convert(event.locationInWindow, from: nil)
        return cells.first { $0.frame.insetBy(dx: -Self.spacing / 2, dy: -Self.spacing / 2).contains(p) }?.preset
    }

    private func hover(_ p: SplitLayoutPreset?) {
        guard p != hovered else { return }
        hovered = p
        toolTip = p?.title
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) { hover(preset(at: event)) }
    override func mouseEntered(with event: NSEvent) { hover(preset(at: event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if let p = preset(at: event) { pick(p) }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (preset, frame) in cells {
            let selected = preset == current, hot = preset == hovered
            let accent = NSColor.controlAccentColor
            if hot || selected {
                (selected ? accent.withAlphaComponent(hot ? 0.28 : 0.2) : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6).fill()
            }
            let fill = selected ? accent : NSColor.labelColor.withAlphaComponent(hot ? 0.75 : 0.5)
            fill.setFill()
            for r in Self.paneRects(preset, panes: panes, in: frame.insetBy(dx: 6, dy: 5)) {
                NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }

    /// The panes of `preset` drawn in `rect`: its lines along its orientation, each line's panes across it.
    static func paneRects(_ preset: SplitLayoutPreset, panes: Int, in rect: NSRect) -> [NSRect] {
        let gap: CGFloat = 2
        let counts = preset.lineCounts(panes: panes)
        let horizontal = preset.orientation == .horizontal
        let n = CGFloat(counts.count)
        let lineLength = ((horizontal ? rect.width : rect.height) - gap * (n - 1)) / n
        var out: [NSRect] = []
        for (l, count) in counts.enumerated() {
            let k = CGFloat(count)
            let paneLength = ((horizontal ? rect.height : rect.width) - gap * (k - 1)) / k
            for i in 0..<count {
                let along = CGFloat(l) * (lineLength + gap), across = CGFloat(i) * (paneLength + gap)
                // AppKit's y grows upwards: the first pane of a column, and the first row, are at the top.
                out.append(horizontal
                    ? NSRect(x: rect.minX + along, y: rect.maxY - across - paneLength, width: lineLength, height: paneLength)
                    : NSRect(x: rect.minX + across, y: rect.maxY - along - lineLength, width: paneLength, height: lineLength))
            }
        }
        return out
    }
}
