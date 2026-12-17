import AppKit

/// The production FindBarView and its FindBarButtons, in an offscreen window: Arc's 26 pt squares, the clicks AppKit
/// hit-tests to them, and the hover fill (Victor 9 Dec 2026: the ✕ was hard to hit).
@MainActor
enum FindBarButtonHarnessTests {
    private static var checks = 0

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    static func run() {
        var closed = 0
        var found: [Bool] = []
        let overlay = OverlayState()
        let bar = FindBarView(overlay: overlay, onFind: { _, forward in found.append(forward) }, onClose: { closed += 1 })
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 300, height: 32), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        window.contentView = host
        bar.frame = host.bounds
        host.addSubview(bar)
        overlay.findVisible = true
        // The bar shows its parts from an observation callback on the next main-actor turn.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        bar.layoutSubtreeIfNeeded()
        // #1812, Arc: an empty field shows only the ✕ and says "Find in page...".
        expect(bar.partsReadout.hasPrefix("nothing arrows=none close=284 placeholder=Find in page... border=0 shadow=1"),
               "an empty bar shows only the ✕: \(bar.partsReadout)")
        overlay.findQuery = "Row"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        expect(bar.partsReadout.hasPrefix("nothing arrows=none"), "no arrows until the page answers: \(bar.partsReadout)")
        overlay.findMatchCount = 0
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        bar.layout()
        expect(bar.partsReadout.hasPrefix("notFound arrows=none close=284"), "none found: NOT FOUND, no arrows: \(bar.partsReadout)")
        overlay.findMatchCount = 3
        overlay.findActiveMatch = 1
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        expect(bar.subviews.compactMap { $0 as? FindBarButton }.allSatisfy { !$0.isHidden }, "the open bar shows its buttons")
        bar.layoutSubtreeIfNeeded()
        bar.layout()

        expect(bar.closeReadout == "close=26x26 inset=3 hover=0", "the ✕ is Arc's 26 pt square, 3 pt in: \(bar.closeReadout)")
        for (dx, dy) in [(0, 0), (12, 0), (-12, 0), (0, 12), (0, -12), (10, 10), (-10, -10)] as [(CGFloat, CGFloat)] {
            expect(bar.hit(dx: dx, dy: dy, press: false) == "close", "a click \(dx),\(dy) from the ✕'s centre is the ✕'s")
        }
        expect(bar.hit(dx: 14, dy: 0, press: false) == "bar", "past the square's trailing side is the bar")
        expect(bar.partsReadout.hasPrefix("count=1/3 arrows=226,252 close=284"), "found: the count and both arrows: \(bar.partsReadout)")
        expect(bar.hit(dx: -32, dy: 0, press: false) == "next", "the ↓'s square is 6 pt before the ✕'s")
        expect(bar.hit(dx: -16, dy: 0, press: false) == "bar", "the gap between them is the bar's")
        expect(bar.hit(dx: -58, dy: 0, press: false) == "previous", "then the ↑'s")
        expect(bar.hit(dx: -150, dy: 0, press: false) == "field", "and further in, the field")

        expect(bar.hit(dx: -32, dy: 5, press: true) == "next" && found == [true], "pressing ↓ finds the next match")
        // ↑ and ↓ on the keyboard step through the matches, as the arrows do, and the field keeps them (#1812).
        let editor = NSTextView()
        expect(bar.control(NSTextField(), textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) && found == [true, true],
               "↓ finds the next match")
        expect(bar.control(NSTextField(), textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))) && found == [true, true, false],
               "↑ the previous one")
        overlay.findMatchCount = 0
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        expect(bar.control(NSTextField(), textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) && found.count == 3,
               "with nothing found ↓ finds nothing, and the caret stays")
        overlay.findMatchCount = 3
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        bar.layout()
        expect(bar.hit(dx: 10, dy: 10, press: true) == "close" && closed == 1, "a click 10 pt off the glyph closes the bar")

        // Hover: the fill shows while the pointer is in the square, white at 10 % on a dark bar, black on a light one.
        bar.appearance = NSAppearance(named: .darkAqua)
        bar.debugHover(2)
        expect(bar.closeReadout.hasSuffix("hover=1"), "the pointer on the ✕ shows its fill")
        let close = bar.subviews.compactMap { $0 as? FindBarButton }.last!
        expect(close.layer?.cornerRadius == 6 && close.layer?.cornerCurve == .continuous, "a rounded square, corner 6, continuous")
        let dark = NSColor(cgColor: close.layer!.backgroundColor!)!.usingColorSpace(.genericGray)!
        expect(abs(dark.whiteComponent - 1) < 0.01 && abs(dark.alphaComponent - 0.10) < 0.01, "white at 10 % on a dark bar: \(dark)")
        bar.appearance = NSAppearance(named: .aqua)
        close.viewDidChangeEffectiveAppearance()
        let light = NSColor(cgColor: close.layer!.backgroundColor!)!.usingColorSpace(.genericGray)!
        expect(light.whiteComponent < 0.01 && abs(light.alphaComponent - 0.06) < 0.01, "black, lighter, on a light bar: \(light)")
        let others = bar.subviews.compactMap { $0 as? FindBarButton }.dropLast()
        expect(others.allSatisfy { !$0.showsHoverFill }, "only the button under the pointer shows its fill")

        // Real entered and exited events, as the button's tracking area sends them.
        bar.debugHover(nil)
        expect(!close.showsHoverFill, "the fill goes when the pointer leaves")
        if let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
            close.mouseEntered(with: enter)
            expect(close.showsHoverFill, "entering the square shows the fill")
            close.mouseExited(with: enter)
            expect(!close.showsHoverFill, "leaving it hides the fill")
        }
        // A bar hidden under the pointer forgets its hover, so it doesn't come back lit.
        close.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                        trackingNumber: 0, userData: nil)!)
        close.isHidden = true
        expect(!close.showsHoverFill, "hiding the bar drops the fill")
        close.isHidden = false
        close.updateTrackingAreas()
        let pointer = close.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        expect(close.showsHoverFill == close.bounds.contains(pointer), "new tracking areas take the hover from where the pointer is")
        expect(close.trackingAreas.count == 1, "one tracking area, replaced rather than added to")
        expect(close.acceptsFirstMouse(for: nil), "the first click on a bar whose panel isn't key still presses")
        expect(close.accessibilityLabel() == "Close", "VoiceOver names the ✕")

        overlay.findVisible = false
        window.close()
        print("Find bar buttons: \(checks) checks passed")
    }
}
