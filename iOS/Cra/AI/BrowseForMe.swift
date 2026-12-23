import CraCore
import Foundation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// "Browse for Me" reads the web and writes the answer page. In Cra it runs on the device's own
/// Apple Intelligence model or not at all: the search and the pages are fetched by the phone, and
/// nothing typed or read is sent to an AI service. `MobileBrowseForMe` has the rules.
enum BrowseForMe {
    /// App Settings ▸ Apple Intelligence (#792), mirrored from settings.json by MobileSettingsStore.
    static var userWantsThem = true

    /// Where the on-device model stands for Cra: the phone's own state, or none when the user switched them off.
    static var state: MobileAIState { deviceState.shown(userWantsThem: userWantsThem) }

    /// Where the phone's on-device model stands (`MobileAIState`), whatever the switch says.
    static var deviceState: MobileAIState {
        if let forced = LaunchOptions.aiState { return forced }
        if LaunchOptions.fakeModel { return .ready }
        return model.value
    }

    /// The model's state as iOS last gave it: asked off the main thread as Cra starts and each time it comes to the front
    /// (#2479). A phone that hasn't answered yet is treated as one without Apple Intelligence.
    static let model = MobileLateAnswer(until: MobileAIState.unsupported) { askModel() }

    private static func askModel() -> MobileAIState {
        if LaunchOptions.hangsServices { Thread.sleep(forTimeInterval: 600) }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .ready
            case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
            case .unavailable(.modelNotReady): return .preparing
            case .unavailable: return .unsupported
            }
        }
        #endif
        return .unsupported
    }

    /// Whether this device can answer now: Apple Intelligence present, switched on and ready.
    static var isAvailable: Bool { state.canRun }

    /// Whether the Browse for Me and Summarize buttons show: on every phone that can run Apple
    /// Intelligence, switched on or not (a tap asks to switch it on).
    static var isOffered: Bool { state.offersFeatures }

    enum Step {
        /// The sites being read, in order.
        case reading([String])
        case making
        /// The finished page and its title.
        case done(html: String, title: String)
        /// No results, no network, or no answer: the caller falls back to the search engine.
        case failed(searchQuery: String)
    }

    private static var language: String { AnswerLanguage.englishName }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 7
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            "Accept-Language": Locale.preferredLanguages.prefix(2).joined(separator: ", "),
        ]
        return URLSession(configuration: configuration)
    }()

    private static func html(at url: URL) async -> String? {
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        let clipped = data.prefix(LinkSummaryContent.maxHTMLLength)
        return String(data: clipped, encoding: .utf8) ?? String(decoding: clipped, as: UTF8.self)
    }

    /// Runs the whole thing for `request`, reporting each step on the main actor.
    @MainActor
    static func run(request: MobileBrowseForMe.Request, engine: MobileSearch, progress: @escaping (Step) -> Void) async {
        let searchQuery = await resolveSearchQuery(for: request)
        let hits: [MobileBrowseForMe.Hit]
        if LaunchOptions.fakeModel {
            // Tests get three made-up results and no network.
            hits = ["alpha", "beta", "gamma"].map {
                .init(title: "\($0.capitalized) on \(searchQuery)",
                      url: "https://\($0).example/page",
                      snippet: "What \($0) says about \(searchQuery).")
            }
        } else {
            guard let url = MobileBrowseForMe.searchURL(searchQuery), let results = await html(at: url) else {
                return progress(.failed(searchQuery: searchQuery))
            }
            hits = MobileBrowseForMe.pick(MobileBrowseForMe.hits(fromResultsHTML: results))
        }
        guard !hits.isEmpty else { return progress(.failed(searchQuery: searchQuery)) }
        progress(.reading(hits.map(\.host)))

        var sources: [MobileBrowseForMe.Source]
        if LaunchOptions.fakeModel {
            // Long enough for a test to see the loading screen.
            try? await Task.sleep(for: .seconds(4))
            sources = hits.map { .init(hit: $0, title: $0.title, text: $0.snippet) }
        } else {
            sources = await withTaskGroup(of: (Int, MobileBrowseForMe.Source).self) { group in
                for (index, hit) in hits.enumerated() {
                    group.addTask {
                        guard let url = URL(string: hit.url), let page = await html(at: url) else {
                            return (index, .init(hit: hit, title: hit.title, text: hit.snippet))
                        }
                        let read = LinkSummaryContent.extractText(from: page)
                        let text = read.bodyText.isEmpty ? (read.description ?? hit.snippet) : read.bodyText
                        return (index, .init(hit: hit, title: read.title ?? hit.title, text: text, image: read.image))
                    }
                }
                var found: [(Int, MobileBrowseForMe.Source)] = []
                for await source in group { found.append(source) }
                return found.sorted { $0.0 < $1.0 }.map(\.1)
            }
        }
        progress(.making)
        guard let answer = await answer(request: request, sources: sources) else {
            return progress(.failed(searchQuery: searchQuery))
        }
        let page = MobileBrowseForMe.pageHTML(query: request.query, context: request.context,
                                              answer: answer, sources: sources,
                                              searchURL: engine.searchURL(searchQuery))
        progress(.done(html: page, title: answer.title.isEmpty ? request.query : answer.title))
    }

    /// Rewrites an elliptical follow-up on-device into a concise standalone search query before
    /// fetching web results, falling back to `request.searchQuery` when no rewrite is needed or
    /// the model declines (#2064).
    private static func resolveSearchQuery(for request: MobileBrowseForMe.Request) async -> String {
        let fallback = request.searchQuery
        guard MobileBrowseForMe.needsSearchRewrite(query: request.query, context: request.context),
              !LaunchOptions.fakeModel else { return fallback }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: MobileBrowseForMe.rewriteInstructions)
                let prompt = MobileBrowseForMe.rewritePrompt(query: request.query, context: request.context, language: language)
                let response = try await session.respond(to: prompt, generating: RewrittenQuery.self,
                                                         options: GenerationOptions(sampling: .greedy))
                return MobileBrowseForMe.cleanedRewrittenQuery(response.content.query, fallback: fallback)
            } catch {
                return fallback
            }
        }
        #endif
        return fallback
    }

    private static func answer(request: MobileBrowseForMe.Request, sources: [MobileBrowseForMe.Source]) async -> MobileBrowseForMe.Answer? {
        if LaunchOptions.fakeModel {
            try? await Task.sleep(for: .seconds(0.6))
            return MobileBrowseForMe.fakeAnswer(query: request.query, context: request.context, sources: sources).cleaned
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: MobileBrowseForMe.instructions)
                let prompt = MobileBrowseForMe.prompt(query: request.query, context: request.context, sources: sources, language: language)
                let response = try await session.respond(to: prompt, generating: GeneratedAnswer.self, options: GenerationOptions(sampling: .greedy))
                let made = response.content
                return MobileBrowseForMe.Answer(title: made.title,
                                                points: made.points.map { .init(emoji: $0.emoji, term: $0.term, text: $0.text) },
                                                sections: made.sections.map { .init(heading: $0.heading, text: $0.text) },
                                                followUps: made.followUps).cleaned
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct GeneratedAnswer {
    @Guide(description: "A short title for the answer, three to seven words.")
    var title: String
    @Guide(description: "The key points.", .count(3...4))
    var points: [GeneratedPoint]
    @Guide(description: "Sections that go deeper.", .count(2...3))
    var sections: [GeneratedSection]
    @Guide(description: "Short self-contained follow-up questions the reader might ask next, naming the topic, not the question itself.", .count(2...3))
    var followUps: [String]
}

@available(iOS 26.0, *)
@Generable
private struct RewrittenQuery {
    @Guide(description: "One short, self-contained web search query, three to ten words.")
    var query: String
}

@available(iOS 26.0, *)
@Generable
private struct GeneratedPoint {
    @Guide(description: "One emoji that fits the point.")
    var emoji: String
    @Guide(description: "The point's name, one to three words.")
    var term: String
    @Guide(description: "One sentence.")
    var text: String
}

@available(iOS 26.0, *)
@Generable
private struct GeneratedSection {
    @Guide(description: "A heading, two to five words.")
    var heading: String
    @Guide(description: "Two or three sentences.")
    var text: String
}
#endif

extension BrowserViewController {
    /// True when the on-device model can answer. Otherwise says why (switch Apple Intelligence on,
    /// or wait for it) and returns false.
    func appleIntelligenceIsReady() -> Bool {
        let state = BrowseForMe.state
        guard let prompt = MobileAI.prompt(for: state) else { return state.canRun }
        let alert = UIAlertController(title: prompt.title, message: prompt.message, preferredStyle: .alert)
        if prompt.opensSettings {
            alert.addAction(UIAlertAction(title: L10n.tr("Not Now"), style: .cancel))
            // iOS has no public link to its Apple Intelligence page; this opens Settings at Cra's.
            let open = UIAlertAction(title: L10n.tr("Open Settings"), style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            alert.addAction(open)
            alert.preferredAction = open
        } else {
            alert.addAction(UIAlertAction(title: L10n.tr("OK"), style: .default))
        }
        topPresenter.present(alert, animated: true)
        return false
    }
}
