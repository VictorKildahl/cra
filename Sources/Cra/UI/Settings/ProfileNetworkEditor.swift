import CraCore
import SwiftUI

/// The progressive-disclosure network section of Settings ▸ Profiles. Ordinary profile creation and
/// browsing keep their existing flow; these fields appear only after the profile's Configure button.
struct ProfileNetworkEditor: View {
    let profileID: UUID?
    let store: SidebarStore
    @State private var networks = ProfileNetworkStore.shared
    @State private var expanded = false
    @State private var scheme: ProxyScheme = .http
    @State private var host = ""
    @State private var port = "8080"
    @State private var username = ""
    @State private var password = ""
    @State private var bypass = ""
    @State private var errorText: String?
    @State private var testText: String?
    @State private var showingTestConsent = false
    @State private var testing = false
    @State private var testStarted: Date?
    @State private var lastTestDate: Date?

    init(profileID: UUID?, store: SidebarStore) {
        self.profileID = profileID
        self.store = store
        let proxy = ProfileNetworkStore.shared.settings(for: profileID).proxy
        _expanded = State(initialValue: proxy != nil)
        _scheme = State(initialValue: proxy?.scheme ?? .http)
        _host = State(initialValue: proxy?.host ?? "")
        _port = State(initialValue: proxy.map { String($0.port) } ?? "8080")
        _username = State(initialValue: proxy?.username ?? "")
        _bypass = State(initialValue: proxy?.bypassList.joined(separator: ",") ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsCardRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Network").font(.system(size: 13))
                    Text(summary)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } trailing: {
                Button(expanded ? "Hide" : "Configure…") {
                    withAnimation(.easeOut(duration: 0.12)) { expanded.toggle() }
                }
            }
            if expanded {
                SettingsCardDivider()
                editor
                    .padding(.horizontal, SettingsMetrics.cardRowInset)
                    .padding(.vertical, 10)
            }
        }
    }

    private var summary: String {
        let status = networks.proxyStatus(for: profileID)
        if status != .unmanaged { return status.text }
        return "Not configured by Cra. Chromium defaults, extensions or policies apply."
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                fieldLabel("Protocol")
                Picker("Protocol", selection: $scheme) {
                    ForEach(ProxyScheme.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            HStack(spacing: 8) {
                fieldLabel("Server")
                TextField("proxy.example.com or 192.0.2.10", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                TextField("Port", text: $port)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 64)
            }
            HStack(spacing: 8) {
                fieldLabel("Bypass")
                TextField("internal.example.com,*.local,<local>", text: $bypass)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            HStack(spacing: 8) {
                fieldLabel("Username")
                TextField("Optional", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .disabled(!scheme.supportsCredentials)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .disabled(!scheme.supportsCredentials)
            }
            if !scheme.supportsCredentials {
                Text("Chromium does not support username/password authentication for SOCKS4 or SOCKS5 proxies. Use an unauthenticated SOCKS proxy or choose HTTP/HTTPS.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !username.isEmpty {
                Text("The password is stored only in this Mac’s Keychain. It is never written to profile JSON, logs, URLs or command-line arguments.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("While a proxy is active, Cra stops WebRTC from using a non-proxied UDP path that would expose this Mac’s direct public address. Some calling services may need their own TURN server.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Chromium pages use this configuration. WebKit-backed protected-media pages cannot use Chromium’s profile proxy and keep WebKit networking.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let errorText {
                Text(errorText).font(.system(size: 11)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let testText {
                Text(testText).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                Button(testing ? "Testing…" : "Test Connection…") { showingTestConsent = true }
                    .disabled(host.isEmpty || testing)
                if testing {
                    Button("Cancel") {
                        ProxyConnectionTester.cancel()
                        testing = false
                        testText = "Test cancelled."
                    }
                }
                if networks.managesProxy(for: profileID) {
                    Button("Use Browser Default") { clear() }
                }
                Spacer()
            }
            .controlSize(.small)
        }
        .alert("Test proxy connection?", isPresented: $showingTestConsent) {
            Button("Run Test") { runConnectionTest() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cra will contact api.ipify.org once through this proxy configuration in a dedicated, isolated test profile. The endpoint can see the proxy’s public exit IP. No browsing history or cookies are sent. Proxy credentials are sent only to the proxy if it asks for them.")
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            .frame(width: 58, alignment: .leading)
    }

    private func configuration() throws -> ProfileNetworkConfiguration {
        let entries = bypass.isEmpty ? [] : bypass.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        return try ProfileNetworkConfiguration(
            scheme: scheme,
            host: host,
            port: Int(port) ?? -1,
            username: username.isEmpty ? nil : username,
            bypassList: entries
        )
    }

    private func save() {
        do {
            let config = try configuration()
            try networks.saveProxy(profileID: profileID, configuration: config, password: password.isEmpty ? nil : password)
            ProfileProxySettings.apply(store: store)
            errorText = nil
            testText = nil
            password = ""
        } catch let error as ProxyValidationError {
            errorText = validationText(error)
        } catch ProfileNetworkStoreError.missingCredentialAccount {
            errorText = "Enter a password for the proxy username."
        } catch {
            errorText = "The proxy password could not be stored in the Keychain."
        }
    }

    private func clear() {
        do {
            try networks.clearProxy(profileID: profileID)
            ProfileProxySettings.apply(store: store)
            errorText = nil
            testText = nil
            password = ""
        } catch {
            errorText = "The old proxy password could not be removed from the Keychain."
        }
    }

    private func runConnectionTest() {
        do {
            let config = try configuration()
            testing = true
            testStarted = Date()
            errorText = nil
            testText = "Testing once in an isolated Chromium profile…"
            let testPassword = password.isEmpty ? networks.password(profileID: profileID, configuration: config) : password
            try ProxyConnectionTester.test(config, profileKey: ProfileNetworkStore.key(for: profileID), password: testPassword) { result in
                testing = false
                lastTestDate = Date()
                testText = resultText(result) + diagnosticsSuffix
            }
        } catch let error as ProxyValidationError {
            testing = false
            errorText = validationText(error)
        } catch {
            testing = false
            errorText = "The isolated test profile could not be prepared."
        }
    }

    private var diagnosticsSuffix: String {
        var parts: [String] = []
        if let testStarted {
            parts.append("\(Int((lastTestDate?.timeIntervalSince(testStarted) ?? 0) * 1000)) ms")
        }
        if let lastTestDate {
            parts.append("tested at \(lastTestDate.formatted(date: .omitted, time: .shortened))")
        }
        return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
    }

    private func resultText(_ result: ProxyConnectionResult) -> String {
        switch result {
        case .success(let exitIP):
            return exitIP.map { "Connection successful. Public exit IP: \($0)" } ?? "Connection successful, but the endpoint response did not include a public IP."
        case .unreachable:
            return "Connection failed. Check the server, port and proxy protocol."
        case .authenticationRequired:
            return "The proxy asked for authentication. Check the username and password."
        case .httpError(let status):
            return "The proxy connected, but the test endpoint returned HTTP \(status)."
        }
    }

    private func validationText(_ error: ProxyValidationError) -> String {
        switch error {
        case .emptyHost: return "Enter a proxy hostname or IP address."
        case .invalidHost: return "Enter a valid hostname, IPv4 address or IPv6 address without credentials or a URL path."
        case .invalidPort: return "Enter a port from 1 through 65535."
        case .credentialsUnsupported: return "Chromium does not support username/password authentication for SOCKS proxies."
        case .invalidUsername: return "Enter a valid username without a colon, newline or control character."
        case .invalidBypassEntry: return "Enter bypass rules separated by commas, without empty entries or whitespace."
        }
    }
}
