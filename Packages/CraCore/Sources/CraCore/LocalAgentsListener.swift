import Foundation

/// Whether Cra's MCP listener runs, as a state the app can ask about. Settings ▸ AI ▸ Agents used to look for "Could not
/// start" at the front of the server's English words, in the language Cra shows, so a translated Cra never said why the
/// switch stayed off (PR #2390).
public enum LocalAgentsListener: Equatable, Sendable {
    case off, listening
    /// It couldn't listen; `reason` is the system's own words, in the Mac's language.
    case failed(reason: String)

    /// The sentence Settings shows in red, or nil while nothing went wrong.
    public var failure: String? {
        guard case .failed(let reason) = self else { return nil }
        return L10n.tr("Could not start: \(reason)")
    }
}
