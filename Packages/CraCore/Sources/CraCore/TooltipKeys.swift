import CoreGraphics
import Foundation

/// A tooltip's key caps while the keyboard is used (#2154): each cap is down while its key is held, and the shortcut's
/// own key press sends the tip away. Measured on giladgd's recording of Arc in #2154.
public struct TooltipKeys {
    public let caps: [String]
    /// One per cap: whether it is drawn pressed.
    public private(set) var down: [Bool]
    /// The shortcut was typed: the tip is on its way out.
    public private(set) var fired = false

    /// - modifiers: the modifier keys already held as the tip shows (NSEvent.ModifierFlags' bits).
    public init(caps: [String], modifiers: UInt = 0) {
        self.caps = caps
        down = caps.map { _ in false }
        hold(modifiers: modifiers)
    }

    /// The modifier keys held now. The shortcut's own key stays as it was.
    public mutating func hold(modifiers: UInt) {
        let held = KeyChord.Modifiers(rawValue: modifiers)
        for (i, cap) in caps.enumerated() {
            if let modifier = KeyChord.Modifiers.glyphs[cap] { down[i] = held.contains(modifier) }
        }
    }

    /// A key press. True when it is the tip's shortcut, matched as the app matches shortcuts, by character or by place
    /// on the keyboard: every cap is down then.
    public mutating func press(_ press: KeyChord.Press, typable: (String) -> Bool) -> Bool {
        guard let chord = KeyChord(caps: caps), chord.match(press, typable: typable) != nil else { return false }
        down = caps.map { _ in true }
        fired = true
        return true
    }

    /// How long the tip stays, every cap down, after its shortcut, and the fade that follows. Arc's Copy URL tip:
    /// C down at 19.50 s, the tip whole until 19.71 s, gone by 19.95 s.
    public static let firedStay: TimeInterval = 0.2
    public static let firedFade: TimeInterval = 0.2

    /// How long a cap takes down, and up again (giladgd's recording on #2154: 0.10 s each way).
    public static let sink: TimeInterval = 0.1

    /// The face of a cap of `side` points in it (y up): 2.5 pt of the darker edge shows under a cap that is up, 1 pt
    /// under one that is down. The top doesn't move, so the glyph in the middle sinks 0.75 pt.
    public static func face(side: CGFloat, down: Bool) -> CGRect {
        let bottom: CGFloat = down ? 1 : 2.5
        return CGRect(x: 1, y: bottom, width: side - 2, height: side - 1 - bottom)
    }
}

/// The control whose shortcut was typed under its tip: its tip doesn't come back until the pointer has left the control
/// and returned, as in Arc (#2154).
public struct TooltipVisit {
    private var spent: ObjectIdentifier?

    public init() {}

    public mutating func shortcutTyped(over control: ObjectIdentifier) { spent = control }

    /// The controls the pointer is on now.
    public mutating func pointer(on controls: [ObjectIdentifier]) {
        if let spent, !controls.contains(spent) { self.spent = nil }
    }

    public mutating func pointerLeft(_ control: ObjectIdentifier) {
        if spent == control { spent = nil }
    }

    public func mayShow(_ control: ObjectIdentifier) -> Bool { spent != control }
}

extension KeyChord.Modifiers {
    /// The four modifier keys by the glyph on their cap.
    static let glyphs: [String: KeyChord.Modifiers] = ["⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command]
}

extension KeyChord {
    /// The chord key caps show, the reverse of `caps`. Nil without a key after the modifiers.
    public init?(caps: [String]) {
        var held: Modifiers = []
        var key: String?
        for cap in caps {
            if let modifier = Modifiers.glyphs[cap] { held.insert(modifier) } else { key = cap }
        }
        guard let key else { return nil }
        let lower = key.lowercased()
        self.init(key: Self.keyGlyphs[key] ?? Self.unshift[lower] ?? lower, modifiers: held.rawValue)
    }

    private static let keyGlyphs: [String: String] = [
        "⇥": tab, "←": left, "→": right, "↑": up, "↓": down, "⌫": delete, "⌦": forwardDelete, "F12": f12, "⎵": space, "⎋": escape,
    ]
}
