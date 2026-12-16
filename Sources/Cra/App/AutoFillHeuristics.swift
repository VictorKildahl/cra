import AppKit

/// A plain text field can flash an empty code suggestion over the command bar or a sidebar rename.
/// Opt those fields out when they ask for an editor. The process-wide NSAutoFillHeuristicsEnabled
/// switch also silences fields explicitly marked .oneTimeCode.
@MainActor
enum AutoFillHeuristics {
    static func configure(_ object: Any?) {
        guard let field = object as? NSTextField, field.contentType == nil, !(field is NSSecureTextField) else { return }
        field.contentType = NSTextContentType(rawValue: "none")
    }

    static func codeField() -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.contentType = .oneTimeCode
        field.placeholderString = "Verification code"
        field.setAccessibilityLabel("Verification code")
        return field
    }
}
