import AppKit
import CraCore
import SwiftUI

/// Arc's UpdaterWindowController: a small window without a title that opens for Check for
/// Updates… Measured on Arc 1.170 in its up-to-date state (window capture and AX tree, 26 Oct):
/// 270 × 342, window background, the app icon 64 pt in an 84 pt frame at y 53, the name in
/// 24 pt bold (frame y 147, 30 tall), the version 11 pt (y 175) and the status line 13 pt
/// (y 209) in white 50%, and one 170 × 48 button at y 256, 38 above the bottom, radius 6
/// (continuous, fitted to the corner's anti-aliasing), filled with UpdaterButtonBackgroundColor
/// (white, black in dark mode), with a 13 pt bold label. The other states never showed on this
/// Mac. The offer adds a second column for the changelog.
final class UpdaterWindowController: NSWindowController, NSWindowDelegate {
    private weak var updater: SoftwareUpdater?

    init(updater: SoftwareUpdater) {
        self.updater = updater
        let host = NSHostingController(rootView: UpdaterWindowView(updater: updater))
        host.sizingOptions = [.preferredContentSize]
        // Content runs under the transparent title bar, as in Arc.
        host.safeAreaRegions = []
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = L10n.tr("Software Update")
        w.isReleasedWhenClosed = false
        w.standardWindowButton(.zoomButton)?.isEnabled = false
        super.init(window: w)
        w.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated { updater?.windowDidClose() }
    }

    /// Opens it centred over the browser window in use. One that is open already stays where it is.
    override func showWindow(_ sender: Any?) {
        if let w = window, !w.isVisible {
            // The content decides the size, and until it's laid out the window has only its first guess.
            w.contentView?.layoutSubtreeIfNeeded()
            if let browser, let visible = browser.screen?.visibleFrame {
                place(DialogPlacement.centre(w.frame.size, over: browser.frame, within: visible))
            } else {
                w.centerOnTestScreen()
            }
            middle = CGPoint(x: w.frame.midX, y: w.frame.midY)
        }
        super.showWindow(sender)
    }

    private var browser: NSWindow? {
        guard let w = (NSApp.delegate as? AppDelegate)?.main?.window, w.isVisible else { return nil }
        return w
    }

    /// Where the window's middle stays while its content changes size (the offer adds the release notes column, the
    /// download takes it away): AppKit keeps a corner instead, which walked the window off the middle of the browser
    /// window. A drag moves it.
    private var middle: CGPoint?
    private var size = CGSize.zero
    private var isPlacing = false

    private func place(_ frame: CGRect) {
        isPlacing = true
        window?.setFrame(frame, display: false)
        size = frame.size
        isPlacing = false
    }

    func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated {
            // A new size can move the window too: that isn't a drag.
            guard let w = window, !isPlacing, w.frame.size == size else { return }
            middle = CGPoint(x: w.frame.midX, y: w.frame.midY)
        }
    }

    func windowDidResize(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let w = window, !isPlacing, let middle, let visible = w.screen?.visibleFrame else { return }
            let frame = DialogPlacement.centre(w.frame.size, over: CGRect(origin: middle, size: .zero), within: visible)
            place(CGRect(origin: frame.origin, size: w.frame.size))
        }
    }

    /// How far its middle is from the browser window's (cra://debug?updaterPlace).
    var placeReadout: String {
        guard let w = window, w.isVisible, let browser else { return "not shown" }
        return "\(Int((w.frame.midX - browser.frame.midX).rounded())),\(Int((w.frame.midY - browser.frame.midY).rounded())) from the browser window's middle, \(Int(w.frame.width)) wide"
    }
}

struct UpdaterWindowView: View {
    let updater: SoftwareUpdater

