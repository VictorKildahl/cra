import CoreGraphics

/// The card a tab shows once its page's process ended by itself, as Arc's SadTabHostView (1.178.2, #2360): a sad face and
/// "Tab crashed. Maybe reload the page?" in the middle, the error code in the corner. Points, measured on Arc's window.
public enum CrashedPage {
    /// The line under the face, "reload" underlined and the only part that takes a click.
    public static var line: (before: String, link: String, after: String) {
        let around = around(L10n.tr("Tab crashed. Maybe \(L10nSlots.at(0)) the page?"))
        return (around.before, L10n.tr("reload"), around.after)
    }

    /// The sentence's text before and after its link, which a translation puts where its grammar wants it.
    static func around(_ sentence: String) -> (before: String, after: String) {
        var out = (before: "", after: ""), passed = false
        for part in L10nSlots.parts(sentence) {
            switch part {
            case .slot: passed = true
            case .text(let text): if passed { out.after += text } else { out.before += text }
            }
        }
        return out
    }
    /// Arc's image, the gap from it to the line, and the height of the block they make, which is what sits in the middle.
    public static let face = CGSize(width: 96, height: 103)
    public static let gap: CGFloat = 59.5
    public static let block: CGFloat = 181
    public static let fontSize: CGFloat = 13
    /// The error code's distance from the card's right and bottom edges: where its last digit's own width ends (the ink
    /// ends half a point before, at Arc's 21.5).
    public static let codeInset = CGSize(width: 21, height: 20)
    /// What a label leaves empty on each side of its text; without room for it the last character is cut.
    public static let labelMargin: CGFloat = 2
    /// The card and what is on it, as Arc paints them: #222222, and white at 30 % over it.
    public static let ground: CGFloat = 0x22 / 255
    public static let ink: CGFloat = 0x65 / 255

    /// `ended` is how the engine says the process went. A page Chromium ended itself (a tab put to sleep, "normal exit")
    /// loads again when it is shown, so it gets no card.
    public static func shows(ended: String) -> Bool { !ended.isEmpty && ended != "normal exit" }

    /// The corner's text: the process's exit code, or the signal that ended it.
    public static func codeText(_ code: Int) -> String { L10n.tr("Error code: \(String(code))") }

    /// The error code's label in a card of `size`, y down, for a text measured `text` wide and a label `text` high.
    public static func codeFrame(card size: CGSize, text: CGSize) -> CGRect {
        let width = text.width.rounded(.up) + 2 * labelMargin
        return CGRect(x: size.width - codeInset.width + labelMargin - width, y: size.height - codeInset.height - text.height,
                      width: width, height: text.height)
    }

    /// Where the face and the line go in a card of `size`, y down: both together in the middle, on whole pixels of a screen of
    /// `scale`. A card too low for both keeps the line, which has the way out, and drops the face.
    public static func layout(card size: CGSize, line: CGSize, scale: CGFloat) -> (face: CGRect?, line: CGRect) {
        func onPixel(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        func centred(_ s: CGSize, y: CGFloat) -> CGRect {
            CGRect(x: onPixel((size.width - s.width) / 2), y: onPixel(y), width: s.width, height: s.height)
        }
        guard size.height >= block + 2 * (codeInset.height + line.height) else { return (nil, centred(line, y: (size.height - line.height) / 2)) }
        let top = (size.height - block) / 2
        return (centred(face, y: top), centred(line, y: top + face.height + gap))
    }
}
