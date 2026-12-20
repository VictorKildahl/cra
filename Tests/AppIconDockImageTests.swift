import AppKit
import Foundation

enum AppPaths {
    static func file(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
    }
}

enum CraLog {
    static func note(_ message: String) {}
}

@main
@MainActor
enum AppIconDockImageTests {
    private static var checks = 0

    static func main() {
        guard let iconPath = CommandLine.arguments.dropFirst().first else {
            fail("expected path to a 512x512 app icon PNG")
        }
        applicationIconUses128PtSizeWith512PxBacking(iconPath: iconPath)
        nilOrEmptyDockImageReturnsNil()
        print("App icon dock image: \(checks) checks passed")
    }

    private static func applicationIconUses128PtSizeWith512PxBacking(iconPath: String) {
        guard let source = NSImage(contentsOf: URL(fileURLWithPath: iconPath)) else {
            fail("could not load \(iconPath)")
        }
        expect(source.size == NSSize(width: 512, height: 512), "expected 512x512 source size, got \(source.size)")
        guard let wrapped = AppIconManager.applicationIcon(from: source) else {
            fail("applicationIcon(from:) returned nil for valid 512x512 icon")
        }
        expect(wrapped.size == NSSize(width: 128, height: 128), "expected 128x128 pt size, got \(wrapped.size)")
        guard let cg = wrapped.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            fail("wrapped icon has no CGImage backing")
        }
        expect(cg.width == 512 && cg.height == 512, "expected 512x512 backing pixels, got \(cg.width)x\(cg.height)")
        expect(source.size == NSSize(width: 512, height: 512), "source image size was mutated to \(source.size)")
    }

    private static func nilOrEmptyDockImageReturnsNil() {
        expect(AppIconManager.applicationIcon(from: nil) == nil, "nil dock image should return nil")
        let empty = NSImage(size: NSSize(width: 512, height: 512))
        expect(AppIconManager.applicationIcon(from: empty) == nil, "empty NSImage without backing CGImage should return nil")
    }

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        checks += 1
        guard !condition else { return }
        fail(message())
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("App icon dock image: \(message)\n".utf8))
        exit(1)
    }
}
