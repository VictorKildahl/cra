import AppKit

// The offscreen window never enters Mission Control.
enum MainWindowController { static func missionControlShowing() -> Bool { false } }
enum CraLog { static func note(_ line: String) {} }

private final class ShadowWindow: NSWindow {
    var scale: CGFloat = 1
    override var backingScaleFactor: CGFloat { scale }
}

@main
enum DrawnWindowShadowTests {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = ShadowWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        let shadow = DrawnWindowShadow(owner: window)
        for scale in [1, 2] {
            window.scale = CGFloat(scale)
            for active in [true, false] {
                // Change only appearance, then return to the first cached image.
                for dark in [true, false, true] {
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    shadow.show(active: active)
                    guard let panel = NSApp.windows.first(where: { $0 is DrawnShadowPanel }),
                          let contents = panel.contentView?.layer?.sublayers?.first?.contents,
                          let look = shadow.look else { fatalError("Missing shadow tile") }
                    let tile = NSBitmapImageRep(cgImage: contents as! CGImage)
                    let left = Int(look.left) * scale, top = Int(look.top) * scale
                    let right = tile.pixelsWide - Int(look.right) * scale - 1
                    let bottom = tile.pixelsHigh - Int(look.bottom) * scale - 1
                    func alpha(_ x: Int, _ y: Int) -> Int {
                        Int((tile.colorAt(x: x, y: y)!.alphaComponent * 255).rounded())
                    }
                    let state = "\(scale)× dark=\(dark) active=\(active)"
                    // Left midpoint, from the window outwards. AppKit, macOS 27.3.1.
                    let band = (0...3).map { alpha(left - $0, (top + bottom + 1) / 2) }
                    let light = scale == 1 ? (active ? 81 : 59) : (active ? 96 : 74)
                    let edge = dark ? (active ? 243 : 221) : light
                    precondition(band[0] == 0 && abs(band[1] - edge) <= 8 && band[2] - band[3] < 12,
                                 "\(state) expected one outside pixel near \(edge), got \(band)")

                    // On the 16 pt curve, sample the partial cutout in Light and the outer bend in Dark.
                    let dx = dark ? (scale == 1 ? 5 : 13) : (scale == 1 ? 14 : 24)
                    let dy = dark ? 2 * scale : scale - 1
                    for x in [left + dx, right - dx] {
                        for y in [top + dy, bottom - dy] {
                            let a = alpha(x, y)
                            precondition(dark ? a > 90 : a < 65, "\(state) shadow corner at \(x),\(y) has alpha \(a)")
                        }
                    }
                }
            }
        }
        print("Drawn window shadow: Light and Dark, key and non-key, 1× and 2× passed")
    }
}
