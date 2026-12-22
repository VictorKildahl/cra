import AppKit
import SwiftUI

/// Arc's dialog card (measured against Arc 1.172.1's Quit and Delete Space sheets, 7 Nov 2026: #161C2F).
/// The profile dialogs and Edit Pinned URL still draw on it in both appearances; AppDialog's sheets take
/// `DialogPalette` for the app's appearance (#990).
enum DialogTheme {
    static let card = Color(DialogPalette.dark.card)
    static let body = Color(DialogPalette.dark.body)
}

extension EnvironmentValues {
    /// The colours a dialog's card and buttons draw in: Arc's dark sheet unless the dialog sets the light one (#990).
    @Entry var dialogPalette = DialogPalette.dark
}

/// The card a dialog draws on. The sheet it sits in already has macOS's 1 pt light edge, as Arc's does,
/// so the card draws none of its own.
struct DialogSurface: ViewModifier {
    var cornerRadius: CGFloat = 24
    @Environment(\.dialogPalette) private var palette

    func body(content: Content) -> some View {
        content
            // No rounder than the sheet it covers: macOS 15's 10 pt sheet showed white in a 16 pt card's corners (#753).
            .background(Color(palette.card), in: RoundedRectangle(
                cornerRadius: DialogCorner.radius(cornerRadius, macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
                style: .continuous))
            .environment(\.colorScheme, palette.isDark ? .dark : .light)
    }
}

struct DialogButton: View {
    enum Style {
        case secondary, primary, accent, destructive

        /// Arc 1.172.1's Quit sheet under the pointer: 10 % white over Cancel (#302F60 → #454470, its key
        /// badge too), 10 % black over Quit (#3339F1 → #2D33D9).
        var hoverTint: Color { self == .secondary ? .white : .black }
    }
    /// Colours of its own in place of the dialog palette's, for a button off a dialog (the home page's search bar,
    /// HomeDialogButton): fill, 1 pt edge, title, key and its badge, and what a hover lays over it. No lip.
    struct Colors: Equatable {
        var fill: Color
        var edge: Color
        var label: Color
        var key: Color
        var badge: Color
        var hover: Color
    }
    let title: String
    let key: String
    let enabled: Bool
    let style: Style
    var badge: CGSize?
    var colors: Colors?
    /// An SF Symbol before the title, in the title's ink (the home bar's "Open a tab or file" arrow).
    var symbol: String?
    /// Arc's sheet buttons are 37 pt tall; the home bar's are lower.
    var height: CGFloat = 37
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dialogPalette) private var palette

    init(title: String, key: String, enabled: Bool, primary: Bool, action: @escaping () -> Void) {
        self.init(title: title, key: key, enabled: enabled, style: primary ? .primary : .secondary, action: action)
    }

    init(title: String, key: String, enabled: Bool, style: Style, badge: CGSize? = nil, colors: Colors? = nil, symbol: String? = nil,
         height: CGFloat = 37, action: @escaping () -> Void) {
        self.title = title
        self.key = key
        self.enabled = enabled
        self.style = style
        self.badge = badge
        self.colors = colors
        self.symbol = symbol
        self.height = height
        self.action = action
    }

    // Destructive (Delete in Arc's Delete Space and Delete Live Folder sheets): fill #E2492C, no lighter rim,
    // key badge #E55B41 edged #E86D56 as captured; the hex values here render to those on Cra's sheets.
    // On Arc's dark sheet a disabled default button turns navy; on the light one it keeps its colours, faded (#990).
    private var accent: Bool { style == .accent && (enabled || !palette.isDark) }
    private var destructive: Bool { style == .destructive && (enabled || !palette.isDark) }
    private var primary: Bool { style != .secondary }
    /// A secondary button brightens on Arc's dark sheet and darkens on its light one (#990); the others darken.
    private var hoverTint: Color { style == .secondary ? Color(palette.secondaryHover) : style.hoverTint }

    /// Own colours with no badge to show: the key's glyph stands bare after the title, as on the home bar's Go, so the
    /// title and glyph sit in the button's middle rather than the glyph in an unseen key's.
    private var bareKey: Bool { colors?.badge == .clear }

