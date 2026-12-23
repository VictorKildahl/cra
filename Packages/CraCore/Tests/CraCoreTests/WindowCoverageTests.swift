import CoreGraphics
import CraCore
import Foundation
import Testing

/// Whether a browser window is out of sight, for automatic Picture in Picture when it isn't key
/// (#533). macOS's occlusion state says "not visible" first; the windows in front of it decide.
@Suite struct WindowCoverageTests {
    typealias Above = WindowCoverage.Above
    /// A window on a second display, below and right of a 1728 × 1117 built-in one (CG's top-left origin).
    static let frame = CGRect(x: 1728, y: 0, width: 1400, height: 880)

    struct Case: Sendable {
        var name: String
        var onScreen = true
        var above: [Above]
        var covered: Bool
    }

    static let cases: [Case] = [
        // #533: Cra on a second display, another app made active on the first. Chrome's page host window
        // (alpha 0, the main window's own frame, in front of it) and the window's child windows are parts
        // of it; on macOS 27.2.1 the window still went to Picture in Picture.
        .init(name: "nothing in front", above: [], covered: false),
        .init(name: "page host window over it", above: [.init(frame: frame, alpha: 0, isOwnPart: true)], covered: false),
        .init(name: "own child windows over all of it", above: [.init(frame: frame, alpha: 1, isOwnPart: true)], covered: false),
        .init(name: "see-through window of another app", above: [.init(frame: frame, alpha: 0, isOwnPart: false)], covered: false),
        .init(name: "another app on the other display",
              above: [.init(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), alpha: 1, isOwnPart: false)], covered: false),
        .init(name: "another app over part of it",
              above: [.init(frame: CGRect(x: 1728, y: 0, width: 1000, height: 880), alpha: 1, isOwnPart: false)], covered: false),
        .init(name: "another app over the rest, its own page window over the sidebar", above: [
            .init(frame: CGRect(x: 1728, y: 0, width: 300, height: 880), alpha: 1, isOwnPart: true),
            .init(frame: CGRect(x: 2028, y: 0, width: 1100, height: 880), alpha: 1, isOwnPart: false),
        ], covered: false),
        .init(name: "another app over all but a 12 pt strip",
              above: [.init(frame: CGRect(x: 1740, y: 0, width: 1388, height: 880), alpha: 1, isOwnPart: false)], covered: false),
        .init(name: "a see-through window and an app over half",
              above: [.init(frame: frame, alpha: 0, isOwnPart: false),
                      .init(frame: CGRect(x: 1728, y: 0, width: 700, height: 880), alpha: 1, isOwnPart: false)], covered: false),
        // Out of sight: as before #533.
        .init(name: "another app over all of it", above: [.init(frame: frame.insetBy(dx: -20, dy: -20), alpha: 1, isOwnPart: false)], covered: true),
        .init(name: "a faded window over all of it", above: [.init(frame: frame, alpha: 0.2, isOwnPart: false)], covered: true),
        .init(name: "two apps over it between them", above: [
            .init(frame: CGRect(x: 1728, y: 0, width: 800, height: 880), alpha: 1, isOwnPart: false),
            .init(frame: CGRect(x: 2500, y: -10, width: 700, height: 900), alpha: 0.95, isOwnPart: false),
        ], covered: true),
        .init(name: "two apps with a 1 pt gap between them", above: [
            .init(frame: CGRect(x: 1728, y: 0, width: 1400, height: 439), alpha: 1, isOwnPart: false),
            .init(frame: CGRect(x: 1728, y: 440, width: 1400, height: 440), alpha: 1, isOwnPart: false),
        ], covered: true),
        .init(name: "another app over all but a 1 pt strip (a shadow, a rounding)",
              above: [.init(frame: CGRect(x: 1729, y: 0, width: 1399, height: 880), alpha: 1, isOwnPart: false)], covered: true),
        // #1043 (stanlyliao): a window manager's tiles leave a few points of Cra past the app in front.
        .init(name: "another app over all but a 3 pt strip (a window manager's misaligned tile)",
              above: [.init(frame: CGRect(x: 1731, y: 0, width: 1397, height: 880), alpha: 1, isOwnPart: false)], covered: true),
        .init(name: "another app over all but an 11 pt strip",
              above: [.init(frame: CGRect(x: 1728, y: 11, width: 1400, height: 869), alpha: 1, isOwnPart: false)], covered: true),
        .init(name: "another app given with a negative size", above: [.init(frame: CGRect(x: 3128, y: 880, width: -1400, height: -880), alpha: 1, isOwnPart: false)], covered: true),
        .init(name: "minimised, hidden or on another desktop", onScreen: false, above: [], covered: true),
        .init(name: "not on screen, its page window still listed", onScreen: false,
              above: [.init(frame: frame, alpha: 0, isOwnPart: true)], covered: true),
    ]

    @Test(.bug("https://github.com/crabrowser/cra/issues/533"), arguments: cases)
    func covered(_ c: Case) {
        #expect(WindowCoverage.isCovered(frame: Self.frame, onScreen: c.onScreen, above: c.above) == c.covered, "\(c.name)")
    }

    // MARK: The window server's list

    static let pid: Int32 = 54281, other: Int32 = 911

    /// An entry as `CGWindowListCopyWindowInfo` gives it: NSNumbers, bounds as a dictionary, and no
    /// `kCGWindowIsOnscreen` for a window that isn't on screen.
    static func info(_ number: Int, pid: Int32, _ r: CGRect, alpha: Double = 1, onScreen: Bool = true) -> [String: Any] {
        var d: [String: Any] = [
            "kCGWindowNumber": NSNumber(value: number), "kCGWindowOwnerPID": NSNumber(value: pid),
            "kCGWindowAlpha": NSNumber(value: alpha), "kCGWindowLayer": NSNumber(value: 0),
            "kCGWindowBounds": ["X": NSNumber(value: Double(r.minX)), "Y": NSNumber(value: Double(r.minY)),
                                "Width": NSNumber(value: Double(r.width)), "Height": NSNumber(value: Double(r.height))] as NSDictionary,
        ]
        if onScreen { d["kCGWindowIsOnscreen"] = NSNumber(value: true) }
        return d
    }

    /// Cra's windows as the list showed them on 18 Nov 2026 (0.1.48): the main window, and Chrome's page
    /// host window in front of it with the same frame and alpha 0.
    static let main = CGRect(x: 0, y: 33, width: 1728, height: 1084)
    static let host = 87010

    @Test(.bug("https://github.com/crabrowser/cra/issues/533"))
    func pageHostWindowInFrontIsTheWindowsOwn() {
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.pid, Self.main, alpha: 0),
                                              Self.info(501, pid: Self.other, CGRect(x: 1728, y: 0, width: 1920, height: 1080))],
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(r == .init(covered: false, onScreen: true, inFront: 2, ownParts: 1, seeThrough: 1))
        #expect(r.summary == "on screen, 2 in front (1 own parts, 1 see-through), not covered")
    }

    @Test func anotherAppOverItCovers() {
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.pid, Self.main, alpha: 0),
                                              Self.info(501, pid: Self.other, CGRect(x: 0, y: 25, width: 1728, height: 1092))],
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(r.covered)
        #expect(r.ownParts == 1)
    }

    /// The readout names other apps' windows over it by owner and layer, and leaves out see-through ones, ones
    /// elsewhere on screen and Cra's own: on Nightly's runners something covered the window (#533).
    @Test(.bug("https://github.com/crabrowser/cra/issues/533")) func summaryNamesWhatIsOverIt() {
        var finder = Self.info(501, pid: Self.other, CGRect(x: 0, y: 25, width: 1728, height: 1092))
        finder["kCGWindowOwnerName"] = "Finder"
        finder["kCGWindowLayer"] = NSNumber(value: 3)
        var clear = Self.info(502, pid: Self.other, Self.main, alpha: 0)
        clear["kCGWindowOwnerName"] = "Clear"
        var away = Self.info(503, pid: Self.other, CGRect(x: 5000, y: 0, width: 100, height: 100))
        away["kCGWindowOwnerName"] = "Away"
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.pid, Self.main, alpha: 0), finder, clear, away],
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(r.overlapping == ["Finder@3"])
        #expect(r.summary == "on screen, 4 in front (1 own parts, 2 see-through), covered, over it: Finder@3")
    }

    /// The Dock's window spans its display at layer 20 and is clear apart from the Dock: on Nightly's runners it was the
    /// only other window over Cra's, which counted as covered and sent its video to Picture in Picture (#533).
    @Test(.bug("https://github.com/crabrowser/cra/issues/533")) func theDocksWindowCoversNothing() {
        var dock = Self.info(601, pid: Self.other, CGRect(x: 0, y: 0, width: 1728, height: 1117))
        dock["kCGWindowOwnerName"] = "Dock"
        dock["kCGWindowLayer"] = NSNumber(value: 20)
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.pid, Self.main, alpha: 0), dock],
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(!r.covered)
        #expect(r.overlapping.isEmpty)
    }

    /// GitHub #1122 (ItsGreenFire, 0.1.62): ⌘F while a video played opened Picture in Picture. The find bar took the keys, the
    /// look after the window lost them (#1043) found Notification Centre's window (layer 21) and an app's overlay (layer
    /// 1000) over all of Cra's, both listed with alpha 1 though they draw almost nothing, and called it covered (measured on
    /// this Mac, 3 Dec 2026). Windows from the Dock's layer up are the system's and overlays: they cover nothing. A window on
    /// a lower layer still does (an app's normal window at 0, a floating one at 3).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1122")) func overlaysFromTheDocksLayerUpCoverNothing() {
        func window(_ number: Int, _ owner: String, layer: Int) -> [String: Any] {
            var w = Self.info(number, pid: Self.other, CGRect(x: 0, y: 0, width: 1728, height: 1117))
            w["kCGWindowOwnerName"] = owner
            w["kCGWindowLayer"] = NSNumber(value: layer)
            return w
        }
        let overlays = [window(701, "Notification Centre", layer: 21), window(702, "GhostWriter", layer: 1000),
                        window(703, "Control Centre", layer: 25)]
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.pid, Self.main, alpha: 0)] + overlays,
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(!r.covered)
        #expect(r.overlapping.isEmpty)
        #expect(r.seeThrough == 4)
        for layer in [0, 3, 8, 19] {
            let covering = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                               inFront: overlays + [window(704, "Messages", layer: layer)],
                                               pid: Self.pid, isOwnPart: { _ in false })
            #expect(covering.covered, "a window at layer \(layer) over all of it")
            #expect(covering.overlapping == ["Messages@\(layer)"])
        }
    }

    // MARK: Off the displays

    /// A 2064 × 1347 built-in display, and a second one to its right.
    static let builtIn = CGRect(x: 0, y: 0, width: 2064, height: 1347)
    static let right = CGRect(x: 2064, y: 0, width: 1920, height: 1080)

    /// AeroSpace, a tiling window manager, makes its workspaces by moving the windows of the ones left to a corner of the
    /// display, all of each off it but a 1 pt strip, and focuses a window of the workspace switched to. The window server
    /// still lists Cra's window on screen with nothing in front, and macOS can call it visible, so a playing video stayed
    /// behind and no Picture in Picture opened. Measured on this Mac on 6 Dec 2026 (AeroSpace 0.21.3): the window at
    /// X 2063, Y 1315, 1532 × 1292 on the 2064 × 1347 display. Out of sight: what shows of it is a sliver.
    @Test func aWindowParkedOffTheDisplaysButASliverIsOutOfSight() {
        let parked = CGRect(x: 2063, y: 1315, width: 1532, height: 1292)
        #expect(WindowCoverage.isCovered(frame: parked, onScreen: true, above: [], displays: [Self.builtIn]))
        let r = WindowCoverage.read(window: Self.info(22045, pid: Self.pid, parked), inFront: [], pid: Self.pid,
                                    displays: [Self.builtIn], isOwnPart: { _ in false })
        #expect(r == .init(covered: true, onScreen: true, inFront: 0, ownParts: 0, seeThrough: 0, offDisplays: true))
        #expect(r.summary == "on screen but off the displays, covered")
        // The bottom-left corner, which AeroSpace takes when a display lies to the right: its right 1 pt column shows.
        let left = CGRect(x: -1531, y: 1315, width: 1532, height: 1292)
        #expect(WindowCoverage.isCovered(frame: left, onScreen: true, above: [], displays: [Self.builtIn]))
        // All of it off every display.
        #expect(WindowCoverage.isCovered(frame: CGRect(x: 9000, y: 9000, width: 800, height: 600), onScreen: true, above: [],
                                         displays: [Self.builtIn, Self.right]))
    }

    /// A window dragged partly off its display, or across two, is in sight where it shows, and covered only when
    /// windows in front cover that part. Without the displays (none listed) the whole frame counts, as before.
    @Test func aWindowPartlyOffTheDisplaysIsInSightWhereItShows() {
        let halfOff = CGRect(x: 1500, y: 100, width: 1200, height: 800)
        #expect(!WindowCoverage.isCovered(frame: halfOff, onScreen: true, above: [], displays: [Self.builtIn]))
        let overWhatShows = Above(frame: CGRect(x: 1400, y: 0, width: 700, height: 1000), alpha: 1, isOwnPart: false)
        #expect(WindowCoverage.isCovered(frame: halfOff, onScreen: true, above: [overWhatShows], displays: [Self.builtIn]),
                "another app over the part on the display")
        #expect(!WindowCoverage.isCovered(frame: halfOff, onScreen: true, above: [overWhatShows], displays: []),
                "no displays given: the part off them counts")
        #expect(!WindowCoverage.isCovered(frame: halfOff, onScreen: true, above: [overWhatShows], displays: [Self.builtIn, Self.right]),
                "across two displays: the part on the second shows")
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, halfOff), inFront: [], pid: Self.pid,
                                    displays: [Self.builtIn], isOwnPart: { _ in false })
        #expect(!r.covered)
        #expect(!r.offDisplays)
        #expect(r.summary == "on screen, 0 in front (0 own parts, 0 see-through), not covered")
    }

    /// Back on a workspace that AeroSpace left, the window is put back in its tile, but the window focused there can be
    /// another app's beside Cra's: the video stayed in Picture in Picture until a click into Cra. A window that went out
    /// of sight off the displays comes home once it is back in sight, key or not. One that another app covered, or that
    /// went to another desktop, keeps Arc's way: home once it is key again (#117).
    @Test func aParkedWindowBackInSightBringsItsVideoHomeWithoutKey() {
        let parked = WindowCoverage.read(window: Self.info(22045, pid: Self.pid, CGRect(x: 2063, y: 1315, width: 1532, height: 1292)),
                                         inFront: [], pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        let tile = CGRect(x: 1032, y: 54, width: 1032, height: 1292)
        let back = WindowCoverage.read(window: Self.info(22045, pid: Self.pid, tile),
                                       inFront: [Self.info(501, pid: Self.other, CGRect(x: 0, y: 54, width: 1032, height: 1292))],
                                       pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        let leaving = WindowCoverage.Leaving(parked)
        #expect(leaving == .offDisplays)
        #expect(leaving.comesHomeWithoutKey(now: back), "back in its tile, another app's window beside it")
        #expect(!leaving.comesHomeWithoutKey(now: parked), "still parked")
        let floatingOver = WindowCoverage.read(window: Self.info(22045, pid: Self.pid, tile),
                                               inFront: [Self.info(502, pid: Self.other, tile.insetBy(dx: -10, dy: -10))],
                                               pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        #expect(!leaving.comesHomeWithoutKey(now: floatingOver), "back, but another app's window over all of it")

        let covered = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, tile),
                                          inFront: [Self.info(502, pid: Self.other, tile)],
                                          pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        #expect(WindowCoverage.Leaving(covered) == .covered)
        #expect(!WindowCoverage.Leaving(covered).comesHomeWithoutKey(now: back), "covered by another app: home once key, as Arc")
        let otherDesktop = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, tile, onScreen: false), inFront: [],
                                               pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        #expect(WindowCoverage.Leaving(otherDesktop) == .offScreen)
        #expect(!WindowCoverage.Leaving(otherDesktop).comesHomeWithoutKey(now: back), "another desktop: home once key, as Arc")
    }

    /// Cra in full screen, a video in Picture in Picture on the desktop, and a click on its window or a resize there: the
    /// window took the keyboard and kept it on the way back to Cra's Space, so the browser window never became key and the
    /// page stayed on "Playing in picture-in-picture". Back in sight with the keyboard still in the video's window, the
    /// video comes home. With the keyboard anywhere else, or the window only covered by another app, it waits for key.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2394"))
    func aWindowBackFromAnotherSpaceBringsItsVideoHomeWhileTheVideosWindowHasTheKeys() {
        func read(onScreen: Bool = true, over: [[String: Any]] = []) -> WindowCoverage.Reading {
            WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.builtIn, onScreen: onScreen), inFront: over,
                                pid: Self.pid, displays: [Self.builtIn], isOwnPart: { _ in false })
        }
        let away = read(onScreen: false)
        let covered = read(over: [Self.info(502, pid: Self.other, Self.builtIn)])
        // The video's own window lies over a corner of the browser window.
        let back = read(over: [Self.info(601, pid: Self.pid, CGRect(x: 1400, y: 40, width: 618, height: 348))])
        let leaving = WindowCoverage.Leaving(away)
        #expect(leaving.comesHomeWithoutKey(now: back, videoWindowHasKeys: true), "back on its Space, the keys in the video's window")
        #expect(!leaving.comesHomeWithoutKey(now: back, videoWindowHasKeys: false), "back, the keys elsewhere: home once key, as Arc")
        #expect(!leaving.comesHomeWithoutKey(now: away, videoWindowHasKeys: true), "still on the other Space")
        #expect(!leaving.comesHomeWithoutKey(now: covered, videoWindowHasKeys: true), "back, but another app's window over all of it")
        #expect(!WindowCoverage.Leaving(covered).comesHomeWithoutKey(now: back, videoWindowHasKeys: true),
                "covered by another app: a press on the video's window isn't use of the browser window (#741)")
    }

    /// Another of Cra's own browser windows is in front, not a part of this one: it covers like any app.
    @Test func anotherCraWindowCovers() {
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(90000, pid: Self.pid, Self.main)],
                                    pid: Self.pid, isOwnPart: { $0 == Self.host })
        #expect(r.covered)
        #expect(r.ownParts == 0)
    }

    /// Only this process's windows are asked about: another app's window with the host's number is not ours.
    @Test func otherAppsWindowNumbersAreNotAsked() {
        var asked: [Int] = []
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main),
                                    inFront: [Self.info(Self.host, pid: Self.other, Self.main)],
                                    pid: Self.pid, isOwnPart: { asked.append($0); return true })
        #expect(asked.isEmpty)
        #expect(r.covered)
    }

    @Test func notOnScreenWhenTheListLeavesTheKeyOut() {
        let r = WindowCoverage.read(window: Self.info(87008, pid: Self.pid, Self.main, onScreen: false), inFront: [],
                                    pid: Self.pid, isOwnPart: { _ in false })
        #expect(r == .init(covered: true, onScreen: false, inFront: 0, ownParts: 0, seeThrough: 0))
        #expect(r.summary == "not on screen, covered")
    }

    /// No entry for the window (it went away in between): out of sight, as macOS said.
    @Test func noEntryKeepsWhatMacOSSaid() {
        #expect(WindowCoverage.read(window: nil, inFront: [], pid: Self.pid, isOwnPart: { _ in false }).covered)
        #expect(WindowCoverage.read(window: ["kCGWindowNumber": NSNumber(value: 1)], inFront: [], pid: Self.pid, isOwnPart: { _ in false }).covered)
    }

    /// Entries without bounds are skipped, and a missing alpha is 1.
    @Test func entriesParseAsTheListGivesThem() throws {
        let plain: [String: Any] = ["kCGWindowNumber": 7, "kCGWindowOwnerPID": 9,
                                    "kCGWindowBounds": ["X": 1.5, "Y": 2, "Width": 30, "Height": 40] as [String: Any]]
        let w = try #require(WindowCoverage.Listed(plain))
        #expect(w == .init(number: 7, ownerPID: 9, frame: CGRect(x: 1.5, y: 2, width: 30, height: 40), alpha: 1, onScreen: false))
        #expect(WindowCoverage.Listed(["kCGWindowNumber": 7, "kCGWindowOwnerPID": 9]) == nil)
        #expect(WindowCoverage.Listed(Self.info(3, pid: 4, Self.main, alpha: 0))?.alpha == 0)
    }
}

