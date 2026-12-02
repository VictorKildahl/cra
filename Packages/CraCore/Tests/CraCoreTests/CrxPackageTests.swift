import CraCore
import Testing

/// Settings ▸ Extensions ▸ Install from .crx File… tells a package Chrome installs from one it doesn't (#1065).
struct CrxPackageTests {
    private func header(_ magic: String, _ version: UInt32) -> [UInt8] {
        Array(magic.utf8) + [UInt8(version & 0xFF), UInt8(version >> 8 & 0xFF), UInt8(version >> 16 & 0xFF), UInt8(version >> 24)] + [0x45, 0x02, 0, 0]
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1065"))
    func aCurrentPackageGoesToChrome() {
        // uBlock0_1.77.4.chromium.crx starts 43 72 32 34 03 00 00 00.
        #expect(CrxPackage.check(header: header("Cr24", 3)) == .crx3)
        #expect(CrxPackage.message(.crx3) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1065"))
    func anOldPackageOrAnotherFileSaysWhy() {
        #expect(CrxPackage.check(header: header("Cr24", 2)) == .olderFormat(version: 2))
        #expect(CrxPackage.message(.olderFormat(version: 2))?.contains("older format (version 2)") == true)
        #expect(CrxPackage.check(header: header("PK\u{03}\u{04}", 20)) == .notAPackage)   // a .zip renamed
        #expect(CrxPackage.check(header: [0x43, 0x72]) == .notAPackage)
        #expect(CrxPackage.message(.notAPackage) == "That file isn't a Chrome extension package (.crx).")
    }
}
