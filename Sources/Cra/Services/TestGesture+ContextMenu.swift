import AppKit

extension TestGesture {
    /// The menu a right-click at a point gets, not shown: nothing on the screen and no tracking loop, unlike openMenu
    /// (cra://debug?contextMenu=).
    static func contextMenu(at point: NSPoint, in window: NSWindow) -> NSMenu? {
        guard let root = window.contentView?.superview,
              let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        var view = root.hitTest(point)
        while let v = view {
            if let menu = v.menu(for: event) { return menu }
            view = v.superview
        }
        return nil
    }
}
