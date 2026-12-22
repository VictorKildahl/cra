import AppKit
import CraCore

/// Cra's side of the pinch helper (Sources/CraPinchHelper, PictureInPicturePinchTurn, #2400): it runs while a video is in
/// Picture in Picture.
@MainActor
final class PictureInPicturePinchHelper {
    static let shared = PictureInPicturePinchHelper()

    /// A step of a pinch macOS sent the helper, the pointer in screen coordinates.
    var magnified: ((_ phase: NSEvent.Phase, _ magnification: CGFloat, _ point: NSPoint) -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private var lastTouch: TimeInterval = 0

    private init() {}

    func isHelper(_ pid: pid_t) -> Bool { process?.processIdentifier == pid }

    func start() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CraPinchHelper.app/Contents/MacOS/CraPinchHelper")
        // A test copy behind the user's apps never takes the front.
        guard process == nil, !HitchMonitor.background, FileManager.default.isExecutableFile(atPath: url.path) else { return }
        let p = Process(), toHelper = Pipe(), fromHelper = Pipe()
        p.executableURL = url
        p.standardInput = toHelper
        p.standardOutput = fromHelper
        // Writing to a helper that died is an error to ignore, not a signal that ends Cra.
        _ = fcntl(toHelper.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        p.terminationHandler = { p in
            Task { @MainActor in PictureInPicturePinchHelper.shared.ended(p) }
        }
        do { try p.run() } catch { return CraLog.note("pip: the pinch helper didn't start: \(error)") }
        process = p
        input = toHelper.fileHandleForWriting
        let output = fromHelper.fileHandleForReading
        Thread.detachNewThread {
            var pending = Data()
            while case let data = output.availableData, !data.isEmpty {
                pending.append(data)
                while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                    let text = String(decoding: pending[..<end], as: UTF8.self)
                    pending = Data(pending[(end + 1)...])
                    guard case .magnify(let phase, let by, let at) = PictureInPicturePinchLine(text) else { continue }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { PictureInPicturePinchHelper.shared.magnified?(NSEvent.Phase(rawValue: phase), by, at) }
                    }
                }
            }
        }
    }

    /// No video is in Picture in Picture: the end of its input ends the helper.
    func stop() {
        try? input?.close()
        input = nil
        process = nil
    }

    /// Two fingers are on the video's window, at `frame`, with another app in front.
    func touched(_ frame: NSRect) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let input, now - lastTouch > 0.05 else { return }
        lastTouch = now
        try? input.write(contentsOf: Data((PictureInPicturePinchLine.touch(frame).text + "\n").utf8))
    }

    private func ended(_ p: Process) {
        guard p === process else { return }
        CraLog.note("pip: the pinch helper ended (\(p.terminationStatus))")
        stop()
    }
}
