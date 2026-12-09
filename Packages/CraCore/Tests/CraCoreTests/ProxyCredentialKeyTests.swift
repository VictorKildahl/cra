import CraCore
import Foundation
import Testing

struct ProxyCredentialKeyTests {
    @Test func serviceAndAccountAreStable() throws {
        let config = try ProfileNetworkConfiguration(scheme: .https, host: "PROXY.example.com", port: 8443, username: "alice")

        #expect(ProxyCredentialKey.service == "dk.kildahl.cra.proxy-credentials")
        #expect(ProxyCredentialKey.account(profileKey: "default", configuration: config) == "default/https/proxy.example.com:8443/alice")
    }

    @Test func profileKeysAreLocalStableStrings() {
        let id = UUID(uuidString: "A7E731E4-4144-4BE1-88F4-B71C9C9B1111")!

        #expect(ProxyCredentialKey.profileKey(nil) == "default")
        #expect(ProxyCredentialKey.profileKey(id) == "a7e731e4-4144-4be1-88f4-b71c9c9b1111")
    }
}
