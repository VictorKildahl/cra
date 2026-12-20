import Foundation

/// A shortcut that works while another app is in front: Arc's "Open Little Arc when I press ⌥⌘N"
/// (globalLittleBrowserHotkeyEnabled, GitHub #195). macOS takes it from every app, so only a chord
/// with ⌘, ⌃ or ⌥ qualifies: a lone key or ⇧ and a key would stop that key typing anywhere.
public enum GlobalShortcut {
    /// Carbon's modifier bits for RegisterEventHotKey (cmdKey, shiftKey, optionKey, controlKey).
    public static let carbonCommand: UInt32 = 1 << 8
    public static let carbonShift: UInt32 = 1 << 9
    public static let carbonOption: UInt32 = 1 << 11
    public static let carbonControl: UInt32 = 1 << 12

    /// The chord to register, or nil when there is none to take from other apps.
    public static func registrable(_ chords: [KeyChord], enabled: Bool) -> KeyChord? {
        guard enabled else { return nil }
        return chords.first { chord in
            !chord.key.isEmpty && !chord.keys.intersection([.command, .control, .option]).isEmpty
        }
    }

    /// The key (virtual key code) to register for the chord's `key`: the one that types it on the current layout, so a
    /// Dvorak "n" is Dvorak's key. A layout that can't type it (Russian, Ukrainian, Greek and Hebrew have no "n") takes
    /// the key that types it on the ASCII-capable layout, the one macOS's own ⌘ shortcuts use there, or its ANSI place.
    /// Cra registered no key then: the shortcut is re-registered whenever any app switches layouts, so a Cyrillic layout
    /// in the app in front left it dead until Cra was in front again (#2128).
    public static func keyCode(for key: String, onCurrentLayout: UInt32?, onASCIICapableLayout: UInt32?) -> UInt32? {
        onCurrentLayout ?? onASCIICapableLayout ?? KeyChord.letterKeyCode[key].map(UInt32.init)
    }

    /// NSEvent-style modifier bits (KeyChord.Modifiers) as Carbon's.
    public static func carbonModifiers(_ modifiers: KeyChord.Modifiers) -> UInt32 {
        var out: UInt32 = 0
        if modifiers.contains(.command) { out |= carbonCommand }
        if modifiers.contains(.shift) { out |= carbonShift }
        if modifiers.contains(.option) { out |= carbonOption }
        if modifiers.contains(.control) { out |= carbonControl }
        return out
    }
}
