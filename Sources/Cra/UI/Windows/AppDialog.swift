import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class AppDialog {
    let title: String

    let message: String

    let actions: DialogActions

    let icon: Icon

    let list: ListBox?

    /// Space between the title and the message or the box; nil for the confirmation sheets' own.
    let messageSpacing: CGFloat?

    let width: CGFloat

    let buttonSpacing: CGFloat

    let buttonOutset: CGFloat

    /// Arc's older dialog sheet (showDialogSheetDeprecated, the share warning): 48.5 pt margins
    /// instead of 38.5, tighter rows, and Arc's own dark checkbox instead of the system one.
    let older: Bool

    /// Space above the content, and above the text field. Arc's Rename Space… dialog sits its title and field lower
    /// than its other sheets (SpaceRenameDialog).
    let top: CGFloat

    let inputSpacing: CGFloat

    var input: String?

    let placeholder: String

    let requiresInput: Bool

    let suppressionTitle: String?

    /// A name in the title and the message that stands out in bold, as Arc's space names do (#2320).
    let strong: String?

    var isSuppressed = false

    /// The default button is off, and Return does nothing, while this is set: the install sheet's first half second (#998).
    var holdsDefault = false

    /// A key besides Return that presses the first button, auto-repeats aside: ⌘Q again on "Quit Cra?", as in Arc.
    var firstButtonKey: ((NSEvent) -> Bool)?

    /// Arc's sheet in the app's appearance, read when its window is made: dark in Dark mode, light in Light (#990).
    private(set) var palette = DialogPalette.dark

    /// The card's width: `width`, or wider when a translation's buttons need more room than its margins leave them.
    private(set) var cardWidth: CGFloat

    private var presentedWindow: DialogPanel?

    private var completion: ((NSApplication.ModalResponse) -> Void)?

    private var runningModal = false

    private var result = NSApplication.ModalResponse.abort

    init(title: String, message: String = "", actions: [DialogAction] = [DialogAction(L10n.tr("OK"))],
         input: String? = nil, placeholder: String = "", requiresInput: Bool = false, suppressionTitle: String? = nil,
         icon: Icon = .mark, list: ListBox? = nil, messageSpacing: CGFloat? = nil, width: CGFloat = 450, buttonSpacing: CGFloat = 38,
         buttonOutset: CGFloat = 10.5, older: Bool = false, top: CGFloat? = nil, inputSpacing: CGFloat = 18,
         needsClick: Bool = false, strong: String? = nil) {
        self.title = title
        self.message = message
        self.actions = DialogActions(actions, needsClick: needsClick)
        self.icon = icon
        self.list = list
        self.messageSpacing = messageSpacing
        self.width = width
        cardWidth = width
        self.buttonSpacing = buttonSpacing
        self.buttonOutset = buttonOutset
        self.older = older
        self.top = top ?? (older ? 44 : 38.5)
        self.inputSpacing = inputSpacing
        self.input = input
        self.placeholder = placeholder
        self.requiresInput = requiresInput
        self.suppressionTitle = suppressionTitle
        self.strong = strong
    }

    convenience init(error: Error) {
        let error = error as NSError
        self.init(title: error.localizedDescription, message: error.localizedRecoverySuggestion ?? error.localizedFailureReason ?? "")
    }
}

extension AppDialog {
    enum Icon: Equatable {
        case mark, application, envelope, none
        /// Arc's install sheet (#998): Cra's icon, an arrow to it, and the extension's icon (nil draws a placeholder).
        case extensionInstall(NSImage?)
        /// Arc's save-password sheet (#1513): a white key on a 62 pt tile.
        case passwordKey
        /// Arc's Clear Archive sheet (#2320): a white archive box on the same tile.
        case archive
    }

    /// Lines in a box under the title, in Dia's style: the install sheet's "It can:" (#998).
    struct ListBox {
        let heading: String
        let lines: [ExtensionInstallAsk.Permission]
    }

