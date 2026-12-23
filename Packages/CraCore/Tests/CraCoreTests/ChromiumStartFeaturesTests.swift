import Testing
@testable import CraCore

@Suite struct ChromiumStartFeaturesTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/848"))
    func macOS27TurnsChromesOcclusionCheckerOff() {
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 27) == ["MacOcclusionForceShutoff"])
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 28) == ["MacOcclusionForceShutoff"])
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 26).isEmpty)
        #expect(ChromiumStartFeatures.enabled(macOSMajor: 15).isEmpty)
    }

    /// Chrome on macOS 15 and later shares a screen or a window through macOS's own picker (SCContentSharingPicker),
    /// which needs no Screen Recording permission; Chrome gets it by field trial and Cra doesn't, so Cra turns it on.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1194"))
    func screenSharingUsesMacOSsPickerFromSequoia() {
        #expect(ChromiumStartFeatures.all(macOSMajor: 15) == ["UseSCContentSharingPicker"])
        #expect(ChromiumStartFeatures.all(macOSMajor: 26) == ["UseSCContentSharingPicker"])
        #expect(ChromiumStartFeatures.all(macOSMajor: 27) == ["MacOcclusionForceShutoff", "UseSCContentSharingPicker"])
        // Sonoma has no such picker: Chrome's own, with Screen Recording, as before.
        #expect(ChromiumStartFeatures.all(macOSMajor: 14).isEmpty)
    }

    /// Page banners go through UNUserNotificationCenter on every Mac, beside Notify Me's: macOS refused Chromium's
    /// NSUserNotificationCenter banners for good on any Mac where 0.1.65–0.1.67 had used the newer center.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1310"))
    func pageBannersUseTheModernNotificationCenterOnEveryMac() {
        for major in [14, 15, 26, 27] {
            #expect(ChromiumStartFeatures.atStart(macOSMajor: major)
                == ChromiumStartFeatures.all(macOSMajor: major) + ["CraModernNotifications"])
        }
    }

    /// A Cra whose bundle identifier macOS can't read (its Info.plist unreadable for this account) ended at every launch:
    /// the engine asked for UNUserNotificationCenter for page banners, and macOS raised "could not determine
    /// bundleIdentifier of the application". There the engine isn't told to; page banners stay on the older center.
    @Test(.bug(id: "crash-notifications-no-bundle-id"))
    func withoutABundleIdentifierPageBannersLeaveUNUserNotificationCenterAlone() {
        for major in [14, 15, 26, 27] {
            #expect(ChromiumStartFeatures.atStart(macOSMajor: major, notificationCenterUsable: false)
                == ChromiumStartFeatures.all(macOSMajor: major))
            #expect(ChromiumStartFeatures.atStart(macOSMajor: major, notificationCenterUsable: true)
                == ChromiumStartFeatures.atStart(macOSMajor: major))
        }
        #expect(ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: "dk.kildahl.cra",
                                                               bundlePath: "/Applications/Cra.app"))
        #expect(!ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: nil, bundlePath: "/Applications/Cra.app"))
        #expect(!ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: "", bundlePath: "/Applications/Cra.app"))
        // The Cra binary run on its own (a build folder, a harness): its bundle is the folder it's in.
        #expect(!ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: "dk.kildahl.cra", bundlePath: "/tmp/build"))
    }

    /// An installed site's notifications are posted by its own launcher in Applications ▸ Cra Apps, so macOS shows
    /// the site's icon and name, as Chrome's and Safari's web apps do, instead of Cra's icon with the site's host under
    /// the title. Chrome turns its switch for that on by field trial, which Cra doesn't get. The launcher asks macOS
    /// under its own bundle identifier, so this doesn't hang on whether Cra's own process can use the center.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2071"))
    func installedSitesNotifyUnderTheirOwnIcon() {
        for major in [14, 15, 26, 27] {
            for usable in [true, false] {
                #expect(ChromiumStartFeatures.forEngine(macOSMajor: major, notificationCenterUsable: usable)
                    == ChromiumStartFeatures.atStart(macOSMajor: major, notificationCenterUsable: usable)
                        + ["AppShimNotificationAttribution"])
            }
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

    @Test func launchAddsBackgroundWebGLMemoryFeatures() {
        for major in [14, 15, 26, 27] {
            for usable in [true, false] {
                #expect(ChromiumStartFeatures.launch(macOSMajor: major, notificationCenterUsable: usable)
                    == ChromiumStartFeatures.forEngine(macOSMajor: major, notificationCenterUsable: usable)
                        + ["WebGLDeleteBuffersInBackground", "WebGLDiscardBackBuffer", "OffscreenCanvasPropagateVisibility"]
                        + ChromiumStartFeatures.extensionPriority)
            }
        }
    }

    /// On a busy Mac, Dashlane's popup took about 5 s to open: Chromium runs extension processes at background priority,
    /// and the switches that raise them are off by default in Chromium 159.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2499"))
    func extensionsRunAtAVisiblePagesPriority() {
        for major in [14, 15, 26, 27] {
            for usable in [true, false] {
                let features = ChromiumStartFeatures.launch(macOSMajor: major, notificationCenterUsable: usable)
                #expect(features.contains("ExtensionServiceWorkerVoter"))
                #expect(features.contains("PMLoadingPageVoterV2"))
                #expect(features.contains("PMWithheldFromViewVoter"))
            }
        }
    }
}
