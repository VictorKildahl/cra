import CraCore
import Testing

struct AppIconCompositionTests {
    /// The icon id is saved in the user's defaults and names the icon's picture and bundle, so the five icons that
    /// shipped before marks and backgrounds were picked apart keep the ids they had: someone who picked Midnight
    /// still has Midnight.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func theIconsThatShippedKeepTheirIDs() {
        #expect(AppIconComposition.id(mark: "segments", background: "sand") == "segments")
        #expect(AppIconComposition.id(mark: "original", background: "silver") == "original")
        #expect(AppIconComposition.id(mark: "segments", background: "midnight") == "midnight")
        #expect(AppIconComposition.id(mark: "mono", background: "blue") == "mono")
        #expect(AppIconComposition.id(mark: "violet", background: "violet") == "violet")
    }

    /// Every mark goes with every background: 36 icons, none sharing an id, listed a mark at a time.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func everyMarkGoesWithEveryBackground() {
        #expect(AppIconComposition.marks.map(\.id) == ["segments", "original", "mono", "violet"])
        #expect(AppIconComposition.backgrounds.map(\.id) == ["auto", "sand", "silver", "midnight", "blue", "violet", "forest", "amber", "coral"])
        #expect(AppIconComposition.ids.count == 36)
        #expect(Set(AppIconComposition.ids).count == 36)
        #expect(Array(AppIconComposition.ids.prefix(11)) == [
            "segments-auto", "segments", "segments-silver", "midnight", "segments-blue", "segments-violet", "segments-forest",
            "segments-amber", "segments-coral", "original-auto", "original-sand",
        ])
        #expect(AppIconComposition.ids.contains("mono-midnight"))
        #expect(AppIconComposition.ids.contains("violet-silver"))
    }

    /// The names Settings ▸ Icon shows for the marks and the backgrounds.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func partsHaveDisplayNames() {
        #expect(AppIconComposition.marks.map(\.name) == ["Segments", "Original", "Mono", "Violet"])
        #expect(AppIconComposition.backgrounds.map(\.name) == ["Auto", "Sand", "Silver", "Midnight", "Blue", "Violet", "Forest", "Amber", "Coral"])
    }

    /// The saved id finds its mark and background again, so Settings shows what was picked, for every pair.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func idsAndPartsRoundTrip() {
        for mark in AppIconComposition.marks {
            for background in AppIconComposition.backgrounds {
                let id = AppIconComposition.id(mark: mark.id, background: background.id)
                #expect(id != nil, "\(mark.id) on \(background.id)")
                guard let id, let parts = AppIconComposition.parts(of: id) else { continue }
                #expect(parts.mark == mark.id, "\(id)")
                #expect(parts.background == background.id, "\(id)")
                #expect(AppIconComposition.ids.contains(id), "\(id)")
            }
        }
        #expect(AppIconComposition.id(mark: "nope", background: "sand") == nil)
        #expect(AppIconComposition.id(mark: "segments", background: "nope") == nil)
    }

    /// A ready-made icon, the user's own and anything unknown have no mark and no background, so Settings selects
    /// neither a mark nor a background for them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func readyMadeAndUnknownIconsAreNotComposed() {
        for id in ["candy", "custom", "fluted-glass", "", "segments-nope", "nope-sand", "sand"] {
            #expect(AppIconComposition.parts(of: id) == nil, "\(id)")
            #expect(AppIconComposition.name(of: id) == nil, "\(id)")
        }
    }

    /// Picking a mark keeps the background of the icon in use: Mono picked on Midnight is Mono on Midnight.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func pickingAMarkKeepsTheBackground() {
        #expect(AppIconComposition.picking(mark: "mono", from: "midnight") == "mono-midnight")
        #expect(AppIconComposition.picking(mark: "original", from: "segments") == "original-sand")
        #expect(AppIconComposition.picking(mark: "segments", from: "mono-midnight") == "midnight")
        #expect(AppIconComposition.picking(mark: "violet", from: "violet") == "violet")
    }

    /// Picking a mark from a ready-made icon or the user's own puts it on its own background, the look it had when it
    /// shipped. An unknown mark picks nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func pickingAMarkFromAReadyMadeIconUsesItsHomeBackground() {
        #expect(AppIconComposition.picking(mark: "segments", from: "candy") == "segments")
        #expect(AppIconComposition.picking(mark: "original", from: "custom") == "original")
        #expect(AppIconComposition.picking(mark: "mono", from: "fluted-glass") == "mono")
        #expect(AppIconComposition.picking(mark: "violet", from: "") == "violet")
        #expect(AppIconComposition.picking(mark: "nope", from: "midnight") == nil)
        #expect(AppIconComposition.picking(mark: "nope", from: "candy") == nil)
    }

    /// Picking a background keeps the mark of the icon in use: Blue picked on Original is Original on Blue.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func pickingABackgroundKeepsTheMark() {
        #expect(AppIconComposition.picking(background: "blue", from: "original") == "original-blue")
        #expect(AppIconComposition.picking(background: "sand", from: "mono") == "mono-sand")
        #expect(AppIconComposition.picking(background: "midnight", from: "segments") == "midnight")
        #expect(AppIconComposition.picking(background: "violet", from: "violet-silver") == "violet")
    }

    /// Picking a background from a ready-made icon or the user's own puts the Segments mark on it, the mark Cra ships
    /// with. An unknown background picks nothing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func pickingABackgroundFromAReadyMadeIconUsesSegments() {
        #expect(AppIconComposition.picking(background: "sand", from: "candy") == "segments")
        #expect(AppIconComposition.picking(background: "midnight", from: "custom") == "midnight")
        #expect(AppIconComposition.picking(background: "blue", from: "") == "segments-blue")
        #expect(AppIconComposition.picking(background: "nope", from: "original") == nil)
        #expect(AppIconComposition.picking(background: "nope", from: "candy") == nil)
    }

    /// Settings ▸ Icon's names stayed in English in every language.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2504"))
    func theNamesAreInCrasLanguage() {
        let turkish = L10nCatalog(language: "tr", strings: [
            "Original": "Özgün", "Sand": "Kum", "Midnight": "Gece Yarısı", "%@ on %@": "%2$@ üzerinde %1$@",
        ])
        L10n.using(turkish) {
            #expect(AppIconComposition.name(of: "midnight") == "Gece Yarısı")
            #expect(AppIconComposition.name(of: "original-sand") == "Kum üzerinde Özgün")
            #expect(AppIconComposition.backgroundTiles(current: "segments").map(\.part.name).contains("Kum"))
        }
        #expect(AppIconComposition.name(of: "original-sand") == "Original on Sand")
    }

    /// The icons that shipped keep their names; the rest are named by their mark and background.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func composedIconsHaveNames() {
        #expect(AppIconComposition.name(of: "segments") == "Segments")
        #expect(AppIconComposition.name(of: "original") == "Original")
        #expect(AppIconComposition.name(of: "midnight") == "Midnight")
        #expect(AppIconComposition.name(of: "mono") == "Mono")
        #expect(AppIconComposition.name(of: "violet") == "Violet")
        #expect(AppIconComposition.name(of: "original-sand") == "Original on Sand")
        #expect(AppIconComposition.name(of: "mono-midnight") == "Mono on Midnight")
        #expect(AppIconComposition.name(of: "segments-blue") == "Segments on Blue")
        for id in AppIconComposition.ids {
            #expect(AppIconComposition.name(of: id) != nil, "\(id)")
        }
    }

    /// The background each mark shipped on.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func eachMarkHasAHomeBackground() {
        #expect(AppIconComposition.homeBackground(of: "segments") == "sand")
        #expect(AppIconComposition.homeBackground(of: "original") == "silver")
        #expect(AppIconComposition.homeBackground(of: "mono") == "blue")
        #expect(AppIconComposition.homeBackground(of: "violet") == "violet")
        #expect(AppIconComposition.homeBackground(of: "nope") == nil)
        for mark in AppIconComposition.marks {
            #expect(AppIconComposition.homeBackground(of: mark.id) != nil, "\(mark.id)")
        }
    }

    /// Settings ▸ Icon's rows for a composed icon: each mark on the background in use and the mark in use on each
    /// background, the parts of the icon in use selected, one in each row.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func tilesShowEachPartWithTheOtherInUse() {
        let marks = AppIconComposition.markTiles(current: "mono-midnight")
        #expect(marks.map(\.part.id) == ["segments", "original", "mono", "violet"])
        #expect(marks.map(\.id) == ["midnight", "original-midnight", "mono-midnight", "violet-midnight"])
        #expect(marks.map(\.selected) == [false, false, true, false])
        let backgrounds = AppIconComposition.backgroundTiles(current: "mono-midnight")
        #expect(backgrounds.map(\.part.id) == ["auto", "sand", "silver", "midnight", "blue", "violet", "forest", "amber", "coral"])
        #expect(backgrounds.map(\.id) == ["mono-auto", "mono-sand", "mono-silver", "mono-midnight", "mono", "mono-violet", "mono-forest",
                                          "mono-amber", "mono-coral"])
        #expect(backgrounds.map(\.selected) == [false, false, false, true, false, false, false, false, false])
        #expect(AppIconComposition.markTiles(current: "segments").filter { $0.selected }.map(\.part.id) == ["segments"])
        #expect(AppIconComposition.backgroundTiles(current: "segments").filter { $0.selected }.map(\.part.id) == ["sand"])
    }

    /// With a ready-made icon or the user's own in use neither row selects anything; the marks show on their own
    /// backgrounds and the backgrounds under Segments, the icons a click on them picks.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func tilesForAReadyMadeIconSelectNothing() {
        for current in ["candy", "custom", "nope"] {
            let marks = AppIconComposition.markTiles(current: current)
            #expect(marks.map(\.id) == ["segments", "original", "mono", "violet"], "\(current)")
            #expect(!marks.contains { $0.selected }, "\(current)")
            let backgrounds = AppIconComposition.backgroundTiles(current: current)
            #expect(backgrounds.map(\.id) == ["segments-auto", "segments", "segments-silver", "midnight", "segments-blue", "segments-violet",
                                              "segments-forest", "segments-amber", "segments-coral"], "\(current)")
            #expect(!backgrounds.contains { $0.selected }, "\(current)")
        }
    }

    /// The Auto background follows the Mac's appearance: the mark on sand in Light and on midnight in Dark, in the Dock
    /// and the preview; its tile shows half of each. Any other icon is shown as itself.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func theAutoBackgroundFollowsTheMacsAppearance() {
        #expect(AppIconComposition.shown("segments-auto", systemIsDark: false) == "segments")
        #expect(AppIconComposition.shown("segments-auto", systemIsDark: true) == "midnight")
        #expect(AppIconComposition.shown("mono-auto", systemIsDark: false) == "mono-sand")
        #expect(AppIconComposition.shown("original-auto", systemIsDark: true) == "original-midnight")
        for id in ["segments", "midnight", "violet-forest", "candy", "custom"] {
            #expect(AppIconComposition.shown(id, systemIsDark: true) == id)
            #expect(AppIconComposition.halves(of: id) == nil)
        }
        let halves = AppIconComposition.halves(of: "violet-auto")
        #expect(halves?.light == "violet-sand" && halves?.dark == "violet-midnight")
        #expect(AppIconComposition.name(of: "mono-auto") == "Mono on Auto")
        #expect(AppIconComposition.picking(mark: "original", from: "segments-auto") == "original-auto")
        // An Auto pick has no bundle of its own; in Light, Segments on it is Cra.app's own icon, left to the Dock.
        #expect(!AppIconBundle.layeredIDs.contains { $0.hasSuffix("-auto") })
        #expect(AppIconBundle.dockImage(picked: AppIconComposition.shown("segments-auto", systemIsDark: false),
                                        defaultID: "segments", bundleIconStale: false) == nil)
    }

    /// A tile shows the icon a click on it selects, for every icon in use.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func aTileIsTheIconItsClickPicks() {
        for current in AppIconComposition.ids + ["candy", "custom"] {
            for tile in AppIconComposition.markTiles(current: current) {
                #expect(tile.id == AppIconComposition.picking(mark: tile.part.id, from: current), "\(current) \(tile.part.id)")
            }
            for tile in AppIconComposition.backgroundTiles(current: current) {
                #expect(tile.id == AppIconComposition.picking(background: tile.part.id, from: current),
                        "\(current) \(tile.part.id)")
            }
        }
    }

    /// Every composed icon but Segments, Cra.app's own icon, ships as a bundle of its own (resources/app-icons).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1399")) func layeredIDsAreTheComposedIconsButSegments() {
        #expect(AppIconBundle.layeredIDs == AppIconComposition.ids.filter { $0 != "segments" && !$0.hasSuffix("-auto") })
        #expect(AppIconBundle.layeredIDs.count == 31)
    }
}
