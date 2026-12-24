import AppKit

// Unrelated sidebar/pop-up drawing dependencies. The card, overlay and their controls are production files.
enum SidebarSymbols {
    static func image(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
    static func addressImage(_ name: String, size: CGFloat) -> NSImage? {
        image(name, size: size)
    }
}
enum SidebarText { static let inset: CGFloat = 0 }
extension NSTextField {
    static func sidebarLabel(size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: size, weight: weight)
        return field
    }
}
enum ExtensionPopupWindow {
    static func closed(by event: NSEvent?) -> Bool { false }
}

enum CraMetrics { static let findBarSize = NSSize(width: 300, height: 38); static let findBarInset: CGFloat = 10 }

// What PeekInWindowHost.swift asks of the app: the setting, off unless a test turns it on (FindBarInWindowHarnessTests),
// the floating sidebar's hosts, and a Peek's card.
enum FloatingSidebarController {
    nonisolated(unsafe) static var inWindow = false
}

/// Drawn over a Peek, as the app's is: what goes in where is by that (InWindowOrder).
final class FloatingSidebarInWindowHost: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.zPosition = 900
    }

    required init?(coder: NSCoder) { nil }
}

final class LittleWindow: NSPanel {
    var host: PeekInWindowHost?
    weak var browserWindow: NSWindow?
}
