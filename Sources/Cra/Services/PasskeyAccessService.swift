import AppKit
import AuthenticationServices
import Observation
import Security

/// Settings ▸ Privacy ▸ Passkeys (`PasskeyAccess` decides what it says): reads Cra's entitlement and what macOS
/// reports, and asks macOS for access only when the person presses Allow, as Crest and Ardia do. The engine
/// (cra-webauthn-icloud-keychain-window.patch) then hands pages' passkey requests to macOS's own sheet.
@Observable @MainActor
final class PasskeyAccessService {
    static let shared = PasskeyAccessService()

    private(set) var access: PasskeyAccess = .needsEntitlement
    private(set) var isAsking = false

    private init() { refresh() }

    func refresh() {
        access = PasskeyAccess(hasEntitlement: Self.hasEntitlement, deviceConfigured: Self.deviceConfigured,
                               authorization: Self.authorization)
    }

    /// macOS's prompt, once; its answer then lives under Privacy & Security ▸ Passkeys Access for Web Browsers.
    func ask() {
        guard access.action == .ask, !isAsking else { return }
        isAsking = true
        ASAuthorizationWebBrowserPublicKeyCredentialManager().requestAuthorizationForPublicKeyCredentials { _ in
            Task { @MainActor in
                PasskeyAccessService.shared.isAsking = false
                PasskeyAccessService.shared.refresh()
            }
        }
    }

    func perform(_ action: PasskeyAccess.Action) {
        switch action {
        case .ask: ask()
        case .openPrivacySettings: NSWorkspace.shared.open(Self.privacySettings)
        case .openAutoFillSettings: NSWorkspace.shared.open(Self.autoFillSettings)
        }
    }

    static let privacySettings =
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_PasskeyAccess")!
    static let autoFillSettings = URL(string: "x-apple.systempreferences:com.apple.Passwords-Settings.extension")!

    /// Apple's managed browser entitlement in Cra's own signature (only builds signed with the provisioning
    /// profile carry it: docs/release.md "Passkeys").
    nonisolated static var hasEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil)
        return (value as? Bool) == true
    }

    nonisolated static var deviceConfigured: Bool? {
        if #available(macOS 26.2, *) {
            return ASAuthorizationWebBrowserPublicKeyCredentialManager.isDeviceConfiguredForPasskeys
        }
        return nil
    }

    nonisolated static var authorization: PasskeyAccess.Authorization {
        switch ASAuthorizationWebBrowserPublicKeyCredentialManager().authorizationStateForPlatformCredentials {
        case .authorized: return .authorized
        case .denied: return .denied
        default: return .notDetermined
        }
    }
}
