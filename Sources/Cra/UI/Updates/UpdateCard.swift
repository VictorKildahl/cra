import SwiftUI

/// Arc's update pill and the card on the next launch (the two recordings in #2002).
/// Only the top of the pill moves. The bottom 24 pt become the action on hover.
@MainActor
struct UpdateCard: View {
    enum Content: Equatable {
        case offer(UpdateNotice)
        case summary([UpdatedCardRow])
    }

    /// Also read by the AppKit host when deciding whether the list gets a click.
    @Observable final class Expansion { var isOpen = false }

    let content: Content
    var dark: Bool
    var accent: NSColor
    let expansion = Expansion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ink: Color { dark ? .white : .black }
    private var compact: Bool {
        if case .offer = content { return !expansion.isOpen }
        return false
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: compact ? .circular : .continuous)
        VStack(spacing: 0) {
            switch content {
            case .offer(let notice): offer(notice)
            case .summary(let rows): summary(rows)
            }
        }
        .font(.system(size: 12, weight: .regular))
        .foregroundStyle(ink)
        .environment(\.colorScheme, dark ? .dark : .light)
        .lineLimit(1)
        .buttonStyle(.plain)
        .background(compact ? ink.opacity(dark ? 0.10 : 0.04) : (dark ? Color.black : .white).opacity(0.94), in: shape)
        .overlay(shape.strokeBorder(ink.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
        .onHover { inside in
            if case .offer = content { expansion.isOpen = inside }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: compact)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    @ViewBuilder private func offer(_ notice: UpdateNotice) -> some View {
        Button { expansion.isOpen.toggle() } label: {
            Text("New Cra Version Available")
                .frame(maxWidth: .infinity, minHeight: UpdateNotice.pillHeight)
                .contentShape(Rectangle())
        }
        .accessibilityValue(expansion.isOpen ? "Expanded" : "Collapsed")
        .accessibilityAction(named: "Dismiss") { SoftwareUpdater.shared.dismissBanner() }
        .contextMenu { Button("Dismiss") { SoftwareUpdater.shared.dismissBanner() } }
        if expansion.isOpen {
            @Bindable var updater = SoftwareUpdater.shared
            Toggle(isOn: $updater.automaticallyUpdates) {
                HStack(spacing: 5) {
                    Image(systemName: updater.automaticallyUpdates ? "checkmark.square" : "square")
                        .accessibilityHidden(true)
                    Text("Automatic Updates")
                }
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle())
            }
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .disabled(!updater.isAvailable)
            .overlay(alignment: .top) { Divider() }
            Button {
                if updater.notice == notice { updater.act(on: notice) }
            } label: {
                Text(notice.sidebarAction)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: UpdateNotice.pillHeight)
                    .background { UpdateHighlight(accent: accent) }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.25)))
            }
            .buttonStyle(UpdateActionStyle())
            .padding([.horizontal, .bottom], 8)
        }
    }

    @ViewBuilder private func summary(_ rows: [UpdatedCardRow]) -> some View {
        Text("Update Complete!")
            .frame(maxWidth: .infinity, minHeight: UpdateNotice.pillHeight)
            .overlay(alignment: .trailing) {
                Button { SoftwareUpdater.shared.dismissBanner() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
                .buttonStyle(UpdateRowStyle(close: true))
                .padding(.trailing, 3)
            }
        VStack(spacing: 0) {
            ForEach(rows, id: \.rawValue) { row in
                Button {
                    switch row {
                    case .whatsNew: SoftwareUpdater.shared.openReleaseNotes()
                    case .star: SoftwareUpdater.shared.openRepository()
                    case .sponsor: SoftwareUpdater.shared.openSponsors()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: row.symbol).frame(width: 16)
                        Text(row.title)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: UpdateNotice.pillHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(UpdateRowStyle())
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct UpdateRowStyle: ButtonStyle {
    var close = false
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(close && hovered ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 4))
            .opacity(configuration.isPressed ? 0.48 : hovered ? 1 : close ? 0.44 : 0.72)
            .onHover { hovered = $0 }
    }
}

private struct UpdateActionStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// A moving band of the Space colour on the restart button, only while the pill is open.
private struct UpdateHighlight: View {
    let accent: NSColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30.0, paused: reduceMotion || active == .inactive)) { tick in
            let phase = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate * .pi / 4
            let edge = Color(nsColor: accent)
            let highlight = Color(hue: (accent.hueComponent + 0.10).truncatingRemainder(dividingBy: 1),
                                  saturation: accent.saturationComponent, brightness: accent.brightnessComponent)
            LinearGradient(colors: [edge.opacity(0.70), edge, highlight, edge, edge.opacity(0.70)],
                           startPoint: UnitPoint(x: 0.5 - 0.45 * cos(phase), y: 0.5 - 2 * sin(phase)),
                           endPoint: UnitPoint(x: 0.5 + 0.45 * cos(phase), y: 0.5 + 2 * sin(phase)))
                .background(.black)
        }
    }
}
