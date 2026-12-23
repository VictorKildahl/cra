import AppKit

/// Translates selected text on the Mac through `OnDeviceTranslator` (`TranslationSession`, macOS 15+,
/// #2131) and shows the result in a small popover of Cra's own with a Copy button. Nothing leaves the
/// Mac. Keeps at most one popover active at a time and closes it on scroll, window close, tab switch,
/// tab close, or navigation.
@MainActor
final class SelectionTranslator: NSObject, NSPopoverDelegate {
    static let shared = SelectionTranslator()

    enum Status: Equatable {
        case loading
        case translated(String)
        /// No translation: the line shown instead.
        case note(String)
    }

    struct ActiveState: Equatable {
        let sourceText: String
        let anchor: SelectionTranslation.PopoverAnchor
        var status: Status
    }

    private(set) var activeState: ActiveState?
    private weak var sourceView: NSView?
    private var popover: NSPopover?
    private weak var contentView: SelectionTranslatePopoverView?
    private var scrollMonitor: Any?
    private var windowCloseObserver: NSObjectProtocol?
    private var cancelTranslation: (() -> Void)?
    private var generation: UInt64 = 0

    /// Test seams: override translation, popover presentation, or pasteboard writes without a window
    /// server, Apple's models, or touching the Mac's clipboard.
    var translateHandler: ((String, NSView, @escaping (String?) -> Void) -> Void)?
    var showPopoverHandler: ((NSPopover, SelectionTranslation.PopoverAnchor, NSView) -> Bool)?
    var copyHandler: ((String) -> Void)?

    /// Shows Cra's translation popover for `text` anchored to `pageRect` (top-left page points)
    /// inside `view`. Returns true when a presentation was started.
    @discardableResult
    func present(text: String, atPageRect pageRect: NSRect, in view: NSView) -> Bool {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard translateHandler != nil || SelectionTranslation.isSupported(macOS: os.majorVersion),
              let trimmed = SelectionTranslation.trimmedText(text) else { return false }

        let visible = view.visibleRect.isEmpty ? view.bounds : view.visibleRect.intersection(view.bounds)
        let selectionInView = SelectionTranslation.appKitRect(fromPageRect: pageRect, viewHeight: view.bounds.height)
        guard let anchor = SelectionTranslation.anchor(selection: selectionInView, in: visible) else { return false }

        dismiss()
        generation &+= 1
        let currentGeneration = generation

        let content = SelectionTranslatePopoverView(onCopy: { [weak self] in self?.copyTranslation() })
        let p = NSPopover()
        p.behavior = .transient
        p.animates = true
        p.delegate = self
        let controller = NSViewController()
        controller.view = content
        p.contentViewController = controller
        // Not the controller's preferredContentSize: with one, a later contentSize grows the popover but not its content,
        // which stays at the bottom with its end out of sight (#2514).
        p.contentSize = content.frame.size

        let shown: Bool
        if let showPopoverHandler {
            shown = showPopoverHandler(p, anchor, view)
        } else if view.window != nil {
            p.show(relativeTo: anchor.rect, of: view, preferredEdge: Self.rectEdge(anchor.side))
            shown = p.isShown
        } else {
            return false
        }
        guard shown else { return false }

        popover = p
        contentView = content
        sourceView = view
        activeState = ActiveState(sourceText: trimmed, anchor: anchor, status: .loading)
        installDismissMonitors(for: view)

        let finish: (SelectionTranslation.Answer) -> Void = { [weak self] answer in
            guard let self, self.generation == currentGeneration, var state = self.activeState else { return }
            if case .translated(let text) = answer, let translated = SelectionTranslation.trimmedText(text) {
                state.status = .translated(translated)
                self.activeState = state
                self.contentView?.showTranslated(translated)
            } else {
                let note = answer.note() ?? SelectionTranslation.Answer.failed.note() ?? ""
                state.status = .note(note)
                self.activeState = state
                self.contentView?.showNote(note)
            }
            if let size = self.contentView?.frame.size {
                self.popover?.contentSize = size
            }
        }

        if let translateHandler {
            translateHandler(trimmed, view) { finish($0.map { .translated($0) } ?? .failed) }
        } else {
            cancelTranslation = OnDeviceTranslator.translateSelection(trimmed, in: view, done: finish)
        }
        return true
    }

    /// Copies the translated text (when ready) to the pasteboard and closes the popover.
    @discardableResult
    func copyTranslation() -> Bool {
        guard case .translated(let translated) = activeState?.status else { return false }
        if let copyHandler {
            copyHandler(translated)
        } else {
            let pb: NSPasteboard = ProcessInfo.processInfo.environment["CRA_TEST_PASTEBOARD"]
                .flatMap { $0.isEmpty ? nil : NSPasteboard(name: .init($0)) } ?? .general
            pb.clearContents()
            pb.setString(translated, forType: .string)
        }
        dismiss()
        return true
    }

    /// Closes the active popover only when it belongs to `view`.
    func dismiss(ifOwnedBy view: NSView?) {
        guard let view, sourceView === view else { return }
        dismiss()
    }

    /// Closes any active selection translation popover and removes its monitors.
    func dismiss() {
        generation &+= 1
        cancelTranslation?()
        cancelTranslation = nil
        removeMonitors()
        let current = popover
        popover = nil
        contentView = nil
        sourceView = nil
        activeState = nil
        current?.delegate = nil
        if current?.isShown == true {
            current?.performClose(nil)
        }
    }

