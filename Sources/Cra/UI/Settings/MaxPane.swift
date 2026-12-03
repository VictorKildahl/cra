import AppKit
import SwiftUI

/// Arc's Max pane (Arc 1.171, Settings ▸ Max): one card, a row per feature with a picture in a
/// white frame, its name, what it does and a switch, and a line under the card about where the
/// data goes. Cra's features run on the Mac's own Apple Intelligence model, so that line says
/// the model sends nothing (and, with Instant Links on, that its searches go to the search engine),
/// or, while Apple Intelligence can't run, why and how to turn it on.
struct MaxPane: View {
    @Environment(SidebarStore.self) private var store
    private var service: TidyTabsService { TidyTabsService.shared }
    /// Max's mark in Arc's tile: Apple's, or sparkles before macOS 15.1.
    static var glyph: String { SettingsTab.max.symbol }

    var body: some View {
        @Bindable var store = store
        let available = service.status == .available
        let features = [store.settings.tidyTabs, store.settings.tidyTabTitles, store.settings.tidyDownloads, store.settings.fiveSecondPreviews, store.settings.askOnPage, store.settings.instantLinks, store.settings.chatGPTInCommandBar]
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MaxBanner()
                VStack(alignment: .leading, spacing: 0) {
                    SettingsBlurb(store.settings.maxProvider == .localEndpoint
                                  ? "Let Cra do more for you with Max, so you can do less. Power up your browsing with a local model on this Mac and spend time on the things that matter — on or off screen."
                                  : "Let Cra do more for you with Max, so you can do less. Power up your browsing with Apple Intelligence on this Mac and spend time on the things that matter — on or off screen.")
                        .padding(.top, 20)
                    // Arc's "Enable Max" with its button: Turn On All / Turn On Max / Turn Off Max, by how many are on.
                    SettingsCard {
                        SettingsCardRow {
                            HStack(spacing: 10) {
                                Image(systemName: MaxPane.glyph).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color(.sRGB, red: 0.22, green: 0.24, blue: 1)))
                                Text("Enable Max").font(.system(size: 13))
                            }
                        } trailing: {
                            let on = MaxMasterSwitch.pressTurnsOn(features)
                            Button(MaxMasterSwitch.title(features)) {
                                store.settings.tidyTabs = on
                                store.settings.tidyTabTitles = on
                                store.settings.tidyDownloads = on
                                store.settings.fiveSecondPreviews = on
                                store.settings.askOnPage = on
                                store.settings.instantLinks = on
                                store.settings.chatGPTInCommandBar = on
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(MaxMasterSwitch.isEmphasised(features) ? Color(.sRGB, red: 0.2, green: 0.22, blue: 0.98) : .gray)
                            .disabled(!available)
                        }
                    }
                    .padding(.top, 20)
                    MaxModelCard(provider: $store.settings.maxProvider, endpoint: $store.settings.maxLocalEndpoint)
                        .padding(.top, 9)
                    SettingsFeatureCard {
                        // Arc's first Max row (MaxSettingsUnit.askOnPage), with its text.
                        SettingsSwitchRow("Ask on Page",
                                  detail: "Press Command + F on any page to ask a question and let Max answer it for you in seconds.",
                                  isOn: $store.settings.askOnPage, enabled: available) {
                    AskOnPagePicture()
                }
                SettingsCardDivider()
                        SettingsSwitchRow("Tidy Tabs",
                                  detail: Text("Press the \(Image(nsImage: BroomGlyph.image).renderingMode(.template)) icon to let your Sidebar organize itself whenever you have six or more Today Tabs."),
                                  isOn: $store.settings.tidyTabs, enabled: available) {
                    TidyTabsPicture()
                }
                SettingsCardDivider()
                // Arc 1.172's order: Instant Links comes right after Tidy Tabs.
                SettingsSwitchRow(InstantLinks.settingsTitle, detail: InstantLinks.settingsDetail,
                                  isOn: $store.settings.instantLinks, enabled: available) {
                    InstantLinksPicture()
                }
                SettingsCardDivider()
                SettingsSwitchRow("Tidy Tab Titles",
                                  detail: "Have your tabs automatically renamed with tidier, shorter titles when you Pin them.",
                                  isOn: $store.settings.tidyTabTitles, enabled: available) {
                    TidyTabTitlesPicture()
                }
                SettingsCardDivider()
                SettingsSwitchRow("Tidy Downloads",
                                  detail: "Keep your many files more organized with smartly renamed downloads — and make them a little easier to find later.",
                                  isOn: $store.settings.tidyDownloads, enabled: available) {
                    TidyDownloadsPicture()
                }
                SettingsCardDivider()
                SettingsSwitchRow("5-Second Previews",
                                  detail: "Instant summaries appear when you hover over links on certain websites (Google results, X and Hacker News). Or hold Shift while hovering to preview any link.",
                                  isOn: $store.settings.fiveSecondPreviews, enabled: available) {
                    FiveSecondPreviewsPicture()
                }
                SettingsCardDivider()
                // Arc's last Max row (gptSiteSearchEnabled, #828). It needs no Apple Intelligence: the message goes
                // to chatgpt.com as a page.
                SettingsSwitchRow(ChatGPTCommandBar.settingsTitle,
                                  detail: ChatGPTCommandBar.settingsDetail(shortcut: KeyBindingRegistry.shared.action(ChatGPTCommandBar.actionID)?.primary?.display),
                                  isOn: $store.settings.chatGPTInCommandBar, enabled: true) {
                    ChatGPTPicture()
                }
                    }
                    .padding(.top, 9)
            MaxFooter(status: service.status, provider: store.settings.maxProvider, instantLinks: store.settings.instantLinks, chatGPT: store.settings.chatGPTInCommandBar) { service.openSystemSettings() }
                .padding(.top, 14)
                }
                .padding(.horizontal, SettingsMetrics.paneInset)
                .padding(.bottom, SettingsMetrics.paneBottom)
            }
        }
        .scrollIndicators(.automatic)
        // Coming back from System Settings brings Cra to the front, which reads the status again;
        // a model still downloading gets there without that.
        .task {
            while !Task.isCancelled {
                service.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

private enum ConnectionTestState: Equatable {
    case idle
    case testing
    case succeeded(ms: Int)
    case failed(String)
}

/// Model selector and loopback-only OpenAI/Anthropic-compatible configuration card.
private struct MaxModelCard: View {
    @Binding var provider: MaxModelProvider
    @Binding var endpoint: MaxLocalEndpointConfig

    @State private var baseURLDraft = ""
    @State private var modelDraft = ""
    @State private var apiKeyDraft = ""
    @State private var testState: ConnectionTestState = .idle
    @State private var keySaveError: String?
    @State private var connectionTask: Task<Void, Never>?
    @State private var apiKeySaveTask: Task<Void, Never>?
    @State private var loaded = false

    private var draftConfig: MaxLocalEndpointConfig {
        MaxLocalEndpointConfig(format: endpoint.format, baseURL: baseURLDraft, model: modelDraft)
    }

    private var validationError: MaxEndpointValidationError? {
        if case .failure(let error) = MaxLocalEndpoint.validate(draftConfig) { return error }
        return nil
    }

    private var baseURLPrompt: String {
        switch endpoint.format {
        case .openAICompatible: return "http://127.0.0.1:11434/v1"
        case .anthropicCompatible: return "http://127.0.0.1:11434"
        }
    }

    var body: some View {
        SettingsFeatureCard {
            SettingsPlainRow("Model",
                             detail: "Choose whether Max runs on Apple Intelligence or a local loopback endpoint on this Mac.") {
                Picker("Model", selection: $provider) {
                    ForEach(MaxModelProvider.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if provider == .localEndpoint {
                SettingsCardDivider()
                SettingsCardRow {
                    Text("Protocol").font(.system(size: 13))
                } trailing: {
                    Picker("Protocol", selection: $endpoint.format) {
                        ForEach(MaxEndpointFormat.allCases, id: \.self) { format in
                            Text(format.title).tag(format)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text("Base URL").font(.system(size: 13))
                } trailing: {
                    TextField("Base URL", text: $baseURLDraft, prompt: Text(baseURLPrompt))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 340)
                        .onSubmit { testConnection() }
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text("Model name").font(.system(size: 13))
                } trailing: {
                    TextField("Model name", text: $modelDraft, prompt: Text("llama3.2"))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 340)
                        .onSubmit { testConnection() }
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text("API Key").font(.system(size: 13))
                } trailing: {
                    HStack(spacing: 6) {
                        SecureField("API Key", text: $apiKeyDraft, prompt: Text("Optional"))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: apiKeyDraft.isEmpty ? 340 : 316)
                            .onSubmit { testConnection() }
                        if !apiKeyDraft.isEmpty {
                            Button {
                                apiKeyDraft = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Clear API Key")
                            .accessibilityLabel("Clear API Key")
                        }
                    }
                }
                SettingsCardDivider()
                SettingsCardRow {
                    statusSummary
                } trailing: {
                    Button("Test Connection") { testConnection() }
                        .disabled(testState == .testing || validationError != nil)
                }
            }
        }
        .onAppear { syncFromStore() }
        .onDisappear { flushPendingChanges() }
        .onChange(of: endpoint.format) { _, _ in resetTestState() }
        .onChange(of: endpoint.baseURL) { _, updated in
            let trimmed = baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != updated { baseURLDraft = updated }
        }
        .onChange(of: endpoint.model) { _, updated in
            let trimmed = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != updated { modelDraft = updated }
        }
        .onChange(of: baseURLDraft) { _, updated in
            guard loaded else { return }
            let trimmed = updated.trimmingCharacters(in: .whitespacesAndNewlines)
            if endpoint.baseURL != trimmed { endpoint.baseURL = trimmed }
            resetTestState()
        }
        .onChange(of: modelDraft) { _, updated in
            guard loaded else { return }
            let trimmed = updated.trimmingCharacters(in: .whitespacesAndNewlines)
            if endpoint.model != trimmed { endpoint.model = trimmed }
            resetTestState()
        }
        .onChange(of: apiKeyDraft) { _, updated in
            guard loaded else { return }
            resetTestState()
            TidyTabsService.shared.applyAPIKey(updated)
            scheduleAPIKeySave(updated)
        }
    }

    @ViewBuilder private var statusSummary: some View {
        switch testState {
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Testing connection…")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        case .succeeded(let ms):
            Label("Connected (\(ms) ms)", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
        case .failed(let message):
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .idle:
            if let keySaveError {
                Text(keySaveError)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let error = validationError, !baseURLDraft.isEmpty || !modelDraft.isEmpty {
                Text(error.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Only loopback URLs (localhost, 127.0.0.1, [::1]) are permitted.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func syncFromStore() {
        loaded = false
        connectionTask?.cancel()
        connectionTask = nil
        testState = .idle
        keySaveError = nil
        baseURLDraft = endpoint.baseURL
        modelDraft = endpoint.model
        apiKeyDraft = MaxLocalCredentials.loadAPIKey()
        loaded = true
    }

    private func resetTestState() {
        if testState != .idle {
            connectionTask?.cancel()
            connectionTask = nil
            testState = .idle
        }
    }

    private func scheduleAPIKeySave(_ value: String) {
        keySaveError = nil
        apiKeySaveTask?.cancel()
        apiKeySaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if MaxLocalCredentials.saveAPIKey(value) {
                keySaveError = nil
            } else {
                keySaveError = "Could not save the API key in Cra’s data folder."
            }
            TidyTabsService.shared.applyAPIKey(value)
            apiKeySaveTask = nil
        }
    }

    private func flushPendingChanges() {
        connectionTask?.cancel()
        connectionTask = nil
        if testState == .testing { testState = .idle }
        if apiKeySaveTask != nil {
            apiKeySaveTask?.cancel()
            apiKeySaveTask = nil
            if MaxLocalCredentials.saveAPIKey(apiKeyDraft) {
                keySaveError = nil
            } else {
                keySaveError = "Could not save the API key in Cra’s data folder."
            }
        }
    }

    private func testConnection() {
        connectionTask?.cancel()
        if apiKeySaveTask != nil {
            apiKeySaveTask?.cancel()
            apiKeySaveTask = nil
        }
        TidyTabsService.shared.applyAPIKey(apiKeyDraft)
        guard MaxLocalCredentials.saveAPIKey(apiKeyDraft) else {
            let message = "Could not save the API key in Cra’s data folder."
            keySaveError = message
            testState = .failed(message)
            return
        }
        keySaveError = nil
        switch MaxLocalEndpoint.validate(draftConfig) {
        case .failure(let error):
            testState = .failed(error.message)
        case .success(let validated):
            let key = apiKeyDraft
            testState = .testing
            connectionTask = Task { @MainActor in
                let result = await MaxLocalClient.testConnection(endpoint: validated, apiKey: key)
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let ms):
                    testState = .succeeded(ms: ms)
                case .failure(let error):
                    testState = .failed(error.userMessage)
                }
            }
        }
    }
}

/// Under the card, where Arc says Max sends data to its AI partners: what runs where, or why it
/// can't and the way to System Settings ▸ Apple Intelligence & Siri.
private struct MaxFooter: View {
    let status: TidyTabsService.Status
    let provider: MaxModelProvider
    let instantLinks: Bool
    let chatGPT: Bool
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            Text(status.explanation(for: provider))
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // The searches Instant Links makes are the one thing that leaves the Mac.
            if status == .available, instantLinks {
                Text("Instant Links sends what it searches for to your search engine, as a search would.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Arc says Max sends data to its AI partners; here only what you ask ChatGPT leaves, to its site.
            if chatGPT {
                Text("ChatGPT in the Command Bar sends what you ask to chatgpt.com, as opening the page would.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status.canOpenSettings {
                Button(action: openSettings) {
                    Text("Turn on Apple Intelligence in System Settings").font(.system(size: 12)).underline()
                }
                .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// ChatGPT in the Command Bar's picture: the bar scoped to ChatGPT, its pill in Arc's #75A99C and "Send a Message…".
private struct ChatGPTPicture: View {
    private let teal = Color(red: 0x75 / 255, green: 0xA9 / 255, blue: 0x9C / 255)
    var body: some View {
        ZStack {
            teal.opacity(0.85)
            HStack(spacing: 3) {
                Image(systemName: "magnifyingglass").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(Color(white: 0.75))
                Text("ChatGPT").font(.system(size: 4.5, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1.5)
                    .background(Capsule().fill(teal))
                Text("Send a Message…").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(Color(white: 0.6)).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5).padding(.vertical, 5)
            .frame(width: 72)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(red: 0.18, green: 0.17, blue: 0.15)))
        }
    }
}

/// Arc's Ask on Page picture (AskOnPagePreview): a find card with its Ask button on pink.
private struct AskOnPagePicture: View {
    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.62, blue: 0.62)
            VStack(alignment: .trailing, spacing: 0) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white.opacity(0.9))
                    .frame(width: 48, height: 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.85)).frame(width: 30, height: 2)
                    Spacer(minLength: 0)
                    Text("Ask").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1.5)
                        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(red: 0.22, green: 0.24, blue: 1)))
                }
                .padding(.horizontal, 4).padding(.vertical, 3)
                .frame(width: 70)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white))
                .padding(.top, 5)
            }
            .frame(width: 70)
        }
    }
}

