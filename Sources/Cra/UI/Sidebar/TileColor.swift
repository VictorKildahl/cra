import SwiftUI
import UniformTypeIdentifiers

/// Tile backgrounds offered in a favorite's "Tile Color" menu.
enum TileColor {
    /// Their names in English: the menu looks each up in Cra's language.
    static let presets: [(name: String, hex: String)] = [
        (L10n.key("White"), "#FFFFFF"), (L10n.key("Light Gray"), "#D9D9DE"), (L10n.key("Graphite"), "#48484A"), (L10n.key("Black"), "#000000"),
        (L10n.key("Red"), "#FF453A"), (L10n.key("Orange"), "#FF9F0A"), (L10n.key("Yellow"), "#FFD60A"), (L10n.key("Green"), "#30D158"),
        (L10n.key("Teal"), "#40C8E0"), (L10n.key("Blue"), "#0A84FF"), (L10n.key("Purple"), "#BF5AF2"), (L10n.key("Pink"), "#FF375F"),
    ]

    /// A 12pt dot for the menu; Default is drawn hollow.
    static func swatch(_ hex: String?) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            if let hex { NSColor(hex: hex).setFill(); path.fill() }
            NSColor.secondaryLabelColor.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
    }
}

/// Routes the shared color panel to whichever favorite asked for it last.
@MainActor
final class TileColorPanel: NSObject {
    static let shared = TileColorPanel()
    private var onChange: ((String) -> Void)?

    func show(_ hex: String?, onChange: @escaping (String) -> Void) {
        let panel = NSColorPanel.shared
        // Detach first so seeding the color doesn't recolor the previous tile.
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        if let hex { panel.color = NSColor(hex: hex) }
        self.onChange = onChange
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let c = panel.color.usingColorSpace(.sRGB) else { return }
        onChange?(String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                         Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())))
    }
}
