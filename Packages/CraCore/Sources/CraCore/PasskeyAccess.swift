import Foundation

/// Whether websites in Cra can use the passkeys saved on this Mac (the Passwords app, iCloud Keychain, 1Password and
/// other passkey apps), as Settings ▸ Privacy ▸ Passkeys says it. Three things decide it, in this order: Cra's
/// signature carries Apple's managed browser entitlement (`com.apple.developer.web-browser.public-key-credential`,
/// granted to dk.kildahl.cra on 8 Dec 2026, which builds from source don't have), the Mac has a passkey app set up,
/// and the person let Cra use them (macOS asks once per app, and keeps the answer under Privacy & Security ▸
/// Passkeys Access for Web Browsers). Crest and Ardia show the same row.
public enum PasskeyAccess: Equatable, Sendable {
    /// A build without Apple's entitlement: pages still use security keys, phones and Cra's own Touch ID passkeys.
    case needsEntitlement
    /// macOS says no passkey app is set up on this Mac (macOS 26.2 or later can tell).
    case notSetUp
    /// macOS hasn't asked yet; Allow asks.
    case notAsked
    case allowed
    /// The person said no, which only System Settings can change.
    case denied

    /// What macOS's `ASAuthorizationWebBrowserPublicKeyCredentialManager` reports, without importing it.
    public enum Authorization: Sendable {
        case notDetermined, denied, authorized
    }

    /// `deviceConfigured` is nil where macOS can't tell (before macOS 26.2): Cra then goes by the authorization
    /// alone, since a Mac without a passkey app still lets Cra ask.
    public init(hasEntitlement: Bool, deviceConfigured: Bool?, authorization: Authorization) {
        if !hasEntitlement {
            self = .needsEntitlement
        } else if deviceConfigured == false {
            self = .notSetUp
        } else {
            switch authorization {
            case .notDetermined: self = .notAsked
            case .denied: self = .denied
            case .authorized: self = .allowed
            }
        }
    }

    /// The row's line under "Passkeys".
    public var explanation: String {
        switch self {
        case .needsEntitlement:
            return "This copy of Cra can’t use the passkeys saved on this Mac. Cra from crabrowser.app can. Security keys, phones and passkeys in Cra’s profile still work."
        case .notSetUp:
            return "No passkey app is set up on this Mac. Turn on Passwords in iCloud, or another passkey app such as 1Password, in System Settings ▸ General ▸ AutoFill & Passwords, then come back here."
        case .notAsked:
            return "Let websites use the passkeys saved on this Mac, in the Passwords app and other passkey apps. macOS asks once."
        case .allowed:
            return "Websites can use the passkeys saved on this Mac, in the Passwords app and other passkey apps."
        case .denied:
            return "Cra isn’t allowed to use the passkeys saved on this Mac. Turn on Cra in System Settings ▸ Privacy & Security ▸ Passkeys Access for Web Browsers."
        }
    }

    /// The row's button: asking macOS, or opening System Settings where only it can change the answer.
    public enum Action: Equatable, Sendable {
        case ask, openPrivacySettings, openAutoFillSettings
    }

    public var action: Action? {
        switch self {
        case .notAsked: return .ask
        case .denied: return .openPrivacySettings
        case .notSetUp: return .openAutoFillSettings
        case .needsEntitlement, .allowed: return nil
        }
    }

    public var isReady: Bool { self == .allowed }
}