/// Arc's Tidy Downloads picture: the "Download renamed to:" card on blue.
private struct TidyDownloadsPicture: View {
    private let grey = Color(white: 0.55)
    var body: some View {
        ZStack {
            Color(red: 0.16, green: 0.20, blue: 0.93)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text("Download renamed to:").font(.system(size: 4)).foregroundStyle(grey).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(grey)
                    Image(systemName: "xmark").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(grey)
                }
                Text("Navan Itinerary.pdf").font(.system(size: 6, weight: .medium)).foregroundStyle(.black).lineLimit(1).fixedSize()
                Text("387494875.pdf").font(.system(size: 4.5)).strikethrough().foregroundStyle(grey).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(width: 70)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
        }
    }
}

/// Arc's Tidy Tab Titles picture: a renamed tab, "Double-click to rename" under it, sparkles round
/// it, on mauve.
private struct TidyTabTitlesPicture: View {
    private let ink = Color(red: 0.42, green: 0.27, blue: 0.62)
    var body: some View {
        ZStack {
            Color(red: 0.61, green: 0.48, blue: 0.62)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(red: 0.32, green: 0.12, blue: 0.36))
                    .frame(width: 8, height: 6)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Interior Design Book").font(.system(size: 6, weight: .medium)).foregroundStyle(ink)
                        .lineLimit(1).fixedSize()
                    Text("Double-click to rename").font(.system(size: 4.5)).foregroundStyle(ink.opacity(0.8))
                        .lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white))
            ForEach(0..<9, id: \.self) { i in
                Circle().fill(Color.white.opacity(i % 2 == 0 ? 0.9 : 0.6))
                    .frame(width: i % 3 == 0 ? 1.6 : 1.1, height: i % 3 == 0 ? 1.6 : 1.1)
                    .offset(x: [-33, -20, -6, 9, 22, 34, -26, 15, 30][i], y: [-12, 13, -14, 12, -13, 10, 9, -11, -6][i])
            }
        }
    }
}

