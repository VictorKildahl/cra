import AppKit
#if canImport(CraEngine)
import CraEngine
#endif
import ObjectiveC

/// Cra's page, DevTools, floating sidebar and overlays are child windows docked over the main
/// window, and AppKit tells accessibility clients each one is a window of its own. Window
/// managers find the window to move through accessibility, so they tore the docked part off
/// Cra's window: Moves walks AXParent from the element under the pointer to the first AXWindow
/// and found the page or the sidebar panel (#391); Rectangle, Magnet and Raycast take the
/// focused window, which is the page whenever it has the keyboard. Arc is one window.
///
/// A child window that AppKit would report as an AXWindow reports as an AXGroup inside its
/// parent: its AXParent is the parent window, its AXWindow and AXTopLevelUIElement the
/// top-level window, and its parent lists it among its children so VoiceOver still reaches the
/// page. The app's AXWindows leave it out, and its focused and main windows are the top-level
/// window. Moving or resizing a docked window through accessibility moves or resizes the
/// top-level window by as much. Sheets and popovers keep their own roles; a window taken off its
/// parent is a window again.
///
/// A window Cra keeps on screen but never seen (Chrome's window for a page's DevTools once Cra has
/// its frontend: alpha 0, no mouse, docked nowhere) answers AXUnknown as its subrole, so window
/// managers leave it out. yabai set that window's opacity through the window server and the empty
/// Chrome window showed behind Cra's (#1008).
@MainActor
enum DockedWindowAccessibility {
    private static var installed = false
    private static var patchedClasses = Set<ObjectIdentifier>()
    /// A window the app answers as its focused one instead of AppKit's, when it returns one: Picture in Picture's
    /// while Cra is in front for it only (set by AppDelegate).
    static var focusedWindowOverride: (@MainActor () -> NSWindow?)?
    private typealias ObjectIMP = @convention(c) (NSObject, Selector) -> AnyObject?
    private typealias AlphaIMP = @convention(c) (NSWindow, Selector, CGFloat) -> Void

    /// Patches NSWindow's addChildWindow so every window that gets docked (and its parent)
    /// answers as above from then on, and the application's window list.
    static func install() {
        guard !installed else { return }
        installed = true
        patchAttach()
        patchHiding()
        patchApplication(type(of: NSApplication.shared))
    }

    /// The window a window manager should move for `window`: its top-level ancestor.
    static func topLevel(_ window: NSWindow) -> NSWindow {
        var top = window
        while let parent = top.parent { top = parent }
        return top
    }

    /// Whether `window` answers as a group inside its parent; `role` is what AppKit says it is.
    private static func isDocked(_ window: NSWindow, role: AnyObject?) -> Bool {
        window.parent != nil && !window.isSheet && window.sheetParent == nil
            && role as? String == NSAccessibility.Role.window.rawValue
    }

