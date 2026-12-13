import Foundation

/// Arc's command bar lists each extension of the page's profile as "Extension: <name>"; Return runs its toolbar action
/// (its popup, as a click on its toolbar button does). Cra's ⌘T didn't list extensions (#1580).
public enum ExtensionCommand {
    /// One installed extension, as the page's profile has it.
    public struct Item: Equatable, Sendable {
        public var extensionID: String
        public var name: String
        /// Turned on in the page's profile (and allowed in incognito on an incognito page).
        public var enabled: Bool

        public init(extensionID: String, name: String, enabled: Bool) {
            self.extensionID = extensionID
            self.name = name
            self.enabled = enabled
        }
    }

    private static let prefix = "extension:"

    /// The command bar's id for running `extensionID`'s action.
    public static func commandID(_ extensionID: String) -> String { prefix + extensionID }

    /// The extension a command id runs, nil for any other command.
    public static func extensionID(commandID: String) -> String? {
        guard commandID.hasPrefix(prefix) else { return nil }
        let id = String(commandID.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    /// The row's title, as Arc words it.
    public static func title(name: String) -> String { "Extension: \(name)" }

    /// The key the row's icon (the extension's toolbar icon) is kept under.
    public static func iconKey(_ extensionID: String) -> String { "extension-action:" + extensionID }

    /// The extensions ⌘T lists: those turned on (one turned off can't run), each once, with a name, in the order given.
    public static func offered(_ items: [Item]) -> [Item] {
        var seen = Set<String>()
        return items.filter { item in
            item.enabled && !item.extensionID.isEmpty
                && !item.name.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert(item.extensionID).inserted
        }
    }

    /// What typed text finds the row by, besides its title's words: the extension's name.
    public static func triggers(name: String) -> [String] { [name.lowercased()] }
}
