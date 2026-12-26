import AppKit

/// 1Password's extension came in and its app is on this Mac: Cra says once that 1Password has to be told of Cra, with the
/// steps a press away (OnePasswordHint, #2817).
extension AppDelegate {
    private static let onePasswordToldKey = "OnePasswordHintTold"

    /// The extensions in any profile before and after a change there (ExtensionStore.installedChanged).
    func extensionsChanged(before: Set<String>, now: Set<String>) {
        guard OnePasswordHint.isDue(before: before, now: now, appInstalled: NativeMessagingHosts.helperInstalled(KnownNativeHosts.onePassword),
                                    told: UserDefaults.standard.bool(forKey: Self.onePasswordToldKey)) else { return }
        if showOnePasswordHint() { UserDefaults.standard.set(true, forKey: Self.onePasswordToldKey) }
    }

    /// cra://debug?onePasswordHint=<app>&told=<0|1>: the Web Store's extension comes in, with 1Password's app on the Mac (1) or
    /// not (0). Nothing is remembered.
    func debugOnePasswordHint(app: Bool, told: Bool) {
        let due = OnePasswordHint.isDue(before: [], now: ["aeblfdkhhhdcdjpifhhbdiojplfjncoa"], appInstalled: app, told: told)
        if !due || !showOnePasswordHint() { CraLog.note("1Password hint: not shown") }
    }

    /// Up until it is answered: 1Password opens a tab of its own as it comes in, and a toast that left by itself went unread.
    @discardableResult
    func showOnePasswordHint() -> Bool {
        guard let main, main.showAnsweredToast(OnePasswordHint.text, action: OnePasswordHint.button, run: { [weak main] in
            main?.openTab(OnePasswordHint.help)
        }) else { return false }
        CraLog.note("1Password hint shown")
        return true
    }
}
