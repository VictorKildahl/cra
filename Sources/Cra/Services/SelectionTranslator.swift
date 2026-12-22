import AppKit
import SwiftUI
import Translation

/// Presents macOS's native on-device translation popover (`.translationPresentation`, macOS 14.4+)
/// anchored to selected text in a page view. Keeps at most one popover active at a time and tears it
/// down when the popover closes, the user scrolls the page, or the host window closes. Nothing leaves
/// the Mac.
@MainActor
final class SelectionTranslator {
    static let shared = SelectionTranslator()

    struct ActiveState: Equatable {
        let text: String
        let anchor: SelectionTranslation.PopoverAnchor
    }

    private(set) var activeState: ActiveState?
    private weak var sourceView: NSView?
    private var hostView: NSView?
    private var dismissHost: (() -> Void)?
    private var scrollMonitor: Any?
    private var windowCloseObserver: NSObjectProtocol?

    /// Overrides host creation in tests without a window server or Apple translation models.
    var makeHost: ((String, SelectionTranslation.PopoverAnchor, NSView, @escaping () -> Void) -> (NSView, () -> Void)?)?

    /// Shows the native translation popover for `text` anchored to `pageRect` (top-left page points)
    /// inside `view`. Returns true when a presentation was started.
    @discardableResult
    func present(text: String, atPageRect pageRect: NSRect, in view: NSView) -> Bool {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard makeHost != nil || SelectionTranslation.isSupported(macOSMajor: os.majorVersion, macOSMinor: os.minorVersion),
              let trimmed = SelectionTranslation.trimmedText(text) else { return false }

        let visible = view.visibleRect.isEmpty ? view.bounds : view.visibleRect.intersection(view.bounds)
        let selectionInView = SelectionTranslation.appKitRect(fromPageRect: pageRect, viewHeight: view.bounds.height)
        guard let anchor = SelectionTranslation.anchor(selection: selectionInView, in: visible) else { return false }

        dismiss()

        let dismissAction: () -> Void = { [weak self] in
            self?.dismiss()
        }
        let created: (NSView, () -> Void)?
        if let makeHost {
            created = makeHost(trimmed, anchor, view, dismissAction)
        } else {
            created = Self.makeNativeHost(text: trimmed, anchor: anchor, in: view, onDismiss: dismissAction)
        }
        guard let (host, teardown) = created else { return false }

        host.frame = anchor.rect
        view.addSubview(host)
        sourceView = view
        hostView = host
        dismissHost = teardown
        activeState = ActiveState(text: trimmed, anchor: anchor)
        installDismissMonitors(for: view)
        return true
    }

    /// Closes any active selection translation popover and removes its host view and monitors.
    func dismiss() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
        let teardown = dismissHost
        dismissHost = nil
        teardown?()
        hostView?.removeFromSuperview()
        hostView = nil
        sourceView = nil
        activeState = nil
    }

    /// Dismisses the active popover when a scroll event lands inside the source page view.
    func handleScrollEvent(_ event: NSEvent) {
        guard let view = sourceView, let window = view.window, event.window === window else { return }
        let location = view.convert(event.locationInWindow, from: nil)
        if view.bounds.contains(location) {
            dismiss()
        }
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

    private static func makeNativeHost(text: String, anchor: SelectionTranslation.PopoverAnchor, in view: NSView,
                                       onDismiss: @escaping () -> Void) -> (NSView, () -> Void)? {
        guard #available(macOS 14.4, *) else { return nil }
        let model = SelectionTranslationModel()
        let rootView = SelectionTranslationPopoverView(
            model: model,
            text: text,
            arrowEdge: swiftUIEdge(anchor.edge),
            onDismiss: onDismiss
        )
        let hosting = NSHostingView(rootView: rootView)
        return (hosting, { model.isPresented = false })
    }

    private static func swiftUIEdge(_ edge: SelectionTranslation.AnchorEdge) -> Edge {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }
}

private final class SelectionTranslationModel: ObservableObject {
    @Published var isPresented = false
}

@available(macOS 14.4, *)
private struct SelectionTranslationPopoverView: View {
    @ObservedObject var model: SelectionTranslationModel
    let text: String
    let arrowEdge: Edge
    let onDismiss: () -> Void
    @State private var didAppear = false

    var body: some View {
        Color.clear
            .frame(width: SelectionTranslation.pointAnchorSize, height: SelectionTranslation.pointAnchorSize)
            .translationPresentation(isPresented: $model.isPresented, text: text,
                                     attachmentAnchor: .rect(.bounds), arrowEdge: arrowEdge)
            .onAppear {
                guard !didAppear else { return }
                didAppear = true
                model.isPresented = true
            }
            .onChange(of: model.isPresented) { _, presented in
                if didAppear, !presented {
                    onDismiss()
                }
            }
    }
}
