import Foundation

/// Arc's Reveal Current Tab (⌃Space) with the address in the sidebar (GitHub #1387), as Arc 1.176.1 does it (measured
/// 8–9 Dec 2026 with real keys): the sidebar's field takes the keys and reads its search placeholder, and a solid ring
/// in the space's ink goes round the open tab. ↓ and ↑ walk the ring through the sidebar as it is drawn: the favorites
/// in order, then Pinned's rows (a folder is a stop of its own; its rows follow it while it is open), then Today's
/// with its New Tab row, and on from the last row round to the first favorite. Return opens the ringed row as a
/// click does, Esc gives the keys back to the page, a click anywhere ends it, and typing opens the command bar under
/// the field with what was typed. With the address in the toolbar, ⌃Space only reveals the tab, as Arc's does.
public enum SidebarKeyRing {
    /// A row the ring can stand on: a favorite, tab, split or folder, or Today's New Tab row.
    public enum Stop: Hashable, Sendable {
        case item(UUID)
        case newTab
    }

    /// Whether ⌃Space starts the ring: the address is in the sidebar and the sidebar is docked. A hidden sidebar
    /// slides out to show the tab as before (#1094), and the toolbar's address leaves the sidebar no field.
    public static func starts(addressInSidebar: Bool, sidebarDocked: Bool) -> Bool {
        addressInSidebar && sidebarDocked
    }

    /// The stops as the sidebar draws them: the favorites, then the list's rows top to bottom (nil for a row the ring
    /// passes over: the line above Today, a live folder's status, a placeholder).
    public static func stops(favorites: [UUID], rows: [Stop?]) -> [Stop] {
        var seen = Set<Stop>()
        return (favorites.map(Stop.item) + rows.compactMap { $0 }).filter { seen.insert($0).inserted }
    }

    /// Where the ring starts: the first stop that stands for the open tab (the tab, or the split or favorite holding
    /// it, `open` listing all of them), else the first stop.
    public static func start(in stops: [Stop], open: [UUID]) -> Stop? {
        stops.first { if case .item(let id) = $0 { return open.contains(id) } else { return false } } ?? stops.first
    }

    /// The ring `delta` stops on from `from`, round from the last to the first and back. A ring on a row that has
    /// gone (closed, or in a folder that closed) starts again from the first stop going down, the last going up.
    public static func move(_ from: Stop?, by delta: Int, in stops: [Stop]) -> Stop? {
        guard !stops.isEmpty else { return nil }
        guard let from, let at = stops.firstIndex(of: from) else { return delta < 0 ? stops.last : stops.first }
        let n = stops.count
        return stops[((at + delta) % n + n) % n]
    }

    /// A key while the ring is up, as the sidebar's field would take it.
    public enum Key: Equatable, Sendable {
        case up, down, choose, end
        /// A printable key: the command bar opens with it.
        case text(String)
        /// A key the field keeps without doing anything (← →, Tab, Delete on an empty field).
        case keep
        /// A shortcut (⌘ or ⌃): the ring ends and the key goes on to the menus and the page.
        case pass
    }

    public static func key(keyCode: UInt16, characters: String?, command: Bool, control: Bool) -> Key {
        if command || control { return .pass }
        switch keyCode {
        case 125: return .down
        case 126: return .up
        case 36, 76: return .choose
        case 53: return .end
        default: break
        }
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) })
        else { return .keep }
        return .text(characters)
    }

    /// What a key does with the ring on `ring`.
    public enum Outcome: Equatable, Sendable {
        /// The ring goes to this stop.
        case ring(Stop?)
        /// The ringed row opens as a click on it would, and the ring ends.
        case choose(Stop)
        /// The ring ends and the page has the keys again.
        case end
        /// The ring ends and the command bar opens under the field with this text.
        case type(String)
        /// Nothing happens; the field keeps the key.
        case keep
        /// The ring ends and the key goes on.
        case pass
    }

    public static func outcome(of key: Key, at ring: Stop?, in stops: [Stop]) -> Outcome {
        switch key {
        case .down: return .ring(move(ring, by: 1, in: stops))
        case .up: return .ring(move(ring, by: -1, in: stops))
        case .choose: return ring.map(Outcome.choose) ?? .end
        case .end: return .end
        case .text(let s): return .type(s)
        case .keep: return .keep
        case .pass: return .pass
        }
    }
}
