import CraCore
import Testing

/// The browser window's traffic lights keep the system's spacing (issue #445).
struct TrafficLightLayoutTests {
    /// macOS 15 lays the buttons out 20 pt apart (14 pt wide, 6 pt gaps); they move to x 13 and
    /// stay 20 pt apart, not Cra's old 24.
    @Test(.bug("https://github.com/crabrowser/cra/issues/445"))
    func sequoiaKeepsItsSpacing() {
        #expect(TrafficLightLayout.originsX(system: [7, 27, 47]) == [13, 33, 53])
    }

    /// macOS 26 lays them out 23 pt apart (AppKit at 9/32/55 in this window style); Arc's lights
    /// sit at 13/36/59 (AX 12/35/58, 1 pt outset).
    @Test(.bug("https://github.com/crabrowser/cra/issues/445"))
    func tahoeMatchesArc() {
        #expect(TrafficLightLayout.originsX(system: [9, 32, 55]) == [13, 36, 59])
    }

    /// On macOS 26 a Cra linked on its SDK gets the glass buttons, 23 pt apart; 0.1.59, which recorded SDK 14.0, got
    /// macOS 14's flat ones 20 pt apart (measured on macOS 26.7 with the same window linked on SDK 27.2 and marked 14.0
    /// by vtool: close/minimize at 9/32 against 7/27). On macOS 15 20 pt is its own look.
    @Test(.bug("https://github.com/crabrowser/cra/issues/876"))
    func onlyTheSystemsOwnButtonsAreItsLook() {
        #expect(TrafficLightLayout.isCurrentLook(pitch: 23, macOSMajor: 26))
        #expect(TrafficLightLayout.isCurrentLook(pitch: 23, macOSMajor: 27))
        #expect(!TrafficLightLayout.isCurrentLook(pitch: 20, macOSMajor: 26))
        #expect(TrafficLightLayout.isCurrentLook(pitch: 20, macOSMajor: 15))
        #expect(!TrafficLightLayout.isCurrentLook(pitch: 23, macOSMajor: 15))
    }

    /// Already in place (each layout pass runs this again): nothing moves.
    @Test func alreadyPlacedStaysPut() {
        #expect(TrafficLightLayout.originsX(system: [13, 33, 53]) == [13, 33, 53])
        #expect(TrafficLightLayout.originsX(system: []) == [])
    }
}

/// The window's own traffic lights around full screen with the sidebar hidden (GitHub #1175).
struct WindowButtonsHiddenTests {
    /// The report: leaving full screen with the sidebar hidden, the lights showed at the window's corner over the page
    /// through the whole exit and went late. They go as the exit starts now.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1175"))
    func theyGoAsFullScreenStartsToEnd() {
        #expect(TrafficLightLayout.windowButtonsHidden(sidebarHidden: true, fullScreen: true, leavingFullScreen: true))
    }

    /// Full screen with the sidebar hidden keeps them for the title bar at the top (#308); a window hides them (Arc).
    @Test func fullScreenKeepsThemAndAWindowHidesThem() {
        #expect(!TrafficLightLayout.windowButtonsHidden(sidebarHidden: true, fullScreen: true, leavingFullScreen: false))
        #expect(TrafficLightLayout.windowButtonsHidden(sidebarHidden: true, fullScreen: false, leavingFullScreen: false))
    }

    /// A docked sidebar always shows them, in full screen, out of it and on the way.
    @Test func aShownSidebarAlwaysHasThem() {
        for fullScreen in [false, true] {
            for leaving in [false, true] {
                #expect(!TrafficLightLayout.windowButtonsHidden(sidebarHidden: false, fullScreen: fullScreen, leavingFullScreen: leaving))
            }
        }
    }
}

/// The floating sidebar's panel never keeps a full-screen window from leaving full screen (GitHub #1175).
struct FloatingPanelFullScreenRoleTests {
    /// The report: after the sidebar slid out in full screen, the window couldn't leave it properly. Over a full-screen
    /// window the panel only rides along.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1175"))
    func overAFullScreenWindowThePanelRidesAlong() {
        #expect(TrafficLightLayout.floatingPanelRole(windowFullScreen: true) == .auxiliary)
    }

