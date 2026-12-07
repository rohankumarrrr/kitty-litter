import Foundation

enum PhoneHubSocketMessage: Sendable {
    case string(String)
    case data(Data)
}

protocol PhoneHubSocket: AnyObject, Sendable {
    var httpStatusCode: Int? { get }
    func resume()
    func send(_ text: String, completion: @escaping @Sendable (Error?) -> Void)
    func receive(completion: @escaping @Sendable (Result<PhoneHubSocketMessage, Error>) -> Void)
    func close(code: URLSessionWebSocketTask.CloseCode)
}

struct PhoneHubNetworkPath: Equatable, Hashable, Sendable {
    var isSatisfied: Bool
    var interfaces: [String]
}

protocol PhoneHubPathMonitoring: AnyObject {
    func start(onChange: @escaping @Sendable (PhoneHubNetworkPath) -> Void)
    func stop()
}

struct PhoneHubLifecycle: Equatable, Hashable, Sendable {
    enum Phase: Equatable, Hashable, Sendable {
        case stopped
        case sleeping(holdingGeneration: Int?)
        case waitingToRetry(delayMs: Int)
        case handshaking(generation: Int)
        case awaitingPong(generation: Int)
        case connected(generation: Int)
    }

    enum CloseReason: Equatable, Hashable, Sendable {
        case goingAway
        case normal
    }

    enum Effect: Equatable, Hashable, Sendable {
        case openSocket(generation: Int)
        case closeSocket(generation: Int, code: CloseReason)
        case startVerifyTimer(generation: Int)
        case cancelVerifyTimer
        case startHeartbeat(generation: Int)
        case cancelHeartbeat
        case scheduleRetry(delayMs: Int)
        case cancelRetry
        case sendSleeping(generation: Int)
        case syncAwake(generation: Int)
        case clearLiveSessions
        case setStatus(PhoneHubClient.Status)
    }

    var quickestRetryMs: Int
    var slowestRetryMs: Int
    var wakeMaxRetryMs: Int
    var wakeFastRetryBudget: Int

    private(set) var phase: Phase = .stopped
    private(set) var generation: Int = 0
    private(set) var nextRetryDelayMs: Int
    private(set) var wakeFastRetriesRemaining: Int = 0
    private(set) var lastNetworkPath: PhoneHubNetworkPath?

    init(
        quickestRetryMs: Int = 500,
        slowestRetryMs: Int = 30_000,
        wakeMaxRetryMs: Int = 2_000,
        wakeFastRetryBudget: Int = 10
    ) {
        self.quickestRetryMs = max(quickestRetryMs, 0)
        self.slowestRetryMs = max(slowestRetryMs, 0)
        self.wakeMaxRetryMs = max(wakeMaxRetryMs, 0)
        self.wakeFastRetryBudget = max(wakeFastRetryBudget, 0)
        self.nextRetryDelayMs = max(quickestRetryMs, 0)
    }

    var activeGeneration: Int? {
        if case .connected(let gen) = phase { return gen }
        return nil
    }

    var isSleeping: Bool {
        if case .sleeping = phase { return true }
        return false
    }

    var isStopped: Bool {
        phase == .stopped
    }

    mutating func start() -> [Effect] {
        guard phase == .stopped else { return [] }
        nextRetryDelayMs = quickestRetryMs
        wakeFastRetriesRemaining = 0
        return beginAttempt()
    }

    mutating func stop(deferClosingActive: Bool = false) -> [Effect] {
        guard phase != .stopped else { return [] }
        var effects: [Effect] = []
        switch phase {
        case .stopped:
            break
        case .sleeping(let held):
            if let held {
                effects.append(.closeSocket(generation: held, code: .normal))
            }
            effects.append(.clearLiveSessions)
        case .waitingToRetry:
            effects.append(.cancelRetry)
        case .handshaking(let gen), .awaitingPong(let gen):
            effects.append(.cancelVerifyTimer)
            effects.append(.closeSocket(generation: gen, code: .normal))
            effects.append(.clearLiveSessions)
        case .connected(let gen):
            effects.append(.cancelHeartbeat)
            if !deferClosingActive {
                effects.append(.closeSocket(generation: gen, code: .normal))
            }
            effects.append(.clearLiveSessions)
        }
        phase = .stopped
        wakeFastRetriesRemaining = 0
        lastNetworkPath = nil
        effects.append(.setStatus(.disconnected(nil)))
        return effects
    }

    mutating func invalidAddress(generation gen: Int, reason: String) -> [Effect] {
        guard case .handshaking(gen) = phase else { return [] }
        phase = .stopped
        wakeFastRetriesRemaining = 0
        lastNetworkPath = nil
        return [
            .cancelVerifyTimer,
            .closeSocket(generation: gen, code: .goingAway),
            .clearLiveSessions,
            .setStatus(.disconnected(reason)),
        ]
    }

    mutating func verifySendSucceeded(generation gen: Int) -> [Effect] {
        guard case .handshaking(gen) = phase else { return [] }
        phase = .awaitingPong(generation: gen)
        return []
    }

