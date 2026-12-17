import Foundation

/// Whether a space's own picture is drawn like a symbol, in the theme's ink (Space.iconImageTinted), not in Arc. A picture of
/// one colour (a logo drawn in black, say) is tinted by default when picked; one of several colours keeps them.
public enum SpaceIconTint {
    /// Pixels at least this opaque count; softer ones are the edges' antialiasing.
    static let minimumAlpha: UInt8 = 26
    /// Unpremultiplied channels this far apart (of 255) are still the same colour.
    static let tolerance = 24

    /// `rgba`: 8-bit RGBA pixels, premultiplied. True when the picture has opaque pixels and they share one colour.
    public static func isOneColor(rgba: [UInt8]) -> Bool {
        var first: (Int, Int, Int)?
        var i = 0
        while i + 3 < rgba.count {
            let a = Int(rgba[i + 3])
            if a >= Int(minimumAlpha) {
                let c = (Int(rgba[i]) * 255 / a, Int(rgba[i + 1]) * 255 / a, Int(rgba[i + 2]) * 255 / a)
                if let f = first {
                    if abs(c.0 - f.0) > tolerance || abs(c.1 - f.1) > tolerance || abs(c.2 - f.2) > tolerance { return false }
                } else {
                    first = c
                }
            }
            i += 4
        }
        return first != nil
    }
}
