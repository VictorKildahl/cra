import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The Max suggestions row of one open picker: asking while the model thinks, then the symbols it picked, or none.
@MainActor
@Observable
final class FolderIconSuggestions {
    enum State: Equatable {
        case asking
        case ready([String])
        case none
    }

    fileprivate(set) var state: State = .asking

    /// For cra://debug?symbolPicker= and ?folderIconSuggestions=: "asking", "none", or the symbols, comma separated.
    var readout: String {
        switch state {
        case .asking: "asking"
        case .none: "none"
        case .ready(let symbols): symbols.joined(separator: ",")
        }
    }
}

/// More folder icons' Max suggestions row (FolderIconSuggestion decides): asked for when a folder's or a group's
/// icon picker opens, with the switch on and Max available. Two short calls to the selected Max provider, each in
/// a fresh session: the folder's name and tab titles become keywords, the SF Symbols search turns them into candidates,
/// and the model picks among those only. A folder asked about keeps its row while its name and titles stay the same, so
/// opening the picker again asks nothing; a failure, a timeout or no candidate gives no row, and the next opening asks
/// again. Folders in an incognito window are left alone, as Tidy Tabs leaves them.
@MainActor
final class FolderIconSuggestionService {
    static let shared = FolderIconSuggestionService()

    /// Two calls of a few words each take a second or two; with no row by then the picker shows none.
    static let timeout: TimeInterval = 10

    private struct Asked {
        let input: FolderIconSuggestion.Input
        let suggestions: FolderIconSuggestions
        var keywords: [String] = []
        var candidates: [String] = []
        var task: Task<Void, Never>?
        var timeout: ScheduledWork?
    }

    /// Each folder asked about in this run, in the order first asked.
    private var asked: [UUID: Asked] = [:]
    private var order: [UUID] = []
    private let keywords: @MainActor (FolderIconSuggestion.Input) async -> [String]?
    private let pick: @MainActor (FolderIconSuggestion.Input, [String]) async -> [String]?
    private let modelAvailable: @MainActor () -> Bool

    init(keywords: @escaping @MainActor (FolderIconSuggestion.Input) async -> [String]? = { await FolderIconSuggestionService.askKeywords($0) },
         pick: @escaping @MainActor (FolderIconSuggestion.Input, [String]) async -> [String]? = { await FolderIconSuggestionService.askPick($0, $1) },
         modelAvailable: @escaping @MainActor () -> Bool = { TidyTabsService.shared.modelAvailable }) {
        self.keywords = keywords
        self.pick = pick
        self.modelAvailable = modelAvailable
    }

    /// The row for the picker of folder `id`, nil when it gets none: the switch off, no model, an incognito window, or a
    /// folder with no name and no titled tab.
    func suggestions(for id: UUID, store: SidebarStore) -> FolderIconSuggestions? {
        guard FolderIconSuggestion.offered(enabled: store.settings.moreFolderIcons, available: modelAvailable()),
              let folder = store.item(id), folder.isFolder, !store.isIncognito(item: id),
              let input = FolderIconSuggestion.Input(name: folder.title, titles: GroupAutoColor.titles(of: folder, item: store.item))
        else { return nil }
        if let a = asked[id], a.input == input, a.suggestions.state != .none { return a.suggestions }
        asked[id]?.task?.cancel()
        asked[id]?.timeout?.cancel()
        let suggestions = FolderIconSuggestions()
        var request = Asked(input: input, suggestions: suggestions)
        let keywords = self.keywords, pick = self.pick
        request.task = Task { @MainActor [weak self] in
            let words = FolderIconSuggestion.keywords(await keywords(input) ?? [])
            let candidates = FolderIconSuggestion.candidates(keywords: words, catalog: .mac)
            guard let self, !Task.isCancelled, self.asked[id]?.suggestions === suggestions else { return }
            self.asked[id]?.keywords = words
            self.asked[id]?.candidates = candidates
            guard !candidates.isEmpty else { return self.finish(id, suggestions, []) }
            let picks = FolderIconSuggestion.suggestions(await pick(input, candidates) ?? [], candidates: candidates)
            guard !Task.isCancelled else { return }
            self.finish(id, suggestions, picks)
        }
        request.timeout = store.clock.after(Self.timeout) { [weak self] in
            guard let self, self.asked[id]?.suggestions === suggestions, suggestions.state == .asking else { return }
            self.asked[id]?.task?.cancel()
            CraLog.note("Folder icon suggestions: no answer from the model in \(Int(Self.timeout)) s")
            self.finish(id, suggestions, [])
        }
        asked[id] = request
        order.removeAll { $0 == id }
        order.append(id)
        if order.count > 20 {
            // A folder forgotten while the model still thinks stops its request too, so the 20 bound the work as well.
            let oldest = order.removeFirst()
            asked[oldest]?.task?.cancel()
            asked[oldest]?.timeout?.cancel()
            asked[oldest] = nil
        }
        return suggestions
    }

    private func finish(_ id: UUID, _ suggestions: FolderIconSuggestions, _ picks: [String]) {
        guard asked[id]?.suggestions === suggestions, suggestions.state == .asking else { return }
        asked[id]?.timeout?.cancel()
        suggestions.state = picks.isEmpty ? .none : .ready(picks)
    }

