import Foundation

/// The Dock tile plug-in (Sources/CraDockTile) shows the pick while Cra isn't running. It doesn't link CraCore, so it
/// takes an Auto pick's id apart itself (CraDockTilePlugIn.shown); compiled here beside CraCore's decision
/// (AppIconBundle.plugInIcon) and the pictures a build ships, which are all it has on macOS 14 and 15.
@main
enum DockTilePlugInTests {
    private static var checks = 0

    static func main() {
        let shipped = Set(CommandLine.arguments.dropFirst())
        anAutoPickInTheDefaultsShowsTheIconItStandsFor(pictures: shipped)
        print("Dock tile plug-in: \(checks) checks passed")
    }

    /// An Auto pick is saved as "<mark>-auto" (by this Cra, or by a build before the plug-in knew Auto ids), which has no
    /// picture or drawing: on macOS 14 and 15 the plug-in looked for "mono-auto.png" and showed Segments after Cra quit.
    /// For every pick and both appearances the plug-in shows what CraCore decides, and on macOS 14 and 15 a picture
    /// the build ships for it.
    // promise: #1399
    private static func anAutoPickInTheDefaultsShowsTheIconItStandsFor(pictures: Set<String>) {
        for picked in AppIconComposition.ids {
            for dark in [false, true] {
                let fromPlugIn = CraDockTilePlugIn.shown(picked, systemIsDark: dark)
                let shown = fromPlugIn == "segments" ? nil : fromPlugIn
                let decided = AppIconBundle.plugInIcon(picked: picked, defaultID: "segments", systemIsDark: dark)
                expect(shown == decided, "\(picked) in \(dark ? "Dark" : "Light"): the plug-in shows \(shown ?? "the bundle's own"), CraCore \(decided ?? "the bundle's own")")
                guard let shown else { continue }
                for major in [14, 15] {
                    expect(AppIconBundle.plugInPictureNames(for: shown, macOSMajor: major).contains(where: pictures.contains),
                           "\(picked) in \(dark ? "Dark" : "Light") on macOS \(major): no picture for \(shown)")
                }
            }
        }
    }

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        checks += 1
        guard !condition else { return }
        FileHandle.standardError.write(Data("Dock tile plug-in: \(message())\n".utf8))
        exit(1)
    }
}
