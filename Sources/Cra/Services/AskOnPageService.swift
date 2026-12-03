import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// One window's transient conversation. The controller calls refresh when its focused page changes.
/// The owner must call clear synchronously on disable/unavailable transitions, before re-enabling:
/// level-triggered Observation can coalesce a same-turn off/on pair and cannot preserve that edge.
@MainActor @Observable
final class AskOnPageService {
    enum Failure: Error, Equatable {
        case unreadablePage, inputTooLong, unavailable, contextOverflow, refused, generationFailed, incompleteAnswer, invalidAnswer, timedOut
    }
    enum Phase: Equatable { case idle, reading, answering, failed(Failure) }
    struct Message: Identifiable {
        let id: UUID
        let question: String
        var answer: AskOnPage.Answer?
        var isPartialPage = false
        var fractionRead: Double?
        var olderMessagesHidden = false
    }
    enum QuoteStatus: String { case loading, found, notFound }
    struct QuoteNavigation {
        let messageID: UUID
        let index: Int
        let request: AskOnPage.FindRequest
        var status: QuoteStatus
    }
    private(set) var quoteNavigation: QuoteNavigation?
    typealias Generate = @MainActor (AskOnPagePrompt.Fitted, @escaping @MainActor (AskOnPage.Draft) -> Void) async throws -> AskOnPage.Draft
    static let requestTimeout: TimeInterval = 90

    private(set) var phase: Phase = .idle
    private(set) var messages: [Message] = []
    private(set) var current: Message?
    private(set) var olderMessagesHidden = false
    var isLoading: Bool { phase == .reading || phase == .answering }
    var failureText: String? {
        guard case .failed(let failure) = phase else { return nil }
        switch failure {
        case .unreadablePage: return AskOnPagePrompt.unreadable
        case .inputTooLong: return "This question is too long. Try a shorter question."
        case .unavailable:
            return MaxLocalEndpointRegistry.shared.provider == .localEndpoint
                ? "The local model isn’t available right now."
                : "Apple Intelligence isn’t available right now."
        case .timedOut: return "Sorry, the answer took too long. Try again."
        default: return AskOnPagePrompt.failed
        }
    }

    /// The window's page: a browser window's BrowserManager, or a Peek's page (#1097).
    @ObservationIgnored private let browsers: any AskOnPagePageSource
    @ObservationIgnored private let enabled: @MainActor () -> Bool
    @ObservationIgnored private let available: @MainActor () -> Bool
    @ObservationIgnored private let generate: Generate
    @ObservationIgnored private let countTokens: AskOnPagePrompt.TokenCount
    @ObservationIgnored private let usesCustomTokenCount: Bool
    @ObservationIgnored private let clock: Scheduler
    @ObservationIgnored private var context: AskOnPageContext?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var deadline: ScheduledWork?
    @ObservationIgnored private var invalidationObservers: [NSObjectProtocol] = []
    /// The streamed answer reaches `current` at most ten times a second (#417).
    @ObservationIgnored private var pacing = AskOnPageStreamPacing()
    @ObservationIgnored private var pendingSnapshot: AskOnPage.Answer?
    @ObservationIgnored private var snapshotFlush: ScheduledWork?

    init(browsers: any AskOnPagePageSource, settingsStore: SidebarStore? = nil, enabled: @escaping @MainActor () -> Bool,
         available: @escaping @MainActor () -> Bool = { TidyTabsService.shared.currentModelAvailable && AskOnPageLocalModel.isAvailable },
         clock: Scheduler? = nil, countTokens: AskOnPagePrompt.TokenCount? = nil, generate: Generate? = nil) {
        self.browsers = browsers; self.enabled = enabled; self.available = available
        self.clock = clock ?? LiveScheduler.shared
        self.countTokens = countTokens ?? AskOnPageLocalModel.tokenCount
        self.usesCustomTokenCount = countTokens != nil
        self.generate = generate ?? AskOnPageLocalModel.stream
        if let settingsStore {
            invalidationObservers.append(NotificationCenter.default.addObserver(
                forName: AskOnPage.disabledNotification, object: nil, queue: nil) { [weak self, weak settingsStore] notification in
                MainActor.assumeIsolated {
                    guard let settingsStore, notification.object as AnyObject? === settingsStore else { return }
                    self?.clear()
                }
            })
            invalidationObservers.append(NotificationCenter.default.addObserver(
                forName: AskOnPage.profileChangedNotification, object: nil, queue: nil) { [weak self, weak settingsStore] notification in
                MainActor.assumeIsolated {
                    guard let self, let settingsStore, notification.object as AnyObject? === settingsStore,
                          let context = self.context else { return }
                    let space = notification.userInfo?["spaceID"] as? UUID
                    let spaces = notification.userInfo?["spaceIDs"] as? Set<UUID> ?? []
                    let tabs = notification.userInfo?["tabIDs"] as? Set<UUID> ?? []
                    if space == context.spaceID || spaces.contains(context.spaceID) || tabs.contains(context.tabID) { self.clear() }
                }
            })
        }
        invalidationObservers.append(NotificationCenter.default.addObserver(
            forName: AskOnPage.unavailableNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        })
        // Backstop for sustained unusability; synchronous owner invalidation handles transient changes.
        observeChanges(of: { [weak self] in self.map { $0.enabled() && $0.available() } ?? false }) { [weak self] usable in
            if !usable { self?.clear() }
        }
    }