    mutating func pongReceived(generation gen: Int) -> [Effect] {
        guard case .awaitingPong(gen) = phase else { return [] }
        phase = .connected(generation: gen)
        nextRetryDelayMs = quickestRetryMs
        wakeFastRetriesRemaining = 0
        return [
            .cancelVerifyTimer,
            .setStatus(.connected),
            .syncAwake(generation: gen),
            .startHeartbeat(generation: gen),
        ]
    }

    mutating func attemptFailed(generation gen: Int, reason: String?) -> [Effect] {
        switch phase {
        case .handshaking(gen), .awaitingPong(gen):
            let delay = consumeRetryDelay()
            phase = .waitingToRetry(delayMs: delay)
            return [
                .cancelVerifyTimer,
                .closeSocket(generation: gen, code: .goingAway),
                .clearLiveSessions,
                .setStatus(.disconnected(reason)),
                .scheduleRetry(delayMs: delay),
            ]
        case .connected(gen):
            let delay = consumeRetryDelay()
            phase = .waitingToRetry(delayMs: delay)
            return [
                .cancelHeartbeat,
                .closeSocket(generation: gen, code: .goingAway),
                .clearLiveSessions,
                .setStatus(.disconnected(reason)),
                .scheduleRetry(delayMs: delay),
            ]
        case .sleeping(holdingGeneration: gen):
            phase = .sleeping(holdingGeneration: nil)
            return [
                .closeSocket(generation: gen, code: .goingAway),
                .clearLiveSessions,
                .setStatus(.disconnected(reason)),
            ]
        default:
            return []
        }
    }

    mutating func retryTimerFired() -> [Effect] {
        guard case .waitingToRetry = phase else { return [] }
        return beginAttempt()
    }

    mutating func willSleep() -> [Effect] {
        switch phase {
        case .stopped, .sleeping:
            return []
        case .connected(let gen):
            phase = .sleeping(holdingGeneration: gen)
            return [
                .cancelHeartbeat,
                .sendSleeping(generation: gen),
                .clearLiveSessions,
            ]
        case .handshaking(let gen), .awaitingPong(let gen):
            phase = .sleeping(holdingGeneration: nil)
            return [
                .cancelVerifyTimer,
                .closeSocket(generation: gen, code: .goingAway),
                .clearLiveSessions,
                .setStatus(.disconnected(nil)),
            ]
        case .waitingToRetry:
            phase = .sleeping(holdingGeneration: nil)
            return [.cancelRetry]
        }
    }

    mutating func didWake() -> [Effect] {
        guard phase != .stopped else { return [] }
        var effects: [Effect] = []
        switch phase {
        case .stopped:
            return []
        case .sleeping(let held):
            if let held {
                effects.append(.closeSocket(generation: held, code: .goingAway))
                effects.append(.clearLiveSessions)
            }
        case .waitingToRetry:
            effects.append(.cancelRetry)
        case .handshaking(let gen), .awaitingPong(let gen):
            effects.append(.cancelVerifyTimer)
            effects.append(.closeSocket(generation: gen, code: .goingAway))
            effects.append(.clearLiveSessions)
        case .connected(let gen):
            effects.append(.cancelHeartbeat)
            effects.append(.closeSocket(generation: gen, code: .goingAway))
            effects.append(.clearLiveSessions)
        }
        nextRetryDelayMs = quickestRetryMs
        wakeFastRetriesRemaining = wakeFastRetryBudget
        effects.append(contentsOf: beginAttempt())
        return effects
    }

    mutating func networkPathChanged(_ path: PhoneHubNetworkPath) -> [Effect] {
        let previous = lastNetworkPath
        lastNetworkPath = path
        guard path.isSatisfied, let previous else { return [] }
        let recoveredFromUnsatisfied = !previous.isSatisfied
        let gainedInterface = !Set(path.interfaces).isSubset(of: Set(previous.interfaces))
        guard recoveredFromUnsatisfied || gainedInterface else { return [] }

        switch phase {
        case .waitingToRetry:
            nextRetryDelayMs = quickestRetryMs
            return [.cancelRetry] + beginAttempt()
        case .handshaking(let gen):
            nextRetryDelayMs = quickestRetryMs
            return [
                .cancelVerifyTimer,
                .closeSocket(generation: gen, code: .goingAway),
                .clearLiveSessions,
            ] + beginAttempt()
        case .stopped, .sleeping, .awaitingPong, .connected:
            return []
        }
    }

    private mutating func beginAttempt() -> [Effect] {
        generation += 1
        let gen = generation
        phase = .handshaking(generation: gen)
        return [
            .setStatus(.connecting),
            .startVerifyTimer(generation: gen),
            .openSocket(generation: gen),
        ]
    }

    private mutating func consumeRetryDelay() -> Int {
        let cap: Int
        if wakeFastRetriesRemaining > 0 {
            wakeFastRetriesRemaining -= 1
            cap = min(max(wakeMaxRetryMs, quickestRetryMs), slowestRetryMs)
        } else {
            cap = slowestRetryMs
        }
        let delay = min(nextRetryDelayMs, cap)
        nextRetryDelayMs = min(max(delay * 2, quickestRetryMs), cap)
        return delay
    }
}
