import CoreGraphics
import Foundation

/// Decisions for translating selected text on the Mac via Apple's on-device `TranslationSession`
/// (macOS 15+) in Cra's own popover (#2131). Nothing leaves the Mac.
public enum SelectionTranslation {
    /// The first macOS version whose `TranslationSession` guarantees on-device translation.
    public static let firstMacOS = 15

    /// Maximum preview length (in extended grapheme clusters) inside `Translate “…”` before
    /// truncating with an ellipsis.
    public static let maxMenuPreviewLength = 32

    /// Selections covering at least this fraction of the visible page width or height anchor the
    /// popover to the visible viewport instead of an edge of the selection.
    public static let maxEdgeAnchorCoverage: CGFloat = 0.8

    /// Default popover dimensions used when choosing which side of a selection has room.
    public static let defaultPopoverSize = CGSize(width: 300, height: 140)

    /// Size of the point anchor rect placed at the chosen edge of a selection.
    public static let pointAnchorSize: CGFloat = 1

    /// Which side of the selection the popover opens on (maps 1:1 to AppKit `NSRectEdge`).
    public enum PopoverSide: String, Equatable, Sendable {
        case below
        case above
        case right
        case left
    }

    /// Where to place the popover anchor in AppKit (bottom-left origin) view coordinates.
    public struct PopoverAnchor: Equatable, Sendable {
        public var rect: CGRect
        public var side: PopoverSide

        public init(rect: CGRect, side: PopoverSide) {
            self.rect = rect
            self.side = side
        }
    }

    /// Whether the running macOS version supports on-device `TranslationSession`.
    public static func isSupported(macOS: Int) -> Bool {
        macOS >= firstMacOS
    }

    /// Trimmed selection text, or nil when the selection is empty or whitespace-only.
    public static func trimmedText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Whether the page context menu should offer "Translate “…”" for the current selection.
    /// Password inputs, links, empty/whitespace selections, and non-translatable contexts are excluded.
    public static func canOffer(text: String, hasLink: Bool, isPassword: Bool, canTranslate: Bool,
                                macOS: Int) -> Bool {
        isSupported(macOS: macOS)
            && !hasLink
            && !isPassword
            && canTranslate
            && trimmedText(text) != nil
    }

    /// Localized context menu title `Translate “<preview>”` with collapsed whitespace and
    /// grapheme-cluster-safe truncation (never splits an emoji), or nil when empty.
    public static func menuTitle(for text: String, maxPreviewLength: Int = maxMenuPreviewLength) -> String? {
        guard let trimmed = trimmedText(text) else { return nil }
        let collapsed = collapseWhitespace(trimmed)
        let preview = truncatePreview(collapsed, maxLength: max(1, maxPreviewLength))
        return L10n.tr("Translate “\(preview)”")
    }

    /// Single entry point for the engine's context menu hook: returns the localized item title when
    /// the menu should include "Translate “…”", or nil to omit it.
    public static func menuTitleIfOffered(text: String, hasLink: Bool, isPassword: Bool, canTranslate: Bool,
                                          macOS: Int) -> String? {
        guard canOffer(text: text, hasLink: hasLink, isPassword: isPassword, canTranslate: canTranslate,
                       macOS: macOS) else { return nil }
        return menuTitle(for: text)
    }

    /// Target language identifier (BCP 47) for on-device selection translation, taken from the
    /// Mac's preferred languages, defaulting to `"en"`.
    public static func targetLanguage(preferredLanguages: [String]) -> String {
        for raw in preferredLanguages {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let mapped = OnDeviceTranslation.appleLanguage(trimmed) { return mapped }
        }
        return "en"
    }

    /// What happens with a selection, once its language is known (or isn't). Apple's session fails without a source
    /// language, so text whose language can't be told is never sent to it.
    public enum Route: Equatable, Sendable {
        case translate(from: String)
        case alreadyIn(String)
        case unknownLanguage
    }

    /// `detected`: the text's language as the recognizer has it. Chinese is two languages here, told apart by script:
    /// Simplified to Traditional is a translation, British to American English is not.
    public static func route(detected: String?, target: String) -> Route {
        guard let detected, let from = OnDeviceTranslation.appleLanguage(detected) else { return .unknownLanguage }
        let source = Locale.Language(identifier: from), wanted = Locale.Language(identifier: target)
        guard source.languageCode == wanted.languageCode else { return .translate(from: from) }
        return source.languageCode == .chinese && source.script != wanted.script ? .translate(from: from) : .alreadyIn(from)
    }

    /// What the popover shows once the work is over.
    public enum Answer: Equatable, Sendable {
        case translated(String)
        case alreadyIn(String)
        case unknownLanguage
        case failed

