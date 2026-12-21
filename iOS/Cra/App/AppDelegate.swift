import CraCore
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Cra's own text in the iPhone's language (Discussion #240), before the first scene is made.
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("l10n", isDirectory: true) {
            L10n.install(L10nLaunch.catalog(folder: folder, platform: "ios", preferred: Locale.preferredLanguages,
                                            environment: ProcessInfo.processInfo.environment,
                                            previewDefault: UserDefaults.standard.string(forKey: L10nLaunch.previewDefaultsKey)))
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
    }
}
