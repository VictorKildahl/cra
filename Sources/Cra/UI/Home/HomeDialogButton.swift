import AppKit
import CraCore
import SwiftUI

/// Cra's own button (DialogButton, Arc's sheet buttons) in the home page's AppKit search bar: the "Open a tab or file"
/// chip and Go (Victor, 17 Dec 2026: "use our existing button component"), in the bar's own white and dark as the page's
/// buttons had them: the chip outlined with its arrow, Go filled in Dia's grey (#1840) with a plain ↩.
final class HomeDialogButton: NSView {
    enum Role { case chip, go }

    /// Lower than a sheet's 37 pt, as the bar's buttons were (Victor, 17 Dec 2026).
    static let height: CGFloat = 32

    var title = "" { didSet { if title != oldValue { update() } } }
    var enabled = true { didSet { if enabled != oldValue { update() } } }
    var light = true { didSet { if light != oldValue { update() } } }
    /// On a narrow bar the chip shows its arrow alone, its title as the tooltip (RiseLayout.buttonRow).
    var compact = false {
        didSet {
            guard compact != oldValue else { return }
            toolTip = compact ? title : nil
            update()
        }
    }
    var onPress: (() -> Void)?

    private let role: Role
    private let host = HomeDialogButtonHost(rootView: AnyView(EmptyView()))

    init(_ role: Role) {
        self.role = role
        super.init(frame: .zero)
        addSubview(host)
        update()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// The button's width at its title (or, compact, its arrow).
    var fittingWidth: CGFloat { ceil(host.fittingSize.width) }

    /// The compact chip's width: the arrow alone.
    static let compactWidth: CGFloat = {
        let b = HomeDialogButton(.chip)
        b.compact = true
        return b.fittingWidth
    }()

    /// The bar's colours: ink on the bar's white or #191919, as RiseCapsule drew them.
    static func colors(_ role: Role, light: Bool, enabled: Bool) -> DialogButton.Colors {
        let ink: Color = light ? .black : .white
        switch role {
        case .chip:
            return .init(fill: .clear, edge: ink.opacity(light ? 0.12 : 0.15), label: ink.opacity(0.6), key: .clear, badge: .clear,
                         hover: ink.opacity(0.07))
        case .go where enabled:
            // Dia's grey on both appearances: #4C4C4C on light, #D5D5D5 on dark (#1840).
            let on: Color = light ? .white : .black
            return .init(fill: light ? Color(hex: "#4C4C4C") : Color(hex: "#D5D5D5"), edge: .clear, label: on, key: on.opacity(0.6),
                         badge: .clear, hover: (light ? Color.white : Color.black).opacity(0.1))
        case .go:
            let quiet = light ? Color.black.opacity(0.48) : Color.white.opacity(0.35)
            return .init(fill: ink.opacity(light ? 0.06 : 0.08), edge: .clear, label: quiet, key: quiet, badge: .clear, hover: .clear)
        }
    }

    override func layout() {
        super.layout()
        // Room for the lip under the button; the button keeps its own size at the top left.
        host.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height + 2)
    }

    private func update() {
        let button = DialogButton(title: compact ? "" : title, key: role == .go ? "↩" : "", enabled: enabled,
                                  style: role == .go ? .accent : .secondary, colors: Self.colors(role, light: light, enabled: enabled),
                                  symbol: role == .chip ? "arrow.up.right" : nil, height: Self.height) { [weak self] in
            self?.onPress?()
        }
        host.rootView = AnyView(button
            .environment(\.dialogPalette, light ? .light : .dark)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        setAccessibilityLabel(title)
        superview?.needsLayout = true
    }
}

/// Clicks on the bar's buttons leave the search field its caret, as the AppKit buttons there did.
private final class HomeDialogButtonHost: NSHostingView<AnyView> {
    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
}
