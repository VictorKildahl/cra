import Foundation

/// Chromium's "Save password?" prompt as Cra asks it: Arc 1.178's sheet with the key tile, in Arc's own words (#1513).
/// Chromium shows its bubble hanging from a key icon in a toolbar Cra doesn't draw; the engine hands the prompt to the
/// app instead (engine/chromium/cra/password_prompt.mm), as a dictionary with `Key`'s keys, and takes back an `Answer`.
public struct PasswordSavePrompt: Equatable, Sendable {
    /// The engine's dictionary keys.
    public enum Key {
        /// The site the password is for, as Chromium names its origin ("" for none).
        public static let host = "host"
        /// The username Chromium is about to save with it ("" for none).
        public static let username = "username"
    }

    /// What the sheet answers, as Chromium's bubble does. Raw values are what the engine's hook reads.
    public enum Answer: Int, Sendable {
        /// Save: Chromium saves the password.
        case save = 0
        /// No: Chromium's "Not now"; it asks again on the site's next sign-in.
        case notNow = 1
        /// Never on this site: Chromium stops asking for the site.
        case never = 2
        /// Closed without a choice, as the bubble's ✕ or its losing focus.
        case dismissed = 3
    }

    public let host: String
    public let username: String

    public init(host: String, username: String = "") {
        self.host = host
        self.username = username
    }

    /// The engine's dictionary; nil when its host isn't text.
    public init?(bridge: [String: Any]) {
        guard let host = bridge[Key.host] as? String ?? (bridge[Key.host] == nil ? "" : nil) else { return nil }
        self.init(host: host, username: bridge[Key.username] as? String ?? "")
    }

    /// Arc's title: "Save password for <host>?", or "Save this password?" without a host.
    public var title: String {
        host.isEmpty ? L10n.tr("Save this password?") : L10n.tr("Save password for \(host)?")
    }

    /// Arc's line under the title.
    public static let message = L10n.tr("That way, it\u{2019}ll be auto-filled next time")

    /// The buttons' titles, in `actions`' order.
    public static let buttons = [L10n.tr("Save"), L10n.tr("No"), L10n.tr("Never on this site")]

    /// Save the default (Return), No the cancel (Esc), Never on this site at the card's left edge, as Arc lays them out.
    public static let actions = [DialogAction(buttons[0]), DialogAction(buttons[1], role: .cancel),
                                 DialogAction(buttons[2], role: .secondary)]

    /// What the button at `button` in `actions` answers; nil (the sheet closed without one) is no answer.
    public static func answer(button: Int?) -> Answer {
        switch button {
        case 0: return .save
        case 1: return .notNow
        case 2: return .never
        default: return .dismissed
        }
    }
}
