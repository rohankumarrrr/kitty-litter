import Foundation
import ShadesCore

extension AppController {
    func startLook(_ options: CaptureOptions) -> Task<Capture, Never> {
        var resolved = options
        if resolved.includeScreenshot, resolved.appWindowID == nil {
            resolved.appWindowID = stage.visibleChannelsWindowID
            resolved.isViewingAppWindow = resolved.appWindowID != nil && stage.isViewingChannelsWindow
        }
        let chosen = resolved
        let context = self.context
        return Task {
            let result = await firstOf(seconds: Self.captureTimeout) { () -> Capture in
                do {
                    return Capture(snapshot: try await context.snapshot(chosen), error: nil)
                } catch {
                    return Capture(snapshot: nil, error: error)
                }
            }
            return result ?? Capture(snapshot: nil, error: nil)
        }
    }
}

func firstOf<T: Sendable>(seconds: TimeInterval, _ work: @escaping @Sendable () async -> T) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let gate = OnceGate()
        Task {
            let value = await work()
            if gate.claim() { continuation.resume(returning: value) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

func givingUp<Event: Sendable>(after seconds: TimeInterval, onTheFirstOf stream: AsyncThrowingStream<Event, Error>) -> AsyncThrowingStream<Event, Error> {
    AsyncThrowingStream { continuation in
        let gate = OnceGate()
        let passing = Task {
            var heard = false
            func heardInTime() -> Bool {
                if !heard { heard = gate.claim() }
                return heard
            }
            do {
                for try await event in stream {
                    guard heardInTime() else { return }
                    continuation.yield(event)
                }
                if heardInTime() { continuation.finish() }
            } catch {
                if heardInTime() { continuation.finish(throwing: error) }
            }
        }
        let limit = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled, gate.claim() {
                passing.cancel()
                continuation.finish(throwing: URLError(.timedOut))
            }
        }
        continuation.onTermination = { _ in
            passing.cancel()
            limit.cancel()
        }
    }
}

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
