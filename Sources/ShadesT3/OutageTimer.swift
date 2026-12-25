import Foundation

final class OutageTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private let limit: Duration
    private let action: @Sendable () -> Void

    init(limit: Duration, action: @escaping @Sendable () -> Void) {
        self.limit = limit
        self.action = action
    }

    func start() {
        let limit = limit
        let action = action
        lock.withLock {
            guard task == nil else { return }
            task = Task {
                try? await Task.sleep(for: limit)
                if !Task.isCancelled { action() }
            }
        }
    }

    func cancel() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}
