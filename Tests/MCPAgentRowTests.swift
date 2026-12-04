import AppKit
import SwiftUI

@main
struct MCPAgentRowTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.finishLaunching()
        let application = AXUIElementCreateApplication(getpid())
        _ = AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var forgotten = 0
        var copied: [String] = []
        var revealed: [URL] = []
        let agentWithPath = MCPAgent(
            id: "cli|team:TEAM123",
            name: "cli",
            via: "Terminal",
            allowed: true,
            decided: now,
            path: "/Users/alex/.local/bin/cli",
            signingID: "com.example.cli"
        )
        let rowWithPath = AnsweredAgentRow(
            agent: agentWithPath,
            onForget: { forgotten += 1 },
            copyPath: { copied.append($0) },
            revealInFinder: { revealed.append($0) }
        )

        let host = NSHostingView(rootView: rowWithPath)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 556, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()

        func findButton(named name: String, in element: AnyObject) -> AnyObject? {
            if element.accessibilityRole?() == .button && element.accessibilityLabel?() == name { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let match = findButton(named: name, in: child as AnyObject) { return match }
            }
            return nil
        }

        let forgetButton = findButton(named: "Forget", in: host)
        precondition(forgetButton != nil)
        precondition(forgetButton?.accessibilityPerformPress?() == true)
        precondition(forgotten == 1)

        precondition(rowWithPath.copyLauncherPath() == true)
        precondition(copied == ["/Users/alex/.local/bin/cli"])
        precondition(rowWithPath.revealLauncherInFinder() == true)
        precondition(revealed == [URL(fileURLWithPath: "/Users/alex/.local/bin/cli")])

        let legacyAgent = MCPAgent(id: "legacy|team:TEAM999", name: "legacy", via: "", allowed: false, decided: now)
        let legacyRow = AnsweredAgentRow(
            agent: legacyAgent,
            onForget: {},
            copyPath: { copied.append($0) },
            revealInFinder: { revealed.append($0) }
        )
        precondition(legacyRow.subtitle == "Not allowed · Team TEAM999")
        precondition(legacyRow.copyLauncherPath() == false)
        precondition(legacyRow.revealLauncherInFinder() == false)
        precondition(copied.count == 1 && revealed.count == 1)

        print("MCP agent row: Forget press, Copy Path, Show in Finder and legacy fallback passed")
    }
}
