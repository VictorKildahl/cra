import CraCore
import Testing

/// New Little Window's shortcut from any app (Arc's "Open Little Arc when I press ⌥⌘N", GitHub #195).
struct GlobalShortcutTests {
    private let optCmdN = KeyChord(key: "n", modifiers: KeyChord.Modifiers([.option, .command]).rawValue)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/195")) func theFirstChordIsTakenWhileTheSettingIsOn() {
        #expect(GlobalShortcut.registrable([optCmdN], enabled: true) == optCmdN)
        #expect(GlobalShortcut.registrable([optCmdN], enabled: false) == nil)
        #expect(GlobalShortcut.registrable([], enabled: true) == nil)
    }

    /// A key without ⌘, ⌃ or ⌥ would stop typing that key in every app.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/195")) func aChordThatTypesIsNeverTakenFromOtherApps() {
        let shiftN = KeyChord(key: "n", modifiers: KeyChord.Modifiers.shift.rawValue)
        let tab = KeyChord(key: KeyChord.tab, modifiers: 0)
        #expect(GlobalShortcut.registrable([shiftN, tab], enabled: true) == nil)
        #expect(GlobalShortcut.registrable([shiftN, optCmdN], enabled: true) == optCmdN)
        let ctrlSpace = KeyChord(key: " ", modifiers: KeyChord.Modifiers.control.rawValue)
        #expect(GlobalShortcut.registrable([ctrlSpace], enabled: true) == ctrlSpace)
    }

    /// Carbon's cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/195")) func modifiersInCarbonBits() {
        #expect(GlobalShortcut.carbonModifiers([.option, .command]) == 0x900)
        #expect(GlobalShortcut.carbonModifiers([.shift, .control]) == 0x1200)
        #expect(GlobalShortcut.carbonModifiers([]) == 0)
    }

    /// A layout that can't type the chord's letter (Russian in the app in front) still registers a key: the
    /// ASCII-capable layout's, as macOS's ⌘ shortcuts use there, or the letter's ANSI place. Cra registered none, so
    /// New Little Window's shortcut did nothing until Cra was in front again (#2128). A layout that types it keeps its key.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2128")) func aLayoutWithoutTheLetterStillGetsAKey() {
        // ANSI N is 45; Dvorak types "n" on the ANSI L key, 37.
        #expect(GlobalShortcut.keyCode(for: "n", onCurrentLayout: nil, onASCIICapableLayout: 45) == 45)
        #expect(GlobalShortcut.keyCode(for: "n", onCurrentLayout: nil, onASCIICapableLayout: 37) == 37)
        #expect(GlobalShortcut.keyCode(for: "n", onCurrentLayout: nil, onASCIICapableLayout: nil) == 45)
        #expect(GlobalShortcut.keyCode(for: "n", onCurrentLayout: 37, onASCIICapableLayout: 45) == 37)
        #expect(GlobalShortcut.keyCode(for: "ß", onCurrentLayout: nil, onASCIICapableLayout: nil) == nil)
    }
}
