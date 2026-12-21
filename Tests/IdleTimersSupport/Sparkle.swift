import Foundation

public enum SPUUserUpdateChoice: Int {
    case skip, install, dismiss
}

public enum SPUUserUpdateStage: Int {
    case notDownloaded, downloaded, installing
}

public final class SUAppcastItem: NSObject {
    public var displayVersionString: String = ""
    public var versionString: String = ""
    public var itemDescription: String?
}

public final class SPUUserUpdateState: NSObject {
    public var stage: SPUUserUpdateStage = .notDownloaded
    public var userInitiated: Bool = false
}

public final class SPUDownloadData: NSObject {
    public var data: Data = Data()
}

public final class SPUUpdatePermissionRequest: NSObject {}

public final class SUUpdatePermissionResponse: NSObject {
    public init(automaticUpdateChecks: Bool, sendSystemProfile: Bool) {}
}

@MainActor
public protocol SPUUpdaterDelegate: AnyObject {
    func feedURLString(for updater: SPUUpdater) -> String?
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock: @escaping () -> Void) -> Bool
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem)
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error)
}

@MainActor
public protocol SPUUserDriver: AnyObject {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void)
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void)
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void)
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData)
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error)
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void)
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void)
    func showDownloadInitiated(cancellation: @escaping () -> Void)
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64)
    func showDownloadDidReceiveData(ofLength length: UInt64)
    func showDownloadDidStartExtractingUpdate()
    func showExtractionReceivedProgress(_ progress: Double)
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void)
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void)
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void)
    func showUpdateInFocus()
    func dismissUpdateInstallation()
}

public final class SPUUpdater: NSObject {
    public var automaticallyDownloadsUpdates = true
    public var lastUpdateCheckDate: Date?
    public var canCheckForUpdates = false

    public init(hostBundle: Bundle, applicationBundle: Bundle, userDriver: SPUUserDriver, delegate: SPUUpdaterDelegate?) {}
    public func start() throws {}
    public func checkForUpdates() {}
    public func resetUpdateCycleAfterShortDelay() {}
}
