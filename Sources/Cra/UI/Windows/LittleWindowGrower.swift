import AppKit
import QuartzCore

/// Draws a Little Window scaled around the pointer while it opens (CraCore LittleWindowGrowth): the window keeps its
/// final frame and the window server draws it smaller, its shadow and traffic lights with it. The private
/// WindowServer symbols are reached with dlsym, as in DrawnWindowShadow and WindowSpaces.
@MainActor
struct LittleWindowGrower {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetTransform = @convention(c) (Int32, UInt32, CGAffineTransform) -> Int32
    private static let calls: (MainConnection, SetTransform)? = {
        let any = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let main = dlsym(any, "CGSMainConnectionID"), let set = dlsym(any, "CGSSetWindowTransform") else { return nil }
        return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(set, to: SetTransform.self))
    }()

    private let window: NSWindow
    private let anchor: CGPoint
    private let set: (CGAffineTransform) -> Bool

    /// The window drawn at the spring's first frame, before it is ordered in, so it never shows at its full size first.
    /// nil where the window server has no such call or doesn't take it: the window then opens at its size, as under
    /// Reduce motion.
    init?(window: NSWindow, pointer: CGPoint) {
        guard let calls = Self.calls, window.windowNumber > 0 else { return nil }
        let connection = calls.0(), id = UInt32(window.windowNumber)
        self.window = window
        anchor = LittleWindowGrowth.anchor(pointer: pointer, in: window.frame)
        set = { calls.1(connection, id, $0) == 0 }
        guard shrink() else { return nil }
    }

    /// The window's frame and the main screen's height are read at each step, on the main thread like every other
    /// reader of them.
    private func draw(_ scale: CGFloat) -> Bool {
        let height = NSScreen.screens.first?.frame.height ?? window.screen?.frame.maxY ?? 0
        return set(LittleWindowGrowth.transform(frame: window.frame, screenHeight: height, anchor: anchor, scale: scale))
    }

    /// The window at the spring's first frame again, and whether the window server took it: ordering the window in can
    /// put its own transform back.
    @discardableResult
    func shrink() -> Bool { draw(LittleWindowGrowth.firstScale) }

    /// Grows the window to its own size and returns once it is there. It holds the main thread for the 0.13 s the
    /// spring takes, as the frame animation it replaces did for its 0.12 s (`setFrame(_:display:animate:)`), so what
    /// follows in `show` (the page's focus, the browser windows going back) finds the window as it did then.
    func grow() {
        shrink()
        window.displayIfNeeded()
        CATransaction.flush()
        let start = CACurrentMediaTime() - LittleWindowGrowth.firstFrame
        var scale = LittleWindowGrowth.firstScale
        while scale < 1, draw(scale) {
            usleep(4000)
            scale = LittleWindowGrowth.scale(at: CACurrentMediaTime() - start)
        }
        if !draw(1) { CraLog.note("little window: the window server did not put the window back at its size") }
    }
}
