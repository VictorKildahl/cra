import AppKit

/// `cra://debug?pipOrderWatch=<label>` (#1882): for 5 s, the browser window in front against the other app's window just
/// in front of it now. Logs "pip order watch <label>: samples=N absent=A above=B": A main-thread looks every 2 ms found
/// the browser window out of sight (AppKit's own isVisible: a window taken out between two turns of the run loop), and
/// B of the window server's lists, read every couple of milliseconds on another thread, had it over that window. A press
/// on Picture in Picture's window brings Cra forward with neither.
enum PictureInPictureOrderWatch {
    static func start(_ label: String) {
        guard let window = NSApp.orderedWindows.first(where: { $0.windowController is MainWindowController && $0.isVisible }) else {
            return CraLog.note("pip order watch \(label): no browser window")
        }
        let number = window.windowNumber, pid = getpid()
        let stack = StackedWindow.stack(from: onScreen())
        guard let at = stack.firstIndex(where: { $0.number == number }),
              let anchor = stack[..<at].last(where: { $0.pid != pid && $0.layer == 0 })?.number else {
            return CraLog.note("pip order watch \(label): nothing in front of the browser window")
        }
        let start = Date()
        var samples = 0, absent = 0
        let look = Timer(timeInterval: 0.002, repeats: true) { _ in
            samples += 1
            if !window.isVisible { absent += 1 }
        }
        RunLoop.main.add(look, forMode: .common)
        Thread.detachNewThread {
            var above = 0
            while Date().timeIntervalSince(start) < 5 {
                let numbers = StackedWindow.stack(from: onScreen()).map(\.number)
                if let w = numbers.firstIndex(of: number), let a = numbers.firstIndex(of: anchor), w < a { above += 1 }
                usleep(1000)
            }
            DispatchQueue.main.async {
                look.invalidate()
                CraLog.note("pip order watch \(label): samples=\(samples) absent=\(absent) above=\(above)")
            }
        }
    }

    private static func onScreen() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    }
}