    var inset: CGFloat { older ? 48.5 : 38.5 }

    /// Arc's question before Clear Archive, word for word (giladgd's capture in #2320): nothing brings a cleared archive back.
    static func archiveClearing() -> AppDialog {
        AppDialog(title: L10n.tr("Are you sure you’d like to Clear Archive?"),
                  message: L10n.tr("This action is permanent."),
                  actions: [DialogAction(L10n.tr("Clear Archive"), role: .destructive), .cancel], icon: .archive)
    }

    static func easelDeletion() -> AppDialog {
        AppDialog(title: L10n.tr("Are you sure you want to delete this Easel?"),
                  message: L10n.tr("Doing so will delete the Easel permanently."),
                  actions: [DialogAction(L10n.tr("Delete"), role: .destructive), .cancel])
    }

    /// Arc's question before a capture on an easel shows the live website (easel.liveWebCardEduDialogSeen), word for word.
    static func easelLive() -> AppDialog {
        AppDialog(title: L10n.tr("Replace this screenshot with the live website?"),
                  message: L10n.tr("See an up-to-date, interactive view of whatever you've captured. This does not work on all sites. You can always flip back to the screenshot from this menu."),
                  actions: [DialogAction(L10n.tr("Show Live Website")), .cancel])
    }

    /// Arc's privacy warning before a share link is made (Share Folder…, Share N Items…; #356,
    /// #357), word for word: Arc 1.17x's Dialogs.SheetWindow, captured at 2x on 11 Nov 2026 (560 pt
    /// card, the envelope 62 × 49.5 pt at 48.5, 44.5). Arc names the picked tabs a Folder too.
    /// Arc's warning before a share link, worded for what is shared: "Folder", or "Split View" (#600).
    static func shareLink(kind: String = L10n.tr("Folder")) -> AppDialog {
        AppDialog(title: L10n.tr("Send this \(kind) to anyone, on any browser."),
                  message: L10n.tr("Anyone with this link can view your \(kind). Viewers won’t receive future updates and this permalink cannot be deleted."),
                  actions: [DialogAction(L10n.tr("Copy Link to \(kind)")), .cancel], suppressionTitle: L10n.tr("Never show me this again."),
                  icon: .envelope, width: 560, buttonSpacing: 32, buttonOutset: 21, older: true)
    }

    static var parentWindow: NSWindow? { parentWindow(fitting: 0) }

    /// The window a dialog `width` wide hangs from: the key or main window, else the frontmost, that is that wide.
    /// A sheet wider than its window hangs off both sides (the 450 pt "Downloads in progress" over the 270 pt
    /// updater window, X 17 Nov 2026). Without one that wide, the first that can hold a sheet.
    static func parentWindow(fitting width: CGFloat) -> NSWindow? {
        let candidates = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + NSApp.orderedWindows
        var narrower: NSWindow?
        for candidate in candidates {
            var window = candidate
            while let parent = window.parent { window = parent }
            guard window.isVisible && window.canBecomeMain else { continue }
            if window.frame.width >= width { return window }
            if narrower == nil { narrower = window }
        }
        return narrower
    }

    @discardableResult
    func runModal() -> NSApplication.ModalResponse {
        runModal(over: Self.parentWindow(fitting: width))
    }

    @discardableResult
    func runModal(over parent: NSWindow?) -> NSApplication.ModalResponse {
        if let parent, DialogPanel.host(for: parent).attachedSheet != nil { return .abort }
        let window = prepareWindow(over: parent)
        runningModal = true
        Self.presented = self
        window.show()
        let response = NSApp.runModal(for: window)
        runningModal = false
        window.close()
        return response
    }

    /// The dialog's window while it shows, for scenario hooks.
    var window: DialogPanel? { presentedWindow }

