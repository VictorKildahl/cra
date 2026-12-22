import Foundation

/// Where Apple Intelligence's on-device model stands for Cra, as Settings ▸ Max explains it. Max
/// features run only on that model (FoundationModels), so every case but `available` keeps them off.
public enum AppleIntelligenceStatus: Equatable, Sendable {
    case available
    /// Off in System Settings ▸ Apple Intelligence & Siri.
    case off
    /// On, with the model still downloading.
    case preparing
    /// An Intel Mac: Apple Intelligence needs Apple silicon.
    case needsAppleSilicon
    /// The Intel copy of Cra running under Rosetta on an Apple silicon Mac.
    case needsAppleSiliconCopy
    /// An Apple silicon Mac whose Apple Intelligence doesn't give apps the model, as on macOS 27.3
    /// beta in mainland China (#538).
    case notOfferedToApps
    /// macOS 15 or earlier: no FoundationModels.
    case needsNewerMacOS
    case unavailable

    /// What FoundationModels said, without importing it.
    public enum Reason: Sendable {
        case appleIntelligenceNotEnabled, modelNotReady, deviceNotEligible, other
    }

    /// The Mac Cra runs on, and how.
    public enum Hardware: Sendable {
        case appleSilicon, rosetta, intel
    }

    /// `reason` is nil when the model is available.
    public init(reason: Reason?, hardware: Hardware) {
        switch reason {
        case nil: self = .available
        case .appleIntelligenceNotEnabled: self = .off
        case .modelNotReady: self = .preparing
        case .deviceNotEligible:
            switch hardware {
            case .intel: self = .needsAppleSilicon
            case .rosetta: self = .needsAppleSiliconCopy
            case .appleSilicon: self = .notOfferedToApps
            }
        case .other: self = .unavailable
        }
    }

    /// What Settings ▸ Max says under its features.
    public var explanation: String {
        switch self {
        case .available: return L10n.tr("Runs on Apple Intelligence on this Mac. Nothing leaves it.")
        case .off: return L10n.tr("Apple Intelligence is off on this Mac.")
        case .preparing: return L10n.tr("Apple Intelligence is still downloading.")
        case .needsAppleSilicon: return L10n.tr("Apple Intelligence needs a Mac with Apple silicon.")
        case .needsAppleSiliconCopy: return L10n.tr("This Intel copy of Cra can’t use it. Get Cra for Apple silicon.")
        case .notOfferedToApps: return L10n.tr("Apple doesn’t offer its model to apps on this Mac yet.")
        case .needsNewerMacOS: return L10n.tr("Apple Intelligence needs macOS 26 or later.")
        case .unavailable: return L10n.tr("Apple Intelligence isn’t available right now.")
        }
    }

    /// Whether System Settings can fix it.
    public var canOpenSettings: Bool { self == .off || self == .preparing || self == .unavailable }
}
