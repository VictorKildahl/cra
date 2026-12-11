import Foundation

/// macOS's AutoFill heuristics stay out of Cra's own text fields. On macOS 26 a plain NSTextField that becomes first
/// responder (the command bar on ⌘T or ⌘L, a rename in the sidebar) is asked whether it wants a one-time code
/// delivered by Messages or Mail, and AppKit orders in an empty rounded panel at the caret that it takes away again a
/// frame later: a box flashing over the command bar. None of Cra's fields is a sign-in form (a page's passwords and
/// codes are Chromium's own), so the app turns the heuristics off before any window exists. A user's own
/// `defaults write` of the key still wins over this registration.
enum AutoFillHeuristics {
    static let defaultsKey = "NSAutoFillHeuristicsEnabled"

    static func turnOff(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [defaultsKey: false])
    }
}