    /// For scenarios (#990): the title and the colours the sheet took, as sRGB hex.
    var debugLook: String {
        func hex(_ c: RGB) -> String { String(format: "#%02X%02X%02X", Int((c.r * 255).rounded()), Int((c.g * 255).rounded()), Int((c.b * 255).rounded())) }
        return "\(title) card=\(hex(palette.card)) title=\(hex(palette.title)) cancel=\(hex(palette.secondaryFill)) dark=\(palette.isDark ? 1 : 0)"
    }

    var isShowing: Bool { presentedWindow != nil }

    /// For scenarios: the title, the field's text, and whether the field has the keys with all of its text selected.
    var debugField: String {
        let editor = presentedWindow?.firstResponder as? NSTextView
        let all = editor.map { $0.selectedRange() == NSRange(location: 0, length: ($0.string as NSString).length) } ?? false
        return "\(title) input=\(input ?? "-") selected=\(all ? "all" : "none")"
    }

    func present(over parent: NSWindow, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard DialogPanel.host(for: parent).attachedSheet == nil else {
            completion(.abort)
            return
        }
        self.completion = completion
        Self.presented = self
        prepareWindow(over: parent).show()
    }

    /// The dialog last presented, for `cra://debug?answerDialog=` and `updaterRelaunch=`.
    static weak var presented: AppDialog?

    /// Takes a presented sheet down as if nothing was chosen: its completion gets `.abort`.
    func close() { presentedWindow?.close() }

    func prepareWindow(over parent: NSWindow? = nil) -> DialogPanel {
        if let window = presentedWindow { return window }
        result = .abort
        palette = DialogPalette(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua)
        // Arc's own Quit row is a few points wider than its card's usual margins leave it, and its card stays 450 pt.
        let row = NSHostingView(rootView: AppDialogButtonRow(dialog: self)).fittingSize.width + 2 * (inset - buttonOutset)
        cardWidth = row > width + 6 ? row.rounded(.up) : width
        let window = DialogPanel(over: parent, content: AppDialogView(dialog: self))
        window.title = title
        window.onDismiss = { [self] in
            presentedWindow = nil
            let done = completion
            completion = nil
            if runningModal { NSApp.stopModal(withCode: result) }
            done?(result)
        }
        // The panel sees a key before its field and the field's input method do.
        window.handleKey = { [weak self] event in
            guard let self else { return false }
            if !event.isARepeat, firstButtonKey?(event) == true {
                select(0)
                return true
            }
            let hasMarkedText = (event.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
            switch actions.keyOutcome(keyCode: event.keyCode, modifiers: event.modifierFlags.rawValue, hasMarkedText: hasMarkedText) {
            case .press(let index):
                select(index)
                return true
            case .swallow:
                return true
            case nil:
                return false
            }
        }
        presentedWindow = window
        return window
    }

    /// Whether the button at `index` takes a click or its key now.
    func isEnabled(at index: Int) -> Bool {
        actions.isEnabled(at: index, input: input, requiresInput: requiresInput, held: holdsDefault)
    }

    func select(_ index: Int) {
        guard let window = presentedWindow, !window.isDismissing, actions.buttons.indices.contains(index),
              isEnabled(at: index) else { return }
        result = NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index)
        window.close()
    }
}