/// Arc's Tidy Tabs picture: the squiggle, the broom and a ✕ on lavender.
private struct TidyTabsPicture: View {
    private let ink = Color(red: 0.55, green: 0.52, blue: 0.72)
    var body: some View {
        ZStack {
            Color(red: 0.84, green: 0.82, blue: 0.96)
            HStack(spacing: 5) {
                Squiggle()
                    .stroke(Color(red: 0.70, green: 0.67, blue: 0.90), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                    .frame(width: 40, height: 5)
                Image(nsImage: BroomGlyph.image).renderingMode(.template).foregroundStyle(ink)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(ink)
            }
            .offset(x: -2)
        }
    }
}

/// Instant Links' picture: the command bar with a search and the ⇧ and ↩ keycaps, on pink.
private struct InstantLinksPicture: View {
    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.62, blue: 0.62)
            HStack(spacing: 3) {
                Image(systemName: "magnifyingglass").font(.system(size: 5, weight: .medium)).foregroundStyle(Color(white: 0.55))
                RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.8)).frame(width: 20, height: 2)
                Spacer(minLength: 0)
                ForEach(["⇧", "↩"], id: \.self) { key in
                    Text(key).font(.system(size: 5.5, weight: .semibold)).foregroundStyle(Color(white: 0.35))
                        .frame(width: 8, height: 8)
                        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(white: 0.92)))
                }
            }
            .padding(.horizontal, 5)
            .frame(width: 70, height: 16)
            .background(Capsule().fill(Color.white))
        }
    }
}

