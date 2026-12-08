import CraCore
import Foundation
import Testing

struct ProfileNetworkConfigurationTests {
    @Test func chromiumFixedServerPreferenceForHTTP() throws {
        let config = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)

        #expect(config.chromiumServer == "proxy.example.com:8080")
        #expect(config.chromiumPreferenceJSON == #"{"mode":"fixed_servers","server":"proxy.example.com:8080"}"#)
    }

    @Test func chromiumServerSchemesMatchChromium() throws {
        #expect(try ProfileNetworkConfiguration(scheme: .https, host: "secure.example.com", port: 8443).chromiumServer == "https://secure.example.com:8443")
        #expect(try ProfileNetworkConfiguration(scheme: .socks4, host: "socks.example.com", port: 1080).chromiumServer == "socks4://socks.example.com:1080")
        #expect(try ProfileNetworkConfiguration(scheme: .socks5, host: "socks.example.com", port: 1080).chromiumServer == "socks5://socks.example.com:1080")
    }

    @Test func acceptsHostnamesIPv4AndIPv6() throws {
        #expect(try ProfileNetworkConfiguration(scheme: .http, host: "localhost", port: 1).host == "localhost")
        #expect(try ProfileNetworkConfiguration(scheme: .http, host: "192.0.2.10", port: 65535).host == "192.0.2.10")
        #expect(try ProfileNetworkConfiguration(scheme: .http, host: "[2001:db8::1]", port: 8080).host == "[2001:db8::1]")
        #expect(try ProfileNetworkConfiguration(scheme: .http, host: "2001:db8::1", port: 8080).host == "[2001:db8::1]")
        #expect(try ProfileNetworkConfiguration(scheme: .http, host: "2001:0DB8:0000:0000:0000:0000:0000:0001", port: 8080).host == "[2001:db8::1]")
    }

    @Test func rejectsMalformedHostPortAndCredentials() {
        #expect(throws: ProxyValidationError.emptyHost) { try ProfileNetworkConfiguration(scheme: .http, host: "", port: 8080) }
        #expect(throws: ProxyValidationError.invalidHost) { try ProfileNetworkConfiguration(scheme: .http, host: " proxy.example.com", port: 8080) }
        #expect(throws: ProxyValidationError.invalidHost) { try ProfileNetworkConfiguration(scheme: .http, host: "proxy/example.com", port: 8080) }
        #expect(throws: ProxyValidationError.invalidHost) { try ProfileNetworkConfiguration(scheme: .http, host: "user@proxy.example.com", port: 8080) }
        // Chromium canonicalizes an IPv4-looking host's trailing dot away; accepting Cra's spelling
        // unchanged would make its exact credential authority differ from the proxy challenge's.
        #expect(throws: ProxyValidationError.invalidHost) { try ProfileNetworkConfiguration(scheme: .http, host: "192.0.2.10.", port: 8080) }
        #expect(throws: ProxyValidationError.invalidPort) { try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 0) }
        #expect(throws: ProxyValidationError.invalidPort) { try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 65536) }
        #expect(throws: ProxyValidationError.credentialsUnsupported) { try ProfileNetworkConfiguration(scheme: .socks5, host: "proxy.example.com", port: 1080, username: "u") }
    }

    @Test func bypassListIsValidatedAndEncoded() throws {
        let config = try ProfileNetworkConfiguration(
            scheme: .http,
            host: "proxy.example.com",
            port: 8080,
            bypassList: ["internal.example.com", "*.local", "<local>"]
        )

        #expect(config.chromiumPreferenceJSON == #"{"bypass_list":"internal.example.com,*.local,<local>","mode":"fixed_servers","server":"proxy.example.com:8080"}"#)
        #expect(throws: ProxyValidationError.invalidBypassEntry) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, bypassList: [""])
        }
        #expect(throws: ProxyValidationError.invalidBypassEntry) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, bypassList: ["bad entry"])
        }
        #expect(throws: ProxyValidationError.invalidBypassEntry) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, bypassList: ["bad\u{0}entry"])
        }
    }

    @Test func proxiedProfilesDisableNonProxiedWebRTCUDP() throws {
        let config = try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080)

        #expect(config.webRTCIPHandlingPolicy == "disable_non_proxied_udp")
    }

    @Test func logSummaryNeverContainsCredentials() throws {
        let config = try ProfileNetworkConfiguration(scheme: .https, host: "proxy.example.com", port: 8443, username: "secret-user")

        #expect(config.logSummary == "https proxy.example.com:8443")
        #expect(!config.logSummary.contains("secret-user"))
    }

    @Test func decodingValidatesAndDefaultsNewFields() throws {
        let json = #"{"scheme":"http","host":"proxy.example.com","port":8080}"#
        let config = try JSONDecoder().decode(ProfileNetworkConfiguration.self, from: Data(json.utf8))

        #expect(config.username == nil)
        #expect(config.bypassList == [])

        let badPort = #"{"scheme":"http","host":"proxy.example.com","port":0}"#
        #expect(throws: ProxyValidationError.invalidPort) {
            try JSONDecoder().decode(ProfileNetworkConfiguration.self, from: Data(badPort.utf8))
        }
    }

    @Test func rejectsEmptyAndControlUsernames() {
        #expect(throws: ProxyValidationError.invalidUsername) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, username: "")
        }
        #expect(throws: ProxyValidationError.invalidUsername) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, username: "bad:name")
        }
        #expect(throws: ProxyValidationError.invalidUsername) {
            try ProfileNetworkConfiguration(scheme: .http, host: "proxy.example.com", port: 8080, username: "bad\nname")
        }
    }
}
