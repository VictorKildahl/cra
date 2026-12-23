import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Responsive tab titles, after the Dia demo. When a tab's title does not fit its sidebar row, the Mac's own model writes
// a shorter title for about that width (ResponsiveTitleBoard decides what each row shows and when). Settings ▸ Max ▸
// Responsive tab titles turns it on, off by default; while it is off, or the Mac has no model, a row never calls in here
// (TabRowModel.responsiveTitle) and shows the cut title, as before. Answers stay in memory only, for this launch, at
// most ResponsiveTitle.answerLimit of them, and they all go when Settings ▸ Tabs ▸ Text size changes the row's font.
@MainActor
final class ResponsiveTitles {
    private static var instance: ResponsiveTitles?
    static var sharedIfInitialized: ResponsiveTitles? { instance }
    static var shared: ResponsiveTitles {
        if let instance { return instance }
        let created = ResponsiveTitles()
        instance = created
        return created
    }

    private struct Entry {
        weak var row: AnyObject?
        let apply: (String) -> Void
    }

    private var board = ResponsiveTitleBoard<ObjectIdentifier>(measure: { _ in 0 })
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var font: NSFont?
    private var pumping = false
    /// When a run waits for a title that changed to be still (ResponsiveTitleBoard's `.sleep`).
    private var wakeAt: Double?
    /// What each row showed last and the width it was measured for, for cra://debug?responsiveTitles and
    /// ?responsiveTitleRow, and what the rows did since its last mark.
    private var shown: [ObjectIdentifier: (title: String, text: String, width: Double)] = [:]
    private var changes: [ObjectIdentifier: Int] = [:]
    private var releases = 0
    private var changedDuringResize = 0

    /// The window whose live resize or sidebar drag runs: only its rows hold their titles.
    private weak var resizingWindow: NSWindow?

    private init() {
        // A live resize of a window holds the titles as a drag of the sidebar's edge does.
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willStartLiveResizeNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { ResponsiveTitles.shared.resizeBegan(note.object as? NSWindow) }
        }
        center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { ResponsiveTitles.shared.resizeEnded(note.object as? NSWindow) }
        }
    }

    /// A clock that only goes forward, for the wait a changed title keeps (ResponsiveTitleBoard).
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// What `row` shows for `title` of `page` in `width` points of `font`. `apply` sets the row's title when it changes
    /// later.
    func title(for title: String, page: String, width: CGFloat, font: NSFont, row: AnyObject,
               apply: @escaping (String) -> Void) -> String {
        if self.font != font {
            // Settings ▸ Tabs ▸ Text size: every row is rebuilt with the new font, and an answer for the old one may
            // not fit (ResponsiveTitle.Key holds no font).
            self.font = font
            board.fontChanged(measure: { Double(Self.width(of: $0, font: font)) })
        }
        let id = ObjectIdentifier(row)
        entries[id] = Entry(row: row, apply: apply)
        let text = board.show(id, title: title, page: page, width: Double(width), now: Self.now)
        if note(id, title: title, text: text, width: Double(width)) { releases += 1 }
        pump()
        return text
    }

    /// A row that goes away or gets a name of its own. A row view is kept and used again, and its key is its address,
    /// so a row that is let go takes its state with it: else a row made where it stood would show its short title.
    func forget(_ row: AnyObject) { drop(ObjectIdentifier(row)) }

    /// cra://debug?responsiveTitleRow: the width the row was last measured for (TabRowView.responsiveTitleReadout).
    func measuredWidth(of row: AnyObject) -> Double? { shown[ObjectIdentifier(row)]?.width }

    private func drop(_ id: ObjectIdentifier) {
        entries[id] = nil
        shown[id] = nil
        changes[id] = nil
        board.forget(id)
    }

    /// A drag of the sidebar's edge, or a live resize, began in `window`: its rows hold their titles, and another
    /// window's rows go on as usual. One pointer drags one window, so a second window that begins ends the first.
    func resizeBegan(_ window: NSWindow?) {
        guard let window else { return }
        if let open = resizingWindow, open !== window { resizeEnded(open) }
        resizingWindow = window
        board.resizeBegan { [weak window] id in
            guard let window else { return false }
            return MainActor.assumeIsolated { ResponsiveTitles.shared.rowView(id)?.window === window }
        }
    }

    /// The resize ended. A window that closed while its own resize ran gives none (`onEnd` reads a window that is
    /// already gone), and `resizing` would then hold for the rest of the launch: the resize that runs ends either way.
    /// Another window's end, while this one's resize runs, changes nothing.
    func resizeEnded(_ window: NSWindow?) {
        if let window, let open = resizingWindow, open !== window { return }
        guard resizingWindow != nil || board.resizing else { return }
        resizingWindow = nil
        board.resizeEnded(now: Self.now)
        pump()
    }

    private func rowView(_ id: ObjectIdentifier) -> NSView? { entries[id]?.row as? NSView }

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
        for (id, entry) in entries where entry.row == nil { drop(id) }
        while true {
            switch board.step(now: Self.now) {
            case .wait:
                return
            case .sleep(let until):
                // A title changed a moment ago: the board asks for it once it has been still that long. One run waits
                // at a time, for the first of them.
                if let waiting = wakeAt, waiting <= until { return }
                wakeAt = until
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, until - Self.now)) { [weak self] in
                    guard let self, wakeAt == until else { return }
                    wakeAt = nil
                    run()
                }
                return
            case .change(let rows):
                var changed = false
                for (id, text) in rows {
                    if let last = shown[id] { changed = note(id, title: last.title, text: text, width: last.width) || changed }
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
            CraLog.note("Responsive tab titles: model \(modelMs) ms, \(question.key.title.count) → "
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
    private func note(_ id: ObjectIdentifier, title: String, text: String, width: Double) -> Bool {
        defer { shown[id] = (title, text, width) }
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

/// Per-row responsive title state kept on TabRowView so rows with the feature off skip trailing-control layout and
/// never initialize ResponsiveTitles.shared on apply, layout, or retire.
@MainActor
struct ResponsiveTitleRow {
    private(set) var active = false

    mutating func refresh(enabled: Bool, title: String, page: String, font: NSFont, row: AnyObject,
                          width: () -> CGFloat, apply: @escaping (String) -> Void) {
        guard enabled else {
            guard active else { return }
            forget(row)
            apply(title)
            return
        }
        let available = width()
        guard available > 0 else {
            if active {
                forget(row)
                apply(title)
            }
            return
        }
        active = true
        let text = ResponsiveTitles.shared.title(for: title, page: page, width: available, font: font,
                                                 row: row, apply: apply)
        apply(text)
    }

    mutating func forget(_ row: AnyObject) {
        guard active else { return }
        active = false
        ResponsiveTitles.shared.forget(row)
    }
}
