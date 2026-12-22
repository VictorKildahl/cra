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
    public static func title(name: String) -> String { L10n.tr("Extension: \(name)") }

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

    /// How well typed text `q` (lower case) names the row, on the command bar's scale for commands: 80 when it starts
    /// the extension's name or the title, as a command whose name it starts; 68 when it starts another word of the title;
    /// 50 when the title holds it; 0 when it doesn't name the row. The extension's name counts as a command's name
    /// does: "dark" put Dark Reader at 68, under the commands named Dark… and the search suggestions, out of the rows
    /// the bar shows, and only "dark r" brought it up (#1580, mareszhar).
    public static func score(query q: String, name: String) -> Double {
        let title = Self.title(name: name).lowercased()
        if name.lowercased().hasPrefix(q) || title.hasPrefix(q) { return 80 }
        if title.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 68 }
        return title.contains(q) ? 50 : 0
    }
}
