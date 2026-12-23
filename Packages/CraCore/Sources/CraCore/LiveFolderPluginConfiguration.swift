import Foundation

public struct LiveFolderPluginConfiguration: Codable, Equatable {
    public static func normalizedAddress(_ input: String, allowQuery: Bool = false) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var url = URLComponents(string: text.contains("://") ? text : "https://\(text)"),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              allowQuery || url.query == nil, url.fragment == nil else { return nil }
        url.scheme = url.scheme?.lowercased()
        url.host = host.lowercased()
        if (url.scheme == "https" && url.port == 443) || (url.scheme == "http" && url.port == 80) { url.port = nil }
        if let port = url.port, !(1...65535).contains(port) { return nil }
        while url.path.hasSuffix("/") { url.path.removeLast() }
        return url.url?.absoluteString
    }
    public var id: String
    public var settings: [String: String]
    public var filters: [String]
    public var state: [String: String]
    public var sessionOrigins: [String]
    public var snapshot: LiveFolderPluginSnapshot?
    public var snapshotFilters: [String]?
    public var snapshotSettings: [String: String]?
    public var signIn: LiveFolderPluginSnapshot.Action?
    public var signInWarning: String?
    public var emptyText: String?
    public var failureText: String?
    public var failureURL: String?
    public var instanceLabel: String?
    public var detailLabel: String?

    public init(id: String, settings: [String: String], filters: [String],
                state: [String: String] = [:], sessionOrigins: [String]) {
        self.id = id
        self.settings = settings
        self.filters = filters
        self.state = state
        self.sessionOrigins = sessionOrigins
    }

    /// The presentation's sign-in switch, kept in `settings` (the plug-in reads it too): only "off" is
    /// stored, so folders from before it read as required.
    public static let signInRequiredKey = "signInRequired"

    public var signInRequired: Bool {
        get { settings[Self.signInRequiredKey] != "false" }
        set { settings[Self.signInRequiredKey] = newValue ? nil : "false" }
    }

    /// The last answer's warning and sign-in rows, unless the sign-in switch is off (#1279).
    public var heldBackWarning: String? { signInRequired ? snapshot?.warning : nil }
    public var heldBackActions: [LiveFolderPluginSnapshot.Action] { signInRequired ? snapshot?.actions ?? [] : [] }

    public func selectedOption(for group: LiveFolderPluginPresentation.OptionGroup) -> String? {
        if let value = settings[group.id], group.choices.contains(where: { $0.id == value }) {
            return value
        }
        return group.choices.first(where: { $0.enabledByDefault == true })?.id ?? group.choices.first?.id
    }
}

extension LiveFolderPluginConfiguration {
    /// The origins a refresh may ask. A folder saves its plugin's origins when it's made; when an update of Cra gives
    /// one of its own plugins another site (Documents: Notion, #1918), the folders made before get it too. An installed
    /// plugin keeps what its folder was made with: the user agreed to those sites.
    public func allowedOrigins(_ manifest: LiveFolderPluginManifest, bundled: Bool) -> [String] {
        guard bundled else { return sessionOrigins }
        return sessionOrigins + manifest.sessionOrigins.filter { !sessionOrigins.contains($0) }
    }

    /// Whether a refresh asks the plugin for its sign-in link and labels first. Once they're known a routine poll skips
    /// the call; a forced refresh (the folder's settings or filters just changed) asks again, since the labels depend
    /// on them: a GitLab server's address, a GitHub enterprise's name.
    public func readsSignIn(force: Bool) -> Bool { signIn == nil || force }
}
