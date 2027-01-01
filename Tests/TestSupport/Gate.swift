import Foundation

public final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var _isShut = false
    private var _heldIDs: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public var isShut: Bool {
        get { lock.withLock { _isShut } }
        set { lock.withLock { _isShut = newValue } }
    }

    public var heldIDs: Set<String> {
        get { lock.withLock { _heldIDs } }
        set { lock.withLock { _heldIDs = newValue } }
    }

    public var count: Int {
        lock.withLock { waiting.count }
    }

    public func pass(id: String? = nil) async {
        await withCheckedContinuation { continuation in
            let held = lock.withLock {
                let shouldHold = _isShut || (id.map { _heldIDs.contains($0) } ?? false)
                if shouldHold { waiting.append(continuation) }
                return shouldHold
            }
            if !held { continuation.resume() }
        }
    }

    public func open() {
        let continuations = lock.withLock {
            let current = waiting
            waiting = []
            _isShut = false
            _heldIDs = []
            return current
        }
        continuations.forEach { $0.resume() }
    }
}