    private var labelColor: Color {
        colors?.label ?? (accent || destructive ? .white : primary ? (enabled ? Color(hex: "#EBEBEF") : Color(hex: "#5B5C7F"))
                          : Color(enabled ? palette.label : palette.labelDisabled))
    }
    private var keyColor: Color {
        colors?.key ?? (destructive ? .white : accent ? Color(hex: "#EDEDFF")
                        : primary ? (enabled ? Color(hex: "#B7B7DD") : Color(hex: "#5F6193"))
                        : Color(enabled ? palette.secondaryKey : palette.secondaryKeyDisabled))
    }
    private var badgeFill: Color {
        colors?.badge ?? (destructive ? Color(hex: "#F74C31") : accent ? Color(palette.accentBadge)
                          : primary ? Color(hex: enabled ? "#4E4C9A" : "#222469") : Color(palette.secondaryBadge))
    }
    private var badgeEdge: Color {
        colors != nil ? .clear : destructive ? Color(hex: "#FA624C") : accent ? Color(hex: "#6B71FE") : .clear
    }
    private var fillColor: Color {
        colors?.fill ?? (destructive ? Color(palette.destructiveFill) : accent ? Color(palette.accentFill)
                         : primary ? Color(hex: enabled ? "#3B3C8F" : "#1C1D4C") : Color(palette.secondaryFill))
    }
    private var edgeColor: Color {
        colors?.edge ?? (destructive ? Color(palette.destructiveFill) : accent ? Color(palette.accentEdge)
                         : primary ? (enabled ? Color(hex: "#6362A9") : .clear) : Color(palette.secondaryEdge))
    }
    // Arc's default buttons sit on a darker lip, ~1.5 pt below: blue for Quit and Save, a dark red for Delete (#41232A in
    // Arc 1.172.1's Delete Space sheet). In Light mode the white ones have a grey lip too (#E2E2E2, #990).
    private var lipColor: Color {
        colors != nil ? .clear
            : style == .accent ? (accent ? Color(palette.accentLip) : Color(hex: "#1D2259"))
            : destructive ? Color(palette.destructiveLip)
            : style == .secondary ? palette.secondaryLip.map { Color($0) } ?? .clear : .clear
    }
    private var hoverColor: Color {
        colors?.hover ?? hoverTint.opacity(style == .secondary ? palette.secondaryHoverAlpha : 0.1)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: bareKey ? 6 : 9) {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .medium)) }
                    if !title.isEmpty { Text(title).font(.system(size: 13, weight: .medium)) }
                }
                .foregroundStyle(labelColor)
                if !key.isEmpty {
                    // Arc's Quit sheet (#876): ESC 35 × 20 pt, ↩ 28 × 20 pt with the return glyph in its middle. The
                    // text arrow sat 1.25 pt high, on its font's line rather than in the badge.
                    let size = badge ?? (key == "↩" ? CGSize(width: 28, height: 20) : CGSize(width: 35, height: 20))
                    Group {
                        // The 11 pt symbol is 15 pt wide. Centred in the 28 pt key it starts at 6.5 pt, which a 1x screen
                        // rounds down, and its 1x glyph sits a further half point left: a point left of the middle there.
                        // A point of lead on 1x puts it back; Retina draws the half point as it is.
                        if key == "↩" { Image(systemName: "return").padding(.leading, displayScale < 2 ? 1 : 0) } else { Text(key) }
                    }
                        .font(.system(size: 11, weight: bareKey ? .medium : .bold))
                        .foregroundStyle(keyColor)
                        .frame(minWidth: bareKey ? nil : size.width, maxWidth: bareKey ? nil : badge?.width,
                               minHeight: bareKey ? nil : size.height, maxHeight: bareKey ? nil : size.height)
                        .background(RoundedRectangle(cornerRadius: badge == nil ? 5 : 3, style: .continuous).fill(badgeFill))
                        .overlay(RoundedRectangle(cornerRadius: badge == nil ? 5 : 3, style: .continuous).strokeBorder(badgeEdge, lineWidth: 1))
                }
            }
            .padding(.leading, colors == nil ? 12.5 : 14)
            .padding(.trailing, colors == nil ? 12 : 14)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fillColor))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(edgeColor, lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(lipColor).offset(y: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovered && enabled ? hoverColor : .clear)
                .allowsHitTesting(false))
        }
        .opacity(colors == nil && !enabled && !palette.isDark && style != .secondary ? 0.4 : 1)
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.1), value: hovered)
        .accessibilityLabel(title)
        .fixedSize()
        .clickTarget(title)
    }
}

/// Dia's "It can:" box on its install sheet (2x capture, 30 Nov 2026; a screenshot, so to about half a point), drawn on
/// Arc's card for Cra's install sheet (#998): the heading's caps 12.5 pt and its ink 11 pt into the box, a bulleted line
/// per permission in 13 pt on a 20 pt pitch with the bullets 18.5 pt and their text 27 pt in, the last line's descenders
/// 7.5 pt above the box's bottom, 8 pt corners, and a fill a little lighter than the card (`DialogPalette.listFill`). The
/// lines Chromium puts under a permission (its sites) follow it in 12 pt.
struct DialogListBox: View {
    let heading: String
    let lines: [ExtensionInstallAsk.Permission]
    @Environment(\.dialogPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading)
            ForEach(lines.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 3.5) {
                    Text("•")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lines[index].line).fixedSize(horizontal: false, vertical: true)
                        ForEach(lines[index].details.indices, id: \.self) { detail in
                            Text(lines[index].details[detail]).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 7)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Color(palette.body))
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(palette.listFill)))
    }
}

