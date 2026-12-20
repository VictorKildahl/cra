import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Responsive tab titles, after the Dia demo. When a tab's title does not fit its sidebar row, the Mac's own model writes
// a shorter title for about that width (ResponsiveTitleBoard decides what each row shows and when). Settings ▸ Max ▸
// Responsive tab titles turns it on, off by default; while it is off, or the Mac has no model, a row never calls in here
// (TabRowModel.responsiveTitle) and shows the cut title, as before. Answers stay in memory only, for this launch.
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
    /// What each row showed last, for cra://debug?responsiveTitles, and what the rows did since its last mark.
    private var shown: [ObjectIdentifier: (title: String, text: String)] = [:]
    private var changes: [ObjectIdentifier: Int] = [:]
    private var releases = 0
    private var changedDuringResize = 0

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
        if note(id, title: title, text: text) { releases += 1 }
        pump()
        return text
    }

    /// A row that goes away or gets a name of its own.
    func forget(_ row: AnyObject) {
        let id = ObjectIdentifier(row)
        entries[id] = nil
        shown[id] = nil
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
            shown[id] = nil
            board.forget(id)
        }
        while true {
            switch board.step() {
            case .wait:
                return
            case .change(let rows):
                var changed = false
                for (id, text) in rows {
                    if let title = shown[id]?.title { changed = note(id, title: title, text: text) || changed }
                    entries[id]?.apply(text)
                }
                if changed { releases += 1 }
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

    /// A row's text changed while its title stayed: one change for the readout.
    private func note(_ id: ObjectIdentifier, title: String, text: String) -> Bool {
        defer { shown[id] = (title, text) }
        guard let last = shown[id], last.title == title, last.text != text else { return false }
        changes[id, default: 0] += 1
        if board.resizing { changedDuringResize += 1 }
        return true
    }

    /// cra://debug?responsiveTitles=<label>: what the rows did since the last mark (changes, the most one row made,
    /// the times rows changed, changes while a resize ran), the rows that wait, whether a resize runs, and the fewest
    /// words of a short title shown now.
    func debugReadout(_ label: String) -> String {
        let short = shown.values.filter { $0.text != $0.title }.map { ResponsiveTitle.words($0.text) }
        return "responsive titles \(label): changes=\(changes.values.reduce(0, +)) most=\(changes.values.max() ?? 0) "
            + "releases=\(releases) duringResize=\(changedDuringResize) waiting=\(board.waiting) resizing=\(board.resizing ? 1 : 0) "
            + "shortest=\(short.min().map(String.init) ?? "-")"
    }

    func debugMark() {
        changes = [:]
        releases = 0
        changedDuringResize = 0
    }

    /// The model's shorter title, or nil when the Mac has no model or it fails. A test copy with the fake model
    /// (CRA_TIDY_FAKE_MODEL=1) answers 0.25 s later, about the Mac's model's median (265 ms), with the title's first
    /// words that fit the characters: at a narrow width that is one word, which leaves the row on its page title.
    static func ask(title: String, characters: Int) async -> String? {
        if TidyTabsService.fakeModel {
            try? await Task.sleep(for: .milliseconds(250))
            var words: [Substring] = []
            for w in title.split(separator: " ") where w.contains(where: { $0.isLetter || $0.isNumber }) {
                guard (words + [w]).joined(separator: " ").count <= characters else { break }
                words.append(w)
            }
            return words.joined(separator: " ")
        }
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
