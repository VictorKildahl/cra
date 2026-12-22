import AppKit

// Takes the trackpad pinches over Cra's Picture in Picture window, once clicked, while another app is in front, and
// passes them to Cra (PictureInPicturePinchTurn says why it's an app of its own, #2400). It asks for no permission and watches only
// what macOS sends it. Cra starts it with a video in Picture in Picture and closes its input to end it.
@MainActor
final class PinchHelper: NSObject, NSApplicationDelegate {
    private var turn = PictureInPicturePinchTurn()
    private var giveBack: DispatchWorkItem?
    /// The app getting the front back, until it has it: the video's window gets the keyboard then.
    private var returning: Int32?
    /// Over the video's window while the helper is in front. Click-through: the controls, swipes and drags stay Cra's.
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            MainActor.assumeIsolated { self?.magnified(event) }
            return nil
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.turn.spaceChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { self?.cameForward(app) }
        }
        Thread.detachNewThread {
            while let text = readLine() {
                guard case .touch(let frame) = PictureInPicturePinchLine(text) else { continue }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.touched(frame) } }
            }
            exit(0)   // the video left Picture in Picture, or Cra is gone
        }
    }

    /// Also when it took longer than the linger: the front goes back at once then.
    func applicationDidBecomeActive(_ notification: Notification) { waitToGiveBack() }

    func applicationDidResignActive(_ notification: Notification) {
        turn.leftFront()
        giveBack?.cancel()
        panel.orderOut(nil)
    }

    private func cameForward(_ app: Int32?) {
        guard let app, app != ProcessInfo.processInfo.processIdentifier else { return }
        turn.cameForward(app)
        if app == returning { print(PictureInPicturePinchLine.returned.text) }
        returning = nil
    }

    private func touched(_ frame: CGRect) {
        panel.setFrame(frame, display: false)
        let front = NSApp.isActive ? NSRunningApplication.current : NSWorkspace.shared.frontmostApplication
        if turn.touched(front: front?.processIdentifier, helper: ProcessInfo.processInfo.processIdentifier, at: now) {
            panel.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
        }
        waitToGiveBack()
    }

    private func magnified(_ event: NSEvent) {
        turn.pinched(at: now)
        print(PictureInPicturePinchLine.magnify(phase: event.phase.rawValue, by: event.magnification, at: NSEvent.mouseLocation).text)
        waitToGiveBack()
    }

    private func waitToGiveBack() {
        giveBack?.cancel()
        guard let remaining = turn.remaining(at: now) else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.returnFront() } }
        giveBack = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private func returnFront() {
        panel.orderOut(nil)
        guard let back = turn.giveBack(active: NSApp.isActive, topmost: Self.topmostApp()) else { return }
        returning = back.keysToWindow ? back.heir : nil
        if back.heir.flatMap(NSRunningApplication.init(processIdentifier:))?.activate() != true {
            returning = nil
            NSApp.hide(nil)   // it quit meanwhile: macOS picks the next app
        }
    }

    /// The app with the front ordinary window on the Space on screen.
    private static func topmostApp() -> Int32? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.first { $0[kCGWindowLayer as String] as? Int == 0 }?[kCGWindowOwnerPID as String] as? Int32
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
MainActor.assumeIsolated {
    let helper = PinchHelper()
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.delegate = helper
    withExtendedLifetime(helper) { NSApplication.shared.run() }
}
