import AppKit
import SwiftUI

/// Records a shortcut in Settings ▸ Shortcuts as Arc does (#2156, CraCore ShortcutRecording): the keys pressed while a
/// row's chip records are the action's new shortcut. Esc cancels and ⌫ removes the shortcut; a click, or another window
/// taking the keys, ends it too.
@MainActor @Observable
final class ShortcutRecorder {
    private(set) var recording: ShortcutRecording?
    /// Why the keys pressed last weren't taken, for a pinned tab's shortcut or a command that wants a tab's keys.
    var warning: String?
    @ObservationIgnored private var tabTitle: (UUID) -> String? = { _ in nil }
    @ObservationIgnored private weak var bindings: KeyBindingRegistry?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resign: NSObjectProtocol?
    /// The one that recorded last, for cra://debug?shortcutsPane=.
    private(set) static weak var current: ShortcutRecorder?

    /// `tabTitle` names a pinned tab or favorite, nil for one that's gone.
    func start(_ action: String, in bindings: KeyBindingRegistry, tabTitle: @escaping (UUID) -> String?) {
        stop()
        warning = nil
        self.tabTitle = tabTitle
        self.bindings = bindings
        recording = ShortcutRecording(action: action)
        Self.current = self
        let window = NSApp.windows.first { $0 is SettingsWindow }
        bindings.recordingWindow = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) { [weak self, weak window] e in
            guard let self, let recording = self.recording else { return e }
            // The keys of another window aren't for the chip.
            guard e.type != .leftMouseDown, e.window == nil || e.window === window else { self.stop(); return e }
            if e.type == .flagsChanged {
                self.recording?.hold(e.modifierFlags.rawValue)
                return e
            }
            self.press(e, for: recording.action, in: bindings)
            return nil
        }
        resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        if recording != nil { recording = nil }
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        bindings?.recordingWindow = nil
    }

    private func press(_ e: NSEvent, for action: String, in bindings: KeyBindingRegistry) {
        switch Shortcut.recordingStep(keyCode: e.keyCode, modifiers: e.modifierFlags.rawValue) {
        case .cancel: stop()                                               // esc
        case .clear: bindings.setShortcuts([], for: action); stop()        // ⌫ / ⌦
        case .record:                                                      // ⇧⎋ and the like too (#855)
            let recorded = Shortcut.from(event: e)
            let isTab = PinnedTabShortcut.tabID(for: action) != nil
            if isTab, let issue = PinnedTabShortcut.recordingIssue(key: recorded?.key, modifiers: e.modifierFlags.rawValue) {
                switch issue {
                case .missingModifier: warning = L10n.tr("Include Command or Control in your shortcut.")
                case .unsupportedKey: warning = L10n.tr("Cra couldn’t record this key. Try another key.")
                }
                return
            }
            guard let s = recorded else { return }
            warning = taken(s, for: action, isTab: isTab, in: bindings)
            if warning == nil { bindings.setShortcuts([s], for: action) }
            stop()
        }
    }

    /// Who has `s` already, where the two can't share it: a pinned tab's keys are its own.
    private func taken(_ s: Shortcut, for action: String, isTab: Bool, in bindings: KeyBindingRegistry) -> String? {
        if let conflict = bindings.tabConflict(s, for: action) {
            guard let id = PinnedTabShortcut.tabID(for: conflict.id) else {
                return L10n.tr("“\(L10n.lookup(conflict.name))” already uses this shortcut.")
            }
            return tabTitle(id).map { L10n.tr("“\($0)” already uses this shortcut.") }
                ?? L10n.tr("Remove this shortcut from Unavailable Tabs to use it here.")
        }
        guard isTab, let title = bindings.menuConflict(s, in: NSApp.mainMenu) else { return nil }
        return L10n.tr("“\(title)” already uses this shortcut.")
    }

    /// cra://debug?recordKeys=: a key (with characters) or the modifiers alone, sent to Settings' window as pressed.
    static func debugPress(_ characters: String?, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard let window = NSApp.windows.first(where: { $0 is SettingsWindow }),
              let e = NSEvent.keyEvent(with: characters == nil ? .flagsChanged : .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                       characters: characters ?? "", charactersIgnoringModifiers: characters ?? "", isARepeat: false,
                                       keyCode: keyCode) else { return }
        NSApp.postEvent(e, atStart: false)
    }
}