private struct AppDialogView: View {
    @Bindable var dialog: AppDialog

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogScrollContent(width: dialog.cardWidth - 2 * dialog.inset, maximumHeight: max(140, (NSScreen.main?.visibleFrame.height ?? 800) - 250)) {
                details
            }
            if dialog.input != nil {
                DialogInputField(
                    text: Binding(get: { dialog.input ?? "" }, set: { dialog.input = $0 }),
                    placeholder: dialog.placeholder,
                    width: dialog.cardWidth - 2 * dialog.inset,
                    ink: NSColor(dialog.palette.fieldText)
                )
                .frame(height: 37)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(dialog.palette.fieldFill)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(dialog.palette.fieldEdge), lineWidth: 1))
                .padding(.top, dialog.inputSpacing)
            }
            AppDialogButtonRow(dialog: dialog)
                .padding(.horizontal, -dialog.buttonOutset)
                .padding(.top, dialog.buttonSpacing)
        }
        .padding(.horizontal, dialog.inset)
        .padding(.top, dialog.top)
        .padding(.bottom, 28)
        .frame(width: dialog.cardWidth)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(DialogSurface(cornerRadius: 16))
        .environment(\.dialogPalette, dialog.palette)
    }

    /// `text` with the first `strong` in it heavier.
    private static func marked(_ text: String, strong: String?, _ weight: Font.Weight) -> AttributedString {
        var marked = AttributedString(text)
        if let strong, !strong.isEmpty, let range = marked.range(of: strong) {
            marked[range].font = .system(size: weight == .bold ? 17.5 : 14, weight: weight)
        }
        return marked
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if dialog.icon == .envelope {
                ShareEnvelopeIcon()
                    .frame(width: 62, height: 49.5)
                    .accessibilityHidden(true)
            } else if case .extensionInstall(let image) = dialog.icon {
                ExtensionInstallIcons(extensionIcon: image)
                    .accessibilityHidden(true)
            } else if dialog.icon == .passwordKey {
                DialogIconTile(symbol: "key.fill", height: 38.2)
                    .accessibilityHidden(true)
            } else if dialog.icon == .archive {
                DialogIconTile(symbol: "archivebox", height: 30)
                    .accessibilityHidden(true)
            } else if dialog.icon != .none {
                ZStack {
                    if dialog.icon == .application {
                        Image(nsImage: NSApp.applicationIconImage).resizable()
                    } else {
                        BrandMark(size: 56)
                    }
                }
                // Arc 1.172.1 (7 Nov 2026, Quit and Delete Space sheets against Cra's, card edge to pixel): the app
                // icon shows 50.5 pt across from 43.5 pt in, the title's caps start 120 pt down, the buttons end
                // 26.5 pt from the card's right edge.
                .frame(width: dialog.icon == .mark ? 61 : 62, height: dialog.icon == .mark ? 61 : 62)
                .offset(y: dialog.icon == .application ? 0.75 : 0)
                .padding(.top, dialog.icon == .application ? -1 : 0)
                .accessibilityHidden(true)
            }
            Text(Self.marked(dialog.title, strong: dialog.strong, .bold))
                .font(.system(size: 17.5, weight: .semibold))
                .foregroundStyle(Color(dialog.palette.title))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, titleSpacing)
            if !dialog.message.isEmpty {
                Text(Self.marked(dialog.message, strong: dialog.strong, .semibold))
                    .font(.system(size: 14))
                    .lineSpacing(0.7)
                    .foregroundStyle(Color(dialog.palette.body))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, dialog.messageSpacing ?? (dialog.older ? 8 : 16))
            }
            if let list = dialog.list {
                DialogListBox(heading: list.heading, lines: list.lines)
                    .padding(.top, dialog.messageSpacing ?? 16)
            }
            if let title = dialog.suppressionTitle, dialog.older {
                DialogCheckbox(title: title, isOn: $dialog.isSuppressed, palette: dialog.palette)
                    .padding(.leading, 1)
                    .padding(.top, 14)
            } else if let title = dialog.suppressionTitle {
                Toggle(title, isOn: $dialog.isSuppressed)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(dialog.palette.body))
                    .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var titleSpacing: CGFloat {
        switch dialog.icon {
        case .none: return 0
        case .envelope: return 23.5
        // Arc 1.176.0's install sheet (2x capture, 30 Nov 2026): the title's caps 120 pt down, 20 pt under the icons' art.
        case .extensionInstall: return 16.5
        case .passwordKey, .archive: return 17.5
        case .application: return 18
        case .mark: return 17.5
        }
    }
}

/// Arc's extra choice ("Quit, and don’t ask again") sits at the card's left edge, the rest at its right.
private struct AppDialogButtonRow: View {
    let dialog: AppDialog

