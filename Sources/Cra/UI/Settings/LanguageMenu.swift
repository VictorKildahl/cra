import AppKit
import SwiftUI

/// Settings ▸ General ▸ Language (#2539): the Mac's language, or one Cra is translated to, each named in itself.
/// Cra's text is made once at launch, so General shows Restart Cra beside the menu after a pick.
struct LanguageMenu: NSViewRepresentable {
    @Binding var language: String?

    func makeCoordinator() -> Coordinator { Coordinator($language) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setAccessibilityLabel(L10n.tr("Language"))
        button.addItem(withTitle: L10n.tr("Same as Mac"))
        button.menu?.addItem(.separator())
        for choice in CraLocalization.choices {
            button.addItem(withTitle: choice.name)
            button.lastItem?.representedObject = choice.code
        }
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = $language
        button.isEnabled = context.environment.isEnabled
        // A language that no longer ships starts Cra as the Mac's would, and the menu says so.
        button.select(button.itemArray.first { language != nil && ($0.representedObject as? String) == language } ?? button.item(at: 0))
    }

    final class Coordinator: NSObject {
        var selection: Binding<String?>
        init(_ selection: Binding<String?>) { self.selection = selection }

        @objc func choose(_ sender: NSPopUpButton) { selection.wrappedValue = sender.selectedItem?.representedObject as? String }
    }
}
