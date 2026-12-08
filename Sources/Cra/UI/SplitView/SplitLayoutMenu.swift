import AppKit

/// The Layout section at the top of a split pane's menu with Links ▸ "Stack panes in a split" on (not in Arc): a row
/// per layout (`SplitLayoutPreset`), its picture and its name, the split's own checked (the second of five designs,
/// Victor's pick, 8 Dec 2026). A row puts the panes that way, the pane whose menu it is the big one.
@MainActor
enum SplitLayoutMenu {
    struct Section {
        var items: [NSMenuItem]
        var presets: [SplitLayoutPreset]
        var current: SplitLayoutPreset?
        /// What a click on `preset`'s row does.
        var choose: (SplitLayoutPreset) -> Void
    }

    /// The section for the split menu of pane `id`, nil when there is none: the switch is off, or the pane isn't in a split.
    static func section(store: SidebarStore, pane id: UUID, choose: @escaping (SplitLayoutPreset) -> Void) -> Section? {
        guard store.settings.splitStacks, let split = store.splitContaining(id), split.children.count >= 2 else { return nil }
        let n = split.children.count
        let presets = SplitLayoutPreset.presets(panes: n)
        let current = SplitLayoutPreset.current(ids: split.children, orientation: split.split?.orientation ?? .horizontal,
                                                stacks: split.split?.stacks)
        var items = [NSMenuItem.sectionHeader(title: "Layout")]
        for preset in presets {
            let target = Target { choose(preset) }
            let item = NSMenuItem(title: preset.title(panes: n), action: #selector(Target.fire), keyEquivalent: "")
            item.target = target
            item.representedObject = target
            item.image = picture(preset, panes: n)
            // macOS 27 hides a menu item's image unless the item asks for it: the rows were bare names there (Joyce on X, 8 Dec).
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
            item.state = preset == current ? .on : .off
            items.append(item)
        }
        return Section(items: items, presets: presets, current: current, choose: choose)
    }

    /// Whether `item` shows its picture: on macOS 27 and later only when it asks for it (`preferredImageVisibility`).
    static func showsPicture(_ item: NSMenuItem) -> Bool {
        guard item.image != nil else { return false }
        if #available(macOS 27, *) { return item.preferredImageVisibility == .visible }
        return true
    }

    private final class Target: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    /// The row's picture: a small window, its panes cut out of it, as a template image so the menu tints it.
    static func picture(_ preset: SplitLayoutPreset, panes: Int) -> NSImage {
        let size = NSSize(width: 20, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            let frame = rect.insetBy(dx: 0.5, dy: 0.5)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 2.5, yRadius: 2.5).fill()
            guard let context = NSGraphicsContext.current else { return true }
            context.compositingOperation = .destinationOut
            for r in paneRects(preset, panes: panes, in: frame.insetBy(dx: 1.25, dy: 1.25), gap: 1.25) {
                NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
            }
            context.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = preset.title(panes: panes)
        return image
    }

    /// The panes of `preset` drawn in `rect`: its lines along its orientation, each line's panes across it, the first at
    /// the top left (AppKit's y grows upwards).
    static func paneRects(_ preset: SplitLayoutPreset, panes: Int, in rect: NSRect, gap: CGFloat) -> [NSRect] {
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
                out.append(horizontal
                    ? NSRect(x: rect.minX + along, y: rect.maxY - across - paneLength, width: lineLength, height: paneLength)
                    : NSRect(x: rect.minX + across, y: rect.maxY - along - lineLength, width: paneLength, height: lineLength))
            }
        }
        return out
    }
}