    deinit {
        invalidationObservers.forEach(NotificationCenter.default.removeObserver)
        task?.cancel()
        Task { @MainActor [deadline] in deadline?.cancel() }
    }

    /// Closing the panel/window clears page text and history and invalidates even a cancellation-ignoring provider.
    func clear() {
        let pending = task, timer = deadline
        task = nil; deadline = nil
        dropPendingSnapshot()
        context = nil; current = nil; messages = []; olderMessagesHidden = false; phase = .idle; quoteNavigation = nil
        browsers.clearAskOnPageQuote()
        pending?.cancel(); timer?.cancel()
    }

    func refresh() {
        if !enabled() || !available() || context.map({ !browsers.isCurrentAskOnPage($0) }) == true { clear() }
    }

    /// A citation action is authorized by this completed native message, never by copied quote text.
    func findQuote(messageID: UUID, index: Int) {
        refresh()
        guard enabled(), available(), let context, browsers.isCurrentAskOnPage(context),
              let message = messages.first(where: { $0.id == messageID }), let answer = message.answer,
              answer.isComplete, answer.quotes.indices.contains(index), answer.quotes[index].state == .verified else { return }
        let text = answer.quotes[index].findText
        browsers.clearAskOnPageQuote()
        guard let request = browsers.prepareFind(text, matchCase: true, purpose: .quote) else { return }
        quoteNavigation = QuoteNavigation(messageID: messageID, index: index, request: request, status: .loading)
        browsers.findAskOnPageQuote(text, in: context, request: request, isCurrent: { [weak self] in
            guard let self else { return false }
            return self.ownsQuote(messageID: messageID, index: index, request: request, context: context)
        }) { [weak self] found in
            guard let self else { return }
            guard self.ownsQuote(messageID: messageID, index: index, request: request, context: context) else {
                self.refresh()
                return
            }
            guard let found else { self.quoteNavigation = nil; return }
            self.quoteNavigation?.status = found ? .found : .notFound
        }
    }

    private func ownsQuote(messageID: UUID, index: Int, request: AskOnPage.FindRequest, context: AskOnPageContext) -> Bool {
        quoteNavigation?.messageID == messageID && quoteNavigation?.index == index && quoteNavigation?.request == request
            && enabled() && available() && self.context == context && browsers.isCurrentAskOnPage(context)
            && messages.contains(where: { $0.id == messageID })
    }

    @discardableResult
    func ask(_ question: String, language: String) -> Bool {
        refresh()
        guard enabled(), available(), !isLoading,
              !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pageContext = browsers.askOnPageContext() else { return false }
        quoteNavigation = nil
        browsers.clearAskOnPageQuote()
        context = pageContext
        let id = UUID()
        current = Message(id: id, question: question)
        phase = .reading
        deadline = clock.after(Self.requestTimeout) { [weak self] in self?.fail(.timedOut, id: id) }
        let date = clock.now.formatted(.dateTime.year().month(.wide).day())
        browsers.askOnPageSnapshot(pageContext) { [weak self] page in
            guard let self else { return }
            guard self.accepts(id) else { self.refresh(); return }
            guard let page else { self.fail(.unreadablePage, id: id); return }
            self.start(page: page, question: question, language: language, date: date, id: id)
        }
        return true
    }

    private func accepts(_ id: UUID) -> Bool {
        current?.id == id && isLoading && enabled() && available()
            && context.map { browsers.isCurrentAskOnPage($0) } == true
    }

