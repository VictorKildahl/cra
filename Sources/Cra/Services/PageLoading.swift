import CraEngine
import Foundation

/// A finished main document can keep loading child frames. Track the navigation
/// by browser so moving a page between a Peek and a tab keeps its loading state.
@MainActor
private let finishedMainDocuments = NSHashTable<CraBrowser>.weakObjects()

@MainActor
extension CraBrowser {
    var showsPageLoading: Bool {
        isLoading && !finishedMainDocuments.contains(self)
    }

    func mainDocumentStarted() {
        finishedMainDocuments.remove(self)
    }

    func mainDocumentFinished() {
        // A previous document can finish while its replacement is waiting to commit.
        // WebKit supplies its own loading state.
        guard hasCommittedLoad, !(self is WebKitBrowser) else { return }
        finishedMainDocuments.add(self)
    }
}
