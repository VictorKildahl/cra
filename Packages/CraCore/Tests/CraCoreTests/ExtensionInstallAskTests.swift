import CraCore
import Foundation
import Testing

struct ExtensionInstallAskTests {
    /// A prompt as the engine is to send it: Chromium's type, the name, the lines of "It can:" with the sites under one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func theEnginesDictionaryReads() {
        let ask = ExtensionInstallAsk(bridge: [
            "type": "install",
            "name": "Claude",
            "permissions": [
                ["line": "Read and change your data on a number of websites", "details": ["claude.ai", "", "anthropic.com"]],
                ["line": "Display notifications"],
            ],
        ])
        #expect(ask == ExtensionInstallAsk(kind: .install, name: "Claude", permissions: [
            .init("Read and change your data on a number of websites", details: ["claude.ai", "anthropic.com"]),
            .init("Display notifications"),
        ]))
    }

    /// The dictionary as the engine's hook builds it (engine/chromium/cra/extension_install_prompt.mm): every key there,
    /// empty arrays too, and each line under a permission as Chromium shows it, after a "• " that the box leaves out.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func theEngineHooksDictionaryReads() {
        let ask = ExtensionInstallAsk(bridge: [
            "type": "install",
            "name": "Claude",
            "permissions": [
                ["line": "Read and change your data on a number of websites",
                 "details": ["• claude.ai", "•  anthropic.com", "•", "claude.com", "a • b"]],
                ["line": "Display notifications", "details": [String]()],
            ],
            "extras": [String](),
        ])
        #expect(ask == ExtensionInstallAsk(kind: .install, name: "Claude", permissions: [
            .init("Read and change your data on a number of websites", details: ["claude.ai", "anthropic.com", "claude.com", "a • b"]),
            .init("Display notifications"),
        ]))
        #expect(ask.map(ExtensionInstallDialogText.takes) == true)
    }

    /// Foundation's own types, as an Objective-C++ bridge hands them over.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func foundationTypesRead() {
        let lines: NSArray = [["line": "Manage your downloads" as NSString] as NSDictionary]
        let bridge: NSDictionary = ["type": "install" as NSString, "name": "Snake" as NSString, "permissions": lines, "extras": NSArray()]
        let ask = ExtensionInstallAsk(bridge: bridge as! [String: Any])
        #expect(ask?.name == "Snake" && ask?.permissions == [.init("Manage your downloads")] && ask?.extras == [])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"), arguments: [
        ("install", ExtensionInstallAsk.Kind.install), ("reEnable", .reEnable), ("permissions", .permissions),
        ("external", .external), ("remote", .remote), ("repair", .repair), ("request", .request),
        // Chromium's pending request and parent approval, and a type a later Chromium adds.
        ("pendingRequest", .other), ("parentApproval", .other), ("somethingNew", .other), ("", .other),
    ])
    func eachTypeIsItsKind(type: String, kind: ExtensionInstallAsk.Kind) {
        #expect(ExtensionInstallAsk(bridge: ["type": type, "name": "Snake"])?.kind == kind)
    }

    /// No type at all is no kind Cra knows, so the prompt stays Chromium's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func aMissingTypeIsOther() {
        let ask = ExtensionInstallAsk(bridge: ["name": "Snake"])
        #expect(ask?.kind == .other && ask?.permissions == [] && ask?.extras == [])
    }

    /// Without a name there is no title, and a key of the wrong shape could leave a line out of what the user agrees
    /// to: either way Cra reads no prompt, and Chromium shows its own.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"), arguments: [
        [:],
        ["type": "install"],
        ["type": "install", "name": ""],
        ["type": "install", "name": "  \n"],
        ["type": "install", "name": 7],
        ["type": "install", "name": "Snake", "permissions": "Display notifications"],
        ["type": "install", "name": "Snake", "permissions": ["Display notifications"]],
        ["type": "install", "name": "Snake", "permissions": [["details": ["claude.ai"]]]],
        ["type": "install", "name": "Snake", "permissions": [["line": ""]]],
        ["type": "install", "name": "Snake", "permissions": [["line": "Display notifications", "details": "claude.ai"]]],
        ["type": "install", "name": "Snake", "extras": "siteAccess"],
        ["type": "install", "name": "Snake", "extras": [1]],
    ] as [[String: Any]])
    func aPromptCraCantReadIsNone(bridge: [String: Any]) {
        #expect(ExtensionInstallAsk(bridge: bridge) == nil)
    }

    /// Arc 1.176.0's dialog, word for word, named for Cra: its line when the extension asks for nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func withNoPermissionsItSaysArcsLine() {
        let text = ExtensionInstallDialogText(ExtensionInstallAsk(name: "Snake"))
        #expect(text.title == "Add the “Snake” extension to Cra?")
        #expect(text.message == "This extension requires no special permissions.")
        #expect(text.heading == nil && text.lines.isEmpty)
        #expect(ExtensionInstallDialogText.accept == "Add Extension")
    }

    /// Dia's "It can:" over the permissions, in Chromium's order, in place of Arc's line.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func withPermissionsItListsThemUnderItCan() {
        let lines: [ExtensionInstallAsk.Permission] = [.init("Read and change all your data on all websites"),
                                                       .init("Read your browsing history", details: ["On all your signed-in devices"])]
        let text = ExtensionInstallDialogText(ExtensionInstallAsk(name: "Claude", permissions: lines))
        #expect(text.title == "Add the “Claude” extension to Cra?")
        #expect(text.message == nil)
        #expect(text.heading == "It can:")
        #expect(text.lines == lines)
    }

    /// Only a plain install is Cra's to ask; every other prompt, and an install with a part the sheet doesn't draw,
    /// stays Chromium's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"), arguments: ExtensionInstallAsk.Kind.allCases)
    func onlyAPlainInstallIsTaken(kind: ExtensionInstallAsk.Kind) {
        let lines: [ExtensionInstallAsk.Permission] = [.init("Display notifications")]
        #expect(ExtensionInstallDialogText.takes(ExtensionInstallAsk(kind: kind, name: "Snake")) == (kind == .install))
        #expect(ExtensionInstallDialogText.takes(ExtensionInstallAsk(kind: kind, name: "Snake", permissions: lines)) == (kind == .install))
        #expect(!ExtensionInstallDialogText.takes(ExtensionInstallAsk(kind: kind, name: "Snake", extras: ["siteAccess"])))
        #expect(!ExtensionInstallDialogText.takes(ExtensionInstallAsk(kind: kind, name: "Snake", extras: ["somethingNew"])))
    }

    /// Chromium keeps its Add button off for half a second after the prompt shows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/998"))
    func addWaitsChromiumsHalfSecond() {
        #expect(ExtensionInstallDialogText.acceptDelay == 0.5)
    }
}