    /// AppKit's own addChildWindow runs inside an Objective-C @try (craCallAttachChildWindow): AppKit orders the
    /// parent's whole group again on every attach, and on macOS 27.0 a sheet's remote view threw there and quit Cra,
    /// whichever child was going on (crash-child-window-attach-exception: the ⌘T bar's shadow; the tooltip and Picture
    /// in Picture before). Installed before anything else patches addChildWindow (PageHostWindows chains on it), so
    /// this is the call next to AppKit's and every attach in the process, Chrome's included, goes through it. A caught
    /// attach leaves the child the parent's but not on screen; craAttachChildWindow still answers what was thrown.
    /// The child is optional: other code in the process passes nil (Safari's AutoFill list does), and a non-optional
    /// parameter would crash on it before AppKit could ignore it.
    private static func patchAttach() {
        let sel = #selector(NSWindow.addChildWindow(_:ordered:))
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        let original = method_getImplementation(method)
        let block: @convention(block) (NSWindow, NSWindow?, Int) -> Void = { parent, child, place in
            attaching += 1
            let thrown = craCallAttachChildWindow(original, parent, child, place)
            attaching -= 1
            if let thrown {
                NSLog("Cra window: AppKit threw attaching %@ to %@: %@", child.map { "\(type(of: $0))" } ?? "nil",
                      "\(type(of: parent))", thrown)
            }
            guard let child else { return }
            MainActor.assumeIsolated {
                patchWindow(type(of: parent))
                patchWindow(type(of: child))
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// How many `addChildWindow(_:ordered:)` calls are under way, for `debugAttachThrows`.
    nonisolated(unsafe) private static var attaching = 0
    nonisolated(unsafe) private static var attachThrows = 0
    nonisolated(unsafe) private static var attachThrowsFor: String?
    private static var attachThrowObserver: NSObjectProtocol?

    /// `cra://debug?attachThrows=<n>` (crash-child-window-attach-exception): the next `n` windows AppKit orders on
    /// screen inside an `addChildWindow(_:ordered:)` throw there. On macOS 27.0 ViewBridge's NSRemoteView did: a sheet
    /// holding a remote view (an open or save panel) is in the parent's group, AppKit orders the whole group again on
    /// every attach, and the remote view raised from the notification AppKit posts as the sheet comes on screen.
    /// `windowClass` (`&window=<class>`) throws only as a window of that class comes on.
    static func debugAttachThrows(_ count: Int, windowClass: String? = nil) {
        attachThrows = max(count, 0)
        attachThrowsFor = windowClass
        guard attachThrowObserver == nil else { return }
        attachThrowObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("_NSWindowWillBecomeVisible"),
                                                                     object: nil, queue: nil) { note in
            guard attaching > 0, attachThrows > 0 else { return }
            if let only = attachThrowsFor, note.object.map({ "\(type(of: $0))" }) != only { return }
            attachThrows -= 1
            NSException(name: .internalInconsistencyException, reason: "attachThrows: a view threw as its window showed",
                        userInfo: nil).raise()
        }
    }

    /// Patches NSWindow's setAlphaValue so a window that goes to alpha 0 (Chrome's windows Cra keeps
    /// out of sight, whatever their class) answers as above from then on.
    private static func patchHiding() {
        let sel = #selector(setter: NSWindow.alphaValue)
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: AlphaIMP.self)
        let block: @convention(block) (NSWindow, CGFloat) -> Void = { window, alpha in
            original(window, sel, alpha)
            guard alpha == 0 else { return }
            let cls: AnyClass = type(of: window)
            // AppKit sets it on the main thread; code that doesn't gets its class patched there, never a trap.
            guard Thread.isMainThread else { return DispatchQueue.main.async { patchWindow(cls) } }
            MainActor.assumeIsolated { patchWindow(cls) }
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// The attributes a docked window answers differently, by attribute name and by getter.
    private static let getters: [(NSAccessibility.Attribute, String)] = [
        (.role, "accessibilityRole"), (.roleDescription, "accessibilityRoleDescription"),
        (.subrole, "accessibilitySubrole"), (.parent, "accessibilityParent"), (.window, "accessibilityWindow"),
        (.topLevelUIElement, "accessibilityTopLevelUIElement"), (.children, "accessibilityChildren"),
    ]

    /// Clients ask by attribute name (`accessibilityAttributeValue:`), which NSWindow answers on
    /// its own without its getters, and code asks the getters; both are patched to one answer.
    private static func patchWindow(_ cls: AnyClass) {
        guard patchedClasses.insert(ObjectIdentifier(cls)).inserted else { return }
        let appKit = byName(cls)
        let roleOf = { (w: NSWindow) in appKit(w, .role) }
        replaceByName(cls) { object, attribute, answer in
            (object as? NSWindow).map { answerFor($0, attribute, appKit: answer, role: roleOf($0)) } ?? answer
        }
        for (attribute, getter) in getters {
            override(cls, getter) { w, answer in answerFor(w, attribute, appKit: answer, role: roleOf(w)) }
        }
        forwardMoves(cls, appKit: appKit, roleOf: roleOf)
    }

    /// Web content names the page window as its AXWindow (Chromium answers that, not AppKit), and
    /// tools that move "the window of the element under the pointer" set that window's position or
    /// size. On a docked window the change goes to the top-level window, by the same amount.
    private static func forwardMoves(_ cls: AnyClass, appKit: @escaping (NSObject, NSAccessibility.Attribute) -> AnyObject?,
                                     roleOf: @escaping (NSWindow) -> AnyObject?) {
        typealias SetIMP = @convention(c) (NSObject, Selector, AnyObject?, NSString) -> Void
        let sel = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: SetIMP.self)
        let block: @convention(block) (NSObject, AnyObject?, NSString) -> Void = { object, value, name in
            let forwarded = MainActor.assumeIsolated { () -> Bool in
                let attribute = NSAccessibility.Attribute(rawValue: name as String)
                guard attribute == .position || attribute == .size, let w = object as? NSWindow,
                      isDocked(w, role: roleOf(w)), let wanted = value as? NSValue,
                      let now = appKit(w, attribute) as? NSValue else { return false }
                // By frame, not by the top window's own setter: AppKit ignores that one while it
                // is inside this call once a client has asked the docked window for its AXWindow.
                // In-process AX positions are the frame's origin, so the delta applies as is.
                let top = topLevel(w)
                var frame = top.frame
                if attribute == .position {
                    frame.origin.x += wanted.pointValue.x - now.pointValue.x
                    frame.origin.y += wanted.pointValue.y - now.pointValue.y
                } else {
                    let top = frame.maxY
                    frame.size.width += wanted.sizeValue.width - now.sizeValue.width
                    frame.size.height += wanted.sizeValue.height - now.sizeValue.height
                    frame.origin.y = top - frame.height  // a resize keeps the top-left corner, as AX does
                }
                topLevel(w).setFrame(frame, display: true)
                return true
            }
            if !forwarded { original(object, sel, value, name) }
        }
        let imp = imp_implementationWithBlock(block)
        if !class_addMethod(cls, sel, imp, types) { method_setImplementation(method, imp) }
    }

    /// What `window` answers for `attribute`, given AppKit's own answer and role.
    private static func answerFor(_ w: NSWindow, _ attribute: NSAccessibility.Attribute, appKit answer: AnyObject?,
                                  role: AnyObject?) -> AnyObject? {
        if attribute == .children {
            let inside = (w.childWindows ?? []).filter { child in
                child.parent === w && child.accessibilityAttributeValue(.role) as? String == NSAccessibility.Role.group.rawValue
            }
            guard !inside.isEmpty else { return answer }
            let children = (answer as? [AnyObject]) ?? []
            return (children + inside.filter { d in !children.contains { $0 === d } }) as NSArray
        }
        let docked = isDocked(w, role: role)
        if attribute == .subrole, role as? String == NSAccessibility.Role.window.rawValue,
           WindowManagers.keepsOutOfSight(alpha: Double(w.alphaValue), ignoresMouse: w.ignoresMouseEvents, docked: docked) {
            return WindowManagers.unseenSubrole as NSString
        }
        guard docked else { return answer }
        switch attribute {
        case .role: return NSAccessibility.Role.group.rawValue as NSString
        case .roleDescription: return NSAccessibility.Role.group.description(with: nil) as NSString?
        case .subrole: return nil
        case .parent: return w.parent
        case .window, .topLevelUIElement: return topLevel(w)
        default: return answer
        }
    }

    private static func patchApplication(_ cls: AnyClass) {
        let attributes: [(NSAccessibility.Attribute, String)] = [
            (.windows, "accessibilityWindows"), (.focusedWindow, "accessibilityFocusedWindow"),
            (.mainWindow, "accessibilityMainWindow"),
        ]
        let answer = { (attribute: NSAccessibility.Attribute, appKit: AnyObject?) -> AnyObject? in
            if attribute == .windows {
                guard let windows = appKit as? [AnyObject] else { return appKit }
                return windows.filter { element in
                    // Never a window nobody sees: Chrome's own on the Chromium engine (a page's DevTools window
                    // once Cra has its frontend) stays on screen at alpha 0.
                    if let w = element as? NSWindow, w.alphaValue == 0 { return false }
                    guard let w = element as? NSWindow, w.parent != nil else { return true }
                    return w.accessibilityAttributeValue(.role) as? String != NSAccessibility.Role.group.rawValue
                } as NSArray
            }
            guard attributes.contains(where: { $0.0 == attribute }) else { return appKit }
            if attribute == .focusedWindow, let window = focusedWindowOverride?() { return window }
            return (appKit as? NSWindow).map(topLevel) ?? appKit
        }
        replaceByName(cls) { _, name, appKit in answer(name, appKit) }
        for (attribute, getter) in attributes {
            replace(cls, getter) { _, appKit in answer(attribute, appKit) }
        }
    }

    private typealias ByNameIMP = @convention(c) (NSObject, Selector, NSString) -> AnyObject?
    private static let byNameSelector = NSSelectorFromString("accessibilityAttributeValue:")

    /// `accessibilityAttributeValue:` as `cls` answers it now, before any patch of ours.
    private static func byName(_ cls: AnyClass) -> (NSObject, NSAccessibility.Attribute) -> AnyObject? {
        let sel = byNameSelector
        guard let method = class_getInstanceMethod(cls, sel) else { return { _, _ in nil } }
        let original = unsafeBitCast(method_getImplementation(method), to: ByNameIMP.self)
        return { original($0, sel, $1.rawValue as NSString) }
    }

    /// Replaces `accessibilityAttributeValue:` on `cls` with `body(self, attribute, AppKit's answer)`.
    private static func replaceByName(
        _ cls: AnyClass, _ body: @escaping @MainActor (NSObject, NSAccessibility.Attribute, AnyObject?) -> AnyObject?
    ) {
        let sel = byNameSelector
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: ByNameIMP.self)
        let block: @convention(block) (NSObject, NSString) -> AnyObject? = { object, name in
            let answer = original(object, sel, name)
            return MainActor.assumeIsolated { body(object, NSAccessibility.Attribute(rawValue: name as String), answer) }
        }
        let imp = imp_implementationWithBlock(block)
        if !class_addMethod(cls, sel, imp, types) { method_setImplementation(method, imp) }
    }

    /// Replaces the object getter `name` on `cls` with `body(self, what it answered before)`.
    /// A class that only inherits the getter gets a method of its own, so its superclass and
    /// the other classes keep theirs.
    private static func override(_ cls: AnyClass, _ name: String,
                                 _ body: @escaping @MainActor (NSWindow, AnyObject?) -> AnyObject?) {
        replace(cls, name) { object, answer in (object as? NSWindow).map { body($0, answer) } ?? answer }
    }

    private static func replace(_ cls: AnyClass, _ name: String,
                                _ body: @escaping @MainActor (NSObject, AnyObject?) -> AnyObject?) {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, sel), let types = method_getTypeEncoding(method) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: ObjectIMP.self)
        let block: @convention(block) (NSObject) -> AnyObject? = { object in
            let answer = original(object, sel)
            return MainActor.assumeIsolated { body(object, answer) }
        }
        let imp = imp_implementationWithBlock(block)
        if !class_addMethod(cls, sel, imp, types) { method_setImplementation(method, imp) }
    }
}