extension WindowCoverageTests.Case: CustomTestStringConvertible {
    var testDescription: String { name }
}

/// #1043 came back on 0.1.70: Orca over the whole of Cra's window, "over it: Orca@0", yet "not covered", and the log
/// didn't say which part of the window was still in sight. The detail line names the window's frame, what is left of it
/// in sight and the frames of the windows over it.
struct WindowCoverageDetailTests {
    typealias T = WindowCoverageTests

    @Test(.bug("https://github.com/crabrowser/cra/issues/1043")) func namesWhatIsLeftInSight() {
        var orca = T.info(501, pid: T.other, CGRect(x: 0, y: 53, width: 1728, height: 1064))
        orca["kCGWindowOwnerName"] = "Orca"
        let d = WindowCoverage.detail(window: T.info(87008, pid: T.pid, T.main),
                                      inFront: [T.info(T.host, pid: T.pid, T.main, alpha: 0), orca],
                                      pid: T.pid, isOwnPart: { $0 == T.host })
        #expect(d == "window 0,33 1728x1084, left in sight: 0,33 1728x20, over it: Orca@0 0,53 1728x1064")
    }

    /// The reporter's tiles: Orca's top 8 pt below Cra's. Nothing a video is watched through, so it's out of sight.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1043")) func aWindowManagersFewPointsLeaveNothingInSight() {
        var orca = T.info(501, pid: T.other, CGRect(x: 0, y: 41, width: 1728, height: 1076))
        orca["kCGWindowOwnerName"] = "Orca"
        let d = WindowCoverage.detail(window: T.info(87008, pid: T.pid, T.main),
                                      inFront: [T.info(T.host, pid: T.pid, T.main, alpha: 0), orca],
                                      pid: T.pid, isOwnPart: { $0 == T.host })
        #expect(d == "window 0,33 1728x1084, left in sight: none, over it: Orca@0 0,41 1728x1076")
        #expect(WindowCoverage.isCovered(frame: T.main, onScreen: true,
                                         above: [.init(frame: CGRect(x: 0, y: 41, width: 1728, height: 1076), alpha: 1, isOwnPart: false)]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1043")) func coveredLeavesNothing() {
        var orca = T.info(501, pid: T.other, CGRect(x: 0, y: 25, width: 1728, height: 1092))
        orca["kCGWindowOwnerName"] = "Orca"
        let d = WindowCoverage.detail(window: T.info(87008, pid: T.pid, T.main), inFront: [orca], pid: T.pid, isOwnPart: { _ in false })
        #expect(d == "window 0,33 1728x1084, left in sight: none, over it: Orca@0 0,25 1728x1092")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1043")) func manyLeftoversAreCounted() {
        let a = T.info(501, pid: T.other, CGRect(x: 100, y: 100, width: 100, height: 100))
        let d = WindowCoverage.detail(window: T.info(87008, pid: T.pid, T.main), inFront: [a], pid: T.pid, isOwnPart: { _ in false })
        #expect(d.hasPrefix("window 0,33 1728x1084, left in sight: 0,200 1728x917 +3 more, over it: pid 911@0 100,100 100x100"))
    }

    @Test func snapshotSharesOnePassBetweenReadingAndDetail() {
        var orca = T.info(501, pid: T.other, CGRect(x: 0, y: 53, width: 1728, height: 1064))
        orca["kCGWindowOwnerName"] = "Orca"
        let own = T.info(87008, pid: T.pid, T.main)
        let inFront = [T.info(T.host, pid: T.pid, T.main, alpha: 0), orca]
        var ownPartCalls = 0
        let snapshot = WindowCoverage.Snapshot(window: own, inFront: inFront, pid: T.pid, displays: [T.builtIn]) { n in
            ownPartCalls += 1
            return n == T.host
        }
        let expectedReading = WindowCoverage.read(window: own, inFront: inFront, pid: T.pid, displays: [T.builtIn],
                                                  isOwnPart: { $0 == T.host })
        let expectedDetail = WindowCoverage.detail(window: own, inFront: inFront, pid: T.pid, displays: [T.builtIn],
                                                   isOwnPart: { $0 == T.host })
        #expect(snapshot.reading == expectedReading)
        #expect(snapshot.detail() == expectedDetail)
        #expect(ownPartCalls == 1)

        let missing = WindowCoverage.Snapshot(window: nil, inFront: inFront, pid: T.pid, displays: [T.builtIn],
                                              isOwnPart: { _ in true })
        #expect(missing.reading == .init(covered: true, onScreen: false, inFront: 0, ownParts: 0, seeThrough: 0))
        #expect(missing.detail() == "window not listed")
    }
}
