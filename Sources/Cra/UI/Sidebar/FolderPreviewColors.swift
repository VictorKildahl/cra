import AppKit

/// The folder card keeps its translucent HUD shade in Dark and uses the light preview card palette in Light.
enum FolderPreviewColors {
    private static let light = FavoritePreviewTones(dark: false)

    static let shade = color(light.fill, dark: NSColor(white: 17 / 255, alpha: 0.77))
    static let edge = color(light.edge, dark: NSColor(white: 0.23, alpha: 1))
    static let title = color(light.text, dark: NSColor(white: 1, alpha: 0.83))
    static let secondary = color(light.secondary, dark: NSColor(white: 1, alpha: 0.55))
    static let rowFill = color(light.hover, dark: NSColor(white: 1, alpha: 0.078))
    static let hairline = color(light.line, dark: NSColor(white: 1, alpha: 0.13))

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private static func color(_ ink: FavoritePreviewTones.Ink, dark: NSColor) -> NSColor {
        let lightColor = NSColor(ink.rgb, alpha: ink.alpha)
        return NSColor(name: nil) { isDark($0) ? dark : lightColor }
    }
}
