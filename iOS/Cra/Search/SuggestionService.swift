import CraCore
import Foundation

/// Asks the search engine what the typed text might become. One request at a time: a newer
/// keystroke cancels the one before it. Nothing is stored (an ephemeral session, no cookies).
final class SuggestionService {
    private let session: URLSession
    private var task: URLSessionDataTask?
    /// The fake answers' count, so a newer keystroke's cancels an older one still waiting.
    private var generation = 0

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 4
        session = URLSession(configuration: configuration)
    }

    /// Where the completions for `typed` are asked for, which names their answer (MobileCompletionFlow, #1940); nil when
    /// the engine has no suggestions.
    func key(for typed: String, engine: MobileSearch) -> String? {
        let query = typed.trimmingCharacters(in: .whitespaces)
        if LaunchOptions.value("CraFakeSuggestions") == "YES" { return query.isEmpty ? nil : "fake:\(query)" }
        return engine.suggestURL(query)?.absoluteString
    }

    func completions(for typed: String, engine: MobileSearch, done: @escaping ([String]) -> Void) {
        task?.cancel()
        let query = typed.trimmingCharacters(in: .whitespaces)
        if LaunchOptions.value("CraFakeSuggestions") == "YES" {
            // Tests: nine made-up completions, no network; `-CraFakeSuggestionsDelay <seconds>` answers that much later,
            // as a slow network does, a newer keystroke's answer replacing it, and with an "s" after the text, so the next
            // letter typed can still fit them (#1940).
            generation += 1
            let mine = generation
            let delay = LaunchOptions.value("CraFakeSuggestionsDelay").flatMap(Double.init) ?? 0
            return DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard self?.generation == mine else { return }
                done(query.isEmpty ? [] : (1...9).map { "\(query)\(delay > 0 ? "s" : "") \($0)" })
            }
        }
        guard !query.isEmpty, let url = engine.suggestURL(query) else { return done([]) }
        let task = session.dataTask(with: url) { data, _, error in
            if (error as NSError?)?.code == NSURLErrorCancelled { return }
            let found = data.map(MobileSuggestions.completions(fromOpenSearch:)) ?? []
            DispatchQueue.main.async { done(found) }
        }
        self.task = task
        task.resume()
    }

    func cancel() {
        task?.cancel()
        generation += 1
    }
}
