import Foundation
import Testing
@testable import CraCore

@Suite struct SidebarKeyRingTests {
    typealias R = SidebarKeyRing
    let favorites = (0..<4).map { _ in UUID() }
    let pinned = (0..<3).map { _ in UUID() }
    let folder = UUID()
    let today = UUID()

    /// favorites, two pinned tabs, a folder, a pinned tab, the line, New Tab, a Today tab.
    var stops: [R.Stop] {
        R.stops(favorites: favorites, rows: [.item(pinned[0]), .item(pinned[1]), .item(folder), .item(pinned[2]), nil, .newTab, .item(today)])
    }

    /// Arc 1.176.1: ⌃Space with the address in the sidebar rings the open tab; with the URL in the toolbar (Victor's
    /// Arc) it does nothing visible, and Cra keeps its reveal there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func onlyTheSidebarsAddressStartsTheRing() {
        #expect(R.starts(addressInSidebar: true, sidebarDocked: true))
        #expect(!R.starts(addressInSidebar: false, sidebarDocked: true))
        #expect(!R.starts(addressInSidebar: true, sidebarDocked: false))
    }

    /// The stops in the sidebar's order: favorites, Pinned's rows with the folder as a stop of its own, New Tab and Today;
    /// the line above Today is passed over.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func theStopsAreTheSidebarInOrder() {
        #expect(stops == favorites.map(R.Stop.item) + [.item(pinned[0]), .item(pinned[1]), .item(folder), .item(pinned[2]), .newTab, .item(today)])
        #expect(stops.count == 10)
    }

    /// It starts on the open tab; a favorite or split holding it counts; with nothing open, on the first stop.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func theRingStartsOnTheOpenTab() {
        #expect(R.start(in: stops, open: [pinned[1]]) == .item(pinned[1]))
        #expect(R.start(in: stops, open: [UUID(), favorites[2]]) == .item(favorites[2]))
        #expect(R.start(in: stops, open: []) == .item(favorites[0]))
        #expect(R.start(in: [], open: [today]) == nil)
    }

    /// ↓ from the last favorite reaches Pinned's first row, ↑ from it goes back to the last favorite (as measured), and
    /// the ring goes round at both ends: in Arc 40 ↓ from the 15th of 27 stops landed on the first favorite.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func arrowsWalkTheSidebarAndGoRound() {
        #expect(R.move(.item(favorites[3]), by: 1, in: stops) == .item(pinned[0]))
        #expect(R.move(.item(pinned[0]), by: -1, in: stops) == .item(favorites[3]))
        #expect(R.move(.item(today), by: 1, in: stops) == .item(favorites[0]))
        #expect(R.move(.item(favorites[0]), by: -1, in: stops) == .item(today))
        let arc = (0..<27).map { _ in R.Stop.item(UUID()) }
        #expect(R.move(arc[14], by: 40, in: arc) == arc[0])
    }

    /// A ringed row that went away starts the walk again from an end.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func aRingOnAGoneRowStartsFromAnEnd() {
        #expect(R.move(.item(UUID()), by: 1, in: stops) == .item(favorites[0]))
        #expect(R.move(nil, by: -1, in: stops) == .item(today))
        #expect(R.move(.newTab, by: 1, in: []) == nil)
    }

    /// The keys: ↑ ↓ Return (and Enter) Esc, printable text for the command bar, shortcuts passed on, the rest kept.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func keysAsTheSidebarsFieldTakesThem() {
        #expect(R.key(keyCode: 125, characters: "\u{F701}", command: false, control: false) == .down)
        #expect(R.key(keyCode: 126, characters: "\u{F700}", command: false, control: false) == .up)
        #expect(R.key(keyCode: 36, characters: "\r", command: false, control: false) == .choose)
        #expect(R.key(keyCode: 76, characters: "\u{3}", command: false, control: false) == .choose)
        #expect(R.key(keyCode: 53, characters: "\u{1B}", command: false, control: false) == .end)
        #expect(R.key(keyCode: 15, characters: "r", command: false, control: false) == .text("r"))
        #expect(R.key(keyCode: 15, characters: "R", command: false, control: false) == .text("R"))
        #expect(R.key(keyCode: 15, characters: "r", command: true, control: false) == .pass)
        #expect(R.key(keyCode: 49, characters: " ", command: false, control: true) == .pass)
        #expect(R.key(keyCode: 123, characters: "\u{F702}", command: false, control: false) == .keep)
        #expect(R.key(keyCode: 48, characters: "\t", command: false, control: false) == .keep)
        #expect(R.key(keyCode: 51, characters: "\u{7F}", command: false, control: false) == .keep)
    }

    /// Return opens the ringed row, Esc ends the ring, typing goes to the command bar, a shortcut ends it and goes on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func whatEachKeyDoes() {
        #expect(R.outcome(of: .down, at: .item(pinned[2]), in: stops) == .ring(.newTab))
        #expect(R.outcome(of: .up, at: .newTab, in: stops) == .ring(.item(pinned[2])))
        #expect(R.outcome(of: .choose, at: .item(folder), in: stops) == .choose(.item(folder)))
        #expect(R.outcome(of: .choose, at: nil, in: stops) == .end)
        #expect(R.outcome(of: .end, at: .newTab, in: stops) == .end)
        #expect(R.outcome(of: .text("ro"), at: .newTab, in: stops) == .type("ro"))
        #expect(R.outcome(of: .keep, at: .newTab, in: stops) == .keep)
        #expect(R.outcome(of: .pass, at: .newTab, in: stops) == .pass)
    }

    /// While the ring is up the sidebar's field reads its search placeholder behind the magnifier, a page open or not.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1387"))
    func theFieldReadsSearchWhileTheRingIsUp() {
        #expect(SidebarAddressField.reads(address: "example.com", hasPage: true, searching: true)
            == SidebarAddressField.reads(address: "", hasPage: false))
        #expect(SidebarAddressField.reads(address: "example.com", hasPage: true, searching: false).text == "example.com")
    }
}
