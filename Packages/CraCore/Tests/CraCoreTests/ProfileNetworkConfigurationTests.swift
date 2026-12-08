import CraCore
import Foundation
import Testing

struct ProfileNetworkConfigurationTests {
    @Test func chromiumFixedServerPreferenceForHTTP() throws {
        let config = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)

        #expect(config.chromiumServer == "proxy.example.com:8080")
        #expect(config.chromiumPreferenceJSON == #"{"mode":"fixed_servers","server":"proxy.example.com:8080"}"#)
    }
}