/// A row's key chip: click it and press the new keys. It takes a faint accent edge under the pointer, and is light with
/// the keys in the accent colour while it records (CraCore ShortcutChipStyle).
struct ShortcutChip: View {
    let keys: String
    let recording: Bool
    let style: ShortcutChipStyle
    let start: () -> Void
    @State private var hovering = false

    private static func color(_ t: ShortcutChipStyle.Tone) -> Color { Color(white: t.white, opacity: t.alpha) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ShortcutChipStyle.corner, style: .continuous)
        Button(action: start) {
            Text(keys)
                .font(.system(size: ShortcutChipStyle.keysSize, weight: .medium))
                .foregroundStyle(recording ? Color.settingsAccent : Self.color(style.keys))
                .frame(width: 64, height: 24)
                .background(shape.fill(Self.color(recording ? ShortcutChipStyle.recordingFill : style.fill)))
                .overlay(shape.strokeBorder(Self.color(style.edge), lineWidth: 1))
                .overlay(shape.strokeBorder(Color.settingsAccent.opacity(ShortcutChipStyle.accentEdge(hovering: hovering, recording: recording)), lineWidth: 1))
                .animation(.easeInOut(duration: ShortcutChipStyle.recordingFade), value: recording)
                .overlay { if recording, !ReduceMotion.isOn { ShortcutChipRing() } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(L10n.tr("Change Shortcut"))
        .accessibilityValue(keys)
        .accessibilityHint(L10n.tr("Click, then press the new shortcut. Esc cancels, ⌫ removes it."))
    }
}

/// The rings that leave the chip while it records, in the accent colour (CraCore ShortcutChipRipple). It is there only then,
/// so its clock stops with the recording.
struct ShortcutChipRing: View {
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSince(start)
            let ring = ShortcutChipRipple.ring(at: time)
            let out = (ring?.distance ?? 0) + ShortcutChipRipple.line / 2
            RoundedRectangle(cornerRadius: ShortcutChipStyle.corner + out, style: .continuous)
                .stroke(Color.settingsAccent.opacity(ring?.opacity ?? 0), lineWidth: ShortcutChipRipple.line)
                .padding(-out)
                .onChange(of: ShortcutChipRipple.count(at: time)) { _, rings in ShortcutsDetailProbe.rings = rings }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onDisappear { ShortcutsDetailProbe.rings = 0 }
    }
}

/// The big key's face (CraCore ShortcutsSmiley): still, or alive from `start` on.
struct ShortcutsSmileyFace: View {
    let start: Date?
    let color: Color
    @State private var done = false

    var body: some View {
        TimelineView(.animation(paused: start == nil || done)) { context in
            let time = start.map { context.date.timeIntervalSince($0) } ?? 0
            Canvas { canvas, size in
                let face = ShortcutsSmiley.lines(ShortcutsSmiley.pose(at: time), center: CGPoint(x: size.width / 2, y: size.height / 2))
                canvas.stroke(Path(face), with: .color(color), style: StrokeStyle(lineWidth: ShortcutsSmiley.stroke, lineCap: .round))
            }
        }
        // The clock stops with the face, so a Settings window left open costs nothing.
        .task(id: start) {
            guard let start else { return }
            done = false
            ShortcutsDetailProbe.facePlays += 1
            try? await Task.sleep(for: .seconds(max(0, ShortcutsSmiley.duration - Date().timeIntervalSince(start))))
            done = true
        }
    }
}
