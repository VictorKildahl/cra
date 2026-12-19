import CraCore
import Testing

/// Arc's Max pane button (Arc 1.172.2, from its binary: `MaxFeaturesState`): "Turn On All" while some of the
/// features are on, "Turn On Max" with none, "Turn Off Max" with all; a press sets every feature the same.
struct MaxMasterSwitchTests {
    @Test func theButtonSaysWhatItWillDo() {
        #expect(MaxMasterSwitch.title([true, true, true, true]) == "Turn Off Max")
        #expect(MaxMasterSwitch.title([true, false, true, false]) == "Turn On All")
        #expect(MaxMasterSwitch.title([false, false, false, false]) == "Turn On Max")
        #expect(MaxMasterSwitch.title([]) == "Turn On Max", "no feature to count: it offers to turn them on")
    }

    @Test func aPressTurnsEverythingOnUnlessEverythingIsOn() {
        #expect(!MaxMasterSwitch.pressTurnsOn([true, true]))
        #expect(MaxMasterSwitch.pressTurnsOn([true, false]))
        #expect(MaxMasterSwitch.pressTurnsOn([false, false]))
        #expect(MaxMasterSwitch.pressTurnsOn([]))
    }

    @Test func theButtonIsEmphasisedUnlessItTurnsMaxOff() {
        #expect(MaxMasterSwitch.isEmphasised([false, true]))
        #expect(MaxMasterSwitch.isEmphasised([false, false]))
        #expect(!MaxMasterSwitch.isEmphasised([true, true]))
    }
}

/// Settings ▸ AI ▸ Max greys the Enable Max button and every switch that needs Apple Intelligence while the Mac's model can't
/// run. It said why only under the card's features, below the window's bottom edge, so the switches just looked broken
/// (#1964, macOS 27.3). The reason now stands under "Enable Max", where people press, and the footer no longer repeats it.
struct MaxReasonTests {
    static let unavailable: [AppleIntelligenceStatus] = [.off, .preparing, .needsAppleSilicon, .needsAppleSiliconCopy,
                                                         .notOfferedToApps, .needsNewerMacOS, .unavailable]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1964"))
    func enableMaxSaysWhyMaxCantTurnOn() {
        for status in Self.unavailable {
            #expect(MaxMasterSwitch.reason(status) == status.explanation, "\(status)")
            #expect(MaxMasterSwitch.footnote(status) == nil, "\(status): said once, at the top")
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1964"))
    func withAppleIntelligenceTheFooterSaysWhereItRuns() {
        #expect(MaxMasterSwitch.reason(.available) == nil)
        #expect(MaxMasterSwitch.footnote(.available) == AppleIntelligenceStatus.available.explanation)
    }
}
