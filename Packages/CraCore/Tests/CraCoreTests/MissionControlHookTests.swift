import CoreGraphics
import CraCore
import Foundation
import Testing

/// `cra://debug?missionControl=close`, the #698 scenario's hook. On the Nightly's macOS 27.0 runner the Dock never
/// listed Mission Control's window, so `close` thought it was closed and left it up: WindowManager's windows stayed
/// over the screen and the seven scenarios after it in that job failed with "WindowManager is in front" (7 Dec 2026).
@Suite struct MissionControlHookTests {
    @Test func closeTogglesWhatItSeesAndPressesEscapeForWhatItOpenedButCannotSee() {
        #expect(WindowCoverage.missionControlClose(showing: true, openedHere: true) == .toggle)
        #expect(WindowCoverage.missionControlClose(showing: true, openedHere: false) == .toggle)
        // Opened by the hook, not seen: Escape closes Mission Control and opens nothing.
        #expect(WindowCoverage.missionControlClose(showing: false, openedHere: true) == .escape)
        // Not opened here and not seen: Mission Control.app would open it.
        #expect(WindowCoverage.missionControlClose(showing: false, openedHere: false) == .nothing)
    }

    @Test func theReadoutNamesAnOwnersWindowsAboveTheDesktop() {
        func window(_ number: Int, owner: String, layer: Int, _ w: Double, _ h: Double) -> [String: Any] {
            ["kCGWindowNumber": NSNumber(value: number), "kCGWindowOwnerPID": NSNumber(value: 345), "kCGWindowOwnerName": owner,
             "kCGWindowLayer": NSNumber(value: layer), "kCGWindowIsOnscreen": true,
             "kCGWindowBounds": ["X": NSNumber(value: 0), "Y": NSNumber(value: 0), "Width": NSNumber(value: w), "Height": NSNumber(value: h)]]
        }
        let list = [window(1, owner: "WindowManager", layer: 19, 1728, 1117), window(2, owner: "Cra", layer: 0, 1200, 800),
                    window(3, owner: "WindowManager", layer: 14, 300, 200),
                    window(4, owner: "WindowManager", layer: Int(Int32.min) + 26, 1728, 1117)]
        #expect(WindowCoverage.windows(of: "WindowManager", list) == "19 1728x1117, 14 300x200")
        #expect(WindowCoverage.windows(of: "Dock", list) == "none")
    }
}
