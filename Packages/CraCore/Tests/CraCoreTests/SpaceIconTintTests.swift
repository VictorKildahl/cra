import CoreGraphics
import CraCore
import Foundation
import Testing

/// A space's own picture can take the theme's ink.
struct SpaceIconTintTests {
    private func px(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> [UInt8] {
        // Premultiplied, as a bitmap holds it.
        [UInt8(Int(r) * Int(a) / 255), UInt8(Int(g) * Int(a) / 255), UInt8(Int(b) * Int(a) / 255), a]
    }

    @Test func aOneColourPictureWithSoftEdgesIsOneColour() {
        let logo = px(200, 30, 30, 255) + px(200, 30, 30, 120) + px(0, 0, 0, 0) + px(255, 255, 255, 10)
        #expect(SpaceIconTint.isOneColor(rgba: logo))
        #expect(!SpaceIconTint.isOneColor(rgba: px(200, 30, 30, 255) + px(30, 30, 200, 255)))
        #expect(!SpaceIconTint.isOneColor(rgba: px(0, 0, 0, 0)))
    }

    private func space() -> Space {
        Space(id: UUID(), title: "S", emoji: "", theme: SpaceTheme(colors: ["#D1D1D6"], intensity: 0, noise: 0, appearance: "light"), favoritesContainerID: UUID(), pinnedContainerID: UUID(),
              todayContainerID: UUID(), createdAt: Date())
    }

    /// Every space picture takes the theme's ink when its space is closed (or in menus/lists) and shows its own colours
    /// when open; a space without a picture never tints.
    @Test func everySpacePictureTintsOnlyWhenClosed() throws {
        var space = space()
        #expect(!space.tintsIconImage && !space.tintsIconImage(open: false) && !space.tintsIconImage(open: true))
        space.icon = SpaceIcon.image(Data([1]))
        #expect(space.tintsIconImage && space.tintsIconImage(open: false) && !space.tintsIconImage(open: true))
        let saved = try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space))
        #expect(saved.tintsIconImage && !saved.tintsIconImage(open: true))
        space.icon = SpaceIcon.symbol("star")
        #expect(!space.tintsIconImage)
    }

    /// Only a change of style on the same picture fades (multicolour duotone <-> full colour); a one-colour template
    /// staying a template, a new picture, or the first is drawn at once.
    @Test func onlyTheSamePictureChangingInkCrossfades() {
        let duotone = SpaceIconTint.Drawn(data: Data([1]), style: .duotone)
        let own = SpaceIconTint.Drawn(data: Data([1]), style: .ownColors)
        let template = SpaceIconTint.Drawn(data: Data([1]), style: .template)
        #expect(SpaceIconTint.crossfades(from: duotone, to: own) && SpaceIconTint.crossfades(from: own, to: duotone))
        #expect(!SpaceIconTint.crossfades(from: template, to: template))
        #expect(!SpaceIconTint.crossfades(from: duotone, to: SpaceIconTint.Drawn(data: Data([2]), style: .ownColors)))
        #expect(!SpaceIconTint.crossfades(from: nil, to: own) && !SpaceIconTint.crossfades(from: own, to: nil))
        #expect(!SpaceIconTint.crossfades(from: own, to: own))
    }

    /// Optical size normalization: trims transparent margins, measures fill density, and scales solid shapes down
    /// relative to sparse line glyphs; AppSettings.normalizeSpaceIconSize defaults to false and round-trips.
    @Test func opticalSpaceIconSizeNormalization() throws {
        // 10×10 canvas with a 4×4 solid opaque square in the middle (transparent margin all around).
        var solid = [UInt8](repeating: 0, count: 10 * 10 * 4)
        for y in 3..<7 {
            for x in 3..<7 {
                let i = (y * 10 + x) * 4
                solid[i] = 255; solid[i + 1] = 255; solid[i + 2] = 255; solid[i + 3] = 255
            }
        }
        let solidMetrics = try #require(SpaceIconSize.contentMetrics(rgba: solid, width: 10, height: 10))
        #expect(solidMetrics.bounds == CGRect(x: 3, y: 3, width: 4, height: 4))
        #expect(solidMetrics.fillRatio > 0.99)

        // 10×10 canvas with a thin vertical 1×8 stroke (sparse glyph).
        var sparse = [UInt8](repeating: 0, count: 10 * 10 * 4)
        for y in 1..<9 {
            let i = (y * 10 + 5) * 4
            sparse[i] = 255; sparse[i + 1] = 255; sparse[i + 2] = 255; sparse[i + 3] = 255
        }
        let sparseMetrics = try #require(SpaceIconSize.contentMetrics(rgba: sparse, width: 10, height: 10))
        #expect(sparseMetrics.bounds == CGRect(x: 5, y: 1, width: 1, height: 8))
        #expect(sparseMetrics.fillRatio < 0.20)

        // Transparent image yields nil.
        #expect(SpaceIconSize.contentMetrics(rgba: [UInt8](repeating: 0, count: 4 * 4 * 4), width: 4, height: 4) == nil)

        // Sparse stays full scale (1.0), solid square is optically dampened (~0.76).
        let sparseScale = SpaceIconSize.opticalScale(fillRatio: sparseMetrics.fillRatio)
        let solidScale = SpaceIconSize.opticalScale(fillRatio: solidMetrics.fillRatio)
        #expect(sparseScale == 1.0)
        #expect(solidScale < 0.80 && solidScale > 0.70)

        // Fitted rect centres the solid square smaller than the sparse stroke's height.
        let solidRect = SpaceIconSize.fittedRect(contentSize: solidMetrics.bounds.size, inCanvas: 100, fillRatio: solidMetrics.fillRatio)
        let sparseRect = SpaceIconSize.fittedRect(contentSize: sparseMetrics.bounds.size, inCanvas: 100, fillRatio: sparseMetrics.fillRatio)
        #expect(solidRect.width < sparseRect.height)
        #expect(abs(solidRect.midX - 50) < 0.01 && abs(solidRect.midY - 50) < 0.01)

        // Emoji font sizing makes a solid square emoji smaller than a sparse emoji at the same target box.
        let solidEmoji = SpaceIconSize.emojiFontSize(target: 14, sampleFontSize: 32,
                                                     metrics: SpaceIconSize.ContentMetrics(bounds: CGRect(x: 16, y: 16, width: 32, height: 32), fillRatio: 0.95))
        let sparseEmoji = SpaceIconSize.emojiFontSize(target: 14, sampleFontSize: 32,
                                                      metrics: SpaceIconSize.ContentMetrics(bounds: CGRect(x: 16, y: 16, width: 32, height: 32), fillRatio: 0.25))
        #expect(solidEmoji < sparseEmoji)
        #expect(SpaceIconSize.dockTarget(cellWidth: SpaceDock.cellWidth) == 14)

        // AppSettings defaults to false, loads false from older files, and round-trips true.
        var settings = AppSettings()
        #expect(!settings.normalizeSpaceIconSize)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.normalizeSpaceIconSize)
        settings.normalizeSpaceIconSize = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.normalizeSpaceIconSize)
    }

    /// Template vs duotone decision (one-colour stays template open or closed; multicolour is own colours when open
    /// and duotone when closed) and appearance-reversed duotone pixel mapping (e.g. a red/white flag).
    @Test func multicolourTintedPicturesUseDuotoneReversedByAppearance() {
        #expect(SpaceIconTint.style(open: true, isOneColor: true) == .template)
        #expect(SpaceIconTint.style(open: false, isOneColor: true) == .template)
        #expect(SpaceIconTint.style(open: true, isOneColor: false) == .ownColors)
        #expect(SpaceIconTint.style(open: false, isOneColor: false) == .duotone)

        // Light mode: dark end gets full ink (1.0), light end gets faint ink. Dark mode reverses.
        #expect(SpaceIconTint.duotoneStrength(tone: 0, dark: false) == 1.0)
        #expect(SpaceIconTint.duotoneStrength(tone: 1, dark: false) == SpaceIconTint.duotoneMinStrength)
        #expect(SpaceIconTint.duotoneStrength(tone: 1, dark: true) == 1.0)
        #expect(SpaceIconTint.duotoneStrength(tone: 0, dark: true) == SpaceIconTint.duotoneMinStrength)

        // Austrian flag sample: dark red band, white band, transparent pixel.
        let flag = px(216, 0, 39, 255) + px(255, 255, 255, 255) + px(0, 0, 0, 0)
        let light = SpaceIconTint.duotoneRGBA(rgba: flag, ink: (0, 0, 0, 255), dark: false)
        // Light mode: red pixel (index 0) is darker -> full black ink; white pixel (index 1) -> faint ink; transparent stays 0.
        #expect(light[3] == 255)
        #expect(light[7] < 110 && light[7] > 60)
        #expect(light[11] == 0)

        let dark = SpaceIconTint.duotoneRGBA(rgba: flag, ink: (255, 255, 255, 255), dark: true)
        // Dark mode: white pixel (index 1) is brighter -> full white ink; red pixel (index 0) -> faint white ink.
        #expect(dark[7] == 255 && dark[4] == 255)
        #expect(dark[3] < 110 && dark[3] > 60)
        #expect(dark[11] == 0)
    }
}
