/// Whether a browser window casts the system shadow. Arc's windows do, and so do Cra's, unless Settings ▸ Advanced ▸
/// Power saving mode is on: then a see-through (vibrant) window drops it. With the shadow, macOS kept redrawing an idle
/// see-through window every frame on two reporters' Macs (WindowServer at 5-10 W against about 1 W without it, while
/// every Cra process was idle; #1068). An opaque window keeps its shadow either way.
public enum WindowShadow {
    public static func casts(seeThrough: Bool, powerSaving: Bool) -> Bool { !(seeThrough && powerSaving) }
}
