import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Prototype: responsive tab titles, after the Dia demo. When a tab's title does not fit its
// sidebar row, the Mac's own model writes a shorter title for about that width. The row shows the
// cut title until the answer comes, then swaps. No setting turns it on or off, so that it can be
// tried as it is; a Mac with no model shows the cut title, as before. Not a feature for upstream.
@MainActor
final class ResponsiveTitles {
    static let shared = ResponsiveTitles()

    /// A title is asked for once per width class, this many points wide.
    static let classWidth: CGFloat = 16
    /// A row with room for fewer characters than this keeps the cut title.
    static let fewestCharacters = 8

    struct Key: Hashable {
        let title: String
        let widthClass: Int
    }

    private struct Wait {
        let key: Key
        let asked: Date
        let done: () -> Void
    }

    /// The model's answers. The title itself means no shorter title: that key is not asked again.
    private var answers: [Key: String] = [:]
    /// The key each row waits for. A row that asks for another key gives up its old wait.
    private var waiting: [ObjectIdentifier: Wait] = [:]
    /// Keys in the order rows first asked for them, with the character budget and the font of each.
    private var queue: [(key: Key, characters: Int, font: NSFont)] = []
    private var working = false
    /// The model said it is not available: no more questions until the next launch.
    private var unavailable = false

    /// What a row shows for `title` in `width` points of `font`. The title itself when it fits. The
    /// shorter title the row shows now (`shown`) while it fits and the row has not grown by more than
    /// one width class, so a small resize does not swap it. Else an answer already written for this
    /// width class, or, while the model works, `shown` when it fits and the title, cut by the label,
    /// when it does not. `changed` runs once when the answer for this row comes.
    func title(for title: String, width: CGFloat, font: NSFont, shown: String?, row: AnyObject,
               changed: @escaping () -> Void) -> String {
        let id = ObjectIdentifier(row)
        if Self.width(of: title, font: font) <= width { waiting[id] = nil; return title }
        let key = Key(title: title, widthClass: Int(width / Self.classWidth))
        var keep: String?
        if let shown, Self.width(of: shown, font: font) <= width {
            let made = answers.filter { $0.key.title == title && $0.value == shown }.map(\.key.widthClass).max() ?? key.widthClass
            if key.widthClass <= made + 1 { waiting[id] = nil; return shown }
            keep = shown
        }
        let fallback = keep ?? title
        if let answer = answers[key] { waiting[id] = nil; return answer == title ? fallback : answer }
        if unavailable || waiting[id]?.key == key { return fallback }
        let characters = Self.characters(of: title, fitting: CGFloat(key.widthClass) * Self.classWidth, font: font)
        guard characters >= Self.fewestCharacters else { waiting[id] = nil; return fallback }
        waiting[id] = Wait(key: key, asked: Date(), done: changed)
        if !queue.contains(where: { $0.key == key }) { queue.append((key, characters, font)) }
        pump()
        return fallback
    }

    /// A row that goes away or gets a name of its own stops waiting.
    func forget(_ row: AnyObject) {
        waiting[ObjectIdentifier(row)] = nil
    }

    /// One question at a time, oldest first, and only for keys a row still waits for.
    private func pump() {
        guard !working else { return }
        let wanted = Set(waiting.values.map(\.key))
        queue.removeAll { !wanted.contains($0.key) || answers[$0.key] != nil }
        guard let next = queue.first else { return }
        working = true
        Task { @MainActor in
            let start = Date()
            let raw = await Self.ask(title: next.key.title, characters: next.characters)
            let modelMs = Int(Date().timeIntervalSince(start) * 1000)
            if raw == nil, !Self.modelAvailable { unavailable = true }
            // An answer wider than its class would be cut too: the row keeps the cut title instead.
            let room = CGFloat(next.key.widthClass + 1) * Self.classWidth
            let cleaned = Self.clean(raw, title: next.key.title)
            let tooWide = cleaned.map { Self.width(of: $0, font: next.font) > room } ?? false
            let answer = tooWide ? next.key.title : cleaned ?? next.key.title
            answers[next.key] = answer
            let rows = waiting.filter { $0.value.key == next.key }
            let waitedMs = rows.values.map { Int(Date().timeIntervalSince($0.asked) * 1000) }.max() ?? 0
            for (id, _) in rows { waiting[id] = nil }
            CraLog.note("Responsive tab titles (prototype): model \(modelMs) ms, row waited \(waitedMs) ms, "
                + "\(next.key.title.count) → \(answer.count) characters for \(next.characters), "
                + "class \(next.key.widthClass), \(answer != next.key.title ? "swapped" : tooWide ? "kept, too wide" : "kept"), "
                + "\(queue.count - 1) queued")
            working = false
            rows.values.forEach { $0.done() }
            pump()
        }
    }

    static var modelAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    static let instructions = """
        You shorten the titles of browser tabs so that they fit a narrow sidebar. Keep the words that \
        tell this page apart from other pages: the subject first, the site name only if there is room. \
        Drop separators, filler words and a repeated site name. Keep the language of the title. Answer \
        with the shorter title only: no quotes, no explanation.
        """

    /// The model keeps a word limit better than a character limit, so the prompt gives both.
    static func prompt(title: String, characters: Int) -> String {
        let words = max(1, characters / 7)
        return "Title: \(title)\nWrite it in at most \(words) \(words == 1 ? "word" : "words") and at most \(characters) characters."
    }

    /// The model's shorter title, or nil when the Mac has no model or it fails.
    static func ask(title: String, characters: Int) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard modelAvailable else { return nil }
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            let session = LanguageModelSession(model: model, instructions: instructions)
            do {
                let response = try await session.respond(to: prompt(title: title, characters: characters),
                                                         options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 48))
                return response.content
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    /// The answer's first line without quotes, when it is shorter than the title.
    static func clean(_ raw: String?, title: String) -> String? {
        guard let raw else { return nil }
        let line = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("title:") { text = String(text.dropFirst(6)) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’").union(.whitespaces))
        guard !text.isEmpty, text.count < title.count else { return nil }
        return text
    }

    static func width(of text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// How many characters of `title` fit in `width`.
    static func characters(of title: String, fitting width: CGFloat, font: NSFont) -> Int {
        var low = 0, high = title.count
        while low < high {
            let mid = (low + high + 1) / 2
            if Self.width(of: String(title.prefix(mid)), font: font) <= width { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
