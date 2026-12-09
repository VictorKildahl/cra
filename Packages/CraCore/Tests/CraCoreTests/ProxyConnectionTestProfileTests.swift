import Testing
@testable import CraCore

@Test("connection-test profiles are hidden and tied to their source profile")
func connectionTestProfileNames() {
    let name = ProxyConnectionTestProfile.directoryName(profileKey: "default")
    #expect(name == ".proxy-connection-test-default")
    #expect(ProxyConnectionTestProfile.isDirectory(name))
    #expect(!ProxyConnectionTestProfile.isDirectory("Profile .proxy-connection-test-default"))
    #expect(!ProxyConnectionTestProfile.isDirectory("Default"))
}
