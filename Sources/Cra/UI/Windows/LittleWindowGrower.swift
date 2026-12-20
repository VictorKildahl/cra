import AppKit
import QuartzCore

/// Draws a Little Window and its children scaled around the pointer (CraCore LittleWindowGrowth). The private
/// WindowServer symbols are reached with dlsym, as in DrawnWindowShadow and WindowSpaces.
final class LittleWindowGrower: @unchecked Sendable {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetTransform = @convention(c) (Int32, UInt32, CGAffineTransform) -> Int32
    private static let calls: (MainConnection, SetTransform)? = {
        let any = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let main = dlsym(any, "CGSMainConnectionID"), let set = dlsym(any, "CGSSetWindowTransform") else { return nil }
        return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(set, to: SetTransform.self))
    }()

    private let session: LittleWindowGrowthSession
    private let lock = NSLock()
    private var stopped = false
    private var springStart: CFTimeInterval?
    private weak var window: NSWindow?
    private var windows: [UInt32: NSWindow] = [:]
    private var observers: [NSObjectProtocol] = []
    @MainActor private var completion: (@MainActor () -> Void)?

    @MainActor
    init?(window: NSWindow, anchor: CGPoint) {
        guard let calls = Self.calls else { return nil }
        let connection = calls.0(), height = NSScreen.screens.first?.frame.height ?? window.screen?.frame.maxY ?? 0
        session = LittleWindowGrowthSession { id, frame, scale in
            calls.1(connection, id, LittleWindowGrowth.transform(frame: frame, screenHeight: height, anchor: anchor, scale: scale)) == 0
        }
        self.window = window
        for w in [window] + (window.childWindows ?? []) { add(w) }
    }

    @MainActor
    func run(done: @escaping @MainActor () -> Void) {
        guard !isStopped, let window else { DispatchQueue.main.async { done() }; return }
        completion = done
        let number = CGWindowID(window.windowNumber)
        // Ordering in can reset the transform. Commit the strip and page canvas at 17 % now:
        // the window can be visible before the thread sees it in the window list.
        for w in [window] + (window.childWindows ?? []) { add(w) }
        guard !isStopped else { return }
        window.displayIfNeeded()
        CATransaction.flush()
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let self, let w = n.object as? NSWindow else { return }
                MainActor.assumeIsolated { self.moved(w) }
            })
        }
        let thread = Thread { [self] in
            // Time spent waiting for the window server must not consume the first frames of the spring.
            let ordered = CACurrentMediaTime()
            var spring: CFTimeInterval?
            while !isStopped {
                spring = LittleWindowGrowth.springStart(onScreen: Self.isOnScreen(number), ordered: ordered, now: CACurrentMediaTime())
                if spring != nil { break }
                usleep(1000)
            }
            guard let start = spring, !isStopped else { return }
            lock.withLock { self.springStart = start }
            var scale = LittleWindowGrowth.scale(at: CACurrentMediaTime() - start)
            if session.begin(scale: scale) {
                while scale < 1 && !isStopped {
                    usleep(4000)
                    scale = LittleWindowGrowth.scale(at: CACurrentMediaTime() - start)
                    if !session.step(scale: scale) { break }
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard !self.isStopped else { return }
                self.finish(cancelled: false, fromThread: true)
            } }
        }
        thread.name = "LittleWindowGrow"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    @MainActor
    func add(_ child: NSWindow) {
        guard child.windowNumber > 0, !isStopped else { return }
        let id = UInt32(child.windowNumber)
        windows[id] = child
        if !session.add(id, frame: child.frame, scale: currentScale) {
            finish(cancelled: false)
        }
    }

    @MainActor
    func remove(_ child: NSWindow) {
        guard child.windowNumber > 0 else { return }
        let id = UInt32(child.windowNumber)
        recover(session.remove(id))
        windows.removeValue(forKey: id)
    }

    @MainActor
    func cancel() { finish(cancelled: true) }

    @MainActor
    private func moved(_ w: NSWindow) {
        guard w.windowNumber > 0, windows[UInt32(w.windowNumber)] === w else { return }
        if !session.move(UInt32(w.windowNumber), frame: w.frame, scale: currentScale) { finish(cancelled: false) }
    }

    private var currentScale: CGFloat {
        let start = lock.withLock { springStart }
        return LittleWindowGrowth.scale(at: start.map { CACurrentMediaTime() - $0 } ?? 0)
    }

    private var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    private static func isOnScreen(_ number: CGWindowID) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], number) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    @MainActor
    private func finish(cancelled: Bool, fromThread: Bool = false) {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        lock.unlock()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        recover(session.end(cancelled: cancelled, finalFrames: windows.mapValues { $0.frame }))
        windows.removeAll()
        let done = completion
        completion = nil
        guard !cancelled, let done else { return }
        // Normal completion is already dispatched from the thread. A failed add or move can be
        // inside an AppKit notification or order-in, so let that return before making the page.
        if fromThread { done() } else { DispatchQueue.main.async { done() } }
    }

    @MainActor
    private func recover(_ ids: [UInt32]) {
        guard !ids.isEmpty else { return }
        CraLog.note("little window: window server could not restore a growth frame")
        for id in ids {
            guard let w = windows[id] else { continue }
            let frame = w.frame
            w.setFrame(frame.offsetBy(dx: 1, dy: 0), display: false)
            w.setFrame(frame, display: true)
        }
    }
}
