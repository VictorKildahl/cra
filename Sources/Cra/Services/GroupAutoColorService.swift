import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Max ▸ Add color to new tab groups (GroupAutoColor decides): after each change to the sidebar or the settings, and when
/// a tab goes to another site, it looks for a group that now first holds tabs from two or more sites. A moment later, so
/// the new page's toolbar color and icon are in, the group's pages give the candidate colors: a tab whose page still
/// loads, loaded behind and was not read for the toolbar yet, or whose reading has not come back or failed, gives its
/// icon's, not its last page's toolbar color. With two or more, the selected Max provider picks one from the
/// tab titles, in one attempt, and the color is saved as the group's own, as a swatch saves it. Groups in an incognito
/// window are left alone, as Tidy Tabs leaves them.
@MainActor
final class GroupAutoColorService {
    static let shared = GroupAutoColorService()

    /// After the change that gives a group its second site: the new page's toolbar color, icon and title come in its
    /// first seconds.
    static let settle: TimeInterval = 2
    /// The model answers a few words in about a second; with no answer by then the first candidate is the color.
    static let timeout: TimeInterval = 10

    /// What the service did with a group, for cra://debug?groupAutoColor=.
    struct Look {
        let group: UUID
        let candidates: [GroupColor]
        /// none: no candidate; one: the only one, no model; pending: the model thinks; model: the candidate it named;
        /// fallback: no usable answer, a failure or a timeout, so the first.
        var pick: String
        /// The color written; nil while the model thinks, with no candidate, or when the group had a color by then.
        var color: GroupColor?
    }

    private struct Asking {
        let token = UUID()
        var task: Task<Void, Never>?
        var timeout: ScheduledWork?
    }

    private var watch = GroupAutoColor.Watch()
    private var waits: [UUID: ScheduledWork] = [:]
    private var asking: [UUID: Asking] = [:]
    /// The last groups looked at in this run, oldest first.
    private(set) var looks: [Look] = []
    private let generate: @MainActor ([String], [GroupColor]) async -> String?
    private let modelAvailable: @MainActor () -> Bool

    init(generate: @escaping @MainActor ([String], [GroupColor]) async -> String? = { titles, candidates in
        await GroupAutoColorService.ask(titles: titles, candidates: candidates)
    }, modelAvailable: @escaping @MainActor () -> Bool = { TidyTabsService.shared.modelAvailable }) {
        self.generate = generate
        self.modelAvailable = modelAvailable
    }

    func cancelAll() {
        waits.values.forEach { $0.cancel() }
        waits.removeAll()
        for a in asking.values {
            a.task?.cancel()
            a.timeout?.cancel()
        }
        asking.removeAll()
    }

    /// `runtime`: a tab's live page, whichever window holds it (AppDelegate.runtime(for:)).
    func sidebarChanged(store: SidebarStore, favicons: FaviconCache, runtime: @escaping @MainActor (UUID) -> TabRuntime?) {
        let s = store.settings, available = modelAvailable()
        let on = s.folderCards && s.groupAutoColor && available
        let groups = on ? store.items.values.filter { $0.isFolder && !store.isIncognito(item: $0.id) } : []
        let look = watch.groupsToLook(groups, item: store.item, cards: s.folderCards, enabled: s.groupAutoColor,
                                      available: available)
        guard on else { cancelAll(); return }
        for id in look where waits[id] == nil && asking[id] == nil {
            waits[id] = store.clock.after(Self.settle) { [weak self, weak store] in
                guard let self, let store else { return }
                self.waits[id] = nil
                self.look(id, store: store, favicons: favicons, runtime: runtime)
            }
        }
    }

    private func look(_ id: UUID, store: SidebarStore, favicons: FaviconCache, runtime: (UUID) -> TabRuntime?) {
        guard let group = store.item(id), writes(group, store: store) else { return }
        let colors = GroupAutoColor.tabs(in: group, item: store.item).map { t in
            // The page a live tab is on, and the page whose toolbar reading stored its color (BrowserManager).
            let rt = runtime(t.id)
            return GroupAutoColor.swatch(toolbar: t.tab?.themeColor, toolbarLoad: rt?.toolbarReadLoad, load: rt?.browser.navigationStarts,
                                         icon: favicons.mainColor(forKey: t.tab?.faviconKey))
        }
        let candidates = GroupAutoColor.candidates(colors)
        guard GroupAutoColor.asksModel(candidates) else {
            note(Look(group: id, candidates: candidates, pick: candidates.isEmpty ? "none" : "one", color: nil))
            if let color = GroupAutoColor.color(answer: nil, candidates: candidates) { write(color, to: id, store: store) }
            else { CraLog.note("Group color: no color from the pages of a group with tabs from 2 or more sites") }
            return
        }
        note(Look(group: id, candidates: candidates, pick: "pending", color: nil))
        let titles = GroupAutoColor.titles(of: group, item: store.item)
        var request = Asking()
        let token = request.token
        let generate = self.generate
        request.task = Task { @MainActor [weak self, weak store] in
            let answer = await generate(titles, candidates)
            guard let self, let store, !Task.isCancelled, self.asking[id]?.token == token else { return }
            self.answered(answer, for: id, candidates: candidates, store: store)
        }
        request.timeout = store.clock.after(Self.timeout) { [weak self, weak store] in
            guard let self, let store, self.asking[id]?.token == token else { return }
            self.asking[id]?.task?.cancel()
            CraLog.note("Group color: no answer from the model in \(Int(Self.timeout)) s")
            self.answered(nil, for: id, candidates: candidates, store: store)
        }
        asking[id] = request
    }

