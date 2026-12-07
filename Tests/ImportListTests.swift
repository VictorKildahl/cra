import AppKit
import SwiftUI

/// The import window's scrolling lists (ImportList) drawn off screen. Their first row starts at
/// `ImportMetrics.listTop`, below the soft top edge, so it shows at full strength: the spaces,
/// extensions and profile lists once started 8 pt higher, under the fade, and their first row
/// looked dimmed (#1329).
@main
enum ImportListTests {
    private static var checks = 0

    static func expect(_ ok: Bool, _ message: String) {
        checks += 1
        if !ok { FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!); exit(1) }
    }

    /// RGBA pixels of one red 40 pt row in a list with `bottom` room, on white, at 2x; the
    /// window's size in points.
    @MainActor static func draw(bottom: CGFloat) -> (bytes: [UInt8], width: Int, height: Int) {
        let size = CGSize(width: ImportMetrics.columnWidth, height: 544)
        let root = ZStack(alignment: .topLeading) {
            Color.white
            ImportList(bottom: bottom) { Color.red.frame(height: 40) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let w = Int(size.width * 2), h = Int(size.height * 2)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: w * 4, bitsPerPixel: 32)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return (Array(UnsafeBufferPointer(start: rep.bitmapData!, count: w * h * 4)), w, h)
    }

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        for bottom: CGFloat in [8, 12] {  // the browser and pin grids, then the row lists
            let (bytes, w, h) = draw(bottom: bottom)
            let x = w / 2
            /// How far a pixel in the middle column is from white: 0 white, more the redder.
            func red(_ y: Int) -> Int { 255 - Int(bytes[(y * w + x) * 4 + 1]) }
            let top = (0..<h).first { red($0) > 0 } ?? -1
            expect(top >= 0, "bottom \(bottom): the row drew")
            // In points, top edge first pixel row: listTop at 2x.
            expect(top == Int(ImportMetrics.listTop * 2),
                   "bottom \(bottom): the first row starts at listTop \(ImportMetrics.listTop) pt, below the fade (got \(Double(top) / 2) pt)")
            let full = red(top + 40)  // the row's middle, well clear of both fades
            expect(abs(red(top) - full) <= 2 && abs(red(top + 1) - full) <= 2,
                   "bottom \(bottom): the first row's top edge is as strong as its middle, not dimmed by the fade (got \(red(top)), \(red(top + 1)) for \(full))")
            expect(abs(red(top + 79) - full) <= 2 && red(top + 80) == 0, "bottom \(bottom): the whole 40 pt row shows, then white")
        }

        print("Import lists: \(checks) checks passed")
    }
}