    /// The report (0.1.63, macOS 27): Cra reopened in full screen, the pointer touched the left edge and the hidden
    /// sidebar came out, and the screen slid to the desktop: an empty desktop with Cra still in the menu bar, and the
    /// sidebar blurring the desktop instead of the page. A full-screen-capable panel can't share a full-screen window's
    /// Space, so macOS took the screen to the panel. Over a full-screen window it rides along, on that window's Space.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1177"))
    func theSidebarOutOverAFullScreenWindowStaysOnItsSpace() {
        let role = TrafficLightLayout.floatingPanelRole(windowFullScreen: true)
        #expect(role == .auxiliary)
        #expect(role != .primary)
    }

    /// In a window it stays full-screen capable, which gives its green button the arrows (#1107).
    @Test func inAWindowItKeepsTheFullScreenArrows() {
        #expect(TrafficLightLayout.floatingPanelRole(windowFullScreen: false) == .primary)
    }
}

/// The window's own traffic lights once full screen has ended with the sidebar hidden (GitHub #1177).
struct WindowButtonsAfterFullScreenTests {
    /// The report, on 0.1.64: out of full screen with the sidebar hidden, the lights stayed in the window over the
    /// toolbar's buttons. They were hidden as the exit started (#1175) and AppKit, putting the title bar back into the
    /// window, showed them again; nothing changed for Cra then, so it never hid them again. The end of a way into or
    /// out of full screen sets them again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1177"))
    func theEndOfFullScreenSetsThemAgain() {
        #expect(TrafficLightLayout.setsWindowButtons(hidden: true, applied: true, fullScreenChanged: true))
    }

    /// Otherwise only a change sets them, so the sidebar's slide animates them once.
    @Test func otherwiseOnlyAChangeSetsThem() {
        #expect(!TrafficLightLayout.setsWindowButtons(hidden: true, applied: true, fullScreenChanged: false))
        #expect(!TrafficLightLayout.setsWindowButtons(hidden: false, applied: false, fullScreenChanged: false))
        #expect(TrafficLightLayout.setsWindowButtons(hidden: true, applied: false, fullScreenChanged: false))
        #expect(TrafficLightLayout.setsWindowButtons(hidden: false, applied: true, fullScreenChanged: false))
    }

    /// The red close button looked smaller than the other two on macOS 27 (beOne61, #1548): Cra draws none of them,
    /// AppKit does, and they stay three equal discs, the same size on one row, evenly spaced and equally opaque. What
    /// made the red one look smaller is macOS 27's light rim, which on a mid-light sidebar is the background's own
    /// lightness on red only.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1548"))
    func theThreeLightsAreEqualDiscs() {
        let tahoe = [TrafficLightLayout.Light(x: 13, y: 9, width: 14, height: 14, alpha: 1),
                     .init(x: 36, y: 9, width: 14, height: 14, alpha: 1), .init(x: 59, y: 9, width: 14, height: 14, alpha: 1)]
        #expect(TrafficLightLayout.equalDiscs(tahoe))
        var smaller = tahoe; smaller[0] = .init(x: 14, y: 10, width: 12, height: 12, alpha: 1)
        #expect(!TrafficLightLayout.equalDiscs(smaller))
        var faded = tahoe; faded[0].alpha = 0.8
        #expect(!TrafficLightLayout.equalDiscs(faded))
        var off = tahoe; off[0].x = 11
        #expect(!TrafficLightLayout.equalDiscs(off))
        #expect(!TrafficLightLayout.equalDiscs(Array(tahoe.prefix(2))))
    }
}

/// ⌘S slides the docked sidebar, and the window's traffic lights ride in its top row (GitHub #2022).
struct SidebarSlideLightsTests {
    /// A docked sidebar sliding in or out takes the lights with it; into the floating panel, or with a page in full
    /// screen, they keep their fade.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2022"))
    func onlyTheDockedSlideCarriesThem() {
        #expect(TrafficLightLayout.windowButtonsRideSlide(sidebarFloats: false, pageFullScreen: false))
        #expect(!TrafficLightLayout.windowButtonsRideSlide(sidebarFloats: true, pageFullScreen: false))
        #expect(!TrafficLightLayout.windowButtonsRideSlide(sidebarFloats: false, pageFullScreen: true))
    }

