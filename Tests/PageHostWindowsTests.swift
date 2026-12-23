import AppKit
import CraEngine

/// Each profile's pages are held by one never-seen window of Chrome's that rides on the Cra window in use, shrunk to a
/// 1 pt strip near its top left (PageHostStrip, #346, #1711). PageHostWindows shrinks it each time it or its window
/// moves or resizes. A page host whose own layout insists on more than 1 pt made the two fight: AppKit grew the host
/// to fit its constraints during the host's layout pass, the strip shrank it again from inside that pass, and AppKit
/// stopped Cra with "more Layout Window passes than there are views in the window" (crash-page-host-layout-loop,
/// 1.0.3 on macOS 27.4). These run the real PageHostWindows on offscreen windows, no Chromium.
@main
enum PageHostWindowsTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        PageHostWindows.install()

        plainHostBecomesTheStrip()
        hostWhoseLayoutNeedsMoreRoomKeepsIt()

        print("Page host windows: \(checks) checks passed")
    }

    /// The strip as before: 1 pt, 8 pt inside the window's top, left and right, after the bridge lays the host over
    /// the window and after the window resizes.
    @MainActor
    private static func plainHostBecomesTheStrip() {
        let browser = window(.resizable)
        let host = window([], at: NSRect(x: -9000, y: -9000, width: 400, height: 300))
        CraEngineRuntime.pageWindows.append(host)
        host.setFrame(browser.frame, display: false)
        browser.addChildWindow(host, ordered: .above)
        settle()
        expect(host.frame == PageHostStrip.frame(over: browser.frame),
               "a page host laid over its window becomes the 1 pt strip near its top left: \(host.frame)")
        browser.setFrame(NSRect(x: -10040, y: -10030, width: 820, height: 560), display: false)
        settle()
        expect(host.frame == PageHostStrip.frame(over: browser.frame),
               "after the window resizes the strip follows it: \(host.frame)")
        expect(host.frame.height == PageHostStrip.height, "the strip stays 1 pt tall")
        browser.removeChildWindow(host)
        host.orderOut(nil)
    }

    // promise: crash-page-host-layout-loop
    @MainActor
    private static func hostWhoseLayoutNeedsMoreRoomKeepsIt() {
        let browser = window(.resizable)
        let host = window([], at: NSRect(x: -9000, y: -9000, width: 400, height: 300))
        // Content that can't be shorter than 40 pt: AppKit grows the host to it in the host's layout pass.
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        host.contentView!.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: host.contentView!.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.contentView!.trailingAnchor),
            content.topAnchor.constraint(equalTo: host.contentView!.topAnchor),
            content.bottomAnchor.constraint(equalTo: host.contentView!.bottomAnchor),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
        CraEngineRuntime.pageWindows.append(host)

        let thrown = CraTestCatchException {
            host.setFrame(browser.frame, display: false)
            browser.addChildWindow(host, ordered: .above)
            settle()
        }
        expect(thrown == nil, "the strip doesn't fight the host's own layout until AppKit gives up: \(thrown ?? "")")
        let w = browser.frame, s = host.frame
        expect(s.height == 40, "the host keeps the 40 pt its layout needs: \(s)")
        expect(w.maxY - s.maxY == PageHostStrip.edgeClearance && s.minX - w.minX == PageHostStrip.edgeClearance
               && w.maxX - s.maxX == PageHostStrip.edgeClearance,
               "it still lies 8 pt inside the window's top, left and right edges: \(s) in \(w)")

        // Settled: nothing keeps resizing it, turn after turn.
        var resizes = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: host,
                                                              queue: nil) { _ in resizes += 1 }
        let quiet = CraTestCatchException { settle() }
        expect(quiet == nil && resizes == 0, "once it has room the host stays put: \(resizes) resizes, \(quiet ?? "")")

        // The window resizes: the strip follows with the room it needs, still without a fight.
        let resized = CraTestCatchException {
            browser.setFrame(NSRect(x: -10040, y: -10030, width: 820, height: 560), display: false)
            settle()
        }
        NotificationCenter.default.removeObserver(observer)
        let w2 = browser.frame, s2 = host.frame
        expect(resized == nil, "resizing the window doesn't start the fight again: \(resized ?? "")")
        expect(s2.height == 40 && w2.maxY - s2.maxY == PageHostStrip.edgeClearance
               && s2.minX - w2.minX == PageHostStrip.edgeClearance && w2.maxX - s2.maxX == PageHostStrip.edgeClearance,
               "after the window resizes the host follows it, 40 pt tall: \(s2) in \(w2)")
        browser.removeChildWindow(host)
        host.orderOut(nil)
    }

    /// A few run loop turns: display cycles lay windows out, and work PageHostWindows put off runs.
    @MainActor
    private static func settle() {
        for _ in 0..<10 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }

    // Borderless keeps the test off screen (AppKit pulls a titled window onto the display).
    @MainActor
    private static func window(_ style: NSWindow.StyleMask,
                               at frame: NSRect = NSRect(x: -10000, y: -10000, width: 1000, height: 700)) -> NSWindow {
        let w = NSWindow(contentRect: frame,
                         styleMask: style.union(.borderless), backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFront(nil)
        return w
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
    }
}

/// The app's log, which PageHostWindows notes to.
enum CraLog {
    static func note(_ message: String) {}
}
