import CraCore
import Foundation
import Testing

/// #1684: a picture behind the home page, per space, saved in sidebar.json.
struct HomeBackgroundTests {
    static let file = "B0000000-0000-0000-0000-000000001684.jpg"

    /// sidebar.json with backgrounds loads as recorded: Cra's pictures, a picture kept under None, a later Cra's kind kept
    /// so saving doesn't lose it, a hand-edited value dropped without failing the file, and a space from before #1684.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func sidebarLoadsAsRecorded() throws {
        let (loaded, recorded) = try ModelFixtureTests.load("sidebar-home-background.json", as: SidebarDocument.self)
        #expect(loaded == recorded)
        #expect(try ModelFixtureTests.roundTrips(loaded))
        let bg = loaded.spaces.map(\.homeBackground)
        #expect(bg[0] == HomeBackground(.sand))
        #expect(bg[1] == HomeBackground(.none, file: Self.file))
        #expect(bg[2]?.kind == "aurora")
        #expect(bg[3] == nil)
        #expect(bg[4] == nil)
        #expect(bg.map { $0?.shown } == [.sand, nil, nil, nil, nil])
    }

    /// A space without a picture saves no field: sidebar.json is what it was before #1684.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func noPictureWritesNothing() throws {
        let doc = SidebarDocument.fresh()
        let json = String(decoding: try ModelFixtureTests.encoder.encode(doc), as: UTF8.self)
        #expect(!json.contains("homeBackground"))
    }

    /// Only a UUID.jpg Cra made is drawn: a path in a hand-edited file never leads out of the folder.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func onlyCrasOwnFileNames() {
        #expect(HomeBackground.isStoredName(Self.file))
        #expect(HomeBackground.isStoredName(HomeBackground.newFileName()))
        for bad in ["../\(Self.file)", "/etc/passwd", "photo.jpg", "B0000000-0000-0000-0000-000000001684.png", "", nil] {
            #expect(!HomeBackground.isStoredName(bad), "\(bad ?? "nil")")
        }
        #expect(HomeBackground(.picture, file: "../x.jpg").shown == nil)
        #expect(HomeBackground(.picture, file: Self.file).shown == .picture)
        #expect(HomeBackground(.picture).shown == nil)
    }

    /// Choosing from the menu keeps the space's own picture to go back to; None with nothing kept is no field.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func choosingKeepsThePicture() {
        let mine = HomeBackground(.picture, file: Self.file)
        #expect(HomeBackground.choosing(.sand, over: mine) == HomeBackground(.sand, file: Self.file))
        #expect(HomeBackground.choosing(.none, over: mine) == HomeBackground(.none, file: Self.file))
        #expect(HomeBackground.choosing(.picture, over: HomeBackground(.dusk, file: Self.file)) == mine)
        #expect(HomeBackground.choosing(.none, over: HomeBackground(.sand)) == nil)
        #expect(HomeBackground.choosing(.none, over: nil) == nil)
        #expect(HomeBackground.choosing(.ribbons, over: nil) == HomeBackground(.ribbons))
        // Your Picture without one changes nothing.
        #expect(HomeBackground.choosing(.picture, over: HomeBackground(.sand)) == HomeBackground(.sand))
        // A bad name isn't carried on.
        #expect(HomeBackground.choosing(.sand, over: HomeBackground(.picture, file: "../x.jpg")) == HomeBackground(.sand))
        #expect(HomeBackground(.sand, file: Self.file).hasPicture)
        #expect(HomeBackground(.sand, file: Self.file).ticked == .sand)
        #expect(HomeBackground(kind: "aurora").ticked == .none)
    }

    /// Choose a Picture… shows the new copy and names the one it replaced, to delete when no other space keeps it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func choosingAPictureReplacesTheCopy() {
        let new = HomeBackground.newFileName()
        let r = HomeBackground.choosingPicture(new, over: HomeBackground(.sand, file: Self.file))
        #expect(r.background == HomeBackground(.picture, file: new))
        #expect(r.replaced == Self.file)
        #expect(HomeBackground.choosingPicture(new, over: nil).replaced == nil)
        #expect(HomeBackground.choosingPicture(new, over: HomeBackground(.picture, file: new)).replaced == nil)
    }

    /// The folder's pictures no space keeps go; one a space keeps under another kind stays; files Cra didn't name stay.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func unusedFiles() {
        var a = SidebarDocument.fresh().spaces[0]
        a.homeBackground = HomeBackground(.dusk, file: Self.file)
        let other = HomeBackground.newFileName(UUID(uuidString: "B0000000-0000-0000-0000-000000000001")!)
        #expect(HomeBackground.unusedFiles([Self.file, other, ".DS_Store", "notes.txt"], spaces: [a]) == [other])
        #expect(HomeBackground.unusedFiles([Self.file], spaces: []) == [Self.file])
    }

    /// A copy is at most a 6K display wide, its shape kept, never enlarged.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func storedSize() {
        #expect(HomeBackground.storedSize(width: 12032, height: 6768) == (6016, 3384))
        #expect(HomeBackground.storedSize(width: 4000, height: 8000) == (3008, 6016))
        #expect(HomeBackground.storedSize(width: 1920, height: 1080) == (1920, 1080))
        #expect(HomeBackground.storedSize(width: 0, height: 10) == (1, 1))
    }

    /// The page reads on the picture: dark text and a white veil on a light one, white text and a black veil on a dark one,
    /// the veil the faintest that gets the text to 7:1 on the picture's mean, between the bounds.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func lookOnThePicture() {
        let sand = HomeBackground.look(mean: (0.86, 0.78, 0.66))
        #expect(sand.light && sand.veilWhite)
        #expect(sand.veilAlpha == HomeBackground.minimumVeil)
        let night = HomeBackground.look(mean: (0.08, 0.1, 0.2))
        #expect(!night.light && !night.veilWhite)
        #expect(night.veilAlpha == HomeBackground.minimumVeil)
        // A mid grey needs more veil before white text reads.
        let grey = HomeBackground.look(mean: (0.45, 0.45, 0.45))
        #expect(!grey.light)
        #expect(grey.veilAlpha > HomeBackground.minimumVeil && grey.veilAlpha < HomeBackground.maximumVeil)
        #expect(AskOnPageTone.contrast(grey.ground, (1, 1, 1)) >= HomeBackground.meanContrast)
        #expect(AskOnPageTone.contrast(HomeBackground.look(mean: (0.45, 0.45, 0.45)).ground, (1, 1, 1))
            >= AskOnPageTone.contrast((0.45, 0.45, 0.45), (1, 1, 1)))
        // The veil never hides the picture.
        for v in stride(from: 0.0, through: 1.0, by: 0.05) {
            let l = HomeBackground.look(mean: (v, v, v))
            #expect(l.veilAlpha >= HomeBackground.minimumVeil && l.veilAlpha <= HomeBackground.maximumVeil)
        }
    }

    /// The menu: None first, Cra's four pictures, the wallpaper.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1684")) func menu() {
        #expect(HomeBackground.menuKinds.map(\.title) == ["None", "Sand", "Ribbons", "Dusk", "Space Colors", "Desktop Wallpaper"])
        #expect(HomeBackground.Kind.allCases.filter(\.isDrawn) == [.sand, .ribbons, .dusk, .spaceColors])
    }
}
