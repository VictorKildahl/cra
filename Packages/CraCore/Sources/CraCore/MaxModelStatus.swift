import Foundation

/// Where Max features stand for Cra right now, covering both Apple Intelligence and a custom local endpoint.
public enum MaxModelStatus: Equatable, Sendable {
    case available
    case appleIntelligence(AppleIntelligenceStatus)
    case localEndpointNeedsConfig(MaxEndpointValidationError)

    public init(provider: MaxModelProvider, appleStatus: AppleIntelligenceStatus, endpointConfig: MaxLocalEndpointConfig) {
        switch provider {
        case .appleIntelligence:
            if appleStatus == .available {
                self = .available
            } else {
                self = .appleIntelligence(appleStatus)
            }
        case .localEndpoint:
            switch MaxLocalEndpoint.validate(endpointConfig) {
            case .success:
                self = .available
            case .failure(let error):
                self = .localEndpointNeedsConfig(error)
            }
        }
    }

    public func explanation(for provider: MaxModelProvider) -> String {
        switch self {
        case .available:
            switch provider {
            case .appleIntelligence:
                return AppleIntelligenceStatus.available.explanation
            case .localEndpoint:
                return "Max features run on your local endpoint on this Mac, so the model sends nothing off it."
            }
        case .appleIntelligence(let status):
            return status.explanation
        case .localEndpointNeedsConfig(let error):
            return error.message
        }
    }

    public var canOpenSettings: Bool {
        if case .appleIntelligence(let status) = self { return status.canOpenSettings }
        return false
    }
}
