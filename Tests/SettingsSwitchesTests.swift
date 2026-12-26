import AppKit
import SwiftUI

/// Every setting in one observed value, as SidebarStore holds them, and a page of three of them.
@MainActor @Observable final class OneValueStore { var settings = OneValueSettings() }
struct OneValueSettings { var on = false, size = 40.0, choice = 1, elsewhere = 0 }
struct OneValuePage: View {
    @Bindable var store: OneValueStore
    var body: some View {
        let _ = store.settings.elsewhere
        VStack(spacing: 0) {
            SettingsFeatureRow("Switch", detail: "A.", picture: { Color.blue },
                               trailing: { SettingsSwitch("Switch", isOn: $store.settings.on) })
            SettingsFeatureRow("Slider", detail: "B.", picture: { Color.blue },
                               trailing: { SettingsPointsSlider("Size", value: $store.settings.size, range: 28...44, clamp: { $0 }) })
            SettingsFeatureRow("Menu", detail: "C.", picture: { Color.blue },
                               trailing: { SettingsMenu("Menu", selection: $store.settings.choice, values: [1, 2, 3]) { $0 == 3 ? "Another choice" : "Choice \($0)" } })
        }
    }
}

/// Settings' switches are the macOS switch (an NSSwitch), small, in the system's accent colour, as Arc's Settings (#1772):
/// the switch row, the switch line and the tile row each hold one, its state the setting's. Cra drew its own capsule.
@main
struct SettingsSwitchesTests {
    @MainActor static func main() {
        // A scripted Cra measures its rows (SettingsRowSizes.measuring); read once, so set before any row draws.
        setenv("CRA_COMMAND_FILE", "/dev/null", 1)
        _ = NSApplication.shared
        NSApp.finishLaunching()
        settingsPageListFitsLocalizedNames()
        settingsSwitchesAreMacOSSwitches()
        settingsLabelsCountTheirLines()
        settingsRowsThatDontFitAreNamed()
        settingsPageOpensWithTheRowsInSight()
        settingsChangeBuildsOnlyItsRow()
    }

    @MainActor static func settingsPageListFitsLocalizedNames() {
        let french = ["Icône de l’application", "Barre de commandes"]
        let width = SettingsMetrics.listWidth(for: french)
        for title in french {
            // The row at its full size, and the list's own 10 pt on each side.
            let row = NSHostingView(rootView: SettingsPageLabel(title: title, selected: false).fixedSize())
            precondition(row.fittingSize.width + 20 <= width, "French settings titles fit at their normal size")
        }
        precondition(SettingsMetrics.listWidth(for: ["App icon", "Command bar"]) == 179)
        precondition(SettingsMetrics.listWidth(for: [String(repeating: "W", count: 60)]) == 204)
    }

