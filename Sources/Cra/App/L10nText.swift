import AppKit
import SwiftUI

extension Text {
    /// A sentence of Cra's own with views in it: `slots[n]` where it has `L10nSlots.at(n)` (Discussion #240).
    init(_ sentence: String, slots: [Text]) {
        self = L10nSlots.parts(sentence).reduce(Text(verbatim: "")) { text, part in
            switch part {
            case .text(let words): text + Text(verbatim: words)
            case .slot(let index): slots.indices.contains(index) ? text + slots[index] : text
            }
        }
    }
}

extension NSAttributedString {
    /// A sentence of Cra's own with styled pieces in it (a bold name, an icon): `slots[n]` where it has
    /// `L10nSlots.at(n)`, the rest in `attributes` (#2389).
    convenience init(l10n sentence: String, attributes: [NSAttributedString.Key: Any], slots: [NSAttributedString]) {
        let out = NSMutableAttributedString()
        for part in L10nSlots.parts(sentence) {
            switch part {
            case .text(let words): out.append(NSAttributedString(string: words, attributes: attributes))
            case .slot(let index): if slots.indices.contains(index) { out.append(slots[index]) }
            }
        }
        self.init(attributedString: out)
    }
}