/// Arc's 5-Second Previews picture: a summary card with bullet points on teal.
private struct FiveSecondPreviewsPicture: View {
    private let grey = Color(white: 0.55)
    var body: some View {
        ZStack {
            Color(red: 0.10, green: 0.52, blue: 0.50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Image(systemName: "link").font(.system(size: 4)).foregroundStyle(grey)
                    Text("news.ycombinator.com").font(.system(size: 4.5, weight: .medium)).foregroundStyle(.black).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "sparkles").font(.system(size: 4)).foregroundStyle(Color(red: 0.55, green: 0.45, blue: 0.90))
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 44, height: 2)
                    }
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 50, height: 2)
                    }
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 34, height: 2)
                    }
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(width: 70)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
        }
    }
}

private struct Squiggle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let period: CGFloat = 9
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        var x: CGFloat = 0
        while x <= r.width {
            p.addLine(to: CGPoint(x: r.minX + x, y: r.midY + r.height / 2 * sin(2 * .pi * x / period)))
            x += 0.5
        }
        return p
    }
}

/// Arc's Max picture band (684 × ≈125, blue, some flowers, ending in a wavy edge) with Cra's mark and "Max" in the
/// middle (Victor, 12 Nov 2026), in the system's rounded face.
private struct MaxBanner: View {
    private static let blue = Color(.sRGB, red: 0.2, green: 0.235, blue: 1)
    private static let pink = Color(.sRGB, red: 1, green: 0.62, blue: 0.62)

