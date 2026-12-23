import AppKit

/// What the Notify Me popover needs to know about the page, and what its buttons do. `confirm` returns why the watch
/// couldn't be made (the popover stays open and says so), or nil when it was.
struct NotifyMeModel {
    var host: String
    var pageTitle: String
    /// The page's watch while it has one: the popover then edits it, and can stop it.
    var watch: PageWatch?
    /// System Settings has Cra's notifications off: matches show in Cra alone, and the popover says so.
    var notificationsOff: Bool
    var confirm: (_ lookFor: String, _ interval: PageWatchInterval) -> PageWatchAddRefusal? = { _, _ in nil }
    var stopWatching: () -> Void = {}
}

/// Notify Me's popover (Cra's own, Arc had none), made from the translate popover's pieces so it looks like a
/// neighbour of it: the same 236 pt width, 10 pt insets, material, 14 pt text and 32 pt buttons. It hangs under the
/// site controls' button, like the Site Control Center. The page's name over a field for what to look for, the
/// frequency as a menu button, and Notify Me (Done on a page already watched) with Stop Watching beside it.
@MainActor
final class NotifyMePopover: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    var isShown: Bool { popover?.isShown == true }
    /// The shown popover's controls, for scenarios.
    private(set) weak var content: NotifyMePopoverView?

    func show(relativeTo rect: NSRect, of view: NSView, model: NotifyMeModel) {
        if let p = popover, p.isShown { p.performClose(nil) }
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        p.appearance = NSAppearance(named: SystemAppearance.shared.isDark ? .darkAqua : .aqua)
        var m = model
        let confirm = model.confirm
        m.confirm = { [weak p] lookFor, interval in
            let refusal = confirm(lookFor, interval)
            if refusal == nil { p?.performClose(nil) }
            return refusal
        }
        let stop = model.stopWatching
        m.stopWatching = { [weak p] in p?.performClose(nil); stop() }
        let v = NotifyMePopoverView(model: m)
        v.onClose = { [weak p] in p?.performClose(nil) }
        v.onResize = { [weak p] size in p?.contentSize = size }
        let host = NSViewController()
        host.view = v
        p.contentViewController = host
        // Not preferredContentSize: with one, the error line's room grows the popover but not its content (#2514).
        p.contentSize = v.frame.size
        popover = p
        content = v
        p.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
        content = nil
    }
}

final class NotifyMePopoverView: NSView, NSTextFieldDelegate {
    static let width: CGFloat = 236
    private static let inset: CGFloat = 10

    private let model: NotifyMeModel
    private let title = NSTextField(labelWithString: L10n.tr("Notify Me"))
    private let page: NSTextField
    private let fieldBox = NSView()
    let field = NSTextField(string: "")
    private let hint = NSTextField(wrappingLabelWithString: L10n.tr("Leave empty to be told about any change."))
    let frequency: TranslatePopoverButton
    private let error = NSTextField(wrappingLabelWithString: "")
    private let notificationsNote = NSTextField(wrappingLabelWithString: L10n.tr("Notifications for Cra are turned off in System Settings, so matches will show in Cra only."))
    let primary: TranslatePopoverButton
    let stop: TranslatePopoverButton?
    private(set) var interval: PageWatchInterval

    var onClose: () -> Void = {}
    var onResize: (NSSize) -> Void = { _ in }

    /// What the popover says under its field, for scenarios.
    var errorText: String { error.stringValue }
    var notificationsNoteIsShown: Bool { !notificationsNote.isHidden }

