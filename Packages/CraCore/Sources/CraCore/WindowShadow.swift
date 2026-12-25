import CoreGraphics
import Foundation

/// Whether a browser window casts the system shadow. Arc's windows do, and so do Cra's, unless Settings ▸ Advanced ▸
/// Power saving mode is on: then a see-through (vibrant) window drops it. With the shadow, macOS kept redrawing an idle
/// see-through window every frame on two reporters' Macs (WindowServer at 5-10 W against about 1 W without it, while
/// every Cra process was idle; #1068). An opaque window keeps its shadow either way.
public enum WindowShadow {
    public static func casts(seeThrough: Bool, powerSaving: Bool) -> Bool { !(seeThrough && powerSaving) }

    /// Who draws the shadow a window casts. macOS redraws the system shadow of a see-through window whenever anything on
    /// screen changes, an idle window included: with another window animating on the same screen, WindowServer's GPU was
    /// several times busier than with no shadow, an opaque window, or the shadow drawn once in a window of its own
    /// (12 Dec 2026). So a see-through window's shadow is drawn once (`DrawnShadowLook`), under it, and
    /// looks the same; an opaque window keeps the system's, which costs nothing. In full screen there is none to draw, and
    /// while the user drags its size the system's follows every frame where a drawn one would trail by one. The same goes
    /// for `inDock`, from the window starting for the Dock until it has landed again: macOS moves its own shadow with the
    /// window, where the drawn one stood at full size before the window came out of the Dock (#2673).
    public enum Kind: String, Sendable {
        case none, system, drawn
    }

    public static func kind(seeThrough: Bool, powerSaving: Bool, fullScreen: Bool, liveResize: Bool = false, inDock: Bool = false,
                            macOSMajor: Int = 26, macOSMinor: Int = 0) -> Kind {
        guard casts(seeThrough: seeThrough, powerSaving: powerSaving) else { return .none }
        return seeThrough && !fullScreen && !liveResize && !inDock && drawsShadow(macOSMajor: macOSMajor, macOSMinor: macOSMinor)
            ? .drawn : .system
    }

    /// Whether Cra draws a see-through window's shadow itself on this macOS. The drawn shadow is fitted to macOS 26's
    /// system shadow and checked there. On macOS 27.0 to 27.2 its window came out as a light box with hard edges that
    /// brightened whatever was behind it, instead of a dark fade (#1672), so there the window keeps the system's shadow,
    /// as Arc's does. macOS 27.3 draws it as it should, and the system's shadow brought #1068's cost back there: an idle,
    /// see-through window kept WindowServer at 30 to 65 % of the GPU (#2266). So from 27.3 on Cra draws it again.
    public static func drawsShadow(macOSMajor: Int, macOSMinor: Int = 0) -> Bool {
        macOSMajor < 27 || (macOSMajor, macOSMinor) >= (27, 3)
    }
}

/// A window's way to the Dock and back, during which it has the system's shadow (WindowShadow.kind's `inDock`, #2673).
/// macOS 26.7 says a window is back once it has landed (measured, 24 Dec 2026). On macOS 27.3 the drawn shadow stood there
/// from the first frame of the way out, about 0.5 s before the window landed (ikoshura's recording), so it seems to say so
/// as the window starts. Whichever it is, the window counts as in the Dock for `settle` longer.
public struct WindowDockTrip: Equatable, Sendable {
    /// Twice the way out of the Dock.
    public static let settle: TimeInterval = 1

    private enum Place: Equatable, Sendable {
        case home, dock
        /// Out of the Dock, says macOS, since this time.
        case back(TimeInterval)
    }

    private var place = Place.home

    public init() {}

    public mutating func willMinimize() { place = .dock }
    public mutating func didDeminimize(at now: TimeInterval) { place = .back(now) }

    public func inDock(at now: TimeInterval) -> Bool {
        switch place {
        case .home: false
        case .dock: true
        case .back(let since): now < since + Self.settle
        }
    }
}

/// The light line just inside a window's edge, which macOS draws as part of the system shadow (#1881). A window with the
/// drawn shadow or none has to draw it itself, else its edge melts into a dark window or desktop behind it. Measured on a
/// plain titled window at 2x on macOS 26 (screencapture -l, the edge's first pixels against the body): 1 pt of white at 20 %
/// in Dark (67 over a body of 20), 18 % while the window is not key (62), and 1 px of white at 10 % in Light (237 over 235).
/// macOS 27 draws it half as bright: 10 % in Dark (53 over 30) and 8 % while not key (48 over 30), still 1 pt wide (TextEdit
/// at 2x on 27.3.1, ikoshura's captures, #2673). Light was not measured there and keeps macOS 26's.
public struct WindowRim: Equatable, Sendable {
    /// How opaque the white is.
    public var white: Double
    /// How wide it is, in points.
    public var width: Double