    /// A window with `view` in it, laid out and drawn once.
    @MainActor static func shown(_ view: some View, height: CGFloat = 562) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 684, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return (window, host)
    }

    /// Twenty rows with pictures, as Settings ▸ Design ▸ Sidebar has. `extra` is a row a switch above it brings.
    @MainActor static func page(extra: Bool = false, highlight: String? = nil) -> some View {
        SettingsScrollView {
            VStack(spacing: 0) {
                ForEach(0..<20, id: \.self) { n in
                    SettingsFeatureRow("Row \(n)", detail: "What it does.", picture: { Color.blue }, trailing: { EmptyView() })
                }
                if extra { SettingsFeatureRow("Extra", detail: "Came later.", picture: { Color.blue }, trailing: { EmptyView() }) }
            }
        }
        .environment(\.settingsHighlight, highlight)
    }

    /// A Settings page opens with the rows in sight and draws the rest over the next frames (Victor, 24 Dec 2026: "in
    /// general setting feels slow and laggy"): all of them were built before any showed.
    @MainActor static func settingsPageOpensWithTheRowsInSight() {
        let (window, host) = shown(page())
        let first = SettingsRowMount.latest?.readout ?? "no page"
        precondition(first == "7 of 20 rows at first, not all drawn", "as it opens: \(first)")
        precondition(SettingsRowBuilds.counts["Row 0"] != nil && SettingsRowBuilds.counts["Row 19"] == nil, "the first row, not the last")
        spin { SettingsShownRows.contains("Row 19") }
        precondition((0..<20).allSatisfy { SettingsShownRows.contains("Row \($0)") }, "every row comes: \(SettingsShownRows.counts)")
        spin { SettingsRowMount.latest?.readout.hasSuffix(", all drawn") == true }

        // A row that comes later shows at once.
        host.rootView = AnyView(page(extra: true))
        spin { SettingsShownRows.contains("Extra") }
        precondition(SettingsShownRows.contains("Extra"), "a row a switch brings shows")
        window.orderOut(nil)

        // A search that opens the page on one of its last rows finds it there.
        SettingsRowBuilds.reset()
        let (searched, _) = shown(page(highlight: "Row 19"))
        spin { SettingsRowBuilds.counts["Row 19"] != nil }
        precondition(SettingsRowMount.latest?.readout == "7 of 20 rows at first, all drawn", "a search draws all: \(SettingsRowMount.latest?.readout ?? "-")")
        searched.orderOut(nil)

        // A taller window opens with more rows.
        SettingsRowMount.windowHeight = 1288
        let (tall, _) = shown(page(), height: 1200)
        precondition(SettingsRowMount.latest?.readout.hasPrefix("15 of 20 ") == true, "a tall window: \(SettingsRowMount.latest?.readout ?? "-")")
        spin { SettingsRowMount.latest?.readout.hasSuffix(", all drawn") == true }
        tall.contentView = nil
        tall.orderOut(nil)
        SettingsRowMount.windowHeight = SettingsMetrics.windowSize.height
        print("Settings page: opens with the rows in sight, the rest follow, a search draws all at once, passed")
    }

    /// Every setting is in one observed value, so each change builds the open page again: only the row whose own value
    /// changed may be built with it, and the control left in the others is the one that was there.
    @MainActor static func settingsChangeBuildsOnlyItsRow() {
        let store = OneValueStore()
        let (window, host) = shown(OneValuePage(store: store))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        @MainActor func built(_ change: () -> Void) -> [String] {
            SettingsRowBuilds.reset()
            change()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            return SettingsRowBuilds.counts.keys.sorted()
        }
        func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }

        // SwiftUI learns how to compare a kind of view the first time it has to, and builds it that once.
        _ = built { store.settings.elsewhere += 1 }
        let elsewhere = built { store.settings.elsewhere += 1 }
        precondition(elsewhere.isEmpty, "a setting of another page builds \(elsewhere)")
        precondition(built { store.settings.on = true } == ["Switch"], "the switch's own change")
        precondition(built { store.settings.size = 34 } == ["Slider"], "the slider's own change")
        precondition(built { store.settings.choice = 3 } == ["Menu"], "the menu's own change")

        // They show the setting's value: each row looks as on a page opened with that value, and not as with the old one.
        // Pictures, because macOS 27's SwiftUI draws menus and sliders itself: no NSPopUpButton or NSSlider holds the
        // value there, as one does on macOS 26.
        @MainActor func picture(size: Double, choice: Int) -> NSBitmapImageRep {
            let store = OneValueStore()
            store.settings = OneValueSettings(on: true, size: size, choice: choice)
            let (window, host) = shown(OneValuePage(store: store))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            defer { window.orderOut(nil) }
            return drawn(host)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let now = drawn(host), same = picture(size: 34, choice: 3), old = picture(size: 40, choice: 1)
        for (row, name) in [(1, "slider"), (2, "menu")] {
            let off = pixelsThatDiffer(now, same, row: row, of: 3), moved = pixelsThatDiffer(now, old, row: row, of: 3)
            precondition(moved > 50, "the \(name)'s row looks as before its change: \(moved) pixels differ")
            precondition(off < moved / 10, "the \(name) shows its setting: \(off) pixels differ from a page opened with it, \(moved) from the old value")
        }

        // A click on the switch sets its setting.
        let all = views(host)
        let toggle = all.compactMap { $0 as? NSSwitch }.first
        precondition(toggle?.state == .on, "the switch is on")
        toggle?.performClick(nil)
        spin { !store.settings.on }
        precondition(!store.settings.on, "a click turns the setting off")
        window.orderOut(nil)
        print("Settings change: builds only the row it shows in, passed")
    }

    @MainActor static func drawn(_ host: NSView) -> NSBitmapImageRep {
        let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: picture)
        return picture
    }

    /// How many pixels of one of a page's `rows` equal rows, the first at the top, differ by more than a shade.
    static func pixelsThatDiffer(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, row: Int, of rows: Int) -> Int {
        precondition(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh, "the pages are one size")
        let height = a.pixelsHigh / rows
        var count = 0
        for y in row * height..<(row + 1) * height {
            for x in 0..<a.pixelsWide {
                guard let p = a.colorAt(x: x, y: y), let q = b.colorAt(x: x, y: y) else { continue }
                if max(abs(p.redComponent - q.redComponent), abs(p.greenComponent - q.greenComponent),
                       abs(p.blueComponent - q.blueComponent), abs(p.alphaComponent - q.alphaComponent)) > 0.1 { count += 1 }
            }
        }
        return count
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
