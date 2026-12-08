import Testing
@testable import CraCore

@Suite struct ChromiumStartFeaturesTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/848"))
    func macOS27TurnsChromesOcclusionCheckerOff() {
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 27) == ["MacOcclusionForceShutoff"])
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 28) == ["MacOcclusionForceShutoff"])
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 26).isEmpty)
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 15).isEmpty)
    }

    /// Chrome on macOS 15 and later shares a screen or a window through macOS's own picker (SCContentSharingPicker),
    /// which needs no Screen Recording permission; Chrome gets it by field trial and Cra doesn't, so Cra turns it on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1194"))
    func screenSharingUsesMacOSsPickerFromSequoia() {
        #expect(ChromiumStartFeatures.all(macOSMajor: 15) == ["UseSCContentSharingPicker"])
        #expect(ChromiumStartFeatures.all(macOSMajor: 26) == ["UseSCContentSharingPicker"])
        #expect(ChromiumStartFeatures.all(macOSMajor: 27) == ["MacOcclusionForceShutoff", "UseSCContentSharingPicker"])
        // Sonoma has no such picker: Chrome's own, with Screen Recording, as before.
        #expect(ChromiumStartFeatures.all(macOSMajor: 14).isEmpty)
    }

    /// Page banners go through UNUserNotificationCenter on every Mac, beside Notify Me's: macOS refused Chromium's
    /// NSUserNotificationCenter banners for good on any Mac where 0.1.65–0.1.67 had used the newer center.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1310"))
    func pageBannersUseTheModernNotificationCenterOnEveryMac() {
        for major in [14, 15, 26, 27] {
            #expect(ChromiumStartFeatures.atStart(macOSMajor: major)
                == ChromiumStartFeatures.all(macOSMajor: major) + ["CraModernNotifications"])
        }
    }

    @Test func aScenarioCanSayWhichMacOSItIs() {
        #expect(ChromiumStartFeatures.macOSMajor(environment: ["CRA_MACOS_MAJOR": "27"], actual: 26) == 27)
        #expect(ChromiumStartFeatures.macOSMajor(environment: [:], actual: 26) == 26)
        #expect(ChromiumStartFeatures.macOSMajor(environment: ["CRA_MACOS_MAJOR": "x"], actual: 26) == 26)
        #expect(ChromiumStartFeatures.major(productVersion: "27.2.1") == 27)
        #expect(ChromiumStartFeatures.major(productVersion: "26.7") == 26)
        #expect(ChromiumStartFeatures.major(productVersion: "") == nil)
    }
}
