import AppKit
import Carbon.HIToolbox

/// Cra's global shortcut (GlobalHotkey, Arc's "Open Little Arc when I press ⌥⌘N") next to Chrome's own global
/// shortcuts. Chrome's hot key handler (GlobalAcceleratorListenerMac, installed on the application target once an
/// extension registers a global command) takes every hot key event without looking at whose it is, and stopped on a
/// CHECK when the key was Cra's (crash-global-hotkey-chrome-listener, 1.0.0). A press goes through the event
/// dispatcher as AppKit sends it, real Carbon handlers on both sides; no Chromium.
@main
enum GlobalHotkeyTests {
    private static var checks = 0
    /// GlobalHotkey lives as long as the app and keeps its Carbon handler: each test's stays alive too.
    @MainActor private static var kept: [GlobalHotkey] = []

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        crasKeyReachesCraWithChromeListening()
        chromesKeyStillReachesChrome()
        crasKeyReachesCraWithoutChrome()
        everyLayoutGetsAKey()
        print("GlobalHotkeyTests: \(checks) checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        guard condition else {
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
            exit(1)
        }
    }

    /// What Chrome installs once a global command is registered: an application event handler for every
    /// kEventHotKeyPressed that answers noErr whatever the key's signature (global_accelerator_listener_mac.mm).
    final class ChromeListener {
        var presses: [EventHotKeyID] = []
        private var handler: EventHandlerRef?

        init() {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                if status != noErr { return status }
                Unmanaged<ChromeListener>.fromOpaque(context).takeUnretainedValue().presses.append(id)
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }

        deinit { if let handler { RemoveEventHandler(handler) } }
    }

    /// A hot key press as AppKit hands it on: to the event dispatcher, which sends it to the key's target.
    private static func press(_ id: EventHotKeyID) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(),
                    EventAttributes(kEventAttributeNone), &event)
        guard let event else { return expect(false, "a hot key event") }
        var key = id
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &key)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
        ReleaseEvent(event)
    }

    // promise: #2128
    /// On a layout with no "n" (Russian, Ukrainian) ⌥⌘N still registers a key: the Latin layout's, as macOS's own ⌘
    /// shortcuts use there. Cra registered none, and the shortcut did nothing from the app in front (#2128).
    @MainActor
    private static func everyLayoutGetsAKey() {
        for (layout, code) in [("com.apple.keylayout.US", 45), ("com.apple.keylayout.Russian", 45),
                               ("com.apple.keylayout.Ukrainian", 45), ("com.apple.keylayout.Dvorak", 37)] {
            KeyboardLayoutCharacters.testLayout = layout
            let got = GlobalHotkey.keyCode(for: optionCommandN)
            expect(got == UInt32(code), "⌥⌘N on \(layout) registers key \(code) (got \(got.map(String.init) ?? "none"))")
        }
        KeyboardLayoutCharacters.testLayout = nil
    }

    private static let optionCommandN = KeyChord(key: "n", modifiers: KeyChord.Modifiers([.command, .option]).rawValue)

    /// Chrome's handler, installed after Cra's (an extension's global command registered while Cra runs), ran
    /// first and took Cra's ⌥⌘N: no Little Window, and Chrome stopped on its CHECK for a key it never registered.
    // promise: crash-global-hotkey-chrome-listener
    @MainActor
    private static func crasKeyReachesCraWithChromeListening() {
        var runs = 0
        let hotkey = GlobalHotkey { runs += 1 }
        kept.append(hotkey)
        hotkey.set(optionCommandN)
        let chrome = ChromeListener()
        press(EventHotKeyID(signature: GlobalHotkey.signature, id: 1))
        expect(runs == 1, "Cra's global shortcut opens a Little Window with Chrome listening (ran \(runs) times)")
        expect(chrome.presses.isEmpty, "Chrome's handler doesn't get Cra's key (got \(chrome.presses.count))")
        hotkey.set(nil)
        withExtendedLifetime(chrome) {}
    }

    /// An extension's global command still reaches Chrome, and doesn't open a Little Window.
    // promise: crash-global-hotkey-chrome-listener
    @MainActor
    private static func chromesKeyStillReachesChrome() {
        var runs = 0
        let hotkey = GlobalHotkey { runs += 1 }
        kept.append(hotkey)
        hotkey.set(optionCommandN)
        let chrome = ChromeListener()
        let chromeSignature: OSType = 0x3F3F_3F3F  // "????": Chrome's creator code for an app without one
        press(EventHotKeyID(signature: chromeSignature, id: 0))
        expect(chrome.presses.count == 1 && chrome.presses.first?.signature == chromeSignature,
               "Chrome's handler gets its own key (got \(chrome.presses.count))")
        expect(runs == 0, "Chrome's key doesn't open a Little Window (ran \(runs) times)")
        hotkey.set(nil)
    }

    /// Without Chrome's handler the shortcut works as before.
    @MainActor
    private static func crasKeyReachesCraWithoutChrome() {
        var runs = 0
        let hotkey = GlobalHotkey { runs += 1 }
        kept.append(hotkey)
        hotkey.set(optionCommandN)
        press(EventHotKeyID(signature: GlobalHotkey.signature, id: 1))
        expect(runs == 1, "Cra's global shortcut opens a Little Window (ran \(runs) times)")
        // cra://debug?globalHotkey=press, which the scenario global-hotkey-chrome-listener sends, is the same press.
        hotkey.debugPress()
        expect(runs == 2, "the debug press reaches Cra's handler too (ran \(runs) times)")
        hotkey.set(nil)
    }
}

/// GlobalHotkey notes a chord it couldn't register in cra.log; the app's log isn't part of this harness.
enum CraLog {
    static func note(_ line: String) { FileHandle.standardError.write("cra.log: \(line)\n".data(using: .utf8)!) }
}

/// The app's name for KeyChord (KeyBindings.swift, which needs the rest of the app).
typealias Shortcut = KeyChord
