import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Max ▸ Tidy Group Names on the selected Max provider: a folder that ⌘-clicked links make ("Group 1") gets a
/// short name from its tabs (LinkGroupNames decides when, and what a usable answer is). It waits a moment after the
/// group changes, so the link's page has its title, asks once per set of tabs, and writes the name with
/// `SidebarStore.nameLinkGroup`, which keeps the folder a link group.
@MainActor
final class TidyGroupNamesService {
    static let shared = TidyGroupNamesService()

    /// After the last change to a group: the link's title usually comes within a second of the ⌘-click.
    static let settle: TimeInterval = 1.0

    private struct Request {
        let token = UUID()
        let askedTitle: String
        var task: Task<Void, Never>?
    }

    private var pending: [UUID: ScheduledWork] = [:]
    private var requests: [UUID: Request] = [:]
    /// The tabs a group had when the model gave no usable name: not asked again until they change.
    private var gaveNothing: [UUID: [UUID]] = [:]
    private let generate: @MainActor ([LinkGroupNames.Tab], String) async -> String?
    private let modelAvailable: @MainActor () -> Bool

    init(generate: @escaping @MainActor ([LinkGroupNames.Tab], String) async -> String? = { tabs, language in
        await TidyGroupNamesService.ask(tabs: tabs, language: language)
    }, modelAvailable: @escaping @MainActor () -> Bool = { TidyTabsService.shared.currentModelAvailable }) {
        self.generate = generate
        self.modelAvailable = modelAvailable
    }

    func cancelAll() {
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        requests.values.forEach { $0.task?.cancel() }
        requests.removeAll()
        gaveNothing.removeAll()
    }

    /// The store saw link group `id` change: look at it once things settle.
    func groupChanged(_ id: UUID, store: SidebarStore) {
        guard store.settings.tidyGroupNames else { return }
        pending[id]?.cancel()
        pending[id] = store.clock.after(Self.settle) { [weak self, weak store] in
            guard let self, let store else { return }
            self.pending[id] = nil
            self.look(id, store: store)
        }
    }

    private func tabs(of id: UUID, store: SidebarStore) -> (ids: [UUID], tabs: [LinkGroupNames.Tab]) {
        // A split in the group is one row of it (#1339), and its panes are tabs the group shows.
        let items = store.children(of: id).flatMap { $0.isSplit ? store.children(of: $0.id).filter(\.isTab) : $0.isTab ? [$0] : [] }
        return (items.map(\.id), items.map { LinkGroupNames.Tab(title: $0.tab?.savedTitle ?? "", url: $0.tab?.url ?? "") })
    }

    /// The site names a group may still carry as Cra's (#999): its tabs' and its pinned tab's or favorite's.
    private func siteNames(of id: UUID, tabs: [LinkGroupNames.Tab], store: SidebarStore) -> Set<String> {
        let source = store.item(id)?.linkGroupSource.flatMap { store.item($0)?.tab?.url }
        return LinkGroupNames.siteNames(urls: tabs.map(\.url) + [source])
    }

    private func look(_ id: UUID, store: SidebarStore) {
        guard requests[id] == nil, let folder = store.item(id) else { return }
        let (ids, tabs) = tabs(of: id, store: store)
        guard gaveNothing[id] != ids,
              LinkGroupNames.asks(enabled: store.settings.tidyGroupNames, modelAvailable: modelAvailable(),
                                  isLinkGroup: folder.isLinkGroup, title: folder.title, tabs: tabs,
                                  siteNames: siteNames(of: id, tabs: tabs, store: store)),
              let asked = folder.title else { return }
        let language = Locale.preferredLanguages.first.flatMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0) } ?? "English"
        let request = Request(askedTitle: asked)
        requests[id] = request
        let generate = self.generate
        requests[id]?.task = Task { @MainActor [weak self, weak store] in
            let answer = await generate(tabs, language)
            guard let self, self.requests[id]?.token == request.token else { return }
            self.requests[id] = nil
            guard !Task.isCancelled, let store else { return }
            self.answered(answer, for: id, asked: request.askedTitle, tabIDs: ids, store: store)
        }
    }

    private func answered(_ answer: String?, for id: UUID, asked: String, tabIDs: [UUID], store: SidebarStore) {
        let folder = store.item(id)
        let sites = siteNames(of: id, tabs: tabs(of: id, store: store).tabs, store: store).union([asked])
        guard LinkGroupNames.canApply(enabled: store.settings.tidyGroupNames, isLinkGroup: folder?.isLinkGroup == true,
                                      title: folder?.title, askedTitle: asked, siteNames: sites) else { return }
        guard let name = answer.flatMap(LinkGroupNames.name) else {
            gaveNothing[id] = tabIDs
            CraLog.note("Tidy Group Names: no name for a link group (\(tabIDs.count) tabs)")
            return
        }
        gaveNothing[id] = nil
        store.nameLinkGroup(id, to: name)
        CraLog.note("Tidy Group Names: named a link group (\(tabIDs.count) tabs, \(name.count) characters)")
    }

    /// One attempt on the model; a failure leaves the folder as it is.
    static func ask(tabs: [LinkGroupNames.Tab], language: String) async -> String? {
        if TidyTabsService.fakeModel { return fakeAnswer(tabs) }
        do {
            return try await TidyGroupNamesModel.respond(instructions: LinkGroupNames.instructions(language: language),
                                                         prompt: LinkGroupNames.prompt(tabs: tabs))
        } catch {
            if !(error is CancellationError) { CraLog.note("Tidy Group Names: model generation failed") }
            return nil
        }
    }

    /// CRA_TIDY_FAKE_MODEL=1: the first titled tab's title up to its first separator, so a test copy names groups
    /// without Apple Intelligence ("Fixture page" → "Fixture page").
    private static func fakeAnswer(_ tabs: [LinkGroupNames.Tab]) -> String? {
        guard let title = tabs.first(where: LinkGroupNames.hasTitle)?.title else { return nil }
        return title.components(separatedBy: CharacterSet(charactersIn: "|–—-·:‹")).first?.trimmingCharacters(in: .whitespaces)
    }
}

/// The call to the selected Max provider: one fresh session per group, a one-field answer.
@MainActor
enum TidyGroupNamesModel {
    static func respond(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            try Task.checkCancellation()
            if MaxProvider.external {
                let a = try await MaxProvider.answer(TidyGroupNameAnswer.self, instructions, prompt)
                return a.name
            }
            let session = LanguageModelSession(instructions: instructions)
            let result = try await session.respond(to: prompt, generating: TidyGroupNameAnswer.self,
                                                   options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 32))
            return result.content.name
        }
        #endif
        throw CocoaError(.featureUnsupported)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct TidyGroupNameAnswer {
    @Guide(description: "The folder's name: the topic, trip, task or project its tabs share, in one to three words")
    var name: String
}
#endif
