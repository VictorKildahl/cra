import AppKit
import SwiftUI

/// Settings ▸ General ▸ Web engine's menu: Chromium or WebKit, each with its logo in front
/// (resources/browsers/engine-chromium.png, Chromium's product_logo_256, and engine-webkit.png, WebKit's own logo from webkit.org).
struct WebEngineMenu: NSViewRepresentable {
    @Binding var engine: PageEngine

    /// The menu's items in order, with what the logo file and the item are called.
    static let items: [(engine: PageEngine, title: String, logo: String)] = [
        (.chromium, "Chromium", "engine-chromium"),
        (.webKit, "WebKit", "engine-webkit"),
    ]

    func makeCoordinator() -> Coordinator { Coordinator($engine) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setAccessibilityLabel(L10n.tr("Web engine"))
        for item in Self.items {
            button.addItem(withTitle: item.title)
            button.lastItem?.representedObject = item.engine.rawValue
            button.lastItem?.image = Self.logo(item.logo)
        }
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = $engine
        button.isEnabled = context.environment.isEnabled
        if let item = button.itemArray.first(where: { ($0.representedObject as? String) == engine.rawValue }) { button.select(item) }
    }

    /// The logo's size, and the room after it: NSPopUpButton puts its title right against an item's image.
    static let logoSide: CGFloat = 16, logoGap: CGFloat = 5

    /// The bundled logo at 16 pt with `logoGap` of clear space after it, drawn from its 256 px file at
    /// the screen's scale so it stays sharp on Retina.
    static func logo(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "browsers"),
              let logo = NSImage(contentsOf: url) else { return nil }
        let image = NSImage(size: NSSize(width: logoSide + logoGap, height: logoSide), flipped: false) { _ in
            logo.draw(in: NSRect(x: 0, y: 0, width: logoSide, height: logoSide))
            return true
        }
        image.accessibilityDescription = name
        return image
    }

    final class Coordinator: NSObject {
        var selection: Binding<PageEngine>
        init(_ selection: Binding<PageEngine>) { self.selection = selection }

        @objc func choose(_ sender: NSPopUpButton) {
            if let raw = sender.selectedItem?.representedObject as? String, let engine = PageEngine(rawValue: raw) {
                selection.wrappedValue = engine
            }
        }
    }
}
