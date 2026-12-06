import Foundation
import ShadesCore

final class InboxWriter: @unchecked Sendable {
    private let file: URL
    private let queue = DispatchQueue(label: "shades.inbox.writer", qos: .utility)
    private let lock = NSLock()
    private var pending: Inbox?
    private var scheduled = false
    private var lastError: Error?
    private var onSaveResult: (@Sendable (Bool) -> Void)?

    init(file: URL) {
        self.file = file
    }

    func setOnSaveResult(_ handler: @escaping @Sendable (Bool) -> Void) {
        lock.withLock { onSaveResult = handler }
    }

    var saveFailed: Bool {
        lock.withLock { lastError != nil }
    }

    func schedule(_ inbox: Inbox) {
        let shouldStart = lock.withLock { () -> Bool in
            pending = inbox
            if scheduled { return false }
            scheduled = true
            return true
        }
        guard shouldStart else { return }
        queue.async { [weak self] in self?.drain() }
    }

    func flush() {
        queue.sync { self.drain() }
    }

    private func drain() {
        while true {
            let next: Inbox? = lock.withLock {
                guard let current = pending else {
                    scheduled = false
                    return nil
                }
                pending = nil
                return current
            }
            guard let next else { return }
            do {
                try next.save(to: file)
                let handler = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
                    lastError = nil
                    return onSaveResult
                }
                handler?(true)
            } catch {
                let handler = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
                    lastError = error
                    return onSaveResult
                }
                handler?(false)
            }
        }
    }
}
