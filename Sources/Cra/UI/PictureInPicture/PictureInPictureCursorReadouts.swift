import AppKit

/// Scenario readouts for the Picture in Picture window's cursor (#1883), apart from PictureInPictureChrome.swift, which
/// scripts/test-pip-overlay.sh compiles on its own.
enum PictureInPictureCursorReadouts {
    /// `cra://debug?pipEdgePoint=inside|outside`: where scenario.sh's `click pip-edge` moves the pointer, top-left screen
    /// points: on the window's bottom edge zone (the resize grip), or the middle of Cra's browser window, where the
    /// report's cursor stayed a resize cursor (the PiP window may be on another display, over other apps).
    static func edgePoint(_ which: String) -> String {
        guard let o = NSApp.windows.first(where: { $0 is PictureInPictureOverlay && $0.isVisible }),
              let top = NSScreen.screens.first?.frame.maxY else { return "none" }
        if which == "outside" {
            guard let main = NSApp.orderedWindows.first(where: { $0.windowController is MainWindowController && $0.isVisible })
            else { return "none" }
            return "\(Int(main.frame.midX)) \(Int(top - main.frame.midY))"
        }
        return "\(Int(o.frame.midX)) \(Int(top - (o.frame.minY + PictureInPictureGesture.grip / 2)))"
    }

    /// `cra://debug?cursorRead=1`: the cursor the Mac shows now, "arrow", "resize" (any of the frame-resize ones) or
    /// "other", by its hot spot and image against AppKit's.
    static func cursorRead() -> String {
        guard let now = NSCursor.currentSystem else { return "none" }
        func same(_ c: NSCursor) -> Bool { c.hotSpot == now.hotSpot && c.image.size == now.image.size && c.image.tiffRepresentation == now.image.tiffRepresentation }
        if same(.arrow) { return "arrow" }
        var resize: [NSCursor] = [.resizeUpDown, .resizeLeftRight]
        if #available(macOS 15.0, *) {
            for p in [NSCursor.FrameResizePosition.top, .bottom, .left, .right, .topLeft, .topRight, .bottomLeft, .bottomRight] {
                resize.append(.frameResize(position: p, directions: .all))
            }
        }
        return resize.contains(where: same) ? "resize" : "other"
    }
}
