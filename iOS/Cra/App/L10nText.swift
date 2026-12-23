import CraCore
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