    /// Dismisses the active popover when a scroll event lands inside the source page view.
    func handleScrollEvent(_ event: NSEvent) {
        guard let view = sourceView, let window = view.window, event.window === window else { return }
        let location = view.convert(event.locationInWindow, from: nil)
        if view.bounds.contains(location) {
            dismiss()
        }
    }

    /// Scenario readout (`cra://debug?selectionTranslate=state`).
    var debugReadout: String {
        guard let state = activeState else { return "closed" }
        let r = state.anchor.rect
        let statusText: String
        switch state.status {
        case .loading: statusText = "loading"
        case .translated(let text): statusText = "translated:\(text)"
        case .note(let text): statusText = "note:\(text)"
        }
        return "open side=\(state.anchor.side.rawValue) x=\(Int(r.midX.rounded())) y=\(Int(r.midY.rounded())) \(statusText)"
    }

    /// Where the popover's text and its Copy button are in the popover's window (`cra://debug?selectionTranslate=layout`).
    var debugLayout: String { contentView?.debugLayout ?? "closed" }

    /// Turns the wheel over the translated text, on the view that is really under it there.
    func debugScrollText(by dy: Int32) { contentView?.debugScroll(by: dy) }

    func popoverDidClose(_ notification: Notification) {
        cancelTranslation?()
        cancelTranslation = nil
        removeMonitors()
        popover = nil
        contentView = nil
        sourceView = nil
        activeState = nil
    }

    private func installDismissMonitors(for view: NSView) {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScrollEvent(event) }
            return event
        }
        guard let window = view.window else { return }
        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func removeMonitors() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    static func rectEdge(_ side: SelectionTranslation.PopoverSide) -> NSRectEdge {
        switch side {
        case .below: return .minY
        case .above: return .maxY
        case .right: return .maxX
        case .left: return .minX
        }
    }
}

/// Small AppKit popover body for on-device selection translation: selectable translated text and a
/// Copy button, sized to fit up to a compact maximum height.
final class SelectionTranslatePopoverView: NSView {
    private static let width: CGFloat = 300
    private static let inset: CGFloat = 12
    private static let buttonHeight: CGFloat = 28
    private static let spacing: CGFloat = 10
    private static let maxTextHeight: CGFloat = 200

    private let onCopy: () -> Void
    private let scrollView = NSScrollView()
    private let textLabel = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton()

    init(onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 84))

        textLabel.font = .systemFont(ofSize: 13)
        textLabel.textColor = .secondaryLabelColor
        textLabel.isSelectable = true
        textLabel.stringValue = L10n.tr("Translating…")

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = textLabel

        copyButton.title = L10n.tr("Copy")
        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .regular
        copyButton.target = self
        copyButton.action = #selector(copyPressed)
        copyButton.isEnabled = false

        addSubview(scrollView)
        addSubview(copyButton)
        relayout()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func showTranslated(_ text: String) {
        textLabel.textColor = .labelColor
        textLabel.stringValue = text
        copyButton.isEnabled = true
        relayout()
        scrollView.flashScrollers()
    }

    func showNote(_ note: String) {
        textLabel.textColor = .secondaryLabelColor
        textLabel.stringValue = note
        copyButton.isEnabled = false
        relayout()
    }

    var debugLayout: String {
        guard let window else { return "no window" }
        let text = scrollView.convert(scrollView.bounds, to: nil), copy = copyButton.convert(copyButton.bounds, to: nil)
        let shown = scrollView.contentView.bounds
        return "text \(Int(window.frame.height - text.maxY)) under the top, Copy \(Int(copy.minY)) over the bottom, "
            + "showing \(Int(shown.minY))-\(Int(shown.maxY)) of \(Int(textLabel.frame.height)), "
            + "\(Int(shown.width)) of \(Int(textLabel.frame.width)) wide"
    }

    func debugScroll(by dy: Int32) {
        guard let window, let root = window.contentView?.superview ?? window.contentView,
              let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return }
        let middle = scrollView.convert(NSPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY), to: nil)
        root.hitTest(root.superview?.convert(middle, from: nil) ?? middle)?.scrollWheel(with: event)
    }

    @objc private func copyPressed() {
        onCopy()
    }

    private func relayout() {
        let contentWidth = Self.width - 2 * Self.inset
        func height(at width: CGFloat) -> CGFloat {
            max(20, ceil(textLabel.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height))
        }
        var textWidth = contentWidth, textHeight = height(at: contentWidth)
        // A scroll bar that is always there (a mouse, or the Mac's setting) takes its width from the text's.
        if textHeight > Self.maxTextHeight, scrollView.scrollerStyle == .legacy {
            textWidth -= NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            textHeight = height(at: textWidth)
        }
        let visibleTextHeight = min(textHeight, Self.maxTextHeight)
        textLabel.frame = NSRect(x: 0, y: 0, width: textWidth, height: textHeight)
        scrollView.frame = NSRect(x: Self.inset, y: Self.inset, width: contentWidth, height: visibleTextHeight)

        copyButton.sizeToFit()
        let buttonWidth = max(72, ceil(copyButton.frame.width))
        let buttonY = Self.inset + visibleTextHeight + Self.spacing
        copyButton.frame = NSRect(x: Self.width - Self.inset - buttonWidth, y: buttonY,
                                  width: buttonWidth, height: Self.buttonHeight)
        frame.size = NSSize(width: Self.width, height: buttonY + Self.buttonHeight + Self.inset)
    }
}
