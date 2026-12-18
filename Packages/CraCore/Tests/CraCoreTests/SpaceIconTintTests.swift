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

    @Test func anotherPictureClearsTheTint() throws {
        var space = Space(id: UUID(), title: "S", emoji: "", theme: SpaceTheme(colors: ["#D1D1D6"], intensity: 0, noise: 0, appearance: "light"), favoritesContainerID: UUID(), pinnedContainerID: UUID(),
                          todayContainerID: UUID(), createdAt: Date())
        space.icon = SpaceIcon.image(Data([1]))
        space.iconImageTinted = true
        #expect(space.tintsIconImage)
        let saved = try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(space))
        #expect(saved.tintsIconImage)
        space.icon = SpaceIcon.image(Data([2]))
        #expect(!space.tintsIconImage)
        space.iconImageTinted = true
        space.icon = SpaceIcon.symbol("star")
        #expect(!space.tintsIconImage)
    }
}
