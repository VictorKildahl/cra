import AppKit

// A label on whole pixels where macOS doesn't put it there itself (#2374): a real window, SidebarLabel's own file.

class SidebarRowView: NSView {}

private final class Box: NSView {
    private let topDown: Bool
    init(_ frame: NSRect, flipped: Bool) { topDown = flipped; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { topDown }
}

private var passed = 0
private func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    guard condition else { fputs("FAIL line \(line): \(message)\n", stderr); exit(1) }
    passed += 1
}

@MainActor private func bottom(_ v: NSView) -> CGFloat { v.convert(v.bounds, to: nil).minY }

// promise: #2374
@MainActor private func aNameSitsOnAWholePixelOfA1xScreen() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    SidebarLabel.debugScale = 1
    defer { SidebarLabel.debugScale = nil }
    for flipped in [true, false] {
        // A row on a whole point, and one half a point off.
        for rowY: CGFloat in [40, 40.5] {
            let row = Box(NSRect(x: 0, y: rowY, width: 200, height: 40), flipped: flipped)
            window.contentView!.addSubview(row)
            let label = SidebarLabel(labelWithString: "Haus Sepp Gruber")
            row.addSubview(label)
            for y: CGFloat in [11.5, 10.5, 11, 10.25] {
                let asked = NSRect(x: 30, y: y, width: 120, height: 17)
                label.frame = asked
                let was = row.convert(asked, to: nil).minY
                expect(bottom(label) == was.rounded(.down), "flipped \(flipped) row \(rowY) name \(y): bottom \(bottom(label)), asked \(was)")
                expect(label.frame.minX == 30 && label.frame.size == asked.size, "only its height in the row changes")
                // Laid out again, it doesn't creep down.
                label.frame = asked
                label.setFrameSize(asked.size)
                label.viewDidChangeBackingProperties()
                expect(bottom(label) == was.rounded(.down), "laid out again it stays")
            }
            // Its frame set before it has a window, as a new row's is.
            let early = SidebarLabel(labelWithString: "New Tab")
            early.frame = NSRect(x: 30, y: 11.5, width: 120, height: 17)
            row.addSubview(early)
            expect(bottom(early) == bottom(early).rounded(), "a new row's name settles as it gets its window")
            row.removeFromSuperview()
        }
    }
    // Moved to a 2x screen, it goes back to where its row put it.
    let row = Box(NSRect(x: 0, y: 40, width: 200, height: 40), flipped: true)
    window.contentView!.addSubview(row)
    let label = SidebarLabel(labelWithString: "Haus Sepp Gruber")
    row.addSubview(label)
    label.frame = NSRect(x: 30, y: 11.5, width: 120, height: 17)
    expect(label.frame.minY == 12, "on a 1x screen: \(label.frame.minY)")
    SidebarLabel.debugScale = 2
    label.viewDidChangeBackingProperties()
    expect(label.frame.minY == 11.5, "on a 2x screen: \(label.frame.minY)")
}

// promise: #2374
@MainActor private func aNameStaysPutWhereMacOSDrawsItSharp() {
    // This Mac: macOS 26 or a 2x screen. The label is where its row put it.
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 || window.backingScaleFactor >= 2 else { return }
    let row = Box(NSRect(x: 0, y: 40, width: 200, height: 40), flipped: true)
    window.contentView!.addSubview(row)
    let label = SidebarLabel(labelWithString: "Haus Sepp Gruber")
    label.frame = NSRect(x: 30, y: 11.5, width: 120, height: 17)
    row.addSubview(label)
    expect(label.frame.origin == NSPoint(x: 30, y: 11.5), "\(label.frame)")
}

@main
struct SidebarLabelTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        aNameSitsOnAWholePixelOfA1xScreen()
        aNameStaysPutWhereMacOSDrawsItSharp()
        print("SidebarLabelTests: \(passed) checks passed")
    }
}
