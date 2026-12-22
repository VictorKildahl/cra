import AppKit

/// A mouse's side buttons for scenarios (cra://debug?clickAt=x,y&sideButton=back, mouse-back-link-tab).
extension TestGesture {
    /// A mouse's side button at a point of the window, through the app's event queue, as the two kinds of mouse send it:
    /// `swipe` false is button 3 (back) or 4 (forward) pressed and let go; true is the swipe event Logi Options+ posts
    /// for its own Back and Forward (a gesture of subtype navigation swipe, 16; left is 4, right is 8).
    static func sideButton(back: Bool, swipe: Bool, at point: NSPoint, in window: NSWindow) {
        let (window, point) = routed(window, point)
        for type in swipe ? [NSEvent.EventType.otherMouseUp] : [.otherMouseDown, .otherMouseUp] {
            guard let cg = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                              pressure: type == .otherMouseDown ? 1 : 0)?.cgEvent else { continue }
            if swipe {
                let gesture: [(field: UInt32, value: Int64)] = [(55, 29), (110, 16), (132, 1), (115, back ? 4 : 8)]
                for (field, value) in gesture { CGEventField(rawValue: field).map { cg.setIntegerValueField($0, value: value) } }
            } else {
                cg.setIntegerValueField(.mouseEventButtonNumber, value: Int64(back ? MouseButtonSpaceSwitch.back : MouseButtonSpaceSwitch.forward))
            }
            guard let e = NSEvent(cgEvent: cg) else { continue }
            post(e)
        }
    }
}
