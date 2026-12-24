import Foundation

/// The Mac app's Info.plist usage descriptions, and what in the engine needs each. macOS shows the text when it asks
/// for the permission, and without one it never asks: the page gets nothing. Chrome's build writes its own list
/// (`chrome/tools/build/mac/infoplist_strings_util.cc`); Cra has its own Info.plist, so a key Chrome gains has to
/// be added here.
public enum MacUsageDescriptions {
    /// Info.plist key → what asks for it.
    public static let required: [String: String] = [
        "NSCameraUsageDescription": "a page's camera",
        "NSMicrophoneUsageDescription": "a page's microphone",
        // Chromium records the Mac's sound with a Core Audio tap (macOS 14.2 and later) when a page shares a screen
        // or a window with its sound, as Google Meet does (#2586).
        "NSAudioCaptureUsageDescription": "the sound of a screen or window a page shares (#2586)",
        "NSLocationUsageDescription": "a page's navigator.geolocation",
        "NSBluetoothAlwaysUsageDescription": "a page's Web Bluetooth, and passkeys on a phone nearby",
        "NSLocalNetworkUsageDescription": "a page's WebRTC, and sites on this network",
    ]
}
