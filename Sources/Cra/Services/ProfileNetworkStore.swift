import CraCore
import Foundation
import Observation

enum ProfileNetworkStoreError: Error, Equatable {
    case missingCredentialAccount
}

/// Local, non-synced network choices for the Default and numbered Chromium profiles. Endpoint and
/// non-secret metadata live in profile-network.json; passwords live only in the login Keychain.
@MainActor
@Observable
final class ProfileNetworkStore {
    static let shared = ProfileNetworkStore()

    @ObservationIgnored private let file: JSONStore<[String: ProfileNetworkSettings]>
    private(set) var records: [String: ProfileNetworkSettings]
    private(set) var proxyStatuses: [String: ProfileProxyStatus] = [:]

    init(file: JSONStore<[String: ProfileNetworkSettings]> = JSONStore("profile-network.json")) {
        self.file = file
        records = file.load(or: { [:] })
    }

    static func key(for profileID: UUID?) -> String {
        ProxyCredentialKey.profileKey(profileID)
    }

    func settings(for profileID: UUID?) -> ProfileNetworkSettings {
        records[Self.key(for: profileID)] ?? ProfileNetworkSettings()
    }

    func managesProxy(for profileID: UUID?) -> Bool {
        records[Self.key(for: profileID)]?.proxyManaged == true
    }

    func proxyStatus(for profileID: UUID?) -> ProfileProxyStatus {
        proxyStatuses[Self.key(for: profileID)] ?? .unmanaged
    }

    func noteProxyStatus(_ status: ProfileProxyStatus, profileKey: String) {
        guard proxyStatuses[profileKey] != status else { return }
        proxyStatuses[profileKey] = status
    }

    func proxy(for profileID: UUID?) -> ProfileNetworkConfiguration? {
        settings(for: profileID).proxy
    }

    func emulation(for profileID: UUID?) -> ProfileEmulationConfiguration? {
        settings(for: profileID).emulation
    }

    func saveEmulation(profileID: UUID?, configuration: ProfileEmulationConfiguration) {
        let profileKey = Self.key(for: profileID)
        var settings = records[profileKey] ?? ProfileNetworkSettings()
        settings.emulation = configuration.hasOverrides ? configuration : nil
        records[profileKey] = settings
        file.saveNow(records)
    }

    func clearEmulation(profileID: UUID?) {
        let profileKey = Self.key(for: profileID)
        guard var settings = records[profileKey] else { return }
        settings.emulation = nil
        records[profileKey] = settings
        file.saveNow(records)
    }

    func saveProxy(profileID: UUID?, configuration: ProfileNetworkConfiguration, password: String?) throws {
        let profileKey = Self.key(for: profileID)
        let existingAccounts = try KeychainProxyCredentials.accounts(profileKey: profileKey)
        let account = ProxyCredentialKey.account(profileKey: profileKey, configuration: configuration)

        if configuration.username != nil {
            guard let account else { throw ProfileNetworkStoreError.missingCredentialAccount }
            if let password, !password.isEmpty {
                try KeychainProxyCredentials.save(password: password, account: account)
            } else if try !KeychainProxyCredentials.has(account: account) {
                throw ProfileNetworkStoreError.missingCredentialAccount
            }
        }
        for old in existingAccounts where old != account {
            try KeychainProxyCredentials.delete(account: old)
        }

        var settings = records[profileKey] ?? ProfileNetworkSettings()
        settings.proxyManaged = true
        settings.proxy = configuration
        records[profileKey] = settings
        file.saveNow(records)
    }

    func clearProxy(profileID: UUID?) throws {
        let profileKey = Self.key(for: profileID)
        try KeychainProxyCredentials.deleteAll(profileKey: profileKey)
        var settings = records[profileKey] ?? ProfileNetworkSettings()
        settings.proxyManaged = true
        settings.proxy = nil
        // A nil proxy under proxyManaged still means Cra manages this profile's proxy state: saving
        // and then clearing must reset Chromium's pref, while a profile with no record at all keeps
        // pre-existing behavior. Emulation alone does not set proxyManaged.
        records[profileKey] = settings
        file.saveNow(records)
    }

    func removeProfile(_ profileID: UUID) {
        let profileKey = Self.key(for: profileID)
        do {
            try KeychainProxyCredentials.deleteAll(profileKey: profileKey)
        } catch {
            CraLog.fault("profile network: Keychain cleanup failed for a deleted profile: \(error)")
        }
        if records.removeValue(forKey: profileKey) != nil { file.saveNow(records) }
    }

    func password(profileID: UUID?, configuration: ProfileNetworkConfiguration) -> String? {
        guard let account = ProxyCredentialKey.account(profileKey: Self.key(for: profileID), configuration: configuration) else { return nil }
        return try? KeychainProxyCredentials.password(account: account)
    }
}