    /// "Travel keywords=airplane,suitcase candidates=12 symbols=airplane,suitcase, …": each folder asked about in this run,
    /// oldest first, or "none".
    func readout(store: SidebarStore) -> String {
        let lines = order.compactMap { id -> String? in
            guard let a = asked[id] else { return nil }
            let words = a.keywords.isEmpty ? "none" : a.keywords.joined(separator: ",")
            return "\(store.item(id)?.displayTitle ?? "gone") keywords=\(words) candidates=\(a.candidates.count) symbols=\(a.suggestions.readout)"
        }
        return lines.isEmpty ? "none" : lines.joined(separator: ", ")
    }

    /// One attempt; a failure gives nil, so no row. CRA_TIDY_FAKE_MODEL=1 answers the words of the folder's name, so a test
    /// knows the candidates.
    static func askKeywords(_ input: FolderIconSuggestion.Input) async -> [String]? {
        if TidyTabsService.fakeModel { return input.name.split(separator: " ").map(String.init) }
        do {
            return try await FolderIconSuggestionModel.keywords(input)
        } catch {
            if !(error is CancellationError) { CraLog.note("Folder icon suggestions: keyword generation failed") }
            return nil
        }
    }

    /// One attempt; a failure gives nil, so no row. CRA_TIDY_FAKE_MODEL=1 answers the first three candidates.
    static func askPick(_ input: FolderIconSuggestion.Input, _ candidates: [String]) async -> [String]? {
        if TidyTabsService.fakeModel { return Array(candidates.prefix(3)) }
        do {
            return try await FolderIconSuggestionModel.pick(input, candidates: candidates)
        } catch {
            if !(error is CancellationError) { CraLog.note("Folder icon suggestions: symbol pick failed") }
            return nil
        }
    }
}

/// The calls to the selected Max provider, one fresh session each, with an answer whose schema the folder's call builds.
@MainActor
enum FolderIconSuggestionModel {
    static func keywords(_ input: FolderIconSuggestion.Input) async throws -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            try Task.checkCancellation()
            if MaxProvider.external {
                let a = try await MaxProvider.content(FolderIconSuggestionAnswer.keywords(), FolderIconSuggestion.keywordInstructions, FolderIconSuggestion.keywordPrompt(input))
                return try a.value([String].self, forProperty: "keywords")
            }
            let session = LanguageModelSession(instructions: FolderIconSuggestion.keywordInstructions)
            let result = try await session.respond(to: FolderIconSuggestion.keywordPrompt(input),
                                                   schema: FolderIconSuggestionAnswer.keywords(),
                                                   options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 60))
            return try result.content.value([String].self, forProperty: "keywords")
        }
        #endif
        throw CocoaError(.featureUnsupported)
    }

    static func pick(_ input: FolderIconSuggestion.Input, candidates: [String]) async throws -> [String] {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            try Task.checkCancellation()
            if MaxProvider.external {
                let a = try await MaxProvider.content(FolderIconSuggestionAnswer.symbols(candidates), FolderIconSuggestion.pickInstructions, FolderIconSuggestion.pickPrompt(input, candidates: candidates))
                return try a.value([String].self, forProperty: "symbols")
            }
            let session = LanguageModelSession(instructions: FolderIconSuggestion.pickInstructions)
            let result = try await session.respond(to: FolderIconSuggestion.pickPrompt(input, candidates: candidates),
                                                   schema: FolderIconSuggestionAnswer.symbols(candidates),
                                                   options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 120))
            return try result.content.value([String].self, forProperty: "symbols")
        }
        #endif
        throw CocoaError(.featureUnsupported)
    }
}

#if canImport(FoundationModels)
/// The answers' schemas: a few free words, then a list whose items can only be the folder's candidates. A `@Generable`
/// struct's `@Guide(.anyOf(…))` is fixed when Cra is built, and each folder has its own candidates, so the same guide is
/// built here for each folder, as Add color to new tab groups builds its own (GroupAutoColorAnswer).
@available(macOS 26.0, *)
enum FolderIconSuggestionAnswer {
    static func keywords() throws -> GenerationSchema {
        let words = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 1,
                                            maximumElements: FolderIconSuggestion.maximumKeywords)
        let answer = DynamicGenerationSchema(name: "FolderIconKeywords", properties: [
            DynamicGenerationSchema.Property(name: "keywords", description: "Short English words for what the folder's icon could show",
                                             schema: words),
        ])
        return try GenerationSchema(root: answer, dependencies: [])
    }

    static func symbols(_ candidates: [String]) throws -> GenerationSchema {
        let name = DynamicGenerationSchema(type: String.self, guides: [.anyOf(candidates)])
        let names = DynamicGenerationSchema(arrayOf: name, minimumElements: 1, maximumElements: FolderIconSuggestion.maximumSuggestions)
        let answer = DynamicGenerationSchema(name: "FolderIconSymbols", properties: [
            DynamicGenerationSchema.Property(name: "symbols", description: "The symbols that fit the folder, the best first", schema: names),
        ])
        return try GenerationSchema(root: answer, dependencies: [])
    }
}
#endif
