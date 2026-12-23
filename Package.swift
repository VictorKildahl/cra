// swift-tools-version:5.10
import PackageDescription

// Cra builds on Chrome's own framework (docs/chromium-engine.md): CraEngine is only the bridge's header, implemented
// inside the framework, which CRA_ENGINE_FRAMEWORKS holds (vendor/engine from scripts/fetch-engine.sh by default,
// or the Cra.app/Contents/Frameworks of a scripts/build-chromium.sh build). Chrome's own helpers come with it.
let engineFrameworks = Context.environment["CRA_ENGINE_FRAMEWORKS"] ?? "\(Context.packageDirectory)/vendor/engine"

// Sparkle, the updater framework Arc ships, lives in vendor/sparkle (scripts/fetch-sparkle.sh);
// scripts/build.sh copies Sparkle.framework into Cra.app/Contents/Frameworks.
let sparkleRoot = "\(Context.packageDirectory)/vendor/sparkle"

let package = Package(
    name: "Cra",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Cra", targets: ["Cra"]),
        .executable(name: "CraPluginHost", targets: ["CraPluginHost"]),
        .executable(name: "CraPinchHelper", targets: ["CraPinchHelper"]),
        // Loaded by the Dock, not by Cra; scripts/build.sh wraps it in
        // Cra.app/Contents/PlugIns/CraDockTile.docktileplugin.
        .library(name: "CraDockTile", type: .dynamic, targets: ["CraDockTile"]),
    ],
    // Models and decisions that need no AppKit or engine, with tests that run without vendor/engine.
    dependencies: [.package(path: "Packages/CraCore")],
    targets: [
        .executableTarget(name: "CraPluginHost", path: "Sources/CraPluginHost",
                          linkerSettings: [.linkedFramework("JavaScriptCore")]),
        // Takes pinches over Picture in Picture while another app is in front; scripts/pinch-helper.sh wraps it in
        // Cra.app/Contents/Helpers/CraPinchHelper.app. It compiles its one file of CraCore through a symlink: linked
        // with all of CraCore it was 23 MB.
        .executableTarget(name: "CraPinchHelper", path: "Sources/CraPinchHelper"),
        // The bridge lives in Chrome's framework (engine/chromium/cra/bridge.mm); this target is its header.
        .target(
            name: "CraEngine",
            path: "Sources/CraEngine",
            exclude: ["CraContentBlocker.h"],
            sources: ["ChromiumEngine.m", "ChildWindowAttach.m", "ExceptionDiagnostics.m"],
            publicHeadersPath: "include",
            linkerSettings: [
                // Weak, as Sparkle below: `Cra --mcp`, the agents' stdio bridge (MCPConnection.bridge), needs neither, and an
                // agent that runs it inside its own sandbox may not map code from Cra.app; a strong link aborted it in dyld
                // before main (crash-mcp-bridge-sandboxed-launch). The browser itself always finds both in its bundle.
                .unsafeFlags(["-F", engineFrameworks, "-Xlinker", "-weak_framework", "-Xlinker", "Cra Framework"]),
                .linkedFramework("AppKit"),
            ]
        ),
        // Dock tile plug-in: keeps the icon picked in Settings after Cra quits.
        .target(
            name: "CraDockTile",
            path: "Sources/CraDockTile",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        // The browser itself: AppKit window, SwiftUI sidebar and command bar.
        .executableTarget(
            name: "Cra",
            dependencies: ["CraEngine", .product(name: "CraCore", package: "CraCore")],
            path: "Sources/Cra",
            swiftSettings: [.unsafeFlags(["-F", sparkleRoot]), .unsafeFlags(["-Onone"], .when(configuration: .debug))],
            linkerSettings: [.unsafeFlags(["-F", sparkleRoot, "-Xlinker", "-weak_framework", "-Xlinker", "Sparkle",
                                           "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ],
    swiftLanguageVersions: [.v5],
    cxxLanguageStandard: .cxx20
)
