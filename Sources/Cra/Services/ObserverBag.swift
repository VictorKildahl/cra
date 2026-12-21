import Foundation

/// Notification observers that go with their owner. `addObserver(forName:)` keeps its block until the token is removed,
/// so a window that dropped the token left its blocks behind when it closed: every app switch and key-window change then
/// ran one more dead block for each window ever opened.
final class ObserverBag {
    private var tokens: [NSObjectProtocol] = []

    func observe(_ name: Notification.Name, object: Any? = nil, queue: OperationQueue? = .main,
                 using block: @escaping @Sendable (Notification) -> Void) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: queue, using: block))
    }

    func removeAll() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
    }

    deinit { removeAll() }
}
