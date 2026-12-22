import Foundation

/// What Chromium's extension install prompt asks (`extensions::InstallPromptData`), so that Cra can ask it in its own
/// sheet, Arc's dialog with Dia's "It can:" box (#998), instead of in Chromium's. The engine hands the prompt over as a
/// dictionary (`init(bridge:)`, keys in `Key`; engine/chromium/cra/extension_install_prompt.mm), and
/// `cra://debug?extensionInstallAsk=` makes one up.
public struct ExtensionInstallAsk: Equatable, Sendable {
    /// Chromium's prompt types (`InstallPromptData::PromptType`) by what they ask. `other` is every type this list
    /// doesn't name: the pending request, the parent approval, and any type a later Chromium adds.
    public enum Kind: String, CaseIterable, Sendable {
        case install, reEnable, permissions, external, remote, repair, request, other
    }

    /// One line under "It can:", with the lines Chromium puts under it (the sites of "Read and change your data on a
    /// number of websites").
    public struct Permission: Equatable, Sendable {
        public var line: String
        public var details: [String]

        public init(_ line: String, details: [String] = []) {
            self.line = line
            self.details = details
        }
    }

    public var kind: Kind
    public var name: String
    public var permissions: [Permission]
    /// What else the prompt shows that Cra's sheet doesn't draw, by name (`Key.extras`). Any one leaves the prompt to
    /// Chromium (`ExtensionInstallDialogText.takes`).
    public var extras: [String]

    public init(kind: Kind = .install, name: String, permissions: [Permission] = [], extras: [String] = []) {
        self.kind = kind
        self.name = name
        self.permissions = permissions
        self.extras = extras
    }

    /// The keys of the dictionary the engine sends for a prompt, one place for both sides.
    public enum Key {
        /// A `Kind` raw value. Chromium's INSTALL_PROMPT is "install", RE_ENABLE_PROMPT "reEnable",
        /// PERMISSIONS_PROMPT "permissions", EXTERNAL_INSTALL_PROMPT "external", REMOTE_INSTALL_PROMPT "remote",
        /// REPAIR_PROMPT "repair" and EXTENSION_REQUEST_PROMPT "request". Missing or unknown, the kind is `.other`.
        public static let type = "type"
        /// The extension's name as Chromium shows it. Required.
        public static let name = "name"
        /// An array with a dictionary for each line of "It can:", in Chromium's order (`InstallPromptPermissions`).
        /// Missing means the extension asks for nothing.
        public static let permissions = "permissions"
        /// In a `permissions` entry: the line, a string. Required.
        public static let line = "line"
        /// In a `permissions` entry: an array of strings, the lines under it as Chromium shows them, each after a
        /// "• " that the box leaves out. Optional.
        public static let details = "details"
        /// An array of strings: the parts of Chromium's prompt that Cra's sheet doesn't draw, such as "siteAccess"
        /// (`ShouldWithheldPermissionsOnDialogAccept`, the on-click or on-all-sites choice), "storeData"
        /// (`has_webstore_data`: the rating, the user count, the store link) or "parentApproval"
        /// (`requires_parent_permission`). A name Cra doesn't know counts too. Missing means none.
        public static let extras = "extras"
    }

    /// A prompt from the engine's dictionary. Nil without a name, or when a key holds something of the wrong shape:
    /// a line Cra couldn't read must not be left out of what the user agrees to, so the engine then shows Chromium's
    /// own prompt, as it does for every prompt Cra doesn't take.
    public init?(bridge: [String: Any]) {
        guard let name = bridge[Key.name] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var permissions: [Permission] = []
        if let value = bridge[Key.permissions] {
            guard let entries = value as? [[String: Any]] else { return nil }
            for entry in entries {
                guard let line = entry[Key.line] as? String, !line.isEmpty else { return nil }
                var details: [String] = []
                if let value = entry[Key.details] {
                    guard let lines = value as? [String] else { return nil }
                    details = lines.map(Self.withoutBullet).filter { !$0.isEmpty }
                }
                permissions.append(Permission(line, details: details))
            }
        }
        var extras: [String] = []
        if let value = bridge[Key.extras] {
            guard let names = value as? [String] else { return nil }
            extras = names
        }
        let kind = (bridge[Key.type] as? String).flatMap(Kind.init(rawValue:)) ?? .other
        self.init(kind: kind, name: name, permissions: permissions, extras: extras)
    }

    /// A line under a permission without the "• " Chromium puts before each (`InstallPromptPermissions`): the box draws
    /// them under the permission's own bullet, as lines of their own.
    private static func withoutBullet(_ line: String) -> String {
        guard line.hasPrefix("•") else { return line }
        return line.dropFirst().trimmingCharacters(in: .whitespaces)
    }
}

/// The words of Cra's install sheet (#998): Arc 1.176.0's dialog ("Add the “Snake” extension to Arc?", "This extension
/// requires no special permissions.", Add Extension), with Dia's "It can:" heading over the permissions in place of
/// Arc's line when there are any. Victor chose the two together on #998.
public struct ExtensionInstallDialogText: Equatable, Sendable {
    public var title: String
    /// Arc's line, when the extension asks for nothing; nil when the box lists what it can do.
    public var message: String?
    /// "It can:" over `lines`; nil without lines.
    public var heading: String?
    public var lines: [ExtensionInstallAsk.Permission]

    public static let accept = L10n.tr("Add Extension")
    public static let noPermissions = L10n.tr("This extension requires no special permissions.")
    public static let permissionsHeading = L10n.tr("It can:")
    /// How long Add Extension stays off after the sheet shows, so that a click or a Return meant for the page can't
    /// accept it. Chromium's `g_install_delay_in_ms` (extension_install_dialog_view.cc on Chromium's main, read 30 Nov
    /// 2026). Arc's own delay isn't measured.
    public static let acceptDelay: TimeInterval = 0.5

    public init(_ ask: ExtensionInstallAsk) {
        title = L10n.tr("Add the “\(ask.name)” extension to Cra?")
        lines = ask.permissions
        message = lines.isEmpty ? Self.noPermissions : nil
        heading = lines.isEmpty ? nil : Self.permissionsHeading
    }

    /// Whether Cra asks this prompt in its own sheet: a plain install with nothing past its permissions. Turning an
    /// extension back on, a request for more permissions, an install from outside or from another device, a repair,
    /// a request to an administrator, and any prompt with a part this sheet doesn't draw stay Chromium's.
    public static func takes(_ ask: ExtensionInstallAsk) -> Bool {
        ask.kind == .install && ask.extras.isEmpty
    }
}
