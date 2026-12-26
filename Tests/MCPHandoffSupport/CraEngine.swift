import Foundation

open class CraBrowser {
    public var isCreated = true
    public var isClosed = false
    public var currentURL = "https://example.com/login"
    public var currentTitle = "Sign in"
    public var profilePath: String? = "Default"
    public private(set) var closeCalls = 0

    public init(url: String = "https://example.com/login", title: String = "Sign in", profilePath: String? = "Default") {
        self.currentURL = url
        self.currentTitle = title
        self.profilePath = profilePath
    }

    open func close() {
        closeCalls += 1
        isClosed = true
    }
}
