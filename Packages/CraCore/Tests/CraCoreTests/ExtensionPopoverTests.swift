import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Extensions ▸ Popups ▸ "Attach popups to their icon" (#1379): an opt-in popover with an arrow at the
/// extension's button, in place of Arc's detached titled window, which stays the default.
struct ExtensionPopoverTests {
    /// Off in a fresh Cra and in every settings.json saved before it; on, it is saved, read back and reported.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1379"))
    func theSettingIsOffByDefault() throws {
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!fresh.extensionPopupsAttachedToIcon)
        #expect(ExtensionPopupStyle(attachedToIcon: fresh.extensionPopupsAttachedToIcon) == .window)
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Model/input")
        for name in ["settings.json", "settings-legacy.json", "settings-empty.json", "settings-long-archive.json"] {
            let old = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: fixtures.appendingPathComponent(name)))
            #expect(!old.extensionPopupsAttachedToIcon, "\(name) loads with Arc's window")
        }
        var s = AppSettings()
        #expect(!s.extensionPopupsAttachedToIcon)
        s.extensionPopupsAttachedToIcon = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.extensionPopupsAttachedToIcon)
        #expect(ExtensionPopupStyle(attachedToIcon: back.extensionPopupsAttachedToIcon) == .popover)
        #expect(UsageStats.reportedSettings.contains("extensionPopupsAttachedToIcon"))
        #expect(UsageStats.changedSettings(s)["extensionPopupsAttachedToIcon"] == "true")
        #expect(UsageStats.changedSettings(AppSettings())["extensionPopupsAttachedToIcon"] == nil)
    }

    /// The arrow's tip is under the middle of the button (16 pt left of its right edge, where popups hang from),
    /// the body centred under it and the page filling the body below the arrow.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1379"))
    func theArrowPointsAtTheButton() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let l = ExtensionPopover.layout(page: CGSize(width: 360, height: 500), anchor: CGPoint(x: 800, y: 860), visible: screen)
        #expect(l.tip == CGPoint(x: 784, y: 860))
        #expect(l.frame == CGRect(x: 784 - 180, y: 860 - 510, width: 360, height: 510))
        #expect(l.arrowX == 180)
        #expect(l.frame.minX + l.arrowX == l.tip.x && l.frame.maxY == l.tip.y)
        #expect(l.body == CGRect(x: 0, y: 0, width: 360, height: 500))
    }

    /// By a screen's edge the body moves inward and keeps 4 pt from it, and the arrow stays on the button, clear of
    /// the rounded corners.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1379"))
    func atTheScreensEdgeTheArrowStaysOnTheButton() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let right = ExtensionPopover.layout(page: CGSize(width: 360, height: 400), anchor: CGPoint(x: 1500, y: 900), visible: screen)
        #expect(right.frame.maxX == 1508)
        #expect(right.frame.minX + right.arrowX == 1484, "the tip is still under the button")
        let corner = ExtensionPopover.layout(page: CGSize(width: 360, height: 400), anchor: CGPoint(x: 1530, y: 900), visible: screen)
        #expect(corner.arrowX == 360 - ExtensionPopover.cornerRadius - ExtensionPopover.arrowWidth / 2)
        let left = ExtensionPopover.layout(page: CGSize(width: 360, height: 400), anchor: CGPoint(x: 60, y: 900), visible: screen)
        #expect(left.frame.minX == 4)
        #expect(left.frame.minX + left.arrowX == 44)
        // A page too narrow for the arrow beside two corners has it in its middle.
        let tiny = ExtensionPopover.layout(page: CGSize(width: 30, height: 30), anchor: CGPoint(x: 800, y: 900), visible: screen)
        #expect(tiny.arrowX == 15)
        // A tall page by the screen's bottom stays on it.
        let tall = ExtensionPopover.layout(page: CGSize(width: 300, height: 600), anchor: CGPoint(x: 800, y: 500), visible: screen)
        #expect(tall.frame.minY == 4)
    }

    /// The outline is the body's rounded rect with the arrow on top: its tip at the window's top over `arrowX`, its
    /// base on the body's top edge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1379"))
    func theOutlineHasTheArrowOnTop() {
        let size = CGSize(width: 300, height: 410)
        let path = ExtensionPopover.outline(size: size, arrowX: 120)
        #expect(path.boundingBoxOfPath.minX == 0 && path.boundingBoxOfPath.maxX == 300 && path.boundingBoxOfPath.minY == 0)
        #expect(path.boundingBoxOfPath.maxY > 408 && path.boundingBoxOfPath.maxY <= 410)
        #expect(path.contains(CGPoint(x: 120, y: 405)), "inside the arrow")
        #expect(!path.contains(CGPoint(x: 140, y: 405)), "beside the arrow, above the body")
        #expect(path.contains(CGPoint(x: 150, y: 200)), "the body")
        #expect(!path.contains(CGPoint(x: 1, y: 1)), "a rounded corner")
    }
}
