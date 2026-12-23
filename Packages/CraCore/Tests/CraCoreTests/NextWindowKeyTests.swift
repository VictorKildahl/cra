import Foundation
import Testing
@testable import CraCore

@Suite("The key for the next window") struct NextWindowKeyTests {
    static let command: UInt = 1 << 20
    static let shift: UInt = 1 << 17
    static let option: UInt = 1 << 19

    static func stored(enabled: Bool = true, character: Int, keyCode: Int, modifiers: UInt) -> [String: Any] {
        ["27": ["enabled": enabled, "value": ["type": "standard", "parameters": [character, keyCode, Int(modifiers)]]]]
    }

    // A Danish keyboard: macOS stores ⌘< for it, which Cra took for ⌘, and opened Settings.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2530"))
    func aDanishKeyboardsKeyIsMacOSs() {
        let danish = Self.stored(character: 60, keyCode: 50, modifiers: Self.command)
        #expect(NextWindowKey.matches(keyCode: 50, modifiers: Self.command, stored: danish))
        #expect(NextWindowKey.matches(keyCode: 50, modifiers: Self.command | Self.shift, stored: danish))
        // ⌘, itself is still Settings.
        #expect(!NextWindowKey.matches(keyCode: 43, modifiers: Self.command, stored: danish))
    }

    @Test func untouchedItIsTheKeyAboveTab() {
        for stored in [nil, [:], ["27": ["enabled": true]]] as [[String: Any]?] {
            #expect(NextWindowKey.matches(keyCode: 50, modifiers: Self.command, stored: stored))
            #expect(!NextWindowKey.matches(keyCode: 50, modifiers: Self.command | Self.option, stored: stored))
            #expect(!NextWindowKey.matches(keyCode: 50, modifiers: 0, stored: stored))
        }
    }

    // Caps Lock and the keypad bit don't count.
    @Test func otherFlagsDontCount() {
        #expect(NextWindowKey.matches(keyCode: 50, modifiers: Self.command | 1 << 16 | 1 << 21, stored: nil))
    }

    @Test func aChangedKeyIsFollowed() {
        let changed = Self.stored(character: 65535, keyCode: 48, modifiers: Self.option)
        #expect(NextWindowKey.matches(keyCode: 48, modifiers: Self.option, stored: changed))
        #expect(!NextWindowKey.matches(keyCode: 50, modifiers: Self.command, stored: changed))
    }

    // Switched off in System Settings the key is free for Cra.
    @Test func switchedOffItsNobodys() {
        let off = Self.stored(enabled: false, character: 96, keyCode: 50, modifiers: Self.command)
        #expect(!NextWindowKey.matches(keyCode: 50, modifiers: Self.command, stored: off))
        #expect(!NextWindowKey.matches(keyCode: 50, modifiers: Self.command, stored: ["27": ["enabled": true, "value": ["parameters": [1]]]]))
    }
}
