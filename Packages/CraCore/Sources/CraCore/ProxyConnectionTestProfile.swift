/// The hidden Chromium profile used for a one-off proxy connection test. It is deliberately
/// dot-prefixed: it is not a user profile, is not shown in the sidebar, and can be removed before
/// Chromium starts on the next launch.
public enum ProxyConnectionTestProfile {
    public static let directoryPrefix = ".proxy-connection-test-"

    public static func directoryName(profileKey: String) -> String {
        directoryPrefix + profileKey
    }

    public static func isDirectory(_ name: String) -> Bool {
        name.hasPrefix(directoryPrefix)
    }
}
