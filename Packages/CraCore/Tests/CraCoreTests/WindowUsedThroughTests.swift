import CoreGraphics
import CraCore
import Foundation
import Testing

/// A clear overlay over the whole display on a layer apps' windows use (Discord, 24 Dec 2026): a click in the menu bar or a
/// launcher's panel took the keys, and the video went to Picture in Picture though Cra's window was in full view.
@Suite struct WindowUsedThroughTests {
    static let pid: Int32 = 54281
    static let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    static let second = CGRect(x: 1728, y: 0, width: 1920, height: 1080)
    static let main = CGRect(x: 0, y: 33, width: 1728, height: 1084)

    static func window(_ number: Int, _ owner: String, layer: Int = 0, pid: Int32 = 911, alpha: Double = 1, _ r: CGRect) -> [String: Any] {
        ["kCGWindowNumber": NSNumber(value: number), "kCGWindowOwnerPID": NSNumber(value: pid), "kCGWindowOwnerName": owner,
         "kCGWindowAlpha": NSNumber(value: alpha), "kCGWindowLayer": NSNumber(value: layer), "kCGWindowIsOnscreen": NSNumber(value: true),
         "kCGWindowBounds": ["X": NSNumber(value: Double(r.minX)), "Y": NSNumber(value: Double(r.minY)),
                             "Width": NSNumber(value: Double(r.width)), "Height": NSNumber(value: Double(r.height))] as NSDictionary]
    }

    static func look(_ frame: CGRect = main, over: [[String: Any]], clear: Set<Int> = [],
                     displays: [CGRect] = [display]) -> WindowCoverage.Snapshot {
        WindowCoverage.Snapshot(window: window(1, "Cra", pid: pid, frame), inFront: over, pid: pid, displays: displays,
                                clear: clear, isOwnPart: { $0 == 2 })
    }

    @Test(arguments: [0, 3, 8, 19]) func anOverlayTheWindowWasUsedThroughCoversNothing(layer: Int) {
        let overlay = Self.window(10, "Borders", layer: layer, Self.display)
        let raycast = Self.window(11, "Raycast", layer: 8, CGRect(x: 489, y: 173, width: 750, height: 475))
        let inUse = Self.look(over: [overlay])
        #expect(inUse.usedThrough.map(\.number) == [10])
        let after = Self.look(over: [raycast, overlay], clear: Set(inUse.usedThrough.map(\.number)))
        #expect(!after.reading.covered, "the launcher's panel over the middle leaves the rest in sight")
        #expect(after.reading.overlapping == ["Raycast@8"])
        #expect(!after.detail().contains("Borders"))
    }

    @Test func anAppThatComesOverItLaterStillCovers() {
        let overlay = Self.window(10, "Borders", layer: 3, Self.display)
        let clear = Set(Self.look(over: [overlay]).usedThrough.map(\.number))
        let after = Self.look(over: [overlay, Self.window(12, "Xcode", Self.main)], clear: clear)
        #expect(after.reading.covered)
        #expect(after.reading.overlapping == ["Xcode@0"])
        #expect(Self.look(over: [Self.window(13, "Borders", layer: 3, Self.display)], clear: clear).reading.covered,
                "another window of the same app is not the one it was used through")
    }

    /// A window over part of it may be solid: it covers once it lies over the rest, or another does.
    @Test func aWindowOverPartOfItIsNotClear() {
        let note = Self.window(14, "Stickies", layer: 3, CGRect(x: 0, y: 33, width: 900, height: 1084))
        let own = Self.window(2, "Cra", pid: Self.pid, Self.main)
        let faded = Self.window(15, "Clear", alpha: 0, Self.main)
        let menuBar = Self.window(16, "Control Centre", layer: 25, Self.display)
        #expect(Self.look(over: [note, own, faded, menuBar]).usedThrough.isEmpty)
    }

    /// An overlay app has one window per display; Cra's window lies across two.
    @Test func overlaysOnTwoDisplaysAreBothClear() {
        let across = CGRect(x: 1000, y: 40, width: 1500, height: 900)
        let overlays = [Self.window(20, "Borders", layer: 3, Self.display), Self.window(21, "Borders", layer: 3, Self.second)]
        let displays = [Self.display, Self.second]
        #expect(Self.look(across, over: overlays, displays: displays).reading.covered, "both between them, not known as clear")
        let clear = Set(Self.look(across, over: overlays, displays: displays).usedThrough.map(\.number))
        #expect(clear == [20, 21])
        #expect(!Self.look(across, over: overlays, clear: clear, displays: displays).reading.covered)
    }

    @Test func onlyAWindowInUseTellsWhatIsClear() {
        #expect(WindowCoverage.inUse(key: true, appActive: true, visible: true, behindAppInUse: false))
        #expect(!WindowCoverage.inUse(key: false, appActive: true, visible: true, behindAppInUse: false), "a panel has the keys")
        #expect(!WindowCoverage.inUse(key: true, appActive: false, visible: true, behindAppInUse: false), "another app is in use")
        #expect(!WindowCoverage.inUse(key: true, appActive: true, visible: false, behindAppInUse: false), "macOS says it is covered")
        #expect(!WindowCoverage.inUse(key: true, appActive: true, visible: true, behindAppInUse: true), "a press on the video's window (#741)")
    }
}
