import AppKit

/// Cra's own capture layer against the one NSVisualEffectView makes for the hudWindow material, in a window that is never shown.
@main
@MainActor
enum BehindWindowCaptureTests {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "ok: \(what)" : "FAIL: \(what)")
        if !ok { failures += 1 }
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        if appKit != nil {
            everySettingIsTheOneAppKitGivesItsOwnLayer()
            theFiltersAreTheMaterials()
        } else {
            print("AppKit makes no capture layer on this Mac (GitHub's runners): compared with the values recorded from its own")
        }
        theLayerHasTheRecordedValues()
        print(failures == 0 ? "behind-window capture: all passed" : "behind-window capture: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// AppKit's own layer, from a material view in a window that stays off screen.
    static let appKit: CALayer? = {
        let frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        // Cra copies the material's dark look in Light too (docs/arc-reverse-engineering.md, "Cra's recipe for light vibrant
        // themes"). macOS saturates its light one by 1.9, not 1.6, so on a Mac in Light this compared two looks.
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSVisualEffectView(frame: frame)
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        guard let cls = NSClassFromString("CABackdropLayer") else { return nil }
        func find(_ layer: CALayer) -> CALayer? {
            layer.isKind(of: cls) ? layer : layer.sublayers?.lazy.compactMap(find).first
        }
        return view.layer.flatMap(find)
    }()

    /// The class's own settings, plus group blending, which it takes from CALayer with another default.
    static func settings(of layer: CALayer) -> [String: String] {
        var count: UInt32 = 0
        var names = ["allowsGroupBlending"]
        if let cls = NSClassFromString("CABackdropLayer"), let list = class_copyPropertyList(cls, &count) {
            names += (0 ..< Int(count)).map { String(cString: property_getName(list[$0])) }
            free(list)
        }
        var found: [String: String] = [:]
        for name in names where name != "delegate" && layer.responds(to: NSSelectorFromString(name)) {
            found[name] = layer.value(forKey: name).map { "\($0)" } ?? "nil"
        }
        return found
    }

    // promise: #2459
    static func everySettingIsTheOneAppKitGivesItsOwnLayer() {
        guard let appKit, let cra = BehindWindowCapture.makeLayer() else { return check(false, "both layers exist") }
        let theirs = settings(of: appKit), ours = settings(of: cra)
        check(theirs.count > 5, "AppKit's layer names its settings (\(theirs.count))")
        for (name, value) in theirs.sorted(by: { $0.key < $1.key }) where ours[name] != value {
            check(false, "\(name) is \(ours[name] ?? "missing"), AppKit has \(value)")
        }
        check(theirs == ours, "every setting is AppKit's")
    }

    /// What AppKit's own layer had on macOS 26.7.3, for the settings Cra makes: the check a Mac without that layer can do.
    static func theLayerHasTheRecordedValues() {
        guard let cra = BehindWindowCapture.makeLayer() else { return check(false, "Cra makes its layer") }
        let recorded = ["allowsGroupBlending": "0", "allowsSubstituteColor": "1", "scale": "0.125", "windowServerAware": "1",
                        "groupName": "NSCGSWindowBehindWindowCaptureBackdropGroup", "groupNamespace": "hostingNamespacedContext"]
        let ours = settings(of: cra)
        for (name, value) in recorded.sorted(by: { $0.key < $1.key }) {
            check(ours[name] == value, "\(name) is \(ours[name] ?? "missing"), recorded \(value)")
        }
        let filters = ["sdrNormalize", "gaussianBlur inputRadius=30 inputNormalizeEdges=1", "colorSaturate inputAmount=1.6"]
        check(read(cra) == filters, "the filters are the recorded ones: \(read(cra))")
    }

    static func read(_ layer: CALayer?) -> [String] {
        (layer?.filters ?? []).compactMap { $0 as? NSObject }.map { filter in
            let inputs = ["inputRadius", "inputNormalizeEdges", "inputAmount"].filter {
                (filter.value(forKey: "inputKeys") as? [String])?.contains($0) == true
            }
            return ([filter.value(forKey: "type").map { "\($0)" } ?? "?"] + inputs.map { "\($0)=\(filter.value(forKey: $0) ?? "nil")" })
                .joined(separator: " ")
        }
    }

    static func theFiltersAreTheMaterials() {
        let theirs = read(appKit), ours = read(BehindWindowCapture.makeLayer())
        check(!theirs.isEmpty && theirs == ours, "the filters are the material's: \(ours) and \(theirs)")
    }
}
