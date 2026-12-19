import AppKit

/// AppKit side of `PageContextMenuActivation` (#1979).
@MainActor
enum PageContextMenuFocus {
    /// Cheap hot-path check for `NSWindow.sendEvent` before building page lists or reading app state.
    static func isContextMenuEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .rightMouseDown: true
        case .leftMouseDown: event.modifierFlags.contains(.control)
        default: false
        }
    }

    /// The page candidate whose container view received a context-menu press in `window`, or nil if the press
    /// landed outside the listed page views (for example on a toolbar, sidebar or docked DevTools).
    static func targetPage<ID>(for event: NSEvent, in window: NSWindow, broughtCraForward: Bool,
                               pages: [(id: ID, view: NSView)]) -> ID? {
        let button: PageContextMenuActivation.Button
        switch event.type {
        case .rightMouseDown: button = .right
        case .leftMouseDown: button = .left
        case .otherMouseDown: button = .other
        default: return nil
        }
        let controlHeld = event.modifierFlags.contains(.control)
        guard PageContextMenuActivation.isContextMenuPress(button: button, controlHeld: controlHeld),
              let content = window.contentView else { return nil }
        let point = content.superview.map { $0.convert(event.locationInWindow, from: nil) } ?? event.locationInWindow
        let hit = content.hitTest(point)
        let match = hit.flatMap { view in pages.first { view.isDescendant(of: $0.view) } }
        guard PageContextMenuActivation.activatesPage(button: button, controlHeld: controlHeld,
                                                      broughtCraForward: broughtCraForward,
                                                      hitsPage: match != nil,
                                                      windowCanBecomeKey: window.canBecomeKey) else { return nil }
        return match?.id
    }
}
