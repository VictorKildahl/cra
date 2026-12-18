import AppKit
import SwiftUI

/// Settings' switches are the macOS switch (an NSSwitch), small, in the system's accent colour, as Arc's Settings (#1772):
/// the switch row, the switch line and the tile row each hold one, its state the setting's. Cra drew its own capsule.
@main
struct SettingsSwitchesTests {
    @MainActor static func main() {
        // A scripted Cra measures its rows (SettingsRowSizes.measuring); read once, so set before any row draws.
        setenv("CRA_COMMAND_FILE", "/dev/null", 1)
        _ = NSApplication.shared
        NSApp.finishLaunching()
        settingsSwitchesAreMacOSSwitches()
        settingsLabelsCountTheirLines()
        settingsRowsThatDontFitAreNamed()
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

    /// Settings rows say what they do in a line or two and leave no room round their picture (X DM to Victor,
    /// 18 Dec 2026: Tab size was "lots of dead space, and lots of text"). Drawn at a card's width, a short row fits; Tab
    /// size's old description and its three sliders don't; a plain row of three lines doesn't. Closing the page forgets them.
    @MainActor static func settingsRowsThatDontFitAreNamed() {
        precondition(SettingsRowSizes.measuring, "a scripted Cra measures its rows")
        var on = false, value = 40.0
        let slider = { (name: String) in
            SettingsPointsSlider(name, value: Binding(get: { value }, set: { value = $0 }), range: 28...44, clamp: { $0 })
        }
        let view = VStack(spacing: 0) {
            SettingsSwitchRow("Short", detail: "The sidebar and window turn to glass.",
                              isOn: Binding(get: { on }, set: { on = $0 })) { Color.blue }
            SettingsFeatureRow("Tab size",
                               detail: "Height: how tall tabs and folders are in the sidebar, from 28 to 44 pt (Arc’s is 40). Text size: how large their names are, from 11 to 16 pt (Arc’s is 14). Lower fits more before the sidebar scrolls. Corners: how round tabs, favorites, folders, the address field and the page are, from square to round; at 100% every corner is Arc’s. The window’s own corners and menus stay as macOS draws them.",
                               picture: { Color.green },
                               trailing: { VStack(spacing: 6) { slider("Height"); slider("Text"); slider("Corners") } })
            SettingsToggleRow("Plain", detail: String(repeating: "A plain row says far more than it needs to. ", count: 6),
                              isOn: Binding(get: { on }, set: { on = $0 }))
        }
        let host = NSHostingView(rootView: AnyView(view.frame(width: 556)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 556, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        // The switch case's "Row" stays on its own window; only this case's rows count.
        let mine: Set<String> = ["Short", "Tab size", "Plain"]
        func rows() -> [SettingsRowSize] { SettingsRowSizes.rows.values.filter { mine.contains($0.title) } }
        func problems() -> [String] { SettingsRowFit.problems(in: rows()) }
        spin { rows().count == 3 && rows().allSatisfy { $0.text > 0 } }
        let found = problems()
        precondition(!found.contains { $0.hasPrefix("Short:") }, "a short row fits: \(found)")
        precondition(found.contains { $0.hasPrefix("Tab size:") && $0.contains("lines of text") }, "Tab size’s old text: \(found)")
        precondition(found.contains { $0.hasPrefix("Tab size: text") }, "Tab size taller than its picture: \(found)")
        precondition(found.contains { $0.hasPrefix("Tab size: control") }, "Tab size’s sliders taller than its picture: \(found)")
        precondition(found.contains { $0.hasPrefix("Plain:") && $0.hasSuffix("at most 1") }, "a long plain row: \(found)")

        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        spin { rows().isEmpty }
        precondition(rows().isEmpty, "rows left on an empty page: \(rows().map(\.title))")
        window.orderOut(nil)
        print("Settings rows: a short row fits, Tab size's old text and sliders and a long plain row are named, passed")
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
