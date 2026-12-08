import Foundation

/// The effective state of a profile's proxy preference, for presentation in Settings.
///
/// Chromium extensions and enterprise policy can outrank a user-entered fixed server. This
/// state keeps that visible instead of claiming Cra's configuration is active when it is not.
enum ProfileProxyStatus: Equatable {
    case unmanaged
    case notLoaded
    case active(String)
    case activeWithWebRTCRisk(String)
    case browserDefault
    case controlledByExtension(String)
    case controlledExternally

    var text: String {
        switch self {
        case .unmanaged: return "Not configured"
        case .notLoaded: return "Applies when the profile loads"
        case .active(let proxy): return "Active: \(proxy)"
        case .activeWithWebRTCRisk(let proxy): return "Active: \(proxy); WebRTC direct-IP protection is controlled externally"
        case .browserDefault: return "Browser default"
        case .controlledByExtension(let extensionID): return "Controlled by extension \(extensionID)"
        case .controlledExternally: return "Controlled by Chromium policy or another extension"
        }
    }
}
