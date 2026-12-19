import Foundation

/// ⌘. is Cocoa's Cancel, and Chrome hands a page's ⌘. back to Cra as a plain Esc, before the page and after it (#1955).
/// Taken as it came, it was Esc everywhere: the window's full screen took it for Exit and showed "⎋ again to exit
/// fullscreen", and a shortcut the user put on ⌘. (Next Recent Tab) never ran over a page. The last key the browser
/// window saw go down tells them apart: Chrome's Esc comes a moment after its ⌘., a real Esc after itself.
public enum CommandPeriodKey {
    /// How long after ⌘. went down its Esc can come from the page.
    public static let window: TimeInterval = 2

    /// Whether `fromPage`, the key Chrome reports, is the Esc it made of `pressed`, the last key the app saw go down,
    /// `pressedAgo` seconds ago: ⌘ with ".", by character, whatever key types it on the layout.
    public static func isItsEscape(fromPage: KeyChord.Press, pressed: KeyChord.Press?, pressedAgo: TimeInterval) -> Bool {
        let held: KeyChord.Modifiers = [.shift, .control, .option, .command]
        guard let pressed, fromPage.keyCode == 53, pressedAgo >= 0, pressedAgo <= window,
              KeyChord.Modifiers(rawValue: fromPage.modifiers).intersection(held).isEmpty else { return false }
        return pressed.characters == "." && KeyChord.Modifiers(rawValue: pressed.modifiers).contains(.command)
    }
}
