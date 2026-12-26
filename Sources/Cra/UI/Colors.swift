import AppKit
import SwiftUI

extension Color {
    init(hex: String) {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1) }
}

extension NSColor {
    convenience init(hex: String) {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    convenience init(_ c: RGB, alpha: CGFloat = 1) {
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    /// A color held as Display P3 numbers (GroupColor), drawn as Display P3, where some lie outside sRGB.
    convenience init(displayP3 c: RGB, alpha: CGFloat = 1) {
        self.init(displayP3Red: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    /// The color as Display P3 numbers, as GroupColor holds them; nil for one with no such form, such as a pattern.
    var displayP3: RGB? {
        usingColorSpace(.displayP3).map { RGB(Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)) }
    }
}
