import CoreGraphics
import Foundation

/// `cra://debug?missionControl=open|close`, the #698 scenario's hook.
extension WindowCoverage {
    /// What `close` does. Mission Control.app toggles Mission Control, so `close` uses it only for a Mission Control
    /// it sees. On the Nightly's macOS 27.0 runner the Dock never listed Mission Control's window: `close` thought it
    /// was closed and left it up over every scenario after it in the job (7 Dec 2026). One the hook opened but can't
    /// see gets Escape, which closes Mission Control and opens nothing.
    public enum MissionControlClose: Equatable, Sendable { case toggle, escape, nothing }

    public static func missionControlClose(showing: Bool, openedHere: Bool) -> MissionControlClose {
        if showing { return .toggle }
        return openedHere ? .escape : .nothing
    }

    /// One owner's on-screen windows above the desktop ("layer width×height", front first), or "none": the hook's
    /// readout names WindowManager's, which the runner listed over Cra's window instead of the Dock's.
    public static func windows(of owner: String, _ onScreen: [[String: Any]]) -> String {
        let found = onScreen.compactMap(Listed.init).filter { $0.owner == owner && $0.layer > 0 }
            .map { "\($0.layer) \(Int($0.frame.width))x\(Int($0.frame.height))" }
        return found.isEmpty ? "none" : found.joined(separator: ", ")
    }
}