    init(model: NotifyMeModel) {
        self.model = model
        interval = model.watch?.interval ?? .daily
        page = NSTextField(labelWithString: model.pageTitle.isEmpty ? model.host : model.pageTitle)
        frequency = TranslatePopoverButton(title: Self.frequencyTitle(interval), prominent: false)
        primary = TranslatePopoverButton(title: model.watch == nil ? L10n.tr("Notify Me") : L10n.tr("Done"), prominent: true)
        stop = model.watch == nil ? nil : TranslatePopoverButton(title: L10n.tr("Stop Watching"), prominent: false)
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: Self.width, height: 160)))
        wantsLayer = true
        fieldBox.wantsLayer = true
        fieldBox.layer?.cornerRadius = 4
        fieldBox.layer?.cornerCurve = .continuous

        title.font = .systemFont(ofSize: 14, weight: .semibold)
        page.font = .systemFont(ofSize: 12)
        page.lineBreakMode = .byTruncatingTail
        for label in [hint, error, notificationsNote] {
            label.font = .systemFont(ofSize: 12)
            label.maximumNumberOfLines = 0
        }
        error.isHidden = true
        notificationsNote.isHidden = !model.notificationsOff

        field.font = .systemFont(ofSize: 13)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.stringValue = model.watch?.lookFor ?? ""
        field.delegate = self
        field.setAccessibilityLabel(L10n.tr("What should Cra look for?"))
        field.setAccessibilityIdentifier("notifyMeLookFor")
        fieldBox.addSubview(field)

        for v in [title, page, fieldBox, hint, frequency, error, notificationsNote, primary] as [NSView] { addSubview(v) }
        if let stop { addSubview(stop) }

        frequency.setAccessibilityLabel(L10n.tr("Frequency"))
        frequency.setAccessibilityValue(interval.title)
        frequency.setAccessibilityIdentifier("notifyMeFrequency")
        frequency.action = { [weak self] in self?.showFrequencies() }
        primary.setAccessibilityIdentifier("notifyMeConfirm")
        primary.action = { [weak self] in self?.confirm() }
        stop?.setAccessibilityIdentifier("notifyMeStop")
        stop?.action = { [weak self] in self?.model.stopWatching() }
        title.setAccessibilityIdentifier("notifyMeTitle")
        page.setAccessibilityIdentifier("notifyMePage")
        hint.setAccessibilityIdentifier("notifyMeHint")
        error.setAccessibilityIdentifier("notifyMeError")
        error.setAccessibilityRole(.staticText)
        notificationsNote.setAccessibilityIdentifier("notifyMeNotificationsOff")
        reflow()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private static func frequencyTitle(_ interval: PageWatchInterval) -> String { L10n.tr("Check \(interval.title)") }

    // MARK: Looks

    /// The popover's own appearance (it follows macOS), as TranslatePopoverView's.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        let ink = TranslatePopoverButton.ink(for: self)
        let dark = ink == .white
        // Without this the two fills fade for a quarter of a second when the appearance flips.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = (dark ? NSColor(srgbRed: 0.23, green: 0.23, blue: 0.24, alpha: 0.86)
                                       : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.965, alpha: 0.86)).cgColor
        fieldBox.layer?.backgroundColor = ink.withAlphaComponent(0.06).cgColor
        CATransaction.commit()
        title.textColor = ink.withAlphaComponent(0.88)
        page.textColor = ink.withAlphaComponent(0.55)
        field.textColor = ink.withAlphaComponent(0.88)
        field.placeholderAttributedString = NSAttributedString(string: L10n.tr("What should Cra look for?"), attributes: [
            .font: field.font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: ink.withAlphaComponent(0.4)])
        hint.textColor = ink.withAlphaComponent(0.55)
        notificationsNote.textColor = ink.withAlphaComponent(0.55)
        error.textColor = .systemRed
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewDidChangeEffectiveAppearance()
        guard let window else { return }
        // The field takes the keys at once: the popover is for typing one sentence.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === window else { return }
            window.makeFirstResponder(self.field)
        }
    }

    // MARK: Layout

    private struct Rows {
        var title: CGFloat, page: CGFloat, field: CGFloat, hint: CGFloat, hintHeight: CGFloat, frequency: CGFloat
        var error: CGFloat, errorHeight: CGFloat, note: CGFloat, noteHeight: CGFloat, buttons: CGFloat, height: CGFloat
    }

    private func rows() -> Rows {
        let inset = Self.inset
        let textWidth = Self.width - 2 * inset
        func height(_ label: NSTextField) -> CGFloat {
            label.isHidden ? 0 : ceil(label.sizeThatFits(NSSize(width: textWidth, height: 10_000)).height)
        }
        var y = inset
        let titleY = y
        y += 18
        let pageY = y
        y += 16 + 8
        let fieldY = y
        y += 28 + 6
        let hintY = y
        let hintHeight = height(hint)
        y += hintHeight + 10
        let frequencyY = y
        y += 32
        var errorY: CGFloat = 0, noteY: CGFloat = 0
        let errorHeight = height(error), noteHeight = height(notificationsNote)
        if errorHeight > 0 { y += 8; errorY = y; y += errorHeight }
        if noteHeight > 0 { y += 8; noteY = y; y += noteHeight }
        y += 10
        let buttonsY = y
        y += 32 + inset
        return Rows(title: titleY, page: pageY, field: fieldY, hint: hintY, hintHeight: hintHeight, frequency: frequencyY,
                    error: errorY, errorHeight: errorHeight, note: noteY, noteHeight: noteHeight, buttons: buttonsY, height: y)
    }

    /// Sizes the popover to its lines: the error and the notifications note come and go.
    private func reflow() {
        let h = rows().height
        guard frame.height != h else { needsLayout = true; return }
        setFrameSize(NSSize(width: Self.width, height: h))
        onResize(frame.size)
    }

    override func layout() {
        super.layout()
        let inset = Self.inset
        let w = Self.width - 2 * inset
        let r = rows()
        title.frame = NSRect(x: inset, y: r.title, width: w, height: 18)
        page.frame = NSRect(x: inset, y: r.page, width: w, height: 16)
        fieldBox.frame = NSRect(x: inset, y: r.field, width: w, height: 28)
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: 8, y: (28 - fh) / 2, width: w - 16, height: fh)
        hint.frame = NSRect(x: inset, y: r.hint, width: w, height: r.hintHeight)
        frequency.frame = NSRect(x: inset, y: r.frequency, width: w, height: 32)
        error.frame = NSRect(x: inset, y: r.error, width: w, height: r.errorHeight)
        notificationsNote.frame = NSRect(x: inset, y: r.note, width: w, height: r.noteHeight)
        if let stop {
            let bw = (w - 7) / 2
            stop.frame = NSRect(x: inset, y: r.buttons, width: bw, height: 32)
            primary.frame = NSRect(x: inset + bw + 7, y: r.buttons, width: bw, height: 32)
        } else {
            primary.frame = NSRect(x: inset, y: r.buttons, width: w, height: 32)
        }
    }

    // MARK: Actions

    /// The frequency menu, under its button.
    func frequencyMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        for choice in PageWatchInterval.allCases {
            let item = BlockMenuItem(title: choice.title) { [weak self] in self?.choose(choice) }
            item.state = choice == interval ? .on : .off
            m.addItem(item)
        }
        return m
    }

    private func showFrequencies() {
        frequencyMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: frequency.bounds.height + 4), in: frequency)
    }

    func choose(_ choice: PageWatchInterval) {
        interval = choice
        frequency.setTitle(Self.frequencyTitle(choice))
        frequency.setAccessibilityValue(choice.title)
    }

    func confirm() {
        show(error: model.confirm(field.stringValue, interval)?.message)
    }

    /// For scenarios: what is typed in the field, as if typed.
    func type(_ text: String) {
        field.stringValue = String(text.prefix(PageWatch.maximumLookForLength))
        show(error: nil)
    }

    /// For scenarios: how far the title is under the popover window's top and the buttons are over its bottom.
    var debugLayout: String {
        guard let window else { return "no window" }
        let top = title.convert(title.bounds, to: nil).maxY, bottom = primary.convert(primary.bounds, to: nil).minY
        return "title \(Int(window.frame.height - top)) under the top, button \(Int(bottom)) over the bottom, height \(Int(bounds.height))"
    }

    func show(error message: String?) {
        error.stringValue = message ?? ""
        error.isHidden = message == nil
        reflow()
    }

    // MARK: Field

    func controlTextDidChange(_ obj: Notification) {
        if field.stringValue.count > PageWatch.maximumLookForLength {
            field.stringValue = String(field.stringValue.prefix(PageWatch.maximumLookForLength))
        }
        if !error.isHidden { show(error: nil) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): confirm(); return true
        case #selector(NSResponder.cancelOperation(_:)): onClose(); return true
        default: return false
        }
    }

    override func cancelOperation(_ sender: Any?) { onClose() }
}
