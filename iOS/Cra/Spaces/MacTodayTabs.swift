import CraCore
import Foundation

/// App Settings ▸ Send Tabs to Your Mac (u/VonkOne, Reddit 14 Dec 2026): what each tab left on the phone sent to the
/// Mac's Today (`MobileMacToday`), kept in `mac-today.json` in the data folder, and the requests written beside the Mac's
/// bundle as pins are (`SyncedSidebar.send`).
final class MacTodayTabs {
    private let file: URL
    private(set) var state: MobileMacToday

    init(directory: URL) {
        file = directory.appendingPathComponent(MobileMacToday.fileName)
        state = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(MobileMacToday.self, from: $0) } ?? MobileMacToday()
    }

    func change(_ body: (inout MobileMacToday) -> Void) {
        var next = state
        body(&next)
        guard next != state else { return }
        state = next
        if let data = try? JSONEncoder().encode(next) { try? data.write(to: file, options: .atomic) }
    }
}