        /// The line in place of a translation, the language named in `locale`; nil when there is a translation.
        public func note(locale: Locale = .current) -> String? {
            switch self {
            case .translated: nil
            case .alreadyIn(let code): L10n.tr("This text is already in \(locale.localizedString(forIdentifier: code) ?? code).")
            case .unknownLanguage: L10n.tr("Couldn\u{2019}t tell the text\u{2019}s language.")
            case .failed: L10n.tr("Couldn\u{2019}t translate selection.")
            }
        }
    }

    /// Whether a selection goes to Apple's translator at all. A pair Apple doesn't have, such as text already in the
    /// Mac's language, never gets as far as the system's download pop-up (#2393).
    public static func canTranslate(_ availability: OnDeviceTranslation.Availability?) -> Bool {
        availability != .unsupported
    }

    /// Converts a Chromium selection rect (top-left origin, page points) to AppKit coordinates
    /// (bottom-left origin) inside a view of `viewHeight`.
    public static func appKitRect(fromPageRect rect: CGRect, viewHeight: CGFloat) -> CGRect {
        guard rect.width > 0, rect.height > 0, viewHeight > 0 else { return .zero }
        return CGRect(x: rect.origin.x, y: viewHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Computes where to anchor the translation popover relative to `selection` (in AppKit bottom-left
    /// coordinates) inside `visibleBounds`. Returns nil when `visibleBounds` is empty.
    public static func anchor(selection: CGRect, in visibleBounds: CGRect,
                              popoverSize: CGSize = defaultPopoverSize) -> PopoverAnchor? {
        guard visibleBounds.width > 0, visibleBounds.height > 0 else { return nil }

        let clipped = selection.intersection(visibleBounds)
        let coversViewport = clipped.isNull || clipped.isEmpty
            || clipped.width >= visibleBounds.width * maxEdgeAnchorCoverage
            || clipped.height >= visibleBounds.height * maxEdgeAnchorCoverage
        if coversViewport {
            let center = CGPoint(x: visibleBounds.midX, y: visibleBounds.midY)
            return PopoverAnchor(rect: pointRect(centeredAt: center), side: .below)
        }

        let leftSpace = clipped.minX - visibleBounds.minX
        let rightSpace = visibleBounds.maxX - clipped.maxX
        let topSpace = visibleBounds.maxY - clipped.maxY
        let bottomSpace = clipped.minY - visibleBounds.minY

        struct Candidate {
            let space: CGFloat
            let required: CGFloat
            let point: CGPoint
            let side: PopoverSide
            var fits: Bool { required <= 0 || space >= required }
        }

        let candidates: [Candidate] = [
            Candidate(space: bottomSpace, required: popoverSize.height,
                      point: CGPoint(x: clipped.midX, y: clipped.minY), side: .below),
            Candidate(space: topSpace, required: popoverSize.height,
                      point: CGPoint(x: clipped.midX, y: clipped.maxY), side: .above),
            Candidate(space: rightSpace, required: popoverSize.width,
                      point: CGPoint(x: clipped.maxX, y: clipped.midY), side: .right),
            Candidate(space: leftSpace, required: popoverSize.width,
                      point: CGPoint(x: clipped.minX, y: clipped.midY), side: .left),
        ]

        let fitting = candidates.filter(\.fits)
        guard let best = (fitting.isEmpty ? candidates : fitting).max(by: { $0.space < $1.space }) else {
            let center = CGPoint(x: visibleBounds.midX, y: visibleBounds.midY)
            return PopoverAnchor(rect: pointRect(centeredAt: center), side: .below)
        }
        return PopoverAnchor(rect: pointRect(centeredAt: best.point), side: best.side)
    }

    private static func pointRect(centeredAt point: CGPoint) -> CGRect {
        let half = pointAnchorSize / 2
        return CGRect(x: point.x - half, y: point.y - half, width: pointAnchorSize, height: pointAnchorSize)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var inSpace = false
        for ch in text {
            if ch.isWhitespace || ch.isNewline {
                if !inSpace {
                    result.append(" ")
                    inSpace = true
                }
            } else {
                result.append(ch)
                inSpace = false
            }
        }
        return result
    }

    private static func truncatePreview(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let limit = maxLength - 1
        let prefix = String(text.prefix(limit))
        // Chinese, Japanese and Thai have no spaces to cut at: the preview ends after the last such character that isn't
        // followed by a cut word, or at the limit inside such text (#240).
        let next = text[text.index(text.startIndex, offsetBy: limit)]
        if next.isWhitespace || UnspacedScript.holds(next) { return prefix.trimmingCharacters(in: .whitespaces) + "\u{2026}" }
        if let last = prefix.lastIndex(where: UnspacedScript.holds), !prefix[last...].contains(" ") {
            return prefix[...last] + "\u{2026}"
        }
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            let wordPrefix = String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespaces)
            if !wordPrefix.isEmpty {
                return wordPrefix + "\u{2026}"
            }
        }
        return prefix.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}