    /// A 264 pt sidebar halfway in from the left: the lights are 132 pt left of their spot, and at it once docked.
    /// On the right the sidebar comes in from the window's right edge and the lights with it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2022"))
    func theyKeepTheSidebarsDistance() {
        #expect(TrafficLightLayout.slideShift(sidebarX: -132, dockedX: 0) == -132)
        #expect(TrafficLightLayout.slideShift(sidebarX: -264, dockedX: 0) == -264)
        #expect(TrafficLightLayout.slideShift(sidebarX: 0, dockedX: 0) == 0)
        #expect(TrafficLightLayout.slideShift(sidebarX: 1100, dockedX: 936) == 164)
    }
}

/// The floating sidebar drawn in the window takes the window's own lights into its top row, on either side.
struct FloatingSidebarLightsTests {
    /// A 328 pt sidebar resting 5 pt in: from the docked spot, the lights go 5 pt right on the left, 5 pt left on the right.
    @Test func theyGoFromTheDockedSpotToTheFloatingOne() {
        #expect(TrafficLightLayout.floatingShift(sidebarX: 5, dockedX: 0, retreat: 0, side: .left) == 5)
        #expect(TrafficLightLayout.floatingShift(sidebarX: 947, dockedX: 952, retreat: 0, side: .right) == -5)
    }

    /// As the Library comes in the sidebar backs out by its own edge, and the lights with it.
    @Test func theyBackOutWithTheSidebar() {
        #expect(TrafficLightLayout.floatingShift(sidebarX: 5, dockedX: 0, retreat: 100, side: .left) == -95)
        #expect(TrafficLightLayout.floatingShift(sidebarX: 947, dockedX: 952, retreat: 100, side: .right) == 95)
    }
}

/// A light hanging below AppKit's title bar takes a press on all of it (GitHub #2507).
struct TrafficLightPressTests {
    /// Three lights in an 880 pt tall window, their middle `centre` below its top.
    private func lights(centre: Double, pitch: Double) -> [TrafficLightLayout.Light] {
        (0..<3).map { .init(x: 18 + Double($0) * pitch, y: 880 - centre - 7, width: 14, height: 14, alpha: 1) }
    }

    /// The sidebar slid out puts them 29 pt down. macOS 15's bar ends at 28, above their middle; macOS 26's at 32.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2507"), arguments: [(28.0, 20.0), (32.0, 23.0)])
    func aPressBelowTheBarGoesToTheLightItIsOn(bar: Double, pitch: Double) throws {
        let row = lights(centre: 29, pitch: pitch), bottom = 880 - bar
        for light in row {
            for y in stride(from: light.y, to: bottom, by: 1) {
                let height = try #require(TrafficLightLayout.pressHeight(x: light.x + 7, y: y, lights: row, barBottom: bottom))
                #expect(height > bottom && height < light.y + light.height)
            }
        }
    }

    /// The middle of the close button, where people press: below macOS 15's bar, in macOS 26's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2507"))
    func theMiddleNeedsItOnlyBeforeMacOS26() {
        #expect(TrafficLightLayout.pressHeight(x: 25, y: 851, lights: lights(centre: 29, pitch: 20), barBottom: 852) == 855)
        #expect(TrafficLightLayout.pressHeight(x: 25, y: 851, lights: lights(centre: 29, pitch: 23), barBottom: 848) == nil)
    }

    /// Between two lights, beside them, under them and with none shown, a press is the window's own.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2507"))
    func aPressOnNoLightStaysWhereItIs() {
        let row = lights(centre: 29, pitch: 20)
        #expect(TrafficLightLayout.pressHeight(x: 35, y: 847, lights: row, barBottom: 852) == nil)
        #expect(TrafficLightLayout.pressHeight(x: 10, y: 847, lights: row, barBottom: 852) == nil)
        #expect(TrafficLightLayout.pressHeight(x: 25, y: 843, lights: row, barBottom: 852) == nil)
        #expect(TrafficLightLayout.pressHeight(x: 25, y: 847, lights: [], barBottom: 852) == nil)
        // Wholly under the bar there is no part to press.
        #expect(TrafficLightLayout.pressHeight(x: 25, y: 837, lights: lights(centre: 43, pitch: 20), barBottom: 852) == nil)
    }
}
