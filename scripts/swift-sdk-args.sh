# Sourced by scripts/build.sh and scripts/test-sdk-version.sh: SWIFT_SDK_ARGS, the `swift build` arguments that give
# the link step the macOS SDK as -isysroot. Xcode 27.2's Swift driver passes the SDK to clang as --sysroot, and clang
# reads the SDK's version only from -isysroot (or SDKROOT, which Swift Build doesn't pass on), so ld recorded the
# deployment target (14.0) as the SDK and AppKit gave Cra macOS 14's windows: 0.1.59's flat, small traffic lights on
# macOS 26 (GitHub #876). scripts/check-sdk-version.sh catches a binary that still says otherwise.
MACOS_SDK="$(xcrun --sdk macosx --show-sdk-path)"
SWIFT_SDK_ARGS=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$MACOS_SDK")