    private var current: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        HStack(spacing: 0) {
            controls
            if let release {
                ReleaseNotesView(release: release, openNotes: updater.openReleaseNotes)
                    .id(release.build)
                    .padding(12)
            }
        }
        .fixedSize()
    }

    private var release: SoftwareUpdater.Release? {
        switch updater.phase {
        case .found(let release, _): return release
        case .readyToInstall: return updater.readyRelease ?? updater.offeredRelease
        default: return nil
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .padding(10)
                .padding(.top, 53)
            Text("Cra")
                .font(.system(size: 24, weight: .bold))
                .frame(height: 30)
                .padding(.top, 10)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .updaterSecondary))
                .frame(height: 16)
                .padding(.top, -2)
            content
        }
        .frame(width: 270)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 38)
    }

    private var subtitle: String {
        guard let release else { return current }
        return "\(release.version) (\(release.build))"
    }

    @ViewBuilder private var content: some View {
        switch updater.phase {
        case .idle, .checking:
            status(L10n.tr("Checking for updates…"))
            UpdaterButton(title: L10n.tr("Cancel")) { updater.dismissWindowAction() }
        case .upToDate:
            status(L10n.tr("Your browser is up to date"))
            UpdaterButton(title: L10n.tr("Close")) { updater.dismissWindowAction() }
        case .found(_, let downloaded):
            offer(downloaded: downloaded)
        case .downloading(let received, let expected):
            progress(expected > 0 ? Double(received) / Double(expected) : nil,
                     expected > 0 ? L10n.tr("\(Self.bytes(received)) of \(Self.bytes(expected))") : L10n.tr("Downloading…"))
            UpdaterButton(title: L10n.tr("Cancel")) { updater.dismissWindowAction() }
        case .extracting:
            progress(nil, L10n.tr("Preparing update…"))
            UpdaterButton(title: L10n.tr("Install and Relaunch")) {}.disabled(true)
        case .readyToInstall:
            if release != nil {
                offer(downloaded: true)
            } else {
                status(L10n.tr("Ready to Install"))
                UpdaterButton(title: L10n.tr("Install and Relaunch")) { updater.installAndRelaunch() }
            }
        case .installing:
            progress(nil, L10n.tr("Installing update…"))
            UpdaterButton(title: L10n.tr("Install and Relaunch")) {}.disabled(true)
        case .failed(let message):
            status(message)
            UpdaterButton(title: L10n.tr("Download Manually")) { updater.openDownloadPage() }
            LaterButton(title: L10n.tr("Close")) { updater.dismissWindowAction() }
        }
    }

    @ViewBuilder private func offer(downloaded: Bool) -> some View {
        status(downloaded ? L10n.tr("You have v\(current). Would you like to install v\(subtitle) now?")
                          : L10n.tr("You have v\(current). Would you like to download v\(subtitle) now?"))
        UpdaterButton(title: downloaded ? L10n.tr("Install and Relaunch")
                                        : L10n.lookup(L10n.key("Download update action"), english: L10n.tr("Download"))) { updater.installAndRelaunch() }
        LaterButton(title: L10n.tr("Remind me Later")) { updater.dismissWindowAction() }
    }

    private func status(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color(nsColor: .updaterSecondary))
            .multilineTextAlignment(.center)
            .frame(width: 208)
            .frame(minHeight: 18)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 18)
            .padding(.bottom, 10)
    }

    private func progress(_ value: Double?, _ label: String) -> some View {
        VStack(spacing: 6) {
            if let value { ProgressView(value: value) } else { ProgressView().progressViewStyle(.linear) }
            Text(label).font(.system(size: 11)).foregroundStyle(Color(nsColor: .updaterSecondary)).monospacedDigit()
        }
        .controlSize(.small)
        .frame(width: 170)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    private static func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

/// The wide button.
private struct UpdaterButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(UpdaterButtonStyle())
            .accessibilityLabel(title)
            .clickTarget(title)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 19)
    }
}

/// Arc's UpdaterButtonBackgroundColor with a faint shadow; the label is white ≈80% in dark mode.
private struct UpdaterButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.primary.opacity(enabled ? 0.94 : 0.4))
            .frame(width: 170, height: 48)
            .background(shape.fill(Color(nsColor: .updaterButton)).shadow(color: .black.opacity(0.1), radius: 5))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Arc: "remind me to download and install the update later".
private struct LaterButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Color(nsColor: .updaterSecondary))
            .keyboardShortcut(.cancelAction)
            .padding(.top, 12)
            .padding(.bottom, -12)
    }
}

/// Arc's ReleaseNotesView: the appcast item's HTML with Arc's style (-apple-system 12px,
/// list rows 20px, links #458AFF).
private struct ReleaseNotesView: View {
    let release: SoftwareUpdater.Release
    let openNotes: () -> Void
    @State private var changes: [String]?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(L10n.tr("New Version Available")).font(.system(size: 15, weight: .bold))
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if let html = release.notesHTML, !html.isEmpty {
                        Text(Self.render(html))
                    } else if let changes {
                        if changes.isEmpty { Text(L10n.tr("Release notes are unavailable.")) }
                        ForEach(changes.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("•")
                                Text((try? AttributedString(markdown: changes[index],
                                    options: .init(interpretedSyntax: .inlineOnly))) ?? AttributedString(changes[index]))
                            }
                        }
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel(L10n.tr("Loading release notes"))
                    }
                    Button(L10n.tr("Full Release Notes"), action: openNotes).buttonStyle(.link).padding(.top, 6)
                }
                .font(.system(size: 12))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 22)
        .frame(width: 398, height: 394)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .updaterButton))
            .shadow(color: .black.opacity(0.15), radius: 6))
        .task { await loadChanges() }
    }

    /// Production appcasts often have only a link. Fetch public text only while the offer is visible.
    private func loadChanges() async {
        guard release.notesHTML?.isEmpty != false else { return }
        struct Notes: Decodable { let body: String }
        guard let url = UpdateChangelog.url(version: release.version),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let notes = try? JSONDecoder().decode(Notes.self, from: data) else {
            changes = []
            return
        }
        changes = UpdateChangelog.changes(in: notes.body)
    }

    private static func render(_ html: String) -> AttributedString {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let styled = """
        <style>
        body { font-family: -apple-system, BlinkMacSystemFont; font-size: 12px; color: \(dark ? "#fff" : "rgb(20, 20, 20)"); }
        li { line-height: 20px; }
        a, a:visited { color: #458AFF; }
        </style>
        """ + html
        guard let data = styled.data(using: .utf8),
              let s = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                                                    .characterEncoding: String.Encoding.utf8.rawValue],
                                              documentAttributes: nil),
              let a = try? AttributedString(s, including: \.appKit) else { return AttributedString(html) }
        return a
    }
}

private extension NSColor {
    /// The version and status lines: white 50% in dark mode (Arc measures 0.50, a touch under
    /// secondaryLabelColor's 0.55).
    static let updaterSecondary = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 1 : 0, alpha: 0.5)
    }
    static let updaterButton = NSColor(name: "UpdaterButtonBackgroundColor") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
    }
}