    private func start(page: AskOnPagePrompt.Page, question: String, language: String, date: String, id: UUID) {
        let history = history
        let generate = generate, countTokens = countTokens, estimated = usesCustomTokenCount ? false : AskOnPageLocalModel.estimatesTokens
        task = Task { [weak self] in
            do {
                var overflowed = false, echoes = 0
                // Set after a refusal: the form to ask again in (#584).
                var form: AskOnPage.Form?
                while true {
                    try Task.checkCancellation()
                    // Overflow retry has a smaller budget and a fresh provider session. Failed partial text is replaced.
                    guard let fitted = try await AskOnPagePrompt.fit(page: page, question: question, history: history,
                        language: language, currentDate: date, inputLimit: overflowed ? 2048 : 3072, countTokens: countTokens, estimatedTokenCount: estimated,
                        form: form) else {
                        self?.fail(.inputTooLong, id: id); return
                    }
                    guard self?.accepts(id) == true else { self?.refresh(); return }
                    self?.phase = .answering
                    self?.dropPendingSnapshot()
                    self?.current?.answer = nil
                    self?.current?.isPartialPage = fitted.isPartialPage
                    self?.current?.fractionRead = fitted.fractionRead
                    self?.current?.olderMessagesHidden = fitted.olderMessagesHidden
                    do {
                        let final = try await generate(fitted) { [weak self] snapshot in
                            guard let self else { return }
                            guard self.accepts(id) else { self.refresh(); return }
                            if AskOnPagePrompt.echoesPrompt(snapshot.answer ?? "") { return }
                            // A snapshot is the whole answer so far, never a delta.
                            self.showSnapshot(AskOnPage.partialAnswer(snapshot), id: id)
                        }
                        if AskOnPagePrompt.echoesPrompt(final.answer ?? "") {
                            CraLog.note("Ask on Page: the answer repeated the page; " + (echoes < AskOnPagePrompt.echoRetries ? "asking again" : "giving up"))
                            guard echoes < AskOnPagePrompt.echoRetries else { self?.fail(.invalidAnswer, id: id); return }
                            echoes += 1
                            continue
                        }
                        guard let answer = AskOnPage.completeAnswer(final, source: fitted.source) else {
                            self?.fail(.invalidAnswer, id: id); return
                        }
                        guard self?.accepts(id) == true else { self?.refresh(); return }
                        self?.dropPendingSnapshot()
                        self?.current?.answer = answer
                    } catch Failure.contextOverflow where !overflowed { overflowed = true; continue
                    } catch Failure.refused where fitted.form.afterRefusal != nil {
                        // The on-device model refuses quoted answers about some pages it answers in plain text (#584).
                        CraLog.note("Ask on Page: the model refused the \(fitted.form) answer; asking for plain text")
                        form = fitted.form.afterRefusal
                        continue
                    }
                    try Task.checkCancellation()
                    self?.finish(id)
                    return
                }
            } catch is CancellationError {
                self?.fail(.generationFailed, id: id)
            } catch {
                self?.fail(error as? Failure ?? .generationFailed, id: id)
            }
        }
    }

    /// Shows a snapshot now, or the latest one once the pacing allows.
    private func showSnapshot(_ answer: AskOnPage.Answer, id: UUID) {
        pendingSnapshot = answer
        guard snapshotFlush == nil else { return }
        let wait = pacing.delay(at: clock.now.timeIntervalSinceReferenceDate)
        guard wait > 0 else { return flushSnapshot(id) }
        snapshotFlush = clock.after(wait) { [weak self] in
            self?.snapshotFlush = nil
            self?.flushSnapshot(id)
        }
    }

    private func flushSnapshot(_ id: UUID) {
        guard let answer = pendingSnapshot else { return }
        pendingSnapshot = nil
        guard accepts(id) else { refresh(); return }
        pacing.shown(at: clock.now.timeIntervalSinceReferenceDate)
        current?.answer = answer
    }

    private func dropPendingSnapshot() {
        snapshotFlush?.cancel(); snapshotFlush = nil
        pendingSnapshot = nil
        pacing = AskOnPageStreamPacing()
    }

    private func finish(_ id: UUID) {
        guard accepts(id), let message = current else { refresh(); return }
        guard message.answer?.isComplete == true else { fail(.incompleteAnswer, id: id); return }
        messages.append(message)
        let bounded = history
        messages.removeFirst(messages.count - bounded.turns.count)
        olderMessagesHidden = bounded.olderMessagesHidden
        deadline?.cancel(); deadline = nil; task = nil; current = nil; phase = .idle
    }

