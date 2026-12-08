import AppKit

/// The empty pane Arc opens where a dragged tab would land (`SplitViewController`'s `.dropRegion`
/// pane): a card with nothing in it, the window's backdrop showing through. With Links ▸ "Stack panes in a split"
/// on it also says where the page goes ("Add Bottom Split"), as the split Joyce sent does; Arc's says nothing.
final class SplitDropRegionView: NSView {
    var isDark = false { didSet { if isDark != oldValue { refresh() } } }
    var label: String? {
        didSet {
            guard label != oldValue else { return }
            text.stringValue = label ?? ""
            pill.isHidden = label == nil
            needsLayout = true
        }
    }
    private let pill = NSView()
    private let text = NSTextField(labelWithString: "")
    var cornerRadius: CGFloat = CraMetrics.contentCornerRadius { didSet { layer?.cornerRadius = cornerRadius } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        pill.wantsLayer = true
        pill.layer?.cornerCurve = .continuous
        pill.isHidden = true
        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.alignment = .center
        text.lineBreakMode = .byTruncatingTail
        pill.addSubview(text)
        addSubview(pill)
        refresh()
    }

    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsLayout = true }

    override func layout() {
        super.layout()
        let size = text.intrinsicContentSize
        let w = min(bounds.width - 16, ceil(size.width) + 24), h = ceil(size.height) + 10
        // Hidden while the region is still opening and too small to hold it.
        pill.alphaValue = w < 60 || bounds.height < h + 8 ? 0 : 1
        pill.frame = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: max(0, w), height: h).integral
        pill.layer?.cornerRadius = h / 2
        text.frame = pill.bounds.insetBy(dx: 12, dy: 5)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// It never takes a click or a drop itself: the drag stays with the panes under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func refresh() {
        layer?.backgroundColor = NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.04 : 0.03).cgColor
        layer?.borderColor = NSColor(white: isDark ? 1 : 0, alpha: isDark ? 0.10 : 0.08).cgColor
        pill.layer?.backgroundColor = NSColor(white: isDark ? 0.22 : 1, alpha: 0.92).cgColor
        text.textColor = isDark ? .white : .black
    }
}
