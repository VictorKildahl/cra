/// A keyboard shortcut as keybindings.json stores it: `key` is the lowercase character or a
/// special key (`tab`, `left`...), `modifiers` the device-independent modifier bits of
/// AppKit's NSEvent.ModifierFlags. The app reads events into it (Shortcut in KeyBindings.swift).
public struct KeyChord: Codable, Hashable {
    public var key: String
    public var modifiers: UInt

    public init(key: String, modifiers: UInt) {
        self.key = key
        self.modifiers = modifiers
    }

    /// NSEvent.ModifierFlags' bits for the four keys a shortcut can hold.
    public struct Modifiers: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let shift = Modifiers(rawValue: 1 << 17)
        public static let control = Modifiers(rawValue: 1 << 18)
        public static let option = Modifiers(rawValue: 1 << 19)
        public static let command = Modifiers(rawValue: 1 << 20)
    }

    public var keys: Modifiers { Modifiers(rawValue: modifiers) }

    private func matchesModifiers(_ held: Modifiers) -> Bool {
        let four: Modifiers = [.shift, .control, .option, .command]
        return held.intersection(four) == keys.intersection(four)
    }

    /// Menu items can spell Shift with a capital letter and use the shifted character
    /// where a recording stores the base key. Ignore flags like the keypad bit on arrows.
    public func matchesMenuEquivalent(_ equivalent: String, modifiers: UInt) -> Bool {
        let lower = equivalent.lowercased()
        guard !lower.isEmpty, (Self.unshift[lower] ?? lower) == key else { return false }
        var held = Modifiers(rawValue: modifiers)
        if equivalent != lower { held.insert(.shift) }
        return matchesModifiers(held)
    }

    /// Return or the keypad's Enter (key codes 36, 76) with ⌘ and no other modifier: the command
    /// bar opens the row in a background tab (Arc, GitHub #85). A text field has no key binding
    /// for it and reports noop:, so the bar reads the event with this.
    public static func isCommandReturn(keyCode: UInt16, modifiers: UInt) -> Bool {
        [36, 76].contains(keyCode) && Modifiers(rawValue: modifiers).intersection([.shift, .control, .option, .command]) == .command
    }

    // MARK: Matching a key press

    /// What a key press gives to match against: AppKit's charactersIgnoringModifiers, the
    /// key's virtual key code and its device-independent modifier bits.
    public struct Press: Hashable {
        public var characters: String
        public var keyCode: UInt16
        public var modifiers: UInt

        public init(characters: String, keyCode: UInt16, modifiers: UInt) {
            self.characters = characters
            self.keyCode = keyCode
            self.modifiers = modifiers
        }

        /// The key as a chord stores it: lowercase, with Shift's character turned back into
        /// the key's own ("{" is "["), Shift-Tab's backtab as Tab and the Delete key's U+007F
        /// as `delete`.
        public var key: String {
            let lower = characters.lowercased()
            return KeyChord.unshift[lower] ?? lower
        }

        public var recordedKey: String {
            if Modifiers(rawValue: modifiers).contains(.shift), let digit = KeyChord.digitKeyCode[keyCode] {
                return digit
            }
            return key
        }
    }

    /// The digit row's virtual key codes (the same on ANSI and ISO keyboards).
    static let digitKeyCode: [UInt16: String] = [
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
    ]

    /// Where each Latin letter sits on an ANSI (QWERTY) keyboard: virtual key codes are places, not characters.
    static let letterKeyCode: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]

    static let unshift: [String: String] = [
        "\u{19}": tab, "\u{7F}": delete, "{": "[", "}": "]", "<": ",", ">": ".", "?": "/", "+": "=", "_": "-",
        "~": "`", ":": ";", "\"": "'", "|": "\\",
    ]

    /// Where each punctuation key sits on an ANSI keyboard (virtual key codes). On layouts that
    /// can't type the character without ⌥ (Danish and German "[" is ⌥8) the shortcut takes the
    /// key in that place instead, as Arc and Chrome do for ⌘[ and ⌘].
    static let ansiKeyCode: [String: UInt16] = [
        "[": 33, "]": 30, "=": 24, "-": 27, ",": 43, ".": 47, "/": 44, ";": 41, "'": 39, "`": 50, "\\": 42,
    ]

    /// How a press matches this chord: by the character it types, or by the key's place when
    /// the layout can't type the chord's character (`typable` says what the layout types
    /// without ⌥, on its own or with Shift). Nil when it doesn't match. Caps Lock and the
    /// function-key bit don't count.
    public func match(_ press: Press, typable: (String) -> Bool) -> Match? {
        guard matchesModifiers(Modifiers(rawValue: press.modifiers)),
              !press.characters.isEmpty else { return nil }
        if press.key == key { return .character }
        // Turkish Q types "-" on the ANSI "=" key, and "=" itself as ⇧0: matching "=" by place
        // turned ⌘- into Zoom In (GitHub #212).
        if let code = Self.ansiKeyCode[key], press.keyCode == code, !typable(key) { return .position }
        // Hebrew, Russian, Greek and Arabic type their own letters on the letter keys; their ⌘ layer is QWERTY, and
        // the menu bar, Arc and Chrome take a letter's shortcut from the key in its QWERTY place (GitHub #2135).
        if let code = Self.letterKeyCode[key], press.keyCode == code, !typable(key) { return .position }
        // ⇧ on the digit row types "!", "@", "\"" and so on, which differ by layout: a chord of
        // ⇧ and a digit (Arc's ⌃⇧1, Switch to Split View 1) takes the key in that digit's place.
        if keys.contains(.shift), Self.digitKeyCode[press.keyCode] == key { return .position }
        return nil
    }

    public enum Match: Comparable { case character, position }

    /// The first entry with a chord the press types; failing that, the first one a key matches
    /// by place. A character match anywhere wins over a place match earlier in the list.
    public static func first<T>(in entries: [T], chords: (T) -> [KeyChord], press: Press,
                                typable: (String) -> Bool) -> T? {
        var byPlace: T?
        for entry in entries {
            let matches = chords(entry).compactMap { $0.match(press, typable: typable) }
            if matches.contains(.character) { return entry }
            if byPlace == nil, !matches.isEmpty { byPlace = entry }
        }
        return byPlace
    }

    /// Every entry matching `press` in the winning tier: all character matches when any entry
    /// matches by character, else all place matches, in list order (`first` returns its first).
    public static func matches<T>(in entries: [T], chords: (T) -> [KeyChord], press: Press,
                                  typable: (String) -> Bool) -> [T] {
        var byCharacter: [T] = []
        var byPlace: [T] = []
        for entry in entries {
            let hits = chords(entry).compactMap { $0.match(press, typable: typable) }
            if hits.contains(.character) {
                byCharacter.append(entry)
            } else if !hits.isEmpty {
                byPlace.append(entry)
            }
        }
        return byCharacter.isEmpty ? byPlace : byCharacter
    }

    public static let tab = "\t"
    // AppKit's function-key characters (NSLeftArrowFunctionKey...).
    public static let left = "\u{F702}"
    public static let right = "\u{F703}"
    public static let up = "\u{F700}"
    public static let down = "\u{F701}"
    /// The Delete key as a menu's key equivalent wants it (NSBackspaceCharacter), shown ⌫.
    /// Its key events carry U+007F, which the app reads as this.
    public static let delete = "\u{8}"
    /// The forward Delete key (NSDeleteFunctionKey), shown ⌦ in menus and key caps.
    public static let forwardDelete = "\u{F728}"
    /// F12 (NSF12FunctionKey): Arc's second Developer Tools key.
    public static let f12 = "\u{F70F}"
    /// The space bar: Arc's Reveal Current Tab is ⌃Space, shown ⌃⎵.
    public static let space = " "
    /// The Escape key (NSEvent's U+001B), shown ⎋: with a modifier it can be a shortcut, ⇧⎋ for the Task Manager (#855).
    public static let escape = "\u{1B}"

    /// What a key press does while Settings ▸ Shortcuts records one. Plain Esc stops recording;
    /// Esc with a modifier records. Plain ⌫/⌦ or ⇧ alone clear; with ⌘, ⌃ or ⌥ they record.
    public enum RecordingStep: Equatable { case cancel, clear, record }

    /// ⌫/⌦ clear unless ⌘, ⌃ or ⌥ is held; ⇧ alone still clears.
    public static func recordingStep(keyCode: UInt16, modifiers: UInt) -> RecordingStep {
        let held = Modifiers(rawValue: modifiers).intersection([.shift, .control, .option, .command])
        if keyCode == 53 { return held.isEmpty ? .cancel : .record }
        if keyCode == 51 || keyCode == 117 {
            return held.intersection([.command, .control, .option]).isEmpty ? .clear : .record
        }
        return .record
    }

    /// Whether a recorded key can be a shortcut: a special key (Tab, the arrows, a function key) or Esc with any
    /// modifier, else a key with ⌘, ⌃ or ⌥ (a bare letter, or one with only ⇧, is typing).
    public static func isRecordable(key: String, modifiers: UInt) -> Bool {
        let held = Modifiers(rawValue: modifiers).intersection([.shift, .control, .option, .command])
        if key == escape { return !held.isEmpty }
        let special = [tab, left, right, up, down].contains(key) || (key.unicodeScalars.first.map { $0.value >= 0xF704 && $0.value <= 0xF71F } ?? false)
        return special || !held.intersection([.command, .control, .option]).isEmpty
    }

    /// How menus and the command bar show it: ⌃⌥⇧⌘ in Apple's order, then the key.
    public var display: String { caps.joined() }

    /// The modifiers' glyphs in Apple's order: ⌃⌥⇧⌘.
    public static func modifierCaps(_ modifiers: UInt) -> [String] {
        let held = Modifiers(rawValue: modifiers)
        let all: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return all.filter { held.contains($0.0) }.map(\.1)
    }

    /// One glyph per key, as a tooltip's key caps show them: ⌃3 is ["⌃", "3"].
    public var caps: [String] {
        var s = Self.modifierCaps(modifiers)
        switch key {
        case Self.tab: s.append("⇥")
        case Self.left: s.append("←")
        case Self.right: s.append("→")
        case Self.up: s.append("↑")
        case Self.down: s.append("↓")
        case Self.delete: s.append("⌫")
        case Self.forwardDelete: s.append("⌦")
        case Self.f12: s.append("F12")
        case Self.space: s.append("⎵")
        case Self.escape: s.append("⎋")
        default: s.append(key.uppercased())
        }
        return s
    }
}
