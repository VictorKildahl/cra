import CraCore
import Foundation
import Testing

/// A helper's arguments as macOS gives them, for what the performance recorder calls it.
struct ProcessArgumentsTests {
    private func value(_ prefix: String, _ strings: [String], count: Int32 = 3, ending: Bool = true) -> String? {
        var bytes = withUnsafeBytes(of: count) { Array($0) }
        bytes += Array(strings.joined(separator: "\0").utf8)
        if ending { bytes.append(0) }
        return bytes.withUnsafeBytes { ProcessArguments.value(prefix, in: $0) }
    }

    @Test func findsAnArgumentsValue() {
        let helper = ["/Applications/Cra.app/Cra Helper", "", "", "", "Cra Helper", "--type=utility",
                      "--utility-sub-type=audio.mojom.AudioService", "HOME=/"]
        #expect(value("--type=", helper) == "utility")
        #expect(value("--utility-sub-type=", helper) == "audio.mojom.AudioService")
    }

    @Test func theFirstMatchWins() {
        #expect(value("--type=", ["Cra", "--type=gpu-process", "--type=renderer"]) == "gpu-process")
    }

    @Test func onlyAtAnArgumentsStart() {
        #expect(value("--type=", ["Cra", "--sub--type=x", "--typ", "--type"]) == nil)
    }

    @Test func anEmptyValueAndOneCutShort() {
        #expect(value("--type=", ["Cra", "--type=", "x"]) == "")
        #expect(value("--type=", ["Cra", "--type=rend"], ending: false) == "rend")
        #expect(value("--type=", ["Cra", "--typ"], ending: false) == nil)
    }

    @Test func nothingToRead() {
        #expect([UInt8]().withUnsafeBytes { ProcessArguments.value("--type=", in: $0) } == nil)
        #expect([UInt8](repeating: 0, count: 4).withUnsafeBytes { ProcessArguments.value("--type=", in: $0) } == nil)
        #expect([UInt8](repeating: 0, count: 64).withUnsafeBytes { ProcessArguments.value("--type=", in: $0) } == nil)
    }
}
