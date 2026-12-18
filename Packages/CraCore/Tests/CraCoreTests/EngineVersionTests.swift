import CraCore
import Testing

struct EngineVersionTests {
    @Test func theEngineIsNamedByItsChromiumVersion() {
        #expect(EngineVersion.label(chromium: "158.0.8127.37") == "Chromium 158.0.8127.37")
    }
}

struct CraVersionTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/461"))
    func theCopiedVersionNamesBuildAndEngine() {
        #expect(CraVersion.line(short: "0.1.45", build: "202611161908", engine: "Chromium 158.0.8127.37")
            == "Cra 0.1.45 (202611161908) · Chromium 158.0.8127.37")
    }

    @Test func aMissingBuildOrEngineLeavesItOut() {
        #expect(CraVersion.line(short: "0.1.45", build: "", engine: "Chromium 158.0.8127.37") == "Cra 0.1.45 · Chromium 158.0.8127.37")
        #expect(CraVersion.line(short: "dev", build: "1", engine: "") == "Cra dev (1)")
    }
}
