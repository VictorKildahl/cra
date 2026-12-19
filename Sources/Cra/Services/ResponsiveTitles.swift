import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Prototype: responsive tab titles, after the Dia demo. When a tab's title does not fit its sidebar row, the Mac's own
// model writes a shorter title for about that width (ResponsiveTitleBoard decides what each row shows and when). No
// setting turns it on or off, so that it can be tried as it is; a Mac with no model shows the cut title, as before.
@MainActor
final class ResponsiveTitles {
    static let shared = ResponsiveTitles()

    private struct Entry {
        weak var row: AnyObject?
        let apply: (String) -> Void
    }

    private var board = ResponsiveTitleBoard<ObjectIdentifier>(measure: { _ in 0 })
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var font: NSFont?
    private var pumping = false

    private init() {
        // A live resize of a window holds the titles as a drag of the sidebar's edge does.
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willStartLiveResizeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ResponsiveTitles.shared.resizeBegan() }
        }
        center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ResponsiveTitles.shared.resizeEnded() }
        }
    }

    /// What `row` shows for `title` in `width` points of `font`. `apply` sets the row's title when it changes later.
    func title(for title: String, width: CGFloat, font: NSFont, row: AnyObject, apply: @escaping (String) -> Void) -> String {
        if self.font != font {
            self.font = font
            board.measure = { Double(Self.width(of: $0, font: font)) }
        }
        let id = ObjectIdentifier(row)
        entries[id] = Entry(row: row, apply: apply)
        let text = board.show(id, title: title, width: Double(width))
        pump()
        return text
    }

    /// A row that goes away or gets a name of its own.
    func forget(_ row: AnyObject) {
        let id = ObjectIdentifier(row)
        entries[id] = nil
        board.forget(id)
    }

    /// A drag of the sidebar's edge, or a live resize of the window, began or ended.
    func resizeBegan() { board.resizeBegan() }

    func resizeEnded() {
        board.resizeEnded()
        pump()
    }

    /// The board's next steps, on the next turn of the run loop, so the rows of one layout pass go together.
    private func pump() {
        guard !pumping else { return }
        pumping = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            pumping = false
            run()
        }
    }

    private func run() {
        for (id, entry) in entries where entry.row == nil {
            entries[id] = nil
            board.forget(id)
        }
        while true {
            switch board.step() {
            case .wait:
                return
            case .change(let rows):
                for (id, text) in rows { entries[id]?.apply(text) }
            case .ask(let question):
                ask(question)
                return
            }
        }
    }

    private func ask(_ question: ResponsiveTitleBoard<ObjectIdentifier>.Question) {
        Task { @MainActor in
            let start = Date()
            let raw = await Self.ask(title: question.key.title, characters: question.characters)
            let modelMs = Int(Date().timeIntervalSince(start) * 1000)
            if raw == nil, !Self.modelAvailable { board.unavailable = true }
            board.answered(question, with: raw)
            let answer = board.answers[question.key] ?? nil
            let words = ResponsiveTitle.clean(raw, title: question.key.title).map(ResponsiveTitle.words) ?? 0
            CraLog.note("Responsive tab titles (prototype): model \(modelMs) ms, \(question.key.title.count) → "
                + "\(answer?.count ?? question.key.title.count) characters for \(question.characters), class \(question.key.widthClass), "
                + "\(answer != nil ? "taken" : words == 1 ? "kept, one word" : "kept")")
            run()
        }
    }

    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    /// The model's shorter title, or nil when the Mac has no model or it fails.
    static func ask(title: String, characters: Int) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard modelAvailable else { return nil }
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: model, instructions: ResponsiveTitle.instructions)
            do {
                let response = try await session.respond(to: ResponsiveTitle.prompt(title: title, characters: characters),
                                                         options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 48))
                return response.content
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    static func width(of text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}
