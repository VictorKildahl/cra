import AppKit

// What AgentFace.swift calls elsewhere in the app, for scripts/test-agent-cursor.sh.

enum CraLog {
    static func note(_ message: String) {}
}

@MainActor
final class MCPServer {
    static let shared = MCPServer()
    var linger = MCPAgentPresence.Linger.standard
}

@MainActor
final class MainWindowController: NSWindowController {
    func raiseOverlayPanels() {}
}

@MainActor
protocol MCPPointerWatcher: AnyObject {
    var isWatched: Bool { get }
    func moved(to point: CGPoint, duration: Double)
    func pressed()
    func scrolls(at point: CGPoint, toward direction: CGVector)
}

final class ArcTooltipAnchorView: NSView {
    static func attach(to control: NSView, help: String) -> ArcTooltipAnchorView {
        let anchor = ArcTooltipAnchorView()
        control.addSubview(anchor)
        return anchor
    }
}
