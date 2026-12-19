import AppKit

/// The production StatusBubbleView (the link preview), offscreen: its capsule takes the space's colour as Arc 1.177's does.
@MainActor
enum LinkPreviewBubbleHarnessTests {
    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    static func run() {
        theCapsuleTakesTheSpaceColour()
        aLongAddressShowsWholeAfterTheWait()
    }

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

    /// Arc's preview cuts a long address in the middle, then shows it whole once the pointer has stayed on the link
    /// (LinkPreview.expandDelay): the owner hears of it and widens the strip, and the capsule takes the new room.
    /// Another link is cut short again at once.
    static func aLongAddressShowsWholeAfterTheWait() {
        let overlay = OverlayState()
        let bubble = StatusBubbleView(overlay: overlay)
        bubble.frame = NSRect(x: 0, y: 0, width: 540, height: 34)
        var grew = 0
        overlay.onStatusExpand = {
            grew += 1
            bubble.setFrameSize(NSSize(width: 1000, height: 34))
        }
        let long = "https://download.example.com/stable/release-service/26.08.2/macos/exampleapp-for-macos-clang-arm64-nightly-build-with-a-long-name.dmg"
        overlay.status = long
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        bubble.layout()
        let cut = bubble.sizeReadout("cut")
        expect(cut.contains("expanded=no cut=yes width=528"), "a long address is cut in a 528 pt capsule first: \(cut)")
        RunLoop.main.run(until: Date().addingTimeInterval(LinkPreview.expandDelay + 0.2))
        bubble.layout()
        let whole = bubble.sizeReadout("whole")
        expect(grew == 1 && overlay.statusExpanded, "after the wait the owner widens the strip once: grew=\(grew)")
        expect(whole.contains("expanded=yes cut=no"), "the capsule shows the whole address: \(whole)")
        overlay.status = long
        RunLoop.main.run(until: Date().addingTimeInterval(LinkPreview.expandDelay + 0.2))
        expect(grew == 1 && overlay.statusExpanded, "the same link reported again changes nothing: grew=\(grew)")
        // Off the links the preview waits to go and fades out (LinkPreviewFade, #1811): it doesn't shrink as it does.
        overlay.status = ""
        expect(overlay.statusExpanded, "a whole address stays whole as the preview goes")
        overlay.status = long
        expect(grew == 1 && overlay.statusExpanded, "back on the link in time it is still whole: grew=\(grew)")
        overlay.status = "https://example.com/other"
        expect(!overlay.statusExpanded, "another link is cut short again at once")
        // Its owner narrows the strip again (MainWindowController, LittleLinkPreview).
        bubble.setFrameSize(NSSize(width: 540, height: 34))
        overlay.status = ""
        RunLoop.main.run(until: Date().addingTimeInterval(LinkPreview.expandDelay + 0.2))
        expect(grew == 1 && !overlay.statusExpanded, "off the links nothing grows: grew=\(grew)")
        // Grown again, then gone off screen: the next preview starts cut short, even of the same link.
        overlay.status = long
        RunLoop.main.run(until: Date().addingTimeInterval(LinkPreview.expandDelay + 0.2))
        overlay.status = ""
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let gone = bubble.sweepReadout("gone")
        expect(grew == 2 && !overlay.statusExpanded && gone.hasSuffix("shown=no"), "once gone the next preview starts cut short: grew=\(grew) \(gone)")
        bubble.setFrameSize(NSSize(width: 540, height: 34))
        overlay.status = "https://example.com/short"
        RunLoop.main.run(until: Date().addingTimeInterval(LinkPreview.expandDelay + 0.2))
        expect(grew == 2 && !overlay.statusExpanded, "an address that fits doesn't grow: grew=\(grew)")
        print("Link preview expansion: 9 checks passed")
    }
}
