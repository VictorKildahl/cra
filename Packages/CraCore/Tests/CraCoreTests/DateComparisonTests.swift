import Foundation
import Testing
@testable import CraCore

/// Xcode 27.2's SDK back-deploys Foundation's `Date <=` and `Date >=`: a binary built with it checks for macOS 27.2,
/// then calls the new symbols, weakly linked. A macOS 27.2 beta that says 27.2 but doesn't have them yet called
/// address 0, so 0.1.59 crashed there opening the command bar (CommandBarRanking.mostRecent). `isAtOrBefore` and
/// `isAtOrAfter` give the same answers through `<`, which every macOS has.
struct DateComparisonTests {
    let early = Date(timeIntervalSinceReferenceDate: 100)
    let late = Date(timeIntervalSinceReferenceDate: 200)

    @Test(.bug(id: "crash-date-compare-27-2-beta")) func sameAnswersAsLessOrEqual() {
        #expect(early.isAtOrBefore(late))
        #expect(early.isAtOrBefore(early))
        #expect(!late.isAtOrBefore(early))
        #expect(late.isAtOrAfter(early))
        #expect(late.isAtOrAfter(late))
        #expect(!early.isAtOrAfter(late))
    }

    /// CraCore is linked into this test binary, so a Date `<=` or `>=` anywhere in it shows up as a weak import of
    /// Foundation's new operators. This fails until every one goes through `isAtOrBefore`/`isAtOrAfter`.
    @Test(.bug(id: "crash-date-compare-27-2-beta")) func craCoreDoesNotCallFoundationsNewDateOperators() throws {
        var info = Dl_info()
        #expect(dladdr(#dsohandle, &info) != 0)
        let image = String(cString: info.dli_fname)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/dyld_info")
        process.arguments = ["-imports", image]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let imports = String(decoding: data, as: UTF8.self)
        #expect(imports.contains("Foundation"), "dyld_info listed no imports for \(image)")
        let newOperators = imports.split(separator: "\n").filter { line in
            DateComparison.foundationOperatorSymbols.contains { line.contains($0) }
        }
        #expect(newOperators.isEmpty, "\(image) calls Foundation's Date <= / >=: \(newOperators)")
    }
}
