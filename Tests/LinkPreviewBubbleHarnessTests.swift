import AppKit

/// The production StatusBubbleView (the link preview), offscreen: its capsule takes the space's colour as Arc 1.177's does.
@MainActor
enum LinkPreviewBubbleHarnessTests {
    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    static func run() { theCapsuleTakesTheSpaceColour() }

    // promise: #1771
    static func theCapsuleTakesTheSpaceColour() {
        let overlay = OverlayState()
        let bubble = StatusBubbleView(overlay: overlay)
        bubble.frame = NSRect(x: 0, y: 0, width: 400, height: 36)
        var theme: String? = "#F7D459"
        bubble.themeColor = { theme }
        overlay.status = "https://example.com/hovered"
        // The preview redraws from an observation callback on the next main-actor turn.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        bubble.layout()
        let yellow = bubble.readout("yellow")
        expect(yellow.hasSuffix("fill=#201902"), "a yellow space draws Arc's dark yellow capsule: \(yellow)")
        overlay.status = ""
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        theme = nil
        overlay.status = "https://example.com/other"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let plain = bubble.readout("plain")
        expect(plain.hasSuffix("fill=#121212"), "a colourless space draws #121212: \(plain)")
        print("Link preview bubble: 2 checks passed")
    }
}
