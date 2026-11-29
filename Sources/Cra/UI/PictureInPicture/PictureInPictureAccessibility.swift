import AppKit
import ObjectiveC

/// PictureInPictureWindow's AppKit side (the rule is CraCore's): Chromium's Picture in Picture windows answer
/// accessibility clients with the subrole that keeps tiling window managers from holding them in one workspace.
///
/// Chromium's window class (NativeWidgetMacNSWindow, which every Chromium widget uses) gets `accessibilitySubrole`
/// and `accessibilityAttributeValue:` replaced at launch, before Chromium opens a window: AeroSpace asks once, when the
/// window first appears. Clients ask by attribute name, which NSWindow answers without its getter, so both answer
/// alike; every other window and attribute gets Chromium's own answer.
@MainActor
enum PictureInPictureAccessibility {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        guard let cls = NSClassFromString("NativeWidgetMacNSWindow") else {
            return CraLog.note("pip: no NativeWidgetMacNSWindow to answer accessibility for")
        }
        patchByName(cls)
        patchGetter(cls)
    }

    nonisolated private static func answer(_ window: NSWindow, appKit: String?) -> String? {
        guard Thread.isMainThread else { return appKit }
        return MainActor.assumeIsolated {
            PictureInPictureWindow.subrole(appKit: appKit, className: NSStringFromClass(type(of: window)),
                                           floating: window.level == .floating, hasParent: window.parent != nil)
        }
    }

    private static func patchByName(_ cls: AnyClass) {
        typealias ByName = @convention(c) (NSObject, Selector, NSString) -> AnyObject?
        let sel = NSSelectorFromString("accessibilityAttributeValue:")
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let chromium = unsafeBitCast(method_getImplementation(method), to: ByName.self)
        let block: @convention(block) (NSObject, NSString) -> AnyObject? = { object, name in
            let given = chromium(object, sel, name)
            guard name as String == NSAccessibility.Attribute.subrole.rawValue, let window = object as? NSWindow else { return given }
            return answer(window, appKit: given as? String) as NSString?
        }
        // Replaces the class's own, or adds one over the inherited (whose code `chromium` holds).
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), types)
    }

    private static func patchGetter(_ cls: AnyClass) {
        typealias Getter = @convention(c) (NSObject, Selector) -> NSString?
        let sel = #selector(NSWindow.accessibilitySubrole)
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let chromium = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let block: @convention(block) (NSObject) -> NSString? = { object in
            let given = chromium(object, sel)
            guard let window = object as? NSWindow else { return given }
            return answer(window, appKit: given as String?) as NSString?
        }
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), types)
    }

    /// `cra://debug?pipAx=<label>`: what accessibility answers for each top-level window, read as the accessibility
    /// server asks (by attribute name) and by the getter: "main" for the browser window, "video" for the video's
    /// Picture in Picture window, "document" for a Document one (Meet's), anything else of Chromium's by its size.
    /// Its title, how many children it has and what VoiceOver calls it say VoiceOver still reaches it and its controls.
    static func readout(_ label: String, main: NSWindow?) -> String {
        var rows: [String] = []
        for w in NSApp.windows where w.isVisible && w.parent == nil {
            let chromiums = NSStringFromClass(type(of: w)).hasPrefix("NativeWidgetMac")
            let name = w === main ? "main"
                : PictureInPictureChrome.shared.isVideoWindow(w) ? "video"
                : DocumentPictureInPictureSpring.isDocumentWindow(w) ? "document"
                : chromiums ? "\(Int(w.frame.width))x\(Int(w.frame.height))" : nil
            guard let name else { continue }
            let byName = w.accessibilityAttributeValue(.subrole) as? String ?? "-"
            let getter = w.accessibilitySubrole()?.rawValue ?? "-"
            let title = w.accessibilityAttributeValue(.title) as? String ?? ""
            let children = (w.accessibilityAttributeValue(.children) as? [Any])?.count ?? 0
            let described = w.accessibilityAttributeValue(.roleDescription) as? String ?? ""
            rows.append("\(name)=\(byName) getter=\(getter) title=\"\(title)\" children=\(children) described=\"\(described)\"")
        }
        return "pip accessibility \(label): \(rows.sorted().joined(separator: " | "))"
    }
}