struct DialogScrollContent<Content: View>: NSViewRepresentable {
    let width: CGFloat
    let maximumHeight: CGFloat
    let content: () -> Content

    init(width: CGFloat, maximumHeight: CGFloat, @ViewBuilder content: @escaping () -> Content) {
        self.width = width
        self.maximumHeight = maximumHeight
        self.content = content
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.horizontalScrollElasticity = .none
        scroll.documentView = NSHostingView(rootView: AnyView(content().frame(width: width, alignment: .leading)))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let host = scroll.documentView as? NSHostingView<AnyView> else { return }
        host.rootView = AnyView(content().frame(width: width, alignment: .leading))
        resize(scroll)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        resize(scroll)
    }

    @discardableResult
    private func resize(_ scroll: NSScrollView) -> CGSize {
        guard let host = scroll.documentView else { return .zero }
        let height = host.fittingSize.height
        host.setFrameSize(NSSize(width: width, height: height))
        scroll.hasVerticalScroller = height > maximumHeight
        scroll.contentView.scroll(to: NSPoint(x: 0, y: host.isFlipped ? 0 : max(0, height - maximumHeight)))
        return CGSize(width: width, height: min(height, maximumHeight))
    }
}

final class DialogPanel: NSPanel, SidebarAskedSheet {
    var onDismiss: (() -> Void)?
    /// Asked for over the floating sidebar's panel and hung on its browser window instead (#1519, #1841).
    private(set) var askedFromSidebar = false
    var handleKey: ((NSEvent) -> Bool)?
    private weak var owner: NSWindow?
    private var parentObserver: NSObjectProtocol?
    private(set) var isDismissing = false
    private var isClosed = false

    override var canBecomeKey: Bool { true }

    convenience init<Content: View>(over parent: NSWindow?, content: Content) {
        self.init(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        hidesOnDeactivate = false
        let host = NSHostingView(rootView: content)
        contentView = host
        setContentSize(host.fittingSize)
        // A child panel, the floating sidebar's, hands its sheets to the browser window (`host(for:)`).
        askedFromSidebar = parent.map { Self.host(for: $0) !== $0 } ?? false
        let parent = parent.map(Self.host(for:))
        owner = parent
        if let parent {
            parentObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        } else {
            center()
        }
    }

    /// The window a sheet asked for over `window` hangs on: a child panel's browser window (the floating sidebar's, #1519).
    static func host(for window: NSWindow) -> NSWindow {
        // A panel whose content is drawn in another window (the floating sidebar in the browser window) hangs its sheets there.
        if let drawnIn = (window as? DialogHostingPanel)?.dialogHost { return drawnIn }
        guard DialogHost.hangsOnParent(isPanel: window is NSPanel, hasParent: window.parent != nil), let parent = window.parent else { return window }
        return parent
    }

    func show() {
        if let owner {
            // The floating sidebar reads at willBeginSheet which sheet is coming (#1841).
            SheetBeginning.hanging(self) { owner.beginSheet(self) { [weak self] _ in self?.finishClose() } }
        } else {
            makeKeyAndOrderFront(nil)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }

    override func close() {
        guard !isClosed, !isDismissing else { return }
        isDismissing = true
        if let parent = sheetParent {
            parent.endSheet(self)
        } else {
            finishClose()
        }
    }

    private func finishClose() {
        guard !isClosed else { return }
        isClosed = true
        let dismissed = onDismiss
        onDismiss = nil
        handleKey = nil
        if let parentObserver { NotificationCenter.default.removeObserver(parentObserver) }
        parentObserver = nil
        orderOut(nil)
        super.close()
        dismissed?()
    }

    @discardableResult
    static func present<Content: View>(over parent: NSWindow, _ content: (@escaping () -> Void) -> Content) -> Bool {
        guard host(for: parent).attachedSheet == nil else { return false }
        var panel: DialogPanel?
        let window = DialogPanel(over: parent, content: content { panel?.close() })
        panel = window
        window.onDismiss = { panel = nil }
        window.show()
        return true
    }
}

/// A panel whose content may be drawn in another window, which then holds its sheets (DialogPanel.host(for:)).
protocol DialogHostingPanel: NSWindow {
    var dialogHost: NSWindow? { get }
}
