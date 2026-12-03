import AppKit
import SwiftUI

/// Arc's Little Arc extensions menu (#1157): the puzzle piece in the address pill opens it, hanging from an arrow
/// under the button, with the page's extensions by name. A click runs one on the page, a right-click shows its
/// menu, Esc or a click elsewhere closes it. Measures in CraCore's LittleExtensionsMenu.
final class LittleExtensionsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Room round the popover for its shadow.
    static let shadowMargin: CGFloat = 12

    var popover: LittleExtensionsPopup? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let popover, let host = contentView else { return }
            popover.frame = host.bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin)
            popover.autoresizingMask = [.width, .height]
            host.addSubview(popover)
        }
    }

    /// The popover's own frame on screen, arrow included (the window is larger by the shadow's margin).
    var popoverFrame: NSRect {
        get { frame.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin) }
        set { setFrame(newValue.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin), display: true) }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: LittleExtensionsMenu.width, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        let host = NSView()
        host.wantsLayer = true
        contentView = host
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }
}

@MainActor
final class LittleExtensionsPopup: NSView {
    private typealias M = LittleExtensionsMenu
    struct Row {
        let id: String
        let name: String
        let icon: NSImage?
    }

    private let rows: [Row]
    private let arrowX: CGFloat
    private let fill: NSColor
    private let highlight: NSColor
    private let text: NSColor
    private let onRun: (String) -> Void
    private let onMenu: (String, NSEvent, NSView) -> Void
    private let onClose: () -> Void
    private let shape = CAShapeLayer()
    private let scroll = NSScrollView()
    private let listView = FlippedView()
    private var rowViews: [NSView] = []
    private(set) var selected = 0 { didSet { refreshSelection(); reveal() } }

    init(rows: [Row], arrowX: CGFloat, tones: LittleChromeTones, onRun: @escaping (String) -> Void,
         onMenu: @escaping (String, NSEvent, NSView) -> Void, onClose: @escaping () -> Void) {
        self.rows = rows
        self.arrowX = arrowX
        self.onRun = onRun
        self.onMenu = onMenu
        self.onClose = onClose
        // Arc's navy menu on a dark strip, whatever the space's colours; on a light one the light "Open in" menu's.
        fill = NSColor(tones.button)
        highlight = tones.light ? NSColor(tones.buttonHover) : NSColor(M.darkHighlight)
        text = tones.light ? NSColor(tones.menuTitle) : .white
        super.init(frame: .zero)
        wantsLayer = true
        shape.fillColor = fill.cgColor
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowOpacity = 0.25
        shape.shadowRadius = 6
        shape.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(shape)
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .allowed
        scroll.documentView = listView
        addSubview(scroll)
        rowViews = rows.enumerated().map { i, r in
            let row = FlippedView(frame: M.rowRect(i).offsetBy(dx: -M.rowInset, dy: 0))
            row.wantsLayer = true
            row.layer?.cornerRadius = M.rowRadius
            row.layer?.cornerCurve = .continuous
            let icon = NSImageView(frame: NSRect(x: M.iconX, y: (M.rowHeight - M.iconSize) / 2, width: M.iconSize, height: M.iconSize))
            icon.image = r.icon ?? SidebarSymbols.image(M.symbol, size: 16, weight: .medium)
            icon.imageScaling = .scaleProportionallyUpOrDown
            if r.icon == nil { icon.contentTintColor = text }
            row.addSubview(icon)
            let label = NSTextField.sidebarLabel(size: M.nameSize, weight: .medium)
            label.stringValue = r.name
            label.textColor = text
            label.lineBreakMode = .byTruncatingTail
            label.frame = NSRect(x: M.nameX - SidebarText.inset, y: (M.rowHeight - 18) / 2, width: M.width - 2 * M.rowInset - M.nameX - 8,
                                 height: 18)
            row.addSubview(label)
            row.setAccessibilityElement(true)
            row.setAccessibilityRole(.button)
            row.setAccessibilityLabel(r.name)
            listView.addSubview(row)
            return row
        }
        refreshSelection()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func layout() {
        super.layout()
        let w = bounds.width, top = M.bodyTop
        let body = NSRect(x: 0, y: top, width: w, height: bounds.height - top)
        // The body's rounded rect and the 45° arrow above it, one outline, y down as the view (a flipped view's layer).
        let path = CGMutablePath()
        path.addRoundedRect(in: body, cornerWidth: M.cornerRadius, cornerHeight: M.cornerRadius)
        path.move(to: CGPoint(x: arrowX - M.arrowHeight, y: top + 0.5))
        path.addLine(to: CGPoint(x: arrowX, y: M.arrowGap))
        path.addLine(to: CGPoint(x: arrowX + M.arrowHeight, y: top + 0.5))
        path.closeSubpath()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = path
        shape.shadowPath = path
        CATransaction.commit()
        scroll.frame = NSRect(x: M.rowInset, y: top + M.listTop, width: w - 2 * M.rowInset, height: M.listHeight(rows: rows.count))
        listView.frame = NSRect(x: 0, y: 0, width: scroll.frame.width, height: CGFloat(rows.count) * M.rowHeight)
    }

    private func refreshSelection() {
        for (i, r) in rowViews.enumerated() { r.layer?.backgroundColor = i == selected ? highlight.cgColor : nil }
    }

    private func reveal() {
        guard rowViews.indices.contains(selected) else { return }
        listView.scrollToVisible(rowViews[selected].frame)
    }

    // MARK: Pointer and keys

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    private func row(at event: NSEvent) -> Int? {
        guard scroll.frame.contains(convert(event.locationInWindow, from: nil)) else { return nil }
        let p = listView.convert(event.locationInWindow, from: nil)
        return rowViews.firstIndex { $0.frame.contains(p) }
    }

    override func mouseMoved(with event: NSEvent) {
        if let i = row(at: event), i != selected { selected = i }
    }

    /// Clicks on the list land here (the rows only draw); its scroller keeps its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let hit, hit !== scroll, hit.isDescendant(of: scroll), !(hit is NSScroller) { return self }
        return hit
    }

    override func scrollWheel(with event: NSEvent) {
        if scroll.frame.contains(convert(event.locationInWindow, from: nil)) { scroll.scrollWheel(with: event) }
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if let i = row(at: event), rows.indices.contains(i) { onRun(rows[i].id) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let i = row(at: event), rows.indices.contains(i) else { return }
        selected = i
        onMenu(rows[i].id, event, self)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onClose()
        case 36, 76: if rows.indices.contains(selected) { onRun(rows[selected].id) }
        case 125: if !rows.isEmpty { selected = (selected + 1) % rows.count }
        case 126: if !rows.isEmpty { selected = (selected - 1 + rows.count) % rows.count }
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onClose() }

    // MARK: Scenarios

    /// What the popover shows: its rows by name, the highlighted one, its size and the arrow's place across it.
    var readout: String {
        let names = rows.map(\.name).joined(separator: ",")
        return "rows=\(rows.count) names=\(names) selected=\(rows.indices.contains(selected) ? rows[selected].name : "-") "
            + "size=\(Int(bounds.width))x\(String(format: "%.1f", bounds.height)) arrow=\(Int(arrowX)) "
            + "fill=\(Color(nsColor: fill).hexString) highlight=\(Color(nsColor: highlight).hexString) icons=\(rows.filter { $0.icon != nil }.count)"
    }

    /// Row `id` pressed, as a click on it would.
    func debugRun(_ id: String) -> Bool {
        guard rows.contains(where: { $0.id == id }) else { return false }
        onRun(id)
        return true
    }
}