    var body: some View {
        HStack(spacing: 7) {
            buttons(dialog.actions.leadingOrder)
            Spacer(minLength: 0)
            buttons(dialog.actions.trailingOrder)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func buttons(_ order: [Int]) -> some View {
        ForEach(order, id: \.self) { index in
            let action = dialog.actions.buttons[index]
            DialogButton(title: action.title, key: dialog.actions.key(at: index), enabled: dialog.isEnabled(at: index),
                         style: style(action.role)) { dialog.select(index) }
        }
    }

    private func style(_ role: DialogAction.Role) -> DialogButton.Style {
        switch role {
        case .primary: return .accent
        case .destructive: return .destructive
        case .secondary, .cancel: return .secondary
        }
    }
}

/// The tile on Arc's save-password sheet (#1513), to the reporter's 2x capture of Arc (issue 1513, 11 Dec 2026): 62 pt
/// square in #2A2E47 on the card's #111525, a white upright key 33 pt tall in its middle (key.fill draws 38.2 pt high for that).
/// Its Clear Archive sheet has the same tile with an archive box, 28 × 26 pt (#2320).
struct DialogIconTile: View {
    let symbol: String
    let height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(Color(.sRGB, red: 42 / 255, green: 46 / 255, blue: 71 / 255))
            .frame(width: 62, height: 62)
            .overlay(glyph.resizable().renderingMode(.template).scaledToFit().frame(height: height).foregroundStyle(.white))
    }

    /// Through NSImage: SwiftUI's Image(systemName:) draws nothing in a view cached to a bitmap (the dialog snapshots).
    private var glyph: Image {
        Image(nsImage: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
    }
}

/// The badge on Arc's share warning: a violet envelope with a postmark, drawn here to the 2x capture
/// of Arc 1.17x (11 Nov 2026) rather than taken from Arc's assets. 62 × 49.5 pt, colours in Display P3
/// as captured.
struct ShareEnvelopeIcon: View {
    private static func p3(_ hex: UInt32) -> Color {
        Color(.displayP3, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        Canvas { context, size in
            let ink = Self.p3(0x6362A3)
            let card = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), cornerRadius: 3.5)
            context.fill(card, with: .color(Self.p3(0x302F5C)))
            context.stroke(card, with: .color(ink), lineWidth: 4)
            var flap = Path()
            flap.move(to: CGPoint(x: 8.25, y: 9.5))
            flap.addLine(to: CGPoint(x: 30.75, y: 22))
            flap.addLine(to: CGPoint(x: 53.25, y: 9.5))
            context.stroke(flap, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: 40, y: 27.75, width: 15, height: 15)), with: .color(Self.p3(0x6D6C96)))
            for dy in [0.0, 3.75] {
                var wave = Path()
                wave.move(to: CGPoint(x: 24.75, y: 28.5 + dy))
                wave.addCurve(to: CGPoint(x: 43, y: 32.25 + dy), control1: CGPoint(x: 34, y: 27.75 + dy), control2: CGPoint(x: 37, y: 32 + dy))
                wave.addLine(to: CGPoint(x: 50.75, y: 32.25 + dy))
                context.stroke(wave, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
            }
        }
    }
}

