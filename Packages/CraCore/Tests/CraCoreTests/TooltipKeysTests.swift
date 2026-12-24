@testable import CraCore
import CoreGraphics
import Testing

/// A tooltip's key caps go down with the keys, and its shortcut sends it away, as Arc's (GitHub #2154).
struct TooltipKeysTests {
    private static let shift = KeyChord.Modifiers.shift.rawValue
    private static let command = KeyChord.Modifiers.command.rawValue
    private static let copyURL = ["⇧", "⌘", "C"]

    private func press(_ characters: String, _ keyCode: UInt16, _ modifiers: UInt) -> KeyChord.Press {
        KeyChord.Press(characters: characters, keyCode: keyCode, modifiers: modifiers)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func aCapIsDownWhileItsModifierIsHeld() {
        var keys = TooltipKeys(caps: Self.copyURL)
        #expect(keys.down == [false, false, false])
        keys.hold(modifiers: Self.command)
        #expect(keys.down == [false, true, false])
        keys.hold(modifiers: Self.command | Self.shift)
        #expect(keys.down == [true, true, false])
        keys.hold(modifiers: Self.shift)
        #expect(keys.down == [true, false, false])
        keys.hold(modifiers: 0)
        #expect(keys.down == [false, false, false])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func keysHeldAsTheTipShowsAreDownAtOnce() {
        #expect(TooltipKeys(caps: Self.copyURL, modifiers: Self.command).down == [false, true, false])
        // Caps Lock, the function-key bit and a modifier the shortcut doesn't have press no cap.
        #expect(TooltipKeys(caps: Self.copyURL, modifiers: 0x10000 | 0x800000 | KeyChord.Modifiers.option.rawValue).down == [false, false, false])
        #expect(TooltipKeys(caps: [], modifiers: Self.command).down.isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func theShortcutPressesEveryCapAndFires() {
        var keys = TooltipKeys(caps: Self.copyURL, modifiers: Self.command | Self.shift)
        #expect(keys.press(press("C", 8, Self.command | Self.shift)) { _ in true })
        #expect(keys.fired && keys.down == [true, true, true])
        // Letting go of ⌘ and ⇧ as the tip leaves: the letter's cap stays down.
        keys.hold(modifiers: 0)
        #expect(keys.fired && keys.down == [false, false, true])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func anotherKeyIsNotTheShortcut() {
        var keys = TooltipKeys(caps: Self.copyURL, modifiers: Self.command)
        for other in [press("c", 8, Self.command), press("v", 9, Self.command | Self.shift), press("c", 8, 0)] {
            #expect(!keys.press(other) { _ in true })
        }
        #expect(!keys.fired && keys.down == [false, true, false])
        var none = TooltipKeys(caps: [])
        #expect(!none.press(press("c", 8, Self.command)) { _ in true })
    }

    /// The same rules as the shortcuts themselves: ⇧2 types "@" or "\"", and Hebrew types its own letter on C.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func theKeyIsMatchedByPlaceWhereTheLayoutNeedsIt() {
        var capture = TooltipKeys(caps: ["⇧", "⌘", "2"])
        #expect(capture.press(press("@", 19, Self.command | Self.shift)) { _ in true })
        var hebrew = TooltipKeys(caps: Self.copyURL)
        #expect(hebrew.press(press("ב", 8, Self.command | Self.shift)) { _ in false })
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func theFaceSinksOntoItsEdge() {
        let up = TooltipKeys.face(side: 19, down: false), down = TooltipKeys.face(side: 19, down: true)
        #expect(up == CGRect(x: 1, y: 2.5, width: 17, height: 15.5))
        #expect(down == CGRect(x: 1, y: 1, width: 17, height: 17))
        #expect(up.maxY == down.maxY, "the top stays")
        #expect(up.midY - down.midY == 0.75, "the glyph sinks")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func aCapTakesATenthOfASecondDown() {
        #expect(TooltipKeys.sink == 0.1)
        #expect(TooltipKeys.sink < TooltipKeys.firedStay, "all down before the tip fades")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"))
    func aTipWhoseShortcutWasTypedWaitsForThePointerToComeBack() {
        final class Control {}
        let button = Control(), row = Control()
        let b = ObjectIdentifier(button), r = ObjectIdentifier(row)
        var visit = TooltipVisit()
        #expect(visit.mayShow(b))
        visit.shortcutTyped(over: b)
        #expect(!visit.mayShow(b) && visit.mayShow(r), "only that control's")
        visit.pointer(on: [r, b])
        visit.pointerLeft(r)
        #expect(!visit.mayShow(b), "the pointer is still on it")
        visit.pointerLeft(b)
        #expect(visit.mayShow(b))
        visit.shortcutTyped(over: b)
        visit.pointer(on: [r])
        #expect(visit.mayShow(b), "it left without an exit")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2154"), arguments: [
        KeyChord(key: "c", modifiers: command | shift), KeyChord(key: "3", modifiers: KeyChord.Modifiers.control.rawValue),
        KeyChord(key: KeyChord.left, modifiers: command), KeyChord(key: KeyChord.delete, modifiers: command | shift),
        KeyChord(key: KeyChord.tab, modifiers: KeyChord.Modifiers.control.rawValue), KeyChord(key: KeyChord.f12, modifiers: 0),
        KeyChord(key: KeyChord.space, modifiers: KeyChord.Modifiers.control.rawValue), KeyChord(key: "[", modifiers: command),
    ])
    func capsReadBackAsTheirChord(chord: KeyChord) {
        #expect(KeyChord(caps: chord.caps) == chord)
    }

    @Test func capsWithoutAKeyAreNoChord() {
        #expect(KeyChord(caps: ["⌥"]) == nil && KeyChord(caps: []) == nil)
        #expect(KeyChord(caps: ["⌘", "+"]) == KeyChord(key: "=", modifiers: Self.command), "⌘+ is typed on the = key")
    }
}
