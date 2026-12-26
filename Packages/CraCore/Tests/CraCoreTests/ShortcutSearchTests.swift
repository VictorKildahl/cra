import CraCore
import Testing

/// Arc's Settings ▸ Shortcuts field ("Type a feature name or shortcut (like “Command E”)"): "command e" found
/// Open Extensions, whose key is ⌘E (Arc 1.172.2, 11 Nov 2026).
struct ShortcutSearchTests {
    static let cmd = KeyChord.Modifiers.command.rawValue
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let option = KeyChord.Modifiers.option.rawValue
    static let control = KeyChord.Modifiers.control.rawValue
    static let openExtensions = [KeyChord(key: "e", modifiers: cmd)]

    static func matches(_ q: String, _ name: String = "Open Extensions", _ keys: [KeyChord] = openExtensions) -> Bool {
        ShortcutSearch.matches(q, name: name, shortcuts: keys)
    }

    @Test func theKeysTypedAsWordsFindTheAction() {
        #expect(Self.matches("command e"))
        #expect(Self.matches("Command E"))
        #expect(Self.matches("cmd e"))
        #expect(Self.matches("cmd+e"))
        #expect(Self.matches("⌘E"))
        #expect(Self.matches("⌘ e"))
    }

    @Test func theModifiersHaveToBeTheSameOnesNotJustPartOfThem() {
        #expect(!Self.matches("shift command e"))
        #expect(!Self.matches("e", "Cast", Self.openExtensions), "a bare key isn't the chord ⌘E")
        #expect(!Self.matches("command r"))
        #expect(Self.matches("shift command e", "X", [KeyChord(key: "e", modifiers: Self.cmd | Self.shift)]))
        #expect(Self.matches("control option command n", "X", [KeyChord(key: "n", modifiers: Self.cmd | Self.option | Self.control)]))
        #expect(Self.matches("alt command n", "X", [KeyChord(key: "n", modifiers: Self.cmd | Self.option)]))
    }

    @Test func namedKeysAreFoundByTheirNames() {
        #expect(Self.matches("control tab", "Tab Switcher", [KeyChord(key: KeyChord.tab, modifiers: Self.control)]))
        #expect(Self.matches("command left", "Go Back", [KeyChord(key: KeyChord.left, modifiers: Self.cmd)]))
        #expect(Self.matches("shift command delete", "Clear Browsing Data…", [KeyChord(key: KeyChord.delete, modifiers: Self.cmd | Self.shift)]))
        #expect(Self.matches("command backspace", "Clear Browsing Data…", [KeyChord(key: KeyChord.delete, modifiers: Self.cmd)]))
    }

    @Test func escapeIsFoundByEscOrEscape() {
        let taskManager = [KeyChord(key: KeyChord.escape, modifiers: Self.shift)]
        #expect(Self.matches("shift esc", "Open Task Manager", taskManager))
        #expect(Self.matches("shift escape", "Open Task Manager", taskManager))
        #expect(Self.matches("Shift Escape", "Open Task Manager", taskManager))
        #expect(Self.matches("shift+esc", "Open Task Manager", taskManager))
        #expect(Self.matches("shift + escape", "Open Task Manager", taskManager))
        #expect(Self.matches("⇧esc", "Open Task Manager", taskManager))
        #expect(Self.matches("⇧escape", "Open Task Manager", taskManager))
        #expect(Self.matches("esc shift", "Open Task Manager", taskManager))
        #expect(!Self.matches("command escape", "Open Task Manager", taskManager))
        #expect(!Self.matches("esc", "Open Task Manager", taskManager), "a bare key isn't the chord ⇧⎋")
        #expect(!Self.matches("escape", "Open Task Manager", taskManager))
    }

    @Test func forwardDeleteIsFoundAsOneOrTwoWords() {
        let shifted = [KeyChord(key: KeyChord.forwardDelete, modifiers: Self.cmd | Self.shift)]
        let plain = [KeyChord(key: KeyChord.forwardDelete, modifiers: Self.cmd)]
        let backspace = [KeyChord(key: KeyChord.delete, modifiers: Self.cmd)]
        #expect(Self.matches("shift command forwarddelete", "X", shifted))
        #expect(Self.matches("shift command forward delete", "X", shifted))
        #expect(Self.matches("⇧⌘forward delete", "X", shifted))
        #expect(Self.matches("Command Forward Delete", "X", plain))
        #expect(Self.matches("cmd+forwarddelete", "X", plain))
        #expect(Self.matches("cmd+forward delete", "X", plain))
        #expect(Self.matches("⌘forwarddelete", "X", plain))
        #expect(Self.matches("⌘forward delete", "X", plain))
        #expect(Self.matches("forward+delete+cmd", "X", plain))
        #expect(Self.matches("forward delete command", "X", plain))
        #expect(Self.matches("command forward  delete", "X", plain))
        #expect(Self.matches("command forward + delete", "X", plain))
        #expect(Self.matches("command forward++delete", "X", plain))
        #expect(Self.matches("command forward delete shift", "X", shifted))
        #expect(!Self.matches("command delete", "X", plain), "delete stays backspace, not forward delete")
        #expect(!Self.matches("command backspace", "X", plain))
        #expect(!Self.matches("command forwarddelete", "X", backspace))
        #expect(!Self.matches("command forward delete", "X", backspace))
        #expect(!Self.matches("command forward", "X", plain))
        #expect(!Self.matches("command forward x", "X", plain))
        #expect(!Self.matches("command forward delete x", "X", plain))
        #expect(!Self.matches("command forward forward delete", "X", plain))
        #expect(!Self.matches("command forward delete delete", "X", plain))
        #expect(!Self.matches("command delete forward", "X", plain))
        #expect(!Self.matches("shift command forward delete", "X", plain))
        #expect(!Self.matches("command forward delete", "X", shifted))
        #expect(!Self.matches("forwarddelete", "X", plain), "a bare key isn't the chord ⌘⌦")
        #expect(!Self.matches("forward delete", "X", plain))
        #expect(!Self.matches("forward", "X", plain))
    }

    @Test func theNameStillMatchesAsBefore() {
        #expect(Self.matches("extensions"))
        #expect(Self.matches("OPEN ext"))
        #expect(!Self.matches("downloads"))
        #expect(Self.matches("", "Anything", []), "an empty field lists everything")
        #expect(Self.matches("   ", "Anything", []))
    }

    @Test func anActionWithoutAKeyIsOnlyFoundByName() {
        #expect(!Self.matches("command e", "Cast", []))
        #expect(Self.matches("cast", "Cast", []))
    }
}
