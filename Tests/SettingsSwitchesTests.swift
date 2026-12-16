import AppKit
import SwiftUI

/// Settings' switches are the macOS switch (an NSSwitch), small, in the system's accent colour, as Arc's Settings (#1772):
/// the switch row, the switch line and the tile row each hold one, its state the setting's. Cra drew its own capsule.
@main
struct SettingsSwitchesTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.finishLaunching()
        settingsSwitchesAreMacOSSwitches()
        settingsLabelsCountTheirLines()
    }

    /// Runs the main run loop until `done` holds, so SwiftUI's geometry and disappear callbacks get their turn.
    @MainActor static func spin(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !done() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    /// `settingsLabelLines` counts the lines a label takes, for `cra://debug?settingsLabels`: Tab size's "Corners" came out
    /// as "Corner" over "s" when its slider squeezed it. A name that keeps its own width beside a slider reads 1, the
    /// same name held narrower than the word reads 2, and a label that leaves the page is no longer counted.
    @MainActor static func settingsLabelsCountTheirLines() {
        var value = 0.5
        let view = VStack(alignment: .leading) {
            HStack(spacing: 6) {
                Text("Corners").font(.system(size: 11))
                    .fixedSize(horizontal: true, vertical: false)
                    .settingsLabelLines("Corners", fontSize: 11)
                Slider(value: Binding(get: { value }, set: { value = $0 }))
            }
            .frame(width: 90)
            Text("Corners").font(.system(size: 11))
                .settingsLabelLines("Squeezed", fontSize: 11)
                .frame(width: 30)
        }
        let host = NSHostingView(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        spin { SettingsLabelLines.lines.count == 2 }
        precondition(SettingsLabelLines.lines["Corners"] == 1, "Corners beside its slider: \(SettingsLabelLines.lines)")
        precondition(SettingsLabelLines.lines["Squeezed"] == 2, "Corners held narrower than the word: \(SettingsLabelLines.lines)")

        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        spin { SettingsLabelLines.lines.isEmpty }
        precondition(SettingsLabelLines.lines.isEmpty, "labels left on an empty page: \(SettingsLabelLines.lines)")
        window.orderOut(nil)
        print("Settings labels: one line beside a slider, two when squeezed, gone when the page closes, passed")
    }

    // promise: #1772 #1788
    @MainActor static func settingsSwitchesAreMacOSSwitches() {
        var a = true, b = false, c = true
        let view = VStack {
            SettingsSwitchRow("Row", detail: "A row", isOn: Binding(get: { a }, set: { a = $0 })) { EmptyView() }
            SettingsSwitchLine("Line", isOn: Binding(get: { b }, set: { b = $0 }))
            SettingsTileRow("Tile", symbol: "star", tile: .blue, isOn: Binding(get: { c }, set: { c = $0 }))
        }
        .environment(\.settingsHighlight, "Row")
        let host = NSHostingView(rootView: view.frame(width: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        let switches = views(host).compactMap { $0 as? NSSwitch }
        precondition(switches.count == 3, "macOS switches: \(switches.count)")
        precondition(switches.map(\.state) == [.on, .off, .on], "states: \(switches.map(\.state.rawValue))")
        precondition(switches.allSatisfy { $0.controlSize == .small }, "sizes: \(switches.map(\.controlSize.rawValue))")
        print("Settings switches: 3 macOS switches, small, holding their settings, passed")
    }
}
