#if canImport(FoundationModels)
import FoundationModels

/// Why the Mac's own model gave no answer; the raw value is its name in cra.log. macOS 27 throws `LanguageModelError`
/// and a few smaller types where macOS 26 throws `LanguageModelSession.GenerationError`, and a check for one misses the
/// other, so the features' retries and logs ask this.
@available(macOS 26.0, *)
enum LanguageModelFailure: String {
    case contextWindow = "context window"
    case guardrail, refusal, unavailable, language
    case rateLimited = "rate limited"
    case busy, decoding, guide, timeout, other

    /// Nil when the error isn't the model's: a cancellation, or one of Cra's own.
    init?(_ error: any Error) {
        if #available(macOS 27.0, *) {
            switch error {
            case let error as LanguageModelError:
                self = switch error {
                case .contextSizeExceeded: .contextWindow
                case .guardrailViolation: .guardrail
                case .refusal: .refusal
                case .unsupportedLanguageOrLocale: .language
                case .rateLimited: .rateLimited
                case .unsupportedGenerationGuide: .guide
                case .timeout: .timeout
                case .unsupportedCapability, .unsupportedTranscriptContent: .other
                @unknown default: .other
                }
                return
            case is SystemLanguageModel.Error: self = .unavailable; return
            case is GeneratedContent.ParsingError: self = .decoding; return
            case let error as LanguageModelSession.Error: self = error == .concurrentRequests ? .busy : .other; return
            default: break
            }
        }
        guard let error = error as? LanguageModelSession.GenerationError else { return nil }
        self = switch error {
        case .exceededContextWindowSize: .contextWindow
        case .guardrailViolation: .guardrail
        case .refusal: .refusal
        case .assetsUnavailable: .unavailable
        case .unsupportedLanguageOrLocale: .language
        case .rateLimited: .rateLimited
        case .concurrentRequests: .busy
        case .decodingFailure: .decoding
        case .unsupportedGuide: .guide
        @unknown default: .other
        }
    }
}
#endif
