import CraEngine
import Foundation

/// CraEngineRuntime has one handler for "a profile finished loading" (every profile but Default, which loads first): this
/// shares it, so each setting that is written per profile hears about one that loads later.
@MainActor
enum ProfileLoads {
    private static var listeners: [@MainActor (String) -> Void] = []

    static func add(_ listener: @escaping @MainActor (String) -> Void) {
        listeners.append(listener)
        guard listeners.count == 1 else { return }
        CraEngineRuntime.setProfileLoadedHandler { path in
            MainActor.assumeIsolated { for listener in listeners { listener(path) } }
        }
    }
}