    private func fail(_ error: Failure, id: UUID) {
        guard current?.id == id, isLoading else { return }
        guard accepts(id) else { refresh(); return }
        task?.cancel(); task = nil; deadline?.cancel(); deadline = nil
        dropPendingSnapshot()
        phase = .failed(error)
    }

    private var history: AskOnPage.History {
        var history = AskOnPage.History(olderMessagesHidden: olderMessagesHidden)
        for message in messages { history.append(.init(question: message.question, answer: message.answer?.historyText ?? "")) }
        return history
    }
}

/// The production on-device adapter: guided native fields, without a generated-markup parser.
@MainActor
enum AskOnPageLocalModel {
    /// How many times in a row the test model copied the request back.
    private static var fakeEchoes = 0
    static var isAvailable: Bool {
        if TidyTabsService.fakeModel { return true }
        if MaxLocalEndpointRegistry.shared.activeEndpoint != nil { return true }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }
    static var estimatesTokens: Bool {
        if TidyTabsService.fakeModel { return true }
        if MaxLocalEndpointRegistry.shared.activeEndpoint != nil { return true }
        if #available(macOS 26.4, *) { return false }
        return true
    }
    static var tokenCount: AskOnPagePrompt.TokenCount {
        { instructions, prompt in
            try Task.checkCancellation()
            // Deterministic UI fixture only: no tokenizer or on-device model is invoked.
            if TidyTabsService.fakeModel || MaxLocalEndpointRegistry.shared.activeEndpoint != nil {
                return (instructions.utf8.count + prompt.utf8.count + 2) / 3 + 256
            }
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                if #available(macOS 26.4, *) {
                    let counts = try await measuredCounts(instructions: instructions, prompt: prompt)
                    return counts.total
                }
                return try byteEstimate(instructions: instructions, prompt: prompt)
            }
            #endif
            throw AskOnPageService.Failure.unavailable
        }
    }
    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static var options: GenerationOptions {
        GenerationOptions(sampling: .greedy, maximumResponseTokens: AskOnPagePrompt.maximumResponseTokens)
    }
    @available(macOS 26.0, *)
    static func byteEstimate(instructions: String, prompt: String) throws -> Int {
        let schema = try JSONEncoder().encode(AskOnPageGeneratedAnswer.generationSchema)
        return instructions.utf8.count + prompt.utf8.count + schema.count
    }
    @available(macOS 26.0, *)
    static func completeDraft(from raw: GeneratedContent?) throws -> AskOnPage.Draft {
        guard let raw, raw.isComplete else { throw AskOnPageService.Failure.incompleteAnswer }
        do {
            let final = try AskOnPageGeneratedAnswer(raw)
            return .init(excerpts: final.excerpts, answer: final.answer, keyAnswer: final.keyAnswer)
        } catch { throw AskOnPageService.Failure.invalidAnswer }
    }
    @available(macOS 26.0, *)
    static func completeSummary(from raw: GeneratedContent?) throws -> AskOnPage.Draft {
        guard let raw, raw.isComplete else { throw AskOnPageService.Failure.incompleteAnswer }
        guard let final = try? AskOnPageGeneratedSummary(raw) else { throw AskOnPageService.Failure.invalidAnswer }
        return .init(excerpts: [], answer: AskOnPage.listed(points: final.points))
    }
    @available(macOS 26.4, *)
    static func measuredCounts(instructions: String, prompt: String) async throws -> (base: Int, schema: Int, typed: Int, total: Int) {
        let model = SystemLanguageModel.default
        let session = LanguageModelSession(instructions: instructions)
        let segments: [Transcript.Segment] = [.text(.init(content: prompt))]
        let base = try await model.tokenCount(for: Array(session.transcript) + [.prompt(.init(segments: segments, options: options))])
        let schema = try await model.tokenCount(for: AskOnPageGeneratedAnswer.generationSchema)
        let typed = try await model.tokenCount(for: Array(session.transcript) + [.prompt(.init(segments: segments, options: options,
            responseFormat: .init(type: AskOnPageGeneratedAnswer.self)))])
        return (base, schema, typed, max(typed, base + schema))
    }
    #endif

    #if canImport(FoundationModels)
    /// The earlier questions and answers as turns of their own, before the prompt (#417).
    @available(macOS 26.0, *)
    static func session(for fitted: AskOnPagePrompt.Fitted, model: SystemLanguageModel = .default) -> LanguageModelSession {
        guard !fitted.turns.isEmpty else { return LanguageModelSession(model: model, instructions: fitted.instructions) }
        func text(_ s: String) -> [Transcript.Segment] { [.text(Transcript.TextSegment(content: s))] }
        var entries: [Transcript.Entry] = [.instructions(Transcript.Instructions(segments: text(fitted.instructions), toolDefinitions: []))]
        for turn in fitted.turns {
            entries.append(.prompt(Transcript.Prompt(segments: text(turn.question))))
            entries.append(.response(Transcript.Response(assetIDs: [], segments: text(turn.answer))))
        }
        return LanguageModelSession(model: model, transcript: Transcript(entries: entries))
    }
    #endif

    static func stream(_ fitted: AskOnPagePrompt.Fitted, update: @escaping @MainActor (AskOnPage.Draft) -> Void) async throws -> AskOnPage.Draft {
        guard isAvailable else { throw AskOnPageService.Failure.unavailable }
        if TidyTabsService.fakeModel {
            let draft = AskOnPage.fixtureDraft(question: fitted.question, source: fitted.source, echoed: fakeEchoes)
            fakeEchoes = AskOnPagePrompt.echoesPrompt(draft.answer ?? "") ? fakeEchoes + 1 : 0
            update(.init(excerpts: draft.excerpts, answer: nil))
            // About a token every 20 ms, as the on-device model streams a long answer, in at most about 100 steps: in 5
            // characters at a time a long summary took a thousand, past 50 s on Nightly's runners, and its
            // scenario saw it unfinished. 100 in 2 s still outpace the card's ten redraws a second.
            let answer = draft.answer ?? ""
            for end in stride(from: 5, to: answer.count, by: max(5, answer.count / 100)) {
                try await Task.sleep(for: .milliseconds(20))
                update(.init(excerpts: draft.excerpts, answer: String(answer.prefix(end))))
            }
            await Task.yield()
            try Task.checkCancellation()
            update(draft)
            return draft
        }
        if let local = MaxLocalEndpointRegistry.shared.activeEndpoint {
            return try await streamLocal(fitted, endpoint: local.endpoint, apiKey: local.apiKey, update: update)
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                if fitted.form == .plain {
                    // Plain text after a refusal (#584): the guardrails Apple gives text-to-text work such as
                    // answering about an article, which apply only to text answers, not to typed ones.
                    let session = session(for: fitted, model: SystemLanguageModel(guardrails: .permissiveContentTransformations))
                    var last = ""
                    for try await snapshot in session.streamResponse(to: fitted.prompt, options: options) {
                        try Task.checkCancellation()
                        guard snapshot.content.utf8.count <= 300_000 else { throw AskOnPageService.Failure.invalidAnswer }
                        last = snapshot.content
                        update(.init(excerpts: [], answer: last))
                    }
                    return AskOnPage.plainDraft(last)
                }
                let session = session(for: fitted)
                if fitted.form == .summary {
                    // No quote field: asked for a list, the model copied a page paragraph as the quote and the answer (#417).
                    var last: GeneratedContent?
                    for try await snapshot in session.streamResponse(to: fitted.prompt, generating: AskOnPageGeneratedSummary.self, options: options) {
                        try Task.checkCancellation()
                        guard snapshot.rawContent.jsonString.utf8.count <= 300_000 else { throw AskOnPageService.Failure.invalidAnswer }
                        last = snapshot.rawContent
                        update(.init(excerpts: [], answer: AskOnPage.listed(points: snapshot.content.points ?? [])))
                    }
                    return try completeSummary(from: last)
                }
                var last: GeneratedContent?
                for try await snapshot in session.streamResponse(to: fitted.prompt, generating: AskOnPageGeneratedAnswer.self, options: options) {
                    try Task.checkCancellation()
                    guard snapshot.rawContent.jsonString.utf8.count <= 300_000 else { throw AskOnPageService.Failure.invalidAnswer }
                    last = snapshot.rawContent
                    update(.init(excerpts: snapshot.content.excerpts, answer: snapshot.content.answer, keyAnswer: snapshot.content.keyAnswer))
                }
                return try completeDraft(from: last)
            } catch let error as LanguageModelSession.GenerationError {
                // Which one it was: every kind but three reads "Sorry, I encountered an error" (#584).
                CraLog.note("Ask on Page: the model failed: \(error)")
                switch error {
                case .exceededContextWindowSize: throw AskOnPageService.Failure.contextOverflow
                case .refusal, .guardrailViolation: throw AskOnPageService.Failure.refused
                case .assetsUnavailable: throw AskOnPageService.Failure.unavailable
                default: throw AskOnPageService.Failure.generationFailed
                }
            }
        }
        #endif
        throw AskOnPageService.Failure.unavailable
    }

    private static func streamLocal(_ fitted: AskOnPagePrompt.Fitted, endpoint: ValidatedMaxEndpoint, apiKey: String,
                                    update: @escaping @MainActor (AskOnPage.Draft) -> Void) async throws -> AskOnPage.Draft {
        let system = MaxLocalJSON.askOnPageInstructions(
            fitted.instructions,
            includeQuotes: fitted.form == .quoted,
            isSummary: fitted.form == .summary,
            isPlain: fitted.form == .plain
        )
        let turns = fitted.turns.map { MaxLocalChatTurn(user: $0.question, assistant: $0.answer) }
        do {
            let finalText = try await MaxLocalClient.stream(
                endpoint: endpoint, apiKey: apiKey, system: system, turns: turns,
                prompt: fitted.prompt, maxTokens: max(1024, AskOnPagePrompt.maximumResponseTokens),
                timeout: AskOnPageService.requestTimeout
            ) { @MainActor text in
                switch fitted.form {
                case .plain:
                    let visible = MaxLocalJSON.visibleText(from: text, streaming: true)
                    if !visible.isEmpty { update(.init(excerpts: [], answer: visible)) }
                case .summary:
                    if let payload = MaxLocalJSON.decodePartialAskOnPageSummary(from: text) {
                        update(.init(excerpts: [], answer: AskOnPage.listed(points: payload.points)))
                    }
                case .quoted:
                    if let payload = MaxLocalJSON.decodePartialAskOnPageAnswer(from: text) {
                        update(.init(excerpts: payload.excerpts, answer: payload.answer, keyAnswer: payload.keyAnswer))
                    }
                }
            }
            switch fitted.form {
            case .plain:
                let plain = MaxLocalJSON.visibleText(from: finalText, streaming: false)
                guard !plain.isEmpty else { throw AskOnPageService.Failure.incompleteAnswer }
                return AskOnPage.plainDraft(plain)
            case .summary:
                guard let payload = MaxLocalJSON.decodeAskOnPageSummary(from: finalText) else {
                    throw AskOnPageService.Failure.invalidAnswer
                }
                return .init(excerpts: [], answer: AskOnPage.listed(points: payload.points))
            case .quoted:
                guard let payload = MaxLocalJSON.decodeAskOnPageAnswer(from: finalText) else {
                    throw AskOnPageService.Failure.invalidAnswer
                }
                return .init(excerpts: payload.excerpts, answer: payload.answer, keyAnswer: payload.keyAnswer)
            }
        } catch let error as MaxLocalClientError {
            CraLog.note("Ask on Page: local endpoint failed: \(error)")
            switch error {
            case .contextOverflow: throw AskOnPageService.Failure.contextOverflow
            case .timedOut: throw AskOnPageService.Failure.timedOut
            case .unauthorized, .notFound, .invalidEndpoint, .redirectBlocked:
                throw AskOnPageService.Failure.unavailable
            default:
                throw AskOnPageService.Failure.generationFailed
            }
        }
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct AskOnPageGeneratedAnswer {
    // Apple guided generation follows declaration order; Arc likewise asks for source quotes before its short answer.
    @Guide(description: "First select only unchanged PAGE SOURCE sentences answering CURRENT QUESTION, including punctuation. Return [] if the source does not answer; never unrelated quotes or background facts.", .count(0...4))
    var excerpts: [String]
    @Guide(description: "Directly answer CURRENT QUESTION, not a previous question. Plain text in the requested language; allow summaries/translations. Identify background guesses.")
    var answer: String
    @Guide(description: "Optional bold hint copied exactly from answer, preserving accents, punctuation and case. Prefer a decisive number/name; nil if no suitable phrase.")
    var keyAnswer: String?
}

/// A summary or a list: points alone, no quotes and no bold hint. A list of at most eight, so a long
/// page can't run the answer past the model's room (#417).
@available(macOS 26.0, *)
@Generable
struct AskOnPageGeneratedSummary {
    @Guide(description: AskOnPagePrompt.summaryPointsGuide, .count(1...AskOnPagePrompt.summaryPoints))
    var points: [String]
}
#endif
