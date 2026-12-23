import Foundation

/// A matched JavaScript Quick Action. The snippet is a function body, not a function the user has to declare.
public struct QuickActionInvocation: Equatable, Sendable {
    public let alias: String
    public let script: String
    public let args: [String]
    public let currentURL: String?

    public static let template = """
        // args: words after the alias. currentURL: the page URL, or null.
        // Return an HTTP(S) URL, or null to search normally.
        return null;
        """

    #if os(macOS)
    /// The existing plugin host bounds execution and gives the snippet no page, file or network access.
    public func resolve(executable: URL, timeout: TimeInterval = 0.25) -> String? {
        var input: [String: Any] = ["args": args]
        if let currentURL { input["currentURL"] = currentURL }
        guard let data = try? JSONSerialization.data(withJSONObject: input) else { return nil }
        // Check the JavaScript type before JSON can turn boxed strings or objects with toJSON into strings.
        let wrapped = """
            return {run({ args, currentURL = null }) {
                const resolve = () => {
            \(script)
                };
                const result = resolve();
                return typeof result === "string" ? result : null;
            }};
            """
        // No session origins are granted. A failed invocation leaves the original command-bar query untouched.
        guard let result = try? LiveFolderPluginProcess.invoke(executable: executable, script: wrapped, method: "run",
                                                               input: data, origins: [], timeout: timeout,
                                                               fetch: { _ in throw LiveFolderPluginError.executionFailed("Quick Actions cannot fetch") }),
              let value = try? JSONDecoder().decode(String.self, from: result), value.utf8.count <= 8192 else { return nil }
        return QuickActions.validURL(value)
    }
    #endif
}
