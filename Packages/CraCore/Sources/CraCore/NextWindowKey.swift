import Foundation

/// macOS's "Move focus to next window" key (System Settings ▸ Keyboard ▸ Shortcuts, ⌘` until it's changed), and the
/// same with Shift for the window before. AppKit acts on it once the app has let the key through, so a shortcut of
/// Cra's must not take it first: on a Danish keyboard it is ⌘<, which Cra read as ⌘, and opened Settings (#2530).
public enum NextWindowKey {
    /// The key's entry in com.apple.symbolichotkeys' AppleSymbolicHotKeys.
    static let entry = "27"

    /// Whether a press is that key. `stored` is AppleSymbolicHotKeys as macOS keeps it: no entry for the key until
    /// the user (or a keyboard layout) changes it, so none means ⌘ and the key above Tab.
    public static func matches(keyCode: UInt16, modifiers: UInt, stored: [String: Any]?) -> Bool {
        let four: KeyChord.Modifiers = [.shift, .control, .option, .command]
        let held = KeyChord.Modifiers(rawValue: modifiers).intersection(four)
        var key: UInt16 = 50
        var keys: KeyChord.Modifiers = .command
        if let hotKey = stored?[entry] as? [String: Any] {
            guard (hotKey["enabled"] as? NSNumber)?.boolValue == true else { return false }
            if let value = hotKey["value"] as? [String: Any] {
                guard let parameters = value["parameters"] as? [NSNumber], parameters.count == 3 else { return false }
                key = parameters[1].uint16Value
                keys = KeyChord.Modifiers(rawValue: parameters[2].uintValue).intersection(four)
            }
        }
        return keyCode == key && (held == keys || held.subtracting(.shift) == keys)
    }
}
