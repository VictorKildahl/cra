import CraCore
import SwiftUI

/// Opt-in Chromium developer emulation for one profile. Device, language, time-zone and location
/// overrides stay disabled until expanded, and Reset returns every controlled dimension to the
/// browser default. These are testing controls, not fingerprint or identity fabrication.
struct ProfileEmulationEditor: View {
    let profileID: UUID?
    @State private var networks = ProfileNetworkStore.shared
    @State private var expanded = false
    @State private var userAgentEnabled = false
    @State private var userAgent = ""
    @State private var acceptLanguage = ""
    @State private var viewportEnabled = false
    @State private var viewportWidth = "390"
    @State private var viewportHeight = "844"
    @State private var deviceScaleFactor = "3"
    @State private var mobile = true
    @State private var timezoneEnabled = false
    @State private var timezoneID = "UTC"
    @State private var geolocationEnabled = false
    @State private var latitude = "48.8566"
    @State private var longitude = "2.3522"
    @State private var accuracy = "25"
    @State private var touchEnabled = false
    @State private var maxTouchPoints = "5"
    @State private var errorText: String?
    @State private var statusText: String?

    init(profileID: UUID?) {
        self.profileID = profileID
        let emulation = ProfileNetworkStore.shared.settings(for: profileID).emulation
        _expanded = State(initialValue: emulation?.hasOverrides ?? false)
        _userAgentEnabled = State(initialValue: emulation?.userAgent != nil)
        _userAgent = State(initialValue: emulation?.userAgent ?? "")
        _acceptLanguage = State(initialValue: emulation?.acceptLanguage ?? "")
        _viewportEnabled = State(initialValue: emulation?.viewportWidth != nil)
        _viewportWidth = State(initialValue: emulation?.viewportWidth.map(String.init) ?? "390")
        _viewportHeight = State(initialValue: emulation?.viewportHeight.map(String.init) ?? "844")
        _deviceScaleFactor = State(initialValue: emulation?.deviceScaleFactor.map { String($0) } ?? "3")
        _mobile = State(initialValue: emulation?.mobile ?? true)
        _timezoneEnabled = State(initialValue: emulation?.timezoneID != nil)
        _timezoneID = State(initialValue: emulation?.timezoneID ?? "UTC")
        _geolocationEnabled = State(initialValue: emulation?.latitude != nil)
        _latitude = State(initialValue: emulation?.latitude.map { String($0) } ?? "48.8566")
        _longitude = State(initialValue: emulation?.longitude.map { String($0) } ?? "2.3522")
        _accuracy = State(initialValue: emulation?.accuracy.map { String($0) } ?? "25")
        _touchEnabled = State(initialValue: emulation?.touchEnabled != nil)
        _maxTouchPoints = State(initialValue: emulation?.maxTouchPoints.map(String.init) ?? "5")
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsCardRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Developer Emulation").font(.system(size: 13))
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
        networks.emulation(for: profileID)?.hasOverrides == true
            ? "Custom developer emulation is active for pages in this profile."
            : "Browser default. Optional device, locale, time zone and geolocation testing."
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Preset").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
                Menu("Choose…") {
                    ForEach(ProfileEmulationPreset.allCases, id: \.self) { preset in
                        Button(preset.title) { apply(preset) }
                    }
                }
                .controlSize(.small)
                Text("Fills the fields below without saving them.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            group("User Agent", enabled: $userAgentEnabled) {
                TextField("User-Agent header", text: $userAgent)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
                TextField("Accept-Language (for example en-US,en;q=0.9)", text: $acceptLanguage)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
            }
            group("Device Metrics", enabled: $viewportEnabled) {
                HStack(spacing: 8) {
                    field("Width", $viewportWidth)
                    field("Height", $viewportHeight)
                    field("Scale", $deviceScaleFactor)
                    Toggle("Mobile", isOn: $mobile).controlSize(.small)
                }
            }
            group("Time Zone", enabled: $timezoneEnabled) {
                TextField("IANA time zone (for example Europe/Paris)", text: $timezoneID)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
            }
            group("Geolocation", enabled: $geolocationEnabled) {
                HStack(spacing: 8) {
                    field("Latitude", $latitude)
                    field("Longitude", $longitude)
                    field("Accuracy m", $accuracy)
                }
            }
            group("Touch", enabled: $touchEnabled) {
                field("Maximum touch points", $maxTouchPoints)
            }
            Text("Overrides apply to normal Chromium pages in this profile only. Private and WebKit-backed protected-media pages keep browser defaults; macOS, other apps and other profiles never change. They do not weaken Cra’s fingerprinting protection.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let errorText {
                Text(errorText).font(.system(size: 11)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let statusText {
                Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                if networks.emulation(for: profileID) != nil {
                    Button("Reset to Browser Default") { reset() }
                }
                Spacer()
            }
            .controlSize(.small)
        }
    }

    private func group<Content: View>(_ title: String, enabled: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: enabled).controlSize(.small)
            if enabled.wrappedValue {
                content()
            }
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12))
    }

    private func configuration() throws -> ProfileEmulationConfiguration {
        try ProfileEmulationConfiguration(
            userAgent: userAgentEnabled ? userAgent : nil,
            acceptLanguage: userAgentEnabled && !acceptLanguage.isEmpty ? acceptLanguage : nil,
            viewportWidth: viewportEnabled ? Int(viewportWidth) ?? -1 : nil,
            viewportHeight: viewportEnabled ? Int(viewportHeight) ?? -1 : nil,
            deviceScaleFactor: viewportEnabled ? Double(deviceScaleFactor) ?? -1 : nil,
            mobile: viewportEnabled ? mobile : nil,
            timezoneID: timezoneEnabled ? timezoneID : nil,
            latitude: geolocationEnabled ? Double(latitude) ?? .nan : nil,
            longitude: geolocationEnabled ? Double(longitude) ?? .nan : nil,
            accuracy: geolocationEnabled ? Double(accuracy) ?? -1 : nil,
            touchEnabled: touchEnabled ? true : nil,
            maxTouchPoints: touchEnabled ? Int(maxTouchPoints) ?? -1 : nil
        )
    }

    private func apply(_ preset: ProfileEmulationPreset) {
        guard let configuration = try? preset.configuration() else { return }
        userAgentEnabled = configuration.userAgent != nil
        userAgent = configuration.userAgent ?? ""
        acceptLanguage = configuration.acceptLanguage ?? ""
        viewportEnabled = configuration.viewportWidth != nil
        viewportWidth = configuration.viewportWidth.map(String.init) ?? viewportWidth
        viewportHeight = configuration.viewportHeight.map(String.init) ?? viewportHeight
        deviceScaleFactor = configuration.deviceScaleFactor.map(number) ?? deviceScaleFactor
        mobile = configuration.mobile ?? true
        timezoneEnabled = configuration.timezoneID != nil
        timezoneID = configuration.timezoneID ?? timezoneID
        geolocationEnabled = configuration.latitude != nil
        latitude = configuration.latitude.map(number) ?? latitude
        longitude = configuration.longitude.map(number) ?? longitude
        accuracy = configuration.accuracy.map(number) ?? accuracy
        touchEnabled = configuration.touchEnabled != nil
        maxTouchPoints = configuration.maxTouchPoints.map(String.init) ?? maxTouchPoints
        errorText = nil
        statusText = "Preset fields filled. Save to apply them."
    }

    private func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private func save() {
        do {
            let configuration = try configuration()
            networks.saveEmulation(profileID: profileID, configuration: configuration)
            errorText = nil
            statusText = configuration.hasOverrides ? "Saved. Open pages in this profile are being updated." : "Browser default restored."
        } catch let error as ProfileEmulationValidationError {
            statusText = nil
            errorText = validationText(error)
        } catch {
            statusText = nil
            errorText = "The emulation configuration could not be saved."
        }
    }

    private func reset() {
        networks.clearEmulation(profileID: profileID)
        userAgentEnabled = false
        viewportEnabled = false
        timezoneEnabled = false
        geolocationEnabled = false
        touchEnabled = false
        errorText = nil
        statusText = "Browser default restored."
    }

    private func validationText(_ error: ProfileEmulationValidationError) -> String {
        switch error {
        case .invalidUserAgent: return "Enter a non-empty user agent without control characters."
        case .invalidAcceptLanguage: return "Enter a valid Accept-Language list such as en-US,en;q=0.9."
        case .invalidViewport: return "Enter width and height from 1 through 10000, scale from 0.1 through 10, and choose mobile or desktop."
        case .invalidTimezone: return "Enter a valid IANA time zone such as Europe/Paris."
        case .invalidGeolocation: return "Enter latitude -90…90, longitude -180…180 and accuracy 0…1000000 metres."
        case .invalidTouchEmulation: return "Enter 1 through 16 maximum touch points."
        }
    }
}
