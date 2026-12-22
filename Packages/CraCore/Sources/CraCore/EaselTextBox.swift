import Foundation

/// How big a text box on an Easel is, and what Return does in one (GitHub #580). Arc's easel text is
/// several lines that wrap inside the box (its export renders `white-space: pre-wrap`). Cra's box was
/// one line 240 pt wide whatever was typed: a longer text was cut off, and Return ended the typing.
/// Now the box widens with its longest line up to `textMaxWidth`, wraps past that, and grows down a
/// line at a time; Return starts a new line.
extension Easel {
    /// A new text box's width, and the narrowest one gets.
    public static let textMinWidth: Double = 240
    /// Past this a line wraps.
    public static let textMaxWidth: Double = 560
    /// Room the text field keeps around its text (its cell's insets and the caret).
    public static let textPadding: Double = 8

    /// One line of text at `size` points.
    public static func textLineHeight(size: Double) -> Double { (size * 1.45).rounded(.up) }

    /// The width for text whose longest line measures `longestLine` points unwrapped.
    public static func textWidth(longestLine: Double) -> Double {
        min(textMaxWidth, max(textMinWidth, (longestLine + textPadding).rounded(.up)))
    }

    /// The height for text at `size` points that takes `wrappedHeight` points laid out at its width;
    /// never less than one line.
    public static func textHeight(wrappedHeight: Double, size: Double) -> Double {
        max(textLineHeight(size: size), wrappedHeight.rounded(.up))
    }

    /// `frame` fitted to its text: the same top left, the width and height above.
    public static func fittedText(_ frame: Rect, longestLine: Double, size: Double, wrappedHeight: (Double) -> Double) -> Rect {
        let width = textWidth(longestLine: longestLine)
        return Rect(x: frame.x, y: frame.y, width: width, height: textHeight(wrappedHeight: wrappedHeight(width), size: size))
    }
}

/// An easel without a name. Its file, sidebar row and Library tile say "Untitled Easel"; the title box on the canvas is
/// empty and shows those words as a placeholder, so typing replaces them.
extension Easel {
    /// Whether nobody has named it (the words in English too: a file from before Cra's language was changed).
    public var isUntitled: Bool { title.isEmpty || title == L10n.tr("Untitled Easel") || title == L10n.key("Untitled Easel") }

    /// What the title box holds.
    public var typedTitle: String { isUntitled ? "" : title }

    /// The title field in its box `x`…`x + width`. With a name it fills the box and centres the text. Empty, it is as
    /// wide as the placeholder (`placeholderWidth`, with `inset` on both sides), in the middle of the box, and left-aligned:
    /// an empty centred field has its caret in the middle of the words, not in front of them.
    public static func titleField(x: Double, width: Double, placeholderWidth: Double, inset: Double, isEmpty: Bool) -> (x: Double, width: Double) {
        guard isEmpty else { return (x, width) }
        let fitted = min(width, placeholderWidth.rounded(.up) + inset * 2)
        return (x + (width - fitted) / 2, fitted)
    }
}

/// What a key that ends a line does while a text box on an Easel is being typed in (#580).
public enum EaselTextKey: Equatable, Sendable {
    /// A new line in the text.
    case newline
    /// Typing ends and the box stays picked.
    case finish
    /// The text field handles it as usual.
    case pass

    /// From the text system's command (`insertNewline:`, `cancelOperation:`, …).
    public init(command: String) {
        switch command {
        case "insertNewline:", "insertLineBreak:", "insertNewlineIgnoringFieldEditor:": self = .newline
        case "cancelOperation:": self = .finish
        default: self = .pass
        }
    }
}

/// Starting a text box: the Text tool's click, and a double-click on an empty spot with the Pointer tool, as Arc 1.178.2
/// does (#2244, checked live 21 Dec 2026). Either way the box is picked and ready to type, its left edge at the point
/// and centred on it from top to bottom.
extension Easel {
    /// What an empty text box says, as Arc's.
    public static let textPlaceholder = L10n.tr("Start typing to enter text")

    /// A new, empty text box at `p`.
    public static func newText(at p: Point) -> Item {
        Item(kind: .text("", size: 18), frame: .init(x: p.x, y: p.y - 12, width: textMinWidth, height: 26))
    }

    /// Whether a press starts a text box: the second click of a double-click, on no item, with the Pointer tool and
    /// without ⌘ or ⇧ (those pick). One click there starts a selection box; on an item a double-click edits or opens it.
    public static func startsText(clickCount: Int, tool: Tool, onItem: Bool, extending: Bool) -> Bool {
        tool == .pointer && clickCount == 2 && !onItem && !extending
    }
}