/// The row over Arc 1.176.0's install sheet (#998), from its 2x capture (30 Nov 2026; a screenshot, so to about half a
/// point): the app's icon with its art 62 pt across, an arrow pointing at it from the extension, and the extension's
/// icon in a 62 pt square, as Chromium's 128 px icons put their art in the middle 96 px (Snake's art is 47 pt). The arrow
/// is 25.5 × 20.5 pt with a 2.25 pt round stroke, 18.5 pt from the app's art and 17.75 pt from the extension's square.
struct ExtensionInstallIcons: View {
    let extensionIcon: NSImage?
    @Environment(\.dialogPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            // Cra's icon, on macOS's icon grid, has its art in the middle 824 of its 1024 px, so a 77 pt square shows Arc's
            // 62 pt of art; the row lays out the art alone.
            Image(nsImage: NSApp.applicationIconImage).resizable()
                .frame(width: 77, height: 77)
                .padding(-7.5)
            InstallArrow()
                .stroke(Color(palette.arrow), style: StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
                .frame(width: 25.5, height: 20.5)
                .padding(.leading, 18.5)
                .padding(.trailing, 17.75)
            Group {
                if let extensionIcon {
                    Image(nsImage: extensionIcon).resizable().interpolation(.high)
                } else {
                    // Chromium gives every extension an icon, its puzzle piece when it has none; a made-up prompt has none.
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(palette.listFill))
                        .overlay(Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 22)).foregroundStyle(Color(palette.arrow)))
                        .padding(7.75)
                }
            }
            .frame(width: 62, height: 62)
        }
    }

    /// A left arrow drawn for its stroke: the tip at the left, the head 11 pt long.
    private struct InstallArrow: Shape {
        func path(in rect: CGRect) -> Path {
            let inset = 1.125, mid = rect.midY
            var path = Path()
            path.move(to: CGPoint(x: rect.maxX - inset, y: mid))
            path.addLine(to: CGPoint(x: rect.minX + inset, y: mid))
            path.move(to: CGPoint(x: rect.minX + 11.25, y: rect.minY + inset))
            path.addLine(to: CGPoint(x: rect.minX + inset, y: mid))
            path.addLine(to: CGPoint(x: rect.minX + 11.25, y: rect.maxY - inset))
            return path
        }
    }
}

/// Arc's checkbox on its older dialog sheet: a 16 pt dark rounded square, no border, and the label
/// in near-white 13 pt, 14 pt to its right; ticked, Display P3 #397CF7 with a 2 pt white check (2x captures of
/// the share warning in Arc 1.17x, 11 and 12 Nov 2026).
struct DialogCheckbox: View {
    let title: String
    @Binding var isOn: Bool
    var palette = DialogPalette.dark

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(isOn ? Color(.displayP3, red: 0x39 / 255, green: 0x7C / 255, blue: 0xF7 / 255) : Color(palette.checkboxFill))
                    .frame(width: 16, height: 16)
                    .overlay {
                        if isOn {
                            Path { p in
                                p.move(to: CGPoint(x: 3.75, y: 8.25))
                                p.addLine(to: CGPoint(x: 6.75, y: 11.5))
                                p.addLine(to: CGPoint(x: 12, y: 4.5))
                            }
                            .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                Text(title).font(.system(size: 13)).foregroundStyle(Color(palette.checkboxLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Native AppKit text input for `AppDialog` so typing, clicking anywhere in the box,
/// and Edit-menu shortcuts (`⌘V`, `⌘A`, `⌘C`, `⌘Z`) work reliably inside sheet `NSPanel`s.
private struct DialogInputField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let width: CGFloat
    var ink = NSColor.white

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> DialogInputContainer {
        let container = DialogInputContainer(placeholder: placeholder, width: width, ink: ink)
        container.field.delegate = context.coordinator
        container.field.stringValue = text
        return container
    }

    func updateNSView(_ container: DialogInputContainer, context: Context) {
        context.coordinator.text = $text
        if container.field.stringValue != text {
            container.field.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }
    }
}

@MainActor
final class DialogInputContainer: NSView {
    let field = NSTextField()
    private var didAutoFocus = false

    init(placeholder: String, width: CGFloat, ink: NSColor = .white) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 37))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.textColor = ink
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: ink.withAlphaComponent(0.45)]
        )
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let lineHeight = ceil(field.fittingSize.height)
        let insetX: CGFloat = 12
        field.frame = NSRect(x: insetX, y: floor((bounds.height - lineHeight) / 2),
                             width: max(0, bounds.width - insetX * 2), height: lineHeight)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !didAutoFocus else { return }
        didAutoFocus = true
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window.isVisible else { return }
            window.makeFirstResponder(self.field)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
        field.currentEditor()?.mouseDown(with: event)
    }
}
