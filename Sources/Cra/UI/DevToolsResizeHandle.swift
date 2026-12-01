import AppKit

/// Thin vertical grab area on the DevTools divider, and on the gap before an extension's side panel.
final class DevToolsResizeHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Where the strip shows the resize cursor: over itself, and nowhere while it is hidden.
    var cursorArea: NSRect? { isHidden ? nil : bounds }
    override func resetCursorRects() { if let cursorArea { addCursorRect(cursorArea, cursor: .resizeLeftRight) } }

    /// AppKit doesn't collect a window's cursor rects again when a view hides, and the window applies them by position,
    /// over the page windows above it too: a closed side panel's strip kept its resize cursor over the page (#994).
    override var isHidden: Bool {
        didSet { if isHidden != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    override func mouseDragged(with event: NSEvent) { onDrag?(event.deltaX) }
    /// Its own bounds only, and nothing while hidden: AppKit's hitTest skips hidden views, this override has to as well,
    /// or a closed side panel's strip still took the pointer, and its resize cursor, at the divider's spot (#994).
    override func hitTest(_ point: NSPoint) -> NSView? { !isHiddenOrHasHiddenAncestor && bounds.contains(convert(point, from: superview)) ? self : nil }
}