    public init(white: Double, width: Double) {
        self.white = white
        self.width = width
    }

    public static func look(dark: Bool, active: Bool, macOSMajor: Int = 26) -> WindowRim {
        guard dark else { return WindowRim(white: 0.1, width: 0.5) }
        if macOSMajor >= 27 { return WindowRim(white: active ? 0.1 : 0.08, width: 1) }
        return WindowRim(white: active ? 0.2 : 0.18, width: 1)
    }

    /// Whether Cra draws it: wherever the system's shadow, which brings its own, is not on the window. Full screen has
    /// neither the shadow nor the line.
    public static func drawn(kind: WindowShadow.Kind, fullScreen: Bool) -> Bool { kind != .system && !fullScreen }
}

/// The system shadow, drawn once. Blur, drop and reach in points, measured on macOS 26.
public struct DrawnShadowLook: Equatable, Sendable {
    /// CoreGraphics' shadow blur.
    public var blur: Double
    /// How far the shadow falls below the window.
    public var drop: Double
    public var opacity: Double
    /// One device pixel outside the window, with a faint second pixel on Retina.
    public var ringOpacity: Double
    public var feather = 0.0
    public enum Corner: Equatable, Sendable { case plain, blended, solid }
    public var corner: Corner = .blended
    public static let cornerBlend = 0.65
    /// How far the shadow reaches past each side, as the system's does (what screencapture -l adds to the window).
    public var left: Double
    public var right: Double
    public var top: Double
    public var bottom: Double

    public init(blur: Double, drop: Double, opacity: Double, ringOpacity: Double,
                left: Double, right: Double, top: Double, bottom: Double) {
        self.blur = blur
        self.drop = drop
        self.opacity = opacity
        self.ringOpacity = ringOpacity
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
    }

    /// The key window's.
    public static let active = DrawnShadowLook(blur: 43, drop: 18, opacity: 0.71, ringOpacity: 0.93,
                                               left: 56, right: 56, top: 38, bottom: 74)
    /// Any other window's.
    public static let inactive = DrawnShadowLook(blur: 26, drop: 8, opacity: 0.45, ringOpacity: 0.83,
                                                 left: 34, right: 34, top: 26, bottom: 42)

    /// Fitted to the alpha outside a titled AppKit window at 1× and 2× on macOS 27.3.1,
    /// key and non-key. The key outline matches the native edge after compositing over the blur
    /// and Retina feather. In Dark the edge covers more of a corner than a straight side.
    public static func look(active: Bool, dark: Bool = true, scale: Double = 1) -> DrawnShadowLook {
        var look: Self = active ? .active : .inactive
        if !dark {
            look.opacity = active ? 0.40 : 0.22
            look.ringOpacity = scale > 1 ? 0.20 : (active ? 39.0 / 255 : 0.15)
            look.corner = .plain
        } else if active && scale > 1 {
            look.ringOpacity = 236.0 / 255
        } else if active && scale == 1 {
            // The key window's one-pixel outline stays solid under the antialiased edge.
            look.corner = .solid
        }
        if scale > 1 { look.feather = dark ? 0.02 : 0.025 }
        return look
    }

    /// The shadow window's frame for a window's, in AppKit's screen coordinates (y up).
    public func frame(around window: CGRect) -> CGRect {
        CGRect(x: window.minX - left, y: window.minY - bottom, width: window.width + left + right, height: window.height + top + bottom)
    }

    /// The same, stopped at `ceiling` (the menu bar's bottom, `menuBarBottom`), never into the window. Any window that
    /// reaches into the menu bar gives it a solid backing from the desktop picture on macOS 26, and the shadow reaches
    /// 38 pt above the window, more than the menu bar is tall; what it leaves out was under the menu bar anyway. The
    /// bottom and sides stay put, so the shadow's picture is laid out from the same corner, cut off at the top.
    public func frame(around window: CGRect, under ceiling: Double) -> CGRect {
        var frame = self.frame(around: window)
        frame.size.height = max(window.maxY, min(frame.maxY, ceiling)) - frame.minY
        return frame
    }

