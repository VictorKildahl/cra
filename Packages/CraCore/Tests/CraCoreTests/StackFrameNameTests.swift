import Testing
@testable import CraCore

/// The log's names for Cra's own frames, with symbols and in a stripped release (its dSYMs hold them).
struct StackFrameNameTests {
    @Test func aFrameWithSymbolsKeepsItsName() {
        #expect(StackFrameName.short("3   Cra                                 0x0000000104a3c1f4 $s3Cra11AppDelegateC4testyyF + 124")
            == "$s3Cra11AppDelegateC4testyyF")
    }

    /// Without symbols every frame is the image and how far in it is (as a stripped executable writes them): the offset is all that says which.
    @Test func aStrippedFrameSaysHowFarInItIs() {
        #expect(StackFrameName.short("3   Cra                                 0x0000000104a3c1f4 Cra + 1688052") == "Cra+0x19c1f4")
        #expect(StackFrameName.short("12  Cra                                 0x0000000104a3c1f4 Cra + 16") == "Cra+0x10")
    }

    @Test func aLineItCantReadIsAQuestionMark() {
        #expect(StackFrameName.short("") == "?")
        #expect(StackFrameName.short("3 Cra") == "?")
    }
}
