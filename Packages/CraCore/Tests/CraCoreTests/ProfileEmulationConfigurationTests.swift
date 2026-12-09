import Testing
@testable import CraCore

struct ProfileEmulationConfigurationTests {
    @Test func emptyConfigurationHasNoCommands() throws {
        let emulation = try ProfileEmulationConfiguration()
        #expect(!emulation.hasOverrides)
        #expect(emulation.overrideCommands.isEmpty)
    }

    @Test func acceptsIndependentNetworkAndDeviceOverrides() throws {
        let emulation = try ProfileEmulationConfiguration(
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)",
            acceptLanguage: "fr-FR,fr;q=0.9,en;q=0.8",
            viewportWidth: 390,
            viewportHeight: 844,
            deviceScaleFactor: 3,
            mobile: true,
            timezoneID: "Europe/Paris",
            latitude: 48.8566,
            longitude: 2.3522,
            accuracy: 25,
            touchEnabled: true,
            maxTouchPoints: 5
        )

        #expect(emulation.hasOverrides)
        #expect(emulation.overrideCommands.count == 5)
        #expect(emulation.overrideCommands.map(\.method) == [
            "Emulation.setUserAgentOverride",
            "Emulation.setDeviceMetricsOverride",
            "Emulation.setTimezoneOverride",
            "Emulation.setGeolocationOverride",
            "Emulation.setTouchEmulationEnabled",
        ])
    }

    @Test func desktopAndMobilePresetsProduceValidConfigurations() throws {
        for preset in ProfileEmulationPreset.allCases {
            let configuration = try preset.configuration()

            #expect(configuration.hasOverrides)
            #expect(!configuration.overrideCommands.isEmpty)
        }

        let windows = try ProfileEmulationPreset.windowsDesktop.configuration()
        #expect(windows.userAgent?.contains("Windows NT 10.0") == true)
        #expect(windows.mobile == false)

        let android = try ProfileEmulationPreset.androidMobile.configuration()
        #expect(android.userAgent?.contains("Android 14") == true)
        #expect(android.mobile == true)
        #expect(android.touchEnabled == true)

        let phoneViewport = try ProfileEmulationPreset.phoneSizedViewport.configuration()
        #expect(phoneViewport.viewportWidth == 390)
        #expect(phoneViewport.viewportHeight == 844)
        #expect(phoneViewport.userAgent == nil)
    }

    @Test func applicationCommandsClearRemovedGroupsBeforeApplyingCurrentOverrides() throws {
        let configuration = try ProfileEmulationConfiguration(timezoneID: "Europe/Paris")
        let methods = configuration.applicationCommands.map(\.method)

        #expect(methods == ProfileEmulationConfiguration.resetCommands.map(\.method) + ["Emulation.setTimezoneOverride"])
    }

    @Test func emitsDeterministicProtocolJSON() throws {
        let emulation = try ProfileEmulationConfiguration(
            userAgent: "ExampleAgent/1.0",
            acceptLanguage: "en-US,en;q=0.9",
            viewportWidth: 800,
            viewportHeight: 600,
            deviceScaleFactor: 2,
            mobile: false,
            timezoneID: "UTC",
            latitude: 1,
            longitude: 2,
            accuracy: 3,
            touchEnabled: true,
            maxTouchPoints: 2
        )

        #expect(emulation.overrideCommands[0].paramsJSON == #"{"acceptLanguage":"en-US,en;q=0.9","userAgent":"ExampleAgent/1.0"}"#)
        #expect(emulation.overrideCommands[1].paramsJSON == #"{"deviceScaleFactor":2,"height":600,"mobile":false,"width":800}"#)
        #expect(emulation.overrideCommands[2].paramsJSON == #"{"timezoneId":"UTC"}"#)
        #expect(emulation.overrideCommands[3].paramsJSON == #"{"accuracy":3,"latitude":1,"longitude":2}"#)
        #expect(emulation.overrideCommands[4].paramsJSON == #"{"enabled":true,"maxTouchPoints":2}"#)
    }

    @Test func resetCommandsRestoreBrowserDefaults() {
        #expect(ProfileEmulationConfiguration.resetCommands.map(\.method) == [
            "Emulation.setUserAgentOverride",
            "Emulation.clearDeviceMetricsOverride",
            "Emulation.setTimezoneOverride",
            "Emulation.clearGeolocationOverride",
            "Emulation.setTouchEmulationEnabled",
        ])
        #expect(ProfileEmulationConfiguration.resetCommands.allSatisfy { !$0.paramsJSON.contains("ExampleAgent") })
    }

    @Test func rejectsMalformedValues() {
        #expect(throws: ProfileEmulationValidationError.invalidUserAgent) { try ProfileEmulationConfiguration(userAgent: "") }
        #expect(throws: ProfileEmulationValidationError.invalidUserAgent) { try ProfileEmulationConfiguration(userAgent: "bad\nagent") }
        #expect(throws: ProfileEmulationValidationError.invalidAcceptLanguage) { try ProfileEmulationConfiguration(acceptLanguage: "not a language") }
        #expect(throws: ProfileEmulationValidationError.invalidAcceptLanguage) { try ProfileEmulationConfiguration(userAgent: "Agent", acceptLanguage: "en;q=0.") }
        #expect(throws: ProfileEmulationValidationError.invalidAcceptLanguage) { try ProfileEmulationConfiguration(acceptLanguage: "en-US") }
        #expect(throws: ProfileEmulationValidationError.invalidViewport) { try ProfileEmulationConfiguration(viewportWidth: 800) }
        #expect(throws: ProfileEmulationValidationError.invalidViewport) { try ProfileEmulationConfiguration(viewportWidth: 0, viewportHeight: 600) }
        #expect(throws: ProfileEmulationValidationError.invalidViewport) { try ProfileEmulationConfiguration(viewportWidth: 800, viewportHeight: 600, deviceScaleFactor: 0) }
        #expect(throws: ProfileEmulationValidationError.invalidTimezone) { try ProfileEmulationConfiguration(timezoneID: "Mars/Olympus") }
        #expect(throws: ProfileEmulationValidationError.invalidGeolocation) { try ProfileEmulationConfiguration(latitude: 91, longitude: 0, accuracy: 1) }
        #expect(throws: ProfileEmulationValidationError.invalidGeolocation) { try ProfileEmulationConfiguration(latitude: 0, longitude: 181, accuracy: 1) }
        #expect(throws: ProfileEmulationValidationError.invalidGeolocation) { try ProfileEmulationConfiguration(latitude: 0, longitude: 0) }
        #expect(throws: ProfileEmulationValidationError.invalidTouchEmulation) { try ProfileEmulationConfiguration(touchEnabled: true) }
        #expect(throws: ProfileEmulationValidationError.invalidTouchEmulation) { try ProfileEmulationConfiguration(touchEnabled: true, maxTouchPoints: 0) }
    }
}
