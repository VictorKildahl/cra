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