    var body: some View {
        ZStack {
            Self.blue
            // Flowers round the edges, some cut by them, clear of the mark and the word.
            ForEach(Array([(-300, -8, 30.0), (-240, -38, 14.0), (-200, 28, 44.0), (-160, -30, 22.0), (165, 8, 20.0), (210, -30, 30.0), (275, 22, 24.0), (340, -26, 36.0)].enumerated()), id: \.offset) { _, f in
                Flower().fill(Self.pink).frame(width: f.2, height: f.2).offset(x: CGFloat(f.0), y: CGFloat(f.1))
            }
            HStack(spacing: 10) {
                BrandMark(size: 64)
                Text("Max").font(.system(size: 52, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 2, y: 2)
            }
            .offset(y: -3)
        }
        .frame(height: 125)
        .clipShape(SettingsScallopedBand())
        .accessibilityHidden(true)
    }
}

/// A flower of four lobes.
private struct Flower: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) * 0.28
        for (dx, dy) in [(0.0, -0.5), (0.5, 0.0), (0.0, 0.5), (-0.5, 0.0)] {
            p.addEllipse(in: CGRect(x: rect.midX + dx * rect.width * 0.55 - r, y: rect.midY + dy * rect.height * 0.55 - r, width: r * 2, height: r * 2))
        }
        return p
    }
}
