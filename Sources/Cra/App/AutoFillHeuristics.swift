import AppKit

/// A plain text field can flash an empty code suggestion over the command bar or a sidebar rename.
/// Opt those fields out when they ask for an editor. The process-wide NSAutoFillHeuristicsEnabled
/// switch also silences fields explicitly marked .oneTimeCode.
@MainActor
enum AutoFillHeuristics {
    // Settings, alerts and sheets can use plain NSWindow instances. Intercept the public
    // field editor entry point once, before any window can request an editor.
    private static let installation: Void = {
        guard let original = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.fieldEditor(_:for:))),
              let replacement = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.craFieldEditor(_:for:))) else {
            UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])
            return
        }
        method_exchangeImplementations(original, replacement)
    }()

    static func install() { _ = installation }

    static func configure(_ object: Any?) {
        guard let field = object as? NSTextField, field.contentType == nil, !(field is NSSecureTextField) else { return }
        field.contentType = NSTextContentType(rawValue: "none")
    }

    static func codeField() -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.contentType = .oneTimeCode
        field.placeholderString = L10n.tr("Verification code")
        field.setAccessibilityLabel(L10n.tr("Verification code"))
        return field
    }
}

private extension NSWindow {
    @objc dynamic func craFieldEditor(_ create: Bool, for object: Any?) -> NSText? {
        AutoFillHeuristics.configure(object)
        return craFieldEditor(create, for: object)
    }
}
