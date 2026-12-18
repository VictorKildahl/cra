import AppKit

/// For cra://debug?axTabValue=1 (crash-accessibility-tab-set-selection): what an assistive app does to a page's tab
/// element. It turns on Chrome's accessibility, as VoiceOver and Voice Control do (AXEnhancedUserInterface on the app,
/// then its role), waits for the shown page's tree, finds the first element with role=tab (AppKit's tab button) and
/// sets a text range as its value. In 1.0.0 that crashed Cra in Chromium's selection code: a selection that names
/// no node, read as a leaf. "page tab value: set on <title>" when Cra keeps running, "page tab value: no tab" when the
/// page has none.
@MainActor
enum PageAccessibilityProbe {
    static func setRangeOnFirstTab(done: @escaping (String) -> Void) {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        _ = NSApp.accessibilityRole()
        // Chrome turns its complete mode on 2 s after the request, then the page sends its tree.
        look(tries: 20, done: done)
    }

    private static func look(tries: Int, done: @escaping (String) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated {
                if let tab = pageViews().lazy.compactMap({ firstTab(in: $0, depth: 0) }).first {
                    let title = tab.accessibilityTitle() ?? tab.accessibilityLabel() ?? "?"
                    tab.setAccessibilityValue(NSValue(range: NSRange(location: 0, length: 1)))
                    NSApp.accessibilitySetValue(false, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
                    done("page tab value: set on \(title)")
                } else if tries > 0 {
                    look(tries: tries - 1, done: done)
                } else {
                    NSApp.accessibilitySetValue(false, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
                    done("page tab value: no tab (\(seen()))")
                }
            }
        }
    }

    /// Chrome's views of the pages Cra shows (RenderWidgetHostViewCocoa), in any window that shows.
    private static func pageViews() -> [NSView] {
        var found: [NSView] = []
        func walk(_ v: NSView) {
            if NSStringFromClass(type(of: v)) == "RenderWidgetHostViewCocoa" { found.append(v); return }
            v.subviews.forEach(walk)
        }
        for w in NSApp.windows where w.isVisible {
            if let v = w.contentView { walk(v) }
        }
        return found
    }

    /// What the last look saw, for the readout when it finds no tab: page views and the roles under them.
    private static func seen() -> String {
        let views = pageViews()
        var roles: [String] = []
        func walk(_ element: Any, _ depth: Int) {
            guard depth < 6, roles.count < 12, let e = element as? NSAccessibilityProtocol else { return }
            roles.append(e.accessibilityRole()?.rawValue ?? "nil")
            for child in e.accessibilityChildren() ?? [] { walk(child, depth + 1) }
        }
        views.forEach { walk($0, 0) }
        return "views=\(views.count) roles=\(roles.joined(separator: ","))"
    }

    private static func firstTab(in element: Any, depth: Int) -> NSAccessibilityProtocol? {
        guard depth < 30, let e = element as? NSAccessibilityProtocol else { return nil }
        if depth > 0, e.accessibilityRole() == .radioButton, e.accessibilitySubrole()?.rawValue == "AXTabButton" { return e }
        for child in e.accessibilityChildren() ?? [] {
            if let tab = firstTab(in: child, depth: depth + 1) { return tab }
        }
        return nil
    }
}
