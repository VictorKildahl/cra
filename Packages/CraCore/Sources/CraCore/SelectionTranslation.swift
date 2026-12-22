import CoreGraphics
import Foundation

/// Decisions for translating selected text on the Mac via macOS's native on-device translation
/// popover (SwiftUI `.translationPresentation`, macOS 14.4+). Nothing leaves the Mac.
public enum SelectionTranslation {
    /// The first macOS version whose public `.translationPresentation` modifier shows the system
    /// translation popover.
    public static let firstMacOS = (major: 14, minor: 4)

    /// Maximum preview length inside `Translate “…”` before truncating with an ellipsis.
    public static let maxMenuPreviewLength = 32

    /// Selections covering at least this fraction of the visible page width or height anchor the
    /// popover to the visible viewport instead of an edge of the selection.
    public static let maxEdgeAnchorCoverage: CGFloat = 0.8

    /// Default popover dimensions used when choosing which side of a selection has room.
    public static let defaultPopoverSize = CGSize(width: 340, height: 240)

    /// Size of the point anchor rect placed at the chosen edge of a selection.
    public static let pointAnchorSize: CGFloat = 1

    /// Which edge of the anchor the popover's arrow attaches to (maps 1:1 to SwiftUI `Edge`).
    public enum AnchorEdge: Equatable, Sendable {
        case top
        case bottom
        case leading
        case trailing
    }

    /// Where to place the popover host view in AppKit (bottom-left origin) coordinates.
    public struct PopoverAnchor: Equatable, Sendable {
        public var rect: CGRect
        public var edge: AnchorEdge

        public init(rect: CGRect, edge: AnchorEdge) {
            self.rect = rect
            self.edge = edge
        }
    }

    /// Whether the running macOS version supports `.translationPresentation`.
    public static func isSupported(macOSMajor: Int, macOSMinor: Int) -> Bool {
        macOSMajor > firstMacOS.major || (macOSMajor == firstMacOS.major && macOSMinor >= firstMacOS.minor)
    }

    /// Trimmed selection text, or nil when the selection is empty or whitespace-only.
    public static func trimmedText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Whether the page context menu should offer "Translate “…”" for the current selection.
    /// Password inputs, links, empty/whitespace selections, and non-translatable contexts are excluded.
    public static func canOffer(text: String, hasLink: Bool, isPassword: Bool, canTranslate: Bool,
                                macOSMajor: Int, macOSMinor: Int) -> Bool {
        isSupported(macOSMajor: macOSMajor, macOSMinor: macOSMinor)
            && !hasLink
            && !isPassword
            && canTranslate
            && trimmedText(text) != nil
    }

    /// Context menu title `Translate “<preview>”` with collapsed whitespace and clean truncation,
    /// or nil when the selection has no visible characters.
    public static func menuTitle(for text: String, maxPreviewLength: Int = maxMenuPreviewLength) -> String? {
        guard let trimmed = trimmedText(text) else { return nil }
        let collapsed = collapseWhitespace(trimmed)
        let preview = truncatePreview(collapsed, maxLength: max(1, maxPreviewLength))
        return "Translate \u{201C}\(preview)\u{201D}"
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
            return PopoverAnchor(rect: pointRect(centeredAt: center), edge: .top)
        }

        let leftSpace = clipped.minX - visibleBounds.minX
        let rightSpace = visibleBounds.maxX - clipped.maxX
        let topSpace = visibleBounds.maxY - clipped.maxY
        let bottomSpace = clipped.minY - visibleBounds.minY

        // In SwiftUI `.translationPresentation(arrowEdge:)`, the arrow edge is the side of the popover
        // touching the anchor: `.top` puts the popover below the anchor, `.bottom` puts it above,
        // `.leading` puts it to the right, `.trailing` puts it to the left.
        struct Candidate {
            let space: CGFloat
            let required: CGFloat
            let point: CGPoint
            let edge: AnchorEdge
            var fits: Bool { required <= 0 || space >= required }
        }

        let candidates: [Candidate] = [
            Candidate(space: bottomSpace, required: popoverSize.height,
                      point: CGPoint(x: clipped.midX, y: clipped.minY), edge: .top),
            Candidate(space: topSpace, required: popoverSize.height,
                      point: CGPoint(x: clipped.midX, y: clipped.maxY), edge: .bottom),
            Candidate(space: rightSpace, required: popoverSize.width,
                      point: CGPoint(x: clipped.maxX, y: clipped.midY), edge: .leading),
            Candidate(space: leftSpace, required: popoverSize.width,
                      point: CGPoint(x: clipped.minX, y: clipped.midY), edge: .trailing),
        ]

        let fitting = candidates.filter(\.fits)
        guard let best = (fitting.isEmpty ? candidates : fitting).max(by: { $0.space < $1.space }) else {
            let center = CGPoint(x: visibleBounds.midX, y: visibleBounds.midY)
            return PopoverAnchor(rect: pointRect(centeredAt: center), edge: .top)
        }
        return PopoverAnchor(rect: pointRect(centeredAt: best.point), edge: best.edge)
    }

    private static func pointRect(centeredAt point: CGPoint) -> CGRect {
        let half = pointAnchorSize / 2
        return CGRect(x: point.x - half, y: point.y - half, width: pointAnchorSize, height: pointAnchorSize)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var inSpace = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !inSpace {
                    result.append(" ")
                    inSpace = true
                }
            } else {
                result.unicodeScalars.append(scalar)
                inSpace = false
            }
        }
        return result
    }

    private static func truncatePreview(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let limit = maxLength - 1
        let prefix = String(text.prefix(limit))
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            let wordPrefix = String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespaces)
            if !wordPrefix.isEmpty {
                return wordPrefix + "\u{2026}"
            }
        }
        return prefix.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}