    /// Where a screen's menu bar ends, in AppKit's screen coordinates: the top less what visibleFrame leaves out above,
    /// or less the menu bar's height when it hides until the pointer goes up (it comes down over the window then).
    public static func menuBarBottom(screenTop: Double, visibleTop: Double, menuBarHeight: Double) -> Double {
        screenTop - max(screenTop - visibleTop, menuBarHeight)
    }

    /// The window's shape in the shadow image: wide and tall enough that the middle row and column are clear of the
    /// corners' shadow, so the image stretches to any window size from them (a nine-part image).
    public func shapeSize(cornerRadius: Double) -> CGSize {
        let side = 2 * (cornerRadius + max(left, right, top, bottom) + blur) + 2
        return CGSize(width: side, height: side)
    }

    /// The stretchable middle of the shadow image, in its unit coordinates (CALayer.contentsCenter, y up as AppKit's
    /// layers are not flipped).
    public func stretchableCenter(cornerRadius: Double) -> CGRect {
        let shape = shapeSize(cornerRadius: cornerRadius)
        let width = shape.width + left + right, height = shape.height + top + bottom
        return CGRect(x: (left + shape.width / 2 - 0.5) / width, y: (bottom + shape.height / 2 - 0.5) / height,
                      width: 1 / width, height: 1 / height)
    }
}

/// Settings ▸ Advanced ▸ Power saving mode (#1068, not in Arc): Off, At 20% battery, On battery or Always. Kept in
/// settings.json as 0.1.62's switch (`powerSavingMode`) plus `powerSavingOnBatteryOnly` and `powerSavingLowBatteryOnly`,
/// so a Cra that knows only the switch reads On battery as Always, never as Off, and one that knows two switches reads
/// At 20% battery as On battery.
public enum PowerSaving: String, CaseIterable, Sendable {
    case off, lowBattery, onBattery, always

    /// Arc's Battery Saver turns on at this level or below (Chromium's Energy Saver, "Turn on only when your battery is
    /// at 20% or lower", #1483).
    public static let lowBatteryLevel = 20

    public var title: String {
        switch self {
        case .off: L10n.tr("Off")
        case .lowBattery: L10n.tr("At 20% battery")
        case .onBattery: L10n.tr("On battery")
        case .always: L10n.tr("Always")
        }
    }

    /// Whether it saves power now: On battery only while the Mac runs on its battery, At 20% battery only while it runs
    /// on a battery at 20% or lower (`batteryLevel` in percent, nil where there's none to read).
    public func isActive(onBattery: Bool, batteryLevel: Int? = nil) -> Bool {
        switch self {
        case .off: false
        case .lowBattery: onBattery && batteryLevel.map { $0 <= Self.lowBatteryLevel } == true
        case .onBattery: onBattery
        case .always: true
        }
    }
}

public extension AppSettings {
    var powerSaving: PowerSaving {
        get {
            !powerSavingMode ? .off
                : powerSavingOnBatteryOnly ? (powerSavingLowBatteryOnly ? .lowBattery : .onBattery)
                : .always
        }
        set {
            powerSavingMode = newValue != .off
            powerSavingOnBatteryOnly = newValue == .onBattery || newValue == .lowBattery
            powerSavingLowBatteryOnly = newValue == .lowBattery
        }
    }
}

/// Whether a browser window is opaque: nothing behind it shows through what it draws. Then macOS skips compositing
/// the windows behind it, counts them as occluded, and a see-through window's costs (#1068) go. A translucent theme
/// counted as see-through even where its backdrop was the flat fill, under a full black dim with no capture (an
/// inactive window, Reduce transparency). A Space swipe can uncover a material mid-way, so it stays see-through.
/// In full screen nothing is behind the window: the sidebar draws the desktop tint, Cra's own layer, in place of the
/// blur. A see-through full-screen window made the window server hit-test its pixels one by one, and a sidebar drag,
/// which asks it for the window under the pointer at every move, held the Mac up to 16 s (a beachball).
public enum WindowOpacity {
    public static func opaque(backdrop: SidebarBackdrop?, swiping: Bool, hasSolidBackground: Bool,
                              fullScreen: Bool = false) -> Bool {
        guard !swiping else { return false }
        if hasSolidBackground || fullScreen { return true }
        guard let backdrop else { return false }
        return backdrop.source == .none && backdrop.dim >= 1
    }
}
