import Foundation
import LocalAuthentication

/// macOS's own Touch ID prompt for a locked space (Discussion #929). `deviceOwnerAuthentication` takes the Mac's password
/// wherever Touch ID is missing, off, locked out or fails, so nobody is kept out by a sensor. Cra never sees the password.
@MainActor
enum SpaceLockPrompt {
    /// What a scenario answers in place of a person (`cra://debug?spaceLockAnswer=`), who alone can answer the real prompt.
    enum TestAnswer: String { case yes, no, noPassword, failed }

    /// Only a test copy, on a data folder of its own, takes one: the installed Cra always asks macOS.
    static var testAnswer: TestAnswer? {
        get { isTestCopy ? answer : nil }
        set { if isTestCopy { answer = newValue } }
    }
    private static var answer: TestAnswer?
    private static let isTestCopy = ProcessInfo.processInfo.environment["CRA_DATA_DIR"] != nil

    /// The prompt on screen: a second click on Unlock doesn't stack another.
    private static var asking: LAContext?

    static func check() -> SpaceLock.Check {
        switch testAnswer {
        case .noPassword: return .noPassword
        case .failed: return .failed
        case .yes, .no: return .canAsk
        case nil: break
        }
        var error: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { return .canAsk }
        return error?.domain == LAError.errorDomain && error?.code == LAError.passcodeNotSet.rawValue ? .noPassword : .failed
    }

    /// `reason` ends macOS's sentence "Cra is trying to …". `opened` runs when the person proved it's them, and at once on
    /// a Mac with no password to ask for (SpaceLock.opensUnasked).
    static func ask(_ reason: String, opened: @escaping @MainActor () -> Void) {
        let check = check()
        if SpaceLock.opensUnasked(check) {
            CraLog.note("space lock: this Mac has no password, opened without asking")
            return opened()
        }
        if let testAnswer {
            CraLog.note("space lock: test answer \(testAnswer.rawValue)")
            if testAnswer == .yes { opened() }
            return
        }
        guard asking == nil else { return }
        let context = LAContext()
        asking = context
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { passed, error in
            let code = (error as? LAError)?.code.rawValue
            DispatchQueue.main.async {
                asking = nil
                CraLog.note("space lock: \(passed ? "opened" : "not opened (\(code ?? 0))")")
                if passed { opened() }
            }
        }
    }
}
