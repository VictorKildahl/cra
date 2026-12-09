import CraCore
import Foundation
import Testing

struct ProfileNetworkSettingsTests {
    @Test func emptySettingsMeanBrowserDefault() throws {
        let settings = try JSONDecoder().decode(ProfileNetworkSettings.self, from: Data(#"{}"#.utf8))

        #expect(settings.proxy == nil)
        #expect(settings.emulation == nil)
        #expect(!settings.proxyManaged)
        #expect(settings.version == 1)
    }

    @Test func persistedSettingsRoundTripWithoutSecrets() throws {
        let proxy = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, username: "alice")
        let emulation = try ProfileEmulationConfiguration(timezoneID: "Europe/Paris")
        let settings = ProfileNetworkSettings(proxy: proxy, emulation: emulation)
        let data = try JSONEncoder().encode(settings)

        #expect(!String(data: data, encoding: .utf8)!.contains("password"))
        #expect(try JSONDecoder().decode(ProfileNetworkSettings.self, from: data) == settings)
    }

    @Test func decodingDefaultsProxyManagementOff() throws {
        let json = #"{"version":1,"emulation":{"timezoneID":"UTC"}}"#
        let settings = try JSONDecoder().decode(ProfileNetworkSettings.self, from: Data(json.utf8))

        #expect(!settings.proxyManaged)
    }

    @Test func persistedProxyManagementRoundTrips() throws {
        let settings = ProfileNetworkSettings(proxyManaged: true)
        let data = try JSONEncoder().encode(settings)

        #expect(try JSONDecoder().decode(ProfileNetworkSettings.self, from: data).proxyManaged)
    }

    @Test func decodingRejectsInvalidPersistedEmulation() {
        let json = #"{"version":1,"emulation":{"timezoneID":"Mars/Olympus"}}"#

        #expect(throws: ProfileEmulationValidationError.invalidTimezone) {
            try JSONDecoder().decode(ProfileNetworkSettings.self, from: Data(json.utf8))
        }
    }
}