    private func answered(_ answer: String?, for id: UUID, candidates: [GroupColor], store: SidebarStore) {
        asking[id]?.timeout?.cancel()
        asking[id] = nil
        guard let color = GroupAutoColor.color(answer: answer, candidates: candidates) else { return }
        let pick = GroupAutoColor.usable(answer, in: candidates) == nil ? "fallback" : "model"
        note(Look(group: id, candidates: candidates, pick: pick, color: nil))
        write(color, to: id, store: store)
    }

    /// Writes only over no color: a color the person picked while the model thought stays.
    private func write(_ color: GroupColor, to id: UUID, store: SidebarStore) {
        guard let group = store.item(id), writes(group, store: store) else {
            CraLog.note("Group color: the group got a color or went before its own came; left as it is")
            return
        }
        store.setGroupColor(color, for: id)
        if let i = looks.lastIndex(where: { $0.group == id }) { looks[i].color = color }
        let look = looks.last { $0.group == id }
        CraLog.note("Group color: a group got \(color.rawValue) from its pages (\(look?.candidates.count ?? 0) candidates, \(look?.pick ?? "one"))")
    }

    private func writes(_ group: SidebarItem, store: SidebarStore) -> Bool {
        !store.isIncognito(item: group.id)
            && GroupAutoColor.writes(group, item: store.item, cards: store.settings.folderCards, enabled: store.settings.groupAutoColor)
    }

    private func note(_ look: Look) {
        looks.removeAll { $0.group == look.group }
        looks.append(look)
        if looks.count > 20 { looks.removeFirst(looks.count - 20) }
    }

    /// "Trip candidates=blue,red pick=model color=red, …": each group looked at in this run, oldest first, or "none".
    func readout(store: SidebarStore) -> String {
        guard !looks.isEmpty else { return "none" }
        return looks.map { l in
            let names = l.candidates.isEmpty ? "none" : l.candidates.map(\.rawValue).joined(separator: ",")
            return "\(store.item(l.group)?.displayTitle ?? "gone") candidates=\(names) pick=\(l.pick) color=\(l.color?.rawValue ?? "none")"
        }.joined(separator: ", ")
    }

    /// One attempt on the model; a failure gives nil, so the first candidate is the color.
    static func ask(titles: [String], candidates: [GroupColor]) async -> String? {
        if TidyTabsService.fakeModel { return fakeAnswer(candidates) }
        do {
            return try await GroupAutoColorModel.respond(titles: titles, candidates: candidates)
        } catch {
            if !(error is CancellationError) { CraLog.note("Group color: model generation failed") }
            return nil
        }
    }

    /// CRA_TIDY_FAKE_MODEL=1: the last candidate, so a test copy tells the model's pick from the first, which a fallback
    /// gives.
    private static func fakeAnswer(_ candidates: [GroupColor]) -> String? { candidates.last?.rawValue }
}

/// The call to the selected Max provider: one fresh session per group, a one-field answer that can only be one of the group's
/// candidates.
@MainActor
enum GroupAutoColorModel {
    static func respond(titles: [String], candidates: [GroupColor]) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            try Task.checkCancellation()
            if MaxProvider.external {
                let a = try await MaxProvider.content(GroupAutoColorAnswer.schema(candidates), GroupAutoColor.instructions, GroupAutoColor.prompt(titles: titles, candidates: candidates))
                return try a.value(String.self, forProperty: "color")
            }
            let session = LanguageModelSession(instructions: GroupAutoColor.instructions)
            let result = try await session.respond(to: GroupAutoColor.prompt(titles: titles, candidates: candidates),
                                                   schema: GroupAutoColorAnswer.schema(candidates),
                                                   options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 16))
            return try result.content.value(String.self, forProperty: "color")
        }
        #endif
        throw CocoaError(.featureUnsupported)
    }
}

#if canImport(FoundationModels)
/// The answer's schema: one field whose only values are the group's candidates' names. A `@Generable` struct's
/// `@Guide(.anyOf(…))` is fixed when Cra is built, and each group has its own candidates, so the same guide is built here
/// for each group.
@available(macOS 26.0, *)
enum GroupAutoColorAnswer {
    static func schema(_ candidates: [GroupColor]) throws -> GenerationSchema {
        let color = DynamicGenerationSchema(type: String.self, guides: [.anyOf(candidates.map(\.rawValue))])
        let answer = DynamicGenerationSchema(name: "GroupColorAnswer", properties: [
            DynamicGenerationSchema.Property(name: "color", description: "The one color that best fits the tabs", schema: color),
        ])
        return try GenerationSchema(root: answer, dependencies: [])
    }
}
#endif
